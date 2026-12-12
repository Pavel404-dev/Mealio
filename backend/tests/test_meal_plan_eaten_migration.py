from uuid import uuid4

import pytest
from sqlalchemy.exc import DBAPIError

from tests.test_food_log_ingredients_migration import _rows, _seed_recipe_snapshot
from tests import test_ingredient_portion_migration as migrations

migration_db = migrations.migration_db
PARENT = "a6c5e0b12d49"
REVISION = "f51adc827b39"


async def test_unique_plan_link_preserves_old_diary_and_guards_downgrade(migration_db):
    db = migration_db
    await db.migrate("upgrade", PARENT)
    user, entry = await _seed_recipe_snapshot(db)
    original = await _rows(db)
    await db.migrate("upgrade", REVISION)
    assert await _rows(db) == [{**original[0], "meal_plan_item_id": None}]

    ids = {"user": user, "recipe": uuid4(), "plan": uuid4(), "item": uuid4()}
    await db.execute(
        "INSERT INTO recipes (id, created_by_user_id, title, instructions) "
        "VALUES (:recipe, :user, 'Soup', 'Simmer')",
        ids,
    )
    await db.execute(
        "INSERT INTO meal_plans (id, user_id, title, start_date) "
        "VALUES (:plan, :user, 'Meals', '2026-12-06')",
        ids,
    )
    await db.execute(
        "INSERT INTO meal_plan_items (id, meal_plan_id, recipe_id, planned_date, meal_type) "
        "VALUES (:item, :plan, :recipe, '2026-12-06', 'lunch')",
        ids,
    )
    await db.execute(
        "UPDATE food_log_entries SET meal_plan_item_id = :item WHERE id = :entry",
        {**ids, "entry": entry},
    )
    with pytest.raises(DBAPIError, match="uq_food_log_plan_item"):
        await db.execute(
            "INSERT INTO food_log_entries (id, user_id, request_id, request_hash, "
            "meal_plan_item_id, consumed_at, servings, title, recipe_servings, "
            "total_calories, total_protein_g, total_carbs_g, total_fat_g) VALUES "
            "(:id, :user, :request, 'hash', :item, now(), 1, 'Soup', 1, 1, 0, 0, 0)",
            {**ids, "id": uuid4(), "request": uuid4()},
        )
    with pytest.raises(DBAPIError, match="Linked diary entries prevent downgrade"):
        await db.migrate("downgrade", PARENT)
    assert (await _rows(db))[0]["meal_plan_item_id"] == str(ids["item"])
    await db.execute("DELETE FROM meal_plan_items WHERE id = :item", ids)
    await db.migrate("downgrade", PARENT)
    assert await _rows(db) == original
