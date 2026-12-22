import uuid
from datetime import datetime

from sqlalchemy import delete, func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.auth_session import AuthSession
from app.models.email_otp_challenge import EmailOtpChallenge
from app.models.email_verification_token import EmailVerificationToken
from app.models.password_reset_token import PasswordResetToken
from app.models.user import User
from app.repositories.exceptions import DuplicateResourceError
from app.schemas.user import UserCreate, UserUpdate


class UsersRepository:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db

    async def get_by_id(self, user_id: uuid.UUID) -> User | None:
        result = await self.db.execute(select(User).where(User.id == user_id))

        return result.scalar_one_or_none()

    async def get_by_id_for_update(self, user_id: uuid.UUID) -> User | None:
        # Authentication may have cached User before a concurrent confirmation.
        # Read current fields under the owner lock before any security mutation.
        result = await self.db.execute(
            select(User)
            .where(User.id == user_id)
            .with_for_update()
            .execution_options(populate_existing=True)
        )

        return result.scalar_one_or_none()

    async def get_by_email(self, email: str) -> User | None:
        normalized_email = email.strip().lower()

        result = await self.db.execute(
            select(User).where(func.lower(User.email) == normalized_email)
        )

        return result.scalar_one_or_none()

    async def get_by_email_for_update(self, email: str) -> User | None:
        normalized_email = email.strip().lower()

        result = await self.db.execute(
            select(User)
            .where(func.lower(User.email) == normalized_email)
            .with_for_update()
            .execution_options(populate_existing=True)
        )

        return result.scalar_one_or_none()

    def set_password_hash(
        self,
        *,
        user: User,
        password_hash: str,
    ) -> None:
        user.password_hash = password_hash

    def set_email_verified_at(
        self,
        *,
        user: User,
        verified_at: datetime | None,
    ) -> None:
        user.email_verified_at = verified_at

    async def create(self, data: UserCreate) -> User:
        user = User(
            email=str(data.email).strip().lower(),
            full_name=data.full_name,
        )

        self.db.add(user)

        try:
            await self.db.commit()
        except IntegrityError as exc:
            await self.db.rollback()

            raise DuplicateResourceError("User with this email already exists") from exc

        created_user = await self.get_by_id(user.id)

        if created_user is None:
            raise RuntimeError("Created user was not found")

        return created_user

    async def add_registered(
        self,
        *,
        email: str,
        full_name: str | None,
        password_hash: str,
        require_verified_email: bool = False,
    ) -> User:
        # Let PostgreSQL arbitrate simultaneous registrations. Do not turn
        # unrelated integrity failures into a successful, silent retry.
        statement = (
            insert(User)
            .values(
                email=email.strip().lower(),
                full_name=full_name,
                password_hash=password_hash,
                require_verified_email=require_verified_email,
            )
            .on_conflict_do_nothing(index_elements=[User.email])
            .returning(User)
        )
        user = (await self.db.execute(statement)).scalar_one_or_none()
        if user is None:
            raise DuplicateResourceError("User with this email already exists")
        return user

    async def restart_pending_registration(
        self, user: User, *, password_hash: str, full_name: str | None
    ) -> None:
        """Caller holds the user lock and checked expiry or a mailbox reset."""
        if user.registration_expires_at is None or not user.email_verification_required:
            raise ValueError("Only a pending registration can be replaced")

        # A previous stateless access token names the old UUID. Rotating that
        # identity prevents it from gaining access when the new owner verifies.
        # Remove only authentication records. Any product FK blocks the change
        # rather than cascading a deletion of user data.
        for model in (
            AuthSession,
            EmailOtpChallenge,
            EmailVerificationToken,
            PasswordResetToken,
        ):
            await self.db.execute(delete(model).where(model.user_id == user.id))
        user.id = uuid.uuid4()
        user.created_at = func.now()
        user.password_hash = password_hash
        user.full_name = full_name
        await self.db.flush()

    async def create_registered(
        self,
        *,
        email: str,
        full_name: str | None,
        password_hash: str,
    ) -> User:
        try:
            user = await self.add_registered(
                email=email,
                full_name=full_name,
                password_hash=password_hash,
            )
            await self.db.commit()
        except DuplicateResourceError:
            await self.db.rollback()
            raise

        await self.db.refresh(user)
        return user

    async def apply_update(
        self,
        *,
        user: User,
        data: UserUpdate,
    ) -> User:
        update_data = data.model_dump(exclude_unset=True)

        if "email" in update_data:
            user.email = str(update_data["email"]).strip().lower()

        if "full_name" in update_data:
            user.full_name = update_data["full_name"]

        try:
            await self.db.flush()
        except IntegrityError as exc:
            raise DuplicateResourceError("User with this email already exists") from exc

        return user

    async def update(
        self,
        *,
        user: User,
        data: UserUpdate,
    ) -> User:
        try:
            updated_user = await self.apply_update(user=user, data=data)
            await self.db.commit()
        except DuplicateResourceError:
            await self.db.rollback()
            raise

        await self.db.refresh(updated_user)
        return updated_user
