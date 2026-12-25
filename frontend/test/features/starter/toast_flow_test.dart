import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/app/router/app_router.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/presentation/welcome_screen.dart';
import 'package:mealio/features/food_log/domain/food_log.dart';
import 'package:mealio/features/food_log/presentation/food_log_day_provider.dart';
import 'package:mealio/features/home/presentation/day_data.dart';
import 'package:mealio/features/meal_plan/domain/meal_plan_nutrition.dart';
import 'package:mealio/features/nutrition/presentation/meal_profile_provider.dart';
import 'package:mealio/features/recipes/presentation/recipe_list_controller.dart';
import 'package:mealio/features/starter/domain/starter_batch.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

import '../../helpers/auth_test_fakes.dart';
import '../../helpers/empty_dashboard.dart';
import '../../helpers/locale_test_fakes.dart';
import 'toast_fixtures.dart';

void main() {
  const batch = ToastBatch(servings: 2);
  late ProviderContainer container;
  late FakeHttpClientAdapter http;
  late FakeSecureStorageService storage;
  late FoodLogDay diary;

  Finder by(String key) => find.byKey(Key(key));

  Future<void> start(
    WidgetTester tester, {
    String language = 'en',
    bool compact = false,
  }) async {
    tester.view.physicalSize = compact
        ? const Size(320, 600)
        : const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = compact ? 2 : 1;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    FlutterSecureStorage.setMockInitialValues({
      'tarelino_starter_seen_v1_${cook.id}': '1',
    });
    storage = FakeSecureStorageService();
    http = FakeHttpClientAdapter();
    diary = const FoodLogDay(
      entries: [],
      nutrition: MealPlanNutrition(
        calories: 0,
        proteinG: 0,
        carbsG: 0,
        fatG: 0,
      ),
    );
    container = ProviderContainer(
      overrides: [
        dayPlanProvider.overrideWith((ref, day) async => null),
        mealProfileProvider.overrideWith((ref) async => mealProfile()),
        foodLogDayProvider.overrideWith((ref, request) async => diary),
        apiClientProvider.overrideWithValue(
          ApiClient(createFakeDio(http), storage: storage),
        ),
        secureStorageServiceProvider.overrideWithValue(storage),
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(restoreHandler: () async => cook),
        ),
        showWelcomeProvider.overrideWith((ref) async => false),
        localeStorageProvider.overrideWithValue(MemoryLocaleStorage(language)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const MealioApp()),
    );
    await tester.pumpAndSettle();
    container.read(appRouterProvider).go('/ideas/cook/toast');
    await tester.pumpAndSettle();
    expect(by('toast-review'), findsOneWidget);
    expect(http.requests, isEmpty);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = by(key);
    if (target.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(tester.element(target), alignment: .5);
      await tester.pumpAndSettle();
    }
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    for (var step = 0; step < 4; step++) {
      await tap(tester, 'cook-action');
    }
  }

  Future<void> checkTapTargets(WidgetTester tester) async {
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  }

  testWidgets('scrolling a recipe keeps text below the status bar', (
    tester,
  ) async {
    const insets = FakeViewPadding(top: 32, bottom: 24);
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    await start(tester);
    final overview = find.byKey(const PageStorageKey('overview-toast'));
    final backTop = tester.getTopLeft(by('recipe-back')).dy;
    expect(backTop, greaterThanOrEqualTo(insets.top));
    await tester.drag(overview, const Offset(0, -460));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(by('recipe-back')).dy, lessThan(backTop));
    expect(tester.getTopLeft(overview).dy, greaterThanOrEqualTo(insets.top));
    final bottom = tester.view.physicalSize.height - insets.bottom;
    expect(
      tester.getBottomLeft(by('cook-action')).dy,
      lessThanOrEqualTo(bottom),
    );
    await tap(tester, 'cook-action');
    expect(tester.getTopLeft(by('step-back')).dy, backTop);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a saved recipe edited elsewhere must be reviewed again', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'more-portions');
    await finish(tester);
    await tap(tester, 'toast-review');
    http.enqueue(
      FakeHttpResponse(
        statusCode: 200,
        body: previewJson(batch, savedId: savedToast),
      ),
    );
    await tap(tester, 'toast-calculate');
    expect(find.text('In my recipes'), findsOneWidget);
    http.enqueue(
      const FakeHttpResponse(
        statusCode: 409,
        body: {
          'detail': {'code': 'recipe_changed'},
        },
      ),
    );
    await tap(tester, 'toast-log');
    expect(find.textContaining('changed or was deleted'), findsOneWidget);
    expect(by('toast-log'), findsNothing);
    expect(by('toast-save'), findsNothing);
    http.enqueue(FakeHttpResponse(statusCode: 200, body: previewJson(batch)));
    await tap(tester, 'toast-retry');
    expect(find.text('Save to my recipes'), findsOneWidget);
    expect(by('toast-log'), findsOneWidget);
    expect(http.requests, hasLength(3));
    expect(http.requests.last.uri.path, endsWith('/preview'));
  });

  testWidgets(
    'More finds a recipe offline and explicitly searches the catalogue in the same language',
    (tester) async {
      await start(tester, language: 'ru');
      container.read(appRouterProvider).go('/home');
      await tester.pumpAndSettle();
      await tap(tester, 'nav-more');
      await tester.enterText(by('day-search'), 'avokádo vajcia');
      await tester.pumpAndSettle();
      expect(by('day-dish-toast'), findsOneWidget);
      expect(http.requests, isEmpty);
      await tap(tester, 'day-dish-toast');
      expect(by('toast-review'), findsOneWidget);
      await tap(tester, 'recipe-back');
      await tester.enterText(by('day-search'), '  яйца  ');
      await tester.pumpAndSettle();
      expect(http.requests, isEmpty);
      final egg = foodIds['eggs']!;
      final product = {
        'id': egg,
        'name': 'Egg (whole, raw, without shell)',
        'category': 'Eggs',
        'created_at': '2026-11-14T10:00:00Z',
        'nutrition_value': {
          'id': 'egg-nutrition',
          'ingredient_id': egg,
          'portion_g': '100',
          'source_name':
              'USDA National Nutrient Database, Standard Reference 28',
          'source_reference': 'USDA SR28, NDB No. 01123',
          'calories': '143',
          'protein_g': '12.56',
          'carbs_g': '0.72',
          'fat_g': '9.51',
        },
      };
      http.enqueue(
        FakeHttpResponse(
          statusCode: 200,
          body: [
            product,
            {
              ...product,
              'id': 'other',
              'name': 'Яйца перепелиные',
              'nutrition_value': null,
            },
          ],
        ),
      );
      await tap(tester, 'day-find-product');
      expect(http.requests.single.method, 'POST');
      expect(http.requests.single.uri.path, '/api/v1/ingredients/search');
      expect(http.requests.single.queryParameters, isEmpty);
      expect(http.requests.single.data, {
        'search': 'яйца',
        'limit': 50,
        'offset': 0,
      });
      expect(
        tester
            .widget<TextField>(by('food-log-ingredient-search'))
            .controller
            ?.text,
        'яйца',
      );
      expect(find.text('Яйца без скорлупы'), findsOneWidget);
      expect(find.text('Яйца перепелиные'), findsOneWidget);
      expect(find.text('USDA SR28 · 143 ккал / 100 г'), findsOneWidget);
      await tap(tester, 'food-log-ingredient-$egg');
      expect(by('food-log-grams'), findsOneWidget);
      expect(find.text('Яйца без скорлупы'), findsOneWidget);
      expect(http.requests, hasLength(1));
    },
  );

  testWidgets(
    'review one egg, save independently, cook and log half of one of two servings',
    (tester) async {
      await start(tester, language: 'ru');
      final l = lookupAppLocalizations(const Locale('ru'));
      await tap(tester, 'more-portions');
      await tap(tester, 'prepare-eggs');
      expect(find.text('1/3'), findsOneWidget);
      await tap(tester, 'toast-review');
      await checkTapTargets(tester);
      await tap(tester, 'toast-eggs-1');
      expect(http.requests, isEmpty);
      const one = ToastBatch(servings: 2, eggs: 1);
      http.enqueue(FakeHttpResponse(statusCode: 200, body: previewJson(one)));
      await tap(tester, 'toast-calculate');
      expect(http.requests.single.data, one.toJson());
      expect(find.text('360,78 ккал'), findsOneWidget);
      expect(find.text('0/3'), findsOneWidget);
      expect(find.text(l.toastOneFinish), findsOneWidget);
      expect(find.text(l.starterPieces(2)), findsOneWidget);
      expect(find.text(l.starterSlices(4)), findsOneWidget);
      expect(by('toast-log'), findsNothing);
      final list = container.listen(recipeListVersionProvider, (_, _) {});
      final original = list.read();
      addTearDown(list.close);
      final pending = Completer<FakeHttpResponse>();
      http.responseHandler = (_) => pending.future;
      final save = tester.widget<OutlinedButton>(by('toast-save')).onPressed!;
      save();
      save();
      await tester.pump();
      expect(tester.widget<FilledButton>(by('cook-action')).onPressed, isNull);
      pending.complete(FakeHttpResponse(statusCode: 200, body: toastJson(one)));
      await tester.pumpAndSettle();
      expect(http.requests, hasLength(2));
      expect(http.requests.last.data, {
        ...one.toJson(),
        'title': l.toastOneTitle,
        'steps': [l.dishToastOne, l.dishToastTwo, l.toastOneFinish],
      });
      expect(find.text(l.toastSaved), findsOneWidget);
      expect(list.read(), isNot(same(original)));
      await tap(tester, 'cook-action');
      await tap(tester, 'step-ingredients');
      expect(find.text(l.starterPieces(2)), findsOneWidget);
      await tap(tester, 'cook-action');
      await tap(tester, 'cook-action');
      expect(find.text(l.toastOneFinish), findsOneWidget);
      await tap(tester, 'cook-action');
      expect(http.requests, hasLength(2));
      expect(find.text('Всего 4 тоста'), findsOneWidget);
      expect(find.text('2 тоста · 1 порция'), findsOneWidget);
      expect(find.byTooltip('Добавить один тост'), findsOneWidget);
      await tap(tester, 'toast-more');
      expect(find.text('3 тоста · 1,5 порции'), findsOneWidget);
      expect(find.text('541,17 ккал'), findsOneWidget);
      await tap(tester, 'toast-more');
      expect(tester.widget<IconButton>(by('toast-more')).onPressed, isNull);
      for (var i = 0; i < 3; i++) {
        await tap(tester, 'toast-less');
      }
      expect(tester.widget<IconButton>(by('toast-less')).onPressed, isNull);
      expect(find.text('1 тост · 0,5 порции'), findsOneWidget);
      expect(find.text('180,39 ккал'), findsOneWidget);
      final today = foodLogDayProvider((
        date: DateUtils.dateOnly(DateTime.now()),
        lifetime: storage.sessionLifetime,
      ));
      final day = container.listen(today, (_, _) {});
      addTearDown(day.close);
      await tester.pumpAndSettle();
      expect(day.read().value?.nutrition.calories, 0);
      http.responseHandler = (r) {
        final response = recipeEntryJson(one, 1, r.data as Map);
        final entry = FoodLogEntry.fromJson(response);
        diary = FoodLogDay(entries: [entry], nutrition: entry.nutrition);
        return FakeHttpResponse(statusCode: 201, body: response);
      };
      final log = tester.widget<FilledButton>(by('toast-log')).onPressed!;
      log();
      log();
      await tester.pumpAndSettle();
      expect(http.requests, hasLength(3));
      expect(http.requests.last.uri.path, '/api/v1/food-log');
      expect(http.requests.last.data['recipe_id'], savedToast);
      expect(http.requests.last.data['servings'], '0.5');
      expect(
        http.requests.last.data['expected_recipe_updated_at'],
        '2026-11-14T10:00:00.000Z',
      );
      expect(http.requests.last.data['ingredients'], isNull);
      expect(find.text(l.toastLogged), findsOneWidget);
      expect(find.text('1 тост · 0,5 порции'), findsOneWidget);
      await checkTapTargets(tester);
      expect(day.read().value?.nutrition.calories, 180.39);
      expect(by('toast-log'), findsNothing);
      await tap(tester, 'step-back');
      await tap(tester, 'cook-action');
      expect(by('toast-log'), findsNothing);
      await tap(tester, 'cook-action');
      expect(by('home-screen'), findsOneWidget);
      expect(find.text('180,39'), findsOneWidget);
      expect(http.requests, hasLength(3));
    },
  );

  testWidgets(
    'a lost diary response freezes title, time, quantity and key through a language change',
    (tester) async {
      await start(tester);
      await tap(tester, 'more-portions');
      await finish(tester);
      expect(http.requests, isEmpty);
      await tap(tester, 'toast-review');
      http.enqueue(FakeHttpResponse(statusCode: 200, body: previewJson(batch)));
      await tap(tester, 'toast-calculate');
      await tap(tester, 'toast-less');
      http.enqueue(
        const FakeHttpResponse.error(DioExceptionType.receiveTimeout),
      );
      await tap(tester, 'toast-log');
      expect(find.text('Retry'), findsOneWidget);
      expect(tester.widget<IconButton>(by('toast-more')).onPressed, isNull);
      expect(by('toast-edit'), findsNothing);
      final sent = http.requests.last.data;
      expect(sent['request_id'], isNotEmpty);
      expect(sent['title'], 'Avocado & egg toast');
      await container
          .read(localeControllerProvider.notifier)
          .setLocale(const Locale('uk'));
      await tester.pumpAndSettle();
      await tap(tester, 'step-back');
      await tap(tester, 'cook-action');
      http.responseHandler = (r) => FakeHttpResponse(
        statusCode: 201,
        body: mealJson(batch, 1, r.data as Map),
      );
      await tap(tester, 'toast-log');
      expect(http.requests, hasLength(3));
      expect(http.requests.last.data, sent);
      expect(find.text('Записано в щоденник'), findsOneWidget);
      expect(by('toast-log'), findsNothing);
    },
  );

  testWidgets(
    'cancel and invalid paste do not change the draft, a confirmed edit uses exact weights',
    (tester) async {
      await start(tester);
      await tap(tester, 'more-portions');
      await tap(tester, 'toast-review');
      await tap(tester, 'toast-eggs-1');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Avocado & egg toast'), findsOneWidget);
      await tap(tester, 'toast-review');
      await tap(tester, 'toast-eggs-1');
      await tester.enterText(by('toast-grams-bread'), '-12');
      await tester.enterText(by('toast-grams-avocado'), '501');
      await tester.enterText(by('toast-grams-eggs'), '0.5');
      await tap(tester, 'toast-calculate');
      expect(find.textContaining('Enter a whole number'), findsNWidgets(3));
      expect(http.requests, isEmpty);
      await tester.enterText(by('toast-grams-bread'), '35');
      await tester.enterText(by('toast-grams-avocado'), '81');
      await tester.enterText(by('toast-grams-eggs'), '49');
      http.enqueue(
        FakeHttpResponse(statusCode: 200, body: previewJson(customToast)),
      );
      await tap(tester, 'toast-calculate');
      expect(http.requests.single.data, customToast.toJson());
      expect(find.text('162 g'), findsOneWidget);
      expect(find.text('376.07 kcal'), findsOneWidget);
      await tap(tester, 'toast-edit');
      expect(
        tester.widget<TextFormField>(by('toast-grams-bread')).initialValue,
        '35',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      http.enqueue(
        FakeHttpResponse(
          statusCode: 200,
          body: previewJson(customToast.resize(1)),
        ),
      );
      await tap(tester, 'fewer-portions');
      expect(http.requests.last.data, customToast.resize(1).toJson());
      expect(find.text('81 g'), findsOneWidget);
      await finish(tester);
      await tap(tester, 'cook-action');
      expect(http.requests, hasLength(2));
    },
  );

  testWidgets(
    'offline and old backend keep the new portions cookable without any writes',
    (tester) async {
      await start(tester);
      await tap(tester, 'toast-review');
      await tap(tester, 'toast-eggs-1');
      http.enqueue(
        const FakeHttpResponse.error(DioExceptionType.connectionError),
      );
      await tap(tester, 'toast-calculate');
      expect(by('toast-retry'), findsOneWidget);
      expect(by('toast-save'), findsNothing);
      final l = lookupAppLocalizations(const Locale('en'));
      expect(find.text(l.toastSinglePrep), findsOneWidget);
      expect(find.text(l.toastSinglePoach), findsOneWidget);
      await finish(tester);
      expect(by('toast-log'), findsNothing);
      http.enqueue(
        const FakeHttpResponse(
          statusCode: 404,
          body: {'detail': 'do not show'},
        ),
      );
      await tap(tester, 'toast-retry');
      expect(find.textContaining('do not show'), findsNothing);
      expect(find.textContaining('1 egg per serving'), findsOneWidget);
      await tap(tester, 'cook-action');
      expect(by('home-screen'), findsOneWidget);
      expect(http.requests, hasLength(2));
      expect(
        http.requests.every((r) => r.uri.path.endsWith('/preview')),
        isTrue,
      );
    },
  );

  for (final language in ['ru', 'uk', 'sk', 'en']) {
    testWidgets('compact 320px, 2x text and keyboard in $language', (
      tester,
    ) async {
      await start(tester, language: language, compact: true);
      await tap(tester, 'toast-review');
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.enterText(by('toast-grams-eggs'), '50');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      http.enqueue(
        FakeHttpResponse(
          statusCode: 200,
          body: previewJson(const ToastBatch()),
        ),
      );
      await tap(tester, 'toast-calculate');
      expect(by('toast-save'), findsOneWidget);
      await finish(tester);
      await tap(tester, 'toast-less');
      expect(by('toast-log'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
