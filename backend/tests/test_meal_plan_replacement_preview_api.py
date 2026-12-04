import asyncio
from datetime import date
from decimal import Decimal
from uuid import UUID, uuid4

import pytest
from sqlalchemy import update

from app.models.ingredient import IngredientAllergenVerification
from app.models.user_nutrition_profile import UserNutritionProfile
from app.repositories.recipes import RecipesRepository
from app.schemas.meal_plan_v2 import MealPlanItemV2Read
from tests.test_meal_plan_portions_api import assert_totals, get_json, ingredient
from tests.test_meal_plans_api import create_authenticated_user
from tests.test_user_preferences_nutrition_api import NUTRITION_PROFILE_URL

V1 = "/api/v1/meal-plans"
V2 = "/api/v2/meal-plans"
TODAY = "2026-12-04"
TOMORROW = "2026-12-05"
LATER = "2026-12-06"
YESTERDAY = "2026-12-03"


@pytest.fixture(autouse=True)
def fixed_today(monkeypatch):
    monkeypatch.setattr(
        "app.services.meal_plan_replacement.utc_today",
        lambda: date.fromisoformat(TODAY),
    )


async def recipe(
    client,
    headers,
    ingredient_id,
    *,
    title,
    meal="lunch",
    quantity="100",
    diet="vegetarian",
    minutes=12,
):
    response = await client.post(
        "/api/v1/recipes",
        headers=headers,
        json={
            "title": title,
            "instructions": "Mix.",
            "servings": 3,
            "meal_type": meal,
            "diet_type": diet,
            "prep_time_minutes": minutes,
            "ingredients": [{"ingredient_id": ingredient_id, "quantity_g": quantity}],
        },
    )
    assert response.status_code == 201, response.text
    return response.json()["id"]


async def plan(client, headers, items, *, version=V2):
    response = await client.post(
        version,
        headers=headers,
        json={
            "title": "Replacement test plan",
            "start_date": min(day for day, _, _, _ in items),
            "end_date": max(day for day, _, _, _ in items),
            "items": [
                {
                    "planned_date": day,
                    "meal_type": meal,
                    "recipe_id": recipe_id,
                    **({"planned_servings": servings} if version == V2 else {}),
                }
                for day, meal, recipe_id, servings in items
            ],
        },
    )
    assert response.status_code == 201, response.text
    return response.json()


def preview_url(plan_id, item_id):
    return f"{V2}/{plan_id}/items/{item_id}/replacement-preview"


def confirmation_url(plan_id, item_id):
    return f"{V2}/{plan_id}/items/{item_id}/replacement"


