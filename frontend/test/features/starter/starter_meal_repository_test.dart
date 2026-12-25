import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/session_request.dart';
import 'package:mealio/features/recipes/data/recipe_repository.dart';
import 'package:mealio/features/recipes/domain/recipe_failure.dart';
import 'package:mealio/features/starter/domain/starter_batch.dart';
import 'package:mealio/features/starter/domain/starter_recipe.dart';
import 'package:mealio/features/starter/presentation/starter_controller.dart';

import '../../helpers/auth_test_fakes.dart';
import 'starter_meal_fixtures.dart';
import 'toast_fixtures.dart';

void main() {
  test(
    'only measured recipes have templates and bounded per-serving quantities',
    () {
      expect(
        StarterRecipe.values.where((r) => StarterTemplate.forRecipe(r) != null),
        hasLength(3),
      );
      expect(() => MealBatch(StarterTemplate.toast), throwsArgumentError);
      for (final changes in [
        {Product.chicken: 0},
        {Product.oil: 101},
        {Product.water: 2001},
        {Product.rice: 60},
      ]) {
        expect(
          () => MealBatch(StarterTemplate.greens, amounts: changes),
          throwsArgumentError,
        );
      }
      final meal = MealBatch(
        StarterTemplate.greens,
        amounts: {Product.oil: 7, Product.water: 1000, Product.chicken: 180},
      );
      expect(() => meal.resize(7), throwsRangeError);
      expect(meal.resize(2).toJson(), {
        ...greens.request,
        'servings': 2,
        'oil_ml': 7,
        'water_ml': 1000,
        'chicken_g': 180,
      });
    },
  );

  for (final (template, fixture) in [
    (StarterTemplate.greens, greens),
    (StarterTemplate.salmonBowl, salmon),
  ]) {
    final batch = template.initial();
    final slug = fixture.slug;
    late FakeHttpClientAdapter http;
    late FakeSecureStorageService storage;
    late StarterController controller;
    var reloads = 0;
    const steps = ['One', 'Two', 'Three'];
    group(slug, () {
      setUp(() {
        http = FakeHttpClientAdapter();
        storage = FakeSecureStorageService();
        reloads = 0;
        controller = StarterController(
          owner: cook.id,
          storage: storage,
          batch: batch,
          recipes: RecipeRepository(
            apiClient: ApiClient(createFakeDio(http), storage: storage),
            storage: storage,
            apiV2BaseUrl: 'http://test.local/api/v2',
          ),
          onRecipesChanged: () => reloads++,
        );
        addTearDown(controller.dispose);
      });
      test(
        'strict API, units, two rounding paths and idempotent retry',
        () async {
          http.enqueue(
            FakeHttpResponse(statusCode: 200, body: fixture.preview()),
          );
          await controller.calculate(batch);
          final pre = controller.preview!;
          final req = http.requests.single;
          expect(req.method, 'POST');
          expect(req.uri.path, '/api/v2/recipes/starter/$slug/preview');
          expect(req.extra[sessionLifetimeKey], storage.sessionLifetime);
          expect(req.data, fixture.request);
          expect(pre.nutrition(1).fatG, fixture == greens ? 5.04 : 12.70);
          expect(
            pre.nutrition(1, asRecipe: true).fatG,
            fixture == greens ? 5.05 : 12.70,
          );
          expect(
            pre
                .meal(1)
                .singleWhere(
                  (item) => item.ingredientId == fixture.foods['oil']!.$1,
                )
                .quantityG,
            '2.25',
          );
          await controller.log('Never a diary shortcut');
          expect(http.requests, hasLength(1));
          http.enqueue(
            const FakeHttpResponse.error(DioExceptionType.connectionError),
          );
          await Future.wait([
            controller.save('Dish', steps),
            controller.save('Dish', steps),
          ]);
          expect(http.requests, hasLength(2));
          expect(controller.savedId, isNull);
          expect(controller.saveFailure?.type, RecipeFailureType.connection);
          expect(reloads, 1);
          http.enqueue(
            FakeHttpResponse(statusCode: 200, body: fixture.recipe()),
          );
          await controller.save('Блюдо', steps);
          await controller.save('Ignore', steps);
          expect(controller.savedId, fixture.id);
          expect(controller.saveFailure, isNull);
          expect(reloads, 2);
          expect(http.requests, hasLength(3));
          final save = http.requests.last;
          expect(save.uri.path, '/api/v2/recipes/starter/$slug/save');
          expect(save.data, {
            ...fixture.request,
            'steps': steps,
            'title': 'Блюдо',
          });
          expect(save.extra[sessionLifetimeKey], storage.sessionLifetime);
        },
      );
      test(
        'malformed preview or copy cannot confirm a different dish or user',
        () {
          final valid = fixture.preview();
          final items = valid['ingredients'] as List;
          for (final input in [
            {...valid, 'meal_type': 'snack'},
            {...valid, 'servings': 2},
            {...valid, 'servings': 1.0},
            {...valid, 'saved_recipe_id': fixture.id},
            {...valid, 'ingredients': items.skip(1).toList()},
            {
              ...valid,
              'ingredients': [items.first, ...items.skip(2), items.first],
            },
            {
              ...valid,
              'ingredients': [
                ...items.take(items.length - 1),
                {
                  ...items.last as Map<String, dynamic>,
                  'grams_per_serving': '0.00',
                },
              ],
            },
            {
              ...valid,
              'nutrition_by_half_serving': [
                {
                  ...valid['nutrition_by_half_serving'][0]
                      as Map<String, String>,
                }..remove('total_fat_g'),
                valid['nutrition_by_half_serving'][1],
              ],
            },
          ]) {
            expect(
              () => StarterPreview.fromJson(input, batch),
              throwsFormatException,
            );
          }
          final pre = StarterPreview.fromJson(valid, batch);
          final copy = fixture.recipe();
          for (final invalid in [
            {...copy, 'created_by_user_id': 'another'},
            {...copy, 'meal_type': 'snack'},
            {...copy, 'diet_type': 'vegan'},
            {...copy, 'total_fat_g': '0.00'},
            {...copy, 'prep_time_minutes': 5},
            {
              ...copy,
              'recipe_ingredients': (copy['recipe_ingredients'] as List)
                  .skip(1)
                  .toList(),
            },
          ]) {
            expect(
              () => pre.verifySave(invalid, cook.id),
              throwsFormatException,
            );
          }
        },
      );
      test('reopening finds the saved ID and performs no write', () async {
        http.enqueue(
          FakeHttpResponse(statusCode: 200, body: fixture.preview(saved: true)),
        );
        await controller.calculate(batch);
        expect(controller.savedId, fixture.id);
        await controller.save('Already saved', steps);
        expect(http.requests, hasLength(1));
        expect(reloads, 0);
      });
      test('late save from the previous login is ignored', () async {
        http.enqueue(
          FakeHttpResponse(statusCode: 200, body: fixture.preview()),
        );
        await controller.calculate(batch);
        http.responseHandler = (_) async {
          await storage.deleteTokenPair();
          return FakeHttpResponse(statusCode: 200, body: fixture.recipe());
        };
        await controller.save('Dish', steps);
        await controller.save('Other user', steps);
        expect(controller.savedId, isNull);
        expect(controller.current, isFalse);
        expect(reloads, 0);
        expect(http.requests, hasLength(2));
      });
    });
  }
}
