"""Restrictions are applied to full ingredient lists, before reserving an AI call."""

from types import SimpleNamespace
from uuid import uuid4

import pytest

from app.db.ddl import starter_catalog_v1 as catalog
from app.db.ddl.starter_toast_v1 import EGG
from app.repositories.recipes import RecipesRepository
from app.services.meal_plan_candidates import assess_meal_plan_candidates
from app.services.starter_preferences import excluded_starter_ids
from tests import test_ai_meal_plan_preview as api

preview = api.preview


def test_suggestion_codes_documented_without_changing_pantry_list():
    paths = api.app.openapi()["paths"]
    pantry = paths["/api/v2/recipes/suggestions/from-pantry"]["get"]["responses"]["200"]
    rejection = paths[api.URL]["post"]["responses"]["422"]
    assert pantry["content"]["application/json"]["schema"]["type"] == "array"
    reasons = {
        "insufficient_allergen_coverage",
        "no_eligible_recipes",
        "diet_mismatch",
        "excluded_ingredients",
    }
    assert set(pantry["headers"]["X-Mealio-Reason"]["schema"]["enum"]) == reasons
    assert set(rejection["headers"]["X-Mealio-Reason"]["schema"]["enum"]) == reasons | {
        "invalid_parameters"
    }
    assert "X-Mealio-Missing-Slots" in rejection["headers"]


def managed(food, slot="lunch", *, evidence=()):
    recipe = api.recipe(meal_type=slot, name=food.name)
    recipe.recipe_ingredients[0].ingredient_id = food.id
    ingredient = recipe.recipe_ingredients[0].ingredient
    ingredient.id = food.id
    ingredient.allergen_verifications = [
        SimpleNamespace(allergen_key=key, status=status) for key, status in evidence
    ]
    return recipe


@pytest.mark.parametrize(
    "case,reason",
    [
        ("default", None),
        ("empty", "no_eligible_recipes"),
        ("missing_ingredient", "no_eligible_recipes"),
        ("missing_nutrition", "no_eligible_recipes"),
        ("egg", "insufficient_allergen_coverage"),
        ("яйцо", "insufficient_allergen_coverage"),
        ("dislikes", "excluded_ingredients"),
        ("vegan", "diet_mismatch"),
        ("mixed", None),
    ],
)
async def test_pantry_restrictions_preserve_list_shape(
    preview, monkeypatch, case, reason
):
    client, db, provider = preview
    toast = managed(EGG, "breakfast")
    db.recipes = [toast]
    if case == "empty":
        db.profile.allergies = ["egg"]
        db.recipes = []
    elif case == "missing_ingredient":
        toast.recipe_ingredients[0].ingredient = None
    elif case == "missing_nutrition":
        toast.recipe_ingredients[0].ingredient.nutrition_value = None
    elif case in ("egg", "яйцо"):
        db.profile.allergies = [case]
    elif case == "vegan":
        toast.diet_type = None
        db.profile.diet_type = "vegan"
    elif case in ("dislikes", "mixed"):
        db.profile.disliked_ingredients = ["Vajcia"]
        if case == "mixed":
            db.recipes.append(managed(catalog.CHICKEN))

    async def recipes(self, **filters):
        assert filters["created_by_user_id"] == db.user_id
        assert filters["include_nutrition"]
        assert filters["include_allergen_verifications"] == bool(db.profile.allergies)
        return db.recipes

    async def pantry(self, *, user_id):
        assert user_id == db.user_id
        return {}

    monkeypatch.setattr(RecipesRepository, "list_for_pantry_suggestions", recipes)
    monkeypatch.setattr(RecipesRepository, "list_user_pantry_by_ingredient_id", pantry)
    response = await client.get("/api/v2/recipes/suggestions/from-pantry")
    assert response.status_code == 200
    assert response.headers.get("X-Mealio-Reason") == reason
    assert "X-Mealio-Missing-Slots" not in response.headers
    if reason:
        assert response.json() == []
    else:
        assert [row["recipe_id"] for row in response.json()] == [str(db.recipes[-1].id)]
    assert not db.reservations and not provider.calls


def test_catalog_names_are_unique_exclusions_not_searches():
    for food in catalog.FOODS:
        assert excluded_starter_ids({food.name.upper()}) == {food.id}
    assert (
        excluded_starter_ids({"Egg powder", "греч", "eggplant", "rye bread", "масло"})
        == set()
    )
    assert excluded_starter_ids({"Вода", "Olivový olej"}) == {
        catalog.WATER.id,
        catalog.OIL.id,
    }


@pytest.mark.parametrize(
    "label",
    [
        "Яйца",
        " ЯЙЦЯ ",
        "Eggs",
        "Vajcia",
        "Egg",
        "Яйцо",
        "Яйце",
        "Vajce",
        "Яйца без скорлупы",
        "Яйця без шкаралупи",
        "Eggs without shells",
        "Vajcia bez škrupiny",
        EGG.name,
    ],
)
async def test_exact_dislikes_veto_managed_food_across_locales(preview, label):
    client, db, provider = preview
    db.profile.disliked_ingredients = [label]
    db.recipes = [managed(catalog.RICE), managed(EGG, "dinner")]
    response = await client.post(
        api.URL, json=api.REQUEST, headers={"Idempotency-Key": "meal-1"}
    )
    assert response.status_code == 422
    assert response.headers["X-Mealio-Reason"] == "excluded_ingredients"
    assert response.headers["X-Mealio-Missing-Slots"] == "dinner"
    assert len(db.reads) == 2 and not db.reservations and not provider.calls


