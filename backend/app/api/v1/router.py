from fastapi import APIRouter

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
api_router.include_router(ingredients.router)
api_router.include_router(pantry.router)
api_router.include_router(recipes.router)
api_router.include_router(food_log.router)
api_router.include_router(meal_plan_items.router)
api_router.include_router(meal_plans.router)
api_router.include_router(meal_plan_summaries.router)
api_router.include_router(shopping_list.router)
api_router.include_router(user_preferences.router)
