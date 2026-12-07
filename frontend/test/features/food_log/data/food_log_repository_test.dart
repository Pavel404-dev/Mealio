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
}
