import asyncio
from uuid import UUID, uuid4

import pytest

from app.repositories.meal_plans import MealPlansRepository
from app.schemas.food_log import PlannedMealLogCreate
from app.services import nutrition_transaction
from app.services.food_log import FoodLogService
from tests.test_ai_recipe_save_api import (
    INGREDIENTS_URL,
    RECIPES_URL,
    create_authenticated_user,
)
from tests.test_food_log_api import (
    DAY,
    DIARY,
    TIME,
    ZERO,
    _entry,
    _recipe,
    _simple_recipe,
)
from tests.test_food_log_meals_api import MEALS, _base_meal, _day, _nutrition
from tests.test_meal_plan_portions_api import V1, V2, get_json, item


async def _plan(client, headers, recipe, *, servings="1.25", slots=("lunch",)):
    date = "2026-12-06"
    response = await client.post(
        V2,
        headers=headers,
        json={
            "title": "Saved meals",
            "start_date": date,
            "items": [
                item(recipe, servings=servings, day=date, meal_type=slot)
                for slot in slots
            ],
        },
    )
    assert response.status_code == 201
    return response.json()


def _mark(meal):
    plan_id, item_id = meal["meal_plan_id"], meal["id"]
    payload = {k: v for k, v in meal.items() if k not in ("id", "meal_plan_id")}
    return f"{V2}/{plan_id}/items/{item_id}/eaten", {
        **payload,
        "day": DAY,
        "consumed_at": TIME,
    }


async def test_planned_portion_adds_once_to_mixed_actual_day_and_keeps_plan(client):
    _, owner = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, owner)
    plan = await _plan(client, owner, recipe, slots=("lunch", "snack"))
    detail = f"{V2}/{plan['id']}"
    before = await get_json(client, detail, owner, include_nutrition=True)
    assert "food_log_entry_id" not in before["items"][0]
    assert (await _day(client, owner))["nutrition"] == ZERO
    # Another real meal, even from the same recipe, is independent.
    assert (
        await client.post(DIARY, headers=owner, json=_entry(recipe))
    ).status_code == 201
    assert (
        await client.post(MEALS, headers=owner, json=await _base_meal(client, owner))
    ).status_code == 201
    url, payload = _mark(plan["items"][0])
    payload["consumed_at"] = DAY["start"]
    result = await client.post(url, headers=owner, json=payload)
    assert result.status_code == 200
    receipt = result.json()
    entry = receipt["entry"]
    assert entry["consumed_at"] == "2026-12-05T23:00:00Z"
    assert entry["servings"] == "1.25"
    assert entry["recipe_id"] == recipe
    assert entry["nutrition"] == _nutrition("103.13", "19.38", "0.00", "2.25")
    assert receipt["item_id"] == plan["items"][0]["id"]
    assert receipt["daily_nutrition"] == _nutrition("448.13", "67.90", "21.15", "7.88")
    actual = await _day(client, owner)
    assert actual["nutrition"] == receipt["daily_nutrition"]
    assert len(actual["entries"]) == 3 and actual["entries"][0] == entry
    assert (await client.post(url, headers=owner, json=payload)).json() == receipt
    assert await get_json(client, detail, owner, include_nutrition=True) == before
    linked = await get_json(client, detail, owner, include_food_log=True)
    assert [row["food_log_entry_id"] for row in linked["items"]] == [entry["id"], None]

    # The second slot uses the same recipe. Replays return current actual totals.
    other, other_payload = _mark(plan["items"][1])
    second = (await client.post(other, headers=owner, json=other_payload)).json()
    assert second["entry"]["id"] != entry["id"]
    assert second["daily_nutrition"]["total_calories"] == "551.25"
    retry = (await client.post(url, headers=owner, json=payload)).json()
    assert retry == {**receipt, "daily_nutrition": second["daily_nutrition"]}
    assert len((await _day(client, owner))["entries"]) == 4


