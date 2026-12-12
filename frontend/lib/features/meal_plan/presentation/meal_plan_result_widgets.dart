import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../domain/meal_plan_nutrition.dart';
import '../domain/saved_meal_plan.dart';

String mealPlanSlotLabel(BuildContext context, String mealType) =>
    switch (mealType) {
      'breakfast' => context.l10n.mealPlanBreakfast,
      'lunch' => context.l10n.mealPlanLunch,
      'dinner' => context.l10n.mealPlanDinner,
      'snack' => context.l10n.mealPlanSnack,
      _ => mealType,
    };

String savedPlanFailureMessage(BuildContext context, Object failure) =>
    switch (failure) {
      SavedMealPlanFailure.unavailable => context.l10n.mealPlanSavedUnavailable,
      SavedMealPlanFailure.mealChanged => context.l10n.mealPlanMealChanged,
      SavedMealPlanFailure.incompleteNutrition =>
        context.l10n.foodLogIncompleteNutrition,
      SavedMealPlanFailure.invalidLog => context.l10n.mealPlanInvalidLog,
      SavedMealPlanFailure.connection => context.l10n.connectionError,
      SavedMealPlanFailure.rateLimited => context.l10n.rateLimited,
      SavedMealPlanFailure.ineligibleReplacement =>
        context.l10n.mealPlanReplacementIneligible,
      SavedMealPlanFailure.noReplacement => context.l10n.mealPlanNoReplacement,
      SavedMealPlanFailure.replacementChanged =>
        context.l10n.mealPlanReplacementChanged,
      _ => context.l10n.unexpectedError,
    };

class MealPlanNutritionCard extends StatelessWidget {
  const MealPlanNutritionCard({
    super.key,
    required this.nutrition,
    this.targetFit,
    this.title,
    this.color,
  });

  final MealPlanNutrition nutrition;
  final String? targetFit;
  final String? title;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Card(
      color: color,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title ?? l10n.mealPlanDailyTotals,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ..._nutritionLabels(context, nutrition),
            if (targetFit case final fit?) ...[
              const SizedBox(height: 8),
              Text(fit),
            ],
          ],
        ),
      ),
    );
  }
}

class MealPlanItemNutrition extends StatelessWidget {
  const MealPlanItemNutrition({super.key, required this.nutrition});

  final MealPlanNutrition nutrition;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Wrap(
      spacing: 12,
      runSpacing: 4,
      children: _nutritionLabels(context, nutrition),
    ),
  );
}

List<Widget> _nutritionLabels(
  BuildContext context,
  MealPlanNutrition nutrition,
) {
  final l10n = context.l10n;
  String number(double value) => formatRecipeNumber(context, value);
  return [
    Text(l10n.recipeCalories(number(nutrition.calories))),
    Text(l10n.recipeProtein(number(nutrition.proteinG))),
    Text(l10n.recipeCarbs(number(nutrition.carbsG))),
    Text(l10n.recipeFat(number(nutrition.fatG))),
  ];
}
