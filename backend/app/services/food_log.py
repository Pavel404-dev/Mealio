import uuid
from datetime import datetime
from decimal import Decimal
from fractions import Fraction
from hashlib import sha256
from typing import Literal

from fastapi import HTTPException, status
from pydantic import BaseModel
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.food_log import FoodLogEntry, FoodLogMealIngredient
from app.models.ingredient import Ingredient, NutritionValue
from app.repositories.food_log import FoodLogRepository
from app.repositories.ingredients import IngredientsRepository
from app.repositories.meal_plans import MealPlansRepository
from app.repositories.recipes import RecipesRepository
from app.schemas.food_log import (
    FoodLogDayQuery,
    FoodLogDayRead,
    FoodLogDayV2Read,
    FoodLogDayV3Read,
    FoodLogEntryCreate,
    FoodLogEntryRead,
    FoodLogEntryResponse,
    FoodLogEntryUpdate,
    FoodLogEntryV3Response,
    FoodLogIngredientCreate,
    FoodLogIngredientRead,
    FoodLogMealCreate,
    FoodLogMealIngredientRead,
    FoodLogMealIngredientWrite,
    FoodLogMealRead,
    FoodLogMealUpdate,
    PlannedMealLogCreate,
    PlannedMealLogRead,
)
from app.services.gram_nutrition import NUTRIENTS, TOTALS
from app.services.meal_plan_nutrition import rounded_nutrition
from app.services.nutrition_transaction import nutrition_transaction

_RECIPE_SOURCES = ("recipe",)
_SIMPLE_SOURCES = ("recipe", "ingredient")
_MEAL_SOURCES = ("meal",)


def _amounts(entry: FoodLogEntry) -> dict[str, Fraction]:
    if entry.source == "meal":
        amounts = dict.fromkeys(TOTALS, Fraction(0))
        for item in entry.meal_ingredients:
            multiplier = Fraction(item.quantity_g) / Fraction(item.portion_g)
            for total, nutrient in zip(TOTALS, NUTRIENTS, strict=True):
                amounts[total] += Fraction(getattr(item, nutrient)) * multiplier
        return amounts

    multiplier = (
        Fraction(entry.quantity_g) / Fraction(entry.portion_g)
        if entry.source == "ingredient"
        else Fraction(entry.servings) / entry.recipe_servings
    )
    return {field: Fraction(getattr(entry, field)) * multiplier for field in TOTALS}


def _read_entry(
    entry: FoodLogEntry, amounts: dict[str, Fraction]
) -> FoodLogEntryV3Response:
    if entry.source == "meal":
        return FoodLogMealRead(
            id=entry.id,
            title=entry.title,
            consumed_at=entry.consumed_at,
            ingredients=[
                FoodLogMealIngredientRead.model_validate(item)
                for item in entry.meal_ingredients
            ],
            nutrition=rounded_nutrition(amounts),
        )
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


def _request_hash(data: BaseModel) -> str:
    exclude = {"request_id"}
    # Preserve the exact request identity used by previous app versions.
    if isinstance(data, FoodLogEntryCreate) and data.expected_recipe_updated_at is None:
        exclude.add("expected_recipe_updated_at")
    return sha256(data.model_dump_json(exclude=exclude).encode()).hexdigest()


def _ingredient_nutrition(ingredient: Ingredient) -> NutritionValue:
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
    return nutrition


