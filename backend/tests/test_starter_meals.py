"""First day, from an empty library through a separately confirmed plan."""

import asyncio
import json
from decimal import Decimal, localcontext
from types import SimpleNamespace
from unittest.mock import AsyncMock
from uuid import uuid4

import pytest
from pydantic import ValidationError

from app.api.deps import get_meal_plan_generation_provider
from app.db.ddl import starter_catalog_v1 as catalog
from app.integrations.meal_plan_generation import MealPlanProviderResult
from app.main import app
from app.repositories.recipes import RecipesRepository
from app.schemas.starter_meals import (
    GreensPortions,
    GreensSave,
    SalmonBowlPortions,
    SalmonBowlSave,
)
from app.services.starter_recipes import StarterRecipeService, _batch
from tests import test_starter_catalog as data
from tests.test_ai_recipe_save_api import RECIPES_URL, create_authenticated_user

# Exercise real migrated catalogue rows, with the same fresh DB as the catalogue tests.
migration_db = data.migration_db
migrated_engine = data.migrated_engine

START = "/api/v2/recipes/starter"
PLANS = "/api/v2/meal-plans"
DAY = "2027-01-03"
TOAST = dict(servings=1, slice_g=32, avocado_g=80, eggs_per_serving=2, egg_g=50)
GREENS = dict(
    servings=1, buckwheat_g=60, chicken_g=130, broccoli_g=150, oil_ml=5, water_ml=150
)
SALMON = dict(
    servings=1,
    salmon_g=130,
    rice_g=60,
    edamame_g=60,
    carrot_g=60,
    cucumber_g=60,
    oil_ml=5,
    water_ml=140,
)
TEXT = {"title": "Обед", "steps": ["Подготовьте.", "Приготовьте.", "Подайте."]}
VARIANTS = [
    ("greens", GreensPortions, GreensSave, GREENS, "lunch", 25, data.LUNCH),
    (
        "salmon-bowl",
        SalmonBowlPortions,
        SalmonBowlSave,
        SALMON,
        "dinner",
        30,
        data.DINNER,
    ),
]


def totals(kcal, protein, fat, carbs):
    return dict(
        total_calories=kcal,
        total_protein_g=protein,
        total_fat_g=fat,
        total_carbs_g=carbs,
    )


@pytest.mark.parametrize("_,model,save,params,slot,minutes,rows", VARIANTS)
def test_strict_input_and_stable_bounded_key(
    _, model, save, params, slot, minutes, rows
):
    base = _batch(model(**params))
    assert base.slot == slot and base.minutes == minutes
    assert _batch(save(**dict(reversed(params.items())), **TEXT)) == base
    assert _batch(save(**params, title="Another locale", steps=["a", "b", "c"])) == base
    assert [(i.ingredient_id, i.quantity_g) for i in base.amounts(2)] == [
        (f.id, Decimal(g)) for f, g in rows
    ]
    limits = {"servings": 6, "water_ml": 2000, "oil_ml": 100}
    maximum = {k: limits.get(k, 1000) for k in params}
    assert len(_batch(model(**maximum)).key) <= 64
    for key in params:
        changed = dict(params)
        changed[key] += 1
        assert _batch(model(**changed)).key != base.key
        for bad in (0, -1, None, False, True, "2", 2.5, maximum[key] + 1):
            with pytest.raises(ValidationError):
                model(**(params | {key: bad}))
        with pytest.raises(ValidationError):
            save(**{k: v for k, v in params.items() if k != key}, **TEXT)
    for name in (
        "id",
        "ingredient_id",
        "owner",
        "created_by_user_id",
        "diet_type",
        "starter_key",
        "ingredients",
        "total_calories",
        "meal_type",
        "prep_time_minutes",
        "oil_g",
    ):
        with pytest.raises(ValidationError):
            save(**params, **TEXT, **{name: "forged"})
    for bad_text in (
        {"title": " "},
        {"title": "a" * 256},
        {"steps": ["1", "2"]},
        {"steps": ["1", "2", "3", "4"]},
        {"steps": ["1", "2", "  "]},
        {"steps": ["1", "2", "3\x00"]},
        {"steps": ["1", "2", "3" * 501]},
    ):
        with pytest.raises(ValidationError):
            save(**params, **(TEXT | bad_text))


