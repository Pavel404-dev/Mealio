import pytest
from pydantic import ValidationError

from app.core.config import Settings

DATABASE_URL = "postgresql+asyncpg://user:password@localhost:5432/mealio_test"
JWT_SECRET = "test-jwt-secret-key-with-at-least-32-characters"
OTP_PEPPER = "test-email-otp-pepper-with-at-least-32-characters"
ABUSE_PEPPER = "test-auth-abuse-pepper-with-at-least-32-characters"
LIVE_TOKEN = "test-only-live-key"
PILOT_EMAIL = "pilot@example.com"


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
    assert settings.mailtrap_live_otp_enabled is False
    assert settings.mailtrap_live_api_token is None
    assert settings.mailtrap_live_recipients is None
    assert settings.mailtrap_live_default_locale == "ru"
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


def _pilot_settings(**overrides: object) -> Settings:
    config: dict[str, object] = {
        "mailtrap_live_otp_enabled": True,
        "mailtrap_code_only_signup": True,
        "legacy_registration_enabled": False,
        "email_otp_pepper": OTP_PEPPER,
        "mailtrap_live_api_token": LIVE_TOKEN,
        "mailtrap_live_recipients": PILOT_EMAIL,
    }
    return _settings(**(config | overrides))


def test_staged_live_secrets_do_not_switch_sandbox_to_live(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("MAILTRAP_LIVE_API_TOKEN", LIVE_TOKEN)
    monkeypatch.setenv("MAILTRAP_LIVE_RECIPIENTS", PILOT_EMAIL)
    settings = _settings(
        mailtrap_code_only_signup=True,
        mailtrap_api_token="test-only-sandbox-key",
        mailtrap_sandbox_id=1,
        email_otp_pepper=OTP_PEPPER,
    )

    assert settings.mailtrap_live_otp_enabled is False
    assert settings.live_otp_recipients == {PILOT_EMAIL}
    assert settings.otp_recipient_allowed("outside@example.com")
    for output in (repr(settings), settings.model_dump_json()):
        assert LIVE_TOKEN not in output
        assert PILOT_EMAIL not in output


@pytest.mark.parametrize("locale", ["ru", "uk", "en", "sk"])
def test_live_otp_needs_no_sandbox_and_only_allows_exact_recipients(
    locale: str,
) -> None:
    settings = _pilot_settings(
        mailtrap_live_default_locale=locale,
        mailtrap_live_recipients=(
            " Pilot@example.com, a@example.com,b@example.com,c@example.com,d@example.com "
        ),
    )
    assert settings.mailtrap_api_token is None
    assert settings.mailtrap_sandbox_id is None
    assert settings.mailtrap_live_default_locale == locale
    assert settings.otp_recipient_allowed(PILOT_EMAIL)
    assert settings.otp_recipient_allowed("a@example.com")
    assert not settings.otp_recipient_allowed("pilot+tag@example.com")
    assert not settings.otp_recipient_allowed("pilot@example.com.invalid")


@pytest.mark.parametrize(
    "override",
    [
        {"legacy_registration_enabled": True},
        {"mailtrap_code_only_signup": False},
        {"email_otp_pepper": None},
        {"mailtrap_live_default_locale": "unsupported"},
        {"mailtrap_live_api_token": None},
        {"mailtrap_live_api_token": "   "},
        {"mailtrap_live_api_token": f"Bearer {LIVE_TOKEN}"},
        {"mailtrap_live_api_token": f"{LIVE_TOKEN}\r\n"},
        {"mailtrap_live_api_token": JWT_SECRET},
        {"mailtrap_live_api_token": OTP_PEPPER},
        {"mailtrap_live_api_token": ABUSE_PEPPER},
        {"mailtrap_api_token": LIVE_TOKEN},
        {"mailtrap_api_token": f" {LIVE_TOKEN} "},
    ],
)
def test_live_otp_rejects_unsafe_config_without_disclosing_secrets(
    override: dict[str, object],
) -> None:
    with pytest.raises(ValidationError) as exc:
        _pilot_settings(**override)
    message = str(exc.value)
    assert "input_value" not in message
    for secret in (LIVE_TOKEN, PILOT_EMAIL, JWT_SECRET, OTP_PEPPER, ABUSE_PEPPER):
        assert secret not in message


@pytest.mark.parametrize(
    "recipients",
    [
        None,
        " ",
        "*@example.com",
        "Pilot <pilot@example.com>",
        "пилот@example.com",
        "pilot@example.com,invalid",
        "pilot@example.com,",
        "pilot@example.com\r\nBcc: other@example.com",
        ",".join(f"pilot{i}@example.com" for i in range(6)),
    ],
)
def test_live_otp_rejects_invalid_recipient_list(recipients: str | None) -> None:
    with pytest.raises(ValidationError) as exc:
        _pilot_settings(mailtrap_live_recipients=recipients)
    assert "input_value" not in str(exc.value)
    assert "@example.com" not in str(exc.value)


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
