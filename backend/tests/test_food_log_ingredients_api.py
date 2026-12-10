import asyncio
from uuid import UUID, uuid4

import pytest

from app.schemas.food_log import FoodLogIngredientCreate
from app.services.food_log import FoodLogService
from tests.test_food_log_api import (
    DAY,
    DIARY,
    INGREDIENTS_URL,
    TIME,
    ZERO,
    _day as _recipe_day,
    _entry,
    _simple_recipe,
    create_authenticated_user,
    create_ingredient,
)

PRODUCTS = f"{DIARY}/ingredients"
MIXED_DIARY = f"{DIARY}/v2"


async def _day(client, headers):
    response = await client.get(MIXED_DIARY, headers=headers, params=DAY)
    assert response.status_code == 200
    return response.json()


def _product(ingredient, **overrides):
    return {
        "request_id": str(uuid4()),
        "ingredient_id": ingredient,
        "consumed_at": TIME,
        "quantity_g": "75",
        **overrides,
    }


def _nutrition(calories, protein, carbs, fat):
    return dict(
        zip(
            ZERO,
            (calories, protein, carbs, fat),
            strict=True,
        )
    )


async def test_product_grams_edit_and_delete_recalculate_mixed_daily_nutrition(client):
    _, headers = await create_authenticated_user(client)
    recipe = await _simple_recipe(client, headers)
    response = await client.post(DIARY, headers=headers, json=_entry(recipe))
    assert response.status_code == 201
    original = await _day(client, headers)
    ingredient = await create_ingredient(
        client,
        headers=headers,
        name="Oat flakes",
        calories="148",
        protein_g="5.2",
        carbs_g="24",
        fat_g="2.8",
        portion_g="40",
    )

    response = await client.post(PRODUCTS, headers=headers, json=_product(ingredient))
    assert response.status_code == 201
    entry = response.json()
    assert entry == {
        "id": entry["id"],
        "source": "ingredient",
        "ingredient_id": ingredient,
        "title": "Oat flakes",
        "consumed_at": "2026-12-06T11:30:00Z",
        "quantity_g": "75",
        "nutrition": _nutrition("277.50", "9.75", "45.00", "5.25"),
    }
    assert (await _day(client, headers))["nutrition"] == _nutrition(
        "360.00", "25.25", "45.00", "7.05"
    )

    assert await _recipe_day(client, headers) == original
    assert (
        await client.patch(
            f"{DIARY}/{entry['id']}", headers=headers, json={"quantity_g": "25"}
        )
    ).status_code == 404
    url = f"{MIXED_DIARY}/{entry['id']}"
    response = await client.patch(url, headers=headers, json={"quantity_g": "25.00"})
    assert response.status_code == 200
    assert response.json()["quantity_g"] == "25"
    assert response.json()["nutrition"] == _nutrition("92.50", "3.25", "15.00", "1.75")
    assert (await _day(client, headers))["nutrition"] == _nutrition(
        "175.00", "18.75", "15.00", "3.55"
    )
    assert (await client.delete(url, headers=headers)).status_code == 204
    assert await _day(client, headers) == original


async def test_catalog_edit_and_delete_preserve_product_snapshot_and_retry(client):
    _, headers = await create_authenticated_user(client)
    ingredient = await create_ingredient(client, headers=headers, portion_g="30")
    payload = _product(ingredient, quantity_g="10")
    response = await client.post(PRODUCTS, headers=headers, json=payload)
    assert response.status_code == 201
    entry = response.json()
    assert entry["nutrition"] == _nutrition("55.00", "10.33", "0.00", "1.20")

    catalog_url = f"{INGREDIENTS_URL}/{ingredient}"
    response = await client.patch(
        catalog_url,
        headers=headers,
        json={
            "name": "Changed product",
            "nutrition_value": {"calories": "1", "protein_g": "0", "portion_g": "100"},
        },
    )
    assert response.status_code == 200
    assert (await _day(client, headers))["entries"] == [entry]
    assert (await client.delete(catalog_url, headers=headers)).status_code == 204
    entry = {**entry, "ingredient_id": None}
    assert (await _day(client, headers))["entries"] == [entry]
    retry = await client.post(PRODUCTS, headers=headers, json=payload)
    assert retry.status_code == 201
    assert retry.json() == entry
    response = await client.patch(
        f"{MIXED_DIARY}/{entry['id']}", headers=headers, json={"quantity_g": "20"}
    )
    assert response.status_code == 200
    assert response.json()["title"] == entry["title"]
    assert response.json()["nutrition"] == _nutrition("110.00", "20.67", "0.00", "2.40")


