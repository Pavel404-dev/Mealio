"""One checked calculation and owner-scoped save path for measured starters."""

from dataclasses import dataclass
from decimal import Decimal
from fractions import Fraction
from typing import Literal
from uuid import UUID

from fastapi import HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.ddl import starter_catalog_v1 as catalog
from app.db.ddl.starter_toast_v1 import AVOCADO, BREAD, EGG
from app.models.ingredient import Ingredient
from app.models.recipe import Recipe
from app.repositories.recipes import RecipesRepository
from app.schemas.recipe import (
    RecipeCreate,
    RecipeIngredientCreate,
    RecipeNutritionTotals,
    RecipeRead,
)
from app.schemas.starter_meals import (
    GreensPortions,
    GreensSave,
    MealComponent,
    MealPreview,
    SalmonBowlPortions,
    SalmonBowlSave,
)
from app.schemas.starter_toast import (
    ToastComponent,
    ToastPortions,
    ToastPreview,
    ToastSave,
)
from app.services.gram_nutrition import TOTALS, round_nutrition_hundredths
from app.services.meal_plan_nutrition import rounded_nutrition
from app.services.nutrition_transaction import nutrition_transaction
from app.services.recipe_nutrition import RecipeNutritionCalculator
from app.services.starter_catalog import checked_recipe_ingredients

Portions = ToastPortions | GreensPortions | SalmonBowlPortions
Save = ToastSave | GreensSave | SalmonBowlSave


# The v1 catalogue follows template order, with the shared liquids listed
# once after lunch. Both meals display those liquids after all solids.
_V1_ORDER = {
    food.id: i
    for i, food in enumerate(
        sorted(catalog.FOODS, key=lambda f: f in (catalog.OIL, catalog.WATER))
    )
}


def recipe_for_read(row: Recipe) -> RecipeRead:
    """Keep saves, retries and later library reads independent of SQL row order."""
    result = RecipeRead.model_validate(row)
    if row.starter_key is not None:
        # Sort the public copy only. Editing a starter unsets its private key.
        result.recipe_ingredients.sort(
            key=lambda item: _V1_ORDER.get(item.ingredient_id, len(_V1_ORDER))
        )
    return result


@dataclass(frozen=True)
class _Batch:
    key: str
    slot: Literal["breakfast", "lunch", "dinner"]
    minutes: int
    components: list[ToastComponent] | list[MealComponent]

    def amounts(self, half_servings: int) -> list[RecipeIngredientCreate]:
        # A half of one measured millilitre of oil is exactly 0.45 g.
        # All supported amounts fit the storage scale without loss.
        return [
            RecipeIngredientCreate(
                ingredient_id=item.ingredient_id,
                quantity_g=round_nutrition_hundredths(
                    Fraction(item.grams_per_serving) * half_servings / 2
                ),
            )
            for item in self.components
        ]


def _batch(data: Portions) -> _Batch:
    if isinstance(data, ToastPortions):
        # Preserve the Alpha 18 identity, including the one-egg option.
        key = (
            f"toast:v1:{data.servings}:{data.eggs_per_serving}:"
            f"{data.slice_g}:{data.egg_g}:{data.avocado_g}"
        )
        return _Batch(
            key,
            "breakfast",
            15,
            [
                ToastComponent(
                    product="bread",
                    ingredient_id=BREAD.id,
                    grams_per_serving=2 * data.slice_g,
                ),
                ToastComponent(
                    product="avocado",
                    ingredient_id=AVOCADO.id,
                    grams_per_serving=data.avocado_g,
                ),
                ToastComponent(
                    product="eggs",
                    ingredient_id=EGG.id,
                    grams_per_serving=data.eggs_per_serving * data.egg_g,
                ),
            ],
        )

    if isinstance(data, GreensPortions):
        name, slot, minutes = "greens", "lunch", 25
        solids = [
            ("buckwheat", catalog.BUCKWHEAT, data.buckwheat_g),
            ("chicken", catalog.CHICKEN, data.chicken_g),
            ("broccoli", catalog.BROCCOLI, data.broccoli_g),
        ]
    else:
        name, slot, minutes = "salmon-bowl", "dinner", 30
        solids = [
            ("salmon", catalog.SALMON, data.salmon_g),
            ("rice", catalog.RICE, data.rice_g),
            ("edamame", catalog.EDAMAME, data.edamame_g),
            ("carrot", catalog.CARROT, data.carrot_g),
            ("cucumber", catalog.CUCUMBER, data.cucumber_g),
        ]

    # Frozen order and integer tenths of a gram keep the private key compact
    # (<= 64 characters) and independent of locale and JSON field order.
    # SR28 teaspoon: 5 ml of olive oil weighs 4.50 g. Water is 1 g/ml.
    weights = [(label, food, grams * 10) for label, food, grams in solids]
    weights.extend(
        [
            ("oil", catalog.OIL, data.oil_ml * 9),
            ("water", catalog.WATER, data.water_ml * 10),
        ]
    )
    key = f"{name}:v1:{data.servings}:" + ":".join(str(dg) for _, _, dg in weights)
    return _Batch(
        key,
        slot,
        minutes,
        [
            MealComponent(
                product=label,
                ingredient_id=food.id,
                grams_per_serving=Decimal(f"{dg // 10}.{dg % 10}0"),
            )
            for label, food, dg in weights
        ],
    )


