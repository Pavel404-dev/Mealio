class MealPlanNutrition {
  const MealPlanNutrition({
    required this.calories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
  });

  factory MealPlanNutrition.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid meal plan nutrition');
    }
    return MealPlanNutrition(
      calories: _amount(json['total_calories']),
      proteinG: _amount(json['total_protein_g']),
      carbsG: _amount(json['total_carbs_g']),
      fatG: _amount(json['total_fat_g']),
    );
  }

  final double calories;
  final double proteinG;
  final double carbsG;
  final double fatG;
}

double _amount(Object? value) {
  final parsed = switch (value) {
    String() => double.tryParse(value),
    num() => value.toDouble(),
    _ => null,
  };
  if (parsed == null || !parsed.isFinite) {
    throw const FormatException('Invalid meal plan nutrition amount');
  }
  return parsed;
}
