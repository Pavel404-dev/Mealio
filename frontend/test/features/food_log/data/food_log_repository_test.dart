import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/food_log/data/food_log_repository.dart';
import 'package:mealio/features/food_log/domain/food_log.dart';

import '../../../helpers/auth_test_fakes.dart';

void main() {
  test(
    'discovers a superseded session during a read and blocks old writes',
    () async {
      final dispatched = Completer<void>();
      final response = Completer<FakeHttpResponse>();
      final adapter = FakeHttpClientAdapter()
        ..responseHandler = (_) {
          dispatched.complete();
          return response.future;
        };
      final storage = FakeSecureStorageService();
      final repository = FoodLogRepository(
        ApiClient(createFakeDio(adapter), storage: storage),
        storage,
      );
      final token = CancelToken();
      final lifetime = storage.sessionLifetime;
      final read = repository.loadDay(
        DateTime(2026, 12, 6),
        lifetime: lifetime,
        cancelToken: token,
      );
      final check = expectLater(read, throwsA(isA<SessionSuperseded>()));
      await dispatched.future;
      await storage.deleteTokenPair();
      response.complete(const FakeHttpResponse(statusCode: 200, body: {}));
      await check;
      await expectLater(
        repository.update(
          'a',
          servings: '0.5',
          lifetime: lifetime,
          cancelToken: token,
        ),
        throwsA(isA<SessionSuperseded>()),
      );
      await expectLater(
        repository.addIngredient(
          requestId: 'request',
          ingredientId: 'ingredient',
          consumedAt: DateTime.utc(2026, 12, 6),
          quantityG: '100',
          lifetime: lifetime,
          cancelToken: token,
        ),
        throwsA(isA<SessionSuperseded>()),
      );
      await expectLater(
        repository.addMeal(
          requestId: 'request',
          title: 'Lunch',
          consumedAt: DateTime.utc(2026, 12, 6),
          ingredients: const [
            (ingredientId: 'rice', quantityG: '75'),
            (ingredientId: 'chicken', quantityG: '100'),
          ],
          lifetime: lifetime,
          cancelToken: token,
        ),
        throwsA(isA<SessionSuperseded>()),
      );
      await expectLater(
        repository.updateMeal(
          'a',
          title: 'Lunch',
          lifetime: lifetime,
          cancelToken: token,
        ),
        throwsA(isA<SessionSuperseded>()),
      );
      await expectLater(
        repository.delete('a', lifetime: lifetime, cancelToken: token),
        throwsA(isA<SessionSuperseded>()),
      );
      expect(adapter.requests, hasLength(1));
    },
  );

  test('maps incomplete nutrition to a safe typed failure', () async {
    final adapter = FakeHttpClientAdapter()
      ..enqueue(
        const FakeHttpResponse(
          statusCode: 422,
          body: {
            'detail': {'code': 'incomplete_recipe_nutrition'},
          },
        ),
      );
    final storage = FakeSecureStorageService();
    final repository = FoodLogRepository(
      ApiClient(createFakeDio(adapter), storage: storage),
      storage,
    );
    await expectLater(
      repository.addRecipe(
        requestId: '00000000-0000-0000-0000-000000000001',
        recipeId: 'recipe-1',
        consumedAt: DateTime.utc(2026, 12, 6, 12),
        servings: '1',
        lifetime: storage.sessionLifetime,
        cancelToken: CancelToken(),
      ),
      throwsA(FoodLogFailure.incompleteNutrition),
    );
  });

  test('sends grams without servings and reads a mixed-source day', () async {
    final storage = FakeSecureStorageService();
    final product = {
      'id': 'product-entry',
      'source': 'ingredient',
      'ingredient_id': null, // History is editable after catalog deletion.
      'title': 'Oats',
      'consumed_at': '2026-12-06T11:30:00Z',
      'quantity_g': '75.5',
      'nutrition': _nutrition,
    };
    final adapter = FakeHttpClientAdapter()
      ..responseHandler = (request) {
        switch (request.method) {
          case 'POST':
            expect(request.uri.path, '/api/v1/food-log/ingredients');
            expect(request.data, {
              'request_id': 'request-1',
              'ingredient_id': 'oats',
              'quantity_g': '75.5',
              'consumed_at': '2026-12-06T11:30:00.000Z',
            });
            return FakeHttpResponse(statusCode: 201, body: product);
          case 'PATCH':
            expect(request.data, {'quantity_g': '25'});
            return FakeHttpResponse(
              statusCode: 200,
              body: {...product, 'quantity_g': '25'},
            );
          case 'GET':
            return FakeHttpResponse(
              statusCode: 200,
              body: {
                'entries': [
                  product,
                  {
                    'id': 'recipe-entry',
                    'source': 'recipe',
                    'title': 'Lunch',
                    'consumed_at': '2026-12-06T11:30:00Z',
                    'servings': '1',
                    'nutrition': _nutrition,
                  },
                ],
                'nutrition': _nutrition,
              },
            );
          default:
            fail('Unexpected request');
        }
      };
    final repository = FoodLogRepository(
      ApiClient(createFakeDio(adapter), storage: storage),
      storage,
    );
    final token = CancelToken();
    final added = await repository.addIngredient(
      requestId: 'request-1',
      ingredientId: 'oats',
      consumedAt: DateTime.utc(2026, 12, 6, 11, 30),
      quantityG: '75.5',
      lifetime: storage.sessionLifetime,
      cancelToken: token,
    );
    expect(added.source, FoodLogSource.ingredient);
    expect(added.servings, isNull);
    expect(added.quantityG, 75.5);
    final edited = await repository.update(
      added.id,
      quantityG: '25',
      lifetime: storage.sessionLifetime,
      cancelToken: token,
    );
    expect(edited.quantityG, 25);
    final day = await repository.loadDay(
      DateTime(2026, 12, 6),
      lifetime: storage.sessionLifetime,
      cancelToken: token,
    );
    expect(day.entries.map((entry) => entry.source), [
      FoodLogSource.ingredient,
      FoodLogSource.recipe,
    ]);
    expect(day.entries.last.servings, 1);
  });

  test(
    'reads saved meal ingredients and rejects a different update entry',
    () async {
      final meal = {
        'id': 'meal-entry',
        'source': 'meal',
        'title': 'Chicken and rice',
        'consumed_at': '2026-12-06T11:30:00Z',
        'nutrition': _nutrition,
        'ingredients': [
          {
            'ingredient_id': 'rice',
            'title': 'Saved rice',
            'quantity_g': '75.5',
          },
          {
            'ingredient_id': 'chicken',
            'title': 'Saved chicken',
            'quantity_g': '100',
          },
        ],
      };
      final adapter = FakeHttpClientAdapter()
        ..responseHandler = (request) {
          switch ((request.method, request.uri.path)) {
            case ('GET', '/api/v1/food-log/v3'):
              return FakeHttpResponse(
                statusCode: 200,
                body: {
                  'entries': [meal],
                  'nutrition': _nutrition,
                },
              );
            case ('PATCH', '/api/v1/food-log/meals/meal-entry'):
              expect(request.data, {'title': 'Lunch'});
              return FakeHttpResponse(
                statusCode: 200,
                body: {...meal, 'id': 'different-entry'},
              );
            default:
              fail('Unexpected ${request.method} ${request.uri}');
          }
        };
      final storage = FakeSecureStorageService();
      final repository = FoodLogRepository(
        ApiClient(createFakeDio(adapter), storage: storage),
        storage,
      );
      final day = await repository.loadDay(
        DateTime(2026, 12, 6),
        lifetime: storage.sessionLifetime,
        cancelToken: CancelToken(),
      );
      final entry = day.entries.single;
      expect(entry.source, FoodLogSource.meal);
      expect(entry.amount, 175.5);
      expect(entry.ingredients.map((item) => item.title), [
        'Saved rice',
        'Saved chicken',
      ]);
      await expectLater(
        repository.updateMeal(
          entry.id,
          title: 'Lunch',
          lifetime: storage.sessionLifetime,
          cancelToken: CancelToken(),
        ),
        throwsA(FoodLogFailure.unexpected),
      );
    },
  );

  for (final (status, body, failure) in [
    (
      422,
      {
        'detail': {'code': 'incomplete_ingredient_nutrition'},
      },
      FoodLogFailure.incompleteIngredientNutrition,
    ),
    (422, <String, Object?>{}, FoodLogFailure.validation),
    (404, <String, Object?>{}, FoodLogFailure.unavailable),
    (409, <String, Object?>{}, FoodLogFailure.conflict),
    (429, <String, Object?>{}, FoodLogFailure.rateLimited),
  ]) {
    test('maps product rejection $status to $failure', () async {
      final adapter = FakeHttpClientAdapter()
        ..enqueue(FakeHttpResponse(statusCode: status, body: body));
      final storage = FakeSecureStorageService();
      final repository = FoodLogRepository(
        ApiClient(createFakeDio(adapter), storage: storage),
        storage,
      );
      await expectLater(
        repository.addIngredient(
          requestId: 'request',
          ingredientId: 'product',
          consumedAt: DateTime.utc(2026, 12, 6),
          quantityG: '75',
          lifetime: storage.sessionLifetime,
          cancelToken: CancelToken(),
        ),
        throwsA(failure),
      );
    });
  }
}

const _nutrition = {
  'total_calories': '277.50',
  'total_protein_g': '9.75',
  'total_carbs_g': '45.00',
  'total_fat_g': '5.25',
};
