import asyncio
import os
from uuid import uuid4

import asyncpg
import pytest
from alembic import command
from sqlalchemy.exc import DBAPIError

from tests.db_target import verify_asyncpg
from tests.test_ingredient_portion_migration import (
    MigrationDatabase,
    offline_upgrade_sql,
)

PARENT = "71e2a983d4c6"
REVISION = "92c4e61b8a07"


@pytest.fixture
async def diary_migration_db():
    db = MigrationDatabase(os.environ["TEST_DATABASE_URL"])
    try:
        await db.reset()
        await db.migrate("upgrade", PARENT)
        yield db
    finally:
        try:
            await db.reset()
        finally:
            await db.engine.dispose()


async def _upgrade(db, mode):
    if mode == "online":
        await db.migrate("upgrade", REVISION)
        return
    url = db.engine.url
    connection = await asyncpg.connect(
        host=url.host,
        port=url.port,
        user=url.username,
        password=url.password,
        database=url.database,
    )
    try:
        await verify_asyncpg(connection)
        await connection.execute(offline_upgrade_sql(f"{PARENT}:{REVISION}"))
    finally:
        await connection.close()


async def _seed_recipe_snapshot(db):
    user, entry = uuid4(), uuid4()
    await db.execute(
        "INSERT INTO users (id, email) VALUES (:id, 'diary-migration@example.com')",
        {"id": user},
    )
    # A deleted recipe already has a null recipe_id before this migration.
    await db.execute(
        "INSERT INTO food_log_entries (id, user_id, request_id, request_hash, "
        "consumed_at, servings, title, recipe_servings, total_calories, "
        "total_protein_g, total_carbs_g, total_fat_g) "
        "VALUES (:id, :user, :request, :hash, '2026-12-06T11:30:00Z', "
        "0.5, 'Saved recipe snapshot', 2, 933, 111.4, 94, 14)",
        {"id": entry, "user": user, "request": uuid4(), "hash": "a" * 64},
    )
    return user, entry


async def _rows(db):
    return (
        (await db.execute("SELECT to_jsonb(t) FROM food_log_entries t ORDER BY id"))
        .scalars()
        .all()
    )


@pytest.mark.parametrize("mode", ["online", "offline"])
async def test_upgrade_keeps_recipe_snapshot_and_downgrade_reupgrade_match(
    diary_migration_db, mode
):
    db = diary_migration_db
    _, entry = await _seed_recipe_snapshot(db)
    before = await _rows(db)
    await _upgrade(db, mode)
    after = await _rows(db)
    assert after == [
        {
            **before[0],
            "source": "recipe",
            "ingredient_id": None,
            "quantity_g": None,
            "portion_g": None,
        }
    ]
    assert (
        await db.execute(
            "SELECT servings * total_calories / recipe_servings FROM food_log_entries WHERE id = :id",
            {"id": entry},
        )
    ).scalar_one() == 233.25
    await asyncio.to_thread(command.check, db.config)
    await db.migrate("downgrade", PARENT)
    assert await _rows(db) == before
    await _upgrade(db, mode)
    assert await _rows(db) == after


async def test_product_shape_constraints_and_downgrade_do_not_lose_history(
    diary_migration_db,
):
    db = diary_migration_db
    user, _ = await _seed_recipe_snapshot(db)
    await db.migrate("upgrade", REVISION)
    ingredient, entry = uuid4(), uuid4()
    await db.execute(
        "INSERT INTO ingredients (id, name) VALUES (:id, 'Migration product')",
        {"id": ingredient},
    )
    await db.execute(
        "INSERT INTO food_log_entries (id, user_id, request_id, request_hash, "
        "source, ingredient_id, consumed_at, quantity_g, title, portion_g, "
        "total_calories, total_protein_g, total_carbs_g, total_fat_g) "
        "VALUES (:id, :user, :request, :hash, 'ingredient', :ingredient, "
        "'2026-12-06T11:30:00Z', 75, 'Product snapshot', 40, 148, 5.2, 24, 2.8)",
        {
            "id": entry,
            "user": user,
            "request": uuid4(),
            "hash": "b" * 64,
            "ingredient": ingredient,
        },
    )
    before = await _rows(db)
    with pytest.raises(DBAPIError, match="Ingredient diary history prevents downgrade"):
        await db.migrate("downgrade", PARENT)
    assert await _rows(db) == before
    assert (
        await db.execute("SELECT version_num FROM alembic_version")
    ).scalar_one() == REVISION
    for expression in [
        "source = 'unknown'",
        "source = 'recipe'",
        "quantity_g = NULL",
        "quantity_g = 0",
        "quantity_g = 0.001",
        "quantity_g = 100000000",
        "quantity_g = 'NaN'",
        "portion_g = NULL",
        "portion_g = 0",
        "servings = 1",
    ]:
        with pytest.raises(DBAPIError):
            await db.execute(
                f"UPDATE food_log_entries SET {expression} WHERE id = :id",
                {"id": entry},
            )
    assert await _rows(db) == before
    await db.execute("DELETE FROM ingredients WHERE id = :id", {"id": ingredient})
    products = [row for row in await _rows(db) if row["source"] == "ingredient"]
    assert len(products) == 1
    assert products[0]["ingredient_id"] is None
    assert products[0]["title"] == "Product snapshot"
    assert products[0]["portion_g"] == 40
    assert products[0]["total_calories"] == 148
