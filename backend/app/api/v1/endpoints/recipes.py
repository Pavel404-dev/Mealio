import uuid
from decimal import Decimal

from fastapi import APIRouter, Depends, Query, Response, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user, get_recipe_generation_provider
from app.db.session import get_db
from app.integrations.recipe_generation import RecipeGenerationProvider
from app.models.user import User
from app.schemas.ai_recipe import (
    AIRecipeGenerationRequest,
    AIRecipeIngredientMatchSuggestionsRequest,
    AIRecipeIngredientMatchSuggestionsResponse,
    AIRecipeSavePreviewRequest,
    GeneratedRecipeData,
)
from app.schemas.recipe import (
    RecipeCreate,
    RecipePantrySuggestionRead,
    RecipeRead,
    RecipeUpdate,
)
from app.services.ai_recipe_generation import AIRecipeGenerationService
from app.services.ingredients import IngredientsService
from app.services.recipes import RecipesService
from app.services.starter_recipes import recipe_for_read

router = APIRouter(prefix="/recipes", tags=["Recipes"])


@router.get("", response_model=list[RecipeRead])
async def list_current_user_recipes(
    search: str | None = Query(default=None, min_length=1, max_length=100),
    diet_type: str | None = Query(default=None, min_length=1, max_length=100),
    min_calories: Decimal | None = Query(default=None, ge=0),
    max_calories: Decimal | None = Query(default=None, ge=0),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    service = RecipesService(db)

    recipes = await service.list_user_recipes(
        user_id=current_user.id,
        search=search,
        diet_type=diet_type,
        min_calories=min_calories,
        max_calories=max_calories,
        limit=limit,
        offset=offset,
    )
    return [recipe_for_read(recipe) for recipe in recipes]


@router.get(
    "/suggestions/from-pantry",
    response_model=list[RecipePantrySuggestionRead],
)
async def suggest_current_user_recipes_from_pantry(
    limit: int = Query(default=10, ge=1, le=50),
    offset: int = Query(default=0, ge=0),
    diet_type: str | None = Query(default=None, min_length=1, max_length=100),
    min_match_percent: Decimal = Query(default=Decimal("0"), ge=0, le=100),
    max_missing_ingredients: int | None = Query(default=None, ge=0),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    service = RecipesService(db)

    return await service.suggest_recipes_from_pantry(
        user_id=current_user.id,
        diet_type=diet_type,
        min_match_percent=min_match_percent,
        max_missing_ingredients=max_missing_ingredients,
        limit=limit,
        offset=offset,
    )


@router.post(
    "/ai/generate-preview",
    response_model=GeneratedRecipeData,
)
async def generate_ai_recipe_preview(
    payload: AIRecipeGenerationRequest,
    current_user: User = Depends(get_current_user),
    provider: RecipeGenerationProvider = Depends(get_recipe_generation_provider),
    db: AsyncSession = Depends(get_db),
):
    service = AIRecipeGenerationService(db, provider)

    return await service.generate_preview(
        user_id=current_user.id,
        data=payload,
    )


@router.post(
    "/ai/ingredient-match-suggestions",
    response_model=AIRecipeIngredientMatchSuggestionsResponse,
)
async def suggest_ai_recipe_ingredient_matches(
    payload: AIRecipeIngredientMatchSuggestionsRequest,
    _current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    service = IngredientsService(db)

    return await service.suggest_exact_ingredient_matches(
        ingredient_names=payload.ingredient_names,
    )


@router.post(
    "/ai/save-preview",
    response_model=RecipeRead,
    status_code=status.HTTP_201_CREATED,
)
async def save_ai_recipe_preview(
    payload: AIRecipeSavePreviewRequest,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    service = RecipesService(db)

    return await service.create_recipe(
        user_id=current_user.id,
        data=payload.to_recipe_create(),
    )


@router.post(
    "",
    response_model=RecipeRead,
    status_code=status.HTTP_201_CREATED,
)
async def create_recipe(
    payload: RecipeCreate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    service = RecipesService(db)

    return await service.create_recipe(
        user_id=current_user.id,
        data=payload,
    )


@router.get("/{recipe_id}", response_model=RecipeRead)
async def get_recipe(
    recipe_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    service = RecipesService(db)

    recipe = await service.get_recipe(
        user_id=current_user.id,
        recipe_id=recipe_id,
    )
    return recipe_for_read(recipe)


@router.patch("/{recipe_id}", response_model=RecipeRead)
async def update_recipe(
    recipe_id: uuid.UUID,
    payload: RecipeUpdate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    service = RecipesService(db)

    return await service.update_recipe(
        user_id=current_user.id,
        recipe_id=recipe_id,
        data=payload,
    )


@router.delete(
    "/{recipe_id}",
    status_code=status.HTTP_204_NO_CONTENT,
)
async def delete_recipe(
    recipe_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    service = RecipesService(db)

    await service.delete_recipe(
        user_id=current_user.id,
        recipe_id=recipe_id,
    )

    return Response(status_code=status.HTTP_204_NO_CONTENT)
