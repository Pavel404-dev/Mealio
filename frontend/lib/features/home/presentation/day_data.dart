import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../food_log/domain/food_log.dart';
import '../../food_log/presentation/food_log_day_provider.dart';
import '../../meal_plan/data/saved_meal_plan_repository.dart';
import '../../meal_plan/domain/saved_meal_plan.dart';
import '../../nutrition/data/nutrition_repository.dart';
import '../../nutrition/domain/nutrition_preferences.dart';
import '../../recipes/data/recipe_repository.dart';
import '../../recipes/domain/recipe.dart';
import '../../recipes/domain/recipe_failure.dart';
import '../../starter/domain/starter_recipe.dart';
import 'day_preferences.dart';

int _slotOrder(String slot) {
  final order = defaultMealTimes[slot];
  return order ?? 24 * 60;
}

/// The calendar day is local. API dates are UTC midnight encodings of a
/// calendar date, not instants that should be shifted to the device zone.
final dayPlanProvider = FutureProvider.autoDispose
    .family<DayPlan?, FoodLogDayRequest>((ref, request) async {
      final token = CancelToken();
      ref.onDispose(token.cancel);
      final recipes = ref.watch(recipeRepositoryProvider);
      final plan = await ref
          .watch(savedMealPlanRepositoryProvider)
          .forDay(
            date: request.date,
            lifetime: request.lifetime,
            cancelToken: token,
          );
      if (plan == null || token.isCancelled) return null;
      final slots =
          plan.meals
              .where((meal) => DateUtils.isSameDay(meal.date, request.date))
              .toList()
            ..sort(
              (a, b) =>
                  _slotOrder(a.mealType).compareTo(_slotOrder(b.mealType)),
            );
      if (slots.isEmpty) return null;
      final details = <String, Recipe>{};
      // Older plans can have more than the four standard slots.
      final ids = slots.map((m) => m.recipeId).toSet().toList();
      for (var start = 0; start < ids.length; start += 4) {
        if (token.isCancelled) return null;
        await Future.wait(
          ids.skip(start).take(4).map((id) async {
            try {
              details[id] = await recipes.getRecipe(
                recipeId: id,
                lifetime: request.lifetime,
                cancelToken: token,
              );
            } on RecipeFailure catch (failure) {
              // A deleted recipe must not hide the rest of the user's day.
              if (failure.type != RecipeFailureType.unavailable) rethrow;
            }
          }),
        );
      }
      return DayPlan(
        id: plan.id,
        meals: [
          for (final meal in slots)
            DayDish.saved(meal: meal, recipe: details[meal.recipeId]),
        ],
      );
    }, retry: (_, _) => null);

final dayTargetsProvider = FutureProvider.autoDispose
    .family<NutritionTargets, int>((ref, lifetime) async {
      final profile = await ref
          .watch(nutritionRepositoryProvider)
          .load(lifetime: lifetime);
      return profile.targets;
    }, retry: (_, _) => null);

class DayPlan {
  const DayPlan({required this.id, required this.meals});
  final String id;
  final List<DayDish> meals;
  int get logged => meals.where((dish) => dish.logged).length;
  bool get complete => meals.isNotEmpty && logged == meals.length;
  DayPlan withDiary(FoodLogDay? diary) {
    if (diary == null || diary.entries.isEmpty) return this;
    final entries = {for (final entry in diary.entries) entry.id: entry};
    return DayPlan(
      id: id,
      meals: [
        for (final dish in meals)
          if (dish.meal case final meal?)
            DayDish.saved(
              recipe: dish.recipe,
              meal: meal,
              entry: entries[meal.foodLogEntryId],
            )
          else
            dish,
      ],
    );
  }

  int get next {
    final index = meals.indexWhere((dish) => !dish.logged);
    return index < 0 ? meals.length - 1 : index;
  }
}

/// Suggestions have no backend recipe ID. They never enter plan mutations
/// and never contribute to diary totals.
class DayDish {
  DayDish.saved({required PlannedMeal meal, required this.recipe, this.entry})
    : meal = meal,
      slot = meal.mealType,
      idea = null;
  const DayDish.idea(this.slot, StarterRecipe recipe)
    : idea = recipe,
      entry = null,
      recipe = null,
      meal = null;

  static const suggestions = [
    DayDish.idea('breakfast', StarterRecipe.toast),
    DayDish.idea('lunch', StarterRecipe.greens),
    DayDish.idea('snack', StarterRecipe.yogurtBowl),
    DayDish.idea('dinner', StarterRecipe.salmonBowl),
  ];
  final String slot;
  final StarterRecipe? idea;
  final PlannedMeal? meal;
  final FoodLogEntry? entry;
  final Recipe? recipe;
  bool get logged => meal?.foodLogEntryId != null;
  String get reference =>
      idea != null ? 'idea:${idea!.name}' : 'recipe:${meal!.recipeId}';
  String get location => idea != null
      ? '/ideas/cook/${idea!.name}'
      : '/recipes/${Uri.encodeComponent(meal!.recipeId)}';
  int? get minutes => idea?.minutes ?? recipe?.prepTimeMinutes;
}
