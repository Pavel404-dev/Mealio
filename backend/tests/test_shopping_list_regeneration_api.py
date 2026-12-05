"""Shopping needs follow the saved plan, including W16 confirmation and retries."""

from datetime import date
from decimal import Decimal

import pytest

from app.schemas.meal_plan_v2 import MealPlanItemV2Read
from tests.test_meal_plan_portions_api import get_json, ingredient
from tests.test_meal_plan_replacement_preview_api import (
    confirmation_url,
    plan,
    preview_url,
    recipe,
)
from tests.test_meal_plans_api import create_authenticated_user
from tests.test_pantry_api import add_pantry_item

SHOPPING = "/api/v1/shopping-list"
PANTRY = "/api/v1/pantry"
FIRST_DAY = "2026-12-06"
SECOND_DAY = "2026-12-07"
DATES = {"from_date": FIRST_DAY, "to_date": SECOND_DAY}


@pytest.fixture(autouse=True)
def fixed_today(monkeypatch):
    monkeypatch.setattr(
        "app.services.meal_plan_replacement.utc_today", lambda: date(2026, 12, 5)
    )


def assert_quantities(rows, expected):
    assert len(rows) == len(expected)  # A canonical ingredient occurs only once.
    assert {
        row["ingredient_id"]: tuple(
            Decimal(row[field])
            for field in (
                "required_quantity_g",
                "pantry_quantity_g",
                "missing_quantity_g",
            )
        )
        for row in rows
    } == {key: tuple(map(Decimal, amounts)) for key, amounts in expected.items()}


async def test_shopping_regenerates_after_replacement_replay_and_plan_deletion(client):
    _, owner = await create_authenticated_user(client)
    _, foreign = await create_authenticated_user(client)
    shared = await ingredient(client, owner)
    removed = await ingredient(client, owner)
    added = await ingredient(client, owner)

    dishes = []
    for title, components in [
        ("Original lunch", [(shared["id"], "100"), (removed["id"], "30")]),
        ("Replacement lunch", [(shared["id"], "40"), (added["id"], "20")]),
    ]:
        response = await client.post(
            "/api/v1/recipes",
            headers=owner,
            json={
                "title": title,
                "instructions": "Mix.",
                "servings": 3,
                "meal_type": "lunch",
                "ingredients": [
                    {"ingredient_id": component, "quantity_g": grams}
                    for component, grams in components
                ],
            },
        )
        assert response.status_code == 201, response.text
        dishes.append(response.json()["id"])
    original, replacement = dishes
    breakfast = await recipe(
        client,
        owner,
        shared["id"],
        title="Kept breakfast",
        meal="breakfast",
        quantity="0.01",
    )
    foreign_recipe = await recipe(
        client, foreign, shared["id"], title="Foreign lunch", quantity="900"
    )
    await plan(client, foreign, [(SECOND_DAY, "lunch", foreign_recipe, "3")])
    for headers, component, amount in [
        (owner, shared, "12"),
        (owner, removed, "2"),
        (owner, added, "9"),
        (foreign, shared, "999"),
    ]:
        await add_pantry_item(
            client, headers=headers, ingredient_id=component["id"], quantity_g=amount
        )
    pantry_before = await get_json(client, PANTRY, owner)
    saved = await plan(
        client,
        owner,
        [
            (FIRST_DAY, "breakfast", breakfast, "1"),
            (SECOND_DAY, "breakfast", breakfast, "1"),
            (SECOND_DAY, "lunch", original, "1"),
        ],
    )
    target = next(row for row in saved["items"] if row["meal_type"] == "lunch")
    per_plan = f"/api/v1/meal-plans/{saved['id']}/shopping-list"

    async def needs(url, **filters):
        return await get_json(
            client, url, owner, **(DATES | filters), subtract_pantry=True
        )

    before = await needs(per_plan)
    assert before == await needs(SHOPPING)
    # Sum exact thirds before rounding: 100/3 + 0.01/3 + 0.01/3 = 33.34 g.
    assert_quantities(
        before,
        {shared["id"]: ("33.34", "12", "21.34"), removed["id"]: ("10", "2", "8")},
    )
    first_day_before = await needs(per_plan, to_date=FIRST_DAY)
    assert_quantities(first_day_before, {shared["id"]: ("0", "12", "0")})
    proposal = await get_json(client, preview_url(saved["id"], target["id"]), owner)
    assert proposal["recipe_id"] == replacement
    assert Decimal(proposal["planned_servings"]) == 1
    assert await needs(per_plan) == before  # Preview is read-only.
    assert await needs(SHOPPING) == before

    url = confirmation_url(saved["id"], target["id"])
    payload = {"preview_id": proposal["preview_id"]}
    response = await client.post(url, headers=owner, json=payload)
    assert response.status_code == 200, response.text
    after = await needs(per_plan)
    assert_quantities(
        after,
        {shared["id"]: ("13.34", "12", "1.34"), added["id"]: ("6.67", "9", "0")},
    )
    assert await needs(SHOPPING) == after
    assert await needs(per_plan, to_date=FIRST_DAY) == first_day_before
    assert_quantities(
        await needs(per_plan, meal_type="lunch"),
        {shared["id"]: ("13.33", "12", "1.33"), added["id"]: ("6.67", "9", "0")},
    )
    replay = await client.post(url, headers=owner, json=payload)
    assert replay.status_code == 200 and replay.json() == response.json()
    assert await needs(per_plan) == after
    assert await needs(SHOPPING) == after
    assert (await client.get(per_plan, headers=foreign)).status_code == 404
    assert await get_json(client, PANTRY, owner) == pantry_before

    response = await client.delete(f"/api/v1/meal-plans/{saved['id']}", headers=owner)
    assert response.status_code == 204, response.text
    assert (await client.get(per_plan, headers=owner)).status_code == 404
    assert await needs(SHOPPING) == []
    assert await get_json(client, PANTRY, owner) == pantry_before


