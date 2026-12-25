import uuid

from fastapi import HTTPException, status
from fastapi.exceptions import RequestValidationError
from sqlalchemy.ext.asyncio import AsyncSession

from app.db.ddl.starter_catalog_v1 import FOOD_IDS
from app.repositories.exceptions import DuplicateResourceError
from app.repositories.ingredients import IngredientsRepository
from app.repositories.recipes import RecipesRepository
from app.schemas.ai_recipe import (
    AIRecipeIngredientExactMatch,
    AIRecipeIngredientMatchSuggestion,
    AIRecipeIngredientMatchSuggestionsResponse,
)
from app.schemas.ingredient import IngredientCreate, IngredientUpdate
from app.services.ingredient_aliases import ingredient_aliases
from app.services.nutrition_transaction import nutrition_transaction
from app.services.recipe_nutrition import RecipeNutritionCalculator
from app.services.starter_catalog import require_managed_food_match


def _require_editable(ingredient_id: uuid.UUID) -> None:
    if ingredient_id in FOOD_IDS:
        raise HTTPException(
            status.HTTP_409_CONFLICT, detail={"code": "managed_ingredient"}
        )


class IngredientsService:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db
        self.repository = IngredientsRepository(db)
        self.recipes_repository = RecipesRepository(db)
        self.nutrition_calculator = RecipeNutritionCalculator()

    async def list_ingredients(
        self,
        *,
        search: str | None = None,
        aliases: bool = False,
        limit: int = 50,
        offset: int = 0,
    ):
        return await self.repository.list(
            search=search,
            alias_ids=ingredient_aliases(search) if aliases else None,
            limit=limit,
            offset=offset,
        )

    async def suggest_exact_ingredient_matches(
        self,
        ingredient_names: list[str],
    ) -> AIRecipeIngredientMatchSuggestionsResponse:
        matches = await self.repository.match_exact_names(ingredient_names)
        if any(row.duplicates > 1 for row in matches):
            raise RequestValidationError(
                [
                    {
                        "type": "value_error",
                        "loc": ("body", "ingredient_names"),
                        "msg": "Value error, Ingredient names must be unique",
                        "ctx": {"error": ValueError("Ingredient names must be unique")},
                    }
                ]
            )

        results: list[AIRecipeIngredientMatchSuggestion] = []
        for _ordinal, generated_name, _duplicates, ingredient in matches:
            exact_match = None

            if ingredient is not None:
                exact_match = AIRecipeIngredientExactMatch(
                    ingredient_id=ingredient.id,
                    name=ingredient.name,
                    category=ingredient.category,
                )

            results.append(
                AIRecipeIngredientMatchSuggestion(
                    generated_name=generated_name,
                    exact_match=exact_match,
                )
            )

        return AIRecipeIngredientMatchSuggestionsResponse(results=results)

    async def get_ingredient(self, ingredient_id: uuid.UUID):
        ingredient = await self.repository.get_by_id(ingredient_id)

        if ingredient is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Ingredient not found",
            )

        return ingredient

    async def create_ingredient(self, data: IngredientCreate):
        existing = await self.repository.get_by_name(data.name)

        if existing is not None:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Ingredient with this name already exists",
            )

        try:
            return await self.repository.create(data)
        except DuplicateResourceError as exc:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail=str(exc),
            ) from exc

    async def update_ingredient(
        self,
        ingredient_id: uuid.UUID,
        data: IngredientUpdate,
    ):
        async with nutrition_transaction(self.db):
            ingredient = await self.get_ingredient(ingredient_id)
            _require_editable(ingredient_id)

            if data.name is not None:
                existing = await self.repository.get_by_name(data.name)

                if existing is not None and existing.id != ingredient_id:
                    raise HTTPException(
                        status_code=status.HTTP_409_CONFLICT,
                        detail="Ingredient with this name already exists",
                    )

            try:
                updated_ingredient = await self.repository.update(ingredient, data)
            except DuplicateResourceError as exc:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail=str(exc),
                ) from exc

            if data.nutrition_value is not None:
                await self._recalculate_recipes_using_ingredient(ingredient_id)

            return updated_ingredient

    async def delete_ingredient(self, ingredient_id: uuid.UUID) -> None:
        async with nutrition_transaction(self.db):
            await self.get_ingredient(ingredient_id)
            _require_editable(ingredient_id)

            is_used_in_recipes = await self.repository.is_used_in_recipes(ingredient_id)
            is_used_in_pantry = await self.repository.is_used_in_pantry(ingredient_id)

            if is_used_in_recipes or is_used_in_pantry:
                raise HTTPException(
                    status_code=status.HTTP_409_CONFLICT,
                    detail="Ingredient is used and cannot be deleted",
                )

            await self.repository.delete(ingredient_id)

    async def _recalculate_recipes_using_ingredient(
        self,
        ingredient_id: uuid.UUID,
    ) -> None:
        recipes = await self.recipes_repository.list_by_ingredient_id(ingredient_id)

        # A public ingredient can share a recipe with a managed one. Reject a
        # partial recalculation in the same transaction as the public edit.
        for recipe in recipes:
            for row in recipe.recipe_ingredients:
                require_managed_food_match(row.ingredient)

        recipe_totals = {
            recipe.id: self.nutrition_calculator.calculate_from_recipe(recipe)
            for recipe in recipes
        }

        await self.recipes_repository.update_nutrition_totals_for_loaded_recipes(
            recipes=recipes,
            recipe_totals=recipe_totals,
        )
