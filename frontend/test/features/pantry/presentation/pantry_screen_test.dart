import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mealio/features/pantry/domain/pantry_failure.dart';
import 'package:mealio/features/pantry/domain/pantry_item.dart';
import 'package:mealio/features/pantry/presentation/pantry_providers.dart';
import 'package:mealio/features/pantry/presentation/pantry_screen.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

void main() {
  final pantryItem = PantryItem(
    id: 'pantry-1',
    userId: 'user-1',
    ingredientId: 'ingredient-1',
    quantityG: 250.5,
    expiresAt: null,
    createdAt: DateTime.parse('2026-09-10T10:00:00Z'),
    updatedAt: DateTime.parse('2026-09-10T10:00:00Z'),
    ingredient: Ingredient(
      id: 'ingredient-1',
      name: 'Oats',
      category: null,
      createdAt: DateTime.parse('2026-09-01T10:00:00Z'),
      nutritionValue: null,
    ),
  );

  Widget createScreen(
    Future<List<PantryItem>> Function() load, {
    String locale = 'en',
  }) {
    return ProviderScope(
      key: UniqueKey(),
      overrides: [pantryItemsProvider.overrideWith((ref) => load())],
      child: MaterialApp(
        locale: Locale(locale),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const PantryScreen(),
      ),
    );
  }

  testWidgets('shows loading while pantry is unresolved', (tester) async {
    final completer = Completer<List<PantryItem>>();

    await tester.pumpWidget(createScreen(() => completer.future));
    await tester.pump();

    expect(find.byKey(const Key('pantry-loading-indicator')), findsOneWidget);

    completer.complete([]);
    await tester.pumpAndSettle();
  });

  testWidgets('Add action is visible in loading, empty, list, and error', (
    tester,
  ) async {
    final completer = Completer<List<PantryItem>>();
    await tester.pumpWidget(createScreen(() => completer.future));
    await tester.pump();
    expect(find.byKey(const Key('pantry-add-button')), findsOneWidget);
    completer.complete([]);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pantry-add-button')), findsOneWidget);

    await tester.pumpWidget(createScreen(() async => [pantryItem]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pantry-add-button')), findsOneWidget);

    await tester.pumpWidget(
      createScreen(() async => throw PantryFailure.backend()),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pantry-add-button')), findsOneWidget);
  });

  testWidgets('Add action pushes /pantry/add', (tester) async {
    final router = GoRouter(
      initialLocation: '/pantry',
      routes: [
        GoRoute(
          path: '/pantry',
          builder: (context, state) => const PantryScreen(),
        ),
        GoRoute(
          path: '/pantry/add',
          builder: (context, state) =>
              const Scaffold(key: Key('fake-add-screen')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [pantryItemsProvider.overrideWith((ref) async => [])],
        child: MaterialApp.router(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('pantry-add-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fake-add-screen')), findsOneWidget);
  });

  for (final config in [
    ('sk', const Size(740, 320), 1.0),
    ('ru', const Size(320, 600), 2.0),
  ]) {
    final (locale, size, scale) = config;
    testWidgets(
      'short pantry pages scroll without covering content ($locale)',
      (tester) async {
        final view = tester.view;
        view.devicePixelRatio = 1;
        view.physicalSize = size;
        view.padding = const FakeViewPadding(top: 32, bottom: 24);
        view.viewPadding = const FakeViewPadding(top: 32, bottom: 24);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final l = await AppLocalizations.delegate.load(Locale(locale));
        await tester.pumpWidget(createScreen(() async => [], locale: locale));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final message = find.text(l.pantryEmptyDescription);
        await tester.ensureVisible(message);
        await tester.pumpAndSettle();
        final add = find.byKey(const Key('pantry-add-button'));
        expect(add.hitTestable(), findsOneWidget);
        expect(tester.getRect(message).overlaps(tester.getRect(add)), isFalse);
        expect(
          tester.getRect(message).bottom,
          lessThanOrEqualTo(size.height - 24 + .01),
        );

        await tester.pumpWidget(
          createScreen(
            () async => throw PantryFailure.connection(),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final retry = find.byKey(const Key('pantry-retry-button'));
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        expect(retry.hitTestable(), findsOneWidget);
        expect(tester.getRect(retry).overlaps(tester.getRect(add)), isFalse);
      },
    );
  }

  testWidgets(
    'a shelf can be filtered, searched across locales, reset and read as a list',
    (tester) async {
      tester.view.physicalSize = const Size(390, 935);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime.now().toUtc();
      PantryItem make(String id, String name, int? days) => PantryItem(
        id: id,
        userId: 'u',
        ingredientId: 'i-$id',
        quantityG: 182.25,
        expiresAt: days == null ? null : now.add(Duration(days: days)),
        createdAt: now,
        updatedAt: now,
        ingredient: Ingredient(
          id: 'i-$id',
          name: name,
          category: 'Food',
          createdAt: now,
          nutritionValue: null,
        ),
      );
      final rows = [
        make('a', 'Broccoli', -2),
        make('b', 'Авокадо', 1),
        make('c', 'Custom label', null),
      ];
      var loads = 0;
      await tester.pumpWidget(
        createScreen(() async {
          loads++;
          return rows;
        }),
      );
      await tester.pumpAndSettle();
      Finder key(String id) => find.byKey(Key(id));
      Future<void> tap(String id) async {
        await tester.ensureVisible(key(id));
        await tester.pumpAndSettle();
        await tester.tap(key(id));
        await tester.pumpAndSettle();
      }

      for (final item in rows) {
        expect(key('pantry-item-${item.id}'), findsOneWidget);
      }
      expect(find.text('Expired'), findsOneWidget);
      await tap('pantry-filter-soon');
      expect(key('pantry-item-b'), findsOneWidget);
      expect(key('pantry-item-a'), findsNothing);
      expect(key('pantry-item-c'), findsNothing);
      // Tools that tap the centre of an accessibility node must hit the
      // remaining ingredient, even when two spaces on its shelf are empty.
      final tile = key('pantry-item-b');
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      final node = tester.semantics.find(tile);
      expect(node.label, contains('Авокадо'));
      expect(node.rect.size, tester.getSize(tile));
      await tester.enterText(key('pantry-search'), 'BROKOLICA');
      await tester.pumpAndSettle();
      expect(key('pantry-reset'), findsOneWidget);
      await tap('pantry-reset');
      expect(key('pantry-item-b'), findsOneWidget);
      await tester.enterText(key('pantry-search'), 'avokado food');
      await tester.pumpAndSettle();
      expect(key('pantry-item-a'), findsNothing);
      expect(key('pantry-item-b'), findsOneWidget);
      await tester.enterText(key('pantry-search'), '');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await tap('pantry-filter-undated');
      expect(key('pantry-item-c'), findsOneWidget);
      expect(key('pantry-item-b'), findsNothing);
      await tap('pantry-filter-expired');
      await tap('pantry-layout');
      expect(key('pantry-item-a'), findsOneWidget);
      expect(find.textContaining('Expires '), findsOneWidget);
      expect(key('pantry-item-b'), findsNothing);
      expect(loads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows an empty state', (tester) async {
    await tester.pumpWidget(createScreen(() async => []));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pantry-empty-state')), findsOneWidget);
    expect(find.text('Your pantry is empty'), findsOneWidget);
  });

  testWidgets('shows ingredient name and quantity in list state', (
    tester,
  ) async {
    await tester.pumpWidget(createScreen(() async => [pantryItem]));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pantry-list')), findsOneWidget);
    expect(find.text('Oats'), findsOneWidget);
    expect(find.text('250.5 g'), findsOneWidget);
  });

  testWidgets('shows expiry only for items that have one', (tester) async {
    final expiringItem = PantryItem(
      id: pantryItem.id,
      userId: pantryItem.userId,
      ingredientId: pantryItem.ingredientId,
      quantityG: pantryItem.quantityG,
      expiresAt: DateTime.parse('2026-10-01T00:00:00Z'),
      createdAt: pantryItem.createdAt,
      updatedAt: pantryItem.updatedAt,
      ingredient: pantryItem.ingredient,
    );
    await tester.pumpWidget(createScreen(() async => [expiringItem]));
    await tester.pumpAndSettle();
    expect(find.textContaining('Expires Oct 1, 2026'), findsOneWidget);

    await tester.pumpWidget(createScreen(() async => [pantryItem]));
    await tester.pumpAndSettle();
    expect(find.textContaining('Expires'), findsNothing);
  });

  testWidgets('tapping an item opens its edit route with the exact item', (
    tester,
  ) async {
    PantryItem? routeItem;
    final router = GoRouter(
      initialLocation: '/pantry',
      routes: [
        GoRoute(path: '/pantry', builder: (_, _) => const PantryScreen()),
        GoRoute(
          path: '/pantry/:pantryItemId/edit',
          builder: (_, state) {
            routeItem = state.extra as PantryItem?;
            return const Scaffold(key: Key('fake-edit-screen'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pantryItemsProvider.overrideWith((ref) async => [pantryItem]),
        ],
        child: MaterialApp.router(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pantry-item-pantry-1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fake-edit-screen')), findsOneWidget);
    expect(routeItem, same(pantryItem));
  });

  testWidgets('nullable nested values render safely', (tester) async {
    await tester.pumpWidget(createScreen(() async => [pantryItem]));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('pantry-item-pantry-1')), findsOneWidget);
  });

  testWidgets('shows a connection-specific safe failure', (tester) async {
    await tester.pumpWidget(
      createScreen(() async => throw PantryFailure.connection()),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pantry-error-state')), findsOneWidget);
    expect(
      find.text('Unable to connect to the server. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('shows the generic safe message for backend failures', (
    tester,
  ) async {
    await tester.pumpWidget(
      createScreen(() async => throw PantryFailure.backend()),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Unable to load your pantry. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('DioException'), findsNothing);
  });

  testWidgets('retry reloads after a failure and shows success', (
    tester,
  ) async {
    var calls = 0;
    Future<List<PantryItem>> load() async {
      calls++;
      if (calls == 1) {
        throw PantryFailure.backend();
      }
      return [pantryItem];
    }

    await tester.pumpWidget(createScreen(load));
    await tester.pumpAndSettle();
    expect(calls, 1);

    await tester.tap(find.byKey(const Key('pantry-retry-button')));
    await tester.pumpAndSettle();

    expect(calls, 2);
    expect(find.text('Oats'), findsOneWidget);
    expect(find.byKey(const Key('pantry-error-state')), findsNothing);
  });
}
