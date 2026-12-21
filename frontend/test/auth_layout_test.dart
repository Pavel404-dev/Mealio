import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/theme/app_theme.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/presentation/login_screen.dart';
import 'package:mealio/features/auth/presentation/register_screen.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

import 'helpers/auth_test_fakes.dart';

Finder field(String name) => find.byKey(Key('register-$name-field'));

EditableText editor(WidgetTester tester, String name) =>
    tester.widget<EditableText>(
      find.descendant(of: field(name), matching: find.byType(EditableText)),
    );

Future<void> settleTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 650));
  expect(tester.takeException(), isNull);
}

Future<FakeAuthRepository> openForm(
  WidgetTester tester, {
  String language = 'ru',
}) async {
  final repository = FakeAuthRepository();
  await tester.pumpWidget(
    ProviderScope(
      key: ValueKey(language),
      overrides: [authRepositoryProvider.overrideWithValue(repository)],
      child: MaterialApp(
        theme: AppTheme.light,
        locale: Locale(language),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const RegisterScreen(),
      ),
    ),
  );
  await settleTransition(tester);
  return repository;
}

void main() {
  void compactDisplay(WidgetTester tester) {
    final dispatcher = tester.platformDispatcher;
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(320, 640);
    dispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(dispatcher.clearTextScaleFactorTestValue);
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    addTearDown(view.resetViewInsets);
  }

  testWidgets('Compact login keeps the controls reachable in four locales', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final field = find.byKey(const Key('login-password-field'));
    EditableText editor() => tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    for (final language in ['ru', 'uk', 'en', 'sk']) {
      final repo = FakeAuthRepository();
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(language),
          overrides: [authRepositoryProvider.overrideWithValue(repo)],
          child: MaterialApp(
            theme: AppTheme.light,
            locale: Locale(language),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const LoginScreen(initialEmail: 'trial@example.com'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final strings = AppLocalizations.of(
        tester.element(find.byType(LoginScreen)),
      );
      expect(find.text(strings.verifyEmail), findsNothing);
      expect(find.text(strings.forgotPassword), findsOneWidget);
      await tester.enterText(field, '  test-only sample  ');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(editor().obscureText, isTrue);
      final reveal = find.byTooltip(strings.showPassword);
      await tester.ensureVisible(reveal);
      await tester.pumpAndSettle();
      await tester.tap(reveal);
      await tester.pumpAndSettle();
      expect(editor().obscureText, isFalse);
      expect(editor().controller.text, '  test-only sample  ');
      final submit = find.byKey(const Key('login-button'));
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      expect(submit.hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: submit, matching: find.byType(Icon)),
        findsNothing,
      );
      final label = find.descendant(
        of: submit,
        matching: find.text(strings.login),
      );
      expect(
        tester.getCenter(label).dx,
        closeTo(tester.getCenter(submit).dx, .5),
      );
      expect(tester.getBottomLeft(submit).dy, lessThanOrEqualTo(340.01));
      expect(repo.loginCalls, 0);
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
    }
  });

  testWidgets('Compact form and localized errors fit in RU, UK, EN and SK', (
    tester,
  ) async {
    compactDisplay(tester);
    for (final language in ['ru', 'uk', 'en', 'sk']) {
      final repository = await openForm(tester, language: language);
      final context = tester.element(find.byType(RegisterScreen));
      final strings = AppLocalizations.of(context);
      expect(Localizations.localeOf(context), Locale(language));
      expect(find.byKey(const Key('language-button')), findsOneWidget);
      final submit = find.byKey(const Key('register-button'));
      await tester.ensureVisible(submit);
      await tester.pump();
      await tester.tap(submit);
      await settleTransition(tester);
      expect(find.text(strings.emailRequired), findsOneWidget);
      expect(find.text(strings.passwordRequired), findsOneWidget);
      expect(editor(tester, 'email').focusNode.hasFocus, isTrue);
      expect(find.text(strings.emailRequired).hitTestable(), findsOneWidget);
      expect(repository.registerCalls, 0);
      final login = find.byKey(const Key('register-login-button'));
      await tester.ensureVisible(login);
      await tester.pump();
      expect(login.hitTestable(), findsOneWidget);
    }
  });

  testWidgets(
    'Keyboard leaves the password and submit reachable without losing input',
    (tester) async {
      compactDisplay(tester);
      await openForm(tester);
      final password = field('password');
      await tester.ensureVisible(password);
      await tester.pump();
      await tester.enterText(password, 'test-only example');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await settleTransition(tester);
      await tester.ensureVisible(password);
      await tester.pump();
      expect(password.hitTestable(), findsOneWidget);
      final submit = find.byKey(const Key('register-button'));
      await tester.ensureVisible(submit);
      await tester.pump();
      expect(submit.hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(submit).dy, lessThanOrEqualTo(340.01));
      expect(editor(tester, 'password').controller.text, 'test-only example');
    },
  );

  testWidgets('Password reveal preserves the exact entered text', (
    tester,
  ) async {
    compactDisplay(tester);
    await openForm(tester);
    final strings = AppLocalizations.of(
      tester.element(find.byType(RegisterScreen)),
    );
    final password = field('password');
    await tester.ensureVisible(password);
    await tester.pump();
    await tester.enterText(password, '  test-only input  ');
    await settleTransition(tester);
    expect(editor(tester, 'password').obscureText, isTrue);
    await tester.tap(find.byTooltip(strings.showPassword));
    await settleTransition(tester);
    expect(editor(tester, 'password').obscureText, isFalse);
    await tester.tap(find.byTooltip(strings.hidePassword));
    await settleTransition(tester);
    expect(editor(tester, 'password').obscureText, isTrue);
    expect(editor(tester, 'password').controller.text, '  test-only input  ');
  });

  testWidgets('Milo covers his eyes in the password field', (tester) async {
    compactDisplay(tester);
    await openForm(tester);
    expect(find.byKey(const Key('milo-wave')), findsOneWidget);
    await tester.ensureVisible(field('password'));
    await tester.pump();
    await tester.showKeyboard(field('password'));
    await settleTransition(tester);
    expect(find.byKey(const Key('milo-shy')), findsOneWidget);
    expect(find.byKey(const Key('milo-wave')), findsNothing);
  });

  testWidgets('Guidance uses scalar length, also at both inclusive limits', (
    tester,
  ) async {
    compactDisplay(tester);
    final repo = await openForm(tester);
    final l = AppLocalizations.of(tester.element(find.byType(RegisterScreen)));
    expect(find.text(l.registrationPasswordHint(15)), findsOneWidget);
    for (final entry in {
      'a' * 13 + '🌿': l.registrationPasswordProgress(15, 14),
      'a' * 13 + '🌿 ': l.registrationPasswordLengthOk(15, 128),
      ' ' * 15: l.registrationPasswordProgress(15, 15),
      'b' * 128: l.registrationPasswordLengthOk(128, 128),
      'b' * 129: l.registrationPasswordProgress(15, 129),
    }.entries) {
      await tester.enterText(field('password'), entry.key);
      await settleTransition(tester);
      expect(find.text(entry.value), findsOneWidget);
      expect(editor(tester, 'password').controller.text, entry.key);
    }
    expect(repo.registerCalls, 0);
  });
  testWidgets(
    'Email and password support system autofill without suggestions or autocorrect',
    (tester) async {
      compactDisplay(tester);
      await openForm(tester);
      final group = AutofillGroup.of(tester.element(field('email')));
      expect(AutofillGroup.of(tester.element(field('password'))), same(group));
      final email = editor(tester, 'email');
      expect(email.autocorrect, isFalse);
      expect(email.enableSuggestions, isFalse);
      expect(email.textCapitalization, TextCapitalization.none);
      expect(email.keyboardType, TextInputType.emailAddress);
      expect(email.autofillHints, contains(AutofillHints.email));
      expect(email.textInputAction, TextInputAction.next);
      final password = editor(tester, 'password');
      expect(password.autocorrect, isFalse);
      expect(password.enableSuggestions, isFalse);
      expect(password.autofillHints, contains(AutofillHints.newPassword));
      expect(password.textInputAction, TextInputAction.done);
    },
  );

  testWidgets('Validate after blur and move to password only on Next', (
    tester,
  ) async {
    compactDisplay(tester);
    final repository = await openForm(tester);
    final l = AppLocalizations.of(tester.element(find.byType(RegisterScreen)));
    await tester.enterText(field('email'), 'invalid');
    await settleTransition(tester);
    expect(find.text(l.emailInvalid), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await settleTransition(tester);
    expect(find.text(l.emailInvalid), findsOneWidget);
    expect(editor(tester, 'password').focusNode.hasFocus, isTrue);
    expect(repository.registerCalls, 0);
    await tester.enterText(field('password'), 'short');
    await settleTransition(tester);
    expect(find.text(l.passwordMinimum(15)), findsNothing);
    await tester.enterText(field('email'), 'first@example.com');
    await settleTransition(tester);
    expect(find.text(l.passwordMinimum(15)), findsOneWidget);
    expect(find.text(l.emailInvalid), findsNothing);
    expect(find.text(l.registrationEmail), findsOneWidget);
    expect(find.text(l.password), findsOneWidget);
  });
}
