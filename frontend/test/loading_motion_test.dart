import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/core/widgets/loading_motion.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_user.dart';
import 'package:mealio/features/auth/presentation/milo_scene.dart';
import 'package:mealio/features/auth/presentation/tarelino_header.dart';
import 'package:mealio/features/auth/presentation/welcome_screen.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

import 'helpers/auth_test_fakes.dart';

void main() {
  const button = Key('test-submit');
  const idle = 'Создать аккаунт';
  const pending = 'Создаём аккаунт…';
  const skeleton = Key('session-skeleton');
  Finder action() => find.byKey(button);

  Widget subject({
    required bool busy,
    bool reduce = false,
    VoidCallback? tap,
  }) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(
        disableAnimations: reduce,
        textScaler: const TextScaler.linear(1.6),
      ),
      child: Scaffold(
        body: Center(
          child: SizedBox(
            width: 270,
            child: AuthSubmit(
              label: idle,
              busyLabel: pending,
              busy: busy,
              onPressed: tap ?? () {},
              buttonKey: button,
            ),
          ),
        ),
      ),
    ),
  );

  double opacity(WidgetTester t, String label) => t
      .widget<Opacity>(
        find
            .ancestor(of: find.text(label), matching: find.byType(Opacity))
            .first,
      )
      .opacity;

  testWidgets(
    'one accessible status, immediate lock and stable size during a slow request',
    (t) async {
      var taps = 0;
      void submit() => taps++;
      await t.pumpWidget(subject(busy: false, tap: submit));
      final bounds = t.getRect(action());
      await t.pumpWidget(subject(busy: true, tap: submit));
      expect(t.widget<FilledButton>(action()).onPressed, isNull);
      expect(find.bySemanticsLabel(pending), findsOneWidget);
      expect(find.bySemanticsLabel(idle), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await t.tap(action());
      expect(taps, 0);
      await t.pump(const Duration(milliseconds: 125));
      expect(opacity(t, idle), 1);
      expect(opacity(t, pending), 0);
      await t.pump(const Duration(milliseconds: 160));
      expect(opacity(t, pending), inExclusiveRange(0, 1));
      expect(t.getRect(action()), bounds);
      await t.pump(const Duration(milliseconds: 620));
      expect(opacity(t, pending), 1);
      expect(find.byType(ActionGleam), findsOneWidget);
      expect(t.getRect(action()), bounds);
      await t.pumpWidget(subject(busy: false, tap: submit));
      expect(opacity(t, idle), 1);
      expect(find.byType(ActionGleam), findsNothing);
      expect(t.getRect(action()), bounds);
      await t.tap(action());
      expect(taps, 1);
      await t.pumpAndSettle();
    },
  );

  testWidgets('fast requests do not flash a caption or hold the next action', (
    t,
  ) async {
    await t.pumpWidget(subject(busy: true));
    await t.pump(const Duration(milliseconds: 145));
    expect(opacity(t, pending), 0);
    await t.pumpWidget(subject(busy: false));
    expect(t.widget<FilledButton>(action()).onPressed, isNotNull);
    expect(opacity(t, idle), 1);
    await t.pumpAndSettle();
    expect(opacity(t, pending), 0);
    expect(find.bySemanticsLabel(pending), findsNothing);
  });

  testWidgets(
    'reduced motion gives an immediate, static status without a running ticker',
    (t) async {
      await t.pumpWidget(subject(busy: true, reduce: true));
      expect(opacity(t, pending), 1);
      await t.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 1),
      );
      await t.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Column(
              children: [
                LoadingShimmer(
                  semanticsLabel: 'Please wait',
                  child: SizedBox(width: 100, height: 50),
                ),
                PendingDots(label: 'Saving'),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 1),
      );
      expect(find.bySemanticsLabel('Please wait'), findsOneWidget);
      expect(find.bySemanticsLabel('Saving'), findsOneWidget);
      expect(t.binding.hasScheduledFrame, isFalse);
    },
  );

  testWidgets(
    'slow restore shows a passive skeleton until the login page is available',
    (t) async {
      final restore = Completer<AuthUser?>();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            showWelcomeProvider.overrideWith((ref) async => false),
            authRepositoryProvider.overrideWithValue(
              FakeAuthRepository(restoreHandler: () => restore.future),
            ),
          ],
          child: const MealioApp(),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 130));
      expect(find.byType(MiloScene), findsNothing);
      await t.pump(const Duration(milliseconds: 380));
      expect(find.byKey(skeleton), findsOneWidget);
      expect(find.byType(MiloScene), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      expect(find.byKey(const Key('language-button')), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      restore.complete(null);
      await t.pumpAndSettle();
      expect(find.byKey(skeleton), findsNothing);
      expect(find.byKey(const Key('login-screen')), findsOneWidget);
    },
  );

  testWidgets(
    'a stalled welcome preference still exits the static splash on timeout',
    (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final storage = _SlowPreferences();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            flutterSecureStorageProvider.overrideWithValue(storage),
            authRepositoryProvider.overrideWithValue(
              FakeAuthRepository(restoreHandler: () async => null),
            ),
          ],
          child: const MealioApp(),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byKey(skeleton), findsOneWidget);
      expect(t.binding.hasScheduledFrame, isFalse);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('login-screen')), findsOneWidget);
      storage.value.complete(null);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('login-screen')), findsOneWidget);
    },
  );
}

class _SlowPreferences extends Fake implements FlutterSecureStorage {
  final value = Completer<String?>();
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => value.future;
}
