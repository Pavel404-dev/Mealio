class PlanShoppingItem {
  const PlanShoppingItem._({
    required this.ingredientId,
    required this.name,
    required this.category,
    required this.requiredGrams,
    required this.pantryGrams,
    required this.missingGrams,
  });

  static List<PlanShoppingItem> parseList(Object? json) {
    if (json is! List) throw const FormatException('Invalid shopping list');
    final ids = <String>{};
    final items = <PlanShoppingItem>[];
    for (final row in json) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('Invalid shopping ingredient');
      }
      final id = _text(row['ingredient_id']);
      if (!ids.add(id)) {
        throw const FormatException('Duplicate shopping ingredient');
      }
      final rawCategory = row['ingredient_category'];
      if (rawCategory != null && rawCategory is! String) {
        throw const FormatException('Invalid ingredient category');
      }
      final category = (rawCategory as String?)?.trim();
      final required = _grams(row['required_quantity_g']);
      final pantry = _grams(row['pantry_quantity_g']);
      final missing = _grams(row['missing_quantity_g']);
      if (missing > required) {
        throw const FormatException('Invalid shopping deficit');
      }
      items.add(
        PlanShoppingItem._(
          ingredientId: id,
          name: _text(row['ingredient_name']),
          category: category == null || category.isEmpty ? null : category,
          requiredGrams: required,
          pantryGrams: pantry,
          missingGrams: missing,
        ),
      );
    }
    return List.unmodifiable(items);
  }

  final String ingredientId;
  final String name;
  final String? category;
  final double requiredGrams;
  final double pantryGrams;
  final double missingGrams;
}

String _text(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Invalid shopping text');
  }
  return value;
}

double _grams(Object? value) {
  final amount = switch (value) {
    String() => double.tryParse(value),
    num() => value.toDouble(),
    _ => null,
  };
  if (amount == null || !amount.isFinite || amount < 0) {
    throw const FormatException('Invalid shopping amount');
  }
  return amount;
}
