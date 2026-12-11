import uuid
from fractions import Fraction
from hashlib import sha256

from fastapi import HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.food_log import FoodLogEntry
from app.repositories.food_log import FoodLogRepository
from app.repositories.ingredients import IngredientsRepository
from app.repositories.recipes import RecipesRepository
from app.schemas.food_log import (
    FoodLogDayQuery,
    FoodLogDayV2Read,
    FoodLogEntryCreate,
    FoodLogEntryRead,
    FoodLogEntryResponse,
    FoodLogEntryUpdate,
    FoodLogIngredientCreate,
    FoodLogIngredientRead,
    FoodLogDayRead,
)
from app.services.gram_nutrition import NUTRIENTS, TOTALS
from app.services.meal_plan_nutrition import rounded_nutrition
from app.services.nutrition_transaction import nutrition_transaction


def _amounts(entry: FoodLogEntry) -> dict[str, Fraction]:
    multiplier = (
        Fraction(entry.quantity_g) / Fraction(entry.portion_g)
        if entry.source == "ingredient"
        else Fraction(entry.servings) / entry.recipe_servings
    )
    return {field: Fraction(getattr(entry, field)) * multiplier for field in TOTALS}


def _read_entry(
    entry: FoodLogEntry, amounts: dict[str, Fraction]
) -> FoodLogEntryResponse:
    if entry.source == "ingredient":
        return FoodLogIngredientRead(
            id=entry.id,
            ingredient_id=entry.ingredient_id,
            title=entry.title,
            consumed_at=entry.consumed_at,
            quantity_g=entry.quantity_g,
            nutrition=rounded_nutrition(amounts),
        )
    return FoodLogEntryRead(
        id=entry.id,
        recipe_id=entry.recipe_id,
        title=entry.title,
        consumed_at=entry.consumed_at,
        servings=entry.servings,
        nutrition=rounded_nutrition(amounts),
    )


def _entry_not_found() -> HTTPException:
    return HTTPException(status.HTTP_404_NOT_FOUND, "Food log entry not found")


