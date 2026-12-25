import 'package:dio/dio.dart';
import 'package:mealio/features/starter/domain/starter_batch.dart';

import '../../helpers/auth_test_fakes.dart';
import '../../helpers/recipe_test_fakes.dart';
import 'starter_meal_fixtures.dart';
import 'toast_fixtures.dart';

/// Simulates persistent server state across fresh app/provider containers.
/// The library starts empty. No log or pantry endpoints are stubbed.
class FirstPlanServer {
  static const date = '2027-01-03';
  static const planId = '93bdf0ac-0aa1-4408-81ad-65733bbbfd53';
  static const slots = ['breakfast', 'lunch', 'dinner'];
  static const totals = {
    'total_calories': '1514.84',
    'total_protein_g': '101.15',
    'total_fat_g': '58.96',
    'total_carbs_g': '150.27',
  };
  final library = <String, Map<String, dynamic>>{};
  Map<String, dynamic>? plan;
  bool loseLunch = false;
  final unexpected = <String>[];

  FakeHttpResponse _ok(Object data) =>
      FakeHttpResponse(statusCode: 200, body: data);

  Map<String, dynamic> _nutrition(String slot) => {
    for (final key in totals.keys) key: library[slot]![key],
  };

  FakeHttpResponse respond(RequestOptions request) {
    final path = request.uri.path;
    final id = request.uri.pathSegments.last;
    if (path.startsWith('/api/v2/recipes/starter/') &&
        request.method == 'POST') {
      final meal = switch (request.uri.pathSegments[4]) {
        'greens' => greens,
        'salmon-bowl' => salmon,
        'toast' => null,
        _ => throw StateError('Unexpected template'),
      };
      final slot = meal?.slot ?? 'breakfast';
      final exists = library.containsKey(slot);
      if (id == 'preview') {
        return _ok(
          meal?.preview(saved: exists) ??
              previewJson(
                const ToastBatch(),
                savedId: exists ? savedToast : null,
              ),
        );
      }
      if (id == 'save') {
        final copy = library.putIfAbsent(
          slot,
          () => {
            ...(meal?.recipe() ?? toastJson(const ToastBatch())),
            'title': request.data['title'],
            'instructions': (request.data['steps'] as List).join('\n'),
          },
        );
        if (loseLunch && slot == 'lunch') {
          loseLunch = false;
          return const FakeHttpResponse.error(DioExceptionType.connectionError);
        }
        return _ok(copy);
      }
    }
    if (request.method == 'GET') {
      if (path == '/api/v1/recipes') return _ok(library.values.toList());
      if (path.startsWith('/api/v1/recipes/')) {
        return _ok(library.values.singleWhere((r) => r['id'] == id));
      }
      if (path.startsWith('/api/v1/ingredients/')) {
        return _ok(recipeIngredientJson(id: id));
      }
      if (path == '/api/v2/meal-plans') return _ok([?plan]);
      if (path == '/api/v2/meal-plans/$planId') {
        return _ok({
          ...plan!,
          'items': [
            for (final item in plan!['items'] as List)
              {
                ...item as Map,
                'id': item['meal_type'],
                'food_log_entry_id': null,
                'nutrition': _nutrition(item['meal_type'] as String),
              },
          ],
          'daily_nutrition': [
            {'date': date, ...totals},
          ],
        });
      }
    }
    if (path == '/api/v2/meal-plans/ai/generate-preview' &&
        request.method == 'POST') {
      final requested = request.data['meal_types'] as List<String>;
      final missing = requested.where((slot) => !library.containsKey(slot));
      if (missing.isNotEmpty) {
        return FakeHttpResponse(
          statusCode: 422,
          headers: {
            'x-mealio-reason': ['no_eligible_recipes'],
            'x-mealio-missing-slots': [missing.join(',')],
          },
          body: {'detail': 'No eligible recipes'},
        );
      }
      return _ok({
        'items': [
          for (final slot in requested)
            {
              'recipe_id': library[slot]!['id'],
              'planned_date': request.data['planned_date'],
              'meal_type': slot,
              'planned_servings': '1.00',
              'nutrition': _nutrition(slot),
            },
        ],
        'nutrition': {
          for (final field in totals.keys)
            field: requested
                .fold<double>(
                  0,
                  (sum, slot) =>
                      sum + double.parse(library[slot]![field] as String),
                )
                .toStringAsFixed(2),
        },
        'target_fit': {'status': 'not_evaluated', 'tolerance_percent': 10},
      });
    }
    if (path == '/api/v2/meal-plans' && request.method == 'POST') {
      plan = {...request.data as Map<String, dynamic>, 'id': planId};
      return FakeHttpResponse(statusCode: 201, body: plan);
    }
    unexpected.add('${request.method} $path');
    return const FakeHttpResponse(statusCode: 500, body: {});
  }
}