async def test_replacement_ranks_eligible_recipes_and_confirms_exactly_once(
    client, db_session
):
    account, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    reviewed = await ingredient(
        client, owner, calories="100", protein="20", carbs="8", fat="4"
    )
    disliked = await ingredient(client, owner, calories="100")
    unreviewed = await ingredient(client, owner, calories="100")
    original = await recipe(
        client, owner, reviewed["id"], title="Original lunch", quantity="101"
    )
    breakfast = await recipe(
        client, owner, reviewed["id"], title="Kept breakfast", meal="breakfast"
    )
    replacement = await recipe(client, owner, reviewed["id"], title="New lunch")
    await recipe(client, owner, reviewed["id"], title="Larger lunch", quantity="200")
    # These options would hit the remaining target if their respective filter failed.
    for selected_headers, component, extra in [
        (other, reviewed, {"title": "Foreign lunch"}),
        (owner, reviewed, {"title": "Other slot", "meal": "dinner"}),
        (owner, reviewed, {"title": "Other diet", "diet": "keto"}),
        (owner, reviewed, {"title": "Too slow", "minutes": 16}),
        (owner, reviewed, {"title": "Unknown time", "minutes": None}),
        (owner, disliked, {"title": "Disliked ingredient"}),
        (owner, unreviewed, {"title": "Missing allergen coverage"}),
    ]:
        await recipe(client, selected_headers, component["id"], quantity="101", **extra)
    db_session.add(
        UserNutritionProfile(
            user_id=UUID(account["id"]),
            diet_type="vegetarian",
            daily_calories_target=67,
            allergies=["Sesame"],
            disliked_ingredients=[disliked["name"]],
            max_cooking_time_minutes=15,
        )
    )
    db_session.add_all(
        [
            IngredientAllergenVerification(
                ingredient_id=UUID(component["id"]),
                allergen_key="sesame",
                status="absent",
                source_name="Synthetic test evidence",
                source_reference="Replacement fixture",
            )
            for component in (reviewed, disliked)
        ]
    )
    await db_session.commit()

    saved = await plan(
        client,
        owner,
        [
            (TOMORROW, "breakfast", breakfast, "1"),
            (TOMORROW, "lunch", original, "1.25"),
            (LATER, "lunch", original, "1"),
        ],
    )
    item = next(
        row
        for row in saved["items"]
        if row["meal_type"] == "lunch" and row["planned_date"] == TOMORROW
    )
    plan_url = f"{V2}/{saved['id']}"
    before = await get_json(client, plan_url, owner, include_nutrition="true")
    url = preview_url(saved["id"], item["id"])
    result = await get_json(client, url, owner)
    assert result["item_id"] == item["id"]
    assert result["planned_date"] == TOMORROW
    assert result["meal_type"] == "lunch"
    assert result["recipe_id"] == replacement
    assert result["recipe_title"] == "New lunch"
    assert Decimal(result["planned_servings"]) == 1
    assert_totals(result["nutrition"], "33.33", "6.67", "2.67", "1.33")
    assert_totals(result["projected_daily_nutrition"], "66.67", "13.33", "5.33", "2.67")
    assert await get_json(client, url, owner) == result
    assert await get_json(client, plan_url, owner, include_nutrition="true") == before

    confirm_url = confirmation_url(saved["id"], item["id"])
    payload = {"preview_id": result["preview_id"]}
    first, replay = await asyncio.gather(
        client.post(confirm_url, headers=owner, json=payload),
        client.post(confirm_url, headers=owner, json=payload),
    )
    assert first.status_code == replay.status_code == 200
    persisted = first.json()
    assert persisted == replay.json()
    assert persisted["id"] == item["id"]
    assert persisted["planned_date"] == TOMORROW
    assert persisted["meal_type"] == "lunch"
    assert persisted["recipe_id"] == replacement
    assert Decimal(persisted["planned_servings"]) == 1

    after = await get_json(client, plan_url, owner, include_nutrition="true")
    assert [row for row in after["items"] if row["id"] != item["id"]] == [
        row for row in before["items"] if row["id"] != item["id"]
    ]
    changed = next(row for row in after["items"] if row["id"] == item["id"])
    assert changed["nutrition"] == result["nutrition"]
    daily = next(row for row in after["daily_nutrition"] if row["date"] == TOMORROW)
    assert {field: daily[field] for field in result["projected_daily_nutrition"]} == (
        result["projected_daily_nutrition"]
    )


