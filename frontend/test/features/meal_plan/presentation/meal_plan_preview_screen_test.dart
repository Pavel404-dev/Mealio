import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/config/app_config.dart';
import 'package:mealio/core/localization/l10n.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/presentation/auth_controller.dart';
import 'package:mealio/features/meal_plan/presentation/meal_plan_result_widgets.dart';

import '../../../helpers/auth_test_fakes.dart';
import '../../../helpers/locale_test_fakes.dart';
import '../../../helpers/recipe_test_fakes.dart';

const _recipeId = 'c7c69d0e-d6c4-48c6-8b0e-3e068af3e96a';
const _secondRecipeId = 'c775f031-f980-4843-a8fb-a17e4fd86e05';
const _savedPlanId = 'd2d241dc-1b06-4873-847a-8f23919daaa6';

class _TestConfig extends AppConfig {
  const _TestConfig();

  @override
  String get apiBaseUrl => 'http://test.local/api/v1';
}

FakeHttpResponse previewFor(
  RequestOptions options, {
  String recipeId = _recipeId,
  String calories = '103.13',
  bool includeMealNutrition = false,
}) {
  final payload = options.data as Map<String, Object>;
  return FakeHttpResponse(
    statusCode: 200,
    body: {
      'items': [
        for (final slot in payload['meal_types']! as List<String>)
          {
            'recipe_id': recipeId,
            'planned_date': payload['planned_date'],
            'meal_type': slot,
            'planned_servings': '1.25',
            if (includeMealNutrition) 'nutrition': nutritionJson(calories),
          },
      ],
      'nutrition': nutritionJson(calories),
      'target_fit': {'status': 'not_evaluated', 'tolerance_percent': 10},
    },
  );
}

Map<String, String> nutritionJson(String calories) => {
  'total_calories': calories,
  'total_protein_g': '19.38',
  'total_carbs_g': '0.00',
  'total_fat_g': '2.25',
};