async def test_product_diary_access_and_request_keys_are_scoped_to_owner(client):
    _, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    ingredient = await create_ingredient(client, headers=other)
    payload = _product(ingredient)
    response = await client.post(PRODUCTS, headers=owner, json=payload)
    assert response.status_code == 201  # The catalog itself is shared.
    entry = response.json()
    url = f"{MIXED_DIARY}/{entry['id']}"
    assert (await client.get(MIXED_DIARY, params=DAY)).status_code == 401
    assert (await client.post(PRODUCTS, json=payload)).status_code == 401
    assert (await client.patch(url, json={"quantity_g": "12"})).status_code == 401
    assert (await client.delete(url)).status_code == 401
    assert await _day(client, other) == {"entries": [], "nutrition": ZERO}
    for changes in [{"quantity_g": "12"}, {"servings": "1"}, {"consumed_at": TIME}]:
        assert (await client.patch(url, headers=other, json=changes)).status_code == 404
    assert (await client.delete(url, headers=other)).status_code == 404
    assert (await _day(client, owner))["entries"] == [entry]
    other_response = await client.post(PRODUCTS, headers=other, json=payload)
    assert other_response.status_code == 201
    assert other_response.json()["id"] != entry["id"]
    assert (await _day(client, other))["entries"] == [other_response.json()]


async def test_product_retries_are_idempotent_and_source_changes_conflict(client):
    _, headers = await create_authenticated_user(client)
    ingredient = await create_ingredient(client, headers=headers)
    payload = _product(ingredient)
    responses = await asyncio.wait_for(
        asyncio.gather(
            client.post(PRODUCTS, headers=headers, json=payload),
            client.post(
                PRODUCTS,
                headers=headers,
                json={
                    **payload,
                    "quantity_g": "75.00",
                    "consumed_at": "2026-12-06T11:30:00Z",
                },
            ),
        ),
        timeout=15,
    )
    assert [r.status_code for r in responses] == [201, 201]
    assert responses[0].json() == responses[1].json()
    recipe = await _simple_recipe(client, headers)
    assert (
        await client.post(
            DIARY,
            headers=headers,
            json=_entry(recipe, request_id=payload["request_id"]),
        )
    ).status_code == 409
    for changes in [{"quantity_g": "50"}, {"ingredient_id": str(uuid4())}]:
        assert (
            await client.post(PRODUCTS, headers=headers, json={**payload, **changes})
        ).status_code == 409
    assert (await _day(client, headers))["entries"] == [responses[0].json()]


async def test_missing_product_nutrition_is_rejected_but_exact_zero_is_valid(client):
    _, headers = await create_authenticated_user(client)
    response = await client.post(
        INGREDIENTS_URL, headers=headers, json={"name": "Unknown nutrition"}
    )
    assert response.status_code == 201
    missing = response.json()["id"]
    response = await client.post(PRODUCTS, headers=headers, json=_product(missing))
    assert response.status_code == 422
    assert response.json()["detail"] == {"code": "incomplete_ingredient_nutrition"}
    assert (
        await client.post(PRODUCTS, headers=headers, json=_product(str(uuid4())))
    ).status_code == 404
    assert await _day(client, headers) == {"entries": [], "nutrition": ZERO}
    zero = await create_ingredient(
        client, headers=headers, calories="0", protein_g="0", carbs_g="0", fat_g="0"
    )
    response = await client.post(PRODUCTS, headers=headers, json=_product(zero))
    assert response.status_code == 201
    assert response.json()["nutrition"] == ZERO


