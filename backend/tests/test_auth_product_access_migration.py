from uuid import uuid4

import pytest
from sqlalchemy.exc import DBAPIError

from tests import test_ingredient_portion_migration as migrations

migration_db = migrations.migration_db
PARENT = "f51adc827b39"
REVISION = "61eac74f2b86"


async def test_upgrade_preserves_existing_users_and_downgrade_protects_enrollment(
    migration_db,
):
    db = migration_db
    await db.migrate("upgrade", PARENT)
    ids = {"old": uuid4(), "new": uuid4()}
    await db.execute(
        "INSERT INTO users (id, email) VALUES (:old, 'existing@example.com')", ids
    )
    await db.migrate("upgrade", REVISION)
    policy = await db.execute(
        "SELECT require_verified_email FROM users WHERE id = :old", ids
    )
    assert policy.scalar_one() is False
    await db.execute(
        "INSERT INTO users (id, email, require_verified_email) "
        "VALUES (:new, 'beta@example.com', TRUE)",
        ids,
    )
    with pytest.raises(
        DBAPIError, match="Verification-required accounts prevent downgrade"
    ):
        await db.migrate("downgrade", PARENT)
    policy = await db.execute(
        "SELECT require_verified_email FROM users WHERE id = :new", ids
    )
    assert policy.scalar_one() is True
    await db.execute("DELETE FROM users WHERE id = :new", ids)
    await db.migrate("downgrade", PARENT)
    previous = await db.execute("SELECT email FROM users WHERE id = :old", ids)
    assert previous.scalar_one() == "existing@example.com"
