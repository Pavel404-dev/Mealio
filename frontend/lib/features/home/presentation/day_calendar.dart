import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/l10n.dart';
import '../../food_log/domain/food_log.dart';
import '../../food_log/presentation/food_log_actions.dart';
import '../../meal_plan/domain/meal_plan_nutrition.dart';
import '../../meal_plan/presentation/meal_plan_result_widgets.dart';
import '../../nutrition/domain/nutrition_preferences.dart';
import '../../recipes/presentation/recipe_localization.dart';
import '../../starter/presentation/starter_widgets.dart';
import 'day_data.dart';
import 'day_meals.dart';
import 'day_nutrition.dart';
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
    required this.onDish,
    required this.onCreate,
    required this.onSaved,
    required this.onShopping,
    required this.onFullPlan,
  });
  final DayPlan? plan;
  final ValueChanged<DayDish> onDish;
  final VoidCallback onCreate, onSaved, onShopping, onFullPlan;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final items = plan?.meals ?? [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 13,
      children: [
        if (items.isEmpty)
          DecoratedBox(
            decoration: dayPanel(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(17, 12, 17, 20),
              child: Column(
                children: [
                  ClipOval(
                    child: SizedBox.square(
                      dimension: 92,
                      child: Image.asset('assets/tarelino/avatar-milo.webp'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    l.dayNoPlan,
                    textAlign: TextAlign.center,
                    style: dayType(18, weight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
        if (items.isNotEmpty) ...[
          for (final dish in items)
            _PlanItem(dish: dish, onTap: () => onDish(dish)),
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
  const _PlanItem({required this.dish, required this.onTap});
  final DayDish dish;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final energy = dish.meal?.nutrition?.calories;
    return DecoratedBox(
      decoration: dayPanel(),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(17),
                  child: SizedBox.square(
                    dimension: 75,
                    child: DayPhoto(dish: dish),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        mealPlanSlotLabel(context, dish.slot),
                        style: dayType(14, color: dayLeaf),
                      ),
                      Text(
                        dish.recipe?.title ?? l.recipeUnavailable,
                        style: dayType(17, weight: FontWeight.w700),
                      ),
                      if (dish.logged || energy != null)
                        Text(
                          dish.logged
                              ? l.mealPlanLogged
                              : '${dayNumber(context, energy!)} ${l.dayKcal}',
                          style: dayType(13, color: dayMuted),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  dish.logged
                      ? CupertinoIcons.checkmark_circle_fill
                      : CupertinoIcons.chevron_right,
                  size: 19,
                  color: dayLeaf,
                ),
              ],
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
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26),
            child: ColoredBox(
              color: dayLeaf,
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
                        const Icon(
                          CupertinoIcons.book,
                          size: 34,
                          color: dayLime,
                        ),
                      ],
                    ),
                  ),
                  DayNutrients(actual: total, targets: targets),
                ],
              ),
            ),
          ),
        ),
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
          Container(
            decoration: dayPanel(),
            padding: const EdgeInsets.all(22),
            child: Text(
              l.foodLogEmpty,
              style: dayType(16, color: dayMuted, weight: FontWeight.w500),
              textAlign: TextAlign.center,
            ),
          ),
        for (final entry in log.entries) _Entry(entry: entry, actions: actions),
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
                    '${entry.title}\n$time · $amount\n${l.recipeCalories(calories)}',
                onTap: actions.busy ? null : () => actions.edit(entry),
                excludeSemantics: true,
                child: InkWell(
                  key: Key('food-log-entry-${entry.id}'),
                  onTap: actions.busy ? null : () => actions.edit(entry),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 5,
                      children: [
                        Text(
                          '$time · $amount',
                          style: dayType(13, color: dayMuted),
                        ),
                        Text(
                          entry.title,
                          style: dayType(17, weight: FontWeight.w700),
                        ),
                        Text(
                          '$calories ${l.dayKcal}',
                          style: dayType(15, color: dayLeaf),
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