class FoodLogService:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db
        self.repository = FoodLogRepository(db)
        self.recipes = RecipesRepository(db)
        self.ingredients = IngredientsRepository(db)

    async def list_day(
        self, user_id: uuid.UUID, day: FoodLogDayQuery, *, recipe_only: bool = False
    ) -> FoodLogDayV2Read | FoodLogDayRead:
        entries = await self.repository.list_day(user_id, day, recipe_only=recipe_only)
        totals = dict.fromkeys(TOTALS, Fraction(0))
        result = []
        for entry in entries:
            amounts = _amounts(entry)
            for field, amount in amounts.items():
                totals[field] += amount
            result.append(_read_entry(entry, amounts))
        schema = FoodLogDayRead if recipe_only else FoodLogDayV2Read
        return schema(entries=result, nutrition=rounded_nutrition(totals))

    async def add_recipe(
        self, user_id: uuid.UUID, data: FoodLogEntryCreate
    ) -> FoodLogEntryRead:
        request_hash = sha256(
            data.model_dump_json(exclude={"request_id"}).encode()
        ).hexdigest()

        # Use the same gate as recipe and ingredient writers. Both the recipe
        # totals and completeness check belong to the same committed revision.
        async with nutrition_transaction(self.db):
            entry = await self.repository.get_by_request_id(user_id, data.request_id)
            if entry is not None:
                if entry.request_hash != request_hash:
                    raise HTTPException(
                        status.HTTP_409_CONFLICT, "Food log request already used"
                    )
                return _read_entry(entry, _amounts(entry))

            recipe = await self.recipes.get_by_id(
                data.recipe_id, created_by_user_id=user_id
            )
            if recipe is None:
                raise HTTPException(status.HTTP_404_NOT_FOUND, "Recipe not found")

            ids = [row.ingredient_id for row in recipe.recipe_ingredients]
            ingredients = await self.recipes.get_ingredients_by_ids(ids)
            totals = {field: getattr(recipe, field) for field in TOTALS}
            if (
                not ids
                or len(ingredients) != len(ids)
                or any(
                    ingredient.nutrition_value is None
                    or ingredient.nutrition_value.portion_g <= 0
                    for ingredient in ingredients
                )
                or any(
                    value is None or not value.is_finite() or value < 0
                    for value in totals.values()
                )
            ):
                raise HTTPException(
                    status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "incomplete_recipe_nutrition"},
                )

            entry = FoodLogEntry(
                user_id=user_id,
                request_id=data.request_id,
                request_hash=request_hash,
                recipe_id=recipe.id,
                consumed_at=data.consumed_at,
                servings=data.servings,
                title=recipe.title,
                recipe_servings=recipe.servings,
                **totals,
            )
            await self.repository.add(entry)
            return _read_entry(entry, _amounts(entry))

    async def add_ingredient(
        self, user_id: uuid.UUID, data: FoodLogIngredientCreate
    ) -> FoodLogIngredientRead:
        request_hash = sha256(
            data.model_dump_json(exclude={"request_id"}).encode()
        ).hexdigest()

        # The same gate protects catalog edits/deletes and recipe snapshots.
        # Keep the original portion, rather than a rounded per-100g projection.
        async with nutrition_transaction(self.db):
            entry = await self.repository.get_by_request_id(user_id, data.request_id)
            if entry is not None:
                if entry.request_hash != request_hash:
                    raise HTTPException(
                        status.HTTP_409_CONFLICT, "Food log request already used"
                    )
                return _read_entry(entry, _amounts(entry))

            ingredient = await self.ingredients.get_by_id(data.ingredient_id)
            if ingredient is None:
                raise HTTPException(status.HTTP_404_NOT_FOUND, "Ingredient not found")
            nutrition = ingredient.nutrition_value
            if (
                nutrition is None
                or not nutrition.portion_g.is_finite()
                or nutrition.portion_g <= 0
                or any(
                    (value := getattr(nutrition, field)) is None
                    or not value.is_finite()
                    or value < 0
                    for field in NUTRIENTS
                )
            ):
                raise HTTPException(
                    status.HTTP_422_UNPROCESSABLE_ENTITY,
                    detail={"code": "incomplete_ingredient_nutrition"},
                )

            entry = FoodLogEntry(
                source="ingredient",
                user_id=user_id,
                request_id=data.request_id,
                request_hash=request_hash,
                ingredient_id=ingredient.id,
                consumed_at=data.consumed_at,
                quantity_g=data.quantity_g,
                title=ingredient.name,
                portion_g=nutrition.portion_g,
                **{
                    total: getattr(nutrition, field)
                    for total, field in zip(TOTALS, NUTRIENTS, strict=True)
                },
            )
            await self.repository.add(entry)
            return _read_entry(entry, _amounts(entry))

    async def update(
        self,
        user_id: uuid.UUID,
        entry_id: uuid.UUID,
        data: FoodLogEntryUpdate,
        *,
        recipe_only: bool = False,
    ) -> FoodLogEntryResponse:
        try:
            existing = await self.repository.get_for_update(
                user_id, entry_id, recipe_only=recipe_only
            )
            if existing is None:
                raise _entry_not_found()
            if (data.servings is not None and existing.source != "recipe") or (
                data.quantity_g is not None and existing.source != "ingredient"
            ):
                raise HTTPException(
                    status.HTTP_422_UNPROCESSABLE_ENTITY,
                    "Amount unit must match the recorded source",
                )
            entry = await self.repository.update(user_id, entry_id, data)
            if entry is None:
                raise _entry_not_found()
            result = _read_entry(entry, _amounts(entry))
            await self.db.commit()
        except BaseException:
            await self.db.rollback()
            raise
        return result

    async def delete(self, user_id: uuid.UUID, entry_id: uuid.UUID) -> None:
        try:
            if not await self.repository.delete(user_id, entry_id):
                raise _entry_not_found()
            await self.db.commit()
        except BaseException:
            await self.db.rollback()
            raise