async def test_replacement_protects_owned_plan_scope_dates_and_original_meal(client):
    _, owner = await create_authenticated_user(client)
    _, foreign = await create_authenticated_user(client)
    component = await ingredient(client, owner)
    current = await recipe(client, owner, component["id"], title="Only lunch")
    saved = await plan(
        client,
        owner,
        [(day, "lunch", current, "1") for day in (YESTERDAY, TODAY, TOMORROW)],
    )
    legacy = await plan(
        client, owner, [(TOMORROW, "brunch", current, None)], version=V1
    )
    urls = {
        row["planned_date"]: preview_url(saved["id"], row["id"])
        for row in saved["items"]
    }
    plan_url = f"{V2}/{saved['id']}"
    before = await get_json(client, plan_url, owner, include_nutrition="true")

    assert (await client.get(urls[TOMORROW])).status_code == 401
    assert (await client.get(urls[TOMORROW], headers=foreign)).status_code == 404
    for absent_item in (str(uuid4()), legacy["items"][0]["id"]):
        response = await client.get(
            preview_url(saved["id"], absent_item), headers=owner
        )
        assert response.status_code == 404, response.text
    for ineligible in (
        urls[YESTERDAY],
        urls[TODAY],
        preview_url(legacy["id"], legacy["items"][0]["id"]),
    ):
        response = await client.get(ineligible, headers=owner)
        assert response.status_code == 409, response.text
    response = await client.get(urls[TOMORROW], headers=owner)
    assert response.status_code == 422, response.text

    future = next(row for row in saved["items"] if row["planned_date"] == TOMORROW)
    url = confirmation_url(saved["id"], future["id"])
    payload = {"preview_id": "0" * 64}
    assert (await client.post(url, json=payload)).status_code == 401
    assert (await client.post(url, headers=foreign, json=payload)).status_code == 404
    assert (await client.post(url, headers=owner, json={})).status_code == 422
    wrong_item = confirmation_url(saved["id"], legacy["items"][0]["id"])
    assert (
        await client.post(wrong_item, headers=owner, json=payload)
    ).status_code == 404
    for row in saved["items"]:
        response = await client.post(
            confirmation_url(saved["id"], row["id"]), headers=owner, json=payload
        )
        assert response.status_code == 409, response.text
    assert await get_json(client, plan_url, owner, include_nutrition="true") == before


@pytest.mark.parametrize("change", ["profile", "day", "restored_item", "midnight"])
async def test_confirmation_rechecks_an_older_preview(client, monkeypatch, change):
    _, owner = await create_authenticated_user(client)
    component = await ingredient(client, owner)
    original = await recipe(client, owner, component["id"], title="Original")
    await recipe(client, owner, component["id"], title="Replacement")
    breakfast = await recipe(
        client, owner, component["id"], title="Breakfast", meal="breakfast"
    )
    saved = await plan(
        client,
        owner,
        [(TOMORROW, "lunch", original, None), (TOMORROW, "breakfast", breakfast, "1")],
    )
    target = next(row for row in saved["items"] if row["meal_type"] == "lunch")
    other = next(row for row in saved["items"] if row["meal_type"] == "breakfast")
    preview = await get_json(client, preview_url(saved["id"], target["id"]), owner)
    plan_url = f"{V2}/{saved['id']}"

    if change == "profile":
        response = await client.patch(
            NUTRITION_PROFILE_URL, headers=owner, json={"allergies": ["Sesame"]}
        )
        assert response.status_code == 200, response.text
    elif change == "day":
        response = await client.patch(
            f"{plan_url}/items/{other['id']}",
            headers=owner,
            json={"planned_servings": "2"},
        )
        assert response.status_code == 200, response.text
    elif change == "restored_item":
        for amount in ("2", None):
            response = await client.patch(
                f"{plan_url}/items/{target['id']}",
                headers=owner,
                json={"planned_servings": amount},
            )
            assert response.status_code == 200, response.text
    else:
        monkeypatch.setattr(
            "app.services.meal_plan_replacement.utc_today",
            lambda: date.fromisoformat(TOMORROW),
        )

    before = await get_json(client, plan_url, owner, include_nutrition="true")
    response = await client.post(
        confirmation_url(saved["id"], target["id"]),
        headers=owner,
        json={"preview_id": preview["preview_id"]},
    )
    assert response.status_code == 409, response.text
    assert await get_json(client, plan_url, owner, include_nutrition="true") == before


