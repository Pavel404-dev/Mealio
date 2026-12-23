import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/localization/search_text.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../home/presentation/day_preferences.dart';
import '../../home/presentation/day_style.dart';
import '../domain/starter_recipe.dart';
import 'collection_controls.dart';
import 'milo_panel.dart';
import 'recipe_heart.dart';
import 'starter_art.dart';
import 'starter_labels.dart';
import 'starter_widgets.dart';

/// The offline collection can be searched without loading the signed-in
/// user's library. Only a server recipe can be added from a diary editor.
class RecipeShelf extends ConsumerStatefulWidget {
  const RecipeShelf({super.key});
  @override
  ConsumerState<RecipeShelf> createState() => _RecipeShelfState();
}

class _RecipeShelfState extends ConsumerState<RecipeShelf> {
  final _query = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_searchFocusChanged);
  }

  void _searchFocusChanged() => setState(() {});

  bool _favorites = false, _quick = false;
  StarterRecipe _pick = StarterRecipe.greens;

  @override
  void dispose() {
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  void _reset() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _query.clear();
      _favorites = _quick = false;
      _pick = StarterRecipe.greens;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final prefs = ref.watch(dayPreferencesProvider);
    final words = foldSearchText(_query.text)
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((word) => word.isNotEmpty)
        .toList();
    final recipes = StarterRecipe.values.where((r) {
      if (_quick && r.minutes > 15) return false;
      if (_favorites && !prefs.favorites.contains('idea:${r.name}')) {
        return false;
      }
      if (words.isEmpty) return true;
      final haystack = foldSearchText(
        [
          r.title(l),
          for (final portion in r.ingredients) ...[
            portion.product.label(l),
            portion.product.fullLabel(l),
          ],
        ].join(' '),
      );
      return words.every(haystack.contains);
    }).toList();
    final featured = recipes.contains(_pick) ? _pick : recipes.firstOrNull;
    final active = _quick || _favorites || _query.text.isNotEmpty;
    final big = MediaQuery.textScalerOf(context).scale(16) > 21;
    final keyboard = _focus.hasFocus;
    final narrow = MediaQuery.sizeOf(context).width < 355;
    final single = big || narrow;
    final width = narrow ? 14.0 : 19.0;
    final rows = single ? recipes.length : (recipes.length / 2).ceil();
    final emptyFavorites =
        _favorites && !prefs.favorites.any((id) => id.startsWith('idea:'));
    return ListView.builder(
      key: const Key('book-list'),
      padding: EdgeInsets.fromLTRB(width, 6, width, 28),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: rows + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!keyboard) ...[
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 5,
                  children: [
                    Text(
                      l.recipes,
                      style: dayType(29, weight: FontWeight.w800),
                    ),
                    TextButton(
                      key: const Key('book-my-recipes'),
                      onPressed: () => context.push('/recipes'),
                      child: Text(
                        l.bookMyRecipes,
                        style: dayType(15, color: dayLeaf),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              if (!keyboard && _query.text.isEmpty && featured != null) ...[
                _Pick(
                  recipe: featured,
                  paused: prefs.paused,
                  onNext: recipes.length < 2
                      ? null
                      : () => setState(
                          () => _pick =
                              recipes[(recipes.indexOf(featured) + 1) %
                                  recipes.length],
                        ),
                ),
                const SizedBox(height: 14),
              ],
              CollectionSearch(
                id: 'book-search',
                controller: _query,
                focus: _focus,
                hint: l.bookQuery,
                onChanged: () => setState(() {}),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  CollectionFilter(
                    id: 'book-filter-all',
                    label: l.starterAll,
                    selected: !_quick && !_favorites,
                    onTap: () => setState(() => _quick = _favorites = false),
                  ),
                  CollectionFilter(
                    id: 'book-filter-favorite',
                    label: l.dayFavorites,
                    selected: _favorites,
                    onTap: () => setState(() => _favorites = !_favorites),
                  ),
                  CollectionFilter(
                    id: 'book-filter-quick',
                    label: l.bookFast,
                    selected: _quick,
                    onTap: () => setState(() => _quick = !_quick),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          l.starterMatches(recipes.length),
                          style: dayType(18, weight: FontWeight.w700),
                        ),
                      ),
                    ),
                    if (active)
                      TextButton(
                        key: const Key('book-reset'),
                        onPressed: _reset,
                        child: Text(
                          l.bookReset,
                          style: dayType(15, color: dayLeaf),
                        ),
                      ),
                  ],
                ),
              ),
              if (recipes.isEmpty)
                Container(
                  decoration: dayPanel(),
                  padding: const EdgeInsets.all(23),
                  child: Column(
                    spacing: 12,
                    children: [
                      Icon(
                        emptyFavorites
                            ? CupertinoIcons.heart
                            : CupertinoIcons.search,
                        size: 32,
                        color: dayLeaf,
                      ),
                      Text(
                        emptyFavorites ? l.bookNoHearts : l.bookNothing,
                        textAlign: TextAlign.center,
                        style: dayType(16, color: dayMuted, height: 1.4),
                      ),
                    ],
                  ),
                ),
            ],
          );
        }
        final first = (index - 1) * (single ? 1 : 2);
        return Arrive(
          key: ValueKey(recipes[first]),
          delay: index.clamp(1, 3) * 35,
          offset: const Offset(0, 13),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: single
                ? _BookCard(recipe: recipes[first], single: true)
                : IntrinsicHeight(
                    child: Row(
                      spacing: 12,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _BookCard(recipe: recipes[first])),
                        Expanded(
                          child: first + 1 < recipes.length
                              ? _BookCard(recipe: recipes[first + 1])
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }
}

class _Pick extends StatelessWidget {
  const _Pick({required this.recipe, required this.paused, this.onNext});
  final StarterRecipe recipe;
  final VoidCallback? onNext;
  final bool paused;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return MiloPanel(
      paused: paused,
      backdrop: AnimatedSwitcher(
        duration: motionTime(context, 410),
        layoutBuilder: (current, previous) =>
            Stack(fit: StackFit.expand, children: [...previous, ?current]),
        child: KeyedSubtree(
          key: ValueKey(recipe),
          child: StarterArt.dish(recipe),
        ),
      ),
      label: l.bookPick,
      children: [
        TextButton(
          key: const Key('book-pick'),
          clipBehavior: Clip.none,
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            padding: EdgeInsets.zero,
            alignment: AlignmentDirectional.centerStart,
          ),
          onPressed: () => context.push('/ideas/cook/${recipe.name}'),
          child: AnimatedSwitcher(
            duration: starterMotion(context),
            layoutBuilder: (current, previous) => Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [...previous, ?current],
            ),
            child: Text(
              recipe.title(l),
              key: ValueKey(recipe),
              style: dayType(21, weight: FontWeight.w700, color: Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 9,
          children: [
            TextButton(
              key: const Key('book-open'),
              style: TextButton.styleFrom(
                backgroundColor: dayLime,
                foregroundColor: dayInk,
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
              ),
              onPressed: () => context.push('/ideas/cook/${recipe.name}'),
              child: Text(l.mealPlanOpenRecipe, style: dayType(14)),
            ),
            if (onNext != null)
              IconButton(
                key: const Key('book-shuffle'),
                tooltip: l.bookShuffle,
                onPressed: onNext,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white12,
                  foregroundColor: Colors.white,
                ),
                icon: Arrive(
                  key: ValueKey(recipe),
                  offset: const Offset(-5, 0),
                  child: const Icon(CupertinoIcons.shuffle, size: 21),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _BookCard extends StatelessWidget {
  const _BookCard({required this.recipe, this.single = false});
  final bool single;
  final StarterRecipe recipe;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PressFeedback(
      depth: .023,
      child: DecoratedBox(
        decoration: dayPanel(radius: 23),
        child: Material(
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(23),
          color: Colors.white,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              Semantics(
                identifier: 'idea-${recipe.name}',
                button: true,
                child: InkWell(
                  key: Key('idea-${recipe.name}'),
                  onTap: () => context.push('/ideas/cook/${recipe.name}'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Hero(
                        tag: recipe,
                        child: AspectRatio(
                          aspectRatio: single ? 1.7 : 1.16,
                          child: StarterArt.dish(recipe),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 11, 12, 7),
                        child: Text(
                          recipe.title(l),
                          style: dayType(16, weight: FontWeight.w700),
                        ),
                      ),
                      if (!single) const Spacer(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                        child: CookTime(recipe),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                right: 5,
                top: 5,
                child: RecipeHeart(
                  id: 'book-heart-${recipe.name}',
                  reference: 'idea:${recipe.name}',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
