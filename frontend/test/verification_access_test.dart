import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_failure.dart';
import 'package:mealio/features/auth/domain/auth_user.dart';
import 'package:mealio/features/auth/presentation/auth_controller.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';
import 'helpers/auth_test_fakes.dart';
import 'helpers/empty_dashboard.dart';

Finder byId(String id) => find.byKey(Key(id));
Future<void> tapId(WidgetTester tester, String id) async {
  await tester.ensureVisible(byId(id));
  await tester.pumpAndSettle();
  await tester.tap(byId(id));
  await tester.pumpAndSettle();
}

AuthUser verified() => AuthUser(
  id: testAuthUser.id,
  email: testAuthUser.email,
  emailVerified: true,
  fullName: testAuthUser.fullName,
  createdAt: testAuthUser.createdAt,
  updatedAt: testAuthUser.updatedAt,
);

Future<FakeAuthRepository> home(
  WidgetTester tester, {
  bool confirmed = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  final repo = FakeAuthRepository(
    restoreHandler: () async => confirmed ? verified() : testAuthUser,
    currentUserHandler: () async => verified(),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...emptyDashboard,
        authRepositoryProvider.overrideWithValue(repo),
      ],
      child: const MealioApp(),
    ),
  );
  await tester.pumpAndSettle();
  expect(byId('home-screen'), findsOneWidget);
  return repo;
}

AuthUser _pending({String? address}) => AuthUser(
  id: testAuthUser.id,
  email: address ?? testAuthUser.email,
  fullName: null,
  emailVerificationRequired: true,
  createdAt: testAuthUser.createdAt,
  updatedAt: testAuthUser.updatedAt,
);

Future<FakeAuthRepository> _openVerification(
  WidgetTester tester, {
  bool guest = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  final repo = FakeAuthRepository(
    restoreHandler: () async => guest ? null : _pending(),
    currentUserHandler: () async => _pending(),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...emptyDashboard,
        authRepositoryProvider.overrideWithValue(repo),
      ],
      child: const MealioApp(),
    ),
  );
  await tester.pumpAndSettle();
  if (guest) {
    tester
        .element(byId('login-screen'))
        .go('/verify-email', extra: testAuthUser.email);
    await tester.pumpAndSettle();
  }
  expect(byId('verify-email-screen'), findsOneWidget);
  expect(byId('home-screen'), findsNothing);
  return repo;
}

String _value(WidgetTester tester, String id) => tester
    .widget<EditableText>(
      find.descendant(of: byId(id), matching: find.byType(EditableText)),
    )
    .controller
    .text;

