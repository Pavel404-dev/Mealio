import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../core/widgets/content_skeleton.dart';
import '../../home/presentation/collection_page.dart';
import '../../home/presentation/day_preferences.dart';
import '../../home/presentation/day_style.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../nutrition/domain/suggestion_reason.dart';
import '../../starter/presentation/starter_widgets.dart';
import '../data/recipe_repository.dart';
import '../domain/pantry_recipe_suggestion.dart';
import '../domain/recipe_failure.dart';
import 'recipe_localization.dart';

final _suggestionsProvider = FutureProvider.autoDispose
    .family<PantrySuggestions, int>((ref, lifetime) {
      final cancelToken = CancelToken();
      ref.onDispose(cancelToken.cancel);
      return ref
          .watch(recipeRepositoryProvider)
          .getPantrySuggestions(lifetime: lifetime, cancelToken: cancelToken);
    });

class PantryRecipeSuggestionsScreen extends ConsumerWidget {
  const PantryRecipeSuggestionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final storage = ref.watch(secureStorageServiceProvider);
    if (auth.isLoading || auth.asData?.value.isAuthenticated != true) {
      return const SizedBox.shrink();
    }
    final request = _suggestionsProvider(storage.sessionLifetime);
    final suggestions = ref.watch(request);
    final l10n = context.l10n;

    return Scaffold(
      key: const Key('pantry-recipe-suggestions-screen'),
      appBar: collectionBar(
        context,
        l10n.cookFromPantry,
        actions: [
          IconButton(
            key: const Key('pantry-recipe-suggestions-refresh'),
            tooltip: l10n.refreshPantryRecipes,
            onPressed: suggestions.isLoading
                ? null
                : () => ref.invalidate(request),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: suggestions.when(
          skipLoadingOnRefresh: false,
          loading: () => ContentSkeleton(
            SkeletonLayout.suggestions,
            semanticsLabel: l10n.recipesLoading,
          ),
          error: (error, _) => ListView(
            key: const Key('pantry-recipe-suggestions-error'),
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                (error is RecipeFailure
                        ? error
                        : const RecipeFailure(RecipeFailureType.unexpected))
                    .localized(l10n),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => ref.invalidate(request),
                child: Text(l10n.retry),
              ),
            ],
          ),
          data: (result) => result.items.isEmpty
              ? ListView(
                  key: const Key('pantry-recipe-suggestions-empty'),
                  padding: const EdgeInsets.all(24),
                  children: [
                    CollectionEmpty(
                      art: DayShortcut.recipes,
                      title: l10n.pantryRecipesEmpty,
                      body: switch (result.reason) {
                        SuggestionReason.allergens => l10n.suggestionAllergens,
                        SuggestionReason.diet => l10n.suggestionDiet,
                        SuggestionReason.excluded => l10n.suggestionExcluded,
                        _ => null,
                      },
                      action: OutlinedButton(
                        onPressed: () => context.push('/recipes'),
                        child: Text(l10n.bookMyRecipes),
                      ),
                    ),
                    const SizedBox(height: 18),
                    const StarterCard(),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: result.items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, index) =>
                      _SuggestionCard(suggestion: result.items[index]),
                ),
        ),
      ),
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({required this.suggestion});

  final PantryRecipeSuggestion suggestion;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context).textTheme;
    String grams(double value) => formatRecipeNumber(context, value);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('pantry-recipe-${suggestion.recipeId}'),
        onTap: () => context.push(
          '/recipes/${Uri.encodeComponent(suggestion.recipeId)}',
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      suggestion.title,
                      style: dayType(20, weight: FontWeight.w700),
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: dayLeaf),
                ],
              ),
              const SizedBox(height: 4),
              Text(l10n.recipeServings(suggestion.servings)),
              const SizedBox(height: 8),
              if (suggestion.missingIngredients.isEmpty)
                Text(
                  l10n.pantryRecipeFullyStocked,
                  style: dayType(16, color: dayLeaf),
                )
              else
                for (final item in suggestion.missingIngredients)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.name, style: theme.titleSmall),
                        Text(
                          l10n.shoppingListRequired(grams(item.requiredGrams)),
                        ),
                        Text(
                          l10n.pantryRecipeUsableQuantity(
                            grams(item.pantryGrams),
                          ),
                        ),
                        Text(
                          l10n.shoppingListMissing(grams(item.missingGrams)),
                          style: theme.labelLarge,
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
