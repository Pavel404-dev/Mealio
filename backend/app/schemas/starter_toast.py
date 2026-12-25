"""Input describes a breakfast, never a catalogue identity or nutrient value."""

from datetime import datetime
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field

from app.schemas.recipe import RecipeNutritionTotals
from app.schemas.starter_meals import StarterSteps, StarterTitle


class ToastPortions(BaseModel):
    # All weights describe one edible item, or the avocado in one serving.
    model_config = ConfigDict(extra="forbid", strict=True, str_strip_whitespace=True)

    servings: int = Field(ge=1, le=6)
    eggs_per_serving: int = Field(ge=1, le=2)
    slice_g: int = Field(ge=1, le=250)
    egg_g: int = Field(ge=1, le=150)
    avocado_g: int = Field(ge=1, le=500)


class ToastSave(ToastPortions):
    title: StarterTitle
    steps: StarterSteps


class ToastComponent(BaseModel):
    product: Literal["bread", "avocado", "eggs"]
    ingredient_id: UUID
    grams_per_serving: int


class ToastPreview(BaseModel):
    ingredients: list[ToastComponent]
    # Index zero is half a serving. Last entry is the entire batch.
    nutrition_by_half_serving: list[RecipeNutritionTotals]
    recipe_nutrition_by_half_serving: list[RecipeNutritionTotals]
    saved_recipe_id: UUID | None
    saved_recipe_updated_at: datetime | None
