"""Only the authorised disposable test database is used by these fixtures."""

import asyncio
import logging
from decimal import Decimal
from hashlib import sha256
from uuid import uuid4

import pytest
from pydantic import ValidationError
from sqlalchemy import func, select, update
from sqlalchemy.exc import DBAPIError

from app.api.v1.endpoints import ingredients as ingredient_api
from app.db.ddl.starter_toast_v1 import AVOCADO, BREAD, EGG, FOODS, SOURCE
from app.models import (
    FoodLogEntry,
    Ingredient,
    MealPlan,
    NutritionValue,
    Recipe,
    RecipeIngredient,
    UserIngredient,
)
from app.schemas.food_log import FoodLogEntryCreate
from app.schemas.starter_toast import ToastPortions, ToastSave
from app.services.food_log import _request_hash
from app.services.ingredient_aliases import ingredient_aliases
from tests.test_ai_recipe_save_api import (
    INGREDIENTS_URL,
    RECIPES_URL,
    create_authenticated_user,
    create_ingredient,
)
from tests.test_food_log_api import DAY, DIARY, TIME
from tests.test_food_log_meals_api import MEALS, V3
from tests.test_ingredient_portion_migration import migration_db  # noqa: F401

PREVIEW = "/api/v2/recipes/starter/toast/preview"
SAVE = "/api/v2/recipes/starter/toast/save"
SEARCH = f"{INGREDIENTS_URL}/search"
PARAMS = dict(servings=2, slice_g=32, egg_g=50, avocado_g=80, eggs_per_serving=2)
TEXT = {"title": "Тосты с авокадо", "steps": ["Подготовьте.", "Сварите.", "Подайте."]}


@pytest.fixture
async def catalog(db_session):
    # The regular API fixture creates an empty metadata schema, without seeding.
    for food in FOODS:
        db_session.add(
            Ingredient(
                id=food.id,
                name=food.name,
                category=food.category,
                nutrition_value=NutritionValue(
                    id=food.nutrition_id,
                    portion_g=Decimal(100),
                    calories=food.calories,
                    protein_g=food.protein_g,
                    carbs_g=food.carbs_g,
                    fat_g=food.fat_g,
                    source_name=SOURCE,
                    source_reference=food.reference,
                ),
            )
        )
    await db_session.commit()


@pytest.mark.parametrize(
    "change",
    [
        {"eggs_per_serving": 0},
        {"eggs_per_serving": 3},
        {"eggs_per_serving": True},
        {"slice_g": 0},
        {"slice_g": "35"},
        {"egg_g": 2.5},
        {"egg_g": 151},
        {"avocado_g": 501},
        {"servings": 7},
        {"servings": 0},
        {"total_calories": 12},
        {"ingredients": []},
        {"starter_key": "fake"},
        {"user_id": str(uuid4())},
    ],
)
def test_no_coercion_or_caller_supplied_nutrition(change):
    with pytest.raises(ValidationError):
        ToastPortions.model_validate(PARAMS | change)
    with pytest.raises(ValidationError):
        ToastSave.model_validate(PARAMS | TEXT | change)


@pytest.mark.parametrize(
    "change",
    [{"title": "   "}, {"steps": ["just one"]}, {"steps": ["a", "b", "c\x00"]}],
)
def test_invalid_localized_text(change):
    with pytest.raises(ValidationError):
        ToastSave.model_validate(PARAMS | TEXT | change)


async def _preview(client, headers, **options):
    r = await client.post(PREVIEW, json=PARAMS | options, headers=headers)
    assert r.status_code == 200
    return r.json()


async def _save(client, headers, **options):
    r = await client.post(SAVE, json=PARAMS | TEXT | options, headers=headers)
    assert r.status_code == 200
    return r.json()


async def _count(db, model):
    return await db.scalar(select(func.count()).select_from(model))


