import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/session_request.dart';
import 'package:mealio/features/meal_plan/data/saved_meal_plan_repository.dart';
import 'package:mealio/features/meal_plan/domain/saved_meal_plan.dart';

import '../../../helpers/auth_test_fakes.dart';

void main() {
  late FakeHttpClientAdapter adapter;
  late FakeSecureStorageService storage;
  late SavedMealPlanRepository repository;

  setUp(() {
    adapter = FakeHttpClientAdapter();
    storage = FakeSecureStorageService();
    repository = SavedMealPlanRepository(
      apiClient: ApiClient(createFakeDio(adapter), storage: storage),
      storage: storage,
      apiV1BaseUrl: 'http://test.local/api/v1',
      apiV2BaseUrl: 'http://test.local/api/v2',
    );
  });

  Map<String, Object?> oldPlan(String id) => {
    'id': id,
    'title': 'Legacy meals',
    'start_date': '2026-05-12',
    'end_date': null,
    'items': [
      {
        'planned_date': '2026-05-12',
        'meal_type': 'brunch',
        'recipe_id': '83490b18-c1b7-4f47-8de6-303731cad35e',
        'planned_servings': null,
      },
    ],
  };

  test('lists all pages and accepts legacy meal labels and portions', () async {
    adapter.enqueue(
      FakeHttpResponse(
        statusCode: 200,
        body: [for (var index = 0; index < 50; index++) oldPlan('plan-$index')],
      ),
    );
    adapter.enqueue(
      FakeHttpResponse(statusCode: 200, body: [oldPlan('plan-50')]),
    );
    final result = await repository.list(
      lifetime: storage.sessionLifetime,
      cancelToken: CancelToken(),
    );
    expect(result, hasLength(51));
    expect(result.last.endDate, isNull);
    expect(result.last.meals.single.mealType, 'brunch');
    expect(result.last.meals.single.servings, isNull);
    expect(result.last.meals.single.nutrition, isNull);
    expect(result.last.dailyNutrition, isNull);
    expect(adapter.requests.map((request) => request.uri.path), [
      '/api/v2/meal-plans',
      '/api/v2/meal-plans',
    ]);
    expect(adapter.requests.map((request) => request.queryParameters), [
      {'limit': 50, 'offset': 0},
      {'limit': 50, 'offset': 50},
    ]);
    for (final request in adapter.requests) {
      expect(request.extra[sessionLifetimeKey], storage.sessionLifetime);
    }
  });

  test(
    'finds an actual meal on the local date across overlapping ranges',
    () async {
      final chosen = oldPlan('chosen');
      final saved = {
        ...chosen,
        'items': [
          {
            ...((chosen['items'] as List).single as Map),
            'id': 'morning',
            'food_log_entry_id': 'logged',
          },
        ],
      };
      adapter.enqueue(
        FakeHttpResponse(
          statusCode: 200,
          body: [
            for (var i = 0; i < 50; i++) {...oldPlan('p$i'), 'items': []},
          ],
        ),
      );
      adapter.enqueue(
        FakeHttpResponse(statusCode: 200, body: [chosen, oldPlan('later')]),
      );
      adapter.enqueue(FakeHttpResponse(statusCode: 200, body: saved));
      final result = await repository.forDay(
        date: DateTime(2026, 5, 12, 0, 5),
        lifetime: storage.sessionLifetime,
        cancelToken: CancelToken(),
      );
      expect(result!.id, 'chosen');
      expect(result.meals.single.foodLogEntryId, 'logged');
      expect(adapter.requests, hasLength(3));
      for (final (index, request) in adapter.requests.take(2).indexed) {
        expect(request.uri.path, '/api/v2/meal-plans');
        expect(request.queryParameters, {
          'limit': 50,
          'offset': 50 * index,
          'from_date': '2026-05-12',
          'to_date': '2026-05-12',
        });
      }
      for (final request in adapter.requests) {
        expect(request.extra[sessionLifetimeKey], storage.sessionLifetime);
      }
      expect(adapter.requests.last.uri.path, '/api/v2/meal-plans/chosen');
      expect(adapter.requests.last.queryParameters, {
        'include_food_log': true,
        'include_nutrition': true,
      });
    },
  );

  test(
    'an open-ended plan without meals on a date does not mask an empty day',
    () async {
      adapter.enqueue(
        FakeHttpResponse(statusCode: 200, body: [oldPlan('prior')]),
      );
      final result = await repository.forDay(
        date: DateTime(2026, 5, 13),
        lifetime: storage.sessionLifetime,
        cancelToken: CancelToken(),
      );
      expect(result, isNull);
      expect(adapter.requests, hasLength(1));
    },
  );

  test('rejects detail response for a different plan', () async {
    adapter.enqueue(FakeHttpResponse(statusCode: 200, body: oldPlan('other')));
    await expectLater(
      repository.get(
        id: 'chosen',
        lifetime: storage.sessionLifetime,
        cancelToken: CancelToken(),
      ),
      throwsA(SavedMealPlanFailure.unexpected),
    );
    expect(adapter.requests.single.uri.path, '/api/v2/meal-plans/chosen');
    expect(adapter.requests.single.queryParameters, {
      'include_nutrition': true,
    });
  });

  final replacementItem = PlannedMeal(
    id: 'meal-1',
    date: DateTime.utc(2026, 12, 5),
    mealType: 'lunch',
    recipeId: 'original',
    servings: 1.25,
  );
  const nutrition = {
    'total_calories': '33.33',
    'total_protein_g': '6.67',
    'total_carbs_g': '2.67',
    'total_fat_g': '1.33',
  };
  final eatenBody = {
    'item_id': 'meal-1',
    'entry': {
      'source': 'recipe',
      'id': 'log-1',
      'title': 'Lunch',
      'recipe_id': 'original',
      'consumed_at': '2026-12-05T12:30:00Z',
      'servings': '1.25',
      'nutrition': nutrition,
    },
    'daily_nutrition': {...nutrition, 'total_calories': '140.50'},
  };

  Future<double> markEaten(PlannedMeal meal) async {
    final result = await repository.markEaten(
      planId: 'plan-1',
      meal: meal,
      consumedAt: DateTime(2026, 12, 5, 12, 30),
      lifetime: storage.sessionLifetime,
      cancelToken: CancelToken(),
    );
    return result.calories;
  }

  test(
    'posts the saved assignment and local day and reads actual totals',
    () async {
      adapter.enqueue(FakeHttpResponse(statusCode: 200, body: eatenBody));
      expect(await markEaten(replacementItem), 140.5);
      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.uri.path, '/api/v2/meal-plans/plan-1/items/meal-1/eaten');
      expect(request.extra[sessionLifetimeKey], storage.sessionLifetime);
      expect(request.data, {
        'planned_date': '2026-12-05',
        'meal_type': 'lunch',
        'recipe_id': 'original',
        'planned_servings': '1.25',
        'consumed_at': DateTime(2026, 12, 5, 12, 30).toUtc().toIso8601String(),
        'day': {
          'start': DateTime(2026, 12, 5).toUtc().toIso8601String(),
          'end': DateTime(2026, 12, 6).toUtc().toIso8601String(),
        },
      });

      final legacy = PlannedMeal.fromJson({
        ...replacementItem.toJson(),
        'id': 'meal-1',
        'planned_servings': null,
        'meal_type': 'brunch',
      });
      adapter.enqueue(FakeHttpResponse(statusCode: 200, body: eatenBody));
      await markEaten(legacy);
      expect(
        adapter.requests.last.data,
        containsPair('planned_servings', null),
      );
    },
  );

  test('rejects mismatched receipts and maps diary failures', () async {
    for (final (status, body, failure) in [
      (
        200,
        {...eatenBody, 'item_id': 'other'},
        SavedMealPlanFailure.unexpected,
      ),
      (
        200,
        {...eatenBody, 'daily_nutrition': null},
        SavedMealPlanFailure.unexpected,
      ),
      (404, {}, SavedMealPlanFailure.unavailable),
      (409, {}, SavedMealPlanFailure.mealChanged),
      (
        422,
        {
          'detail': {'code': 'incomplete_recipe_nutrition'},
        },
        SavedMealPlanFailure.incompleteNutrition,
      ),
      (422, {}, SavedMealPlanFailure.invalidLog),
      (429, {}, SavedMealPlanFailure.rateLimited),
    ]) {
      adapter.enqueue(FakeHttpResponse(statusCode: status, body: body));
      await expectLater(markEaten(replacementItem), throwsA(failure));
    }
  });

  final replacementBody = {
    'preview_id': 'a' * 64,
    'item_id': 'meal-1',
    'planned_date': '2026-12-05',
    'meal_type': 'lunch',
    'recipe_id': 'alternative',
    'recipe_title': 'New lunch',
    'planned_servings': '1',
    'nutrition': nutrition,
    'projected_daily_nutrition': {...nutrition, 'total_calories': '66.67'},
  };

  Future<MealReplacementPreview> replacement() => repository.previewReplacement(
    planId: 'plan-1',
    meal: replacementItem,
    lifetime: storage.sessionLifetime,
    cancelToken: CancelToken(),
  );

  test(
    'reads a replacement preview for the selected meal and session',
    () async {
      adapter.enqueue(FakeHttpResponse(statusCode: 200, body: replacementBody));
      final preview = await replacement();
      expect(preview.recipeTitle, 'New lunch');
      expect(preview.servings, 1);
      expect(preview.nutrition.calories, 33.33);
      expect(preview.projectedDailyNutrition.calories, 66.67);
      final request = adapter.requests.single;
      expect(request.method, 'GET');
      expect(
        request.uri.path,
        '/api/v2/meal-plans/plan-1/items/meal-1/replacement-preview',
      );
      expect(request.data, isNull);
      expect(request.extra[sessionLifetimeKey], storage.sessionLifetime);
    },
  );

  test('rejects a stale replacement and maps ineligible meals', () async {
    adapter.enqueue(
      FakeHttpResponse(
        statusCode: 200,
        body: {...replacementBody, 'planned_date': '2026-12-06'},
      ),
    );
    await expectLater(replacement(), throwsA(SavedMealPlanFailure.unexpected));
    for (final (status, failure) in [
      (409, SavedMealPlanFailure.ineligibleReplacement),
      (422, SavedMealPlanFailure.noReplacement),
    ]) {
      adapter.enqueue(FakeHttpResponse(statusCode: status, body: {}));
      await expectLater(replacement(), throwsA(failure));
    }
  });

  test('confirms the exact preview and checks the updated item', () async {
    adapter.enqueue(FakeHttpResponse(statusCode: 200, body: replacementBody));
    final preview = await replacement();
    final savedItem = {
      'id': replacementItem.id,
      'planned_date': replacementBody['planned_date'],
      'recipe_id': preview.recipeId,
      'meal_type': replacementItem.mealType,
      'planned_servings': '1.00',
    };
    Future<PlannedMeal> confirm() => repository.confirmReplacement(
      planId: 'plan-1',
      meal: replacementItem,
      preview: preview,
      lifetime: storage.sessionLifetime,
      cancelToken: CancelToken(),
    );

    adapter.enqueue(FakeHttpResponse(statusCode: 200, body: savedItem));
    expect((await confirm()).recipeId, preview.recipeId);
    final request = adapter.requests.last;
    expect(request.method, 'POST');
    expect(
      request.uri.path,
      '/api/v2/meal-plans/plan-1/items/meal-1/replacement',
    );
    expect(request.data, {'preview_id': replacementBody['preview_id']});
    expect(request.extra[sessionLifetimeKey], storage.sessionLifetime);

    adapter.enqueue(
      FakeHttpResponse(
        statusCode: 200,
        body: {...savedItem, 'planned_servings': '1.25'},
      ),
    );
    await expectLater(confirm(), throwsA(SavedMealPlanFailure.unexpected));
    adapter.enqueue(const FakeHttpResponse(statusCode: 409, body: {}));
    await expectLater(
      confirm(),
      throwsA(SavedMealPlanFailure.replacementChanged),
    );
  });
}
