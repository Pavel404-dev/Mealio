import uuid
from typing import Annotated

from pydantic import AfterValidator

from fastapi import APIRouter, Depends, Query, Response, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import PRODUCT_ACCESS_RESPONSES, get_product_user
from app.db.session import get_db
from app.models.user import User
from app.schemas.ingredient import IngredientCreate, IngredientRead, IngredientUpdate
from app.services.ingredients import IngredientsService
from app.schemas.ingredient_text import validate_storage_text

router = APIRouter(prefix="/ingredients", tags=["Ingredients"])


@router.get("", response_model=list[IngredientRead])
async def list_ingredients(
    search: Annotated[str, AfterValidator(validate_storage_text)] | None = Query(
        default=None, min_length=1
    ),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    db: AsyncSession = Depends(get_db),
):
    service = IngredientsService(db)

    return await service.list_ingredients(
        search=search,
        limit=limit,
        offset=offset,
    )


@router.post(
    "",
    response_model=IngredientRead,
    status_code=status.HTTP_201_CREATED,
    responses=PRODUCT_ACCESS_RESPONSES,
)
async def create_ingredient(
    payload: IngredientCreate,
    current_user: User = Depends(get_product_user),
    db: AsyncSession = Depends(get_db),
):
    service = IngredientsService(db)
    return await service.create_ingredient(payload)


@router.get("/{ingredient_id}", response_model=IngredientRead)
async def get_ingredient(
    ingredient_id: uuid.UUID,
    db: AsyncSession = Depends(get_db),
):
    service = IngredientsService(db)
    return await service.get_ingredient(ingredient_id)


@router.patch(
    "/{ingredient_id}",
    response_model=IngredientRead,
    responses=PRODUCT_ACCESS_RESPONSES,
)
async def update_ingredient(
    ingredient_id: uuid.UUID,
    payload: IngredientUpdate,
    current_user: User = Depends(get_product_user),
    db: AsyncSession = Depends(get_db),
):
    service = IngredientsService(db)
    return await service.update_ingredient(ingredient_id, payload)


@router.delete(
    "/{ingredient_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    responses=PRODUCT_ACCESS_RESPONSES,
)
async def delete_ingredient(
    ingredient_id: uuid.UUID,
    current_user: User = Depends(get_product_user),
    db: AsyncSession = Depends(get_db),
):
    service = IngredientsService(db)
    await service.delete_ingredient(ingredient_id)

    return Response(status_code=status.HTTP_204_NO_CONTENT)
