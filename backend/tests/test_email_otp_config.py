import pytest
from pydantic import ValidationError

from app.core.config import Settings

DATABASE_URL = "postgresql+asyncpg://user:password@localhost:5432/mealio_test"
JWT_SECRET = "test-jwt-secret-key-with-at-least-32-characters"
OTP_PEPPER = "test-email-otp-pepper-with-at-least-32-characters"
ABUSE_PEPPER = "test-auth-abuse-pepper-with-at-least-32-characters"


def _settings(**overrides: object) -> Settings:
    values: dict[str, object] = {
        "database_url": DATABASE_URL,
        "jwt_secret_key": JWT_SECRET,
        "auth_abuse_pepper": ABUSE_PEPPER,
    }
    values.update(overrides)
    return Settings(_env_file=None, **values)


def test_email_otp_config_defaults() -> None:
    settings = _settings()

    assert settings.mailtrap_code_only_signup is False
    assert settings.email_otp_pepper is None
    assert settings.email_otp_expire_minutes == 10
    assert settings.email_otp_max_attempts == 5
    assert settings.email_otp_resend_cooldown_seconds == 60
    assert settings.email_otp_max_deliveries_per_window == 5


def test_email_otp_config_accepts_valid_pepper() -> None:
    settings = _settings(email_otp_pepper=OTP_PEPPER)

    assert settings.email_otp_pepper is not None
    assert settings.email_otp_pepper.get_secret_value() == OTP_PEPPER


def test_email_otp_config_treats_blank_pepper_as_unconfigured() -> None:
    settings = _settings(email_otp_pepper="   ")

    assert settings.email_otp_pepper is None


def test_email_otp_config_rejects_short_pepper() -> None:
    with pytest.raises(ValidationError):
        _settings(email_otp_pepper="x" * 31)


def test_email_otp_config_rejects_jwt_secret_reuse() -> None:
    with pytest.raises(ValidationError, match="different from JWT_SECRET_KEY"):
        _settings(email_otp_pepper=JWT_SECRET)


def test_mailtrap_sandbox_id_accepts_positive_integer() -> None:
    settings = _settings(mailtrap_sandbox_id="4912297")

    assert settings.mailtrap_sandbox_id == 4912297


def test_mailtrap_sandbox_id_treats_blank_value_as_unconfigured() -> None:
    settings = _settings(mailtrap_sandbox_id="   ")

    assert settings.mailtrap_sandbox_id is None


@pytest.mark.parametrize(
    "missing",
    ["mailtrap_api_token", "mailtrap_sandbox_id", "email_otp_pepper"],
)
def test_code_only_signup_requires_sandbox_and_otp(missing: str) -> None:
    config = {
        "mailtrap_code_only_signup": "true",
        "mailtrap_api_token": "test-only",
        "mailtrap_sandbox_id": "1",
        "email_otp_pepper": OTP_PEPPER,
    }
    assert _settings(**config).mailtrap_code_only_signup is True
    config[missing] = "   "
    with pytest.raises(ValidationError, match="MAILTRAP_CODE_ONLY_SIGNUP") as exc:
        _settings(**config)
    assert "input_value" not in str(exc.value)
    assert "test-only" not in str(exc.value)


@pytest.mark.parametrize(
    ("field_name", "invalid_value"),
    [
        ("email_otp_expire_minutes", 0),
        ("email_otp_expire_minutes", 31),
        ("email_otp_max_attempts", 0),
        ("email_otp_max_attempts", 11),
        ("email_otp_resend_cooldown_seconds", 0),
        ("email_otp_resend_cooldown_seconds", 3601),
        ("email_otp_max_deliveries_per_window", 0),
        ("email_otp_max_deliveries_per_window", 21),
    ],
)
def test_email_otp_config_rejects_invalid_numeric_boundaries(
    field_name: str,
    invalid_value: int,
) -> None:
    with pytest.raises(ValidationError):
        _settings(**{field_name: invalid_value})
