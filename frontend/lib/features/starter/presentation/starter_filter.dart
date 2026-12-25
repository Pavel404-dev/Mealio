import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../nutrition/domain/nutrition_preferences.dart';
import '../../nutrition/presentation/meal_profile_provider.dart';
import '../domain/starter_recipe.dart';
import 'starter_labels.dart';

enum StarterBlock { loading, unavailable, allergens, diet, excluded, clarify }

final starterFilterProvider = Provider.autoDispose<StarterFilter>((ref) {
  final profile = ref.watch(mealProfileProvider);
  // Riverpod can retain the previous value while refreshing or after an error.
  if (profile.isLoading) {
    return const StarterFilter.blocked(StarterBlock.loading);
  }
  if (profile.hasError) {
    return const StarterFilter.blocked(StarterBlock.unavailable);
  }
  return StarterFilter.forProfile(profile.requireValue.preferences);
});

class StarterFilter {
  const StarterFilter.blocked(this.block)
    : excluded = const {},
      needsClarification = false;
  const StarterFilter._(this.excluded, this.needsClarification) : block = null;

  factory StarterFilter.forProfile(NutritionPreferences preferences) {
    // No local recipe has per-ingredient absence evidence or a verified diet.
    // Product names can only exclude, never prove the absence of an allergen.
    if (preferences.allergies.any((value) => value.trim().isNotEmpty)) {
      return const StarterFilter.blocked(StarterBlock.allergens);
    }
    final diet = preferences.diet?.trim().toLowerCase() ?? '';
    if (diet.isNotEmpty && diet != 'balanced') {
      return const StarterFilter.blocked(StarterBlock.diet);
    }
    final excluded = <Product>{};
    var needsClarification = false;
    for (final name in normalizeIngredients(preferences.dislikes)) {
      final product = _knownLabels[_label(name)];
      if (product == null) {
        needsClarification = true;
      } else {
        excluded.add(product);
      }
    }
    return StarterFilter._(Set.unmodifiable(excluded), needsClarification);
  }

  final StarterBlock? block;
  final Set<Product> excluded;
  final bool needsClarification;

  bool get unrestricted =>
      block == null && excluded.isEmpty && !needsClarification;

  bool allows(StarterRecipe recipe) =>
      block == null &&
      recipe.ingredients.isNotEmpty &&
      recipe.ingredients.every((item) => !excluded.contains(item.product));

  List<StarterRecipe> suggestions(Set<Product> selected) =>
      StarterRecipe.suggestions(selected).where(allows).toList();
}

// Deliberately separate from prefix/substring searches. Compare whole labels
// from every supported locale, including the names used on the server.
String _label(String text) => text
    .trim()
    .toLowerCase()
    .replaceAll('’', "'")
    .replaceAll(RegExp(r'\s+'), ' ');

const _catalogLabels = {
  Product.bread: ['Whole-wheat bread (before toasting)'],
  Product.avocado: ['Avocado (raw flesh)'],
  Product.eggs: [
    'Egg (whole, raw, without shell)',
    'egg',
    'яйцо',
    'яйце',
    'vajce',
  ],
  Product.buckwheat: ['Buckwheat groats (roasted, dry)'],
  Product.chicken: [
    'Chicken breast (raw, skinless, boneless)',
    'куриная грудка',
    'куряча грудка',
  ],
  Product.broccoli: ['Broccoli (raw, edible portion)'],
  Product.oil: ['Olive oil (salad or cooking)'],
  Product.water: ['Drinking water (tap)'],
  Product.salmon: ['Atlantic salmon (farmed, raw fillet)'],
  Product.rice: ['White long-grain rice (dry, unenriched)'],
  Product.edamame: ['Edamame (shelled, frozen, unprepared)'],
  Product.carrot: ['Carrots (raw, trimmed)', 'carrot'],
  Product.cucumber: ['Cucumber (raw, with peel)', 'огурец', 'огірок'],
  Product.tomato: ['tomato', 'помидор', 'томат', 'помідор', 'paradajka'],
  Product.oats: ['овсяные хлопья', 'вівсяні пластівці'],
  Product.apple: ['apple', 'яблоко', 'яблуко', 'jablko'],
  Product.yogurt: ['yoghurt'],
  Product.banana: ['banana', 'банан', 'banán'],
};

final _knownLabels = {
  for (final product in Product.values) ...{
    for (final label in _catalogLabels[product] ?? const <String>[])
      _label(label): product,
    for (final locale in AppLocalizations.supportedLocales)
      for (final label in _localizedLabels(
        product,
        lookupAppLocalizations(locale),
      ))
        _label(label): product,
  },
};

List<String> _localizedLabels(Product product, AppLocalizations l) => [
  product.label(l),
  product.fullLabel(l),
  if (product == Product.bread) l.toastBreadName,
  if (product == Product.eggs) l.toastEggName,
  if (product == Product.avocado) l.toastAvocadoName,
];
