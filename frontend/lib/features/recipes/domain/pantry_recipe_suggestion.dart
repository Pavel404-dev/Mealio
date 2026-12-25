import '../../nutrition/domain/suggestion_reason.dart';

typedef PantrySuggestions = ({
  List<PantryRecipeSuggestion> items,
  SuggestionReason? reason,
});

class PantryRecipeSuggestion {
  const PantryRecipeSuggestion._({
    required this.recipeId,
    required this.title,
    required this.servings,
    required this.missingIngredients,
  });

  static List<PantryRecipeSuggestion> parseList(Object? json) {
    if (json is! List) throw const FormatException('Invalid suggestions');

    final recipeIds = <String>{};
    return List.unmodifiable(
      json.map((item) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('Invalid suggestion');
        }
        final recipeId = _text(item['recipe_id']);
        final servings = item['servings'];
        final missing = item['missing_ingredients'];
        final totalCount = item['total_ingredients_count'];
        final missingCount = item['missing_ingredients_count'];
        if (!recipeIds.add(recipeId) ||
            servings is! int ||
            servings < 1 ||
            servings > 12 ||
            missing is! List ||
            totalCount is! int ||
            totalCount < 1 ||
            missingCount is! int ||
            missingCount != missing.length ||
            missingCount > totalCount) {
          throw const FormatException('Invalid pantry suggestion');
        }
        final ingredientIds = <String>{};
        return PantryRecipeSuggestion._(
          recipeId: recipeId,
          title: _text(item['recipe_title']),
          servings: servings,
          missingIngredients: List.unmodifiable(
            missing.map((row) {
              if (row is! Map<String, dynamic> ||
                  !ingredientIds.add(_text(row['ingredient_id']))) {
                throw const FormatException('Invalid missing ingredient');
              }
              return PantryRecipeDeficit._fromJson(row);
            }),
          ),
        );
      }),
    );
  }

  final String recipeId;
  final String title;
  final int servings;
  final List<PantryRecipeDeficit> missingIngredients;
}

class PantryRecipeDeficit {
  const PantryRecipeDeficit._({
    required this.name,
    required this.requiredGrams,
    required this.pantryGrams,
    required this.missingGrams,
  });

  factory PantryRecipeDeficit._fromJson(Map<String, dynamic> json) {
    final required = _grams(json['required_quantity_g']);
    final pantry = _grams(json['pantry_quantity_g']);
    final missing = _grams(json['missing_quantity_g']);
    if (missing <= 0 ||
        pantry >= required ||
        (required - pantry - missing).abs() > 0.000001) {
      throw const FormatException('Invalid pantry deficit');
    }
    return PantryRecipeDeficit._(
      name: _text(json['ingredient_name']),
      requiredGrams: required,
      pantryGrams: pantry,
      missingGrams: missing,
    );
  }

  final String name;
  final double requiredGrams;
  final double pantryGrams;
  final double missingGrams;
}

String _text(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Invalid suggestion text');
  }
  return value;
}

double _grams(Object? value) {
  final amount = switch (value) {
    String() => double.tryParse(value),
    num() => value.toDouble(),
    _ => null,
  };
  if (amount == null || !amount.isFinite || amount < 0) {
    throw const FormatException('Invalid suggestion amount');
  }
  return amount;
}