async def test_dislikes_do_not_resolve_public_products_by_similar_label(preview):
    _, db, _ = preview
    public = managed(EGG)
    public.recipe_ingredients[0].ingredient.id = uuid4()
    db.profile.disliked_ingredients = ["Яйца"]
    result = assess_meal_plan_candidates(
        [public, managed(EGG)], db.profile, ["lunch"], set()
    )
    assert result.reason is None
    assert [c.recipe_id for c in result.candidates.values()] == [public.id]
    db.profile.disliked_ingredients = [EGG.name]
    assert not assess_meal_plan_candidates(
        [public], db.profile, ["lunch"], set()
    ).candidates


@pytest.mark.parametrize(
    "status, reason",
    [
        (None, "insufficient_allergen_coverage"),
        ("present", "excluded_ingredients"),
        ("possible", "excluded_ingredients"),
        ("absent", None),
    ],
)
async def test_allergen_evidence_required_even_on_water(preview, status, reason):
    _, db, _ = preview
    db.profile.allergies = [" SOY ", "Яйцо"]
    recipe = managed(catalog.RICE, evidence=[("soy", "absent"), ("яйцо", "absent")])
    water = managed(catalog.WATER, evidence=[("soy", "absent"), ("egg", "absent")])
    recipe.recipe_ingredients.extend(water.recipe_ingredients)
    if status:
        water.recipe_ingredients[0].ingredient.allergen_verifications.append(
            SimpleNamespace(allergen_key="яйцо", status=status)
        )
    result = assess_meal_plan_candidates(
        [recipe], db.profile, ["lunch"], {"soy", "яйцо"}
    )
    assert result.reason == reason
    assert bool(result.candidates) == (reason is None)


@pytest.mark.parametrize("reverse", [False, True])
async def test_possible_allergen_is_not_hidden_by_unverified_ingredient_order(
    preview, reverse
):
    _, db, _ = preview
    db.profile.allergies = ["soy"]
    dish = managed(catalog.RICE)
    dish.recipe_ingredients.extend(
        managed(catalog.EDAMAME, evidence=[("soy", "possible")]).recipe_ingredients
    )
    if reverse:
        dish.recipe_ingredients.reverse()
    result = assess_meal_plan_candidates([dish], db.profile, ["lunch"], {"soy"})
    assert result.reason == "excluded_ingredients"
    assert not result.candidates


async def test_explicit_allergy_vetoes_even_contradictory_absence(preview):
    client, db, provider = preview
    db.profile.allergies = [" ЯЙЦО "]
    db.recipes = [managed(EGG, evidence=[("яйцо", "absent")])]
    response = await client.post(api.URL, json={**api.REQUEST, "meal_types": ["lunch"]})
    assert response.status_code == 422
    assert response.headers["X-Mealio-Reason"] == "excluded_ingredients"
    assert not db.reservations and not provider.calls


@pytest.mark.parametrize(
    "recipes,reason,missing",
    [
        ([], "no_eligible_recipes", "lunch,dinner"),
        ([api.recipe(complete=False)], "no_eligible_recipes", "lunch,dinner"),
        ([managed(EGG)], "insufficient_allergen_coverage", "lunch,dinner"),
        (
            [managed(EGG), managed(catalog.RICE, evidence=[("egg", "absent")])],
            "no_eligible_recipes",
            "dinner",
        ),
    ],
)
async def test_reason_only_uses_relevant_missing_slots(
    preview, recipes, reason, missing
):
    client, db, provider = preview
    db.profile.allergies = ["egg"]
    db.recipes = recipes
    response = await client.post(api.URL, json=api.REQUEST)
    assert response.status_code == 422
    assert response.headers["X-Mealio-Reason"] == reason
    assert response.headers["X-Mealio-Missing-Slots"] == missing
    assert not db.reservations and not provider.calls


@pytest.mark.parametrize("invalid_key", [False, True])
async def test_preview_parameters_have_distinct_code_before_any_read(
    preview, invalid_key
):
    client, db, provider = preview
    response = await client.post(
        api.URL,
        json=api.REQUEST
        if invalid_key
        else {**api.REQUEST, "meal_types": ["dinner", "dinner"]},
        headers={"Idempotency-Key": "invalid key"} if invalid_key else {},
    )
    assert response.status_code == 422
    assert response.headers["X-Mealio-Reason"] == "invalid_parameters"
    assert "X-Mealio-Missing-Slots" not in response.headers
    assert not db.reads and not db.reservations and not provider.calls


async def test_diet_mismatch_names_only_unfilled_meal(preview):
    client, db, provider = preview
    db.profile.diet_type = "vegan"
    db.recipes = [
        api.recipe(meal_type="lunch", diet_type=None),
        api.recipe(meal_type="dinner", diet_type="vegan"),
    ]
    response = await client.post(api.URL, json=api.REQUEST)
    assert response.status_code == 422
    assert response.headers["X-Mealio-Reason"] == "diet_mismatch"
    assert response.headers["X-Mealio-Missing-Slots"] == "lunch"
    assert not db.reservations and not provider.calls
