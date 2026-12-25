"""API checks against the actual 13-food migration, not synthetic ORM seeds."""

from decimal import Decimal
from types import SimpleNamespace
from uuid import NAMESPACE_URL, UUID, uuid5

import pytest
from fastapi import HTTPException
from sqlalchemy.exc import DBAPIError

from app.db.ddl import starter_catalog_v1 as catalog
from app.db.ddl.starter_toast_v1 import FOODS as TOAST_FOODS
from app.models.user_nutrition_profile import UserNutritionProfile
from app.services.ingredient_aliases import ingredient_aliases
from app.services.starter_catalog import checked_recipe_ingredients
from tests import test_ingredient_portion_migration as migrations
from tests.test_ai_recipe_save_api import (
    INGREDIENTS_URL,
    RECIPES_URL,
    add_pantry_item,
    create_authenticated_user,
    create_ingredient,
)
from tests.test_food_log_ingredients_api import PRODUCTS, _product
from tests.test_food_log_meals_api import MEALS, _item, _meal

migration_db = migrations.migration_db


@pytest.fixture(name="test_engine")
async def migrated_engine(migration_db):
    # Reuse conftest's normal client, authentication and session factory.
    # metadata.create_all alone would skip the managed data.
    await migration_db.migrate("upgrade", "11efc3fcef2a")
    return migration_db.engine


# Independent SR28 extract. NDB / 208 kcal / 203 protein / 204 fat / 205 carbs.
EXPECTED = {
    "18075": "252 12.45 3.50 42.71",
    "09037": "160 2.00 14.66 8.53",
    "01123": "143 12.56 9.51 0.72",
    "20009": "346 11.73 2.71 74.95",
    "05062": "120 22.50 2.62 0.00",
    "11090": "34 2.82 0.37 6.64",
    "04053": "884 0.00 100.00 0.00",
    "14411": "0 0.00 0.00 0.00",
    "15236": "208 20.42 13.42 0.00",
    "20444": "365 7.13 0.66 79.95",
    "11211": "109 11.22 4.73 7.61",
    "11124": "41 0.93 0.24 9.58",
    "11205": "15 0.65 0.11 3.63",
}
FIELDS = ("calories", "protein_g", "fat_g", "carbs_g")


def test_pinned_ids_and_explicit_nutrients():
    assert catalog.FOODS == TOAST_FOODS + catalog.NEW_FOODS
    assert len(catalog.FOOD_IDS) == len(catalog.FOODS) == 13
    assert len(catalog.FOOD_IDS | {f.nutrition_id for f in catalog.FOODS}) == 26
    assert {f.ndb for f in catalog.FOODS} == EXPECTED.keys()
    for f in catalog.FOODS:
        assert tuple(getattr(f, key) for key in FIELDS) == tuple(
            map(Decimal, EXPECTED[f.ndb].split())
        )
    for f in catalog.NEW_FOODS:
        seed = f"https://github.com/Pavel404-dev/Mealio#starter-v1/sr28/{f.ndb}/"
        assert f.id == uuid5(NAMESPACE_URL, seed + "ingredient")
        assert f.nutrition_id == uuid5(NAMESPACE_URL, seed + "nutrition")


