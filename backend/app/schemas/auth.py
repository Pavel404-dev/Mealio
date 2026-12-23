from typing import Any, Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    EmailStr,
    Field,
    SecretStr,
    field_validator,
)
from pydantic_core import PydanticCustomError

from app.core.password_policy import is_common_password

PASSWORD_MIN_LENGTH = 15
PASSWORD_MAX_LENGTH = 128


def _normalize_email(value: Any) -> Any:
    if isinstance(value, str):
        return value.strip().lower()

    return value


def _validate_new_password(value: SecretStr) -> SecretStr:
    password = value.get_secret_value()
    if not password.strip():
        raise ValueError("Password cannot contain only whitespace")
    if is_common_password(password):
        raise PydanticCustomError(
            "password_too_common",
            "This password is too common. Choose a different password.",
        )

    return value


class UserRegister(BaseModel):
    email: EmailStr
    full_name: str | None = Field(
        default=None,
        max_length=255,
    )
    password: SecretStr = Field(
        min_length=PASSWORD_MIN_LENGTH,
        max_length=PASSWORD_MAX_LENGTH,
    )

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value: Any) -> Any:
        return _normalize_email(value)

    @field_validator("full_name", mode="before")
    @classmethod
    def normalize_full_name(cls, value: Any) -> Any:
        if isinstance(value, str):
            normalized_value = value.strip()
            return normalized_value or None

        return value

    @field_validator("password")
    @classmethod
    def validate_new_password(
        cls,
        value: SecretStr,
    ) -> SecretStr:
        return _validate_new_password(value)


class UserLogin(BaseModel):
    email: EmailStr
    password: SecretStr = Field(
        min_length=1,
        max_length=PASSWORD_MAX_LENGTH,
    )

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value: Any) -> Any:
        return _normalize_email(value)


class GoogleClientConfig(BaseModel):
    web_client_id: str | None


class GoogleSignInRequest(BaseModel):
    id_token: SecretStr = Field(min_length=1, max_length=8192)
    password: SecretStr | None = Field(
        default=None, min_length=1, max_length=PASSWORD_MAX_LENGTH
    )

    model_config = ConfigDict(hide_input_in_errors=True, extra="forbid")


class GoogleChallengeResponse(BaseModel):
    nonce: str = Field(pattern=r"^[a-zA-Z0-9_-]{43}$")


class RefreshTokenRequest(BaseModel):
    refresh_token: SecretStr = Field(
        min_length=1,
        max_length=512,
    )

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )


class _RegistrationProof(BaseModel):
    # Not an access token. Never sent to a mailbox or placed in a URL.
    registration_proof: SecretStr | None = Field(default=None, max_length=128)


class EmailVerificationRequest(_RegistrationProof):
    email: EmailStr

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value: Any) -> Any:
        return _normalize_email(value)


class EmailVerificationOtpRequest(_RegistrationProof):
    email: EmailStr

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value: Any) -> Any:
        return _normalize_email(value)


class EmailVerificationOtpConfirm(_RegistrationProof):
    email: EmailStr
    code: SecretStr = Field(
        json_schema_extra={
            "minLength": 6,
            "maxLength": 6,
            "pattern": "^[0-9]{6}$",
        },
    )

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value: Any) -> Any:
        return _normalize_email(value)

    @field_validator("code")
    @classmethod
    def validate_code(cls, value: SecretStr) -> SecretStr:
        code = value.get_secret_value()
        if not (len(code) == 6 and code.isascii() and code.isdigit()):
            raise ValueError(
                "Email verification code must contain exactly 6 ASCII digits"
            )

        return value


class EmailVerificationConfirm(_RegistrationProof):
    token: SecretStr = Field(
        min_length=1,
        max_length=512,
    )

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )


class EmailVerificationRequestResponse(BaseModel):
    message: str


class PasswordResetRequest(BaseModel):
    email: EmailStr

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value: Any) -> Any:
        return _normalize_email(value)


class PasswordResetConfirm(BaseModel):
    token: SecretStr = Field(
        min_length=1,
        max_length=512,
    )
    new_password: SecretStr = Field(
        min_length=PASSWORD_MIN_LENGTH,
        max_length=PASSWORD_MAX_LENGTH,
    )

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )

    @field_validator("new_password")
    @classmethod
    def validate_new_password(
        cls,
        value: SecretStr,
    ) -> SecretStr:
        return _validate_new_password(value)


class PasswordResetOtpRequest(BaseModel):
    email: EmailStr

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value: Any) -> Any:
        return _normalize_email(value)


class PasswordResetOtpConfirm(BaseModel):
    email: EmailStr
    code: SecretStr = Field(
        json_schema_extra={
            "minLength": 6,
            "maxLength": 6,
            "pattern": "^[0-9]{6}$",
        },
    )
    new_password: SecretStr = Field(
        min_length=PASSWORD_MIN_LENGTH,
        max_length=PASSWORD_MAX_LENGTH,
    )

    model_config = ConfigDict(
        hide_input_in_errors=True,
    )

    @field_validator("email", mode="before")
    @classmethod
    def normalize_email(cls, value: Any) -> Any:
        return _normalize_email(value)

    @field_validator("code")
    @classmethod
    def validate_code(cls, value: SecretStr) -> SecretStr:
        code = value.get_secret_value()
        if not (len(code) == 6 and code.isascii() and code.isdigit()):
            raise ValueError("Password reset code must contain exactly 6 ASCII digits")

        return value

    @field_validator("new_password")
    @classmethod
    def validate_new_password(
        cls,
        value: SecretStr,
    ) -> SecretStr:
        return _validate_new_password(value)


class PasswordResetRequestResponse(BaseModel):
    message: str


class AccessTokenResponse(BaseModel):
    access_token: str = Field(min_length=1)
    token_type: Literal["bearer"] = "bearer"


class TokenPairResponse(AccessTokenResponse):
    refresh_token: str = Field(min_length=1)
