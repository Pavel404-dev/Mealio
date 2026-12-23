import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/auth_interceptor.dart';
import 'package:mealio/core/network/token_refresh_coordinator.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_user.dart';
import 'package:mealio/features/auth/presentation/auth_controller.dart';

import 'helpers/auth_test_fakes.dart';
import 'helpers/empty_dashboard.dart';

const account = {
  'id': 'test-enrollment',
  'email': 'trial@example.com',
  'full_name': null,
  'email_verified': false,
  'email_verification_required': true,
  'created_at': '2026-11-20T13:00:00Z',
  'updated_at': '2026-11-20T13:00:00Z',
};

const tokens = FakeHttpResponse(
  statusCode: 200,
  body: {
    'access_token': 'synthetic-access',
    'refresh_token': 'synthetic-refresh',
    'token_type': 'bearer',
  },
);

Finder key(String id) => find.byKey(Key(id));
String field(WidgetTester t, String id) => t
    .widget<EditableText>(
      find.descendant(of: key(id), matching: find.byType(EditableText)),
    )
    .controller
    .text;

Future<void> tap(WidgetTester t, String id) async {
  await t.ensureVisible(key(id));
  await t.pumpAndSettle();
  await t.tap(key(id));
  await t.pumpAndSettle();
}

Future<void> open(WidgetTester t, AuthRepository repo) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...emptyDashboard,
        authRepositoryProvider.overrideWithValue(repo),
      ],
      child: const MealioApp(),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  test('Invalid or inconsistent rollout flags cannot publish a profile', () {
    expect(
      () => AuthUser.fromJson({...account, 'email_verified': true}),
      throwsFormatException,
    );
    expect(
      () =>
          AuthUser.fromJson({...account, 'email_verification_required': 'no'}),
      throwsFormatException,
    );
    final old = Map<String, Object?>.from(account)
      ..remove('email_verification_required');
    expect(AuthUser.fromJson(old).emailVerificationRequired, isFalse);
    expect(AuthUser.fromJson(account), isNot(equals(AuthUser.fromJson(old))));
  });

  testWidgets(
    'Offline restart retries the saved session without another login',
    (t) async {
      final adapter = FakeHttpClientAdapter();
      final storage = FakeSecureStorageService(
        accessToken: 'offline-access',
        refreshToken: 'offline-refresh',
      );
      final repository = AuthRepository(
        apiClient: ApiClient(createFakeDio(adapter), storage: storage),
        storage: storage,
      );
      adapter.enqueue(
        const FakeHttpResponse.error(DioExceptionType.connectionError),
      );
      await open(t, repository);
      expect(key('home-screen'), findsNothing);
      expect(find.text('trial@example.com'), findsNothing);
      expect(storage.refreshToken, 'offline-refresh');
      final pending = Completer<FakeHttpResponse>();
      adapter.responseHandler = (_) => pending.future;
      final retry = key('retry-session-button');
      await t.tap(retry);
      await t.tap(retry);
      await t.pump();
      expect(key('home-screen'), findsNothing);
      expect(t.widget<TextButton>(retry).onPressed, isNull);
      pending.complete(const FakeHttpResponse(statusCode: 200, body: account));
      await t.pumpAndSettle();
      expect(adapter.requests.map((r) => r.path), ['/auth/me', '/auth/me']);
      expect(key('verify-email-screen'), findsOneWidget);
      expect(key('home-screen'), findsNothing);
      expect(storage.refreshToken, 'offline-refresh');
    },
  );

  testWidgets('Retry after an offline restart discards an expired session', (
    t,
  ) async {
    final adapter = FakeHttpClientAdapter()
      ..enqueue(const FakeHttpResponse.error(DioExceptionType.connectionError))
      ..enqueue(const FakeHttpResponse(statusCode: 401, body: {}));
    final storage = FakeSecureStorageService(
      accessToken: 'expired',
      refreshToken: 'expired-refresh',
    );
    await open(
      t,
      AuthRepository(
        apiClient: ApiClient(createFakeDio(adapter), storage: storage),
        storage: storage,
      ),
    );
    await tap(t, 'retry-session-button');
    expect(key('retry-session-button'), findsNothing);
    expect(key('login-screen'), findsOneWidget);
    expect(key('home-screen'), findsNothing);
    expect(storage.refreshToken, isNull);
    expect(storage.accessToken, isNull);
  });

  testWidgets(
    'Login respects Retry-After for button and keyboard, preserving both fields',
    (t) async {
      final adapter = FakeHttpClientAdapter()
        ..enqueue(
          const FakeHttpResponse(
            statusCode: 429,
            body: {},
            headers: {
              'Retry-After': ['4'],
            },
          ),
        )
        ..enqueue(tokens)
        ..enqueue(const FakeHttpResponse(statusCode: 200, body: account));
      final storage = FakeSecureStorageService();
      await open(
        t,
        AuthRepository(
          apiClient: ApiClient(createFakeDio(adapter), storage: storage),
          storage: storage,
        ),
      );
      await t.enterText(key('login-email-field'), 'trial@example.com');
      await t.enterText(key('login-password-field'), 'synthetic pass phrase');
      await tap(t, 'login-button');
      expect(find.textContaining('Try again in '), findsOneWidget);
      expect(key('retry-session-button'), findsNothing);
      await t.tap(key('login-button'));
      await t.showKeyboard(key('login-password-field'));
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(adapter.requests, hasLength(1));
      expect(key('login-error-message'), findsNothing);
      expect(field(t, 'login-password-field'), 'synthetic pass phrase');
      expect(field(t, 'login-email-field'), 'trial@example.com');
      await tap(t, 'login-button');
      expect(adapter.requests.map((r) => r.path), [
        '/auth/login',
        '/auth/login',
        '/auth/me',
      ]);
      expect(key('verify-email-screen'), findsOneWidget);
    },
  );

  testWidgets(
    'Disconnect after tokens keeps input and retry checks the new profile before routing',
    (t) async {
      final adapter = FakeHttpClientAdapter();
      final storage = FakeSecureStorageService();
      final repository = AuthRepository(
        apiClient: ApiClient(createFakeDio(adapter), storage: storage),
        storage: storage,
      );
      adapter.enqueue(tokens);
      adapter.enqueue(
        const FakeHttpResponse.error(DioExceptionType.connectionError),
      );
      adapter.enqueue(const FakeHttpResponse(statusCode: 204, body: null));
      await open(t, repository);
      await t.enterText(key('login-email-field'), 'trial@example.com');
      await t.enterText(
        key('login-password-field'),
        'synthetic pass phrase 2026',
      );
      await tap(t, 'login-button');
      expect(key('home-screen'), findsNothing);
      expect(key('login-error-message'), findsOneWidget);
      expect(field(t, 'login-password-field'), 'synthetic pass phrase 2026');
      expect(field(t, 'login-email-field'), 'trial@example.com');
      expect(storage.accessToken, isNull);
      expect(storage.refreshToken, isNull);
      adapter.enqueue(tokens);
      adapter.enqueue(const FakeHttpResponse(statusCode: 200, body: account));
      await tap(t, 'login-button');
      expect(adapter.requests.map((r) => r.path), [
        '/auth/login',
        '/auth/me',
        '/auth/logout',
        '/auth/login',
        '/auth/me',
      ]);
      expect(key('verify-email-screen'), findsOneWidget);
      expect(key('home-screen'), findsNothing);
      for (final path in ['/home', '/pantry', '/food-log', '/recipes']) {
        t.element(key('verify-email-screen')).go(path);
        await t.pumpAndSettle();
        expect(key('verify-email-screen'), findsOneWidget);
        expect(key('home-screen'), findsNothing);
      }
      expect(adapter.requests.length, 5);
    },
  );

  testWidgets(
    'Typing an email keeps login stable and prefills recovery without sending mail',
    (t) async {
      final repo = FakeAuthRepository();
      await open(t, repo);
      expect(key('login-resume-verification'), findsNothing);
      final forgot = key('forgot-password-button');
      final position = t.getCenter(forgot);
      await t.enterText(key('login-email-field'), 'Trial@Example.com');
      await t.pumpAndSettle();
      expect(key('login-resume-verification'), findsNothing);
      expect(t.getCenter(forgot), position);
      expect(key('verify-email-screen'), findsNothing);
      await tap(t, 'forgot-password-button');
      expect(field(t, 'forgot-password-email-field'), 'Trial@Example.com');
      expect(repo.requestEmailVerificationCalls, 0);
      expect(repo.requestEmailVerificationOtpCalls, 0);
      expect(repo.requestPasswordResetCalls, 0);
      expect(repo.requestPasswordResetOtpCalls, 0);
      expect(repo.loginCalls, 0);
      expect(repo.registerCalls, 0);
    },
  );

  for (final verified in [true, false]) {
    testWidgets(
      'Only a signed-in profile requiring verification opens the gate (verified=$verified)',
      (t) async {
        final repo = FakeAuthRepository(
          loginHandler: ({required email, required password}) async =>
              AuthUser.fromJson({
                ...account,
                'email_verified': verified,
                'email_verification_required': !verified,
              }),
        );
        await open(t, repo);
        await t.enterText(key('login-email-field'), 'trial@example.com');
        await t.enterText(key('login-password-field'), 'test-only passphrase');
        await tap(t, 'login-button');
        expect(repo.loginCalls, 1);
        expect(key('home-screen'), verified ? findsOneWidget : findsNothing);
        expect(
          key('verify-email-screen'),
          verified ? findsNothing : findsOneWidget,
        );
        expect(repo.requestEmailVerificationCalls, 0);
        expect(repo.requestEmailVerificationOtpCalls, 0);
      },
    );
  }

  test(
    'A refresh cannot replace the active subject with another profile',
    () async {
      final repo = FakeAuthRepository(
        restoreHandler: () async => AuthUser.fromJson(account),
        currentUserHandler: () async => testAuthUser,
      );
      final container = ProviderContainer(
        overrides: [
          ...emptyDashboard,
          authRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      await container.read(authControllerProvider.future);
      await expectLater(
        container.read(authControllerProvider.notifier).reloadCurrentUser(),
        throwsA(anything),
      );
      expect(
        container.read(authControllerProvider).requireValue.user!.id,
        account['id'],
      );
    },
  );

  test(
    'Only a current session product 403 requests a profile check. No token refresh or request replay',
    () async {
      final adapter = FakeHttpClientAdapter();
      final refresh = FakeHttpClientAdapter();
      final storage = FakeSecureStorageService(accessToken: 'synthetic-active');
      final dio = createFakeDio(adapter);
      var signals = 0;
      dio.interceptors.add(
        AuthInterceptor(
          dio: dio,
          storage: storage,
          refreshCoordinator: TokenRefreshCoordinator(
            refreshDio: createFakeDio(refresh),
            storage: storage,
            onSessionInvalidated: () => fail('Unexpected logout'),
          ),
          onVerificationRequired: () => signals++,
        ),
      );
      const gate = FakeHttpResponse(
        statusCode: 403,
        body: {'detail': 'email_verification_required'},
      );
      Future<void> send(String path) async =>
          expectLater(dio.post<Object?>(path), throwsA(isA<DioException>()));
      adapter.enqueue(gate);
      await send('/auth/registration-requests');
      adapter.enqueue(
        const FakeHttpResponse(statusCode: 403, body: {'detail': 'denied'}),
      );
      await send('/pantry');
      expect(signals, 0);
      adapter.enqueue(gate);
      await send('/pantry');
      expect(signals, 1);
      final started = Completer<void>();
      final lateResponse = Completer<FakeHttpResponse>();
      adapter.responseHandler = (_) {
        started.complete();
        return lateResponse.future;
      };
      final stale = send('/pantry');
      await started.future;
      await storage.deleteTokenPair();
      lateResponse.complete(gate);
      await stale;
      expect(signals, 1);
      expect(refresh.requests, isEmpty);
      expect(adapter.requests.length, 4);
    },
  );
}
