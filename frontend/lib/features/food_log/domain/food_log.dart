import '../../meal_plan/domain/meal_plan_nutrition.dart';

class FoodLogEntry {
  const FoodLogEntry({
    required this.id,
    required this.title,
    required this.consumedAt,
    required this.servings,
    required this.nutrition,
  });

  factory FoodLogEntry.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid food log entry');
    }
    final id = value['id'];
    final title = value['title'];
    final time = value['consumed_at'];
    final servingCount = value['servings'];
    final consumedAt = time is String ? DateTime.tryParse(time) : null;
    final servings = servingCount is String
        ? double.tryParse(servingCount)
        : null;
    if (id is! String ||
        id.isEmpty ||
        title is! String ||
        title.trim().isEmpty ||
        consumedAt == null ||
        !consumedAt.isUtc ||
        servings == null ||
        !servings.isFinite ||
        servings < 0.01 ||
        servings > 12) {
      throw const FormatException('Invalid food log entry fields');
    }
    return FoodLogEntry(
      id: id,
      title: title,
      consumedAt: consumedAt,
      servings: servings,
      nutrition: MealPlanNutrition.fromJson(value['nutrition']),
    );
  }

  final String id;
  final String title;
  final DateTime consumedAt;
  final double servings;
  final MealPlanNutrition nutrition;
}

class FoodLogDay {
  const FoodLogDay({required this.entries, required this.nutrition});

  factory FoodLogDay.fromJson(Object? value) {
    if (value is! Map<String, dynamic> || value['entries'] is! List) {
      throw const FormatException('Invalid food log day');
    }
    final entries = value['entries'] as List;
    return FoodLogDay(
      entries: List.unmodifiable(entries.map(FoodLogEntry.fromJson)),
      nutrition: MealPlanNutrition.fromJson(value['nutrition']),
    );
  }

  final List<FoodLogEntry> entries;
  final MealPlanNutrition nutrition;
}

enum FoodLogFailure implements Exception {
  connection,
  sessionExpired,
  unavailable,
  conflict,
  incompleteNutrition,
  validation,
  rateLimited,
  unexpected,
}
