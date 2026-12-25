import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_user.dart';
import 'package:mealio/features/food_log/domain/food_log.dart';
import 'package:mealio/features/food_log/presentation/food_log_day_provider.dart';
import 'package:mealio/features/meal_plan/data/saved_meal_plan_repository.dart';
import 'package:mealio/features/meal_plan/domain/meal_plan_nutrition.dart';
import 'package:mealio/features/meal_plan/domain/saved_meal_plan.dart';
import 'package:mealio/features/meal_plan/presentation/meal_plan_preview_screen.dart';
import 'package:mealio/features/nutrition/domain/nutrition_preferences.dart';
import 'package:mealio/features/nutrition/presentation/meal_profile_provider.dart';
import 'package:mealio/features/recipes/data/recipe_repository.dart';
import 'package:mealio/features/recipes/domain/recipe.dart';
import 'package:mealio/features/recipes/domain/recipe_failure.dart';

import '../../helpers/auth_test_fakes.dart';
import '../../helpers/empty_dashboard.dart';
import '../../helpers/locale_test_fakes.dart';

const _zero = MealPlanNutrition(calories: 0, proteinG: 0, carbsG: 0, fatG: 0);
const _lunch = MealPlanNutrition(
  calories: 420,
  proteinG: 19,
  fatG: 21,
  carbsG: 39,
);
const _goals = NutritionTargets(
  calories: 2000,
  protein: 110,
  fat: 69,
  carbs: 235,
);
final _today = DateUtils.dateOnly(DateTime.now());

class _Plans extends Fake implements SavedMealPlanRepository {
  final requests = <DateTime>[];
  final marks = <String>[];
  bool empty = false;
  bool offline = false;
  bool logged = false;
  bool loseResponse = false;
  Completer<void>? barrier;
  CancelToken? saving;
  int loads = 0;

  @override
  Future<SavedMealPlan?> forDay({
    required DateTime date,
    required int lifetime,
    required CancelToken cancelToken,
  }) async {
    requests.add(date);
    if (offline) throw SavedMealPlanFailure.connection;
    if (empty || date != _today) return null;
    final day = DateTime.utc(date.year, date.month, date.day);
    return SavedMealPlan(
      id: 'my-plan',
      title: 'Weekend',
      startDate: day,
      endDate: null,
      meals: [
        PlannedMeal(
          id: 'last',
          date: day,
          mealType: 'dinner',
          recipeId: 'stew',
          servings: 1,
        ),
        PlannedMeal(
          id: 'first',
          date: day,
          mealType: 'lunch',
          recipeId: 'toast',
          servings: 1.15,
          nutrition: _lunch,
          foodLogEntryId: logged ? 'receipt' : null,
        ),
        PlannedMeal(
          id: 'next',
          date: day.add(const Duration(days: 1)),
          mealType: 'breakfast',
          recipeId: 'porridge',
          servings: 2,
        ),
      ],
    );
  }

  @override
  Future<MealPlanNutrition> markEaten({
    required String planId,
    required PlannedMeal meal,
    required DateTime consumedAt,
    required int lifetime,
    required CancelToken cancelToken,
  }) async {
    marks.add('$planId/${meal.id}');
    saving = cancelToken;
    await barrier?.future;
    if (!cancelToken.isCancelled) logged = true;
    if (loseResponse) throw SavedMealPlanFailure.connection;
    return _lunch;
  }

  Future<FoodLogDay> diary(FoodLogDayRequest request) async {
    loads++;
    if (offline) throw FoodLogFailure.connection;
    final saved = logged && request.date == _today;
    return FoodLogDay(
      nutrition: saved ? _lunch : _zero,
      entries: [
        if (saved)
          FoodLogEntry(
            id: 'receipt',
            title: 'Garden toast',
            servings: 1.15,
            nutrition: _lunch,
            consumedAt: DateTime(
              _today.year,
              _today.month,
              _today.day,
              11,
              48,
            ).toUtc(),
          ),
      ],
    );
  }
}

