import '../../../core/localization/search_text.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../domain/starter_recipe.dart';
import 'starter_labels.dart';

/// Localized presentation and search only. Never resolves a catalogue ID.
final productNames = _localizedNames();

Map<Product, Set<String>> _localizedNames() {
  final labels = AppLocalizations.supportedLocales
      .map(lookupAppLocalizations)
      .toList();
  return {
    for (final product in Product.values)
      product: {
        product.name,
        if (product == Product.eggs) ...['egg', 'яйцо', 'яйце', 'vajce'],
        if (product == Product.tomato) ...[
          'помидор',
          'томат',
          'помідор',
          'paradajka',
        ],
        if (product == Product.cucumber) ...['огурец', 'огірок', 'uhorka'],
        if (product == Product.chicken) ...[
          'chicken breast',
          'куриная грудка',
          'куряча грудка',
        ],
        if (product == Product.oats) ...['овсяные хлопья', 'вівсяні пластівці'],
        if (product == Product.apple) ...['яблоко', 'яблуко', 'jablko'],
        if (product == Product.yogurt) 'yoghurt',
        if (product == Product.banana) ...['банан', 'banan'],
        for (final l in labels) ...[
          foldSearchText(product.label(l)),
          foldSearchText(product.fullLabel(l)),
          if (product == Product.bread) foldSearchText(l.toastBreadName),
          if (product == Product.eggs) foldSearchText(l.toastEggName),
          if (product == Product.avocado) foldSearchText(l.toastAvocadoName),
        ],
      },
  };
}

/// Build once for the 13 offline dishes. Switching the interface language
/// changes presentation, without throwing away a user's search in another one.
final _recipeText = {
  for (final recipe in StarterRecipe.values)
    recipe: [
      for (final locale in AppLocalizations.supportedLocales)
        foldSearchText(recipe.title(lookupAppLocalizations(locale))),
      for (final item in recipe.ingredients) ...[
        ...productNames[item.product]!,
        if (item.product == Product.eggs) 'яиц яєць vajec яйцом яйцем',
        if (item.product == Product.avocado) 'авакадо',
      ],
    ].join(' '),
};

List<String> foodWords(String input) => foldSearchText(input)
    .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
    .where((word) => word.isNotEmpty)
    .toList();

bool matchesStarter(StarterRecipe recipe, List<String> words) =>
    words.every(_recipeText[recipe]!.contains);
