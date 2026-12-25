import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/session_request.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/food_log/data/food_log_repository.dart';
import 'package:mealio/features/recipes/data/recipe_repository.dart';
import 'package:mealio/features/recipes/domain/recipe_failure.dart';
import 'package:mealio/features/starter/domain/starter_batch.dart';
import 'package:mealio/features/starter/presentation/starter_controller.dart';

import '../../helpers/auth_test_fakes.dart';
import 'toast_fixtures.dart';

void main() {
  const batch = ToastBatch(servings: 2);
  late FakeHttpClientAdapter adapter;
  late FakeSecureStorageService storage;
  late RecipeRepository recipes;
  late StarterController toast;
  late int refreshes;

  setUp(() {
    adapter = FakeHttpClientAdapter();
    storage = FakeSecureStorageService();
    final api = ApiClient(createFakeDio(adapter), storage: storage);
    recipes = RecipeRepository(
      apiClient: api,
      storage: storage,
      apiV2BaseUrl: 'http://test.local/api/v2',
    );
    refreshes = 0;
    toast = StarterController(
      owner: cook.id,
      storage: storage,
      recipes: recipes,
      diary: FoodLogRepository(api, storage),
      onRecipesChanged: () => refreshes++,
      onDayChanged: (_) => refreshes++,
    );
    addTearDown(() {
      if (toast.current) toast.dispose();
    });
  });

  test(
    'two portions preview without writes, then save as a personal recipe',
    () async {
      adapter.enqueue(
        FakeHttpResponse(statusCode: 200, body: previewJson(batch)),
      );
      await toast.calculate(batch);
      expect(toast.previewFailure, isNull);
      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.uri.path, '/api/v2/recipes/starter/toast/preview');
      expect(request.extra[sessionLifetimeKey], storage.sessionLifetime);
      expect(request.data, {
        'servings': 2,
        'eggs_per_serving': 2,
        'slice_g': 32,
        'egg_g': 50,
        'avocado_g': 80,
      });
      final result = toast.preview!;
      expect(result.nutrition(1).proteinG, 11.06);
      expect(result.nutrition(4).calories, 864.56);
      expect(result.meal(1).map((i) => i.quantityG), ['32', '40', '50']);
      expect(result.meal(4).map((i) => i.quantityG), ['128', '160', '200']);
      expect(() => result.meal(0), throwsRangeError);
      expect(() => result.meal(5), throwsRangeError);
      expect(refreshes, 0);

      const steps = ['Одно', 'Два', 'Три'];
      adapter.enqueue(
        FakeHttpResponse(statusCode: 200, body: toastJson(batch)),
      );
      await Future.wait([
        toast.save('Тосты', steps),
        toast.save('Тосты', steps),
      ]);
      await toast.save('Toast', steps);
      expect(toast.savedId, savedToast);
      expect(refreshes, 1);
      expect(adapter.requests, hasLength(2));
      final saved = adapter.requests.last;
      expect(saved.method, 'POST');
      expect(saved.uri.path, '/api/v2/recipes/starter/toast/save');
      expect(saved.extra[sessionLifetimeKey], storage.sessionLifetime);
      expect(saved.data, {...batch.toJson(), 'title': 'Тосты', 'steps': steps});
      expect(toast.logged, isFalse);
    },
  );

  test(
    'custom grams keep half grams in the diary and need no recipe',
    () async {
      adapter.enqueue(
        FakeHttpResponse(statusCode: 200, body: previewJson(customToast)),
      );
      await toast.calculate(customToast);
      toast.adjustEaten(-2);
      expect(toast.eatenHalves, 1);
      expect(toast.preview!.nutrition(1).calories, 188.04);
      adapter.responseHandler = (req) => FakeHttpResponse(
        statusCode: 201,
        body: mealJson(customToast, 1, req.data as Map),
      );
      await Future.wait([toast.log('Toast'), toast.log('Toast')]);
      await toast.log('Toast');
      expect(toast.logged, isTrue);
      expect(toast.savedId, isNull);
      final log = adapter.requests.last;
      expect(adapter.requests, hasLength(2));
      expect(log.uri.path, '/api/v1/food-log/meals');
      expect(log.extra[sessionLifetimeKey], storage.sessionLifetime);
      expect(log.data['ingredients'], [
        {'ingredient_id': foodIds['bread'], 'quantity_g': '35'},
        {'ingredient_id': foodIds['avocado'], 'quantity_g': '40.5'},
        {'ingredient_id': foodIds['eggs'], 'quantity_g': '24.5'},
      ]);
      expect(refreshes, 1);
    },
  );

  test('reject incomplete, duplicate, remapped or non-finite preview data', () {
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (j) => j.remove('saved_recipe_id'),
      (j) => j['saved_recipe_id'] = '../other',
      (j) => j['saved_recipe_id'] = savedToast,
      (j) => j['saved_recipe_updated_at'] = '2026-11-14T10:00:00Z',
      (j) => j['recipe_nutrition_by_half_serving'].removeLast(),
      (j) => j['recipe_nutrition_by_half_serving'].last['total_calories'] = '1',
      (j) => j['ingredients'].removeLast(),
      (j) => j['ingredients'][1] = j['ingredients'].first,
      (j) => j['ingredients'][0]['ingredient_id'] = foodIds['eggs'],
      (j) => j['ingredients'][2]['grams_per_serving'] = 50,
      (j) => j['nutrition_by_half_serving'].removeLast(),
      (j) => j['nutrition_by_half_serving'][0]['total_fat_g'] = 'NaN',
      (j) => j['nutrition_by_half_serving'][0]['total_calories'] = '-1',
    ]) {
      final data = previewJson(batch);
      mutate(data);
      expect(() => StarterPreview.fromJson(data, batch), throwsFormatException);
    }
  });

  test(
    'a receipt with the right totals but another food is not confirmation',
    () async {
      adapter.enqueue(
        FakeHttpResponse(statusCode: 200, body: previewJson(batch)),
      );
      await toast.calculate(batch);
      adapter.responseHandler = (r) {
        final wrong = mealJson(batch, 2, r.data as Map);
        wrong['ingredients'].first['ingredient_id'] = 'another-product';
        return FakeHttpResponse(statusCode: 201, body: wrong);
      };
      await toast.log('Toast');
      expect(toast.logged, isFalse);
      expect(toast.unconfirmed, isTrue);
      final attempt = adapter.requests.last.data;
      adapter.responseHandler = (r) => FakeHttpResponse(
        statusCode: 201,
        body: mealJson(batch, 2, r.data as Map),
      );
      await toast.log('Toast');
      expect(toast.logged, isTrue);
      expect(adapter.requests.last.data, attempt);
    },
  );

  test(
    'uncertain one-off meal remains a one-off across save and throttle',
    () async {
      adapter.enqueue(
        FakeHttpResponse(statusCode: 200, body: previewJson(batch)),
      );
      await toast.calculate(batch);
      toast.adjustEaten(-1);
      adapter.enqueue(
        const FakeHttpResponse.error(DioExceptionType.receiveTimeout),
      );
      await toast.log('Один тост');
      final first = adapter.requests.last;
      expect(toast.unconfirmed, isTrue);
      adapter.enqueue(
        FakeHttpResponse(statusCode: 200, body: toastJson(batch)),
      );
      await toast.save('Тосты', ['1', '2', '3']);
      expect(toast.savedId, savedToast);
      expect(toast.asRecipe, isFalse);
      adapter.enqueue(const FakeHttpResponse(statusCode: 429, body: {}));
      await toast.log('Toast');
      toast.adjustEaten(1);
      expect(toast.eatenHalves, 1);
      expect(toast.unconfirmed, isTrue);
      adapter.responseHandler = (r) => FakeHttpResponse(
        statusCode: 201,
        body: mealJson(batch, 1, r.data as Map),
      );
      await toast.log('Toast');
      expect(toast.logged, isTrue);
      expect(adapter.requests.last.uri, first.uri);
      expect(adapter.requests.last.data, first.data);
    },
  );

  test(
    'saved serving retries the same receipt and uses stored batch precision',
    () async {
      adapter.enqueue(
        FakeHttpResponse(
          statusCode: 200,
          body: previewJson(batch, savedId: savedToast),
        ),
      );
      await toast.calculate(batch);
      toast.adjustEaten(-1);
      expect(
        toast.preview!.nutrition(1, asRecipe: toast.asRecipe).proteinG,
        11.07,
      );
      adapter.enqueue(
        const FakeHttpResponse.error(DioExceptionType.connectionError),
      );
      await toast.log('Тост');
      final first = adapter.requests.last;
      adapter.responseHandler = (r) => FakeHttpResponse(
        statusCode: 201,
        body: recipeEntryJson(batch, 1, r.data as Map),
      );
      await toast.log('Toast');
      expect(toast.logged, isTrue);
      expect(adapter.requests.last.data, first.data);
      expect(first.data['servings'], '0.5');
      expect(first.uri.path, '/api/v1/food-log');
      expect(first.data['recipe_id'], savedToast);
    },
  );

  test(
    'save never confirms another owner, amounts or a different calculation',
    () {
      final preview = StarterPreview.fromJson(previewJson(batch), batch);
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (j) => j['created_by_user_id'] = 'other',
        (j) => j['id'] = 'invalid',
        (j) => j['servings'] = 1,
        (j) => j['recipe_ingredients'][0]['quantity_g'] = '99',
        (j) => j['recipe_ingredients'][0]['recipe_id'] = 'other',
        (j) => j['recipe_ingredients'].removeLast(),
        (j) => j['total_calories'] = null,
        (j) => j['total_carbs_g'] = '10',
      ]) {
        final data = toastJson(batch);
        mutate(data);
        expect(() => preview.verifySave(data, cook.id), throwsFormatException);
      }
    },
  );

  for (final (status, type) in [
    (401, RecipeFailureType.authentication),
    (404, RecipeFailureType.ingredientUnavailable),
    (409, RecipeFailureType.ingredientUnavailable),
    (422, RecipeFailureType.unexpected),
    (429, RecipeFailureType.rateLimited),
    (500, RecipeFailureType.unexpected),
  ]) {
    test('preview $status is safe and cannot be saved or logged', () async {
      adapter.enqueue(
        FakeHttpResponse(statusCode: status, body: {'detail': 'private'}),
      );
      await toast.calculate(batch);
      expect(toast.previewFailure?.type, type);
      expect(toast.preview, isNull);
      await toast.save('Toast', ['a', 'b', 'c']);
      await toast.log('Toast');
      expect(adapter.requests, hasLength(1));
      expect(refreshes, 0);
    });
  }

  test(
    'changing a batch cancels the previous preview and keeps the new one',
    () async {
      final sent = Completer<void>();
      final response = Completer<FakeHttpResponse>();
      adapter.responseHandler = (r) {
        if (sent.isCompleted) {
          return FakeHttpResponse(
            statusCode: 200,
            body: previewJson(customToast, savedId: savedToast),
          );
        }
        sent.complete();
        return response.future;
      };
      final old = toast.calculate(batch);
      await sent.future;
      await toast.calculate(customToast);
      response.complete(
        FakeHttpResponse(statusCode: 200, body: previewJson(batch)),
      );
      await old;
      expect(adapter.requests.first.cancelToken?.isCancelled, isTrue);
      expect(toast.preview?.nutrition(2).calories, 376.07);
      expect(toast.savedId, savedToast);
      await toast.save('Already saved', ['a', 'b', 'c']);
      expect(adapter.requests, hasLength(2));
    },
  );

  test(
    'a replaced session cannot publish a save, invalidate or start any new write',
    () async {
      adapter.enqueue(
        FakeHttpResponse(statusCode: 200, body: previewJson(batch)),
      );
      await toast.calculate(batch);
      adapter.responseHandler = (req) async {
        await storage.deleteTokenPair();
        return FakeHttpResponse(statusCode: 200, body: toastJson(batch));
      };
      await toast.save('Toast', ['a', 'b', 'c']);
      await toast.log('Toast');
      expect(toast.savedId, isNull);
      expect(toast.current, isFalse);
      expect(adapter.requests, hasLength(2));
      expect(refreshes, 0);
      await expectLater(
        recipes.previewStarter(
          batch: batch,
          lifetime: toast.lifetime,
          cancelToken: CancelToken(),
        ),
        throwsA(isA<SessionSuperseded>()),
      );
      expect(adapter.requests, hasLength(2));
      toast.dispose();
    },
  );

  test('leaving the route cancels a late calculation', () async {
    adapter.responseHandler = (r) {
      toast.dispose();
      return FakeHttpResponse(statusCode: 200, body: previewJson(batch));
    };
    await toast.calculate(batch);
    expect(adapter.requests.single.cancelToken?.isCancelled, isTrue);
    expect(toast.preview, isNull);
    expect(toast.previewFailure, isNull);
    expect(refreshes, 0);
  });
}