void main() {
  testWidgets(
    'A successful OTP request pauses only resending and does not auto-send',
    (tester) async {
      final repo = await _openVerification(tester, guest: true);
      repo.verificationOtpRetryAfterSeconds = 37;
      await tapId(tester, 'verify-email-use-code-button');
      await tapId(tester, 'verify-email-otp-request-button');
      final button = byId('verify-email-otp-request-button');
      expect(tester.widget<TextButton>(button).onPressed, isNull);
      await tester.enterText(byId('verify-email-otp-field'), '001234');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(byId('verify-email-otp-confirm-button'))
            .onPressed,
        isNotNull,
      );
      await tester.pump(const Duration(seconds: 38));
      expect(tester.widget<TextButton>(button).onPressed, isNotNull);
      expect(repo.requestEmailVerificationOtpCalls, 1);
      expect(repo.confirmEmailVerificationOtpCalls, 0);
    },
  );

  testWidgets('Back returns home while the signed-in profile refreshes', (
    tester,
  ) async {
    final repo = await home(tester);
    final profile = Completer<AuthUser>();
    repo.currentUserHandler = () => profile.future;
    tester
        .element(byId('home-screen'))
        .go('/verify-email?token=synthetic-test-link');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(byId('verify-email-sync-loading'), findsOneWidget);
    await tester.tap(byId('verify-email-back-button'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(byId('home-screen'), findsOneWidget);
    profile.complete(verified());
    await tester.pumpAndSettle();
    expect(byId('home-verify-email'), findsNothing);
    expect(repo.confirmEmailVerificationCalls, 1);
    expect(repo.currentUserCalls, 1);
  });

  testWidgets(
    'Only unverified members see a reminder. A profile refresh removes it without another email',
    (tester) async {
      final repo = await home(tester);
      await tapId(tester, 'home-verify-email');
      expect(find.text(testAuthUser.email), findsOneWidget);
      await tapId(tester, 'verify-email-refresh-button');
      expect(repo.currentUserCalls, 1);
      await tapId(tester, 'verify-email-success-continue-button');
      expect(byId('home-screen'), findsOneWidget);
      expect(byId('home-verify-email'), findsNothing);
      expect(repo.requestEmailVerificationCalls, 0);
      expect(repo.requestEmailVerificationOtpCalls, 0);
    },
  );
  testWidgets('A restored verified session skips the reminder', (tester) async {
    final repo = await home(tester, confirmed: true);
    expect(byId('home-verify-email'), findsNothing);
    expect(repo.requestEmailVerificationCalls, 0);
  });
  testWidgets(
    'Expired deep link can be replaced by code mode without replaying it',
    (tester) async {
      final repo = await home(tester);
      repo.confirmEmailVerificationHandler = ({required token}) async =>
          throw AuthFailure.invalidEmailVerification();
      tester
          .element(byId('home-screen'))
          .go('/verify-email?token=expired-test-only');
      await tester.pumpAndSettle();
      await tapId(tester, 'verify-email-expired-new-link');
      await tapId(tester, 'verify-email-use-code-button');
      expect(repo.requestEmailVerificationOtpCalls, 0);
      await tapId(tester, 'verify-email-otp-request-button');
      await tester.enterText(byId('verify-email-otp-field'), '002345');
      await tester.pumpAndSettle();
      await tapId(tester, 'verify-email-otp-confirm-button');
      expect(repo.confirmEmailVerificationCalls, 1);
      expect(repo.confirmEmailVerificationOtpCalls, 1);
      expect(repo.currentUserCalls, 1);
      expect(byId('milo-success'), findsOneWidget);
    },
  );
  testWidgets('Switching modes during resend cannot trigger another delivery', (
    tester,
  ) async {
    final repo = await home(tester);
    final done = Completer<void>();
    repo.requestEmailVerificationHandler = ({required email}) => done.future;
    await tapId(tester, 'home-verify-email');
    await tester.tap(byId('verify-email-resend-button'));
    await tester.pump();
    expect(byId('verify-email-resend-loading'), findsOneWidget);
    await tester.tap(byId('verify-email-use-code-button'));
    await tester.pump();
    expect(byId('milo-mail'), findsOneWidget);
    done.complete();
    await tester.pumpAndSettle();
    expect(repo.requestEmailVerificationCalls, 1);
    expect(repo.requestEmailVerificationOtpCalls, 0);
  });
  testWidgets('Android back clears code and stays on the link screen', (
    tester,
  ) async {
    final repo = await home(tester);
    await tapId(tester, 'home-verify-email');
    await tapId(tester, 'verify-email-use-code-button');
    await tester.enterText(byId('verify-email-otp-field'), '008241');
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(byId('milo-mail'), findsOneWidget);
    await tapId(tester, 'verify-email-use-code-button');
    expect(
      tester.widget<TextField>(byId('verify-email-otp-field')).controller!.text,
      isEmpty,
    );
    expect(repo.confirmEmailVerificationOtpCalls, 0);
  });

  testWidgets(
    'Only a matching refreshed profile may show success after a signed-in link',
    (tester) async {
      final repo = await home(tester);
      final profile = Completer<AuthUser>();
      repo.currentUserHandler = () => profile.future;
      tester
          .element(byId('home-screen'))
          .go('/verify-email?token=synthetic-test-link');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(repo.confirmEmailVerificationCalls, 1);
      expect(repo.currentUserCalls, 1);
      expect(byId('milo-success'), findsNothing);
      profile.complete(testAuthUser);
      await tester.pumpAndSettle();
      expect(byId('milo-success'), findsNothing);
      expect(byId('verify-email-sync-retry-button'), findsNothing);
      expect(find.textContaining('The link did not verify'), findsOneWidget);
      expect(find.text(testAuthUser.email), findsOneWidget);
      expect(byId('verify-email-logout-button'), findsOneWidget);
      await tapId(tester, 'verify-email-account-return-button');
      expect(byId('verify-email-resend-button'), findsOneWidget);
      expect(repo.requestEmailVerificationCalls, 0);
      expect(repo.currentUserCalls, 1);
      repo.currentUserHandler = () async => verified();
      await tapId(tester, 'verify-email-refresh-button');
      expect(repo.confirmEmailVerificationCalls, 1);
      expect(repo.currentUserCalls, 2);
      expect(byId('milo-success'), findsOneWidget);
    },
  );

  testWidgets(
    'A pending profile after retry returns to the current address without replaying the link',
    (tester) async {
      final repo = await _openVerification(tester);
      repo.currentUserHandler = () async => throw AuthFailure.connection();
      tester
          .element(byId('verify-email-screen'))
          .go(
            '/verify-email?token=other-address-test',
            extra: 'other@example.com',
          );
      await tester.pumpAndSettle();
      expect(byId('verify-email-sync-retry-button'), findsOneWidget);
      expect(byId('verify-email-account-return-button'), findsNothing);
      repo.currentUserHandler = () async => _pending();
      await tapId(tester, 'verify-email-sync-retry-button');
      expect(byId('verify-email-sync-retry-button'), findsNothing);
      expect(byId('milo-success'), findsNothing);
      expect(byId('verify-email-back-button'), findsNothing);
      expect(find.text(testAuthUser.email), findsOneWidget);
      expect(find.text('other@example.com'), findsNothing);
      expect(byId('verify-email-logout-button'), findsOneWidget);
      await tapId(tester, 'verify-email-account-return-button');
      expect(byId('verify-email-resend-button'), findsOneWidget);
      expect(byId('verify-email-use-code-button'), findsOneWidget);
      expect(byId('verify-email-back-button'), findsNothing);
      expect(find.text(testAuthUser.email), findsOneWidget);
      expect(repo.currentUserCalls, 2);
      expect(repo.requestEmailVerificationCalls, 0);
      expect(repo.requestEmailVerificationOtpCalls, 0);
      await tapId(tester, 'verify-email-logout-button');
      expect(byId('login-screen'), findsOneWidget);
      expect(repo.confirmEmailVerificationCalls, 1);
    },
  );

  testWidgets(
    'A required verification screen has no Home escape and refreshes the profile',
    (tester) async {
      final repo = await _openVerification(tester);
      expect(byId('verify-email-continue-button'), findsNothing);
      expect(byId('verify-email-back-button'), findsNothing);
      expect(byId('verify-email-logout-button'), findsOneWidget);
      expect(repo.requestEmailVerificationCalls, 0);
      await tapId(tester, 'verify-email-refresh-button');
      expect(byId('verify-email-status-message'), findsOneWidget);
      await tapId(tester, 'verify-email-use-code-button');
      expect(byId('verify-email-otp-continue-button'), findsNothing);
      expect(byId('verify-email-logout-button'), findsOneWidget);
      await tester.enterText(byId('verify-email-otp-field'), '008821');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(byId('milo-mail'), findsOneWidget);
      expect(byId('home-screen'), findsNothing);
      repo.currentUserHandler = () async => verified();
      await tapId(tester, 'verify-email-refresh-button');
      expect(byId('milo-success'), findsOneWidget);
      expect(byId('verify-email-logout-button'), findsNothing);
      await tapId(tester, 'verify-email-success-continue-button');
      expect(byId('home-screen'), findsOneWidget);
      expect(repo.currentUserCalls, 2);
      expect(repo.confirmEmailVerificationOtpCalls, 0);
    },
  );

  for (final guest in [true, false]) {
    testWidgets(
      'Changing the address returns to registration with only the email (guest=$guest)',
      (tester) async {
        final repo = await _openVerification(tester, guest: guest);
        final done = Completer<void>();
        repo.logoutHandler = () => done.future;
        await tapId(tester, 'verify-email-use-code-button');
        await tester.enterText(byId('verify-email-otp-field'), '009900');
        await tester.pumpAndSettle();
        await tapId(tester, 'verify-email-edit-button');
        expect(byId('register-screen'), findsOneWidget);
        expect(_value(tester, 'register-email-field'), testAuthUser.email);
        expect(_value(tester, 'register-password-field'), isEmpty);
        expect(byId('verify-email-otp-field'), findsNothing);
        expect(repo.logoutCalls, guest ? 0 : 1);
        expect(repo.registerCalls, 0);
        expect(repo.confirmEmailVerificationOtpCalls, 0);
        done.complete();
        await tester.pumpAndSettle();
        expect(byId('register-screen'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'Expired link permits guest restart without repeating the confirmation',
    (tester) async {
      final repo = await _openVerification(tester, guest: true);
      repo.confirmEmailVerificationHandler = ({required token}) async =>
          throw AuthFailure.invalidEmailVerification();
      tester
          .element(byId('verify-email-screen'))
          .go('/verify-email?token=expired-test-only');
      await tester.pumpAndSettle();
      await tapId(tester, 'verify-email-restart-registration');
      expect(byId('register-screen'), findsOneWidget);
      expect(_value(tester, 'register-email-field'), isEmpty);
      expect(repo.confirmEmailVerificationCalls, 1);
      expect(repo.requestEmailVerificationCalls, 0);
      expect(repo.registerCalls, 0);
    },
  );

  testWidgets(
    'A failed refresh offers a safe exit even if session cleanup fails',
    (tester) async {
      final repo = await _openVerification(tester);
      repo.currentUserHandler = () async => throw AuthFailure.connection();
      repo.logoutHandler = () async => throw AuthFailure.unexpected();
      await tapId(tester, 'verify-email-use-code-button');
      await tester.enterText(byId('verify-email-otp-field'), '001234');
      await tester.pumpAndSettle();
      await tapId(tester, 'verify-email-otp-confirm-button');
      expect(byId('verify-email-sync-retry-button'), findsOneWidget);
      expect(byId('verify-email-sync-continue-button'), findsNothing);
      await tapId(tester, 'verify-email-logout-button');
      expect(byId('login-screen'), findsOneWidget);
      expect(byId('home-screen'), findsNothing);
      expect(repo.logoutCalls, 1);
      expect(tester.takeException(), isNull);
      expect(_value(tester, 'login-email-field'), isEmpty);
    },
  );

  testWidgets(
    'Link resend countdown survives switching methods and expires without sending',
    (tester) async {
      final repo = await _openVerification(tester, guest: true);
      repo.requestEmailVerificationHandler = ({required email}) async =>
          throw AuthFailure.rateLimited(retryAfterSeconds: 12);
      final strings = AppLocalizations.of(
        tester.element(byId('verify-email-screen')),
      );
      final resend = byId('verify-email-resend-button');
      await tapId(tester, 'verify-email-resend-button');
      expect(tester.widget<FilledButton>(resend).onPressed, isNull);
      expect(find.text(strings.authRetryAfter(12)), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text(strings.authRetryAfter(10)), findsOneWidget);
      await tapId(tester, 'verify-email-use-code-button');
      expect(
        tester
            .widget<TextButton>(byId('verify-email-otp-request-button'))
            .onPressed,
        isNotNull,
      );
      await tapId(tester, 'verify-email-use-link-button');
      expect(tester.widget<FilledButton>(resend).onPressed, isNull);
      await tester.pump(const Duration(seconds: 12));
      expect(tester.widget<FilledButton>(resend).onPressed, isNotNull);
      expect(repo.requestEmailVerificationCalls, 1);
      expect(repo.requestEmailVerificationOtpCalls, 0);
      repo.requestEmailVerificationHandler = null;
      await tapId(tester, 'verify-email-resend-button');
      expect(repo.requestEmailVerificationCalls, 2);
      expect(find.text(strings.verificationInstructionsSent), findsOneWidget);
    },
  );

  testWidgets(
    '429 keeps leading zeroes and disables only the affected operation',
    (tester) async {
      final repo = await _openVerification(tester, guest: true);
      final strings = AppLocalizations.of(
        tester.element(byId('verify-email-screen')),
      );
      repo.requestEmailVerificationOtpHandler = ({required email}) async =>
          throw AuthFailure.rateLimited(retryAfterSeconds: 7);
      repo.confirmEmailVerificationOtpHandler =
          ({required email, required code}) async =>
              throw AuthFailure.rateLimited(retryAfterSeconds: 9);
      await tapId(tester, 'verify-email-use-code-button');
      final request = byId('verify-email-otp-request-button');
      final confirm = byId('verify-email-otp-confirm-button');
      await tester.enterText(byId('verify-email-otp-field'), '000231');
      await tester.pumpAndSettle();
      await tapId(tester, 'verify-email-otp-request-button');
      expect(find.text(strings.authRetryAfter(7)), findsOneWidget);
      expect(tester.widget<TextButton>(request).onPressed, isNull);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      expect(_value(tester, 'verify-email-otp-field'), '000231');
      await tapId(tester, 'verify-email-otp-confirm-button');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(find.text(strings.authRetryAfter(9)), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repo.confirmEmailVerificationOtpCalls, 1);
      await tester.pump(const Duration(seconds: 10));
      expect(tester.widget<TextButton>(request).onPressed, isNotNull);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      expect(_value(tester, 'verify-email-otp-field'), '000231');
      expect(repo.requestEmailVerificationOtpCalls, 1);
      expect(repo.confirmEmailVerificationOtpCalls, 1);
      repo.confirmEmailVerificationOtpHandler = null;
      await tapId(tester, 'verify-email-otp-confirm-button');
      expect(repo.lastVerificationOtpCode, '000231');
      expect(byId('milo-success'), findsOneWidget);
    },
  );

  testWidgets(
    'A pending result from a previous address cannot confirm the new one',
    (tester) async {
      final repo = await _openVerification(tester);
      final pending = Completer<void>();
      repo.confirmEmailVerificationOtpHandler =
          ({required email, required code}) => pending.future;
      await tapId(tester, 'verify-email-use-code-button');
      await tester.enterText(byId('verify-email-otp-field'), '008421');
      await tester.pumpAndSettle();
      final button = byId('verify-email-otp-confirm-button');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
      expect(repo.confirmEmailVerificationOtpCalls, 1);
      final session = ProviderScope.containerOf(
        tester.element(byId('verify-email-screen')),
      );
      repo.currentUserHandler = () async =>
          _pending(address: 'updated@example.com');
      await session.read(authControllerProvider.notifier).reloadCurrentUser();
      await tester.pumpAndSettle();
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('updated@example.com'), findsOneWidget);
      expect(find.bySemanticsLabel(testAuthUser.email), findsNothing);
      expect(byId('milo-success'), findsNothing);
      expect(repo.currentUserCalls, 1);
      await tapId(tester, 'verify-email-use-code-button');
      expect(_value(tester, 'verify-email-otp-field'), isEmpty);
    },
  );
}
