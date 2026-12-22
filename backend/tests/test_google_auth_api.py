"""Google verification is replaced at the network trust boundary only."""

import asyncio
from datetime import UTC, datetime, timedelta
from uuid import uuid4

import pytest
from pydantic import SecretStr
from sqlalchemy import func, select, update
from sqlalchemy.exc import DBAPIError

from app.core.config import get_settings
from app.core.security import hash_password
from app.integrations.google_identity import (
    GoogleIdentity,
    GoogleUnavailable,
    InvalidGoogleToken,
)
from app.models.auth_session import AuthSession
from app.models.google_auth import GoogleAccountLink, GoogleSignInChallenge
from app.models.user import User
from app.repositories.auth_sessions import AuthSessionsRepository
from app.services import google_auth
from tests import test_ingredient_portion_migration as migrations

migration_db = migrations.migration_db
AUTH = "/api/v1/auth"
GOOGLE = f"{AUTH}/google"
CHALLENGE = f"{GOOGLE}/challenge"
CONFIG = f"{GOOGLE}/config"
ADDRESS = "pilot@example.com"
OTHER = "other@example.com"
PASSWORD = "  Correct test password  "
WEB = "123456-web.apps.googleusercontent.com"
ANDROID = "123456-android.apps.googleusercontent.com"


@pytest.fixture
def pilot(monkeypatch):
    for name, value in {
        "google_web_client_id": WEB,
        "google_android_client_id": ANDROID,
        "legacy_registration_enabled": False,
        "mailtrap_live_otp_enabled": True,
        "mailtrap_code_only_signup": True,
        "mailtrap_live_recipients": SecretStr(f"{ADDRESS},{OTHER}"),
    }.items():
        monkeypatch.setattr(get_settings(), name, value)

    identities = {}

    async def verify(id_token, *, web_client_id, android_client_id):
        assert (web_client_id, android_client_id) == (WEB, ANDROID)
        if id_token == "test-provider-failure":
            raise GoogleUnavailable
        if id_token not in identities:
            raise InvalidGoogleToken
        return identities[id_token]

    monkeypatch.setattr(google_auth, "verify_google_id_token", verify)

    async def issue(client, *, email=ADDRESS, subject="test-id", nonce=None):
        if nonce is None:
            challenge = await client.post(CHALLENGE, json={})
            assert challenge.status_code == 200
            assert challenge.headers["Cache-Control"] == "no-store"
            nonce = challenge.json()["nonce"]
            assert len(nonce) == 43
        credential = f"synthetic-token-{len(identities)}"
        identities[credential] = GoogleIdentity(subject, email, nonce)
        return {"id_token": credential}

    return issue


async def _profile(client, response):
    assert response.status_code == 200
    assert response.headers["Cache-Control"] == "no-store"
    tokens = response.json()
    assert set(tokens) == {"access_token", "refresh_token", "token_type"}
    assert tokens["token_type"] == "bearer"
    me = await client.get(
        f"{AUTH}/me", headers={"Authorization": f"Bearer {tokens['access_token']}"}
    )
    assert me.status_code == 200
    assert me.json()["email_verified"] is True
    assert me.json()["email_verification_required"] is False
    assert "subject" not in me.text
    return me.json()


async def _counts(db):
    return [
        await db.scalar(select(func.count()).select_from(model))
        for model in (User, GoogleAccountLink, AuthSession, GoogleSignInChallenge)
    ]


async def test_google_is_off_by_default(client, monkeypatch):
    for setting in ("google_web_client_id", "google_android_client_id"):
        monkeypatch.setattr(get_settings(), setting, None)
    response = await client.get(CONFIG)
    assert response.status_code == 200
    assert response.json() == {"web_client_id": None}
    assert response.headers["Cache-Control"] == "no-store"
    assert (await client.post(CHALLENGE)).status_code == 503
    response = await client.post(GOOGLE, json={"id_token": "test-not-a-token"})
    assert response.status_code == 503


async def test_config_publishes_only_public_web_id_for_valid_pilot(
    client, pilot, monkeypatch
):
    assert (await client.get(CONFIG)).json() == {"web_client_id": WEB}
    for android in (None, "bad", WEB, "77-different.apps.googleusercontent.com"):
        monkeypatch.setattr(get_settings(), "google_android_client_id", android)
        assert (await client.get(CONFIG)).json() == {"web_client_id": None}
        assert (await client.post(CHALLENGE)).status_code == 503

    monkeypatch.setattr(get_settings(), "google_android_client_id", ANDROID)
    monkeypatch.setattr(get_settings(), "mailtrap_live_otp_enabled", False)
    assert (await client.get(CONFIG)).json() == {"web_client_id": None}
    assert (await client.post(CHALLENGE)).status_code == 503


