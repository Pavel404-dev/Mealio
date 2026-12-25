"""Canonical slot writes and reads that expose optional planned portions."""

import re
import uuid
from datetime import date

from fastapi import APIRouter, Depends, Header, HTTPException, Query, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_user, get_meal_plan_generation_provider
from app.db.session import get_db
from app.integrations.meal_plan_generation import MealPlanGenerationProvider
from app.models.user import User
from app.schemas.ai_meal_plan import AIMealPlanPreview, AIMealPlanPreviewRequest
from app.schemas.food_log import PlannedMealLogCreate, PlannedMealLogRead
from app.schemas.meal_plan_replacement import (
    MealPlanReplacementConfirm,
    MealPlanReplacementPreview,
)
from app.schemas.meal_plan_v2 import (
    MealPlanItemV2Create,
    MealPlanItemV2Read,
    MealPlanItemV2Update,
    MealPlanV2Create,
    MealPlanV2DetailRead,
    MealPlanV2Read,
)
from app.services.ai_meal_plan_preview import AIMealPlanPreviewService
from app.services.food_log import FoodLogService
from app.services.meal_plan_candidates import SuggestionBlock
from app.services.meal_plan_replacement import MealPlanReplacementService
from app.services.meal_plans import MealPlansService

router = APIRouter(prefix="/meal-plans", tags=["Meal Plans V2"])
IDEMPOTENCY_KEY_PATTERN = r"^[A-Za-z0-9._~-]{1,128}$"


def _validate_idempotency_key(key: str | None, *, preview: bool = False) -> None:
    if key is not None and not re.fullmatch(IDEMPOTENCY_KEY_PATTERN, key):
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_ENTITY,
            "Invalid Idempotency-Key",
            headers={"X-Mealio-Reason": "invalid_parameters"} if preview else None,
        )


@router.post(
    "/ai/generate-preview",
    response_model=AIMealPlanPreview,
    openapi_extra={
        "responses": {
            "422": {
                "description": "Invalid parameters or unavailable requested meals",
                "headers": {
                    "X-Mealio-Reason": {
                        "schema": {
                            "type": "string",
                            "enum": [*SuggestionBlock, "invalid_parameters"],
                        },
                    },
                    "X-Mealio-Missing-Slots": {
                        "description": "Comma-separated meal types in request order, when known",
                        "schema": {"type": "string"},
                    },
                },
            },
        },
    },
    responses={
        409: {
            "description": "AI meal plan preview is in progress or the key conflicts",
            "headers": {
                "Retry-After": {
                    "description": "Seconds before checking an in-progress preview again",
                    "schema": {"type": "integer", "minimum": 1},
                }
            },
        },
        429: {
            "description": "AI meal plan preview rate limit exceeded",
            "headers": {
                "Retry-After": {
                    "description": "Seconds until the account can make another attempt",
                    "schema": {"type": "integer", "minimum": 1},
                }
            },
        },
    },
)
async def generate_meal_plan_preview(
    payload: AIMealPlanPreviewRequest,
    current_user: User = Depends(get_current_user),
    provider: MealPlanGenerationProvider = Depends(get_meal_plan_generation_provider),
    db: AsyncSession = Depends(get_db),
    idempotency_key: str | None = Header(
        default=None,
        alias="Idempotency-Key",
        description="Client key for retrying the same preview request",
        json_schema_extra={"pattern": IDEMPOTENCY_KEY_PATTERN},
    ),
):
    """Suggest one day of assignments from the authenticated user's saved recipes."""
    _validate_idempotency_key(idempotency_key, preview=True)
    return await AIMealPlanPreviewService(db, provider).generate(
        user_id=current_user.id, request=payload, idempotency_key=idempotency_key
    )


