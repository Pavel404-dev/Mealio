import 'dart:math';

import 'package:dio/dio.dart';

import '../../recipes/data/recipe_repository.dart';
import '../../recipes/domain/recipe_failure.dart';

Future<Map<String, String>> loadMealPlanRecipeTitles({
  required RecipeRepository repository,
  required Iterable<String> recipeIds,
  required int lifetime,
  required CancelToken cancelToken,
}) async {
  final ids = recipeIds.toSet().toList();
  final titles = <String, String>{};
  for (var start = 0; start < ids.length; start += 4) {
    final batch = ids.sublist(start, min(start + 4, ids.length));
    final entries = await Future.wait(
      batch.map((id) async {
        try {
          final recipe = await repository.getRecipe(
            recipeId: id,
            lifetime: lifetime,
            cancelToken: cancelToken,
          );
          return MapEntry(recipe.id, recipe.title);
        } on RecipeFailure {
          return null;
        }
      }),
    );
    titles.addEntries(entries.whereType<MapEntry<String, String>>());
  }
  return Map.unmodifiable(titles);
}
