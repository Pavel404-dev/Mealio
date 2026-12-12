import asyncio
from uuid import UUID, uuid4

import pytest

from app.schemas.food_log import FoodLogMealCreate
from app.services.food_log import FoodLogService
from tests.test_ai_recipe_save_api import (
    INGREDIENTS_URL,
    create_authenticated_user,
    create_ingredient,
)
from tests.test_food_log_api import DAY, DIARY, TIME, ZERO, _entry, _simple_recipe

MEALS = f"{DIARY}/meals"
V3 = f"{DIARY}/v3"


async def _day(client, headers, url=V3, bounds=DAY):
    response = await client.get(url, headers=headers, params=bounds)
    assert response.status_code == 200
    return response.json()


def _item(ingredient_id, quantity_g):
    return {"ingredient_id": ingredient_id, "quantity_g": quantity_g}


def _meal(*ingredients, **overrides):
    return {
        "request_id": str(uuid4()),
        "title": "Chicken and rice",
        "consumed_at": TIME,
        "ingredients": ingredients,
        **overrides,
    }


async def _base_meal(client, headers):
    rice = await create_ingredient(
        client,
        headers=headers,
        name="Cooked rice",
        calories="130",
        protein_g="2.7",
        carbs_g="28.2",
        fat_g="0.3",
    )
    chicken = await create_ingredient(client, headers=headers, name="Chicken")
    return _meal(_item(rice, "75"), _item(chicken, "100"))


def _nutrition(calories, protein, carbs, fat):
    return dict(zip(ZERO, (calories, protein, carbs, fat), strict=True))


async def test_meal_is_one_entry_in_a_mixed_day_and_preserves_older_views(client):
    _, owner = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, owner)
    assert (
        await client.post(DIARY, headers=owner, json=_entry(recipe))
    ).status_code == 201
    recipe_day = await _day(client, owner, DIARY)
    oats = await create_ingredient(
        client,
        headers=owner,
        calories="148",
        protein_g="5.2",
        carbs_g="24",
        fat_g="2.8",
        portion_g="40",
    )
    assert (
        await client.post(
            f"{DIARY}/ingredients",
            headers=owner,
            json={**_item(oats, "10"), "consumed_at": TIME, "request_id": str(uuid4())},
        )
    ).status_code == 201
    original = await _day(client, owner)
    assert original["nutrition"] == _nutrition("119.50", "16.80", "6.00", "2.50")

    data = await _base_meal(client, owner)
    response = await client.post(MEALS, headers=owner, json=data)
    assert response.status_code == 201
    entry = response.json()
    assert entry["source"] == "meal"
    assert entry["title"] == "Chicken and rice"
    assert entry["ingredients"] == [
        {**data["ingredients"][0], "title": "Cooked rice"},
        {**data["ingredients"][1], "title": "Chicken"},
    ]
    assert entry["nutrition"] == _nutrition("262.50", "33.03", "21.15", "3.83")
    day = await _day(client, owner)
    assert set(row["source"] for row in day["entries"]) == {
        "recipe",
        "ingredient",
        "meal",
    }
    assert len(day["entries"]) == 3 and entry in day["entries"]
    assert day["nutrition"] == _nutrition("382.00", "49.83", "27.15", "6.33")
    assert await _day(client, owner, f"{DIARY}/v2") == original
    assert await _day(client, owner, DIARY) == recipe_day
    legacy_update = await client.patch(
        f"{DIARY}/v2/{entry['id']}",
        headers=owner,
        json={"consumed_at": DAY["end"]},
    )
    assert legacy_update.status_code == 404

    update = {
        "ingredients": [
            {**data["ingredients"][0], "quantity_g": "25"},
            data["ingredients"][1],
        ]
    }
    response = await client.patch(f"{MEALS}/{entry['id']}", headers=owner, json=update)
    assert response.status_code == 200
    assert response.json()["nutrition"] == _nutrition("197.50", "31.68", "7.05", "3.68")
    assert (await _day(client, owner))["nutrition"] == _nutrition(
        "317.00", "48.48", "13.05", "6.18"
    )

    assert (
        await client.delete(f"{DIARY}/v2/{entry['id']}", headers=owner)
    ).status_code == 204
    assert await _day(client, owner) == original


