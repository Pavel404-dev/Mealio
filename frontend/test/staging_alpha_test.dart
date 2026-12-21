import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/config/app_config.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/auth_interceptor.dart';
import 'package:mealio/core/network/token_refresh_coordinator.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_failure.dart';

import 'helpers/auth_test_fakes.dart';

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

// All requests stop at the fake transport, even in a staging-configured test.
void main() {
  const alpha =
      bool.fromEnvironment('TARELINO_STAGING_ALPHA') &&
      String.fromEnvironment('API_BASE_URL') == _staging;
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

  test('require build opt-in and exact HTTPS staging origin', () async {
    expect(AppConfig.stagingAlpha, alpha);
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
    return;
  }

  for (final status in [201, 409]) {
    testWidgets('staging signup $status opens the same verification step', (
      tester,
    ) async {
      storage = FakeSecureStorageService();
      adapter.enqueue(
        FakeHttpResponse(
          statusCode: status,
          body: status == 201
              ? _account
              : {'detail': 'User with this email already exists'},
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [authRepositoryProvider.overrideWithValue(repository())],
          child: const MealioApp(),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, 'open-register-button');
      await tester.enterText(_key('register-email-field'), 'Alpha@example.com');
      await tester.enterText(_key('register-password-field'), _password);
      await _tap(tester, 'register-button');
      expect(_key('verify-email-screen'), findsOneWidget);
      expect(find.text('alpha@example.com'), findsOneWidget);
      expect(_key('home-screen'), findsNothing);
      expect(
        tester.getTopLeft(_key('verify-email-use-code-button')).dy,
        lessThan(tester.getTopLeft(_key('verify-email-continue-button')).dy),
      );
      await _tap(tester, 'verify-email-use-code-button');
      expect(_key('verify-email-otp-request-button'), findsOneWidget);
      // Merely opening the code option must not dispatch another email.
      final request = adapter.requests.single;
      expect(request.uri.toString(), '$_staging/api/v1/auth/register');
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request.data, {
        'email': 'alpha@example.com',
        'full_name': null,
        'password': _password,
      });
      expect(storage.writeCount + storage.refreshWriteCount, 0);
    });
  }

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

  testWidgets('staging session waits for an updated verified profile', (
    tester,
  ) async {
    storage = FakeSecureStorageService(accessToken: 'test-only-access');
    adapter.enqueue(const FakeHttpResponse(statusCode: 200, body: _account));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [authRepositoryProvider.overrideWithValue(repository())],
        child: const MealioApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(_key('verify-email-screen'), findsOneWidget);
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
