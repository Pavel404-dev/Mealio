from datetime import UTC, datetime

import httpx
import pytest
from pydantic import SecretStr

from app.integrations.email_verification_otp_mailer import (
    EmailVerificationOtpDeliveryError,
)
from app.integrations.mailtrap_api_mailer import (
    MailtrapApiDeliveryError,
    MailtrapApiMailer,
)
from app.integrations.password_reset_otp_mailer import (
    PasswordResetOtpDeliveryError,
)


def _mailer() -> MailtrapApiMailer:
    return MailtrapApiMailer(
        api_token="test-api-token",
        sandbox_id=4912297,
        from_email="no-reply@example.com",
        verification_url_base="https://staging.example.com/verify-email",
        reset_url_base="https://staging.example.com/reset-password",
    )


def test_mailtrap_api_mailer_sends_verification_link(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    captured: dict[str, object] = {}

    def fake_post(url: str, **kwargs: object) -> httpx.Response:
        captured["url"] = url
        captured.update(kwargs)
        return httpx.Response(
            200,
            json={"success": True, "message_ids": ["message-id"]},
            request=httpx.Request("POST", url),
        )

    monkeypatch.setattr("app.integrations.mailtrap_api_mailer.httpx.post", fake_post)

    _mailer().send_email_verification(
        recipient_email="person@example.com",
        verification_token=SecretStr("verification-secret"),
    )

    assert captured["url"] == ("https://sandbox.api.mailtrap.io/api/send/4912297")
    headers = captured["headers"]
    assert isinstance(headers, dict)
    assert headers["Api-Token"] == "test-api-token"
    payload = captured["json"]
    assert isinstance(payload, dict)
    assert payload["from"] == {"email": "no-reply@example.com", "name": "Tarelino"}
    assert payload["subject"] == "Tarelino email verification link"
    assert "Tarelino" in str(payload["text"])
    assert "request a new link" in str(payload["text"])
    assert "If you did not" in str(payload["text"])
    assert payload["to"] == [{"email": "person@example.com"}]
    assert "verification-secret" in str(payload["text"])
    assert "test-api-token" not in str(payload)


def test_mailtrap_api_mailer_sends_verification_otp(
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> None:
    captured: dict[str, object] = {}

    def fake_post(url: str, **kwargs: object) -> httpx.Response:
        captured.update(kwargs)
        return httpx.Response(
            200,
            json={"success": True, "message_ids": ["message-id"]},
            request=httpx.Request("POST", url),
        )

    monkeypatch.setattr("app.integrations.mailtrap_api_mailer.httpx.post", fake_post)

    _mailer().send_email_verification_otp(
        recipient_email="person@example.com",
        verification_code=SecretStr("123456"),
        expires_at=datetime(2026, 9, 16, 14, 30, tzinfo=UTC),
    )

    payload = captured["json"]
    assert isinstance(payload, dict)
    assert payload["from"] == {"email": "no-reply@example.com", "name": "Tarelino"}
    assert payload["subject"] == "Tarelino email verification code"
    assert "https://" not in str(payload["text"])
    assert "Tarelino" in str(payload["text"])
    assert "request a new code" in str(payload["text"])
    assert "If you did not" in str(payload["text"])
    assert "123456" in str(payload["text"])
    assert "2026-09-16 14:30 UTC" in str(payload["text"])
    assert not caplog.records


def test_mailtrap_api_mailer_sends_password_reset_link(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    captured: dict[str, object] = {}

    def fake_post(url: str, **kwargs: object) -> httpx.Response:
        captured["url"] = url
        captured.update(kwargs)
        return httpx.Response(
            200,
            json={"success": True, "message_ids": ["message-id"]},
            request=httpx.Request("POST", url),
        )

    monkeypatch.setattr("app.integrations.mailtrap_api_mailer.httpx.post", fake_post)

    _mailer().send_password_reset(
        recipient_email="person@example.com",
        reset_token=SecretStr("password-reset-secret"),
    )

    assert captured["url"] == "https://sandbox.api.mailtrap.io/api/send/4912297"
    payload = captured["json"]
    assert isinstance(payload, dict)
    assert payload["from"] == {"email": "no-reply@example.com", "name": "Tarelino"}
    assert payload["subject"] == "Tarelino password reset link"
    assert "Tarelino" in str(payload["text"])
    assert "request a new link" in str(payload["text"])
    assert "If you did not" in str(payload["text"])
    assert payload["to"] == [{"email": "person@example.com"}]
    assert "password-reset-secret" in str(payload["text"])
    assert "https://staging.example.com/reset-password" in str(payload["text"])


def test_mailtrap_api_mailer_sends_password_reset_otp(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    captured: dict[str, object] = {}

    def fake_post(url: str, **kwargs: object) -> httpx.Response:
        captured.update(kwargs)
        return httpx.Response(
            200,
            json={"success": True, "message_ids": ["message-id"]},
            request=httpx.Request("POST", url),
        )

    monkeypatch.setattr("app.integrations.mailtrap_api_mailer.httpx.post", fake_post)

    _mailer().send_password_reset_otp(
        recipient_email="person@example.com",
        reset_code=SecretStr("654321"),
        expires_at=datetime(2026, 9, 16, 15, 30, tzinfo=UTC),
    )

    payload = captured["json"]
    assert isinstance(payload, dict)
    assert payload["from"] == {"email": "no-reply@example.com", "name": "Tarelino"}
    assert payload["subject"] == "Tarelino password reset code"
    assert "https://" not in str(payload["text"])
    assert "Tarelino" in str(payload["text"])
    assert "request a new code" in str(payload["text"])
    assert "If you did not" in str(payload["text"])
    assert "654321" in str(payload["text"])
    assert "2026-09-16 15:30 UTC" in str(payload["text"])


def test_mailtrap_api_mailer_rejects_naive_otp_expiration() -> None:
    with pytest.raises(ValueError, match="timezone-aware"):
        _mailer().send_email_verification_otp(
            recipient_email="person@example.com",
            verification_code=SecretStr("123456"),
            expires_at=datetime(2026, 9, 16, 14, 30),
        )


@pytest.mark.parametrize(
    ("method_name", "error_type", "secret_name"),
    [
        (
            "send_email_verification_otp",
            EmailVerificationOtpDeliveryError,
            "verification_code",
        ),
        (
            "send_password_reset_otp",
            PasswordResetOtpDeliveryError,
            "reset_code",
        ),
    ],
)
def test_mailtrap_api_mailer_maps_otp_delivery_errors(
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
    method_name: str,
    error_type: type[RuntimeError],
    secret_name: str,
) -> None:
    def fake_post(url: str, **kwargs: object) -> httpx.Response:
        del kwargs
        return httpx.Response(
            401,
            json={"success": False, "errors": ["person@example.com 123456"]},
            request=httpx.Request("POST", url),
        )

    monkeypatch.setattr("app.integrations.mailtrap_api_mailer.httpx.post", fake_post)
    method = getattr(_mailer(), method_name)

    with pytest.raises(error_type) as exc_info:
        method(
            recipient_email="person@example.com",
            **{
                secret_name: SecretStr("123456"),
                "expires_at": datetime(2026, 9, 16, 14, 30, tzinfo=UTC),
            },
        )

    assert "test-api-token" not in str(exc_info.value)
    assert caplog.messages == [
        f"Mailtrap delivery failed purpose={secret_name} category=provider_auth"
    ]
    assert caplog.records[0].exc_info is None


@pytest.mark.parametrize(
    ("status", "category"),
    [
        (429, "rate_limited"),
        (403, "provider_auth"),
        (503, "server_error"),
        (422, "http_error"),
        (202, "rejected"),
        (200, "invalid_response"),
        (None, "transport"),
        (None, "timeout"),
    ],
)
def test_mailtrap_failure_logs_only_safe_labels_without_retry(
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
    status: int | None,
    category: str,
) -> None:
    calls = 0

    def fake_post(url: str, **kwargs: object) -> httpx.Response:
        nonlocal calls
        calls += 1
        # A provider may echo the full URL, headers or message in its error.
        echo = f"{url} {kwargs}"
        if status is None:
            if category == "timeout":
                raise httpx.ReadTimeout(echo)
            raise httpx.ConnectError(echo)
        request = httpx.Request("POST", url)
        if status == 200:
            return httpx.Response(status, text=echo, request=request)
        return httpx.Response(
            status, json={"success": False, "errors": [echo]}, request=request
        )

    monkeypatch.setattr("app.integrations.mailtrap_api_mailer.httpx.post", fake_post)
    with pytest.raises(MailtrapApiDeliveryError) as exc_info:
        _mailer().send_email_verification(
            recipient_email="person@example.com",
            verification_token=SecretStr("verification-secret"),
        )

    assert calls == 1
    assert str(exc_info.value) == "Mailtrap API delivery failed"
    assert caplog.messages == [
        f"Mailtrap delivery failed purpose=verification_link category={category}"
    ]
    assert caplog.records[0].exc_info is None
