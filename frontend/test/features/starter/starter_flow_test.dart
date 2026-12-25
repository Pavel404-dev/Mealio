import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/app/router/app_router.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/core/localization/l10n.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_user.dart';
import 'package:mealio/features/auth/presentation/auth_controller.dart';
import 'package:mealio/features/auth/presentation/welcome_screen.dart';
import 'package:mealio/features/nutrition/data/nutrition_repository.dart';
import 'package:mealio/features/nutrition/domain/nutrition_profile.dart';
import 'package:mealio/features/nutrition/presentation/meal_profile_provider.dart';
import 'package:mealio/features/starter/presentation/starter_visit.dart';

import '../../helpers/auth_test_fakes.dart';
import '../../helpers/empty_dashboard.dart';
import '../../helpers/locale_test_fakes.dart';
import '../../helpers/nutrition_test_fakes.dart';

AuthUser profile(String name, {bool verified = true}) => AuthUser(
  id: name,
  fullName: name,
  email: '$name@example.org',
  emailVerified: verified,
  emailVerificationRequired: !verified,
  createdAt: testAuthUser.createdAt,
  updatedAt: testAuthUser.updatedAt,
);

class _Visits extends Fake implements FlutterSecureStorage {
  final values = <String, String?>{};
  final reads = <String>[];
  Completer<String?>? pending;
  bool failRead = false;
  bool failWrite = false;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    reads.add(key);
    if (failRead) throw StateError('unavailable');
    return pending == null ? values[key] : await pending!.future;
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failWrite) throw StateError('unavailable');
    values[key] = value;
  }
}

