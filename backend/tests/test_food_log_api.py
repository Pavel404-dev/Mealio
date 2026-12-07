import asyncio
from uuid import UUID, uuid4

import pytest

from app.schemas.food_log import FoodLogEntryCreate
from app.services.food_log import FoodLogService
from tests.test_ai_recipe_save_api import (
    INGREDIENTS_URL,
    RECIPES_URL,
    create_authenticated_user,
    create_ingredient,
)

DIARY = "/api/v1/food-log"
TIME = "2026-12-06T12:30:00+01:00"
DAY = {"start": "2026-12-06T00:00:00+01:00", "end": "2026-12-07T00:00:00+01:00"}
ZERO = {
    "total_calories": "0.00",
    "total_protein_g": "0.00",
    "total_carbs_g": "0.00",
    "total_fat_g": "0.00",
}


async def _recipe(client, headers, *, ingredients, servings=2, title="Lunch"):
    response = await client.post(
        RECIPES_URL,
        headers=headers,
        json={
            "title": title,
            "instructions": "Cook and serve.",
            "servings": servings,
            "ingredients": [
                {"ingredient_id": ingredient_id, "quantity_g": grams}
                for ingredient_id, grams in ingredients
            ],
        },
    )
    assert response.status_code == 201
    return response.json()["id"]


async def _simple_recipe(client, headers, *, calories="165", servings=2):
    ingredient = await create_ingredient(client, headers=headers, calories=calories)
    return await _recipe(
        client, headers, ingredients=[(ingredient, 100)], servings=servings
    )


def _entry(recipe, **overrides):
    return {
        "request_id": str(uuid4()),
        "recipe_id": recipe,
        "consumed_at": TIME,
        "servings": "1",
        **overrides,
    }


async def _day(client, headers, day=DAY):
    response = await client.get(DIARY, headers=headers, params=day)
    assert response.status_code == 200
    return response.json()


async def test_log_edit_and_delete_real_recipe_recalculate_all_daily_nutrients(client):
    _, headers = await create_authenticated_user(client)
    portions = []
    for name, grams, calories, protein, carbs, fat in [
        ("Chicken", 300, "165", "31", "0", "3.6"),
        ("Buckwheat", 400, "92", "3.4", "19.9", "0.6"),
        ("Broccoli", 200, "35", "2.4", "7.2", "0.4"),
    ]:
        ingredient = await create_ingredient(
            client,
            headers=headers,
            name=name,
            calories=calories,
            protein_g=protein,
            carbs_g=carbs,
            fat_g=fat,
        )
        portions.append((ingredient, grams))
    name = "Курица с гречкой и брокколи"
    recipe = await _recipe(client, headers, title=name, ingredients=portions)
    original = await _day(client, headers)
    assert original == {"entries": [], "nutrition": ZERO}

    response = await client.post(DIARY, headers=headers, json=_entry(recipe))
    assert response.status_code == 201
    entry = response.json()
    assert entry["recipe_id"] == recipe
    assert entry["title"] == name
    assert entry["source"] == "recipe"
    assert entry["consumed_at"] == "2026-12-06T11:30:00Z"
    assert entry["nutrition"] == {
        "total_calories": "466.50",
        "total_protein_g": "55.70",
        "total_carbs_g": "47.00",
        "total_fat_g": "7.00",
    }
    assert await _day(client, headers) == {
        "entries": [entry],
        "nutrition": entry["nutrition"],
    }

    url = f"{DIARY}/{entry['id']}"
    response = await client.patch(url, headers=headers, json={"servings": "0.50"})
    assert response.status_code == 200
    saved = response.json()
    assert saved["consumed_at"] == entry["consumed_at"]
    assert saved["servings"] == "0.5"
    assert saved["nutrition"] == {
        "total_calories": "233.25",
        "total_protein_g": "27.85",
        "total_carbs_g": "23.50",
        "total_fat_g": "3.50",
    }
    assert await _day(client, headers) == {
        "entries": [saved],
        "nutrition": saved["nutrition"],
    }

    assert (await client.delete(url, headers=headers)).status_code == 204
    assert await _day(client, headers) == original


