import uuid
from datetime import date
from typing import Annotated

from pydantic import BaseModel, ConfigDict, Field

from app.schemas.meal_plan_v2 import MealSlot, PlannedServings
from app.schemas.recipe import RecipeNutritionTotals

ReplacementPreviewId = Annotated[
    str, Field(strict=True, min_length=64, max_length=64, pattern=r"^[0-9a-f]{64}$")
]


class MealPlanReplacementPreview(BaseModel):
    preview_id: ReplacementPreviewId
    item_id: uuid.UUID
    planned_date: date
    meal_type: MealSlot
    recipe_id: uuid.UUID
    recipe_title: str
    planned_servings: PlannedServings
    nutrition: RecipeNutritionTotals
    projected_daily_nutrition: RecipeNutritionTotals


class MealPlanReplacementConfirm(BaseModel):
    model_config = ConfigDict(extra="forbid")

    preview_id: ReplacementPreviewId
