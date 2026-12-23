import secrets
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

from fastapi import HTTPException, status
from pydantic import SecretStr
from sqlalchemy.ext.asyncio import AsyncSession
from starlette.concurrency import run_in_threadpool

from app.core.config import get_settings
from app.core.security import (
    create_access_token,
    generate_email_verification_token,
    generate_password_reset_token,
    generate_refresh_token,
    generate_registration_proof,
    hash_email_verification_token,
    hash_password,
    hash_password_reset_token,
    hash_refresh_token,
    verify_password,
    verify_registration_proof,
)
from app.models.email_otp_challenge import EmailOtpPurpose
from app.models.user import User
from app.repositories.auth_sessions import AuthSessionsRepository
from app.repositories.email_verification_tokens import (
    EmailVerificationTokensRepository,
)
from app.repositories.exceptions import DuplicateResourceError
from app.repositories.password_reset_tokens import PasswordResetTokensRepository
from app.repositories.users import UsersRepository
from app.schemas.auth import (
    EmailVerificationConfirm,
    EmailVerificationOtpConfirm,
    EmailVerificationOtpRequest,
    EmailVerificationRequest,
    PasswordResetConfirm,
    PasswordResetOtpConfirm,
    PasswordResetOtpRequest,
    PasswordResetRequest,
    RefreshTokenRequest,
    TokenPairResponse,
    UserLogin,
    UserRegister,
)
from app.services.email_otp_challenges import (
    EmailOtpChallengeService,
    EmailOtpConfigurationError,
    EmailOtpDelivery,
    EmailOtpDeliveryLimitError,
    EmailOtpResendCooldownError,
)


@dataclass(frozen=True, slots=True)
class EmailVerificationDelivery:
    recipient_email: str
    verification_token: SecretStr


@dataclass(frozen=True, slots=True)
class RegistrationResult:
    user: User
    delivery: EmailVerificationDelivery | None


@dataclass(frozen=True, slots=True)
class PasswordResetDelivery:
    recipient_email: str
    reset_token: SecretStr


