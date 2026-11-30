import 'dart:convert';

class PlannedMeal {
  const PlannedMeal({
    required this.date,
    required this.mealType,
    required this.recipeId,
    required this.servings,
  });

  factory PlannedMeal.fromJson(Object? json) {
    final object = _object(json);
    final rawServings = object['planned_servings'];
    final servings = rawServings == null ? null : _decimal(rawServings);
    if (servings != null && (servings < 0.01 || servings > 12)) {
      throw const FormatException('Invalid planned servings');
    }
    return PlannedMeal(
      date: _date(object['planned_date']),
      mealType: _text(object['meal_type']),
      recipeId: _text(object['recipe_id']),
      servings: servings,
    );
  }

  final DateTime date;
  final String mealType;
  final String recipeId;
  final double? servings;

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
  });

  factory SavedMealPlan.fromJson(Object? json) {
    final object = _object(json);
    final items = object['items'];
    if (items is! List) throw const FormatException('Invalid saved meals');
    final start = _date(object['start_date']);
    final end = object['end_date'] == null ? null : _date(object['end_date']);
    if (end != null && end.isBefore(start)) {
      throw const FormatException('Invalid saved plan dates');
    }
    return SavedMealPlan(
      id: _text(object['id']),
      title: _text(object['title']),
      startDate: start,
      endDate: end,
      meals: List.unmodifiable(items.map(PlannedMeal.fromJson)),
    );
  }

  final String id;
  final String title;
  final DateTime startDate;
  final DateTime? endDate;
  final List<PlannedMeal> meals;
}

class MealPlanDailyNutrition {
  const MealPlanDailyNutrition({
    required this.date,
    required this.calories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
  });

  factory MealPlanDailyNutrition.fromJson(Object? json) {
    final object = _object(json);
    return MealPlanDailyNutrition(
      date: _date(object['date']),
      calories: _decimal(object['total_calories']),
      proteinG: _decimal(object['total_protein_g']),
      carbsG: _decimal(object['total_carbs_g']),
      fatG: _decimal(object['total_fat_g']),
    );
  }

  final DateTime date;
  final double calories;
  final double proteinG;
  final double carbsG;
  final double fatG;
}

enum SavedMealPlanFailure implements Exception {
  unavailable,
  connection,
  rateLimited,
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

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('Invalid meal plan object');
  }
  return value;
}
