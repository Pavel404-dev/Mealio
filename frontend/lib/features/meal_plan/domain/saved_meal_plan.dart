import 'dart:convert';

import 'meal_plan_nutrition.dart';

class PlannedMeal {
  const PlannedMeal({
    required this.date,
    required this.mealType,
    required this.recipeId,
    required this.servings,
    this.id,
    this.foodLogEntryId,
    this.nutrition,
  });

  factory PlannedMeal.fromJson(Object? json) {
    final object = _object(json);
    final rawServings = object['planned_servings'];
    final servings = rawServings == null ? null : _servings(rawServings);
    final nutrition = object['nutrition'];
    return PlannedMeal(
      id: object['id'] == null ? null : _text(object['id']),
      foodLogEntryId: object['food_log_entry_id'] == null
          ? null
          : _text(object['food_log_entry_id']),
      date: _date(object['planned_date']),
      mealType: _text(object['meal_type']),
      recipeId: _text(object['recipe_id']),
      servings: servings,
      nutrition: nutrition == null
          ? null
          : MealPlanNutrition.fromJson(nutrition),
    );
  }

  final String? id;
  final String? foodLogEntryId;
  final DateTime date;
  final String mealType;
  final String recipeId;
  final double? servings;
  final MealPlanNutrition? nutrition;

  Map<String, Object> toJson() => {
    'planned_date': _dateString(date),
    'meal_type': mealType,
    'recipe_id': recipeId,
    if (servings != null) 'planned_servings': servings!.toStringAsFixed(2),
  };
}

class MealPlanSaveRequest {
  MealPlanSaveRequest({
    required this.title,
    required Iterable<PlannedMeal> meals,
  }) : meals = List.unmodifiable(
         meals.toList()..sort((first, second) {
           final byDate = first.date.compareTo(second.date);
           return byDate != 0
               ? byDate
               : first.mealType.compareTo(second.mealType);
         }),
       ) {
    if (this.meals.isEmpty) throw ArgumentError('A saved plan needs meals');
  }

  final String title;
  final List<PlannedMeal> meals;

  Map<String, Object> toJson() => {
    'title': title,
    'start_date': _dateString(meals.first.date),
    'end_date': _dateString(meals.last.date),
    'items': meals.map((meal) => meal.toJson()).toList(),
  };

  String get fingerprint => jsonEncode(toJson());
}

class SavedMealPlan {
  const SavedMealPlan({
    required this.id,
    required this.title,
    required this.startDate,
    required this.endDate,
    required this.meals,
    this.dailyNutrition,
  });

  factory SavedMealPlan.fromJson(Object? json) {
    final object = _object(json);
    final items = object['items'];
    if (items is! List) throw const FormatException('Invalid saved meals');
    final start = _date(object['start_date']);
    final end = object['end_date'] == null ? null : _date(object['end_date']);
    final dailyNutrition = object['daily_nutrition'];
    if (end != null && end.isBefore(start)) {
      throw const FormatException('Invalid saved plan dates');
    }
    return SavedMealPlan(
      id: _text(object['id']),
      title: _text(object['title']),
      startDate: start,
      endDate: end,
      meals: List.unmodifiable(items.map(PlannedMeal.fromJson)),
      dailyNutrition: dailyNutrition == null
          ? null
          : parseMealPlanDailyNutrition(dailyNutrition),
    );
  }

  final String id;
  final String title;
  final DateTime startDate;
  final DateTime? endDate;
  final List<PlannedMeal> meals;
  final Map<DateTime, MealPlanNutrition>? dailyNutrition;
}

class MealReplacementPreview {
  const MealReplacementPreview._({
    required this.id,
    required this.recipeId,
    required this.recipeTitle,
    required this.servings,
    required this.nutrition,
    required this.projectedDailyNutrition,
  });

  factory MealReplacementPreview.fromJson(Object? json, PlannedMeal original) {
    final object = _object(json);
    final id = _text(object['preview_id']);
    final recipeId = _text(object['recipe_id']);
    if (original.id == null ||
        !_previewIdPattern.hasMatch(id) ||
        object['item_id'] != original.id ||
        _date(object['planned_date']) != original.date ||
        object['meal_type'] != original.mealType ||
        recipeId == original.recipeId) {
      throw const FormatException('Mismatched replacement preview');
    }
    return MealReplacementPreview._(
      id: id,
      recipeId: recipeId,
      recipeTitle: _text(object['recipe_title']),
      servings: _servings(object['planned_servings']),
      nutrition: MealPlanNutrition.fromJson(object['nutrition']),
      projectedDailyNutrition: MealPlanNutrition.fromJson(
        object['projected_daily_nutrition'],
      ),
    );
  }

  static final _previewIdPattern = RegExp(r'^[0-9a-f]{64}$');

  final String id;
  final String recipeId;
  final String recipeTitle;
  final double servings;
  final MealPlanNutrition nutrition;
  final MealPlanNutrition projectedDailyNutrition;
}

Map<DateTime, MealPlanNutrition> parseMealPlanDailyNutrition(Object? json) {
  if (json is! List) {
    throw const FormatException('Invalid daily nutrition');
  }
  return Map.unmodifiable({
    for (final day in json.map(_object))
      _date(day['date']): MealPlanNutrition.fromJson(day),
  });
}

enum SavedMealPlanFailure implements Exception {
  unavailable,
  connection,
  rateLimited,
  ineligibleReplacement,
  noReplacement,
  replacementChanged,
  mealChanged,
  incompleteNutrition,
  invalidLog,
  unexpected,
}

String _dateString(DateTime value) => value.toIso8601String().split('T').first;

DateTime _date(Object? value) {
  final text = _text(value);
  final date = DateTime.tryParse('${text}T00:00:00Z');
  if (date == null ||
      date.year < 1 ||
      date.year > 9999 ||
      _dateString(date) != text) {
    throw const FormatException('Invalid meal plan date');
  }
  return date;
}

String _text(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Invalid meal plan text');
  }
  return value;
}

double _decimal(Object? value) {
  final number = switch (value) {
    String() => double.tryParse(value),
    num() => value.toDouble(),
    _ => null,
  };
  if (number == null || !number.isFinite || number < 0) {
    throw const FormatException('Invalid meal plan amount');
  }
  return number;
}

double _servings(Object? value) {
  final servings = _decimal(value);
  if (servings < 0.01 || servings > 12) {
    throw const FormatException('Invalid planned servings');
  }
  return servings;
}

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('Invalid meal plan object');
  }
  return value;
}
