"""Email verification is a product-access policy, independent of session validity."""

import asyncio
from unittest.mock import Mock
from uuid import uuid4

import pytest
from httpx import AsyncClient
from pydantic import ValidationError

from app.api.deps import get_email_verification_mailer
from app.core.config import Settings, get_settings
from app.main import app
from app.services.users import UsersService

_AUTH = "/api/v1/auth"
_V1 = "/api/v1/recipes"
_V2 = "/api/v2/meal-plans"
_INGREDIENTS = "/api/v1/ingredients"
_ACCOUNT = {
    "email": "gate@example.com",
    "password": "Freshly baked test fixture 102",
}
_REQUIRED = {"detail": "email_verification_required"}


def test_legacy_registration_requires_explicit_opt_in(monkeypatch):
    monkeypatch.delenv("LEGACY_REGISTRATION_ENABLED", raising=False)
    assert Settings(_env_file=None).legacy_registration_enabled is False
    monkeypatch.setenv("LEGACY_REGISTRATION_ENABLED", "true")
    assert Settings(_env_file=None).legacy_registration_enabled is True
    monkeypatch.setenv("LEGACY_REGISTRATION_ENABLED", "invalid")
    with pytest.raises(ValidationError):
        Settings(_env_file=None)


def test_all_product_routes_announce_verification_except_public_ingredient_reads():
    for path, methods in app.openapi()["paths"].items():
        if path.startswith(_AUTH) or not path.startswith("/api/"):
            continue
        for method, operation in methods.items():
            public = method == "get" and path in (
                _INGREDIENTS,
                f"{_INGREDIENTS}/{{ingredient_id}}",
            )
            assert bool(operation.get("security")) is not public, (path, method)
            if public:
                assert "403" not in operation["responses"]
            else:
                assert (
                    operation["responses"]["403"]["description"] == _REQUIRED["detail"]
                )


async def _login(client: AsyncClient) -> tuple[dict, dict]:
    response = await client.post(f"{_AUTH}/login", json=_ACCOUNT)
    assert response.status_code == 200
    tokens = response.json()
    return {"Authorization": f"Bearer {tokens['access_token']}"}, tokens


async def test_legacy_accounts_keep_access_when_legacy_registration_is_disabled(
    client: AsyncClient, monkeypatch
):
    created = await client.post(f"{_AUTH}/register", json=_ACCOUNT)
    assert created.status_code == 201
    assert "email_verification_required" not in created.json()
    monkeypatch.setattr(get_settings(), "legacy_registration_enabled", False)
    headers, _ = await _login(client)
    me = await client.get(f"{_AUTH}/me", headers=headers)
    assert me.json()["email_verified"] is False
    assert me.json()["email_verification_required"] is False
    assert "require_verified_email" not in me.json()
    for path in (_V1, _V2):
        assert (await client.get(path, headers=headers)).status_code == 200


