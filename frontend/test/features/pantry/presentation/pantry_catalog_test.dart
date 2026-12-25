import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mealio/features/pantry/domain/pantry_item.dart';
import 'package:mealio/features/pantry/presentation/pantry_catalog.dart';
import 'package:mealio/features/starter/domain/starter_recipe.dart';
import 'package:mealio/features/starter/domain/starter_batch.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

void main() {
  setUpAll(() => initializeDateFormatting());
  final today = DateTime.utc(2026, 12, 31, 23, 58);

  test(
    'all measured products keep their own art and search labels across locales',
    () {
      expect(starterFoods, hasLength(13));
      for (final entry in starterFoods.entries) {
        final product = entry.key;
        final food = entry.value;
        final item = Ingredient.fromJson({
          'id': food.id,
          'name': 'Untranslated label',
          'category': null,
          'created_at': today.toIso8601String(),
          'nutrition_value': null,
        });
        for (final locale in AppLocalizations.supportedLocales) {
          final l = lookupAppLocalizations(locale);
          final title = item.displayName(l);
          expect(productArtFor(title), product, reason: title);
          final search = ingredientSearchText(item);
          expect(
            stockWords(title).every(search.contains),
            isTrue,
            reason: title,
          );
        }
      }
    },
  );

  test('a declaration alone cannot earn the managed USDA label', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    const egg = '76f87fa5-9cea-488c-87aa-6bdd7694595b';
    const source = 'USDA National Nutrient Database, Standard Reference 28';
    const reference = 'USDA SR28, NDB No. 01123';
    String? label({
      String id = egg,
      String? declared = source,
      String? record = reference,
      String basis = '100',
    }) => Ingredient.fromJson({
      'id': id,
      'name': 'Egg (whole, raw, without shell)',
      'category': 'Eggs',
      'created_at': today.toIso8601String(),
      'nutrition_value': {
        'id': '87d40a5f-b2ba-4429-81fa-6ddd995fb4a2',
        'ingredient_id': id,
        'calories': '143',
        'protein_g': '12.56',
        'carbs_g': '0.72',
        'fat_g': '9.51',
        'portion_g': basis,
        'source_name': declared,
        'source_reference': record,
      },
    }).description(ru);
    expect(label(), 'USDA SR28 · 143 ккал / 100 г');
    expect(label(id: 'another-ingredient'), 'Eggs');
    expect(label(record: null), 'Eggs');
    expect(label(declared: 'Private label'), 'Eggs');
    expect(label(record: 'USDA SR28, NDB No. 09037'), 'Eggs');
    expect(label(basis: '50'), 'Eggs');
  });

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
