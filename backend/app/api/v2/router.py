from fastapi import APIRouter, Depends

from app.api.deps import PRODUCT_ACCESS_RESPONSES, get_product_user
from app.api.v2.endpoints import meal_plans, recipes

api_router = APIRouter(
    prefix="/api/v2",
    dependencies=[Depends(get_product_user)],
    responses=PRODUCT_ACCESS_RESPONSES,
)
api_router.include_router(meal_plans.router)
api_router.include_router(recipes.router)
