import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../food_log/domain/food_log.dart';
import '../../food_log/presentation/food_log_day_provider.dart';
import '../../food_log/presentation/food_log_editor.dart';
import '../../meal_plan/domain/meal_plan_nutrition.dart';
import '../../nutrition/domain/nutrition_preferences.dart';
import '../../starter/presentation/starter_widgets.dart';
import 'day_style.dart';

class JournalTabs extends StatelessWidget {
  const JournalTabs({super.key, required this.weekly, required this.onChange});
  final bool weekly;
  final ValueChanged<bool> onChange;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Material(
      color: daySoft,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            for (final week in [false, true])
              Expanded(
                child: Semantics(
                  selected: week == weekly,
                  button: true,
                  identifier: week ? 'journal-week' : 'journal-day',
                  child: InkWell(
                    key: Key(week ? 'journal-week' : 'journal-day'),
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => onChange(week),
                    child: AnimatedContainer(
                      duration: starterMotion(context),
                      curve: dayEase,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      constraints: const BoxConstraints(minHeight: 43),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: week == weekly ? dayLeaf : Colors.transparent,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        week ? l.dayWeek : l.daySingle,
                        textAlign: TextAlign.center,
                        style: dayType(
                          15,
                          color: week == weekly ? Colors.white : dayMuted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Seven local calendar days ending on the date in the journal header.
/// The repository builds each local day's actual UTC bounds, including DST.
List<FoodLogDayRequest> weekRequests(FoodLogDayRequest end) => [
  for (int d = 6; d >= 0; d--)
    if (!DateUtils.addDaysToDate(end.date, -d).isBefore(DateTime(1900)))
      (date: DateUtils.addDaysToDate(end.date, -d), lifetime: end.lifetime),
];

class JournalWeek extends ConsumerStatefulWidget {
  const JournalWeek({
    super.key,
    required this.end,
    required this.targets,
    required this.onDay,
    required this.onEnd,
  });
  final FoodLogDayRequest end;
  final NutritionTargets? targets;
  final ValueChanged<DateTime> onDay, onEnd;
  @override
  ConsumerState<JournalWeek> createState() => _JournalWeekState();
}

class _JournalWeekState extends ConsumerState<JournalWeek> {
  int _metric = 0;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final requests = weekRequests(widget.end);
    // Reuse the selected day's provider. Leaving this tab cancels unused days.
    final values = [
      for (final request in requests) ref.watch(foodLogDayProvider(request)),
    ];
    final failed = [
      for (final (i, value) in values.indexed)
        if (value.hasError) requests[i],
    ];
    final today = DateUtils.dateOnly(DateTime.now());
    final end = widget.end.date;
    final previous = DateUtils.addDaysToDate(end, -7),
        next = DateUtils.addDaysToDate(end, 7);
    final locale = Localizations.localeOf(context).toString();
    final dates = DateFormat.MMMd(locale);
    final material = MaterialLocalizations.of(context);
    return Column(
      spacing: 14,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          child: Row(
            children: [
              IconButton(
                key: const Key('journal-prev'),
                tooltip: material.previousPageTooltip,
                icon: const Icon(CupertinoIcons.chevron_left),
                onPressed: previous.isBefore(DateTime(1900))
                    ? null
                    : () => widget.onEnd(previous),
              ),
              Expanded(
                child: Text(
                  '${dates.format(requests.first.date)} – ${dates.format(end)}',
                  textAlign: TextAlign.center,
                  style: dayType(16),
                ),
              ),
              IconButton(
                key: const Key('journal-next'),
                tooltip: material.nextPageTooltip,
                icon: const Icon(CupertinoIcons.chevron_right),
                onPressed: !end.isBefore(today)
                    ? null
                    : () => widget.onEnd(next.isAfter(today) ? today : next),
              ),
            ],
          ),
        ),
        if (values.any((v) => v.isLoading))
          LoadingShimmer(child: Container(height: 244, decoration: dayPanel()))
        else if (failed.isNotEmpty)
          DayGroup(
            children: [
              DayLink(
                icon: CupertinoIcons.refresh,
                label: l.retry,
                subtitle:
                    values.firstWhere((v) => v.hasError).error is FoodLogFailure
                    ? (values.firstWhere((v) => v.hasError).error
                              as FoodLogFailure)
                          .localized(l)
                    : l.unexpectedError,
                onTap: () {
                  for (final f in failed) {
                    ref.invalidate(foodLogDayProvider(f));
                  }
                },
              ),
            ],
          )
        else
          _chart(context, requests, [
            for (final v in values) v.requireValue,
          ], locale),
      ],
    );
  }

  Widget _chart(
    BuildContext context,
    List<FoodLogDayRequest> requests,
    List<FoodLogDay> days,
    String locale,
  ) {
    final l = context.l10n;
    final target = widget.targets;
    final name = [l.dayKcal, l.dayProtein, l.dayFat, l.dayCarbs];
    final goals = [
      target?.calories,
      target?.protein,
      target?.fat,
      target?.carbs,
    ];
    final goal = goals[_metric];
    final color = [
      dayLime,
      dayLime,
      const Color(0xffffb677),
      const Color(0xffd1ccff),
    ][_metric];
    double amount(MealPlanNutrition n) =>
        [n.calories, n.proteinG, n.fatG, n.carbsG][_metric];
    final entries = [
      for (final day in days)
        if (day.entries.isNotEmpty) amount(day.nutrition),
    ];
    final highest = entries
        .fold<double>(goal?.toDouble() ?? 1, math.max)
        .clamp(1.0, double.infinity)
        .toDouble();
    final average = entries.isEmpty
        ? null
        : entries.reduce((a, b) => a + b) / entries.length;
    final unit = _metric == 0 ? l.dayKcal : l.dayGram;
    final weekdays = DateFormat.E(locale);
    Widget graph(BuildContext context, BoxConstraints box) {
      // Switch axes on narrow screens so all days fit and each remains a
      // full Android touch target, even with large system text.
      final compact =
          box.maxWidth < days.length * kMinInteractiveDimension ||
          MediaQuery.textScalerOf(context).scale(13) > 24;
      const labelWidth = 78.0;
      const plotHeight = 120.0;
      final captionHeight = entries.isEmpty
          ? 0.0
          : MediaQuery.textScalerOf(context).scale(21);
      final numberWidth = entries.isEmpty ? 0.0 : 62.0;
      final span = math.max(
        0.0,
        (compact ? box.maxWidth - labelWidth - numberWidth : plotHeight) - 10,
      );
      Widget dayButton(int i) {
        final day = days[i];
        final date = requests[i].date;
        final value = amount(day.nutrition);
        final missing = day.entries.isEmpty;
        final caption = missing
            ? l.dayNoLog
            : '${dayNumber(context, value)} $unit';
        final label =
            '${MaterialLocalizations.of(context).formatFullDate(date)}, $caption';
        final length = missing ? 5.0 : math.max(7.0, span * value / highest);
        final number = FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            missing
                ? '—'
                : dayNumber(context, value, decimals: _metric == 0 ? 0 : 1),
            key: Key('week-value-$i'),
            style: dayType(13, color: missing ? dayMint : Colors.white),
          ),
        );
        final bar = TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: length),
          duration: starterMotion(context, 390 + i * 22),
          curve: dayEase,
          builder: (context, extent, _) => Container(
            width: compact ? extent : 22,
            height: compact ? 17 : extent,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              gradient: LinearGradient(
                begin: compact ? Alignment.centerLeft : Alignment.bottomCenter,
                end: compact ? Alignment.centerRight : Alignment.topCenter,
                colors: missing
                    ? const [Colors.white24, Colors.white24]
                    : [
                        color.withValues(alpha: .77),
                        Color.lerp(color, Colors.white, .2)!,
                      ],
              ),
            ),
          ),
        );
        final weekday = weekdays.format(date);
        void open() => widget.onDay(date);
        return Semantics(
          button: true,
          label: label,
          excludeSemantics: true,
          onTap: open,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            key: Key('week-day-$i'),
            onTap: open,
            child: compact
                ? SizedBox(
                    height: kMinInteractiveDimension,
                    child: Row(
                      children: [
                        SizedBox(
                          width: labelWidth,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '$weekday ${date.day}',
                                style: dayType(14, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: bar,
                          ),
                        ),
                        if (entries.isNotEmpty)
                          SizedBox(width: numberWidth, child: number),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      if (entries.isNotEmpty)
                        SizedBox(height: captionHeight, child: number),
                      SizedBox(
                        height: plotHeight,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: bar,
                        ),
                      ),
                      const SizedBox(height: 8),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          weekday,
                          style: dayType(12, color: dayMint),
                        ),
                      ),
                      Text(
                        '${date.day}',
                        style: dayType(13, color: Colors.white),
                      ),
                    ],
                  ),
          ),
        );
      }

      final marker = span * (goal ?? 0) / highest;
      return Stack(
        children: [
          if (marker > 0)
            Positioned(
              left: compact ? labelWidth + marker : 0,
              right: compact ? null : 0,
              top: compact ? 0 : captionHeight + plotHeight - marker,
              bottom: compact ? 0 : null,
              child: IgnorePointer(
                child: RotatedBox(
                  quarterTurns: compact ? 1 : 0,
                  child: const CustomPaint(painter: _GoalLine()),
                ),
              ),
            ),
          if (compact)
            Column(children: List.generate(days.length, dayButton))
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int i = 0; i < days.length; i++)
                  Expanded(child: dayButton(i)),
              ],
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Wrap(
          spacing: 7,
          runSpacing: 4,
          children: [
            for (final (index, label) in name.indexed)
              ChoiceChip(
                key: Key('metric-$index'),
                selected: _metric == index,
                showCheckmark: false,
                selectedColor: dayLeaf,
                backgroundColor: Colors.white,
                shape: const StadiumBorder(),
                side: const BorderSide(color: dayLine),
                onSelected: (_) => setState(() => _metric = index),
                label: Text(
                  label,
                  style: dayType(
                    14,
                    color: _metric == index ? Colors.white : dayLeaf,
                  ),
                ),
              ),
          ],
        ),
        TarelinoPanel(
          dark: true,
          radius: 28,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 20, 4, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.dayAverage, style: dayType(15, color: dayMint)),
                      Arrive(
                        key: ValueKey(_metric),
                        offset: const Offset(0, 7),
                        child: Text(
                          average == null
                              ? '—'
                              : '${dayNumber(context, average, decimals: 1)} $unit',
                          key: const Key('journal-average'),
                          style: dayType(
                            30,
                            color: Colors.white,
                            weight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Text(
                        l.dayLoggedDays('${entries.length}'),
                        style: dayType(14, color: dayMint),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 19),
                LayoutBuilder(builder: graph),
              ],
            ),
          ),
        ),
        Text(
          entries.isEmpty
              ? l.dayNoWeek
              : goal == null
              ? l.dayMethodBasic
              : l.dayMethod,
          style: dayType(14, color: dayMuted, weight: FontWeight.w500),
        ),
      ],
    );
  }
}

class _GoalLine extends CustomPainter {
  const _GoalLine();
  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = Colors.white70
      ..strokeWidth = 1.5;
    for (double x = 0; x < size.width; x += 9) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(math.min(x + 5, size.width), 0),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_GoalLine oldDelegate) => false;
}
