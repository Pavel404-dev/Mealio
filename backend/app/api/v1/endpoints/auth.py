from fastapi import (
    APIRouter,
    BackgroundTasks,
    Depends,
    Header,
    HTTPException,
    Response,
    status,
)
from fastapi.responses import JSONResponse
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import (
    PRODUCT_ACCESS_RESPONSES,
    enforce_auth_abuse_limit,
    get_product_user,
    get_current_user,
    get_direct_client_ip,
    get_email_verification_mailer,
    get_email_verification_otp_mailer,
    get_password_reset_mailer,
    get_password_reset_otp_mailer,
)
from app.core.auth_abuse import AuthAbuseAction, AuthAbuseDimension
from app.core.config import get_settings
from app.core.security import generate_registration_proof
from app.db.session import get_db
from app.integrations.email_verification_mailer import EmailVerificationMailer
from app.integrations.verification_dispatch import (
    dispatch_link,
    dispatch_code,
    dispatch_reset_code,
)
from app.integrations.email_verification_otp_mailer import (
    EmailVerificationOtpMailer,
)
from app.integrations.password_reset_mailer import PasswordResetMailer
from app.integrations.password_reset_otp_mailer import PasswordResetOtpMailer
from app.models.user import User
from app.schemas.auth import (
    EmailVerificationConfirm,
    EmailVerificationOtpConfirm,
    EmailVerificationOtpRequest,
    EmailVerificationRequest,
    EmailVerificationRequestResponse,
    PasswordResetConfirm,
    PasswordResetOtpConfirm,
    PasswordResetOtpRequest,
    PasswordResetRequest,
    PasswordResetRequestResponse,
    GoogleChallengeResponse,
    GoogleClientConfig,
    GoogleSignInRequest,
    RefreshTokenRequest,
    TokenPairResponse,
    UserLogin,
    UserRegister,
)
from app.schemas.user import CurrentUserRead, UserRead, UserUpdate
from app.services.auth import AuthService
from app.services.google_auth import (
    GoogleAuthService,
    require_google_clients,
    verified_identity,
)
from app.services.users import UsersService


router = APIRouter(
    prefix="/auth",
    tags=["Auth"],
)

_PROOF_HEADER = "Registration-Proof"
_PROOF_DESCRIPTION = {
    _PROOF_HEADER: {
        "description": "Opaque enrollment proof for email verification. Keep in memory only.",
        "schema": {"type": "string", "pattern": "^[a-f0-9]{128}$"},
    }
}

_PILOT_LINK_MESSAGE = "Open Tarelino and request a six-digit code instead."
_PILOT_CODE_MESSAGE = "If eligible, check your inbox for a six-digit code."
_EMAIL_VERIFICATION_REQUEST_MESSAGE = (
    "If verification is needed for that email, "
    "verification instructions have been sent."
)
_EMAIL_VERIFICATION_OTP_REQUEST_MESSAGE = (
    "If verification is needed for that email, a verification code has been sent."
)
_PASSWORD_RESET_REQUEST_MESSAGE = (
    "If an account with that email exists, password reset instructions have been sent."
)
_PASSWORD_RESET_OTP_REQUEST_MESSAGE = (
    "If an account with that email exists, a password reset code has been sent."
)


@router.post(
    "/registration-requests",
    responses={202: {"headers": _PROOF_DESCRIPTION}},
    response_model=EmailVerificationRequestResponse,
    status_code=status.HTTP_202_ACCEPTED,
)
async def request_registration(
    payload: UserRegister,
    response: Response,
    background_tasks: BackgroundTasks,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
    mailer: EmailVerificationMailer | None = Depends(get_email_verification_mailer),
) -> EmailVerificationRequestResponse:
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.REGISTER,
        client_ip=client_ip,
        email=str(payload.email),
    )
    delivery, proof = await AuthService(db).request_registration(payload)
    response.headers[_PROOF_HEADER] = proof.get_secret_value()
    response.headers["Cache-Control"] = "no-store"
    if delivery is not None and mailer is not None:
        background_tasks.add_task(dispatch_link, mailer, delivery)
    return EmailVerificationRequestResponse(
        message=(
            "Request a code to verify your email or sign in to an existing account."
            if get_settings().mailtrap_code_only_signup
            else "If registration is possible, verification instructions will be sent."
        )
    )


