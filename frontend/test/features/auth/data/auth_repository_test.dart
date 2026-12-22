import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/auth/auth_token_pair.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/auth_interceptor.dart';
import 'package:mealio/core/network/token_refresh_coordinator.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_failure.dart';

import '../../../helpers/auth_test_fakes.dart';

void main() {
  const userJson = {
    'id': '7c59f60a-8428-4bce-a2bd-bfe7dd10b3af',
    'email': 'pavel@example.com',
    'full_name': 'Pavel Potapenko',
    'email_verified': false,
    'created_at': '2026-07-20T10:00:00Z',
    'updated_at': '2026-07-20T10:00:00Z',
  };
  const tokenPairJson = {
    'access_token': 'test-access-token',
    'refresh_token': 'test-refresh-token',
    'token_type': 'bearer',
  };

  late FakeHttpClientAdapter adapter;
  late FakeHttpClientAdapter refreshAdapter;
  late FakeSecureStorageService storage;
  late AuthRepository repository;
  late int invalidationCount;

  setUp(() {
    adapter = FakeHttpClientAdapter();
    refreshAdapter = FakeHttpClientAdapter();
    storage = FakeSecureStorageService();
    invalidationCount = 0;

    repository = AuthRepository(
      apiClient: ApiClient(createFakeDio(adapter)),
      storage: storage,
    );
  });

  void useAuthenticatedTransport() {
    final dio = createFakeDio(adapter);
    final coordinator = TokenRefreshCoordinator(
      refreshDio: createFakeDio(refreshAdapter),
      storage: storage,
      onSessionInvalidated: () => invalidationCount++,
    );
    dio.interceptors.add(
      AuthInterceptor(
        dio: dio,
        storage: storage,
        refreshCoordinator: coordinator,
      ),
    );
    repository = AuthRepository(apiClient: ApiClient(dio), storage: storage);
  }

  test('successful login stores token pair and fetches me', () async {
    adapter
      ..enqueue(const FakeHttpResponse(statusCode: 200, body: tokenPairJson))
      ..enqueue(const FakeHttpResponse(statusCode: 200, body: userJson));

    final user = await repository.login(
      email: '  pavel@example.com  ',
      password: 'test-password',
    );

    expect(adapter.requests, hasLength(2));
    expect(adapter.requests[0].path, '/auth/login');
    expect(adapter.requests[0].data, {
      'email': 'pavel@example.com',
      'password': 'test-password',
    });
    expect(adapter.requests[1].path, '/auth/me');
    expect(storage.accessToken, 'test-access-token');
    expect(storage.refreshToken, 'test-refresh-token');
    expect(user, testAuthUser);
  });

  test('login 401 maps to invalid credentials and stores no pair', () async {
    adapter.enqueue(
      const FakeHttpResponse(
        statusCode: 401,
        body: {'detail': 'Invalid email or password'},
      ),
    );

    await expectLater(
      repository.login(email: 'pavel@example.com', password: 'wrong-password'),
      throwsA(
        isA<AuthFailure>().having(
          (failure) => failure.type,
          'type',
          AuthFailureType.invalidCredentials,
        ),
      ),
    );

    expect(storage.accessToken, isNull);
    expect(storage.refreshToken, isNull);
  });

  test('login 422 maps to validation error', () async {
    adapter.enqueue(
      const FakeHttpResponse(statusCode: 422, body: {'detail': []}),
    );

    await expectLater(
      repository.login(email: 'invalid', password: 'test-password'),
      throwsA(
        isA<AuthFailure>().having(
          (failure) => failure.type,
          'type',
          AuthFailureType.validation,
        ),
      ),
    );
  });

  test('connection error maps to user-facing connection error', () async {
    adapter.enqueue(
      const FakeHttpResponse.error(DioExceptionType.connectionError),
    );

    await expectLater(
      repository.login(email: 'pavel@example.com', password: 'test-password'),
      throwsA(
        isA<AuthFailure>()
            .having(
              (failure) => failure.type,
              'type',
              AuthFailureType.connection,
            )
            .having(
              (failure) => failure.message,
              'message',
              'Unable to connect to the server. Please try again.',
            ),
      ),
    );
  });

  test('login rejects missing refresh token without storing session', () async {
    adapter.enqueue(
      const FakeHttpResponse(
        statusCode: 200,
        body: {'access_token': 'access', 'token_type': 'bearer'},
      ),
    );

    await expectLater(
      repository.login(email: 'pavel@example.com', password: 'test-password'),
      throwsA(
        isA<AuthFailure>().having(
          (failure) => failure.type,
          'type',
          AuthFailureType.unexpected,
        ),
      ),
    );

    expect(storage.accessToken, isNull);
    expect(storage.refreshToken, isNull);
  });

  test('login rejects empty access token and wrong token type', () async {
    for (final body in const [
      {'access_token': '', 'refresh_token': 'refresh', 'token_type': 'bearer'},
      {
        'access_token': 'access',
        'refresh_token': 'refresh',
        'token_type': 'Bearer',
      },
    ]) {
      adapter.enqueue(FakeHttpResponse(statusCode: 200, body: body));

      await expectLater(
        repository.login(email: 'pavel@example.com', password: 'test-password'),
        throwsA(isA<AuthFailure>()),
      );
    }

    expect(storage.accessToken, isNull);
    expect(storage.refreshToken, isNull);
  });

  test('login rejects non-map token response', () async {
    adapter.enqueue(
      const FakeHttpResponse(statusCode: 200, body: ['not', 'a', 'map']),
    );

    await expectLater(
      repository.login(email: 'pavel@example.com', password: 'test-password'),
      throwsA(isA<AuthFailure>()),
    );

    expect(storage.accessToken, isNull);
    expect(storage.refreshToken, isNull);
  });

  test('storage failure during login leaves no partial token pair', () async {
    storage = FakeSecureStorageService(
      accessToken: 'old-access',
      refreshToken: 'old-refresh',
      failAccessWrite: true,
    );
    repository = AuthRepository(
      apiClient: ApiClient(createFakeDio(adapter)),
      storage: storage,
    );
    adapter.enqueue(
      const FakeHttpResponse(statusCode: 200, body: tokenPairJson),
    );

    await expectLater(
      repository.login(email: 'pavel@example.com', password: 'test-password'),
      throwsA(isA<AuthFailure>()),
    );

    expect(storage.accessToken, isNull);
    expect(storage.refreshToken, isNull);
  });

  test('me failure after saved login pair removes both tokens', () async {
    final revoked = Completer<void>();
    adapter.responseHandler = (request) {
      if (request.path == '/auth/logout') {
        revoked.complete();
        return const FakeHttpResponse(statusCode: 204, body: null);
      }
      return request.path == '/auth/me'
          ? const FakeHttpResponse(
              statusCode: 500,
              body: {'detail': 'server error'},
            )
          : const FakeHttpResponse(statusCode: 200, body: tokenPairJson);
    };
    await expectLater(
      repository.login(email: 'pavel@example.com', password: 'test-password'),
      throwsA(isA<AuthFailure>()),
    );

    await revoked.future.timeout(const Duration(seconds: 3));
    expect(adapter.requests.last.path, '/auth/logout');
    expect(adapter.requests.last.data, {'refresh_token': 'test-refresh-token'});
    expect(storage.accessToken, isNull);
    expect(storage.refreshToken, isNull);
  });

  test('restoreSession without tokens returns null without network', () async {
    final user = await repository.restoreSession();

    expect(user, isNull);
    expect(adapter.requests, isEmpty);
  });

  test('restoreSession with valid token pair fetches current user', () async {
    storage = FakeSecureStorageService(
      accessToken: 'stored-access',
      refreshToken: 'stored-refresh',
    );
    repository = AuthRepository(
      apiClient: ApiClient(createFakeDio(adapter)),
      storage: storage,
    );
    adapter.enqueue(const FakeHttpResponse(statusCode: 200, body: userJson));

    final user = await repository.restoreSession();

    expect(user, testAuthUser);
    expect(adapter.requests.single.path, '/auth/me');
    expect(storage.accessToken, 'stored-access');
    expect(storage.refreshToken, 'stored-refresh');
  });

  test(
    'expired access with valid refresh restores session automatically',
    () async {
      storage = FakeSecureStorageService(
        accessToken: 'expired-access',
        refreshToken: 'valid-refresh',
      );
      useAuthenticatedTransport();
      adapter
        ..enqueue(
          const FakeHttpResponse(statusCode: 401, body: {'detail': 'expired'}),
        )
        ..enqueue(const FakeHttpResponse(statusCode: 200, body: userJson));
      refreshAdapter.enqueue(
        const FakeHttpResponse(
          statusCode: 200,
          body: {
            'access_token': 'new-access',
            'refresh_token': 'new-refresh',
            'token_type': 'bearer',
          },
        ),
      );

      final user = await repository.restoreSession();

      expect(user, testAuthUser);
      expect(storage.accessToken, 'new-access');
      expect(storage.refreshToken, 'new-refresh');
      expect(refreshAdapter.requests, hasLength(1));
      expect(invalidationCount, 0);
    },
  );

  test(
    'restore keeps token pair when refresh transport is unavailable',
    () async {
      storage = FakeSecureStorageService(
        accessToken: 'expired-access',
        refreshToken: 'valid-refresh',
      );
      useAuthenticatedTransport();
      adapter.enqueue(
        const FakeHttpResponse(statusCode: 401, body: {'detail': 'expired'}),
      );
      refreshAdapter.enqueue(
        const FakeHttpResponse.error(DioExceptionType.connectionError),
      );

      await expectLater(
        repository.restoreSession(),
        throwsA(
          isA<AuthFailure>().having(
            (failure) => failure.type,
            'type',
            AuthFailureType.connection,
          ),
        ),
      );

      expect(storage.accessToken, 'expired-access');
      expect(storage.refreshToken, 'valid-refresh');
      expect(invalidationCount, 0);
    },
  );

  test(
    'invalid refresh clears pair and restore becomes unauthenticated',
    () async {
      storage = FakeSecureStorageService(
        accessToken: 'expired-access',
        refreshToken: 'invalid-refresh',
      );
      useAuthenticatedTransport();
      adapter.enqueue(
        const FakeHttpResponse(statusCode: 401, body: {'detail': 'expired'}),
      );
      refreshAdapter.enqueue(
        const FakeHttpResponse(
          statusCode: 401,
          body: {'detail': 'Invalid refresh token'},
        ),
      );

      final user = await repository.restoreSession();

      expect(user, isNull);
      expect(storage.accessToken, isNull);
      expect(storage.refreshToken, isNull);
      expect(invalidationCount, 1);
    },
  );

  test(
    'legacy access-only state is accepted while access remains valid',
    () async {
      storage = FakeSecureStorageService(accessToken: 'legacy-access');
      useAuthenticatedTransport();
      adapter.enqueue(const FakeHttpResponse(statusCode: 200, body: userJson));

      final user = await repository.restoreSession();

      expect(user, testAuthUser);
      expect(storage.accessToken, 'legacy-access');
      expect(storage.refreshToken, isNull);
      expect(refreshAdapter.requests, isEmpty);
    },
  );

  test(
    'legacy access-only state clears safely after access is rejected',
    () async {
      storage = FakeSecureStorageService(accessToken: 'legacy-access');
      useAuthenticatedTransport();
      adapter.enqueue(
        const FakeHttpResponse(statusCode: 401, body: {'detail': 'expired'}),
      );

      final user = await repository.restoreSession();

      expect(user, isNull);
      expect(storage.accessToken, isNull);
      expect(storage.refreshToken, isNull);
      expect(refreshAdapter.requests, isEmpty);
      expect(invalidationCount, 1);
    },
  );

  test(
    'refresh-only corrupt state is cleaned without network request',
    () async {
      storage = FakeSecureStorageService(refreshToken: 'orphan-refresh');
      repository = AuthRepository(
        apiClient: ApiClient(createFakeDio(adapter)),
        storage: storage,
      );

      final user = await repository.restoreSession();

      expect(user, isNull);
      expect(storage.accessToken, isNull);
      expect(storage.refreshToken, isNull);
      expect(adapter.requests, isEmpty);
    },
  );

  test('logout sends refresh token then leaves both tokens cleared', () async {
    storage = FakeSecureStorageService(
      accessToken: 'stored-access',
      refreshToken: 'stored-refresh',
    );
    repository = AuthRepository(
      apiClient: ApiClient(createFakeDio(adapter)),
      storage: storage,
    );
    adapter.enqueue(const FakeHttpResponse(statusCode: 204, body: null));

    await repository.logout();

    expect(storage.accessToken, isNull);
    expect(storage.refreshToken, isNull);
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.path, '/auth/logout');
    expect(adapter.requests.single.data, {'refresh_token': 'stored-refresh'});
  });

  test(
    'logout revokes the latest refresh token when rotation finishes first',
    () async {
      storage = FakeSecureStorageService(
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
      );
      repository = AuthRepository(
        apiClient: ApiClient(createFakeDio(adapter)),
        storage: storage,
      );
      adapter.enqueue(const FakeHttpResponse(statusCode: 204, body: null));

      final accessWriteStarted = Completer<void>();
      final releaseAccessWrite = Completer<void>();

      storage.accessWriteStarted = accessWriteStarted;
      storage.pendingAccessWrite = releaseAccessWrite;

      final rotationFuture = storage.writeTokenPair(
        const AuthTokenPair(
          accessToken: 'rotated-access',
          refreshToken: 'rotated-refresh',
        ),
      );

      await accessWriteStarted.future;

      expect(storage.accessToken, 'old-access');
      expect(storage.refreshToken, 'rotated-refresh');

      final logoutFuture = repository.logout();

      // Logout is queued behind the in-progress rotation and must not read
      // the stale refresh token before the pair mutation completes.
      await Future<void>.delayed(Duration.zero);

      expect(adapter.requests, isEmpty);
      expect(storage.accessToken, 'old-access');
      expect(storage.refreshToken, 'rotated-refresh');

      releaseAccessWrite.complete();

      await rotationFuture;
      await logoutFuture;

      expect(storage.accessToken, isNull);
      expect(storage.refreshToken, isNull);
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.path, '/auth/logout');
      expect(adapter.requests.single.data, {
        'refresh_token': 'rotated-refresh',
      });
    },
  );

  test('logout without refresh token still clears local session', () async {
    storage = FakeSecureStorageService(accessToken: 'stored-access');
    repository = AuthRepository(
      apiClient: ApiClient(createFakeDio(adapter)),
      storage: storage,
    );

    await repository.logout();

    expect(storage.accessToken, isNull);
    expect(storage.refreshToken, isNull);
    expect(adapter.requests, isEmpty);
  });

  test('logout network failure still clears local token pair', () async {
    storage = FakeSecureStorageService(
      accessToken: 'stored-access',
      refreshToken: 'stored-refresh',
    );
    repository = AuthRepository(
      apiClient: ApiClient(createFakeDio(adapter)),
      storage: storage,
    );
    adapter.enqueue(
      const FakeHttpResponse.error(DioExceptionType.connectionError),
    );

    await repository.logout();

    expect(storage.accessToken, isNull);
    expect(storage.refreshToken, isNull);
    expect(adapter.requests, hasLength(1));
  });

  test(
    'successful registration posts normalized data without changing storage',
    () async {
      storage = FakeSecureStorageService(
        accessToken: 'existing-access',
        refreshToken: 'existing-refresh',
      );
      repository = AuthRepository(
        apiClient: ApiClient(createFakeDio(adapter)),
        storage: storage,
      );
      adapter.enqueue(
        const FakeHttpResponse(
          statusCode: 202,
          body: {
            'message':
                'If registration is possible, verification instructions will be sent.',
          },
        ),
      );

      await repository.register(
        email: '  Pavel@Example.COM  ',
        fullName: '  Pavel Potapenko  ',
        password: '  Mealio-password  ',
      );

      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.path, '/auth/registration-requests');
      expect(adapter.requests.single.data, {
        'email': 'pavel@example.com',
        'full_name': 'Pavel Potapenko',
        'password': '  Mealio-password  ',
      });
      expect(storage.readCount, 0);
      expect(storage.refreshReadCount, 0);
      expect(storage.writeCount, 0);
      expect(storage.refreshWriteCount, 0);
      expect(storage.deleteCount, 0);
      expect(storage.refreshDeleteCount, 0);
      expect(storage.accessToken, 'existing-access');
      expect(storage.refreshToken, 'existing-refresh');
    },
  );

  test('registration sends empty full name as null', () async {
    adapter.enqueue(
      const FakeHttpResponse(
        statusCode: 202,
        body: {
          'message':
              'If registration is possible, verification instructions will be sent.',
        },
      ),
    );

    await repository.register(
      email: 'pavel@example.com',
      fullName: '   ',
      password: 'Mealio-password-123',
    );

    expect(adapter.requests.single.data, {
      'email': 'pavel@example.com',
      'full_name': null,
      'password': 'Mealio-password-123',
    });
  });

  test(
    'legacy conflicts never disclose an account or fall back to register',
    () async {
      adapter.enqueue(
        const FakeHttpResponse(
          statusCode: 409,
          body: {'detail': 'User with this email already exists'},
        ),
      );
      await expectLater(
        repository.register(
          email: 'pavel@example.com',
          password: 'Mealio-password-123',
        ),
        throwsA(
          isA<AuthFailure>().having(
            (failure) => failure.type,
            'type',
            AuthFailureType.unexpected,
          ),
        ),
      );
      expect(adapter.requests.single.path, '/auth/registration-requests');
      expect(storage.writeCount, 0);
    },
  );

  test(
    'login, registration, recovery and verification use only valid Retry-After delays',
    () async {
      for (final request in [
        () => repository.login(
          email: 'test@example.com',
          password: 'test only sample',
        ),
        () => repository.requestPasswordReset(email: 'test@example.com'),
        () => repository.confirmPasswordReset(
          token: 'test-only-reset',
          newPassword: 'test only sample',
        ),
        () => repository.requestPasswordResetOtp(email: 'test@example.com'),
        () => repository.confirmPasswordResetOtp(
          email: 'test@example.com',
          code: '001234',
          newPassword: 'test only sample',
        ),
        () => repository.register(
          email: 'pavel@example.com',
          password: 'Mealio-password-123',
        ),
        () => repository.requestEmailVerification(email: 'pavel@example.com'),
        () => repository.confirmEmailVerification(token: 'test-only-link'),
        () =>
            repository.requestEmailVerificationOtp(email: 'pavel@example.com'),
        () => repository.confirmEmailVerificationOtp(
          email: 'pavel@example.com',
          code: '001234',
        ),
      ]) {
        for (final (header, delay) in [
          ([' 43 '], 43),
          (['0'], null),
          (['-23'], null),
          (['7', '9'], null),
          (['invalid'], null),
          (<String>[], null),
        ]) {
          adapter.enqueue(
            FakeHttpResponse(
              statusCode: 429,
              body: {'detail': 'do not render'},
              headers: {if (header.isNotEmpty) 'Retry-After': header},
            ),
          );
          await expectLater(
            request(),
            throwsA(
              isA<AuthFailure>()
                  .having(
                    (failure) => failure.type,
                    'type',
                    AuthFailureType.rateLimited,
                  )
                  .having(
                    (failure) => failure.retryAfterSeconds,
                    'delay',
                    delay,
                  )
                  .having(
                    (failure) => failure.message,
                    'message',
                    isNot(contains('do not render')),
                  ),
            ),
          );
        }
      }
    },
  );

  test(
    'only a specific 422 type and matching field identify a common password',
    () async {
      for (final (request, field, generic) in [
        (
          () => repository.register(
            email: 'test@example.com',
            password: 'test only sample',
          ),
          'password',
          AuthFailureType.registrationValidation,
        ),
        (
          () => repository.confirmPasswordReset(
            token: 'test-only-link',
            newPassword: 'test only sample',
          ),
          'new_password',
          AuthFailureType.passwordResetValidation,
        ),
        (
          () => repository.confirmPasswordResetOtp(
            email: 'test@example.com',
            code: '001234',
            newPassword: 'test only sample',
          ),
          'new_password',
          AuthFailureType.passwordResetOtpValidation,
        ),
      ]) {
        for (final (type, location, expected) in [
          (
            'password_too_common',
            ['body', field],
            AuthFailureType.passwordTooCommon,
          ),
          ('password_too_common', ['body', 'email'], generic),
          ('password_too_common', [field], generic),
          ('unknown', ['body', field], generic),
        ]) {
          adapter.enqueue(
            FakeHttpResponse(
              statusCode: 422,
              body: {
                'detail': [
                  {'type': type, 'loc': location, 'msg': 'do not render'},
                ],
              },
            ),
          );
          await expectLater(
            request(),
            throwsA(
              isA<AuthFailure>()
                  .having((failure) => failure.type, 'type', expected)
                  .having(
                    (failure) => failure.message,
                    'message',
                    isNot(contains('do not render')),
                  ),
            ),
          );
        }
      }
    },
  );

  test('registration 422 maps to safe validation error', () async {
    adapter.enqueue(
      const FakeHttpResponse(statusCode: 422, body: {'detail': []}),
    );

    await expectLater(
      repository.register(email: 'invalid', password: 'Mealio-password-123'),
      throwsA(
        isA<AuthFailure>().having(
          (failure) => failure.type,
          'type',
          AuthFailureType.registrationValidation,
        ),
      ),
    );
  });

  test(
    'registration connection failure maps to safe connection error',
    () async {
      adapter.enqueue(
        const FakeHttpResponse.error(DioExceptionType.connectionError),
      );

      await expectLater(
        repository.register(
          email: 'pavel@example.com',
          password: 'Mealio-password-123',
        ),
        throwsA(
          isA<AuthFailure>().having(
            (failure) => failure.type,
            'type',
            AuthFailureType.connection,
          ),
        ),
      );
    },
  );

  test('malformed registration response is handled safely', () async {
    adapter.enqueue(
      const FakeHttpResponse(
        statusCode: 202,
        body: {'email': 'pavel@example.com'},
      ),
    );

    await expectLater(
      repository.register(
        email: 'pavel@example.com',
        password: 'Mealio-password-123',
      ),
      throwsA(
        isA<AuthFailure>().having(
          (failure) => failure.type,
          'type',
          AuthFailureType.unexpected,
        ),
      ),
    );
  });

  test('unexpected registration success status is rejected safely', () async {
    adapter.enqueue(const FakeHttpResponse(statusCode: 201, body: userJson));

    await expectLater(
      repository.register(
        email: 'pavel@example.com',
        password: 'Mealio-password-123',
      ),
      throwsA(
        isA<AuthFailure>().having(
          (failure) => failure.type,
          'type',
          AuthFailureType.unexpected,
        ),
      ),
    );
  });

  for (final restoring in [false, true]) {
    for (final status in [200, 401, 503]) {
      test(
        'stale ${restoring ? 'restore' : 'login'} me $status cannot publish A or clean B',
        () async {
          await storage.writeTokenPair(
            const AuthTokenPair(accessToken: 'A', refreshToken: 'refresh-A'),
          );
          final started = Completer<void>();
          final release = Completer<void>();
          addTearDown(() {
            if (!release.isCompleted) release.complete();
          });
          adapter.responseHandler = (options) async {
            if (options.path == '/auth/login') {
              return const FakeHttpResponse(
                statusCode: 200,
                body: tokenPairJson,
              );
            }
            started.complete();
            await release.future;
            return FakeHttpResponse(
              statusCode: status,
              body: status == 200 ? userJson : {},
            );
          };
          final old =
              (restoring
                      ? repository.restoreSession()
                      : repository.login(
                          email: 'a@example.com',
                          password: 'test-password',
                        ))
                  .then<Object?>(
                    (value) => value,
                    onError: (Object error) => error,
                  );
          await started.future;
          await storage.writeTokenPair(
            const AuthTokenPair(accessToken: 'B', refreshToken: 'refresh-B'),
          );
          release.complete();
          expect(await old, anyOf(isNull, isA<SessionSuperseded>()));
          expect(storage.accessToken, 'B');
          expect(storage.refreshToken, 'refresh-B');
          expect(invalidationCount, 0);
        },
      );
    }
  }

  test(
    'late login pair after new login cannot overwrite B or fetch me',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      adapter.responseHandler = (options) async {
        if (options.path == '/auth/logout') {
          return const FakeHttpResponse(statusCode: 204, body: null);
        }
        started.complete();
        await release.future;
        return const FakeHttpResponse(statusCode: 200, body: tokenPairJson);
      };
      final old = repository
          .login(email: 'a@example.com', password: 'test-password')
          .then<Object?>((value) => value, onError: (Object error) => error);
      await started.future;
      await storage.writeTokenPair(
        const AuthTokenPair(accessToken: 'B', refreshToken: 'refresh-B'),
      );
      release.complete();
      expect(await old, isA<SessionSuperseded>());
      expect(adapter.requests.map((r) => r.path), [
        '/auth/login',
        '/auth/logout',
      ]);
      expect(adapter.requests.last.data, {
        'refresh_token': 'test-refresh-token',
      });
      expect(storage.accessToken, 'B');
      expect(storage.refreshToken, 'refresh-B');
    },
  );

  test('login intent stops A even while login network is pending', () async {
    await storage.writeTokenPair(
      const AuthTokenPair(accessToken: 'A', refreshToken: 'refresh-A'),
    );
    final lifetime = storage.sessionLifetime;
    final started = Completer<void>();
    final release = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    adapter.responseHandler = (options) async {
      if (options.path == '/auth/me') {
        return const FakeHttpResponse(statusCode: 200, body: userJson);
      }
      started.complete();
      await release.future;
      return const FakeHttpResponse(statusCode: 200, body: tokenPairJson);
    };
    final login = repository.login(
      email: 'a@example.com',
      password: 'test-password',
    );
    expect(storage.ownsSession(lifetime), isFalse);
    await started.future;
    expect(
      await storage.readSessionAccessToken(storage.sessionLifetime),
      isNull,
    );
    release.complete();
    expect(await login, testAuthUser);
  });
}
