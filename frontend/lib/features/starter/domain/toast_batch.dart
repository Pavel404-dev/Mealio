import '../../food_log/domain/food_log.dart';
import '../../meal_plan/domain/meal_plan_nutrition.dart';
import '../../recipes/domain/recipe.dart';
import 'starter_recipe.dart';

/// Weight is always per edible item, or per serving for the avocado.
/// The original local recipe still works without a catalogue or a connection.
class ToastBatch {
  const ToastBatch({
    this.servings = 1,
    this.eggs = 2,
    this.sliceG = 32,
    this.eggG = 50,
    this.avocadoG = 80,
  });

  final int servings;
  final int eggs;
  final int sliceG;
  final int eggG;
  final int avocadoG;

  ToastBatch resize(int count) => ToastBatch(
    servings: count,
    eggs: eggs,
    sliceG: sliceG,
    eggG: eggG,
    avocadoG: avocadoG,
  );

  List<Portion> get portions => [
    const Portion(Product.bread, 2, Measure.slices),
    Portion(Product.avocado, avocadoG),
    Portion(Product.eggs, eggs, Measure.pieces),
  ];

  Map<String, int> toJson() => {
    'servings': servings,
    'eggs_per_serving': eggs,
    'slice_g': sliceG,
    'egg_g': eggG,
    'avocado_g': avocadoG,
  };

  Map<String, int> get _grams => {
    'bread': 2 * sliceG,
    'avocado': avocadoG,
    'eggs': eggs * eggG,
  };
}

/// A v1 preview can only refer to the three managed catalogue entries.
/// Never guess IDs from names, infer macros on-device or accept a partial set.
const toastProductIds = {
  'bread': '6acac2a2-272e-485f-a428-f940eeca8304',
  'avocado': 'b88c7b19-2e3d-490a-8658-e15dd390622b',
  'eggs': '76f87fa5-9cea-488c-87aa-6bdd7694595b',
};

/// Only attribute these pinned catalogue records to their published source.
/// A public ingredient can carry an arbitrary user-declared source string.
bool hasToastSource(String id, String? source, String? reference) {
  if (source != 'USDA National Nutrient Database, Standard Reference 28') {
    return false;
  }
  if (id == toastProductIds['bread']) {
    return reference == 'USDA SR28, NDB No. 18075';
  }
  if (id == toastProductIds['avocado']) {
    return reference == 'USDA SR28, NDB No. 09037';
  }
  if (id == toastProductIds['eggs']) {
    return reference == 'USDA SR28, NDB No. 01123';
  }
  return false;
}

typedef SavedToast = ({String id, DateTime updatedAt});

class ToastPreview {
  ToastPreview._(this.batch, this._nutrition, this._savedNutrition, this.saved);

  factory ToastPreview.fromJson(Object? json, ToastBatch batch) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid toast preview');
    }
    final items = json['ingredients'];
    final savedId = json['saved_recipe_id'];
    final version = json['saved_recipe_updated_at'];
    final updatedAt = version is String ? DateTime.tryParse(version) : null;
    final remaining = batch._grams;
    if (items is! List ||
        items.length != remaining.length ||
        !json.containsKey('saved_recipe_id') ||
        (savedId == null && version != null) ||
        (savedId != null &&
            (savedId is! String ||
                !_uuid.hasMatch(savedId) ||
                updatedAt == null ||
                !updatedAt.isUtc))) {
      throw const FormatException('Incomplete toast preview');
    }
    for (final item in items) {
      if (item is! Map<String, dynamic> ||
          item['grams_per_serving'] is! int ||
          remaining.remove(item['product']) != item['grams_per_serving'] ||
          toastProductIds[item['product']] != item['ingredient_id']) {
        throw const FormatException('Mismatched toast ingredients');
      }
    }
    final meals = _parseTotals(json['nutrition_by_half_serving'], batch);
    final recipes = _parseTotals(
      json['recipe_nutrition_by_half_serving'],
      batch,
    );
    if (!sameNutrition(meals.last, recipes.last)) {
      throw const FormatException('Inconsistent whole recipe');
    }
    return ToastPreview._(
      batch,
      meals,
      recipes,
      savedId == null ? null : (id: savedId as String, updatedAt: updatedAt!),
    );
  }

  static List<MealPlanNutrition> _parseTotals(
    Object? totals,
    ToastBatch batch,
  ) {
    if (totals is! List || totals.length != batch.servings * 2) {
      throw const FormatException('Missing portions');
    }
    final nutrition = totals.map(MealPlanNutrition.fromJson).toList();
    for (final n in nutrition) {
      if (n.calories <= 0 || n.proteinG < 0 || n.fatG < 0 || n.carbsG < 0) {
        throw const FormatException('Invalid toast nutrition');
      }
    }
    return nutrition;
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  final ToastBatch batch;
  final List<MealPlanNutrition> _nutrition, _savedNutrition;
  final SavedToast? saved;

  MealPlanNutrition nutrition(int halves, {bool asRecipe = false}) =>
      (asRecipe ? _savedNutrition : _nutrition)[halves - 1];

  static bool sameNutrition(MealPlanNutrition a, MealPlanNutrition b) =>
      a.calories == b.calories &&
      a.proteinG == b.proteinG &&
      a.carbsG == b.carbsG &&
      a.fatG == b.fatG;

  List<FoodLogIngredientAmount> meal(int halves) {
    RangeError.checkValueInInterval(halves, 1, batch.servings * 2);
    return [
      for (final item in batch._grams.entries)
        (
          ingredientId: toastProductIds[item.key]!,
          quantityG: (item.value * halves / 2).toStringAsFixed(
            (item.value * halves).isOdd ? 1 : 0,
          ),
        ),
    ];
  }

  Recipe verifySave(Object? json, String owner) {
    final recipe = Recipe.fromJson(json);
    final totals = _nutrition.last;
    final expected = {
      for (final item in batch._grams.entries)
        toastProductIds[item.key]!: item.value * batch.servings,
    };
    if (!_uuid.hasMatch(recipe.id) ||
        !recipe.updatedAt.isUtc ||
        recipe.createdByUserId != owner ||
        recipe.servings != batch.servings ||
        recipe.totalCalories != totals.calories ||
        recipe.totalProteinG != totals.proteinG ||
        recipe.totalCarbsG != totals.carbsG ||
        recipe.totalFatG != totals.fatG ||
        recipe.ingredients.length != expected.length ||
        recipe.ingredients.any(
          (i) =>
              i.recipeId != recipe.id ||
              expected.remove(i.ingredientId) != i.quantityG,
        )) {
      throw const FormatException('Mismatched personal recipe');
    }
    return recipe;
  }
}
