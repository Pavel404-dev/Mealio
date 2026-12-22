"""Private Google account bindings and short-lived single-use sign-in challenges."""

import uuid
from datetime import datetime

from sqlalchemy import DateTime, ForeignKey, LargeBinary
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base


class GoogleAccountLink(Base):
    __tablename__ = "google_account_links"

    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    subject_digest: Mapped[bytes] = mapped_column(LargeBinary, unique=True)


class GoogleSignInChallenge(Base):
    __tablename__ = "google_sign_in_challenges"

    nonce_digest: Mapped[bytes] = mapped_column(LargeBinary, primary_key=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), index=True)
