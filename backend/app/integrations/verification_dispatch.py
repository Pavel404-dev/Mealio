"""Observe provider acceptance/failure without recording addresses or credentials."""

import logging
from typing import TYPE_CHECKING

from app.integrations.email_verification_mailer import EmailVerificationMailer
from app.integrations.email_verification_otp_mailer import EmailVerificationOtpMailer

if TYPE_CHECKING:
    from app.services.auth import EmailVerificationDelivery
    from app.services.email_otp_challenges import EmailOtpDelivery


logger = logging.getLogger(__name__)


def dispatch_link(
    mailer: EmailVerificationMailer, delivery: "EmailVerificationDelivery"
) -> None:
    try:
        mailer.send_email_verification(
            recipient_email=delivery.recipient_email,
            verification_token=delivery.verification_token,
        )
    except Exception:
        # Even the provider exception can contain a recipient or the entire link.
        logger.error("verification_link_dispatch_failed")
    else:
        logger.info("verification_link_dispatch_accepted")


def dispatch_code(
    mailer: EmailVerificationOtpMailer, delivery: "EmailOtpDelivery"
) -> None:
    try:
        mailer.send_email_verification_otp(
            recipient_email=delivery.recipient_email,
            verification_code=delivery.code,
            expires_at=delivery.expires_at,
        )
    except Exception:
        logger.error("verification_code_dispatch_failed")
    else:
        logger.info("verification_code_dispatch_accepted")
