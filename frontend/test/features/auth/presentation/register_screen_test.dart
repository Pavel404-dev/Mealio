import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_failure.dart';

import 'package:mealio/features/auth/presentation/google_sign_in.dart';

import '../../../helpers/auth_test_fakes.dart';

void main() {
  void useLargeTestSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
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

  Future<void> openLoginScreen(
    WidgetTester tester,
    FakeAuthRepository repository,
  ) async {
    useLargeTestSurface(tester);
    await tester.pumpWidget(createApp(repository));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('login-screen')), findsOneWidget);
  }

  Future<void> openRegisterScreen(
    WidgetTester tester,
    FakeAuthRepository repository,
  ) async {
    await openLoginScreen(tester, repository);
    await tester.tap(find.byKey(const Key('open-register-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('register-screen')), findsOneWidget);
  }

  Future<void> enterValidRegistration(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('register-email-field')),
      'pavel@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('register-password-field')),
      'Mealio-password-123',
    );
  }

  testWidgets(
    'a keyboard leaves the password field and submit action in reach',
    (tester) async {
      final repository = FakeAuthRepository(restoreHandler: () async => null);
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.physicalSize = const Size(320, 601);
      addTearDown(view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(repository),
            googleClientIdProvider.overrideWith((ref) async => 'app.example'),
          ],
          child: const MealioApp(),
        ),
      );
      await tester.pumpAndSettle();
      Finder key(String value) => find.byKey(Key(value));

      Future<void> check(String page) async {
        final field = key('$page-password-field'), action = key('$page-button');
        await tester.ensureVisible(field);
        await tester.tap(field);
        await tester.pumpAndSettle();
        view.viewInsets = const FakeViewPadding(bottom: 301);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(field).dy, greaterThanOrEqualTo(0));
        expect(tester.getBottomLeft(action).dy, lessThanOrEqualTo(300));
        expect(action.hitTestable(), findsOneWidget);
        view.resetViewInsets();
        await tester.pumpAndSettle();
      }

      await check('login');
      await tester.ensureVisible(key('open-register-button'));
      await tester.tap(key('open-register-button'));
      await tester.pumpAndSettle();
      await check('register');
      expect(repository.registerCalls, 0);
    },
  );

  testWidgets('Register screen opens from Login', (tester) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);

    await openRegisterScreen(tester, repository);

    expect(find.text('Create account'), findsNWidgets(2));
    expect(find.byType(TextFormField), findsNWidgets(2));
  });

  testWidgets('Register back button returns to Login', (tester) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);

    await openRegisterScreen(tester, repository);
    await tester.tap(find.byKey(const Key('register-back-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('login-screen')), findsOneWidget);
  });

  testWidgets('Already have an account returns to Login', (tester) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);

    await openRegisterScreen(tester, repository);
    await tester.tap(find.byKey(const Key('register-login-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('login-screen')), findsOneWidget);
  });

  testWidgets('required fields fail before repository call', (tester) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);

    await openRegisterScreen(tester, repository);
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pump();

    expect(find.text('Email is required.'), findsOneWidget);
    expect(find.text('Password is required.'), findsOneWidget);
    expect(repository.registerCalls, 0);
  });

  testWidgets('invalid email fails before repository call', (tester) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);

    await openRegisterScreen(tester, repository);
    await tester.enterText(
      find.byKey(const Key('register-email-field')),
      'not-an-email',
    );
    await tester.enterText(
      find.byKey(const Key('register-password-field')),
      'Mealio-password-123',
    );
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pump();

    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(repository.registerCalls, 0);
  });

  testWidgets('short password fails before repository call', (tester) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);

    await openRegisterScreen(tester, repository);
    await tester.enterText(
      find.byKey(const Key('register-email-field')),
      'pavel@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('register-password-field')),
      '12345678901234',
    );
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pump();

    expect(
      find.text('Password must be at least 15 characters.'),
      findsOneWidget,
    );
    expect(repository.registerCalls, 0);
  });

  testWidgets('password longer than backend maximum is rejected', (
    tester,
  ) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);
    final password = List.filled(129, 'a').join();

    await openRegisterScreen(tester, repository);
    await tester.enterText(
      find.byKey(const Key('register-email-field')),
      'pavel@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('register-password-field')),
      password,
    );
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pump();

    expect(
      find.text('Password must be 128 characters or fewer.'),
      findsOneWidget,
    );
    expect(repository.registerCalls, 0);
  });

  testWidgets('whitespace-only password is rejected', (tester) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);
    const password = '               ';

    await openRegisterScreen(tester, repository);
    await tester.enterText(
      find.byKey(const Key('register-email-field')),
      'pavel@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('register-password-field')),
      password,
    );
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pump();

    expect(
      find.text('Password cannot contain only whitespace.'),
      findsOneWidget,
    );
    expect(repository.registerCalls, 0);
  });

  testWidgets('valid form calls registration exactly once', (tester) async {
    final completer = Completer<void>();
    final repository = FakeAuthRepository(
      restoreHandler: () async => null,
      registerHandler: ({required email, required password, fullName}) =>
          completer.future,
    );

    await openRegisterScreen(tester, repository);
    await enterValidRegistration(tester);
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pump();

    expect(repository.registerCalls, 1);
    expect(repository.lastRegisterEmail, 'pavel@example.com');
    expect(repository.lastRegisterFullName, isNull);

    completer.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('registration loading disables actions and prevents duplicates', (
    tester,
  ) async {
    final completer = Completer<void>();
    final repository = FakeAuthRepository(
      restoreHandler: () async => null,
      registerHandler: ({required email, required password, fullName}) =>
          completer.future,
    );

    await openRegisterScreen(tester, repository);
    await enterValidRegistration(tester);
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pump();

    expect(repository.registerCalls, 1);
    expect(find.byKey(const Key('register-loading-indicator')), findsOneWidget);
    expect(find.text('Creating account…'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('register-button')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('register-back-button')))
          .onPressed,
      isNull,
    );

    completer.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('common password can be replaced without retyping the address', (
    tester,
  ) async {
    final repository = FakeAuthRepository(
      restoreHandler: () async => null,
      registerHandler: ({required email, required password, fullName}) {
        if (password == 'Mealio-password-123') {
          throw AuthFailure.passwordTooCommon();
        }
        return Future.value();
      },
    );

    await openRegisterScreen(tester, repository);
    await enterValidRegistration(tester);
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pumpAndSettle();

    expect(
      find.text('This password is too common. Try a different passphrase.'),
      findsOneWidget,
    );
    expect(find.text('pavel@example.com'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('register-password-field')),
      'alternate fixture password',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pumpAndSettle();
    expect(repository.registerCalls, 2);
    expect(find.byKey(const Key('verify-email-screen')), findsOneWidget);
  });

  testWidgets('network failure shows safe error', (tester) async {
    final repository = FakeAuthRepository(
      restoreHandler: () async => null,
      registerHandler: ({required email, required password, fullName}) {
        throw AuthFailure.connection();
      },
    );

    await openRegisterScreen(tester, repository);
    await enterValidRegistration(tester);
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('We couldn’t confirm whether registration finished.'),
      findsOneWidget,
    );
    expect(find.text('pavel@example.com'), findsOneWidget);
    expect(find.text('Continue registration'), findsOneWidget);
    await tester.tap(find.byKey(const Key('register-edit-email-button')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(const Key('register-email-field')),
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const Key('register-password-field')),
          )
          .controller!
          .text,
      'Mealio-password-123',
    );
    expect(repository.registerCalls, 1);
    repository.registerHandler = null;
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pumpAndSettle();
    expect(repository.registerCalls, 2);
    expect(find.byKey(const Key('verify-email-screen')), findsOneWidget);
  });

  testWidgets(
    'Retry-After holds the button and keyboard action, then permits manual retry',
    (tester) async {
      final repository = FakeAuthRepository(
        registerHandler: ({required email, required password, fullName}) async {
          throw AuthFailure.rateLimited(retryAfterSeconds: 4);
        },
      );
      await openRegisterScreen(tester, repository);
      await enterValidRegistration(tester);
      final submit = find.byKey(const Key('register-button'));
      await tester.tap(submit);
      await tester.pump();
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      expect(find.text('Try again in 4 s.'), findsOneWidget);
      await tester.showKeyboard(
        find.byKey(const Key('register-password-field')),
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Try again in 2 s.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      expect(repository.registerCalls, 1);
      repository.registerHandler = null;
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(repository.registerCalls, 2);
    },
  );

  testWidgets('backend validation failure shows safe error', (tester) async {
    final repository = FakeAuthRepository(
      restoreHandler: () async => null,
      registerHandler: ({required email, required password, fullName}) {
        throw AuthFailure.registrationValidation();
      },
    );

    await openRegisterScreen(tester, repository);
    await enterValidRegistration(tester);
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pumpAndSettle();

    expect(find.text('Please check the registration details.'), findsOneWidget);
  });

  testWidgets('unexpected registration exception shows safe error', (
    tester,
  ) async {
    final repository = FakeAuthRepository(
      restoreHandler: () async => null,
      registerHandler: ({required email, required password, fullName}) {
        throw StateError('internal failure');
      },
    );

    await openRegisterScreen(tester, repository);
    await enterValidRegistration(tester);
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pumpAndSettle();

    expect(
      find.text('Something went wrong. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('StateError'), findsNothing);
    expect(find.textContaining('internal failure'), findsNothing);
  });

  testWidgets(
    'successful registration opens Verify Email without automatic resend',
    (tester) async {
      final repository = FakeAuthRepository();
      await openRegisterScreen(tester, repository);
      await enterValidRegistration(tester);
      await tester.enterText(
        find.byKey(const Key('register-email-field')),
        '  Normalized@Example.COM  ',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('register-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('verify-email-screen')), findsOneWidget);
      expect(find.bySemanticsLabel('normalized@example.com'), findsOneWidget);
      expect(repository.lastRegisterEmail, 'normalized@example.com');
      expect(repository.loginCalls, 0);
      expect(repository.requestEmailVerificationCalls, 0);
      expect(repository.requestEmailVerificationOtpCalls, 0);
      expect(find.byKey(const Key('login-screen')), findsNothing);
    },
  );

  testWidgets('login failure is visible after verification handoff', (
    tester,
  ) async {
    final repository = FakeAuthRepository(
      loginHandler: ({required email, required password}) {
        throw AuthFailure.invalidCredentials();
      },
    );

    await openRegisterScreen(tester, repository);
    await enterValidRegistration(tester);
    await tester.tap(find.byKey(const Key('register-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('verify-email-screen')), findsOneWidget);

    await tester.tap(find.byKey(const Key('verify-email-continue-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('login-screen')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('login-password-field')),
      'Wrong-password-123',
    );
    await tester.tap(find.byKey(const Key('login-button')));
    await tester.pumpAndSettle();

    expect(repository.loginCalls, 1);
    expect(find.text('Invalid email or password.'), findsOneWidget);
  });

  testWidgets('authenticated user cannot remain on Register', (tester) async {
    useLargeTestSurface(tester);
    final repository = FakeAuthRepository(
      restoreHandler: () async => testAuthUser,
    );

    await tester.pumpWidget(createApp(repository));
    await tester.pumpAndSettle();

    final context = tester.element(find.byKey(const Key('home-screen')));
    GoRouter.of(context).go('/register');
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('home-screen')), findsOneWidget);
    expect(find.byKey(const Key('register-screen')), findsNothing);
  });

  testWidgets('registration route does not bypass protected Home', (
    tester,
  ) async {
    final repository = FakeAuthRepository(restoreHandler: () async => null);

    await openRegisterScreen(tester, repository);
    final context = tester.element(find.byKey(const Key('register-screen')));
    GoRouter.of(context).go('/home');
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('login-screen')), findsOneWidget);
    expect(find.byKey(const Key('home-screen')), findsNothing);
  });
}