@pytest.mark.parametrize(
    "food,labels",
    [
        (
            catalog.BUCKWHEAT,
            ("Buckwheat, dry", "Гречка, сухая", "Гречка, суха", "Suchá pohánka"),
        ),
        (
            catalog.CHICKEN,
            ("Chicken breast", "Куриное филе", "Куряче філе", "Kuracie prsia"),
        ),
        (catalog.BROCCOLI, ("Broccoli", "Брокколи", "Броколі", "Brokolica")),
        (
            catalog.OIL,
            ("Olive oil", "Оливковое масло", "Оливкова олія", "Olivový olej"),
        ),
        (catalog.WATER, ("Water", "Вода", "Питна вода", "Voda")),
        (
            catalog.SALMON,
            ("Salmon fillet", "Филе лосося", "Філе лосося", "Filet z lososa"),
        ),
        (
            catalog.RICE,
            (
                "White rice, dry",
                "Белый рис, сухой",
                "Білий рис, сухий",
                "Biela ryža v suchom stave",
            ),
        ),
        (
            catalog.EDAMAME,
            (
                "Shelled edamame",
                "Очищенные бобы эдамаме",
                "Очищені боби едамаме",
                "Lúpané edamame",
            ),
        ),
        (catalog.CARROT, ("Carrots", "Морковь", "Морква", "Mrkva")),
        (catalog.CUCUMBER, ("Cucumber", "Огурцы", "Огірки", "Uhorka")),
    ],
)
def test_localized_food_labels_resolve_to_one_search_hint(food, labels):
    for label in labels:
        assert ingredient_aliases(label) == [food.id]


@pytest.mark.parametrize(
    "name",
    [
        "рис варёный",
        "готовая гречка",
        "копчёный лосось",
        "cooked chicken",
        "бурий рис",
        "сливочное масло",
        "rice milk",
        "без курицы",
        "сухой",
        "filet",
    ],
)
def test_other_forms_and_qualifiers_are_not_catalog_hints(name):
    assert ingredient_aliases(name) == []


@pytest.mark.parametrize("missing", FIELDS)
def test_unknown_is_not_explicit_zero(missing):
    water = catalog.WATER
    value = SimpleNamespace(
        id=water.nutrition_id,
        portion_g=Decimal(100),
        source_name=catalog.SOURCE,
        source_reference=water.reference,
        **dict.fromkeys(FIELDS, Decimal(0)),
    )
    row = SimpleNamespace(
        id=water.id, name=water.name, category=water.category, nutrition_value=value
    )
    assert checked_recipe_ingredients([row]) == {water.id: row}
    with pytest.raises(HTTPException):
        checked_recipe_ingredients([row, row])
    setattr(value, missing, None)
    with pytest.raises(HTTPException) as unavailable:
        checked_recipe_ingredients([row])
    assert unavailable.value.status_code == 409
    assert unavailable.value.detail == {"code": "starter_catalog_unavailable"}


async def test_migrated_catalog_is_complete_public_and_protected(client, migration_db):
    _, headers = await create_authenticated_user(client)
    response = await client.get(INGREDIENTS_URL)
    assert response.status_code == 200
    rows = {UUID(row["id"]): row for row in response.json()}
    assert rows.keys() == catalog.FOOD_IDS
    result = await client.post(
        f"{INGREDIENTS_URL}/search",
        headers=headers,
        json={"search": "Белый рис, сухой"},
    )
    assert result.status_code == 200
    assert result.json() == [rows[catalog.RICE.id]]
    for food in catalog.FOODS:
        item = rows[food.id]
        assert (item["name"], item["category"]) == (food.name, food.category)
        value = item["nutrition_value"]
        assert UUID(value["id"]) == food.nutrition_id
        assert value["ingredient_id"] == item["id"]
        assert Decimal(value["portion_g"]) == 100
        assert (
            value["source_name"]
            == "USDA National Nutrient Database, Standard Reference 28"
        )
        assert value["source_reference"] == f"USDA SR28, NDB No. {food.ndb}"
        for key in FIELDS:
            assert (
                Decimal(value[key])
                == Decimal(value["per_100g"][key])
                == getattr(food, key)
            )
        url = f"{INGREDIENTS_URL}/{food.id}"
        for result in (
            await client.patch(
                url, headers=headers, json={"nutrition_value": {"calories": "1"}}
            ),
            await client.delete(url, headers=headers),
        ):
            assert result.status_code == 409
            assert result.json()["detail"] == {"code": "managed_ingredient"}
        assert (await client.get(url)).json() == item

    for table in (
        "ingredient_allergen_verifications",
        "recipes",
        "food_log_entries",
        "meal_plans",
        "user_ingredients",
    ):
        assert (
            await migration_db.execute(f"SELECT count(*) FROM {table}")
        ).scalar_one() == 0
    # Publicly supplied provenance cannot make another food managed.
    other = await create_ingredient(
        client,
        headers=headers,
        name="Cooked rice",
        source_name=catalog.SOURCE,
        source_reference=catalog.RICE.reference,
    )
    url = f"{INGREDIENTS_URL}/{other}"
    result = await client.patch(url, headers=headers, json={"category": "Cooked"})
    assert result.status_code == 200
    assert (await client.delete(url, headers=headers)).status_code == 204


