import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_failure.dart';

import '../../../helpers/auth_test_fakes.dart';

void main() {
  const email = 'trial@example.com';
  const input = '  TRIAL@example.com ';
  const other = 'other@example.com';
  const password = '  Synthetic test passphrase  ';
  final first = 'ab01' * 32;
  final second = 'cdef' * 32;
  const sent = FakeHttpResponse(statusCode: 202, body: {});
  const confirmed = FakeHttpResponse(statusCode: 204, body: null);
  const consumed = FakeHttpResponse(
    statusCode: 204,
    body: null,
    headers: {
      'Registration-Consumed': ['1'],
    },
  );
  late FakeHttpClientAdapter adapter;
  late FakeSecureStorageService storage;
  late AuthRepository repository;

  AuthRepository client() => AuthRepository(
    apiClient: ApiClient(createFakeDio(adapter)),
    storage: storage,
  );

  setUp(() {
    adapter = FakeHttpClientAdapter();
    storage = FakeSecureStorageService();
    repository = client();
  });

  FakeHttpResponse accepted(List<String>? values) => FakeHttpResponse(
    statusCode: 202,
    body: const {'message': 'Registration request received.'},
    headers: {'Registration-Proof': ?values},
  );

  FakeHttpResponse profile(String? proof, {bool verified = false}) =>
      FakeHttpResponse(
        statusCode: 200,
        headers: {
          if (proof != null) 'registration-proof': [proof],
        },
        body: {
          'id': 'test-owner',
          'email': email,
          'full_name': null,
          'email_verified': verified,
          'email_verification_required': !verified,
          'created_at': '2026-01-01T10:00:00Z',
          'updated_at': '2026-01-01T10:00:00Z',
        },
      );

  Future<void> start(String proof) async {
    adapter.enqueue(accepted([proof]));
    await repository.register(email: input, password: password);
  }

  Future<void> checkRequest(String? expected, {String address = input}) async {
    adapter.enqueue(sent);
    await repository.requestEmailVerificationOtp(email: address);
    expect(adapter.requests.last.data, {
      'email': address.trim().toLowerCase(),
      'registration_proof': ?expected,
    });
  }

  test(
    'one proof covers both methods, survives an invalid code and ends on success',
    () async {
      await start(first);
      expect(adapter.requests.single.data, {
        'email': email,
        'password': password,
        'full_name': null,
      });
      adapter.enqueue(sent);
      await repository.requestEmailVerification(email: input);
      expect(adapter.requests.last.data, {
        'email': email,
        'registration_proof': first,
      });
      await checkRequest(first);
      adapter.enqueue(const FakeHttpResponse(statusCode: 400, body: {}));
      await expectLater(
        repository.confirmEmailVerificationOtp(email: input, code: '001234'),
        throwsA(isA<AuthFailure>()),
      );
      expect(adapter.requests.last.data, {
        'email': email,
        'code': '001234',
        'registration_proof': first,
      });
      adapter.enqueue(consumed);
      await repository.confirmEmailVerification(token: 'test-link');
      expect(adapter.requests.last.data, {
        'token': 'test-link',
        'registration_proof': first,
      });
      await checkRequest(null);
      expect(storage.writeCount + storage.refreshWriteCount, 0);
      for (final request in adapter.requests) {
        expect(request.uri.toString(), isNot(contains(first)));
        expect(request.headers.toString(), isNot(contains(first)));
      }
    },
  );

  test(
    'an addressless link must consume this attempt before clearing it',
    () async {
      await start(first);
      for (final values in <List<String>?>[
        null,
        ['0'],
        ['1', '1'],
        ['true'],
      ]) {
        adapter.enqueue(
          FakeHttpResponse(
            statusCode: 204,
            body: null,
            headers: {'Registration-Consumed': ?values},
          ),
        );
        await repository.confirmEmailVerification(token: 'other-link');
        await checkRequest(first);
      }
      adapter.enqueue(confirmed);
      await repository.confirmEmailVerification(
        token: 'known-link',
        email: input,
      );
      await checkRequest(null);
    },
  );

  test(
    'OTP password reset clears only the matching attempt on success',
    () async {
      await start(first);
      Future<void> reset(String address) => repository.confirmPasswordResetOtp(
        email: address,
        code: '001234',
        newPassword: password,
      );
      adapter.enqueue(const FakeHttpResponse(statusCode: 400, body: {}));
      await expectLater(reset(input), throwsA(isA<AuthFailure>()));
      await checkRequest(first);
      adapter.enqueue(confirmed);
      await reset(other);
      await checkRequest(first);
      adapter.enqueue(confirmed);
      await reset(input);
      expect(adapter.requests.last.data, {
        'email': email,
        'code': '001234',
        'new_password': password,
      });
      await checkRequest(null);
    },
  );

  test(
    'link reset clears only after success and never submits a proof',
    () async {
      await start(first);
      Future<void> reset() => repository.confirmPasswordReset(
        token: 'test-reset',
        newPassword: password,
      );
      adapter.enqueue(const FakeHttpResponse(statusCode: 400, body: {}));
      await expectLater(reset(), throwsA(isA<AuthFailure>()));
      await checkRequest(first);
      adapter.enqueue(confirmed);
      await reset();
      expect(adapter.requests.last.data, {
        'token': 'test-reset',
        'new_password': password,
      });
      await checkRequest(null);
    },
  );

  test('proof stays local to the address, purpose and repository', () async {
    await start(first);
    await checkRequest(null, address: other);
    adapter.enqueue(confirmed);
    await repository.confirmEmailVerification(
      token: 'other-link',
      email: other,
    );
    expect(adapter.requests.last.data, {'token': 'other-link'});
    adapter.enqueue(confirmed);
    await repository.confirmEmailVerificationOtp(email: other, code: '002222');
    expect(adapter.requests.last.data, {'email': other, 'code': '002222'});
    adapter.enqueue(sent);
    await repository.requestPasswordResetOtp(email: email);
    expect(adapter.requests.last.data, {'email': email});
    await checkRequest(first);
    repository = client();
    await checkRequest(null);
  });

  test(
    'missing or malformed headers never recycle the previous proof',
    () async {
      for (final values in <List<String>?>[
        null,
        [first, second],
        ['a' * 127],
        ['a' * 129],
        ['A' * 128],
        ['x' * 128],
      ]) {
        await start(first);
        adapter.enqueue(accepted(values));
        await repository.register(email: input, password: password);
        await checkRequest(null);
      }
    },
  );

  test(
    'an unrelated 410 does not lock registration or reuse an earlier proof',
    () async {
      await start(first);
      adapter.enqueue(
        const FakeHttpResponse(
          statusCode: 410,
          body: {'detail': 'another reason'},
        ),
      );
      await expectLater(
        repository.register(email: input, password: password),
        throwsA(
          isA<AuthFailure>().having(
            (failure) => failure.type,
            'type',
            AuthFailureType.unexpected,
          ),
        ),
      );
      await checkRequest(null);
    },
  );

  test(
    'a late registration, confirmation or reset cannot replace or clear a newer attempt',
    () async {
      for (final (request, result) in [
        (
          () => repository.register(email: input, password: password),
          accepted([first]),
        ),
        (
          () => repository.confirmEmailVerification(token: 'test-link'),
          consumed,
        ),
        (
          () => repository.confirmEmailVerificationOtp(
            email: email,
            code: '001234',
          ),
          confirmed,
        ),
        (
          () => repository.confirmPasswordReset(
            token: 'test-reset',
            newPassword: password,
          ),
          confirmed,
        ),
        (
          () => repository.confirmPasswordResetOtp(
            email: email,
            code: '001234',
            newPassword: password,
          ),
          confirmed,
        ),
      ]) {
        await start(first);
        final started = Completer<void>();
        final response = Completer<FakeHttpResponse>();
        adapter.responseHandler = (_) {
          started.complete();
          return response.future;
        };
        final pending = request();
        await started.future;
        adapter.responseHandler = null;
        await start(second);
        response.complete(result);
        await pending;
        await checkRequest(second);
      }
    },
  );

  test(
    'only the latest profile owns the proof, and a verified profile clears it',
    () async {
      final started = Completer<void>();
      final response = Completer<FakeHttpResponse>();
      adapter.responseHandler = (_) {
        started.complete();
        return response.future;
      };
      final pending = repository.getCurrentUser();
      await started.future;
      adapter.responseHandler = null;
      adapter.enqueue(profile(second));
      await repository.getCurrentUser();
      response.complete(profile(first));
      await pending;
      await checkRequest(second);
      adapter.enqueue(profile(first));
      await expectLater(
        repository.getCurrentUser(expectedUserId: 'another-owner'),
        throwsA(isA<AuthFailure>()),
      );
      await checkRequest(second);
      adapter.enqueue(profile(first, verified: true));
      await repository.getCurrentUser();
      await checkRequest(null);
    },
  );

  test(
    'a fresh login, logout and externally invalidated session isolate attempts',
    () async {
      await start(first);
      adapter
        ..enqueue(
          const FakeHttpResponse(
            statusCode: 200,
            body: {
              'access_token': 'test-access',
              'refresh_token': 'test-refresh',
              'token_type': 'bearer',
            },
          ),
        )
        ..enqueue(profile(second));
      await repository.login(email: email, password: password);
      await checkRequest(second);
      adapter.enqueue(confirmed);
      await repository.logout();
      await checkRequest(null);
      await start(first);
      await storage.deleteTokenPair();
      await checkRequest(null);
    },
  );

  test(
    'a successful OTP and an explicit restart both discard the proof',
    () async {
      await start(first);
      adapter.enqueue(confirmed);
      await repository.confirmEmailVerificationOtp(
        email: email,
        code: '001234',
      );
      await checkRequest(null);
      await start(second);
      repository.abandonRegistration();
      await checkRequest(null);
    },
  );
}
