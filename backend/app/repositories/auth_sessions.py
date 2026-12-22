import uuid
from datetime import datetime

from sqlalchemy import exists, func, or_, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.auth_session import AuthSession
from app.models.user import User


class AuthSessionsRepository:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db

    def add(
        self,
        *,
        user_id: uuid.UUID,
        refresh_token_hash: str,
        expires_at: datetime,
    ) -> None:
        """Add an auth session without committing the surrounding transaction."""
        self.db.add(
            AuthSession(
                user_id=user_id,
                refresh_token_hash=refresh_token_hash,
                expires_at=expires_at,
            )
        )

    async def create(
        self,
        *,
        user_id: uuid.UUID,
        refresh_token_hash: str,
        expires_at: datetime,
    ) -> None:
        self.add(
            user_id=user_id,
            refresh_token_hash=refresh_token_hash,
            expires_at=expires_at,
        )

        try:
            await self.db.commit()
        except Exception:
            await self.db.rollback()
            raise

    async def rotate(
        self,
        *,
        current_token_hash: str,
        new_token_hash: str,
        now: datetime,
    ) -> uuid.UUID | None:
        statement = (
            update(AuthSession)
            .where(
                AuthSession.refresh_token_hash == current_token_hash,
                AuthSession.revoked_at.is_(None),
                AuthSession.expires_at > now,
                exists().where(
                    User.id == AuthSession.user_id,
                    or_(
                        User.registration_expires_at.is_(None),
                        User.registration_expires_at > now,
                    ),
                ),
            )
            .values(
                refresh_token_hash=new_token_hash,
                updated_at=func.now(),
            )
            .returning(AuthSession.user_id)
        )

        try:
            result = await self.db.execute(statement)
            user_id = result.scalar_one_or_none()
            await self.db.commit()
        except Exception:
            await self.db.rollback()
            raise

        return user_id

    async def revoke_by_token_hash(
        self,
        *,
        refresh_token_hash: str,
        revoked_at: datetime,
    ) -> None:
        statement = (
            update(AuthSession)
            .where(
                AuthSession.refresh_token_hash == refresh_token_hash,
                AuthSession.revoked_at.is_(None),
            )
            .values(
                revoked_at=revoked_at,
                updated_at=func.now(),
            )
        )

        try:
            await self.db.execute(statement)
            await self.db.commit()
        except Exception:
            await self.db.rollback()
            raise

    async def revoke_all_for_user(
        self,
        *,
        user_id: uuid.UUID,
        revoked_at: datetime,
    ) -> None:
        """Revoke all active user sessions without committing the transaction."""
        statement = (
            update(AuthSession)
            .where(
                AuthSession.user_id == user_id,
                AuthSession.revoked_at.is_(None),
            )
            .values(
                revoked_at=revoked_at,
                updated_at=func.now(),
            )
        )

        await self.db.execute(statement)