@pytest.mark.parametrize(
    "model,params,whole,half,saved_half",
    [
        (
            GreensPortions,
            GREENS,
            totals("454.38", "40.52", "10.09", "54.93"),
            totals("227.19", "20.26", "5.04", "27.47"),
            totals("227.19", "20.26", "5.05", "27.47"),
        ),
        (
            SalmonBowlPortions,
            SALMON,
            totals("628.18", "38.50", "25.39", "60.46"),
            totals("314.09", "19.25", "12.70", "30.23"),
            totals("314.09", "19.25", "12.70", "30.23"),
        ),
        (
            GreensPortions,
            dict(GREENS, servings=2, oil_ml=7, water_ml=151, chicken_g=131),
            totals("942.98", "81.49", "23.83", "109.86"),
            totals("235.75", "20.37", "5.96", "27.47"),
            totals("235.75", "20.37", "5.96", "27.47"),
        ),
        (
            SalmonBowlPortions,
            dict(SALMON, servings=2, oil_ml=7, water_ml=151, salmon_g=131),
            totals("1292.34", "77.42", "54.65", "120.92"),
            totals("323.09", "19.35", "13.66", "30.23"),
            totals("323.09", "19.36", "13.66", "30.23"),
        ),
    ],
)
async def test_exact_half_and_batch_independent_of_context(
    model, params, whole, half, saved_half
):
    service = StarterRecipeService(AsyncMock())
    ingredients = {
        f.id: SimpleNamespace(
            id=f.id,
            name=f.name,
            category=f.category,
            nutrition_value=SimpleNamespace(
                id=f.nutrition_id,
                portion_g=Decimal(100),
                calories=f.calories,
                protein_g=f.protein_g,
                carbs_g=f.carbs_g,
                fat_g=f.fat_g,
                source_name=catalog.SOURCE,
                source_reference=f.reference,
            ),
        )
        for f in catalog.FOODS
    }
    service.repository = AsyncMock()
    service.repository.get_ingredients_by_ids.side_effect = lambda ids: [
        ingredients[i] for i in reversed(ids)
    ]
    service.repository.find_starter.return_value = None
    with localcontext() as ctx:
        ctx.prec = 2
        response = await service.preview(uuid4(), model(**params))
    result = response.model_dump(mode="json")
    direct = result["nutrition_by_half_serving"]
    saved = result["recipe_nutrition_by_half_serving"]
    assert len(direct) == len(saved) == 2 * params["servings"]
    assert direct[0] == half and saved[0] == saved_half
    assert direct[-1] == saved[-1] == whole
    assert result["ingredients"][-2]["grams_per_serving"] == (
        "4.50" if params["oil_ml"] == 5 else "6.30"
    )
    assert result["saved_recipe_id"] is None
    service.repository.create.assert_not_awaited()


async def _call(client, owner, slug, body, *, save=False, status=200):
    path = f"{START}/{slug}/{'save' if save else 'preview'}"
    response = await client.post(path, headers=owner, json=body)
    assert response.status_code == status
    return response.json()


