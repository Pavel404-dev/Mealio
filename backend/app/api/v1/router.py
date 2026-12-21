from fastapi import APIRouter, Depends

from app.api.deps import PRODUCT_ACCESS_RESPONSES, get_product_user
from app.api.v1.endpoints import (
    auth,
    food_log,
    ingredients,
    meal_plan_items,
    meal_plan_summaries,
    meal_plans,
    pantry,
    recipes,
    shopping_list,
    user_preferences,
)

api_router = APIRouter(prefix="/api/v1")

api_router.include_router(auth.router)
# Ingredient reads are public. The ingredient write routes check product access.
api_router.include_router(ingredients.router)

product_router = APIRouter(
    dependencies=[Depends(get_product_user)],
    responses=PRODUCT_ACCESS_RESPONSES,
)
product_router.include_router(pantry.router)
product_router.include_router(recipes.router)
product_router.include_router(food_log.router)
product_router.include_router(meal_plan_items.router)
product_router.include_router(meal_plans.router)
product_router.include_router(meal_plan_summaries.router)
product_router.include_router(shopping_list.router)
product_router.include_router(user_preferences.router)
api_router.include_router(product_router)
