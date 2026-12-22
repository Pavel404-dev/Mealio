import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/presentation/welcome_screen.dart';

import 'helpers/auth_test_fakes.dart';

void main() {
  Future<void> start(
    WidgetTester t, {
    bool fresh = true,
    bool member = false,
  }) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            FakeAuthRepository(
              restoreHandler: () async => member ? testAuthUser : null,
            ),
          ),
          showWelcomeProvider.overrideWith((ref) async => fresh),
        ],
        child: const MealioApp(),
      ),
    );
    await t.pumpAndSettle();
  }

  Finder key(String id) => find.byKey(Key(id));
  Future<void> tap(WidgetTester t, String id) async {
    await t.ensureVisible(key(id));
    await t.pumpAndSettle();
    await t.tap(key(id));
    await t.pumpAndSettle();
  }

  testWidgets(
    'A first visit offers registration, back and an existing account path',
    (t) async {
      await start(t);
      expect(key('welcome-screen'), findsOneWidget);
      await tap(t, 'welcome-register-button');
      expect(key('register-screen'), findsOneWidget);
      await tap(t, 'register-back-button');
      expect(key('welcome-screen'), findsOneWidget);
      await tap(t, 'welcome-login-button');
      expect(key('login-screen'), findsOneWidget);
      await tap(t, 'login-back-button');
      expect(key('welcome-screen'), findsOneWidget);
      await tap(t, 'welcome-register-button');
      await tap(t, 'register-login-button');
      expect(key('login-screen'), findsOneWidget);
    },
  );
  testWidgets('Returning visitors skip welcome', (t) async {
    await start(t, fresh: false);
    expect(key('login-screen'), findsOneWidget);
  });
  testWidgets('Existing session wins over a fresh preference', (t) async {
    await start(t, member: true);
    expect(key('home-screen'), findsOneWidget);
  });
  testWidgets('First visit with large type keeps both actions reachable', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await start(t);
    for (final id in ['welcome-register-button', 'welcome-login-button']) {
      await t.ensureVisible(key(id));
      await t.pumpAndSettle();
      expect(key(id).hitTestable(), findsOneWidget);
    }
    expect(t.takeException(), isNull);
  });
}
