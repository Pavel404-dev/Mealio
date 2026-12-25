import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../../core/widgets/content_skeleton.dart';
import '../../home/presentation/collection_page.dart';
import '../../home/presentation/day_preferences.dart';
import '../../home/presentation/day_shortcuts.dart';
import '../../home/presentation/day_style.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../food_log/presentation/food_log_day_provider.dart';
import '../../recipes/data/recipe_repository.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../data/meal_plan_recipe_titles.dart';
import '../data/saved_meal_plan_repository.dart';
import '../domain/meal_plan_nutrition.dart';
import '../domain/meal_plan_preview.dart';
import '../domain/saved_meal_plan.dart';
import 'meal_plan_result_widgets.dart';
import 'meal_replacement_preview_dialog.dart';
import 'plan_shopping_list_screen.dart' show invalidatePlanShoppingList;

final _savedPlansProvider = FutureProvider.autoDispose
    .family<List<SavedMealPlan>, int>((ref, lifetime) {
      final token = CancelToken();
      ref.onDispose(token.cancel);
      return ref
          .watch(savedMealPlanRepositoryProvider)
          .list(lifetime: lifetime, cancelToken: token);
    }, retry: (_, _) => null);

typedef _PlanDetail = ({
  SavedMealPlan plan,
  Map<DateTime, MealPlanNutrition> nutrition,
  Map<String, String> titles,
});

final _savedPlanProvider = FutureProvider.autoDispose
    .family<_PlanDetail, ({String id, int lifetime})>((ref, input) async {
      final plans = ref.watch(savedMealPlanRepositoryProvider);
      final recipes = ref.watch(recipeRepositoryProvider);
      final token = CancelToken();
      ref.onDispose(token.cancel);
      final plan = await plans.get(
        includeFoodLog: true,
        id: input.id,
        lifetime: input.lifetime,
        cancelToken: token,
      );
      final nutrition =
          plan.dailyNutrition ??
          await plans.dailyNutrition(
            id: input.id,
            lifetime: input.lifetime,
            cancelToken: token,
          );
      final titles = await loadMealPlanRecipeTitles(
        repository: recipes,
        recipeIds: plan.meals.map((meal) => meal.recipeId),
        lifetime: input.lifetime,
        cancelToken: token,
      );
      return (plan: plan, nutrition: nutrition, titles: titles);
    }, retry: (_, _) => null);

class SavedMealPlansScreen extends ConsumerWidget {
  const SavedMealPlansScreen({
    super.key,
    this.planId,
    this.forShopping = false,
  });