async def test_parallel_devices_and_retries_log_one_whole_recipe(client, monkeypatch):
    _, owner = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, owner, servings=3)
    plan = await _plan(client, owner, recipe, servings=None)
    url, payload = _mark(plan["items"][0])
    # Make all requests reach the transaction on separate sessions before
    # allowing any writer through. Devices do not share a timestamp or key.
    barrier = asyncio.Barrier(6)
    lock = nutrition_transaction.lock_nutrition_writes

    async def synchronized_lock(db):
        await barrier.wait()
        await lock(db)

    with monkeypatch.context() as patch:
        patch.setattr(nutrition_transaction, "lock_nutrition_writes", synchronized_lock)
        responses = await asyncio.wait_for(
            asyncio.gather(
                *(
                    client.post(
                        url,
                        headers=owner,
                        json={**payload, "consumed_at": f"2026-12-06T11:3{i}:00Z"},
                    )
                    for i in range(barrier.parties)
                )
            ),
            timeout=15,
        )
    assert all(r.status_code == 200 for r in responses)
    receipt = responses[0].json()
    assert all(r.json() == receipt for r in responses)
    assert receipt["entry"]["servings"] == "3"
    assert receipt["daily_nutrition"] == _nutrition("165.00", "31.00", "0.00", "3.60")
    assert await _day(client, owner) == {
        "entries": [receipt["entry"]],
        "nutrition": receipt["daily_nutrition"],
    }
    assert (await client.post(url, headers=owner, json=payload)).json() == receipt


@pytest.mark.parametrize("version", [V1, V2])
async def test_manual_edits_cannot_transfer_a_diary_mark(client, version):
    _, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    plan = await _plan(client, owner, await _simple_recipe(client, owner))
    meal = plan["items"][0]
    mark_url, payload = _mark(meal)
    edit_url = f"{version}/{plan['id']}/items/{meal['id']}"
    receipt = (await client.post(mark_url, headers=owner, json=payload)).json()
    replacement = {"recipe_id": await _simple_recipe(client, owner, calories="300")}
    assert (
        await client.patch(edit_url, headers=other, json=replacement)
    ).status_code == 404

    same = {"meal_type": " LUNCH "} if version == V1 else {"planned_servings": 1.25}
    assert (await client.patch(edit_url, headers=owner, json=same)).status_code == 200
    edits = [replacement, {"meal_type": "dinner"}, {"planned_date": "2026-12-07"}]
    if version == V2:
        edits.extend([{"planned_servings": "2"}, {"planned_servings": None}])
    for edit in edits:
        response = await client.patch(edit_url, headers=owner, json=edit)
        assert response.status_code == 409, edit

    detail = await get_json(client, f"{V2}/{plan['id']}", owner, include_food_log=True)
    entry = receipt["entry"]
    assert detail["items"] == [{**meal, "food_log_entry_id": entry["id"]}]
    assert (await client.post(mark_url, headers=owner, json=payload)).json() == receipt
    assert await _day(client, owner) == {
        "entries": [entry],
        "nutrition": receipt["daily_nutrition"],
    }

    assert (
        await client.delete(f"{DIARY}/v2/{entry['id']}", headers=owner)
    ).status_code == 204
    updated = await client.patch(edit_url, headers=owner, json=replacement)
    assert updated.status_code == 200
    assert updated.json()["recipe_id"] == replacement["recipe_id"]
    assert (await client.post(mark_url, headers=owner, json=payload)).status_code == 409
    assert await _day(client, owner) == {"entries": [], "nutrition": ZERO}


async def test_concurrent_manual_edit_and_mark_cannot_both_win(client, monkeypatch):
    _, owner = await create_authenticated_user(client)
    plan = await _plan(client, owner, await _simple_recipe(client, owner))
    meal = plan["items"][0]
    url, payload = _mark(meal)
    edit_url = f"{V2}/{plan['id']}/items/{meal['id']}"
    replacement = await _simple_recipe(client, owner, calories="300")
    barrier = asyncio.Barrier(2)
    lock = MealPlansRepository.get_item_for_update

    async def synchronized_lock(self, **kwargs):
        await barrier.wait()
        return await lock(self, **kwargs)

    with monkeypatch.context() as patch:
        patch.setattr(MealPlansRepository, "get_item_for_update", synchronized_lock)
        marked, edited = await asyncio.wait_for(
            asyncio.gather(
                client.post(url, headers=owner, json=payload),
                client.patch(edit_url, headers=owner, json={"recipe_id": replacement}),
            ),
            timeout=15,
        )
    assert sorted([marked.status_code, edited.status_code]) == [200, 409]
    saved = await get_json(client, f"{V2}/{plan['id']}", owner, include_food_log=True)
    if marked.status_code == 200:
        entry = marked.json()["entry"]
        assert saved["items"] == [{**meal, "food_log_entry_id": entry["id"]}]
        assert await _day(client, owner) == {
            "entries": [entry],
            "nutrition": marked.json()["daily_nutrition"],
        }
    else:
        assert saved["items"] == [
            {**meal, "recipe_id": replacement, "food_log_entry_id": None}
        ]
        assert await _day(client, owner) == {"entries": [], "nutrition": ZERO}


