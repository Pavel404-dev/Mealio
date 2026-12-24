from fastapi import APIRouter, Depends, Query
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user
from app.db.session import get_db
from app.models.user import User
from app.schemas.recipe import RecipePantrySuggestionV2Read, RecipeRead
from app.schemas.starter_toast import ToastPortions, ToastPreview, ToastSave
from app.services.recipes import RecipesService
from app.services.starter_toast import StarterToastService

router = APIRouter(prefix="/recipes", tags=["Recipes v2"])


@router.get(
    "/suggestions/from-pantry", response_model=list[RecipePantrySuggestionV2Read]
)
async def suggest_cookable_recipes(
    limit: int = Query(default=10, ge=1, le=50),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Rank the caller's saved recipes using usable stock and profile constraints."""
    return await RecipesService(db).suggest_cookable_recipes(
        user_id=current_user.id, limit=limit
    )


@router.post("/starter/toast/preview", response_model=ToastPreview)
async def preview_starter_toast(
    payload: ToastPortions,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Calculate the caller's portion choices without writing any records."""
    return await StarterToastService(db).preview(current_user.id, payload)


@router.post("/starter/toast/save", response_model=RecipeRead)
async def save_starter_toast(
    payload: ToastSave,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Create or return this user's copy. Never record food or modify stock."""
    return await StarterToastService(db).save(current_user.id, payload)
