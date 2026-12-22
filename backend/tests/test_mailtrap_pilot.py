"""Real FastAPI and transaction boundaries. Replace only the HTTPS call."""

import asyncio
from datetime import UTC, datetime, timedelta

import httpx
import pytest
from pydantic import SecretStr
from sqlalchemy import func, select, update

from app.api.deps import (
    get_email_verification_mailer,
    get_email_verification_otp_mailer,
    get_password_reset_otp_mailer,
)
from app.core.config import get_settings
from app.integrations.email_verification_otp_mailer import (
    EmailVerificationOtpDeliveryError,
)
from app.integrations.tarelino_mail import mail_locale
from app.main import app
from app.models.email_otp_challenge import EmailOtpChallenge
from app.models.email_verification_token import EmailVerificationToken
from app.models.password_reset_token import PasswordResetToken
from app.models.user import User

AUTH = "/api/v1/auth"
VERIFY = f"{AUTH}/email-verification"
RESET = f"{AUTH}/password-reset"
ADDRESS = "pilot+1@example.com"
OTHER = "pilot@example.com"
PASSWORD = "Synthetic pilot password 42"
NEW_PASSWORD = "Another synthetic password 10"


@pytest.fixture
def outbox(client, monkeypatch):
    settings = get_settings()
    for name, value in {
        "legacy_registration_enabled": False,
        "mailtrap_code_only_signup": True,
        "mailtrap_live_otp_enabled": True,
        "email_otp_expire_minutes": 10,
        "mailtrap_live_api_token": SecretStr("test-live-only"),
        "mailtrap_live_recipients": SecretStr(ADDRESS),
        "mailtrap_api_token": SecretStr("test-sandbox-only"),
        "mailtrap_sandbox_id": 1,
        "smtp_from_email": "sender@example.com",
        "email_verification_url_base": "https://example.com/verify",
        "password_reset_url_base": "https://example.com/reset",
    }.items():
        monkeypatch.setattr(settings, name, value)
    for dependency in (
        get_email_verification_mailer,
        get_email_verification_otp_mailer,
        get_password_reset_otp_mailer,
    ):
        app.dependency_overrides.pop(dependency)

    calls = []

    def intercept(url, **kwargs):
        calls.append((url, kwargs))
        return httpx.Response(
            200, json={"success": True}, request=httpx.Request("POST", url)
        )

    monkeypatch.setattr(httpx, "post", intercept)
    return calls


async def signup(client, email=ADDRESS):
    result = await client.post(
        f"{AUTH}/register",
        headers={"Registration-Protocol": "proof-v1"},
        json={"email": email, "password": PASSWORD},
    )
    assert result.status_code == 202
    return {"email": email, "registration_proof": result.headers["Registration-Proof"]}


@pytest.mark.parametrize(
    ("header", "language"),
    [
        (None, "ru"),
        ("en-US", "en"),
        ("uk-UA, sk", "uk"),
        ("de,EN;q=0.1,sk-SK;q=0.9", "sk"),
        ("uk;q=0,sk;q=nan", "ru"),
        ("<script>", "ru"),
        ("fr, *", "ru"),
    ],
)
def test_language_selection(header, language):
    assert mail_locale(header, "ru") == language


