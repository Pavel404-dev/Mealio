import asyncio
from datetime import UTC, datetime

import httpx
import pytest
from httpx import AsyncClient
from pydantic import SecretStr
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import (
    get_email_verification_mailer,
    get_email_verification_otp_mailer,
)
from app.core.config import get_settings
from app.main import app
from app.models.email_otp_challenge import EmailOtpChallenge, EmailOtpPurpose
from app.models.email_verification_token import EmailVerificationToken
from app.models.user import User

REGISTER_URL = "/api/v1/auth/register"
REGISTRATION_REQUESTS_URL = "/api/v1/auth/registration-requests"
OTP_REQUEST_URL = "/api/v1/auth/email-verification/otp/request"
GENERIC_MESSAGE = (
    "If verification is needed for that email, a verification code has been sent."
)
PASSWORD = "Mealio-password-123"


class FakeEmailVerificationOtpMailer:
    def __init__(self) -> None:
        self.calls: list[tuple[str, str, datetime]] = []

    def send_email_verification_otp(
        self,
        *,
        recipient_email: str,
        verification_code: SecretStr,
        issued_at: datetime,
        expires_at: datetime,
    ) -> None:
        self.calls.append(
            (
                recipient_email,
                verification_code.get_secret_value(),
                expires_at,
            )
        )


def _use_fake_mailer(mailer: FakeEmailVerificationOtpMailer) -> None:
    app.dependency_overrides[get_email_verification_otp_mailer] = lambda: mailer


async def _register_user(client: AsyncClient, *, email: str) -> dict:
    response = await client.post(
        REGISTER_URL,
        json={
            "email": email,
            "full_name": "OTP Request User",
            "password": PASSWORD,
        },
    )
    assert response.status_code == 201
    return response.json()


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("signup_url", "headers"),
    [
        (REGISTER_URL, {}),
        (REGISTRATION_REQUESTS_URL, {}),
        (REGISTER_URL, {"Registration-Protocol": "proof-v1"}),
    ],
)
async def test_sandbox_signup_only_sends_one_code_on_explicit_parallel_requests(
    client: AsyncClient,
    db_session: AsyncSession,
    monkeypatch: pytest.MonkeyPatch,
    signup_url: str,
    headers: dict[str, str],
) -> None:
    # Use the real dependency wiring and mail templates. Intercept only the
    # external HTTP call so even an accidental link delivery fails this test.
    settings = get_settings()
    legacy = signup_url == REGISTER_URL and not headers
    monkeypatch.setattr(settings, "legacy_registration_enabled", legacy)
    monkeypatch.setattr(settings, "mailtrap_code_only_signup", True)
    monkeypatch.setattr(settings, "mailtrap_api_token", SecretStr("test-only"))
    monkeypatch.setattr(settings, "mailtrap_sandbox_id", 1)
    monkeypatch.setattr(settings, "smtp_from_email", "sender@example.com")
    monkeypatch.setattr(
        settings, "email_verification_url_base", "https://example.com/verify"
    )
    app.dependency_overrides.pop(get_email_verification_mailer)
    app.dependency_overrides.pop(get_email_verification_otp_mailer)
    messages = []

    def intercept(url: str, **kwargs: object) -> httpx.Response:
        messages.append(kwargs["json"])
        return httpx.Response(
            200, json={"success": True}, request=httpx.Request("POST", url)
        )

    monkeypatch.setattr("app.integrations.mailtrap_api_mailer.httpx.post", intercept)
    email = "single-code@example.com"
    signup = {"email": email, "password": PASSWORD}
    first = await client.post(signup_url, headers=headers, json=signup)
    duplicate = await client.post(signup_url, headers=headers, json=signup)
    if legacy:
        assert first.status_code == 201
        assert first.json()["email_verified"] is False
        assert duplicate.status_code == 409
    else:
        assert first.status_code == duplicate.status_code == 202
        assert first.headers["Cache-Control"] == "no-store"
        assert (
            first.headers["Registration-Proof"]
            != duplicate.headers["Registration-Proof"]
        )
        assert (
            first.json()
            == duplicate.json()
            == {
                "message": "Request a code to verify your email or sign in to an existing account."
            }
        )
    assert messages == []
    user = (await db_session.scalars(select(User))).one()
    assert user.email_verified_at is None
    assert user.email_verification_required is (not legacy)
    assert await db_session.scalar(select(func.count(EmailVerificationToken.id))) == 0
    assert await db_session.scalar(select(func.count(EmailOtpChallenge.id))) == 0

    attempt = (
        {} if legacy else {"registration_proof": first.headers["Registration-Proof"]}
    )
    results = await asyncio.gather(
        client.post(OTP_REQUEST_URL, json={"email": email, **attempt}),
        client.post(OTP_REQUEST_URL, json={"email": email.upper(), **attempt}),
    )
    retry = await client.post(OTP_REQUEST_URL, json={"email": email, **attempt})
    for response in [*results, retry]:
        assert response.status_code == 202
        assert response.headers["Retry-After"] == str(
            settings.email_otp_resend_cooldown_seconds
        )
        assert response.json() == {"message": GENERIC_MESSAGE}
    assert len(messages) == 1
    assert await db_session.scalar(select(func.count(EmailOtpChallenge.id))) == 1
    assert messages[0]["subject"] == "Tarelino email verification code"
    assert messages[0]["to"] == [{"email": email}]
    assert "https://" not in messages[0]["text"]
    code = messages[0]["text"].split("\n\n")[1]
    confirm_url = "/api/v1/auth/email-verification/otp/confirm"
    payload = {"email": email, "code": code, **attempt}
    assert (await client.post(confirm_url, json=payload)).status_code == 204
    assert (await client.post(confirm_url, json=payload)).status_code == 400
    await db_session.refresh(user)
    assert user.email_verified_at is not None
    assert not user.email_verification_required
    assert len(messages) == 1