async def test_beta_verification_unlocks_existing_session_and_follows_email_changes(
    client: AsyncClient, monkeypatch
):
    monkeypatch.setattr(get_settings(), "legacy_registration_enabled", False)
    mail = Mock()
    app.dependency_overrides[get_email_verification_mailer] = lambda: mail
    requested = await client.post(f"{_AUTH}/registration-requests", json=_ACCOUNT)
    assert requested.status_code == 202
    proof = mail.send_email_verification.call_args.kwargs["verification_token"]
    headers, tokens = await _login(client)
    me = await client.get(f"{_AUTH}/me", headers=headers)
    assert me.status_code == 200
    assert me.json()["email_verification_required"] is True
    assert me.json()["email_verified"] is False
    assert "require_verified_email" not in me.json()

    for path in (_V1, _V2):
        assert (await client.get(path)).status_code == 401
        blocked = await client.get(path, headers=headers)
        assert blocked.status_code == 403
        assert blocked.json() == _REQUIRED

    # Even mutations and provider-backed actions are gated before execution.
    for path, body in (
        (_INGREDIENTS, {"name": "Restricted ingredient"}),
        (f"{_V2}/{uuid4()}/items/{uuid4()}/eaten", {}),
        (f"{_V2}/ai/generate-preview", {}),
    ):
        blocked = await client.post(path, headers=headers, json=body)
        assert blocked.status_code == 403
        assert blocked.json() == _REQUIRED
    ingredients = await client.get(_INGREDIENTS)
    assert ingredients.status_code == 200
    assert ingredients.json() == []
    changed_email = {"email": "gate-new@example.com"}
    blocked = await client.patch(f"{_AUTH}/me", headers=headers, json=changed_email)
    assert blocked.status_code == 403
    assert blocked.json() == _REQUIRED

    refreshed = await client.post(
        f"{_AUTH}/refresh", json={"refresh_token": tokens["refresh_token"]}
    )
    assert refreshed.status_code == 200
    new_headers = {"Authorization": f"Bearer {refreshed.json()['access_token']}"}
    assert (await client.get(_V2, headers=new_headers)).status_code == 403
    confirmed = await client.post(
        f"{_AUTH}/email-verification/confirm",
        json={
            "token": proof.get_secret_value(),
            "registration_proof": requested.headers["Registration-Proof"],
        },
    )
    assert confirmed.status_code == 204
    me = await client.get(f"{_AUTH}/me", headers=headers)
    assert me.json()["email_verified"] is True
    assert me.json()["email_verification_required"] is False
    for path in (_V1, _V2):
        assert (await client.get(path, headers=headers)).status_code == 200

    updated = await client.patch(f"{_AUTH}/me", headers=headers, json=changed_email)
    assert updated.status_code == 200
    assert updated.json()["email_verified"] is False
    me = await client.get(f"{_AUTH}/me", headers=headers)
    assert me.json()["email_verification_required"] is True
    assert (await client.get(_V1, headers=headers)).status_code == 403
    resend = await client.post(
        f"{_AUTH}/email-verification/request", json=changed_email
    )
    assert resend.status_code == 202
    assert (
        mail.send_email_verification.call_args.kwargs["recipient_email"]
        == changed_email["email"]
    )
    reset = await client.post(f"{_AUTH}/password-reset/otp/request", json=changed_email)
    assert reset.status_code == 202
    logout = await client.post(
        f"{_AUTH}/logout", json={"refresh_token": refreshed.json()["refresh_token"]}
    )
    assert logout.status_code == 204


@pytest.mark.parametrize("enrolled", [True, False], ids=["enrolled", "legacy"])
async def test_profile_write_rechecks_access_after_concurrent_email_change(
    client: AsyncClient, monkeypatch, enrolled
):
    mail = Mock()
    app.dependency_overrides[get_email_verification_mailer] = lambda: mail
    route = "registration-requests" if enrolled else "register"
    created = await client.post(f"{_AUTH}/{route}", json=_ACCOUNT)
    assert created.status_code == (202 if enrolled else 201)
    proof = mail.send_email_verification.call_args.kwargs["verification_token"]
    confirmed = await client.post(
        f"{_AUTH}/email-verification/confirm",
        json={
            "token": proof.get_secret_value(),
            "registration_proof": created.headers.get("Registration-Proof"),
        },
    )
    assert confirmed.status_code == 204
    headers, _ = await _login(client)
    authenticated = asyncio.Event()
    release = asyncio.Event()
    update = UsersService.update_user

    async def pause_name_write(self, user_id, data):
        if data.full_name is not None:
            authenticated.set()
            await asyncio.wait_for(release.wait(), 10)
        return await update(self, user_id, data)

    monkeypatch.setattr(UsersService, "update_user", pause_name_write)
    url = f"{_AUTH}/me"
    pending = asyncio.create_task(
        client.patch(url, headers=headers, json={"full_name": "Updated Name"})
    )
    next_email = "changed-before-lock@example.com"
    try:
        await asyncio.wait_for(authenticated.wait(), 10)
        changed = await client.patch(url, headers=headers, json={"email": next_email})
        assert changed.status_code == 200
        assert changed.json()["email_verified"] is False
    finally:
        release.set()
        result = await asyncio.wait_for(pending, 10)

    assert result.status_code == (403 if enrolled else 200)
    if enrolled:
        assert result.json() == _REQUIRED
    profile = (await client.get(url, headers=headers)).json()
    assert profile["email"] == next_email
    assert profile["email_verification_required"] is enrolled
    assert profile["full_name"] == (None if enrolled else "Updated Name")