async def test_catalog_changes_and_deletion_keep_retained_snapshots_editable(client):
    _, owner = await create_authenticated_user(client)
    data = await _base_meal(client, owner)
    response = await client.post(MEALS, headers=owner, json=data)
    assert response.status_code == 201
    entry = response.json()
    rice, chicken = data["ingredients"]
    source_url = f"{INGREDIENTS_URL}/{rice['ingredient_id']}"
    assert (
        await client.patch(
            source_url,
            headers=owner,
            json={
                "name": "Changed catalog rice",
                "nutrition_value": {"calories": "480", "portion_g": "40"},
            },
        )
    ).status_code == 200
    assert (await client.delete(source_url, headers=owner)).status_code == 204
    assert (await _day(client, owner))["entries"] == [entry]
    assert (await client.post(MEALS, headers=owner, json=data)).json() == entry

    broccoli = await create_ingredient(
        client,
        headers=owner,
        name="Broccoli",
        calories="35",
        protein_g="2.4",
        carbs_g="7.2",
        fat_g="0.4",
    )
    update = {
        "title": "  Rice and broccoli  ",
        "ingredients": [_item(broccoli, "100"), {**rice, "quantity_g": "25"}],
    }
    url = f"{MEALS}/{entry['id']}"
    response = await client.patch(url, headers=owner, json=update)
    assert response.status_code == 200
    changed = response.json()
    assert changed["title"] == "Rice and broccoli"
    assert changed["ingredients"] == [
        {**_item(broccoli, "100"), "title": "Broccoli"},
        {**rice, "quantity_g": "25", "title": "Cooked rice"},
    ]
    assert changed["nutrition"] == _nutrition("67.50", "3.08", "14.25", "0.48")
    assert chicken["ingredient_id"] not in [
        row["ingredient_id"] for row in changed["ingredients"]
    ]
    assert (await _day(client, owner))["entries"] == [changed]

    # A repeated patch retains the snapshot it already added, even if its
    # catalog source has since been deleted.
    assert (
        await client.delete(f"{INGREDIENTS_URL}/{broccoli}", headers=owner)
    ).status_code == 204
    assert (await client.patch(url, headers=owner, json=update)).json() == changed
    assert (await client.post(MEALS, headers=owner, json=data)).json() == changed


async def test_meal_operations_and_creation_retries_are_scoped_to_the_owner(client):
    _, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    data = await _base_meal(client, owner)
    response = await client.post(MEALS, headers=owner, json=data)
    assert response.status_code == 201
    entry = response.json()
    url = f"{MEALS}/{entry['id']}"
    delete_url = f"{DIARY}/v2/{entry['id']}"
    assert (await client.get(V3, params=DAY)).status_code == 401
    assert (await client.post(MEALS, json=data)).status_code == 401
    assert (await client.patch(url, json={"title": "Changed"})).status_code == 401
    assert (await client.delete(delete_url)).status_code == 401
    assert await _day(client, other) == {"entries": [], "nutrition": ZERO}
    assert (
        await client.patch(url, headers=other, json={"title": "Changed"})
    ).status_code == 404
    assert (await client.delete(delete_url, headers=other)).status_code == 404
    response = await client.post(MEALS, headers=other, json=data)
    assert response.status_code == 201 and response.json()["id"] != entry["id"]
    assert (await _day(client, owner))["entries"] == [entry]
    assert (await _day(client, other))["entries"] == [response.json()]


async def test_concurrent_meal_retries_and_cross_source_request_conflicts(client):
    _, owner = await create_authenticated_user(client)
    data = await _base_meal(client, owner)
    equivalent = {
        **data,
        "title": "  Chicken and rice  ",
        "consumed_at": "2026-12-06T11:30:00Z",
        "ingredients": [
            {**data["ingredients"][0], "quantity_g": "75.00"},
            data["ingredients"][1],
        ],
    }
    responses = await asyncio.wait_for(
        asyncio.gather(
            client.post(MEALS, headers=owner, json=data),
            client.post(MEALS, headers=owner, json=equivalent),
        ),
        timeout=15,
    )
    assert [r.status_code for r in responses] == [201, 201]
    assert responses[0].json() == responses[1].json()
    recipe = await _simple_recipe(client, owner)
    assert (
        await client.post(
            DIARY,
            headers=owner,
            json=_entry(recipe, request_id=data["request_id"]),
        )
    ).status_code == 409
    assert (
        await client.post(
            MEALS,
            headers=owner,
            json={**data, "title": "Other title"},
        )
    ).status_code == 409
    assert (await _day(client, owner))["entries"] == [responses[0].json()]


