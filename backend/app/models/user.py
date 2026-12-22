import uuid
from datetime import datetime

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    DateTime,
    LargeBinary,
    String,
    false,
    func,
)
from sqlalchemy.dialects.postgresql import UUID
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db.base import Base


class User(Base):
    __tablename__ = "users"
    __table_args__ = (
        CheckConstraint(
            "(registration_expires_at IS NULL AND registration_secret IS NULL) OR "
            "(registration_expires_at IS NOT NULL AND registration_secret IS NOT NULL "
            "AND octet_length(registration_secret) = 32 AND require_verified_email "
            "AND email_verified_at IS NULL)",
            name="ck_users_registration_attempt",
        ),
    )

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        primary_key=True,
        default=uuid.uuid4,
    )

    email: Mapped[str] = mapped_column(
        String(255),
        unique=True,
        index=True,
        nullable=False,
    )

    password_hash: Mapped[str | None] = mapped_column(
        String(255),
        nullable=True,
    )

    full_name: Mapped[str | None] = mapped_column(
        String(255),
        nullable=True,
    )

    email_verified_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True),
        nullable=True,
    )

    # Persist the enrollment policy across confirmation and future email changes.
    require_verified_email: Mapped[bool] = mapped_column(
        Boolean, nullable=False, server_default=false()
    )

    # Both are cleared on activation. An unverified change of address is
    # never a pending signup, even for an account enrolled in the email gate.
    registration_expires_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True)
    )
    registration_secret: Mapped[bytes | None] = mapped_column(LargeBinary)

    def registration_expired(self, now: datetime) -> bool:
        return (
            self.registration_expires_at is not None
            and self.registration_expires_at <= now
        )

    @property
    def email_verification_required(self) -> bool:
        return self.require_verified_email and self.email_verified_at is None

    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        server_default=func.now(),
        nullable=False,
    )

    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        server_default=func.now(),
        onupdate=func.now(),
        nullable=False,
    )

    auth_sessions = relationship(
        "AuthSession",
        back_populates="user",
        cascade="all, delete-orphan",
    )

    user_ingredients = relationship(
        "UserIngredient",
        back_populates="user",
        cascade="all, delete-orphan",
    )

    recipes = relationship(
        "Recipe",
        back_populates="created_by_user",
    )

    meal_plans = relationship(
        "MealPlan",
        back_populates="user",
        cascade="all, delete-orphan",
    )

    nutrition_profile = relationship(
        "UserNutritionProfile",
        back_populates="user",
        uselist=False,
        cascade="all, delete-orphan",
    )

    ai_requests = relationship(
        "RecipeAIRequest",
        back_populates="user",
        cascade="all, delete-orphan",
    )