class AuthService:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db
        self.repository = UsersRepository(db)
        self.sessions_repository = AuthSessionsRepository(db)
        self.email_verification_repository = EmailVerificationTokensRepository(db)
        self.password_reset_repository = PasswordResetTokensRepository(db)
        self.email_otp_service = EmailOtpChallengeService(db)

    def _ensure_email_otp_configured(self) -> None:
        try:
            self.email_otp_service.ensure_configured()
        except EmailOtpConfigurationError as exc:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Email verification code is not configured",
            ) from exc

    def _ensure_password_reset_otp_configured(self) -> None:
        try:
            self.email_otp_service.ensure_configured()
        except EmailOtpConfigurationError as exc:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Password reset code is not configured",
            ) from exc

    def _add_email_verification_token(
        self,
        *,
        user: User,
        now: datetime,
    ) -> EmailVerificationDelivery:
        settings = get_settings()
        verification_token = generate_email_verification_token()
        token_hash = hash_email_verification_token(verification_token)
        expires_at = now + timedelta(
            hours=settings.email_verification_token_expire_hours
        )

        if user.registration_expires_at is not None:
            expires_at = min(expires_at, user.registration_expires_at)
        self.email_verification_repository.add(
            user_id=user.id,
            email=user.email,
            token_hash=token_hash,
            expires_at=expires_at,
        )

        return EmailVerificationDelivery(
            recipient_email=user.email,
            verification_token=SecretStr(verification_token),
        )

    async def register_user(self, data: UserRegister) -> RegistrationResult:
        result = await self._create_registration(data, require_verified_email=False)
        if result is None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="User with this email already exists",
            )
        return result

    async def request_registration(
        self, data: UserRegister
    ) -> tuple[EmailVerificationDelivery | None, SecretStr]:
        result = await self._create_registration(data, require_verified_email=True)
        proof = generate_registration_proof(
            result.user.registration_secret if result else None
        )
        return (result.delivery if result else None), SecretStr(proof)

    @staticmethod
    def _begin_attempt(user: User, now: datetime) -> None:
        user.registration_expires_at = now + timedelta(
            hours=get_settings().registration_expire_hours
        )
        user.registration_secret = secrets.token_bytes(32)

    @staticmethod
    def _can_verify(user: User, proof: SecretStr | None) -> bool:
        if user.email_verified_at is not None:
            return False
        if user.registration_expires_at is None:
            # Previously established accounts and email changes keep their contract.
            return True
        return (
            not user.registration_expired(datetime.now(UTC))
            and user.registration_secret is not None
            and proof is not None
            and verify_registration_proof(
                user.registration_secret, proof.get_secret_value()
            )
        )

    async def _activate(self, user: User, now: datetime) -> None:
        user.registration_secret = None
        user.registration_expires_at = None
        self.repository.set_email_verified_at(user=user, verified_at=now)
        await self.email_verification_repository.revoke_unused_for_user(
            user_id=user.id, revoked_at=now
        )
        await self.email_otp_service.revoke_unused_for_target_in_transaction(
            user_id=user.id,
            purpose=EmailOtpPurpose.EMAIL_VERIFICATION,
            target_email=user.email,
        )

    async def _create_registration(
        self, data: UserRegister, *, require_verified_email: bool
    ) -> RegistrationResult | None:
        code_only = get_settings().mailtrap_code_only_signup
        if code_only:
            self._ensure_email_otp_configured()
        email = str(data.email)
        password = data.password.get_secret_value()
        if not get_settings().otp_recipient_allowed(email):
            # Keep the same password work and opaque response, without reserving
            # an address that cannot complete signup during the pilot.
            await run_in_threadpool(hash_password, password)
            return None
        async with self.db.begin():
            user = await self.repository.get_by_email_for_update(email)
            # Do one password hash or verification on every ordinary path.
            # ON CONFLICT handles concurrent first submissions in PostgreSQL.
            password_hash = None
            if user is None:
                password_hash = await run_in_threadpool(hash_password, password)
                try:
                    user = await self.repository.add_registered(
                        email=email,
                        full_name=data.full_name,
                        password_hash=password_hash,
                        require_verified_email=require_verified_email,
                    )
                except DuplicateResourceError:
                    user = await self.repository.get_by_email_for_update(email)
                    if user is None:
                        return None
                else:
                    return self._start_registration(user, code_only)

            if not require_verified_email or user.registration_expires_at is None:
                if password_hash is None:
                    await run_in_threadpool(hash_password, password)
                return None

            if not user.registration_expired(datetime.now(UTC)):
                # Retrying with the original credentials recovers a lost reply.
                # It never extends the deadline, changes the password or sends mail.
                if await run_in_threadpool(
                    verify_password, password, user.password_hash
                ):
                    return RegistrationResult(user=user, delivery=None)
                return None

            if password_hash is None:
                password_hash = await run_in_threadpool(hash_password, password)
            await self.repository.restart_pending_registration(
                user, password_hash=password_hash, full_name=data.full_name
            )
            return self._start_registration(user, code_only)

    def _start_registration(self, user: User, code_only: bool) -> RegistrationResult:
        now = datetime.now(UTC)
        if user.require_verified_email:
            self._begin_attempt(user, now)
        delivery = (
            None
            if code_only
            else self._add_email_verification_token(user=user, now=now)
        )
        return RegistrationResult(user=user, delivery=delivery)

    async def login_user(
        self,
        data: UserLogin,
    ) -> TokenPairResponse:
        invalid_credentials_exception = HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid email or password",
            headers={"WWW-Authenticate": "Bearer"},
        )
        async with self.db.begin():
            user = await self.repository.get_by_email_for_update(str(data.email))

            if user is None:
                raise invalid_credentials_exception

            plain_password = data.password.get_secret_value()
            is_password_valid = await run_in_threadpool(
                verify_password,
                plain_password,
                user.password_hash,
            )

            if not is_password_valid or user.registration_expired(datetime.now(UTC)):
                raise invalid_credentials_exception

            return self.issue_session(user)

    def issue_session(self, user: User) -> TokenPairResponse:
        """Stage a session in the caller's authentication transaction."""
        settings = get_settings()
        refresh_token = generate_refresh_token()
        refresh_token_hash = hash_refresh_token(refresh_token)
        refresh_token_lifetime = timedelta(days=settings.refresh_token_expire_days)
        expires_at = datetime.now(UTC) + refresh_token_lifetime
        user_id = user.id
        access_token = create_access_token(subject=str(user_id))

        self.sessions_repository.add(
            user_id=user_id,
            refresh_token_hash=refresh_token_hash,
            expires_at=expires_at,
        )

        return TokenPairResponse(
            access_token=access_token,
            refresh_token=refresh_token,
        )

    async def refresh_tokens(
        self,
        data: RefreshTokenRequest,
    ) -> TokenPairResponse:
        invalid_refresh_token_exception = HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid refresh token",
        )

        current_refresh_token = data.refresh_token.get_secret_value()
        current_token_hash = hash_refresh_token(current_refresh_token)

        new_refresh_token = generate_refresh_token()
        new_token_hash = hash_refresh_token(new_refresh_token)

        user_id = await self.sessions_repository.rotate(
            current_token_hash=current_token_hash,
            new_token_hash=new_token_hash,
            now=datetime.now(UTC),
        )

        if user_id is None:
            raise invalid_refresh_token_exception

        access_token = create_access_token(subject=str(user_id))

        return TokenPairResponse(
            access_token=access_token,
            refresh_token=new_refresh_token,
        )

    async def logout_session(
        self,
        data: RefreshTokenRequest,
    ) -> None:
        refresh_token = data.refresh_token.get_secret_value()
        refresh_token_hash = hash_refresh_token(refresh_token)

        await self.sessions_repository.revoke_by_token_hash(
            refresh_token_hash=refresh_token_hash,
            revoked_at=datetime.now(UTC),
        )

    async def request_email_verification(
        self,
        data: EmailVerificationRequest,
    ) -> EmailVerificationDelivery | None:
        if get_settings().mailtrap_live_otp_enabled:
            return None
        async with self.db.begin():
            user = await self.repository.get_by_email_for_update(str(data.email))

            if user is None or not self._can_verify(user, data.registration_proof):
                return None

            now = datetime.now(UTC)
            await self.email_verification_repository.revoke_unused_for_user(
                user_id=user.id,
                revoked_at=now,
            )
            delivery = self._add_email_verification_token(user=user, now=now)

        return delivery

    async def confirm_email_verification(
        self,
        data: EmailVerificationConfirm,
    ) -> bool:
        """Confirm a link and report whether it consumed a pending signup."""
        invalid_token_exception = HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid or expired email verification token.",
        )
        if get_settings().mailtrap_live_otp_enabled:
            raise invalid_token_exception
        verification_token = data.token.get_secret_value()
        token_hash = hash_email_verification_token(verification_token)

        async with self.db.begin():
            target = (
                await self.email_verification_repository.get_valid_target_by_token_hash(
                    token_hash=token_hash,
                    now=datetime.now(UTC),
                )
            )

            if target is None:
                raise invalid_token_exception

            user_id, target_email = target
            user = await self.repository.get_by_id_for_update(user_id)

            if (
                user is None
                or user.email.strip().lower() != target_email.strip().lower()
                or not self._can_verify(user, data.registration_proof)
            ):
                raise invalid_token_exception

            now = datetime.now(UTC)
            consumed_user_id = await self.email_verification_repository.consume_valid(
                token_hash=token_hash,
                now=now,
            )

            if consumed_user_id != user.id:
                raise invalid_token_exception

            consumed_registration = user.registration_secret is not None
            await self._activate(user, now)
            return consumed_registration

    async def request_email_verification_otp(
        self,
        data: EmailVerificationOtpRequest,
    ) -> EmailOtpDelivery | None:
        self._ensure_email_otp_configured()

        async with self.db.begin():
            user = await self.repository.get_by_email_for_update(str(data.email))

            if user is None or not self._can_verify(user, data.registration_proof):
                return None

            try:
                return await self.email_otp_service.issue_challenge_in_transaction(
                    user_id=user.id,
                    purpose=EmailOtpPurpose.EMAIL_VERIFICATION,
                    target_email=user.email,
                    deadline=user.registration_expires_at,
                )
            except (EmailOtpResendCooldownError, EmailOtpDeliveryLimitError):
                return None

    async def confirm_email_verification_otp(
        self,
        data: EmailVerificationOtpConfirm,
    ) -> None:
        self._ensure_email_otp_configured()
        confirmed = False

        async with self.db.begin():
            user = await self.repository.get_by_email_for_update(str(data.email))

            if user is not None and self._can_verify(user, data.registration_proof):
                confirmed = (
                    await self.email_otp_service.verify_and_consume_in_transaction(
                        user_id=user.id,
                        purpose=EmailOtpPurpose.EMAIL_VERIFICATION,
                        target_email=user.email,
                        code=data.code,
                    )
                )

                if confirmed:
                    await self._activate(user, datetime.now(UTC))

        if not confirmed:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid or expired email verification code.",
            )

    async def request_password_reset(
        self,
        data: PasswordResetRequest,
    ) -> PasswordResetDelivery | None:
        settings = get_settings()
        if settings.mailtrap_live_otp_enabled:
            return None

        async with self.db.begin():
            user = await self.repository.get_by_email_for_update(str(data.email))

            if user is None or user.registration_expired(datetime.now(UTC)):
                return None

            now = datetime.now(UTC)
            await self.password_reset_repository.revoke_unused_for_user(
                user_id=user.id,
                revoked_at=now,
            )

            reset_token = generate_password_reset_token()
            reset_token_hash = hash_password_reset_token(reset_token)
            expires_at = now + timedelta(
                minutes=settings.password_reset_token_expire_minutes
            )

            if user.registration_expires_at is not None:
                expires_at = min(expires_at, user.registration_expires_at)
            self.password_reset_repository.add(
                user_id=user.id,
                token_hash=reset_token_hash,
                expires_at=expires_at,
            )

            recipient_email = user.email

        return PasswordResetDelivery(
            recipient_email=recipient_email,
            reset_token=SecretStr(reset_token),
        )

    async def request_password_reset_otp(
        self,
        data: PasswordResetOtpRequest,
    ) -> EmailOtpDelivery | None:
        self._ensure_password_reset_otp_configured()

        async with self.db.begin():
            user = await self.repository.get_by_email_for_update(str(data.email))

            if user is None or user.registration_expired(datetime.now(UTC)):
                return None

            try:
                return await self.email_otp_service.issue_challenge_in_transaction(
                    user_id=user.id,
                    purpose=EmailOtpPurpose.PASSWORD_RESET,
                    target_email=user.email,
                    deadline=user.registration_expires_at,
                )
            except (EmailOtpResendCooldownError, EmailOtpDeliveryLimitError):
                return None

    async def confirm_password_reset(
        self,
        data: PasswordResetConfirm,
    ) -> None:
        invalid_reset_token_exception = HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid or expired password reset token.",
        )
        if get_settings().mailtrap_live_otp_enabled:
            raise invalid_reset_token_exception
        reset_token = data.token.get_secret_value()
        reset_token_hash = hash_password_reset_token(reset_token)
        new_password = data.new_password.get_secret_value()

        async with self.db.begin():
            user_id = (
                await self.password_reset_repository.get_valid_user_id_by_token_hash(
                    token_hash=reset_token_hash,
                    now=datetime.now(UTC),
                )
            )

            if user_id is None:
                raise invalid_reset_token_exception

            user = await self.repository.get_by_id_for_update(user_id)

            if user is None or user.registration_expired(datetime.now(UTC)):
                raise invalid_reset_token_exception

            now = datetime.now(UTC)
            consumed_user_id = await self.password_reset_repository.consume_valid(
                token_hash=reset_token_hash,
                now=now,
            )

            if consumed_user_id != user.id:
                raise invalid_reset_token_exception

            await self._reset_password(user, new_password)

    async def _reset_password(self, user: User, new_password: str) -> None:
        if await run_in_threadpool(verify_password, new_password, user.password_hash):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="New password must be different from the current password.",
            )
        password_hash = await run_in_threadpool(hash_password, new_password)
        now = datetime.now(UTC)
        if user.registration_expires_at is not None:
            # The mailbox owner can recover a pending signup without inheriting
            # credentials, name, or sessions from the person who first submitted it.
            # A reset is not an email-verification event.
            await self.repository.restart_pending_registration(
                user, password_hash=password_hash, full_name=None
            )
            self._begin_attempt(user, now)
            return
        self.repository.set_password_hash(user=user, password_hash=password_hash)
        await self.sessions_repository.revoke_all_for_user(
            user_id=user.id, revoked_at=now
        )
        await self.email_otp_service.revoke_unused_for_user_in_transaction(
            user_id=user.id, purpose=EmailOtpPurpose.PASSWORD_RESET
        )
        await self.password_reset_repository.revoke_unused_for_user(
            user_id=user.id, revoked_at=now
        )

    async def confirm_password_reset_otp(
        self,
        data: PasswordResetOtpConfirm,
    ) -> None:
        self._ensure_password_reset_otp_configured()
        confirmed = False

        async with self.db.begin():
            user = await self.repository.get_by_email_for_update(str(data.email))

            if user is not None and not user.registration_expired(datetime.now(UTC)):
                confirmed = (
                    await self.email_otp_service.verify_and_consume_in_transaction(
                        user_id=user.id,
                        purpose=EmailOtpPurpose.PASSWORD_RESET,
                        target_email=user.email,
                        code=data.code,
                    )
                )

                if confirmed:
                    await self._reset_password(
                        user, data.new_password.get_secret_value()
                    )

        if not confirmed:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Invalid or expired password reset code.",
            )
