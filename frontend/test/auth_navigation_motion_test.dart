import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/presentation/welcome_screen.dart';

import 'helpers/auth_test_fakes.dart';

void main() {
  Finder key(String id) => find.byKey(Key(id));
  final welcome = key('welcome-screen');
  final register = key('register-screen');
  final login = key('login-screen');

  Future<void> start(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            FakeAuthRepository(restoreHandler: () async => null),
          ),
          showWelcomeProvider.overrideWith((ref) async => true),
        ],
        child: const MealioApp(),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String id) async {
    await t.ensureVisible(key(id));
    await t.pumpAndSettle();
    await t.tap(key(id));
    await t.pump();
  }

  testWidgets('Android push and system back move both auth pages in sync', (
    t,
  ) async {
    await start(t);
    await tap(t, 'welcome-register-button');
    await t.pump(const Duration(milliseconds: 80));
    expect(t.getTopLeft(register).dx, inExclusiveRange(0, 390));
    expect(t.getTopLeft(welcome).dx, inExclusiveRange(-150, 0));
    await t.pumpAndSettle();
    expect(t.getTopLeft(register), Offset.zero);

    await t.binding.handlePopRoute();
    await t.pump();
    await t.pump(const Duration(milliseconds: 80));
    expect(t.getTopLeft(register).dx, inExclusiveRange(0, 390));
    expect(t.getTopLeft(welcome).dx, inExclusiveRange(-150, 0));
    await t.pumpAndSettle();
    expect(t.getTopLeft(welcome), Offset.zero);
    expect(register, findsNothing);
  });

  testWidgets(
    'Replacing the stack reveals login without retaining the signup form',
    (t) async {
      await start(t);
      await tap(t, 'welcome-register-button');
      await t.pumpAndSettle();
      await t.enterText(key('register-email-field'), 'demo@example.com');
      await tap(t, 'register-login-button');
      await t.pump(const Duration(milliseconds: 75));
      expect(t.getTopLeft(login).dx, 0);
      expect(t.getTopLeft(login).dy, inExclusiveRange(0, 35));
      await t.pumpAndSettle();
      expect(t.getTopLeft(login), Offset.zero);
      expect(GoRouter.of(t.element(login)).canPop(), isFalse);
      expect(find.text('demo@example.com'), findsOneWidget);
      expect(
        find.byKey(const Key('register-screen'), skipOffstage: false),
        findsNothing,
      );
    },
  );

  testWidgets('Reduced motion skips both directions and keeps form state', (
    t,
  ) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await start(t);
    await tap(t, 'welcome-login-button');
    await t.pump();
    expect(t.getTopLeft(login), Offset.zero);
    final route = ModalRoute.of(t.element(login))!;
    expect(route.transitionDuration, Duration.zero);
    expect(route.reverseTransitionDuration, Duration.zero);
    await t.enterText(key('login-email-field'), 'demo@example.com');
    await tap(t, 'forgot-password-button');
    await t.pump();
    expect(t.getTopLeft(key('forgot-password-screen')), Offset.zero);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(t.getTopLeft(login), Offset.zero);
    expect(find.text('demo@example.com'), findsOneWidget);
  });

  testWidgets(
    'Predictive back cancel keeps the form and commit returns to welcome',
    (t) async {
      Future<void> gesture(String name, [double? progress]) async {
        final message = const StandardMethodCodec().encodeMethodCall(
          MethodCall(
            name,
            progress == null
                ? null
                : {
                    'touchOffset': [5.0 + 300 * progress, 300.0],
                    'progress': progress,
                    'swipeEdge': 0,
                  },
          ),
        );
        await t.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          message,
          (_) {},
        );
        await t.pump();
      }

      await start(t);
      await tap(t, 'welcome-register-button');
      await t.pumpAndSettle();
      await t.enterText(key('register-email-field'), 'demo@example.com');
      await t.pumpAndSettle();
      await gesture('startBackGesture', 0);
      await gesture('updateBackGestureProgress', .4);
      expect(t.getTopLeft(register).dx, greaterThan(0));
      await gesture('cancelBackGesture');
      await t.pumpAndSettle();
      expect(t.getTopLeft(register), Offset.zero);
      expect(find.text('demo@example.com'), findsOneWidget);

      await gesture('startBackGesture', 0);
      await gesture('updateBackGestureProgress', .6);
      await gesture('commitBackGesture');
      await t.pumpAndSettle();
      expect(welcome, findsOneWidget);
      expect(register, findsNothing);
    },
  );

  testWidgets('No link credentials appear in route metadata', (t) async {
    await start(t);
    GoRouter.of(t.element(welcome)).go('/reset-password?token=sample-link');
    await t.pumpAndSettle();
    final route = ModalRoute.of(t.element(key('reset-password-screen')))!;
    final page = route.settings as Page;
    expect(page.name, '/reset-password');
    expect(page.arguments, isNull);
    expect(page.key.toString(), isNot(contains('sample-link')));
    expect(page.restorationId, isNot(contains('sample-link')));
  });

  testWidgets(
    'iOS preserves the system edge swipe',
    (t) async {
      await start(t);
      await tap(t, 'welcome-login-button');
      await t.pumpAndSettle();
      await t.dragFrom(const Offset(2, 370), const Offset(330, 0));
      await t.pumpAndSettle();
      expect(welcome, findsOneWidget);
      expect(login, findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
