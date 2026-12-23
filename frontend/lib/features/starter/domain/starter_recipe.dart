/// Local ingredients have no server ingredient IDs. Choosing one is not
/// evidence of stock, quantity, or suitability for dietary restrictions.
enum Product {
  eggs,
  tomato,
  bread,
  avocado,
  chicken,
  cucumber,
  oats,
  banana,
  yogurt,
  rice,
  pasta,
  berries,
  broccoli,
  salmon,
  chickpeas,
  apple,
  hummus,
  carrot,
  buckwheat,
  tofu,
  granola,
  edamame,
  mango,
  chia,
  oil,
  water;

  bool get isBasic => this == oil || this == water;
}

enum Measure { grams, ml, slices, pieces }

class Portion {
  const Portion(this.product, this.amount, [this.measure = Measure.grams]);
  final Product product;
  final int amount;
  final Measure measure;
}

/// Amounts are for one person. Rice, pasta and buckwheat are weighed dry.
/// Chickpeas are cooked and drained. Chicken and salmon are weighed raw.
enum StarterRecipe {
  toast(15, [
    Portion(Product.bread, 2, Measure.slices),
    Portion(Product.avocado, 80),
    Portion(Product.eggs, 2, Measure.pieces),
  ]),
  oatmeal(10, [
    Portion(Product.oats, 50),
    Portion(Product.banana, 100),
    Portion(Product.berries, 60),
    Portion(Product.water, 200, Measure.ml),
  ]),
  riceBowl(25, [
    Portion(Product.rice, 65),
    Portion(Product.chicken, 130),
    Portion(Product.tomato, 80),
    Portion(Product.cucumber, 80),
    Portion(Product.oil, 5, Measure.ml),
    Portion(Product.water, 150, Measure.ml),
  ]),
  chickpeaSalad(10, [
    Portion(Product.chickpeas, 120),
    Portion(Product.tomato, 100),
    Portion(Product.cucumber, 80),
    Portion(Product.avocado, 60),
    Portion(Product.oil, 5, Measure.ml),
  ]),
  pastaDish(20, [
    Portion(Product.pasta, 75),
    Portion(Product.tomato, 180),
    Portion(Product.chickpeas, 80),
    Portion(Product.oil, 5, Measure.ml),
  ]),
  yogurtBowl(5, [
    Portion(Product.yogurt, 180),
    Portion(Product.berries, 80),
    Portion(Product.granola, 35),
  ]),
  greens(25, [
    Portion(Product.buckwheat, 60),
    Portion(Product.chicken, 130),
    Portion(Product.broccoli, 150),
    Portion(Product.oil, 5, Measure.ml),
    Portion(Product.water, 150, Measure.ml),
  ]),
  hummusToast(8, [
    Portion(Product.bread, 2, Measure.slices),
    Portion(Product.hummus, 60),
    Portion(Product.tomato, 60),
    Portion(Product.cucumber, 50),
  ]),
  soup(25, [
    Portion(Product.tomato, 180),
    Portion(Product.chickpeas, 120),
    Portion(Product.carrot, 80),
    Portion(Product.oil, 5, Measure.ml),
    Portion(Product.water, 200, Measure.ml),
  ]),
  salmonBowl(30, [
    Portion(Product.salmon, 130),
    Portion(Product.rice, 60),
    Portion(Product.edamame, 60),
    Portion(Product.carrot, 60),
    Portion(Product.cucumber, 60),
    Portion(Product.oil, 5, Measure.ml),
    Portion(Product.water, 140, Measure.ml),
  ]),
  fruit(5, [
    Portion(Product.apple, 100),
    Portion(Product.banana, 80),
    Portion(Product.berries, 100),
  ]),
  tofuBowl(25, [
    Portion(Product.tofu, 120),
    Portion(Product.broccoli, 120),
    Portion(Product.carrot, 60),
    Portion(Product.rice, 60),
    Portion(Product.oil, 5, Measure.ml),
    Portion(Product.water, 140, Measure.ml),
  ]),
  mangoBowl(20, [
    Portion(Product.yogurt, 170),
    Portion(Product.mango, 100),
    Portion(Product.berries, 60),
    Portion(Product.chia, 10),
  ]);

  const StarterRecipe(this.minutes, this.ingredients);

  final int minutes;
  final List<Portion> ingredients;

  Iterable<Product> get products => ingredients
      .map((portion) => portion.product)
      .where((product) => !product.isBasic);

  Iterable<Product> missing(Set<Product> selected) =>
      products.where((product) => !selected.contains(product));

  int matches(Set<Product> selected) =>
      products.where(selected.contains).length;

  /// Keep the collection useful when someone has no ingredients to enter.
  /// Otherwise prefer the fewest additions, then more overlap, then time.
  static List<StarterRecipe> suggestions(Set<Product> selected) {
    if (selected.isEmpty) return values;
    return values.where((recipe) => recipe.matches(selected) > 0).toList()
      ..sort((a, b) {
        final missing = a
            .missing(selected)
            .length
            .compareTo(b.missing(selected).length);
        if (missing != 0) return missing;
        final overlap = b.matches(selected).compareTo(a.matches(selected));
        if (overlap != 0) return overlap;
        final time = a.minutes.compareTo(b.minutes);
        return time != 0 ? time : a.index.compareTo(b.index);
      });
  }
}
