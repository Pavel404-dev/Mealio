"""Real persistence, including a transport disconnect *after* the ASGI response."""

import asyncio
from datetime import UTC, datetime, timedelta
from unittest.mock import Mock

import httpx
import pytest
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_email_verification_mailer
from app.core.config import get_settings
from app.core.security import verify_password
from app.main import app
from app.models.email_verification_token import EmailVerificationToken
from app.models.user import User
from app.repositories.email_verification_tokens import EmailVerificationTokensRepository
from app.repositories.users import UsersRepository

AUTH = "/api/v1/auth"
SIGNUP = f"{AUTH}/registration-requests"
RESEND = f"{AUTH}/email-verification/request"
CONFIRM = f"{AUTH}/email-verification/confirm"
ADDRESS = "recovery-trial@example.com"
PAYLOAD = {"email": ADDRESS, "password": "Freshly baked integration fixture 187"}
ACCEPTED = {
    "message": "If registration is possible, verification instructions will be sent."
}


@pytest.fixture
def mail(client):
    sender = Mock()
    app.dependency_overrides[get_email_verification_mailer] = lambda: sender
    return sender.send_email_verification


def assert_private(response: httpx.Response) -> None:
    assert response.status_code == 202
    assert response.json() == ACCEPTED
    assert response.headers["cache-control"] == "no-store"
    assert len(response.headers["registration-proof"]) == 128
    assert "location" not in response.headers
    assert "set-cookie" not in response.headers


def proof(mail) -> dict:
    return {"token": mail.call_args.kwargs["verification_token"].get_secret_value()}


class LostReply(httpx.ASGITransport):
    async def handle_async_request(self, request):
        response = await super().handle_async_request(request)
        await response.aread()
        await response.aclose()
        assert response.status_code == 202
        raise httpx.ReadError(
            "test transport disconnected after commit", request=request
        )


async def test_retry_after_lost_response_reuses_only_pending_account_and_link(
    client, db_session: AsyncSession, mail
):
    async with httpx.AsyncClient(
        transport=LostReply(app=app), base_url="http://testserver"
    ) as disconnected:
        with pytest.raises(httpx.ReadError):
            await disconnected.post(SIGNUP, json=PAYLOAD)

    assert mail.call_count == 1
    issued = proof(mail)
    # Fresh request/session, after the first HTTP response was discarded.
    retry = await client.post(SIGNUP, json=PAYLOAD)
    assert_private(retry)
    issued["registration_proof"] = retry.headers["Registration-Proof"]
    assert await db_session.scalar(select(func.count()).select_from(User)) == 1
    assert (
        await db_session.scalar(
            select(func.count()).select_from(EmailVerificationToken)
        )
        == 1
    )
    assert mail.call_count == 1
    assert (await client.post(CONFIRM, json=issued)).status_code == 204
    assert (await client.post(CONFIRM, json=issued)).status_code == 400
    other = {
        "email": f" {ADDRESS.upper()} ",
        "password": "Another synthetic fixture 076",
    }
    assert_private(await client.post(SIGNUP, json=other))
    assert mail.call_count == 1
    assert (await client.post(f"{AUTH}/login", json=other)).status_code == 401
    login = await client.post(f"{AUTH}/login", json=PAYLOAD)
    assert login.status_code == 200
    headers = {"Authorization": f"Bearer {login.json()['access_token']}"}
    assert (await client.get("/api/v1/recipes", headers=headers)).status_code == 200


async def test_simultaneous_submissions_race_at_insert_but_issue_one_link(
    client, db_session, mail, monkeypatch
):
    barrier = asyncio.Barrier(2)
    add = UsersRepository.add_registered

    async def together(self, **kwargs):
        await asyncio.wait_for(barrier.wait(), timeout=8)
        return await add(self, **kwargs)

    monkeypatch.setattr(UsersRepository, "add_registered", together)
    first, second = await asyncio.gather(
        client.post(SIGNUP, json=PAYLOAD),
        client.post(SIGNUP, json={**PAYLOAD, "email": ADDRESS.upper()}),
    )
    assert_private(first)
    assert_private(second)
    assert first.content == second.content
    assert first.headers["Registration-Proof"] != second.headers["Registration-Proof"]
    assert mail.call_count == 1
    user = (await db_session.scalars(select(User))).one()
    assert user.email_verification_required
    assert verify_password(PAYLOAD["password"], user.password_hash)
    assert (
        await db_session.scalars(select(EmailVerificationToken))
    ).one().user_id == user.id


