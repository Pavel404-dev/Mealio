import re
from functools import lru_cache
from pathlib import Path
from typing import Literal, Self

from openai.types.shared import ReasoningEffort
from pydantic import (
    EmailStr,
    Field,
    SecretStr,
    TypeAdapter,
    field_validator,
    model_validator,
)
from pydantic_settings import BaseSettings, SettingsConfigDict

from app.core.auth_abuse import (
    AuthAbusePolicy,
    default_auth_abuse_policies,
    required_auth_abuse_policy_keys,
)

BACKEND_DIR = Path(__file__).resolve().parents[2]
ENV_FILE = BACKEND_DIR / ".env"


class Settings(BaseSettings):
    app_name: str = "Mealio Backend API"
    app_version: str = "0.1.0"

    database_url: str

    jwt_secret_key: str = Field(min_length=32)
    jwt_algorithm: str = "HS256"
    access_token_expire_minutes: int = 30
    refresh_token_expire_days: int = Field(default=30, ge=1, le=365)

    # Transitional only. Do not expose the old registration contract by default.
    legacy_registration_enabled: bool = False
    registration_expire_hours: int = Field(default=24, ge=1, le=168)
    email_verification_token_expire_hours: int = Field(default=24, ge=1, le=168)
    email_verification_url_base: str | None = None
    password_reset_token_expire_minutes: int = Field(default=30, ge=1, le=1440)
    password_reset_url_base: str | None = None

    email_otp_pepper: SecretStr | None = Field(default=None, min_length=32)
    email_otp_expire_minutes: int = Field(default=10, ge=1, le=30)
    email_otp_max_attempts: int = Field(default=5, ge=1, le=10)
    email_otp_resend_cooldown_seconds: int = Field(default=60, ge=1, le=3600)
    email_otp_max_deliveries_per_window: int = Field(default=5, ge=1, le=20)

    auth_abuse_pepper: SecretStr = Field(min_length=32)
    auth_abuse_policies: list[AuthAbusePolicy] = Field(
        default_factory=default_auth_abuse_policies,
        min_length=1,
        max_length=50,
    )

    smtp_host: str | None = None
    smtp_port: int = Field(default=587, ge=1, le=65535)
    smtp_username: str | None = None
    smtp_password: SecretStr | None = None
    smtp_from_email: str | None = None
    smtp_starttls: bool = True

    mailtrap_api_token: SecretStr | None = None
    mailtrap_sandbox_id: int | None = Field(default=None, ge=1)
    mailtrap_code_only_signup: bool = False
    mailtrap_live_otp_enabled: bool = False
    mailtrap_live_api_token: SecretStr | None = None
    mailtrap_live_recipients: SecretStr | None = None
    mailtrap_live_default_locale: Literal["ru", "uk", "en", "sk"] = "ru"

    # Both public OAuth client IDs are required for the Android mail pilot.
    google_web_client_id: str | None = None
    google_android_client_id: str | None = None

    openai_api_key: SecretStr | None = None
    openai_model: str = Field(
        default="gpt-5.6-luna",
        min_length=1,
        max_length=100,
    )
    ai_request_timeout_seconds: float = Field(default=30, gt=0, le=120)
    openai_meal_plan_api_key: SecretStr | None = None
    openai_meal_plan_model: str | None = Field(default=None, max_length=100)
    openai_meal_plan_reasoning_effort: ReasoningEffort = None
    ai_meal_plan_preview_rate_limit: int = Field(default=5, ge=1, le=1000)
    ai_meal_plan_preview_rate_window_seconds: int = Field(default=60, ge=1, le=86400)

    @field_validator("mailtrap_sandbox_id", mode="before")
    @classmethod
    def normalize_empty_mailtrap_sandbox_id(cls, value: object) -> object:
        if isinstance(value, str) and not value.strip():
            return None
        return value

    @field_validator("email_otp_pepper", mode="before")
    @classmethod
    def normalize_empty_email_otp_pepper(cls, value: object) -> object:
        if isinstance(value, str) and not value.strip():
            return None
        return value

    @field_validator("auth_abuse_pepper", mode="before")
    @classmethod
    def reject_blank_auth_abuse_pepper(cls, value: object) -> object:
        if isinstance(value, str) and not value.strip():
            raise ValueError("AUTH_ABUSE_PEPPER must not be blank")
        return value

    @property
    def google_clients(self) -> tuple[str, str] | None:
        # A partial or mismatched OAuth setup must leave password login usable.
        web, android = self.google_web_client_id, self.google_android_client_id
        if not self.mailtrap_live_otp_enabled or not web or not android:
            return None
        pattern = r"[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com"
        if (
            web == android
            or not re.fullmatch(pattern, web)
            or not re.fullmatch(pattern, android)
            or web.partition("-")[0] != android.partition("-")[0]
        ):
            return None
        return web, android

    @property
    def live_otp_recipients(self) -> frozenset[str]:
        if self.mailtrap_live_recipients is None:
            return frozenset()
        raw = self.mailtrap_live_recipients.get_secret_value()
        return frozenset(item.strip().lower() for item in raw.split(","))

    def otp_recipient_allowed(self, email: str) -> bool:
        return not self.mailtrap_live_otp_enabled or email in self.live_otp_recipients

    @model_validator(mode="after")
    def validate_mail_delivery(self) -> Self:
        if self.mailtrap_live_otp_enabled:
            if (
                not self.mailtrap_code_only_signup
                or self.legacy_registration_enabled
                or self.email_otp_pepper is None
            ):
                raise ValueError(
                    "Live mail requires code-only signup, OTP and no legacy signup"
                )
            token = self.mailtrap_live_api_token
            key = token.get_secret_value() if token else ""
            if (
                not key
                or not key.isascii()
                or not key.isprintable()
                or " " in key
                or key == self.jwt_secret_key.strip()
                or any(
                    key == secret.get_secret_value().strip()
                    for secret in (
                        self.mailtrap_api_token,
                        self.email_otp_pepper,
                        self.auth_abuse_pepper,
                        self.openai_api_key,
                        self.openai_meal_plan_api_key,
                    )
                    if secret is not None
                )
            ):
                raise ValueError("Live mail requires a separate Mailtrap token")
            recipients = self.live_otp_recipients
            email = TypeAdapter(EmailStr)
            if not 1 <= len(recipients) <= 5 or any(
                not item.isascii() or "*" in item or email.validate_python(item) != item
                for item in recipients
            ):
                raise ValueError("Live mail requires one to five exact test addresses")
        elif self.mailtrap_code_only_signup and (
            self.mailtrap_sandbox_id is None
            or self.mailtrap_api_token is None
            or not self.mailtrap_api_token.get_secret_value().strip()
            or self.email_otp_pepper is None
        ):
            raise ValueError(
                "MAILTRAP_CODE_ONLY_SIGNUP requires Mailtrap Sandbox and email OTP"
            )
        return self

    @model_validator(mode="after")
    def validate_security_secrets_and_auth_abuse_policies(self) -> Self:
        if (
            self.email_otp_pepper is not None
            and self.email_otp_pepper.get_secret_value() == self.jwt_secret_key
        ):
            raise ValueError("EMAIL_OTP_PEPPER must be different from JWT_SECRET_KEY")

        abuse_pepper = self.auth_abuse_pepper.get_secret_value()
        if abuse_pepper == self.jwt_secret_key:
            raise ValueError("AUTH_ABUSE_PEPPER must be different from JWT_SECRET_KEY")
        if (
            self.email_otp_pepper is not None
            and abuse_pepper == self.email_otp_pepper.get_secret_value()
        ):
            raise ValueError(
                "AUTH_ABUSE_PEPPER must be different from EMAIL_OTP_PEPPER"
            )

        policy_keys = [
            (policy.action, policy.dimension) for policy in self.auth_abuse_policies
        ]
        if len(policy_keys) != len(set(policy_keys)):
            raise ValueError("AUTH_ABUSE_POLICIES contains duplicate action/dimension")

        missing_policy_keys = required_auth_abuse_policy_keys() - set(policy_keys)
        if missing_policy_keys:
            missing = ", ".join(
                sorted(
                    f"{action.value}/{dimension.value}"
                    for action, dimension in missing_policy_keys
                )
            )
            raise ValueError(
                f"AUTH_ABUSE_POLICIES is missing required policies: {missing}"
            )
        return self

    model_config = SettingsConfigDict(
        env_file=ENV_FILE,
        env_file_encoding="utf-8",
        hide_input_in_errors=True,
    )


@lru_cache
def get_settings() -> Settings:
    return Settings()
