"""Edible inputs per serving. Templates determine all identities and nutrition."""

from datetime import datetime
from decimal import Decimal
from typing import Annotated, Literal
from uuid import UUID

from pydantic import AfterValidator, BaseModel, ConfigDict, Field

from app.schemas.ingredient_text import validate_storage_text
from app.schemas.recipe import RecipeNutritionTotals

StarterTitle = Annotated[
    str, Field(min_length=1, max_length=255), AfterValidator(validate_storage_text)
]
StarterSteps = Annotated[
    list[
        Annotated[
            str,
            Field(min_length=1, max_length=500),
            AfterValidator(validate_storage_text),
        ]
    ],
    Field(min_length=3, max_length=3),
]
SolidGrams = Annotated[int, Field(ge=1, le=1000)]


class _MealPortions(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, str_strip_whitespace=True)

    servings: int = Field(ge=1, le=6)
    oil_ml: int = Field(ge=1, le=100)
    water_ml: int = Field(ge=1, le=2000)


class GreensPortions(_MealPortions):
    buckwheat_g: SolidGrams
    chicken_g: SolidGrams
    broccoli_g: SolidGrams


class GreensSave(GreensPortions):
    title: StarterTitle
    steps: StarterSteps


class SalmonBowlPortions(_MealPortions):
    salmon_g: SolidGrams
    rice_g: SolidGrams
    edamame_g: SolidGrams
    carrot_g: SolidGrams
    cucumber_g: SolidGrams


class SalmonBowlSave(SalmonBowlPortions):
    title: StarterTitle
    steps: StarterSteps


class MealComponent(BaseModel):
    product: Literal[
        "buckwheat",
        "chicken",
        "broccoli",
        "salmon",
        "rice",
        "edamame",
        "carrot",
        "cucumber",
        "oil",
        "water",
    ]
    ingredient_id: UUID
    grams_per_serving: Decimal


class MealPreview(BaseModel):
    meal_type: Literal["lunch", "dinner"]
    servings: int
    ingredients: list[MealComponent]
    nutrition_by_half_serving: list[RecipeNutritionTotals]
    recipe_nutrition_by_half_serving: list[RecipeNutritionTotals]
    saved_recipe_id: UUID | None
    saved_recipe_updated_at: datetime | None
