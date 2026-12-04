import uuid
from datetime import date, datetime
from decimal import Decimal

from sqlalchemy import (
    CheckConstraint,
    Date,
    DateTime,
    ForeignKey,
    Numeric,
    String,
    UniqueConstraint,
    func,
)
from sqlalchemy.dialects.postgresql import UUID
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db.base import Base


class MealPlan(Base):
    __tablename__ = "meal_plans"
    __table_args__ = (
        UniqueConstraint(
            "user_id", "creation_key_hash", name="uq_meal_plans_user_creation_key"
        ),
        CheckConstraint(
            "(creation_key_hash IS NULL) = (creation_request_hash IS NULL)",
            name="ck_meal_plans_creation_hashes",
        ),
    )

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        primary_key=True,
        default=uuid.uuid4,
    )

    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
    )

    title: Mapped[str] = mapped_column(
        String(255),
        nullable=False,
    )

    start_date: Mapped[date] = mapped_column(
        Date,
        nullable=False,
    )

    end_date: Mapped[date | None] = mapped_column(
        Date,
        nullable=True,
    )

    creation_key_hash: Mapped[str | None] = mapped_column(String(64), nullable=True)
    creation_request_hash: Mapped[str | None] = mapped_column(String(64), nullable=True)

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

    user = relationship(
        "User",
        back_populates="meal_plans",
    )

    items = relationship(
        "MealPlanItem",
        back_populates="meal_plan",
        cascade="all, delete-orphan",
        order_by=lambda: (
            MealPlanItem.planned_date,
            MealPlanItem.meal_type,
            MealPlanItem.id,
        ),
    )


class MealPlanItem(Base):
    __tablename__ = "meal_plan_items"

    __table_args__ = (
        UniqueConstraint(
            "meal_plan_id",
            "planned_date",
            "meal_type",
            name="uq_meal_plan_item_slot",
        ),
        CheckConstraint(
            "planned_servings BETWEEN 0.01 AND 12 "
            "AND planned_servings = trunc(planned_servings, 2)",
            name="ck_meal_plan_items_planned_servings",
        ),
    )

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        primary_key=True,
        default=uuid.uuid4,
    )

    meal_plan_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("meal_plans.id", ondelete="CASCADE"),
        nullable=False,
    )

    recipe_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("recipes.id", ondelete="CASCADE"),
        nullable=False,
    )

    planned_date: Mapped[date] = mapped_column(
        Date,
        nullable=False,
    )

    meal_type: Mapped[str] = mapped_column(
        String(50),
        nullable=False,
    )

    # NULL preserves the historical whole-recipe assignment.
    planned_servings: Mapped[Decimal | None] = mapped_column(Numeric(), nullable=True)

    # A confirmed preview becomes the version of the row and its replay receipt.
    # An ordinary edit advances the version, including edits that restore old values.
    replacement_version: Mapped[str | None] = mapped_column(
        String(64), onupdate=lambda: uuid.uuid4().hex, nullable=True
    )

    meal_plan = relationship(
        "MealPlan",
        back_populates="items",
    )

    recipe = relationship(
        "Recipe",
        back_populates="meal_plan_items",
    )
