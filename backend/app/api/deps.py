import uuid
from datetime import UTC, datetime
from typing import Annotated

from fastapi import Depends, Header, HTTPException, Request, status
from fastapi.security import OAuth2PasswordBearer
from jwt.exceptions import InvalidTokenError
from pydantic import EmailStr, TypeAdapter, ValidationError
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.auth_abuse import AuthAbuseAction, AuthAbuseDimension
from app.core.config import Settings, get_settings
from app.core.security import decode_access_token, normalize_auth_abuse_identifier
from app.db.session import get_db
from app.integrations.email_verification_mailer import EmailVerificationMailer
from app.integrations.email_verification_otp_mailer import (
    EmailVerificationOtpMailer,
)
from app.integrations.mailtrap_api_mailer import (
    MailtrapApiMailer,
    MailtrapLiveOtpMailer,
)
from app.integrations.tarelino_mail import mail_locale
from app.integrations.meal_plan_generation import MealPlanGenerationProvider
from app.integrations.openai_meal_plan_generation import OpenAIMealPlanProvider
from app.integrations.openai_recipe_generation import OpenAIRecipeGenerationProvider
from app.integrations.password_reset_mailer import PasswordResetMailer
from app.integrations.password_reset_otp_mailer import PasswordResetOtpMailer
from app.integrations.recipe_generation import RecipeGenerationProvider
from app.integrations.smtp_email_verification_mailer import (
    SmtpEmailVerificationMailer,
)
from app.integrations.smtp_email_verification_otp_mailer import (
    SmtpEmailVerificationOtpMailer,
)
from app.integrations.smtp_password_reset_mailer import SmtpPasswordResetMailer
from app.integrations.smtp_password_reset_otp_mailer import SmtpPasswordResetOtpMailer
from app.models.user import User
from app.repositories.users import UsersRepository
from app.services.auth_abuse import (
    AuthAbuseConfigurationError,
    AuthAbuseLimitExceeded,
    AuthAbuseProtectionService,
)


oauth2_scheme = OAuth2PasswordBearer(
    tokenUrl="/api/v1/auth/login",
)

_AUTH_ABUSE_LIMIT_DETAIL = "Too many authentication requests. Please try again later."
_AUTH_ABUSE_UNAVAILABLE_DETAIL = "Authentication protection is unavailable"


def _get_mailtrap_api_config(
    settings: Settings,
    *,
    detail: str,
) -> tuple[str, int, str] | None:
    api_token = None
    if settings.mailtrap_api_token is not None:
        api_token = settings.mailtrap_api_token.get_secret_value().strip() or None

    sandbox_id = settings.mailtrap_sandbox_id
    if api_token is None and sandbox_id is None:
        return None

    from_email = (settings.smtp_from_email or "").strip()
    if api_token is None or sandbox_id is None or not from_email:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=detail,
        )

    try:
        from_email = str(TypeAdapter(EmailStr).validate_python(from_email))
    except ValidationError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=detail,
        ) from exc

    return api_token, sandbox_id, from_email


def get_direct_client_ip(request: Request) -> str:
    """Use only the ASGI peer address.

    Forwarded headers remain untrusted until a deployment defines explicit
    trusted proxies. Container launch commands disable Uvicorn proxy parsing.
    """
    if request.client is None:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=_AUTH_ABUSE_UNAVAILABLE_DETAIL,
        )

    try:
        return normalize_auth_abuse_identifier(
            dimension=AuthAbuseDimension.IP,
            identifier=request.client.host,
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=_AUTH_ABUSE_UNAVAILABLE_DETAIL,
        ) from exc


async def enforce_auth_abuse_limit(
    *,
    db: AsyncSession,
    action: AuthAbuseAction,
    client_ip: str,
    email: str | None = None,
    user_id: uuid.UUID | None = None,
    login_dimension: AuthAbuseDimension | None = None,
) -> None:
    identifiers = {
        AuthAbuseDimension.IP: client_ip,
    }
    if email is not None:
        identifiers[AuthAbuseDimension.EMAIL] = email
    if user_id is not None:
        identifiers[AuthAbuseDimension.USER] = str(user_id)

    settings = get_settings()
    if login_dimension is not None:
        # Google login charges the IP before verification, then the trusted
        # email separately. Both share the existing password-login budgets.
        assert action is AuthAbuseAction.LOGIN
        settings = settings.model_copy(
            update={
                "auth_abuse_policies": [
                    p
                    for p in settings.auth_abuse_policies
                    if p.action is action and p.dimension is login_dimension
                ]
            }
        )
    service = AuthAbuseProtectionService(db, settings=settings)
    try:
        await service.enforce(
            action=action,
            identifiers=identifiers,
        )
    except AuthAbuseLimitExceeded as exc:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=_AUTH_ABUSE_LIMIT_DETAIL,
            headers={"Retry-After": str(exc.retry_after_seconds)},
        ) from exc
    except AuthAbuseConfigurationError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=_AUTH_ABUSE_UNAVAILABLE_DETAIL,
        ) from exc


