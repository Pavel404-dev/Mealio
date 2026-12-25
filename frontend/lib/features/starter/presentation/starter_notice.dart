import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../home/presentation/collection_page.dart';
import '../../home/presentation/day_preferences.dart';
import '../../nutrition/presentation/food_preference_notice.dart';
import '../../nutrition/presentation/meal_profile_provider.dart';
import '../domain/starter_recipe.dart';
import 'starter_filter.dart';

/// Personal suggestions may be unavailable while the general collection
/// remains open for reviewing ingredients.
class StarterNotice extends ConsumerWidget {
  const StarterNotice(
    this.reason, {
    super.key,
    this.inRecipe = false,
    this.emptyResults = false,
  });

  final StarterBlock reason;
  final bool inRecipe, emptyResults;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final message = switch (reason) {
      StarterBlock.loading => l.suggestionChecking,
      StarterBlock.unavailable => l.suggestionUnavailable,
      StarterBlock.allergens => l.suggestionAllergens,
      StarterBlock.diet => l.suggestionDiet,
      StarterBlock.excluded => l.suggestionExcluded,
      StarterBlock.clarify => l.suggestionClarify,
    };
    void browse() => context.push('/ideas/results', extra: const <Product>{});
    void reload() => ref.invalidate(mealProfileProvider);
    if (emptyResults && reason != StarterBlock.loading) {
      return Semantics(
        liveRegion: true,
        child: CollectionEmpty(
          art: DayShortcut.recipes,
          title: l.noPersonalIdeas,
          body: message,
          action: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                key: const Key('review-ingredients'),
                onPressed: browse,
                child: Text(l.reviewIngredients, textAlign: TextAlign.center),
              ),
              if (reason == StarterBlock.unavailable)
                TextButton(onPressed: reload, child: Text(l.retry))
              else
                TextButton(
                  onPressed: () => context.push('/recipes'),
                  child: Text(l.bookMyRecipes),
                ),
            ],
          ),
        ),
      );
    }
    return FoodPreferenceNotice(
      message: message,
      actions: [
        if (reason == StarterBlock.unavailable)
          TextButton(onPressed: reload, child: Text(l.retry)),
        if (reason == StarterBlock.clarify)
          TextButton(
            onPressed: () => context.push('/nutrition/setup'),
            child: Text(l.reviewPreferences),
          )
        else if (!inRecipe && reason != StarterBlock.loading)
          TextButton(
            key: const Key('review-ingredients'),
            onPressed: browse,
            child: Text(l.reviewIngredients),
          ),
      ],
    );
  }
}
