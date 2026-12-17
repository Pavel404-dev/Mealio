import json
import uuid
from decimal import Decimal
from fractions import Fraction
from hashlib import sha256
from typing import cast

from fastapi import HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.meal_plan import MealPlan, MealPlanItem
from app.repositories.meal_plans import MealPlansRepository
from app.repositories.recipes import RecipesRepository
from app.repositories.user_nutrition_profiles import UserNutritionProfilesRepository
from app.repositories.users import UsersRepository
from app.schemas.ai_meal_plan import MAX_PLAN_CANDIDATES
from app.schemas.meal_plan_replacement import MealPlanReplacementPreview
from app.schemas.meal_plan_v2 import MealPlanItemV2Read, MealSlot
from app.schemas.user_nutrition_profile import UserNutritionProfileRead, utc_today
from app.services.gram_nutrition import TOTALS
from app.services.meal_plan_candidates import (
    CANONICAL_SLOTS,
    TRIAL_SERVING_HUNDREDTHS,
    MealPlanCandidate,
    build_meal_plan_candidates,
    profile_allergen_keys,
)
from app.services.meal_plan_nutrition import (
    daily_nutrition_targets,
    recipe_totals_for_servings,
    rounded_nutrition,
)
from app.services.nutrition_transaction import nutrition_transaction

REPLACEMENT_CHANGED = "The meal replacement preview changed"


class MealPlanReplacementService:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db
        self.plans = MealPlansRepository(db)
        self.recipes = RecipesRepository(db)
        self.profiles = UserNutritionProfilesRepository(db)
        self.users = UsersRepository(db)

    async def preview(
        self,
        *,
        user_id: uuid.UUID,
        meal_plan_id: uuid.UUID,
        item_id: uuid.UUID,
    ) -> MealPlanReplacementPreview:
        plan = await self.plans.get_by_id(
            user_id=user_id, meal_plan_id=meal_plan_id, include_nutrition=True
        )
        plan, item = _require_plan_item(plan, item_id)
        preview = await self._suggest(plan, item)
        if preview is None:
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_ENTITY,
                "No eligible saved recipe for this meal replacement",
            )
        return preview

    async def confirm(
        self,
        *,
        user_id: uuid.UUID,
        meal_plan_id: uuid.UUID,
        item_id: uuid.UUID,
        preview_id: str,
    ) -> MealPlanItemV2Read:
        # Catalog writers acquire the nutrition gate first. The owner lock also
        # keeps profile changes (including first-time creation) out of this check.
        async with nutrition_transaction(self.db):
            if await self.users.get_by_id_for_update(user_id) is None:
                raise HTTPException(status.HTTP_404_NOT_FOUND, "Meal plan not found")
            plan = await self.plans.get_for_replacement(
                user_id=user_id, meal_plan_id=meal_plan_id
            )
            plan, item = _require_plan_item(plan, item_id)
            if item.replacement_version == preview_id:
                return MealPlanItemV2Read.model_validate(item)

            preview = await self._suggest(plan, item, confirm=True)
            if preview is None or preview.preview_id != preview_id:
                raise HTTPException(status.HTTP_409_CONFLICT, REPLACEMENT_CHANGED)
            _validate_future_slot(item)
            item.recipe_id = preview.recipe_id
            item.planned_servings = preview.planned_servings
            item.replacement_version = preview_id
            await self.db.flush()
            return MealPlanItemV2Read.model_validate(item)

    async def _suggest(
        self, plan: MealPlan, item: MealPlanItem, *, confirm: bool = False
    ) -> MealPlanReplacementPreview | None:
        _validate_future_slot(item)
        # The local diary day may already have started while UTC is still
        # yesterday. Confirm rechecks this under the same lock as mark_eaten.
        logged = await self.plans.logged_items(
            user_id=plan.user_id, meal_plan_id=plan.id
        )
        if item.id in logged:
            raise HTTPException(status.HTTP_409_CONFLICT, REPLACEMENT_CHANGED)
        meal_type = cast(MealSlot, item.meal_type)

        # Take the other meals' exact nutrition from the saved plan snapshot.
        other_meals = dict.fromkeys(TOTALS, Fraction(0))
        for row in plan.items:
            if row.id != item.id and row.planned_date == item.planned_date:
                amounts = recipe_totals_for_servings(row.recipe, row.planned_servings)
                for field, amount in amounts.items():
                    other_meals[field] += amount
        original_servings = int(100 * (item.planned_servings or item.recipe.servings))

        stored_profile = await self.profiles.get_by_user_id(plan.user_id)
        profile = (
            UserNutritionProfileRead.model_validate(stored_profile)
            if stored_profile is not None
            else UserNutritionProfileRead.default()
        )
        allergen_keys = profile_allergen_keys(profile)
        recipes = await self.recipes.list_for_plan_preview(
            user_id=plan.user_id,
            limit=MAX_PLAN_CANDIDATES,
            include_allergen_verifications=bool(allergen_keys),
            exclude_recipe_id=item.recipe_id,
            max_prep_time_minutes=profile.max_cooking_time_minutes,
        )
        candidates = build_meal_plan_candidates(
            recipes, profile, [meal_type], allergen_keys
        )
        if not candidates:
            return None

        targets = {
            field: target
            for field, target in daily_nutrition_targets(profile).items()
            if target is not None
        }
        portions = dict.fromkeys((original_servings, *TRIAL_SERVING_HUNDREDTHS))

        def score(
            option: tuple[MealPlanCandidate, int, dict[str, Fraction]],
        ) -> tuple[Fraction, Fraction, int, int]:
            candidate, servings, amounts = option
            deviations = [
                abs(other_meals[field] + amounts[field] - target) / target
                for field, target in targets.items()
            ]
            return (
                max(deviations, default=Fraction(0)),
                sum(deviations, start=Fraction(0)),
                -candidate.liked_ingredients,
                abs(servings - original_servings),
            )

        candidate, servings, amounts = min(
            (
                (candidate, servings, candidate.nutrition_for(servings))
                for candidate in candidates.values()
                for servings in portions
            ),
            key=score,
        )
        recipe = next(recipe for recipe in recipes if recipe.id == candidate.recipe_id)
        if confirm and allergen_keys:
            # Evidence may be withdrawn independently of application catalog writes.
            if not await self.recipes.lock_absent_allergen_verifications(
                ingredient_ids={row.ingredient_id for row in recipe.recipe_ingredients},
                allergen_keys=allergen_keys,
            ):
                return None
        projected = {field: other_meals[field] + amounts[field] for field in TOTALS}
        return MealPlanReplacementPreview(
            preview_id=_preview_id(
                plan,
                item,
                {
                    "recipe_id": str(recipe.id),
                    "title": recipe.title,
                    "serving_hundredths": servings,
                    "nutrition": {
                        field: str(amount) for field, amount in amounts.items()
                    },
                    "day_totals": {
                        field: str(amount) for field, amount in projected.items()
                    },
                },
            ),
            item_id=item.id,
            planned_date=item.planned_date,
            meal_type=meal_type,
            recipe_id=candidate.recipe_id,
            recipe_title=recipe.title,
            planned_servings=Decimal(servings).scaleb(-2),
            nutrition=rounded_nutrition(amounts),
            projected_daily_nutrition=rounded_nutrition(projected),
        )