async def test_private_plan_item_stale_card_and_invalid_day_do_not_write(client):
    _, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, owner)
    plan = await _plan(client, owner, recipe)
    another = await _plan(client, owner, recipe)
    url, payload = _mark(plan["items"][0])
    assert (await client.post(url, json=payload)).status_code == 401
    wrong = url.replace(plan["id"], another["id"])
    assert (await client.post(wrong, headers=owner, json=payload)).status_code == 404
    for changes, status in [
        ({"consumed_at": DAY["end"]}, 422),
        ({"day": {**DAY, "start": TIME}}, 422),
        ({"consumed_at": "2026-12-06T11:00:00"}, 422),
        ({"total_calories": 1000}, 422),
        ({"planned_date": "2026-12-08"}, 422),
        ({"recipe_id": str(uuid4())}, 409),
        ({"meal_type": "snack"}, 409),
        ({"planned_servings": None}, 409),
    ]:
        response = await client.post(url, headers=owner, json={**payload, **changes})
        assert response.status_code == status
    assert await _day(client, owner) == {"entries": [], "nutrition": ZERO}
    assert (await client.post(url, headers=owner, json=payload)).status_code == 200
    assert (await client.post(url, headers=other, json=payload)).status_code == 404
    assert (
        await client.get(f"{V2}/{plan['id']}?include_food_log=true", headers=other)
    ).status_code == 404
    assert await _day(client, other) == {"entries": [], "nutrition": ZERO}


async def test_recipe_snapshot_and_diary_edits_survive_retries_and_plan_deletion(
    client,
):
    _, owner = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, owner)
    plan = await _plan(client, owner, recipe)
    url, payload = _mark(plan["items"][0])
    entry = (await client.post(url, headers=owner, json=payload)).json()["entry"]
    diary_url = f"{DIARY}/v2/{entry['id']}"
    assert (
        await client.patch(
            f"{RECIPES_URL}/{recipe}",
            headers=owner,
            json={"title": "Edited", "servings": 4},
        )
    ).status_code == 200
    edited = await client.patch(diary_url, headers=owner, json={"servings": "1"})
    retry = (await client.post(url, headers=owner, json=payload)).json()
    assert retry["entry"] == edited.json()
    assert retry["entry"]["title"] == entry["title"]
    assert retry["daily_nutrition"]["total_calories"] == "82.50"
    assert (await client.delete(diary_url, headers=owner)).status_code == 204
    detail = await get_json(client, f"{V2}/{plan['id']}", owner, include_food_log=True)
    assert detail["items"][0]["food_log_entry_id"] is None
    new = (await client.post(url, headers=owner, json=payload)).json()["entry"]
    assert new["id"] != entry["id"] and new["title"] == "Edited"
    assert (await client.delete(f"{V1}/{plan['id']}", headers=owner)).status_code == 204
    assert (await client.post(url, headers=owner, json=payload)).status_code == 404
    assert (await _day(client, owner))["entries"] == [new]


async def test_incomplete_recipe_and_commit_failure_leave_no_mark(
    client, async_session_maker, monkeypatch
):
    user, owner = await create_authenticated_user(client)
    unknown = await client.post(
        INGREDIENTS_URL, headers=owner, json={"name": "Unknown"}
    )
    incomplete = await _recipe(client, owner, ingredients=[(unknown.json()["id"], 50)])
    plan = await _plan(client, owner, incomplete)
    url, payload = _mark(plan["items"][0])
    response = await client.post(url, headers=owner, json=payload)
    assert response.status_code == 422
    assert response.json()["detail"] == {"code": "incomplete_recipe_nutrition"}

    plan = await _plan(client, owner, await _simple_recipe(client, owner))
    meal = plan["items"][0]
    url, payload = _mark(meal)
    async with async_session_maker() as db:

        async def fail_commit():
            raise RuntimeError("injected commit failure")

        monkeypatch.setattr(db, "commit", fail_commit)
        with pytest.raises(RuntimeError, match="injected commit failure"):
            await FoodLogService(db).mark_eaten(
                user_id=UUID(user["id"]),
                meal_plan_id=UUID(plan["id"]),
                item_id=UUID(meal["id"]),
                data=PlannedMealLogCreate.model_validate(payload),
            )
        assert not db.in_transaction()
    assert await _day(client, owner) == {"entries": [], "nutrition": ZERO}
    assert (await client.post(url, headers=owner, json=payload)).status_code == 200