async def test_two_confirmations_for_the_same_day_use_a_fresh_day_snapshot(client):
    _, owner = await create_authenticated_user(client)
    component = await ingredient(client, owner)
    originals = {
        meal: await recipe(
            client, owner, component["id"], title=f"Old {meal}", meal=meal
        )
        for meal in ("lunch", "dinner")
    }
    replacements = {
        meal: await recipe(
            client, owner, component["id"], title=f"New {meal}", meal=meal
        )
        for meal in originals
    }
    saved = await plan(
        client,
        owner,
        [(TOMORROW, meal, original, "1") for meal, original in originals.items()],
    )
    previews = [
        await get_json(client, preview_url(saved["id"], item["id"]), owner)
        for item in saved["items"]
    ]
    results = await asyncio.gather(
        *(
            client.post(
                confirmation_url(saved["id"], preview["item_id"]),
                headers=owner,
                json={"preview_id": preview["preview_id"]},
            )
            for preview in previews
        )
    )
    assert sorted(result.status_code for result in results) == [200, 409]
    updated = (await get_json(client, f"{V2}/{saved['id']}", owner))["items"]
    assert sum(row["recipe_id"] in replacements.values() for row in updated) == 1


async def test_confirmation_rechecks_allergen_evidence_withdrawn_during_save(
    client, async_session_maker, db_session, monkeypatch
):
    account, owner = await create_authenticated_user(client)
    component = await ingredient(client, owner)
    original = await recipe(client, owner, component["id"], title="Original")
    await recipe(client, owner, component["id"], title="Replacement")
    component_id = UUID(component["id"])
    db_session.add(
        UserNutritionProfile(user_id=UUID(account["id"]), allergies=["Sesame"])
    )
    db_session.add(
        IngredientAllergenVerification(
            ingredient_id=component_id,
            allergen_key="sesame",
            status="absent",
            source_name="Synthetic test evidence",
            source_reference="Replacement fixture",
        )
    )
    await db_session.commit()
    saved = await plan(client, owner, [(TOMORROW, "lunch", original, "1")])
    item_id = saved["items"][0]["id"]
    preview = await get_json(client, preview_url(saved["id"], item_id), owner)
    lock_evidence = RecipesRepository.lock_absent_allergen_verifications

    async def withdraw_before_lock(self, **kwargs):
        async with async_session_maker() as session, session.begin():
            await session.execute(
                update(IngredientAllergenVerification)
                .where(IngredientAllergenVerification.ingredient_id == component_id)
                .values(status="possible")
            )
        return await lock_evidence(self, **kwargs)

    monkeypatch.setattr(
        RecipesRepository, "lock_absent_allergen_verifications", withdraw_before_lock
    )
    response = await client.post(
        confirmation_url(saved["id"], item_id),
        headers=owner,
        json={"preview_id": preview["preview_id"]},
    )
    assert response.status_code == 409, response.text
    assert (await get_json(client, f"{V2}/{saved['id']}", owner))["items"] == saved[
        "items"
    ]


async def test_failed_confirmation_rolls_back_the_meal_and_its_receipt(
    client, monkeypatch
):
    _, owner = await create_authenticated_user(client)
    component = await ingredient(client, owner)
    original = await recipe(client, owner, component["id"], title="Original")
    replacement = await recipe(client, owner, component["id"], title="Replacement")
    saved = await plan(client, owner, [(TOMORROW, "lunch", original, "1")])
    item_id = saved["items"][0]["id"]
    preview = await get_json(client, preview_url(saved["id"], item_id), owner)
    url = confirmation_url(saved["id"], item_id)
    payload = {"preview_id": preview["preview_id"]}

    def fail_response(*args, **kwargs):
        raise RuntimeError("synthetic response failure after flush")

    with monkeypatch.context() as patch:
        patch.setattr(MealPlanItemV2Read, "model_validate", fail_response)
        with pytest.raises(RuntimeError, match="synthetic response failure"):
            await client.post(url, headers=owner, json=payload)

    assert (await get_json(client, f"{V2}/{saved['id']}", owner))["items"] == saved[
        "items"
    ]
    response = await client.post(url, headers=owner, json=payload)
    assert response.status_code == 200, response.text
    assert response.json()["recipe_id"] == replacement
