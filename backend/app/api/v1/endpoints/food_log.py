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
    FoodLogEntryCreate,
    FoodLogEntryRead,
    FoodLogEntryUpdate,
)
from app.services.food_log import FoodLogService

router = APIRouter(prefix="/food-log", tags=["Food diary"])


@router.get("", response_model=FoodLogDayRead)
async def list_food_log_day(
    day: Annotated[FoodLogDayQuery, Query()],
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).list_day(current_user.id, day)


@router.post("", response_model=FoodLogEntryRead, status_code=status.HTTP_201_CREATED)
async def add_food_log_entry(
    payload: FoodLogEntryCreate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).add_recipe(current_user.id, payload)


@router.patch("/{entry_id}", response_model=FoodLogEntryRead)
async def update_food_log_entry(
    entry_id: uuid.UUID,
    payload: FoodLogEntryUpdate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await FoodLogService(db).update(current_user.id, entry_id, payload)


@router.delete("/{entry_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_food_log_entry(
    entry_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    await FoodLogService(db).delete(current_user.id, entry_id)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
