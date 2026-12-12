import asyncio
import os
from uuid import uuid4

import pytest
from alembic import command
from sqlalchemy.exc import DBAPIError

from tests.test_food_log_ingredients_migration import _rows, _seed_recipe_snapshot
from tests.test_ingredient_portion_migration import MigrationDatabase

PARENT = "92c4e61b8a07"
REVISION = "a6c5e0b12d49"


async def test_meal_migration_preserves_existing_entries_and_protects_new_history():
    db = MigrationDatabase(os.environ["TEST_DATABASE_URL"])
    try:
        await db.reset()
        await db.migrate("upgrade", PARENT)
        user, _ = await _seed_recipe_snapshot(db)
        product, meal = uuid4(), uuid4()
        await db.execute(
            "INSERT INTO food_log_entries (id, user_id, request_id, request_hash, "
            "source, consumed_at, title, quantity_g, portion_g, total_calories, "
            "total_protein_g, total_carbs_g, total_fat_g) VALUES "
            "(:id, :user, :request, :hash, 'ingredient', '2026-12-06T11:30:00Z', "
            "'Product snapshot', 75, 40, 148, 5.2, 24, 2.8)",
            {"id": product, "user": user, "request": uuid4(), "hash": "b" * 64},
        )
        original = await _rows(db)
        await db.migrate("upgrade", REVISION)
        assert await _rows(db) == original

        with pytest.raises(DBAPIError, match="ck_food_log_snapshot_source"):
            await db.execute(
                "UPDATE food_log_entries SET total_calories = NULL WHERE id = :id",
                {"id": product},
            )
        await db.execute(
            "INSERT INTO food_log_entries (id, user_id, request_id, request_hash, "
            "source, consumed_at, title) VALUES "
            "(:id, :user, :request, :hash, 'meal', '2026-12-06T12:30:00Z', 'Composed meal')",
            {"id": meal, "user": user, "request": uuid4(), "hash": "c" * 64},
        )
        for position, title in enumerate(("Rice", "Chicken")):
            await db.execute(
                "INSERT INTO food_log_meal_ingredients "
                "(entry_id, ingredient_id, position, title, quantity_g, portion_g, "
                "calories, protein_g, carbs_g, fat_g) VALUES "
                "(:meal, :ingredient, :position, :title, 75.5, 100, 130, 2.7, 28.2, 0.3)",
                {
                    "meal": meal,
                    "ingredient": uuid4(),
                    "position": position,
                    "title": title,
                },
            )
        before_downgrade = await _rows(db)
        with pytest.raises(DBAPIError, match="Meal diary history prevents downgrade"):
            await db.migrate("downgrade", PARENT)
        assert await _rows(db) == before_downgrade
        assert (
            await db.execute("SELECT version_num FROM alembic_version")
        ).scalar_one() == REVISION
        assert (
            await db.execute("SELECT count(*) FROM food_log_meal_ingredients")
        ).scalar_one() == 2
        with pytest.raises(DBAPIError, match="ck_food_log_meal_quantity"):
            await db.execute(
                "UPDATE food_log_meal_ingredients SET quantity_g = 0.001 WHERE entry_id = :id",
                {"id": meal},
            )
        await db.execute("DELETE FROM food_log_entries WHERE id = :id", {"id": meal})
        assert (
            await db.execute("SELECT count(*) FROM food_log_meal_ingredients")
        ).scalar_one() == 0
        assert await _rows(db) == original
        await db.migrate("downgrade", PARENT)
        assert await _rows(db) == original
        await db.migrate("upgrade", REVISION)
        assert await _rows(db) == original
        await db.migrate("upgrade", "head")
        await asyncio.to_thread(command.check, db.config)
    finally:
        try:
            await db.reset()
        finally:
            await db.engine.dispose()