async def test_new_account_refresh_and_replay(client, db_session, pilot):
    payload = await pilot(client)
    login = await client.post(GOOGLE, json=payload)
    profile = await _profile(client, login)
    assert profile["email"] == ADDRESS
    assert await _counts(db_session) == [1, 1, 1, 0]
    user = await db_session.scalar(select(User))
    assert user.require_verified_email
    assert user.password_hash.startswith("$argon2id$")
    replay = await client.post(GOOGLE, json=payload)
    assert replay.status_code == 401
    assert replay.json() == {"detail": "invalid_google_token"}
    refreshed = await client.post(
        f"{AUTH}/refresh", json={"refresh_token": login.json()["refresh_token"]}
    )
    assert refreshed.status_code == 200
    repeated = await client.post(GOOGLE, json=await pilot(client))
    assert (await _profile(client, repeated))["id"] == profile["id"]


async def test_verified_owner_proves_password_once_and_keeps_profile(
    client, db_session, pilot
):
    user = User(
        email=ADDRESS,
        full_name="Same owner",
        email_verified_at=datetime.now(UTC),
        password_hash=hash_password(PASSWORD),
    )
    db_session.add(user)
    await db_session.commit()

    payload = await pilot(client)
    first = await client.post(GOOGLE, json=payload)
    assert first.status_code == 409
    assert first.json() == {"detail": "google_password_required"}
    wrong = await client.post(GOOGLE, json={**payload, "password": PASSWORD.strip()})
    assert wrong.status_code == 401
    assert wrong.json() == {"detail": "invalid_credentials"}
    assert await _counts(db_session) == [1, 0, 0, 1]

    linked = await client.post(GOOGLE, json={**payload, "password": PASSWORD})
    profile = await _profile(client, linked)
    assert profile["id"] == str(user.id)
    assert profile["full_name"] == "Same owner"
    assert (await client.post(GOOGLE, json=payload)).status_code == 401
    again = await client.post(GOOGLE, json=await pilot(client))
    assert (await _profile(client, again))["id"] == str(user.id)
    login = await client.post(
        f"{AUTH}/login", json={"email": ADDRESS, "password": PASSWORD}
    )
    assert login.status_code == 200
    assert await _counts(db_session) == [1, 1, 3, 0]


@pytest.mark.parametrize("pending", [False, True])
async def test_unverified_users_and_pending_registrations_cannot_be_linked(
    client, db_session, pilot, pending
):
    user = User(
        email=ADDRESS,
        password_hash=hash_password(PASSWORD),
        require_verified_email=pending,
    )
    if pending:
        user.registration_expires_at = datetime.now(UTC) + timedelta(hours=1)
        user.registration_secret = bytes(32)
    db_session.add(user)
    await db_session.commit()
    payload = await pilot(client)
    rejected = await client.post(GOOGLE, json={**payload, "password": PASSWORD})
    assert rejected.status_code == 403
    await db_session.refresh(user)
    assert user.email_verified_at is None
    assert user.registration_secret == (bytes(32) if pending else None)
    assert await _counts(db_session) == [1, 0, 0, 1]


async def test_subject_cannot_move_or_be_replaced(client, db_session, pilot):
    original = await client.post(GOOGLE, json=await pilot(client))
    assert original.status_code == 200
    for payload in [
        await pilot(client, email=OTHER),
        await pilot(client, subject="different-subject"),
    ]:
        rejected = await client.post(GOOGLE, json=payload)
        assert rejected.status_code == 403
        assert rejected.json() == {"detail": "google_account_unavailable"}
    assert await _counts(db_session) == [1, 1, 1, 2]


async def test_forbidden_pilot_address_and_untrusted_claims(client, db_session, pilot):
    payload = await pilot(client, email="pilot+unapproved@example.com")
    rejected = await client.post(GOOGLE, json=payload)
    assert rejected.status_code == 403
    for key in ["email", "subject", "nonce"]:
        malformed = await client.post(
            GOOGLE, json={**payload, key: "synthetic-claim", "password": PASSWORD}
        )
        assert malformed.status_code == 422
        assert "synthetic" not in malformed.text and PASSWORD not in malformed.text
    assert await _counts(db_session) == [0, 0, 0, 1]


