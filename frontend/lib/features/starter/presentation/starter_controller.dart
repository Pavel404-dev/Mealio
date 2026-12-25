import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../core/network/idempotency_key.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../food_log/data/food_log_repository.dart';
import '../../food_log/domain/food_log.dart';
import '../../recipes/data/recipe_repository.dart';
import '../../recipes/domain/recipe_failure.dart';
import '../domain/starter_batch.dart';

typedef _MealAttempt = ({
  String key,
  DateTime time,
  String title,
  SavedStarter? recipe,
  int halves,
  List<FoodLogIngredientAmount> ingredients,
});

/// One template, one visit and one login. Preview and saving are independent
/// of the optional toast diary action at the end of cooking.
class StarterController extends ChangeNotifier {
  StarterController({
    required this.owner,
    required this.storage,
    required this.recipes,
    required this.onRecipesChanged,
    this.batch = const ToastBatch(),
    this.diary,
    this.onDayChanged,
  }) : lifetime = storage.sessionLifetime;

  final String owner;
  final int lifetime;
  final SecureStorageService storage;
  final RecipeRepository recipes;
  final FoodLogRepository? diary;
  final VoidCallback onRecipesChanged;
  final ValueChanged<DateTime>? onDayChanged;

  StarterBatch batch;
  StarterPreview? preview;
  SavedStarter? _saved;
  String? get savedId => _saved?.id;
  int eatenHalves = 2;
  bool logged = false;
  bool recipeChanged = false;
  RecipeFailure? previewFailure;
  RecipeFailure? saveFailure;
  FoodLogFailure? logFailure;

  CancelToken? _reading, _saving, _logging;
  _MealAttempt? _pending;
  bool _disposed = false;

  bool get current => !_disposed && storage.ownsSession(lifetime);
  bool get reading => _reading != null;
  bool get saving => _saving != null;
  bool get logging => _logging != null;
  bool get writing => saving || logging;
  bool get unconfirmed => _pending != null && !logging && !logged;
  bool get canEdit => current && !writing && _pending == null;
  bool get asRecipe =>
      _pending == null ? _saved != null : _pending!.recipe != null;

  bool _owns(CancelToken token) => current && !token.isCancelled;

  bool _matchesMeal(FoodLogEntry entry, _MealAttempt attempt) {
    final grams = {
      for (final food in attempt.ingredients)
        food.ingredientId: double.parse(food.quantityG),
    };
    return entry.isMeal &&
        entry.title == attempt.title &&
        entry.ingredients.length == grams.length &&
        entry.ingredients.every((item) => grams[item.id] == item.quantityG);
  }

  /// A confirmed weight edit also updates the local cooking instructions,
  /// including if the server is offline. Never show an older calculation.
  Future<void> calculate(StarterBatch next) async {
    if (!canEdit || next.template != batch.template) return;
    _reading?.cancel();
    final token = _reading = CancelToken();
    batch = next;
    eatenHalves = eatenHalves.clamp(1, next.servings * 2);
    preview = null;
    _saved = null;
    recipeChanged = false;
    previewFailure = null;
    saveFailure = null;
    logFailure = null;
    notifyListeners();
    try {
      final result = await recipes.previewStarter(
        batch: next,
        lifetime: lifetime,
        cancelToken: token,
      );
      if (!_owns(token)) return;
      preview = result;
      _saved = result.saved;
    } catch (error) {
      if (_owns(token)) previewFailure = _failure(error);
    } finally {
      if (_owns(token)) {
        _reading = null;
        notifyListeners();
      }
    }
  }

  RecipeFailure _failure(Object error) => error is RecipeFailure
      ? error
      : const RecipeFailure(RecipeFailureType.unexpected);

  Future<void> save(String title, List<String> steps) async {
    final calculation = preview;
    if (!current || writing || calculation == null || savedId != null) return;
    final token = _saving = CancelToken();
    saveFailure = null;
    notifyListeners();
    try {
      final saved = await recipes.saveStarter(
        preview: calculation,
        title: title,
        steps: steps,
        owner: owner,
        lifetime: lifetime,
        cancelToken: token,
      );
      if (_owns(token)) _saved = (id: saved.id, updatedAt: saved.updatedAt);
    } catch (error) {
      if (_owns(token)) saveFailure = _failure(error);
    } finally {
      if (_owns(token)) {
        _saving = null;
        // A dropped response can still mean the server committed.
        onRecipesChanged();
        notifyListeners();
      }
    }
  }

  void adjustEaten(int delta) {
    if (!canEdit || preview == null) return;
    eatenHalves = (eatenHalves + delta).clamp(1, batch.servings * 2);
    logFailure = null;
    notifyListeners();
  }

  Future<void> log(String title) async {
    final diary = this.diary;
    if (batch is! ToastBatch || diary == null) return;
    final calculation = preview;
    if (!current || writing || logged || recipeChanged || calculation == null) {
      return;
    }
    // Keep the entire request stable across a lost response, language change,
    // midnight or a trip back to the last cooking step.
    final retry = _pending != null;
    final attempt = _pending ??= (
      key: newIdempotencyKey(),
      time: DateTime.now(),
      title: title,
      recipe: _saved,
      halves: eatenHalves,
      ingredients: calculation.meal(eatenHalves),
    );
    final token = _logging = CancelToken();
    logFailure = null;
    notifyListeners();
    try {
      final recipe = attempt.recipe;
      final entry = recipe == null
          ? await diary.addMeal(
              requestId: attempt.key,
              title: attempt.title,
              consumedAt: attempt.time,
              ingredients: attempt.ingredients,
              lifetime: lifetime,
              cancelToken: token,
            )
          : await diary.addRecipe(
              requestId: attempt.key,
              recipeId: recipe.id,
              expectedUpdatedAt: recipe.updatedAt,
              consumedAt: attempt.time,
              servings: (attempt.halves / 2).toStringAsFixed(
                attempt.halves.isOdd ? 1 : 0,
              ),
              lifetime: lifetime,
              cancelToken: token,
            );
      if (!_owns(token)) return;
      final nutrition = calculation.nutrition(
        attempt.halves,
        asRecipe: recipe != null,
      );
      if (!entry.consumedAt.isAtSameMomentAs(attempt.time) ||
          !StarterPreview.sameNutrition(entry.nutrition, nutrition) ||
          (recipe == null && !_matchesMeal(entry, attempt)) ||
          (recipe != null && entry.servings != attempt.halves / 2)) {
        throw FoodLogFailure.unexpected;
      }
      logged = true;
    } catch (error) {
      if (!_owns(token)) return;
      logFailure = error is FoodLogFailure ? error : FoodLogFailure.unexpected;
      // A later throttle cannot establish whether the first write committed.
      if (!retry &&
          logFailure != FoodLogFailure.connection &&
          logFailure != FoodLogFailure.unexpected &&
          logFailure != FoodLogFailure.conflict) {
        _pending = null;
        if (attempt.recipe != null &&
            logFailure == FoodLogFailure.unavailable) {
          recipeChanged = true;
          _saved = null;
          preview = null;
          onRecipesChanged();
        }
      }
    } finally {
      if (_owns(token)) {
        _logging = null;
        onDayChanged?.call(attempt.time);
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _reading?.cancel();
    _saving?.cancel();
    _logging?.cancel();
    super.dispose();
  }
}
