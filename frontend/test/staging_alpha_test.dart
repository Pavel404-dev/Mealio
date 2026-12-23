import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/config/app_config.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/auth_interceptor.dart';
import 'package:mealio/core/network/token_refresh_coordinator.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_failure.dart';
import 'package:mealio/features/auth/presentation/google_sign_in.dart';

import 'helpers/auth_test_fakes.dart';
import 'helpers/empty_dashboard.dart';
import 'helpers/locale_test_fakes.dart';

const _staging = 'https://backend-staging-362e.up.railway.app';
const _account = {
  'id': 'alpha-account',
  'email': 'alpha@example.com',
  'full_name': null,
  'email_verified': false,
  'created_at': '2026-01-01T10:00:00Z',
  'updated_at': '2026-01-01T10:00:00Z',
};
const _password = '  Synthetic test passphrase  ';

Finder _key(String id) => find.byKey(Key(id));

Future<void> _tap(WidgetTester tester, String id) async {
  await tester.ensureVisible(_key(id));
  await tester.pumpAndSettle();
  await tester.tap(_key(id));
  await tester.pumpAndSettle();
}

String _input(WidgetTester tester, String id) => tester
    .widget<EditableText>(
      find.descendant(of: _key(id), matching: find.byType(EditableText)),
    )
    .controller
    .text;

void _expectCodeRequest({required bool signedIn}) {
  expect(_key('verify-email-address'), findsOneWidget);
  expect(_key('verify-email-otp-request-button'), findsOneWidget);
  expect(_key('verify-email-edit-button'), findsOneWidget);
  expect(_key('verify-email-have-code-button'), findsOneWidget);
  expect(
    _key('verify-email-continue-button'),
    signedIn ? findsNothing : findsOneWidget,
  );
  expect(
    _key('verify-email-refresh-button'),
    signedIn ? findsOneWidget : findsNothing,
  );
  expect(_key('verify-email-otp-field'), findsNothing);
  expect(_key('verify-email-use-code-button'), findsNothing);
  expect(_key('verify-email-resend-button'), findsNothing);
  expect(_key('verify-email-use-link-button'), findsNothing);
  expect(find.textContaining('spam'), findsNothing);
}

