import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/data/google_credentials.dart';
import 'package:mealio/features/auth/domain/auth_failure.dart';
import 'package:mealio/features/auth/domain/auth_user.dart';
import 'package:mealio/features/auth/domain/google_sign_in_failure.dart';
import 'package:mealio/features/auth/presentation/google_sign_in.dart';
import 'package:mealio/features/auth/presentation/welcome_screen.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

import 'helpers/auth_test_fakes.dart';

class _Picker extends GoogleCredentials {
  int calls = 0;
  Completer<String?>? pending;

  @override
  Future<String?> pick({required String webClientId, required String nonce}) {
    calls++;
    expect(nonce, 'challenge-$calls');
    return pending?.future ?? Future.value('test-identity-$calls');
  }
}

class _Repository extends FakeAuthRepository {
  int challenges = 0;
  final exchanges = <(String, String?)>[];
  bool needsLink = false;
  GoogleSignInIssue? issue;

  @override
  Future<String> googleChallenge() async => 'challenge-${++challenges}';

  @override
  Future<AuthUser> loginWithGoogle({
    required String idToken,
    String? password,
  }) async {
    exchanges.add((idToken, password));
    if (needsLink && password == null) throw const GoogleLinkRequired();
    if (issue case final problem?) {
      throw GoogleSignInFailure(problem, retryAfterSeconds: 8);
    }
    return testAuthUser;
  }
}

Finder _key(String key) => find.byKey(Key(key));
final _google = _key('google-sign-in-button');
final _password = _key('google-link-password');

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

