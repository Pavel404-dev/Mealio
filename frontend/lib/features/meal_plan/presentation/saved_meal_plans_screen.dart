import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../recipes/data/recipe_repository.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../data/meal_plan_recipe_titles.dart';
import '../data/saved_meal_plan_repository.dart';
import '../domain/meal_plan_nutrition.dart';
import '../domain/saved_meal_plan.dart';
import 'meal_plan_result_widgets.dart';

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
  const SavedMealPlansScreen({super.key, this.planId});

  final String? planId;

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
        id == null ? 'saved-meal-plans-screen' : 'saved-meal-plan-screen',
      ),
      appBar: AppBar(
        title: Text(
          id == null ? l10n.mealPlanSavedPlans : l10n.mealPlanSavedPlan,
        ),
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
          return Text(context.l10n.mealPlanSavedEmpty);
        }
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          itemCount: plans.length,
          itemBuilder: (context, index) {
            final plan = plans[index];
            return Semantics(
              identifier: 'saved-meal-plan-item-${plan.id}',
              child: Card(
                child: ListTile(
                  title: Text(plan.title),
                  subtitle: Text(_dateRange(context, plan)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push(
                    '/meal-plan/saved/${Uri.encodeComponent(plan.id)}',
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
      content: (detail) => _SavedPlanDetailView(detail: detail),
    );
  }

  Widget _content<T>(
    BuildContext context,
    AsyncValue<T> value, {
    required VoidCallback onRetry,
    required Widget Function(T) content,
  }) => value.when(
    data: content,
    loading: () => const CircularProgressIndicator(),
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

class _SavedPlanDetailView extends StatelessWidget {
  const _SavedPlanDetailView({required this.detail});

  final _PlanDetail detail;

  @override
  Widget build(BuildContext context) {
    final days = <DateTime, List<PlannedMeal>>{};
    for (final meal in detail.plan.meals) {
      (days[meal.date] ??= []).add(meal);
    }
    final dates = days.keys.toList()..sort();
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
          const SizedBox(height: 8),
          if (detail.nutrition[date] case final totals?)
            MealPlanNutritionCard(nutrition: totals),
          for (final meal in days[date]!)
            Card(
              child: ListTile(
                title: Text(mealPlanSlotLabel(context, meal.mealType)),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      detail.titles[meal.recipeId] ?? l10n.mealPlanOpenRecipe,
                    ),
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
                onTap: () => context.push(
                  '/recipes/${Uri.encodeComponent(meal.recipeId)}',
                ),
              ),
            ),
        ],
      ],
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
