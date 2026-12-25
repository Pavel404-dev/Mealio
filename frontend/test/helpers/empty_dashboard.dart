import 'package:mealio/features/food_log/domain/food_log.dart';
import 'package:mealio/features/food_log/presentation/food_log_day_provider.dart';
import 'package:mealio/features/home/presentation/day_data.dart';
import 'package:mealio/features/meal_plan/domain/meal_plan_nutrition.dart';
import 'package:mealio/features/nutrition/domain/nutrition_preferences.dart';
import 'package:mealio/features/nutrition/presentation/meal_profile_provider.dart';

MealProfile mealProfile({
  NutritionTargets targets = const NutritionTargets(),
  List<String> allergies = const [],
  List<String> dislikes = const [],
  String? diet,
}) => (
  targets: targets,
  preferences: NutritionPreferences(
    allergies: allergies,
    dislikes: dislikes,
    likes: const [],
    diet: diet,
    cookingTime: null,
    budget: null,
  ),
);

/// Auth flows that reach a verified home should not start real network reads.
/// Tests for the dashboard itself supply separate plan, target and log fakes.
final emptyDashboard = [
  ...emptyDay,
  mealProfileProvider.overrideWith((ref) async => mealProfile()),
];

final emptyDay = [
  dayPlanProvider.overrideWith((ref, day) async => null),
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
