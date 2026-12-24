import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../core/widgets/content_skeleton.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../meal_plan/presentation/meal_plan_result_widgets.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../domain/food_log.dart';
import 'food_log_day_provider.dart';
import 'food_log_editor.dart';
import 'food_log_actions.dart';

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
  FoodLogDayRequest get _request => (date: _date, lifetime: widget.lifetime);

  Future<void> _pickDate() async {
    final date = await pickFoodLogDate(context, _date);
    if (mounted &&
        ref.read(secureStorageServiceProvider).ownsSession(widget.lifetime) &&
        date != null) {
      setState(() => _date = date);
    }
  }

  @override
  Widget build(BuildContext context) => FoodLogActions(
    request: _request,
    onChanged: (date) => setState(() => _date = date),
    builder: _body,
  );

  Widget _body(BuildContext context, FoodLogControls actions) {
    final provider = foodLogDayProvider(_request);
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
            onPressed: actions.busy || day.isLoading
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
                    onPressed: actions.busy ? null : _pickDate,
                    icon: const Icon(Icons.calendar_today_outlined),
                    label: Text(
                      MaterialLocalizations.of(context).formatFullDate(_date),
                    ),
                  ),
                  FilledButton.icon(
                    key: const Key('food-log-add'),
                    onPressed: actions.busy ? null : actions.addRecipe,
                    icon: const Icon(Icons.add),
                    label: Text(l10n.foodLogChooseRecipe),
                  ),
                  OutlinedButton.icon(
                    key: const Key('food-log-add-ingredient'),
                    onPressed: actions.busy ? null : actions.addIngredient,
                    icon: const Icon(Icons.add),
                    label: Text(l10n.foodLogAddIngredient),
                  ),
                  OutlinedButton.icon(
                    key: const Key('food-log-add-meal'),
                    onPressed: actions.busy ? null : actions.composeMeal,
                    icon: const Icon(Icons.restaurant_outlined),
                    label: Text(l10n.foodLogComposeMeal),
                  ),
                  const SizedBox(height: 12),
                  day.when(
                    skipLoadingOnRefresh: false,
                    skipLoadingOnReload: false,
                    loading: () => const ContentSkeleton(SkeletonLayout.diary),
                    error: (error, _) => Column(
                      children: [
                        Text(
                          (error is FoodLogFailure
                                  ? error
                                  : FoodLogFailure.unexpected)
                              .localized(l10n),
                        ),
                        TextButton(
                          onPressed: actions.busy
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
                title: Text(entry.displayTitle(context.l10n)),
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
                onTap: actions.busy ? null : () => actions.edit(entry),
                trailing: IconButton(
                  key: Key('food-log-delete-${entry.id}'),
                  tooltip: l10n.foodLogDeleteTitle,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: actions.busy ? null : () => actions.delete(entry),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
