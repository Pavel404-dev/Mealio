import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/core/config/app_config.dart';
import 'package:mealio/core/localization/l10n.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/core/network/api_client.dart';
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
  testWidgets(
    'Pantry opens suggestions with whole-recipe grams and recipe detail',
    (tester) async {
      var fullyStocked = false;
      String? restriction;
      final adapter = FakeHttpClientAdapter()
        ..responseHandler = (request) {
          expect(request.method, 'GET');
          return switch (request.uri.path) {
            '/api/v1/pantry' => const FakeHttpResponse(
              statusCode: 200,
              body: [],
            ),
            '/api/v2/recipes/suggestions/from-pantry'
                when restriction != null =>
              FakeHttpResponse(
                statusCode: 200,
                headers: {
                  'x-mealio-reason': [restriction],
                },
                body: const [],
              ),
            '/api/v2/recipes/suggestions/from-pantry' => FakeHttpResponse(
              statusCode: 200,
              body: [
                if (fullyStocked)
                  {
                    ...pantrySuggestionJson(),
                    'missing_ingredients_count': 0,
                    'missing_ingredients': [],
                  }
                else
                  pantrySuggestionJson(),
              ],
            ),
            '/api/v1/recipes/recipe-1' => FakeHttpResponse(
              statusCode: 200,
              body: recipeJson(title: 'Chicken and buckwheat')
                ..['servings'] = 2,
            ),
            '/api/v1/ingredients/ingredient-1' => FakeHttpResponse(
              statusCode: 200,
              body: recipeIngredientJson(name: 'Cooked buckwheat'),
            ),
            _ => throw StateError('Unexpected URL ${request.uri.path}'),
          };
        };
      final storage = FakeSecureStorageService(
        accessToken: 'test-access',
        refreshToken: 'test-refresh',
      );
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
            localeStorageProvider.overrideWithValue(MemoryLocaleStorage()),
          ],
          child: const MealioApp(),
        ),
      );

      Finder key(String value) => find.byKey(Key(value));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('pantry-card'));
      await tester.tap(key('pantry-card'));
      await tester.pumpAndSettle();
      await tester.tap(key('pantry-cook-button'));
      await tester.pumpAndSettle();
      expect(key('pantry-recipe-suggestions-screen'), findsOneWidget);
      expect(find.text('2 servings'), findsOneWidget);
      expect(find.text('Needed: 400 g'), findsOneWidget);
      expect(find.text('Usable from Pantry: 350 g'), findsOneWidget);
      expect(find.text('To buy: 50 g'), findsOneWidget);

      final scope = ProviderScope.containerOf(
        tester.element(key('pantry-recipe-suggestions-screen')),
        listen: false,
      );
      for (final language in ['ru', 'uk', 'sk', 'en']) {
        await scope
            .read(localeControllerProvider.notifier)
            .setLocale(Locale(language));
        await tester.pumpAndSettle();
        final l = tester.element(key('pantry-recipe-suggestions-screen')).l10n;
        for (final (code, message) in [
          ('insufficient_allergen_coverage', l.suggestionAllergens),
          ('diet_mismatch', l.suggestionDiet),
          ('excluded_ingredients', l.suggestionExcluded),
          ('untrusted', l.pantryRecipesEmpty),
        ]) {
          restriction = code;
          await tester.tap(key('pantry-recipe-suggestions-refresh'));
          await tester.pumpAndSettle();
          expect(find.text(message), findsOneWidget);
          expect(find.text(l.bookMyRecipes), findsOneWidget);
          expect(find.textContaining('untrusted'), findsNothing);
          expect(key('pantry-recipe-recipe-1'), findsNothing);
        }
      }
      restriction = null;
      fullyStocked = true;
      await tester.tap(key('pantry-recipe-suggestions-refresh'));
      await tester.pumpAndSettle();
      expect(find.text('All ingredients are in Pantry.'), findsOneWidget);
      expect(find.text('To buy: 50 g'), findsNothing);

      await tester.tap(key('pantry-recipe-recipe-1'));
      await tester.pumpAndSettle();
      expect(key('recipe-detail-screen'), findsOneWidget);
      expect(find.text('Chicken and buckwheat'), findsOneWidget);
    },
  );
}
