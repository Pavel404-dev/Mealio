import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/session_request.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/meal_plan/data/saved_meal_plan_repository.dart';
import 'package:mealio/features/meal_plan/domain/plan_shopping_item.dart';
import 'package:mealio/features/meal_plan/domain/saved_meal_plan.dart';

import '../../../helpers/auth_test_fakes.dart';

Map<String, Object?> shoppingItem({
  String id = 'ingredient-1',
  String name = 'Oats',
}) => {
  'ingredient_id': id,
  'ingredient_name': name,
  'ingredient_category': 'grain',
  'required_quantity_g': '13.34',
  'pantry_quantity_g': '12.00',
  'missing_quantity_g': '1.34',
};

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

  Future<List<PlanShoppingItem>> load({int? lifetime, CancelToken? token}) =>
      repository.shoppingList(
        planId: 'selected-plan',
        lifetime: lifetime ?? storage.sessionLifetime,
        cancelToken: token ?? CancelToken(),
      );

  test(
    'loads only the chosen plan with stock subtraction and session ownership',
    () async {
      adapter.enqueue(
        FakeHttpResponse(
          statusCode: 200,
          body: [
            shoppingItem(),
            {
              ...shoppingItem(id: 'ingredient-2', name: 'Salt'),
              'ingredient_category': null,
              'required_quantity_g': 0,
              'pantry_quantity_g': 2.5,
              'missing_quantity_g': 0,
            },
          ],
        ),
      );
      final items = await load();
      expect(items.first.requiredGrams, 13.34);
      expect(items.first.pantryGrams, 12);
      expect(items.first.missingGrams, 1.34);
      expect(items.last.category, isNull);
      expect(items.last.missingGrams, 0);
      final request = adapter.requests.single;
      expect(request.method, 'GET');
      expect(
        request.uri.path,
        '/api/v1/meal-plans/selected-plan/shopping-list',
      );
      expect(request.queryParameters, {'subtract_pantry': true});
      expect(request.extra[sessionLifetimeKey], storage.sessionLifetime);
      expect(request.data, isNull);
    },
  );

  for (final (name, body) in <(String, Object?)>[
    ('not a list', {}),
    ('non-object row', [null]),
    (
      'missing stock',
      [
        {...shoppingItem(), 'pantry_quantity_g': null},
      ],
    ),
    (
      'negative amount',
      [
        {...shoppingItem(), 'required_quantity_g': '-1'},
      ],
    ),
    (
      'nonfinite amount',
      [
        {...shoppingItem(), 'required_quantity_g': 'NaN'},
      ],
    ),
    (
      'boolean amount',
      [
        {...shoppingItem(), 'required_quantity_g': true},
      ],
    ),
    (
      'wrong category',
      [
        {...shoppingItem(), 'ingredient_category': []},
      ],
    ),
    (
      'empty name',
      [
        {...shoppingItem(), 'ingredient_name': ' '},
      ],
    ),
    (
      'impossible deficit',
      [
        {...shoppingItem(), 'missing_quantity_g': 20},
      ],
    ),
    ('duplicate identity', [shoppingItem(), shoppingItem()]),
  ]) {
    test('rejects $name without exposing partial shopping data', () async {
      adapter.enqueue(FakeHttpResponse(statusCode: 200, body: body));
      await expectLater(load(), throwsA(SavedMealPlanFailure.unexpected));
    });
  }

  test('maps unavailable, throttled and network failures', () async {
    for (final (response, failure) in [
      (
        const FakeHttpResponse(statusCode: 404, body: {}),
        SavedMealPlanFailure.unavailable,
      ),
      (
        const FakeHttpResponse(statusCode: 429, body: {}),
        SavedMealPlanFailure.rateLimited,
      ),
      (
        const FakeHttpResponse.error(DioExceptionType.connectionError),
        SavedMealPlanFailure.connection,
      ),
    ]) {
      adapter.enqueue(response);
      await expectLater(load(), throwsA(failure));
    }
  });

  test('blocks requests captured before logout', () async {
    final old = storage.sessionLifetime;
    await storage.deleteTokenPair();
    await expectLater(load(lifetime: old), throwsA(isA<SessionSuperseded>()));
    expect(adapter.requests, isEmpty);
  });

  test('discards a late response after the account session ends', () async {
    final response = Completer<FakeHttpResponse>();
    final started = Completer<void>();
    adapter.responseHandler = (_) {
      started.complete();
      return response.future;
    };
    final future = load();
    await started.future;
    expect(adapter.requests, hasLength(1));
    await storage.deleteTokenPair();
    response.complete(
      FakeHttpResponse(statusCode: 200, body: [shoppingItem()]),
    );
    await expectLater(future, throwsA(isA<SessionSuperseded>()));
  });

  test('cancels an in-flight shopping read', () async {
    final response = Completer<FakeHttpResponse>();
    adapter.responseHandler = (_) => response.future;
    final token = CancelToken();
    final future = expectLater(
      load(token: token),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    token.cancel();
    response.complete(
      FakeHttpResponse(statusCode: 200, body: [shoppingItem()]),
    );
    await future;
  });
}