def select_registration_protocol(
    registration_protocol: str | None = Header(default=None),
) -> bool:
    # Alpha 8 may be installed before the sandbox is upgraded. Never retry
    # credentials against another endpoint or downgrade an unknown protocol.
    settings = get_settings()
    if registration_protocol == "proof-v1" and settings.mailtrap_code_only_signup:
        return True
    if registration_protocol is not None or not settings.legacy_registration_enabled:
        raise HTTPException(
            status_code=status.HTTP_410_GONE,
            detail="registration_client_update_required",
        )
    return False


@router.post(
    "/register",
    responses={
        202: {"model": EmailVerificationRequestResponse, "headers": _PROOF_DESCRIPTION}
    },
    response_model=UserRead,
    deprecated=True,
    status_code=status.HTTP_201_CREATED,
)
async def register_user(
    payload: UserRegister,
    response: Response,
    background_tasks: BackgroundTasks,
    use_proof: bool = Depends(select_registration_protocol),
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
    mailer: EmailVerificationMailer | None = Depends(get_email_verification_mailer),
):
    if use_proof:
        accepted = await request_registration(
            payload, response, background_tasks, db, client_ip, mailer
        )
        return JSONResponse(
            status_code=status.HTTP_202_ACCEPTED,
            content=accepted.model_dump(mode="json"),
            headers=dict(response.headers),
        )

    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.REGISTER,
        client_ip=client_ip,
        email=str(payload.email),
    )
    service = AuthService(db)
    result = await service.register_user(payload)

    if result.delivery is not None and mailer is not None:
        background_tasks.add_task(dispatch_link, mailer, result.delivery)

    return result.user


@router.post(
    "/login",
    response_model=TokenPairResponse,
)
async def login_user(
    payload: UserLogin,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
):
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.LOGIN,
        client_ip=client_ip,
        email=str(payload.email),
    )
    service = AuthService(db)

    return await service.login_user(payload)


@router.get("/google/config")
async def google_config(response: Response) -> GoogleClientConfig:
    response.headers["Cache-Control"] = "no-store"
    clients = get_settings().google_clients
    return GoogleClientConfig(web_client_id=clients[0] if clients else None)


async def _limit_google_ip(
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
) -> str:
    require_google_clients()
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.LOGIN,
        client_ip=client_ip,
        login_dimension=AuthAbuseDimension.IP,
    )
    return client_ip


@router.post("/google/challenge", dependencies=[Depends(_limit_google_ip)])
async def google_challenge(
    response: Response, db: AsyncSession = Depends(get_db)
) -> GoogleChallengeResponse:
    response.headers["Cache-Control"] = "no-store"
    return GoogleChallengeResponse(nonce=await GoogleAuthService(db).challenge())


@router.post(
    "/google",
    responses={
        401: {"description": "invalid_google_token or invalid_credentials"},
        403: {"description": "google_account_unavailable"},
        409: {"description": "google_password_required"},
        429: {"description": "Sign-in rate limit exceeded"},
        503: {"description": "google_unavailable"},
    },
)
async def google_sign_in(
    payload: GoogleSignInRequest,
    response: Response,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(_limit_google_ip),
) -> TokenPairResponse:
    identity = await verified_identity(payload)
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.LOGIN,
        client_ip=client_ip,
        email=identity.email,
        login_dimension=AuthAbuseDimension.EMAIL,
    )
    response.headers["Cache-Control"] = "no-store"
    return await GoogleAuthService(db).sign_in(identity, payload)


