import 'package:flutter/material.dart';

import '../domain/starter_recipe.dart';

/// The four photo sheets from the Tarelino prototype are bundled locally.
/// Each sheet has one image-cache entry, shared by every tile and detail view.
enum _Sheet {
  pantry('pantry-a', 4, 4),
  more('pantry-b', 4, 3),
  dishes('choices', 3, 3),
  plates('food', 2, 2);

  const _Sheet(this.asset, this.columns, this.rows);
  final String asset;
  final int columns;
  final int rows;
}

class StarterArt extends StatelessWidget {
  const StarterArt._(this._sheet, this._index);

  factory StarterArt.product(Product product) => switch (product) {
    Product.avocado => const StarterArt._(_Sheet.pantry, 0),
    Product.eggs => const StarterArt._(_Sheet.pantry, 1),
    Product.bread => const StarterArt._(_Sheet.pantry, 2),
    Product.chicken => const StarterArt._(_Sheet.pantry, 3),
    Product.buckwheat => const StarterArt._(_Sheet.pantry, 4),
    Product.broccoli => const StarterArt._(_Sheet.pantry, 5),
    Product.salmon => const StarterArt._(_Sheet.pantry, 6),
    Product.rice => const StarterArt._(_Sheet.pantry, 7),
    Product.cucumber => const StarterArt._(_Sheet.pantry, 8),
    Product.yogurt => const StarterArt._(_Sheet.pantry, 9),
    Product.berries => const StarterArt._(_Sheet.pantry, 10),
    Product.granola => const StarterArt._(_Sheet.pantry, 11),
    Product.banana => const StarterArt._(_Sheet.pantry, 12),
    Product.apple => const StarterArt._(_Sheet.pantry, 13),
    Product.carrot => const StarterArt._(_Sheet.pantry, 14),
    Product.edamame => const StarterArt._(_Sheet.pantry, 15),
    Product.oats => const StarterArt._(_Sheet.more, 0),
    Product.hummus => const StarterArt._(_Sheet.more, 1),
    Product.tomato => const StarterArt._(_Sheet.more, 2),
    Product.tofu => const StarterArt._(_Sheet.more, 4),
    Product.chickpeas => const StarterArt._(_Sheet.more, 5),
    Product.pasta => const StarterArt._(_Sheet.more, 6),
    Product.mango => const StarterArt._(_Sheet.more, 8),
    Product.chia => const StarterArt._(_Sheet.more, 10),
    Product.oil => const StarterArt._(_Sheet.more, 11),
    Product.water => const StarterArt._(null, 0),
  };

  factory StarterArt.dish(StarterRecipe dish) => switch (dish) {
    StarterRecipe.toast => const StarterArt._(_Sheet.plates, 0),
    StarterRecipe.oatmeal => const StarterArt._(_Sheet.dishes, 0),
    StarterRecipe.riceBowl => const StarterArt._(_Sheet.dishes, 7),
    StarterRecipe.chickpeaSalad => const StarterArt._(_Sheet.dishes, 4),
    StarterRecipe.pastaDish => const StarterArt._(_Sheet.dishes, 6),
    StarterRecipe.yogurtBowl => const StarterArt._(_Sheet.plates, 3),
    StarterRecipe.greens => const StarterArt._(_Sheet.plates, 1),
    StarterRecipe.hummusToast => const StarterArt._(_Sheet.dishes, 1),
    StarterRecipe.soup => const StarterArt._(_Sheet.dishes, 2),
    StarterRecipe.salmonBowl => const StarterArt._(_Sheet.plates, 2),
    StarterRecipe.fruit => const StarterArt._(_Sheet.dishes, 5),
    StarterRecipe.tofuBowl => const StarterArt._(_Sheet.dishes, 3),
    StarterRecipe.mangoBowl => const StarterArt._(_Sheet.dishes, 8),
  };

  final _Sheet? _sheet;
  final int _index;

  @override
  Widget build(BuildContext context) {
    final sheet = _sheet;
    if (sheet == null) {
      return const Icon(Icons.water_drop_outlined, color: Color(0xff478fba));
    }
    final x = _index % sheet.columns;
    final y = _index ~/ sheet.columns;
    // Inset a little to keep another cell out of the texture filter.
    const inset = .012;
    return ExcludeSemantics(
      child: ClipRect(
        child: FittedBox(
          fit: BoxFit.cover,
          child: ClipRect(
            child: Align(
              alignment: Alignment(
                2 * (x + inset) / (sheet.columns - 1 + 2 * inset) - 1,
                2 * (y + inset) / (sheet.rows - 1 + 2 * inset) - 1,
              ),
              widthFactor: (1 - 2 * inset) / sheet.columns,
              heightFactor: (1 - 2 * inset) / sheet.rows,
              child: Image.asset(
                'assets/starter/${sheet.asset}.webp',
                width: sheet.columns * 100.0,
                height: sheet.rows * 100.0,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
