import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../meal_plan/presentation/meal_plan_result_widgets.dart';
import '../../starter/domain/starter_recipe.dart';
import '../../starter/presentation/starter_art.dart';
import '../../starter/presentation/starter_labels.dart';
import '../../starter/presentation/starter_widgets.dart';
import 'day_data.dart';
import 'day_style.dart';

class DayMenu extends StatefulWidget {
  const DayMenu({
    super.key,
    required this.plan,
    required this.preferences,
    required this.onOpen,
    required this.onFavorite,
    required this.onMark,
    required this.onDetails,
    required this.onPlan,
    required this.onTime,
    required this.busy,
  });
  final DayPlan? plan;
  final DayPreferences preferences;
  final ValueChanged<DayDish> onOpen, onFavorite, onMark, onDetails;
  final VoidCallback onPlan;
  final ValueChanged<DayDish> onTime;
  final bool busy;
  @override
  State<DayMenu> createState() => _DayMenuState();
}

class _DayMenuState extends State<DayMenu> {
  String? _slot;
  int _direction = 1;
  int _current(List<DayDish> meals) {
    final index = meals.indexWhere((m) => m.slot == _slot);
    if (index >= 0) return index;
    if (widget.plan != null) return widget.plan!.next;
    final hour = DateTime.now().hour;
    return hour < 11
        ? 0
        : hour < 15
        ? 1
        : hour < 18
        ? 2
        : 3;
  }

  @override
  void didUpdateWidget(DayMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plan?.id != widget.plan?.id) _slot = null;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final plan = widget.plan;
    final meals = plan?.meals ?? DayDish.suggestions;
    final current = _current(meals);
    final dish = meals[current];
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
        _direction = (index - current).sign;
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
        _Slots(meals: meals, current: current, onChanged: choose),
        const SizedBox(height: 9),
        GestureDetector(
          onHorizontalDragEnd: (details) {
            final speed = details.primaryVelocity ?? 0;
            if (speed.abs() > 120) choose(current - speed.sign.toInt());
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26),
            child: AnimatedSwitcher(
              duration: starterMotion(context, 270),
              switchInCurve: dayEase,
              switchOutCurve: Curves.easeOut,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: Offset(.065 * _direction, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: DayMealCard(
                key: ValueKey((dish.reference, dish.slot)),
                scheduled: widget.preferences.timeFor(dish.slot),
                onTime: () => widget.onTime(dish),
                dish: dish,
                busy: widget.busy,
                favorite: widget.preferences.favorites.contains(dish.reference),
                onOpen: () => widget.onOpen(dish),
                onFavorite: () => widget.onFavorite(dish),
                onMark: () => widget.onMark(dish),
                onDetails: () => widget.onDetails(dish),
              ),
            ),
          ),
        ),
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
        padding: const EdgeInsets.all(4),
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
                        vertical: 6,
                      ),
                      constraints: const BoxConstraints(minHeight: 40),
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
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: dayLeaf,
                          borderRadius: BorderRadius.circular(15),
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
    required this.favorite,
    required this.busy,
    required this.onOpen,
    required this.onFavorite,
    required this.onMark,
    required this.onDetails,
  });
  final DayDish dish;
  final TimeOfDay? scheduled;
  final VoidCallback onTime;
  final bool favorite, busy;
  final VoidCallback onOpen, onFavorite, onMark, onDetails;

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
            onFavorite: onFavorite,
            favorite: favorite,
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
                        backgroundColor: dayLeaf,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 51),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 11,
                        ),
                        textStyle: dayType(16, color: Colors.white),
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
    required this.onFavorite,
    required this.favorite,
  });
  final DayDish dish;
  final TimeOfDay? scheduled;
  final VoidCallback onTime;
  final VoidCallback onOpen, onFavorite;
  final bool favorite;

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
                stops: const [0, .23, .48, .88, 1],
                colors: const [
                  Color(0x1c0b2011),
                  Colors.transparent,
                  Color(0x7a091712),
                  Color(0xd7071810),
                  Color(0xe3071810),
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
                minHeight: (MediaQuery.sizeOf(context).width * .393).clamp(
                  150,
                  216,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 250),
                    child: Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: dayType(
                        21.5,
                        weight: FontWeight.w700,
                        color: Colors.white,
                        height: 1.13,
                      ).copyWith(letterSpacing: -.8),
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
          child: IconButton.filled(
            key: const Key('day-favorite'),
            tooltip: favorite ? l.dayRemoveFav : l.dayAddFav,
            onPressed: onFavorite,
            style: IconButton.styleFrom(
              minimumSize: const Size.square(46),
              backgroundColor: const Color(0xfafdfdf7),
            ),
            icon: AnimatedSwitcher(
              duration: starterMotion(context),
              transitionBuilder: (child, a) =>
                  ScaleTransition(scale: a, child: child),
              child: Icon(
                favorite ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                key: ValueKey(favorite),
                size: 23,
                color: favorite ? const Color(0xffc44234) : dayInk,
              ),
            ),
          ),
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