async def test_meal_validation_and_missing_catalog_rows_leave_history_untouched(client):
    _, owner = await create_authenticated_user(client)
    data = await _base_meal(client, owner)
    rice, chicken = data["ingredients"]
    missing = await client.post(
        INGREDIENTS_URL, headers=owner, json={"name": "No nutrition"}
    )
    assert missing.status_code == 201
    incomplete = _item(missing.json()["id"], "10")
    for fields, code in [
        ({"title": "   "}, 422),
        ({"title": "Bad\x00title"}, 422),
        ({"ingredients": [rice]}, 422),
        ({"ingredients": [rice, rice]}, 422),
        ({"ingredients": [_item(str(uuid4()), "10") for _ in range(21)]}, 422),
        ({"ingredients": [rice, {**chicken, "quantity_g": "0.001"}]}, 422),
        ({"ingredients": [rice, {**chicken, "calories": "1"}]}, 422),
        ({"ingredients": [rice, incomplete]}, 422),
        ({"ingredients": [rice, _item(str(uuid4()), "10")]}, 404),
        ({"user_id": str(uuid4())}, 422),
    ]:
        response = await client.post(MEALS, headers=owner, json={**data, **fields})
        assert response.status_code == code
        if fields.get("ingredients") == [rice, incomplete]:
            assert response.json()["detail"] == {
                "code": "incomplete_ingredient_nutrition"
            }
    assert await _day(client, owner) == {"entries": [], "nutrition": ZERO}
    response = await client.post(MEALS, headers=owner, json=data)
    assert response.status_code == 201
    entry = response.json()
    for changes, code in [
        ({"title": "Should not persist", "ingredients": [rice, incomplete]}, 422),
        ({"ingredients": [rice, _item(str(uuid4()), "10")]}, 404),
        ({"ingredients": None}, 422),
        ({"ingredients": [rice]}, 422),
        ({"title": None}, 422),
        ({"source": "recipe"}, 422),
    ]:
        assert (
            await client.patch(
                f"{MEALS}/{entry['id']}",
                headers=owner,
                json=changes,
            )
        ).status_code == code
    assert (await _day(client, owner))["entries"] == [entry]


async def test_daily_totals_sum_unrounded_parts_and_meal_moves_between_days(client):
    _, owner = await create_authenticated_user(client)
    items = [
        _item(
            await create_ingredient(client, headers=owner, calories="1", portion_g="3"),
            "1",
        )
        for _ in range(2)
    ]
    response = await client.post(MEALS, headers=owner, json=_meal(*items))
    assert response.status_code == 201
    meal = response.json()
    assert meal["nutrition"]["total_calories"] == "0.67"
    recipe = await _simple_recipe(client, owner, calories="1", servings=3)
    assert (
        await client.post(DIARY, headers=owner, json=_entry(recipe))
    ).status_code == 201
    assert (await _day(client, owner))["nutrition"]["total_calories"] == "1.00"
    assert (
        await client.patch(
            f"{MEALS}/{meal['id']}",
            headers=owner,
            json={"consumed_at": DAY["end"]},
        )
    ).status_code == 200
    assert (await _day(client, owner))["nutrition"]["total_calories"] == "0.33"
    tomorrow = {"start": DAY["end"], "end": "2026-12-08T00:00:00+01:00"}
    assert (await _day(client, owner, bounds=tomorrow))["nutrition"][
        "total_calories"
    ] == "0.67"


async def test_failed_composed_meal_commit_rolls_back_all_items_and_request_key(
    client,
    async_session_maker,
    monkeypatch,
):
    user, owner = await create_authenticated_user(client)
    payload = await _base_meal(client, owner)
    async with async_session_maker() as db:

        async def fail_commit():
            raise RuntimeError("injected meal diary commit failure")

        monkeypatch.setattr(db, "commit", fail_commit)
        with pytest.raises(RuntimeError, match="injected meal diary commit failure"):
            await FoodLogService(db).add_meal(
                UUID(user["id"]), FoodLogMealCreate.model_validate(payload)
            )
        assert not db.in_transaction()
    assert await _day(client, owner) == {"entries": [], "nutrition": ZERO}
    assert (await client.post(MEALS, headers=owner, json=payload)).status_code == 201