async def test_no_session_for_bad_token_unissued_nonce_or_outage(
    client, db_session, pilot
):
    for payload, expected in [
        ({"id_token": "synthetic-token-invalid"}, 401),
        ({"id_token": "test-provider-failure"}, 503),
        (await pilot(client, nonce="x" * 43), 401),
    ]:
        response = await client.post(GOOGLE, json=payload)
        assert response.status_code == expected
        assert payload["id_token"] not in response.text
    assert await _counts(db_session) == [0, 0, 0, 0]


async def test_expired_challenge_rejected_and_pruned(client, db_session, pilot):
    payload = await pilot(client)
    await db_session.execute(
        update(GoogleSignInChallenge).values(
            expires_at=datetime.now(UTC) - timedelta(seconds=1)
        )
    )
    await db_session.commit()
    rejected = await client.post(GOOGLE, json=payload)
    assert rejected.status_code == 401
    assert (await client.post(GOOGLE, json=await pilot(client))).status_code == 200
    assert await _counts(db_session) == [1, 1, 1, 0]


async def test_failure_after_binding_rolls_back_everything(
    client, db_session, pilot, monkeypatch
):
    def fail_session(*args, **kwargs):
        raise RuntimeError("Injected session failure")

    payload = await pilot(client)
    with monkeypatch.context() as patch:
        patch.setattr(AuthSessionsRepository, "add", fail_session)
        with pytest.raises(RuntimeError, match="Injected session failure"):
            await client.post(GOOGLE, json=payload)
    assert await _counts(db_session) == [0, 0, 0, 1]
    assert (await client.post(GOOGLE, json=payload)).status_code == 200
    assert await _counts(db_session) == [1, 1, 1, 0]


@pytest.mark.parametrize("replay", [False, True])
async def test_concurrent_sign_in_preserves_one_profile(
    client, db_session, pilot, replay
):
    first = await pilot(client)
    second = first if replay else await pilot(client)
    results = await asyncio.gather(
        client.post(GOOGLE, json=first), client.post(GOOGLE, json=second)
    )
    assert sorted(result.status_code for result in results) == (
        [200, 401] if replay else [200, 200]
    )
    assert await _counts(db_session) == [1, 1, 1 if replay else 2, 0]


async def test_concurrent_addresses_cannot_share_subject(client, db_session, pilot):
    first = await pilot(client)
    second = await pilot(client, email=OTHER)
    results = await asyncio.gather(
        client.post(GOOGLE, json=first), client.post(GOOGLE, json=second)
    )
    assert sorted(result.status_code for result in results) == [200, 403]
    assert await _counts(db_session) == [1, 1, 1, 1]


async def test_ip_limit_applies_before_provider_call(client, pilot, monkeypatch):
    def fail(*args, **kwargs):
        pytest.fail("Google verifier should not be called")

    monkeypatch.setattr(google_auth, "verify_google_id_token", fail)
    for _ in range(30):
        assert (await client.post(CHALLENGE)).status_code == 200
    limited = await client.post(GOOGLE, json={"id_token": "synthetic"})
    assert limited.status_code == 429
    assert int(limited.headers["Retry-After"]) > 0


async def test_link_attempts_share_the_password_login_email_limit(
    client, db_session, pilot
):
    db_session.add(
        User(
            email=ADDRESS,
            email_verified_at=datetime.now(UTC),
            password_hash=hash_password(PASSWORD),
        )
    )
    await db_session.commit()
    payload = await pilot(client)
    for _ in range(10):
        assert (await client.post(GOOGLE, json=payload)).status_code == 409
    limited = await client.post(
        f"{AUTH}/login", json={"email": ADDRESS, "password": PASSWORD}
    )
    assert limited.status_code == 429
    assert int(limited.headers["Retry-After"]) > 0


async def test_migration_preserves_accounts_and_guards_linked_downgrade(migration_db):
    db = migration_db
    parent = "8b48910cbd3c"
    revision = "72e8fb14c001"
    await db.migrate("upgrade", parent)
    args = {"uid": uuid4()}
    await db.execute(
        "INSERT INTO users (id,email) VALUES (:uid, 'existing@example.com')", args
    )
    await db.migrate("upgrade", revision)
    await db.execute(
        "INSERT INTO google_account_links (user_id,subject_digest) VALUES (:uid,decode(repeat('00',32),'hex'))",
        args,
    )
    with pytest.raises(DBAPIError, match="Linked Google accounts prevent downgrade"):
        await db.migrate("downgrade", parent)
    await db.execute("DELETE FROM google_account_links WHERE user_id = :uid", args)
    await db.migrate("downgrade", parent)
    assert (
        await db.execute("SELECT email FROM users WHERE id = :uid", args)
    ).scalar_one() == "existing@example.com"
