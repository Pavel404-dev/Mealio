"""Run the real API with isolated fixtures for the Android UI test."""

import json
from contextlib import asynccontextmanager
from datetime import UTC, datetime, timedelta

from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient
from sqlalchemy.engine import make_url

from app.api.deps import get_meal_plan_generation_provider
from app.core.config import get_settings
from app.db.session import get_sessionmaker
from app.integrations.meal_plan_generation import MealPlanProviderResult
from app.schemas.auth import UserRegister
from app.services.auth import AuthService
from tests.test_recipe_nutrition_totals_api import create_test_ingredient

ACCOUNT = {
    "email": "android-qa@example.com",
    "password": "Mealio-Android-QA-123",
}
ONBOARDING_ACCOUNT = {
    "email": "android-onboarding-qa@example.com",
    "password": ACCOUNT["password"],
}
FIRST_RECIPE_ACCOUNT = {
    "email": "android-starter-qa@example.com",
    "password": ACCOUNT["password"],
}


class FixtureMealPlanProvider:
    model = "android-qa-fixture"

    async def select_meals(self, *, context_json: str) -> MealPlanProviderResult:
        context = json.loads(context_json)
        items = []
        for slot in context["meal_types"]:
            candidate = next(
                row for row in context["candidates"] if slot in row["allowed_slots"]
            )
            items.append(
                {
                    "meal_type": slot,
                    "candidate_number": candidate["candidate_number"],
                    "serving_hundredths": 100,
                }
            )
        return MealPlanProviderResult({"items": items})


async def seed_verified_account(*, account: dict[str, str], full_name: str) -> None:
    async with get_sessionmaker()() as db:
        registration = await AuthService(db).register_user(
            UserRegister(full_name=full_name, **account)
        )
        registration.user.email_verified_at = datetime.now(UTC)
        await db.commit()


async def seed_shelves(client: AsyncClient, headers: dict[str, str]) -> None:
    # Separate IDs from the recipe fixture, so plan shopping totals are stable.
    today = datetime.now(UTC).replace(hour=0, minute=0, second=0, microsecond=0)
    for name, grams, days in (
        ("Tomatoes", "125", -2),
        ("Chicken", "180.5", 1),
        ("Yogurt", "150", 5),
        ("Avocado", "80", None),
        ("Eggs", "100", None),
        ("Bread", "65", None),
    ):
        ingredient = await create_test_ingredient(
            client, headers=headers, name=name, nutrition_value=None
        )
        expires = today + timedelta(days=days) if days is not None else None
        response = await client.post(
            "/api/v1/pantry",
            headers=headers,
            json={
                "ingredient_id": ingredient["id"],
                "quantity_g": grams,
                "expires_at": expires.isoformat() if expires else None,
            },
        )
        response.raise_for_status()


async def seed_account_and_recipes(
    app: FastAPI,
    *,
    account: dict[str, str],
    full_name: str,
    profile_inputs: dict[str, str] | None = None,
    with_pantry: bool = False,
) -> None:
    await seed_verified_account(account=account, full_name=full_name)
    async with AsyncClient(
        transport=ASGITransport(app=app), base_url="http://localhost"
    ) as client:
        login = await client.post("/api/v1/auth/login", json=account)
        login.raise_for_status()
        headers = {"Authorization": f"Bearer {login.json()['access_token']}"}
        if profile_inputs is not None:
            profile = await client.patch(
                "/api/v1/user-preferences/nutrition",
                headers=headers,
                json=profile_inputs,
            )
            profile.raise_for_status()
        ingredient = await create_test_ingredient(
            client,
            headers=headers,
            name=f"{full_name} ingredient",
            nutrition_value={
                "portion_g": "100",
                "calories": "165",
                "protein_g": "31",
                "carbs_g": "0",
                "fat_g": "3.6",
            },
        )
        for meal_type, title, servings, quantity_g in (
            # Seed the alternate first so the fixture provider prefers the original.
            ("lunch", "QA Replacement Bowl", 3, "120"),
            ("lunch", "QA Lunch Bowl", 4, "200"),
            ("dinner", "QA Dinner Bowl", 2, "250"),
        ):
            recipe = await client.post(
                "/api/v1/recipes",
                headers=headers,
                json={
                    "title": title,
                    "instructions": "Mix and serve.",
                    "meal_type": meal_type,
                    "servings": servings,
                    "ingredients": [
                        {"ingredient_id": ingredient["id"], "quantity_g": quantity_g}
                    ],
                },
            )
            recipe.raise_for_status()
        if with_pantry:
            await seed_shelves(client, headers)


def create_app() -> FastAPI:
    database = make_url(get_settings().database_url)
    if (
        database.drivername != "postgresql+asyncpg"
        or database.host != "127.0.0.1"
        or database.database != "mealio_android_qa"
    ):
        raise RuntimeError(
            "Android QA requires a fresh local mealio_android_qa database"
        )

    from app.main import app

    app.dependency_overrides[get_meal_plan_generation_provider] = (
        FixtureMealPlanProvider
    )
    api_lifespan = app.router.lifespan_context

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        async with api_lifespan(app):
            await seed_account_and_recipes(
                app, account=ACCOUNT, full_name="Android QA", with_pantry=True
            )
            await seed_account_and_recipes(
                app,
                account=ONBOARDING_ACCOUNT,
                full_name="Android Onboarding QA",
                profile_inputs={
                    "goal": "maintain",
                    "sex": "male",
                    "birth_date": "1995-06-15",
                    "height_cm": "178",
                    "weight_kg": "75",
                    "activity_level": "sedentary",
                },
            )
            await seed_verified_account(
                account=FIRST_RECIPE_ACCOUNT, full_name="First Recipe QA"
            )
            yield

    app.router.lifespan_context = lifespan
    return app
