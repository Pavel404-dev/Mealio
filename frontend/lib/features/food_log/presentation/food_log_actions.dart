import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../pantry/domain/pantry_item.dart';
import '../../pantry/presentation/pantry_catalog.dart';
import '../../recipes/domain/recipe.dart';
import '../../starter/presentation/starter_labels.dart';
import '../data/food_log_repository.dart';
import '../domain/food_log.dart';
import 'food_log_day_provider.dart';
import 'food_log_editor.dart';
import 'food_log_ingredient_picker.dart';
import 'food_log_meal_editor.dart';

extension DiaryTitle on FoodLogEntry {
  String displayTitle(AppLocalizations l) {
    final product = ingredientId;
    if (source != FoodLogSource.ingredient || product == null) return title;
    return starterIngredientName(l, product) ?? title;
  }
}

/// The compact diary and the Today dashboard use the same editors and
/// cancellation, session ownership and duplicate-submission guards.
class FoodLogActions extends ConsumerStatefulWidget {
  const FoodLogActions({
    super.key,
    required this.request,
    required this.onChanged,
    required this.builder,
  });

  final FoodLogDayRequest request;
  final ValueChanged<DateTime> onChanged;
  final Widget Function(BuildContext, FoodLogControls) builder;

  @override
  ConsumerState<FoodLogActions> createState() => _FoodLogActionsState();
}

typedef FoodLogControls = ({
  bool busy,
  VoidCallback addRecipe,
  VoidCallback addIngredient,
  ValueChanged<String> searchIngredient,
  VoidCallback composeMeal,
  ValueChanged<FoodLogEntry> edit,
  ValueChanged<FoodLogEntry> delete,
});

class _FoodLogActionsState extends ConsumerState<FoodLogActions> {
  bool _busy = false;
  CancelToken? _deleting;

  FoodLogDayRequest get _request => widget.request;
  DateTime get _date => _request.date;
  bool get _ownsSession =>
      ref.read(secureStorageServiceProvider).ownsSession(_request.lifetime);

  @override
  void dispose() {
    _deleting?.cancel();
    super.dispose();
  }

  Future<void> _withAction(Future<void> Function() action) async {
    if (_busy || !_ownsSession) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  DateTime _defaultConsumedAt() {
    final now = DateTime.now();
    return DateTime(_date.year, _date.month, _date.day, now.hour, now.minute);
  }

  Future<void> _addRecipe() => _withAction(() async {
    final recipe = await context.push<Recipe>(
      '/food-log/select-recipe',
      extra: true,
    );
    if (!mounted || !_ownsSession || recipe == null) return;
    await _edit(
      FoodLogEditor(
        title: recipe.title,
        recipeId: recipe.id,
        initialTime: _defaultConsumedAt(),
        lifetime: _request.lifetime,
      ),
    );
  });

  Future<void> _addIngredient([String query = '']) => _withAction(() async {
    final ingredient = await context.push<Ingredient>(
      '/food-log/select-ingredient',
      extra: query.isEmpty ? true : IngredientSearchIntent(query),
    );
    if (!mounted || !_ownsSession || ingredient == null) return;
    await _edit(
      FoodLogEditor(
        title: ingredient.displayName(context.l10n),
        ingredientId: ingredient.id,
        initialTime: _defaultConsumedAt(),
        lifetime: _request.lifetime,
      ),
    );
  });

  Future<void> _composeMeal([FoodLogEntry? entry]) => _withAction(() async {
    final changedAt = await context.push<DateTime>(
      '/food-log/meal',
      extra: FoodLogMealEditorArgs(
        initialTime: entry?.consumedAt ?? _defaultConsumedAt(),
        lifetime: _request.lifetime,
        entry: entry,
      ),
    );
    _refreshEditedDay(changedAt);
  });

  Future<void> _openEntry(FoodLogEntry entry) {
    if (entry.isMeal) return _composeMeal(entry);
    return _withAction(
      () => _edit(
        FoodLogEditor(
          title: entry.displayTitle(context.l10n),
          entry: entry,
          initialTime: entry.consumedAt,
          lifetime: _request.lifetime,
        ),
      ),
    );
  }

  Future<void> _edit(FoodLogEditor editor) async {
    final changedAt = await showDialog<DateTime>(
      context: context,
      barrierDismissible: false,
      builder: (context) => editor,
    );
    _refreshEditedDay(changedAt);
  }

  void _refreshEditedDay(DateTime? changedAt) {
    if (!mounted || !_ownsSession) return;

    ref.invalidate(foodLogDayProvider(_request));
    if (changedAt != null) {
      final next = DateUtils.dateOnly(changedAt);
      if (next != _date) {
        ref.invalidate(
          foodLogDayProvider((date: next, lifetime: _request.lifetime)),
        );
      }
      widget.onChanged(next);
    }
  }

  Future<void> _delete(FoodLogEntry entry) => _withAction(() async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.foodLogDeleteTitle),
        content: Text(entry.displayTitle(l10n)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('food-log-confirm-delete'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (!mounted || !_ownsSession || confirmed != true) return;

    final token = _deleting = CancelToken();
    try {
      await ref
          .read(foodLogRepositoryProvider)
          .delete(entry.id, lifetime: _request.lifetime, cancelToken: token);
    } on FoodLogFailure catch (failure) {
      if (mounted && _ownsSession && failure != FoodLogFailure.unavailable) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(failure.localized(context.l10n))),
        );
      }
    } on SessionSuperseded {
      return;
    } on DioException catch (error) {
      if (error.type != DioExceptionType.cancel) rethrow;
    } finally {
      _deleting = null;
      if (mounted && _ownsSession) {
        ref.invalidate(foodLogDayProvider(_request));
        widget.onChanged(_date);
      }
    }
  });

  @override
  Widget build(BuildContext context) => widget.builder(context, (
    busy: _busy,
    addRecipe: _addRecipe,
    addIngredient: _addIngredient,
    searchIngredient: _addIngredient,
    composeMeal: () => _composeMeal(),
    edit: _openEntry,
    delete: _delete,
  ));
}
