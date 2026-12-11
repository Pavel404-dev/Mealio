"""Extend diary history with catalog ingredients and their original gram basis."""

import sqlalchemy as sa
from alembic import op

revision = "92c4e61b8a07"
down_revision = "71e2a983d4c6"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "food_log_entries",
        sa.Column("source", sa.String(10), nullable=False, server_default="recipe"),
    )
    op.add_column(
        "food_log_entries", sa.Column("ingredient_id", sa.Uuid(), nullable=True)
    )
    op.create_foreign_key(
        "fk_food_log_ingredient",
        "food_log_entries",
        "ingredients",
        ["ingredient_id"],
        ["id"],
        ondelete="SET NULL",
    )
    op.add_column(
        "food_log_entries", sa.Column("quantity_g", sa.Numeric(), nullable=True)
    )
    op.add_column(
        "food_log_entries", sa.Column("portion_g", sa.Numeric(8, 2), nullable=True)
    )
    op.alter_column("food_log_entries", "servings", nullable=True)
    op.alter_column("food_log_entries", "recipe_servings", nullable=True)
    op.create_index("ix_food_log_ingredient", "food_log_entries", ["ingredient_id"])
    op.create_check_constraint(
        "ck_food_log_source",
        "food_log_entries",
        "(source = 'recipe' AND servings IS NOT NULL "
        "AND recipe_servings IS NOT NULL AND ingredient_id IS NULL "
        "AND quantity_g IS NULL AND portion_g IS NULL) OR "
        "(source = 'ingredient' AND servings IS NULL "
        "AND recipe_servings IS NULL AND recipe_id IS NULL "
        "AND quantity_g IS NOT NULL AND portion_g IS NOT NULL)",
    )
    op.create_check_constraint(
        "ck_food_log_quantity",
        "food_log_entries",
        "quantity_g BETWEEN 0.01 AND 99999999.99 "
        "AND quantity_g = trunc(quantity_g, 2)",
    )
    op.create_check_constraint(
        "ck_food_log_portion",
        "food_log_entries",
        "portion_g BETWEEN 0.01 AND 999999.99",
    )


def downgrade() -> None:
    # Never silently discard product history when rolling back application code.
    op.execute("LOCK TABLE food_log_entries IN ACCESS EXCLUSIVE MODE")
    op.execute(
        """DO $$ BEGIN
        IF EXISTS (SELECT 1 FROM food_log_entries WHERE source <> 'recipe') THEN
            RAISE EXCEPTION 'Ingredient diary history prevents downgrade; see docs/food-log.md';
        END IF;
        END $$"""
    )
    for name in ("ck_food_log_source", "ck_food_log_quantity", "ck_food_log_portion"):
        op.drop_constraint(name, "food_log_entries", type_="check")
    op.alter_column("food_log_entries", "servings", nullable=False)
    op.alter_column("food_log_entries", "recipe_servings", nullable=False)
    op.drop_index("ix_food_log_ingredient", table_name="food_log_entries")
    op.drop_constraint("fk_food_log_ingredient", "food_log_entries", type_="foreignkey")
    for name in ("source", "ingredient_id", "quantity_g", "portion_g"):
        op.drop_column("food_log_entries", name)
