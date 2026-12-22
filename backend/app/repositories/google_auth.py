import uuid
from datetime import UTC, datetime, timedelta
from hashlib import sha256

from sqlalchemy import delete, func, or_, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.google_auth import GoogleAccountLink, GoogleSignInChallenge


def _digest(value: str) -> bytes:
    return sha256(value.encode("utf-8")).digest()


class GoogleAuthRepository:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db

    async def add_challenge(self, nonce: str) -> None:
        now = datetime.now(UTC)
        expired = (
            select(GoogleSignInChallenge.nonce_digest)
            .where(GoogleSignInChallenge.expires_at <= now)
            .order_by(GoogleSignInChallenge.expires_at)
            .limit(100)
            .with_for_update(skip_locked=True)
        )
        await self.db.execute(
            delete(GoogleSignInChallenge)
            .where(GoogleSignInChallenge.nonce_digest.in_(expired))
            .execution_options(synchronize_session=False)
        )
        self.db.add(
            GoogleSignInChallenge(
                nonce_digest=_digest(nonce), expires_at=now + timedelta(minutes=5)
            )
        )

    async def consume(self, nonce: str) -> bool:
        # The delete and session creation share one transaction. A concurrent
        # replay waits for commit, and a failed link rolls the deletion back.
        result = await self.db.execute(
            delete(GoogleSignInChallenge)
            .where(
                GoogleSignInChallenge.nonce_digest == _digest(nonce),
                GoogleSignInChallenge.expires_at > func.clock_timestamp(),
            )
            .returning(GoogleSignInChallenge.nonce_digest)
            .execution_options(synchronize_session=False)
        )
        return result.scalar_one_or_none() is not None

    async def is_linked(self, user_id: uuid.UUID, subject: str) -> bool | None:
        """True for an exact match, False if unbound, None on either conflict."""
        digest = _digest(subject)
        links = (
            await self.db.scalars(
                select(GoogleAccountLink).where(
                    or_(
                        GoogleAccountLink.subject_digest == digest,
                        GoogleAccountLink.user_id == user_id,
                    )
                )
            )
        ).all()
        if not links:
            return False
        for link in links:
            if link.user_id != user_id or link.subject_digest != digest:
                return None
        return True

    async def link(self, user_id: uuid.UUID, subject: str) -> bool:
        # Both keys are unique. Never replace a different user's binding.
        result = await self.db.execute(
            insert(GoogleAccountLink)
            .values(user_id=user_id, subject_digest=_digest(subject))
            .on_conflict_do_nothing()
            .returning(GoogleAccountLink.user_id)
        )
        return result.scalar_one_or_none() is not None