LUNCH = (
    (catalog.BUCKWHEAT, "60"),
    (catalog.CHICKEN, "130"),
    (catalog.BROCCOLI, "150"),
    (catalog.OIL, "4.50"),
    (catalog.WATER, "150"),
)
DINNER = (
    (catalog.SALMON, "130"),
    (catalog.RICE, "60"),
    (catalog.EDAMAME, "60"),
    (catalog.CARROT, "60"),
    (catalog.CUCUMBER, "60"),
    (catalog.OIL, "4.50"),
    (catalog.WATER, "140"),
)


def _recipe(slot, amounts):
    return {
        "title": slot,
        "meal_type": slot,
        "servings": 1,
        "instructions": "Cook.",
        "ingredients": [
            {"ingredient_id": str(food.id), "quantity_g": grams}
            for food, grams in amounts
        ],
    }


async def test_pantry_applies_owners_localized_exclusions_and_reports_missing_evidence(
    client, db_session
):
    endpoint = "/api/v2/recipes/suggestions/from-pantry"
    account, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    for headers in (owner, other):
        response = await client.post(
            RECIPES_URL, headers=headers, json=_recipe("lunch", LUNCH)
        )
        assert response.status_code == 201
    profile = UserNutritionProfile(
        user_id=UUID(account["id"]), disliked_ingredients=["Kuracie prsia"]
    )
    db_session.add(profile)
    await db_session.commit()
    result = await client.get(endpoint, headers=owner)
    assert result.status_code == 200 and result.json() == []
    assert result.headers["X-Mealio-Reason"] == "excluded_ingredients"
    other_result = await client.get(endpoint, headers=other)
    assert [item["recipe_id"] for item in other_result.json()] == [
        response.json()["id"]
    ]
    assert "X-Mealio-Reason" not in other_result.headers

    profile.disliked_ingredients = []
    profile.allergies = ["Яйцо"]
    await db_session.commit()
    result = await client.get(endpoint, headers=owner)
    assert result.status_code == 200 and result.json() == []
    assert result.headers["X-Mealio-Reason"] == "insufficient_allergen_coverage"


async def test_missing_managed_nutrition_never_becomes_a_partial_recipe(
    client, migration_db
):
    db = migration_db
    _, headers = await create_authenticated_user(client)
    other = await create_ingredient(client, headers=headers, name="Herbs")
    mixed = _recipe("lunch", LUNCH)
    mixed["ingredients"].append({"ingredient_id": other, "quantity_g": "10"})
    created = await client.post(RECIPES_URL, headers=headers, json=mixed)
    assert created.status_code == 201
    await db.execute(
        "DELETE FROM nutrition_values WHERE ingredient_id=:id",
        {"id": catalog.CHICKEN.id},
    )
    before = await db.state()
    # The unguarded calculator would silently drop 156 kcal from this lunch.
    for result in (
        await client.post(RECIPES_URL, headers=headers, json=_recipe("lunch", LUNCH)),
        await client.patch(
            f"{RECIPES_URL}/{created.json()['id']}", headers=headers, json=mixed
        ),
        await client.patch(
            f"{INGREDIENTS_URL}/{other}",
            headers=headers,
            json={"nutrition_value": {"calories": "1"}},
        ),
    ):
        assert result.status_code == 409
        assert result.json()["detail"] == {"code": "starter_catalog_unavailable"}
    assert await db.state() == before
    # The unrelated dinner is still usable during a partial rollout.
    dinner = await client.post(
        RECIPES_URL, headers=headers, json=_recipe("dinner", DINNER)
    )
    assert dinner.status_code == 201
    assert dinner.json()["total_calories"] == "628.18"


