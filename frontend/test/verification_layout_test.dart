import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/app/theme/app_theme.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_failure.dart';
import 'package:mealio/features/auth/presentation/tarelino_header.dart';
import 'package:mealio/features/auth/presentation/verify_email_screen.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

import 'helpers/auth_test_fakes.dart';

const _address = 'long.email.address.for.a.narrow.display@example.com';
Finder _key(String value) => find.byKey(Key(value));

void _compact(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<FakeAuthRepository> _open(
  WidgetTester tester, {
  String language = 'ru',
  FakeAuthRepository? repository,
}) async {
  final repo = repository ?? FakeAuthRepository();
  await tester.pumpWidget(
    ProviderScope(
      key: ValueKey(language),
      overrides: [authRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        theme: AppTheme.light,
        locale: Locale(language),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const VerifyEmailScreen(email: _address),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return repo;
}

Future<void> _reach(WidgetTester tester, String key) async {
  final target = _key(key);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget, reason: key);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await _reach(tester, key);
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets(
    'A successful resend clears the previous digits. A network failure preserves them',
    (tester) async {
      _compact(tester);
      final repo = await _open(tester);
      await _tap(tester, 'verify-email-use-code-button');
      final field = _key('verify-email-otp-field');
      await tester.enterText(field, '001234');
      await tester.pumpAndSettle();
      repo.requestEmailVerificationOtpHandler = ({required email}) async {
        throw AuthFailure.unexpected();
      };
      await _tap(tester, 'verify-email-otp-request-button');
      expect(tester.widget<TextField>(field).controller!.text, '001234');
      repo.requestEmailVerificationOtpHandler = null;
      await _tap(tester, 'verify-email-otp-request-button');
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(
        tester
            .widget<FilledButton>(_key('verify-email-otp-confirm-button'))
            .onPressed,
        isNull,
      );
      expect(repo.confirmEmailVerificationOtpCalls, 0);
    },
  );

  testWidgets(
    'Switching modes preserves the animated header and returns to the top',
    (tester) async {
      _compact(tester);
      await _open(tester);
      final header = tester.element(find.byType(TarelinoHeader));
      await _tap(tester, 'verify-email-use-code-button');
      expect(tester.element(find.byType(TarelinoHeader)), same(header));
      expect(tester.getTopLeft(find.byType(TarelinoHeader)).dy, 0);
      await _tap(tester, 'verify-email-use-link-button');
      expect(tester.element(find.byType(TarelinoHeader)), same(header));
      expect(tester.getTopLeft(find.byType(TarelinoHeader)).dy, 0);
    },
  );

  testWidgets('Mail and code screens fit enlarged RU, UK, EN and SK text', (
    tester,
  ) async {
    _compact(tester);
    for (final language in ['ru', 'uk', 'en', 'sk']) {
      final repo = await _open(tester, language: language);
      final context = tester.element(find.byType(VerifyEmailScreen));
      final strings = AppLocalizations.of(context);
      expect(Localizations.localeOf(context), Locale(language));
      expect(_key('language-button'), findsOneWidget);
      expect(_key('milo-mail'), findsOneWidget);
      expect(find.bySemanticsLabel(_address), findsOneWidget);
      expect(find.text(_address.split('@').first), findsOneWidget);
      expect(find.text('@example.com'), findsOneWidget);
      await _reach(tester, 'verify-email-resend-button');
      await _tap(tester, 'verify-email-use-code-button');
      expect(_key('milo-code'), findsOneWidget);
      expect(repo.requestEmailVerificationCalls, 0);
      expect(repo.requestEmailVerificationOtpCalls, 0);
      await _tap(tester, 'verify-email-otp-request-button');
      expect(repo.requestEmailVerificationOtpCalls, 1);
      expect(repo.lastVerificationOtpRequestEmail, _address);
      expect(find.text(strings.verificationCodeSent), findsOneWidget);
      await _reach(tester, 'verify-email-use-link-button');
    }
  });

  testWidgets(
    'Keyboard leaves OTP field and confirmation reachable on a narrow phone',
    (tester) async {
      _compact(tester);
      final repo = await _open(tester);
      await _tap(tester, 'verify-email-use-code-button');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      await _reach(tester, 'verify-email-otp-field');
      final field = _key('verify-email-otp-field');
      await tester.enterText(field, '00042');
      await tester.pumpAndSettle();
      final submit = _key('verify-email-otp-confirm-button');
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.enterText(field, '000421');
      await tester.pumpAndSettle();
      await _reach(tester, 'verify-email-otp-confirm-button');
      expect(tester.getBottomLeft(submit).dy, lessThanOrEqualTo(340.01));
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      expect(repo.confirmEmailVerificationOtpCalls, 0);
      await _tap(tester, 'verify-email-otp-confirm-button');
      expect(repo.lastVerificationOtpCode, '000421');
      expect(repo.confirmEmailVerificationOtpCalls, 1);
      expect(_key('milo-success'), findsOneWidget);
      expect(field, findsNothing);
      await _reach(tester, 'verify-email-success-continue-button');
    },
  );

  testWidgets(
    'Returning to the link clears the code and request message without resending',
    (tester) async {
      _compact(tester);
      final repo = await _open(tester);
      await _tap(tester, 'verify-email-use-code-button');
      await _tap(tester, 'verify-email-otp-request-button');
      final field = _key('verify-email-otp-field');
      await tester.enterText(field, '001234');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, '001234');
      await _tap(tester, 'verify-email-use-link-button');
      expect(field, findsNothing);
      expect(_key('milo-mail'), findsOneWidget);
      expect(find.bySemanticsLabel(_address), findsOneWidget);
      expect(find.text(_address.split('@').first), findsOneWidget);
      expect(find.text('@example.com'), findsOneWidget);
      await _tap(tester, 'verify-email-use-code-button');
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(_key('verify-email-otp-request-success'), findsNothing);
      expect(repo.confirmEmailVerificationOtpCalls, 0);
      expect(repo.requestEmailVerificationOtpCalls, 1);
      expect(repo.requestEmailVerificationCalls, 0);
    },
  );

  testWidgets(
    'An expired code shows a localized error and allows a second attempt',
    (tester) async {
      _compact(tester);
      final repo = FakeAuthRepository(
        confirmEmailVerificationOtpHandler:
            ({required email, required code}) async {
              throw AuthFailure.invalidEmailVerificationOtp();
            },
      );
      await _open(tester, language: 'uk', repository: repo);
      final strings = AppLocalizations.of(
        tester.element(find.byType(VerifyEmailScreen)),
      );
      await _tap(tester, 'verify-email-use-code-button');
      final field = _key('verify-email-otp-field');
      await tester.enterText(field, '008765');
      await tester.pumpAndSettle();
      await _tap(tester, 'verify-email-otp-confirm-button');
      expect(
        find.text(strings.authEmailVerificationOtpInvalid),
        findsOneWidget,
      );
      final error = _key('verify-email-otp-confirm-error');
      expect(error, findsOneWidget);
      expect(
        find.descendant(of: error, matching: find.textContaining('008765')),
        findsNothing,
      );
      repo.confirmEmailVerificationOtpHandler = null;
      await tester.enterText(field, '000012');
      await tester.pumpAndSettle();
      expect(error, findsNothing);
      await _tap(tester, 'verify-email-otp-confirm-button');
      expect(_key('milo-success'), findsOneWidget);
      expect(repo.confirmEmailVerificationOtpCalls, 2);
      expect(repo.lastVerificationOtpCode, '000012');
    },
  );

  testWidgets(
    'Registration and verification return only the address to login',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final repo = FakeAuthRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [authRepositoryProvider.overrideWithValue(repo)],
          child: const MealioApp(),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, 'open-register-button');
      await tester.enterText(_key('register-email-field'), testAuthUser.email);
      await tester.enterText(
        _key('register-password-field'),
        'registration fixture 123',
      );
      await tester.pumpAndSettle();
      await _tap(tester, 'register-button');
      expect(repo.registerCalls, 1);
      expect(repo.lastRegisterEmail, testAuthUser.email);
      expect(_key('milo-mail'), findsOneWidget);
      expect(repo.requestEmailVerificationCalls, 0);
      await _tap(tester, 'verify-email-use-code-button');
      await _tap(tester, 'verify-email-otp-request-button');
      await tester.enterText(_key('verify-email-otp-field'), '001234');
      await tester.pumpAndSettle();
      await _tap(tester, 'verify-email-otp-confirm-button');
      expect(repo.confirmEmailVerificationOtpCalls, 1);
      expect(repo.lastVerificationOtpConfirmEmail, testAuthUser.email);
      await _tap(tester, 'verify-email-success-continue-button');
      expect(_key('login-screen'), findsOneWidget);
      String input(String name) => tester
          .widget<EditableText>(
            find.descendant(
              of: _key('login-$name-field'),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text;
      expect(input('email'), testAuthUser.email);
      expect(input('password'), isEmpty);
      expect(repo.loginCalls, 0);
      expect(_key('home-screen'), findsNothing);
    },
  );
}
