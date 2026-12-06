from datetime import date
from decimal import Decimal
from uuid import UUID

import pytest

from app.models.ingredient import IngredientAllergenVerification
from app.models.user_nutrition_profile import UserNutritionProfile
from tests.test_meal_plan_portions_api import get_json, ingredient
from tests.test_meal_plans_api import create_authenticated_user

SUGGESTIONS = "/api/v2/recipes/suggestions/from-pantry"
PANTRY = "/api/v1/pantry"
TODAY = date(2026, 12, 6)


@pytest.fixture(autouse=True)
def fixed_today(monkeypatch):
    monkeypatch.setattr("app.services.recipes.utc_today", lambda: TODAY)


async def save_recipe(
    client, headers, ingredient_id, title, *, grams="400", diet="vegetarian", minutes=10
):
    response = await client.post(
        "/api/v1/recipes",
        headers=headers,
        json={
            "title": title,
            "instructions": "Cook and serve.",
            "servings": 2,
            "diet_type": diet,
            "prep_time_minutes": minutes,
            "ingredients": [{"ingredient_id": ingredient_id, "quantity_g": grams}],
        },
    )
    assert response.status_code == 201, response.text
    return response.json()["id"]


async def add_stock(client, headers, ingredient_id, grams, expires_at=None):
    response = await client.post(
        PANTRY,
        headers=headers,
        json={
            "ingredient_id": ingredient_id,
            "quantity_g": grams,
            "expires_at": expires_at,
        },
    )
    assert response.status_code == 201, response.text
    return response.json()


async def test_cooking_suggestions_show_whole_recipe_deficit_and_ignore_expired_stock(
    client,
):
    _, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    buckwheat = await ingredient(client, owner, calories="92")
    recipe_id = await save_recipe(client, owner, buckwheat["id"], "Buckwheat")
    await save_recipe(client, other, buckwheat["id"], "Other user's recipe")
    await add_stock(client, other, buckwheat["id"], "450")
    stock = await add_stock(
        client, owner, buckwheat["id"], "350", "2026-12-06T00:00:00Z"
    )
    pantry_before = await get_json(client, PANTRY, owner)

    suggestions = await get_json(client, SUGGESTIONS, owner)
    assert [row["recipe_id"] for row in suggestions] == [recipe_id]
    suggestion = suggestions[0]
    assert suggestion["servings"] == 2
    deficit = suggestion["missing_ingredients"][0]
    assert deficit["ingredient_id"] == buckwheat["id"]
    assert Decimal(deficit["required_quantity_g"]) == 400
    assert Decimal(deficit["pantry_quantity_g"]) == 350
    assert Decimal(deficit["missing_quantity_g"]) == 50
    assert await get_json(client, SUGGESTIONS, owner) == suggestions
    assert await get_json(client, PANTRY, owner) == pantry_before

    response = await client.patch(
        f"{PANTRY}/{stock['id']}",
        headers=owner,
        json={"expires_at": "2026-12-05T00:00:00Z"},
    )
    assert response.status_code == 200
    [suggestion] = await get_json(client, SUGGESTIONS, owner)
    [deficit] = suggestion["missing_ingredients"]
    assert Decimal(deficit["pantry_quantity_g"]) == 0
    assert Decimal(deficit["missing_quantity_g"]) == 400
    assert (await client.get(SUGGESTIONS)).status_code == 401


async def test_cooking_suggestions_rank_expiry_then_goals_per_serving(
    client, db_session
):
    account, owner = await create_authenticated_user(client)
    early = await ingredient(client, owner, calories="100")
    late = await ingredient(client, owner, calories="100")
    await add_stock(client, owner, early["id"], "450", "2026-12-07T00:00:00Z")
    await add_stock(client, owner, late["id"], "450", "2026-12-12T00:00:00Z")
    smaller = await save_recipe(client, owner, early["id"], "A small", grams="200")
    closer = await save_recipe(client, owner, early["id"], "B larger")
    later = await save_recipe(client, owner, late["id"], "C later")
    db_session.add(
        UserNutritionProfile(
            user_id=UUID(account["id"]),
            daily_calories_target=600,
            preferred_meals_per_day=3,
        )
    )
    await db_session.commit()

    suggestions = await get_json(client, SUGGESTIONS, owner)
    assert [row["recipe_id"] for row in suggestions] == [closer, smaller, later]
    assert all(row["missing_ingredients"] == [] for row in suggestions)
    assert await get_json(client, SUGGESTIONS, owner, limit=1) == suggestions[:1]


async def test_cooking_suggestions_require_reviewed_ingredients_and_profile_fit(
    client, db_session
):
    account, owner = await create_authenticated_user(client)
    reviewed = await ingredient(client, owner)
    unknown = await ingredient(client, owner)
    possibly_contains = await ingredient(client, owner)
    safe = await save_recipe(client, owner, reviewed["id"], "Fits profile")
    await save_recipe(client, owner, unknown["id"], "Unknown allergen")
    await save_recipe(client, owner, possibly_contains["id"], "Possible allergen")
    await save_recipe(client, owner, reviewed["id"], "Different diet", diet="keto")
    await save_recipe(client, owner, reviewed["id"], "Takes too long", minutes=20)
    db_session.add(
        UserNutritionProfile(
            user_id=UUID(account["id"]),
            diet_type="vegetarian",
            allergies=["Sesame"],
            max_cooking_time_minutes=15,
        )
    )
    db_session.add_all(
        [
            IngredientAllergenVerification(
                ingredient_id=UUID(food["id"]),
                allergen_key="sesame",
                status=status,
                source_name="Synthetic test evidence",
                source_reference="W20 test fixture",
            )
            for food, status in ((reviewed, "absent"), (possibly_contains, "possible"))
        ]
    )
    await db_session.commit()

    suggestions = await get_json(client, SUGGESTIONS, owner)
    assert [row["recipe_id"] for row in suggestions] == [safe]