async def test_confirm_then_reset_with_parallel_requests(
    client, db_session, outbox, caplog
):
    pending = await signup(client)
    other = await signup(client, OTHER)
    assert not outbox
    assert (await db_session.scalars(select(User.email))).all() == [ADDRESS]
    for base, payload in [(VERIFY, pending), (RESET, {"email": ADDRESS})]:
        result = await client.post(f"{base}/request", json=payload)
        assert result.status_code == 202
        assert "request a six-digit code instead" in result.json()["message"]
    assert not outbox
    for model in (EmailVerificationToken, PasswordResetToken):
        assert await db_session.scalar(select(func.count()).select_from(model)) == 0

    for index, (base, payload, headers, language) in enumerate(
        [
            (VERIFY, pending, {"Accept-Language": "uk-UA"}, "uk"),
            (RESET, {"email": ADDRESS}, {}, "ru"),
        ],
        start=1,
    ):
        url = f"{base}/otp/request"
        results = await asyncio.gather(
            client.post(url, json=payload, headers=headers),
            client.post(url, json=payload, headers=headers),
        )
        blocked = await client.post(
            url, json=other if base == VERIFY else {"email": OTHER}
        )
        for result in results:
            assert result.status_code == blocked.status_code == 202
            assert result.json() == blocked.json()
            assert "sent" not in result.json()["message"]
            assert result.headers.get("Retry-After") == blocked.headers.get(
                "Retry-After"
            )
        assert len(outbox) == index
        target, call = outbox[-1]
        assert target == "https://send.api.mailtrap.io/api/send"
        assert call["headers"]["Authorization"] == "Bearer test-live-only"
        assert "Api-Token" not in call["headers"] and call["follow_redirects"] is False
        body = call["json"]
        assert body["from"] == {"name": "Tarelino", "email": "noreply@tarelino.app"}
        assert body["to"] == [{"email": ADDRESS}]
        assert f'lang="{language}"' in body["html"]
        duration = "10 хв" if language == "uk" else "10 мин"
        assert duration in body["html"] and duration in body["text"]
        assert "https://" not in body["text"]
        code = body["text"].split("\n\n")[1]
        assert len(code) == 6 and code.isdigit()
        assert code in body["html"]
        assert code not in caplog.text
        confirm = {**payload, "code": code}
        if base == RESET:
            confirm["new_password"] = NEW_PASSWORD
        for expected in [204, 400]:
            response = await client.post(f"{base}/otp/confirm", json=confirm)
            assert response.status_code == expected
        login = await client.post(
            f"{AUTH}/login",
            json={
                "email": ADDRESS,
                "password": NEW_PASSWORD if base == RESET else PASSWORD,
            },
        )
        assert login.status_code == 200
    assert ADDRESS not in caplog.text and "test-live-only" not in caplog.text


async def test_both_pilot_messages_honor_the_registration_deadline(
    client, db_session, outbox
):
    pending = await signup(client)
    deadline = datetime.now(UTC) + timedelta(seconds=45)
    await db_session.execute(update(User).values(registration_expires_at=deadline))
    await db_session.commit()
    for base, payload in [(VERIFY, pending), (RESET, {"email": ADDRESS})]:
        response = await client.post(f"{base}/otp/request", json=payload)
        assert response.status_code == 202
    challenges = (
        await db_session.scalars(
            select(EmailOtpChallenge).order_by(EmailOtpChallenge.last_sent_at)
        )
    ).all()
    assert len(challenges) == len(outbox) == 2
    for challenge, (_, call) in zip(challenges, outbox, strict=True):
        assert challenge.expires_at == deadline
        seconds = int((deadline - challenge.last_sent_at).total_seconds())
        expected = f"Код действует {seconds} с после запроса"
        for field in ("text", "html"):
            assert expected in call["json"][field]
            assert "UTC" not in call["json"][field]


async def test_pilot_cannot_move_a_profile_to_an_unreachable_email(client, outbox):
    pending = await signup(client)
    await client.post(f"{VERIFY}/otp/request", json=pending)
    code = outbox[0][1]["json"]["text"].split("\n\n")[1]
    verified = await client.post(
        f"{VERIFY}/otp/confirm", json={**pending, "code": code}
    )
    assert verified.status_code == 204
    login = await client.post(
        f"{AUTH}/login", json={"email": ADDRESS, "password": PASSWORD}
    )
    headers = {"Authorization": f"Bearer {login.json()['access_token']}"}
    url = f"{AUTH}/me"
    denied = await client.patch(url, headers=headers, json={"email": OTHER})
    assert denied.status_code == 403
    assert denied.json() == {"detail": "email_change_unavailable"}
    profile = await client.patch(
        url, headers=headers, json={"email": ADDRESS.upper(), "full_name": "Tester"}
    )
    assert profile.status_code == 200
    assert profile.json()["email"] == ADDRESS
    assert profile.json()["email_verified"]
    assert profile.json()["full_name"] == "Tester"
    assert len(outbox) == 1


