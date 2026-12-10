import uuid

from sqlalchemy import delete, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.food_log import FoodLogEntry
from app.schemas.food_log import FoodLogDayQuery, FoodLogEntryUpdate


class FoodLogRepository:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db

    async def list_day(
        self, user_id: uuid.UUID, day: FoodLogDayQuery, *, recipe_only: bool = False
    ) -> list[FoodLogEntry]:
        statement = (
            select(FoodLogEntry)
            .where(
                FoodLogEntry.user_id == user_id,
                FoodLogEntry.consumed_at >= day.start,
                FoodLogEntry.consumed_at < day.end,
            )
            .order_by(FoodLogEntry.consumed_at, FoodLogEntry.id)
        )
        if recipe_only:
            statement = statement.where(FoodLogEntry.source == "recipe")
        return list((await self.db.scalars(statement)).all())

    async def get_by_request_id(
        self, user_id: uuid.UUID, request_id: uuid.UUID
    ) -> FoodLogEntry | None:
        statement = select(FoodLogEntry).where(
            FoodLogEntry.user_id == user_id, FoodLogEntry.request_id == request_id
        )
        return (await self.db.execute(statement)).scalar_one_or_none()

    async def add(self, entry: FoodLogEntry) -> None:
        self.db.add(entry)
        await self.db.flush()

    async def get_for_update(
        self, user_id: uuid.UUID, entry_id: uuid.UUID, *, recipe_only: bool = False
    ) -> FoodLogEntry | None:
        statement = (
            select(FoodLogEntry)
            .where(FoodLogEntry.user_id == user_id, FoodLogEntry.id == entry_id)
            .with_for_update()
        )
        if recipe_only:
            statement = statement.where(FoodLogEntry.source == "recipe")
        return (await self.db.execute(statement)).scalar_one_or_none()

    async def update(
        self, user_id: uuid.UUID, entry_id: uuid.UUID, data: FoodLogEntryUpdate
    ) -> FoodLogEntry | None:
        statement = (
            update(FoodLogEntry)
            .where(FoodLogEntry.user_id == user_id, FoodLogEntry.id == entry_id)
            .values(**data.model_dump(exclude_unset=True))
            .returning(FoodLogEntry)
        )
        return (await self.db.execute(statement)).scalar_one_or_none()

    async def delete(self, user_id: uuid.UUID, entry_id: uuid.UUID) -> bool:
        statement = (
            delete(FoodLogEntry)
            .where(FoodLogEntry.user_id == user_id, FoodLogEntry.id == entry_id)
            .returning(FoodLogEntry.id)
        )
        return (await self.db.execute(statement)).scalar_one_or_none() is not None
