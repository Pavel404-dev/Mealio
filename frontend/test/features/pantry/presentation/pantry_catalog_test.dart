import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mealio/features/pantry/domain/pantry_item.dart';
import 'package:mealio/features/pantry/presentation/pantry_catalog.dart';
import 'package:mealio/features/starter/domain/starter_recipe.dart';

void main() {
  setUpAll(() => initializeDateFormatting());
  final today = DateTime.utc(2026, 12, 31, 23, 58);

  test('stock quantities and use-by dates follow the UI locale', () {
    final date = DateTime.parse('2026-10-01T22:30:00Z');
    expect(formatStockDate(date, 'ru'), matches(r'^1 окт\. 2026\sг\.$'));
    expect(formatStockQuantity(1250.5, 'sk'), '1250,5');
    expect(formatStockQuantity(50, 'uk'), '50');
  });

  StockEntry entry(String id, String? expiry, [String name = 'Rice']) =>
      StockEntry(
        PantryItem(
          id: id,
          userId: 'a',
          ingredientId: 'i-$id',
          quantityG: 62.5,
          createdAt: today,
          updatedAt: today,
          expiresAt: expiry == null ? null : DateTime.parse(expiry),
          ingredient: Ingredient(
            id: 'i-$id',
            name: name,
            category: 'Grains',
            createdAt: today,
            nutritionValue: null,
          ),
        ),
        today,
      );

  test('use-by dates match the server UTC day, including the last day', () {
    expect(entry('a', '2026-12-30T23:59:59Z').group, StockFilter.expired);
    expect(entry('a', '2026-12-31T00:00:00Z').group, StockFilter.soon);
    expect(entry('a', '2027-01-02T23:59:59Z').group, StockFilter.soon);
    expect(entry('a', '2027-01-03T00:00:00Z').group, StockFilter.all);
    expect(entry('a', null).group, StockFilter.undated);
    expect(entry('a', '2026-12-31T00:15:00+01:00').group, StockFilter.expired);
    expect(
      formatStockDate(DateTime.parse('2026-12-31T23:59:59-05:00'), 'en'),
      'Jan 1, 2027',
    );
  });
  test(
    'keeps individual IDs and quantities even when product names repeat',
    () {
      final rows = [
        entry('n', null),
        entry('z', '2027-01-01T12:00:00Z'),
        entry('a', '2027-01-01T07:00:00Z'),
        entry('y', '2026-12-29T00:00:00Z'),
      ]..sort(StockEntry.compare);
      expect(rows.map((e) => e.item.id), ['y', 'a', 'z', 'n']);
      expect(
        rows
            .where((e) => e.matches(StockFilter.soon, stockWords('rice')))
            .map((e) => e.item.id),
        ['a', 'z'],
      );
      expect(formatStockQuantity(rows.first.item.quantityG, 'en'), '62.5');
    },
  );
  test(
    'matches translated names and categories without assigning a server ID',
    () {
      const name = 'Рис (сухой) — тест';
      final row = entry('sample', null, name);
      for (final text in ['рыба', 'rice pasta', 'soup']) {
        expect(row.matches(StockFilter.all, stockWords(text)), isFalse);
      }
      for (final text in ['RYZA grains', 'ryža', 'рис', 'Rice', 'РИС ТЕСТ']) {
        expect(
          row.matches(StockFilter.all, stockWords(text)),
          isTrue,
          reason: text,
        );
      }
      expect(productArtFor(name), Product.rice);
      expect(productArtFor('Куриная грудка (филе) — партия'), Product.chicken);
      expect(productArtFor('rice pudding'), isNull);
      expect(productArtFor('rice flour (whole)'), isNull);
      expect(productArtFor('custom food'), isNull);
      expect(row.item.ingredient.name, name);
      expect(row.item.ingredientId, 'i-sample');
    },
  );
}
