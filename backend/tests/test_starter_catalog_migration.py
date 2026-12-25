"""Exercise the data-only catalogue revision on the actual PostgreSQL parent."""

from uuid import uuid4

import pytest
from sqlalchemy.exc import DBAPIError

from app.db.ddl import starter_catalog_v1 as catalog
from app.db.ddl.starter_toast_v1 import BREAD
from tests import test_ingredient_portion_migration as migrations

migration_db = migrations.migration_db
PARENT = "9fc01d08bb18"
REVISION = "11efc3fcef2a"


async def test_round_trip_preserves_public_data_and_saved_toast(migration_db):
    db = migration_db
    await db.migrate("upgrade", PARENT)
    [other] = await db.seed(["125.50"])
    await db.execute(
        "UPDATE ingredients SET name='Cooked rice' WHERE id=:id", {"id": other}
    )
    toast = uuid4()
    await db.execute(
        "INSERT INTO recipes(id,title,instructions,starter_key) "
        "VALUES (:id,'Toast','Cook','toast:v1:1:2:32:50:80')",
        {"id": toast},
    )
    await db.execute(
        "INSERT INTO recipe_ingredients(id,recipe_id,ingredient_id,quantity_g) "
        "VALUES (:id,:toast,:bread,64)",
        {"id": uuid4(), "toast": toast, "bread": BREAD.id},
    )
    before = await db.state()
    await db.migrate("upgrade", REVISION)
    installed = await db.state()
    assert installed["revision"] == [REVISION]
    for key in ("ingredients", "nutrition_values"):
        assert len(installed[key]) == len(before[key]) + 10
        assert set(before[key]) <= set(installed[key])
    for key in before.keys() - {"revision", "ingredients", "nutrition_values"}:
        assert installed[key] == before[key]
    await db.migrate("upgrade", REVISION)
    assert await db.state() == installed
    await db.migrate("downgrade", PARENT)
    assert await db.state() == before
    await db.migrate("upgrade", REVISION)
    assert (await db.state())["revision"] == [REVISION]


@pytest.mark.parametrize("collision", ["name", "ingredient", "nutrition"])
async def test_collision_never_adopts_or_overwrites_a_public_row(
    migration_db, collision
):
    db = migration_db
    await db.migrate("upgrade", PARENT)
    # Conflict on the final food to prove that earlier inserts roll back too.
    food = catalog.CUCUMBER
    public = food.id if collision == "ingredient" else uuid4()
    name = "  CUCUMBER   (RAW, WITH PEEL)" if collision == "name" else "Other"
    await db.execute(
        "INSERT INTO ingredients(id,name) VALUES (:id,:name)",
        {"id": public, "name": name},
    )
    await db.execute(
        "INSERT INTO nutrition_values(id,ingredient_id,calories) VALUES (:n,:id,99)",
        {"id": public, "n": food.nutrition_id if collision == "nutrition" else uuid4()},
    )
    before = await db.state()
    with pytest.raises(DBAPIError) as error:
        await db.migrate("upgrade", REVISION)
    assert error.value.orig.sqlstate == "23505"
    assert await db.state() == before


@pytest.mark.parametrize("change", ["missing", "source"])
async def test_toast_drift_stops_installation(migration_db, change):
    db = migration_db
    await db.migrate("upgrade", PARENT)
    sql = (
        "DELETE FROM nutrition_values WHERE ingredient_id=:id"
        if change == "missing"
        else "UPDATE nutrition_values SET source_reference=NULL WHERE ingredient_id=:id"
    )
    await db.execute(sql, {"id": BREAD.id})
    before = await db.state()
    with pytest.raises(DBAPIError, match="Starter catalog missing or changed"):
        await db.migrate("upgrade", REVISION)
    assert await db.state() == before


@pytest.mark.parametrize(
    "change",
    [
        "UPDATE ingredients SET category=NULL WHERE id=:id",
        "UPDATE ingredients SET name='Cooked rice' WHERE id=:id",
        "UPDATE nutrition_values SET portion_g=50 WHERE ingredient_id=:id",
        "UPDATE nutrition_values SET source_name='Unverified' WHERE ingredient_id=:id",
        "UPDATE nutrition_values SET id=gen_random_uuid() WHERE ingredient_id=:id",
        "UPDATE nutrition_values SET fat_g=0.01 WHERE ingredient_id=:id",
        "DELETE FROM nutrition_values WHERE ingredient_id=:id",
    ],
)
async def test_recheck_and_downgrade_refuse_drift(migration_db, change):
    db = migration_db
    await db.migrate("upgrade", REVISION)
    await db.execute(change, {"id": catalog.WATER.id})
    altered = await db.state()
    for action, target in [("upgrade", REVISION), ("downgrade", PARENT)]:
        with pytest.raises(DBAPIError, match="Starter catalog missing or changed"):
            await db.migrate(action, target)
        assert await db.state() == altered


async def test_historical_meal_uuid_without_a_foreign_key_blocks_install(migration_db):
    db = migration_db
    await db.migrate("upgrade", PARENT)
    user, entry = uuid4(), uuid4()
    await db.execute(
        "INSERT INTO users (id,email) VALUES (:id,'history@example.invalid')",
        {"id": user},
    )
    await db.execute(
        "INSERT INTO food_log_entries "
        "(id,user_id,request_id,request_hash,source,consumed_at,title) "
        "VALUES (:id,:user,:request,'hash','meal',now(),'Meal')",
        {"id": entry, "user": user, "request": uuid4()},
    )
    await db.execute(
        "INSERT INTO food_log_meal_ingredients "
        "(entry_id,ingredient_id,position,title,quantity_g,portion_g,calories,"
        " protein_g,carbs_g,fat_g) VALUES (:meal,:id,0,'Historical',10,100,1,0,0,0)",
        {"meal": entry, "id": catalog.CHICKEN.id},
    )
    before = await db.state()
    with pytest.raises(DBAPIError, match="Starter ingredients in meal history"):
        await db.migrate("upgrade", REVISION)
    assert await db.state() == before
    assert (
        await db.execute("SELECT title FROM food_log_meal_ingredients")
    ).scalar_one() == "Historical"
