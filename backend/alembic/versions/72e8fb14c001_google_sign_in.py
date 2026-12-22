"""Separate Google sign-in from pending email registrations."""

import sqlalchemy as sa
from alembic import op

revision = "72e8fb14c001"
down_revision = "8b48910cbd3c"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "google_account_links",
        sa.Column(
            "user_id",
            sa.Uuid(),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("subject_digest", sa.LargeBinary(), nullable=False, unique=True),
    )
    op.create_table(
        "google_sign_in_challenges",
        sa.Column("nonce_digest", sa.LargeBinary(), primary_key=True),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False, index=True),
    )


def downgrade() -> None:
    op.execute("LOCK TABLE google_account_links IN ACCESS EXCLUSIVE MODE")
    op.execute(
        """DO $$ BEGIN
        IF EXISTS (SELECT 1 FROM google_account_links) THEN
            RAISE EXCEPTION 'Linked Google accounts prevent downgrade';
        END IF;
        END $$"""
    )
    op.drop_table("google_sign_in_challenges")
    op.drop_table("google_account_links")
