import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/presentation/auth_controller.dart';

import '../../../helpers/auth_test_fakes.dart';
import '../../../helpers/empty_dashboard.dart';

void main() {
  for (final otp in [false, true]) {
    final flow = otp ? 'code' : 'link';
    for (final relogin in [false, true]) {
      final outcome = relogin
          ? 'preserves a newer login'
          : 'clears the original session';
      testWidgets(
        'a late successful reset by $flow $outcome after form replacement',
        (t) async {
          t.view.physicalSize = const Size(1080, 2400);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.reset);

          final storage = FakeSecureStorageService(
            accessToken: 'test-old-access',
            refreshToken: 'test-old-refresh',
          );
          final response = Completer<FakeHttpResponse>();
          const success = FakeHttpResponse(statusCode: 204, body: null);
          final endpoint = otp
              ? '/auth/password-reset/otp/confirm'
              : '/auth/password-reset/confirm';
          final adapter = FakeHttpClientAdapter();
          adapter.responseHandler = (request) {
            if (request.path == endpoint) return response.future;
            if (request.path == '/auth/logout') return success;
            if (request.path == '/auth/login') {
              return const FakeHttpResponse(
                statusCode: 200,
                body: {
                  'access_token': 'test-new-access',
                  'refresh_token': 'test-new-refresh',
                  'token_type': 'bearer',
                },
              );
            }
            if (request.path != '/auth/me') {
              throw StateError('Unexpected request');
            }
            final id = storage.accessToken == 'test-new-access' ? 'new' : 'old';
            return FakeHttpResponse(
              statusCode: 200,
              body: {
                'id': id,
                'email': '$id@example.org',
                'full_name': null,
                'email_verified': true,
                'created_at': '2026-01-01T00:00:00Z',
                'updated_at': '2026-01-01T00:00:00Z',
              },
            );
          };
          final repository = AuthRepository(
            apiClient: ApiClient(createFakeDio(adapter), storage: storage),
            storage: storage,
          );
          await t.pumpWidget(
            ProviderScope(
              overrides: [
                ...emptyDashboard,
                authRepositoryProvider.overrideWithValue(repository),
              ],
              child: const MealioApp(),
            ),
          );
          await t.pumpAndSettle();
          Finder key(String id) => find.byKey(Key(id));
          final home = t.element(key('home-screen'));
          final router = GoRouter.of(home);
          final container = ProviderScope.containerOf(home, listen: false);
          final controller = container.read(authControllerProvider.notifier);
          if (otp) {
            router.go('/reset-password/code', extra: 'old@example.org');
            await t.pumpAndSettle();
            await t.enterText(key('password-reset-otp-code-field'), '001234');
            await t.tap(key('password-reset-otp-continue-button'));
          } else {
            router.go('/reset-password?token=first-test-link');
          }
          await t.pumpAndSettle();
          const password = 'Test-only replacement phrase';
          await t.enterText(
            key(
              otp
                  ? 'password-reset-otp-password-field'
                  : 'reset-password-field',
            ),
            password,
          );
          await t.enterText(
            key(
              otp
                  ? 'password-reset-otp-confirm-password-field'
                  : 'reset-password-confirm-field',
            ),
            password,
          );
          await t.tap(
            key(
              otp
                  ? 'password-reset-otp-submit-button'
                  : 'reset-password-submit-button',
            ),
          );
          await t.pump();
          await t.pump(const Duration(milliseconds: 50));
          expect(
            adapter.requests.where((r) => r.path == endpoint),
            hasLength(1),
          );

          if (otp) {
            router.go('/reset-password/code', extra: 'other@example.org');
          } else {
            router.go('/reset-password?token=second-test-link');
          }
          await t.pumpAndSettle();
          if (relogin) {
            final signOut = controller.logout();
            await t.pumpAndSettle();
            await signOut;
            final signIn = controller.login(
              email: 'new@example.org',
              password: 'Test-only second account',
            );
            await t.pumpAndSettle();
            await signIn;
          }
          await t.pumpAndSettle();
          expect(
            storage.accessToken,
            relogin ? 'test-new-access' : 'test-old-access',
          );
          response.complete(success);
          await t.pumpAndSettle();
          expect(
            container.read(authControllerProvider).requireValue.user?.id,
            relogin ? 'new' : null,
          );
          expect(storage.accessToken, relogin ? 'test-new-access' : null);
          expect(storage.refreshToken, relogin ? 'test-new-refresh' : null);
          expect(
            adapter.requests.where((r) => r.path == '/auth/logout'),
            hasLength(1),
          );
          expect(find.text('Password reset complete'), findsNothing);
          expect(
            key(otp ? 'password-reset-otp-code-field' : 'reset-password-field'),
            findsOneWidget,
          );
        },
      );
    }
  }
}
