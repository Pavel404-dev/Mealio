import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/auth/auth_token_pair.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/session_request.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/presentation/auth_controller.dart';

import '../../../helpers/auth_test_fakes.dart';
import '../../../helpers/locale_test_fakes.dart';

const _diary = '/api/v1/food-log';
Finder _key(String value) => find.byKey(Key(value));

Future<void> _tap(WidgetTester tester, String value) async {
  await tester.ensureVisible(_key(value));
  await tester.pump();
  await tester.tap(_key(value));
  await tester.pumpAndSettle();
}

Future<ProviderContainer> _openDiary(
  WidgetTester tester,
  FakeHttpClientAdapter adapter,
) async {
  final storage = FakeSecureStorageService(
    accessToken: 'test-access',
    refreshToken: 'test-refresh',
  );
  final container = ProviderContainer(
    overrides: [
      apiClientProvider.overrideWithValue(
        ApiClient(createFakeDio(adapter), storage: storage),
      ),
      authRepositoryProvider.overrideWithValue(
        FakeAuthRepository(
          restoreHandler: () async => testAuthUser,
          logoutHandler: () => storage.deleteTokenPair(),
          loginHandler: ({required email, required password}) async {
            await storage.writeTokenPair(
              const AuthTokenPair(
                accessToken: 'test-access-B',
                refreshToken: 'test-refresh-B',
              ),
            );
            return testAuthUser;
          },
        ),
      ),
      secureStorageServiceProvider.overrideWithValue(storage),
      localeStorageProvider.overrideWithValue(MemoryLocaleStorage('ru')),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const MealioApp()),
  );
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    _key('food-log-card'),
    200,
    scrollable: find.byType(Scrollable),
  );
  await _tap(tester, 'food-log-card');
  return container;
}

