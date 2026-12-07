import uuid
from datetime import UTC, datetime, timedelta
from decimal import Decimal
from typing import Annotated, Literal, Self

from pydantic import (
    AfterValidator,
    AwareDatetime,
    BaseModel,
    ConfigDict,
    model_validator,
)

from app.schemas.recipe import RecipeNutritionTotals
from app.schemas.storage_decimal import ServingsWrite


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


class FoodLogEntryUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    consumed_at: UtcDateTime | None = None
    servings: ServingsWrite | None = None

    @model_validator(mode="after")
    def validate_changes(self) -> Self:
        if not self.model_fields_set or any(
            getattr(self, field) is None for field in self.model_fields_set
        ):
            raise ValueError("Provide a new time or serving count")
        return self


class FoodLogEntryRead(BaseModel):
    id: uuid.UUID
    source: Literal["recipe"] = "recipe"
    recipe_id: uuid.UUID | None
    title: str
    consumed_at: datetime
    servings: Decimal
    nutrition: RecipeNutritionTotals


class FoodLogDayRead(BaseModel):
    entries: list[FoodLogEntryRead]
    nutrition: RecipeNutritionTotals
