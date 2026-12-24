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
import 'toast_controller.dart';

/// The same calculation follows the user into the last cooking step.
/// Only this last step offers to write the amount eaten to the diary.
class ToastPanel extends StatelessWidget {
  const ToastPanel({
    super.key,
    required this.toast,
    required this.edit,
    this.finished = false,
  });
  final ToastController toast;
  final VoidCallback edit;
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final result = toast.preview;
    final saved = toast.savedId;
    final batch = toast.batch;
    if (result == null &&
        !toast.reading &&
        toast.previewFailure == null &&
        !toast.recipeChanged) {
      return Semantics(
        identifier: 'toast-review',
        child: TarelinoPanel(
          radius: 21,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const Key('toast-review'),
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
      final failure = toast.previewFailure;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Status(
            toast.recipeChanged
                ? l.toastRecipeChanged
                : failure == null
                ? l.toastCalculating
                : _message(context, failure, saving: false),
          ),
          if (failure != null || toast.recipeChanged)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                TextButton(onPressed: edit, child: Text(l.toastEdit)),
                TextButton.icon(
                  key: const Key('toast-retry'),
                  onPressed: () => toast.calculate(batch),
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
        if (finished) _Eaten(toast),
        _Nutrition(
          result.nutrition(
            finished ? toast.eatenHalves : 2,
            asRecipe: toast.asRecipe,
          ),
          edit: toast.canEdit ? edit : null,
          finished: finished,
        ),
        if (finished) ...[
          if (toast.logFailure case final failure?)
            _Status(
              toast.unconfirmed
                  ? l.foodLogSaveUnconfirmed
                  : failure == FoodLogFailure.validation
                  ? l.toastUnavailable
                  : failure.localized(l),
              error: true,
            ),
          if (!toast.logged)
            Semantics(
              identifier: 'toast-log',
              child: FilledButton(
                key: const Key('toast-log'),
                onPressed: toast.writing
                    ? null
                    : () => toast.log(batch.title(l)),
                child: Text(
                  toast.logging
                      ? l.nutritionSaving
                      : toast.unconfirmed
                      ? l.retry
                      : l.toastLog,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
        ],
        if (toast.saveFailure case final failure?)
          _Status(_message(context, failure, saving: true), error: true),
        Semantics(
          identifier: 'toast-save',
          child: OutlinedButton.icon(
            key: const Key('toast-save'),
            onPressed: toast.writing
                ? null
                : saved != null
                ? () => context.push('/recipes/$saved')
                : () => toast.save(batch.title(l), batch.steps(l)),
            icon: Icon(
              saved == null
                  ? Icons.bookmark_add_outlined
                  : Icons.check_circle_rounded,
            ),
            label: Text(
              toast.saving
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
  const _Eaten(this.toast);
  final ToastController toast;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final halves = toast.eatenHalves;
    final count = toast.batch.servings;
    final eaten = halves.isEven
        ? l.recipeServings(halves ~/ 2)
        : l.toastFraction(formatRecipeNumber(context, halves / 2));
    return Column(
      spacing: 6,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            toast.logged ? l.toastLogged : l.toastEaten,
            style: starterType(21),
            textAlign: TextAlign.center,
          ),
        ),
        if (!toast.logged)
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
              if (!toast.logged)
                Semantics(
                  identifier: 'toast-less',
                  child: IconButton(
                    key: const Key('toast-less'),
                    tooltip: l.toastLess,
                    onPressed: toast.canEdit && halves > 1
                        ? () => toast.adjustEaten(-1)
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
              if (!toast.logged)
                Semantics(
                  identifier: 'toast-more',
                  child: IconButton(
                    key: const Key('toast-more'),
                    tooltip: l.toastMore,
                    onPressed: toast.canEdit && halves < count * 2
                        ? () => toast.adjustEaten(1)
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
  const _Nutrition(this.totals, {required this.edit, required this.finished});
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
                      key: const Key('toast-calories'),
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
                    key: const Key('toast-edit'),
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