void main() {
  for (final changeQuery in [false, true]) {
    testWidgets(
      'catalogue pages keep rows on retry, new search: $changeQuery',
      (tester) async {
        final pending = Completer<FakeHttpResponse>();
        var attempts = 0;
        final adapter = FakeHttpClientAdapter()
          ..responseHandler = (request) {
            if (request.uri.path == '/api/v1/ingredients') {
              return const FakeHttpResponse(statusCode: 200, body: []);
            }
            if (request.uri.path == '/api/v1/ingredients/search') {
              expect(request.queryParameters, isEmpty);
              final body = request.data as Map;
              if (body['search'] == 'Рис') {
                return FakeHttpResponse(
                  statusCode: 200,
                  body: [
                    {..._ingredient(id: 'rice'), 'name': 'Рис'},
                  ],
                );
              }
              expect(body['search'], 'Овся');
              if (body['offset'] == 0) {
                return FakeHttpResponse(
                  statusCode: 200,
                  body: [
                    for (var i = 0; i < 50; i++) _ingredient(id: 'oats-$i'),
                  ],
                );
              }
              expect(body['offset'], 50);
              if (++attempts == 1) {
                return const FakeHttpResponse(statusCode: 503, body: {});
              }
              return pending.future;
            }
            return FakeHttpResponse(
              statusCode: 200,
              body: {'entries': [], 'nutrition': _nutrition('0')},
            );
          };
        await _openDiary(tester, adapter);
        await _tap(tester, 'food-log-add-ingredient');
        Future<void> search(String text) async {
          await tester.enterText(_key('food-log-ingredient-search'), text);
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pumpAndSettle();
        }

        await search('Овся');
        await tester.scrollUntilVisible(
          _key('ingredient-load-more'),
          460,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await _tap(tester, 'ingredient-load-more');
        expect(_key('food-log-ingredient-oats-49'), findsOneWidget);
        await tester.ensureVisible(_key('ingredient-load-more'));
        await tester.pump();
        await tester.tap(_key('ingredient-load-more'));
        await tester.pump();
        await tester.tap(_key('ingredient-load-more'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(attempts, 2);
        if (changeQuery) await search('Рис');
        pending.complete(
          FakeHttpResponse(
            statusCode: 200,
            body: [
              _ingredient(id: 'oats-49'),
              _ingredient(id: 'oats-50'),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(_key('ingredient-load-more'), findsNothing);
        if (changeQuery) {
          expect(_key('food-log-ingredient-rice'), findsOneWidget);
          expect(_key('food-log-ingredient-oats-50'), findsNothing);
        } else {
          expect(_key('food-log-ingredient-oats-49'), findsOneWidget);
          await _tap(tester, 'food-log-ingredient-oats-50');
          expect(_key('food-log-grams'), findsOneWidget);
        }
      },
    );
  }

  testWidgets(
    'searches catalog, retries save, edits grams and deletes in a mixed day',
    (tester) async {
      final now = DateTime.now().toUtc().toIso8601String();
      final recipe = {
        'id': 'recipe-entry',
        'source': 'recipe',
        'title': 'Обед',
        'consumed_at': now,
        'servings': '1',
        'nutrition': _nutrition('100'),
      };
      Map<String, Object?>? product;
      Map<String, Object?>? submitted;
      var catalogReads = 0;
      var posts = 0;
      var patches = 0;
      final adapter = FakeHttpClientAdapter()
        ..responseHandler = (request) {
          switch ((request.method, request.uri.path)) {
            case ('GET', '$_diary/v3'):
              return FakeHttpResponse(
                statusCode: 200,
                body: {
                  'entries': [recipe, ?product],
                  'nutrition': _nutrition(
                    product == null
                        ? '100'
                        : patches == 0
                        ? '377.5'
                        : '192.5',
                  ),
                },
              );
            case ('GET', '/api/v1/ingredients'):
            case ('POST', '/api/v1/ingredients/search'):
              if (++catalogReads == 1) {
                return const FakeHttpResponse(statusCode: 503, body: {});
              }
              final query = (request.data as Map?)?['search'];
              if (query == 'нет') {
                return const FakeHttpResponse(statusCode: 200, body: []);
              }
              return FakeHttpResponse(
                statusCode: 200,
                body: [
                  _ingredient(),
                  if (query == null) _ingredient(id: 'unknown', missing: true),
                ],
              );
            case ('POST', '$_diary/ingredients'):
              final body = Map<String, Object?>.from(request.data as Map);
              expect(body.keys.toSet(), {
                'request_id',
                'ingredient_id',
                'consumed_at',
                'quantity_g',
              });
              expect(body['ingredient_id'], 'oats');
              expect(body['quantity_g'], '75.0');
              expect(body['request_id'], matches(RegExp(r'^[a-f0-9]{32}$')));
              expect(request.extra[sessionLifetimeKey], 0);
              if (++posts == 1) {
                submitted = body;
                product = {
                  'id': 'product-entry',
                  'source': 'ingredient',
                  'ingredient_id': 'oats',
                  'title': 'Овсяные хлопья',
                  'consumed_at': body['consumed_at'],
                  'quantity_g': '75',
                  'nutrition': _nutrition('277.5'),
                };
                return const FakeHttpResponse.error(
                  DioExceptionType.receiveTimeout,
                );
              }
              expect(body, submitted);
              return FakeHttpResponse(statusCode: 201, body: product);
            case ('PATCH', '$_diary/v2/product-entry'):
              expect(request.data, {'quantity_g': '25.0'});
              product = {
                ...product!,
                'quantity_g': '25',
                'nutrition': _nutrition('92.5'),
              };
              if (++patches == 1) {
                return const FakeHttpResponse.error(
                  DioExceptionType.receiveTimeout,
                );
              }
              return FakeHttpResponse(statusCode: 200, body: product);
            case ('DELETE', '$_diary/v2/product-entry'):
              product = null;
              return const FakeHttpResponse(statusCode: 204, body: null);
            default:
              fail('Unexpected ${request.method} ${request.uri}');
          }
        };
      await _openDiary(tester, adapter);
      Finder calories(String value) => find.descendant(
        of: _key('food-log-totals'),
        matching: find.text('Калории (ккал): $value'),
      );
      expect(calories('100'), findsOneWidget);
      await _tap(tester, 'food-log-add-ingredient');
      await _tap(tester, 'food-log-ingredient-retry');
      expect(
        tester.widget<ListTile>(_key('food-log-ingredient-unknown')).enabled,
        isFalse,
      );
      await tester.enterText(_key('food-log-ingredient-search'), 'нет');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(_key('food-log-ingredient-oats'), findsNothing);
      expect(find.text('Продукты не найдены.'), findsOneWidget);
      await _tap(tester, 'ingredient-clear-search');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(_key('food-log-ingredient-oats'), findsOneWidget);
      expect(adapter.requests.last.method, 'GET');
      expect(
        adapter.requests.last.queryParameters.containsKey('search'),
        isFalse,
      );
      expect(posts, 0);
      await tester.enterText(_key('food-log-ingredient-search'), 'Овся');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect((adapter.requests.last.data as Map)['search'], 'Овся');
      expect(adapter.requests.last.queryParameters, isEmpty);
      await _tap(tester, 'food-log-ingredient-oats');
      expect(_key('food-log-servings'), findsNothing);
      await tester.enterText(_key('food-log-grams'), '0,001');
      await _tap(tester, 'food-log-save');
      expect(posts, 0);
      await tester.enterText(_key('food-log-grams'), '75,0');
      await _tap(tester, 'food-log-save');
      expect(posts, 1);
      expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
      await _tap(tester, 'food-log-save');
      expect(posts, 2);
      expect(calories('377,5'), findsOneWidget);
      expect(find.textContaining('75 г'), findsOneWidget);
      // Reopen the diary entry; editing needs only the saved snapshot.
      await _tap(tester, 'food-log-entry-product-entry');
      await tester.enterText(_key('food-log-grams'), '25,0');
      await _tap(tester, 'food-log-save');
      await _tap(tester, 'food-log-save');
      expect(patches, 2);
      expect(calories('192,5'), findsOneWidget);
      expect(find.textContaining('25 г'), findsOneWidget);
      await _tap(tester, 'food-log-delete-product-entry');
      await _tap(tester, 'food-log-confirm-delete');
      expect(calories('100'), findsOneWidget);
      expect(_key('food-log-entry-product-entry'), findsNothing);
      expect(_key('food-log-entry-recipe-entry'), findsOneWidget);
    },
  );

  testWidgets(
    'saves several products as one meal and updates the daily total',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final recipe = {
        'id': 'recipe-entry',
        'source': 'recipe',
        'title': 'Завтрак',
        'consumed_at': DateTime.now().toUtc().toIso8601String(),
        'servings': '1',
        'nutrition': _nutrition('100'),
      };
      const rice75 = {'ingredient_id': 'rice', 'quantity_g': '75.0'};
      const rice25 = {'ingredient_id': 'rice', 'quantity_g': '25'};
      const chicken = {'ingredient_id': 'chicken', 'quantity_g': '100'};
      Map<String, Object?>? meal;
      Map<String, Object?>? submitted;
      var posts = 0;
      var patches = 0;
      final adapter = FakeHttpClientAdapter()
        ..responseHandler = (request) {
          switch ((request.method, request.uri.path)) {
            case ('GET', '$_diary/v3'):
              return FakeHttpResponse(
                statusCode: 200,
                body: {
                  'entries': [recipe, ?meal],
                  'nutrition': _nutrition(
                    meal == null
                        ? '100'
                        : patches == 0
                        ? '362.50'
                        : '297.50',
                  ),
                },
              );
            case ('GET', '/api/v1/ingredients'):
              return FakeHttpResponse(
                statusCode: 200,
                body: [
                  {..._ingredient(id: 'rice'), 'name': 'Рис'},
                  {..._ingredient(id: 'chicken'), 'name': 'Курица'},
                ],
              );
            case ('POST', '$_diary/meals'):
              final body = Map<String, Object?>.from(request.data as Map);
              expect(body.keys.toSet(), {
                'request_id',
                'title',
                'consumed_at',
                'ingredients',
              });
              expect(body['title'], 'Рис с курицей');
              expect(body['ingredients'], [rice75, chicken]);
              expect(body['request_id'], matches(RegExp(r'^[a-f0-9]{32}$')));
              expect(request.extra[sessionLifetimeKey], 0);
              if (++posts == 1) {
                submitted = body;
                meal = {
                  'id': 'meal-entry',
                  'source': 'meal',
                  'title': body['title'],
                  'consumed_at': body['consumed_at'],
                  'ingredients': [
                    {...rice75, 'title': 'Рис'},
                    {...chicken, 'title': 'Курица'},
                  ],
                  'nutrition': _nutrition('262.50'),
                };
                return const FakeHttpResponse.error(
                  DioExceptionType.receiveTimeout,
                );
              }
              expect(body, submitted);
              return FakeHttpResponse(statusCode: 201, body: meal);
            case ('PATCH', '$_diary/meals/meal-entry'):
              expect(request.data, {
                'ingredients': [rice25, chicken],
              });
              patches++;
              meal = {
                ...meal!,
                'ingredients': [
                  {...rice25, 'title': 'Рис'},
                  {...chicken, 'title': 'Курица'},
                ],
                'nutrition': _nutrition('197.50'),
              };
              return FakeHttpResponse(statusCode: 200, body: meal);
            case ('DELETE', '$_diary/v2/meal-entry'):
              meal = null;
              return const FakeHttpResponse(statusCode: 204, body: null);
            default:
              fail('Unexpected ${request.method} ${request.uri}');
          }
        };
      await _openDiary(tester, adapter);
      Finder calories(String value) => find.descendant(
        of: _key('food-log-totals'),
        matching: find.text('Калории (ккал): $value'),
      );
      Future<void> addProduct(String id) async {
        await _tap(tester, 'food-log-meal-add-ingredient');
        await _tap(tester, 'food-log-ingredient-$id');
      }

      await _tap(tester, 'food-log-add-meal');
      await tester.enterText(_key('food-log-meal-title'), '  Рис с курицей  ');
      await addProduct('rice');
      await _tap(tester, 'food-log-meal-save');
      expect(posts, 0);
      await _tap(tester, 'food-log-meal-add-ingredient');
      expect(
        tester.widget<ListTile>(_key('food-log-ingredient-rice')).enabled,
        isFalse,
      );
      await _tap(tester, 'food-log-ingredient-chicken');
      await tester.enterText(_key('food-log-meal-grams-rice'), '0,001');
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(_key('food-log-meal-save')).dy,
        lessThan(524),
      );
      await _tap(tester, 'food-log-meal-save');
      expect(posts, 0);
      await tester.enterText(_key('food-log-meal-grams-rice'), '75,0');
      await _tap(tester, 'food-log-meal-save');
      expect(_key('food-log-meal-save-error'), findsOneWidget);
      expect(posts, 1);
      tester.view.resetViewInsets();
      await _tap(tester, 'food-log-meal-save');
      expect(posts, 2);
      expect(calories('362,5'), findsOneWidget);
      expect(find.text('Рис с курицей'), findsOneWidget);
      expect(find.textContaining('175 г'), findsOneWidget);
      await _tap(tester, 'food-log-entry-meal-entry');
      expect(
        tester
            .widget<TextFormField>(_key('food-log-meal-grams-rice'))
            .initialValue,
        '75.0',
      );
      await _tap(tester, 'food-log-meal-remove-chicken');
      await _tap(tester, 'food-log-meal-save');
      expect(patches, 0);
      await addProduct('chicken');
      await tester.enterText(_key('food-log-meal-grams-rice'), '25');
      await _tap(tester, 'food-log-meal-save');
      expect(patches, 1);
      expect(calories('297,5'), findsOneWidget);
      expect(find.textContaining('125 г'), findsOneWidget);
      await _tap(tester, 'food-log-delete-meal-entry');
      await _tap(tester, 'food-log-confirm-delete');
      expect(calories('100'), findsOneWidget);
      expect(_key('food-log-entry-meal-entry'), findsNothing);
      expect(_key('food-log-entry-recipe-entry'), findsOneWidget);
    },
  );

  testWidgets('logout cancels a pending product save and hides the old diary', (
    tester,
  ) async {
    final pending = Completer<FakeHttpResponse>();
    final adapter = FakeHttpClientAdapter()
      ..responseHandler = (request) {
        if (request.method == 'POST') return pending.future;
        if (request.uri.path.endsWith('/ingredients')) {
          return FakeHttpResponse(statusCode: 200, body: [_ingredient()]);
        }
        return FakeHttpResponse(
          statusCode: 200,
          body: {'entries': [], 'nutrition': _nutrition('0')},
        );
      };
    final container = await _openDiary(tester, adapter);
    await _tap(tester, 'food-log-add-ingredient');
    await _tap(tester, 'food-log-ingredient-oats');
    await tester.tap(_key('food-log-save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final save = adapter.requests.last;
    expect(save.method, 'POST');
    expect(save.cancelToken?.isCancelled, isFalse);
    await container.read(authControllerProvider.notifier).logout();
    await tester.pumpAndSettle();
    expect(save.cancelToken?.isCancelled, isTrue);
    expect(_key('food-log-grams'), findsNothing);
    await container
        .read(authControllerProvider.notifier)
        .login(email: 'new@example.com', password: 'synthetic');
    await tester.pumpAndSettle();
    pending.complete(
      FakeHttpResponse(
        statusCode: 201,
        body: {
          'id': 'old-entry',
          'source': 'ingredient',
          'title': 'Old user entry',
          'consumed_at': DateTime.now().toUtc().toIso8601String(),
          'quantity_g': '100',
          'nutrition': _nutrition('370'),
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Old user entry'), findsNothing);
    expect(_key('food-log-screen'), findsNothing);
    expect(adapter.requests.where((r) => r.method == 'POST'), hasLength(1));
  });
}

Map<String, Object?> _ingredient({String id = 'oats', bool missing = false}) =>
    {
      'id': id,
      'name': missing ? 'Без КБЖУ' : 'Овсяные хлопья',
      'category': null,
      'created_at': '2026-12-06T11:30:00Z',
      'nutrition_value': missing
          ? null
          : {
              'id': 'nutrition',
              'ingredient_id': id,
              'calories': '148',
              'protein_g': '5.2',
              'carbs_g': '24',
              'fat_g': '2.8',
              'portion_g': '40',
            },
    };

Map<String, String> _nutrition(String calories) => {
  'total_calories': calories,
  'total_protein_g': '0',
  'total_carbs_g': '0',
  'total_fat_g': '0',
};