def get_recipe_generation_provider() -> RecipeGenerationProvider:
    settings = get_settings()

    if settings.openai_api_key is None:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="AI recipe generation is not configured",
        )

    api_key = settings.openai_api_key.get_secret_value().strip()
    model = settings.openai_model.strip()

    if not api_key or not model:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="AI recipe generation is not configured",
        )

    return OpenAIRecipeGenerationProvider(
        api_key=api_key,
        model=model,
        timeout_seconds=settings.ai_request_timeout_seconds,
    )


def get_meal_plan_generation_provider() -> MealPlanGenerationProvider:
    settings = get_settings()
    key = settings.openai_meal_plan_api_key
    if key is None:
        key = settings.openai_api_key
    api_key = key.get_secret_value().strip() if key else ""
    model = (settings.openai_meal_plan_model or "").strip()
    if not api_key or not model:
        raise HTTPException(503, "AI meal plan preview is not configured")
    return OpenAIMealPlanProvider(
        api_key=api_key,
        model=model,
        timeout_seconds=settings.ai_request_timeout_seconds,
        reasoning_effort=settings.openai_meal_plan_reasoning_effort,
    )


def get_email_verification_mailer() -> EmailVerificationMailer | None:
    settings = get_settings()
    if settings.mailtrap_live_otp_enabled:
        return None

    detail = "Email verification delivery is not configured"
    mailtrap_config = _get_mailtrap_api_config(settings, detail=detail)
    verification_url_base = (settings.email_verification_url_base or "").strip()
    if mailtrap_config is not None:
        if not verification_url_base:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail=detail,
            )
        api_token, sandbox_id, from_email = mailtrap_config
        try:
            return MailtrapApiMailer(
                api_token=api_token,
                sandbox_id=sandbox_id,
                from_email=from_email,
                verification_url_base=verification_url_base,
            )
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail=detail,
            ) from exc

    host = (settings.smtp_host or "").strip()
    from_email = (settings.smtp_from_email or "").strip()
    username = (settings.smtp_username or "").strip() or None
    password = None

    if settings.smtp_password is not None:
        password = settings.smtp_password.get_secret_value().strip() or None

    if not host or not from_email or not verification_url_base:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Email verification delivery is not configured",
        )

    try:
        from_email = str(TypeAdapter(EmailStr).validate_python(from_email))
    except ValidationError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Email verification delivery is not configured",
        ) from exc

    if (username is None) != (password is None):
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Email verification delivery is not configured",
        )

    try:
        return SmtpEmailVerificationMailer(
            host=host,
            port=settings.smtp_port,
            username=username,
            password=password,
            from_email=from_email,
            starttls=settings.smtp_starttls,
            verification_url_base=verification_url_base,
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Email verification delivery is not configured",
        ) from exc


def _live_otp_mailer(settings: Settings, language: str | None) -> MailtrapLiveOtpMailer:
    if not settings.mailtrap_live_api_token or not settings.live_otp_recipients:
        raise HTTPException(status_code=503, detail="Code delivery is not configured")
    return MailtrapLiveOtpMailer(
        token=settings.mailtrap_live_api_token,
        recipients=settings.live_otp_recipients,
        locale=mail_locale(language, settings.mailtrap_live_default_locale),
    )


def get_email_verification_otp_mailer(
    accept_language: Annotated[str | None, Header()] = None,
) -> EmailVerificationOtpMailer:
    settings = get_settings()
    if settings.mailtrap_live_otp_enabled:
        return _live_otp_mailer(settings, accept_language)

    detail = "Email verification code delivery is not configured"
    mailtrap_config = _get_mailtrap_api_config(settings, detail=detail)
    if mailtrap_config is not None:
        api_token, sandbox_id, from_email = mailtrap_config
        return MailtrapApiMailer(
            api_token=api_token,
            sandbox_id=sandbox_id,
            from_email=from_email,
        )

    host = (settings.smtp_host or "").strip()
    from_email = (settings.smtp_from_email or "").strip()
    username = (settings.smtp_username or "").strip() or None
    password = None

    if settings.smtp_password is not None:
        password = settings.smtp_password.get_secret_value().strip() or None

    if not host or not from_email:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Email verification code delivery is not configured",
        )

    try:
        from_email = str(TypeAdapter(EmailStr).validate_python(from_email))
    except ValidationError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Email verification code delivery is not configured",
        ) from exc

    if (username is None) != (password is None):
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Email verification code delivery is not configured",
        )

    return SmtpEmailVerificationOtpMailer(
        host=host,
        port=settings.smtp_port,
        username=username,
        password=password,
        from_email=from_email,
        starttls=settings.smtp_starttls,
    )


