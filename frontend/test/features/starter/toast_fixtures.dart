import 'package:mealio/features/auth/domain/auth_user.dart';
import 'package:mealio/features/starter/domain/starter_batch.dart';

import '../../helpers/recipe_test_fakes.dart';

final cook = AuthUser(
  id: '013e3809-c17c-405c-a7cf-72d75e9d2a4b',
  email: 'cook@example.test',
  fullName: 'Alex',
  emailVerified: true,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

const savedToast = 'dcea4024-f446-4bd0-8c28-07a12e73b287';
const customToast = ToastBatch(
  servings: 2,
  eggs: 1,
  sliceG: 35,
  avocadoG: 81,
  eggG: 49,
);

// Keep these IDs and expected results independent of the client mappings.
const foodIds = {
  'bread': '6acac2a2-272e-485f-a428-f940eeca8304',
  'avocado': 'b88c7b19-2e3d-490a-8658-e15dd390622b',
  'eggs': '76f87fa5-9cea-488c-87aa-6bdd7694595b',
};

Map<String, int> grams(ToastBatch b) => {
  'bread': b.sliceG * 2,
  'avocado': b.avocadoG,
  'eggs': b.eggs * b.eggG,
};

Map<String, String> nutrition(ToastBatch b, int halves) {
  final values = (b.sliceG == 35
      ? [
          ['188.04', '8.24', '18.58', '9.49'],
          ['376.07', '16.49', '37.16', '18.98'],
          ['564.11', '24.73', '55.74', '28.48'],
          ['752.14', '32.98', '74.32', '37.97'],
        ]
      : b.eggs == 1
      ? [
          ['180.39', '7.92', '17.26', '9.36'],
          ['360.78', '15.85', '34.52', '18.72'],
          ['541.17', '23.77', '51.78', '28.08'],
          ['721.56', '31.70', '69.04', '37.45'],
        ]
      : [
          ['216.14', '11.06', '17.44', '11.74'],
          ['432.28', '22.13', '34.88', '23.48'],
          ['648.42', '33.19', '52.32', '35.22'],
          ['864.56', '44.26', '69.76', '46.96'],
        ])[halves - 1];
  return {
    'total_calories': values[0],
    'total_protein_g': values[1],
    'total_carbs_g': values[2],
    'total_fat_g': values[3],
  };
}

Map<String, String> snapshot(ToastBatch b, int halves) {
  final entire = nutrition(b, 2 * b.servings);
  return entire.map((name, value) {
    final cents = int.parse(value.replaceAll('.', ''));
    final rounded = (cents * halves + b.servings) ~/ (2 * b.servings);
    return MapEntry(name, (rounded / 100).toStringAsFixed(2));
  });
}

Map<String, dynamic> previewJson(ToastBatch b, {String? savedId}) => {
  'ingredients': [
    for (final item in grams(b).entries)
      <String, dynamic>{
        'ingredient_id': foodIds[item.key],
        'grams_per_serving': item.value,
        'product': item.key,
      },
  ],
  'nutrition_by_half_serving': [
    for (var n = 1; n <= 2 * b.servings; n++) nutrition(b, n),
  ],
  'recipe_nutrition_by_half_serving': [
    for (var n = 1; n <= 2 * b.servings; n++) snapshot(b, n),
  ],
  'saved_recipe_id': savedId,
  'saved_recipe_updated_at': savedId == null ? null : '2026-11-14T10:00:00Z',
};

Map<String, dynamic> toastJson(ToastBatch b) => {
  ...recipeJson(id: savedToast, title: 'Avocado & egg toast'),
  'created_by_user_id': cook.id,
  'meal_type': 'breakfast',
  'prep_time_minutes': 15,
  'servings': b.servings,
  ...nutrition(b, b.servings * 2),
  'recipe_ingredients': [
    for (final entry in grams(b).entries)
      <String, dynamic>{
        'id': entry.key,
        'recipe_id': savedToast,
        'ingredient_id': foodIds[entry.key],
        'quantity_g': '${entry.value * b.servings}.00',
      },
  ],
};

Map<String, dynamic> mealJson(ToastBatch b, int halves, Map request) => {
  'id': 'log-entry',
  'source': 'meal',
  'title': request['title'],
  'consumed_at': request['consumed_at'],
  'nutrition': nutrition(b, halves),
  'ingredients': [
    for (final item in request['ingredients'] as List)
      <String, dynamic>{...item as Map<String, dynamic>, 'title': 'Item'},
  ],
};

Map<String, dynamic> recipeEntryJson(ToastBatch b, int halves, Map request) => {
  'id': 'saved-log-entry',
  'source': 'recipe',
  'title': 'Toast',
  'recipe_id': savedToast,
  'consumed_at': request['consumed_at'],
  'servings': request['servings'],
  'nutrition': snapshot(b, halves),
};