async def test_preview_records_nothing_and_half_is_not_half_the_batch(
    client, db_session, catalog
):
    for url, body in [(PREVIEW, PARAMS), (SAVE, PARAMS | TEXT)]:
        assert (await client.post(url, json=body)).status_code == 401
    _, headers = await create_authenticated_user(client)
    data = await _preview(client, headers)
    assert data["saved_recipe_id"] is None
    assert data["ingredients"] == [
        dict(product="bread", ingredient_id=str(BREAD.id), grams_per_serving=64),
        dict(product="avocado", ingredient_id=str(AVOCADO.id), grams_per_serving=80),
        dict(product="eggs", ingredient_id=str(EGG.id), grams_per_serving=100),
    ]
    half, one, _, whole = data["nutrition_by_half_serving"]
    assert one == dict(
        total_calories="432.28",
        total_protein_g="22.13",
        total_carbs_g="34.88",
        total_fat_g="23.48",
    )
    assert half["total_calories"] == "216.14"
    assert half["total_protein_g"] == "11.06"
    assert whole["total_calories"] == "864.56"
    for model in (Recipe, FoodLogEntry, UserIngredient, MealPlan):
        assert await _count(db_session, model) == 0

    # These are the exact gram values used by the app for a one-off log.
    meal = dict(
        title=TEXT["title"],
        consumed_at=TIME,
        request_id=str(uuid4()),
        ingredients=[
            dict(
                ingredient_id=i["ingredient_id"],
                quantity_g=str(i["grams_per_serving"] / 2),
            )
            for i in data["ingredients"]
        ],
    )
    logged = await client.post(MEALS, headers=headers, json=meal)
    assert logged.status_code == 201 and logged.json()["nutrition"] == half
    assert (
        await client.post(MEALS, headers=headers, json=meal)
    ).json() == logged.json()
    day = (await client.get(V3, params=DAY, headers=headers)).json()
    assert day["nutrition"] == half and len(day["entries"]) == 1
    assert await _count(db_session, Recipe) == 0


async def test_one_copy_per_owner_and_version_across_concurrent_requests(
    client, db_session, catalog
):
    user, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    first, second = await asyncio.gather(_save(client, owner), _save(client, owner))
    assert first["id"] == second["id"]
    assert first["created_by_user_id"] == user["id"]
    assert first["servings"] == 2 and first["total_calories"] == "864.56"
    assert first["instructions"] == "1. Подготовьте.\n2. Сварите.\n3. Подайте."
    assert first["meal_type"] == "breakfast" and first["prep_time_minutes"] == 15
    grams = {
        r["ingredient_id"]: Decimal(r["quantity_g"])
        for r in first["recipe_ingredients"]
    }
    assert grams == {str(BREAD.id): 128, str(AVOCADO.id): 160, str(EGG.id): 200}
    assert (await _preview(client, owner))["saved_recipe_id"] == first["id"]
    assert (await _save(client, owner, title="Toast"))["title"] == TEXT["title"]
    assert await _count(db_session, Recipe) == 1
    assert (await _preview(client, other))["saved_recipe_id"] is None
    assert (
        await client.get(f"{RECIPES_URL}/{first['id']}", headers=other)
    ).status_code == 404
    assert (await _save(client, other))["id"] != first["id"]
    assert await _count(db_session, Recipe) == 2
    for model in (FoodLogEntry, UserIngredient, MealPlan):
        assert await _count(db_session, model) == 0


async def test_saved_portion_receipt_tracks_recipe_and_replays_after_edit(
    client, db_session, catalog
):
    _, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    saved = await _save(client, owner)
    data = await _preview(client, owner)
    assert data["saved_recipe_updated_at"] == saved["updated_at"]
    expected = data["recipe_nutrition_by_half_serving"][0]
    assert expected["total_calories"] == "216.14"
    assert expected["total_protein_g"] == "11.07"
    body = dict(
        request_id=uuid4().hex,
        recipe_id=saved["id"],
        expected_recipe_updated_at=saved["updated_at"],
        consumed_at=TIME,
        servings="0.5",
    )
    assert (await client.post(DIARY, json=body, headers=other)).status_code == 404
    r = await client.post(DIARY, json=body, headers=owner)
    assert r.status_code == 201
    receipt = r.json()
    assert receipt["source"] == "recipe" and receipt["recipe_id"] == saved["id"]
    assert receipt["servings"] == "0.5" and receipt["nutrition"] == expected

    changed = await client.patch(
        f"{RECIPES_URL}/{saved['id']}", headers=owner, json={"servings": 4}
    )
    assert (
        changed.status_code == 200
        and changed.json()["updated_at"] != saved["updated_at"]
    )
    # A previous success remains recoverable but a new stale tap cannot log.
    assert (await client.post(DIARY, json=body, headers=owner)).json() == receipt
    stale = await client.post(
        DIARY, json=body | {"request_id": uuid4().hex}, headers=owner
    )
    assert (
        stale.status_code == 409 and stale.json()["detail"]["code"] == "recipe_changed"
    )
    assert await _count(db_session, FoodLogEntry) == 1
    day = (await client.get(V3, params=DAY, headers=owner)).json()
    assert day["nutrition"] == expected and day["entries"] == [receipt]
    assert (
        await _count(db_session, UserIngredient)
        == await _count(db_session, MealPlan)
        == 0
    )