@pytest.mark.parametrize("slug,model,save,params,slot,minutes,rows", VARIANTS)
async def test_personal_variants_and_replay(
    client, migration_db, slug, model, save, params, slot, minutes, rows
):
    account, owner = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    await _call(client, {}, slug, params, status=401)
    await _call(client, {}, slug, params | TEXT, save=True, status=401)
    await _call(client, owner, slug, params | {"water_ml": False}, status=422)
    await _call(
        client,
        owner,
        slug,
        params | TEXT | {"meal_type": "snack"},
        save=True,
        status=422,
    )
    preview = await _call(client, owner, slug, params)
    assert preview["meal_type"] == slot and preview["servings"] == 1
    assert (await client.get(RECIPES_URL, headers=owner)).json() == []
    first, retry = await asyncio.gather(
        *[_call(client, owner, slug, params | TEXT, save=True) for _ in range(2)]
    )
    assert first == retry
    assert [i["ingredient_id"] for i in first["recipe_ingredients"]] == [
        str(food.id) for food, _ in rows
    ]
    assert first["created_by_user_id"] == account["id"]
    assert first["meal_type"] == slot and first["prep_time_minutes"] == minutes
    assert first["diet_type"] is None and "starter_key" not in first
    assert first["instructions"] == "1. Подготовьте.\n2. Приготовьте.\n3. Подайте."
    assert all(
        first[k] == v for k, v in preview["nutrition_by_half_serving"][-1].items()
    )
    assert {
        i["ingredient_id"]: Decimal(i["quantity_g"])
        for i in first["recipe_ingredients"]
    } == {str(food.id): Decimal(g) for food, g in rows}
    translated = dict(
        params, title="Dinner", steps=["Step one", "Step two", "Step three"]
    )
    assert await _call(client, owner, slug, translated, save=True) == first
    refreshed = await _call(client, owner, slug, params)
    assert refreshed["saved_recipe_id"] == first["id"]
    assert refreshed["saved_recipe_updated_at"] == first["updated_at"]
    assert (await _call(client, other, slug, params))["saved_recipe_id"] is None
    assert (
        await client.get(f"{RECIPES_URL}/{first['id']}", headers=other)
    ).status_code == 404
    assert (await _call(client, other, slug, translated, save=True))["id"] != first[
        "id"
    ]
    changed = dict(params, servings=2, oil_ml=7)
    second = await _call(client, owner, slug, changed | TEXT, save=True)
    assert second["id"] != first["id"] and second["servings"] == 2
    assert next(
        Decimal(i["quantity_g"])
        for i in second["recipe_ingredients"]
        if i["ingredient_id"] == str(catalog.OIL.id)
    ) == Decimal("12.6")
    assert len((await client.get(RECIPES_URL, headers=owner)).json()) == 2
    edited = await client.patch(
        f"{RECIPES_URL}/{first['id']}", headers=owner, json={"title": "Personal"}
    )
    assert edited.status_code == 200
    assert await _call(client, owner, slug, params) == preview
    new = await _call(client, owner, slug, translated, save=True)
    assert new["id"] != first["id"] and new["title"] == "Dinner"
    assert (await client.get(f"{RECIPES_URL}/{first['id']}", headers=owner)).json()[
        "title"
    ] == "Personal"
    await migration_db.execute(
        "UPDATE recipes SET meal_type='snack' WHERE id=:id", {"id": new["id"]}
    )
    for write in (False, True):
        await _call(
            client,
            owner,
            slug,
            params | (TEXT if write else {}),
            save=write,
            status=409,
        )


async def test_starter_order_survives_unordered_reads_and_stops_after_edit(
    client, migration_db, monkeypatch
):
    """The same recipe may come back in heap or index order across requests."""
    _, owner = await create_authenticated_user(client)
    positions = {food.id: i for i, (food, _) in enumerate(data.DINNER)}

    def reverse_order(method):
        async def reordered(*args, **kwargs):
            result = await method(*args, **kwargs)
            for row in result if isinstance(result, list) else [result]:
                if row is not None:
                    row.recipe_ingredients.sort(
                        key=lambda item: positions[item.ingredient_id], reverse=True
                    )
            return result

        return reordered

    for name in ("get_by_id", "find_starter", "list"):
        method = getattr(RecipesRepository, name)
        monkeypatch.setattr(RecipesRepository, name, reverse_order(method))

    def ingredient_ids(recipe):
        return [r["ingredient_id"] for r in recipe["recipe_ingredients"]]

    body = SALMON | TEXT
    first = await _call(client, owner, "salmon-bowl", body, save=True)
    expected = [str(ingredient_id) for ingredient_id in positions]
    assert ingredient_ids(first) == expected
    assert await _call(client, owner, "salmon-bowl", body, save=True) == first
    detail = f"{RECIPES_URL}/{first['id']}"
    assert (await client.get(detail, headers=owner)).json() == first
    assert (await client.get(RECIPES_URL, headers=owner)).json() == [first]

    # The same set of ingredients does not make an edited recipe a template.
    response = await client.patch(detail, headers=owner, json={"title": "My dinner"})
    assert response.status_code == 200
    edited = (await client.get(detail, headers=owner)).json()
    assert ingredient_ids(edited) == expected[::-1]


async def test_no_partial_recipe_when_catalog_is_incomplete(client, migration_db):
    _, owner = await create_authenticated_user(client)
    await migration_db.execute(
        "DELETE FROM nutrition_values WHERE ingredient_id=:id",
        {"id": catalog.CHICKEN.id},
    )
    await _call(client, owner, "greens", GREENS, status=409)
    await _call(client, owner, "salmon-bowl", SALMON)
    await migration_db.execute(
        "DELETE FROM nutrition_values WHERE ingredient_id=:id", {"id": catalog.WATER.id}
    )
    for slug, params in [("greens", GREENS), ("salmon-bowl", SALMON)]:
        for write in (False, True):
            result = await _call(
                client,
                owner,
                slug,
                params | (TEXT if write else {}),
                save=write,
                status=409,
            )
            assert result["detail"] == {"code": "starter_catalog_unavailable"}
    assert (await client.get(RECIPES_URL, headers=owner)).json() == []
    await _call(client, owner, "toast", TOAST)


