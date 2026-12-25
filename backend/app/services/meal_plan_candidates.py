import uuid
from dataclasses import dataclass
from decimal import Decimal
from enum import StrEnum
from fractions import Fraction
from typing import get_args

from app.models.recipe import Recipe
from app.schemas.meal_plan_v2 import MealSlot
from app.schemas.user_nutrition_profile import UserNutritionProfileRead
from app.services.gram_nutrition import NUTRIENTS, TOTALS
from app.services.recipe_suggestion_personalization import (
    RecipeSuggestionPersonalization,
)

CANONICAL_SLOTS = get_args(MealSlot)
TRIAL_SERVING_HUNDREDTHS = (75, 100, 125, 150)


@dataclass(frozen=True)
class MealPlanCandidate:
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


def profile_allergen_keys(profile: UserNutritionProfileRead) -> set[str]:
    return {key for value in profile.allergies if (key := value.strip().casefold())}


class SuggestionBlock(StrEnum):
    NO_RECIPES = "no_eligible_recipes"
    ALLERGENS = "insufficient_allergen_coverage"
    EXCLUDED = "excluded_ingredients"
    DIET = "diet_mismatch"


@dataclass(frozen=True)
class CandidateAssessment:
    candidates: dict[int, MealPlanCandidate]
    missing_slots: tuple[MealSlot, ...]
    reason: SuggestionBlock | None


def build_meal_plan_candidates(
    recipes: list[Recipe],
    profile: UserNutritionProfileRead,
    slots: list[MealSlot],
    allergen_keys: set[str],
) -> dict[int, MealPlanCandidate]:
    return assess_meal_plan_candidates(
        recipes, profile, slots, allergen_keys
    ).candidates


def assess_meal_plan_candidates(
    recipes: list[Recipe],
    profile: UserNutritionProfileRead,
    slots: list[MealSlot],
    allergen_keys: set[str],
) -> CandidateAssessment:
    candidates: dict[int, MealPlanCandidate] = {}
    blocked: dict[SuggestionBlock, set[MealSlot]] = {
        SuggestionBlock.ALLERGENS: set(),
        SuggestionBlock.EXCLUDED: set(),
        SuggestionBlock.DIET: set(),
    }
    covered: set[MealSlot] = set()
    preferred_diet = (profile.diet_type or "").strip().casefold()
    liked = {name.strip().casefold() for name in profile.liked_ingredients}
    for recipe in recipes:
        allowed = tuple(
            slot
            for slot in slots
            if recipe.meal_type not in CANONICAL_SLOTS or slot == recipe.meal_type
        )
        if not allowed or not _has_complete_nutrition(recipe):
            continue
        reason = ingredient_block(recipe, profile, allergen_keys)
        if (
            reason is None
            and preferred_diet not in ("", "balanced")
            and (recipe.diet_type or "").strip().casefold() != preferred_diet
        ):
            reason = SuggestionBlock.DIET
        if reason is not None:
            blocked[reason].update(allowed)
            continue
        covered.update(allowed)
        candidates[len(candidates) + 1] = MealPlanCandidate(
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
    missing = tuple(slot for slot in slots if slot not in covered)
    if not missing:
        return CandidateAssessment(candidates, (), None)
    # A rejected recipe in an already filled slot cannot explain a missing meal.
    reason = next(
        (
            block
            for block, rejected in blocked.items()
            if not rejected.isdisjoint(missing)
        ),
        SuggestionBlock.NO_RECIPES,
    )
    return CandidateAssessment(candidates, missing, reason)


def ingredient_block(
    recipe: Recipe,
    profile: UserNutritionProfileRead,
    allergen_keys: set[str],
) -> SuggestionBlock | None:
    if allergen_keys:
        if not recipe.recipe_ingredients:
            return SuggestionBlock.ALLERGENS
        incomplete = False
        for row in recipe.recipe_ingredients:
            if row.ingredient is None:
                return SuggestionBlock.ALLERGENS
            verified = set()
            for evidence in row.ingredient.allergen_verifications:
                if evidence.allergen_key in allergen_keys:
                    if evidence.status != "absent":
                        return SuggestionBlock.EXCLUDED
                    verified.add(evidence.allergen_key)
            if not allergen_keys <= verified:
                incomplete = True
        if incomplete:
            return SuggestionBlock.ALLERGENS
    if RecipeSuggestionPersonalization().should_exclude_recipe(
        recipe=recipe, nutrition_profile=profile
    ):
        return SuggestionBlock.EXCLUDED
    return None


def _has_complete_nutrition(recipe: Recipe) -> bool:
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
