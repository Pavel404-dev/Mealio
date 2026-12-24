import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/localization/language_button.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../core/widgets/content_skeleton.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../home/presentation/collection_page.dart';
import '../../home/presentation/day_preferences.dart';
import '../../home/presentation/day_style.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../home/presentation/day_shortcuts.dart';
import '../../starter/domain/starter_recipe.dart';
import '../../starter/presentation/starter_art.dart';
import '../../starter/presentation/starter_labels.dart';
import '../../starter/presentation/starter_widgets.dart';
import '../data/recipe_repository.dart';
import '../domain/recipe.dart';
import '../domain/recipe_failure.dart';
import 'recipe_list_controller.dart';
import 'recipe_localization.dart';
import 'recipe_nutrition_summary.dart';

class RecipesScreen extends ConsumerWidget {
  const RecipesScreen({super.key, this.selectRecipe = false});

  final bool selectRecipe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final storage = ref.watch(secureStorageServiceProvider);
    if (auth.isLoading || auth.asData?.value.isAuthenticated != true) {
      return const SizedBox.shrink();
    }
    return _RecipeList(
      key: ValueKey((
        storage.sessionLifetime,
        ref.watch(recipeListVersionProvider),
      )),
      selectRecipe: selectRecipe,
    );
  }
}

class _RecipeList extends ConsumerStatefulWidget {
  const _RecipeList({super.key, required this.selectRecipe});

  final bool selectRecipe;

  @override
  ConsumerState<_RecipeList> createState() => _RecipeListState();
}

class _RecipeListState extends ConsumerState<_RecipeList> {
  late final RecipeListController _controller;

  @override
  void initState() {
    super.initState();
    _controller = RecipeListController(
      repository: ref.read(recipeRepositoryProvider),
      storage: ref.read(secureStorageServiceProvider),
      isAuthenticated: () {
        final auth = ref.read(authControllerProvider);
        return !auth.isLoading && auth.asData?.value.isAuthenticated == true;
      },
    );
    ref.listenManual(authControllerProvider, (_, _) {
      _controller.checkOwnership();
    });
    unawaited(_controller.load());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      if (!_controller.isCurrent) return const SizedBox.shrink();
      return Scaffold(
        key: const Key('recipes-screen'),
        appBar: collectionBar(
          context,
          widget.selectRecipe
              ? context.l10n.foodLogChooseRecipe
              : context.l10n.recipes,
          actions: const [LanguageButton()],
        ),
        body: SafeArea(child: _body(context)),
      );
    },
  );

  Widget _body(BuildContext context) {
    if (!_controller.loaded) {
      if (_controller.failure case final failure?) {
        return ListView(
          key: const Key('recipes-error-state'),
          padding: const EdgeInsets.all(24),
          children: [_error(context, failure)],
        );
      }
      return ContentSkeleton(
        SkeletonLayout.recipes,
        key: const Key('recipes-loading'),
        semanticsLabel: context.l10n.recipesLoading,
      );
    }
    if (_controller.items.isEmpty) {
      return ListView(
        key: const Key('recipes-empty-state'),
        padding: const EdgeInsets.all(24),
        children: [
          CollectionEmpty(
            art: DayShortcut.recipes,
            title: context.l10n.recipesEmpty,
            body: context.l10n.recipesEmptyDescription,
          ),
          if (!widget.selectRecipe) ...[
            const SizedBox(height: 20),
            const StarterCard(),
          ],
        ],
      );
    }
    return ListView.builder(
      key: const Key('recipes-list'),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      itemCount: _controller.items.length + 1,
      itemBuilder: (context, index) {
        if (index < _controller.items.length) {
          final recipe = _controller.items[index];
          return Arrive(
            key: ValueKey(recipe.id),
            delay: index.clamp(0, 3) * 27,
            child: _RecipeCard(
              recipe: recipe,
              onTap: widget.selectRecipe
                  ? () => context.pop(recipe)
                  : () => context.push(
                      '/recipes/${Uri.encodeComponent(recipe.id)}',
                    ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: _footer(context),
        );
      },
    );
  }

  Widget _footer(BuildContext context) {
    if (_controller.loading) return Center(child: _loading(context));
    if (_controller.failure case final failure?) {
      return _error(context, failure);
    }
    if (_controller.hasMore) {
      return FilledButton(
        key: const Key('recipes-load-more'),
        onPressed: () => unawaited(_controller.loadMore()),
        child: Text(context.l10n.recipesLoadMore),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _loading(BuildContext context) => CircularProgressIndicator(
    key: const Key('recipes-loading'),
    semanticsLabel: context.l10n.recipesLoading,
  );

  Widget _error(BuildContext context, RecipeFailure failure) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        failure.localized(context.l10n),
        key: const Key('recipes-error-message'),
      ),
      const SizedBox(height: 12),
      FilledButton(
        key: const Key('recipes-retry'),
        onPressed: () => unawaited(_controller.retry()),
        child: Text(context.l10n.retry),
      ),
    ],
  );
}

class _RecipeCard extends StatelessWidget {
  const _RecipeCard({required this.recipe, required this.onTap});

  final Recipe recipe;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final known = StarterRecipe.values
        .where((r) => r.title(context.l10n) == recipe.title)
        .firstOrNull;
    return PressFeedback(
      depth: .017,
      child: Card(
        key: Key('recipe-${recipe.id}'),
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (MediaQuery.textScalerOf(context).scale(16) <= 22) ...[
                      ExcludeSemantics(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: SizedBox.square(
                            dimension: 61,
                            child: known == null
                                ? const ToolArt(
                                    DayShortcut.recipes,
                                    size: 61,
                                    badge: true,
                                  )
                                : StarterArt.dish(known),
                          ),
                        ),
                      ),
                      const SizedBox(width: 11),
                    ],
                    Expanded(
                      child: Text(
                        recipe.title,
                        style: dayType(18, weight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(Icons.chevron_right_rounded, color: dayLeaf),
                  ],
                ),
                const SizedBox(height: 12),
                RecipeNutritionSummary(recipe: recipe, compact: true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
