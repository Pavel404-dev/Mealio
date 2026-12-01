import asyncio
import json
import logging
import uuid
from dataclasses import dataclass
from decimal import Decimal
from fractions import Fraction
from hashlib import sha256
from itertools import product
from math import lcm
from time import monotonic
from typing import get_args

from fastapi import HTTPException
from pydantic import ValidationError
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.ext.asyncio import AsyncSession
from starlette.concurrency import run_in_threadpool

from app.core.config import get_settings
from app.integrations.meal_plan_generation import (
    MealPlanGenerationProvider,
    MealPlanProviderInvalidOutput,
    MealPlanProviderTimeout,
    MealPlanProviderTransientError,
    MealPlanProviderUnavailable,
)
from app.models.recipe import Recipe
from app.repositories.ai_meal_plan_preview_idempotency import (
    AIMealPlanPreviewIdempotencyRepository,
    PreviewReservation,
)
from app.repositories.ai_meal_plan_preview_limits import (
    AIMealPlanPreviewLimitsRepository,
)
from app.repositories.recipes import RecipesRepository
from app.repositories.user_nutrition_profiles import UserNutritionProfilesRepository
from app.schemas.ai_meal_plan import (
    AIMealPlanPreview,
    AIMealPlanPreviewItem,
    AIMealPlanPreviewRequest,
    AIMealPlanTargetFit,
    AIMealPlanTargetFitMetric,
    AIMealPlanTargetFitMetrics,
    GeneratedMealPlanSelection,
    GeneratedMealSlot,
    MAX_PLAN_CANDIDATES,
)
from app.schemas.meal_plan_v2 import MealSlot
from app.schemas.recipe import RecipeNutritionTotals
from app.schemas.user_nutrition_profile import UserNutritionProfileRead
from app.services.gram_nutrition import NUTRIENTS, TOTALS, round_nutrition_hundredths
from app.services.recipe_suggestion_personalization import (
    RecipeSuggestionPersonalization,
)

logger = logging.getLogger("uvicorn.error.mealio.ai_meal_plan")
CANONICAL_SLOTS = get_args(MealSlot)
TRIAL_SERVING_HUNDREDTHS = (75, 100, 125, 150)
INSUFFICIENT_ALLERGEN_COVERAGE = (
    "Not enough eligible saved recipes with verified allergen information "
    "for the requested meal slots"
)


class _MissingMealSlots(MealPlanProviderInvalidOutput):
    def __init__(self, meal_types: list[MealSlot]) -> None:
        super().__init__("Selection omits requested meal slots")
        self.meal_types = meal_types


@dataclass(frozen=True)
class Candidate:
    recipe_id: uuid.UUID
    servings: int
    allowed_slots: tuple[MealSlot, ...]
    nutrition: dict[str, Decimal]
    diet_type: str | None
    liked_ingredients: int

    def provider_context(self, number: int) -> dict:
        return {
            "candidate_number": number,
            "allowed_slots": self.allowed_slots,
            "recipe_servings": self.servings,
            "whole_recipe_nutrition": self.nutrition,
            "diet_type": self.diet_type,
            "liked_ingredient_count": self.liked_ingredients,
        }

    def nutrition_for(self, serving_hundredths: int) -> dict[str, Fraction]:
        multiplier = Fraction(serving_hundredths, 100 * self.servings)
        return {
            field: Fraction(total) * multiplier
            for field, total in self.nutrition.items()
        }


