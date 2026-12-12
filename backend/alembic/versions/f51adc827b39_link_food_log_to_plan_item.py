"""Link one recipe diary entry to a saved meal plan item."""

import sqlalchemy as sa
from alembic import op

revision = "f51adc827b39"
down_revision = "a6c5e0b12d49"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "food_log_entries",
        sa.Column(
            "meal_plan_item_id",
            sa.Uuid(),
            sa.ForeignKey("meal_plan_items.id", ondelete="SET NULL"),
            nullable=True,
        ),
    )
    op.create_check_constraint(
        "ck_food_log_plan_recipe",
        "food_log_entries",
        "meal_plan_item_id IS NULL OR source = 'recipe'",
    )
    op.create_index(
        "uq_food_log_plan_item",
        "food_log_entries",
        ["meal_plan_item_id"],
        unique=True,
        postgresql_where=sa.text("meal_plan_item_id IS NOT NULL"),
    )


def downgrade() -> None:
    op.execute("LOCK TABLE food_log_entries IN ACCESS EXCLUSIVE MODE")
    op.execute(
        """DO $$ BEGIN
        IF EXISTS (SELECT 1 FROM food_log_entries WHERE meal_plan_item_id IS NOT NULL) THEN
            RAISE EXCEPTION 'Linked diary entries prevent downgrade; see docs/food-log.md';
        END IF;
        END $$"""
    )
    op.drop_column("food_log_entries", "meal_plan_item_id")
