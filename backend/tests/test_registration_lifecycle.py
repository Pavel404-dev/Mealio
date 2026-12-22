"""Exercise registration proofs through real HTTP transactions and PostgreSQL."""

import asyncio
import re
from datetime import UTC, datetime, timedelta
from unittest.mock import Mock

import pytest
from sqlalchemy import select, update

from app.api.deps import (
    get_email_verification_mailer,
    get_email_verification_otp_mailer,
    get_password_reset_mailer,
    get_password_reset_otp_mailer,
)
from app.main import app
from app.models.email_otp_challenge import EmailOtpChallenge
from app.models.email_verification_token import EmailVerificationToken
from app.models.user import User
from app.repositories.email_verification_tokens import EmailVerificationTokensRepository
from app.repositories.users import UsersRepository

AUTH = "/api/v1/auth"
SIGNUP = f"{AUTH}/registration-requests"
LINK = f"{AUTH}/email-verification"
OTP = f"{LINK}/otp"
ME = f"{AUTH}/me"
HEADER = "Registration-Proof"
ADDRESS = "trial-alpha@example.com"
ACCOUNT = {"email": ADDRESS, "password": "Synthetic registration fixture 101"}
OTHER_PASSWORD = "Another synthetic fixture 202"


@pytest.fixture
def mail(client, monkeypatch):
    sender = Mock()
    app.dependency_overrides[get_email_verification_mailer] = lambda: sender
    app.dependency_overrides[get_email_verification_otp_mailer] = lambda: sender
    # Distinct synthetic codes keep cross-mailbox / expired-attempt checks deterministic.
    codes = iter(("001234", "005678", "009876"))
    monkeypatch.setattr(
        "app.services.email_otp_challenges.generate_email_otp_code", codes.__next__
    )
    return sender


def _proof(response):
    value = response.headers[HEADER]
    assert response.headers["Cache-Control"] == "no-store"
    assert re.fullmatch(r"[a-f0-9]{128}", value)
    assert value not in response.text
    assert (
        not {"registration_proof", "registration_secret", "registration_expires_at"}
        & response.json().keys()
    )
    return value


async def _signup(client, **changes):
    response = await client.post(SIGNUP, json={**ACCOUNT, **changes})
    assert response.status_code == 202
    assert response.json() == {
        "message": "If registration is possible, verification instructions will be sent."
    }
    return _proof(response)


def _link(mail):
    return mail.send_email_verification.call_args.kwargs[
        "verification_token"
    ].get_secret_value()


def _code(mail):
    return mail.send_email_verification_otp.call_args.kwargs[
        "verification_code"
    ].get_secret_value()


async def _session(client):
    login = await client.post(f"{AUTH}/login", json=ACCOUNT)
    assert login.status_code == 200
    tokens = login.json()
    return {"Authorization": f"Bearer {tokens['access_token']}"}, {
        "refresh_token": tokens["refresh_token"]
    }


async def _expire(db_session):
    previous_id = await db_session.scalar(
        update(User)
        .where(User.email == ADDRESS)
        .values(registration_expires_at=datetime.now(UTC) - timedelta(seconds=1))
        .returning(User.id)
    )
    await db_session.commit()
    return previous_id