class AIMealPlanPreviewService:
    def __init__(self, db: AsyncSession, provider: MealPlanGenerationProvider) -> None:
        self.db = db
        self.provider = provider
        self.recipes = RecipesRepository(db)
        self.profiles = UserNutritionProfilesRepository(db)
        self.rate_limits = AIMealPlanPreviewLimitsRepository(db)
        self.idempotency = AIMealPlanPreviewIdempotencyRepository(db)
        self.personalization = RecipeSuggestionPersonalization()

    async def generate(
        self,
        *,
        user_id: uuid.UUID,
        request: AIMealPlanPreviewRequest,
        idempotency_key: str | None = None,
    ) -> AIMealPlanPreview:
        stored_profile = await self.profiles.get_by_user_id(user_id)
        profile = (
            UserNutritionProfileRead.model_validate(stored_profile)
            if stored_profile is not None
            else UserNutritionProfileRead.default()
        )
        allergen_keys = {
            key for value in profile.allergies if (key := value.strip().casefold())
        }

        recipes = await self.recipes.list_for_plan_preview(
            user_id=user_id,
            limit=MAX_PLAN_CANDIDATES,
            include_allergen_verifications=bool(allergen_keys),
        )
        candidates = self._build_candidates(
            recipes, profile, request.meal_types, allergen_keys
        )
        allowed_slots = {
            slot
            for candidate in candidates.values()
            for slot in candidate.allowed_slots
        }
        if not set(request.meal_types) <= allowed_slots:
            raise HTTPException(
                422,
                INSUFFICIENT_ALLERGEN_COVERAGE
                if allergen_keys
                else "Not enough eligible saved recipes for the requested meal slots",
            )

        # Release the read snapshot before reserving a model attempt.
        await self.db.rollback()
        daily_targets = {
            "total_calories": profile.daily_calories_target,
            "total_protein_g": profile.daily_protein_target_g,
            "total_carbs_g": profile.daily_carbs_target_g,
            "total_fat_g": profile.daily_fat_target_g,
        }
        context_json = json.dumps(
            {
                **request.model_dump(mode="json"),
                "preferences": {
                    "goal": profile.goal,
                    "diet_type": profile.diet_type,
                    "preferred_meals_per_day": profile.preferred_meals_per_day,
                    "allergies": [],
                    "daily_targets": {
                        field.removeprefix("total_"): value
                        for field, value in daily_targets.items()
                    },
                },
                "candidates": [c.provider_context(n) for n, c in candidates.items()],
            },
            default=str,
            ensure_ascii=False,
        )

        reservation = None
        if idempotency_key is not None:
            reservation = PreviewReservation(
                user_id=user_id,
                key_hash=sha256(idempotency_key.encode()).hexdigest(),
                id=uuid.uuid4(),
            )
            # Candidate numbers can refer to different recipes in later snapshots.
            snapshot = [
                context_json,
                [str(candidate.recipe_id) for candidate in candidates.values()],
            ]
            if allergen_keys:
                snapshot.append(sorted(allergen_keys))
            input_hash = sha256(json.dumps(snapshot).encode()).hexdigest()
            async with self.db.begin():
                existing = await self.idempotency.claim(reservation, input_hash)
            if existing is not None:
                previous_hash, previous_preview = existing
                if previous_hash != input_hash:
                    raise HTTPException(
                        409,
                        "Idempotency-Key already used with different preview inputs",
                    )
                if previous_preview is None:
                    raise HTTPException(
                        409,
                        "AI meal plan preview is already in progress",
                        headers={"Retry-After": "1"},
                    )
                preview = AIMealPlanPreview.model_validate(previous_preview)
                if allergen_keys:
                    await self._validate_selected_allergens(
                        user_id, preview, profile, allergen_keys
                    )
                return preview

        try:
            preview = await self._generate_preview(
                user_id, request, candidates, profile, daily_targets, context_json
            )
            if allergen_keys:
                await self._validate_selected_allergens(
                    user_id, preview, profile, allergen_keys
                )
        except (HTTPException, SQLAlchemyError):
            if reservation is not None:
                try:
                    async with self.db.begin():
                        await self.idempotency.release(reservation)
                except SQLAlchemyError:
                    logger.warning(
                        "Could not release failed AI meal plan preview reservation"
                    )
            raise

        if reservation is not None:
            async with self.db.begin():
                stored = await self.idempotency.complete(
                    reservation, preview.model_dump(mode="json")
                )
            if not stored:
                raise HTTPException(409, "AI meal plan preview reservation expired")
        return preview

    async def _validate_selected_allergens(
        self,
        user_id: uuid.UUID,
        preview: AIMealPlanPreview,
        profile: UserNutritionProfileRead,
        allergen_keys: set[str],
    ) -> None:
        recipe_ids = {item.recipe_id for item in preview.items}
        async with self.db.begin():
            recipes = await self.recipes.list_for_plan_preview(
                user_id=user_id,
                limit=len(recipe_ids),
                recipe_ids=recipe_ids,
                include_allergen_verifications=True,
            )
            if len(recipes) != len(recipe_ids) or any(
                not self._matches_ingredient_preferences(recipe, profile, allergen_keys)
                for recipe in recipes
            ):
                raise HTTPException(422, INSUFFICIENT_ALLERGEN_COVERAGE)

    async def _generate_preview(
        self,
        user_id: uuid.UUID,
        request: AIMealPlanPreviewRequest,
        candidates: dict[int, Candidate],
        profile: UserNutritionProfileRead,
        daily_targets: dict[str, int | None],
        context_json: str,
    ) -> AIMealPlanPreview:
        settings = get_settings()
        loop = asyncio.get_running_loop()
        deadline = loop.time() + settings.ai_request_timeout_seconds
        can_retry = True
        while True:
            started = None
            usage = None
            outcome = "error"
            try:
                if loop.time() >= deadline:
                    raise TimeoutError
                async with asyncio.timeout_at(deadline):
                    async with self.db.begin():
                        retry_after = await self.rate_limits.reserve(
                            user_id=user_id,
                            limit=settings.ai_meal_plan_preview_rate_limit,
                            window_seconds=settings.ai_meal_plan_preview_rate_window_seconds,
                        )
                    if retry_after is not None:
                        raise HTTPException(
                            429,
                            "AI meal plan preview rate limit exceeded",
                            headers={"Retry-After": str(retry_after)},
                        )
                    if loop.time() >= deadline:
                        raise TimeoutError
                    started = monotonic()
                    usage = await self.provider.select_meals(context_json=context_json)
                selection = GeneratedMealPlanSelection.model_validate(usage.selection)
                preview = await self._build_preview(
                    request, selection, candidates, profile, daily_targets
                )
                outcome = "success"
                return preview
            except (ValidationError, MealPlanProviderInvalidOutput) as exc:
                outcome = "invalid_output"
                if can_retry and isinstance(exc, _MissingMealSlots):
                    context = json.loads(context_json)
                    context["missing_meal_types"] = exc.meal_types
                    context_json = json.dumps(context, ensure_ascii=False)
                    can_retry = False
                    continue
                raise HTTPException(
                    502, "AI provider returned an invalid meal plan"
                ) from exc
            except (TimeoutError, MealPlanProviderTimeout) as exc:
                outcome = "timeout"
                raise HTTPException(503, "AI meal plan preview timed out") from exc
            except MealPlanProviderUnavailable as exc:
                outcome = "unavailable"
                if not can_retry or not isinstance(exc, MealPlanProviderTransientError):
                    raise HTTPException(
                        503, "AI meal plan preview is temporarily unavailable"
                    ) from exc
                can_retry = False
            finally:
                if started is not None:
                    estimated_cost = usage.estimated_cost_usd if usage else None
                    logger.info(
                        "ai_meal_plan_preview model=%r outcome=%s latency_ms=%d "
                        "input_tokens=%s output_tokens=%s cost_usd=%s",
                        self.provider.model,
                        outcome,
                        round((monotonic() - started) * 1000),
                        usage.input_tokens if usage else None,
                        usage.output_tokens if usage else None,
                        format(estimated_cost, "f")
                        if estimated_cost is not None
                        else "unknown",
                    )

    def _build_candidates(
        self,
        recipes: list[Recipe],
        profile: UserNutritionProfileRead,
        slots: list[MealSlot],
        allergen_keys: set[str],
    ) -> dict[int, Candidate]:
        candidates = {}
        preferred_diet = (profile.diet_type or "").strip().casefold()
        liked = {name.strip().casefold() for name in profile.liked_ingredients}
        for recipe in recipes:
            if (
                preferred_diet not in ("", "balanced")
                and (recipe.diet_type or "").strip().casefold() != preferred_diet
            ):
                continue
            if not _recipe_has_complete_nutrition(recipe):
                continue
            if not self._matches_ingredient_preferences(recipe, profile, allergen_keys):
                continue
            allowed = tuple(
                slot
                for slot in slots
                if recipe.meal_type not in CANONICAL_SLOTS or slot == recipe.meal_type
            )
            if not allowed:
                continue
            candidates[len(candidates) + 1] = Candidate(
                recipe_id=recipe.id,
                servings=recipe.servings,
                allowed_slots=allowed,
                nutrition={field: getattr(recipe, field) for field in TOTALS},
                diet_type=recipe.diet_type,
                liked_ingredients=sum(
                    row.ingredient.name.strip().casefold() in liked
                    for row in recipe.recipe_ingredients
                ),
            )
        return candidates

    def _matches_ingredient_preferences(
        self,
        recipe: Recipe,
        profile: UserNutritionProfileRead,
        allergen_keys: set[str],
    ) -> bool:
        if allergen_keys and not _recipe_has_verified_allergen_coverage(
            recipe, allergen_keys
        ):
            return False
        return not self.personalization.should_exclude_recipe(
            recipe=recipe, nutrition_profile=profile
        )

    async def _build_preview(
        self,
        request: AIMealPlanPreviewRequest,
        selection: GeneratedMealPlanSelection,
        candidates: dict[int, Candidate],
        profile: UserNutritionProfileRead,
        daily_targets: dict[str, int | None],
    ) -> AIMealPlanPreview:
        by_slot = {item.meal_type: item for item in selection.items}
        if len(selection.items) != len(by_slot) or not by_slot.keys() <= set(
            request.meal_types
        ):
            raise MealPlanProviderInvalidOutput

        for item in selection.items:
            candidate = candidates.get(item.candidate_number)
            if candidate is None or item.meal_type not in candidate.allowed_slots:
                raise MealPlanProviderInvalidOutput

        missing_slots = [slot for slot in request.meal_types if slot not in by_slot]
        if missing_slots:
            raise _MissingMealSlots(missing_slots)
        items = [by_slot[slot] for slot in request.meal_types]

        targets = {
            field: value for field, value in daily_targets.items() if value is not None
        }
        if targets and len(items) == profile.preferred_meals_per_day:
            items = await run_in_threadpool(
                _fit_daily_targets, items, candidates, targets
            )

        totals = dict.fromkeys(TOTALS, Fraction(0))
        assignments = []
        for item in items:
            candidate = candidates[item.candidate_number]
            meal_nutrition = candidate.nutrition_for(item.serving_hundredths)
            for field, amount in meal_nutrition.items():
                totals[field] += amount
            assignments.append(
                AIMealPlanPreviewItem(
                    recipe_id=candidate.recipe_id,
                    planned_date=request.planned_date,
                    meal_type=item.meal_type,
                    planned_servings=Decimal(f"{item.serving_hundredths}e-2"),
                    nutrition=RecipeNutritionTotals(
                        **{
                            field: round_nutrition_hundredths(amount)
                            for field, amount in meal_nutrition.items()
                        }
                    ),
                )
            )
        nutrition = RecipeNutritionTotals(
            **{
                field: round_nutrition_hundredths(total)
                for field, total in totals.items()
            }
        )
        return AIMealPlanPreview(
            items=assignments,
            nutrition=nutrition,
            target_fit=_build_target_fit(
                nutrition, daily_targets, len(items), profile.preferred_meals_per_day
            ),
        )