def test_existing_food_log_request_keys_survive_the_upgrade():
    body = FoodLogEntryCreate(
        request_id=uuid4(), recipe_id=uuid4(), consumed_at=TIME, servings="0.5"
    )
    previous_json = body.model_dump_json(
        exclude={"request_id", "expected_recipe_updated_at"}
    )
    expected = sha256(previous_json.encode()).hexdigest()
    assert _request_hash(body) == expected
    versioned = body.model_copy(update={"expected_recipe_updated_at": body.consumed_at})
    assert _request_hash(versioned) != expected


async def test_partial_measurements_and_maximum_batch(client, catalog):
    _, owner = await create_authenticated_user(client)
    data = await _preview(
        client, owner, slice_g=35, avocado_g=81, egg_g=49, eggs_per_serving=1
    )
    assert data["nutrition_by_half_serving"][0]["total_calories"] == "188.04"
    assert data["recipe_nutrition_by_half_serving"][0]["total_protein_g"] == "8.25"
    assert data["nutrition_by_half_serving"][0]["total_protein_g"] == "8.24"
    limit = dict(servings=6, slice_g=250, avocado_g=500, egg_g=150)
    max_data = await _preview(client, owner, **limit)
    assert len(max_data["nutrition_by_half_serving"]) == 12
    assert len(max_data["recipe_nutrition_by_half_serving"]) == 12
    saved = await _save(client, owner, **limit)
    for key in ("nutrition_by_half_serving", "recipe_nutrition_by_half_serving"):
        assert saved["total_calories"] == max_data[key][-1]["total_calories"]


async def test_custom_measures_one_egg_edit_and_delete_are_independent(client, catalog):
    _, owner = await create_authenticated_user(client)
    original = await _save(client, owner)
    options = dict(eggs_per_serving=1, servings=1)
    variant = await _save(client, owner, **options)
    assert variant["id"] != original["id"] and variant["total_calories"] == "360.78"
    adjusted = await _preview(
        client, owner, **options, slice_g=25, egg_g=45, avocado_g=70
    )
    assert adjusted["saved_recipe_id"] is None
    assert adjusted["nutrition_by_half_serving"][-1]["total_calories"] == "302.35"
    edited = await client.patch(
        f"{RECIPES_URL}/{variant['id']}", headers=owner, json={"title": "Personal edit"}
    )
    assert edited.status_code == 200
    assert (await _preview(client, owner, **options))["saved_recipe_id"] is None
    assert (await _save(client, owner, **options))["id"] != variant["id"]
    assert (
        await client.delete(f"{RECIPES_URL}/{original['id']}", headers=owner)
    ).status_code == 204
    assert (await _preview(client, owner))["saved_recipe_id"] is None


async def test_catalog_must_exist_even_if_public_names_look_right(client, db_session):
    _, headers = await create_authenticated_user(client)
    for food in FOODS:
        await create_ingredient(client, headers=headers, name=food.name)
    for path, body in [(PREVIEW, PARAMS), (SAVE, PARAMS | TEXT)]:
        r = await client.post(path, headers=headers, json=body)
        assert (
            r.status_code == 409
            and r.json()["detail"]["code"] == "starter_catalog_unavailable"
        )
    assert await _count(db_session, Recipe) == 0


async def test_mismatched_composition_is_never_reused_or_overwritten(
    client, catalog, db_session
):
    _, owner = await create_authenticated_user(client)
    saved = await _save(client, owner)
    await db_session.execute(
        update(RecipeIngredient)
        .where(RecipeIngredient.ingredient_id == AVOCADO.id)
        .values(quantity_g=42)
    )
    await db_session.commit()
    for path, body in [(PREVIEW, PARAMS), (SAVE, PARAMS | TEXT)]:
        result = await client.post(path, headers=owner, json=body)
        assert result.status_code == 409
    assert await _count(db_session, Recipe) == 1
    kept = (await client.get(f"{RECIPES_URL}/{saved['id']}", headers=owner)).json()
    assert any(Decimal(i["quantity_g"]) == 42 for i in kept["recipe_ingredients"])


