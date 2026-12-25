import 'meal_plan_preview.dart';

enum MealPlanPreviewFailureType {
  authentication,
  noEligibleRecipes,
  insufficientAllergenCoverage,
  dietMismatch,
  excludedIngredients,
  invalidParameters,
  inProgress,
  inputsChanged,
  rateLimited,
  providerUnavailable,
  connection,
  unexpected,
}

class MealPlanPreviewFailure implements Exception {
  const MealPlanPreviewFailure(this.type, {this.missingSlots = const []});

  final MealPlanPreviewFailureType type;
  final List<MealPlanSlot> missingSlots;
}
