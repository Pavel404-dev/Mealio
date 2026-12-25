import '../../helpers/recipe_test_fakes.dart';
import 'toast_fixtures.dart';

/// Expected SR28 weights and responses, independent of the client template.
class StarterMealFixture {
  const StarterMealFixture(
    this.slug,
    this.slot,
    this.id,
    this.minutes,
    this.foods,
    this.half,
    this.whole,
  );

  final String slug, slot, id;
  final int minutes;
  final Map<String, (String, int)> foods;
  final List<String> half, whole;

  Map<String, int> get request => {
    'servings': 1,
    for (final food in foods.entries)
      '${food.key}_${['oil', 'water'].contains(food.key) ? 'ml' : 'g'}':
          food.value.$2,
  };

  String _grams(String key) => key == 'oil' ? '4.50' : '${foods[key]!.$2}.00';

  Map<String, String> _totals(List<String> values) => {
    'total_calories': values[0],
    'total_protein_g': values[1],
    'total_fat_g': values[2],
    'total_carbs_g': values[3],
  };

  Map<String, dynamic> preview({bool saved = false}) => {
    'meal_type': slot,
    'servings': 1,
    'ingredients': [
      for (final food in foods.entries)
        <String, dynamic>{
          'product': food.key,
          'ingredient_id': food.value.$1,
          'grams_per_serving': _grams(food.key),
        },
    ],
    'nutrition_by_half_serving': [_totals(half), _totals(whole)],
    'recipe_nutrition_by_half_serving': [
      {..._totals(half), if (slot == 'lunch') 'total_fat_g': '5.05'},
      _totals(whole),
    ],
    'saved_recipe_id': saved ? id : null,
    'saved_recipe_updated_at': saved ? '2026-11-14T10:00:00Z' : null,
  };

  Map<String, dynamic> recipe() => {
    ...recipeJson(id: id, title: slug),
    'created_by_user_id': cook.id,
    'servings': 1,
    'prep_time_minutes': minutes,
    'meal_type': slot,
    ..._totals(whole),
    'recipe_ingredients': [
      for (final food in foods.entries)
        <String, dynamic>{
          'id': food.key,
          'recipe_id': id,
          'ingredient_id': food.value.$1,
          'quantity_g': _grams(food.key),
        },
    ],
  };
}

const greens = StarterMealFixture(
  'greens',
  'lunch',
  '10f676fc-ccfa-427a-b3d2-8cbed9277431',
  25,
  {
    'buckwheat': ('5d6a945f-826f-5502-9b6c-dedb2613a4a9', 60),
    'chicken': ('d8a6227b-7d60-564a-be3f-de53de7c646c', 130),
    'broccoli': ('0c915da6-6f2b-52e1-a07c-4db32026b0c3', 150),
    'oil': ('4e30baf9-c4c4-5d90-a7be-c6850ddd8bff', 5),
    'water': ('1c4e6c64-76c0-58ea-8e58-f7310ec212ec', 150),
  },
  ['227.19', '20.26', '5.04', '27.47'],
  ['454.38', '40.52', '10.09', '54.93'],
);

const salmon = StarterMealFixture(
  'salmon-bowl',
  'dinner',
  '292ab1dc-d17d-406c-858a-97efbdcc29eb',
  30,
  {
    'salmon': ('d3f4402a-8227-5359-96a0-5fd9b6923c9b', 130),
    'rice': ('9de3c9f4-93eb-560f-bc5c-8408e4f0a032', 60),
    'edamame': ('7071e973-9e0b-5da3-90d5-aac9635595ba', 60),
    'carrot': ('22b0588a-7c2e-5a6f-a9bc-2b235a539242', 60),
    'cucumber': ('91a7d2a3-e4e8-536e-bfe6-5354c07975a0', 60),
    'oil': ('4e30baf9-c4c4-5d90-a7be-c6850ddd8bff', 5),
    'water': ('1c4e6c64-76c0-58ea-8e58-f7310ec212ec', 140),
  },
  ['314.09', '19.25', '12.70', '30.23'],
  ['628.18', '38.50', '25.39', '60.46'],
);
