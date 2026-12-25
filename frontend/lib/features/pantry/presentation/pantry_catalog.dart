import 'package:intl/intl.dart';

import '../../../core/localization/search_text.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../starter/domain/starter_recipe.dart';
import '../../starter/domain/starter_batch.dart';
import '../../starter/presentation/food_search.dart';
import '../../starter/presentation/starter_labels.dart';
import '../domain/pantry_item.dart';

extension IngredientLabel on Ingredient {
  String displayName(AppLocalizations l) =>
      starterIngredientName(l, id) ?? name;

  String? description(AppLocalizations l) {
    final nutrients = nutritionValue;
    if (nutrients == null ||
        nutrients.ingredientId != id ||
        nutrients.portionG != 100 ||
        !hasStarterSource(
          id,
          nutrients.sourceName,
          nutrients.sourceReference,
        )) {
      return category;
    }
    final energy = formatStockQuantity(nutrients.calories, l.localeName);
    return 'USDA SR28 · $energy ${l.dayKcal} / ${l.starterGrams(100)}';
  }
}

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

List<String> stockWords(String text) => foodWords(text);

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
  final art = starterProduct(ingredient.id) ?? productArtFor(ingredient.name);
  return [
    foldSearchText(ingredient.name),
    foldSearchText(ingredient.category ?? ''),
    if (art != null) ...productNames[art]!,
  ].join(' ');
}

final _matchingArt = {
  for (final entry in productNames.entries)
    for (final name in entry.value) name: entry.key,
};

String formatStockDate(DateTime date, String locale) =>
    DateFormat.yMMMd(locale).format(stockDay(date));

String formatStockQuantity(double quantity, String locale) =>
    (NumberFormat.decimalPattern(locale)
          ..maximumFractionDigits = 2
          ..turnOffGrouping())
        .format(quantity);
