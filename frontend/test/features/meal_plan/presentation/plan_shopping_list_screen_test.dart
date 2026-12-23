import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/auth/auth_token_pair.dart';
import 'package:mealio/core/config/app_config.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/session_request.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/presentation/auth_controller.dart';

import '../../../helpers/auth_test_fakes.dart';
import '../../../helpers/locale_test_fakes.dart';
import '../../../helpers/recipe_test_fakes.dart';
import '../data/plan_shopping_list_repository_test.dart' show shoppingItem;

const _planId = 'd2d241dc-1b06-4873-847a-8f23919daaa6';
const _planPath = '/api/v2/meal-plans/$_planId';
const _shoppingPath = '/api/v1/meal-plans/$_planId/shopping-list';
const _route = '/meal-plan/saved/$_planId/shopping-list';

class _TestConfig extends AppConfig {
  const _TestConfig();
  @override
  String get apiBaseUrl => 'http://test.local/api/v1';
}

Map<String, Object?> savedPlan({
  String id = _planId,
  String title = 'Chosen plan',
  List<Object?> meals = const [],
}) => {
  'id': id,
  'title': title,
  'start_date': '2026-12-06',
  'end_date': '2026-12-07',
  'items': meals,
  'daily_nutrition': [],
};

void main() {
  late FakeHttpClientAdapter adapter;
  late FakeSecureStorageService storage;
  late ProviderContainer container;
  Finder key(String value) => find.byKey(Key(value));

  setUp(() => adapter = FakeHttpClientAdapter());

  Future<void> pumpApp(WidgetTester tester, {bool authenticated = true}) async {
    storage = FakeSecureStorageService(
      accessToken: 'test-A',
      refreshToken: 'refresh-A',
    );
    final auth = FakeAuthRepository(
      restoreHandler: () async => authenticated ? testAuthUser : null,
      logoutHandler: () => storage.deleteTokenPair(),
      loginHandler: ({required email, required password}) async {
        await storage.writeTokenPair(
          const AuthTokenPair(accessToken: 'test-B', refreshToken: 'refresh-B'),
        );
        return testAuthUser;
      },
    );
    container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(const _TestConfig()),
        apiClientProvider.overrideWithValue(
          ApiClient(createFakeDio(adapter), storage: storage),
        ),
        authRepositoryProvider.overrideWithValue(auth),
        secureStorageServiceProvider.overrideWithValue(storage),
        localeStorageProvider.overrideWithValue(MemoryLocaleStorage()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const MealioApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openDirect(WidgetTester tester, {bool settle = true}) async {
    GoRouter.of(tester.element(key('home-screen'))).push(_route);
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  testWidgets(
    'Home chooses a specific saved plan and displays grouped gram needs',
    (tester) async {
      adapter.responseHandler = (request) {
        expect(request.method, 'GET');
        return switch (request.uri.path) {
          '/api/v2/meal-plans' => FakeHttpResponse(
            statusCode: 200,
            body: [
              savedPlan(id: 'other-plan', title: 'Other plan'),
              savedPlan(),
            ],
          ),
          _planPath => FakeHttpResponse(statusCode: 200, body: savedPlan()),
          _shoppingPath => FakeHttpResponse(
            statusCode: 200,
            body: [
              shoppingItem(),
              {
                ...shoppingItem(id: 'salt', name: 'Salt'),
                'ingredient_category': null,
                'pantry_quantity_g': '20',
                'missing_quantity_g': 0,
              },
            ],
          ),
          _ => throw StateError('Unexpected request ${request.uri.path}'),
        };
      };
      await pumpApp(tester);
      await tester.scrollUntilVisible(key('shopping-list-card'), 200);
      await tester.pumpAndSettle();
      await tester.tap(key('shopping-list-card'));
      await tester.pumpAndSettle();
      expect(key('shopping-plan-picker-screen'), findsOneWidget);
      expect(find.text('Choose a saved meal plan.'), findsOneWidget);
      await tester.tap(find.text('Chosen plan'));
      await tester.pumpAndSettle();
      expect(key('plan-shopping-list-screen'), findsOneWidget);
      expect(find.text('Needed: 13.34 g'), findsWidgets);
      expect(find.text('In Pantry: 12 g'), findsWidgets);
      expect(find.text('To buy: 1.34 g'), findsOneWidget);
      final semantics = tester.ensureSemantics();
      try {
        await tester.pump();
        // Android exposes the Card's text as one multiline accessibility label.
        // Maestro must match an exact quantity line within that combined label.
        expect(
          tester.getSemantics(find.text('Needed: 13.34 g').first).label,
          matches(
            RegExp(r'^(?:.*\n)?Needed: 13\.34 g(?:\n.*)?$', dotAll: true),
          ),
        );
      } finally {
        semantics.dispose();
      }
      await tester.scrollUntilVisible(find.text('Other ingredients'), 200);
      expect(find.text('Other ingredients'), findsOneWidget);
      expect(adapter.requests.map((r) => r.uri.path), [
        '/api/v2/meal-plans',
        _planPath,
        _shoppingPath,
      ]);
      expect(adapter.requests.last.queryParameters, {'subtract_pantry': true});
    },
  );

  testWidgets(
    'only missing items can be checked and refresh resets the basket without writes',
    (tester) async {
      adapter.responseHandler = (request) {
        expect(request.method, 'GET');
        return FakeHttpResponse(
          statusCode: 200,
          body: request.uri.path == _planPath
              ? savedPlan()
              : [
                  shoppingItem(),
                  {
                    ...shoppingItem(id: 'rice', name: 'Rice'),
                    'pantry_quantity_g': '20',
                    'missing_quantity_g': 0,
                  },
                ],
        );
      };
      await pumpApp(tester);
      await openDirect(tester);
      final calls = adapter.requests.length;
      expect(find.text('In the basket · 0 of 1'), findsOneWidget);
      final oats = key('shopping-ingredient-ingredient-1');
      Future<void> check() async {
        await tester.ensureVisible(oats);
        await tester.tap(oats);
        await tester.pumpAndSettle();
      }

      await check();
      expect(find.text('In the basket · 1 of 1'), findsOneWidget);
      await check();
      expect(find.text('In the basket · 0 of 1'), findsOneWidget);
      await check();
      final stock = key('shopping-ingredient-rice');
      await tester.ensureVisible(stock);
      await tester.tap(stock);
      await tester.pumpAndSettle();
      expect(find.text('Enough in the pantry'), findsOneWidget);
      expect(find.text('In the basket · 1 of 1'), findsOneWidget);
      expect(adapter.requests, hasLength(calls));
      await tester.tap(key('shopping-list-refresh'));
      await tester.pumpAndSettle();
      expect(find.text('In the basket · 0 of 1'), findsOneWidget);
    },
  );

  testWidgets('Home explains that a saved plan is needed when no plans exist', (
    tester,
  ) async {
    adapter.enqueue(const FakeHttpResponse(statusCode: 200, body: []));
    await pumpApp(tester);
    GoRouter.of(tester.element(key('home-screen'))).go('/shopping-list');
    await tester.pumpAndSettle();
    expect(
      find.text('Save a meal plan to prepare your shopping list.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Create a meal plan'));
    await tester.pumpAndSettle();
    expect(key('meal-plan-preview-screen'), findsOneWidget);
  });

  testWidgets('an empty selected plan offers refresh', (tester) async {
    adapter.responseHandler = (request) => FakeHttpResponse(
      statusCode: 200,
      body: request.uri.path == _planPath ? savedPlan() : [],
    );
    await pumpApp(tester);
    await openDirect(tester);
    expect(key('shopping-list-empty'), findsOneWidget);
    await tester.tap(key('shopping-list-refresh'));
    await tester.pumpAndSettle();
    expect(
      adapter.requests.where((r) => r.uri.path == _shoppingPath),
      hasLength(2),
    );
  });

  testWidgets(
    'refresh hides old quantities while pending or failed and Retry reloads',
    (tester) async {
      var reads = 0;
      final pending = Completer<FakeHttpResponse>();
      adapter.responseHandler = (request) {
        if (request.uri.path == _planPath) {
          return FakeHttpResponse(statusCode: 200, body: savedPlan());
        }
        reads++;
        if (reads == 2) return pending.future;
        return FakeHttpResponse(
          statusCode: 200,
          body: [
            shoppingItem(
              name: reads == 1 ? 'Old quantities' : 'Fresh quantities',
            ),
          ],
        );
      };
      await pumpApp(tester);
      await openDirect(tester);
      expect(find.text('Old quantities'), findsOneWidget);
      await tester.tap(key('shopping-list-refresh'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Old quantities'), findsNothing);
      expect(key('shopping-list-loading'), findsOneWidget);
      pending.complete(
        const FakeHttpResponse.error(DioExceptionType.connectionError),
      );
      await tester.pumpAndSettle();
      expect(find.text('Old quantities'), findsNothing);
      await tester.tap(key('shopping-list-retry'));
      await tester.pumpAndSettle();
      expect(find.text('Fresh quantities'), findsOneWidget);
      expect(reads, 3);
    },
  );

  testWidgets('a foreign or deleted plan does not request its shopping rows', (
    tester,
  ) async {
    adapter.enqueue(const FakeHttpResponse(statusCode: 404, body: {}));
    await pumpApp(tester);
    await openDirect(tester);
    expect(key('shopping-list-retry'), findsOneWidget);
    expect(adapter.requests.single.uri.path, _planPath);
    expect(find.text('Chosen plan'), findsNothing);
  });

  testWidgets(
    'a long list and long names scroll on a narrow screen with large text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final rows = [
        for (var i = 0; i < 120; i++)
          shoppingItem(
            id: 'ingredient-$i',
            name: 'Ingredient $i ${List.filled(8, 'long name').join(' ')}',
          ),
      ];
      adapter.responseHandler = (request) => FakeHttpResponse(
        statusCode: 200,
        body: request.uri.path == _planPath ? savedPlan() : rows,
      );
      await pumpApp(tester);
      await openDirect(tester);
      await tester.scrollUntilVisible(
        key('shopping-ingredient-ingredient-119'),
        500,
        maxScrolls: 200,
      );
      expect(key('shopping-ingredient-ingredient-119'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Back cancels a pending plan read before shopping can start', (
    tester,
  ) async {
    final pending = Completer<FakeHttpResponse>();
    adapter.responseHandler = (_) => pending.future;
    await pumpApp(tester);
    await openDirect(tester, settle: false);
    final request = adapter.requests.single;
    expect(request.uri.path, _planPath);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(request.cancelToken?.isCancelled, isTrue);
    pending.complete(FakeHttpResponse(statusCode: 200, body: savedPlan()));
    await tester.pumpAndSettle();
    expect(key('home-screen'), findsOneWidget);
    expect(adapter.requests, hasLength(1));
    expect(key('plan-shopping-list-screen'), findsNothing);
  });

  testWidgets(
    'logout cancels a pending list and a new login loads fresh data',
    (tester) async {
      final pending = Completer<FakeHttpResponse>();
      var shoppingReads = 0;
      adapter.responseHandler = (request) {
        if (request.uri.path == _planPath) {
          return FakeHttpResponse(statusCode: 200, body: savedPlan());
        }
        shoppingReads++;
        return shoppingReads == 1
            ? pending.future
            : FakeHttpResponse(
                statusCode: 200,
                body: [shoppingItem(name: 'New session ingredient')],
              );
      };
      await pumpApp(tester);
      await openDirect(tester, settle: false);
      final old = adapter.requests.last;
      expect(old.cancelToken?.isCancelled, isFalse);
      await container.read(authControllerProvider.notifier).logout();
      await tester.pumpAndSettle();
      expect(old.cancelToken?.isCancelled, isTrue);
      expect(key('login-screen'), findsOneWidget);
      await container
          .read(authControllerProvider.notifier)
          .login(email: 'new@example.com', password: 'synthetic');
      await tester.pumpAndSettle();
      await openDirect(tester);
      expect(find.text('New session ingredient'), findsOneWidget);
      pending.complete(
        FakeHttpResponse(
          statusCode: 200,
          body: [shoppingItem(name: 'Old session ingredient')],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Old session ingredient'), findsNothing);
      expect(
        adapter.requests.last.extra[sessionLifetimeKey],
        storage.sessionLifetime,
      );
      expect(old.extra[sessionLifetimeKey], isNot(storage.sessionLifetime));
    },
  );

  for (final route in ['/shopping-list', _route]) {
    testWidgets('unauthenticated $route stays at Login without data requests', (
      tester,
    ) async {
      await pumpApp(tester, authenticated: false);
      GoRouter.of(tester.element(key('login-screen'))).go(route);
      await tester.pumpAndSettle();
      expect(key('login-screen'), findsOneWidget);
      expect(adapter.requests, isEmpty);
    });
  }

  for (final scenario in [
    (
      name: 'the list refreshes when returning with Back after a replacement',
      reopenWithBasket: false,
      confirm: true,
    ),
    (
      name:
          'the list refreshes when reopening via the basket after a replacement',
      reopenWithBasket: true,
      confirm: true,
    ),
    (
      name:
          'closing a replacement preview keeps the current shopping quantities',
      reopenWithBasket: true,
      confirm: false,
    ),
  ]) {
    testWidgets(scenario.name, (tester) async {
      const oldRecipe = 'c7c69d0e-d6c4-48c6-8b0e-3e068af3e96a';
      const newRecipe = 'c775f031-f980-4843-a8fb-a17e4fd86e05';
      final date = DateTime.now()
          .toUtc()
          .add(const Duration(days: 2))
          .toIso8601String()
          .split('T')
          .first;
      final previewId = 'b' * 64;
      var applied = false;
      var reads = 0;
      Map<String, Object?> meal() => {
        'id': 'lunch-item',
        'planned_date': date,
        'meal_type': 'lunch',
        'recipe_id': applied ? newRecipe : oldRecipe,
        'planned_servings': '1',
      };
      const nutrition = {
        'total_calories': '66',
        'total_protein_g': '12.4',
        'total_carbs_g': '0',
        'total_fat_g': '1.44',
      };
      adapter.responseHandler = (request) {
        final path = request.uri.path;
        if (path == _planPath) {
          return FakeHttpResponse(
            statusCode: 200,
            body: {
              ...savedPlan(meals: [meal()]),
              'start_date': date,
              'end_date': date,
            },
          );
        }
        if (path == _shoppingPath) {
          reads++;
          return FakeHttpResponse(
            statusCode: 200,
            body: [
              {
                ...shoppingItem(),
                'required_quantity_g': applied ? '90' : '100',
                'pantry_quantity_g': '0',
                'missing_quantity_g': applied ? '90' : '100',
              },
            ],
          );
        }
        if (path.startsWith('/api/v1/recipes/')) {
          return FakeHttpResponse(
            statusCode: 200,
            body: recipeJson(id: applied ? newRecipe : oldRecipe),
          );
        }
        if (path.endsWith('/replacement-preview')) {
          return FakeHttpResponse(
            statusCode: 200,
            body: {
              'preview_id': previewId,
              'item_id': 'lunch-item',
              ...meal(),
              'recipe_id': newRecipe,
              'recipe_title': 'New lunch',
              'nutrition': nutrition,
              'projected_daily_nutrition': nutrition,
            },
          );
        }
        expect(path, '$_planPath/items/lunch-item/replacement');
        expect(request.method, 'POST');
        expect(request.data, {'preview_id': previewId});
        applied = true;
        return FakeHttpResponse(statusCode: 200, body: meal());
      };
      await pumpApp(tester);
      await openDirect(tester);
      expect(find.text('Needed: 100 g'), findsOneWidget);
      await tester.tap(key('shopping-list-open-plan'));
      await tester.pumpAndSettle();
      expect(key('meal-plan-open-shopping'), findsOneWidget);
      await tester.tap(find.text('Preview replacement'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(scenario.confirm ? 'Confirm replacement' : 'Close'),
      );
      await tester.pumpAndSettle();
      expect(applied, scenario.confirm);
      expect(
        find.text('Replacement saved.'),
        scenario.confirm ? findsOneWidget : findsNothing,
      );
      if (scenario.reopenWithBasket) {
        await tester.tap(key('meal-plan-open-shopping'));
      } else {
        await tester.pageBack();
      }
      await tester.pumpAndSettle();
      expect(key('plan-shopping-list-screen'), findsOneWidget);
      expect(
        find.text(scenario.confirm ? 'Needed: 90 g' : 'Needed: 100 g'),
        findsOneWidget,
      );
      expect(
        find.text(scenario.confirm ? 'Needed: 100 g' : 'Needed: 90 g'),
        findsNothing,
      );
      if (!scenario.confirm) {
        expect(reads, 1);
      } else if (scenario.reopenWithBasket) {
        expect(reads, 2);
      } else {
        // Confirmation and returning to the route can each trigger a refresh.
        expect(reads, inInclusiveRange(2, 3));
      }
    });
  }
}