void main() {
  late _Picker picker;
  late _Repository repo;

  Future<void> start(
    WidgetTester t, {
    bool enabled = true,
    bool firstVisit = false,
    bool offline = false,
  }) async {
    picker = _Picker();
    repo = _Repository();
    if (offline) {
      repo.restoreHandler = () async => throw AuthFailure.connection();
    }
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(repo),
          googleClientIdProvider.overrideWith(
            (ref) async => enabled ? 'test-web-id' : null,
          ),
          googleCredentialsProvider.overrideWithValue(picker),
          showWelcomeProvider.overrideWith((ref) async => firstVisit),
        ],
        child: const MealioApp(),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets(
    'A rejected Google exchange preserves the offline restore option',
    (t) async {
      await start(t, offline: true);
      expect(_key('retry-session-button'), findsOneWidget);
      repo.issue = GoogleSignInIssue.blocked;
      await _tap(t, _google);
      expect(_key('home-screen'), findsNothing);
      expect(_key('retry-session-button'), findsOneWidget);
      repo.restoreHandler = () async => testAuthUser;
      await _tap(t, _key('retry-session-button'));
      expect(_key('home-screen'), findsOneWidget);
      expect(repo.restoreCalls, 2);
      expect(repo.loginCalls, 0);
      expect(picker.calls, 1);
    },
  );

  testWidgets('No Google controls when configuration is absent', (t) async {
    await start(t, enabled: false, firstVisit: true);
    expect(_google, findsNothing);
    await _tap(t, _key('welcome-register-button'));
    expect(_google, findsNothing);
    await _tap(t, _key('register-login-button'));
    expect(_google, findsNothing);
    expect(_key('login-button'), findsOneWidget);
    expect(picker.calls, 0);
  });

  testWidgets('Welcome signs in without validating email fields', (t) async {
    await start(t, firstVisit: true);
    await _tap(t, _google);
    expect(repo.exchanges, [('test-identity-1', null)]);
    expect(_key('home-screen'), findsOneWidget);
    expect(repo.loginCalls + repo.registerCalls, 0);
  });

  testWidgets('Picker is exclusive and dismissing restores the email draft', (
    t,
  ) async {
    await start(t);
    picker.pending = Completer<String?>();
    await t.enterText(_key('login-email-field'), 'sample@example.com');
    await t.enterText(_key('login-password-field'), '  demo password  ');
    await t.ensureVisible(_google);
    await t.pumpAndSettle();
    await t.tap(_google);
    await t.tap(_google);
    await t.pump();
    expect(picker.calls, 1);
    expect(_key('google-sign-in-progress'), findsOneWidget);
    expect(_key('login-loading-indicator'), findsNothing);
    expect(t.widget<FilledButton>(_key('login-button')).onPressed, isNull);
    picker.pending!.complete(null);
    await t.pumpAndSettle();
    expect(repo.exchanges, isEmpty);
    expect(_key('google-sign-in-error'), findsNothing);
    expect(find.text('sample@example.com'), findsOneWidget);
    expect(find.text('  demo password  '), findsOneWidget);
    expect(t.widget<FilledButton>(_key('login-button')).onPressed, isNotNull);
  });

  testWidgets('A pending email login prevents launching Google', (t) async {
    await start(t);
    final login = Completer<AuthUser>();
    repo.loginHandler = ({required email, required password}) => login.future;
    await t.enterText(_key('login-email-field'), 'sample@example.com');
    await t.enterText(_key('login-password-field'), 'example test phrase');
    await t.ensureVisible(_key('login-button'));
    await t.pumpAndSettle();
    await t.tap(_key('login-button'));
    await t.pump();
    expect(repo.loginCalls, 1);
    expect(t.widget<OutlinedButton>(_google).onPressed, isNull);
    expect(_key('google-sign-in-progress'), findsNothing);
    expect(picker.calls, 0);
    login.complete(testAuthUser);
    await t.pumpAndSettle();
    expect(_key('home-screen'), findsOneWidget);
  });

  testWidgets('A connection failure allows an explicit Google retry', (
    t,
  ) async {
    await start(t);
    repo.issue = GoogleSignInIssue.network;
    await _tap(t, _google);
    final strings = AppLocalizations.of(t.element(_google));
    expect(find.text(strings.connectionError), findsOneWidget);
    expect(t.widget<FilledButton>(_key('login-button')).onPressed, isNotNull);
    expect(picker.calls, 1);
    repo.issue = null;
    await _tap(t, _google);
    expect(_key('home-screen'), findsOneWidget);
    expect(picker.calls, 2);
    expect(repo.exchanges, [
      ('test-identity-1', null),
      ('test-identity-2', null),
    ]);
  });

  testWidgets('Pasting an overlong password keeps the link dialog open', (
    t,
  ) async {
    await start(t);
    repo.needsLink = true;
    await _tap(t, _google);
    final strings = AppLocalizations.of(t.element(_password));
    await t.enterText(_password, '🍊' * 129);
    await _tap(t, _key('google-link-submit'));
    expect(find.text(strings.passwordMaximum(128)), findsOneWidget);
    expect(repo.exchanges, hasLength(1));
    expect(_password, findsOneWidget);
    await t.enterText(_password, '🍊' * 128);
    await _tap(t, _key('google-link-submit'));
    expect(_key('home-screen'), findsOneWidget);
    expect(repo.exchanges.last.$2, '🍊' * 128);
    expect(picker.calls, 1);
  });

  testWidgets(
    'The existing account requires explicit confirmation, then reuses one identity',
    (t) async {
      await start(t, firstVisit: true);
      await _tap(t, _key('welcome-register-button'));
      repo.needsLink = true;
      await _tap(t, _google);
      expect(_password, findsOneWidget);
      expect(_key('home-screen'), findsNothing);
      await _tap(t, _key('google-link-submit'));
      expect(repo.exchanges, hasLength(1));
      expect(t.widget<TextField>(_password).obscureText, isTrue);
      final strings = AppLocalizations.of(t.element(_password));
      await _tap(
        t,
        find.descendant(
          of: _password,
          matching: find.byTooltip(strings.showPassword),
        ),
      );
      expect(t.widget<TextField>(_password).obscureText, isFalse);
      repo.issue = GoogleSignInIssue.wrongPassword;
      await t.enterText(_password, 'not it');
      await _tap(t, _key('google-link-submit'));
      expect(find.text(strings.googleLinkWrongPassword), findsOneWidget);
      expect(t.widget<TextField>(_password).obscureText, isTrue);
      repo.issue = null;
      await t.enterText(_password, '  preserve spaces  ');
      await _tap(t, _key('google-link-submit'));
      expect(_key('home-screen'), findsOneWidget);
      expect(_password, findsNothing);
      expect(repo.exchanges, [
        ('test-identity-1', null),
        ('test-identity-1', 'not it'),
        ('test-identity-1', '  preserve spaces  '),
      ]);
      expect(picker.calls, 1);
      expect(repo.registerCalls, 0);
    },
  );

  testWidgets(
    'Cancellation and expiry discard the link dialog and its password',
    (t) async {
      await start(t);
      repo.needsLink = true;
      await _tap(t, _google);
      await t.enterText(_password, 'discard');
      await _tap(t, _key('google-link-cancel'));
      expect(t.widget<FilledButton>(_key('login-button')).onPressed, isNotNull);
      await _tap(t, _google);
      expect(t.widget<TextField>(_password).controller!.text, isEmpty);
      final strings = AppLocalizations.of(t.element(_password));
      await t.pump(const Duration(minutes: 6));
      await t.pumpAndSettle();
      expect(_password, findsNothing);
      expect(find.text(strings.googleExpired), findsOneWidget);
      expect(repo.exchanges, [
        ('test-identity-1', null),
        ('test-identity-2', null),
      ]);
      expect(_key('home-screen'), findsNothing);
    },
  );

  testWidgets(
    'Rate limit waits without a second request and keeps email available',
    (t) async {
      await start(t);
      repo.issue = GoogleSignInIssue.rateLimited;
      await _tap(t, _google);
      expect(t.widget<OutlinedButton>(_google).onPressed, isNull);
      expect(t.widget<FilledButton>(_key('login-button')).onPressed, isNotNull);
      expect(_key('google-sign-in-error'), findsOneWidget);
      await t.pump(const Duration(seconds: 9));
      await t.pumpAndSettle();
      expect(t.widget<OutlinedButton>(_google).onPressed, isNotNull);
      expect(_key('google-sign-in-error'), findsNothing);
      expect(picker.calls, 1);
    },
  );

  for (final language in ['en', 'ru', 'sk', 'uk']) {
    testWidgets(
      'Compact form and link dialog with reduced motion in $language',
      (t) async {
        t.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 640);
        final platform = t.platformDispatcher;
        platform.localesTestValue = [Locale(language)];
        platform.textScaleFactorTestValue = 1.3;
        platform.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(platform.clearLocalesTestValue);
        addTearDown(platform.clearTextScaleFactorTestValue);
        addTearDown(platform.clearAccessibilityFeaturesTestValue);
        addTearDown(t.view.reset);
        await start(t);
        final strings = AppLocalizations.of(t.element(_google));
        expect(strings.localeName, language);
        expect(find.text(strings.continueWithGoogle), findsOneWidget);
        repo.issue = GoogleSignInIssue.blocked;
        await _tap(t, _google);
        expect(find.text(strings.googleBlocked), findsOneWidget);
        await _tap(t, _key('open-register-button'));
        expect(_google, findsOneWidget);
        expect(find.text(strings.googleBlocked), findsNothing);
        repo.issue = null;
        repo.needsLink = true;
        await _tap(t, _google);
        t.view.viewInsets = const FakeViewPadding(bottom: 280);
        await t.pumpAndSettle();
        await _tap(t, _password);
        await _tap(t, _key('google-link-cancel'));
        expect(_key('register-screen'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
}