void main() {
  late FakeHttpClientAdapter adapter;
  late ProviderContainer container;

  Finder key(String name) => find.byKey(Key(name));
  final generate = key('meal-plan-preview-generate');
  final save = key('meal-plan-save');

  setUp(() => adapter = FakeHttpClientAdapter());

  Future<void> pumpApp(
    WidgetTester tester, {
    bool authenticated = true,
    String locale = 'en',
  }) async {
    final storage = FakeSecureStorageService(
      accessToken: 'test-access',
      refreshToken: 'test-refresh',
    );
    final auth = FakeAuthRepository(
      restoreHandler: () async => authenticated ? testAuthUser : null,
      logoutHandler: () => storage.deleteTokenPair(),
    );
    container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(const _TestConfig()),
        apiClientProvider.overrideWithValue(
          ApiClient(createFakeDio(adapter), storage: storage),
        ),
        authRepositoryProvider.overrideWithValue(auth),
        secureStorageServiceProvider.overrideWithValue(storage),
        localeStorageProvider.overrideWithValue(MemoryLocaleStorage(locale)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const MealioApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openPreview(WidgetTester tester) async {
    await tester.scrollUntilVisible(key('meal-plan-card'), 200);
    await tester.tap(key('meal-plan-card'));
    await tester.pumpAndSettle();
    expect(key('meal-plan-preview-screen'), findsOneWidget);
  }

  Future<void> chooseDate(WidgetTester tester, DateTime date) async {
    final dateButton = key('meal-plan-preview-date');
    await tester.ensureVisible(dateButton);
    await tester.tap(dateButton);
    await tester.pumpAndSettle();
    final dialog = find.byType(DatePickerDialog);
    final labels = MaterialLocalizations.of(tester.element(dialog));
    await tester.tap(find.byTooltip(labels.inputDateModeButtonLabel));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      labels.formatCompactDate(date),
    );
    await tester.tap(find.text(labels.okButtonLabel));
    await tester.pumpAndSettle();
    expect(find.text(labels.formatFullDate(date)), findsOneWidget);
  }

  Future<MaterialLocalizations> chooseRange(
    WidgetTester tester,
    DateTime start,
    DateTime end,
  ) async {
    final rangeButton = key('meal-plan-preview-date-range');
    await tester.ensureVisible(rangeButton);
    await tester.tap(rangeButton);
    await tester.pumpAndSettle();
    final dialog = find.byType(DateRangePickerDialog);
    final labels = MaterialLocalizations.of(tester.element(dialog));
    await tester.tap(find.byTooltip(labels.inputDateModeButtonLabel));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, labels.formatCompactDate(start));
    await tester.enterText(fields.last, labels.formatCompactDate(end));
    await tester.tap(find.text(labels.okButtonLabel));
    await tester.pumpAndSettle();
    return labels;
  }

  Future<void> submitPreview(WidgetTester tester) async {
    await tester.ensureVisible(generate);
    await tester.tap(generate);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'opens from Home, blocks double taps, retries and renders a day',
    (tester) async {
      final pending = Completer<FakeHttpResponse>();
      var submits = 0;
      adapter.responseHandler = (request) {
        if (request.method == 'GET') {
          expect(request.path, '/recipes/$_recipeId');
          return FakeHttpResponse(
            statusCode: 200,
            body: recipeJson(id: _recipeId, title: 'Test recipe'),
          );
        }
        submits += 1;
        return submits == 1
            ? pending.future
            : previewFor(request, includeMealNutrition: true);
      };
      await pumpApp(tester);
      await openPreview(tester);
      expect(adapter.requests, isEmpty);
      await tester.tap(key('meal-plan-slot-breakfast'));
      await tester.pump();
      await tester.tap(key('meal-plan-slot-dinner'));
      await tester.pump();
      await tester.tap(generate);
      await tester.tap(generate);
      await tester.tap(key('meal-plan-slot-snack'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Generating preview…'), findsOneWidget);
      expect(
        tester.widget<FilterChip>(key('meal-plan-slot-snack')).selected,
        isFalse,
      );
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.first.data['meal_types'], ['lunch']);
      final firstKey = adapter.requests.first.headers['Idempotency-Key'];
      expect(
        firstKey,
        isA<String>().having((value) => value.length, 'length', 32),
      );

      pending.complete(
        const FakeHttpResponse.error(DioExceptionType.connectionError),
      );
      await tester.pumpAndSettle();
      expect(key('meal-plan-preview-error'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      await tester.tap(generate);
      await tester.pumpAndSettle();
      expect(adapter.requests[1].headers['Idempotency-Key'], firstKey);
      expect(adapter.requests[1].data, adapter.requests[0].data);
      expect(key('meal-plan-preview-result'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Test recipe'), 150);
      expect(find.text('Planned servings 1.25'), findsOneWidget);
      final mealNutrition = find.descendant(
        of: key('meal-plan-preview-lunch'),
        matching: find.byType(MealPlanItemNutrition),
      );
      expect(mealNutrition, findsOneWidget);
      expect(
        find.descendant(
          of: mealNutrition,
          matching: find.text('Calories (kcal): 103.13'),
        ),
        findsOneWidget,
      );
      expect(find.text('Calories (kcal): 103.13'), findsNWidgets(2));
      await tester.ensureVisible(generate);
      await tester.tap(generate);
      await tester.pumpAndSettle();
      expect(adapter.requests[3].headers['Idempotency-Key'], isNot(firstKey));
      expect(
        adapter.requests
            .where((request) => request.method == 'POST')
            .every(
              (request) =>
                  request.uri.path == '/api/v2/meal-plans/ai/generate-preview',
            ),
        isTrue,
      );
    },
  );

  for (final locale in ['en', 'ru', 'uk', 'sk']) {
    testWidgets(
      '$locale explains missing coverage and keeps the selected day',
      (tester) async {
        adapter.responseHandler = (_) => const FakeHttpResponse(
          statusCode: 422,
          headers: {
            'x-mealio-reason': ['insufficient_allergen_coverage'],
            'x-mealio-missing-slots': ['dinner,untrusted'],
          },
          body: {'detail': 'untrusted'},
        );
        await pumpApp(tester, locale: locale);
        await openPreview(tester);
        final date = DateUtils.addDaysToDate(DateTime.now(), 2);
        await chooseDate(tester, date);
        await tester.ensureVisible(generate);
        await tester.tap(generate);
        await tester.pumpAndSettle();
        final message = key('meal-plan-preview-error');
        final context = tester.element(message);
        final l = context.l10n;
        expect(find.textContaining(l.suggestionAllergens), findsOneWidget);
        final missing = l.mealPlanMissingMeals(
          mealPlanSlotLabel(context, 'dinner'),
        );
        expect(find.textContaining(missing), findsOneWidget);
        expect(find.textContaining('untrusted'), findsNothing);
        final edit = find.text(l.mealPlanEditMeals);
        await tester.ensureVisible(edit);
        await tester.tap(edit);
        await tester.pumpAndSettle();
        await tester.tap(key('meal-plan-slot-dinner'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(generate);
        await tester.tap(generate);
        await tester.pumpAndSettle();
        expect(
          adapter.requests.last.data['planned_date'],
          date.toIso8601String().split('T').first,
        );
        expect(adapter.requests.last.data['meal_types'], [
          'breakfast',
          'lunch',
        ]);
        expect(adapter.requests.last.data['locale'], locale);
        expect(find.textContaining(missing), findsNothing);
      },
    );
  }

  testWidgets('invalid request is distinct from an empty recipe library', (
    tester,
  ) async {
    adapter.responseHandler = (_) => const FakeHttpResponse(
      statusCode: 422,
      body: {
        'detail': [
          {'msg': 'untrusted'},
        ],
      },
    );
    await pumpApp(tester);
    await openPreview(tester);
    await tester.tap(generate);
    await tester.pumpAndSettle();
    final l = tester.element(generate).l10n;
    expect(find.text(l.mealPlanInvalidParameters), findsOneWidget);
    expect(find.text(l.mealPlanNoEligibleRecipes), findsNothing);
    expect(find.text(l.mealPlanEditMeals), findsOneWidget);
    expect(find.textContaining('untrusted'), findsNothing);
  });

  testWidgets('changing meals after a coverage error starts a new request', (
    tester,
  ) async {
    adapter.responseHandler = (_) => const FakeHttpResponse(
      statusCode: 422,
      body: {'detail': 'Untrusted server detail'},
    );
    await pumpApp(tester);
    await openPreview(tester);
    await tester.tap(generate);
    await tester.pumpAndSettle();
    expect(find.textContaining('suitable saved recipes'), findsOneWidget);
    expect(find.textContaining('Untrusted server detail'), findsNothing);
    await tester.tap(key('meal-plan-slot-snack'));
    await tester.pumpAndSettle();
    expect(key('meal-plan-preview-error'), findsNothing);
    await tester.tap(generate);
    await tester.pumpAndSettle();
    expect(adapter.requests.last.data['meal_types'], [
      'breakfast',
      'lunch',
      'dinner',
      'snack',
    ]);
    expect(
      adapter.requests.last.headers['Idempotency-Key'],
      isNot(adapter.requests.first.headers['Idempotency-Key']),
    );
  });

  testWidgets('restores each date with its own meals, recipe and totals', (
    tester,
  ) async {
    final first = DateUtils.addDaysToDate(DateTime.now(), 2);
    final second = DateUtils.addDaysToDate(first, 1);
    final dates = [
      first.toIso8601String().split('T').first,
      second.toIso8601String().split('T').first,
    ];
    final lunch = key('meal-plan-slot-lunch');
    final dinner = key('meal-plan-slot-dinner');
    adapter.responseHandler = (request) {
      if (request.method == 'GET') {
        final id = request.uri.pathSegments.last;
        return FakeHttpResponse(
          statusCode: 200,
          body: recipeJson(
            id: id,
            title: id == _recipeId ? 'First day recipe' : 'Second day recipe',
          ),
        );
      }
      return request.data['planned_date'] == dates.last
          ? previewFor(request, recipeId: _secondRecipeId, calories: '206.25')
          : previewFor(request);
    };
    await pumpApp(tester);
    await openPreview(tester);

    await chooseDate(tester, first);
    await tester.tap(key('meal-plan-slot-breakfast'));
    await tester.pump();
    await tester.tap(dinner);
    await tester.pump();
    await submitPreview(tester);

    await chooseDate(tester, second);
    expect(key('meal-plan-preview-result'), findsNothing);
    expect(tester.widget<FilterChip>(lunch).selected, isTrue);
    await tester.tap(lunch);
    await tester.pump();
    await tester.tap(dinner);
    await tester.pump();
    await submitPreview(tester);

    final posts = adapter.requests.where((request) => request.method == 'POST');
    expect(posts.map((request) => request.data['planned_date']), dates);
    expect(posts.map((request) => request.data['meal_types']), [
      ['lunch'],
      ['dinner'],
    ]);
    final requestCount = adapter.requests.length;

    await chooseDate(tester, first);
    expect(tester.widget<FilterChip>(lunch).selected, isTrue);
    expect(tester.widget<FilterChip>(dinner).selected, isFalse);
    expect(find.text('Calories (kcal): 103.13'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('First day recipe'), 100);
    expect(find.text('Second day recipe'), findsNothing);

    await chooseDate(tester, second);
    expect(tester.widget<FilterChip>(lunch).selected, isFalse);
    expect(tester.widget<FilterChip>(dinner).selected, isTrue);
    expect(find.text('Calories (kcal): 206.25'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Second day recipe'), 100);
    expect(find.text('First day recipe'), findsNothing);

    await tester.ensureVisible(dinner);
    await tester.tap(dinner);
    await tester.pumpAndSettle();
    expect(key('meal-plan-preview-result'), findsNothing);
    await chooseDate(tester, first);
    expect(find.text('Calories (kcal): 103.13'), findsOneWidget);
    expect(adapter.requests, hasLength(requestCount));
  });

  testWidgets('returning to a failed date retries the original request', (
    tester,
  ) async {
    final first = DateTime(2026, 11, 26);
    adapter.responseHandler = (request) {
      if (request.method == 'GET') {
        return FakeHttpResponse(
          statusCode: 200,
          body: recipeJson(id: _recipeId, title: 'Test recipe'),
        );
      }
      return adapter.requests.length == 1
          ? const FakeHttpResponse.error(DioExceptionType.connectionError)
          : previewFor(request);
    };
    await pumpApp(tester);
    await openPreview(tester);
    await chooseDate(tester, first);
    await submitPreview(tester);
    expect(find.text('Retry'), findsOneWidget);
    final original = adapter.requests.single;

    await chooseDate(tester, DateTime(2026, 11, 27));
    expect(key('meal-plan-preview-error'), findsNothing);
    expect(find.text('Generate preview'), findsOneWidget);
    await chooseDate(tester, first);
    expect(find.text('Retry'), findsOneWidget);
    expect(adapter.requests, hasLength(1));

    await submitPreview(tester);
    final retry = adapter.requests[1];
    expect(retry.data, original.data);
    expect(
      retry.headers['Idempotency-Key'],
      original.headers['Idempotency-Key'],
    );
    expect(key('meal-plan-preview-result'), findsOneWidget);
  });

  testWidgets('generates two days once and retries only the failed day', (
    tester,
  ) async {
    final firstDate = DateTime.utc(2026, 12, 31);
    final secondDate = DateTime.utc(2027, 1, 1);
    final firstDay = find.byKey(ValueKey(firstDate));
    final secondDay = find.byKey(ValueKey(secondDate));
    final first = Completer<FakeHttpResponse>();
    final second = Completer<FakeHttpResponse>();
    final posts = <RequestOptions>[];
    adapter.responseHandler = (request) {
      if (request.method == 'GET') {
        final id = request.uri.pathSegments.last;
        return FakeHttpResponse(
          statusCode: 200,
          body: recipeJson(
            id: id,
            title: id == _recipeId ? 'First day lunch' : 'Second day lunch',
          ),
        );
      }
      posts.add(request);
      return switch (posts.length) {
        1 => first.future,
        2 => second.future,
        _ => previewFor(request, recipeId: _secondRecipeId, calories: '206.25'),
      };
    };
    await pumpApp(tester);
    await openPreview(tester);
    await chooseRange(tester, firstDate, secondDate);
    await tester.tap(key('meal-plan-slot-breakfast'));
    await tester.pump();
    await tester.tap(key('meal-plan-slot-dinner'));
    await tester.pump();
    await tester.ensureVisible(generate);
    await tester.tap(generate);
    await tester.tap(generate);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(posts, hasLength(1));
    expect(posts.single.data['planned_date'], '2026-12-31');
    expect(find.text('Generating preview…'), findsOneWidget);

    first.complete(previewFor(posts.single));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(posts.map((request) => request.data['planned_date']), [
      '2026-12-31',
      '2027-01-01',
    ]);
    expect(posts.map((request) => request.data['meal_types']), [
      ['lunch'],
      ['lunch'],
    ]);
    expect(
      posts[1].headers['Idempotency-Key'],
      isNot(posts[0].headers['Idempotency-Key']),
    );
    expect(
      find.descendant(of: firstDay, matching: find.text('First day lunch')),
      findsOneWidget,
    );

    second.complete(
      const FakeHttpResponse.error(DioExceptionType.connectionError),
    );
    await tester.pumpAndSettle();
    final retry = find
        .descendant(of: secondDay, matching: find.text('Retry'))
        .hitTestable();
    final firstCalories = find.descendant(
      of: firstDay,
      matching: find.text('Calories (kcal): 103.13'),
    );
    expect(firstCalories, findsOneWidget);
    expect(
      find.bySemanticsIdentifier('meal-plan-preview-day-2026-12-31'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier('meal-plan-preview-day-2027-01-01'),
      findsNothing,
    );
    await tester.scrollUntilVisible(retry, 120);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(posts, hasLength(3));
    expect(posts[2].data, posts[1].data);
    expect(
      posts[2].headers['Idempotency-Key'],
      posts[1].headers['Idempotency-Key'],
    );
    expect(retry, findsNothing);
    final secondCalories = find.descendant(
      of: secondDay,
      matching: find.text('Calories (kcal): 206.25'),
    );
    await tester.scrollUntilVisible(firstCalories, -120);
    expect(firstCalories, findsOneWidget);
    await tester.scrollUntilVisible(secondCalories, 120);
    expect(secondCalories, findsOneWidget);
    expect(
      find.bySemanticsIdentifier('meal-plan-preview-day-2027-01-01'),
      findsOneWidget,
    );
    expect(
      find.descendant(of: secondDay, matching: find.text('Second day lunch')),
      findsOneWidget,
    );
  });

  testWidgets(
    'a missing meal on the last day returns to the same range and selection',
    (tester) async {
      adapter.responseHandler = (_) => const FakeHttpResponse(
        statusCode: 422,
        headers: {
          'x-mealio-reason': ['insufficient_allergen_coverage'],
          'x-mealio-missing-slots': ['lunch'],
        },
        body: {'detail': 'untrusted'},
      );
      await pumpApp(tester);
      await openPreview(tester);
      final first = DateTime.utc(2026, 12, 1);
      final last = DateTime.utc(2026, 12, 5);
      await chooseRange(tester, first, last);
      await tester.ensureVisible(key('meal-plan-slot-dinner'));
      await tester.tap(key('meal-plan-slot-dinner'));
      await tester.pumpAndSettle();
      final l = tester.element(generate).l10n;
      await submitPreview(tester);
      final edit = find.descendant(
        of: find.byKey(ValueKey(last)),
        matching: find.text(l.mealPlanEditMeals),
      );
      await tester.scrollUntilVisible(edit, 160);
      await tester.pumpAndSettle();
      expect(find.text(l.mealPlanMissingMeals(l.mealPlanLunch)), findsWidgets);
      expect(find.textContaining('untrusted'), findsNothing);
      expect(adapter.requests, hasLength(5));
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(key('meal-plan-slot-lunch').hitTestable(), findsOneWidget);
      await tester.tap(key('meal-plan-slot-lunch'));
      await tester.pumpAndSettle();
      await submitPreview(tester);
      expect(adapter.requests, hasLength(10));
      for (final (i, request) in adapter.requests.skip(5).indexed) {
        expect(
          request.data['planned_date'],
          adapter.requests[i].data['planned_date'],
        );
        expect(request.data['meal_types'], ['breakfast']);
      }
    },
  );

  testWidgets('a date range includes at most five calendar days', (
    tester,
  ) async {
    adapter.responseHandler = (request) => request.method == 'GET'
        ? FakeHttpResponse(
            statusCode: 200,
            body: recipeJson(id: _recipeId, title: 'Test recipe'),
          )
        : previewFor(request);
    await pumpApp(tester);
    await openPreview(tester);
    final labels = await chooseRange(
      tester,
      DateTime(2026, 12, 30),
      DateTime(2027, 1, 4),
    );
    final dialog = find.byType(DateRangePickerDialog);
    expect(dialog, findsOneWidget);
    expect(find.text(labels.dateOutOfRangeLabel), findsOneWidget);
    expect(adapter.requests, isEmpty);
    final fields = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.enterText(
      fields.last,
      labels.formatCompactDate(DateTime(2027, 1, 3)),
    );
    await tester.tap(find.text(labels.okButtonLabel));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    await submitPreview(tester);
    expect(
      adapter.requests
          .where((request) => request.method == 'POST')
          .map((request) => request.data['planned_date']),
      ['2026-12-30', '2026-12-31', '2027-01-01', '2027-01-02', '2027-01-03'],
    );
  });

  testWidgets('logout cancels the remaining days of a pending range', (
    tester,
  ) async {
    final pending = Completer<FakeHttpResponse>();
    adapter.responseHandler = (_) => pending.future;
    await pumpApp(tester);
    await openPreview(tester);
    await chooseRange(tester, DateTime(2026, 12, 1), DateTime(2026, 12, 2));
    await tester.tap(generate);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(adapter.requests, hasLength(1));
    await container.read(authControllerProvider.notifier).logout();
    await tester.pumpAndSettle();
    pending.complete(previewFor(adapter.requests.single));
    await tester.pumpAndSettle();
    expect(key('login-screen'), findsOneWidget);
    expect(key('meal-plan-preview-result'), findsNothing);
    expect(adapter.requests, hasLength(1));
  });

  testWidgets('retries the same save and opens both days after app restart', (
    tester,
  ) async {
    final pendingResponse = Completer<FakeHttpResponse>();
    final saves = <RequestOptions>[];
    final nutritionByDate = {
      '2026-12-31': nutritionJson('103.13'),
      '2027-01-01': nutritionJson('206.25'),
    };
    Map<String, Object?>? savedPlan;
    adapter.responseHandler = (request) {
      final path = request.uri.path;
      if (path.endsWith('/generate-preview')) return previewFor(request);
      if (path == '/api/v2/meal-plans' && request.method == 'POST') {
        saves.add(request);
        savedPlan ??= {
          ...request.data as Map<String, Object?>,
          'id': _savedPlanId,
        };
        return saves.length == 1
            ? pendingResponse.future
            : FakeHttpResponse(statusCode: 201, body: savedPlan);
      }
      if (path == '/api/v2/meal-plans') {
        return FakeHttpResponse(statusCode: 200, body: [savedPlan]);
      }
      if (path == '/api/v2/meal-plans/$_savedPlanId') {
        expect(request.queryParameters, {
          'include_nutrition': true,
          'include_food_log': true,
        });
        return FakeHttpResponse(
          statusCode: 200,
          body: {
            ...savedPlan!,
            'items': [
              for (final meal
                  in savedPlan!['items']! as List<Map<String, Object>>)
                {...meal, 'nutrition': nutritionByDate[meal['planned_date']]},
            ],
            'daily_nutrition': [
              for (final day in nutritionByDate.entries)
                {'date': day.key, ...day.value},
            ],
          },
        );
      }
      expect(path, '/api/v1/recipes/$_recipeId');
      return FakeHttpResponse(
        statusCode: 200,
        body: recipeJson(id: _recipeId, title: 'Saved lunch recipe'),
      );
    };

    await pumpApp(tester);
    await openPreview(tester);
    await chooseRange(tester, DateTime(2026, 12, 31), DateTime(2027, 1, 1));
    await tester.tap(key('meal-plan-slot-breakfast'));
    await tester.pump();
    await tester.tap(key('meal-plan-slot-dinner'));
    await tester.pump();
    await submitPreview(tester);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.tap(save);
    await tester.pump(const Duration(milliseconds: 1));
    expect(saves, hasLength(1));
    expect(find.text('Saving plan…'), findsOneWidget);
    expect(saves.single.data, {
      'title': 'Meal Plan',
      'start_date': '2026-12-31',
      'end_date': '2027-01-01',
      'items': [
        for (final date in ['2026-12-31', '2027-01-01'])
          {
            'planned_date': date,
            'meal_type': 'lunch',
            'recipe_id': _recipeId,
            'planned_servings': '1.25',
          },
      ],
    });

    pendingResponse.complete(
      const FakeHttpResponse.error(DioExceptionType.connectionError),
    );
    await tester.pumpAndSettle();
    expect(key('meal-plan-save-error'), findsOneWidget);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saves, hasLength(2));
    expect(saves.last.data, saves.first.data);
    expect(
      saves.last.headers['Idempotency-Key'],
      saves.first.headers['Idempotency-Key'],
    );
    expect(key('saved-meal-plan-screen'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Open saved plan'), findsOneWidget);
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(key('saved-meal-plan-screen'), findsOneWidget);
    expect(saves, hasLength(2));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await pumpApp(tester);
    await openPreview(tester);
    await tester.tap(key('meal-plan-open-saved'));
    await tester.pumpAndSettle();
    expect(key('saved-meal-plans-screen'), findsOneWidget);
    await tester.tap(
      find.bySemanticsIdentifier('saved-meal-plan-item-$_savedPlanId'),
    );
    await tester.pumpAndSettle();
    expect(key('saved-meal-plan-screen'), findsOneWidget);
    expect(find.text('Calories (kcal): 103.13'), findsNWidgets(2));
    final secondMeal = find.descendant(
      of: find.byType(MealPlanItemNutrition),
      matching: find.text('Calories (kcal): 206.25'),
    );
    await tester.scrollUntilVisible(secondMeal, 140);
    expect(secondMeal, findsOneWidget);
    expect(find.text('Saved lunch recipe'), findsWidgets);
    expect(find.text('Planned servings 1.25'), findsWidgets);
    expect(saves, hasLength(2));
  });

  group('ate as planned', () {
    const planPath = '/api/v2/meal-plans/$_savedPlanId';
    const action = '$planPath/items/lunch-1/eaten';
    final button = key('meal-plan-eaten-lunch-1');
    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    final date = today.toIso8601String().split('T').first;
    final entry = {
      'source': 'recipe',
      'id': 'receipt',
      'title': 'Saved lunch',
      'recipe_id': _recipeId,
      'consumed_at': now.toUtc().toIso8601String(),
      'servings': '1.25',
      'nutrition': nutritionJson('103.13'),
    };
    final receipt = FakeHttpResponse(
      statusCode: 200,
      body: {
        'item_id': 'lunch-1',
        'entry': entry,
        'daily_nutrition': {
          'total_calories': '448.13',
          'total_protein_g': '67.90',
          'total_carbs_g': '21.15',
          'total_fat_g': '7.88',
        },
      },
    );

    late List<RequestOptions> writes;
    late Completer<FakeHttpResponse> pending;
    late bool logged;
    late int diaryReads;

    setUp(() {
      writes = [];
      logged = false;
      diaryReads = 0;
      adapter.responseHandler = (request) {
        switch ((request.method, request.uri.path)) {
          case ('GET', planPath):
            expect(request.queryParameters['include_food_log'], isTrue);
            return FakeHttpResponse(
              statusCode: 200,
              body: {
                'id': _savedPlanId,
                'title': 'Menu',
                'start_date': date,
                'items': [
                  {
                    'id': 'lunch-1',
                    'planned_date': date,
                    'meal_type': 'lunch',
                    'recipe_id': _recipeId,
                    'planned_servings': '1.25',
                    'food_log_entry_id': logged ? 'receipt' : null,
                  },
                ],
                'daily_nutrition': [
                  {'date': date, ...nutritionJson('103.13')},
                ],
              },
            );
          case ('GET', '/api/v1/recipes/$_recipeId'):
            return FakeHttpResponse(
              statusCode: 200,
              body: recipeJson(id: _recipeId, title: 'Saved lunch'),
            );
          case ('POST', action):
            writes.add(request);
            return pending.future;
          case ('GET', '/api/v1/food-log/v3'):
            diaryReads++;
            expect(
              request.queryParameters['start'],
              today.toUtc().toIso8601String(),
            );
            return FakeHttpResponse(
              statusCode: 200,
              body: {
                'entries': [if (logged) entry],
                'nutrition': logged
                    ? entry['nutrition']
                    : {
                        for (final field in nutritionJson('0').keys)
                          field: '0.00',
                      },
              },
            );
          default:
            fail('Unexpected ${request.method} ${request.uri.path}');
        }
      };
    });

    Future<void> openPlan(WidgetTester tester) async {
      pending = Completer<FakeHttpResponse>();
      await pumpApp(tester);
      GoRouter.of(
        tester.element(key('home-screen')),
      ).go('/meal-plan/saved/$_savedPlanId');
      await tester.pumpAndSettle();
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'double tap submits once and immediately separates actual totals from the plan',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await openPlan(tester);
        expect(find.text('Ate as planned'), findsOneWidget);
        await tester.tap(button);
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(writes, hasLength(1));
        expect(tester.widget<TextButton>(button).onPressed, isNull);
        expect(find.text('In diary'), findsNothing);
        pending.complete(receipt);
        await tester.pumpAndSettle();
        expect(find.text('Planned nutrition for the day'), findsOneWidget);
        expect(find.text('Calories (kcal): 103.13'), findsOneWidget);
        expect(find.text('Nutrition logged for the day'), findsOneWidget);
        expect(find.text('Calories (kcal): 448.13'), findsOneWidget);
        expect(find.text('Protein (g): 67.9'), findsOneWidget);
        expect(find.text('Carbs (g): 21.15'), findsOneWidget);
        expect(find.text('Fat (g): 7.88'), findsOneWidget);
        expect(diaryReads, 0);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        expect(find.text('In diary'), findsOneWidget);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(writes, hasLength(1));
      },
    );

    testWidgets('a cached diary day refreshes after marking a meal', (
      tester,
    ) async {
      pending = Completer<FakeHttpResponse>();
      await pumpApp(tester);
      final router = GoRouter.of(tester.element(key('home-screen')));
      router.push('/food-log');
      await tester.pumpAndSettle();
      expect(diaryReads, 1);
      expect(find.text('Calories (kcal): 0'), findsOneWidget);
      router.push('/meal-plan/saved/$_savedPlanId');
      await tester.pumpAndSettle();
      await tester.ensureVisible(button);
      await tester.tap(button);
      logged = true;
      pending.complete(
        FakeHttpResponse(
          statusCode: 200,
          body: {
            'item_id': 'lunch-1',
            'entry': entry,
            'daily_nutrition': entry['nutrition'],
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('In diary'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(diaryReads, 2);
      expect(key('food-log-entry-receipt'), findsOneWidget);
      expect(
        find.descendant(
          of: key('food-log-totals'),
          matching: find.text('Calories (kcal): 103.13'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'reopened plan reads actuals and cannot log the linked item again',
      (tester) async {
        logged = true;
        await openPlan(tester);
        expect(diaryReads, 1);
        expect(find.text('Calories (kcal): 103.13'), findsNWidgets(2));
        expect(find.text('In diary'), findsOneWidget);
        expect(tester.widget<TextButton>(button).onPressed, isNull);
        expect(writes, isEmpty);
      },
    );

    testWidgets('lost response allows retry without an optimistic mark', (
      tester,
    ) async {
      await openPlan(tester);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      pending.complete(
        const FakeHttpResponse.error(DioExceptionType.receiveTimeout),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Unable to connect'), findsOneWidget);
      expect(find.text('In diary'), findsNothing);
      expect(find.text('Nutrition logged for the day'), findsNothing);
      pending = Completer<FakeHttpResponse>()..complete(receipt);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(writes, hasLength(2));
      expect(find.text('In diary'), findsOneWidget);
    });

    testWidgets('logout cancels the mark and ignores late totals', (
      tester,
    ) async {
      await openPlan(tester);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(writes.single.cancelToken?.isCancelled, isFalse);
      await container.read(authControllerProvider.notifier).logout();
      await tester.pumpAndSettle();
      expect(writes.single.cancelToken?.isCancelled, isTrue);
      pending.complete(receipt);
      await tester.pumpAndSettle();
      expect(key('login-screen'), findsOneWidget);
      expect(find.text('In diary'), findsNothing);
      expect(find.text('Calories (kcal): 448.13'), findsNothing);
    });
  });

  testWidgets(
    'previews only a future meal replacement and keeps the saved plan',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now().toUtc();
      final today = DateTime.utc(now.year, now.month, now.day);
      final tomorrow = DateTime.utc(now.year, now.month, now.day + 1);
      String day(DateTime date) => date.toIso8601String().split('T').first;
      final planPath = '/api/v2/meal-plans/$_savedPlanId';
      const futureItem = 'future-item';
      final previewPath = '$planPath/items/$futureItem/replacement-preview';
      final previews = <RequestOptions>[];
      final nextResponse = Completer<FakeHttpResponse>();
      final longTitle = List.filled(12, 'Proposed lunch').join(' ');
      final proposal = FakeHttpResponse(
        statusCode: 200,
        body: {
          'preview_id': 'a' * 64,
          'item_id': futureItem,
          'planned_date': day(tomorrow),
          'meal_type': 'lunch',
          'recipe_id': _secondRecipeId,
          'recipe_title': longTitle,
          'planned_servings': '1.50',
          'nutrition': nutritionJson('92.13'),
          'projected_daily_nutrition': nutritionJson('392.13'),
        },
      );
      adapter.responseHandler = (request) {
        expect(request.method, 'GET');
        final path = request.uri.path;
        if (path == planPath) {
          return FakeHttpResponse(
            statusCode: 200,
            body: {
              'id': _savedPlanId,
              'title': 'Saved test plan',
              'start_date': day(today),
              'end_date': day(tomorrow),
              'items': [
                for (final (date, id, type) in [
                  (today, 'current-item', 'lunch'),
                  (tomorrow, 'legacy-item', 'brunch'),
                  (tomorrow, futureItem, 'lunch'),
                ])
                  {
                    'id': id,
                    'planned_date': day(date),
                    'meal_type': type,
                    'recipe_id': _recipeId,
                    'planned_servings': '1.00',
                  },
              ],
              'daily_nutrition': [],
            },
          );
        }
        if (path == previewPath) {
          previews.add(request);
          return switch (previews.length) {
            1 => const FakeHttpResponse.error(DioExceptionType.connectionError),
            2 => proposal,
            _ => nextResponse.future,
          };
        }
        expect(path, '/api/v1/recipes/$_recipeId');
        return FakeHttpResponse(
          statusCode: 200,
          body: recipeJson(id: _recipeId, title: 'Original lunch'),
        );
      };

      await pumpApp(tester);
      GoRouter.of(
        tester.element(key('home-screen')),
      ).go('/meal-plan/saved/$_savedPlanId');
      await tester.pumpAndSettle();
      expect(key('saved-meal-plan-screen'), findsOneWidget);
      // A local diary button can push the legacy slot below the lazy list's
      // initial viewport when the next UTC day is already today locally.
      final legacy = find.text('brunch');
      await tester.scrollUntilVisible(legacy, 140);
      expect(legacy.hitTestable(), findsOneWidget);
      final action = find.text('Preview replacement');
      expect(action, findsOneWidget);
      expect(
        tester.getTopLeft(action).dy,
        lessThan(tester.getTopLeft(legacy).dy),
      );
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
      expect(previews, isEmpty);

      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(previews, hasLength(1));
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(previews, hasLength(2));
      expect(find.text(longTitle), findsOneWidget);
      expect(find.text('Planned servings 1.5'), findsOneWidget);
      expect(find.text('Projected daily nutrition'), findsOneWidget);
      expect(find.text('Calories (kcal): 92.13'), findsOneWidget);
      final projectedCalories = find.text('Calories (kcal): 392.13');
      await tester.ensureVisible(projectedCalories);
      await tester.pumpAndSettle();
      expect(projectedCalories.hitTestable(), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text(longTitle), findsNothing);
      expect(find.text('Original lunch'), findsWidgets);

      await tester.tap(action);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(previews, hasLength(3));
      expect(previews.last.cancelToken?.isCancelled, isFalse);
      await container.read(authControllerProvider.notifier).logout();
      await tester.pumpAndSettle();
      expect(previews.last.cancelToken?.isCancelled, isTrue);
      nextResponse.complete(proposal);
      await tester.pumpAndSettle();
      expect(key('login-screen'), findsOneWidget);
      expect(find.text(longTitle), findsNothing);
    },
  );

  testWidgets('refreshes a meal logged elsewhere before replacement preview', (
    tester,
  ) async {
    const plan = '/api/v2/meal-plans/$_savedPlanId';
    final date = DateTime.now().toUtc().add(const Duration(days: 1));
    final day = date.toIso8601String().split('T').first;
    var logged = false;
    adapter.responseHandler = (request) {
      expect(request.method, 'GET');
      switch (request.uri.path) {
        case plan:
          return FakeHttpResponse(
            statusCode: 200,
            body: {
              'id': _savedPlanId,
              'title': 'Menu',
              'start_date': day,
              'items': [
                {
                  'id': 'lunch',
                  'planned_date': day,
                  'meal_type': 'lunch',
                  'recipe_id': _recipeId,
                  'food_log_entry_id': logged ? 'receipt' : null,
                },
              ],
              'daily_nutrition': [],
            },
          );
        case '/api/v1/recipes/$_recipeId':
          return FakeHttpResponse(
            statusCode: 200,
            body: recipeJson(id: _recipeId, title: 'Original lunch'),
          );
        case '$plan/items/lunch/replacement-preview':
          logged = true;
          return const FakeHttpResponse(statusCode: 409, body: {});
        case '/api/v1/food-log/v3':
          return FakeHttpResponse(
            statusCode: 200,
            body: {
              'entries': [
                {
                  'id': 'receipt',
                  'title': 'Original lunch',
                  'consumed_at': date.toIso8601String(),
                  'servings': '1',
                  'nutrition': nutritionJson('103.13'),
                },
              ],
              'nutrition': nutritionJson('103.13'),
            },
          );
        default:
          fail('Unexpected ${request.uri.path}');
      }
    };
    await pumpApp(tester);
    GoRouter.of(
      tester.element(key('home-screen')),
    ).go('/meal-plan/saved/$_savedPlanId');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview replacement'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm replacement'), findsNothing);
    expect(find.textContaining('not in your diary'), findsOneWidget);
    expect(find.text('Refresh plan'), findsOneWidget);
    await tester.tap(find.text('Refresh plan'));
    await tester.pumpAndSettle();
    expect(find.text('Original lunch'), findsOneWidget);
    expect(find.text('In diary'), findsOneWidget);
    expect(find.text('Preview replacement'), findsNothing);
    expect(find.text('Calories (kcal): 103.13'), findsOneWidget);
    expect(find.text('Replacement saved.'), findsNothing);
  });

  for (final stale in [false, true]) {
    testWidgets(
      stale
          ? 'refreshes the saved plan after a stale replacement'
          : 'confirms and retries the same replacement and reloads the saved plan',
      (tester) async {
        final now = DateTime.now().toUtc();
        final day = DateTime.utc(
          now.year,
          now.month,
          now.day + 2,
        ).toIso8601String().split('T').first;
        const itemId = 'lunch-item';
        final previewId = 'b' * 64;
        final planPath = '/api/v2/meal-plans/$_savedPlanId';
        final itemPath = '$planPath/items/$itemId';
        final firstSave = Completer<FakeHttpResponse>();
        final saves = <RequestOptions>[];
        var planReads = 0;
        var applied = false;
        Map<String, Object> meal(String recipeId, String servings) => {
          'id': itemId,
          'planned_date': day,
          'meal_type': 'lunch',
          'recipe_id': recipeId,
          'planned_servings': servings,
        };
        adapter.responseHandler = (request) {
          switch (request.uri.path) {
            case '/api/v1/recipes/$_recipeId':
              return FakeHttpResponse(
                statusCode: 200,
                body: recipeJson(id: _recipeId, title: 'Original lunch'),
              );
            case '/api/v1/recipes/$_secondRecipeId':
              return FakeHttpResponse(
                statusCode: 200,
                body: recipeJson(
                  id: _secondRecipeId,
                  title: 'Replacement lunch',
                ),
              );
          }
          if (request.uri.path == planPath) {
            planReads++;
            return FakeHttpResponse(
              statusCode: 200,
              body: {
                'id': _savedPlanId,
                'title': 'Saved lunch plan',
                'start_date': day,
                'end_date': day,
                'items': [
                  applied
                      ? meal(_secondRecipeId, '1.50')
                      : meal(_recipeId, '1'),
                ],
                'daily_nutrition': [
                  {'date': day, ...nutritionJson(applied ? '82.5' : '100')},
                ],
              },
            );
          }
          if (request.uri.path == '$itemPath/replacement-preview') {
            expect(request.method, 'GET');
            return FakeHttpResponse(
              statusCode: 200,
              body: {
                ...meal(_secondRecipeId, '1.50'),
                'preview_id': previewId,
                'item_id': itemId,
                'recipe_title': 'Replacement lunch',
                'nutrition': nutritionJson('82.5'),
                'projected_daily_nutrition': nutritionJson('82.5'),
              },
            );
          }
          expect(request.uri.path, '$itemPath/replacement');
          expect(request.method, 'POST');
          saves.add(request);
          if (stale) return const FakeHttpResponse(statusCode: 409, body: {});
          if (saves.length == 1) return firstSave.future;
          applied = true;
          return FakeHttpResponse(
            statusCode: 200,
            body: meal(_secondRecipeId, '1.50'),
          );
        };

        await pumpApp(tester);
        GoRouter.of(
          tester.element(key('home-screen')),
        ).go('/meal-plan/saved/$_savedPlanId');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Preview replacement'));
        await tester.pumpAndSettle();
        final confirm = find.text('Confirm replacement');
        expect(saves, isEmpty);
        await tester.tap(confirm);
        await tester.tap(confirm);
        await tester.pump(const Duration(milliseconds: 1));
        expect(saves, hasLength(1));
        expect(saves.single.data, {'preview_id': previewId});

        if (stale) {
          await tester.pumpAndSettle();
          expect(confirm, findsNothing);
          expect(
            find.textContaining('This preview is out of date'),
            findsOneWidget,
          );
          await tester.tap(find.text('Refresh plan'));
          await tester.pumpAndSettle();
          expect(planReads, 2);
          expect(find.text('Original lunch'), findsOneWidget);
          expect(find.text('Replacement saved.'), findsNothing);
          return;
        }

        expect(find.text('Saving replacement…'), findsOneWidget);
        firstSave.complete(
          const FakeHttpResponse.error(DioExceptionType.connectionError),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(saves, hasLength(2));
        expect(saves.last.data, saves.first.data);
        expect(planReads, 2);
        expect(find.text('Replacement saved.'), findsOneWidget);
        expect(find.text('Replacement lunch'), findsOneWidget);
        expect(find.text('Calories (kcal): 82.5'), findsOneWidget);
        expect(find.text('Original lunch'), findsNothing);
      },
    );
  }

  testWidgets('a partially generated range saves only its ready dates', (
    tester,
  ) async {
    RequestOptions? saveRequest;
    adapter.responseHandler = (request) {
      final path = request.uri.path;
      if (path.endsWith('/generate-preview')) {
        return request.data['planned_date'] == '2026-12-01'
            ? previewFor(request)
            : const FakeHttpResponse(statusCode: 422, body: {});
      }
      if (path == '/api/v2/meal-plans') {
        saveRequest = request;
        return const FakeHttpResponse.error(DioExceptionType.connectionError);
      }
      return FakeHttpResponse(
        statusCode: 200,
        body: recipeJson(id: _recipeId, title: 'Ready recipe'),
      );
    };
    await pumpApp(tester);
    await openPreview(tester);
    await chooseRange(tester, DateTime(2026, 12, 1), DateTime(2026, 12, 2));
    await submitPreview(tester);
    expect(find.text('Save ready days'), findsOneWidget);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saveRequest?.data['start_date'], '2026-12-01');
    expect(saveRequest?.data['end_date'], '2026-12-01');
    expect(
      (saveRequest?.data['items'] as List).map((item) => item['planned_date']),
      everyElement('2026-12-01'),
    );
    final failedDay = find.textContaining('suitable saved recipes');
    await tester.scrollUntilVisible(failedDay, 150);
    expect(failedDay, findsOneWidget);
  });

  testWidgets('logout discards a late save response', (tester) async {
    final saving = Completer<FakeHttpResponse>();
    final saves = <RequestOptions>[];
    adapter.responseHandler = (request) {
      if (request.uri.path.endsWith('/generate-preview')) {
        return previewFor(request);
      }
      if (request.uri.path == '/api/v2/meal-plans') {
        saves.add(request);
        return saving.future;
      }
      expect(request.uri.path, '/api/v1/recipes/$_recipeId');
      return FakeHttpResponse(
        statusCode: 200,
        body: recipeJson(id: _recipeId, title: 'Ready recipe'),
      );
    };
    await pumpApp(tester);
    await openPreview(tester);
    await submitPreview(tester);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump(const Duration(milliseconds: 1));
    expect(saves, hasLength(1));
    await container.read(authControllerProvider.notifier).logout();
    await tester.pumpAndSettle();
    saving.complete(
      FakeHttpResponse(
        statusCode: 201,
        body: {
          ...saves.single.data as Map<String, Object?>,
          'id': _savedPlanId,
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(key('login-screen'), findsOneWidget);
    expect(key('saved-meal-plan-screen'), findsNothing);
  });

  testWidgets('an idempotency conflict starts a fresh preview on retry', (
    tester,
  ) async {
    adapter.responseHandler = (_) =>
        const FakeHttpResponse(statusCode: 409, body: {});
    await pumpApp(tester);
    await openPreview(tester);
    await tester.tap(generate);
    await tester.pumpAndSettle();
    expect(key('meal-plan-preview-error'), findsOneWidget);
    await tester.tap(generate);
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    expect(
      adapter.requests[1].headers['Idempotency-Key'],
      isNot(adapter.requests[0].headers['Idempotency-Key']),
    );
    expect(adapter.requests[1].data, adapter.requests[0].data);
  });

  testWidgets('unauthenticated deep link stays at Login', (tester) async {
    await pumpApp(tester, authenticated: false);
    GoRouter.of(tester.element(key('login-screen'))).go('/meal-plan');
    await tester.pumpAndSettle();
    expect(key('login-screen'), findsOneWidget);
    expect(key('meal-plan-preview-screen'), findsNothing);
    expect(adapter.requests, isEmpty);
  });

  testWidgets('clears a previously viewed day across login sessions', (
    tester,
  ) async {
    final first = DateTime(2026, 11, 26);
    adapter.responseHandler = (request) => request.method == 'GET'
        ? FakeHttpResponse(
            statusCode: 200,
            body: recipeJson(id: _recipeId, title: 'Test recipe'),
          )
        : previewFor(request);
    await pumpApp(tester);
    await openPreview(tester);
    await chooseDate(tester, first);
    await submitPreview(tester);
    expect(key('meal-plan-preview-result'), findsOneWidget);
    await chooseDate(tester, DateTime(2026, 11, 27));
    final requestCount = adapter.requests.length;

    final auth = container.read(authControllerProvider.notifier);
    await auth.logout();
    await tester.pumpAndSettle();
    expect(key('login-screen'), findsOneWidget);
    await auth.login(email: testAuthUser.email, password: 'test-only-password');
    await tester.pumpAndSettle();
    await openPreview(tester);
    await chooseDate(tester, first);
    expect(key('meal-plan-preview-result'), findsNothing);
    expect(find.text('Generate preview'), findsOneWidget);
    expect(adapter.requests, hasLength(requestCount));
  });

  testWidgets(
    'logout cancels a pending preview before reading recipe details',
    (tester) async {
      final pending = Completer<FakeHttpResponse>();
      adapter.responseHandler = (_) => pending.future;
      await pumpApp(tester);
      await openPreview(tester);
      await tester.tap(generate);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(adapter.requests, hasLength(1));
      await container.read(authControllerProvider.notifier).logout();
      await tester.pumpAndSettle();
      pending.complete(previewFor(adapter.requests.single));
      await tester.pumpAndSettle();
      expect(key('login-screen'), findsOneWidget);
      expect(key('meal-plan-preview-result'), findsNothing);
      expect(adapter.requests, hasLength(1));
    },
  );
}
