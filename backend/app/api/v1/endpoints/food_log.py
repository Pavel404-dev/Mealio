import uuid
from typing import Annotated

from fastapi import APIRouter, Depends, Query, Response, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user
from app.db.session import get_db
from app.models.user import User
from app.schemas.food_log import (
    FoodLogDayQuery,
    FoodLogDayRead,
    FoodLogDayV2Read,
    FoodLogDayV3Read,
    FoodLogEntryCreate,
    FoodLogEntryRead,
    FoodLogEntryResponse,
    FoodLogEntryUpdate,
    FoodLogIngredientCreate,
    FoodLogIngredientRead,
    FoodLogMealCreate,
    FoodLogMealRead,
    FoodLogMealUpdate,
)
from app.services.food_log import FoodLogService

router = APIRouter(prefix="/food-log", tags=["Food diary"])


@router.get("", response_model=FoodLogDayRead)
async def list_food_log_day(
    day: Annotated[FoodLogDayQuery, Query()],
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).list_day(current_user.id, day, version=1)


@router.get("/v2", response_model=FoodLogDayV2Read)
async def list_food_log_day_v2(
    day: Annotated[FoodLogDayQuery, Query()],
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).list_day(current_user.id, day)


@router.get("/v3", response_model=FoodLogDayV3Read)
async def list_food_log_day_v3(
    day: Annotated[FoodLogDayQuery, Query()],
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).list_day(current_user.id, day, version=3)


@router.post("", response_model=FoodLogEntryRead, status_code=status.HTTP_201_CREATED)
async def add_food_log_entry(
    payload: FoodLogEntryCreate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).add_recipe(current_user.id, payload)


@router.post(
    "/ingredients",
    response_model=FoodLogIngredientRead,
    status_code=status.HTTP_201_CREATED,
)
async def add_food_log_ingredient(
    payload: FoodLogIngredientCreate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).add_ingredient(current_user.id, payload)


@router.post(
    "/meals", response_model=FoodLogMealRead, status_code=status.HTTP_201_CREATED
)
async def add_food_log_meal(
    payload: FoodLogMealCreate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).add_meal(current_user.id, payload)


@router.patch("/meals/{entry_id}", response_model=FoodLogMealRead)
async def update_food_log_meal(
    entry_id: uuid.UUID,
    payload: FoodLogMealUpdate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).update_meal(current_user.id, entry_id, payload)


@router.patch("/{entry_id}", response_model=FoodLogEntryRead)
async def update_food_log_entry(
    entry_id: uuid.UUID,
    payload: FoodLogEntryUpdate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).update(
        current_user.id, entry_id, payload, recipe_only=True
    )


@router.patch("/v2/{entry_id}", response_model=FoodLogEntryResponse)
async def update_food_log_entry_v2(
    entry_id: uuid.UUID,
    payload: FoodLogEntryUpdate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).update(current_user.id, entry_id, payload)


@router.delete("/{entry_id}", status_code=status.HTTP_204_NO_CONTENT)
@router.delete("/v2/{entry_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_food_log_entry(
    entry_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    await FoodLogService(db).delete(current_user.id, entry_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