async def test_product_precision_and_source_fields_cannot_change_snapshot(client):
    _, headers = await create_authenticated_user(client)
    ingredient = await create_ingredient(client, headers=headers)
    for changes in [
        {"quantity_g": "0"},
        {"quantity_g": "0.001"},
        {"quantity_g": "100000000"},
        {"quantity_g": "NaN"},
        {"quantity_g": "Infinity"},
        {"quantity_g": True},
        {"quantity_g": None},
        {"servings": "1"},
        {"total_calories": "0"},
        {"portion_g": "1"},
        {"user_id": str(uuid4())},
        {"consumed_at": "2026-12-06T12:30:00"},
    ]:
        assert (
            await client.post(
                PRODUCTS, headers=headers, json=_product(ingredient, **changes)
            )
        ).status_code == 422
    assert await _day(client, headers) == {"entries": [], "nutrition": ZERO}
    response = await client.post(PRODUCTS, headers=headers, json=_product(ingredient))
    assert response.status_code == 201
    entry = response.json()
    url = f"{MIXED_DIARY}/{entry['id']}"
    for changes in [
        {},
        {"quantity_g": None},
        {"quantity_g": "0.001"},
        {"servings": "1"},
        {"quantity_g": "1", "servings": "1"},
        {"source": "recipe"},
        {"ingredient_id": str(uuid4())},
        {"title": "Forged"},
        {"total_calories": "0"},
    ]:
        assert (
            await client.patch(url, headers=headers, json=changes)
        ).status_code == 422
    assert (await _day(client, headers))["entries"] == [entry]
    recipe = await _simple_recipe(client, headers)
    response = await client.post(DIARY, headers=headers, json=_entry(recipe))
    assert response.status_code == 201
    assert (
        await client.patch(
            f"{MIXED_DIARY}/{response.json()['id']}",
            headers=headers,
            json={"quantity_g": "100"},
        )
    ).status_code == 422


async def test_product_day_uses_exact_basis_rounds_once_and_time_can_move_day(client):
    _, headers = await create_authenticated_user(client)
    ingredient = await create_ingredient(
        client,
        headers=headers,
        calories="1",
        protein_g="1",
        carbs_g="1",
        fat_g="1",
        portion_g="3",
    )
    for _ in range(3):
        response = await client.post(
            PRODUCTS, headers=headers, json=_product(ingredient, quantity_g="1")
        )
        assert response.status_code == 201
        assert response.json()["nutrition"] == dict.fromkeys(ZERO, "0.33")
    assert (await _day(client, headers))["nutrition"] == dict.fromkeys(ZERO, "1.00")
    response = await client.patch(
        f"{MIXED_DIARY}/{response.json()['id']}",
        headers=headers,
        json={"consumed_at": DAY["end"]},
    )
    assert response.status_code == 200
    assert (await _day(client, headers))["nutrition"] == dict.fromkeys(ZERO, "0.67")


async def test_failed_product_commit_rolls_back_entry_and_request_key(
    client, async_session_maker, monkeypatch
):
    user, headers = await create_authenticated_user(client)
    ingredient = await create_ingredient(client, headers=headers)
    payload = _product(ingredient)
    async with async_session_maker() as db:

        async def fail_commit():
            raise RuntimeError("injected product diary commit failure")

        monkeypatch.setattr(db, "commit", fail_commit)
        with pytest.raises(RuntimeError, match="injected product diary commit failure"):
            await FoodLogService(db).add_ingredient(
                UUID(user["id"]), FoodLogIngredientCreate.model_validate(payload)
            )
        assert not db.in_transaction()
    assert await _day(client, headers) == {"entries": [], "nutrition": ZERO}
    assert (
        await client.post(PRODUCTS, headers=headers, json=payload)
    ).status_code == 201
