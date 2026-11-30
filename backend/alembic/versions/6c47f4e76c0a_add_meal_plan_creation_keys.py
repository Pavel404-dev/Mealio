"""Persist the optional identity of a saved meal plan creation."""

from alembic import op
import sqlalchemy as sa

revision = "6c47f4e76c0a"
down_revision = "8e42c91b73a6"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("meal_plans", sa.Column("creation_key_hash", sa.String(64)))
    op.add_column("meal_plans", sa.Column("creation_request_hash", sa.String(64)))
    op.create_unique_constraint(
        "uq_meal_plans_user_creation_key",
        "meal_plans",
        ["user_id", "creation_key_hash"],
    )
    op.create_check_constraint(
        "ck_meal_plans_creation_hashes",
        "meal_plans",
        "(creation_key_hash IS NULL) = (creation_request_hash IS NULL)",
    )


def downgrade() -> None:
    op.drop_constraint("ck_meal_plans_creation_hashes", "meal_plans", type_="check")
    op.drop_constraint("uq_meal_plans_user_creation_key", "meal_plans", type_="unique")
    op.drop_column("meal_plans", "creation_request_hash")
    op.drop_column("meal_plans", "creation_key_hash")
