import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../food_log/domain/food_log.dart';
import '../../food_log/presentation/food_log_actions.dart';
import '../../meal_plan/domain/meal_plan_nutrition.dart';
import '../../meal_plan/presentation/meal_plan_result_widgets.dart';
import '../../nutrition/domain/nutrition_preferences.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../../pantry/presentation/ingredient_art.dart';
import '../../starter/domain/starter_recipe.dart';
import '../../starter/presentation/starter_art.dart';
import '../../starter/presentation/starter_labels.dart';
import '../../starter/presentation/starter_widgets.dart';
import 'day_data.dart';
import 'day_meals.dart';
import 'day_nutrition.dart';
import 'day_preferences.dart';
import 'day_shortcuts.dart';
import 'day_style.dart';

class DayStrip extends StatelessWidget {
  const DayStrip({
    super.key,
    required this.date,
    required this.onChange,
    this.allowFuture = false,
  });
  final DateTime date;
  final ValueChanged<DateTime> onChange;
  final bool allowFuture;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final language = Localizations.localeOf(context).toString();
      final count =
          box.maxWidth < 7 * kMinInteractiveDimension + 10 ||
              MediaQuery.textScalerOf(context).scale(14) > 18
          ? 5
          : 7;
      // Calculate calendar days, independent of DST or the time of day.
      DateTime calendar(DateTime d) => DateTime.utc(d.year, d.month, d.day);
      final selected = calendar(date);
      final last = allowFuture
          ? DateTime.utc(9999, 12, 31)
          : calendar(DateTime.now());
      final before = selected.difference(DateTime.utc(1900)).inDays;
      final after = last.difference(selected).inDays;
      final start = (count ~/ 2).clamp(count - 1 - after, before);
      return DecoratedBox(
        decoration: dayPanel(),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Row(
            children: [
              for (int i = 0; i < count; i++)
                Expanded(
                  child: _day(
                    context,
                    DateUtils.addDaysToDate(date, i - start),
                    language,
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  Widget _day(BuildContext context, DateTime day, String language) {
    final active = DateUtils.isSameDay(date, day);
    return Semantics(
      selected: active,
      button: true,
      label: MaterialLocalizations.of(context).formatFullDate(day),
      excludeSemantics: true,
      onTap: () => onChange(day),
      child: InkWell(
        key: ValueKey('day-date-${DateFormat("yyyy-MM-dd").format(day)}'),
        borderRadius: BorderRadius.circular(18),
        onTap: () => onChange(day),
        child: AnimatedContainer(
          duration: starterMotion(context),
          curve: dayEase,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
          decoration: BoxDecoration(
            color: active ? dayLeaf : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  DateFormat.E(language).format(day),
                  style: dayType(
                    12,
                    color: active ? dayMint : dayMuted,
                    weight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${day.day}',
                  style: dayType(
                    17,
                    color: active ? Colors.white : dayInk,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DayAgenda extends StatelessWidget {
  const DayAgenda({
    super.key,
    required this.plan,
    required this.preferences,
    required this.onDish,
    required this.onCreate,
    required this.onSaved,
    required this.onShopping,
    required this.onFullPlan,
  });
  final DayPlan? plan;
  final DayPreferences preferences;
  final ValueChanged<DayDish> onDish;
  final VoidCallback onCreate, onSaved, onShopping, onFullPlan;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final items = plan?.meals ?? const <DayDish>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 13,
      children: [
        if (items.isEmpty)
          NextStepPanel(
            title: l.dayNoPlan,
            artwork: const ToolArt(DayShortcut.plans, size: 102),
            action: Semantics(
              identifier: 'meal-plan-card',
              child: FilledButton.icon(
                key: const Key('meal-plan-card'),
                icon: const Icon(CupertinoIcons.add, size: 19),
                label: Text(l.dayMakePlan, textAlign: TextAlign.center),
                onPressed: onCreate,
              ),
            ),
          ),
        if (items.isNotEmpty) ...[
          for (final (index, dish) in items.indexed)
            Arrive(
              key: ValueKey((plan!.id, dish.meal?.id, dish.slot, index)),
              delay: index.clamp(0, 4) * 36,
              child: _PlanItem(
                dish: dish,
                onTap: () => onDish(dish),
                next: index == plan!.next && !dish.logged,
                usual: preferences.timeFor(dish.slot),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              l.dayPlanNote,
              style: dayType(14, color: dayMuted, weight: FontWeight.w500),
            ),
          ),
        ],
        DayGroup(
          children: [
            if (items.isNotEmpty)
              DayLink(
                icon: CupertinoIcons.calendar,
                label: l.dayOpenPlan,
                onTap: onFullPlan,
              ),
            if (items.isNotEmpty)
              DayLink(
                key: const Key('meal-plan-card'),
                identifier: 'meal-plan-card',
                icon: CupertinoIcons.add,
                label: l.dayMakePlan,
                onTap: onCreate,
              ),
            DayLink(
              icon: CupertinoIcons.folder,
              label: l.mealPlanSavedPlans,
              onTap: onSaved,
            ),
            DayLink(
              icon: CupertinoIcons.bag,
              label: l.shoppingList,
              onTap: onShopping,
            ),
          ],
        ),
      ],
    );
  }
}

class _PlanItem extends StatelessWidget {
  const _PlanItem({
    required this.dish,
    required this.onTap,
    required this.next,
    required this.usual,
  });
  final DayDish dish;
  final VoidCallback onTap;
  final bool next;
  final TimeOfDay? usual;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final energy = dish.meal?.nutrition?.calories;
    final stamp = dish.entry?.consumedAt.toLocal();
    final time = dish.logged
        ? (stamp == null ? null : TimeOfDay.fromDateTime(stamp))
        : usual;
    final label = time == null
        ? null
        : MaterialLocalizations.of(
            context,
          ).formatTimeOfDay(time, alwaysUse24HourFormat: true);
    final textColor = next ? Colors.white : dayInk;
    final accent = next ? dayLime : dayLeaf;
    final tight = MediaQuery.textScalerOf(context).scale(16) > 22;
    final slot = mealPlanSlotLabel(context, dish.slot);
    return PressFeedback(
      depth: .018,
      child: DecoratedBox(
        decoration: dayPanel(radius: 25),
        child: Material(
          color: next ? dayLeaf : Colors.white,
          borderRadius: BorderRadius.circular(25),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  if (!tight) ...[
                    ExcludeSemantics(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(17),
                        child: SizedBox.square(
                          dimension: next ? 90 : 74,
                          child: DayPhoto(dish: dish),
                        ),
                      ),
                    ),
                    const SizedBox(width: 13),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 5,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(slot, style: dayType(13, color: accent)),
                            if (label != null)
                              Semantics(
                                label: dish.logged
                                    ? label
                                    : '${l.dayUsualTime} · $label',
                                excludeSemantics: true,
                                child: Text(
                                  label,
                                  style: dayType(
                                    13,
                                    color: next ? dayMint : dayMuted,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        Text(
                          dish.entry?.title ??
                              dish.recipe?.title ??
                              l.recipeUnavailable,
                          style: dayType(
                            next ? 19 : 17,
                            color: textColor,
                            weight: FontWeight.w700,
                          ),
                        ),
                        if (dish.logged || energy != null)
                          Text(
                            dish.logged
                                ? l.mealPlanLogged
                                : '${dayNumber(context, energy!)} ${l.dayKcal}',
                            style: dayType(
                              14,
                              color: next ? dayMint : dayMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    dish.logged
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.chevron_right,
                    size: dish.logged ? 21 : 18,
                    color: accent,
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

class DayDiary extends StatelessWidget {
  const DayDiary({
    super.key,
    required this.log,
    required this.targets,
    required this.actions,
    required this.add,
  });
  final FoodLogDay log;
  final NutritionTargets? targets;
  final FoodLogControls actions;
  final VoidCallback add;

  String _spokenTotals(BuildContext context, MealPlanNutrition nutrition) {
    final l = context.l10n;
    return [
      l.foodLogDayTotals,
      l.recipeCalories(formatRecipeNumber(context, nutrition.calories)),
      l.recipeProtein(formatRecipeNumber(context, nutrition.proteinG)),
      l.recipeCarbs(formatRecipeNumber(context, nutrition.carbsG)),
      l.recipeFat(formatRecipeNumber(context, nutrition.fatG)),
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final total = log.nutrition;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 13,
      children: [
        Semantics(
          identifier: 'day-journal-totals',
          label: _spokenTotals(context, total),
          excludeSemantics: true,
          child: TarelinoPanel(
            dark: true,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 18,
                    horizontal: 15,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l.foodLogDayTotals,
                              style: dayType(14, color: dayMint),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${dayNumber(context, total.calories)} ${l.dayKcal}',
                              style: dayType(
                                28,
                                weight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (MediaQuery.textScalerOf(context).scale(16) <= 23)
                        const ToolArt(DayShortcut.recipes, size: 74),
                    ],
                  ),
                ),
                DayNutrients(actual: total, targets: targets),
              ],
            ),
          ),
        ),
        if (log.entries.isNotEmpty)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            children: [
              Text(l.dayLogged, style: dayType(20, weight: FontWeight.w700)),
              TextButton.icon(
                key: const Key('journal-add'),
                onPressed: actions.busy ? null : add,
                icon: const Icon(Icons.add_rounded),
                label: Text(l.dayAddEntry),
              ),
            ],
          ),
        if (log.entries.isEmpty)
          NextStepPanel(
            title: l.foodLogEmpty,
            artwork: const ToolArt(DayShortcut.ideas, size: 85),
            action: FilledButton.icon(
              key: const Key('journal-add'),
              onPressed: actions.busy ? null : add,
              icon: const Icon(Icons.add_rounded),
              label: Text(l.dayAddEntry, textAlign: TextAlign.center),
            ),
          ),
        for (final (index, entry) in log.entries.indexed)
          Arrive(
            key: ValueKey(entry.id),
            delay: index.clamp(0, 3) * 27,
            child: _Entry(entry: entry, actions: actions),
          ),
      ],
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({required this.entry, required this.actions});
  final FoodLogEntry entry;
  final FoodLogControls actions;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final time = TimeOfDay.fromDateTime(
      entry.consumedAt.toLocal(),
    ).format(context);
    final number = dayNumber(context, entry.amount);
    final amount = entry.inGrams
        ? l.foodLogEntryGrams(number)
        : l.foodLogEntryServings(number);
    final calories = dayNumber(context, entry.nutrition.calories);
    return DecoratedBox(
      decoration: dayPanel(),
      child: Material(
        color: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(24),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                label:
                    '${entry.displayTitle(l)}\n$time · $amount\n${l.recipeCalories(calories)}',
                onTap: actions.busy ? null : () => actions.edit(entry),
                excludeSemantics: true,
                child: InkWell(
                  key: Key('food-log-entry-${entry.id}'),
                  onTap: actions.busy ? null : () => actions.edit(entry),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(13, 14, 4, 14),
                    child: Row(
                      children: [
                        if (MediaQuery.textScalerOf(context).scale(16) <
                            22) ...[
                          ExcludeSemantics(child: _EntryArt(entry: entry)),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 5,
                            children: [
                              Text(
                                '$time · $amount',
                                style: dayType(13, color: dayMuted),
                              ),
                              Text(
                                entry.displayTitle(l),
                                style: dayType(17, weight: FontWeight.w700),
                              ),
                              Text(
                                '$calories ${l.dayKcal}',
                                style: dayType(15, color: dayLeaf),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              key: Key('food-log-delete-${entry.id}'),
              tooltip: l.foodLogDeleteTitle,
              onPressed: actions.busy ? null : () => actions.delete(entry),
              icon: const Icon(CupertinoIcons.trash, size: 19, color: dayMuted),
            ),
            const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }
}

class _EntryArt extends StatelessWidget {
  const _EntryArt({required this.entry});
  final FoodLogEntry entry;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final recipe = entry.source == FoodLogSource.recipe
        ? StarterRecipe.values
              .where(
                (r) =>
                    r.title(l) == entry.title ||
                    (r == StarterRecipe.toast &&
                        entry.title == l.toastOneTitle),
              )
              .firstOrNull
        : null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(17),
      child: ColoredBox(
        color: daySoft,
        child: SizedBox.square(
          dimension: 62,
          child: switch (entry.source) {
            FoodLogSource.ingredient => IngredientArt(entry.title, size: 62),
            FoodLogSource.recipe =>
              recipe != null
                  ? StarterArt.dish(recipe)
                  : const ToolArt(DayShortcut.recipes),
            FoodLogSource.meal => const Icon(
              Icons.restaurant_rounded,
              color: dayLeaf,
              size: 27,
            ),
          },
        ),
      ),
    );
  }
}