void main() {
  const marker = 'tarelino_starter_seen_v1_Anne';
  late _Visits visits;
  late FakeAuthRepository auth;
  late ProviderContainer container;
  setUp(() {
    visits = _Visits();
    auth = FakeAuthRepository(
      restoreHandler: () async => profile('Anne'),
      logoutHandler: () async {},
      loginHandler: ({required email, required password}) async =>
          profile(email.split('@').first),
    );
  });

  Finder id(String value) => find.byKey(Key(value));

  Future<void> launch(
    WidgetTester tester, {
    String locale = 'en',
    FakeNutritionRepository? nutrition,
  }) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    container = ProviderContainer(
      overrides: [
        if (nutrition == null)
          ...emptyDashboard
        else ...[
          ...emptyDay,
          nutritionRepositoryProvider.overrideWithValue(nutrition),
        ],
        authRepositoryProvider.overrideWithValue(auth),
        flutterSecureStorageProvider.overrideWithValue(visits),
        showWelcomeProvider.overrideWith((ref) async => false),
        localeStorageProvider.overrideWithValue(MemoryLocaleStorage(locale)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        key: ValueKey(container),
        container: container,
        child: const MealioApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = id(key);
    if (target.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(tester.element(target), alignment: .5);
      await tester.pumpAndSettle();
    }
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  FakeNutritionRepository preferences({
    List<String> allergies = const [],
    List<String> dislikes = const [],
    String? diet,
  }) => FakeNutritionRepository(
    json: {
      ...nutritionJson(),
      'allergies': allergies,
      'disliked_ingredients': dislikes,
      'diet_type': diet,
    },
  );

  for (final locale in ['en', 'ru', 'uk', 'sk']) {
    testWidgets(
      '$locale egg allergy hides unverified picks and keeps a general collection',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 600);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final nutrition = preferences(allergies: ['egg']);
        await launch(tester, locale: locale, nutrition: nutrition);
        await tap(tester, 'starter-filter-grains');
        await tap(tester, 'starter-bread');
        await tap(tester, 'starter-filter-produce');
        await tap(tester, 'starter-avocado');
        final l = tester.element(id('starter-show')).l10n;
        expect(find.text(l.reviewMatches), findsOneWidget);
        await tap(tester, 'starter-show');
        expect(find.text(l.suggestionAllergens), findsOneWidget);
        expect(id('idea-toast'), findsNothing);
        expect(id('idea-hummusToast'), findsNothing);
        await tap(tester, 'review-ingredients');
        expect(id('general-collection'), findsOneWidget);
        expect(id('book-pick'), findsNothing);
        expect(nutrition.loads, 1);
        expect(nutrition.patches, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'dislikes update the picker count and all matches, not just the first card',
    (tester) async {
      await launch(tester, nutrition: preferences(dislikes: ['Яйця']));
      await tap(tester, 'starter-bread');
      await tap(tester, 'starter-avocado');
      expect(find.text('Show 2 recipes'), findsOneWidget);
      await tap(tester, 'starter-show');
      expect(find.text('2 recipes'), findsOneWidget);
      expect(id('idea-toast'), findsNothing);
      expect(id('idea-hummusToast'), findsOneWidget);
      await back(tester);
      await tap(tester, 'starter-remove-bread');
      await tap(tester, 'starter-remove-avocado');
      await tap(tester, 'starter-eggs');
      await tap(tester, 'starter-show');
      expect(
        find.text(
          tester.element(id('starter-results')).l10n.suggestionExcluded,
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'refresh hides stale matches through failure and checks a retry',
    (tester) async {
      final nutrition = preferences();
      await launch(tester, nutrition: nutrition);
      await tap(tester, 'starter-eggs');
      await tap(tester, 'starter-show');
      expect(id('idea-toast'), findsOneWidget);
      final l = tester.element(id('starter-results')).l10n;
      final pending = Completer<NutritionProfile>();
      nutrition.loadHandler = () => pending.future;
      container.invalidate(mealProfileProvider);
      await tester.pump();
      expect(id('idea-toast'), findsNothing);
      expect(find.text(l.suggestionChecking), findsOneWidget);
      pending.completeError(StateError('private failure'));
      await tester.pumpAndSettle();
      expect(id('idea-toast'), findsNothing);
      expect(find.text(l.suggestionUnavailable), findsOneWidget);
      expect(find.textContaining('private failure'), findsNothing);
      nutrition.loadHandler = null;
      nutrition.json['diet_type'] = 'vegan';
      await tester.tap(find.text(l.retry));
      await tester.pumpAndSettle();
      expect(id('idea-toast'), findsNothing);
      expect(find.text(l.suggestionDiet), findsOneWidget);
      expect(nutrition.patches, isEmpty);
    },
  );

  testWidgets(
    'a late profile cannot restore personalized ideas in another account',
    (tester) async {
      final pending = Completer<NutritionProfile>();
      final nutrition = preferences(allergies: ['egg'])
        ..loadHandler = () => pending.future;
      await launch(tester, nutrition: nutrition);
      await tap(tester, 'starter-eggs');
      await tap(tester, 'starter-show');
      final controller = container.read(authControllerProvider.notifier);
      await controller.logout();
      await tester.pumpAndSettle();
      nutrition.loadHandler = null;
      await controller.login(
        email: 'Bob@example.org',
        password: 'synthetic password',
      );
      await tester.pumpAndSettle();
      await tap(tester, 'starter-eggs');
      await tap(tester, 'starter-show');
      pending.complete(NutritionProfile.fromJson(preferences().json));
      await tester.pumpAndSettle();
      expect(id('idea-toast'), findsNothing);
      expect(
        find.text(
          tester.element(id('starter-results')).l10n.suggestionAllergens,
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a verified profile retains a localized count across language changes',
    (tester) async {
      await launch(tester, nutrition: preferences());
      await tap(tester, 'starter-eggs');
      expect(find.text('Show 1 recipe'), findsOneWidget);
      await container
          .read(localeControllerProvider.notifier)
          .setLocale(const Locale('uk'));
      await tester.pumpAndSettle();
      expect(find.text('Показати 1 рецепт'), findsOneWidget);
      expect(id('starter-remove-eggs'), findsOneWidget);
    },
  );

  testWidgets(
    'unrecognized dislikes can be clarified without guessing or writing',
    (tester) async {
      final nutrition = preferences(dislikes: ['egg powder']);
      await launch(tester, nutrition: nutrition);
      await tap(tester, 'starter-eggs');
      await tap(tester, 'starter-show');
      final l = tester.element(id('starter-results')).l10n;
      expect(find.text(l.suggestionClarify), findsOneWidget);
      expect(id('idea-toast'), findsOneWidget);
      await tester.tap(find.text(l.reviewPreferences));
      await tester.pumpAndSettle();
      expect(id('nutrition-setup-screen'), findsOneWidget);
      expect(nutrition.patches, isEmpty);
    },
  );

  for (final lost in [false, true]) {
    testWidgets(
      'rechecks the active suggestions after editing a dislike, lost response $lost',
      (tester) async {
        final nutrition = FakeNutritionRepository(
          json: {
            ...nutritionJson(full: true),
            'allergies': <String>[],
            'disliked_ingredients': ['egg powder'],
          },
        );
        await launch(tester, nutrition: nutrition);
        await tap(tester, 'starter-eggs');
        await tap(tester, 'starter-show');
        final l = tester.element(id('starter-results')).l10n;
        expect(id('idea-toast'), findsOneWidget);
        await tester.tap(find.text(l.reviewPreferences));
        await tester.pumpAndSettle();
        for (var i = 0; i < 3; i++) {
          await tap(tester, 'nutrition-save');
        }
        final dislike = find.descendant(
          of: id('ingredients-dislikes'),
          matching: find.byType(TextField),
        );
        await tester.ensureVisible(dislike);
        await tester.enterText(dislike, 'Eggs');
        await tester.pumpAndSettle();
        if (lost) {
          nutrition.saveHandler = (change) async {
            nutrition.json.addAll(change.json);
            throw StateError('lost response');
          };
        }
        final reads = nutrition.loads;
        await tap(tester, 'nutrition-save');
        expect(nutrition.patches.single, {
          'disliked_ingredients': ['Eggs'],
        });
        // Route listeners can pause while the wizard covers the results.
        final refreshed = await container.read(mealProfileProvider.future);
        expect(nutrition.loads, greaterThan(reads));
        expect(refreshed.preferences.dislikes, ['Eggs']);
      },
    );
  }

  testWidgets('a fresh login can skip, another account has its own visit', (
    tester,
  ) async {
    auth.restoreHandler = () async => null;
    await launch(tester);
    final controller = container.read(authControllerProvider.notifier);
    expect(id('login-screen'), findsOneWidget);
    expect(visits.reads, isEmpty);
    for (final name in ['Anne', 'Bob', 'Anne']) {
      await controller.login(
        email: '$name@example.org',
        password: 'synthetic password',
      );
      await tester.pumpAndSettle();
      if (name == 'Anne' && visits.values.containsKey(marker)) {
        expect(id('starter-skip'), findsNothing);
      } else {
        expect(id('starter-skip'), findsOneWidget);
        if (name == 'Bob') {
          await back(tester);
        } else {
          await tap(tester, 'starter-skip');
        }
      }
      expect(id('home-screen'), findsOneWidget);
      await controller.logout();
      await tester.pumpAndSettle();
    }
    expect(visits.values, {marker: '1', 'tarelino_starter_seen_v1_Bob': '1'});
  });

  testWidgets('a picker visit is remembered only on skip or browse', (
    tester,
  ) async {
    await launch(tester);
    await tap(tester, 'starter-eggs');
    expect(visits.values, isEmpty);
    await launch(tester);
    expect(find.text('See all recipes'), findsOneWidget);
    await tap(tester, 'starter-show');
    expect(find.text('13 recipes'), findsOneWidget);
    expect(find.text('Also needed'), findsNothing);
    expect(visits.values, {marker: '1'});
    await launch(tester);
    expect(id('home-screen'), findsOneWidget);
    await tap(tester, 'starter-card');
    expect(id('starter-skip'), findsNothing);
    await back(tester);
    expect(id('home-screen'), findsOneWidget);
  });

  testWidgets('the selection stays visible and removable across filters', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await launch(tester);
    final header = tester.getTopLeft(id('starter-filter-all')).dy;
    final button = tester.getTopLeft(id('starter-show')).dy;
    await tap(tester, 'starter-eggs');
    await tap(tester, 'starter-filter-produce');
    expect(tester.getTopLeft(id('starter-filter-produce')).dy, header);
    expect(tester.getTopLeft(id('starter-show')).dy, button);
    expect(id('starter-eggs'), findsNothing);
    expect(id('starter-remove-eggs').hitTestable(), findsOneWidget);
    await tap(tester, 'starter-avocado');
    await tap(tester, 'starter-remove-eggs');
    expect(id('starter-remove-avocado'), findsOneWidget);
    expect(id('starter-remove-eggs'), findsNothing);
    await tap(tester, 'starter-remove-avocado');
    expect(id('starter-clear'), findsNothing);
    expect(id('starter-avocado'), findsOneWidget);
    expect(find.text('See all recipes'), findsOneWidget);
  });
  testWidgets(
    'ingredients are shared with the steps and reset when portions change',
    (tester) async {
      tester.view.physicalSize = const Size(384, 853);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await launch(tester);
      await tap(tester, 'starter-eggs');
      await tap(tester, 'starter-show');
      await tap(tester, 'idea-toast');
      expect(find.text('0/3'), findsOneWidget);
      await tap(tester, 'prepare-bread');
      expect(find.text('1/3'), findsOneWidget);
      await tap(tester, 'cook-action');
      await tap(tester, 'step-ingredients');
      await tap(tester, 'prepare-avocado');
      await tap(tester, 'cook-close');
      expect(find.text('2/3'), findsOneWidget);
      await tap(tester, 'more-portions');
      expect(find.text('0/3'), findsOneWidget);
      await tap(tester, 'prepare-bread');
      expect(find.text('1/3'), findsOneWidget);
      await tap(tester, 'fewer-portions');
      expect(find.text('0/3'), findsOneWidget);
    },
  );
  testWidgets('the timer follows cooking steps and pauses back on overview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(384, 853);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await launch(tester);
    await tap(tester, 'starter-eggs');
    await tap(tester, 'starter-show');
    await tap(tester, 'idea-toast');
    await tap(tester, 'cook-action');
    await tap(tester, 'timer-3');
    expect(find.text('03:00'), findsOneWidget);
    final top = tester.getTopLeft(id('step-dish'));
    await tap(tester, 'cook-action');
    expect(tester.getTopLeft(id('step-dish')), top);
    expect(find.byTooltip('Pause timer'), findsOneWidget);
    await tap(tester, 'timer-toggle');
    await tap(tester, 'timer-plus');
    expect(find.text('04:00'), findsOneWidget);
    await tap(tester, 'timer-toggle');
    await tap(tester, 'cook-close');
    await tap(tester, 'cook-action');
    expect(find.byTooltip('Resume timer'), findsOneWidget);
    await tap(tester, 'timer-reset');
    expect(find.text('00:00'), findsOneWidget);
    await tap(tester, 'timer-10');
    await tap(tester, 'step-back');
    await tap(tester, 'recipe-back');
    await tap(tester, 'idea-toast');
    await tap(tester, 'cook-action');
    expect(find.text('00:00'), findsOneWidget);
  });

  testWidgets('short filters keep the header and first row in place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(384, 853);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 13);
    addTearDown(tester.view.reset);
    visits.values[marker] = '1';
    await launch(tester);
    await tap(tester, 'starter-card');

    double top(String key) => tester.getTopLeft(id(key)).dy;
    final header = top('language-button');
    final filters = top('starter-filter-all');
    final firstRow = top('starter-eggs');
    final action = top('starter-show');

    for (final (group, first) in [
      ('produce', 'tomato'),
      ('protein', 'eggs'),
      ('grains', 'bread'),
      ('fruit', 'banana'),
      ('all', 'eggs'),
    ]) {
      final chip = id('starter-filter-$group');
      if (chip.hitTestable().evaluate().isEmpty) {
        await tester.drag(
          find.byType(ChoiceChip).hitTestable().first,
          Offset(group == 'all' ? 350 : -250, 0),
        );
        await tester.pumpAndSettle();
      }
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
      expect(top('language-button'), header, reason: group);
      expect(top('starter-filter-$group'), filters, reason: group);
      expect(top('starter-$first'), firstRow, reason: group);
      expect(top('starter-show'), action, reason: group);
    }

    expect(id('starter-chia').hitTestable(), findsNothing);
    await tester.ensureVisible(id('starter-chia'));
    await tester.pumpAndSettle();
    expect(id('starter-chia').hitTestable(), findsOneWidget);
    expect(top('starter-show'), action);
  });

  testWidgets('filter, change picks on return, see what is missing and clear', (
    tester,
  ) async {
    await launch(tester);
    await tap(tester, 'starter-eggs');
    expect(find.text('Show 1 recipe'), findsOneWidget);
    await tap(tester, 'starter-filter-produce');
    expect(id('starter-eggs'), findsNothing);
    await tap(tester, 'starter-avocado');
    await tap(tester, 'starter-show');
    expect(find.text('2 recipes'), findsOneWidget);
    final toast = id('idea-toast');
    expect(
      find.descendant(of: toast, matching: find.text('Also needed')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: toast, matching: find.text('Bread')),
      findsOneWidget,
    );
    await back(tester);
    expect(find.text('Show 2 recipes'), findsOneWidget);
    expect(id('starter-eggs'), findsNothing);
    await tap(tester, 'starter-clear');
    expect(find.text('See all recipes'), findsOneWidget);
    expect(id('starter-eggs'), findsOneWidget);
    await tap(tester, 'starter-eggs');
    await tap(tester, 'starter-eggs');
    expect(find.text('See all recipes'), findsOneWidget);
  });

  testWidgets(
    'cook from an empty library, adjust portions, go back and finish',
    (tester) async {
      await launch(tester);
      for (final ingredient in ['eggs', 'avocado', 'bread']) {
        await tap(tester, 'starter-$ingredient');
      }
      expect(find.text('Show 3 recipes'), findsOneWidget);
      await tap(tester, 'starter-show');
      expect(find.text('All main ingredients selected'), findsOneWidget);
      await tap(tester, 'idea-toast');
      expect(find.text('2 slices'), findsOneWidget);
      expect(tester.widget<IconButton>(id('fewer-portions')).onPressed, isNull);
      await tap(tester, 'more-portions');
      expect(find.text('2 servings'), findsOneWidget);
      expect(find.text('4 slices'), findsOneWidget);
      expect(find.text('160 g'), findsOneWidget);
      await tap(tester, 'cook-action');
      expect(find.text('Step 1 of 3'), findsOneWidget);
      await tap(tester, 'step-ingredients');
      await tester.ensureVisible(find.text('4 slices'));
      await tester.pumpAndSettle();
      expect(find.text('4 slices').hitTestable(), findsOneWidget);
      await tap(tester, 'cook-action');
      expect(find.text('Step 2 of 3'), findsOneWidget);
      await back(tester);
      expect(find.text('Step 1 of 3'), findsOneWidget);
      await tap(tester, 'cook-close');
      expect(find.text('2 servings'), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        await tap(tester, 'more-portions');
      }
      expect(tester.widget<IconButton>(id('more-portions')).onPressed, isNull);
      expect(find.text('12 slices'), findsOneWidget);
      for (var step = 1; step <= 3; step++) {
        await tap(tester, 'cook-action');
        expect(find.text('Step $step of 3'), findsOneWidget);
      }
      final finish = tester.widget<FilledButton>(id('cook-action')).onPressed!;
      finish();
      finish();
      await tester.pumpAndSettle();
      expect(find.text('Enjoy your meal!'), findsOneWidget);
      await tap(tester, 'cook-action');
      expect(id('home-screen'), findsOneWidget);
      expect(container.read(appRouterProvider).canPop(), isFalse);
      expect(visits.values, {marker: '1'});
    },
  );

  for (final pending in [false, true]) {
    testWidgets(
      'no access to recipes when ${pending ? "verification is required" : "signed out"}',
      (tester) async {
        auth.restoreHandler = () async =>
            pending ? profile('Anne', verified: false) : null;
        await launch(tester);
        for (final path in ['/ideas', '/ideas/results', '/ideas/cook/toast']) {
          container.read(appRouterProvider).go(path);
          await tester.pumpAndSettle();
          expect(
            id(pending ? 'verify-email-screen' : 'login-screen'),
            findsOneWidget,
          );
          expect(visits.reads, isEmpty);
        }
      },
    );
  }

  testWidgets(
    'invalid or incomplete routes recover and direct recipe back is safe',
    (tester) async {
      visits.values[marker] = '1';
      await launch(tester);
      final router = container.read(appRouterProvider);
      for (final path in ['/ideas/results', '/ideas/cook/unknown']) {
        router.go(path);
        await tester.pumpAndSettle();
        expect(id('starter-picker'), findsOneWidget);
      }
      router.go('/ideas/cook/toast');
      await tester.pumpAndSettle();
      await tap(tester, 'recipe-back');
      expect(id('starter-picker'), findsOneWidget);
      await back(tester);
      expect(id('home-screen'), findsOneWidget);
    },
  );

  testWidgets('preference errors never trap a signed-in user', (tester) async {
    visits.failRead = true;
    await launch(tester);
    expect(id('home-screen'), findsOneWidget);
    await tap(tester, 'starter-card');
    expect(find.text('See all recipes'), findsOneWidget);
    visits.failRead = false;
    visits.failWrite = true;
    await launch(tester);
    await tap(tester, 'starter-skip');
    expect(id('home-screen'), findsOneWidget);
    expect(visits.values, isEmpty);
  });

  testWidgets('late flag cannot open the picker over Home after timeout', (
    tester,
  ) async {
    visits.pending = Completer<String?>();
    await launch(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(id('home-screen'), findsOneWidget);
    visits.pending!.complete(null);
    await tester.pumpAndSettle();
    expect(container.read(starterVisitProvider).value, isFalse);
  });

  testWidgets('large Slovak text and reduced motion on a compact phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await launch(tester, locale: 'sk');
    expect(id('starter-skip').hitTestable(), findsOneWidget);
    await tap(tester, 'starter-eggs');
    await tap(tester, 'starter-show');
    await tap(tester, 'idea-toast');
    await tap(tester, 'more-portions');
    await tap(tester, 'cook-action');
    await tap(tester, 'cook-action');
    await tap(tester, 'cook-close');
    await back(tester);
    await tap(tester, 'ideas-home');
    expect(id('starter-card'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'a failed favorite write restores the previous heart and settings',
    (tester) async {
      const key = 'tarelino_day_v1_Anne';
      const original =
          '{"favorites":["idea:toast"],"paused":true,"avatar":"egg"}';
      visits.values[key] = original;
      await launch(tester);
      await tap(tester, 'starter-show');
      await tap(tester, 'book-filter-favorite');
      expect(find.text('1 recipe'), findsOneWidget);
      visits.failWrite = true;
      await tap(tester, 'book-heart-toast');
      expect(find.textContaining('Couldn’t save changes'), findsOneWidget);
      expect(visits.values[key], original);
      expect(find.text('1 recipe'), findsOneWidget);
      visits.failWrite = false;
      await tap(tester, 'book-heart-toast');
      expect(find.textContaining('Tap the heart'), findsOneWidget);
      expect(visits.values[key], contains('"paused":true'));
      expect(visits.values[key], contains('"avatar":"egg"'));
    },
  );

  testWidgets('a failed read cannot overwrite earlier favorites', (
    tester,
  ) async {
    const key = 'tarelino_day_v1_Anne';
    const original = '{"favorites":["idea:oatmeal"]}';
    visits.values[key] = original;
    await launch(tester);
    visits.failRead = true;
    await tap(tester, 'starter-show');
    await tap(tester, 'book-heart-toast');
    expect(visits.values[key], original);
    visits.failRead = false;
    await tap(tester, 'book-heart-toast');
    await tap(tester, 'book-filter-favorite');
    expect(find.text('2 recipes'), findsOneWidget);
  });

  for (final (language, query) in [
    ('en', 'Egg'),
    ('ru', 'яйц'),
    ('sk', 'vajcia'),
    ('uk', 'яйц'),
  ]) {
    testWidgets('compact collection with keyboard at 2x in $language', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await launch(tester, locale: language);
      await tap(tester, 'starter-show');
      await tap(tester, 'book-search');
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.enterText(id('book-search'), query);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        id('idea-toast'),
        160,
        scrollable: find
            .descendant(of: id('book-list'), matching: find.byType(Scrollable))
            .first,
      );
      await tap(tester, 'idea-toast');
      expect(id('starter-detail'), findsOneWidget);
      await tap(tester, 'recipe-back');
      await tap(tester, 'book-reset');
      await tap(tester, 'ideas-home');
      expect(id('home-screen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
