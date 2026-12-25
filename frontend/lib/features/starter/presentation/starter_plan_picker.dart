import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../../meal_plan/domain/meal_plan_preview.dart';
import '../../meal_plan/presentation/meal_plan_result_widgets.dart';
import '../../nutrition/presentation/food_preference_notice.dart';
import '../../recipes/data/recipe_repository.dart';
import '../../recipes/presentation/recipe_list_controller.dart';
import '../domain/starter_batch.dart';
import 'starter_art.dart';
import 'starter_controller.dart';
import 'starter_filter.dart';
import 'starter_labels.dart';
import 'starter_notice.dart';
import 'starter_panel.dart';
import 'starter_weights.dart';
import 'starter_widgets.dart';

/// Keep the day/range, selection and any successful previews on their route.
/// Opening this sheet only reads the profile and calculates eligible dishes.
Future<void> showStarterPlanPicker(
  BuildContext context, {
  required Set<MealPlanSlot> slots,
  required int lifetime,
  required VoidCallback onSaved,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  enableDrag: false,
  isDismissible: false,
  backgroundColor: sheet,
  constraints: const BoxConstraints(maxWidth: 580),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
  ),
  builder: (context) => Theme(
    data: tarelinoAuthTheme(context),
    child: FractionallySizedBox(
      heightFactor: .94,
      child: Consumer(
        builder: (context, ref, _) {
          final auth = ref.watch(authControllerProvider);
          final user = auth.asData?.value.user;
          final storage = ref.watch(secureStorageServiceProvider);
          if (auth.isLoading ||
              user == null ||
              !user.emailVerified ||
              !storage.ownsSession(lifetime)) {
            return Center(
              child: CloseButton(onPressed: () => Navigator.pop(context)),
            );
          }
          final filter = ref.watch(starterFilterProvider);
          return _Picker(
            key: ValueKey((user.id, lifetime, filter)),
            owner: user.id,
            filter: filter,
            slots: slots,
            onSaved: onSaved,
          );
        },
      ),
    ),
  ),
);

class _Picker extends ConsumerStatefulWidget {
  const _Picker({
    super.key,
    required this.owner,
    required this.filter,
    required this.slots,
    required this.onSaved,
  });

  final String owner;
  final StarterFilter filter;
  final Set<MealPlanSlot> slots;
  final VoidCallback onSaved;

  @override
  ConsumerState<_Picker> createState() => _PickerState();
}

class _PickerState extends ConsumerState<_Picker> {
  final _choices = <StarterController>[];
  final _excluded = <MealPlanSlot>[];
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    final filter = widget.filter;
    if (filter.block != null || filter.needsClarification) return;
    for (final template in StarterTemplate.values) {
      if (!widget.slots.contains(template.slot)) continue;
      if (!filter.allows(template.recipe)) {
        _excluded.add(template.slot);
        continue;
      }
      late final StarterController choice;
      choice = StarterController(
        owner: widget.owner,
        storage: ref.read(secureStorageServiceProvider),
        recipes: ref.read(recipeRepositoryProvider),
        batch: template.initial(),
        onRecipesChanged: () {
          ref.invalidate(recipeListVersionProvider);
          if (choice.savedId != null) widget.onSaved();
        },
      );
      _choices.add(choice);
      unawaited(choice.calculate(choice.batch));
      choice.addListener(_refresh);
    }
  }

  void _refresh() => setState(() {});

  Future<void> _edit(StarterController choice) async {
    if (_editing || !choice.canEdit) return;
    _editing = true;
    final next = await reviewStarter(context, choice.batch);
    _editing = false;
    if (mounted && choice.canEdit && next != null) await choice.calculate(next);
  }

  @override
  void dispose() {
    for (final choice in _choices) {
      choice.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final filter = widget.filter;
    final writing = _choices.any((choice) => choice.writing);
    final block =
        filter.block ??
        (filter.needsClarification ? StarterBlock.clarify : null);
    return PopScope(
      canPop: !writing,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(18, 12, 18, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(l.starterPlanTitle, style: starterType(24)),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: SingleChildScrollView(
                key: const Key('starter-plan-dishes'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    if (block != null) StarterNotice(block, inRecipe: true),
                    if (_excluded.isNotEmpty)
                      FoodPreferenceNotice(
                        title: l.mealPlanMissingMeals(
                          _excluded
                              .map(
                                (slot) => mealPlanSlotLabel(context, slot.name),
                              )
                              .join(', '),
                        ),
                        message: l.suggestionExcluded,
                      ),
                    if (widget.slots.contains(MealPlanSlot.snack))
                      FoodPreferenceNotice(message: l.starterPlanSnack),
                    if (_choices.isNotEmpty)
                      Text(
                        l.starterPlanIntro,
                        style: starterType(
                          15,
                          height: 1.34,
                          weight: FontWeight.w500,
                          color: softInk,
                        ),
                      ),
                    for (final choice in _choices)
                      _Dish(
                        key: ValueKey(choice.batch.template),
                        choice: choice,
                        edit: () => _edit(choice),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Semantics(
              identifier: 'starter-back-to-plan',
              child: FilledButton(
                key: const Key('starter-back-to-plan'),
                onPressed: writing ? null : () => Navigator.pop(context),
                child: Text(l.starterBackToPlan, textAlign: TextAlign.center),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Dish extends StatelessWidget {
  const _Dish({super.key, required this.choice, required this.edit});
  final StarterController choice;
  final VoidCallback edit;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final batch = choice.batch;
    final template = batch.template;
    final steps = batch.steps(l);
    return TarelinoPanel(
      radius: 24,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: SizedBox.square(
                    dimension: 76,
                    child: StarterArt.dish(template.recipe),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        mealPlanSlotLabel(context, template.slot.name),
                        style: starterType(14, color: spruce),
                      ),
                      Semantics(
                        header: true,
                        child: Text(batch.title(l), style: starterType(19)),
                      ),
                      Text(
                        '${l.recipeServings(batch.servings)} · ${l.starterTime(template.recipe.minutes)}',
                        style: starterType(
                          14,
                          color: softInk,
                          weight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            for (final item in batch.portions)
              Text(
                [
                  item.product.recipeLabel(l),
                  item.quantity(l, batch.servings),
                  ?batch.extraWeight(context, item.product, batch.servings),
                ].join(' · '),
                style: starterType(15, height: 1.24, weight: FontWeight.w500),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(l.starterHow, style: starterType(16, color: spruce)),
              children: [
                for (final (index, step) in steps.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      '${index + 1}. $step',
                      style: starterType(
                        15,
                        height: 1.36,
                        weight: FontWeight.w500,
                      ),
                    ),
                  ),
              ],
            ),
            StarterPanel(starter: choice, edit: edit, openSaved: false),
          ],
        ),
      ),
    );
  }
}
