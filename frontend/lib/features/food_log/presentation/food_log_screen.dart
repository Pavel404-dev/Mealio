import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../meal_plan/presentation/meal_plan_result_widgets.dart';
import '../../pantry/domain/pantry_item.dart';
import '../../recipes/domain/recipe.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../data/food_log_repository.dart';
import '../domain/food_log.dart';
import 'food_log_editor.dart';
import 'food_log_meal_editor.dart';

typedef _DayRequest = ({DateTime date, int lifetime});

final _dayProvider = FutureProvider.autoDispose.family<FoodLogDay, _DayRequest>(
  (ref, request) {
    final token = CancelToken();
    ref.onDispose(token.cancel);
    return ref
        .watch(foodLogRepositoryProvider)
        .loadDay(request.date, lifetime: request.lifetime, cancelToken: token);
  },
);

class FoodLogScreen extends ConsumerWidget {
  const FoodLogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    if (auth.isLoading || auth.asData?.value.isAuthenticated != true) {
      return const SizedBox.shrink();
    }
    final lifetime = ref.watch(secureStorageServiceProvider).sessionLifetime;
    return _FoodLogView(key: ValueKey(lifetime), lifetime: lifetime);
  }
}

class _FoodLogView extends ConsumerStatefulWidget {
  const _FoodLogView({super.key, required this.lifetime});

  final int lifetime;

  @override
  ConsumerState<_FoodLogView> createState() => _FoodLogViewState();
}

class _FoodLogViewState extends ConsumerState<_FoodLogView> {
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  bool _busy = false;
  CancelToken? _deleting;

  _DayRequest get _request => (date: _date, lifetime: widget.lifetime);
  bool get _ownsSession =>
      ref.read(secureStorageServiceProvider).ownsSession(widget.lifetime);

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

  Future<void> _pickDate() => _withAction(() async {
    final date = await pickFoodLogDate(context, _date);
    if (mounted && _ownsSession && date != null) {
      setState(() => _date = date);
    }
  });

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
        lifetime: widget.lifetime,
      ),
    );
  });

  Future<void> _addIngredient() => _withAction(() async {
    final ingredient = await context.push<Ingredient>(
      '/food-log/select-ingredient',
      extra: true,
    );
    if (!mounted || !_ownsSession || ingredient == null) return;
    await _edit(
      FoodLogEditor(
        title: ingredient.name,
        ingredientId: ingredient.id,
        initialTime: _defaultConsumedAt(),
        lifetime: widget.lifetime,
      ),
    );
  });

  Future<void> _composeMeal([FoodLogEntry? entry]) => _withAction(() async {
    final changedAt = await context.push<DateTime>(
      '/food-log/meal',
      extra: FoodLogMealEditorArgs(
        initialTime: entry?.consumedAt ?? _defaultConsumedAt(),
        lifetime: widget.lifetime,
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
          title: entry.title,
          entry: entry,
          initialTime: entry.consumedAt,
          lifetime: widget.lifetime,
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

    ref.invalidate(_dayProvider(_request));
    if (changedAt != null && !DateUtils.isSameDay(changedAt, _date)) {
      setState(() => _date = DateUtils.dateOnly(changedAt));
      ref.invalidate(_dayProvider(_request));
    }
  }

  Future<void> _delete(FoodLogEntry entry) => _withAction(() async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.foodLogDeleteTitle),
        content: Text(entry.title),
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
          .delete(entry.id, lifetime: widget.lifetime, cancelToken: token);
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
      if (mounted && _ownsSession) ref.invalidate(_dayProvider(_request));
    }
  });

  @override
  Widget build(BuildContext context) {
    final provider = _dayProvider(_request);
    final day = ref.watch(provider);
    final entries = day.isLoading
        ? const <FoodLogEntry>[]
        : day.asData?.value.entries ?? [];
    final l10n = context.l10n;
    return Scaffold(
      key: const Key('food-log-screen'),
      appBar: AppBar(
        title: Text(l10n.foodLog),
        actions: [
          IconButton(
            tooltip: l10n.foodLogRefresh,
            onPressed: _busy || day.isLoading
                ? null
                : () => ref.invalidate(provider),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          itemCount: entries.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OutlinedButton.icon(
                    key: const Key('food-log-date'),
                    onPressed: _busy ? null : _pickDate,
                    icon: const Icon(Icons.calendar_today_outlined),
                    label: Text(
                      MaterialLocalizations.of(context).formatFullDate(_date),
                    ),
                  ),
                  FilledButton.icon(
                    key: const Key('food-log-add'),
                    onPressed: _busy ? null : _addRecipe,
                    icon: const Icon(Icons.add),
                    label: Text(l10n.foodLogChooseRecipe),
                  ),
                  OutlinedButton.icon(
                    key: const Key('food-log-add-ingredient'),
                    onPressed: _busy ? null : _addIngredient,
                    icon: const Icon(Icons.add),
                    label: Text(l10n.foodLogAddIngredient),
                  ),
                  OutlinedButton.icon(
                    key: const Key('food-log-add-meal'),
                    onPressed: _busy ? null : () => _composeMeal(),
                    icon: const Icon(Icons.restaurant_outlined),
                    label: Text(l10n.foodLogComposeMeal),
                  ),
                  const SizedBox(height: 12),
                  day.when(
                    skipLoadingOnRefresh: false,
                    skipLoadingOnReload: false,
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (error, _) => Column(
                      children: [
                        Text(
                          (error is FoodLogFailure
                                  ? error
                                  : FoodLogFailure.unexpected)
                              .localized(l10n),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => ref.invalidate(provider),
                          child: Text(l10n.retry),
                        ),
                      ],
                    ),
                    data: (data) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        MealPlanNutritionCard(
                          key: const Key('food-log-totals'),
                          nutrition: data.nutrition,
                          title: l10n.foodLogDayTotals,
                        ),
                        if (data.entries.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(l10n.foodLogEmpty),
                          ),
                      ],
                    ),
                  ),
                ],
              );
            }
            final entry = entries[index - 1];
            final time = TimeOfDay.fromDateTime(
              entry.consumedAt.toLocal(),
            ).format(context);
            final amount = formatRecipeNumber(context, entry.amount);
            final portion = entry.inGrams
                ? l10n.foodLogEntryGrams(amount)
                : l10n.foodLogEntryServings(amount);
            return Card(
              child: ListTile(
                key: Key('food-log-entry-${entry.id}'),
                title: Text(entry.title),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$time · $portion'),
                    Text(
                      l10n.recipeCalories(
                        formatRecipeNumber(context, entry.nutrition.calories),
                      ),
                    ),
                  ],
                ),
                onTap: _busy ? null : () => _openEntry(entry),
                trailing: IconButton(
                  key: Key('food-log-delete-${entry.id}'),
                  tooltip: l10n.foodLogDeleteTitle,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _busy ? null : () => _delete(entry),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
