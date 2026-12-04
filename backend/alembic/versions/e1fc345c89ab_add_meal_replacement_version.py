"""Persist the version of a saved meal assignment for replacement confirmation."""

import sqlalchemy as sa
from alembic import op

revision = "e1fc345c89ab"
down_revision = "6c47f4e76c0a"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("meal_plan_items", sa.Column("replacement_version", sa.String(64)))


def downgrade() -> None:
    op.drop_column("meal_plan_items", "replacement_version")
