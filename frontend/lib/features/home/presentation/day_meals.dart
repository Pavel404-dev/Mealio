import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../meal_plan/presentation/meal_plan_result_widgets.dart';
import '../../starter/domain/starter_recipe.dart';
import '../../starter/presentation/recipe_heart.dart';
import '../../starter/presentation/starter_art.dart';
import '../../starter/presentation/starter_filter.dart';
import '../../starter/presentation/starter_labels.dart';
import '../../starter/presentation/starter_notice.dart';
import '../../starter/presentation/starter_widgets.dart';
import 'day_data.dart';
import 'day_preferences.dart';
import 'day_style.dart';
import 'meal_pager.dart';

class DayMenu extends ConsumerStatefulWidget {
  const DayMenu({
    super.key,
    required this.plan,
    required this.preferences,
    required this.onOpen,
    required this.onMark,
    required this.onDetails,
    required this.onPlan,
    required this.onTime,
    required this.busy,
  });
  final DayPlan? plan;
  final DayPreferences preferences;
  final ValueChanged<DayDish> onOpen, onMark, onDetails;
  final VoidCallback onPlan;
  final ValueChanged<DayDish> onTime;
  final bool busy;
  @override
  ConsumerState<DayMenu> createState() => _DayMenuState();
}

class _DayMenuState extends ConsumerState<DayMenu> {
  String? _slot;
  int _current(List<DayDish> meals) {
    final index = meals.indexWhere((m) => m.slot == _slot);
    if (index >= 0) return index;
    if (widget.plan != null) return widget.plan!.next;
    final hour = DateTime.now().hour;
    final slot = hour < 11
        ? 'breakfast'
        : hour < 15
        ? 'lunch'
        : hour < 18
        ? 'snack'
        : 'dinner';
    final suggested = meals.indexWhere((meal) => meal.slot == slot);
    return suggested < 0 ? 0 : suggested;
  }