@pytest.mark.parametrize("failure", ["stale", "rollback"])
async def test_rejected_replacement_keeps_shopping_needs_and_stock(
    client, monkeypatch, failure
):
    _, owner = await create_authenticated_user(client)
    original_component = await ingredient(client, owner)
    alternative_component = await ingredient(client, owner)
    original = await recipe(client, owner, original_component["id"], title="Original")
    await recipe(client, owner, alternative_component["id"], title="Replacement")
    saved = await plan(client, owner, [(SECOND_DAY, "lunch", original, "1")])
    target = saved["items"][0]
    per_plan = f"/api/v1/meal-plans/{saved['id']}/shopping-list"
    before = await get_json(client, per_plan, owner, subtract_pantry=True)
    pantry_before = await get_json(client, PANTRY, owner)
    proposal = await get_json(client, preview_url(saved["id"], target["id"]), owner)
    url = confirmation_url(saved["id"], target["id"])
    payload = {"preview_id": proposal["preview_id"]}

    if failure == "stale":
        response = await client.post(url, headers=owner, json={"preview_id": "0" * 64})
        assert response.status_code == 409, response.text
    else:

        def fail_response(*args, **kwargs):
            raise RuntimeError("Synthetic response failure after replacement flush")

        with monkeypatch.context() as patch:
            patch.setattr(MealPlanItemV2Read, "model_validate", fail_response)
            with pytest.raises(RuntimeError, match="Synthetic response failure"):
                await client.post(url, headers=owner, json=payload)

    assert await get_json(client, per_plan, owner, subtract_pantry=True) == before
    assert (
        await get_json(client, SHOPPING, owner, **DATES, subtract_pantry=True) == before
    )
    assert await get_json(client, PANTRY, owner) == pantry_before
    # A failed write must not poison a subsequent valid confirmation.
    response = await client.post(url, headers=owner, json=payload)
    assert response.status_code == 200, response.text
    after = await get_json(client, per_plan, owner, subtract_pantry=True)
    assert [row["ingredient_id"] for row in after] == [alternative_component["id"]]
    assert await get_json(client, PANTRY, owner) == pantry_before
