from decimal import Decimal
from fractions import Fraction
from uuid import UUID

from fastapi import HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.ddl.starter_toast_v1 import AVOCADO, BREAD, EGG, FOODS, SOURCE
from app.models.ingredient import Ingredient
from app.models.recipe import Recipe
from app.repositories.recipes import RecipesRepository
from app.schemas.recipe import (
    RecipeCreate,
    RecipeIngredientCreate,
    RecipeNutritionTotals,
)
from app.schemas.starter_toast import (
    ToastComponent,
    ToastPortions,
    ToastPreview,
    ToastSave,
)
from app.services.gram_nutrition import TOTALS
from app.services.meal_plan_nutrition import rounded_nutrition
from app.services.nutrition_transaction import nutrition_transaction
from app.services.recipe_nutrition import RecipeNutritionCalculator


def _identity(data: ToastPortions) -> str:
    # The same batch in another UI language is still one personal recipe.
    return (
        f"toast:v1:{data.servings}:{data.eggs_per_serving}:"
        f"{data.slice_g}:{data.egg_g}:{data.avocado_g}"
    )


def _components(data: ToastPortions) -> list[ToastComponent]:
    return [
        ToastComponent(
            product="bread", ingredient_id=BREAD.id, grams_per_serving=2 * data.slice_g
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
    ]


def _amounts(
    items: list[ToastComponent], half_servings: int
) -> list[RecipeIngredientCreate]:
    def grams(item: ToastComponent) -> Decimal:
        # Whole grams and half grams are exact even under a small Decimal context.
        whole, half = divmod(item.grams_per_serving * half_servings, 2)
        return Decimal(f"{whole}.5") if half else Decimal(whole)

    return [
        RecipeIngredientCreate(
            ingredient_id=item.ingredient_id,
            quantity_g=grams(item),
        )
        for item in items
    ]


def _check_copy(
    saved: Recipe,
    servings: int,
    amounts: list[RecipeIngredientCreate],
    totals: RecipeNutritionTotals,
) -> None:
    # Never label a changed composition as the measured starter, including
    # out-of-band writes that left both its version key and totals intact.
    expected = {item.ingredient_id: item.quantity_g for item in amounts}
    actual = {item.ingredient_id: item.quantity_g for item in saved.recipe_ingredients}
    if (
        saved.servings != servings
        or actual != expected
        or any(getattr(saved, f) != getattr(totals, f) for f in TOTALS)
    ):
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            detail={"code": "starter_catalog_unavailable"},
        )


class StarterToastService:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db
        self.repository = RecipesRepository(db)
        self.calculator = RecipeNutritionCalculator()

    async def _catalog(self) -> dict[UUID, Ingredient]:
        rows = await self.repository.get_ingredients_by_ids([f.id for f in FOODS])
        catalog = {row.id: row for row in rows}
        # Fail closed even after an out-of-band edit or a mixed-version rollout.
        # The generic recipe calculator can otherwise silently skip a row.
        for food in FOODS:
            item = catalog.get(food.id)
            value = item.nutrition_value if item is not None else None
            if (
                item is None
                or item.name != food.name
                or item.category != food.category
                or value is None
                or value.id != food.nutrition_id
                or value.portion_g != 100
                or value.calories != food.calories
                or value.protein_g != food.protein_g
                or value.carbs_g != food.carbs_g
                or value.fat_g != food.fat_g
                or value.source_name != SOURCE
                or value.source_reference != food.reference
            ):
                raise HTTPException(
                    status.HTTP_409_CONFLICT,
                    detail={"code": "starter_catalog_unavailable"},
                )
        return catalog

    async def preview(self, user_id: UUID, data: ToastPortions) -> ToastPreview:
        catalog = await self._catalog()
        ingredients = _components(data)
        saved = await self.repository.find_starter(
            user_id=user_id, starter_key=_identity(data)
        )
        count = 2 * data.servings
        portions = [
            self.calculator.calculate_from_ingredient_inputs(
                ingredients=_amounts(ingredients, halves),
                ingredients_by_id=catalog,
            )
            for halves in range(1, count + 1)
        ]
        # A saved recipe snapshot scales the stored two-decimal batch,
        # whereas a one-off meal scales each food before rounding.
        batch = portions[-1]
        if saved is not None:
            _check_copy(saved, data.servings, _amounts(ingredients, count), batch)
        return ToastPreview(
            ingredients=ingredients,
            saved_recipe_id=saved.id if saved else None,
            saved_recipe_updated_at=saved.updated_at if saved else None,
            nutrition_by_half_serving=portions,
            recipe_nutrition_by_half_serving=[
                rounded_nutrition(
                    {
                        field: Fraction(getattr(batch, field)) * halves / count
                        for field in TOTALS
                    }
                )
                for halves in range(1, count + 1)
            ],
        )

    async def save(self, user_id: UUID, data: ToastSave) -> Recipe:
        key = _identity(data)
        async with nutrition_transaction(self.db):
            catalog = await self._catalog()
            amounts = _amounts(_components(data), 2 * data.servings)
            totals = self.calculator.calculate_from_ingredient_inputs(
                ingredients=amounts, ingredients_by_id=catalog
            )
            existing = await self.repository.find_starter(
                user_id=user_id, starter_key=key
            )
            if existing is not None:
                _check_copy(existing, data.servings, amounts, totals)
                return existing

            recipe = RecipeCreate(
                title=data.title,
                instructions="\n".join(
                    f"{n}. {step}" for n, step in enumerate(data.steps, start=1)
                ),
                servings=data.servings,
                prep_time_minutes=15,
                meal_type="breakfast",
                ingredients=amounts,
            )
            return await self.repository.create(
                created_by_user_id=user_id,
                data=recipe,
                starter_key=key,
                nutrition_totals=totals,
            )
