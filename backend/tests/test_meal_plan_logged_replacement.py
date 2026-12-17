"""Cross-check W16 replacement against the W22 diary near local midnight."""

import asyncio
from datetime import date

import pytest

from app.services import nutrition_transaction
from tests.test_food_log_api import DAY, DIARY, ZERO
from tests.test_meal_plan_eaten_api import _mark
from tests.test_meal_plan_portions_api import get_json, ingredient
from tests.test_meal_plan_replacement_preview_api import (
    V2,
    confirmation_url,
    plan,
    preview_url,
    recipe,
)
from tests.test_meal_plans_api import create_authenticated_user

LOCAL_MIDNIGHT = "2026-12-06T00:15:00+01:00"


@pytest.fixture
async def local_midnight(client, monkeypatch):
    # Prague, Dec 6 at 00:15. The server still sees Dec 5 in UTC.
    monkeypatch.setattr(
        "app.services.meal_plan_replacement.utc_today", lambda: date(2026, 12, 5)
    )
    _, owner = await create_authenticated_user(client)
    item = await ingredient(
        client, owner, calories="120", protein="10", carbs="6", fat="1"
    )
    first = await recipe(client, owner, item["id"], title="Original")
    second = await recipe(
        client, owner, item["id"], title="Alternative", quantity="200"
    )
    saved = await plan(client, owner, [("2026-12-06", "lunch", first, "1")])
    slot = saved["items"][0]
    ids = saved["id"], slot["id"]
    preview = await get_json(client, preview_url(*ids), owner)
    assert preview["recipe_id"] == second
    return owner, slot, ids, preview["preview_id"]


async def mark(client, owner, slot):
    url, data = _mark(slot)
    data["consumed_at"] = LOCAL_MIDNIGHT
    result = await client.post(url, headers=owner, json=data)
    assert result.status_code == 200
    return result.json()["entry"]


async def test_logged_slot_rejects_older_preview_and_preserves_both_views(
    client, local_midnight
):
    owner, slot, ids, key = local_midnight
    entry = await mark(client, owner, slot)
    result = await client.post(
        confirmation_url(*ids), headers=owner, json={"preview_id": key}
    )
    saved = await get_json(
        client,
        f"{V2}/{ids[0]}",
        owner,
        include_food_log="true",
        include_nutrition="true",
    )
    linked = saved["items"][0]
    diary = await get_json(client, f"{DIARY}/v3", owner, **DAY)
    assert diary == {"entries": [entry], "nutrition": entry["nutrition"]}
    assert entry["recipe_id"] == slot["recipe_id"]
    assert linked["food_log_entry_id"] == entry["id"]
    assert result.status_code == 409
    assert linked["recipe_id"] == slot["recipe_id"]
    assert linked["planned_servings"] == slot["planned_servings"]


async def test_logged_slot_rejects_fresh_preview(client, local_midnight):
    owner, slot, ids, _ = local_midnight
    await mark(client, owner, slot)
    result = await client.get(preview_url(*ids), headers=owner)
    assert result.status_code == 409


async def test_unmarked_slot_and_replay_of_already_applied_swap(client, local_midnight):
    owner, slot, ids, key = local_midnight
    url = confirmation_url(*ids)
    payload = {"preview_id": key}
    swapped = await client.post(url, headers=owner, json=payload)
    assert swapped.status_code == 200
    assert swapped.json()["recipe_id"] != slot["recipe_id"]
    updated = {field: swapped.json()[field] for field in slot}
    await mark(client, owner, updated)
    replay = await client.post(url, headers=owner, json=payload)
    assert replay.status_code == 200
    assert replay.json() == swapped.json()


async def test_deleted_entry_releases_slot_when_still_eligible(client, local_midnight):
    owner, slot, ids, _ = local_midnight
    entry = await mark(client, owner, slot)
    undo = await client.delete(f"{DIARY}/v2/{entry['id']}", headers=owner)
    assert undo.status_code == 204
    preview = await get_json(client, preview_url(*ids), owner)
    result = await client.post(
        confirmation_url(*ids),
        headers=owner,
        json={"preview_id": preview["preview_id"]},
    )
    assert result.status_code == 200
    assert result.json()["recipe_id"] != slot["recipe_id"]


async def test_simultaneous_mark_and_swap_cannot_persist_both_recipes(
    client, local_midnight, monkeypatch
):
    owner, slot, ids, key = local_midnight
    url, data = _mark(slot)
    data["consumed_at"] = LOCAL_MIDNIGHT
    # Both HTTP requests must reach the writer lock on separate sessions.
    barrier = asyncio.Barrier(2)
    lock = nutrition_transaction.lock_nutrition_writes

    async def synchronized_lock(db):
        await barrier.wait()
        await lock(db)

    with monkeypatch.context() as patch:
        patch.setattr(nutrition_transaction, "lock_nutrition_writes", synchronized_lock)
        logged, swapped = await asyncio.wait_for(
            asyncio.gather(
                client.post(url, headers=owner, json=data),
                client.post(
                    confirmation_url(*ids), headers=owner, json={"preview_id": key}
                ),
            ),
            timeout=15,
        )
    assert sorted([logged.status_code, swapped.status_code]) == [200, 409]
    saved = await get_json(client, f"{V2}/{ids[0]}", owner, include_food_log="true")
    diary = await get_json(client, f"{DIARY}/v3", owner, **DAY)
    item = saved["items"][0]
    if logged.status_code == 200:
        assert diary["entries"] == [logged.json()["entry"]]
        assert diary["nutrition"] == logged.json()["daily_nutrition"]
        assert (
            item["recipe_id"] == slot["recipe_id"] == diary["entries"][0]["recipe_id"]
        )
        assert item["food_log_entry_id"] == diary["entries"][0]["id"]
    else:
        assert item["recipe_id"] == swapped.json()["recipe_id"] != slot["recipe_id"]
        assert item["food_log_entry_id"] is None
        assert diary == {"entries": [], "nutrition": ZERO}


async def test_log_does_not_freeze_other_meals_in_the_plan(client, local_midnight):
    owner, slot, _, _ = local_midnight
    saved = await plan(
        client,
        owner,
        [
            (day, "lunch", slot["recipe_id"], "1")
            for day in ("2026-12-06", "2026-12-07")
        ],
    )
    first, second = sorted(saved["items"], key=lambda item: item["planned_date"])
    await mark(client, owner, first)
    ids = saved["id"], second["id"]
    preview = await get_json(client, preview_url(*ids), owner)
    response = await client.post(
        confirmation_url(*ids),
        headers=owner,
        json={"preview_id": preview["preview_id"]},
    )
    assert response.status_code == 200
    assert response.json()["recipe_id"] == preview["recipe_id"]
    diary = await get_json(client, f"{DIARY}/v3", owner, **DAY)
    assert len(diary["entries"]) == 1
    assert diary["entries"][0]["recipe_id"] == first["recipe_id"]
