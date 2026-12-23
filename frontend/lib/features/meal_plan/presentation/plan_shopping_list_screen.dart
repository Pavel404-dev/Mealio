import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../core/widgets/content_skeleton.dart';
import '../../home/presentation/collection_page.dart';
import '../../home/presentation/day_preferences.dart';
import '../../home/presentation/day_shortcuts.dart';
import '../../home/presentation/day_style.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../data/saved_meal_plan_repository.dart';
import '../domain/plan_shopping_item.dart';
import '../domain/saved_meal_plan.dart';
import 'meal_plan_result_widgets.dart';

typedef _ShoppingDetail = ({SavedMealPlan plan, List<PlanShoppingItem> items});

final _shoppingListProvider = FutureProvider.autoDispose
    .family<_ShoppingDetail, ({String id, int lifetime})>((ref, input) async {
      final repository = ref.watch(savedMealPlanRepositoryProvider);
      final token = CancelToken();
      ref.onDispose(token.cancel);
      final plan = await repository.get(
        id: input.id,
        lifetime: input.lifetime,
        cancelToken: token,
      );
      final items = await repository.shoppingList(
        planId: input.id,
        lifetime: input.lifetime,
        cancelToken: token,
      );
      return (plan: plan, items: items);
    }, retry: (_, _) => null);

void invalidatePlanShoppingList(
  WidgetRef ref, {
  required String planId,
  required int lifetime,
}) {
  ref.invalidate(_shoppingListProvider((id: planId, lifetime: lifetime)));
}

class PlanShoppingListScreen extends ConsumerWidget {
  const PlanShoppingListScreen({super.key, required this.planId});

  final String planId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final storage = ref.watch(secureStorageServiceProvider);
    if (auth.isLoading || auth.asData?.value.isAuthenticated != true) {
      return const SizedBox.shrink();
    }
    final lifetime = storage.sessionLifetime;
    final request = _shoppingListProvider((id: planId, lifetime: lifetime));
    final result = ref.watch(request);
    final l10n = context.l10n;
    return Scaffold(
      key: const Key('plan-shopping-list-screen'),
      appBar: collectionBar(
        context,
        l10n.shoppingList,
        actions: [
          Semantics(
            identifier: 'shopping-list-open-plan',
            child: IconButton(
              key: const Key('shopping-list-open-plan'),
              tooltip: l10n.shoppingListOpenPlan,
              icon: const Icon(Icons.calendar_month_outlined),
              onPressed: () async {
                await context.push(
                  '/meal-plan/saved/${Uri.encodeComponent(planId)}',
                );
                if (context.mounted && storage.ownsSession(lifetime)) {
                  ref.invalidate(request);
                }
              },
            ),
          ),
          IconButton(
            key: const Key('shopping-list-refresh'),
            tooltip: l10n.shoppingListRefresh,
            icon: const Icon(Icons.refresh),
            onPressed: result.isLoading ? null : () => ref.invalidate(request),
          ),
        ],
      ),
      body: SafeArea(
        child: result.when(
          skipLoadingOnRefresh: false,
          loading: () => const ContentSkeleton(
            SkeletonLayout.shopping,
            key: Key('shopping-list-loading'),
          ),
          error: (error, _) => Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(savedPlanFailureMessage(context, error)),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const Key('shopping-list-retry'),
                    onPressed: () => ref.invalidate(request),
                    child: Text(l10n.retry),
                  ),
                ],
              ),
            ),
          ),
          data: (detail) => RefreshIndicator(
            onRefresh: () async {
              // Errors are displayed by the AsyncValue; keep the gesture future safe.
              ref.invalidate(request);
              try {
                await ref.read(request.future);
              } catch (_) {}
            },
            child: _ShoppingList(detail: detail),
          ),
        ),
      ),
    );
  }
}

class _ShoppingList extends StatelessWidget {
  const _ShoppingList({required this.detail});

  final _ShoppingDetail detail;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final groups = <String?, List<PlanShoppingItem>>{};
    for (final item in detail.items) {
      (groups[item.category] ??= []).add(item);
    }
    final categories = groups.keys.toList()
      ..sort(
        (a, b) => a == null
            ? (b == null ? 0 : 1)
            : b == null
            ? -1
            : a.compareTo(b),
      );
    final entries = <Object>[
      for (final category in categories) ...[
        category ?? l10n.shoppingListOtherCategory,
        ...groups[category]!,
      ],
    ];
    return ListView.builder(
      key: const Key('shopping-list-items'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      itemCount: entries.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const ToolArt(DayShortcut.shopping, size: 58),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        detail.plan.title,
                        style: dayType(22, weight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                if (detail.items.isEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    l10n.shoppingListEmpty,
                    key: const Key('shopping-list-empty'),
                  ),
                ],
              ],
            ),
          );
        }
        return switch (entries[index - 1]) {
          String category => Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Semantics(
              header: true,
              child: Text(
                category,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          PlanShoppingItem item => Card(
            key: Key('shopping-ingredient-${item.ingredientId}'),
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.shoppingListRequired(
                      formatRecipeNumber(context, item.requiredGrams),
                    ),
                  ),
                  Text(
                    l10n.shoppingListPantry(
                      formatRecipeNumber(context, item.pantryGrams),
                    ),
                  ),
                  Text(
                    l10n.shoppingListMissing(
                      formatRecipeNumber(context, item.missingGrams),
                    ),
                    style: dayType(16, color: dayLeaf, weight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
          _ => const SizedBox.shrink(),
        };
      },
    );
  }
}