async def test_recipe_changes_and_deletion_preserve_logged_nutrition(client):
    _, headers = await create_authenticated_user(client)
    ingredient = await create_ingredient(client, headers=headers)
    recipe = await _recipe(client, headers, ingredients=[(ingredient, 100)])
    response = await client.post(DIARY, headers=headers, json=_entry(recipe))
    assert response.status_code == 201
    entry = response.json()
    assert entry["nutrition"]["total_calories"] == "82.50"

    recipe_url = f"{RECIPES_URL}/{recipe}"
    response = await client.patch(
        recipe_url,
        headers=headers,
        json={
            "title": "Changed recipe",
            "servings": 4,
            "ingredients": [{"ingredient_id": ingredient, "quantity_g": 500}],
        },
    )
    assert response.status_code == 200
    assert (await _day(client, headers))["entries"] == [entry]

    assert (await client.delete(recipe_url, headers=headers)).status_code == 204
    assert (await _day(client, headers))["entries"] == [{**entry, "recipe_id": None}]
    response = await client.patch(
        f"{DIARY}/{entry['id']}", headers=headers, json={"servings": "2"}
    )
    assert response.status_code == 200
    assert response.json()["nutrition"]["total_calories"] == "165.00"
    assert response.json()["title"] == "Lunch"


async def test_long_local_day_includes_both_dst_hours_and_rounds_once(client):
    _, headers = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, headers, calories="1", servings=3)
    day = {
        "start": "2026-10-25T00:00:00+02:00",
        "end": "2026-10-26T00:00:00+01:00",
    }
    included = []
    for when, inside in [
        ("2026-10-24T21:59:59Z", False),
        (day["start"], True),
        ("2026-10-25T02:30:00+02:00", True),
        ("2026-10-25T02:30:00+01:00", True),
        (day["end"], False),
    ]:
        response = await client.post(
            DIARY, headers=headers, json=_entry(recipe, consumed_at=when)
        )
        assert response.status_code == 201
        if inside:
            included.append(response.json())
    actual = await _day(client, headers, day)
    assert actual["entries"] == included
    assert [entry["nutrition"]["total_calories"] for entry in included] == ["0.33"] * 3
    assert actual["nutrition"]["total_calories"] == "1.00"

    url = f"{DIARY}/{included[-1]['id']}"
    response = await client.patch(
        url, headers=headers, json={"consumed_at": day["end"]}
    )
    assert response.status_code == 200
    assert (await _day(client, headers, day))["nutrition"]["total_calories"] == "0.67"
    following = await _day(
        client,
        headers,
        {"start": day["end"], "end": "2026-10-27T00:00:00+01:00"},
    )
    assert len(following["entries"]) == 2
    assert following["nutrition"]["total_calories"] == "0.67"


async def test_digital_diary_entries_are_private(client):
    _, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, owner)
    data = _entry(recipe)
    response = await client.post(DIARY, headers=owner, json=data)
    assert response.status_code == 201
    url = f"{DIARY}/{response.json()['id']}"

    assert (await client.get(DIARY, params=DAY)).status_code == 401
    assert (await client.post(DIARY, json=data)).status_code == 401
    assert (await client.patch(url, json={"servings": "12"})).status_code == 401
    assert (await client.delete(url)).status_code == 401
    assert await _day(client, other) == {"entries": [], "nutrition": ZERO}
    assert (await client.post(DIARY, headers=other, json=data)).status_code == 404
    assert (
        await client.patch(url, headers=other, json={"servings": "12"})
    ).status_code == 404
    assert (await client.delete(url, headers=other)).status_code == 404
    assert (await _day(client, owner))["entries"] == [response.json()]

    other_recipe = await _simple_recipe(client, other)
    own_request = {**data, "recipe_id": other_recipe}
    other_response = await client.post(DIARY, headers=other, json=own_request)
    assert other_response.status_code == 201
    assert other_response.json()["id"] != response.json()["id"]


