from __future__ import annotations

import uuid
from datetime import date
from decimal import Decimal

from sqlalchemy import delete, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import joinedload, selectinload

from app.models.ingredient import (
    Ingredient,
    IngredientAllergenVerification,
    UserIngredient,
)
from app.models.meal_plan import MealPlan, MealPlanItem
from app.models.recipe import Recipe, RecipeIngredient
from app.schemas.recipe import RecipeCreate, RecipeNutritionTotals, RecipeUpdate


class RecipesRepository:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db

    async def get_ingredients_by_ids(
        self,
        ingredient_ids: list[uuid.UUID],
    ) -> list[Ingredient]:
        if not ingredient_ids:
            return []

        stmt = (
            select(Ingredient)
            .options(selectinload(Ingredient.nutrition_value))
            .where(Ingredient.id.in_(ingredient_ids))
            .execution_options(populate_existing=True)
        )
        result = await self.db.execute(stmt)

        return list(result.scalars().all())

    async def list(
        self,
        *,
        search: str | None = None,
        diet_type: str | None = None,
        min_calories: Decimal | None = None,
        max_calories: Decimal | None = None,
        created_by_user_id: uuid.UUID | None = None,
        limit: int = 50,
        offset: int = 0,
    ) -> list[Recipe]:
        stmt = select(Recipe).options(selectinload(Recipe.recipe_ingredients))

        if created_by_user_id is not None:
            stmt = stmt.where(Recipe.created_by_user_id == created_by_user_id)

        if search:
            search_term = search.strip()

            if search_term:
                search_pattern = f"%{search_term}%"
                stmt = stmt.where(
                    or_(
                        Recipe.title.ilike(search_pattern),
                        func.coalesce(Recipe.description, "").ilike(search_pattern),
                    )
                )

        if diet_type:
            stmt = stmt.where(Recipe.diet_type == diet_type)

        if min_calories is not None:
            stmt = stmt.where(Recipe.total_calories >= min_calories)

        if max_calories is not None:
            stmt = stmt.where(Recipe.total_calories <= max_calories)

        stmt = stmt.order_by(Recipe.created_at.desc()).limit(limit).offset(offset)

        result = await self.db.execute(stmt)

        return list(result.scalars().all())

    async def list_for_plan_preview(
        self,
        *,
        user_id: uuid.UUID,
        limit: int,
        include_allergen_verifications: bool = False,
        recipe_ids: set[uuid.UUID] | None = None,
        exclude_recipe_id: uuid.UUID | None = None,
        max_prep_time_minutes: int | None = None,
    ) -> list[Recipe]:
        # A single read snapshot pairs stored recipe totals with their composition.
        ingredient = joinedload(Recipe.recipe_ingredients).joinedload(
            RecipeIngredient.ingredient
        )
        stmt = (
            select(Recipe)
            .options(ingredient.joinedload(Ingredient.nutrition_value))
            .where(
                Recipe.created_by_user_id == user_id,
                Recipe.total_calories.is_not(None),
                Recipe.total_protein_g.is_not(None),
                Recipe.total_carbs_g.is_not(None),
                Recipe.total_fat_g.is_not(None),
            )
            .order_by(Recipe.created_at.desc(), Recipe.id.asc())
            .limit(limit)
        )
        if include_allergen_verifications:
            stmt = stmt.options(
                ingredient.joinedload(Ingredient.allergen_verifications).load_only(
                    IngredientAllergenVerification.allergen_key,
                    IngredientAllergenVerification.status,
                    raiseload=True,
                )
            ).execution_options(populate_existing=True)
        if recipe_ids is not None:
            stmt = stmt.where(Recipe.id.in_(recipe_ids))
        if exclude_recipe_id is not None:
            stmt = stmt.where(Recipe.id != exclude_recipe_id)
        if max_prep_time_minutes is not None:
            stmt = stmt.where(Recipe.prep_time_minutes <= max_prep_time_minutes)
        return list((await self.db.execute(stmt)).unique().scalars().all())

    async def lock_absent_allergen_verifications(
        self, *, ingredient_ids: set[uuid.UUID], allergen_keys: set[str]
    ) -> bool:
        evidence = IngredientAllergenVerification
        result = await self.db.execute(
            select(evidence.ingredient_id, evidence.allergen_key)
            .where(
                evidence.ingredient_id.in_(ingredient_ids),
                evidence.allergen_key.in_(allergen_keys),
                evidence.status == "absent",
            )
            .order_by(evidence.ingredient_id, evidence.allergen_key)
            .with_for_update(read=True)
        )
        return len(result.all()) == len(ingredient_ids) * len(allergen_keys)

    async def list_for_pantry_suggestions(
        self,
        *,
        created_by_user_id: uuid.UUID,
        diet_type: str | None = None,
        include_nutrition: bool = False,
        include_allergen_verifications: bool = False,
        max_prep_time_minutes: int | None = None,
    ) -> list[Recipe]:
        stmt = select(Recipe).where(Recipe.created_by_user_id == created_by_user_id)
        if include_nutrition:
            ingredient = joinedload(Recipe.recipe_ingredients).joinedload(
                RecipeIngredient.ingredient
            )
            stmt = stmt.options(ingredient.joinedload(Ingredient.nutrition_value))
            if include_allergen_verifications:
                stmt = stmt.options(
                    ingredient.joinedload(Ingredient.allergen_verifications).load_only(
                        IngredientAllergenVerification.allergen_key,
                        IngredientAllergenVerification.status,
                        raiseload=True,
                    )
                )
        else:
            stmt = stmt.options(
                selectinload(Recipe.recipe_ingredients).selectinload(
                    RecipeIngredient.ingredient
                )
            )

        if diet_type:
            stmt = stmt.where(Recipe.diet_type == diet_type)
        if max_prep_time_minutes is not None:
            stmt = stmt.where(Recipe.prep_time_minutes <= max_prep_time_minutes)

        stmt = stmt.order_by(
            Recipe.title.asc(),
            Recipe.id.asc(),
        )

        result = await self.db.execute(stmt)

        return list(result.scalars().unique().all())

    async def list_for_nutrition_gap_suggestions(
        self,
        *,
        created_by_user_id: uuid.UUID,
        start_date: date | None,
        end_date: date | None,
    ) -> list[Recipe]:
        used_recipe_ids = (
            select(MealPlanItem.recipe_id)
            .join(MealPlan, MealPlan.id == MealPlanItem.meal_plan_id)
            .where(MealPlan.user_id == created_by_user_id)
        )

        if start_date is not None:
            used_recipe_ids = used_recipe_ids.where(
                MealPlanItem.planned_date >= start_date,
            )

        if end_date is not None:
            used_recipe_ids = used_recipe_ids.where(
                MealPlanItem.planned_date <= end_date,
            )

        stmt = (
            select(Recipe)
            .options(
                selectinload(Recipe.recipe_ingredients).selectinload(
                    RecipeIngredient.ingredient
                )
            )
            .where(
                Recipe.created_by_user_id == created_by_user_id,
                Recipe.total_calories.is_not(None),
                Recipe.total_protein_g.is_not(None),
                Recipe.total_carbs_g.is_not(None),
                Recipe.total_fat_g.is_not(None),
                ~Recipe.id.in_(used_recipe_ids),
            )
            .order_by(
                Recipe.title.asc(),
                Recipe.id.asc(),
            )
        )

        result = await self.db.execute(stmt)

        return list(result.scalars().unique().all())

    async def list_user_pantry_by_ingredient_id(
        self,
        *,
        user_id: uuid.UUID,
    ) -> dict[uuid.UUID, UserIngredient]:
        stmt = select(UserIngredient).where(UserIngredient.user_id == user_id)

        result = await self.db.execute(stmt)

        return {
            pantry_item.ingredient_id: pantry_item
            for pantry_item in result.scalars().all()
        }

    async def get_by_id(
        self,
        recipe_id: uuid.UUID,
        *,
        created_by_user_id: uuid.UUID | None = None,
        for_update: bool = False,
    ) -> Recipe | None:
        stmt = (
            select(Recipe)
            .options(selectinload(Recipe.recipe_ingredients))
            .where(Recipe.id == recipe_id)
            .execution_options(populate_existing=True)
        )

        if created_by_user_id is not None:
            stmt = stmt.where(Recipe.created_by_user_id == created_by_user_id)

        if for_update:
            stmt = stmt.with_for_update()

        result = await self.db.execute(stmt)

        return result.scalar_one_or_none()

    async def list_by_ingredient_id(
        self,
        ingredient_id: uuid.UUID,
    ) -> list[Recipe]:
        stmt = (
            select(Recipe)
            .join(RecipeIngredient)
            .options(
                selectinload(Recipe.recipe_ingredients)
                .selectinload(RecipeIngredient.ingredient)
                .selectinload(Ingredient.nutrition_value)
            )
            .where(RecipeIngredient.ingredient_id == ingredient_id)
            .order_by(Recipe.id)
            .execution_options(populate_existing=True)
        )

        result = await self.db.execute(stmt)

        return list(result.scalars().unique().all())

    async def find_starter(
        self, *, user_id: uuid.UUID, starter_key: str
    ) -> Recipe | None:
        stmt = (
            select(Recipe)
            .options(selectinload(Recipe.recipe_ingredients))
            .where(
                Recipe.created_by_user_id == user_id,
                Recipe.starter_key == starter_key,
            )
            .execution_options(populate_existing=True)
        )
        return (await self.db.execute(stmt)).scalar_one_or_none()

    async def create(
        self,
        *,
        created_by_user_id: uuid.UUID,
        data: RecipeCreate,
        nutrition_totals: RecipeNutritionTotals,
        starter_key: str | None = None,
    ) -> Recipe:
        recipe = Recipe(
            created_by_user_id=created_by_user_id,
            starter_key=starter_key,
            title=data.title.strip(),
            description=data.description.strip() if data.description else None,
            instructions=data.instructions.strip(),
            servings=data.servings,
            meal_type=data.meal_type,
            prep_time_minutes=data.prep_time_minutes,
            diet_type=data.diet_type.strip() if data.diet_type else None,
            total_calories=nutrition_totals.total_calories,
            total_protein_g=nutrition_totals.total_protein_g,
            total_carbs_g=nutrition_totals.total_carbs_g,
            total_fat_g=nutrition_totals.total_fat_g,
        )

        recipe.recipe_ingredients = [
            RecipeIngredient(
                ingredient_id=item.ingredient_id,
                quantity_g=item.quantity_g,
            )
            for item in data.ingredients
        ]

        self.db.add(recipe)
        await self.db.flush()

        created = await self.get_by_id(
            recipe.id,
            created_by_user_id=created_by_user_id,
        )

        if created is None:
            raise RuntimeError("Created recipe was not found")

        return created

    async def update(
        self,
        *,
        recipe: Recipe,
        data: RecipeUpdate,
        nutrition_totals: RecipeNutritionTotals | None = None,
    ) -> Recipe:
        update_data = data.model_dump(exclude_unset=True)
        # A customised copy must never be returned as the unchanged template.
        if update_data and recipe.starter_key is not None:
            recipe.starter_key = None

        if "title" in update_data and data.title is not None:
            recipe.title = data.title.strip()

        if "description" in update_data:
            recipe.description = data.description.strip() if data.description else None

        if "instructions" in update_data and data.instructions is not None:
            recipe.instructions = data.instructions.strip()

        if "servings" in update_data and data.servings is not None:
            recipe.servings = data.servings

        if "meal_type" in update_data:
            recipe.meal_type = data.meal_type

        if "prep_time_minutes" in update_data:
            recipe.prep_time_minutes = data.prep_time_minutes

        if "diet_type" in update_data:
            recipe.diet_type = data.diet_type.strip() if data.diet_type else None

        if nutrition_totals is not None:
            recipe.total_calories = nutrition_totals.total_calories
            recipe.total_protein_g = nutrition_totals.total_protein_g
            recipe.total_carbs_g = nutrition_totals.total_carbs_g
            recipe.total_fat_g = nutrition_totals.total_fat_g

        if data.ingredients is not None:
            recipe.recipe_ingredients.clear()
            await self.db.flush()

            recipe.recipe_ingredients.extend(
                RecipeIngredient(
                    recipe_id=recipe.id,
                    ingredient_id=item.ingredient_id,
                    quantity_g=item.quantity_g,
                )
                for item in data.ingredients
            )

        await self.db.flush()

        updated = await self.get_by_id(recipe.id)

        if updated is None:
            raise RuntimeError("Updated recipe was not found")

        return updated

    async def update_nutrition_totals_for_loaded_recipes(
        self,
        *,
        recipes: list[Recipe],
        recipe_totals: dict[uuid.UUID, RecipeNutritionTotals],
    ) -> None:
        if not recipes:
            return

        for recipe in recipes:
            nutrition_totals = recipe_totals.get(recipe.id)

            if nutrition_totals is None:
                continue

            recipe.total_calories = nutrition_totals.total_calories
            recipe.total_protein_g = nutrition_totals.total_protein_g
            recipe.total_carbs_g = nutrition_totals.total_carbs_g
            recipe.total_fat_g = nutrition_totals.total_fat_g

        await self.db.flush()

    async def is_used_in_meal_plan_items(self, recipe_id: uuid.UUID) -> bool:
        stmt = (
            select(MealPlanItem.id).where(MealPlanItem.recipe_id == recipe_id).limit(1)
        )
        result = await self.db.execute(stmt)

        return result.scalar_one_or_none() is not None

    async def delete(self, recipe_id: uuid.UUID) -> None:
        stmt = delete(Recipe).where(Recipe.id == recipe_id)

        await self.db.execute(stmt)
        await self.db.flush()
