import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/network/auth_interceptor.dart';
import 'package:mealio/core/network/dio_provider.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/presentation/auth_controller.dart';
import 'package:mealio/features/food_log/data/food_log_repository.dart';

import '../../helpers/auth_test_fakes.dart';

ProviderContainer _boot(
  FakeSecureStorageService storage,
  FakeHttpClientAdapter api,
) {
  return ProviderContainer(
    overrides: [
      secureStorageServiceProvider.overrideWithValue(storage),
      bareDioProvider.overrideWithValue(createFakeDio(api)),
      dioProvider.overrideWith((ref) {
        final dio = createFakeDio(api);
        dio.interceptors.add(
          AuthInterceptor(
            dio: dio,
            storage: storage,
            refreshCoordinator: ref.watch(tokenRefreshCoordinatorProvider),
          ),
        );
        return dio;
      }),
    ],
  );
}

FakeHttpResponse _day(String owner) {
  const nutrition = {
    'total_calories': '240',
    'total_protein_g': '10',
    'total_carbs_g': '32',
    'total_fat_g': '8',
  };
  return FakeHttpResponse(
    statusCode: 200,
    body: {
      'nutrition': nutrition,
      'entries': [
        {
          'id': 'entry-$owner',
          'title': 'Lunch $owner',
          'consumed_at': '2026-12-22T11:00:00Z',
          'servings': '1',
          'nutrition': nutrition,
        },
      ],
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final status in [200, 401]) {
    test(
      'Google B keeps its diary after late A logout and diary $status, including restart',
      () async {
        final api = FakeHttpClientAdapter();
        final storage = FakeSecureStorageService();
        final readStarted = Completer<void>();
        final revokeStarted = Completer<void>();
        final delayedRead = Completer<FakeHttpResponse>();
        final delayedRevoke = Completer<FakeHttpResponse>();
        api.responseHandler = (request) {
          if (request.path == '/auth/google') {
            final owner = switch (request.data['id_token']) {
              'synthetic-a' => 'a',
              'synthetic-b' => 'b',
              _ => fail('Unexpected Google credential'),
            };
            return FakeHttpResponse(
              statusCode: 200,
              body: {
                'access_token': 'access-$owner',
                'refresh_token': 'refresh-$owner',
                'token_type': 'bearer',
              },
            );
          }
          if (request.path == '/auth/logout') {
            revokeStarted.complete();
            return delayedRevoke.future;
          }
          final owner = switch (request.headers['Authorization']) {
            'Bearer access-a' => 'a',
            'Bearer access-b' => 'b',
            _ => fail('Missing or unexpected bearer'),
          };
          if (request.path == '/auth/me') {
            return FakeHttpResponse(
              statusCode: 200,
              body: {
                'id': owner,
                'email': '$owner@example.com',
                'email_verified': true,
                'created_at': '2026-12-22T10:00:00Z',
                'updated_at': '2026-12-22T10:00:00Z',
              },
            );
          }
          if (request.path == '/food-log/v3') {
            if (owner == 'b') return _day(owner);
            readStarted.complete();
            return delayedRead.future;
          }
          fail('Unexpected request');
        };

        var app = _boot(storage, api);
        addTearDown(() => app.dispose());
        await app.read(authControllerProvider.future);
        final controller = app.read(authControllerProvider.notifier);
        await controller.loginWithGoogle(idToken: 'synthetic-a');
        expect(app.read(authControllerProvider).requireValue.user?.id, 'a');

        final date = DateTime(2026, 12, 22);
        final oldRead = app
            .read(foodLogRepositoryProvider)
            .loadDay(
              date,
              lifetime: storage.sessionLifetime,
              cancelToken: CancelToken(),
            );
        final rejected = expectLater(
          oldRead,
          throwsA(isA<SessionSuperseded>()),
        );
        await readStarted.future;
        final logout = controller.logout();
        expect(app.read(authControllerProvider).requireValue.user, isNull);
        await revokeStarted.future;
        expect(api.requests.last.data, {'refresh_token': 'refresh-a'});
        await controller.loginWithGoogle(idToken: 'synthetic-b');

        Future<void> checkB() async {
          expect(app.read(authControllerProvider).requireValue.user?.id, 'b');
          final day = await app
              .read(foodLogRepositoryProvider)
              .loadDay(
                date,
                lifetime: app
                    .read(secureStorageServiceProvider)
                    .sessionLifetime,
                cancelToken: CancelToken(),
              );
          expect(day.entries.single.id, 'entry-b');
        }

        await checkB();
        delayedRead.complete(
          status == 200
              ? _day('a')
              : const FakeHttpResponse(statusCode: 401, body: {}),
        );
        delayedRevoke.complete(
          const FakeHttpResponse(statusCode: 204, body: null),
        );
        await rejected;
        await logout;
        expect(storage.accessToken, 'access-b');
        expect(storage.refreshToken, 'refresh-b');
        expect(app.read(authControllerProvider).requireValue.user?.id, 'b');
        expect(api.requests.where((r) => r.path == '/auth/refresh'), isEmpty);
        expect(
          api.requests
              .where((r) => r.path == '/food-log/v3')
              .map((r) => r.headers['Authorization']),
          ['Bearer access-a', 'Bearer access-b'],
        );

        // Recreate even the storage service. Only its persisted pair survives.
        app.dispose();
        final beforeRestart = api.requests.length;
        app = _boot(
          FakeSecureStorageService(
            accessToken: storage.accessToken,
            refreshToken: storage.refreshToken,
          ),
          api,
        );
        await app.read(authControllerProvider.future);
        await checkB();
        expect(api.requests.skip(beforeRestart).map((r) => r.path), [
          '/auth/me',
          '/food-log/v3',
        ]);
      },
    );
  }
}