def _build_target_fit(
    nutrition: RecipeNutritionTotals,
    daily_targets: dict[str, int | None],
    requested_meals: int,
    preferred_meals: int | None,
) -> AIMealPlanTargetFit:
    reason = None
    if not any(target is not None for target in daily_targets.values()):
        reason = "no_targets"
    elif preferred_meals is None:
        reason = "unknown_meal_count"
    elif requested_meals != preferred_meals:
        reason = "partial_day"

    metrics = {}
    for field in TOTALS:
        target = daily_targets[field]
        actual = getattr(nutrition, field)
        delta = Fraction(actual) - target if target is not None else None
        percent = delta * 100 / target if target is not None else None
        metrics[field] = AIMealPlanTargetFitMetric(
            target=target,
            actual=actual,
            delta=round_nutrition_hundredths(delta) if delta is not None else None,
            delta_percent=round_nutrition_hundredths(percent)
            if percent is not None
            else None,
            within_tolerance=abs(percent) <= 10
            if reason is None and percent is not None
            else None,
        )

    status = "not_evaluated"
    if reason is None:
        status = (
            "outside_tolerance"
            if any(metric.within_tolerance is False for metric in metrics.values())
            else "within_tolerance"
        )
    return AIMealPlanTargetFit(
        status=status,
        reason=reason,
        metrics=AIMealPlanTargetFitMetrics(**metrics),
    )