async def test_unchanged_toast_and_gram_recipe_totals(client, migration_db):
    _, headers = await create_authenticated_user(client)
    toast = await client.post(
        "/api/v2/recipes/starter/toast/preview",
        headers=headers,
        json={
            "servings": 1,
            "eggs_per_serving": 2,
            "slice_g": 32,
            "egg_g": 50,
            "avocado_g": 80,
        },
    )
    assert toast.status_code == 200
    half, breakfast = toast.json()["nutrition_by_half_serving"]
    assert half["total_calories"] == "216.14"
    assert half["total_protein_g"] == "11.06"
    assert (
        toast.json()["recipe_nutrition_by_half_serving"][0]["total_protein_g"]
        == "11.07"
    )
    meals = [breakfast]
    # Explicit, ordinary recipe writes. The migration creates no user recipes.
    for slot, inputs in (("lunch", LUNCH), ("dinner", DINNER)):
        result = await client.post(
            RECIPES_URL, headers=headers, json=_recipe(slot, inputs)
        )
        assert result.status_code == 201
        meals.append(result.json())
    totals = [tuple(row["total_" + key] for key in FIELDS) for row in meals]
    assert totals == [
        ("432.28", "22.13", "23.48", "34.88"),
        ("454.38", "40.52", "10.09", "54.93"),
        ("628.18", "38.50", "25.39", "60.46"),
    ]
    assert [sum(map(Decimal, col)) for col in zip(*totals, strict=True)] == [
        Decimal("1514.84"),
        Decimal("101.15"),
        Decimal("58.96"),
        Decimal("150.27"),
    ]
    assert (
        await migration_db.execute("SELECT count(*) FROM food_log_entries")
    ).scalar_one() == 0


@pytest.mark.parametrize(
    "usage", ["recipes", "pantry", "ingredient", "meal", "evidence"]
)
async def test_in_use_downgrade_preserves_history(client, migration_db, usage):
    db = migration_db
    _, headers = await create_authenticated_user(client)
    rice = str(catalog.RICE.id)
    if usage == "recipes":
        result = await client.post(
            RECIPES_URL, headers=headers, json=_recipe("dinner", DINNER)
        )
        assert result.status_code == 201
        table = "recipe_ingredients"
    elif usage == "pantry":
        await add_pantry_item(
            client, headers=headers, ingredient_id=rice, quantity_g="20"
        )
        table = "user_ingredients"
    elif usage == "ingredient":
        result = await client.post(PRODUCTS, headers=headers, json=_product(rice))
        assert result.status_code == 201
        table = "food_log_entries"
    elif usage == "meal":
        result = await client.post(
            MEALS,
            headers=headers,
            json=_meal(_item(rice, "60"), _item(str(catalog.OIL.id), "4.5")),
        )
        assert result.status_code == 201
        table = "food_log_meal_ingredients"
    else:
        await db.execute(
            "INSERT INTO ingredient_allergen_verifications "
            "(ingredient_id,allergen_key,status,source_name,source_reference) "
            "VALUES (:id,'test-key','possible','fixture','test')",
            {"id": catalog.RICE.id},
        )
        table = "ingredient_allergen_verifications"
    sql = f"SELECT to_jsonb(t) FROM {table} t WHERE ingredient_id=:id"
    before = (await db.execute(sql, {"id": catalog.RICE.id})).scalar_one()
    with pytest.raises(DBAPIError, match="Starter ingredients in"):
        await db.migrate("downgrade", "9fc01d08bb18")
    assert (await db.execute(sql, {"id": catalog.RICE.id})).scalar_one() == before
    assert (await db.state())["revision"] == ["11efc3fcef2a"]
