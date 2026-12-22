from unittest.mock import Mock

import pytest
from httpx import AsyncClient, Response
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_password_reset_mailer, get_password_reset_otp_mailer
from app.core.security import hash_password
from app.main import app
from app.models.user import User

_AUTH = "/api/v1/auth"
_EMAIL = "policy-check@example.com"
_BLOCKED = "Tarelino" * 2


def _assert_password_error(response: Response, field: str) -> None:
    assert response.status_code == 422
    (error,) = response.json()["detail"]
    assert set(error) == {"type", "loc", "msg"}
    assert error["type"] == "password_too_common"
    assert error["loc"] == ["body", field]
    assert _BLOCKED not in response.text


@pytest.mark.asyncio
@pytest.mark.parametrize("route", ["register", "registration-requests"])
async def test_registration_password_error_does_not_create_account(
    client: AsyncClient, db_session: AsyncSession, route: str
) -> None:
    response = await client.post(
        f"{_AUTH}/{route}", json={"email": _EMAIL, "password": _BLOCKED}
    )
    _assert_password_error(response, "password")
    assert await db_session.scalar(select(User.id).where(User.email == _EMAIL)) is None


@pytest.mark.asyncio
@pytest.mark.parametrize("otp", [False, True])
async def test_password_error_preserves_reset_credential_and_existing_login(
    client: AsyncClient, db_session: AsyncSession, otp: bool
) -> None:
    # An account created before this policy can still sign in and recover.
    db_session.add(User(email=_EMAIL, password_hash=hash_password(_BLOCKED)))
    await db_session.commit()
    login = await client.post(
        f"{_AUTH}/login", json={"email": _EMAIL, "password": _BLOCKED}
    )
    assert login.status_code == 200

    mailer = Mock()
    dependency = get_password_reset_otp_mailer if otp else get_password_reset_mailer
    app.dependency_overrides[dependency] = lambda: mailer
    path = f"{_AUTH}/password-reset" + ("/otp" if otp else "")
    request = await client.post(f"{path}/request", json={"email": _EMAIL})
    assert request.status_code == 202
    if otp:
        code = mailer.send_password_reset_otp.call_args.kwargs["reset_code"]
        proof = {"email": _EMAIL, "code": code.get_secret_value()}
    else:
        token = mailer.send_password_reset.call_args.kwargs["reset_token"]
        proof = {"token": token.get_secret_value()}

    rejected = await client.post(
        f"{path}/confirm", json={**proof, "new_password": _BLOCKED}
    )
    _assert_password_error(rejected, "new_password")
    for value in proof.values():
        assert value not in rejected.text
    new_password = "  Fresh test phrase without trim 🌳  "
    retry = await client.post(
        f"{path}/confirm", json={**proof, "new_password": new_password}
    )
    assert retry.status_code == 204
    login = await client.post(
        f"{_AUTH}/login", json={"email": _EMAIL, "password": new_password}
    )
    assert login.status_code == 200