@dataclass(frozen=True)
class _PortionOption:
    item: GeneratedMealSlot
    relative_nutrition_units: tuple[int, ...]


def _fit_daily_targets(
    items: list[GeneratedMealSlot],
    candidates: dict[int, Candidate],
    targets: dict[str, int],
) -> list[GeneratedMealSlot]:
    relative_per_hundredth = {}
    for number, candidate in candidates.items():
        nutrition = candidate.nutrition_for(1)
        relative_per_hundredth[number] = tuple(
            nutrition[field] / target for field, target in targets.items()
        )

    # A common denominator keeps scoring exact with integer sums.
    target_units = lcm(
        *(
            amount.denominator
            for nutrition in relative_per_hundredth.values()
            for amount in nutrition
        )
    )
    units_per_hundredth = {
        number: tuple(
            amount.numerator * (target_units // amount.denominator)
            for amount in nutrition
        )
        for number, nutrition in relative_per_hundredth.items()
    }
    options_by_slot = [
        [
            _PortionOption(
                item=option,
                relative_nutrition_units=tuple(
                    units * option.serving_hundredths
                    for units in units_per_hundredth[option.candidate_number]
                ),
            )
            for option in _portion_options(item, candidates)
        ]
        for item in items
    ]

    def score(plan: tuple[_PortionOption, ...]) -> tuple[int, int, int]:
        deviations = [
            abs(sum(values) - target_units)
            for values in zip(
                *(option.relative_nutrition_units for option in plan), strict=True
            )
        ]
        liked = sum(
            candidates[option.item.candidate_number].liked_ingredients
            for option in plan
        )
        return max(deviations), sum(deviations), -liked

    best = min(product(*options_by_slot), key=score)
    return [option.item for option in best]


def _portion_options(
    item: GeneratedMealSlot, candidates: dict[int, Candidate]
) -> list[GeneratedMealSlot]:
    alternatives = (
        number
        for number, candidate in candidates.items()
        if number != item.candidate_number and item.meal_type in candidate.allowed_slots
    )
    # Try one alternative per slot, preferring liked ingredients and then recency.
    alternative = max(
        alternatives,
        key=lambda number: candidates[number].liked_ingredients,
        default=None,
    )
    # First in the search so the original plan wins a complete tie.
    options = [item]
    for number in (item.candidate_number, alternative):
        if number is None:
            continue
        for serving_hundredths in TRIAL_SERVING_HUNDREDTHS:
            if (number, serving_hundredths) == (
                item.candidate_number,
                item.serving_hundredths,
            ):
                continue
            options.append(
                GeneratedMealSlot(
                    meal_type=item.meal_type,
                    candidate_number=number,
                    serving_hundredths=serving_hundredths,
                )
            )
    return options


def _recipe_has_complete_nutrition(recipe: Recipe) -> bool:
    def nonnegative(value: Decimal | None) -> bool:
        return value is not None and value.is_finite() and value >= 0

    if not recipe.recipe_ingredients or not 1 <= recipe.servings <= 12:
        return False
    if not all(nonnegative(getattr(recipe, field)) for field in TOTALS):
        return False
    for row in recipe.recipe_ingredients:
        if row.ingredient is None:
            return False
        value = row.ingredient.nutrition_value
        if (
            not nonnegative(row.quantity_g)
            or row.quantity_g == 0
            or value is None
            or not nonnegative(value.portion_g)
            or value.portion_g == 0
            or not all(nonnegative(getattr(value, field)) for field in NUTRIENTS)
        ):
            return False
    return True


def _recipe_has_verified_allergen_coverage(
    recipe: Recipe, allergen_keys: set[str]
) -> bool:
    return bool(recipe.recipe_ingredients) and all(
        row.ingredient is not None
        and allergen_keys
        <= {
            evidence.allergen_key
            for evidence in row.ingredient.allergen_verifications
            if evidence.status == "absent"
        }
        for row in recipe.recipe_ingredients
    )
