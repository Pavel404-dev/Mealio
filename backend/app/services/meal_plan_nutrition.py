from decimal import Decimal
from fractions import Fraction

from app.models.recipe import Recipe
from app.schemas.recipe import RecipeNutritionTotals
from app.schemas.user_nutrition_profile import UserNutritionProfileRead
from app.services.gram_nutrition import TOTALS, round_nutrition_hundredths


def recipe_totals_for_servings(
    recipe: Recipe, planned_servings: Decimal | None
) -> dict[str, Fraction]:
    multiplier = (
        Fraction(planned_servings) / recipe.servings
        if planned_servings is not None
        else Fraction(1)
    )
    return {
        field: Fraction(getattr(recipe, field) or 0) * multiplier for field in TOTALS
    }


def rounded_nutrition(amounts: dict[str, Fraction]) -> RecipeNutritionTotals:
    return RecipeNutritionTotals(
        **{
            field: round_nutrition_hundredths(amount)
            for field, amount in amounts.items()
        }
    )


def daily_nutrition_targets(profile: UserNutritionProfileRead) -> dict[str, int | None]:
    return {
        "total_calories": profile.daily_calories_target,
        "total_protein_g": profile.daily_protein_target_g,
        "total_carbs_g": profile.daily_carbs_target_g,
        "total_fat_g": profile.daily_fat_target_g,
    }