def _check_copy(
    saved: Recipe,
    batch: _Batch,
    servings: int,
    amounts: list[RecipeIngredientCreate],
    totals: RecipeNutritionTotals,
) -> None:
    # A normal user edit detaches the copy. Never label a drifted row with
    # a leftover starter key as the measured recipe.
    expected = {item.ingredient_id: item.quantity_g for item in amounts}
    actual = {item.ingredient_id: item.quantity_g for item in saved.recipe_ingredients}
    if (
        saved.servings != servings
        or saved.meal_type != batch.slot
        or saved.prep_time_minutes != batch.minutes
        or saved.diet_type is not None
        or len(saved.recipe_ingredients) != len(expected)
        or actual != expected
        or any(getattr(saved, f) != getattr(totals, f) for f in TOTALS)
    ):
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            detail={"code": "starter_catalog_unavailable"},
        )


class StarterRecipeService:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db
        self.repository = RecipesRepository(db)
        self.calculator = RecipeNutritionCalculator()

    async def _catalog(self, batch: _Batch) -> dict[UUID, Ingredient]:
        ids = [item.ingredient_id for item in batch.components]
        rows = await self.repository.get_ingredients_by_ids(ids)
        return checked_recipe_ingredients(rows, required=frozenset(ids))

    async def preview(
        self, user_id: UUID, data: Portions
    ) -> ToastPreview | MealPreview:
        batch = _batch(data)
        foods = await self._catalog(batch)
        saved = await self.repository.find_starter(
            user_id=user_id, starter_key=batch.key
        )
        count = 2 * data.servings
        portions = [
            self.calculator.calculate_from_ingredient_inputs(
                ingredients=batch.amounts(halves),
                ingredients_by_id=foods,
            )
            for halves in range(1, count + 1)
        ]
        # Saved portions scale the rounded recipe. One-off portions scale
        # each ingredient first and only round the resulting totals.
        whole = portions[-1]
        if saved is not None:
            _check_copy(saved, batch, data.servings, batch.amounts(count), whole)
        values = dict(
            ingredients=batch.components,
            saved_recipe_id=saved.id if saved else None,
            saved_recipe_updated_at=saved.updated_at if saved else None,
            nutrition_by_half_serving=portions,
            recipe_nutrition_by_half_serving=[
                rounded_nutrition(
                    {
                        field: Fraction(getattr(whole, field)) * halves / count
                        for field in TOTALS
                    }
                )
                for halves in range(1, count + 1)
            ],
        )
        if isinstance(data, ToastPortions):
            return ToastPreview(**values)
        return MealPreview(meal_type=batch.slot, servings=data.servings, **values)

    async def save(self, user_id: UUID, data: Save) -> RecipeRead:
        batch = _batch(data)
        async with nutrition_transaction(self.db):
            foods = await self._catalog(batch)
            amounts = batch.amounts(2 * data.servings)
            totals = self.calculator.calculate_from_ingredient_inputs(
                ingredients=amounts, ingredients_by_id=foods
            )
            existing = await self.repository.find_starter(
                user_id=user_id, starter_key=batch.key
            )
            if existing is not None:
                _check_copy(existing, batch, data.servings, amounts, totals)
                return recipe_for_read(existing)

            recipe = RecipeCreate(
                title=data.title,
                instructions="\n".join(
                    f"{n}. {step}" for n, step in enumerate(data.steps, start=1)
                ),
                servings=data.servings,
                prep_time_minutes=batch.minutes,
                meal_type=batch.slot,
                ingredients=amounts,
            )
            created = await self.repository.create(
                created_by_user_id=user_id,
                data=recipe,
                starter_key=batch.key,
                nutrition_totals=totals,
            )
            return recipe_for_read(created)
