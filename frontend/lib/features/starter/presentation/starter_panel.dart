import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../../food_log/domain/food_log.dart';
import '../../food_log/presentation/food_log_editor.dart';
import '../../home/presentation/day_nutrition.dart';
import '../../meal_plan/domain/meal_plan_nutrition.dart';
import '../../recipes/domain/recipe_failure.dart';
import '../../recipes/presentation/recipe_localization.dart';
import 'starter_labels.dart';
import 'starter_widgets.dart';
import 'starter_controller.dart';

/// The same calculation follows the user into the last cooking step.
/// Only this last step offers to write the amount eaten to the diary.
class StarterPanel extends StatelessWidget {
  const StarterPanel({
    super.key,
    required this.starter,
    required this.edit,
    this.finished = false,
    this.openSaved = true,
  });
  final StarterController starter;
  final VoidCallback edit;
  final bool finished;
  final bool openSaved;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final result = starter.preview;
    final saved = starter.savedId;
    final batch = starter.batch;
    final slug = batch.slug;
    final confirmed = saved != null && !openSaved;
    if (result == null &&
        !starter.reading &&
        starter.previewFailure == null &&
        !starter.recipeChanged) {
      return Semantics(
        identifier: '$slug-review',
        child: TarelinoPanel(
          radius: 21,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: Key('$slug-review'),
              onTap: edit,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(13, 16, 12, 16),
                child: Row(
                  spacing: 11,
                  children: [
                    if (!finished)
                      Image.asset(
                        'assets/tarelino/avatar-milo.webp',
                        height: 54,
                        width: 54,
                        semanticLabel: l.dayAvatarMilo,
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 5,
                        children: [
                          Text(l.toastReview, style: starterType(18)),
                          Text(
                            finished ? l.toastFinishIntro : l.toastIntro,
                            style: starterType(
                              14,
                              height: 1.35,
                              weight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.arrow_forward_rounded, color: spruce),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (result == null) {
      final failure = starter.previewFailure;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Status(
            starter.recipeChanged
                ? l.toastRecipeChanged
                : failure == null
                ? l.toastCalculating
                : _message(context, failure, saving: false),
          ),
          if (failure != null || starter.recipeChanged)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                TextButton(onPressed: edit, child: Text(l.toastEdit)),
                TextButton.icon(
                  key: Key('$slug-retry'),
                  onPressed: () => starter.calculate(batch),
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(l.retry),
                ),
              ],
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (finished) _Eaten(starter),
        _Nutrition(
          result.nutrition(
            finished ? starter.eatenHalves : 2,
            asRecipe: starter.asRecipe,
          ),
          slug: slug,
          edit: starter.canEdit ? edit : null,
          finished: finished,
        ),
        if (finished) ...[
          if (starter.logFailure case final failure?)
            _Status(
              starter.unconfirmed
                  ? l.foodLogSaveUnconfirmed
                  : failure == FoodLogFailure.validation
                  ? l.toastUnavailable
                  : failure.localized(l),
              error: true,
            ),
          if (!starter.logged)
            Semantics(
              identifier: 'toast-log',
              child: FilledButton(
                key: const Key('toast-log'),
                onPressed: starter.writing
                    ? null
                    : () => starter.log(batch.title(l)),
                child: Text(
                  starter.logging
                      ? l.nutritionSaving
                      : starter.unconfirmed
                      ? l.retry
                      : l.toastLog,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
        ],
        if (starter.saveFailure case final failure?)
          _Status(_message(context, failure, saving: true), error: true),
        Semantics(
          identifier: '$slug-save',
          liveRegion: confirmed,
          child: OutlinedButton.icon(
            key: Key('$slug-save'),
            style: confirmed
                ? OutlinedButton.styleFrom(
                    disabledForegroundColor: ink,
                    disabledBackgroundColor: const Color(0x33ffffff),
                    side: BorderSide.none,
                  )
                : null,
            onPressed: starter.writing || confirmed
                ? null
                : saved != null
                ? () => context.push('/recipes/$saved')
                : () => starter.save(batch.title(l), batch.steps(l)),
            icon: Icon(
              saved == null
                  ? Icons.bookmark_add_outlined
                  : Icons.check_circle_rounded,
            ),
            label: Text(
              starter.saving
                  ? l.nutritionSaving
                  : saved != null
                  ? l.toastSaved
                  : l.toastSave,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }

  String _message(
    BuildContext context,
    RecipeFailure error, {
    required bool saving,
  }) {
    final l = context.l10n;
    return switch (error.type) {
      RecipeFailureType.authentication ||
      RecipeFailureType.rateLimited => error.localized(l),
      RecipeFailureType.ingredientUnavailable => l.toastUnavailable,
      _ => saving ? l.toastSaveError : l.toastUnavailable,
    };
  }
}

class _Status extends StatelessWidget {
  const _Status(this.message, {this.error = false});
  final String message;
  final bool error;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      message,
      style: starterType(
        15,
        color: error ? Theme.of(context).colorScheme.error : softInk,
        height: 1.35,
        weight: FontWeight.w500,
      ),
    ),
  );
}

class _Eaten extends StatelessWidget {
  const _Eaten(this.starter);
  final StarterController starter;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final halves = starter.eatenHalves;
    final count = starter.batch.servings;
    final eaten = halves.isEven
        ? l.recipeServings(halves ~/ 2)
        : l.toastFraction(formatRecipeNumber(context, halves / 2));
    return Column(
      spacing: 6,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            starter.logged ? l.toastLogged : l.toastEaten,
            style: starterType(21),
            textAlign: TextAlign.center,
          ),
        ),
        if (!starter.logged)
          Text(
            l.toastBatchSize(l.toastCount(count * 2)),
            style: starterType(14, color: softInk, weight: FontWeight.w500),
            textAlign: TextAlign.center,
          ),
        const SizedBox(height: 1),
        DecoratedBox(
          decoration: BoxDecoration(
            color: paleMint,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!starter.logged)
                Semantics(
                  identifier: 'toast-less',
                  child: IconButton(
                    key: const Key('toast-less'),
                    tooltip: l.toastLess,
                    onPressed: starter.canEdit && halves > 1
                        ? () => starter.adjustEaten(-1)
                        : null,
                    icon: const Icon(Icons.remove_rounded),
                  ),
                ),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Semantics(
                    identifier: 'toast-amount',
                    liveRegion: true,
                    child: Text(
                      '${l.toastCount(halves)} · $eaten',
                      key: const Key('toast-amount'),
                      textAlign: TextAlign.center,
                      style: starterType(17, color: spruce),
                    ),
                  ),
                ),
              ),
              if (!starter.logged)
                Semantics(
                  identifier: 'toast-more',
                  child: IconButton(
                    key: const Key('toast-more'),
                    tooltip: l.toastMore,
                    onPressed: starter.canEdit && halves < count * 2
                        ? () => starter.adjustEaten(1)
                        : null,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Nutrition extends StatelessWidget {
  const _Nutrition(
    this.totals, {
    required this.slug,
    required this.edit,
    required this.finished,
  });
  final String slug;
  final MealPlanNutrition totals;
  final VoidCallback? edit;
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final calories = formatRecipeNumber(context, totals.calories);
    return TarelinoPanel(
      dark: true,
      radius: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(17, 12, 14, 12),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    if (!finished)
                      Text(
                        l.toastPerServing,
                        style: starterType(14, color: paleMint),
                      ),
                    Text(
                      '$calories ${l.dayKcal}',
                      key: Key('$slug-calories'),
                      style: starterType(
                        25,
                        weight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                if (edit != null)
                  TextButton(
                    key: Key('$slug-edit'),
                    onPressed: edit,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: const Color(0x1fffffff),
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                    ),
                    child: Text(l.toastEdit, textAlign: TextAlign.center),
                  ),
              ],
            ),
          ),
          DayNutrients(actual: totals, targets: null, preview: true),
        ],
      ),
    );
  }
}
