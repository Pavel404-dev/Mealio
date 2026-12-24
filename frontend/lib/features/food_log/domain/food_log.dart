import '../../meal_plan/domain/meal_plan_nutrition.dart';

enum FoodLogSource { recipe, ingredient, meal }

const foodLogMealMinIngredients = 2;
const foodLogMealMaxIngredients = 20;

typedef FoodLogIngredientAmount = ({String ingredientId, String quantityG});

class FoodLogMealIngredient {
  const FoodLogMealIngredient({
    required this.id,
    required this.title,
    required this.quantityG,
  });

  factory FoodLogMealIngredient.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid meal ingredient');
    }
    final id = value['ingredient_id'];
    final title = value['title'];
    final quantity = _parseAmount(value['quantity_g'], max: 99999999.99);
    if (id is! String ||
        id.isEmpty ||
        title is! String ||
        title.trim().isEmpty) {
      throw const FormatException('Invalid meal ingredient fields');
    }
    return FoodLogMealIngredient(id: id, title: title, quantityG: quantity);
  }

  final String id;
  final String title;
  final double quantityG;
}

double _parseAmount(Object? value, {required double max}) {
  final amount = value is String ? double.tryParse(value) : null;
  if (amount == null || !amount.isFinite || amount < 0.01 || amount > max) {
    throw const FormatException('Invalid food log amount');
  }
  return amount;
}

class FoodLogEntry {
  const FoodLogEntry({
    required this.id,
    required this.title,
    required this.consumedAt,
    required this.nutrition,
    this.source = FoodLogSource.recipe,
    this.ingredientId,
    this.servings,
    this.quantityG,
    this.ingredients = const [],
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
      'meal' => FoodLogSource.meal,
      _ => throw const FormatException('Unknown food log source'),
    };
    final consumedAt = time is String ? DateTime.tryParse(time) : null;
    if (id is! String ||
        id.isEmpty ||
        title is! String ||
        title.trim().isEmpty ||
        consumedAt == null ||
        !consumedAt.isUtc) {
      throw const FormatException('Invalid food log entry fields');
    }
    final nutrition = MealPlanNutrition.fromJson(value['nutrition']);
    if (source == FoodLogSource.meal) {
      final items = value['ingredients'];
      if (items is! List ||
          items.length < foodLogMealMinIngredients ||
          items.length > foodLogMealMaxIngredients) {
        throw const FormatException('Invalid meal composition');
      }
      final ingredients = items.map(FoodLogMealIngredient.fromJson).toList();
      if (ingredients.map((item) => item.id).toSet().length !=
          ingredients.length) {
        throw const FormatException('Duplicate meal ingredients');
      }
      return FoodLogEntry(
        id: id,
        title: title,
        consumedAt: consumedAt,
        nutrition: nutrition,
        source: source,
        ingredients: List.unmodifiable(ingredients),
      );
    }
    final inGrams = source == FoodLogSource.ingredient;
    final ingredientId = inGrams ? value['ingredient_id'] : null;
    if (ingredientId != null &&
        (ingredientId is! String || ingredientId.isEmpty)) {
      throw const FormatException('Invalid diary product ID');
    }
    final amount = _parseAmount(
      value[inGrams ? 'quantity_g' : 'servings'],
      max: inGrams ? 99999999.99 : 12,
    );
    return FoodLogEntry(
      id: id,
      title: title,
      consumedAt: consumedAt,
      source: source,
      ingredientId: ingredientId as String?,
      servings: inGrams ? null : amount,
      quantityG: inGrams ? amount : null,
      nutrition: nutrition,
    );
  }

  final String id;
  final String title;
  final DateTime consumedAt;
  final FoodLogSource source;
  final String? ingredientId;
  final double? servings;
  final double? quantityG;
  final List<FoodLogMealIngredient> ingredients;
  bool get isMeal => source == FoodLogSource.meal;
  bool get inGrams => source != FoodLogSource.recipe;
  double get amount => switch (source) {
    FoodLogSource.recipe => servings!,
    FoodLogSource.ingredient => quantityG!,
    FoodLogSource.meal => ingredients.fold(
      0,
      (total, item) => total + item.quantityG,
    ),
  };
  final MealPlanNutrition nutrition;
}

// Both the diary and a plan's calendar date use device-local day boundaries.
Map<String, String> foodLogDayBounds(DateTime date) => {
  'start': DateTime(date.year, date.month, date.day).toUtc().toIso8601String(),
  'end': DateTime(
    date.year,
    date.month,
    date.day + 1,
  ).toUtc().toIso8601String(),
};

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
