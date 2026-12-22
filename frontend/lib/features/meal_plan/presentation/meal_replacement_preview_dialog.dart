import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../data/saved_meal_plan_repository.dart';
import '../domain/saved_meal_plan.dart';
import 'meal_plan_result_widgets.dart';

typedef _ReplacementRequest = ({String planId, PlannedMeal meal, int lifetime});

final _replacementPreviewProvider = FutureProvider.autoDispose
    .family<MealReplacementPreview, _ReplacementRequest>((ref, input) {
      final token = CancelToken();
      ref.onDispose(token.cancel);
      return ref
          .watch(savedMealPlanRepositoryProvider)
          .previewReplacement(
            planId: input.planId,
            meal: input.meal,
            lifetime: input.lifetime,
            cancelToken: token,
          );
    }, retry: (_, _) => null);

enum MealReplacementOutcome { confirmed, refresh }

class MealReplacementPreviewDialog extends ConsumerStatefulWidget {
  const MealReplacementPreviewDialog({
    super.key,
    required this.planId,
    required this.meal,
    required this.lifetime,
  });

  final String planId;
  final PlannedMeal meal;
  final int lifetime;

  @override
  ConsumerState<MealReplacementPreviewDialog> createState() =>
      _MealReplacementPreviewDialogState();
}

class _MealReplacementPreviewDialogState
    extends ConsumerState<MealReplacementPreviewDialog> {
  CancelToken? _saveToken;
  Object? _saveError;

  bool get _needsRefresh =>
      _saveError == SavedMealPlanFailure.replacementChanged ||
      _saveError == SavedMealPlanFailure.unavailable;

  @override
  void dispose() {
    _saveToken?.cancel();
    super.dispose();
  }

  Future<void> _confirm(MealReplacementPreview proposal) async {
    final storage = ref.read(secureStorageServiceProvider);
    if (_saveToken != null ||
        _needsRefresh ||
        !storage.ownsSession(widget.lifetime)) {
      return;
    }

    final token = CancelToken();
    setState(() {
      _saveToken = token;
      _saveError = null;
    });
    try {
      await ref
          .read(savedMealPlanRepositoryProvider)
          .confirmReplacement(
            planId: widget.planId,
            meal: widget.meal,
            preview: proposal,
            lifetime: widget.lifetime,
            cancelToken: token,
          );
    } catch (error) {
      if (!mounted || !storage.ownsSession(widget.lifetime)) return;
      setState(() {
        _saveToken = null;
        _saveError = error;
      });
      return;
    }
    if (!mounted || !storage.ownsSession(widget.lifetime)) return;
    Navigator.of(context).pop(MealReplacementOutcome.confirmed);
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final storage = ref.watch(secureStorageServiceProvider);
    if (auth.isLoading ||
        auth.asData?.value.isAuthenticated != true ||
        !storage.ownsSession(widget.lifetime)) {
      return const SizedBox.shrink();
    }

    final l10n = context.l10n;
    final meal = widget.meal;
    final request = _replacementPreviewProvider((
      planId: widget.planId,
      meal: meal,
      lifetime: widget.lifetime,
    ));
    final preview = ref.watch(request);
    // Another device can log the meal even before this preview opens.
    final stalePreview =
        preview.asError?.error == SavedMealPlanFailure.ineligibleReplacement;
    final refreshOnClose = stalePreview || _saveError != null;
    final canRetryPreview = switch (preview.asError?.error) {
      SavedMealPlanFailure.connection ||
      SavedMealPlanFailure.rateLimited ||
      SavedMealPlanFailure.unexpected => !preview.isLoading,
      _ => false,
    };
    final saving = _saveToken != null;
    final proposal = preview.isLoading ? null : preview.asData?.value;
    return PopScope<MealReplacementOutcome>(
      canPop: !saving && !refreshOnClose,
      child: AlertDialog(
        scrollable: true,
        title: Text(l10n.mealPlanReplacementPreview),
        content: preview.when(
          skipLoadingOnRefresh: false,
          loading: () => const Center(child: PendingDots(size: 32)),
          error: (error, _) => Text(savedPlanFailureMessage(context, error)),
          data: (proposal) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${MaterialLocalizations.of(context).formatFullDate(meal.date)}'
                ' · ${mealPlanSlotLabel(context, meal.mealType)}',
              ),
              const SizedBox(height: 12),
              Text(
                proposal.recipeTitle,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                l10n.mealPlanPortions(
                  formatRecipeNumber(context, proposal.servings),
                ),
              ),
              MealPlanItemNutrition(nutrition: proposal.nutrition),
              const SizedBox(height: 12),
              MealPlanNutritionCard(
                nutrition: proposal.projectedDailyNutrition,
                title: l10n.mealPlanProjectedDailyNutrition,
              ),
              if (_saveError case final error?) ...[
                const SizedBox(height: 12),
                Text(
                  savedPlanFailureMessage(context, error),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving
                ? null
                : () => Navigator.of(
                    context,
                  ).pop(refreshOnClose ? MealReplacementOutcome.refresh : null),
            child: Text(
              stalePreview || _needsRefresh
                  ? l10n.mealPlanRefreshPlan
                  : MaterialLocalizations.of(context).closeButtonLabel,
            ),
          ),
          if (canRetryPreview)
            TextButton(
              onPressed: () => ref.invalidate(request),
              child: Text(l10n.retry),
            ),
          if (proposal != null && !_needsRefresh)
            FilledButton(
              onPressed: saving ? null : () => _confirm(proposal),
              child: Text(
                saving
                    ? l10n.mealPlanSavingReplacement
                    : _saveError == null
                    ? l10n.mealPlanConfirmReplacement
                    : l10n.retry,
              ),
            ),
        ],
      ),
    );
  }
}