def get_password_reset_mailer() -> PasswordResetMailer | None:
    settings = get_settings()
    if settings.mailtrap_live_otp_enabled:
        return None

    detail = "Password reset delivery is not configured"
    mailtrap_config = _get_mailtrap_api_config(settings, detail=detail)
    reset_url_base = (settings.password_reset_url_base or "").strip()
    if mailtrap_config is not None:
        if not reset_url_base:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail=detail,
            )
        api_token, sandbox_id, from_email = mailtrap_config
        try:
            return MailtrapApiMailer(
                api_token=api_token,
                sandbox_id=sandbox_id,
                from_email=from_email,
                reset_url_base=reset_url_base,
            )
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail=detail,
            ) from exc

    host = (settings.smtp_host or "").strip()
    from_email = (settings.smtp_from_email or "").strip()
    username = (settings.smtp_username or "").strip() or None
    password = None

    if settings.smtp_password is not None:
        password = settings.smtp_password.get_secret_value().strip() or None

    if not host or not from_email or not reset_url_base:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Password reset delivery is not configured",
        )

    try:
        from_email = str(TypeAdapter(EmailStr).validate_python(from_email))
    except ValidationError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Password reset delivery is not configured",
        ) from exc

    if (username is None) != (password is None):
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Password reset delivery is not configured",
        )

    try:
        return SmtpPasswordResetMailer(
            host=host,
            port=settings.smtp_port,
            username=username,
            password=password,
            from_email=from_email,
            starttls=settings.smtp_starttls,
            reset_url_base=reset_url_base,
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Password reset delivery is not configured",
        ) from exc


def get_password_reset_otp_mailer(
    accept_language: Annotated[str | None, Header()] = None,
) -> PasswordResetOtpMailer:
    settings = get_settings()
    if settings.mailtrap_live_otp_enabled:
        return _live_otp_mailer(settings, accept_language)

    detail = "Password reset code delivery is not configured"
    mailtrap_config = _get_mailtrap_api_config(settings, detail=detail)
    if mailtrap_config is not None:
        api_token, sandbox_id, from_email = mailtrap_config
        return MailtrapApiMailer(
            api_token=api_token,
            sandbox_id=sandbox_id,
            from_email=from_email,
        )

    host = (settings.smtp_host or "").strip()
    from_email = (settings.smtp_from_email or "").strip()
    username = (settings.smtp_username or "").strip() or None
    password = None

    if settings.smtp_password is not None:
        password = settings.smtp_password.get_secret_value().strip() or None

    if not host or not from_email:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Password reset code delivery is not configured",
        )

    try:
        from_email = str(TypeAdapter(EmailStr).validate_python(from_email))
    except ValidationError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Password reset code delivery is not configured",
        ) from exc

    if (username is None) != (password is None):
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Password reset code delivery is not configured",
        )

    return SmtpPasswordResetOtpMailer(
        host=host,
        port=settings.smtp_port,
        username=username,
        password=password,
        from_email=from_email,
        starttls=settings.smtp_starttls,
    )


async def get_current_user(
    token: str = Depends(oauth2_scheme),
    db: AsyncSession = Depends(get_db),
) -> User:
    credentials_exception = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Could not validate credentials",
        headers={"WWW-Authenticate": "Bearer"},
    )

    try:
        payload = decode_access_token(token)
        subject = payload.get("sub")

        if subject is None:
            raise credentials_exception

        user_id = uuid.UUID(str(subject))

    except (InvalidTokenError, ValueError):
        raise credentials_exception

    repository = UsersRepository(db)
    user = await repository.get_by_id(user_id)

    if user is None or user.registration_expired(datetime.now(UTC)):
        raise credentials_exception

    return user


PRODUCT_ACCESS_RESPONSES = {
    status.HTTP_403_FORBIDDEN: {"description": "email_verification_required"}
}


async def get_product_user(current_user: User = Depends(get_current_user)) -> User:
    """Keep an authenticated session usable for verification and recovery."""
    if current_user.email_verification_required:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="email_verification_required",
        )
    return current_user
