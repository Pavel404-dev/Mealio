import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/app/router/app_router.dart';
import 'package:mealio/core/localization/l10n.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/presentation/auth_controller.dart';
import 'package:mealio/features/auth/presentation/welcome_screen.dart';
import 'package:mealio/features/nutrition/presentation/meal_profile_provider.dart';
import 'package:mealio/features/starter/domain/starter_batch.dart';
import 'package:mealio/features/starter/presentation/starter_labels.dart';

import '../../helpers/auth_test_fakes.dart';
import '../../helpers/empty_dashboard.dart';
import '../../helpers/locale_test_fakes.dart';
import 'first_plan_server.dart';
import 'starter_meal_fixtures.dart';
import 'toast_fixtures.dart';

void main() {
  late ProviderContainer container;
  late FakeHttpClientAdapter http;
  late FirstPlanServer server;

  Finder by(String key) => find.byKey(Key(key));
  const choose = 'meal-plan-choose-dishes';
  const back = 'starter-back-to-plan';
  const generate = 'meal-plan-preview-generate';

  setUp(() {
    server = FirstPlanServer();
    http = FakeHttpClientAdapter()..responseHandler = server.respond;
  });
  tearDown(() => expect(server.unexpected, isEmpty));

  Future<void> go(WidgetTester tester, String path) async {
    container
        .read(appRouterProvider)
        .go(
          path,
          extra: path == '/meal-plan'
              ? DateTime.parse(FirstPlanServer.date)
              : null,
        );
    await tester.pumpAndSettle();
  }

  Future<void> start(
    WidgetTester tester, {
    String language = 'ru',
    MealProfile? profile,
    Future<MealProfile> Function()? loadProfile,
    bool compact = false,
    String path = '/meal-plan',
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
    final storage = FakeSecureStorageService();
    container = ProviderContainer(
      overrides: [
        ...emptyDay,
        mealProfileProvider.overrideWith(
          (ref) async =>
              loadProfile != null ? loadProfile() : profile ?? mealProfile(),
        ),
        apiClientProvider.overrideWithValue(
          ApiClient(createFakeDio(http), storage: storage),
        ),
        secureStorageServiceProvider.overrideWithValue(storage),
        authRepositoryProvider.overrideWithValue(
          FakeAuthRepository(
            restoreHandler: () async => cook,
            logoutHandler: () => storage.deleteTokenPair(),
          ),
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
    await go(tester, path);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = by(key);
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    if (target.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(tester.element(target), alignment: .5);
      await tester.pumpAndSettle();
    }
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'empty library, explicit saves, lost response, original day, saved plan and restart',
    (tester) async {
      server.loseLunch = true;
      await start(tester);
      expect(http.requests, isEmpty);
      await tap(tester, generate);
      expect(by('meal-plan-preview-error'), findsOneWidget);
      await tap(tester, choose);
      expect(server.library, isEmpty);
      expect(
        http.requests.where((r) => r.uri.path.endsWith('/preview')),
        hasLength(3),
      );
      final l = tester.element(by(back)).l10n;
      for (final template in StarterTemplate.values) {
        final batch = template.initial();
        final key = '${template.slug}-save';
        expect(find.text(batch.title(l)), findsOneWidget);
        await tap(tester, key);
        final save = http.requests.last;
        expect(save.uri.path, '/api/v2/recipes/starter/${template.slug}/save');
        expect(save.data, {
          ...batch.toJson(),
          'title': batch.title(l),
          'steps': batch.steps(l),
        });
        if (template == StarterTemplate.greens) {
          expect(find.text(l.toastSaveError), findsOneWidget);
          await tap(tester, key);
          expect(http.requests.last.data, save.data);
        }
        expect(server.library.length, template.index + 1);
        expect(find.text(l.toastSaved), findsNWidgets(template.index + 1));
      }
      expect(by('toast-log'), findsNothing);
      expect(server.plan, isNull);
      await tap(tester, back);
      expect(by('meal-plan-preview-error'), findsNothing);
      expect(
        http.requests.where((r) => r.uri.path.endsWith('/generate-preview')),
        hasLength(1),
      );
      await tap(tester, generate);
      final previews = http.requests
          .where((r) => r.uri.path.endsWith('/generate-preview'))
          .toList();
      expect(previews, hasLength(2));
      for (final request in previews) {
        expect(request.data, {
          'planned_date': FirstPlanServer.date,
          'meal_types': FirstPlanServer.slots,
          'locale': 'ru',
        });
      }
      expect(by('meal-plan-preview-result'), findsOneWidget);
      expect(server.plan, isNull);
      await tap(tester, 'meal-plan-save');
      expect(server.plan!['start_date'], FirstPlanServer.date);
      expect(server.plan!['end_date'], FirstPlanServer.date);
      final items = server.plan!['items'] as List;
      expect(items, hasLength(3));
      expect(
        {for (final meal in items) meal['meal_type']: meal['recipe_id']},
        {'breakfast': savedToast, 'lunch': greens.id, 'dinner': salmon.id},
      );
      expect(
        items.every(
          (i) =>
              i['planned_date'] == FirstPlanServer.date &&
              i['planned_servings'] == '1.00',
        ),
        isTrue,
      );
      expect(by('saved-meal-plan-screen'), findsOneWidget);

      // Rebuild router, storage and all UI state. Only the server keeps copies.
      await tester.pumpWidget(const SizedBox.shrink());
      http = FakeHttpClientAdapter()..responseHandler = server.respond;
      await start(tester, path: '/recipes');
      for (final recipe in server.library.values) {
        expect(find.text(recipe['title'] as String), findsWidgets);
        await go(tester, '/recipes/${recipe['id']}');
        expect(by('recipe-detail-content'), findsOneWidget);
        expect(find.text(recipe['title'] as String), findsWidgets);
        await go(tester, '/recipes');
      }
      tester.view.physicalSize = const Size(420, 2400);
      await go(tester, '/meal-plan/saved/${FirstPlanServer.planId}');
      expect(by('saved-meal-plan-screen'), findsOneWidget);
      expect(
        http.requests.where((r) => r.uri.path.endsWith(FirstPlanServer.planId)),
        isNotEmpty,
      );
      final rows = [
        for (final slot in FirstPlanServer.slots)
          tester
              .getTopLeft(find.text(server.library[slot]!['title'] as String))
              .dy,
      ];
      expect(rows[0], lessThan(rows[1]));
      expect(rows[1], lessThan(rows[2]));
      expect(http.requests.every((r) => r.method == 'GET'), isTrue);
    },
  );

  testWidgets(
    'only missing and selected meals, no generation until explicitly requested',
    (tester) async {
      await start(tester);
      await tap(tester, 'meal-plan-slot-lunch');
      await tap(tester, choose);
      expect(by('greens-save'), findsNothing);
      expect(http.requests.map((req) => req.uri.path), [
        '/api/v2/recipes/starter/toast/preview',
        '/api/v2/recipes/starter/salmon-bowl/preview',
      ]);
      await tap(tester, 'toast-save');
      await tap(tester, back);
      await tap(tester, generate);
      await tap(tester, choose);
      expect(by('toast-save'), findsNothing);
      expect(by('greens-save'), findsNothing);
      expect(by('salmon-bowl-save'), findsOneWidget);
      expect(
        http.requests.where((r) => r.uri.path.endsWith('/preview')),
        hasLength(3),
      );
      await tap(tester, 'salmon-bowl-save');
      await tap(tester, back);
      await tap(tester, generate);
      final requests = http.requests.where(
        (r) => r.uri.path.endsWith('/generate-preview'),
      );
      expect(requests, hasLength(2));
      expect(requests.last.data, {
        'planned_date': FirstPlanServer.date,
        'meal_types': ['breakfast', 'dinner'],
        'locale': 'ru',
      });
      expect(server.plan, isNull);
    },
  );

  testWidgets('a range and its selected meals survive a trip to the library', (
    tester,
  ) async {
    await start(tester, language: 'en');
    await tap(tester, 'meal-plan-slot-dinner');
    await tap(tester, 'meal-plan-slot-lunch');
    await tap(tester, 'meal-plan-preview-date-range');
    final dialog = find.byType(DateRangePickerDialog);
    final labels = MaterialLocalizations.of(tester.element(dialog));
    await tester.tap(find.byTooltip(labels.inputDateModeButtonLabel));
    await tester.pumpAndSettle();
    final dates = find.descendant(of: dialog, matching: find.byType(TextField));
    final first = DateTime.parse(FirstPlanServer.date);
    await tester.enterText(dates.first, labels.formatCompactDate(first));
    await tester.enterText(
      dates.last,
      labels.formatCompactDate(DateUtils.addDaysToDate(first, 1)),
    );
    await tester.tap(find.text(labels.okButtonLabel));
    await tester.pumpAndSettle();
    await tap(tester, generate);
    await tap(tester, choose);
    expect(by('greens-save'), findsNothing);
    expect(by('salmon-bowl-save'), findsNothing);
    await tap(tester, 'toast-save');
    await tap(tester, back);
    expect(
      http.requests.where((r) => r.uri.path.endsWith('/generate-preview')),
      hasLength(2),
    );
    await tap(tester, generate);
    final posts = http.requests.where(
      (r) => r.uri.path.endsWith('/generate-preview'),
    );
    expect(posts.map((r) => r.data['planned_date']), [
      '2027-01-03',
      '2027-01-04',
      '2027-01-03',
      '2027-01-04',
    ]);
    for (final request in posts) {
      expect(request.data['meal_types'], ['breakfast']);
    }
    expect(by('meal-plan-save'), findsOneWidget);
    expect(server.plan, isNull);
  });

  testWidgets(
    'profile failure hides all dishes, retry reads the profile first',
    (tester) async {
      var offline = true;
      await start(
        tester,
        loadProfile: () async {
          if (offline) throw StateError('offline');
          return mealProfile(dislikes: ['Яйця']);
        },
      );
      await tap(tester, choose);
      final l = tester.element(by(back)).l10n;
      expect(find.text(l.suggestionUnavailable), findsOneWidget);
      expect(http.requests, isEmpty);
      offline = false;
      await tester.tap(find.text(l.retry));
      await tester.pumpAndSettle();
      expect(by('toast-save'), findsNothing);
      expect(by('greens-save'), findsOneWidget);
      expect(by('salmon-bowl-save'), findsOneWidget);
      expect(http.requests, hasLength(2));
      expect(server.library, isEmpty);
    },
  );

  testWidgets(
    'unavailable catalog clears stale totals after editing per-serving weights',
    (tester) async {
      await start(tester, path: '/ideas/cook/greens');
      await tap(tester, 'greens-review');
      await tap(tester, 'greens-calculate');
      expect(by('greens-save'), findsOneWidget);
      expect(find.textContaining('около 4,5 г'), findsOneWidget);
      await tap(tester, 'prepare-chicken');
      await tap(tester, 'greens-edit');
      await tester.enterText(by('greens-ml-oil'), '7');
      await tester.enterText(by('greens-ml-water'), '1000');
      await tester.enterText(by('greens-grams-chicken'), '131');
      await tester.pumpAndSettle();
      http.responseHandler = (_) => const FakeHttpResponse(
        statusCode: 409,
        body: {
          'detail': {'code': 'starter_catalog_unavailable'},
        },
      );
      await tap(tester, 'greens-calculate');
      final custom = {
        ...greens.request,
        'oil_ml': 7,
        'water_ml': 1000,
        'chicken_g': 131,
      };
      expect(http.requests.last.data, custom);
      expect(by('greens-save'), findsNothing);
      expect(by('greens-calories'), findsNothing);
      expect(by('greens-retry'), findsOneWidget);
      await tap(tester, 'more-portions');
      expect(http.requests.last.data, {...custom, 'servings': 2});
      expect(find.text('262 г'), findsOneWidget);
      expect(find.textContaining('около 12,6 г'), findsOneWidget);
      expect(find.text('14 мл'), findsOneWidget);
      expect(find.text('2000 мл'), findsOneWidget);
      expect(server.library, isEmpty);
    },
  );

  testWidgets('a snack alone has a direct explanation, no empty picker', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, 'meal-plan-slot-snack');
    for (final meal in FirstPlanServer.slots) {
      await tap(tester, 'meal-plan-slot-$meal');
    }
    final l = tester.element(by(generate)).l10n;
    expect(find.text(l.starterPlanSnack), findsOneWidget);
    expect(by(choose), findsNothing);
    expect(http.requests, isEmpty);
  });

  testWidgets(
    'provider outage permits individual saves and preserves the preview retry key',
    (tester) async {
      http.responseHandler = (r) => r.uri.path.endsWith('/generate-preview')
          ? const FakeHttpResponse(statusCode: 503, body: {})
          : server.respond(r);
      await start(tester);
      await tap(tester, generate);
      await tap(tester, choose);
      await tap(tester, 'greens-save');
      await tap(tester, back);
      expect(server.library.keys, ['lunch']);
      expect(by('meal-plan-preview-error'), findsOneWidget);
      await tap(tester, generate);
      final retries = http.requests.where(
        (r) => r.uri.path.endsWith('/generate-preview'),
      );
      expect(retries, hasLength(2));
      expect(retries.first.headers['Idempotency-Key'], isNotEmpty);
      expect(
        retries.last.headers['Idempotency-Key'],
        retries.first.headers['Idempotency-Key'],
      );
    },
  );

  for (final (name, profile) in [
    ('allergen', mealProfile(allergies: ['яйцо'])),
    ('diet', mealProfile(diet: 'vegan')),
    ('ambiguity', mealProfile(dislikes: ['unresolved ingredient'])),
  ]) {
    testWidgets('$name never suggests an unverified dish', (tester) async {
      await start(tester, profile: profile);
      await tap(tester, choose);
      final l = tester.element(by(back)).l10n;
      expect(
        find.text(switch (name) {
          'allergen' => l.suggestionAllergens,
          'diet' => l.suggestionDiet,
          _ => l.suggestionClarify,
        }),
        findsOneWidget,
      );
      expect(find.text(l.toastSave), findsNothing);
      expect(http.requests, isEmpty);
      await tap(tester, back);
    });
  }

  testWidgets(
    'a blocked ingredient prevents even a preview and snack has no template',
    (tester) async {
      await start(
        tester,
        profile: mealProfile(dislikes: ['Olive oil (salad or cooking)']),
      );
      await tap(tester, 'meal-plan-slot-snack');
      await tap(tester, choose);
      final l = tester.element(by(back)).l10n;
      expect(find.text(l.starterPlanSnack), findsOneWidget);
      expect(find.text(l.suggestionExcluded), findsOneWidget);
      expect(
        http.requests.single.uri.path,
        '/api/v2/recipes/starter/toast/preview',
      );
      await tap(tester, back);
      expect(server.library, isEmpty);
    },
  );

  testWidgets(
    'closing the picker prevents a late preview reaching the next visit',
    (tester) async {
      final pending = Completer<FakeHttpResponse>();
      http.responseHandler = (_) => pending.future;
      await start(tester);
      await tap(tester, choose);
      expect(http.requests, hasLength(3));
      await tap(tester, back);
      expect(
        http.requests.every((r) => r.cancelToken?.isCancelled == true),
        isTrue,
      );
      pending.complete(
        FakeHttpResponse(statusCode: 200, body: greens.preview(saved: true)),
      );
      await tester.pumpAndSettle();
      http.responseHandler = server.respond;
      await tap(tester, choose);
      final l = tester.element(by(back)).l10n;
      expect(find.text(l.toastSaved), findsNothing);
      await tap(tester, back);
    },
  );

  testWidgets('logout dismisses suggestions and ignores a pending save', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, choose);
    final pending = Completer<FakeHttpResponse>();
    http.responseHandler = (_) => pending.future;
    await tester.ensureVisible(by('greens-save'));
    await tester.tap(by('greens-save'));
    await tester.pump();
    expect(tester.widget<FilledButton>(by(back)).onPressed, isNull);
    await container.read(authControllerProvider.notifier).logout();
    await tester.pumpAndSettle();
    pending.complete(FakeHttpResponse(statusCode: 200, body: greens.recipe()));
    await tester.pumpAndSettle();
    expect(by('greens-save'), findsNothing);
    expect(by('login-screen'), findsOneWidget);
    expect(http.requests.last.cancelToken?.isCancelled, isTrue);
  });

  for (final lang in ['en', 'ru', 'uk', 'sk']) {
    testWidgets(
      '$lang compact phone, localized errors, weights and three steps',
      (tester) async {
        await start(tester, language: lang, compact: true);
        await tap(tester, choose);
        final l = tester.element(by(back)).l10n;
        expect(find.text(l.dishGreens), findsOneWidget);
        expect(find.text(l.dishSalmonBowl), findsOneWidget);
        await tap(tester, 'salmon-bowl-edit');
        tester.view.viewInsets = const FakeViewPadding(bottom: 230);
        await tester.enterText(by('salmon-bowl-ml-oil'), '101');
        await tester.enterText(by('salmon-bowl-grams-rice'), '0');
        await tester.pumpAndSettle();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await tap(tester, 'salmon-bowl-calculate');
        expect(find.text(l.starterMlError(100)), findsOneWidget);
        expect(find.text(l.toastWeightError(1000)), findsOneWidget);
        await tester.enterText(by('salmon-bowl-ml-oil'), '5');
        await tester.enterText(by('salmon-bowl-grams-rice'), '60');
        await tester.pumpAndSettle();
        await tap(tester, 'salmon-bowl-calculate');
        expect(by('salmon-bowl-weights'), findsNothing);
        expect(http.requests.last.data, salmon.request);
        await tap(tester, 'salmon-bowl-save');
        expect(http.requests.last.data, {
          ...salmon.request,
          'title': l.dishSalmonBowl,
          'steps': [
            l.dishSalmonBowlOne,
            l.dishSalmonBowlTwo,
            l.dishSalmonBowlThree,
          ],
        });
        await tap(tester, back);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (route, meal) in [('greens', greens), ('salmonBowl', salmon)]) {
    testWidgets('$route cooking, favorite and explicit save stay separate', (
      tester,
    ) async {
      await start(tester, path: '/ideas/cook/$route');
      await tap(tester, 'idea-heart');
      await tap(tester, '${meal.slug}-review');
      expect(http.requests, isEmpty);
      await tap(tester, '${meal.slug}-calculate');
      expect(http.requests.single.data, meal.request);
      expect(server.library, isEmpty);
      await tap(tester, '${meal.slug}-save');
      expect(server.library.keys, [meal.slot]);
      for (var i = 0; i < 4; i++) {
        await tap(tester, 'cook-action');
      }
      expect(by('toast-log'), findsNothing);
      expect(by('${meal.slug}-save'), findsOneWidget);
      expect(http.requests, hasLength(2));
      await tap(tester, 'cook-action');
      expect(http.requests, hasLength(2));
    });
  }
}
