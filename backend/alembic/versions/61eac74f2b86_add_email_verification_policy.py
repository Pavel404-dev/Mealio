"""Preserve existing product access and record which signups require verification."""

import sqlalchemy as sa
from alembic import op

revision = "61eac74f2b86"
down_revision = "f51adc827b39"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "users",
        sa.Column(
            "require_verified_email",
            sa.Boolean(),
            nullable=False,
            server_default=sa.false(),
        ),
    )


def downgrade() -> None:
    # Losing the enrollment marker also removes the gate on future email changes.
    op.execute("LOCK TABLE users IN ACCESS EXCLUSIVE MODE")
    op.execute(
        """DO $$ BEGIN
        IF EXISTS (SELECT 1 FROM users WHERE require_verified_email) THEN
            RAISE EXCEPTION 'Verification-required accounts prevent downgrade';
        END IF;
        END $$"""
    )
    op.drop_column("users", "require_verified_email")
