"""Limit new registration attempts without reclassifying existing accounts."""

import sqlalchemy as sa
from alembic import op

revision = "8b48910cbd3c"
down_revision = "61eac74f2b86"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "users", sa.Column("registration_expires_at", sa.DateTime(timezone=True))
    )
    op.add_column("users", sa.Column("registration_secret", sa.LargeBinary()))
    op.create_check_constraint(
        "ck_users_registration_attempt",
        "users",
        "(registration_expires_at IS NULL AND registration_secret IS NULL) OR "
        "(registration_expires_at IS NOT NULL AND registration_secret IS NOT NULL "
        "AND octet_length(registration_secret) = 32 AND require_verified_email "
        "AND email_verified_at IS NULL)",
    )


def downgrade() -> None:
    op.execute("LOCK TABLE users IN ACCESS EXCLUSIVE MODE")
    op.execute(
        """DO $$ BEGIN
        IF EXISTS (SELECT 1 FROM users WHERE registration_expires_at IS NOT NULL) THEN
            RAISE EXCEPTION 'Pending registrations prevent downgrade';
        END IF;
        END $$"""
    )
    op.drop_constraint("ck_users_registration_attempt", "users", type_="check")
    op.drop_column("users", "registration_secret")
    op.drop_column("users", "registration_expires_at")
