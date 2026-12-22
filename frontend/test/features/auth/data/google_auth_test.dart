import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/auth/auth_token_pair.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/auth_interceptor.dart';
import 'package:mealio/core/network/token_refresh_coordinator.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/data/google_credentials.dart';
import 'package:mealio/features/auth/domain/auth_failure.dart';
import 'package:mealio/features/auth/domain/google_sign_in_failure.dart';

import '../../../helpers/auth_test_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const nonce = '1234567890123456789012345678901234567890-ab';
  const idToken = 'synthetic-only';
  const pair = FakeHttpResponse(
    statusCode: 200,
    body: {
      'access_token': 'local-access',
      'refresh_token': 'local-refresh',
      'token_type': 'bearer',
    },
  );
  const profile = FakeHttpResponse(
    statusCode: 200,
    body: {
      'id': 'existing-profile',
      'email': 'one@example.com',
      'email_verified': true,
      'created_at': '2026-04-04T10:00:00Z',
      'updated_at': '2026-04-05T10:00:00Z',
    },
  );
  late FakeHttpClientAdapter api;
  late FakeSecureStorageService storage;
  late AuthRepository repo;
  setUp(() {
    api = FakeHttpClientAdapter();
    storage = FakeSecureStorageService();
    final dio = createFakeDio(api);
    dio.interceptors.add(
      AuthInterceptor(
        dio: dio,
        storage: storage,
        refreshCoordinator: TokenRefreshCoordinator(
          refreshDio: createFakeDio(api),
          storage: storage,
          onSessionInvalidated: () => fail('Unexpected refresh'),
        ),
      ),
    );
    repo = AuthRepository(
      apiClient: ApiClient(dio, storage: storage),
      storage: storage,
    );
  });

  test('The Google button requires a valid public web ID', () async {
    for (final id in [
      null,
      12,
      'https://example.com',
      'abc.apps.googleusercontent.com',
      '123-a.apps.googleusercontent.com.bad',
    ]) {
      api.enqueue(
        FakeHttpResponse(statusCode: 200, body: {'web_client_id': id}),
      );
      expect(await repo.googleClientId(), isNull);
    }
    const id = '123456-example.apps.googleusercontent.com';
    api.enqueue(
      const FakeHttpResponse(statusCode: 200, body: {'web_client_id': id}),
    );
    expect(await repo.googleClientId(), id);
  });

  test(
    'Nonce and token go to their intended endpoints, then /me uses only the API bearer',
    () async {
      api
        ..enqueue(
          const FakeHttpResponse(statusCode: 200, body: {'nonce': nonce}),
        )
        ..enqueue(pair)
        ..enqueue(profile);
      expect(await repo.googleChallenge(), nonce);
      expect(
        (await repo.loginWithGoogle(idToken: idToken)).id,
        'existing-profile',
      );
      expect(api.requests.map((r) => r.path), [
        '/auth/google/challenge',
        '/auth/google',
        '/auth/me',
      ]);
      expect(api.requests[1].data, {'id_token': idToken});
      expect(api.requests.last.headers['Authorization'], 'Bearer local-access');
      expect(await storage.readAccessToken(), 'local-access');
      expect(await storage.readRefreshToken(), 'local-refresh');
    },
  );

  test(
    'Link confirmation preserves the same credential, profile and password whitespace',
    () async {
      api
        ..enqueue(
          const FakeHttpResponse(
            statusCode: 409,
            body: {'detail': 'google_password_required'},
          ),
        )
        ..enqueue(pair)
        ..enqueue(profile);
      final lifetime = repo.sessionLifetime;
      await expectLater(
        repo.loginWithGoogle(idToken: idToken),
        throwsA(isA<GoogleLinkRequired>()),
      );
      expect(repo.sessionLifetime, lifetime);
      expect(storage.writeCount, 0);
      const password = '  only for tests  ';
      expect(
        (await repo.loginWithGoogle(idToken: idToken, password: password)).id,
        'existing-profile',
      );
      expect(api.requests[1].data, {'id_token': idToken, 'password': password});
      expect(api.requests[1].headers.containsKey('Authorization'), isFalse);
    },
  );

  test(
    'A different or superseded session cannot be replaced by a late token',
    () async {
      final started = Completer<void>();
      final waiting = Completer<FakeHttpResponse>();
      api.responseHandler = (r) {
        if (r.path == '/auth/google') {
          started.complete();
          return waiting.future;
        }
        return const FakeHttpResponse(statusCode: 204, body: null);
      };
      final login = repo.loginWithGoogle(idToken: idToken);
      await started.future;
      await storage.writeTokenPair(
        const AuthTokenPair(
          accessToken: 'other',
          refreshToken: 'other-refresh',
        ),
      );
      waiting.complete(pair);
      await expectLater(login, throwsA(isA<SessionSuperseded>()));
      expect(api.requests.last.path, '/auth/logout');
      expect(api.requests.last.data, {'refresh_token': 'local-refresh'});
      expect(await storage.readAccessToken(), 'other');
    },
  );

  test('Profile failure clears only the incomplete Google session', () async {
    final revoked = Completer<void>();
    api.responseHandler = (request) {
      if (request.path == '/auth/logout') {
        revoked.complete();
        return const FakeHttpResponse(statusCode: 204, body: null);
      }
      return request.path == '/auth/me'
          ? const FakeHttpResponse.error(DioExceptionType.connectionError)
          : pair;
    };
    await expectLater(
      repo.loginWithGoogle(idToken: idToken),
      throwsA(isA<AuthFailure>()),
    );
    await revoked.future.timeout(const Duration(seconds: 3));
    expect(api.requests.last.path, '/auth/logout');
    expect(api.requests.last.data, {'refresh_token': 'local-refresh'});
    expect(await storage.readAccessToken(), isNull);
    expect(await storage.readRefreshToken(), isNull);
  });

  test('Invalid challenges fail before opening the account picker', () async {
    for (final value in ['', 'nonce', 5, null, '$nonce+']) {
      api.enqueue(FakeHttpResponse(statusCode: 200, body: {'nonce': value}));
      await expectLater(
        repo.googleChallenge(),
        throwsA(isA<GoogleSignInFailure>()),
      );
    }
  });

  test(
    'API failures are sanitized, never refreshed and respect Retry-After',
    () async {
      for (final (status, detail, issue) in [
        (429, 'wait', GoogleSignInIssue.rateLimited),
        (401, 'invalid_credentials', GoogleSignInIssue.wrongPassword),
        (401, 'invalid_google_token', GoogleSignInIssue.expired),
        (403, 'google_account_unavailable', GoogleSignInIssue.blocked),
        (503, 'no', GoogleSignInIssue.unavailable),
        (409, 'other', GoogleSignInIssue.unexpected),
      ]) {
        api.enqueue(
          FakeHttpResponse(
            statusCode: status,
            body: {'detail': detail},
            headers: const {
              'retry-after': ['19'],
            },
          ),
        );
        await expectLater(
          repo.loginWithGoogle(idToken: idToken, password: 'test-password'),
          throwsA(
            isA<GoogleSignInFailure>()
                .having((e) => e.issue, 'issue', issue)
                .having(
                  (e) => e.retryAfterSeconds,
                  'retry',
                  status == 429 ? 19 : null,
                ),
          ),
        );
      }
      expect(api.requests, hasLength(6));
      expect(storage.writeCount, 0);
    },
  );

  test(
    'Credential Manager receives a nonce and treats dismissal as cancellation',
    () async {
      const channel = MethodChannel('tarelino/google');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const client = '123-web.apps.googleusercontent.com';
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (request) async {
        calls.add(request);
        if (calls.length == 1) return null;
        if (calls.length == 2) return idToken;
        throw PlatformException(
          code: 'unavailable',
          message: 'provider details',
        );
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<String?> pick() =>
          const GoogleCredentials().pick(webClientId: client, nonce: nonce);
      expect(await pick(), isNull);
      expect(calls.single.arguments, {'webClientId': client, 'nonce': nonce});
      expect(await pick(), idToken);
      await expectLater(pick(), throwsA(isA<GoogleSignInFailure>()));
    },
  );
}
