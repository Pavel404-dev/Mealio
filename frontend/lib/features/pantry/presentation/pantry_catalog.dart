import '../../../core/localization/search_text.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../starter/domain/starter_recipe.dart';
import '../../starter/presentation/starter_labels.dart';
import '../domain/pantry_item.dart';

enum StockFilter { all, soon, expired, undated }

// The server compares the UTC calendar day, including the last day on the
// label. Do not shift a printed use-by date when the phone changes time zone.
DateTime stockDay(DateTime instant) {
  final date = instant.toUtc();
  return DateTime.utc(date.year, date.month, date.day);
}

class StockEntry {
  StockEntry(this.item, DateTime now) {
    _search = ingredientSearchText(item.ingredient);
    final date = item.expiresAt;
    expiry = date == null ? null : stockDay(date);
    final days = expiry?.difference(stockDay(now)).inDays;
    group = switch (days) {
      null => StockFilter.undated,
      < 0 => StockFilter.expired,
      < 3 => StockFilter.soon,
      _ => StockFilter.all,
    };
  }

  final PantryItem item;
  late final DateTime? expiry;
  late final StockFilter group;
  late final String _search;

  bool matches(StockFilter filter, List<String> words) =>
      (filter == StockFilter.all || filter == group) &&
      words.every(_search.contains);

  // Identical ingredients can have different quantities and expiry dates.
  // Never combine distinct server records, even if they share the same photo.
  static int compare(StockEntry a, StockEntry b) {
    if (a.expiry == null && b.expiry != null) return 1;
    if (b.expiry == null && a.expiry != null) return -1;
    if (a.expiry != null) {
      final order = a.expiry!.compareTo(b.expiry!);
      if (order != 0) return order;
    }
    final order = a.item.ingredient.name.compareTo(b.item.ingredient.name);
    return order == 0 ? a.item.id.compareTo(b.item.id) : order;
  }
}

List<String> stockWords(String text) => foldSearchText(text)
    .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
    .where((word) => word.isNotEmpty)
    .toList();

// A catalogue can append a parenthesized note and batch reference to a
// product name. Require a whole label, never a partial match ("rice pudding").
// Decoration and local search must not affect IDs, quantities or nutrition.
Product? productArtFor(String label) {
  final folded = foldSearchText(label.trim());
  final base = folded.replaceFirst(_annotation, '');
  return _matchingArt[base] ?? _matchingArt[folded];
}

final _annotation = RegExp(r'\s+\([^()]+\)(?:\s+—\s+.+)?$');

String ingredientSearchText(Ingredient ingredient) {
  final art = productArtFor(ingredient.name);
  return [
    foldSearchText(ingredient.name),
    foldSearchText(ingredient.category ?? ''),
    if (art != null) ..._names[art]!,
  ].join(' ');
}

final _names = _localizedNames();
final _matchingArt = {
  for (final entry in _names.entries)
    for (final name in entry.value) name: entry.key,
};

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
        ],
      },
  };
}

String formatStockDate(DateTime date) {
  final utcDate = date.toUtc();
  return '${utcDate.year.toString().padLeft(4, '0')}-'
      '${utcDate.month.toString().padLeft(2, '0')}-'
      '${utcDate.day.toString().padLeft(2, '0')}';
}

String formatStockQuantity(double quantity) {
  if (quantity == quantity.truncateToDouble()) {
    return quantity.toStringAsFixed(0);
  }

  return quantity
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}
