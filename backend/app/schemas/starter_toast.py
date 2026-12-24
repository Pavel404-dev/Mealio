"""Input describes a breakfast, never a catalogue identity or nutrient value."""

from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from pydantic import AfterValidator, BaseModel, ConfigDict, Field

from app.schemas.ingredient_text import validate_storage_text
from app.schemas.recipe import RecipeNutritionTotals


class ToastPortions(BaseModel):
    # All weights describe one edible item, or the avocado in one serving.
    model_config = ConfigDict(extra="forbid", strict=True, str_strip_whitespace=True)

    servings: int = Field(ge=1, le=6)
    eggs_per_serving: int = Field(ge=1, le=2)
    slice_g: int = Field(ge=1, le=250)
    egg_g: int = Field(ge=1, le=150)
    avocado_g: int = Field(ge=1, le=500)


class ToastSave(ToastPortions):
    title: Annotated[
        str, Field(min_length=1, max_length=255), AfterValidator(validate_storage_text)
    ]
    steps: list[
        Annotated[
            str,
            Field(min_length=1, max_length=500),
            AfterValidator(validate_storage_text),
        ]
    ] = Field(min_length=3, max_length=3)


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
