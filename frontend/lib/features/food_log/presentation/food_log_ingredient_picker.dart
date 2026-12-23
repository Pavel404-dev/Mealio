import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../core/widgets/content_skeleton.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../home/presentation/collection_page.dart';
import '../../pantry/presentation/ingredient_art.dart';
import '../../pantry/data/pantry_repository.dart';
import '../../pantry/domain/pantry_failure.dart';
import '../../pantry/domain/pantry_item.dart';

typedef _Search = ({String query, int lifetime});

final _ingredientsProvider = FutureProvider.autoDispose
    .family<List<Ingredient>, _Search>(
      (ref, search) => ref
          .watch(pantryRepositoryProvider)
          .searchIngredients(search: search.query),
      retry: (retryCount, error) => null,
    );

class FoodLogIngredientPicker extends ConsumerWidget {
  const FoodLogIngredientPicker({super.key, this.excludedIds = const {}});

  final Set<String> excludedIds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    if (auth.isLoading || auth.asData?.value.isAuthenticated != true) {
      return const SizedBox.shrink();
    }
    final lifetime = ref.watch(secureStorageServiceProvider).sessionLifetime;
    return _IngredientPicker(
      key: ValueKey(lifetime),
      lifetime: lifetime,
      excludedIds: excludedIds,
    );
  }
}

class _IngredientPicker extends ConsumerStatefulWidget {
  const _IngredientPicker({
    super.key,
    required this.lifetime,
    required this.excludedIds,
  });

  final int lifetime;
  final Set<String> excludedIds;

  @override
  ConsumerState<_IngredientPicker> createState() => _IngredientPickerState();
}

class _IngredientPickerState extends ConsumerState<_IngredientPicker> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  bool _waiting = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String input) {
    _debounce?.cancel();
    final query = input.trim();
    setState(() => _waiting = query != _query);
    if (!_waiting) return;
    _debounce = Timer(const Duration(milliseconds: 350), () {
      setState(() {
        _query = query;
        _waiting = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = _ingredientsProvider((
      query: _query,
      lifetime: widget.lifetime,
    ));
    final results = ref.watch(provider);
    return Scaffold(
      key: const Key('food-log-ingredient-picker'),
      appBar: collectionBar(context, l10n.foodLogChooseIngredient),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(17, 9, 17, 14),
              child: TextField(
                key: const Key('food-log-ingredient-search'),
                controller: _search,
                onChanged: _onSearch,
                decoration: InputDecoration(
                  labelText: l10n.searchIngredients,
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
            Expanded(
              child: _waiting
                  ? const ContentSkeleton(SkeletonLayout.ingredients)
                  : results.when(
                      skipLoadingOnRefresh: false,
                      loading: () =>
                          const ContentSkeleton(SkeletonLayout.ingredients),
                      error: (error, _) => Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              (error is PantryFailure
                                      ? error
                                      : PantryFailure.searchUnexpected())
                                  .localized(l10n, PantryOperation.search),
                            ),
                            TextButton(
                              key: const Key('food-log-ingredient-retry'),
                              onPressed: () => ref.invalidate(provider),
                              child: Text(l10n.retry),
                            ),
                          ],
                        ),
                      ),
                      data: (ingredients) => ingredients.isEmpty
                          ? Center(child: Text(l10n.noIngredients))
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(17, 2, 17, 25),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: ingredients.length,
                              itemBuilder: (context, index) {
                                final ingredient = ingredients[index];
                                final hasNutrition =
                                    ingredient.nutritionValue != null;
                                final selected = widget.excludedIds.contains(
                                  ingredient.id,
                                );
                                final available = hasNutrition && !selected;
                                return IngredientChoice(
                                  id: 'food-log-ingredient-${ingredient.id}',
                                  ingredient: ingredient,
                                  selected: selected,
                                  reason: selected
                                      ? l10n.foodLogIngredientAlreadyAdded
                                      : !hasNutrition
                                      ? l10n.foodLogIncompleteIngredientNutrition
                                      : null,
                                  onTap: !available
                                      ? null
                                      : () {
                                          if (ref
                                              .read(
                                                secureStorageServiceProvider,
                                              )
                                              .ownsSession(widget.lifetime)) {
                                            context.pop(ingredient);
                                          }
                                        },
                                );
                              },
                            ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