async def test_concurrent_retries_are_one_entry_and_changed_payload_conflicts(client):
    _, headers = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, headers)
    data = _entry(recipe)
    retries = [
        data,
        {**data, "servings": "1.00", "consumed_at": "2026-12-06T11:30:00Z"},
    ]
    responses = await asyncio.wait_for(
        asyncio.gather(
            *(client.post(DIARY, headers=headers, json=item) for item in retries)
        ),
        timeout=15,
    )
    assert [response.status_code for response in responses] == [201, 201]
    entry = responses[0].json()
    assert responses[1].json() == entry
    assert (
        await client.post(DIARY, headers=headers, json={**data, "servings": "3"})
    ).status_code == 409
    assert (await _day(client, headers))["entries"] == [entry]


async def test_missing_nutrition_does_not_log_a_partial_meal(client):
    _, headers = await create_authenticated_user(client)
    known = await create_ingredient(client, headers=headers)
    response = await client.post(
        INGREDIENTS_URL,
        headers=headers,
        json={"name": "Unmeasured stock", "category": "test"},
    )
    assert response.status_code == 201
    unknown = response.json()["id"]
    recipe = await _recipe(client, headers, ingredients=[(known, 100), (unknown, 200)])
    response = await client.post(DIARY, headers=headers, json=_entry(recipe))
    assert response.status_code == 422
    assert response.json()["detail"] == {"code": "incomplete_recipe_nutrition"}
    assert await _day(client, headers) == {"entries": [], "nutrition": ZERO}


async def test_invalid_times_and_serving_precision_do_not_change_entries(client):
    _, headers = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, headers)
    for fields in [
        {"servings": "0.009"},
        {"servings": "12.01"},
        {"servings": "NaN"},
        {"servings": True},
        {"consumed_at": "2026-12-06T12:30:00"},
        {"consumed_at": "9999-12-31T23:59:59-05:00"},
        {"total_calories": "0"},
    ]:
        assert (
            await client.post(DIARY, headers=headers, json=_entry(recipe, **fields))
        ).status_code == 422
    for bounds in [
        {"start": DAY["end"], "end": DAY["start"]},
        {"start": DAY["start"], "end": "2026-12-08T00:00:00+01:00"},
        {"start": "2026-12-06T00:00:00", "end": DAY["end"]},
    ]:
        assert (
            await client.get(DIARY, headers=headers, params=bounds)
        ).status_code == 422
    assert await _day(client, headers) == {"entries": [], "nutrition": ZERO}

    response = await client.post(DIARY, headers=headers, json=_entry(recipe))
    assert response.status_code == 201
    entry = response.json()
    for fields in [{}, {"servings": None}, {"servings": "1.001"}, {"title": "Changed"}]:
        assert (
            await client.patch(f"{DIARY}/{entry['id']}", headers=headers, json=fields)
        ).status_code == 422
    assert (await _day(client, headers))["entries"] == [entry]


async def test_failed_insert_commit_rolls_back_entry_and_request_key(
    client, async_session_maker, monkeypatch
):
    user, headers = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, headers)
    data = _entry(recipe)
    async with async_session_maker() as db:

        async def fail_commit():
            raise RuntimeError("injected diary commit failure")

        monkeypatch.setattr(db, "commit", fail_commit)
        with pytest.raises(RuntimeError, match="injected diary commit failure"):
            await FoodLogService(db).add_recipe(
                UUID(user["id"]), FoodLogEntryCreate.model_validate(data)
            )
        assert not db.in_transaction()
    assert await _day(client, headers) == {"entries": [], "nutrition": ZERO}
    assert (await client.post(DIARY, headers=headers, json=data)).status_code == 201