@pytest.mark.parametrize(
    "query,food",
    [
        ("яйцо", EGG),
        ("  ЯЙЦА   без скорлупы ", EGG),
        ("куряче яйце", EGG),
        ("яєць", EGG),
        ("VAJICKO", EGG),
        ("eggs", EGG),
        ("хліб", BREAD),
        ("цельнозерновой хлеб", BREAD),
        ("celozrnny chlieb", BREAD),
        ("whole wheat bread", BREAD),
        ("авок", AVOCADO),
        ("авакадо", AVOCADO),
        ("м'якоть авокадо", AVOCADO),
        ("avokado", AVOCADO),
    ],
)
def test_aliases_are_search_hints_only(query, food):
    assert ingredient_aliases(query) == [food.id]


@pytest.mark.parametrize(
    "query",
    [
        None,
        " ",
        "я",
        "%",
        "_",
        "🥚",
        "egg powder",
        "без яиц",
        "масло авокадо",
        "ржаной хлеб",
        "белок",
        "авокадо" * 50,
    ],
)
def test_do_not_suggest_an_unrelated_food(query):
    assert ingredient_aliases(query) == []


async def test_alias_ranking_precedes_pagination_and_keeps_distinct_ids(
    client, catalog, db_session
):
    _, owner = await create_authenticated_user(client)
    exact = await create_ingredient(client, headers=owner, name="Яйцо")
    other = await create_ingredient(client, headers=owner, name="Яйцо перепелиное")
    db_session.add_all([Ingredient(name=f"Aardvark {i:02} яйцо") for i in range(55)])
    await db_session.commit()

    async def ids(*, legacy=False, **params):
        response = (
            await client.get(INGREDIENTS_URL, params=params)
            if legacy
            else await client.post(SEARCH, headers=owner, json=params)
        )
        assert response.status_code == 200
        return [i["id"] for i in response.json()]

    assert await ids(search="vajcia", legacy=True) == []
    assert await ids(search="vajcia") == [str(EGG.id)]
    assert await ids(search="АВОКАДО") == [str(AVOCADO.id)]
    assert await ids(search="хліб") == [str(BREAD.id)]
    assert str(EGG.id) not in await ids(search="яйцо", limit=100, legacy=True)
    args = dict(search="яйцо")
    first = await ids(**args)
    second = await ids(**args, offset=50)
    assert first[:2] == [exact, str(EGG.id)]
    assert other in second and len(set(first + second)) == 58
    assert first + second == await ids(**args, limit=100)
    assert await ids(search="egg") == [str(EGG.id)]
    assert await ids(search="%") == []
    prefix = await create_ingredient(client, headers=owner, name="Brown rice")
    rice = await create_ingredient(client, headers=owner, name="Rice")
    assert await ids(search="rice", limit=1, legacy=True) == [prefix]
    assert await ids(search="rice", limit=1) == [rice]


async def test_search_collects_only_windowed_counts_of_valid_first_pages(
    client, catalog, monkeypatch, caplog
):
    _, owner = await create_authenticated_user(client)
    counts = ingredient_api._SearchCounts()
    monkeypatch.setattr(ingredient_api, "_search_counts", counts)
    canary = "unmatched-typed-food"
    assert (await client.post(SEARCH, json={"search": canary})).status_code == 401
    for invalid in ("   ", "x" * 256, "\x00", 42):
        fail = await client.post(SEARCH, json={"search": invalid}, headers=owner)
        assert fail.status_code == 422
    later = await client.post(SEARCH, json=dict(search="egg", offset=1), headers=owner)
    assert later.status_code == 200 and later.json() == []
    assert vars(counts) == {"total": 0, "empty": 0}
    with caplog.at_level(logging.INFO, logger="uvicorn.mealio.search"):
        miss = await client.post(SEARCH, json={"search": canary}, headers=owner)
        assert miss.status_code == 200 and miss.json() == []
        assert miss.headers["Cache-Control"] == "no-store"
        assert canary not in str(miss.request.url)
        hit = await client.post(SEARCH, json={"search": " яйцо "}, headers=owner)
        assert hit.status_code == 200 and len(hit.json()) == 1
        assert vars(counts) == {"total": 2, "empty": 1}
        assert "ingredient_search" not in caplog.text
        for _ in range(48):
            counts.record(empty=False)
    assert vars(counts) == {"total": 0, "empty": 0}
    assert "ingredient_search total=50 empty=1" in caplog.text
    assert canary not in caplog.text