def _require_plan_item(
    plan: MealPlan | None, item_id: uuid.UUID
) -> tuple[MealPlan, MealPlanItem]:
    if plan is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Meal plan not found")
    item = next((row for row in plan.items if row.id == item_id), None)
    if item is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Meal plan item not found")
    return plan, item


def _validate_future_slot(item: MealPlanItem) -> None:
    if item.planned_date <= utc_today() or item.meal_type not in CANONICAL_SLOTS:
        raise HTTPException(
            status.HTTP_409_CONFLICT, "Only future canonical meal slots can be replaced"
        )


def _preview_id(plan: MealPlan, item: MealPlanItem, suggestion: dict) -> str:
    day_items = [
        {
            "id": str(row.id),
            "recipe_id": str(row.recipe_id),
            "meal_type": row.meal_type,
            "servings": str(row.planned_servings.normalize())
            if row.planned_servings is not None
            else None,
            "version": row.replacement_version,
        }
        for row in sorted(plan.items, key=lambda row: row.id)
        if row.planned_date == item.planned_date
    ]
    payload = {
        "owner_id": str(plan.user_id),
        "plan_id": str(plan.id),
        "item_id": str(item.id),
        "date": item.planned_date.isoformat(),
        "day_items": day_items,
        "suggestion": suggestion,
    }
    return sha256(
        json.dumps(payload, sort_keys=True, separators=(",", ":")).encode()
    ).hexdigest()