@pytest.mark.asyncio
async def test_otp_request_has_same_contract_for_all_account_states(
    client: AsyncClient,
    db_session: AsyncSession,
    caplog: pytest.LogCaptureFixture,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(get_settings(), "email_otp_resend_cooldown_seconds", 37)
    mailer = FakeEmailVerificationOtpMailer()
    _use_fake_mailer(mailer)
    await _register_user(client, email="otp-request@example.com")

    unverified_response = await client.post(
        OTP_REQUEST_URL,
        json={"email": "  OTP-REQUEST@EXAMPLE.COM  "},
    )

    assert unverified_response.status_code == 202
    assert unverified_response.json() == {"message": GENERIC_MESSAGE}
    assert len(mailer.calls) == 1

    recipient, raw_code, expires_at = mailer.calls[0]
    assert recipient == "otp-request@example.com"
    assert len(raw_code) == 6
    assert raw_code.isascii()
    assert raw_code.isdigit()
    assert expires_at > datetime.now(UTC)
    assert raw_code not in unverified_response.text
    assert raw_code not in caplog.text

    async with db_session.begin():
        challenge_result = await db_session.execute(
            select(EmailOtpChallenge).where(
                EmailOtpChallenge.target_email == "otp-request@example.com"
            )
        )
        challenge = challenge_result.scalar_one()
        user_result = await db_session.execute(
            select(User).where(User.email == "otp-request@example.com")
        )
        user = user_result.scalar_one()
        user.email_verified_at = datetime.now(UTC)

    assert challenge.purpose is EmailOtpPurpose.EMAIL_VERIFICATION
    assert challenge.code_digest != raw_code
    assert raw_code not in challenge.code_digest

    verified_response = await client.post(
        OTP_REQUEST_URL,
        json={"email": "otp-request@example.com"},
    )
    unknown_response = await client.post(
        OTP_REQUEST_URL,
        json={"email": "unknown-otp@example.com"},
    )

    assert verified_response.status_code == 202
    assert unknown_response.status_code == 202
    assert verified_response.json() == unknown_response.json()
    assert verified_response.json() == unverified_response.json()
    for response in (unverified_response, verified_response, unknown_response):
        assert response.headers["Retry-After"] == "37"
    assert len(mailer.calls) == 1

    challenge_count = await db_session.scalar(select(func.count(EmailOtpChallenge.id)))
    assert challenge_count == 1


@pytest.mark.asyncio
async def test_otp_request_cooldown_keeps_generic_response_and_skips_delivery(
    client: AsyncClient,
) -> None:
    mailer = FakeEmailVerificationOtpMailer()
    _use_fake_mailer(mailer)
    await _register_user(client, email="otp-cooldown-api@example.com")

    first = await client.post(
        OTP_REQUEST_URL,
        json={"email": "otp-cooldown-api@example.com"},
    )
    second = await client.post(
        OTP_REQUEST_URL,
        json={"email": "otp-cooldown-api@example.com"},
    )

    assert first.status_code == 202
    assert second.status_code == 202
    assert first.json() == second.json() == {"message": GENERIC_MESSAGE}
    assert (
        first.headers["Retry-After"]
        == second.headers["Retry-After"]
        == str(get_settings().email_otp_resend_cooldown_seconds)
    )
    assert len(mailer.calls) == 1


@pytest.mark.asyncio
@pytest.mark.parametrize(
    "payload",
    [
        {},
        {"email": None},
        {"email": ""},
        {"email": "not-an-email"},
    ],
)
async def test_otp_request_rejects_invalid_payload(
    client: AsyncClient,
    payload: dict[str, object],
) -> None:
    mailer = FakeEmailVerificationOtpMailer()
    _use_fake_mailer(mailer)

    response = await client.post(OTP_REQUEST_URL, json=payload)

    assert response.status_code == 422
    assert mailer.calls == []
