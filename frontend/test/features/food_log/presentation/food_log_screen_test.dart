import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/config/app_config.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/core/network/api_client.dart';
import 'package:mealio/core/network/session_request.dart';
import 'package:mealio/core/storage/secure_storage_provider.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';

import '../../../helpers/auth_test_fakes.dart';
import '../../../helpers/locale_test_fakes.dart';
import '../../../helpers/recipe_test_fakes.dart';

class _TestConfig extends AppConfig {
  const _TestConfig();

  @override
  String get apiBaseUrl => 'http://test.local/api/v1';
}

void main() {
  testWidgets('logs, retries, edits and deletes a saved recipe from Home', (
    tester,
  ) async {
    const recipeTitle = 'Курица с гречкой и брокколи';
    const foodLog = '/api/v1/food-log';
    final storage = FakeSecureStorageService(
      accessToken: 'test-access',
      refreshToken: 'test-refresh',
    );
    Map<String, Object?>? entry;
    Map<String, Object?>? submitted;
    var postAttempts = 0;
    var patchAttempts = 0;
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day).toUtc();
    final end = DateTime(today.year, today.month, today.day + 1).toUtc();
    final adapter = FakeHttpClientAdapter()
      ..responseHandler = (request) {
        expect(request.extra[sessionLifetimeKey], storage.sessionLifetime);
        switch ((request.method, request.uri.path)) {
          case ('GET', '$foodLog/v3'):
            expect(request.queryParameters, {
              'start': start.toIso8601String(),
              'end': end.toIso8601String(),
            });
            return FakeHttpResponse(
              statusCode: 200,
              body: {
                'entries': [?entry],
                'nutrition': entry?['nutrition'] ?? _nutrition('0'),
              },
            );
          case ('GET', '/api/v1/recipes'):
            return FakeHttpResponse(
              statusCode: 200,
              body: [recipeJson(title: recipeTitle)..['servings'] = 2],
            );
          case ('POST', foodLog):
            final body = Map<String, Object?>.from(request.data as Map);
            expect(body['recipe_id'], 'recipe-1');
            expect(body['request_id'], matches(RegExp(r'^[a-f0-9]{32}$')));
            expect(body['servings'], '1');
            final time = DateTime.parse(body['consumed_at']! as String);
            expect(
              time,
              DateTime(today.year, today.month, today.day, 12, 30).toUtc(),
            );
            postAttempts++;
            if (submitted == null) {
              submitted = body;
              entry = {
                'id': 'entry-1',
                'title': recipeTitle,
                'consumed_at': body['consumed_at'],
                'servings': '1',
                'nutrition': _nutrition('466.50'),
              };
              return const FakeHttpResponse.error(
                DioExceptionType.receiveTimeout,
              );
            }
            expect(body, submitted);
            return FakeHttpResponse(statusCode: 201, body: entry);
          case ('PATCH', '$foodLog/v2/entry-1'):
            expect(request.data, {'servings': '0.5'});
            entry = {
              ...entry!,
              'servings': '0.5',
              'nutrition': _nutrition('233.25'),
            };
            if (++patchAttempts == 1) {
              return const FakeHttpResponse.error(
                DioExceptionType.receiveTimeout,
              );
            }
            return FakeHttpResponse(statusCode: 200, body: entry);
          case ('DELETE', '$foodLog/v2/entry-1'):
            entry = null;
            return const FakeHttpResponse(statusCode: 204, body: null);
          default:
            fail('Unexpected ${request.method} ${request.uri.path}');
        }
      };

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(const _TestConfig()),
          apiClientProvider.overrideWithValue(
            ApiClient(createFakeDio(adapter), storage: storage),
          ),
          authRepositoryProvider.overrideWithValue(
            FakeAuthRepository(restoreHandler: () async => testAuthUser),
          ),
          secureStorageServiceProvider.overrideWithValue(storage),
          localeStorageProvider.overrideWithValue(MemoryLocaleStorage('ru')),
        ],
        child: const MealioApp(),
      ),
    );

    Finder key(String value) => find.byKey(Key(value));
    Finder calories(String value) => find.descendant(
      of: key('food-log-totals'),
      matching: find.text('Калории (ккал): $value'),
    );
    Future<void> tap(String value) async {
      await tester.ensureVisible(key(value));
      await tester.tap(key(value));
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      key('food-log-card'),
      200,
      scrollable: find.byType(Scrollable),
    );
    await tap('food-log-card');
    expect(calories('0'), findsOneWidget);
    await tap('food-log-add');
    await tap('recipe-recipe-1');
    expect(key('food-log-entry-date'), findsOneWidget);
    await tap('amount-preset-0.5');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '0,5',
    );
    expect(postAttempts, 0);
    await tap('food-log-entry-time');
    final timePicker = find.byType(TimePickerDialog);
    Navigator.of(
      tester.element(timePicker),
    ).pop(const TimeOfDay(hour: 12, minute: 30));
    await tester.pumpAndSettle();
    await tester.enterText(key('food-log-servings'), '0,001');
    await tap('food-log-save');
    expect(postAttempts, 0);

    await tester.enterText(key('food-log-servings'), '1');
    await tap('food-log-save');
    expect(postAttempts, 1);
    expect(key('food-log-save-error'), findsOneWidget);
    expect(
      tester.widget<ChoiceChip>(key('amount-preset-0.5')).onSelected,
      isNull,
    );
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    await tap('food-log-save');
    expect(postAttempts, 2);
    expect(calories('466,5'), findsOneWidget);
    expect(key('food-log-entry-entry-1'), findsOneWidget);

    await tap('food-log-entry-entry-1');
    await tester.enterText(key('food-log-servings'), '0,5');
    await tap('food-log-save');
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    await tap('food-log-save');
    expect(patchAttempts, 2);
    expect(calories('233,25'), findsOneWidget);

    await tap('food-log-delete-entry-1');
    await tap('food-log-confirm-delete');
    expect(calories('0'), findsOneWidget);
    expect(key('food-log-entry-entry-1'), findsNothing);
  });
}

Map<String, String> _nutrition(String calories) => {
  'total_calories': calories,
  'total_protein_g': '0',
  'total_carbs_g': '0',
  'total_fat_g': '0',
};