@pytest.mark.parametrize("channel", [LINK, OTP], ids=["link", "code"])
async def test_pending_requires_matching_proof_for_delivery_and_activation(
    client, db_session, mail, channel, caplog
):
    original = await _signup(client)
    expiry = select(User.registration_expires_at).where(User.email == ADDRESS)
    deadline = await db_session.scalar(expiry)
    assert deadline > datetime.now(UTC)
    unrelated = await _signup(client, password=OTHER_PASSWORD)
    recovered = await _signup(client, email=ADDRESS.upper())
    assert await db_session.scalar(expiry) == deadline
    assert mail.send_email_verification.call_count == 1
    other_email = "separate-attempt@example.com"
    foreign = await _signup(client, email=other_email)
    assert len({original, unrelated, recovered, foreign}) == 4
    other_link = _link(mail)

    address = {"email": ADDRESS}
    request = f"{channel}/request"
    confirm = f"{channel}/confirm"
    missing = await client.post(request, json=address)
    wrong = await client.post(
        request, json={**address, "registration_proof": unrelated}
    )
    assert mail.send_email_verification.call_count == 2
    mail.send_email_verification_otp.assert_not_called()
    valid = await client.post(request, json={**address, "registration_proof": original})
    assert missing.status_code == wrong.status_code == valid.status_code == 202
    assert missing.content == wrong.content == valid.content
    assert (
        missing.headers.get("Retry-After")
        == wrong.headers.get("Retry-After")
        == valid.headers.get("Retry-After")
    )

    if channel == OTP:
        assert mail.send_email_verification_otp.call_count == 1
        credential = {**address, "code": _code(mail)}
        await client.post(
            request, json={"email": other_email, "registration_proof": foreign}
        )
        assert mail.send_email_verification_otp.call_count == 2
        other_credential = {**address, "code": _code(mail)}
    else:
        assert mail.send_email_verification.call_count == 3
        credential = {"token": _link(mail)}
        other_credential = {"token": other_link}

    tampered = original[:-1] + ("1" if original[-1] == "0" else "0")
    for candidate in (None, unrelated, foreign, tampered):
        fields = {} if candidate is None else {"registration_proof": candidate}
        response = await client.post(confirm, json={**credential, **fields})
        assert response.status_code == 400
        assert HEADER not in response.headers
    if channel == OTP:
        rejected = await client.post(
            confirm, json={**other_credential, "registration_proof": unrelated}
        )
        assert rejected.status_code == 400
        state = await db_session.execute(
            select(EmailOtpChallenge.failed_attempts, EmailOtpChallenge.used_at).where(
                EmailOtpChallenge.target_email == ADDRESS
            )
        )
        assert state.one() == (0, None)

    mismatched = await client.post(
        confirm, json={**other_credential, "registration_proof": recovered}
    )
    assert mismatched.status_code == 400
    payload = {**credential, "registration_proof": recovered}
    assert (await client.post(confirm, json=payload)).status_code == 204
    assert (await client.post(confirm, json=payload)).status_code == 400
    assert await db_session.scalar(expiry) is None
    assert not any(
        value in caplog.text
        for value in (
            original,
            unrelated,
            recovered,
            foreign,
            tampered,
            ACCOUNT["password"],
            *credential.values(),
        )
    )


@pytest.mark.parametrize("enrolled", [False, True], ids=["legacy", "pre-migration"])
async def test_existing_unverified_users_without_a_deadline_are_never_replaced(
    client, db_session, mail, enrolled
):
    created = await client.post(f"{AUTH}/register", json=ACCOUNT)
    assert created.status_code == 201
    await db_session.execute(
        update(User)
        .where(User.email == ADDRESS)
        .values(
            require_verified_email=enrolled,
            created_at=datetime.now(UTC) - timedelta(days=365),
        )
    )
    await db_session.commit()
    await _signup(client, password=OTHER_PASSWORD)
    mail.send_email_verification.assert_called_once()
    headers, _ = await _session(client)
    me = await client.get(ME, headers=headers)
    assert me.json()["id"] == created.json()["id"]
    assert me.json()["email_verification_required"] is enrolled
    assert HEADER not in me.headers
    legacy = await client.post(
        f"{LINK}/confirm", json={"token": _link(mail), "registration_proof": "b" * 128}
    )
    assert legacy.status_code == 204
    assert "Registration-Consumed" not in legacy.headers


async def test_cold_login_recovers_proof_only_while_pending(client, db_session, mail):
    await _signup(client)
    headers, _ = await _session(client)
    me = await client.get(ME, headers=headers)
    assert me.status_code == 200
    assert me.json()["email_verification_required"] is True
    proof = _proof(me)
    confirmed = await client.post(
        f"{LINK}/confirm", json={"token": _link(mail), "registration_proof": proof}
    )
    assert confirmed.status_code == 204
    assert confirmed.headers["Registration-Consumed"] == "1"
    active = await client.get(ME, headers=headers)
    assert active.json()["email_verified"] is True
    assert HEADER not in active.headers
    await _signup(client, password=OTHER_PASSWORD)
    mail.send_email_verification.assert_called_once()

    changed = {"email": "new-verified-address@example.com"}
    assert (await client.patch(ME, headers=headers, json=changed)).status_code == 200
    await _signup(client, **changed, password=OTHER_PASSWORD)
    mail.send_email_verification.assert_called_once()
    me_changed = await client.get(ME, headers=headers)
    assert HEADER not in me_changed.headers
    assert me_changed.json()["email_verification_required"] is True
    assert await db_session.scalar(select(User.registration_expires_at)) is None
    assert (await client.post(f"{LINK}/request", json=changed)).status_code == 202
    assert mail.send_email_verification.call_count == 2
    assert (
        await client.post(f"{LINK}/confirm", json={"token": _link(mail)})
    ).status_code == 204
    assert (
        await client.post(
            f"{AUTH}/login", json={**changed, "password": ACCOUNT["password"]}
        )
    ).status_code == 200


