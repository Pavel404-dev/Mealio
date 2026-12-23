import logging
from datetime import UTC, datetime
from enum import Enum
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

import httpx
from pydantic import SecretStr

from app.integrations.email_verification_otp_mailer import (
    EmailVerificationOtpDeliveryError,
)
from app.integrations.tarelino_mail import render_otp_email
from app.integrations.password_reset_otp_mailer import (
    PasswordResetOtpDeliveryError,
)

_MAILTRAP_API_BASE_URL = "https://sandbox.api.mailtrap.io"
_MAILTRAP_API_TIMEOUT_SECONDS = 10
_logger = logging.getLogger(__name__)


class _Message(Enum):
    VERIFICATION_LINK = "Tarelino email verification link"
    VERIFICATION_CODE = "Tarelino email verification code"
    RESET_LINK = "Tarelino password reset link"
    RESET_CODE = "Tarelino password reset code"


class MailtrapApiDeliveryError(RuntimeError):
    pass


class MailtrapApiMailer:
    def __init__(
        self,
        *,
        api_token: str,
        sandbox_id: int,
        from_email: str,
        verification_url_base: str | None = None,
        reset_url_base: str | None = None,
    ) -> None:
        normalized_token = api_token.strip()
        normalized_from_email = from_email.strip()

        if not normalized_token:
            raise ValueError("Mailtrap API token must not be blank")
        if sandbox_id < 1:
            raise ValueError("Mailtrap sandbox ID must be positive")
        if not normalized_from_email:
            raise ValueError("Mailtrap sender email must not be blank")

        self._api_token = normalized_token
        self._sandbox_id = sandbox_id
        self._from_email = normalized_from_email
        self._verification_url_base = self._validate_optional_url_base(
            verification_url_base,
            label="Email verification URL base",
        )
        self._reset_url_base = self._validate_optional_url_base(
            reset_url_base,
            label="Password reset URL base",
        )

    def send_email_verification(
        self,
        *,
        recipient_email: str,
        verification_token: SecretStr,
    ) -> None:
        if self._verification_url_base is None:
            raise ValueError("Email verification URL base is not configured")

        verification_url = self._build_url(
            self._verification_url_base,
            key="token",
            value=verification_token.get_secret_value(),
        )
        self._send(
            recipient_email=recipient_email,
            message=_Message.VERIFICATION_LINK,
            text=(
                "Open this link to verify your email address in Tarelino.\n\n"
                f"{verification_url}\n\n"
                "If the link has expired, open Tarelino and request a new link or code.\n\n"
                "If you did not request verification, ignore this email."
            ),
        )

    def send_email_verification_otp(
        self,
        *,
        recipient_email: str,
        verification_code: SecretStr,
        issued_at: datetime | None = None,
        expires_at: datetime,
    ) -> None:
        expiration = self._format_expiration(
            expires_at,
            label="Email verification code expiration",
        )
        code = verification_code.get_secret_value()

        try:
            self._send(
                recipient_email=recipient_email,
                message=_Message.VERIFICATION_CODE,
                text=(
                    "Enter this six-digit code in Tarelino to verify your email address.\n\n"
                    f"{code}\n\n"
                    f"This code expires at {expiration}. "
                    "If it has expired, request a new code in the app.\n\n"
                    "Never share this code. If you did not request it, ignore this email."
                ),
            )
        except MailtrapApiDeliveryError:
            raise EmailVerificationOtpDeliveryError(
                "Email verification code delivery failed"
            ) from None

    def send_password_reset(
        self,
        *,
        recipient_email: str,
        reset_token: SecretStr,
    ) -> None:
        if self._reset_url_base is None:
            raise ValueError("Password reset URL base is not configured")

        reset_url = self._build_url(
            self._reset_url_base,
            key="token",
            value=reset_token.get_secret_value(),
        )
        self._send(
            recipient_email=recipient_email,
            message=_Message.RESET_LINK,
            text=(
                "Open this link to choose a new password for Tarelino.\n\n"
                f"{reset_url}\n\n"
                'If the link has expired, open Tarelino, tap "Forgot password?" '
                "and request a new link or code.\n\n"
                "If you did not request a password reset, ignore this email."
            ),
        )

    def send_password_reset_otp(
        self,
        *,
        recipient_email: str,
        reset_code: SecretStr,
        issued_at: datetime | None = None,
        expires_at: datetime,
    ) -> None:
        expiration = self._format_expiration(
            expires_at,
            label="Password reset code expiration",
        )
        code = reset_code.get_secret_value()

        try:
            self._send(
                recipient_email=recipient_email,
                message=_Message.RESET_CODE,
                text=(
                    "Enter this six-digit code in Tarelino to reset your password.\n\n"
                    f"{code}\n\n"
                    f"This code expires at {expiration}. "
                    "If it has expired, request a new code in the app.\n\n"
                    "Never share this code. If you did not request it, ignore this email."
                ),
            )
        except MailtrapApiDeliveryError:
            raise PasswordResetOtpDeliveryError(
                "Password reset code delivery failed"
            ) from None

    def _send(self, *, recipient_email: str, message: _Message, text: str) -> None:
        _post_mail(
            url=f"{_MAILTRAP_API_BASE_URL}/api/send/{self._sandbox_id}",
            headers={"Api-Token": self._api_token, "User-Agent": "Mealio Backend"},
            payload={
                "from": {"email": self._from_email, "name": "Tarelino"},
                "to": [{"email": recipient_email}],
                "subject": message.value,
                "text": text,
                "category": "Mealio authentication",
            },
            purpose=message.name.lower(),
        )

    @staticmethod
    def _build_url(base_url: str, *, key: str, value: str) -> str:
        parts = urlsplit(base_url)
        query = [
            (query_key, query_value)
            for query_key, query_value in parse_qsl(
                parts.query,
                keep_blank_values=True,
            )
            if query_key != key
        ]
        query.append((key, value))
        return urlunsplit(
            (
                parts.scheme,
                parts.netloc,
                parts.path,
                urlencode(query),
                parts.fragment,
            )
        )

    @staticmethod
    def _validate_optional_url_base(value: str | None, *, label: str) -> str | None:
        if value is None:
            return None

        normalized_value = value.strip()
        parts = urlsplit(normalized_value)
        if parts.scheme not in {"http", "https"} or not parts.netloc:
            raise ValueError(f"{label} must be an absolute HTTP(S) URL")
        return normalized_value

    @staticmethod
    def _format_expiration(expires_at: datetime, *, label: str) -> str:
        if expires_at.tzinfo is None or expires_at.utcoffset() is None:
            raise ValueError(f"{label} must be timezone-aware")
        return expires_at.astimezone(UTC).strftime("%Y-%m-%d %H:%M UTC")