  final String? planId;
  final bool forShopping;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final lifetime = ref.watch(secureStorageServiceProvider).sessionLifetime;
    if (auth.isLoading || auth.asData?.value.isAuthenticated != true) {
      return const SizedBox.shrink();
    }
    final id = planId;
    final l10n = context.l10n;
    return Scaffold(
      key: Key(
        forShopping
            ? 'shopping-plan-picker-screen'
            : id == null
            ? 'saved-meal-plans-screen'
            : 'saved-meal-plan-screen',
      ),
      appBar: collectionBar(
        context,
        forShopping
            ? l10n.shoppingList
            : id == null
            ? l10n.mealPlanSavedPlans
            : l10n.mealPlanSavedPlan,
        actions: [
          if (id != null)
            Semantics(
              identifier: 'meal-plan-open-shopping',
              child: IconButton(
                key: const Key('meal-plan-open-shopping'),
                tooltip: l10n.shoppingList,
                onPressed: () => context.push(
                  '/meal-plan/saved/${Uri.encodeComponent(id)}/shopping-list',
                ),
                icon: const Icon(Icons.shopping_basket_outlined),
              ),
            ),
          if (forShopping)
            IconButton(
              tooltip: l10n.shoppingListRefresh,
              icon: const Icon(Icons.refresh),
              onPressed: () => ref.invalidate(_savedPlansProvider(lifetime)),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: id == null
                ? _planList(context, ref, lifetime)
                : _planDetail(context, ref, id, lifetime),
          ),
        ),
      ),
    );
  }

  Widget _planList(BuildContext context, WidgetRef ref, int lifetime) {
    final request = _savedPlansProvider(lifetime);
    return _content(
      context,
      ref.watch(request),
      onRetry: () => ref.invalidate(request),
      content: (plans) {
        if (plans.isEmpty) {
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              CollectionEmpty(
                art: forShopping ? DayShortcut.shopping : DayShortcut.plans,
                title: forShopping
                    ? context.l10n.shoppingListNoPlans
                    : context.l10n.mealPlanSavedEmpty,
                action: FilledButton(
                  onPressed: () async {
                    await context.push('/meal-plan');
                    if (context.mounted &&
                        ref
                            .read(secureStorageServiceProvider)
                            .ownsSession(lifetime)) {
                      ref.invalidate(request);
                    }
                  },
                  child: Text(context.l10n.shoppingListCreatePlan),
                ),
              ),
            ],
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          itemCount: plans.length + (forShopping ? 1 : 0),
          itemBuilder: (context, index) {
            if (forShopping && index == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TarelinoPanel(
                  radius: 23,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        const ToolArt(DayShortcut.shopping, size: 56),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            context.l10n.shoppingListChoosePlan,
                            style: dayType(18),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }
            final plan = plans[index - (forShopping ? 1 : 0)];
            return Arrive(
              key: ValueKey(plan.id),
              delay: index.clamp(0, 3) * 35,
              child: PressFeedback(
                depth: .017,
                child: Semantics(
                  identifier: 'saved-meal-plan-item-${plan.id}',
                  child: Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 9,
                      ),
                      leading: MediaQuery.textScalerOf(context).scale(16) > 23
                          ? null
                          : const ToolArt(
                              DayShortcut.plans,
                              size: 51,
                              badge: true,
                            ),
                      title: Text(
                        plan.title,
                        style: dayType(17, weight: FontWeight.w700),
                      ),
                      subtitle: Text(_dateRange(context, plan)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => context.push(
                        '/meal-plan/saved/${Uri.encodeComponent(plan.id)}${forShopping ? '/shopping-list' : ''}',
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _planDetail(
    BuildContext context,
    WidgetRef ref,
    String id,
    int lifetime,
  ) {
    final request = _savedPlanProvider((id: id, lifetime: lifetime));
    return _content(
      context,
      ref.watch(request),
      onRetry: () => ref.invalidate(request),
      content: (detail) => _SavedPlanDetailView(
        key: ValueKey((id, lifetime)),
        detail: detail,
        lifetime: lifetime,
        onReplacement: (outcome) {
          if (!ref.read(secureStorageServiceProvider).ownsSession(lifetime)) {
            return;
          }
          ref.invalidate(request);
          invalidatePlanShoppingList(ref, planId: id, lifetime: lifetime);
          if (outcome == MealReplacementOutcome.confirmed) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(context.l10n.mealPlanReplacementSaved)),
            );
          }
        },
      ),
    );
  }

  Widget _content<T>(
    BuildContext context,
    AsyncValue<T> value, {
    required VoidCallback onRetry,
    required Widget Function(T) content,
  }) => value.when(
    skipLoadingOnRefresh: false,
    data: content,
    loading: () => ContentSkeleton(
      planId == null ? SkeletonLayout.plans : SkeletonLayout.planDetail,
    ),
    error: (error, _) => Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(savedPlanFailureMessage(context, error)),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: onRetry, child: Text(context.l10n.retry)),
        ],
      ),
    ),
  );
}

class _SavedPlanDetailView extends ConsumerStatefulWidget {
  const _SavedPlanDetailView({
    super.key,
    required this.detail,
    required this.lifetime,
    required this.onReplacement,
  });

  final _PlanDetail detail;
  final int lifetime;
  final ValueChanged<MealReplacementOutcome> onReplacement;

  @override
  ConsumerState<_SavedPlanDetailView> createState() => _SavedPlanDetailState();
}

class _SavedPlanDetailState extends ConsumerState<_SavedPlanDetailView> {
  final _logged = <String>{};
  final _actual = <DateTime, MealPlanNutrition>{};
  CancelToken? _saving;
  String? _pendingId;

  _PlanDetail get detail => widget.detail;

  @override
  void dispose() {
    _saving?.cancel();
    super.dispose();
  }

  FoodLogDayRequest _day(DateTime date) =>
      (date: DateUtils.dateOnly(date), lifetime: widget.lifetime);

  Future<void> _markEaten(PlannedMeal meal) async {
    final storage = ref.read(secureStorageServiceProvider);
    final lifetime = widget.lifetime;
    final id = meal.id;
    if (id == null ||
        _saving != null ||
        _logged.contains(id) ||
        meal.foodLogEntryId != null ||
        !storage.ownsSession(lifetime)) {
      return;
    }
    final token = CancelToken();
    setState(() {
      _saving = token;
      _pendingId = id;
    });
    try {
      final now = DateTime.now();
      final date = meal.date;
      final totals = await ref
          .read(savedMealPlanRepositoryProvider)
          .markEaten(
            planId: detail.plan.id,
            meal: meal,
            consumedAt: DateUtils.isSameDay(now, date)
                ? now
                : DateTime(
                    date.year,
                    date.month,
                    date.day,
                    now.hour,
                    now.minute,
                  ),
            lifetime: lifetime,
            cancelToken: token,
          );
      if (!mounted || !storage.ownsSession(lifetime)) return;
      setState(() {
        _logged.add(id);
        _actual[date] = totals;
      });
      ref.invalidate(foodLogDayProvider(_day(date)));
    } catch (error) {
      if (!mounted || !storage.ownsSession(lifetime)) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(savedPlanFailureMessage(context, error))),
      );
      if (error == SavedMealPlanFailure.mealChanged ||
          error == SavedMealPlanFailure.unavailable) {
        ref.invalidate(
          _savedPlanProvider((id: detail.plan.id, lifetime: lifetime)),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = null;
          _pendingId = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final days = <DateTime, List<PlannedMeal>>{};
    for (final meal in detail.plan.meals) {
      (days[meal.date] ??= []).add(meal);
    }
    for (final meals in days.values) {
      meals.sort((a, b) => compareMealSlots(a.mealType, b.mealType));
    }
    final dates = days.keys.toList()..sort();
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        Text(detail.plan.title, style: theme.textTheme.headlineSmall),
        if (dates.isEmpty) ...[
          const SizedBox(height: 16),
          Text(l10n.mealPlanSavedNoMeals),
        ],
        for (final date in dates) ...[
          const SizedBox(height: 24),
          Semantics(
            header: true,
            identifier:
                'saved-meal-plan-day-${date.toIso8601String().split('T').first}',
            child: Text(
              MaterialLocalizations.of(context).formatFullDate(date),
              style: theme.textTheme.titleMedium,
            ),
          ),
          if (detail.nutrition[date] case final totals?) ...[
            const SizedBox(height: 8),
            MealPlanNutritionCard(
              nutrition: totals,
              title: l10n.mealPlanPlannedTotals,
            ),
          ],
          if (_actual.containsKey(date) ||
              days[date]!.any((meal) => meal.foodLogEntryId != null)) ...[
            const SizedBox(height: 8),
            _LoggedDay(request: _day(date), actual: _actual[date]),
          ],
          for (final meal in days[date]!) ...[
            const SizedBox(height: 8),
            _mealCard(context, meal, today),
          ],
        ],
      ],
    );
  }

  Widget _mealCard(BuildContext context, PlannedMeal meal, DateTime today) {
    final l10n = context.l10n;
    final logged = meal.foodLogEntryId != null || _logged.contains(meal.id);
    // Plan dates are UTC calendar labels. Compare their components with
    // the local diary date, without shifting the label through a time zone.
    final localDate = DateUtils.dateOnly(meal.date);
    final canLog = meal.id != null && !localDate.isAfter(DateTime.now());
    final canPreview =
        !logged &&
        meal.id != null &&
        meal.date.isAfter(today) &&
        MealPlanSlot.values.any((slot) => slot.name == meal.mealType);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            title: Text(mealPlanSlotLabel(context, meal.mealType)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(detail.titles[meal.recipeId] ?? l10n.mealPlanOpenRecipe),
                if (meal.servings case final servings?)
                  Text(
                    l10n.mealPlanPortions(
                      formatRecipeNumber(context, servings),
                    ),
                  ),
                if (meal.nutrition case final nutrition?)
                  MealPlanItemNutrition(nutrition: nutrition),
              ],
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () =>
                context.push('/recipes/${Uri.encodeComponent(meal.recipeId)}'),
          ),
          if (logged || canLog)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Semantics(
                identifier: 'meal-plan-eaten-${meal.id}',
                liveRegion: true,
                child: TextButton.icon(
                  key: Key('meal-plan-eaten-${meal.id}'),
                  style: logged
                      ? TextButton.styleFrom(
                          disabledForegroundColor: Theme.of(
                            context,
                          ).colorScheme.primary,
                        )
                      : null,
                  onPressed: logged || _saving != null
                      ? null
                      : () => _markEaten(meal),
                  icon: _pendingId == meal.id
                      ? const PendingDots(size: 18)
                      : Icon(
                          logged
                              ? Icons.check_circle
                              : Icons.check_circle_outline,
                        ),
                  label: Text(
                    logged ? l10n.mealPlanLogged : l10n.mealPlanMarkEaten,
                  ),
                ),
              ),
            ),
          if (canPreview)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Semantics(
                identifier:
                    'meal-plan-replacement-${meal.date.toIso8601String().split('T').first}-${meal.mealType}',
                child: TextButton.icon(
                  onPressed: _saving != null
                      ? null
                      : () async {
                          final outcome =
                              await showDialog<MealReplacementOutcome>(
                                context: context,
                                barrierDismissible: false,
                                builder: (_) => MealReplacementPreviewDialog(
                                  planId: detail.plan.id,
                                  meal: meal,
                                  lifetime: widget.lifetime,
                                ),
                              );
                          if (context.mounted && outcome != null) {
                            widget.onReplacement(outcome);
                          }
                        },
                  icon: const Icon(Icons.swap_horiz_rounded),
                  label: Text(l10n.mealPlanPreviewReplacement),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// Reopening a plan reads current actuals, including manual diary edits.
class _LoggedDay extends ConsumerWidget {
  const _LoggedDay({required this.request, required this.actual});

  final FoodLogDayRequest request;
  final MealPlanNutrition? actual;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    Widget totals(MealPlanNutrition nutrition) => Semantics(
      liveRegion: true,
      child: MealPlanNutritionCard(
        nutrition: nutrition,
        title: context.l10n.foodLogDayTotals,
        color: Color.lerp(colors.surface, colors.primaryContainer, 0.2),
      ),
    );
    if (actual case final saved?) return totals(saved);

    final provider = foodLogDayProvider(request);
    return ref
        .watch(provider)
        .when(
          data: (day) => totals(day.nutrition),
          loading: () => const LinearProgressIndicator(),
          error: (_, _) => TextButton.icon(
            onPressed: () => ref.invalidate(provider),
            icon: const Icon(Icons.refresh),
            label: Text(context.l10n.foodLogRefresh),
          ),
        );
  }
}

String _dateRange(BuildContext context, SavedMealPlan plan) {
  final dates = MaterialLocalizations.of(context);
  final start = dates.formatShortDate(plan.startDate);
  final end = plan.endDate;
  return end == null || end == plan.startDate
      ? start
      : '$start – ${dates.formatShortDate(end)}';
}