async def test_parallel_replacement_of_expired_attempt_isolates_all_credentials(
    client, db_session, mail
):
    previous = await _signup(client)
    old_link = _link(mail)
    old_headers, old_refresh = await _session(client)
    request = {"email": ADDRESS, "registration_proof": previous}
    assert (await client.post(f"{OTP}/request", json=request)).status_code == 202
    old_code = _code(mail)
    old_id = await _expire(db_session)
    original_created = await db_session.scalar(select(User.created_at))
    assert (await client.post(f"{AUTH}/refresh", json=old_refresh)).status_code == 401
    assert (await client.post(f"{AUTH}/login", json=ACCOUNT)).status_code == 401
    assert (await client.get(ME, headers=old_headers)).status_code == 401
    assert (
        await client.post(
            f"{LINK}/confirm", json={"token": old_link, "registration_proof": previous}
        )
    ).status_code == 400
    assert (
        await client.post(f"{OTP}/confirm", json={**request, "code": old_code})
    ).status_code == 400

    passwords = [OTHER_PASSWORD, "Concurrent synthetic fixture 303"]
    proofs = await asyncio.gather(*(_signup(client, password=p) for p in passwords))
    assert len({previous, *proofs}) == 3
    assert mail.send_email_verification.call_count == 2
    current_id = (
        await db_session.scalars(select(User.id).where(User.email == ADDRESS))
    ).one()
    assert current_id != old_id
    assert await db_session.scalar(select(User.created_at)) > original_created
    assert (await client.get(ME, headers=old_headers)).status_code == 401
    assert (await client.post(f"{AUTH}/refresh", json=old_refresh)).status_code == 401
    assert (await client.post(f"{AUTH}/login", json=ACCOUNT)).status_code == 401
    logins = [
        await client.post(f"{AUTH}/login", json={**ACCOUNT, "password": password})
        for password in passwords
    ]
    statuses = [result.status_code for result in logins]
    assert sorted(statuses) == [200, 401]
    winner = proofs[statuses.index(200)]
    loser = proofs[statuses.index(401)]
    for token, proof in (
        (old_link, winner),
        (_link(mail), previous),
        (_link(mail), loser),
    ):
        denied = await client.post(
            f"{LINK}/confirm", json={"token": token, "registration_proof": proof}
        )
        assert denied.status_code == 400

    fresh = {"email": ADDRESS, "registration_proof": winner}
    assert (await client.post(f"{OTP}/request", json=fresh)).status_code == 202
    assert mail.send_email_verification_otp.call_count == 2
    new_code = _code(mail)
    for code, proof in ((old_code, winner), (new_code, previous), (new_code, loser)):
        denied = await client.post(
            f"{OTP}/confirm",
            json={"email": ADDRESS, "code": code, "registration_proof": proof},
        )
        assert denied.status_code == 400
    assert (
        await client.post(f"{OTP}/confirm", json={**fresh, "code": new_code})
    ).status_code == 204
    assert (await client.get(ME, headers=old_headers)).status_code == 401


async def test_failed_replacement_preserves_expired_row_and_delivery_state(
    client, db_session, mail, monkeypatch
):
    await _signup(client)
    old_id = await _expire(db_session)

    def fail(*args, **kwargs):
        raise RuntimeError("synthetic delivery record failure")

    with monkeypatch.context() as patch:
        patch.setattr(EmailVerificationTokensRepository, "add", fail)
        with pytest.raises(RuntimeError, match="synthetic delivery record failure"):
            await _signup(client, password=OTHER_PASSWORD)
    mail.send_email_verification.assert_called_once()
    assert (await db_session.scalars(select(User.id))).one() == old_id
    assert (
        await db_session.scalars(select(EmailVerificationToken.user_id))
    ).one() == old_id
    await _signup(client, password=OTHER_PASSWORD)
    assert mail.send_email_verification.call_count == 2


@pytest.mark.parametrize("channel", [LINK, OTP], ids=["link", "code"])
async def test_activation_rollback_keeps_proof_and_credential_usable(
    client, db_session, mail, channel, monkeypatch
):
    proof = await _signup(client)
    payload = {"registration_proof": proof}
    if channel == OTP:
        payload["email"] = ADDRESS
        assert (await client.post(f"{OTP}/request", json=payload)).status_code == 202
        payload["code"] = _code(mail)
    else:
        payload["token"] = _link(mail)

    activate = UsersRepository.set_email_verified_at

    def fail(*args, **kwargs):
        activate(*args, **kwargs)
        raise RuntimeError("synthetic activation failure")

    confirm = f"{channel}/confirm"
    with monkeypatch.context() as patch:
        patch.setattr(UsersRepository, "set_email_verified_at", fail)
        with pytest.raises(RuntimeError, match="synthetic activation failure"):
            await client.post(confirm, json=payload)
    assert await db_session.scalar(select(User.registration_expires_at)) is not None
    assert await db_session.scalar(select(User.email_verified_at)) is None
    assert (await client.post(confirm, json=payload)).status_code == 204