@router.post(
    "/refresh",
    response_model=TokenPairResponse,
)
async def refresh_tokens(
    payload: RefreshTokenRequest,
    db: AsyncSession = Depends(get_db),
):
    service = AuthService(db)

    return await service.refresh_tokens(payload)


@router.post(
    "/logout",
    status_code=status.HTTP_204_NO_CONTENT,
    response_class=Response,
)
async def logout_user(
    payload: RefreshTokenRequest,
    db: AsyncSession = Depends(get_db),
) -> None:
    service = AuthService(db)

    await service.logout_session(payload)


@router.post(
    "/email-verification/request",
    response_model=EmailVerificationRequestResponse,
    status_code=status.HTTP_202_ACCEPTED,
)
async def request_email_verification(
    payload: EmailVerificationRequest,
    background_tasks: BackgroundTasks,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
    mailer: EmailVerificationMailer | None = Depends(get_email_verification_mailer),
) -> EmailVerificationRequestResponse:
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.EMAIL_VERIFICATION_REQUEST,
        client_ip=client_ip,
        email=str(payload.email),
    )
    service = AuthService(db)
    delivery = await service.request_email_verification(payload)

    if delivery is not None and mailer is not None:
        background_tasks.add_task(dispatch_link, mailer, delivery)

    return EmailVerificationRequestResponse(
        message=_PILOT_LINK_MESSAGE
        if get_settings().mailtrap_live_otp_enabled
        else _EMAIL_VERIFICATION_REQUEST_MESSAGE,
    )


@router.post(
    "/email-verification/confirm",
    status_code=status.HTTP_204_NO_CONTENT,
    response_class=Response,
)
async def confirm_email_verification(
    payload: EmailVerificationConfirm,
    response: Response,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
) -> None:
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.EMAIL_VERIFICATION_CONFIRM,
        client_ip=client_ip,
    )
    service = AuthService(db)

    if await service.confirm_email_verification(payload):
        # A link has no email in its URL. Only discard the client's current
        # proof if this link actually activated that registration.
        response.headers["Registration-Consumed"] = "1"


@router.post(
    "/email-verification/otp/request",
    response_model=EmailVerificationRequestResponse,
    status_code=status.HTTP_202_ACCEPTED,
    responses={
        status.HTTP_202_ACCEPTED: {
            "headers": {
                "Retry-After": {
                    "description": "Wait this many seconds before requesting another code.",
                    "schema": {"type": "integer", "minimum": 1, "maximum": 3600},
                }
            }
        }
    },
)
async def request_email_verification_otp(
    payload: EmailVerificationOtpRequest,
    background_tasks: BackgroundTasks,
    response: Response,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
    mailer: EmailVerificationOtpMailer = Depends(get_email_verification_otp_mailer),
) -> EmailVerificationRequestResponse:
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.EMAIL_VERIFICATION_REQUEST,
        client_ip=client_ip,
        email=str(payload.email),
    )
    service = AuthService(db)
    delivery = await service.request_email_verification_otp(payload)

    if delivery is not None:
        background_tasks.add_task(dispatch_code, mailer, delivery)

    # Always expose the policy, never a user-specific delivery timestamp.
    response.headers["Retry-After"] = str(
        get_settings().email_otp_resend_cooldown_seconds
    )
    return EmailVerificationRequestResponse(
        message=_PILOT_CODE_MESSAGE
        if get_settings().mailtrap_live_otp_enabled
        else _EMAIL_VERIFICATION_OTP_REQUEST_MESSAGE,
    )


@router.post(
    "/email-verification/otp/confirm",
    status_code=status.HTTP_204_NO_CONTENT,
    response_class=Response,
)
async def confirm_email_verification_otp(
    payload: EmailVerificationOtpConfirm,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
) -> None:
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.EMAIL_VERIFICATION_CONFIRM,
        client_ip=client_ip,
    )
    service = AuthService(db)

    await service.confirm_email_verification_otp(payload)