// All requests stop at the fake transport, even in a staging-configured test.
void main() {
  const stagingOrigin = String.fromEnvironment('API_BASE_URL') == _staging;
  const alpha = bool.fromEnvironment('TARELINO_STAGING_ALPHA') && stagingOrigin;
  const phone =
      alpha || (bool.fromEnvironment('TARELINO_PHONE_ALPHA') && stagingOrigin);
  const codeOnly =
      phone || (bool.fromEnvironment('TARELINO_QA_CODE_ONLY') && stagingOrigin);
  late FakeHttpClientAdapter adapter;
  late FakeSecureStorageService storage;

  setUp(() {
    adapter = FakeHttpClientAdapter();
    storage = FakeSecureStorageService();
  });

  AuthRepository repository({String origin = _staging}) {
    final dio = createFakeDio(adapter)..options.baseUrl = '$origin/api/v1';
    dio.interceptors.add(
      AuthInterceptor(
        dio: dio,
        storage: storage,
        refreshCoordinator: TokenRefreshCoordinator(
          refreshDio: createFakeDio(adapter),
          storage: storage,
          onSessionInvalidated: () => fail('Unexpected invalidation'),
        ),
      ),
    );
    return AuthRepository(
      apiClient: ApiClient(dio, storage: storage),
      storage: storage,
    );
  }

  test('Only a phone Alpha discovers Google and only on Android', () async {
    const id = '123-synthetic.apps.googleusercontent.com';
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = platform;
      try {
        adapter.requests.clear();
        final container = ProviderContainer.test(
          overrides: [authRepositoryProvider.overrideWithValue(repository())],
        );
        if (platform == TargetPlatform.android && phone) {
          adapter.enqueue(
            const FakeHttpResponse(
              statusCode: 200,
              body: {'web_client_id': id},
            ),
          );
          expect(await container.read(googleClientIdProvider.future), id);
          expect(adapter.requests.single.method, 'GET');
          expect(adapter.requests.single.path, '/auth/google/config');
          expect(
            adapter.requests.single.headers.containsKey('Authorization'),
            isFalse,
          );
        } else {
          expect(await container.read(googleClientIdProvider.future), isNull);
          expect(adapter.requests, isEmpty);
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }
  });

  if (phone) {
    testWidgets('Unavailable Google rollout does not poll the server', (
      tester,
    ) async {
      for (final status in [200, 404]) {
        adapter.requests.clear();
        adapter.enqueue(
          FakeHttpResponse(statusCode: status, body: {'web_client_id': null}),
        );
        final container = ProviderContainer(
          overrides: [authRepositoryProvider.overrideWithValue(repository())],
        );
        try {
          container.listen(googleSignInEnabledProvider, (_, _) {});
          await tester.pump(const Duration(seconds: 30));
          expect(container.read(googleSignInEnabledProvider), isFalse);
          expect(adapter.requests, hasLength(1));
        } finally {
          container.dispose();
          await tester.pump();
        }
      }
    });

    testWidgets(
      'Google discovery recovers connectivity without repeating credentials',
      (tester) async {
        const id = '123-synthetic.apps.googleusercontent.com';
        adapter
          ..enqueue(
            const FakeHttpResponse.error(DioExceptionType.connectionError),
          )
          ..enqueue(const FakeHttpResponse(statusCode: 503, body: {}))
          ..enqueue(
            const FakeHttpResponse(
              statusCode: 200,
              body: {'web_client_id': id},
            ),
          );
        final container = ProviderContainer(
          overrides: [authRepositoryProvider.overrideWithValue(repository())],
        );
        try {
          container.listen(googleSignInEnabledProvider, (_, _) {});
          await tester.pump(const Duration(milliseconds: 20));
          expect(container.read(googleSignInEnabledProvider), isFalse);
          expect(adapter.requests, hasLength(1));
          await tester.pump(const Duration(seconds: 2));
          expect(adapter.requests, hasLength(2));
          await tester.pump(const Duration(seconds: 4));
          expect(container.read(googleSignInEnabledProvider), isTrue);
          expect(adapter.requests, hasLength(3));
          for (final request in adapter.requests) {
            expect(request.path, '/auth/google/config');
            expect(request.method, 'GET');
          }
        } finally {
          container.dispose();
          await tester.pump();
        }
      },
    );
  }

  test('require build opt-in and exact HTTPS staging origin', () async {
    expect(AppConfig.stagingAlpha, alpha);
    expect(AppConfig.phoneAlpha, phone);
    expect(AppConfig.codeOnlyDelivery, codeOnly);
    for (final origin in [
      _staging,
      'http://backend-staging-362e.up.railway.app',
      '$_staging.example.com',
    ]) {
      adapter.enqueue(const FakeHttpResponse(statusCode: 404, body: {}));
      await expectLater(
        repository(
          origin: origin,
        ).register(email: 'alpha@example.com', password: _password),
        throwsA(isA<AuthFailure>()),
      );
      expect(
        adapter.requests.last.path,
        alpha && origin == _staging
            ? '/auth/register'
            : '/auth/registration-requests',
      );
      expect(
        adapter.requests.last.headers['Registration-Protocol'],
        alpha && origin == _staging ? 'proof-v1' : null,
      );
    }
    expect(adapter.requests, hasLength(3));
  });

  if (!alpha) {
    test('default signup rejects legacy response and does not retry', () async {
      adapter.enqueue(const FakeHttpResponse(statusCode: 409, body: {}));
      await expectLater(
        repository().register(email: 'alpha@example.com', password: _password),
        throwsA(isA<AuthFailure>()),
      );
      expect(adapter.requests.single.path, '/auth/registration-requests');
    });
  }

  Future<void> openApp(WidgetTester tester, {bool signedIn = false}) async {
    // Construct the storage mutation queue in the widget test's clock.
    storage = FakeSecureStorageService(
      accessToken: signedIn ? 'test-only-access' : null,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...emptyDashboard,
          authRepositoryProvider.overrideWithValue(repository()),
          // Keep the email contract tests independent of provider discovery.
          googleClientIdProvider.overrideWith((ref) async => null),
          localeStorageProvider.overrideWithValue(MemoryLocaleStorage()),
        ],
        child: const MealioApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'recovery always offers a code and hides links in code-only builds',
    (tester) async {
      tester.platformDispatcher.localesTestValue = [
        const Locale('de'),
        const Locale('uk', 'UA'),
      ];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await openApp(tester);
      await tester.enterText(_key('login-email-field'), 'alpha@example.com');
      await _tap(tester, 'forgot-password-button');
      expect(
        _input(tester, 'forgot-password-email-field'),
        'alpha@example.com',
      );
      expect(
        _key('forgot-password-link-button'),
        codeOnly ? findsNothing : findsOneWidget,
      );
      expect(adapter.requests, isEmpty);
      adapter.enqueue(const FakeHttpResponse(statusCode: 202, body: {}));
      await _tap(tester, 'forgot-password-submit-button');
      expect(_key('password-reset-otp-code-field'), findsOneWidget);
      expect(adapter.requests.single.path, '/auth/password-reset/otp/request');
      expect(adapter.requests.single.headers['Accept-Language'], 'uk');
      expect(find.textContaining('Mailtrap'), findsNothing);
      if (!codeOnly) return;
      const resend = 'password-reset-otp-resend-button';
      const input = 'password-reset-otp-code-field';
      await tester.enterText(_key(input), '001235');
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(_key(resend)).onPressed, isNull);
      expect(
        tester
            .widget<FilledButton>(_key('password-reset-otp-continue-button'))
            .onPressed,
        isNotNull,
      );
      await tester.pump(const Duration(seconds: 61));
      await tester.pumpAndSettle();
      adapter.enqueue(
        const FakeHttpResponse(
          statusCode: 429,
          body: {},
          headers: {
            'Retry-After': ['18'],
          },
        ),
      );
      await _tap(tester, 'language-button');
      await _tap(tester, 'language-option-sk');
      await _tap(tester, resend);
      expect(adapter.requests.last.headers['Accept-Language'], 'sk');
      expect(_input(tester, input), '001235');
      expect(tester.widget<TextButton>(_key(resend)).onPressed, isNull);
      await tester.pump(const Duration(seconds: 19));
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(_key(resend)).onPressed, isNotNull);
      expect(adapter.requests, hasLength(2));
    },
  );

  Future<void> submitRegistration(WidgetTester tester) async {
    await openApp(tester);
    await _tap(tester, 'open-register-button');
    await tester.enterText(_key('register-email-field'), 'Alpha@example.com');
    await tester.enterText(_key('register-password-field'), _password);
    await _tap(tester, 'register-button');
  }

  testWidgets(
    'a retired registration client offers sign-in without a fallback request',
    (tester) async {
      adapter.enqueue(
        const FakeHttpResponse(
          statusCode: 410,
          body: {'detail': 'registration_client_update_required'},
        ),
      );
      await submitRegistration(tester);
      expect(find.textContaining('Update Tarelino'), findsOneWidget);
      expect(_key('verify-email-screen'), findsNothing);
      await tester.enterText(
        _key('register-password-field'),
        'Another synthetic password',
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<ButtonStyleButton>(_key('register-button')).onPressed,
        isNull,
      );
      await _tap(tester, 'register-login-button');
      expect(_input(tester, 'login-email-field'), 'Alpha@example.com');
      expect(adapter.requests, hasLength(1));
    },
  );

  Future<void> signUp(
    WidgetTester tester, {
    int status = alpha ? 201 : 202,
    String? proof,
  }) async {
    adapter.enqueue(
      FakeHttpResponse(
        statusCode: status,
        headers: {
          if (proof != null) 'Registration-Proof': [proof],
        },
        body: switch (status) {
          201 => _account,
          202 => {'message': 'Registration request received.'},
          _ => {'detail': 'User with this email already exists'},
        },
      ),
    );
    await submitRegistration(tester);
    expect(_key('verify-email-screen'), findsOneWidget);
    expect(find.bySemanticsLabel('alpha@example.com'), findsOneWidget);
    expect(_key('home-screen'), findsNothing);
  }

  for (final status in alpha ? [201, 409] : [202]) {
    testWidgets('signup $status opens verification without another request', (
      tester,
    ) async {
      await signUp(tester, status: status);
      if (codeOnly) {
        _expectCodeRequest(signedIn: false);
      } else {
        expect(_key('verify-email-resend-button'), findsOneWidget);
        expect(_key('verify-email-use-code-button'), findsOneWidget);
        expect(_key('verify-email-otp-request-button'), findsNothing);
      }
      final request = adapter.requests.single;
      final path = alpha ? 'register' : 'registration-requests';
      expect(request.uri.toString(), '$_staging/api/v1/auth/$path');
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request.data, {
        'email': 'alpha@example.com',
        'full_name': null,
        'password': _password,
      });
      expect(storage.writeCount + storage.refreshWriteCount, 0);
    });
  }

  testWidgets(
    'verification uses the selected language without losing the registration proof',
    (tester) async {
      final proof = 'be09' * 32;
      await signUp(tester, status: 202, proof: proof);
      expect(
        adapter.requests.single.headers.containsKey('Accept-Language'),
        isFalse,
      );
      await _tap(tester, 'language-button');
      await _tap(tester, 'language-option-ru');
      if (!codeOnly) await _tap(tester, 'verify-email-use-code-button');
      adapter.enqueue(const FakeHttpResponse(statusCode: 202, body: {}));
      await _tap(tester, 'verify-email-otp-request-button');
      expect(adapter.requests.last.headers['Accept-Language'], 'ru');
      expect(adapter.requests.last.data, {
        'email': 'alpha@example.com',
        'registration_proof': proof,
      });
      expect(find.textContaining('Mailtrap'), findsNothing);
      await tester.enterText(_key('verify-email-otp-field'), '001234');
      adapter.enqueue(const FakeHttpResponse(statusCode: 400, body: {}));
      await _tap(tester, 'verify-email-otp-confirm-button');
      expect(
        adapter.requests.last.path,
        '/auth/email-verification/otp/confirm',
      );
      expect(
        adapter.requests.last.headers.containsKey('Accept-Language'),
        isFalse,
      );
      expect(adapter.requests, hasLength(3));
    },
  );

  testWidgets(
    'a lost response waits for manual retry and the returned proof is used once requested',
    (tester) async {
      adapter.enqueue(
        const FakeHttpResponse.error(DioExceptionType.receiveTimeout),
      );
      await submitRegistration(tester);
      expect(_key('register-error-message'), findsOneWidget);
      expect(_input(tester, 'register-password-field'), _password);
      expect(adapter.requests, hasLength(1));
      final proof = 'be09' * 32;
      adapter.enqueue(
        FakeHttpResponse(
          statusCode: 202,
          body: const {'message': 'Accepted'},
          headers: {
            'Registration-Proof': [proof],
          },
        ),
      );
      await _tap(tester, 'register-button');
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests.last.data, adapter.requests.first.data);
      for (final request in adapter.requests) {
        expect(
          request.path,
          alpha ? '/auth/register' : '/auth/registration-requests',
        );
        expect(
          request.headers['Registration-Protocol'],
          alpha ? 'proof-v1' : null,
        );
        expect(request.headers.containsKey('Authorization'), isFalse);
      }
      expect(_key('verify-email-screen'), findsOneWidget);
      if (!codeOnly) await _tap(tester, 'verify-email-use-code-button');
      adapter.enqueue(const FakeHttpResponse(statusCode: 202, body: {}));
      await _tap(tester, 'verify-email-otp-request-button');
      expect(adapter.requests.last.data, {
        'email': 'alpha@example.com',
        'registration_proof': proof,
      });
      expect(
        adapter.requests.last.headers.containsKey('Registration-Protocol'),
        isFalse,
      );
      expect(adapter.requests, hasLength(3));
    },
  );

  if (!alpha) {
    testWidgets(
      'a guest can start over after an expired code without reusing the proof',
      (tester) async {
        final proof = 'deaf' * 32;
        await signUp(tester, proof: proof);
        if (!codeOnly) await _tap(tester, 'verify-email-use-code-button');
        adapter.enqueue(const FakeHttpResponse(statusCode: 202, body: {}));
        await _tap(tester, 'verify-email-otp-request-button');
        const email = 'alpha@example.com';
        expect(adapter.requests.last.data, {
          'email': email,
          'registration_proof': proof,
        });
        await tester.enterText(_key('verify-email-otp-field'), '001234');
        adapter.enqueue(const FakeHttpResponse(statusCode: 400, body: {}));
        await _tap(tester, 'verify-email-otp-confirm-button');
        expect(adapter.requests.last.data, {
          'email': email,
          'code': '001234',
          'registration_proof': proof,
        });
        await _tap(tester, 'verify-email-restart-registration');
        expect(_input(tester, 'register-email-field'), email);
        expect(_input(tester, 'register-password-field'), isEmpty);
        expect(adapter.requests, hasLength(3));
        await tester.enterText(_key('register-password-field'), _password);
        adapter.enqueue(
          const FakeHttpResponse(
            statusCode: 202,
            body: {'message': 'Accepted'},
          ),
        );
        await _tap(tester, 'register-button');
        if (!codeOnly) await _tap(tester, 'verify-email-use-code-button');
        adapter.enqueue(const FakeHttpResponse(statusCode: 202, body: {}));
        await _tap(tester, 'verify-email-otp-request-button');
        expect(adapter.requests.last.data, {'email': email});
        expect(adapter.requests, hasLength(5));
      },
    );
  }

  testWidgets(
    'restored profile supplies a proof only to public verification calls',
    (tester) async {
      final proof = 'abcd' * 32;
      adapter.enqueue(
        FakeHttpResponse(
          statusCode: 200,
          headers: {
            'Registration-Proof': [proof],
          },
          body: {..._account, 'email_verification_required': true},
        ),
      );
      await openApp(tester, signedIn: true);
      expect(adapter.requests.single.path, '/auth/me');
      if (!codeOnly) await _tap(tester, 'verify-email-use-code-button');
      adapter.enqueue(const FakeHttpResponse(statusCode: 202, body: {}));
      await _tap(tester, 'verify-email-otp-request-button');
      await tester.enterText(_key('verify-email-otp-field'), '001234');
      adapter
        ..enqueue(const FakeHttpResponse(statusCode: 204, body: null))
        ..enqueue(
          FakeHttpResponse(
            statusCode: 200,
            body: {..._account, 'email_verified': true},
          ),
        );
      await _tap(tester, 'verify-email-otp-confirm-button');
      expect(adapter.requests.map((r) => r.path), [
        '/auth/me',
        '/auth/email-verification/otp/request',
        '/auth/email-verification/otp/confirm',
        '/auth/me',
      ]);
      for (final request in adapter.requests) {
        final profile = request.path == '/auth/me';
        expect(request.headers.containsKey('Authorization'), profile);
        expect(request.uri.toString(), isNot(contains(proof)));
        if (!profile) {
          expect((request.data as Map)['registration_proof'], proof);
        }
      }
      expect(_key('verify-email-success-continue-button'), findsOneWidget);
      expect(_key('verify-email-otp-field'), findsNothing);
    },
  );

  if (!codeOnly) return;

  for (final recover in [true, false]) {
    testWidgets('OTP offers an existing account path, recovery=$recover', (
      tester,
    ) async {
      await signUp(tester, status: 202, proof: 'bead' * 32);
      adapter.enqueue(const FakeHttpResponse(statusCode: 202, body: {}));
      await _tap(tester, 'verify-email-otp-request-button');
      await _tap(
        tester,
        recover ? 'verify-email-otp-recover' : 'verify-email-otp-login',
      );
      expect(
        _input(
          tester,
          recover ? 'forgot-password-email-field' : 'login-email-field',
        ),
        'alpha@example.com',
      );
      expect(adapter.requests, hasLength(2));
    });
  }

  testWidgets(
    'one request opens a focused field and confirms once without login',
    (tester) async {
      await signUp(tester);
      final pending = Completer<FakeHttpResponse>();
      adapter.responseHandler = (_) => pending.future;
      final request = _key('verify-email-otp-request-button');
      await tester.ensureVisible(request);
      await tester.pumpAndSettle();
      await tester.tap(request);
      await tester.tap(request);
      // Run Dio's queued interceptors while the server response stays pending.
      await tester.pump(const Duration(milliseconds: 100));
      expect(adapter.requests, hasLength(2));
      expect(
        adapter.requests.last.path,
        '/auth/email-verification/otp/request',
      );
      expect(adapter.requests.last.data, {'email': 'alpha@example.com'});
      expect(_key('verify-email-otp-field'), findsNothing);
      pending.complete(
        const FakeHttpResponse(
          statusCode: 202,
          body: {},
          headers: {
            'Retry-After': ['60'],
          },
        ),
      );
      await tester.pumpAndSettle();
      adapter.responseHandler = null;
      final field = _key('verify-email-otp-field');
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(_key('verify-email-use-link-button'), findsNothing);
      expect(tester.widget<ButtonStyleButton>(request).onPressed, isNull);
      await tester.enterText(field, '001234');
      await tester.pumpAndSettle();
      expect(adapter.requests, hasLength(2));
      adapter.enqueue(const FakeHttpResponse(statusCode: 204, body: null));
      await _tap(tester, 'verify-email-otp-confirm-button');
      expect(
        adapter.requests.last.path,
        '/auth/email-verification/otp/confirm',
      );
      expect(adapter.requests.last.data, {
        'email': 'alpha@example.com',
        'code': '001234',
      });
      expect(field, findsNothing);
      expect(_key('milo-success'), findsOneWidget);
      await _tap(tester, 'verify-email-success-continue-button');
      expect(_input(tester, 'login-email-field'), 'alpha@example.com');
      expect(_input(tester, 'login-password-field'), isEmpty);
      expect(adapter.requests, hasLength(3));
      expect(storage.writeCount + storage.refreshWriteCount, 0);
    },
  );

  testWidgets(
    'back clears the code but preserves the resend delay and address',
    (tester) async {
      await signUp(tester);
      adapter.enqueue(
        const FakeHttpResponse(
          statusCode: 202,
          body: {},
          headers: {
            'Retry-After': ['37'],
          },
        ),
      );
      const request = 'verify-email-otp-request-button';
      const field = 'verify-email-otp-field';
      await _tap(tester, request);
      await tester.enterText(_key(field), '000008');
      await tester.pumpAndSettle();
      await _tap(tester, 'verify-email-back-button');
      _expectCodeRequest(signedIn: false);
      expect(tester.widget<ButtonStyleButton>(_key(request)).onPressed, isNull);
      await _tap(tester, 'verify-email-have-code-button');
      expect(_input(tester, field), isEmpty);
      expect(tester.widget<ButtonStyleButton>(_key(request)).onPressed, isNull);
      await tester.pump(const Duration(seconds: 38));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ButtonStyleButton>(_key(request)).onPressed,
        isNotNull,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, 'verify-email-edit-button');
      expect(_input(tester, 'register-email-field'), 'alpha@example.com');
      expect(_input(tester, 'register-password-field'), isEmpty);
      expect(adapter.requests, hasLength(2));
    },
  );

  testWidgets('a request limit leaves code entry available on a narrow phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await signUp(tester);
    adapter.enqueue(
      const FakeHttpResponse(
        statusCode: 429,
        body: {},
        headers: {
          'Retry-After': ['45'],
        },
      ),
    );
    const request = 'verify-email-otp-request-button';
    await _tap(tester, request);
    expect(tester.widget<ButtonStyleButton>(_key(request)).onPressed, isNull);
    await _tap(tester, 'verify-email-have-code-button');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    final field = _key('verify-email-otp-field');
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    expect(field.hitTestable(), findsOneWidget);
    await tester.enterText(field, '002451');
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    adapter.enqueue(const FakeHttpResponse(statusCode: 400, body: {}));
    await _tap(tester, 'verify-email-otp-confirm-button');
    expect(_key('verify-email-otp-confirm-error'), findsOneWidget);
    expect(adapter.requests.last.path, '/auth/email-verification/otp/confirm');
    expect(adapter.requests, hasLength(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed request still lets a guest enter an existing code', (
    tester,
  ) async {
    await signUp(tester);
    adapter.enqueue(const FakeHttpResponse(statusCode: 503, body: {}));
    await _tap(tester, 'verify-email-otp-request-button');
    expect(_key('verify-email-otp-request-error'), findsOneWidget);
    await _tap(tester, 'verify-email-have-code-button');
    expect(_key('verify-email-otp-field'), findsOneWidget);
    expect(_key('verify-email-otp-request-error'), findsNothing);
    expect(adapter.requests, hasLength(2));
  });

  testWidgets('staging session waits for an updated verified profile', (
    tester,
  ) async {
    adapter.enqueue(
      const FakeHttpResponse(
        statusCode: 200,
        body: {..._account, if (!alpha) 'email_verification_required': true},
      ),
    );
    await openApp(tester, signedIn: true);
    expect(_key('verify-email-screen'), findsOneWidget);
    _expectCodeRequest(signedIn: true);
    expect(_key('home-screen'), findsNothing);
    adapter.enqueue(
      FakeHttpResponse(
        statusCode: 200,
        body: Map.of(_account)..['email_verified'] = true,
      ),
    );
    await _tap(tester, 'verify-email-refresh-button');
    await _tap(tester, 'verify-email-success-continue-button');
    expect(_key('home-screen'), findsOneWidget);
    expect(adapter.requests.map((r) => r.path), ['/auth/me', '/auth/me']);
  });

  if (!alpha) return;

  test(
    'the sandbox requires a single valid proof on a negotiated 202 without retry',
    () async {
      final client = repository();
      final proof = '0f' * 64;
      for (final values in <List<String>?>[
        null,
        ['A' * 128],
        [proof, proof],
        ['ab'],
      ]) {
        final before = adapter.requests.length;
        adapter.enqueue(
          FakeHttpResponse(
            statusCode: 202,
            headers: {'Registration-Proof': ?values},
            body: const {'message': 'Accepted'},
          ),
        );
        await expectLater(
          client.register(email: 'alpha@example.com', password: _password),
          throwsA(isA<AuthFailure>()),
        );
        expect(adapter.requests, hasLength(before + 1));
        expect(adapter.requests.last.path, '/auth/register');
        expect(
          adapter.requests.last.headers['Registration-Protocol'],
          'proof-v1',
        );
      }
      expect(storage.writeCount + storage.refreshWriteCount, 0);
    },
  );

  testWidgets(
    'legacy success without Retry-After debounces resends for one minute',
    (tester) async {
      await signUp(tester);
      adapter.enqueue(const FakeHttpResponse(statusCode: 202, body: {}));
      const request = 'verify-email-otp-request-button';
      await _tap(tester, request);
      await tester.pump(const Duration(seconds: 55));
      expect(tester.widget<ButtonStyleButton>(_key(request)).onPressed, isNull);
      await tester.pump(const Duration(seconds: 6));
      expect(
        tester.widget<ButtonStyleButton>(_key(request)).onPressed,
        isNotNull,
      );
      expect(adapter.requests, hasLength(2));
    },
  );

  test(
    'malformed legacy registration is rejected without using a session',
    () async {
      storage = FakeSecureStorageService(accessToken: 'test-only-access');
      adapter.enqueue(
        const FakeHttpResponse(statusCode: 201, body: {'id': 'partial'}),
      );
      await expectLater(
        repository().register(email: 'alpha@example.com', password: _password),
        throwsA(isA<AuthFailure>()),
      );
      expect(
        adapter.requests.single.headers.containsKey('Authorization'),
        isFalse,
      );
      expect(storage.accessToken, 'test-only-access');
    },
  );

  test(
    'staging login gates a profile even when the legacy flag is false',
    () async {
      adapter
        ..enqueue(
          const FakeHttpResponse(
            statusCode: 200,
            body: {
              'access_token': 'test-only-access',
              'refresh_token': 'test-only-refresh',
              'token_type': 'bearer',
            },
          ),
        )
        ..enqueue(
          const FakeHttpResponse(
            statusCode: 200,
            body: {..._account, 'email_verification_required': false},
          ),
        );
      final user = await repository().login(
        email: 'alpha@example.com',
        password: _password,
      );
      expect(user.emailVerificationRequired, isTrue);
      expect(user.emailVerified, isFalse);
    },
  );
}
