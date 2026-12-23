import 'package:mealio/features/food_log/domain/food_log.dart';
import 'package:mealio/features/food_log/presentation/food_log_day_provider.dart';
import 'package:mealio/features/home/presentation/day_data.dart';
import 'package:mealio/features/meal_plan/domain/meal_plan_nutrition.dart';
import 'package:mealio/features/nutrition/domain/nutrition_preferences.dart';

/// Auth flows that reach a verified home should not start real network reads.
/// Tests for the dashboard itself supply separate plan, target and log fakes.
final emptyDashboard = [
  dayPlanProvider.overrideWith((ref, day) async => null),
  dayTargetsProvider.overrideWith(
    (ref, lifetime) async => const NutritionTargets(),
  ),
  foodLogDayProvider.overrideWith(
    (ref, day) async => const FoodLogDay(
      entries: [],
      nutrition: MealPlanNutrition(
        calories: 0,
        proteinG: 0,
        carbsG: 0,
        fatG: 0,
      ),
    ),
  ),
];