async def test_failed_provider_manual_resend_expiry_and_new_link(
    client, db_session, mail, caplog
):
    mail.side_effect = RuntimeError(f"synthetic provider error for {ADDRESS}")
    signup = await client.post(SIGNUP, json=PAYLOAD)
    assert_private(signup)
    attempt = {"registration_proof": signup.headers["Registration-Proof"]}
    assert "verification_link_dispatch_failed" in caplog.text
    assert ADDRESS not in caplog.text
    original = {**proof(mail), **attempt}
    assert original["token"] not in caplog.text
    mail.side_effect = None
    assert_private(await client.post(SIGNUP, json=PAYLOAD))
    assert mail.call_count == 1
    assert (
        await client.post(RESEND, json={"email": ADDRESS, **attempt})
    ).status_code == 202
    expired = {**proof(mail), **attempt}
    assert (await client.post(CONFIRM, json=original)).status_code == 400
    await db_session.execute(
        update(EmailVerificationToken).values(
            expires_at=datetime.now(UTC) - timedelta(seconds=5)
        )
    )
    await db_session.commit()
    assert (await client.post(CONFIRM, json=expired)).status_code == 400
    assert (
        await client.post(RESEND, json={"email": ADDRESS, **attempt})
    ).status_code == 202
    assert mail.call_count == 3
    assert (
        await client.post(CONFIRM, json={**proof(mail), **attempt})
    ).status_code == 204


async def test_two_attempts_with_corrected_address_never_share_confirmation(
    client, db_session, mail
):
    typo = "typo-case@example.com"
    incorrect = await client.post(SIGNUP, json={**PAYLOAD, "email": typo})
    assert_private(incorrect)
    old = {**proof(mail), "registration_proof": incorrect.headers["Registration-Proof"]}
    corrected = await client.post(SIGNUP, json=PAYLOAD)
    assert_private(corrected)
    assert (await client.post(CONFIRM, json=old)).status_code == 204
    user = await db_session.scalar(select(User).where(User.email == ADDRESS))
    assert user.email_verification_required
    current = {
        **proof(mail),
        "registration_proof": corrected.headers["Registration-Proof"],
    }
    assert (await client.post(CONFIRM, json=current)).status_code == 204


async def test_signup_failure_rolls_back_user_and_does_not_deliver(
    client, db_session, mail, monkeypatch
):
    def fail(*args, **kwargs):
        raise RuntimeError("synthetic failure before commit")

    monkeypatch.setattr(EmailVerificationTokensRepository, "add", fail)
    with pytest.raises(RuntimeError, match="synthetic failure"):
        await client.post(SIGNUP, json=PAYLOAD)
    assert await db_session.scalar(select(User.id)) is None
    mail.assert_not_called()


async def test_new_and_legacy_signup_share_limits_and_retirement_is_explicit(
    client, mail, monkeypatch
):
    assert_private(await client.post(SIGNUP, json=PAYLOAD))
    assert (await client.post(f"{AUTH}/register", json=PAYLOAD)).status_code == 409
    assert_private(await client.post(SIGNUP, json=PAYLOAD))
    limited = await client.post(SIGNUP, json=PAYLOAD)
    assert limited.status_code == 429
    assert int(limited.headers["retry-after"]) >= 1
    monkeypatch.setattr(get_settings(), "legacy_registration_enabled", False)
    for email in (ADDRESS, "unused@example.com"):
        retired = await client.post(
            f"{AUTH}/register", json={**PAYLOAD, "email": email}
        )
        assert retired.status_code == 410
        assert retired.json() == {"detail": "registration_client_update_required"}
    assert mail.call_count == 1


@pytest.mark.parametrize(
    ("sandbox", "legacy", "headers"),
    [
        (True, False, {}),
        (True, True, {"Registration-Protocol": "unknown"}),
        (False, False, {"Registration-Protocol": "proof-v1"}),
        (False, True, {"Registration-Protocol": "proof-v1"}),
    ],
)
async def test_transition_build_never_downgrades_or_enables_public_signup(
    client, db_session, mail, monkeypatch, sandbox, legacy, headers
):
    monkeypatch.setattr(get_settings(), "mailtrap_code_only_signup", sandbox)
    monkeypatch.setattr(get_settings(), "legacy_registration_enabled", legacy)
    response = await client.post(f"{AUTH}/register", headers=headers, json=PAYLOAD)
    assert response.status_code == 410
    assert response.json() == {"detail": "registration_client_update_required"}
    assert await db_session.scalar(select(User.id)) is None
    mail.assert_not_called()