@router.post(
    "/password-reset/request",
    response_model=PasswordResetRequestResponse,
    status_code=status.HTTP_202_ACCEPTED,
)
async def request_password_reset(
    payload: PasswordResetRequest,
    background_tasks: BackgroundTasks,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
    mailer: PasswordResetMailer | None = Depends(get_password_reset_mailer),
) -> PasswordResetRequestResponse:
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.PASSWORD_RESET_REQUEST,
        client_ip=client_ip,
        email=str(payload.email),
    )
    service = AuthService(db)
    delivery = await service.request_password_reset(payload)

    if delivery is not None and mailer is not None:
        background_tasks.add_task(
            mailer.send_password_reset,
            recipient_email=delivery.recipient_email,
            reset_token=delivery.reset_token,
        )

    return PasswordResetRequestResponse(
        message=_PILOT_LINK_MESSAGE
        if get_settings().mailtrap_live_otp_enabled
        else _PASSWORD_RESET_REQUEST_MESSAGE,
    )


@router.post(
    "/password-reset/otp/request",
    response_model=PasswordResetRequestResponse,
    status_code=status.HTTP_202_ACCEPTED,
)
async def request_password_reset_otp(
    payload: PasswordResetOtpRequest,
    background_tasks: BackgroundTasks,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
    mailer: PasswordResetOtpMailer = Depends(get_password_reset_otp_mailer),
) -> PasswordResetRequestResponse:
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.PASSWORD_RESET_REQUEST,
        client_ip=client_ip,
        email=str(payload.email),
    )
    service = AuthService(db)
    delivery = await service.request_password_reset_otp(payload)

    if delivery is not None:
        background_tasks.add_task(dispatch_reset_code, mailer, delivery)

    return PasswordResetRequestResponse(
        message=_PILOT_CODE_MESSAGE
        if get_settings().mailtrap_live_otp_enabled
        else _PASSWORD_RESET_OTP_REQUEST_MESSAGE,
    )


@router.post(
    "/password-reset/confirm",
    status_code=status.HTTP_204_NO_CONTENT,
    response_class=Response,
)
async def confirm_password_reset(
    payload: PasswordResetConfirm,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
) -> None:
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.PASSWORD_RESET_CONFIRM,
        client_ip=client_ip,
    )
    service = AuthService(db)

    await service.confirm_password_reset(payload)


@router.post(
    "/password-reset/otp/confirm",
    status_code=status.HTTP_204_NO_CONTENT,
    response_class=Response,
)
async def confirm_password_reset_otp(
    payload: PasswordResetOtpConfirm,
    db: AsyncSession = Depends(get_db),
    client_ip: str = Depends(get_direct_client_ip),
) -> None:
    await enforce_auth_abuse_limit(
        db=db,
        action=AuthAbuseAction.PASSWORD_RESET_CONFIRM,
        client_ip=client_ip,
        email=str(payload.email),
    )
    service = AuthService(db)

    await service.confirm_password_reset_otp(payload)


@router.get(
    "/me",
    response_model=CurrentUserRead,
    responses={200: {"headers": _PROOF_DESCRIPTION}},
)
async def read_current_user(
    response: Response,
    current_user: User = Depends(get_current_user),
):
    if current_user.registration_secret is not None:
        response.headers[_PROOF_HEADER] = generate_registration_proof(
            current_user.registration_secret
        )
    response.headers["Cache-Control"] = "no-store"
    return current_user


@router.patch(
    "/me",
    response_model=UserRead,
    responses=PRODUCT_ACCESS_RESPONSES,
)
async def update_current_user(
    payload: UserUpdate,
    current_user: User = Depends(get_product_user),
    db: AsyncSession = Depends(get_db),
):
    service = UsersService(db)

    return await service.update_user(
        user_id=current_user.id,
        data=payload,
    )
