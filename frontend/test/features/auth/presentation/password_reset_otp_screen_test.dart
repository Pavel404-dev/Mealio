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

import '../../../helpers/auth_test_fakes.dart';

void main() {
  void useLargeTestSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget createApp(FakeAuthRepository repository) {
    return ProviderScope(
      overrides: [authRepositoryProvider.overrideWithValue(repository)],
      child: const MealioApp(),
    );
  }

  Future<void> openLoggedOutOtpReset(
    WidgetTester tester,
    FakeAuthRepository repository, {
    String? email = 'pavel@example.com',
  }) async {
    useLargeTestSurface(tester);
    await tester.pumpWidget(createApp(repository));
    await tester.pumpAndSettle();

    final context = tester.element(find.byKey(const Key('login-screen')));
    GoRouter.of(context).go('/reset-password/code', extra: email);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('password-reset-otp-screen')), findsOneWidget);
  }

  final codeField = find.byKey(const Key('password-reset-otp-code-field'));
  final nextButton = find.byKey(
    const Key('password-reset-otp-continue-button'),
  );
  final passwordField = find.byKey(
    const Key('password-reset-otp-password-field'),
  );
  final saveButton = find.byKey(const Key('password-reset-otp-submit-button'));

  Future<void> goToPassword(WidgetTester tester, String code) async {
    expect(passwordField, findsNothing);
    expect(saveButton, findsNothing);
    await tester.enterText(codeField, code);
    await tester.tap(nextButton);
    await tester.pumpAndSettle();
    expect(codeField, findsNothing);
    expect(nextButton, findsNothing);
    expect(passwordField, findsOneWidget);
    expect(saveButton, findsOneWidget);
    expect(find.textContaining(code), findsNothing);
  }

  Future<void> enterValidReset(
    WidgetTester tester, {
    String code = '001234',
    String password = 'Mealio-new-password-123',
  }) async {
    await goToPassword(tester, code);
    await tester.enterText(
      find.byKey(const Key('password-reset-otp-password-field')),
      password,
    );
    await tester.enterText(
      find.byKey(const Key('password-reset-otp-confirm-password-field')),
      password,
    );
  }

  testWidgets('A lost reset response does not force a second email', (
    tester,
  ) async {
    useLargeTestSurface(tester);
    final repository = FakeAuthRepository(
      requestPasswordResetOtpHandler: ({required email}) async =>
          throw AuthFailure.connection(),
    );
    await tester.pumpWidget(createApp(repository));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('forgot-password-button')));
    await tester.pumpAndSettle();
    final email = find.byKey(const Key('forgot-password-email-field'));
    final haveCode = find.byKey(const Key('forgot-password-have-code-button'));
    await tester.enterText(email, 'invalid');
    await tester.tap(haveCode);
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(repository.requestPasswordResetOtpCalls, 0);

    await tester.enterText(email, '  Test@Example.com ');
    await tester.tap(find.byKey(const Key('forgot-password-submit-button')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('forgot-password-error-message')),
      findsOneWidget,
    );
    await tester.tap(haveCode);
    await tester.pumpAndSettle();
    await enterValidReset(tester, code: '001236');
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(repository.requestPasswordResetOtpCalls, 1);
    expect(repository.requestPasswordResetCalls, 0);
    expect(repository.lastPasswordResetOtpConfirmEmail, 'test@example.com');
    expect(repository.lastPasswordResetOtpCode, '001236');
    expect(find.text('Password reset complete'), findsOneWidget);
  });

  testWidgets(
    'Reset request delay follows the address and still allows confirmation',
    (tester) async {
      useLargeTestSurface(tester);
      final repository = FakeAuthRepository(
        requestPasswordResetOtpHandler: ({required email}) async =>
            throw AuthFailure.rateLimited(retryAfterSeconds: 30),
      );
      await tester.pumpWidget(createApp(repository));
      await tester.pumpAndSettle();
      final context = tester.element(find.byKey(const Key('login-screen')));
      GoRouter.of(context).go('/forgot-password', extra: 'test@example.com');
      await tester.pumpAndSettle();
      final request = find.byKey(const Key('forgot-password-submit-button'));
      await tester.tap(request);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(request).onPressed, isNull);
      expect(find.textContaining('Try again in '), findsOneWidget);
      await tester.showKeyboard(
        find.byKey(const Key('forgot-password-email-field')),
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repository.requestPasswordResetOtpCalls, 1);
      await tester.tap(
        find.byKey(const Key('forgot-password-have-code-button')),
      );
      await tester.pumpAndSettle();
      final resend = find.byKey(const Key('password-reset-otp-resend-button'));
      expect(tester.widget<TextButton>(resend).onPressed, isNull);
      await enterValidReset(tester);
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      expect(repository.confirmPasswordResetOtpCalls, 1);
      expect(repository.requestPasswordResetOtpCalls, 1);
      expect(find.text('Password reset complete'), findsOneWidget);
    },
  );

  testWidgets(
    'A temporary address edit cannot restart or erase the reset delay',
    (tester) async {
      useLargeTestSurface(tester);
      final repository = FakeAuthRepository(
        requestPasswordResetOtpHandler: ({required email}) async =>
            throw AuthFailure.rateLimited(retryAfterSeconds: 10),
      );
      await tester.pumpWidget(createApp(repository));
      await tester.pumpAndSettle();
      final context = tester.element(find.byKey(const Key('login-screen')));
      GoRouter.of(context).go('/forgot-password', extra: 'test@example.com');
      await tester.pumpAndSettle();
      final request = find.byKey(const Key('forgot-password-submit-button'));
      final email = find.byKey(const Key('forgot-password-email-field'));
      await tester.tap(request);
      await tester.pumpAndSettle();
      await tester.enterText(email, 'other@example.com');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(request).onPressed, isNotNull);
      await tester.pump(const Duration(seconds: 6));
      await tester.enterText(email, ' TEST@example.com ');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(request).onPressed, isNull);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(request).onPressed, isNotNull);
      expect(repository.requestPasswordResetOtpCalls, 1);
    },
  );

  testWidgets(
    'OTP confirmation waits for Retry-After and keeps code and password',
    (tester) async {
      var limited = true;
      final repository = FakeAuthRepository(
        confirmPasswordResetOtpHandler:
            ({required email, required code, required newPassword}) async {
              if (limited) throw AuthFailure.rateLimited(retryAfterSeconds: 15);
            },
      );
      await openLoggedOutOtpReset(tester, repository);
      await enterValidReset(tester);
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(saveButton).onPressed, isNull);
      expect(find.textContaining('Try again in '), findsOneWidget);
      limited = false;
      await tester.showKeyboard(
        find.byKey(const Key('password-reset-otp-confirm-password-field')),
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repository.confirmPasswordResetOtpCalls, 1);
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      expect(repository.confirmPasswordResetOtpCalls, 1);
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      expect(repository.confirmPasswordResetOtpCalls, 2);
      expect(repository.lastPasswordResetOtpCode, '001234');
      expect(find.text('Password reset complete'), findsOneWidget);
    },
  );

  for (final failure in [
    AuthFailure.passwordResetPasswordReuse(),
    AuthFailure.passwordTooCommon(),
  ]) {
    testWidgets('${failure.type} preserves form and allows retry', (
      tester,
    ) async {
      final repository = FakeAuthRepository(
        restoreHandler: () async => null,
        confirmPasswordResetOtpHandler:
            ({required email, required code, required newPassword}) async {
              if (newPassword == 'Mealio-password-123') {
                throw failure;
              }
            },
      );
      await openLoggedOutOtpReset(tester, repository);
      await enterValidReset(tester, password: 'Mealio-password-123');
      final submit = find.byKey(const Key('password-reset-otp-submit-button'));
      await tester.tap(submit);
      await tester.pumpAndSettle();

      expect(find.text(failure.message), findsOneWidget);
      expect(repository.logoutCalls, 0);

      expect(codeField, findsNothing);
      expect(repository.lastPasswordResetOtpCode, '001234');
      expect(repository.requestPasswordResetOtpCalls, 0);

      for (final key in [
        'password-reset-otp-password-field',
        'password-reset-otp-confirm-password-field',
      ]) {
        final field = find.byKey(Key(key));
        expect(
          tester.widget<TextFormField>(field).controller?.text,
          'Mealio-password-123',
        );
        await tester.enterText(field, 'Mealio-new-password-456');
      }
      await tester.tap(submit);
      await tester.pumpAndSettle();

      expect(repository.confirmPasswordResetOtpCalls, 2);
      expect(repository.lastPasswordResetOtpCode, '001234');
      expect(find.text('Password reset complete'), findsOneWidget);
    });
  }

  testWidgets('missing OTP reset email shows unavailable state', (
    tester,
  ) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);

    await openLoggedOutOtpReset(tester, repository, email: null);

    expect(find.text('Password reset code unavailable'), findsOneWidget);
    expect(repository.confirmPasswordResetOtpCalls, 0);
    expect(repository.requestPasswordResetOtpCalls, 0);
  });

  testWidgets('OTP reset validates ASCII code and password locally', (
    tester,
  ) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);
    await openLoggedOutOtpReset(tester, repository);

    await tester.enterText(
      find.byKey(const Key('password-reset-otp-code-field')),
      '12345',
    );
    await tester.tap(nextButton);
    await tester.pumpAndSettle();
    expect(passwordField, findsNothing);
    expect(
      find.text('Enter the six-digit code from your email.'),
      findsOneWidget,
    );
    expect(repository.confirmPasswordResetOtpCalls, 0);
    await goToPassword(tester, '001234');
    await tester.enterText(
      find.byKey(const Key('password-reset-otp-password-field')),
      'short',
    );
    await tester.enterText(
      find.byKey(const Key('password-reset-otp-confirm-password-field')),
      'different',
    );
    await tester.tap(find.byKey(const Key('password-reset-otp-submit-button')));
    await tester.pump();

    expect(
      find.text('Password must be at least 15 characters.'),
      findsOneWidget,
    );
    expect(find.text('Passwords do not match.'), findsOneWidget);
    expect(repository.confirmPasswordResetOtpCalls, 0);
  });

  testWidgets('OTP password counter uses Unicode scalars and keeps spaces', (
    tester,
  ) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);
    await openLoggedOutOtpReset(tester, repository);
    await goToPassword(tester, '001234');

    final guidance = find.byKey(const Key('password-length-guidance'));
    expect(find.text('Use 15–128 characters.'), findsOneWidget);
    for (final entry in {
      'a' * 13 + '🌿': 'At least 15 characters · 14 entered',
      'a' * 13 + '🌿 ': 'Length OK · 15 of 128',
      ' ' * 15: '15 / 128 · Password cannot contain only whitespace.',
      '🌿' * 128: 'Length OK · 128 of 128',
      'x' * 129: '129 / 128 · Password must be 128 characters or fewer.',
      '': 'Use 15–128 characters.',
    }.entries) {
      await tester.enterText(passwordField, entry.key);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(guidance).data, entry.value);
      expect(
        tester.widget<TextFormField>(passwordField).controller!.text,
        entry.key,
      );
    }
    expect(repository.confirmPasswordResetOtpCalls, 0);
  });

  testWidgets('OTP password errors clear as the input is corrected', (
    tester,
  ) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);
    await openLoggedOutOtpReset(tester, repository);
    await enterValidReset(tester, password: 'short');
    await tester.tap(saveButton);
    await tester.pumpAndSettle();
    expect(find.text('5 / 128'), findsOneWidget);
    await tester.enterText(passwordField, 'a' * 14);
    await tester.pumpAndSettle();
    expect(find.text('14 / 128'), findsOneWidget);
    await tester.enterText(passwordField, 'a' * 15);
    await tester.pumpAndSettle();
    expect(find.text('Password must be at least 15 characters.'), findsNothing);
    expect(find.text('Length OK · 15 of 128'), findsOneWidget);
    expect(repository.confirmPasswordResetOtpCalls, 0);
  });

  testWidgets('OTP reset rejects whitespace-only and oversized passwords', (
    tester,
  ) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);
    await openLoggedOutOtpReset(tester, repository);

    await enterValidReset(tester, password: '               ');
    await tester.tap(find.byKey(const Key('password-reset-otp-submit-button')));
    await tester.pump();
    expect(
      find.text('Password cannot contain only whitespace.'),
      findsOneWidget,
    );

    final oversized = List.filled(129, 'a').join();
    await tester.enterText(
      find.byKey(const Key('password-reset-otp-password-field')),
      oversized,
    );
    await tester.enterText(
      find.byKey(const Key('password-reset-otp-confirm-password-field')),
      oversized,
    );
    await tester.tap(find.byKey(const Key('password-reset-otp-submit-button')));
    await tester.pump();

    expect(
      find.text('Password must be 128 characters or fewer.'),
      findsOneWidget,
    );
    expect(repository.confirmPasswordResetOtpCalls, 0);
  });

  testWidgets(
    'OTP reset clears tokens after failed restore and preserves inputs',
    (tester) async {
      const password = '  Mealio-new-password  ';
      final repository = FakeAuthRepository(
        restoreHandler: () async => throw AuthFailure.connection(),
      );
      await openLoggedOutOtpReset(
        tester,
        repository,
        email: '  PAVEL@EXAMPLE.COM  ',
      );

      await enterValidReset(tester, code: '001234', password: password);
      await tester.tap(
        find.byKey(const Key('password-reset-otp-submit-button')),
      );
      await tester.pumpAndSettle();

      expect(repository.confirmPasswordResetOtpCalls, 1);
      expect(repository.lastPasswordResetOtpConfirmEmail, 'pavel@example.com');
      expect(repository.lastPasswordResetOtpCode, '001234');
      expect(repository.lastPasswordResetOtpPassword, password);
      expect(repository.logoutCalls, 1);
      expect(find.text('Password reset complete'), findsOneWidget);
      expect(
        find.byKey(const Key('password-reset-otp-code-field')),
        findsNothing,
      );
      expect(find.textContaining('001234'), findsNothing);
      expect(find.textContaining(password), findsNothing);
    },
  );

  testWidgets('OTP reset prevents duplicate confirmation', (tester) async {
    final completer = Completer<void>();
    final repository = FakeAuthRepository(
      restoreHandler: () async => null,
      confirmPasswordResetOtpHandler:
          ({required email, required code, required newPassword}) =>
              completer.future,
    );
    await openLoggedOutOtpReset(tester, repository);
    await enterValidReset(tester);

    final submit = find.byKey(const Key('password-reset-otp-submit-button'));
    await tester.tap(submit);
    await tester.tap(submit);
    await tester.pump();

    expect(repository.confirmPasswordResetOtpCalls, 1);
    expect(
      find.byKey(const Key('password-reset-otp-submit-loading')),
      findsOneWidget,
    );

    completer.complete();
    await tester.pumpAndSettle();
    expect(find.text('Password reset complete'), findsOneWidget);
  });

  testWidgets('invalid OTP failure is generic and clears secret code', (
    tester,
  ) async {
    const code = '654321';
    const password = 'Private-password-654321';
    final repository = FakeAuthRepository(
      restoreHandler: () async => null,
      confirmPasswordResetOtpHandler:
          ({required email, required code, required newPassword}) {
            throw AuthFailure.invalidPasswordResetOtp();
          },
    );
    await openLoggedOutOtpReset(tester, repository);
    await enterValidReset(tester, code: code, password: password);
    await tester.tap(find.byKey(const Key('password-reset-otp-submit-button')));
    await tester.pumpAndSettle();

    expect(
      find.text('Invalid or expired password reset code.'),
      findsOneWidget,
    );
    expect(tester.widget<TextFormField>(codeField).controller?.text, isEmpty);
    expect(passwordField, findsNothing);
    await goToPassword(tester, '010203');
    expect(
      tester.widget<TextFormField>(passwordField).controller?.text,
      password,
    );
    expect(tester.widget<TextFormField>(passwordField).enabled, isTrue);
    expect(repository.requestPasswordResetOtpCalls, 0);
    expect(repository.logoutCalls, 0);
  });

  testWidgets('OTP resend is generic and duplicate-safe', (tester) async {
    final completer = Completer<void>();
    final repository = FakeAuthRepository(
      restoreHandler: () async => null,
      requestPasswordResetOtpHandler: ({required email}) => completer.future,
    );
    await openLoggedOutOtpReset(tester, repository);
    await tester.enterText(
      find.byKey(const Key('password-reset-otp-code-field')),
      '123456',
    );

    final resend = find.byKey(const Key('password-reset-otp-resend-button'));
    await tester.tap(resend);
    await tester.tap(resend);
    await tester.pump();

    expect(repository.requestPasswordResetOtpCalls, 1);
    expect(repository.lastPasswordResetOtpRequestEmail, 'pavel@example.com');
    expect(
      find.byKey(const Key('password-reset-otp-resend-loading')),
      findsOneWidget,
    );

    completer.complete();
    await tester.pumpAndSettle();
    final codeField = tester.widget<TextFormField>(
      find.byKey(const Key('password-reset-otp-code-field')),
    );
    expect(codeField.controller?.text, isEmpty);
    expect(
      find.text(
        'If you have an account, check your inbox and spam folder. Use the latest code.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('OTP reset route remains public during cold start', (
    tester,
  ) async {
    useLargeTestSurface(tester);
    final restoreCompleter = Completer<AuthUser?>();
    final repository = FakeAuthRepository(
      restoreHandler: () => restoreCompleter.future,
    );

    await tester.pumpWidget(createApp(repository));
    await tester.pump();
    final context = tester.element(find.byKey(const Key('splash-screen')));
    GoRouter.of(context).go('/reset-password/code', extra: 'pavel@example.com');
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('password-reset-otp-screen')), findsOneWidget);
    expect(repository.confirmPasswordResetOtpCalls, 0);

    restoreCompleter.complete(null);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('password-reset-otp-screen')), findsOneWidget);
  });

  testWidgets('cold-start OTP submit waits for auth restoration', (
    tester,
  ) async {
    useLargeTestSurface(tester);
    final restoreCompleter = Completer<AuthUser?>();
    final repository = FakeAuthRepository(
      restoreHandler: () => restoreCompleter.future,
    );

    await tester.pumpWidget(createApp(repository));
    await tester.pump();
    final context = tester.element(find.byKey(const Key('splash-screen')));
    GoRouter.of(context).go('/reset-password/code', extra: 'pavel@example.com');
    await tester.pump();
    await tester.pump();
    await enterValidReset(tester);
    await tester.tap(find.byKey(const Key('password-reset-otp-submit-button')));
    await tester.pump();

    expect(repository.confirmPasswordResetOtpCalls, 0);
    restoreCompleter.complete(null);
    await tester.pumpAndSettle();

    expect(repository.confirmPasswordResetOtpCalls, 1);
    expect(find.text('Password reset complete'), findsOneWidget);
  });

  testWidgets('authenticated OTP reset clears global session after success', (
    tester,
  ) async {
    useLargeTestSurface(tester);
    final repository = FakeAuthRepository(
      restoreHandler: () async => testAuthUser,
    );

    await tester.pumpWidget(createApp(repository));
    await tester.pumpAndSettle();
    final context = tester.element(find.byKey(const Key('home-screen')));
    GoRouter.of(context).go('/reset-password/code', extra: 'pavel@example.com');
    await tester.pumpAndSettle();
    await enterValidReset(tester);
    await tester.tap(find.byKey(const Key('password-reset-otp-submit-button')));
    await tester.pumpAndSettle();

    expect(repository.confirmPasswordResetOtpCalls, 1);
    expect(repository.logoutCalls, 1);
    expect(find.text('Password reset complete'), findsOneWidget);

    final screenContext = tester.element(
      find.byKey(const Key('password-reset-otp-screen')),
    );
    final container = ProviderScope.containerOf(screenContext);
    expect(
      container.read(authControllerProvider).asData?.value.isAuthenticated,
      isFalse,
    );
  });

  testWidgets(
    'Continue only checks format. Back and system back restore the code without requests',
    (t) async {
      final repo = FakeAuthRepository(restoreHandler: () async => null);
      await openLoggedOutOtpReset(t, repo);
      await goToPassword(t, '001234');
      final route = GoRouter.of(t.element(passwordField));
      expect(
        route.routeInformationProvider.value.uri.toString(),
        '/reset-password/code',
      );
      await t.enterText(passwordField, 'test-only private sample');
      await t.tap(find.byKey(const Key('password-reset-otp-back-button')));
      await t.pumpAndSettle();
      expect(t.widget<TextFormField>(codeField).controller!.text, '001234');
      expect(passwordField, findsNothing);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(
        t.widget<TextFormField>(passwordField).controller!.text,
        'test-only private sample',
      );
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(codeField, findsOneWidget);
      expect(passwordField, findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('forgot-password-screen')), findsOneWidget);
      expect(repo.confirmPasswordResetOtpCalls, 0);
      expect(repo.requestPasswordResetOtpCalls, 0);
    },
  );

  testWidgets(
    'A different reset address cannot inherit passwords or the previous code',
    (t) async {
      final repo = FakeAuthRepository(restoreHandler: () async => null);
      await openLoggedOutOtpReset(t, repo);
      await enterValidReset(t);
      GoRouter.of(
        t.element(passwordField),
      ).go('/reset-password/code', extra: 'second@example.org');
      await t.pumpAndSettle();
      expect(find.text('second@example.org'), findsOneWidget);
      expect(t.widget<TextFormField>(codeField).controller!.text, isEmpty);
      await goToPassword(t, '001122');
      expect(t.widget<TextFormField>(passwordField).controller!.text, isEmpty);
      expect(repo.confirmPasswordResetOtpCalls, 0);
      expect(repo.requestPasswordResetOtpCalls, 0);
    },
  );
}
