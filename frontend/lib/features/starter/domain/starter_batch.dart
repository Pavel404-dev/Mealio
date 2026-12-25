import '../../food_log/domain/food_log.dart';
import '../../meal_plan/domain/meal_plan_nutrition.dart';
import '../../meal_plan/domain/meal_plan_preview.dart';
import '../../recipes/domain/recipe.dart';
import 'starter_recipe.dart';

/// Only these recipes have a measured, versioned server template.
enum StarterTemplate {
  toast(StarterRecipe.toast, MealPlanSlot.breakfast, 'toast'),
  greens(StarterRecipe.greens, MealPlanSlot.lunch, 'greens'),
  salmonBowl(StarterRecipe.salmonBowl, MealPlanSlot.dinner, 'salmon-bowl');

  const StarterTemplate(this.recipe, this.slot, this.slug);
  final StarterRecipe recipe;
  final MealPlanSlot slot;
  final String slug;

  StarterBatch initial() =>
      this == toast ? const ToastBatch() : MealBatch(this);

  static StarterTemplate? forRecipe(StarterRecipe recipe) {
    for (final template in values) {
      if (template.recipe == recipe) return template;
    }
    return null;
  }
}

sealed class StarterBatch {
  const StarterBatch(this.template, this.servings);
  final StarterTemplate template;
  final int servings;
  String get slug => template.slug;
  List<Portion> get portions;
  StarterBatch resize(int count);
  Map<String, int> toJson();

  /// Integer decigrams keep half-portions exact, including 0.45 g per half
  /// millilitre of olive oil. These check the response, never estimate macros.
  Map<Product, int> get decigrams;
}

class MealBatch extends StarterBatch {
  factory MealBatch(
    StarterTemplate template, {
    int servings = 1,
    Map<Product, int> amounts = const {},
  }) {
    if (template == StarterTemplate.toast ||
        servings < 1 ||
        servings > 6 ||
        amounts.keys.any(
          (food) => !template.recipe.ingredients.any((p) => p.product == food),
        )) {
      throw ArgumentError('Invalid starter variant');
    }
    final portions = <Portion>[];
    for (final item in template.recipe.ingredients) {
      final amount = amounts[item.product] ?? item.amount;
      RangeError.checkValueInInterval(amount, 1, maximum(item.product));
      portions.add(Portion(item.product, amount, item.measure));
    }
    return MealBatch._(template, servings, List.unmodifiable(portions));
  }

  const MealBatch._(super.template, super.servings, this.portions);
  @override
  final List<Portion> portions;

  static int maximum(Product food) => switch (food) {
    Product.oil => 100,
    Product.water => 2000,
    _ => 1000,
  };

  @override
  MealBatch resize(int count) => MealBatch._(
    template,
    RangeError.checkValueInInterval(count, 1, 6),
    portions,
  );

  @override
  Map<String, int> toJson() => {
    'servings': servings,
    for (final item in portions)
      '${item.product.name}_${item.measure == Measure.ml ? 'ml' : 'g'}':
          item.amount,
  };

  @override
  Map<Product, int> get decigrams => {
    for (final item in portions)
      item.product: item.amount * (item.product == Product.oil ? 9 : 10),
  };
}

/// Weight is per edible item, or per serving for the avocado.
class ToastBatch extends StarterBatch {
  const ToastBatch({
    int servings = 1,
    this.eggs = 2,
    this.sliceG = 32,
    this.eggG = 50,
    this.avocadoG = 80,
  }) : super(StarterTemplate.toast, servings);

  final int eggs;
  final int sliceG;
  final int eggG;
  final int avocadoG;

  @override
  ToastBatch resize(int count) => ToastBatch(
    servings: count,
    eggs: eggs,
    sliceG: sliceG,
    eggG: eggG,
    avocadoG: avocadoG,
  );

  @override
  List<Portion> get portions => [
    const Portion(Product.bread, 2, Measure.slices),
    Portion(Product.avocado, avocadoG),
    Portion(Product.eggs, eggs, Measure.pieces),
  ];

  @override
  Map<String, int> toJson() => {
    'servings': servings,
    'eggs_per_serving': eggs,
    'slice_g': sliceG,
    'egg_g': eggG,
    'avocado_g': avocadoG,
  };

  @override
  Map<Product, int> get decigrams => {
    Product.bread: 20 * sliceG,
    Product.avocado: 10 * avocadoG,
    Product.eggs: 10 * eggs * eggG,
  };
}

/// Validate pinned IDs without accepting UUIDs from search or sending any
/// client-selected ID to the starter endpoints.
const starterFoods = {
  Product.bread: (id: '6acac2a2-272e-485f-a428-f940eeca8304', ndb: '18075'),
  Product.avocado: (id: 'b88c7b19-2e3d-490a-8658-e15dd390622b', ndb: '09037'),
  Product.eggs: (id: '76f87fa5-9cea-488c-87aa-6bdd7694595b', ndb: '01123'),
  Product.buckwheat: (id: '5d6a945f-826f-5502-9b6c-dedb2613a4a9', ndb: '20009'),
  Product.chicken: (id: 'd8a6227b-7d60-564a-be3f-de53de7c646c', ndb: '05062'),
  Product.broccoli: (id: '0c915da6-6f2b-52e1-a07c-4db32026b0c3', ndb: '11090'),
  Product.salmon: (id: 'd3f4402a-8227-5359-96a0-5fd9b6923c9b', ndb: '15236'),
  Product.rice: (id: '9de3c9f4-93eb-560f-bc5c-8408e4f0a032', ndb: '20444'),
  Product.edamame: (id: '7071e973-9e0b-5da3-90d5-aac9635595ba', ndb: '11211'),
  Product.carrot: (id: '22b0588a-7c2e-5a6f-a9bc-2b235a539242', ndb: '11124'),
  Product.cucumber: (id: '91a7d2a3-e4e8-536e-bfe6-5354c07975a0', ndb: '11205'),
  Product.oil: (id: '4e30baf9-c4c4-5d90-a7be-c6850ddd8bff', ndb: '04053'),
  Product.water: (id: '1c4e6c64-76c0-58ea-8e58-f7310ec212ec', ndb: '14411'),
};
final _productById = {
  for (final item in starterFoods.entries) item.value.id: item.key,
};
Product? starterProduct(String id) => _productById[id];

