import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../core/widgets/content_skeleton.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../pantry/presentation/ingredient_art.dart';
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
            child: _ShoppingList(
              key: ValueKey((planId, lifetime)),
              detail: detail,
            ),
          ),
        ),
      ),
    );
  }
}

class _ShoppingList extends StatefulWidget {
  const _ShoppingList({super.key, required this.detail});
  final _ShoppingDetail detail;

  @override
  State<_ShoppingList> createState() => _ShoppingListState();
}

class _ShoppingListState extends State<_ShoppingList> {
  // A check only describes this trip. Never infer a pantry update from it.
  final _basket = <String>{};

  @override
  void didUpdateWidget(_ShoppingList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.detail.items, oldWidget.detail.items)) {
      _basket.clear();
    }
  }

  void _toggle(String id) => setState(() {
    if (!_basket.add(id)) _basket.remove(id);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final detail = widget.detail;
    final needed = detail.items.where((item) => item.missingGrams > 0).length;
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
          final compact = MediaQuery.sizeOf(context).height < 480;
          final progress = Text(
            l10n.basketProgress(_basket.length, needed),
            key: const Key('basket-progress'),
            style: dayType(16, weight: FontWeight.w700),
          );
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TarelinoPanel(
              child: Padding(
                padding: EdgeInsets.all(compact ? 11 : 17),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    Row(
                      spacing: 12,
                      children: [
                        const ExcludeSemantics(
                          child: ToolArt(DayShortcut.shopping, size: 50),
                        ),
                        Expanded(
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 16,
                            runSpacing: 4,
                            children: [
                              Text(
                                detail.plan.title,
                                style: dayType(20, weight: FontWeight.w700),
                              ),
                              if (compact && needed > 0) progress,
                            ],
                          ),
                        ),
                        if (compact && needed > 0)
                          Tooltip(
                            triggerMode: TooltipTriggerMode.tap,
                            message: l10n.basketHint,
                            child: const SizedBox.square(
                              dimension: kMinInteractiveDimension,
                              child: Icon(
                                Icons.info_outline_rounded,
                                color: dayLeaf,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (detail.items.isEmpty)
                      Text(
                        l10n.shoppingListEmpty,
                        key: const Key('shopping-list-empty'),
                      )
                    else if (needed == 0)
                      Text(
                        l10n.basketCovered,
                        style: dayType(16, color: dayLeaf),
                      )
                    else ...[
                      if (!compact) progress,
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: ExcludeSemantics(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(end: _basket.length / needed),
                            duration: motionTime(context, 260),
                            curve: settleCurve,
                            builder: (context, amount, _) =>
                                LinearProgressIndicator(
                                  value: amount,
                                  minHeight: 7,
                                  color: dayLeaf,
                                  backgroundColor: const Color(0xBFFFFFFF),
                                ),
                          ),
                        ),
                      ),
                      if (!compact)
                        Text(
                          l10n.basketHint,
                          style: dayType(13, weight: FontWeight.w400),
                        ),
                    ],
                  ],
                ),
              ),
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
          PlanShoppingItem item => _ShoppingRow(
            item: item,
            picked: _basket.contains(item.ingredientId),
            onTap: item.missingGrams > 0
                ? () => _toggle(item.ingredientId)
                : null,
          ),
          _ => const SizedBox.shrink(),
        };
      },
    );
  }
}

class _ShoppingRow extends StatelessWidget {
  const _ShoppingRow({
    required this.item,
    required this.picked,
    required this.onTap,
  });
  final PlanShoppingItem item;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ink = picked ? dayMuted : dayLeaf;
    final need = l.shoppingListRequired(
      formatRecipeNumber(context, item.requiredGrams),
    );
    final available = l.shoppingListPantry(
      formatRecipeNumber(context, item.pantryGrams),
    );
    final missing = l.shoppingListMissing(
      formatRecipeNumber(context, item.missingGrams),
    );
    final amount = onTap == null ? l.basketCovered : missing;
    final large = MediaQuery.textScalerOf(context).scale(16) > 21;
    final title = Text(
      item.name,
      style: dayType(
        17,
        weight: FontWeight.w700,
      ).copyWith(decoration: picked ? TextDecoration.lineThrough : null),
    );
    final summary = Text(
      amount,
      style: dayType(16, color: ink, weight: FontWeight.w700),
    );
    final check = onTap == null
        ? null
        : SizedBox(
            width: 44,
            child: SelectionSpark(
              selected: picked,
              color: dayLeaf,
              child: Icon(
                picked ? Icons.check_circle_rounded : Icons.circle_outlined,
                size: 29,
                color: picked ? dayLeaf : dayMuted,
              ),
            ),
          );
    final facts = [
      Text(need, style: dayType(14, color: dayMuted)),
      Text(available, style: dayType(14, color: dayMuted)),
    ];

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: [item.name, amount, need, available].join('\n'),
      checked: onTap == null ? null : picked,
      onTap: onTap,
      child: Card(
        key: Key('shopping-ingredient-${item.ingredientId}'),
        margin: const EdgeInsets.only(bottom: 10),
        color: picked ? const Color(0xffe6f4e9) : Colors.white,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
            child: large
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 5,
                    children: [
                      title,
                      Row(
                        children: [
                          Expanded(child: summary),
                          ?check,
                        ],
                      ),
                      ...facts,
                    ],
                  )
                : IngredientRow(
                    name: item.name,
                    trailing: check,
                    description: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        title,
                        const SizedBox(height: 4),
                        summary,
                        const SizedBox(height: 6),
                        ...facts,
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
