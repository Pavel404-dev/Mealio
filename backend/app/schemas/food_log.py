import uuid
from datetime import UTC, datetime, timedelta
from decimal import Decimal
from typing import Annotated, Literal, Self

from pydantic import (
    AfterValidator,
    AwareDatetime,
    BaseModel,
    BeforeValidator,
    ConfigDict,
    Field,
    field_serializer,
    model_validator,
)

from app.schemas.ingredient_text import validate_storage_text
from app.schemas.meal_plan import MealPlanItemBase
from app.schemas.recipe import RecipeNutritionTotals
from app.schemas.storage_decimal import QuantityWrite, ServingsWrite


def _to_utc(value: datetime) -> datetime:
    try:
        return value.astimezone(UTC)
    except OverflowError as exc:
        raise ValueError("Timestamp out of range") from exc


UtcDateTime = Annotated[AwareDatetime, AfterValidator(_to_utc)]


class FoodLogDayQuery(BaseModel):
    start: UtcDateTime
    end: UtcDateTime

    @model_validator(mode="after")
    def validate_bounds(self) -> Self:
        # A local calendar day can be shorter or longer than 24 hours.
        if not timedelta(0) < self.end - self.start <= timedelta(hours=26):
            raise ValueError("Daily range must be positive and at most 26 hours")
        return self


class FoodLogEntryCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    request_id: uuid.UUID
    recipe_id: uuid.UUID
    consumed_at: UtcDateTime
    servings: ServingsWrite
    expected_recipe_updated_at: UtcDateTime | None = None


class PlannedMealLogCreate(MealPlanItemBase):
    """The displayed assignment is a precondition, never the snapshot source."""

    model_config = ConfigDict(extra="forbid")

    planned_servings: ServingsWrite | None
    consumed_at: UtcDateTime
    day: FoodLogDayQuery

    @model_validator(mode="after")
    def validate_day(self) -> Self:
        if not self.day.start <= self.consumed_at < self.day.end:
            raise ValueError("Consumption must fall within the diary day")
        # UTC bounds must be possible local midnights for the displayed date.
        # Offsets at the two boundaries can differ across a DST transition.
        midnight = datetime.combine(self.planned_date, datetime.min.time(), UTC)
        if (
            self.day.end - self.day.start < timedelta(hours=22)
            or abs(midnight - self.day.start) > timedelta(hours=14)
            or abs(midnight - self.day.end + timedelta(days=1)) > timedelta(hours=14)
        ):
            raise ValueError("Diary day does not match the planned date")
        return self


class FoodLogEntryUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    consumed_at: UtcDateTime | None = None
    servings: ServingsWrite | None = None
    quantity_g: QuantityWrite | None = None

    @model_validator(mode="after")
    def validate_changes(self) -> Self:
        if not self.model_fields_set or any(
            getattr(self, field) is None for field in self.model_fields_set
        ):
            raise ValueError("Provide a new time or amount")
        if self.servings is not None and self.quantity_g is not None:
            raise ValueError("Provide servings or grams, not both")
        return self


class FoodLogIngredientCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    request_id: uuid.UUID
    ingredient_id: uuid.UUID
    consumed_at: UtcDateTime
    quantity_g: QuantityWrite


def _trim_title(value: object) -> object:
    return validate_storage_text(value).strip() if isinstance(value, str) else value


MealTitle = Annotated[
    str, Field(strict=True, min_length=1, max_length=255), BeforeValidator(_trim_title)
]


class FoodLogMealIngredientWrite(BaseModel):
    model_config = ConfigDict(extra="forbid")

    ingredient_id: uuid.UUID
    quantity_g: QuantityWrite


def _unique_meal_ingredients(
    ingredients: list[FoodLogMealIngredientWrite],
) -> list[FoodLogMealIngredientWrite]:
    if len({item.ingredient_id for item in ingredients}) != len(ingredients):
        raise ValueError("A meal must contain distinct products")
    return ingredients


MealIngredients = Annotated[
    list[FoodLogMealIngredientWrite],
    Field(min_length=2, max_length=20),
    AfterValidator(_unique_meal_ingredients),
]


class FoodLogMealCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    request_id: uuid.UUID
    consumed_at: UtcDateTime
    title: MealTitle
    ingredients: MealIngredients


class FoodLogMealUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    consumed_at: UtcDateTime | None = None
    title: MealTitle | None = None
    ingredients: MealIngredients | None = None

    @model_validator(mode="after")
    def validate_changes(self) -> Self:
        if not self.model_fields_set or any(
            getattr(self, field) is None for field in self.model_fields_set
        ):
            raise ValueError("Provide a new time, title or composition")
        return self


class FoodLogEntryRead(BaseModel):
    id: uuid.UUID
    source: Literal["recipe"] = "recipe"
    recipe_id: uuid.UUID | None
    title: str
    consumed_at: datetime
    servings: Decimal
    nutrition: RecipeNutritionTotals


class PlannedMealLogRead(BaseModel):
    item_id: uuid.UUID
    entry: FoodLogEntryRead
    daily_nutrition: RecipeNutritionTotals


class FoodLogIngredientRead(BaseModel):
    id: uuid.UUID
    source: Literal["ingredient"] = "ingredient"
    ingredient_id: uuid.UUID | None
    title: str
    consumed_at: datetime
    quantity_g: Decimal
    nutrition: RecipeNutritionTotals

    @field_serializer("quantity_g")
    def serialize_quantity(self, value: Decimal) -> str:
        # Keep create, reload and retry responses identical for values like 10.
        return format(value, "f")


FoodLogEntryResponse = Annotated[
    FoodLogEntryRead | FoodLogIngredientRead, Field(discriminator="source")
]


class FoodLogMealIngredientRead(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    ingredient_id: uuid.UUID
    title: str
    quantity_g: Decimal

    @field_serializer("quantity_g")
    def serialize_quantity(self, value: Decimal) -> str:
        return format(value, "f")


class FoodLogMealRead(BaseModel):
    id: uuid.UUID
    source: Literal["meal"] = "meal"
    title: str
    consumed_at: datetime
    ingredients: list[FoodLogMealIngredientRead]
    nutrition: RecipeNutritionTotals


FoodLogEntryV3Response = Annotated[
    FoodLogEntryRead | FoodLogIngredientRead | FoodLogMealRead,
    Field(discriminator="source"),
]


class FoodLogDayV3Read(BaseModel):
    entries: list[FoodLogEntryV3Response]
    nutrition: RecipeNutritionTotals


class FoodLogDayV2Read(BaseModel):
    entries: list[FoodLogEntryResponse]
    nutrition: RecipeNutritionTotals


class FoodLogDayRead(BaseModel):
    """Original day contract for clients that only understand recipe entries."""

    entries: list[FoodLogEntryRead]
    nutrition: RecipeNutritionTotals
