"""Google is proof of a provider identity, not proof of an existing local password."""

import secrets
from datetime import UTC, datetime

from fastapi import HTTPException
from sqlalchemy.ext.asyncio import AsyncSession
from starlette.concurrency import run_in_threadpool

from app.core.config import get_settings
from app.core.security import hash_password, verify_password
from app.integrations.google_identity import (
    GoogleIdentity,
    GoogleUnavailable,
    InvalidGoogleToken,
    verify_google_id_token,
)
from app.models.user import User
from app.repositories.exceptions import DuplicateResourceError
from app.repositories.google_auth import GoogleAuthRepository
from app.repositories.users import UsersRepository
from app.schemas.auth import GoogleSignInRequest, TokenPairResponse
from app.services.auth import AuthService


def require_google_clients() -> tuple[str, str]:
    clients = get_settings().google_clients
    if clients is None:
        raise HTTPException(503, "google_unavailable")
    return clients


async def verified_identity(payload: GoogleSignInRequest) -> GoogleIdentity:
    web, android = require_google_clients()
    try:
        identity = await verify_google_id_token(
            payload.id_token.get_secret_value(),
            web_client_id=web,
            android_client_id=android,
        )
    except InvalidGoogleToken:
        raise HTTPException(401, "invalid_google_token") from None
    except GoogleUnavailable:
        raise HTTPException(503, "google_unavailable") from None

    if not get_settings().otp_recipient_allowed(identity.email):
        raise HTTPException(403, "google_account_unavailable")
    return identity


class GoogleAuthService:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db
        self.google = GoogleAuthRepository(db)
        self.users = UsersRepository(db)

    async def challenge(self) -> str:
        nonce = secrets.token_urlsafe(32)
        async with self.db.begin():
            await self.google.add_challenge(nonce)
        return nonce

    async def sign_in(
        self, identity: GoogleIdentity, payload: GoogleSignInRequest
    ) -> TokenPairResponse:
        async with self.db.begin():
            if not await self.google.consume(identity.nonce):
                raise HTTPException(401, "invalid_google_token")

            user = await self.users.get_by_email_for_update(identity.email)
            if user is None:
                # A password submission is only for linking an existing account.
                if payload.password is not None:
                    raise HTTPException(401, "invalid_credentials")
                try:
                    user = await self._create_user(identity.email)
                except DuplicateResourceError:
                    # A concurrent signup won. Apply all ordinary binding checks
                    # to its committed row instead of trusting the email alone.
                    user = await self.users.get_by_email_for_update(identity.email)
                else:
                    await self._bind(user, identity.subject)
                    return AuthService(self.db).issue_session(user)

            if user is None or user.email_verified_at is None:
                raise HTTPException(403, "google_account_unavailable")

            # A renamed Workspace account or reassigned address must not move
            # the binding, replace another subject, or take over a profile.
            linked = await self.google.is_linked(user.id, identity.subject)
            if linked is None:
                raise HTTPException(403, "google_account_unavailable")
            if not linked:
                if user.password_hash is None:
                    raise HTTPException(403, "google_account_unavailable")
                if payload.password is None:
                    raise HTTPException(409, "google_password_required")
                if not await run_in_threadpool(
                    verify_password,
                    payload.password.get_secret_value(),
                    user.password_hash,
                ):
                    raise HTTPException(401, "invalid_credentials")
                await self._bind(user, identity.subject)
            return AuthService(self.db).issue_session(user)

    async def _create_user(self, email: str) -> User:
        # Keep the existing password/reset contracts. No password is issued or
        # retained. An owner may set one later via the normal recovery flow.
        password_hash = await run_in_threadpool(
            hash_password, secrets.token_urlsafe(48)
        )
        user = await self.users.add_registered(
            email=email,
            full_name=None,
            password_hash=password_hash,
            require_verified_email=True,
        )
        self.users.set_email_verified_at(user=user, verified_at=datetime.now(UTC))
        return user

    async def _bind(self, user: User, subject: str) -> None:
        if not await self.google.link(user.id, subject):
            raise HTTPException(403, "google_account_unavailable")