class _OneServing:
    model = "test-only-local"
    calls = 0

    async def select_meals(self, *, context_json):
        self.calls += 1
        candidates = json.loads(context_json)["candidates"]
        assert len(candidates) == 3 and all(
            len(c["allowed_slots"]) == 1 for c in candidates
        )
        return MealPlanProviderResult(
            {
                "items": [
                    dict(
                        meal_type=c["allowed_slots"][0],
                        candidate_number=c["candidate_number"],
                        serving_hundredths=100,
                    )
                    for c in candidates
                ]
            }
        )


async def test_empty_library_to_explicit_saved_day(client, migration_db):
    owner, auth = await create_authenticated_user(client)
    _, other = await create_authenticated_user(client)
    chooser = _OneServing()
    app.dependency_overrides[get_meal_plan_generation_provider] = lambda: chooser
    preview = PLANS + "/ai/generate-preview"
    slots = ["breakfast", "lunch", "dinner"]
    request = dict(planned_date=DAY, locale="uk", meal_types=slots)
    headers = auth | {"Idempotency-Key": "first-preview"}
    ids = []
    for n, (slug, params) in enumerate(
        [("toast", TOAST), ("greens", GREENS), ("salmon-bowl", SALMON)]
    ):
        failed = await client.post(preview, headers=headers, json=request)
        assert failed.status_code == 422 and failed.headers[
            "x-mealio-missing-slots"
        ] == ",".join(slots[n:])
        assert chooser.calls == 0
        body = dict(params, title=slug, steps=TEXT["steps"])
        saved = await _call(client, auth, slug, body, save=True)
        assert saved["id"] == (await _call(client, auth, slug, body, save=True))["id"]
        assert [i["ingredient_id"] for i in saved["recipe_ingredients"]] == [
            i["ingredient_id"]
            for i in (await _call(client, auth, slug, params))["ingredients"]
        ]
        ids.append(saved["id"])

    result = await client.post(preview, headers=headers, json=request)
    assert result.status_code == 200 and chooser.calls == 1
    assert result.json()["nutrition"] == totals("1514.84", "101.15", "58.96", "150.27")
    assert (await client.get(PLANS, headers=auth)).json() == []
    items = [
        {
            k: i[k]
            for k in ("planned_date", "recipe_id", "meal_type", "planned_servings")
        }
        for i in result.json()["items"]
    ]
    assert [i["recipe_id"] for i in items] == ids
    plan = dict(title="First day", start_date=DAY, end_date=DAY, items=items)
    save_headers = auth | {"Idempotency-Key": "first-day-plan"}
    created = await client.post(PLANS, headers=save_headers, json=plan)
    assert created.status_code == 201
    saved_id = created.json()["id"]
    assert (await client.post(PLANS, headers=save_headers, json=plan)).json()[
        "id"
    ] == saved_id
    # Fresh login, with no draft, client cache or first session involved.
    login = await client.post(
        "/api/v1/auth/login",
        json=dict(email=owner["email"], password="Mealio-password-123"),
    )
    fresh = {"Authorization": "Bearer " + login.json()["access_token"]}
    rows = (await client.get(RECIPES_URL, headers=fresh)).json()
    assert len(rows) == 3 and {item["id"] for item in rows} == set(ids)
    assert (await client.get(RECIPES_URL, headers=other)).json() == []
    detail = f"{PLANS}/{saved_id}"
    assert (await client.get(detail, headers=other)).status_code == 404
    reopened = (
        await client.get(detail, headers=fresh, params={"include_food_log": True})
    ).json()
    assert reopened["start_date"] == DAY and len(reopened["items"]) == 3
    assert {item["recipe_id"] for item in reopened["items"]} == set(ids)
    assert all(item["food_log_entry_id"] is None for item in reopened["items"])
    for table in ("food_log_entries", "user_ingredients"):
        assert (
            await migration_db.execute(f"SELECT count(*) FROM {table}")
        ).scalar_one() == 0