async def test_old_sandbox_links_and_codes_cannot_activate_in_pilot(
    client, outbox, monkeypatch
):
    settings = get_settings()
    monkeypatch.setattr(settings, "mailtrap_live_otp_enabled", False)
    pending = await signup(client)
    for url, data in [
        (f"{VERIFY}/request", pending),
        (f"{RESET}/request", {"email": ADDRESS}),
        (f"{VERIFY}/otp/request", pending),
        (f"{RESET}/otp/request", {"email": ADDRESS}),
    ]:
        assert (await client.post(url, json=data)).status_code == 202
    assert len(outbox) == 4
    for url, call in outbox:
        assert url == "https://sandbox.api.mailtrap.io/api/send/1"
        assert "Authorization" not in call["headers"]
        assert call["headers"]["Api-Token"] == "test-sandbox-only"
    verification, reset, code, reset_code = [
        call["json"]["text"].split("\n\n")[1] for _, call in outbox
    ]
    monkeypatch.setattr(settings, "mailtrap_live_otp_enabled", True)
    for url, data in [
        (
            f"{VERIFY}/confirm",
            {
                "registration_proof": pending["registration_proof"],
                "token": verification.split("token=")[1],
            },
        ),
        (
            f"{RESET}/confirm",
            {"token": reset.split("token=")[1], "new_password": NEW_PASSWORD},
        ),
        (f"{VERIFY}/otp/confirm", {**pending, "code": code}),
        (
            f"{RESET}/otp/confirm",
            {"email": ADDRESS, "new_password": NEW_PASSWORD, "code": reset_code},
        ),
    ]:
        assert (await client.post(url, json=data)).status_code == 400
    assert len(outbox) == 4


async def test_removing_address_stops_issuance_and_consumption(
    client, db_session, outbox, monkeypatch
):
    pending = await signup(client)
    await client.post(f"{VERIFY}/otp/request", json=pending)
    code = outbox[0][1]["json"]["text"].split("\n\n")[1]
    monkeypatch.setattr(get_settings(), "mailtrap_live_recipients", SecretStr(OTHER))
    confirm = await client.post(f"{VERIFY}/otp/confirm", json={**pending, "code": code})
    assert confirm.status_code == 400
    result = await client.post(f"{RESET}/otp/request", json={"email": ADDRESS})
    assert result.status_code == 202 and len(outbox) == 1
    assert await db_session.scalar(select(func.count(EmailOtpChallenge.id))) == 1
    with pytest.raises(EmailVerificationOtpDeliveryError):
        get_email_verification_otp_mailer().send_email_verification_otp(
            recipient_email=ADDRESS,
            verification_code=SecretStr(code),
            issued_at=datetime.now(UTC),
            expires_at=datetime.now(UTC) + timedelta(minutes=10),
        )
    assert len(outbox) == 1


@pytest.mark.parametrize("failure", ["timeout", "redirect", "rejected"])
async def test_failure_is_private_and_never_uses_another_transport(
    client, outbox, monkeypatch, caplog, failure
):
    pending = await signup(client)
    codes = []

    def fail(url, **kwargs):
        outbox.append(url)
        codes.append(kwargs["json"]["text"].split("\n\n")[1])
        echo = f"{codes[-1]} {ADDRESS} test-live-only"
        if failure == "timeout":
            raise httpx.ReadTimeout(echo)
        return httpx.Response(
            307 if failure == "redirect" else 200,
            json={"success": False, "message": echo},
            request=httpx.Request("POST", url),
        )

    monkeypatch.setattr(httpx, "post", fail)
    for base, data in [(VERIFY, pending), (RESET, {"email": ADDRESS})]:
        response = await client.post(f"{base}/otp/request", json=data)
        assert response.status_code == 202
        assert ADDRESS not in response.text and codes[-1] not in response.text
    assert outbox == ["https://send.api.mailtrap.io/api/send"] * 2
    assert "reset_code_dispatch_failed" in caplog.text
    assert "verification_code_dispatch_failed" in caplog.text
    for sensitive in [*codes, ADDRESS, "test-live-only"]:
        assert sensitive not in caplog.text