def _post_mail(
    *, url: str, headers: dict[str, str], payload: dict[str, object], purpose: str
) -> None:
    try:
        response = httpx.post(
            url,
            headers=headers,
            json=payload,
            timeout=_MAILTRAP_API_TIMEOUT_SECONDS,
            follow_redirects=False,
        )
        response.raise_for_status()
        result = response.json()
    except httpx.HTTPStatusError as exc:
        status = exc.response.status_code
        if status == 429:
            category = "rate_limited"
        elif status in (401, 403):
            category = "provider_auth"
        elif exc.response.is_server_error:
            category = "server_error"
        else:
            category = "http_error"
    except httpx.TimeoutException:
        category = "timeout"
    except httpx.HTTPError:
        category = "transport"
    except ValueError:
        category = "invalid_response"
    else:
        if isinstance(result, dict) and result.get("success") is True:
            return
        category = (
            "rejected"
            if isinstance(result, dict) and result.get("success") is False
            else "invalid_response"
        )

    # Provider errors can contain the sandbox URL or echo message content.
    _logger.error(
        "Mailtrap delivery failed purpose=%s category=%s",
        purpose,
        category,
    )
    raise MailtrapApiDeliveryError("Mailtrap API delivery failed")


class MailtrapLiveOtpMailer:
    """Transactional stream only. No link, sandbox or secondary delivery path."""

    def __init__(
        self, *, token: SecretStr, recipients: frozenset[str], locale: str
    ) -> None:
        self._token = token
        self._recipients = recipients
        self._locale = locale

    def send_email_verification_otp(
        self,
        *,
        recipient_email: str,
        verification_code: SecretStr,
        issued_at: datetime,
        expires_at: datetime,
    ) -> None:
        self._send(
            recipient_email,
            verification_code,
            issued_at=issued_at,
            expires_at=expires_at,
            reset=False,
        )

    def send_password_reset_otp(
        self,
        *,
        recipient_email: str,
        reset_code: SecretStr,
        issued_at: datetime,
        expires_at: datetime,
    ) -> None:
        self._send(
            recipient_email,
            reset_code,
            issued_at=issued_at,
            expires_at=expires_at,
            reset=True,
        )

    def _send(
        self,
        recipient: str,
        code: SecretStr,
        *,
        issued_at: datetime,
        expires_at: datetime,
        reset: bool,
    ) -> None:
        error = (
            PasswordResetOtpDeliveryError
            if reset
            else EmailVerificationOtpDeliveryError
        )
        if recipient not in self._recipients:
            raise error("Delivery outside Mailtrap pilot")
        purpose = "reset_code" if reset else "verification_code"
        try:
            content = render_otp_email(
                reset=reset,
                code=code.get_secret_value(),
                issued_at=issued_at,
                expires_at=expires_at,
                locale=self._locale,
            )
            _post_mail(
                url="https://send.api.mailtrap.io/api/send",
                headers={
                    "Authorization": f"Bearer {self._token.get_secret_value()}",
                    "User-Agent": "Tarelino Backend",
                },
                payload={
                    "from": {"name": "Tarelino", "email": "noreply@tarelino.app"},
                    "to": [{"email": recipient}],
                    "category": f"Tarelino {purpose}",
                    **content,
                },
                purpose=purpose,
            )
        except (MailtrapApiDeliveryError, ValueError, OSError):
            raise error("Mailtrap OTP delivery failed") from None
