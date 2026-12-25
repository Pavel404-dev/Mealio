/// Optional V2 metadata. Never pass a raw reason or response body to a view.
enum SuggestionReason {
  noRecipes,
  allergens,
  excluded,
  diet,
  invalidParameters;

  static SuggestionReason? parse(List<String>? values) => switch (values) {
    ['no_eligible_recipes'] => noRecipes,
    ['insufficient_allergen_coverage'] => allergens,
    ['excluded_ingredients'] => excluded,
    ['diet_mismatch'] => diet,
    ['invalid_parameters'] => invalidParameters,
    _ => null,
  };
}
