"""Store actual food diary entries with a recipe nutrition snapshot."""

import sqlalchemy as sa
from alembic import op

revision = "71e2a983d4c6"
down_revision = "e1fc345c89ab"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "food_log_entries",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column(
            "user_id",
            sa.Uuid(),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("request_id", sa.Uuid(), nullable=False),
        sa.Column("request_hash", sa.String(64), nullable=False),
        sa.Column(
            "recipe_id", sa.Uuid(), sa.ForeignKey("recipes.id", ondelete="SET NULL")
        ),
        sa.Column("consumed_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("servings", sa.Numeric(), nullable=False),
        sa.Column("title", sa.String(255), nullable=False),
        sa.Column("recipe_servings", sa.Integer(), nullable=False),
        sa.Column("total_calories", sa.Numeric(10, 2), nullable=False),
        sa.Column("total_protein_g", sa.Numeric(10, 2), nullable=False),
        sa.Column("total_carbs_g", sa.Numeric(10, 2), nullable=False),
        sa.Column("total_fat_g", sa.Numeric(10, 2), nullable=False),
        sa.UniqueConstraint("user_id", "request_id", name="uq_food_log_user_request"),
        sa.CheckConstraint(
            "servings BETWEEN 0.01 AND 12 AND servings = trunc(servings, 2)",
            name="ck_food_log_servings",
        ),
        sa.CheckConstraint(
            "recipe_servings BETWEEN 1 AND 12", name="ck_food_log_recipe_servings"
        ),
        sa.CheckConstraint(
            "total_calories BETWEEN 0 AND 99999999.99 "
            "AND total_protein_g BETWEEN 0 AND 99999999.99 "
            "AND total_carbs_g BETWEEN 0 AND 99999999.99 "
            "AND total_fat_g BETWEEN 0 AND 99999999.99",
            name="ck_food_log_nutrition",
        ),
    )
    op.create_index(
        "ix_food_log_user_consumed",
        "food_log_entries",
        ["user_id", "consumed_at", "id"],
    )
    op.create_index("ix_food_log_recipe", "food_log_entries", ["recipe_id"])


def downgrade() -> None:
    op.drop_table("food_log_entries")