class _Recipes extends Fake implements RecipeRepository {
  final reads = <String>[];
  String? deleted;
  @override
  Future<Recipe> getRecipe({
    required String recipeId,
    required int lifetime,
    CancelToken? cancelToken,
  }) async {
    reads.add(recipeId);
    if (recipeId == deleted) {
      throw const RecipeFailure(RecipeFailureType.unavailable);
    }
    return Recipe(
      id: recipeId,
      title: recipeId == 'toast' ? 'Garden toast' : 'Tomato stew',
      instructions: 'Mix.',
      servings: 2,
      prepTimeMinutes: 25,
      createdByUserId: null,
      description: null,
      mealType: null,
      dietType: null,
      totalCalories: null,
      totalProteinG: null,
      totalCarbsG: null,
      totalFatG: null,
      createdAt: _today,
      updatedAt: _today,
      ingredients: const [],
    );
  }
}

void main() {
  late _Plans plans;
  late _Recipes recipes;
  late FakeSecureStorageService storage;

  setUp(() {
    plans = _Plans();
    recipes = _Recipes();
    storage = FakeSecureStorageService();
    FlutterSecureStorage.setMockInitialValues({
      for (final name in ['A', 'B']) 'tarelino_starter_seen_v1_$name': '1',
    });
  });
  Finder id(String key) => find.byKey(Key(key));
  Future<void> tap(WidgetTester tester, String key) async {
    final target = id(key);
    if (target.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(tester.element(target), alignment: .5);
      await tester.pumpAndSettle();
    }
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    String owner = 'A',
    String locale = 'en',
    double scale = 1,
    bool reduced = false,
    NutritionTargets targets = _goals,
    MealProfile? profile,
  }) async {
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = scale == 1
        ? const Size(384, 853)
        : const Size(320, 600);
    addTearDown(view.reset);
    final platform = tester.platformDispatcher;
    platform.textScaleFactorTestValue = scale;
    platform.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(
      disableAnimations: reduced,
    );
    addTearDown(platform.clearTextScaleFactorTestValue);
    addTearDown(platform.clearAccessibilityFeaturesTestValue);
    final user = AuthUser(
      id: owner,
      email: '$owner@example.org',
      fullName: 'Test $owner',
      emailVerified: true,
      createdAt: _today,
      updatedAt: _today,
    );
    final auth = FakeAuthRepository(restoreHandler: () async => user);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          savedMealPlanRepositoryProvider.overrideWithValue(plans),
          recipeRepositoryProvider.overrideWithValue(recipes),
          mealProfileProvider.overrideWith(
            (ref) async => profile ?? mealProfile(targets: targets),
          ),
          foodLogDayProvider.overrideWith(
            (ref, request) => plans.diary(request),
          ),
          authRepositoryProvider.overrideWithValue(auth),
          secureStorageServiceProvider.overrideWithValue(storage),
          localeStorageProvider.overrideWithValue(MemoryLocaleStorage(locale)),
        ],
        child: const MealioApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(id('home-screen'), findsOneWidget);
  }

  testWidgets(
    'personal ideas never show unreviewed allergens or unknown diets',
    (tester) async {
      plans.empty = true;
      for (final (profile, message) in [
        (mealProfile(allergies: ['egg']), 'allergen information'),
        (mealProfile(diet: 'vegan'), 'match for your diet'),
      ]) {
        await open(tester, profile: profile, reduced: true);
        expect(find.textContaining(message), findsOneWidget);
        expect(id('day-slot-breakfast'), findsNothing);
        expect(id('day-slot-lunch'), findsNothing);
        expect(id('day-meal-action'), findsNothing);
        expect(id('review-ingredients'), findsOneWidget);
        expect(plans.marks, isEmpty);
        expect(recipes.reads, isEmpty);
      }
    },
  );

  testWidgets('dislikes can leave a single slot without stale pager indices', (
    tester,
  ) async {
    plans.empty = true;
    await open(
      tester,
      profile: mealProfile(dislikes: ['Vajcia', 'Вода']),
      reduced: true,
    );
    for (final slot in ['breakfast', 'lunch', 'dinner']) {
      expect(id('day-slot-$slot'), findsNothing);
    }
    expect(id('day-slot-snack'), findsOneWidget);
    await tap(tester, 'day-meal-action');
    expect(id('starter-detail'), findsOneWidget);
    expect(plans.marks, isEmpty);
  });

  testWidgets('a saved plan is preserved even if local ideas are unavailable', (
    tester,
  ) async {
    await open(tester, profile: mealProfile(allergies: ['egg']));
    expect(id('day-slot-lunch'), findsOneWidget);
    expect(id('day-meal-action'), findsOneWidget);
    expect(recipes.reads, unorderedEquals(['stew', 'toast']));
    expect(plans.marks, isEmpty);
  });

  testWidgets(
    'a new account can browse ideas and log manually without creating data',
    (tester) async {
      plans.empty = true;
      await open(tester, targets: const NutritionTargets());
      expect(find.text('Meal ideas'), findsOneWidget);
      expect(find.text('Set a goal'), findsOneWidget);
      expect(find.text('Ate as planned'), findsNothing);
      await tap(tester, 'day-slot-lunch');
      expect(find.text('13:00'), findsOneWidget);
      await tap(tester, 'day-meal-action');
      expect(id('starter-detail'), findsOneWidget);
      await tap(tester, 'recipe-back');
      await tap(tester, 'nav-add');
      expect(find.text('Choose a recipe'), findsOneWidget);
      expect(find.text('Log a product'), findsOneWidget);
      expect(find.text('Build a meal'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'nav-diary');
      expect(id('journal-add'), findsOneWidget);
      expect(plans.marks, isEmpty);
      expect(recipes.reads, isEmpty);
    },
  );

  testWidgets(
    'today uses server totals, real time and the first outstanding meal',
    (tester) async {
      plans.logged = true;
      await open(tester);
      expect(recipes.reads, unorderedEquals(['stew', 'toast']));
      expect(find.text('420'), findsOneWidget);
      expect(find.text('1/2'), findsOneWidget);
      expect(find.text('Tomato stew'), findsOneWidget);
      await tap(tester, 'day-energy');
      expect(find.text('1,580'), findsOneWidget);
      await tap(tester, 'day-energy');
      expect(find.text('420'), findsOneWidget);
      await tap(tester, 'day-slot-lunch');
      expect(find.text('11:48'), findsOneWidget);
      expect(find.text('Garden toast'), findsOneWidget);
      await tap(tester, 'day-meal-action');
      expect(id('food-log-entry-receipt'), findsOneWidget);
      expect(plans.marks, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(id('day-energy'), findsOneWidget);
    },
  );

  for (final reduced in [true, false]) {
    testWidgets(
      'a cancelled swipe stays on the meal, motion reduced: $reduced',
      (tester) async {
        await open(tester, reduced: reduced);
        final cover = id('day-open-dish');
        await tester.ensureVisible(cover);
        await tester.pumpAndSettle();
        await tester.timedDrag(
          cover,
          const Offset(150, 0),
          const Duration(seconds: 1),
        );
        await tester.pumpAndSettle();
        expect(find.text('Garden toast'), findsOneWidget);
        final start = tester.getCenter(cover);
        final finger = await tester.startGesture(start);
        await finger.moveBy(const Offset(-30, 0));
        await finger.moveBy(const Offset(-112, 0));
        await tester.pump();
        final dx = tester.getCenter(cover.first).dx;
        expect(dx, reduced ? closeTo(start.dx, .1) : lessThan(start.dx - 90));
        await finger.cancel();
        await tester.pumpAndSettle();
        expect(find.text('Garden toast'), findsOneWidget);
        expect(tester.getCenter(cover).dx, closeTo(start.dx, .1));
        await tester.timedDrag(
          cover,
          const Offset(-147, 0),
          const Duration(seconds: 1),
        );
        await tester.pumpAndSettle();
        expect(find.text('Tomato stew'), findsOneWidget);
        await tester.timedDrag(
          cover,
          const Offset(46, 0),
          const Duration(seconds: 1),
        );
        await tester.pumpAndSettle();
        expect(find.text('Tomato stew'), findsOneWidget);
        await tester.fling(cover, const Offset(70, 0), 750);
        await tester.pumpAndSettle();
        expect(find.text('Garden toast'), findsOneWidget);
        expect(id('day-meal-action'), findsOneWidget);
        expect(plans.marks, isEmpty);
      },
    );
  }

  for (final lost in [false, true]) {
    testWidgets(
      'two quick taps log once and reconcile both cards (lost response: $lost)',
      (tester) async {
        plans.loseResponse = lost;
        plans.barrier = Completer<void>();
        await open(tester);
        final action = id('day-meal-action');
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        await tester.tap(action);
        await tester.tap(action);
        await tester.pump();
        expect(plans.marks, ['my-plan/first']);
        plans.barrier!.complete();
        await tester.pumpAndSettle();
        expect(find.text('1/2'), findsOneWidget);
        expect(find.text('420'), findsOneWidget);
        expect(plans.loads, 2);
        expect(plans.requests, hasLength(2));
        await tap(tester, 'nav-diary');
        expect(id('food-log-entry-receipt'), findsOneWidget);
        expect(plans.marks, hasLength(1));
      },
    );
  }

  testWidgets('leaving during a pending mutation cancels the request', (
    tester,
  ) async {
    plans.barrier = Completer<void>();
    await open(tester);
    await tester.ensureVisible(id('day-meal-action'));
    await tester.tap(id('day-meal-action'));
    await tester.pump();
    expect(plans.saving!.isCancelled, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(plans.saving!.isCancelled, isTrue);
    plans.barrier!.complete();
    await tester.pumpAndSettle();
    expect(plans.logged, isFalse);
    expect(plans.requests, hasLength(1));
  });

  testWidgets('network failure shows recovery instead of an empty day', (
    tester,
  ) async {
    plans.offline = true;
    await open(tester);
    expect(find.text('Meal ideas'), findsNothing);
    expect(find.text('Ate as planned'), findsNothing);
    expect(find.text('Retry'), findsWidgets);
    plans.offline = false;
    await tester.tap(find.text('Retry').first);
    await tester.pumpAndSettle();
    expect(find.text('Garden toast'), findsOneWidget);
    expect(plans.requests, hasLength(2));
    expect(plans.marks, isEmpty);
  });

  testWidgets('a deleted recipe leaves another meal accessible', (
    tester,
  ) async {
    recipes.deleted = 'stew';
    await open(tester);
    expect(find.text('Garden toast'), findsOneWidget);
    await tap(tester, 'day-slot-dinner');
    expect(find.text('Ate as planned'), findsNothing);
    await tap(tester, 'day-slot-lunch');
    expect(find.text('Ate as planned'), findsOneWidget);
  });

  testWidgets(
    'plan and diary share local dates, can return forward and clamp at today',
    (tester) async {
      await open(tester);
      final yesterday = DateUtils.addDaysToDate(_today, -1);
      final tomorrow = DateUtils.addDaysToDate(_today, 1);
      String dateId(DateTime date) =>
          'day-date-${date.toIso8601String().split("T").first}';
      await tap(tester, 'day-full-plan');
      await tap(tester, dateId(yesterday));
      expect(plans.requests.last, yesterday);
      await tap(tester, 'nav-diary');
      expect(plans.requests.last, yesterday);
      expect(id(dateId(tomorrow)), findsNothing);
      await tap(tester, dateId(_today));
      expect(plans.requests.last, _today);
      await tap(tester, 'nav-plan');
      await tap(tester, dateId(tomorrow));
      await tap(tester, 'meal-plan-card');
      expect(
        tester
            .widget<MealPlanPreviewScreen>(find.byType(MealPlanPreviewScreen))
            .initialDate,
        tomorrow,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'nav-diary');
      expect(plans.requests.last, _today);
    },
  );

  for (final scale in [1.0, 1.6]) {
    testWidgets(
      'daily controls have labels and Android tap targets at $scale',
      (tester) async {
        Future<void> check() async {
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        }

        await open(tester, scale: scale);
        await check();
        await tap(tester, 'day-profile');
        await check();
        await tap(tester, 'avatar-milo');
        await tap(tester, 'nav-plan');
        await check();
        await tap(tester, 'nav-diary');
        await check();
        await tap(tester, 'journal-week');
        await check();
        for (int i = 0; i < 7; i++) {
          final size = tester.getSize(id('week-day-$i'));
          expect(
            size.shortestSide,
            greaterThanOrEqualTo(kMinInteractiveDimension),
          );
        }
        await tap(tester, 'week-day-6');
        expect(id('journal-average'), findsNothing);
        await tap(tester, 'nav-more');
        await tap(tester, 'shortcut-recipes');
        await check();
      },
    );
  }

  testWidgets('avatar, saved recipes and paused Milo are isolated by account', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'day-profile');
    await tap(tester, 'avatar-berry');
    await tap(tester, 'day-pause');
    await tap(tester, 'day-favorite');
    final raw = await const FlutterSecureStorage().read(
      key: 'tarelino_day_v1_A',
    );
    final data = jsonDecode(raw!);
    expect(data['favorites'], ['recipe:toast']);
    expect(data['avatar'], 'berry');
    expect(data['paused'], true);
    expect(raw, isNot(contains('example.org')));
    await open(tester, owner: 'B');
    expect(find.byTooltip('Add to favorites'), findsOneWidget);
    expect(find.byTooltip('Pause animation'), findsOneWidget);
    await open(tester);
    expect(find.byTooltip('Remove from favorites'), findsOneWidget);
    expect(find.byTooltip('Resume animation'), findsOneWidget);
    await tap(tester, 'nav-more');
    await tap(tester, 'shortcut-favorites');
    expect(find.text('Garden toast'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove from favorites'));
    await tester.pumpAndSettle();
    expect(find.text('Garden toast'), findsNothing);
  });

  testWidgets(
    'a week is opt-in, excludes empty days and drills back into the diary',
    (tester) async {
      plans.logged = true;
      await open(tester);
      await tap(tester, 'nav-diary');
      expect(plans.loads, 1);
      await tap(tester, 'journal-week');
      expect(plans.loads, 7);
      expect(find.text('Days logged 1 of 7'), findsOneWidget);
      expect(find.text('420 kcal'), findsOneWidget);
      await tap(tester, 'metric-1');
      expect(find.text('19 g'), findsOneWidget);
      expect(plans.loads, 7);
      await tap(tester, 'week-day-6');
      expect(id('food-log-entry-receipt'), findsOneWidget);
    },
  );

  testWidgets('customize, search, restore shortcuts after restart', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'nav-more');
    await tap(tester, 'day-customize');
    await tap(tester, 'pin-recipes');
    expect(tester.widget<FilledButton>(id('save-shortcuts')).onPressed, isNull);
    await tap(tester, 'pin-plans');
    await tap(tester, 'save-shortcuts');
    expect(id('shortcut-plans'), findsOneWidget);
    expect(id('shortcut-recipes'), findsNothing);
    await open(tester);
    await tap(tester, 'nav-more');
    expect(id('shortcut-plans'), findsOneWidget);
    await tester.enterText(id('day-search'), 'PANTRY');
    await tester.pumpAndSettle();
    expect(id('pantry-card'), findsOneWidget);
    expect(id('shortcut-plans'), findsNothing);
    expect(id('nutrition-setup-card'), findsNothing);
  });

  testWidgets(
    'changing a meal time persists the suggestion without writing the diary',
    (tester) async {
      await open(tester);
      await tap(tester, 'day-slot-time');
      final dialog = find.byType(TimePickerDialog);
      expect(
        tester.widget<TimePickerDialog>(dialog).initialTime,
        const TimeOfDay(hour: 13, minute: 0),
      );
      Navigator.of(
        tester.element(dialog),
      ).pop(const TimeOfDay(hour: 12, minute: 15));
      await tester.pumpAndSettle();
      expect(find.text('12:15'), findsOneWidget);
      await open(tester);
      expect(find.text('12:15'), findsOneWidget);
      expect(plans.marks, isEmpty);
      plans.logged = true;
      await open(tester);
      await tap(tester, 'day-slot-lunch');
      expect(find.text('11:48'), findsOneWidget);
    },
  );

  testWidgets('the plus menu routes to a meal only after a deliberate choice', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'nav-add');
    await tap(tester, 'add-plan');
    await tester.tap(find.text('Garden toast'));
    await tester.pumpAndSettle();
    expect(plans.marks, isEmpty);
    await tap(tester, 'confirm-planned');
    expect(plans.marks, ['my-plan/first']);
    expect(find.text('In diary'), findsOneWidget);
  });

  for (final language in ['ru', 'sk', 'uk', 'en']) {
    testWidgets('compact $language, large text and reduced motion', (
      tester,
    ) async {
      await open(tester, locale: language, scale: 2, reduced: true);
      expect(id('day-pause'), findsNothing);
      for (final tab in ['plan', 'diary', 'more', 'today', 'add']) {
        await tap(tester, 'nav-$tab');
        if (tab == 'diary') await tap(tester, 'journal-week');
        expect(tester.takeException(), isNull, reason: tab);
      }
    });
  }

  testWidgets('empty Today, collection and recipe share per-user favorites', (
    tester,
  ) async {
    plans.empty = true;
    await open(tester);
    await tap(tester, 'day-slot-breakfast');
    await tap(tester, 'day-favorite');
    await tap(tester, 'nav-more');
    await tap(tester, 'shortcut-recipes');
    expect(find.text('13 recipes'), findsOneWidget);
    await tap(tester, 'book-filter-favorite');
    expect(find.text('1 recipe'), findsOneWidget);
    await tap(tester, 'idea-toast');
    expect(find.byTooltip('Remove from favorites'), findsOneWidget);
    await tap(tester, 'idea-heart');
    await tap(tester, 'recipe-back');
    expect(find.textContaining('Tap the heart'), findsOneWidget);
    await tap(tester, 'book-reset');
    await tap(tester, 'book-heart-toast');
    await tap(tester, 'ideas-back');
    await tap(tester, 'nav-today');
    await tap(tester, 'day-slot-breakfast');
    expect(find.byTooltip('Remove from favorites'), findsOneWidget);
    await open(tester, owner: 'B');
    await tap(tester, 'nav-more');
    await tap(tester, 'shortcut-recipes');
    await tap(tester, 'book-filter-favorite');
    expect(find.textContaining('Tap the heart'), findsOneWidget);
    expect(plans.marks, isEmpty);
    expect(recipes.reads, isEmpty);
  });

  testWidgets(
    'collection search combines food, ingredient, time and favorites',
    (tester) async {
      plans.empty = true;
      await open(tester);
      await tap(tester, 'nav-more');
      await tap(tester, 'shortcut-recipes');
      await tap(tester, 'book-shuffle');
      await tap(tester, 'book-open');
      expect(id('starter-detail'), findsOneWidget);
      await tap(tester, 'recipe-back');
      await tester.enterText(id('book-search'), '  CHIcken   BROCCOLI ');
      await tester.pumpAndSettle();
      expect(find.text('1 recipe'), findsOneWidget);
      await tap(tester, 'book-heart-greens');
      await tap(tester, 'book-filter-favorite');
      await tap(tester, 'book-filter-quick');
      expect(find.textContaining('No matching dishes'), findsOneWidget);
      await tap(tester, 'book-filter-quick');
      await tap(tester, 'idea-greens');
      await tap(tester, 'recipe-back');
      expect(find.text('1 recipe'), findsOneWidget);
      await tap(tester, 'book-reset');
      expect(find.text('13 recipes'), findsOneWidget);
      expect(plans.marks, isEmpty);
      expect(recipes.reads, isEmpty);
    },
  );

  testWidgets('a short Milo recommendation keeps a full Android tap target', (
    tester,
  ) async {
    plans.empty = true;
    await open(tester);
    await tap(tester, 'nav-more');
    await tap(tester, 'shortcut-recipes');
    tester.view.physicalSize = const Size(760, 1024);
    tester.platformDispatcher.textScaleFactorTestValue = .85;
    await tester.pumpAndSettle();
    await tap(tester, 'book-shuffle');
    final title = id('book-pick');
    expect(tester.getSize(title).height, greaterThanOrEqualTo(48));
    // The title starts at the edge. A stadium clip would crop its first letters.
    final material = find.descendant(
      of: title,
      matching: find.byType(Material),
    );
    expect(tester.widget<Material>(material.first).clipBehavior, Clip.none);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await tester.tapAt(tester.getTopLeft(title) + const Offset(12, 4));
    await tester.pumpAndSettle();
    expect(id('starter-detail'), findsOneWidget);
    expect(plans.marks, isEmpty);
  });

  testWidgets('Slovak recipe search accepts typing without diacritics', (
    tester,
  ) async {
    plans.empty = true;
    await open(tester, locale: 'sk');
    await tap(tester, 'nav-more');
    await tap(tester, 'shortcut-recipes');
    await tester.enterText(id('book-search'), 'Pohanka brokolica');
    await tester.pumpAndSettle();
    expect(find.text('1 recept'), findsOneWidget);
    expect(id('idea-greens'), findsOneWidget);
    await tap(tester, 'book-reset');
    await tester.enterText(id('book-search'), 'Avokado vajcia');
    await tester.pumpAndSettle();
    expect(id('idea-toast'), findsOneWidget);
  });
}
