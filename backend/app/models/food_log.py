import uuid
from datetime import datetime
from decimal import Decimal

from sqlalchemy import (
    CheckConstraint,
    DateTime,
    ForeignKey,
    Index,
    Numeric,
    String,
    UniqueConstraint,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db.base import Base


class FoodLogEntry(Base):
    __tablename__ = "food_log_entries"

    __table_args__ = (
        UniqueConstraint("user_id", "request_id", name="uq_food_log_user_request"),
        Index("ix_food_log_user_consumed", "user_id", "consumed_at", "id"),
        Index("ix_food_log_recipe", "recipe_id"),
        Index(
            "uq_food_log_plan_item",
            "meal_plan_item_id",
            unique=True,
            postgresql_where=text("meal_plan_item_id IS NOT NULL"),
        ),
        CheckConstraint(
            "meal_plan_item_id IS NULL OR source = 'recipe'",
            name="ck_food_log_plan_recipe",
        ),
        Index("ix_food_log_ingredient", "ingredient_id"),
        CheckConstraint(
            "(source = 'recipe' AND servings IS NOT NULL "
            "AND recipe_servings IS NOT NULL AND ingredient_id IS NULL "
            "AND quantity_g IS NULL AND portion_g IS NULL) OR "
            "(source = 'ingredient' AND servings IS NULL "
            "AND recipe_servings IS NULL AND recipe_id IS NULL "
            "AND quantity_g IS NOT NULL AND portion_g IS NOT NULL) OR "
            "(source = 'meal' AND servings IS NULL AND recipe_servings IS NULL "
            "AND recipe_id IS NULL AND ingredient_id IS NULL "
            "AND quantity_g IS NULL AND portion_g IS NULL)",
            name="ck_food_log_source",
        ),
        CheckConstraint(
            "(source = 'meal' AND total_calories IS NULL AND total_protein_g IS NULL "
            "AND total_carbs_g IS NULL AND total_fat_g IS NULL) OR "
            "(source <> 'meal' AND total_calories IS NOT NULL "
            "AND total_protein_g IS NOT NULL AND total_carbs_g IS NOT NULL "
            "AND total_fat_g IS NOT NULL)",
            name="ck_food_log_snapshot_source",
        ),
        CheckConstraint(
            "quantity_g BETWEEN 0.01 AND 99999999.99 "
            "AND quantity_g = trunc(quantity_g, 2)",
            name="ck_food_log_quantity",
        ),
        CheckConstraint(
            "portion_g BETWEEN 0.01 AND 999999.99", name="ck_food_log_portion"
        ),
        CheckConstraint(
            "servings BETWEEN 0.01 AND 12 AND servings = trunc(servings, 2)",
            name="ck_food_log_servings",
        ),
        CheckConstraint(
            "recipe_servings BETWEEN 1 AND 12",
            name="ck_food_log_recipe_servings",
        ),
        CheckConstraint(
            "total_calories BETWEEN 0 AND 99999999.99 "
            "AND total_protein_g BETWEEN 0 AND 99999999.99 "
            "AND total_carbs_g BETWEEN 0 AND 99999999.99 "
            "AND total_fat_g BETWEEN 0 AND 99999999.99",
            name="ck_food_log_nutrition",
        ),
    )

    id: Mapped[uuid.UUID] = mapped_column(primary_key=True, default=uuid.uuid4)
    user_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE")
    )
    request_id: Mapped[uuid.UUID]
    request_hash: Mapped[str] = mapped_column(String(64))
    source: Mapped[str] = mapped_column(String(10), server_default="recipe")
    recipe_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("recipes.id", ondelete="SET NULL")
    )
    meal_plan_item_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("meal_plan_items.id", ondelete="SET NULL")
    )
    ingredient_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("ingredients.id", ondelete="SET NULL")
    )
    consumed_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    servings: Mapped[Decimal | None] = mapped_column(Numeric())
    quantity_g: Mapped[Decimal | None] = mapped_column(Numeric())

    # Original recipe totals or ingredient nutrients, with their scaling basis.
    title: Mapped[str] = mapped_column(String(255))
    recipe_servings: Mapped[int | None]
    portion_g: Mapped[Decimal | None] = mapped_column(Numeric(8, 2))
    total_calories: Mapped[Decimal | None] = mapped_column(Numeric(10, 2))
    total_protein_g: Mapped[Decimal | None] = mapped_column(Numeric(10, 2))
    total_carbs_g: Mapped[Decimal | None] = mapped_column(Numeric(10, 2))
    total_fat_g: Mapped[Decimal | None] = mapped_column(Numeric(10, 2))

    meal_ingredients: Mapped[list["FoodLogMealIngredient"]] = relationship(
        cascade="all, delete-orphan",
        passive_deletes=True,
        lazy="raise",
        order_by=lambda: (
            FoodLogMealIngredient.position,
            FoodLogMealIngredient.ingredient_id,
        ),
    )


class FoodLogMealIngredient(Base):
    __tablename__ = "food_log_meal_ingredients"

    __table_args__ = (
        CheckConstraint("position BETWEEN 0 AND 19", name="ck_food_log_meal_position"),
        CheckConstraint(
            "quantity_g BETWEEN 0.01 AND 99999999.99 "
            "AND quantity_g = trunc(quantity_g, 2)",
            name="ck_food_log_meal_quantity",
        ),
        CheckConstraint(
            "portion_g BETWEEN 0.01 AND 999999.99", name="ck_food_log_meal_portion"
        ),
        CheckConstraint(
            "calories BETWEEN 0 AND 999999.99 AND protein_g BETWEEN 0 AND 999999.99 "
            "AND carbs_g BETWEEN 0 AND 999999.99 AND fat_g BETWEEN 0 AND 999999.99",
            name="ck_food_log_meal_nutrition",
        ),
    )

    entry_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("food_log_entries.id", ondelete="CASCADE"), primary_key=True
    )
    # Historical catalog identity, including after the catalog item is deleted.
    ingredient_id: Mapped[uuid.UUID] = mapped_column(primary_key=True)
    position: Mapped[int]
    title: Mapped[str] = mapped_column(String(255))
    quantity_g: Mapped[Decimal] = mapped_column(Numeric())
    portion_g: Mapped[Decimal] = mapped_column(Numeric(8, 2))
    calories: Mapped[Decimal] = mapped_column(Numeric(8, 2))
    protein_g: Mapped[Decimal] = mapped_column(Numeric(8, 2))
    carbs_g: Mapped[Decimal] = mapped_column(Numeric(8, 2))
    fat_g: Mapped[Decimal] = mapped_column(Numeric(8, 2))
