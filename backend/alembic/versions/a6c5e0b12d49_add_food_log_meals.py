"""Store composed diary meals with per-ingredient snapshots."""

import sqlalchemy as sa
from alembic import op

revision = "a6c5e0b12d49"
down_revision = "92c4e61b8a07"
branch_labels = None
depends_on = None

_SIMPLE_SOURCES = (
    "(source = 'recipe' AND servings IS NOT NULL "
    "AND recipe_servings IS NOT NULL AND ingredient_id IS NULL "
    "AND quantity_g IS NULL AND portion_g IS NULL) OR "
    "(source = 'ingredient' AND servings IS NULL "
    "AND recipe_servings IS NULL AND recipe_id IS NULL "
    "AND quantity_g IS NOT NULL AND portion_g IS NOT NULL)"
)
_MEAL_SOURCE = (
    "(source = 'meal' AND servings IS NULL AND recipe_servings IS NULL "
    "AND recipe_id IS NULL AND ingredient_id IS NULL "
    "AND quantity_g IS NULL AND portion_g IS NULL)"
)
_TOTALS = ("total_calories", "total_protein_g", "total_carbs_g", "total_fat_g")


def upgrade() -> None:
    op.drop_constraint("ck_food_log_source", "food_log_entries", type_="check")
    op.create_check_constraint(
        "ck_food_log_source",
        "food_log_entries",
        _SIMPLE_SOURCES + " OR " + _MEAL_SOURCE,
    )
    for column in _TOTALS:
        op.alter_column("food_log_entries", column, nullable=True)
    op.create_check_constraint(
        "ck_food_log_snapshot_source",
        "food_log_entries",
        "(source = 'meal' AND total_calories IS NULL AND total_protein_g IS NULL "
        "AND total_carbs_g IS NULL AND total_fat_g IS NULL) OR "
        "(source <> 'meal' AND total_calories IS NOT NULL "
        "AND total_protein_g IS NOT NULL AND total_carbs_g IS NOT NULL "
        "AND total_fat_g IS NOT NULL)",
    )
    op.create_table(
        "food_log_meal_ingredients",
        sa.Column(
            "entry_id",
            sa.Uuid(),
            sa.ForeignKey("food_log_entries.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("ingredient_id", sa.Uuid(), primary_key=True),
        sa.Column("position", sa.Integer(), nullable=False),
        sa.Column("title", sa.String(255), nullable=False),
        sa.Column("quantity_g", sa.Numeric(), nullable=False),
        sa.Column("portion_g", sa.Numeric(8, 2), nullable=False),
        sa.Column("calories", sa.Numeric(8, 2), nullable=False),
        sa.Column("protein_g", sa.Numeric(8, 2), nullable=False),
        sa.Column("carbs_g", sa.Numeric(8, 2), nullable=False),
        sa.Column("fat_g", sa.Numeric(8, 2), nullable=False),
        sa.CheckConstraint(
            "position BETWEEN 0 AND 19", name="ck_food_log_meal_position"
        ),
        sa.CheckConstraint(
            "quantity_g BETWEEN 0.01 AND 99999999.99 "
            "AND quantity_g = trunc(quantity_g, 2)",
            name="ck_food_log_meal_quantity",
        ),
        sa.CheckConstraint(
            "portion_g BETWEEN 0.01 AND 999999.99", name="ck_food_log_meal_portion"
        ),
        sa.CheckConstraint(
            "calories BETWEEN 0 AND 999999.99 AND protein_g BETWEEN 0 AND 999999.99 "
            "AND carbs_g BETWEEN 0 AND 999999.99 AND fat_g BETWEEN 0 AND 999999.99",
            name="ck_food_log_meal_nutrition",
        ),
    )


def downgrade() -> None:
    op.execute("LOCK TABLE food_log_entries IN ACCESS EXCLUSIVE MODE")
    op.execute(
        """DO $$ BEGIN
        IF EXISTS (SELECT 1 FROM food_log_entries WHERE source = 'meal') THEN
            RAISE EXCEPTION 'Meal diary history prevents downgrade; see docs/food-log.md';
        END IF;
        END $$"""
    )
    op.drop_table("food_log_meal_ingredients")
    op.drop_constraint("ck_food_log_snapshot_source", "food_log_entries", type_="check")
    op.drop_constraint("ck_food_log_source", "food_log_entries", type_="check")
    op.create_check_constraint(
        "ck_food_log_source", "food_log_entries", _SIMPLE_SOURCES
    )
    for column in _TOTALS:
        op.alter_column("food_log_entries", column, nullable=False)