bool hasStarterSource(String id, String? source, String? reference) {
  final food = starterFoods[starterProduct(id)];
  return food != null &&
      source == 'USDA National Nutrient Database, Standard Reference 28' &&
      reference == 'USDA SR28, NDB No. ${food.ndb}';
}

typedef SavedStarter = ({String id, DateTime updatedAt});

class StarterPreview {
  StarterPreview._(
    this.batch,
    this._nutrition,
    this._savedNutrition,
    this.saved,
  );

  factory StarterPreview.fromJson(Object? json, StarterBatch batch) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid starter preview');
    }
    if (batch is MealBatch &&
        (json['meal_type'] != batch.template.slot.name ||
            json['servings'] is! int ||
            json['servings'] != batch.servings)) {
      throw const FormatException('Unexpected meal or portions');
    }
    final items = json['ingredients'];
    final savedId = json['saved_recipe_id'];
    final version = json['saved_recipe_updated_at'];
    final updatedAt = version is String ? DateTime.tryParse(version) : null;
    final remaining = batch.decigrams;
    if (items is! List ||
        items.length != remaining.length ||
        !json.containsKey('saved_recipe_id') ||
        !json.containsKey('saved_recipe_updated_at') ||
        (savedId == null && version != null) ||
        (savedId != null &&
            (savedId is! String ||
                !_uuid.hasMatch(savedId) ||
                updatedAt == null ||
                !updatedAt.isUtc))) {
      throw const FormatException('Incomplete starter preview');
    }
    for (final item in items) {
      if (item is! Map<String, dynamic> || item['ingredient_id'] is! String) {
        throw const FormatException('Invalid starter ingredient');
      }
      final food = starterProduct(item['ingredient_id'] as String);
      final dg = remaining.remove(food);
      final grams = item['grams_per_serving'];
      if (food == null ||
          dg == null ||
          item['product'] != food.name ||
          (batch is ToastBatch
              ? grams is! int || grams * 10 != dg
              : grams != '${dg ~/ 10}.${dg % 10}0')) {
        throw const FormatException('Mismatched starter ingredients');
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
    return StarterPreview._(
      batch,
      meals,
      recipes,
      savedId == null ? null : (id: savedId as String, updatedAt: updatedAt!),
    );
  }

  static List<MealPlanNutrition> _parseTotals(
    Object? totals,
    StarterBatch batch,
  ) {
    if (totals is! List || totals.length != batch.servings * 2) {
      throw const FormatException('Missing portions');
    }
    final nutrition = totals.map(MealPlanNutrition.fromJson).toList();
    for (final n in nutrition) {
      if (n.calories <= 0 || n.proteinG < 0 || n.fatG < 0 || n.carbsG < 0) {
        throw const FormatException('Invalid starter nutrition');
      }
    }
    return nutrition;
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  final StarterBatch batch;
  final List<MealPlanNutrition> _nutrition, _savedNutrition;
  final SavedStarter? saved;

  MealPlanNutrition nutrition(int halves, {bool asRecipe = false}) =>
      (asRecipe ? _savedNutrition : _nutrition)[halves - 1];

  static bool sameNutrition(MealPlanNutrition a, MealPlanNutrition b) =>
      a.calories == b.calories &&
      a.proteinG == b.proteinG &&
      a.carbsG == b.carbsG &&
      a.fatG == b.fatG;

  List<FoodLogIngredientAmount> meal(int halves) {
    RangeError.checkValueInInterval(halves, 1, batch.servings * 2);
    String amount(int dg) {
      final hundredths = dg * halves * 5;
      final places = hundredths % 100 == 0
          ? 0
          : hundredths % 10 == 0
          ? 1
          : 2;
      return (hundredths / 100).toStringAsFixed(places);
    }

    return [
      for (final item in batch.decigrams.entries)
        (
          ingredientId: starterFoods[item.key]!.id,
          quantityG: amount(item.value),
        ),
    ];
  }

  Recipe verifySave(Object? json, String owner) {
    final recipe = Recipe.fromJson(json);
    final totals = _nutrition.last;
    final expected = {
      for (final item in batch.decigrams.entries)
        starterFoods[item.key]!.id: item.value * batch.servings / 10,
    };
    if (!_uuid.hasMatch(recipe.id) ||
        !recipe.updatedAt.isUtc ||
        recipe.createdByUserId != owner ||
        recipe.servings != batch.servings ||
        recipe.mealType != batch.template.slot.name ||
        recipe.prepTimeMinutes != batch.template.recipe.minutes ||
        recipe.dietType != null ||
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
