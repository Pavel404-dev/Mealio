import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../auth/presentation/milo_scene.dart';
import '../../home/presentation/day_preferences.dart';
import '../../home/presentation/day_style.dart';
import '../domain/starter_recipe.dart';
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

String _normalize(String value) => value
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAllMapped(
      RegExp('[áäčďéíĺľňóôŕšťúýž]'),
      (m) => 'aacdeillnoorstuyz'['áäčďéíĺľňóôŕšťúýž'.indexOf(m[0]!)],
    );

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
    final words = _normalize(_query.text)
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((word) => word.isNotEmpty)
        .toList();
    final recipes = StarterRecipe.values.where((r) {
      if (_quick && r.minutes > 15) return false;
      if (_favorites && !prefs.favorites.contains('idea:${r.name}')) {
        return false;
      }
      if (words.isEmpty) return true;
      final haystack = _normalize(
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
              TextField(
                key: const Key('book-search'),
                controller: _query,
                focusNode: _focus,
                autocorrect: false,
                textInputAction: TextInputAction.search,
                style: dayType(16, weight: FontWeight.w500),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: l.bookQuery,
                  hintStyle: dayType(
                    16,
                    color: dayMuted,
                    weight: FontWeight.w500,
                  ),
                  prefixIcon: const Icon(CupertinoIcons.search, color: dayLeaf),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).clearButtonTooltip,
                          icon: const Icon(CupertinoIcons.clear_circled_solid),
                          onPressed: () => setState(_query.clear),
                        ),
                  filled: true,
                  fillColor: Colors.white,
                  enabledBorder: _border(dayLine, 1),
                  focusedBorder: _border(dayLeaf, 2),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  _Choice(
                    id: 'all',
                    label: l.starterAll,
                    selected: !_quick && !_favorites,
                    onTap: () => setState(() => _quick = _favorites = false),
                  ),
                  _Choice(
                    id: 'favorite',
                    label: l.dayFavorites,
                    selected: _favorites,
                    onTap: () => setState(() => _favorites = !_favorites),
                  ),
                  _Choice(
                    id: 'quick',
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
        return Padding(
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
        );
      },
    );
  }

  OutlineInputBorder _border(Color color, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(20),
    borderSide: BorderSide(color: color, width: width),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.id,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String id, label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    identifier: 'book-filter-$id',
    button: true,
    selected: selected,
    child: InkWell(
      key: Key('book-filter-$id'),
      borderRadius: BorderRadius.circular(30),
      onTap: onTap,
      child: AnimatedContainer(
        duration: starterMotion(context, 170),
        constraints: const BoxConstraints(
          minWidth: kMinInteractiveDimension,
          minHeight: kMinInteractiveDimension,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? dayLeaf : Colors.white,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: selected ? dayLeaf : dayLine),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            label,
            style: dayType(14, color: selected ? Colors.white : dayInk),
          ),
        ),
      ),
    ),
  );
}

class _Pick extends StatelessWidget {
  const _Pick({required this.recipe, required this.paused, this.onNext});
  final StarterRecipe recipe;
  final VoidCallback? onNext;
  final bool paused;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final big = MediaQuery.textScalerOf(context).scale(14) > 19;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: dayPanel(radius: 29).copyWith(
        gradient: const LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [Color(0xff0d392e), Color(0xff155340), Color(0xff659c64)],
        ),
      ),
      constraints: const BoxConstraints(minHeight: 151),
      child: Stack(
        children: [
          if (!big)
            Positioned(
              right: 0,
              bottom: 0,
              width: MediaQuery.sizeOf(context).width.clamp(285, 390) * .40,
              height: 153,
              child: TickerMode(
                enabled: !paused && (ModalRoute.isCurrentOf(context) ?? true),
                child: IgnorePointer(
                  ignoring: paused,
                  child: ExcludeSemantics(
                    excluding:
                        paused || MediaQuery.disableAnimationsOf(context),
                    child: const MiloScene(
                      pose: MiloPose.welcome,
                      top: 0,
                      showBackdrop: false,
                    ),
                  ),
                ),
              ),
            ),
          FractionallySizedBox(
            widthFactor: big ? 1 : .62,
            child: Padding(
              padding: EdgeInsets.fromLTRB(17, 17, big ? 17 : 0, 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    children: [
                      const Icon(
                        Icons.auto_awesome_rounded,
                        color: dayLime,
                        size: 18,
                      ),
                      Text(l.bookPick, style: dayType(14, color: dayLime)),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Semantics(
                    button: true,
                    child: GestureDetector(
                      key: const Key('book-pick'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => context.push('/ideas/cook/${recipe.name}'),
                      child: AnimatedSwitcher(
                        duration: starterMotion(context),
                        child: Text(
                          recipe.title(l),
                          key: ValueKey(recipe),
                          style: dayType(
                            21,
                            weight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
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
                          minimumSize: const Size(0, 43),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                        ),
                        onPressed: () =>
                            context.push('/ideas/cook/${recipe.name}'),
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
                          icon: const Icon(CupertinoIcons.shuffle, size: 21),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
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
    return DecoratedBox(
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
                        aspectRatio: 1.26,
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
    );
  }
}