@pytest.mark.parametrize("channel", ["link", "code"])
async def test_mailbox_reset_replaces_pending_credentials_but_still_requires_verification(
    client, mail, channel
):
    """The owner can recover immediately even if somebody else chose the first password."""
    app.dependency_overrides[get_password_reset_mailer] = lambda: mail
    app.dependency_overrides[get_password_reset_otp_mailer] = lambda: mail
    old_proof = await _signup(client, full_name="Untrusted name")
    old_token = _link(mail)
    old_headers, old_refresh = await _session(client)
    address = {"email": ADDRESS}
    reset = f"{AUTH}/password-reset" + ("/otp" if channel == "code" else "")
    assert (await client.post(f"{reset}/request", json=address)).status_code == 202
    if channel == "code":
        code = mail.send_password_reset_otp.call_args.kwargs["reset_code"]
        credential = {**address, "code": code.get_secret_value()}
    else:
        token = mail.send_password_reset.call_args.kwargs["reset_token"]
        credential = {"token": token.get_secret_value()}

    payload = {**credential, "new_password": OTHER_PASSWORD}
    assert (await client.post(f"{reset}/confirm", json=payload)).status_code == 204
    assert (await client.post(f"{reset}/confirm", json=payload)).status_code == 400
    assert (await client.get(ME, headers=old_headers)).status_code == 401
    assert (await client.post(f"{AUTH}/refresh", json=old_refresh)).status_code == 401
    assert (await client.post(f"{AUTH}/login", json=ACCOUNT)).status_code == 401
    assert (
        await client.post(
            f"{LINK}/confirm",
            json={"token": old_token, "registration_proof": old_proof},
        )
    ).status_code == 400

    new = await client.post(
        f"{AUTH}/login", json={**address, "password": OTHER_PASSWORD}
    )
    assert new.status_code == 200
    headers = {"Authorization": f"Bearer {new.json()['access_token']}"}
    profile = await client.get(ME, headers=headers)
    assert profile.json()["full_name"] is None
    assert profile.json()["email_verification_required"] is True
    assert (await client.get("/api/v1/recipes", headers=headers)).status_code == 403
    proof = _proof(profile)
    assert (
        await client.post(
            f"{LINK}/request", json={**address, "registration_proof": proof}
        )
    ).status_code == 202
    assert (
        await client.post(
            f"{LINK}/confirm",
            json={"token": _link(mail), "registration_proof": old_proof},
        )
    ).status_code == 400
    assert (
        await client.post(
            f"{LINK}/confirm", json={"token": _link(mail), "registration_proof": proof}
        )
    ).status_code == 204
    assert (await client.get("/api/v1/recipes", headers=headers)).status_code == 200
    assert (await client.get("/api/v1/recipes", headers=old_headers)).status_code == 401


async def test_last_minute_mail_and_challenges_share_the_registration_deadline(
    client, db_session, mail
):
    app.dependency_overrides[get_password_reset_otp_mailer] = lambda: mail
    proof = await _signup(client)
    deadline = datetime.now(UTC) + timedelta(seconds=45)
    await db_session.execute(update(User).values(registration_expires_at=deadline))
    await db_session.commit()
    payload = {"email": ADDRESS, "registration_proof": proof}
    assert (await client.post(f"{OTP}/request", json=payload)).status_code == 202
    assert (
        await client.post(f"{AUTH}/password-reset/otp/request", json={"email": ADDRESS})
    ).status_code == 202
    for sent in (mail.send_email_verification_otp, mail.send_password_reset_otp):
        assert sent.call_args.kwargs["expires_at"] == deadline
    assert list(await db_session.scalars(select(EmailOtpChallenge.expires_at))) == [
        deadline,
        deadline,
    ]
    assert (await client.post(f"{LINK}/request", json=payload)).status_code == 202
    latest = select(EmailVerificationToken.expires_at).where(
        EmailVerificationToken.revoked_at.is_(None)
    )
    assert await db_session.scalar(latest) == deadline
