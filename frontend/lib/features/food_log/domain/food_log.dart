import '../../meal_plan/domain/meal_plan_nutrition.dart';

enum FoodLogSource { recipe, ingredient }

class FoodLogEntry {
  const FoodLogEntry({
    required this.id,
    required this.title,
    required this.consumedAt,
    required this.nutrition,
    this.source = FoodLogSource.recipe,
    this.servings,
    this.quantityG,
  });

  factory FoodLogEntry.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid food log entry');
    }
    final id = value['id'];
    final title = value['title'];
    final time = value['consumed_at'];
    final source = switch (value['source']) {
      null || 'recipe' => FoodLogSource.recipe,
      'ingredient' => FoodLogSource.ingredient,
      _ => throw const FormatException('Unknown food log source'),
    };
    final inGrams = source == FoodLogSource.ingredient;
    final rawAmount = value[inGrams ? 'quantity_g' : 'servings'];
    final consumedAt = time is String ? DateTime.tryParse(time) : null;
    final amount = rawAmount is String ? double.tryParse(rawAmount) : null;
    if (id is! String ||
        id.isEmpty ||
        title is! String ||
        title.trim().isEmpty ||
        consumedAt == null ||
        !consumedAt.isUtc ||
        amount == null ||
        !amount.isFinite ||
        amount < 0.01 ||
        amount > (inGrams ? 99999999.99 : 12)) {
      throw const FormatException('Invalid food log entry fields');
    }
    return FoodLogEntry(
      id: id,
      title: title,
      consumedAt: consumedAt,
      source: source,
      servings: inGrams ? null : amount,
      quantityG: inGrams ? amount : null,
      nutrition: MealPlanNutrition.fromJson(value['nutrition']),
    );
  }

  final String id;
  final String title;
  final DateTime consumedAt;
  final FoodLogSource source;
  final double? servings;
  final double? quantityG;
  bool get inGrams => source == FoodLogSource.ingredient;
  double get amount => inGrams ? quantityG! : servings!;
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
  incompleteIngredientNutrition,
  validation,
  rateLimited,
  unexpected,
}
