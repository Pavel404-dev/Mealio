import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/features/starter/domain/starter_recipe.dart';
import 'package:mealio/features/starter/presentation/starter_labels.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

void main() {
  test('an empty profile without picks sees the entire offline collection', () {
    expect(StarterRecipe.suggestions({}), StarterRecipe.values);
    expect(StarterRecipe.values, hasLength(13));
    expect(Product.values.where((p) => !p.isBasic), hasLength(24));
  });

  test('every offered product returns only relevant ideas', () {
    for (final product in Product.values.where((p) => !p.isBasic)) {
      final result = StarterRecipe.suggestions({product});
      expect(result, isNotEmpty, reason: product.name);
      expect(
        result,
        unorderedEquals(
          StarterRecipe.values.where((r) => r.products.contains(product)),
        ),
      );
    }
  });

  test('ranking prefers complete matches and names all missing products', () {
    const pair = {Product.avocado, Product.bread};
    final candidates = StarterRecipe.suggestions(pair);
    expect(candidates.first, StarterRecipe.toast);
    expect(candidates.first.missing(pair), [Product.eggs]);
    const trio = {Product.berries, Product.oats, Product.banana};
    expect(StarterRecipe.suggestions(trio).first, StarterRecipe.oatmeal);
    expect(StarterRecipe.oatmeal.missing(trio), isEmpty);
    expect(StarterRecipe.oatmeal.ingredients.last.product, Product.water);
    expect(
      StarterRecipe.suggestions({Product.berries}).first,
      StarterRecipe.yogurtBowl,
    );
    expect(
      StarterRecipe.suggestions({Product.chicken, Product.rice}).first,
      StarterRecipe.riceBowl,
    );
    expect(
      StarterRecipe.suggestions({Product.chicken, Product.rice}),
      isNot(contains(StarterRecipe.fruit)),
    );
  });

  test(
    'every dish has a complete ingredient list and three localized steps',
    () async {
      for (final locale in AppLocalizations.supportedLocales) {
        final l = await AppLocalizations.delegate.load(locale);
        final titles = <String>{};
        for (final dish in StarterRecipe.values) {
          expect(titles.add(dish.title(l)), isTrue);
          expect(dish.minutes, inInclusiveRange(1, 30));
          expect(dish.steps(l), hasLength(3));
          expect(dish.steps(l), everyElement(isNotEmpty));
          expect(dish.products.length, greaterThanOrEqualTo(2));
          final products = <Product>{};
          for (final portion in dish.ingredients) {
            expect(products.add(portion.product), isTrue);
            expect(portion.amount, isPositive);
            expect(portion.product.fullLabel(l), isNotEmpty);
            expect(portion.quantity(l, 3), contains('${portion.amount * 3}'));
          }
        }
      }
    },
  );
}