async def test_managed_rows_are_read_only_and_drift_is_not_a_partial_total(
    client, db_session, catalog
):
    _, headers = await create_authenticated_user(client)
    for food in FOODS:
        url = f"{INGREDIENTS_URL}/{food.id}"
        assert (await client.get(url)).status_code == 200
        assert (
            await client.patch(url, headers=headers, json={"name": "New"})
        ).status_code == 409
        assert (await client.delete(url, headers=headers)).status_code == 409
    normal = await create_ingredient(client, headers=headers)
    assert (
        await client.delete(f"{INGREDIENTS_URL}/{normal}", headers=headers)
    ).status_code == 204
    egg = await db_session.get(NutritionValue, EGG.nutrition_id)
    egg.calories = Decimal("1")
    await db_session.commit()
    assert (await client.post(PREVIEW, headers=headers, json=PARAMS)).status_code == 409
    await db_session.delete(egg)
    await db_session.commit()
    assert (
        await client.post(SAVE, headers=headers, json=PARAMS | TEXT)
    ).status_code == 409
    assert await _count(db_session, Recipe) == 0


async def test_migration_seeds_exact_foods_and_refuses_used_catalog(migration_db):  # noqa: F811
    db = migration_db
    parent = "72e8fb14c001"
    await db.migrate("upgrade", parent)
    await db.execute(
        "INSERT INTO ingredients(id,name) VALUES (:id,'Unrelated')", {"id": uuid4()}
    )
    before = await db.state()
    await db.migrate("upgrade", "9fc01d08bb18")
    rows = (
        await db.execute(
            "SELECT i.id, n.source_reference, n.calories, n.portion_g FROM ingredients i "
            "JOIN nutrition_values n ON n.ingredient_id=i.id"
        )
    ).all()
    assert set(rows) == {(f.id, f.reference, f.calories, 100) for f in FOODS}
    await db.migrate("downgrade", parent)
    assert await db.state() == before
    await db.migrate("upgrade", "9fc01d08bb18")
    await db.execute(
        "INSERT INTO recipes(id,title,instructions,starter_key) VALUES (:id,'x','y','toast:v1:example')",
        {"id": uuid4()},
    )
    with pytest.raises(DBAPIError, match="Starter ingredients in use"):
        await db.migrate("downgrade", parent)
    assert (await db.state())["revision"] == ["9fc01d08bb18"]


async def test_migration_never_adopts_or_overwrites_a_public_name(migration_db):  # noqa: F811
    db = migration_db
    await db.migrate("upgrade", "72e8fb14c001")
    public = uuid4()
    await db.execute(
        "INSERT INTO ingredients(id,name) VALUES (:id,:name)",
        {"id": public, "name": EGG.name.upper()},
    )
    before = await db.state()
    with pytest.raises(DBAPIError):
        await db.migrate("upgrade", "9fc01d08bb18")
    assert await db.state() == before
    assert (await db.execute("SELECT id, name FROM ingredients")).all() == [
        (public, EGG.name.upper())
    ]
    assert (
        await db.execute(
            "SELECT count(*) FROM information_schema.columns "
            "WHERE table_name='recipes' AND column_name='starter_key'"
        )
    ).scalar_one() == 0


async def test_downgrade_preserves_modified_catalog_rows(migration_db):  # noqa: F811
    db = migration_db
    await db.migrate("upgrade", "9fc01d08bb18")
    await db.execute(
        "UPDATE nutrition_values SET calories=42 WHERE ingredient_id=:id",
        {"id": AVOCADO.id},
    )
    with pytest.raises(DBAPIError, match="Starter catalog changed"):
        await db.migrate("downgrade", "72e8fb14c001")
    assert (await db.state())["revision"] == ["9fc01d08bb18"]
    assert (
        await db.execute(
            "SELECT calories FROM nutrition_values WHERE ingredient_id=:id",
            {"id": AVOCADO.id},
        )
    ).scalar_one() == 42
