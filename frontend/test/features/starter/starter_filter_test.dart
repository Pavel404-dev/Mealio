import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/features/starter/domain/starter_recipe.dart';
import 'package:mealio/features/starter/presentation/starter_filter.dart';
import 'package:mealio/features/starter/presentation/starter_labels.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

import '../../helpers/empty_dashboard.dart';

void main() {
  const picks = {Product.avocado, Product.bread};
  StarterFilter filter({
    List<String> allergies = const [],
    List<String> dislikes = const [],
    String? diet,
  }) => StarterFilter.forProfile(
    mealProfile(
      allergies: allergies,
      dislikes: dislikes,
      diet: diet,
    ).preferences,
  );

  test('an empty profile keeps the ordering and all thirteen ideas', () {
    for (final diet in [null, '', '  ', ' BALANCED ']) {
      final result = filter(diet: diet, allergies: [' '], dislikes: ['']);
      expect(result.unrestricted, isTrue);
      expect(result.suggestions(picks), StarterRecipe.suggestions(picks));
      expect(result.suggestions(picks).first, StarterRecipe.toast);
      expect(result.suggestions({}), hasLength(13));
    }
  });

  test('templates without verification cannot match a diet or any allergy', () {
    for (final key in ['egg', ' ЯЙЦО ', 'unknown']) {
      final result = filter(allergies: [key]);
      expect(result.block, StarterBlock.allergens);
      expect(result.suggestions(picks), isEmpty);
      expect(result.suggestions({}), isEmpty);
    }
    for (final diet in ['vegan', 'vegetarian', 'unknown']) {
      final result = filter(diet: diet);
      expect(result.block, StarterBlock.diet);
      expect(result.suggestions({}), isEmpty);
    }
  });

  for (final locale in AppLocalizations.supportedLocales) {
    final l = lookupAppLocalizations(locale);
    test(
      '$locale exact labels exclude every matching dish, including oil and water',
      () {
        for (final product in Product.values) {
          for (final label in [product.label(l), product.fullLabel(l)]) {
            final result = filter(dislikes: ['  ${label.toUpperCase()} ']);
            expect(result.excluded, {product}, reason: label);
            expect(result.needsClarification, isFalse);
            expect(
              result.suggestions({}),
              StarterRecipe.values.where(
                (dish) =>
                    !dish.ingredients.any((part) => part.product == product),
              ),
            );
          }
        }
        final toast = filter(
          dislikes: [l.toastBreadName, l.toastAvocadoName, l.toastEggName],
        );
        expect(toast.excluded, {Product.bread, Product.avocado, Product.eggs});
      },
    );
  }

  test('canonical names and singular labels match without partial guesses', () {
    for (final label in [
      'egg',
      'яйцо',
      'яйце',
      'Vajce',
      'Egg (whole, raw, without shell)',
    ]) {
      final result = filter(dislikes: [label]);
      expect(result.suggestions(picks), [
        StarterRecipe.hummusToast,
        StarterRecipe.chickpeaSalad,
      ]);
    }
    final result = filter(
      dislikes: ['eggplant', 'Egg powder', 'греч', 'масло'],
    );
    expect(result.excluded, isEmpty);
    expect(result.needsClarification, isTrue);
    expect(result.suggestions(picks), StarterRecipe.suggestions(picks));
  });
}
