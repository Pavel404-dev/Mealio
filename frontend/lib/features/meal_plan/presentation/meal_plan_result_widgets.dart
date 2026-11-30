import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../recipes/presentation/recipe_localization.dart';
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
      SavedMealPlanFailure.connection => context.l10n.connectionError,
      SavedMealPlanFailure.rateLimited => context.l10n.rateLimited,
      _ => context.l10n.unexpectedError,
    };

class MealPlanNutritionCard extends StatelessWidget {
  const MealPlanNutritionCard({
    super.key,
    required this.calories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
    this.targetFit,
  });

  final double calories;
  final double proteinG;
  final double carbsG;
  final double fatG;
  final String? targetFit;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    String number(double value) => formatRecipeNumber(context, value);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.mealPlanDailyTotals,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(l10n.recipeCalories(number(calories))),
            Text(l10n.recipeProtein(number(proteinG))),
            Text(l10n.recipeCarbs(number(carbsG))),
            Text(l10n.recipeFat(number(fatG))),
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
