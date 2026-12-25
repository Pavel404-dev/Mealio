import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/localization/language_button.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../domain/starter_recipe.dart';
import 'recipe_shelf.dart';
import 'starter_art.dart';
import 'starter_filter.dart';
import 'starter_labels.dart';
import 'starter_notice.dart';
import 'starter_widgets.dart';

class StarterResults extends ConsumerWidget {
  const StarterResults({super.key, required this.selected});

  final Set<Product> selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final filter = ref.watch(starterFilterProvider);
    final recipes = filter.suggestions(selected);
    return Theme(
      data: tarelinoAuthTheme(context),
      child: Scaffold(
        key: const Key('starter-results'),
        backgroundColor: sheet,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(17, 8, 17, 4),
                    child: Row(
                      children: [
                        StarterTopButton(
                          key: const Key('ideas-back'),
                          onPressed: () => context.canPop()
                              ? context.pop()
                              : context.go('/ideas'),
                          label: l.back,
                          icon: Icons.arrow_back_rounded,
                        ),
                        const Spacer(),
                        const LanguageButton(),
                        const SizedBox(width: 8),
                        StarterTopButton(
                          key: const Key('ideas-home'),
                          onPressed: () => finishStarter(context, ref),
                          label: l.starterHome,
                          icon: Icons.home_outlined,
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: selected.isEmpty
                        ? const RecipeShelf()
                        : recipes.isEmpty
                        ? ListView(
                            padding: const EdgeInsets.all(19),
                            children: [
                              StarterNotice(
                                filter.block ?? StarterBlock.excluded,
                                emptyResults: true,
                              ),
                            ],
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(19, 8, 19, 24),
                            itemCount: recipes.length + 1,
                            itemBuilder: (context, index) {
                              if (index == 0) {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 8),
                                    if (filter.needsClarification) ...[
                                      const StarterNotice(StarterBlock.clarify),
                                      const SizedBox(height: 14),
                                    ],
                                    Text(
                                      l.starterIdeas,
                                      style: starterType(
                                        32,
                                        weight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 9),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        for (final item in selected.take(3))
                                          SizedBox.square(
                                            dimension: 33,
                                            child: StarterArt.product(item),
                                          ),
                                        if (selected.length > 3)
                                          Text(
                                            '+${selected.length - 3}',
                                            style: starterType(
                                              14,
                                              color: softInk,
                                            ),
                                          ),
                                        Text(
                                          l.starterMatches(recipes.length),
                                          style: starterType(
                                            15,
                                            color: softInk,
                                            weight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 19),
                                  ],
                                );
                              }
                              final recipe = recipes[index - 1];
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 15),
                                child: _Suggestion(
                                  recipe: recipe,
                                  selected: selected,
                                  featured: index == 1,
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Suggestion extends StatelessWidget {
  const _Suggestion({
    required this.recipe,
    required this.selected,
    required this.featured,
  });
  final StarterRecipe recipe;
  final Set<Product> selected;
  final bool featured;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final missing = recipe.missing(selected);
    final large =
        featured ||
        MediaQuery.textScalerOf(context).scale(14) > 20 ||
        MediaQuery.sizeOf(context).width < 340;
    final art = Hero(
      tag: recipe,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(large ? 22 : 17),
        child: StarterArt.dish(recipe),
      ),
    );
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          recipe.title(l),
          style: starterType(large ? 22 : 17, weight: FontWeight.w800),
        ),
        const SizedBox(height: 7),
        CookTime(recipe),
        if (selected.isNotEmpty) ...[
          const SizedBox(height: 9),
          if (missing.isEmpty)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.check_circle_rounded, color: spruce, size: 18),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    l.starterCoreReady,
                    style: starterType(14, color: spruce, height: 1.28),
                  ),
                ),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l.starterAlso,
                  style: starterType(
                    13,
                    color: softInk,
                    height: 1.3,
                    weight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  missing.map((p) => p.label(l)).join(' · '),
                  style: starterType(14, height: 1.35, weight: FontWeight.w600),
                ),
              ],
            ),
        ],
      ],
    );
    return Semantics(
      identifier: 'idea-${recipe.name}',
      button: true,
      child: PressFeedback(
        child: Material(
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: mintBorder),
            borderRadius: BorderRadius.circular(26),
          ),
          child: InkWell(
            key: Key('idea-${recipe.name}'),
            onTap: () => context.push('/ideas/cook/${recipe.name}'),
            child: large
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(6),
                        child: AspectRatio(aspectRatio: 1.68, child: art),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(17, 9, 17, 18),
                        child: label,
                      ),
                    ],
                  )
                : Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        SizedBox.square(dimension: 104, child: art),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: label,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