@router.get("", response_model=list[MealPlanV2Read])
async def list_current_user_meal_plans(
    search: str | None = Query(default=None, min_length=1, max_length=100),
    from_date: date | None = Query(default=None),
    to_date: date | None = Query(default=None),
    limit: int = Query(default=50, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await MealPlansService(db).list_user_meal_plans(
        user_id=current_user.id,
        search=search,
        from_date=from_date,
        to_date=to_date,
        limit=limit,
        offset=offset,
    )


@router.get(
    "/{meal_plan_id}",
    response_model=MealPlanV2DetailRead,
    response_model_exclude_unset=True,
)
async def get_meal_plan(
    meal_plan_id: uuid.UUID,
    include_nutrition: bool = False,
    include_food_log: bool = False,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await MealPlansService(db).get_meal_plan(
        user_id=current_user.id,
        meal_plan_id=meal_plan_id,
        include_nutrition=include_nutrition,
        include_food_log=include_food_log,
    )


@router.post(
    "",
    response_model=MealPlanV2Read,
    status_code=status.HTTP_201_CREATED,
    responses={409: {"description": "Duplicate slot or idempotency key conflict"}},
)
async def create_meal_plan(
    payload: MealPlanV2Create,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
    idempotency_key: str | None = Header(
        default=None,
        alias="Idempotency-Key",
        description="Client key for retrying creation of the same meal plan",
        json_schema_extra={"pattern": IDEMPOTENCY_KEY_PATTERN},
    ),
):
    """Create canonical slots, optionally selecting portions of each recipe."""
    _validate_idempotency_key(idempotency_key)
    return await MealPlansService(db).create_meal_plan(
        user_id=current_user.id,
        data=payload,
        idempotency_key=idempotency_key,
    )


@router.post(
    "/{meal_plan_id}/items",
    response_model=MealPlanItemV2Read,
    status_code=status.HTTP_201_CREATED,
)
async def add_meal_plan_item(
    meal_plan_id: uuid.UUID,
    payload: MealPlanItemV2Create,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Add a canonical slot to a new or legacy plan."""
    return await MealPlansService(db).add_meal_plan_item(
        user_id=current_user.id,
        meal_plan_id=meal_plan_id,
        data=payload,
    )


@router.post(
    "/{meal_plan_id}/items/{item_id}/eaten",
    response_model=PlannedMealLogRead,
    responses={
        404: {"description": "Meal plan or item not found"},
        409: {"description": "The saved assignment changed"},
        422: {"description": "Invalid day or incomplete recipe nutrition"},
    },
)
async def mark_meal_eaten(
    meal_plan_id: uuid.UUID,
    item_id: uuid.UUID,
    payload: PlannedMealLogCreate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Record a saved assignment once and return the actual diary day's totals."""
    return await FoodLogService(db).mark_eaten(
        user_id=current_user.id,
        meal_plan_id=meal_plan_id,
        item_id=item_id,
        data=payload,
    )


@router.get(
    "/{meal_plan_id}/items/{item_id}/replacement-preview",
    response_model=MealPlanReplacementPreview,
    responses={
        404: {"description": "Meal plan or item not found"},
        409: {"description": "The meal is outside the supported future slots"},
        422: {"description": "No eligible saved recipe or invalid identifiers"},
    },
)
async def preview_meal_plan_replacement(
    meal_plan_id: uuid.UUID,
    item_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Suggest one replacement and calculate the projected nutrition for its day."""
    return await MealPlanReplacementService(db).preview(
        user_id=current_user.id,
        meal_plan_id=meal_plan_id,
        item_id=item_id,
    )


@router.post(
    "/{meal_plan_id}/items/{item_id}/replacement",
    response_model=MealPlanItemV2Read,
    responses={
        404: {"description": "Meal plan or item not found"},
        409: {"description": "The preview changed or the meal is no longer eligible"},
    },
)
async def confirm_meal_plan_replacement(
    meal_plan_id: uuid.UUID,
    item_id: uuid.UUID,
    payload: MealPlanReplacementConfirm,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Apply the exact confirmed preview. A retry of that edit returns the saved item."""
    return await MealPlanReplacementService(db).confirm(
        user_id=current_user.id,
        meal_plan_id=meal_plan_id,
        item_id=item_id,
        preview_id=payload.preview_id,
    )


@router.patch(
    "/{meal_plan_id}/items/{item_id}",
    response_model=MealPlanItemV2Read,
)
async def update_meal_plan_item(
    meal_plan_id: uuid.UUID,
    item_id: uuid.UUID,
    payload: MealPlanItemV2Update,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Omit meal_type to preserve a legacy label, or supply a canonical replacement."""
    return await MealPlansService(db).update_meal_plan_item(
        user_id=current_user.id,
        meal_plan_id=meal_plan_id,
        item_id=item_id,
        data=payload,
    )