class FoodLogService:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db
        self.repository = FoodLogRepository(db)
        self.recipes = RecipesRepository(db)
        self.ingredients = IngredientsRepository(db)

    async def list_day(
        self,
        user_id: uuid.UUID,
        day: FoodLogDayQuery,
        *,
        version: Literal[1, 2, 3] = 2,
    ) -> FoodLogDayRead | FoodLogDayV2Read | FoodLogDayV3Read:
        schema, sources = {
            1: (FoodLogDayRead, _RECIPE_SOURCES),
            2: (FoodLogDayV2Read, _SIMPLE_SOURCES),
            3: (FoodLogDayV3Read, None),
        }[version]
        entries = await self.repository.list_day(user_id, day, sources=sources)
        totals = dict.fromkeys(TOTALS, Fraction(0))
        result = []
        for entry in entries:
            amounts = _amounts(entry)
            for field, amount in amounts.items():
                totals[field] += amount
            result.append(_read_entry(entry, amounts))
        return schema(entries=result, nutrition=rounded_nutrition(totals))

    async def _retry_entry(
        self, user_id: uuid.UUID, request_id: uuid.UUID, request_hash: str, source: str
    ) -> FoodLogEntry | None:
        entry = await self.repository.get_by_request_id(
            user_id, request_id, include_ingredients=source == "meal"
        )
        if entry is not None and (
            entry.source != source or entry.request_hash != request_hash
        ):
            raise HTTPException(
                status.HTTP_409_CONFLICT, "Food log request already used"
            )
        return entry

    async def add_recipe(
        self, user_id: uuid.UUID, data: FoodLogEntryCreate
    ) -> FoodLogEntryRead:
        request_hash = _request_hash(data)

        # Use the same gate as recipe and ingredient writers. Both the recipe
        # totals and completeness check belong to the same committed revision.
        async with nutrition_transaction(self.db):
            entry = await self._retry_entry(
                user_id, data.request_id, request_hash, "recipe"
            )
            if entry is not None:
                return _read_entry(entry, _amounts(entry))

            entry = await self._recipe_snapshot(
                user_id=user_id,
                recipe_id=data.recipe_id,
                servings=data.servings,
                expected_updated_at=data.expected_recipe_updated_at,
                consumed_at=data.consumed_at,
                request_id=data.request_id,
                request_hash=request_hash,
            )
            await self.repository.save(entry)
            return _read_entry(entry, _amounts(entry))

    async def mark_eaten(
        self,
        *,
        user_id: uuid.UUID,
        meal_plan_id: uuid.UUID,
        item_id: uuid.UUID,
        data: PlannedMealLogCreate,
    ) -> PlannedMealLogRead:
        async with nutrition_transaction(self.db):
            # Lock the assignment before looking for a receipt. A second device
            # can send a different consumption time for the very same meal.
            item = await MealPlansRepository(self.db).get_item_for_update(
                user_id=user_id, meal_plan_id=meal_plan_id, item_id=item_id
            )
            if item is None:
                raise HTTPException(
                    status.HTTP_404_NOT_FOUND, "Meal plan item not found"
                )
            if (
                item.recipe_id != data.recipe_id
                or item.planned_date != data.planned_date
                or item.meal_type != data.meal_type
                or item.planned_servings != data.planned_servings
            ):
                raise HTTPException(status.HTTP_409_CONFLICT, "Meal plan item changed")

            entry = await self.repository.get_for_plan_item(user_id, item_id)
            if entry is None:
                entry = await self._recipe_snapshot(
                    user_id=user_id,
                    recipe_id=item.recipe_id,
                    servings=item.planned_servings,
                    consumed_at=data.consumed_at,
                    request_id=uuid.uuid4(),
                    request_hash=_request_hash(data),
                    item_id=item_id,
                )
                await self.repository.save(entry)

            day = await self.list_day(user_id, data.day, version=3)
            return PlannedMealLogRead(
                item_id=item_id,
                entry=_read_entry(entry, _amounts(entry)),
                daily_nutrition=day.nutrition,
            )

    async def _recipe_snapshot(
        self,
        *,
        user_id: uuid.UUID,
        recipe_id: uuid.UUID,
        servings: Decimal | None,
        consumed_at: datetime,
        request_id: uuid.UUID,
        request_hash: str,
        item_id: uuid.UUID | None = None,
        expected_updated_at: datetime | None = None,
    ) -> FoodLogEntry:
        recipe = await self.recipes.get_by_id(recipe_id, created_by_user_id=user_id)
        if recipe is None:
            raise HTTPException(status.HTTP_404_NOT_FOUND, "Recipe not found")
        if expected_updated_at is not None and recipe.updated_at != expected_updated_at:
            raise HTTPException(
                status.HTTP_409_CONFLICT, detail={"code": "recipe_changed"}
            )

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

        return FoodLogEntry(
            user_id=user_id,
            request_id=request_id,
            meal_plan_item_id=item_id,
            request_hash=request_hash,
            recipe_id=recipe.id,
            consumed_at=consumed_at,
            servings=servings if servings is not None else Decimal(recipe.servings),
            title=recipe.title,
            recipe_servings=recipe.servings,
            **totals,
        )

    async def add_ingredient(
        self, user_id: uuid.UUID, data: FoodLogIngredientCreate
    ) -> FoodLogIngredientRead:
        request_hash = _request_hash(data)

        # The same gate protects catalog edits/deletes and recipe snapshots.
        # Keep the original portion, rather than a rounded per-100g projection.
        async with nutrition_transaction(self.db):
            entry = await self._retry_entry(
                user_id, data.request_id, request_hash, "ingredient"
            )
            if entry is not None:
                return _read_entry(entry, _amounts(entry))

            ingredient = await self.ingredients.get_by_id(data.ingredient_id)
            if ingredient is None:
                raise HTTPException(status.HTTP_404_NOT_FOUND, "Ingredient not found")
            nutrition = _ingredient_nutrition(ingredient)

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
            await self.repository.save(entry)
            return _read_entry(entry, _amounts(entry))

    async def _meal_ingredients(
        self,
        ingredients: list[FoodLogMealIngredientWrite],
        saved: list[FoodLogMealIngredient],
    ) -> list[FoodLogMealIngredient]:
        existing = {item.ingredient_id: item for item in saved}
        new_ids = [
            item.ingredient_id
            for item in ingredients
            if item.ingredient_id not in existing
        ]
        catalog = {
            item.id: item for item in await self.recipes.get_ingredients_by_ids(new_ids)
        }
        if len(catalog) != len(new_ids):
            raise HTTPException(status.HTTP_404_NOT_FOUND, "Ingredient not found")

        result = []
        for position, item in enumerate(ingredients):
            snapshot = existing.get(item.ingredient_id)
            if snapshot is None:
                ingredient = catalog[item.ingredient_id]
                nutrition = _ingredient_nutrition(ingredient)
                snapshot = FoodLogMealIngredient(
                    ingredient_id=ingredient.id,
                    title=ingredient.name,
                    portion_g=nutrition.portion_g,
                    **{field: getattr(nutrition, field) for field in NUTRIENTS},
                )
            snapshot.position = position
            snapshot.quantity_g = item.quantity_g
            result.append(snapshot)
        return result

    async def add_meal(
        self, user_id: uuid.UUID, data: FoodLogMealCreate
    ) -> FoodLogMealRead:
        request_hash = _request_hash(data)
        async with nutrition_transaction(self.db):
            entry = await self._retry_entry(
                user_id, data.request_id, request_hash, "meal"
            )
            if entry is None:
                entry = FoodLogEntry(
                    source="meal",
                    user_id=user_id,
                    request_id=data.request_id,
                    request_hash=request_hash,
                    consumed_at=data.consumed_at,
                    title=data.title,
                    meal_ingredients=await self._meal_ingredients(data.ingredients, []),
                )
                await self.repository.save(entry)
            return _read_entry(entry, _amounts(entry))

    async def update_meal(
        self, user_id: uuid.UUID, entry_id: uuid.UUID, data: FoodLogMealUpdate
    ) -> FoodLogMealRead:
        # Acquire the catalog gate before the owned entry lock. Only newly
        # added products consult the catalog, and retained snapshots stay intact.
        async with nutrition_transaction(self.db):
            entry = await self.repository.get_for_update(
                user_id, entry_id, sources=_MEAL_SOURCES
            )
            if entry is None:
                raise _entry_not_found()
            if data.ingredients is not None:
                entry.meal_ingredients = await self._meal_ingredients(
                    data.ingredients, entry.meal_ingredients
                )
            if data.title is not None:
                entry.title = data.title
            if data.consumed_at is not None:
                entry.consumed_at = data.consumed_at
            await self.repository.save(entry)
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
                user_id,
                entry_id,
                sources=_RECIPE_SOURCES if recipe_only else _SIMPLE_SOURCES,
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