  @override
  void didUpdateWidget(DayMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plan?.id != widget.plan?.id ||
        (widget.plan?.logged ?? 0) > (oldWidget.plan?.logged ?? 0)) {
      _slot = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final plan = widget.plan;
    final filter = plan == null ? ref.watch(starterFilterProvider) : null;
    final meals =
        plan?.meals ??
        [
          for (final meal in DayDish.suggestions)
            if (filter!.allows(meal.idea!)) meal,
        ];
    final current = meals.isEmpty ? 0 : _current(meals);
    final heading = plan == null
        ? l.dayIdeas
        : plan.complete
        ? l.dayComplete
        : l.dayTodayPlan;
    void choose(int index) {
      if (widget.busy ||
          index < 0 ||
          index >= meals.length ||
          index == current) {
        return;
      }
      setState(() {
        _slot = meals[index].slot;
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: 2,
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 9,
                runSpacing: 4,
                children: [
                  Text(heading, style: dayType(19.5, weight: FontWeight.w700)),
                  if (plan != null)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: dayMint,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Text(
                          '${plan.logged}/${meals.length}',
                          style: dayType(13, color: dayLeaf),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const Key('day-full-plan'),
                  onPressed: widget.onPlan,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    minimumSize: const Size(0, 44),
                  ),
                  child: Text(
                    plan == null ? l.dayMakePlan : l.dayFullPlan,
                    textAlign: TextAlign.end,
                    style: dayType(15, color: dayLeaf),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        if (meals.isEmpty)
          StarterNotice(filter?.block ?? StarterBlock.excluded)
        else ...[
          if (filter?.needsClarification == true) ...[
            const StarterNotice(StarterBlock.clarify),
            const SizedBox(height: 8),
          ],
          _Slots(meals: meals, current: current, onChanged: choose),
          const SizedBox(height: 9),
          MealPager(
            key: ValueKey(plan?.id ?? meals.map((meal) => meal.slot).join(',')),
            current: current,
            count: meals.length,
            enabled: !widget.busy,
            onChanged: choose,
            itemBuilder: (context, index) {
              final item = meals[index];
              return DayMealCard(
                key: ValueKey((item.reference, item.slot)),
                scheduled: widget.preferences.timeFor(item.slot),
                onTime: () => widget.onTime(item),
                dish: item,
                busy: widget.busy,
                onOpen: () => widget.onOpen(item),
                onMark: () => widget.onMark(item),
                onDetails: () => widget.onDetails(item),
              );
            },
          ),
        ],
      ],
    );
  }
}

class _Slots extends StatelessWidget {
  const _Slots({
    required this.meals,
    required this.current,
    required this.onChanged,
  });
  final List<DayDish> meals;
  final int current;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final count = meals.length;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: daySoft,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: dayLine),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: LayoutBuilder(
          builder: (context, box) {
            final rows =
                count >= 3 &&
                (box.maxWidth / count < 71 ||
                    MediaQuery.textScalerOf(context).scale(14) > 17);
            final columns = rows ? 2 : count;
            Widget slot(int i) {
              final active = i == current;
              final dish = meals[i];
              final label = mealPlanSlotLabel(context, dish.slot);
              return Semantics(
                selected: active,
                button: true,
                identifier: 'day-slot-${dish.slot}',
                label: dish.logged
                    ? '$label, ${context.l10n.mealPlanLogged}'
                    : label,
                onTap: () => onChanged(i),
                excludeSemantics: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: Key('day-slot-${dish.slot}'),
                    borderRadius: BorderRadius.circular(15),
                    onTap: () => onChanged(i),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 10,
                      ),
                      constraints: const BoxConstraints(
                        minHeight: kMinInteractiveDimension,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (dish.logged)
                            Icon(
                              Icons.check_rounded,
                              color: active ? Colors.white : dayLeaf,
                              size: 14,
                            ),
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                label,
                                style: dayType(
                                  14,
                                  weight: active
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: active ? Colors.white : dayMuted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }

            final rowCount = (count / columns).ceil();
            return Stack(
              children: [
                Positioned.fill(
                  child: AnimatedAlign(
                    duration: starterMotion(context, 310),
                    curve: dayEase,
                    alignment: Alignment(
                      columns == 1
                          ? 0
                          : 2 * (current % columns) / (columns - 1) - 1,
                      rowCount == 1
                          ? 0
                          : 2 * (current ~/ columns) / (rowCount - 1) - 1,
                    ),
                    child: FractionallySizedBox(
                      widthFactor: 1 / columns,
                      heightFactor: 1 / rowCount,
                      // Inset the pill, keeping the whole row tappable.
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: dayLeaf,
                            borderRadius: BorderRadius.circular(15),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Column(
                  children: [
                    for (int start = 0; start < count; start += columns)
                      Row(
                        children: [
                          for (int i = start; i < start + columns; i++)
                            Expanded(
                              child: i < count
                                  ? slot(i)
                                  : const SizedBox.shrink(),
                            ),
                        ],
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class DayMealCard extends StatelessWidget {
  const DayMealCard({
    super.key,
    required this.scheduled,
    required this.onTime,
    required this.dish,
    required this.busy,
    required this.onOpen,
    required this.onMark,
    required this.onDetails,
  });
  final DayDish dish;
  final TimeOfDay? scheduled;
  final VoidCallback onTime;
  final bool busy;
  final VoidCallback onOpen, onMark, onDetails;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final isIdea = dish.idea != null;
    final canLog = dish.meal?.id != null && dish.recipe != null && !dish.logged;
    final label = isIdea
        ? l.mealPlanOpenRecipe
        : dish.logged
        ? l.mealPlanLogged
        : canLog
        ? l.mealPlanMarkEaten
        : l.mealPlanOpenRecipe;
    return Material(
      color: Colors.white,
      child: Column(
        children: [
          _DishCover(
            scheduled: scheduled,
            onTime: onTime,
            dish: dish,
            onOpen: onOpen,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    identifier: 'day-meal-action',
                    child: FilledButton.icon(
                      key: const Key('day-meal-action'),
                      onPressed: busy
                          ? null
                          : canLog || dish.logged
                          ? onMark
                          : onOpen,
                      icon: Icon(
                        canLog || dish.logged
                            ? CupertinoIcons.checkmark_circle
                            : CupertinoIcons.book,
                        size: 20,
                      ),
                      label: ActionCaption(
                        label: label,
                        pending: l.loadingContent,
                        busy: busy,
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: dish.logged ? dayMint : dayLeaf,
                        foregroundColor: dish.logged ? dayLeaf : Colors.white,
                        minimumSize: const Size(0, 51),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 11,
                        ),
                        textStyle: dayType(
                          16,
                          color: dish.logged ? dayLeaf : Colors.white,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(19),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                IconButton.filled(
                  key: const Key('day-meal-details'),
                  onPressed: busy ? null : onDetails,
                  tooltip: isIdea ? l.starterTitle : l.dayDetails,
                  style: IconButton.styleFrom(
                    backgroundColor: daySoft,
                    foregroundColor: dayLeaf,
                    minimumSize: const Size.square(51),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                  icon: Icon(
                    isIdea
                        ? CupertinoIcons.search
                        : CupertinoIcons.slider_horizontal_3,
                    size: 22,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DishCover extends StatelessWidget {
  const _DishCover({
    required this.scheduled,
    required this.onTime,
    required this.dish,
    required this.onOpen,
  });
  final DayDish dish;
  final TimeOfDay? scheduled;
  final VoidCallback onTime;
  final VoidCallback onOpen;

  Widget _meta(IconData icon, String label, {Color color = Colors.white}) =>
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(label, style: dayType(14, color: Colors.white)),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final title =
        dish.entry?.title ??
        dish.idea?.title(l) ??
        dish.recipe?.title ??
        l.recipeUnavailable;
    final servings = dish.idea != null
        ? 1.0
        : dish.entry?.servings ?? dish.meal?.servings;
    final kcal =
        dish.entry?.nutrition.calories ?? dish.meal?.nutrition?.calories;
    return Stack(
      children: [
        Positioned.fill(child: DayPhoto(dish: dish)),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, .17, .49, .88, 1],
                colors: const [
                  Color(0x1c0b2011),
                  Colors.transparent,
                  Color(0x99091712),
                  Color(0xd7071810),
                  Color(0xf2031913),
                ],
              ),
            ),
          ),
        ),
        Semantics(
          button: true,
          identifier: 'day-open-dish',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            key: const Key('day-open-dish'),
            onTap: onOpen,
            child: Container(
              alignment: Alignment.bottomLeft,
              padding: const EdgeInsets.fromLTRB(19, 68, 16, 16),
              constraints: BoxConstraints(
                minHeight: (MediaQuery.sizeOf(context).width * .445).clamp(
                  161,
                  216,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 288),
                    child: Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style:
                          dayType(
                            22.5,
                            weight: FontWeight.w700,
                            color: Colors.white,
                            height: 1.13,
                          ).copyWith(
                            letterSpacing: -.8,
                            shadows: const [
                              Shadow(
                                color: Color(0x94031510),
                                offset: Offset(0, 1.5),
                                blurRadius: 6,
                              ),
                            ],
                          ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 14,
                    runSpacing: 7,
                    children: [
                      if (kcal != null)
                        _meta(
                          CupertinoIcons.flame,
                          '${dayNumber(context, kcal)} ${l.dayKcal}',
                          color: const Color(0xffffbf7c),
                        ),
                      if (dish.minutes case final minutes?)
                        _meta(CupertinoIcons.clock, l.starterTime(minutes)),
                      if (servings != null)
                        _meta(
                          Icons.restaurant_rounded,
                          servings == 1
                              ? l.dayOneServing
                              : l.dayServings(dayNumber(context, servings)),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          top: 6,
          left: 14,
          right: 68,
          child: Align(
            alignment: Alignment.centerLeft,
            child: _MealTime(dish: dish, suggested: scheduled, onTime: onTime),
          ),
        ),
        Positioned(
          top: 8,
          right: 9,
          child: RecipeHeart(id: 'day-favorite', reference: dish.reference),
        ),
      ],
    );
  }
}

class _MealTime extends StatelessWidget {
  const _MealTime({
    required this.dish,
    required this.suggested,
    required this.onTime,
  });
  final DayDish dish;
  final TimeOfDay? suggested;
  final VoidCallback onTime;

  @override
  Widget build(BuildContext context) {
    final entry = dish.entry;
    final time = dish.logged
        ? entry == null
              ? null
              : TimeOfDay.fromDateTime(entry.consumedAt.toLocal())
        : suggested;
    final editable = !dish.logged && time != null;
    final caption = time == null
        ? mealPlanSlotLabel(context, dish.slot)
        : MaterialLocalizations.of(
            context,
          ).formatTimeOfDay(time, alwaysUse24HourFormat: true);
    return Semantics(
      button: editable,
      label: editable ? '${context.l10n.dayUsualTime} · $caption' : caption,
      onTap: editable ? onTime : null,
      excludeSemantics: true,
      child: InkWell(
        key: const Key('day-slot-time'),
        borderRadius: BorderRadius.circular(26),
        onTap: editable ? onTime : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xfafdfcf0),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      dish.logged
                          ? CupertinoIcons.checkmark_circle
                          : CupertinoIcons.clock,
                      size: 17,
                      color: dayLeaf,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: dayType(14),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The recipe API has no image field. Only use a dish photo when it belongs
/// to the built-in recipe. Other meals get neutral Tarelino artwork.
class DayPhoto extends StatelessWidget {
  const DayPhoto({super.key, required this.dish});
  final DayDish dish;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final known =
        dish.idea ??
        StarterRecipe.values
            .where((r) => r.title(l) == dish.recipe?.title)
            .firstOrNull;
    if (known != null) return StarterArt.dish(known);
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff367d59), Color(0xff96c682)],
        ),
      ),
      child: Align(
        alignment: const Alignment(.5, .4),
        child: Image.asset(
          'assets/tarelino/inspect.webp',
          filterQuality: FilterQuality.high,
        ),
      ),
    );
  }
}
