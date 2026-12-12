import uuid

from sqlalchemy import delete, select, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import joinedload, selectinload

from app.models.food_log import FoodLogEntry
from app.schemas.food_log import FoodLogDayQuery, FoodLogEntryUpdate


class FoodLogRepository:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db

    async def list_day(
        self,
        user_id: uuid.UUID,
        day: FoodLogDayQuery,
        *,
        sources: tuple[str, ...] | None,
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
        if sources is None:
            # Read meals and their ingredients in one statement so concurrent
            # edits/deletes cannot mix versions in a daily total.
            statement = statement.options(joinedload(FoodLogEntry.meal_ingredients))
        else:
            statement = statement.where(FoodLogEntry.source.in_(sources))
        return list((await self.db.scalars(statement)).unique().all())

    async def get_for_plan_item(
        self, user_id: uuid.UUID, item_id: uuid.UUID
    ) -> FoodLogEntry | None:
        return await self.db.scalar(
            select(FoodLogEntry)
            .where(
                FoodLogEntry.user_id == user_id,
                FoodLogEntry.meal_plan_item_id == item_id,
            )
            .with_for_update()
            .execution_options(populate_existing=True)
        )

    async def get_by_request_id(
        self,
        user_id: uuid.UUID,
        request_id: uuid.UUID,
        *,
        include_ingredients: bool = False,
    ) -> FoodLogEntry | None:
        statement = select(FoodLogEntry).where(
            FoodLogEntry.user_id == user_id, FoodLogEntry.request_id == request_id
        )
        if include_ingredients:
            statement = statement.options(joinedload(FoodLogEntry.meal_ingredients))
        return (await self.db.execute(statement)).unique().scalar_one_or_none()

    async def save(self, entry: FoodLogEntry) -> None:
        self.db.add(entry)
        await self.db.flush()

    async def get_for_update(
        self, user_id: uuid.UUID, entry_id: uuid.UUID, *, sources: tuple[str, ...]
    ) -> FoodLogEntry | None:
        statement = (
            select(FoodLogEntry)
            .where(
                FoodLogEntry.user_id == user_id,
                FoodLogEntry.id == entry_id,
                FoodLogEntry.source.in_(sources),
            )
            .with_for_update()
            .execution_options(populate_existing=True)
        )
        if "meal" in sources:
            statement = statement.options(selectinload(FoodLogEntry.meal_ingredients))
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
