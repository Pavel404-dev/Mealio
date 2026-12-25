from fastapi import APIRouter, Depends, Query, Response
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user
from app.db.session import get_db
from app.models.user import User
from app.schemas.recipe import RecipePantrySuggestionV2Read, RecipeRead
from app.schemas.starter_meals import (
    GreensPortions,
    GreensSave,
    MealPreview,
    SalmonBowlPortions,
    SalmonBowlSave,
)
from app.schemas.starter_toast import ToastPortions, ToastPreview, ToastSave
from app.services.meal_plan_candidates import SuggestionBlock
from app.services.recipes import RecipesService
from app.services.starter_recipes import StarterRecipeService

router = APIRouter(prefix="/recipes", tags=["Recipes v2"])


@router.get(
    "/suggestions/from-pantry",
    response_model=list[RecipePantrySuggestionV2Read],
    responses={
        200: {
            "headers": {
                "X-Mealio-Reason": {
                    "description": "Only present when no saved recipe qualifies",
                    "schema": {"type": "string", "enum": list(SuggestionBlock)},
                }
            }
        }
    },
)
async def suggest_cookable_recipes(
    response: Response,
    limit: int = Query(default=10, ge=1, le=50),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Rank the caller's saved recipes using usable stock and profile constraints."""
    items, reason = await RecipesService(db).suggest_cookable_recipes(
        user_id=current_user.id, limit=limit
    )
    if reason is not None:
        response.headers["X-Mealio-Reason"] = reason.value
    return items


@router.post("/starter/toast/preview", response_model=ToastPreview)
async def preview_starter_toast(
    payload: ToastPortions,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Calculate the caller's portion choices without writing any records."""
    return await StarterRecipeService(db).preview(current_user.id, payload)


@router.post("/starter/toast/save", response_model=RecipeRead)
async def save_starter_toast(
    payload: ToastSave,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Create or return this user's copy. Never record food or modify stock."""
    return await StarterRecipeService(db).save(current_user.id, payload)


@router.post("/starter/greens/preview", response_model=MealPreview)
async def preview_starter_greens(
    payload: GreensPortions,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Calculate the lunch without saving a recipe or logging food."""
    return await StarterRecipeService(db).preview(current_user.id, payload)


@router.post("/starter/greens/save", response_model=RecipeRead)
async def save_starter_greens(
    payload: GreensSave,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Create or return this user's measured lunch."""
    return await StarterRecipeService(db).save(current_user.id, payload)


@router.post("/starter/salmon-bowl/preview", response_model=MealPreview)
async def preview_starter_salmon_bowl(
    payload: SalmonBowlPortions,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Calculate the dinner without saving a recipe or logging food."""
    return await StarterRecipeService(db).preview(current_user.id, payload)


@router.post("/starter/salmon-bowl/save", response_model=RecipeRead)
async def save_starter_salmon_bowl(
    payload: SalmonBowlSave,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Create or return this user's measured dinner."""
    return await StarterRecipeService(db).save(current_user.id, payload)
