import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../auth/presentation/milo_scene.dart';
import '../../meal_plan/domain/meal_plan_nutrition.dart';
import '../../nutrition/domain/nutrition_preferences.dart';
import '../../starter/presentation/starter_widgets.dart';
import 'day_style.dart';

double _fraction(double? actual, int? goal) =>
    actual == null || goal == null || goal <= 0
    ? 0
    : (actual / goal).clamp(0, 1).toDouble();

/// Only the diary supplies actual intake. A missing day is not an empty day.
class DayNutrition extends StatefulWidget {
  const DayNutrition({
    super.key,
    required this.actual,
    required this.targets,
    required this.loading,
    required this.onGoal,
    required this.paused,
    required this.onPause,
    required this.complete,
  });
  final MealPlanNutrition? actual;
  final NutritionTargets? targets;
  final bool loading, paused, complete;
  final VoidCallback onPause, onGoal;
  @override
  State<DayNutrition> createState() => _DayNutritionState();
}

class _DayNutritionState extends State<DayNutrition> {
  bool _balance = false;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final value = widget.actual?.calories;
    final goal = widget.targets?.calories;
    final compare = goal != null && value != null;
    final balance = compare && _balance;
    final shown = balance ? (goal - value).abs() : value;
    final text = shown == null ? '—' : dayNumber(context, shown);
    final excess = compare && value > goal;
    final accent = excess
        ? const Color(0xffffb677)
        : balance
        ? const Color(0xff93f0d8)
        : dayLime;
    final dayLabel = balance
        ? (value > goal ? l.dayAboveGoal : l.dayEnergyLeft)
        : l.dayEaten;
    final targetLabel = goal != null
        ? l.dayEnergyGoal(dayNumber(context, goal))
        : widget.targets == null
        ? l.dayUnknown
        : l.dayGoal;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return DecoratedBox(
      decoration: dayPanel(radius: 31).copyWith(
        boxShadow: const [
          BoxShadow(
            color: Color(0x49143f35),
            offset: Offset(0, 10),
            blurRadius: 24,
            spreadRadius: -11,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(31),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(-1, -.38),
              end: Alignment(1, .38),
              colors: [Color(0xff123b30), Color(0xff125442), Color(0xff30765c)],
            ),
          ),
          child: CustomPaint(
            painter: _Halo(widget.complete),
            child: Column(
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    final size = math.min(177.0, box.maxWidth * .45);
                    final large =
                        MediaQuery.textScalerOf(context).scale(14) > 19;
                    final height = large ? size + 44 : size + 9;
                    return SizedBox(
                      height: height,
                      child: Stack(
                        children: [
                          Positioned(
                            right: box.maxWidth * -.025,
                            width: box.maxWidth * .605,
                            top: 2,
                            bottom: 0,
                            child: TickerMode(
                              enabled:
                                  !widget.paused &&
                                  (ModalRoute.isCurrentOf(context) ?? true),
                              child: IgnorePointer(
                                ignoring: widget.paused,
                                child: ExcludeSemantics(
                                  excluding: widget.paused || reduced,
                                  child: MiloScene(
                                    pose: widget.complete
                                        ? MiloPose.success
                                        : MiloPose.idle,
                                    top: 0,
                                    showBackdrop: false,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 0,
                            bottom: 0,
                            left: box.maxWidth * .04,
                            width: size,
                            child: Center(
                              child: Semantics(
                                button: true,
                                label:
                                    '$dayLabel $text ${l.dayKcal}, $targetLabel',
                                hint: compare
                                    ? (balance
                                          ? l.dayViewEaten
                                          : l.dayViewBalance)
                                    : l.nutritionSetup,
                                identifier: 'day-energy',
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  key: const Key('day-energy'),
                                  onTap: widget.loading
                                      ? null
                                      : compare
                                      ? () =>
                                            setState(() => _balance = !_balance)
                                      : widget.onGoal,
                                  child: ExcludeSemantics(
                                    child: SizedBox.square(
                                      dimension: size,
                                      child: TweenAnimationBuilder<double>(
                                        tween: Tween(
                                          begin: 0,
                                          end: _fraction(shown, goal),
                                        ),
                                        duration: starterMotion(context, 590),
                                        curve: dayEase,
                                        builder: (context, v, child) =>
                                            CustomPaint(
                                              painter: _Ring(v, accent),
                                              child: child,
                                            ),
                                        child: Center(
                                          child: widget.loading
                                              ? const LoadingShimmer(
                                                  child: SizedBox(
                                                    width: 72,
                                                    height: 66,
                                                    child: DecoratedBox(
                                                      decoration: BoxDecoration(
                                                        color: Colors.white,
                                                        borderRadius:
                                                            BorderRadius.all(
                                                              Radius.circular(
                                                                28,
                                                              ),
                                                            ),
                                                      ),
                                                    ),
                                                  ),
                                                )
                                              : FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: Padding(
                                                    padding: EdgeInsets.all(
                                                      size * .117,
                                                    ),
                                                    child: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Text(
                                                              dayLabel,
                                                              style: dayType(
                                                                14,
                                                                color:
                                                                    const Color(
                                                                      0xffdeeee1,
                                                                    ),
                                                                weight:
                                                                    FontWeight
                                                                        .w500,
                                                              ),
                                                            ),
                                                            if (compare) ...[
                                                              const SizedBox(
                                                                width: 3,
                                                              ),
                                                              const Icon(
                                                                Icons
                                                                    .repeat_rounded,
                                                                color: Color(
                                                                  0xffdeeee1,
                                                                ),
                                                                size: 14,
                                                              ),
                                                            ],
                                                          ],
                                                        ),
                                                        const SizedBox(
                                                          height: 3,
                                                        ),
                                                        Arrive(
                                                          key: ValueKey((
                                                            text,
                                                            balance,
                                                          )),
                                                          milliseconds: 235,
                                                          offset: const Offset(
                                                            0,
                                                            7,
                                                          ),
                                                          child: Text(
                                                            text,
                                                            style: dayType(
                                                              text.length > 5
                                                                  ? 25
                                                                  : size * .221,
                                                              color:
                                                                  Colors.white,
                                                              weight: FontWeight
                                                                  .w800,
                                                              height: 1.04,
                                                            ),
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          height: 3,
                                                        ),
                                                        Text(
                                                          l.dayKcal,
                                                          style: dayType(
                                                            14,
                                                            color: dayLime,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          height: 5,
                                                        ),
                                                        Text(
                                                          targetLabel,
                                                          style: dayType(
                                                            13,
                                                            color: const Color(
                                                              0xffe2efe2,
                                                            ),
                                                            weight:
                                                                FontWeight.w500,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (!reduced)
                            Positioned(
                              right: 5,
                              top: 4,
                              child: IconButton(
                                key: const Key('day-pause'),
                                tooltip: widget.paused
                                    ? l.dayPlayMotion
                                    : l.dayPauseMotion,
                                onPressed: widget.onPause,
                                icon: Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: const Color(0x6b0f362c),
                                    border: Border.all(
                                      color: const Color(0x3bffffff),
                                    ),
                                  ),
                                  child: Icon(
                                    widget.paused
                                        ? Icons.play_arrow_rounded
                                        : Icons.pause_rounded,
                                    size: 17,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
                DayNutrients(
                  actual: widget.actual,
                  targets: widget.targets,
                  balance: balance,
                  loading: widget.loading,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DayNutrients extends StatelessWidget {
  const DayNutrients({
    super.key,
    required this.actual,
    required this.targets,
    this.balance = false,
    this.loading = false,
    this.preview = false,
  });
  final MealPlanNutrition? actual;
  final NutritionTargets? targets;
  final bool balance, loading;
  final bool preview;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final channels = [
      (l.dayProtein, actual?.proteinG, targets?.protein, dayLime),
      (l.dayFat, actual?.fatG, targets?.fat, const Color(0xffffb677)),
      (l.dayCarbs, actual?.carbsG, targets?.carbs, const Color(0xffd1ccff)),
    ];
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xed143f34), Color(0xd9153f32)],
        ),
        border: Border(top: BorderSide(color: Color(0x27e6ffc6))),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(17, 12, 17, 14),
        child: LayoutBuilder(
          builder: (context, box) {
            final vertical =
                box.maxWidth < 250 ||
                MediaQuery.textScalerOf(context).scale(14) > 20;
            final bars = <Widget>[];
            for (final (name, amount, goal, color) in channels) {
              final change = balance && amount != null && goal != null;
              final value = change ? (goal - amount).abs() : amount;
              final number = value == null
                  ? '—'
                  : dayNumber(context, value, decimals: preview ? 2 : 1);
              final quantity = '${change && amount > goal ? "+" : ""}$number';
              final goalText = goal == null
                  ? ' ${l.dayGram}'
                  : ' / ${dayNumber(context, goal)} ${l.dayGram}';
              final label = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                    ),
                    child: const SizedBox.square(dimension: 6),
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      name,
                      style: dayType(
                        14,
                        color: const Color(0xffe3f0e5),
                        weight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              );
              final amountText = Arrive(
                key: ValueKey((quantity, change)),
                milliseconds: 255,
                offset: const Offset(0, 5),
                child: Text.rich(
                  TextSpan(
                    text: quantity,
                    style: dayType(
                      16.5,
                      color: Colors.white,
                      weight: FontWeight.w700,
                    ),
                    children: [
                      TextSpan(
                        text: goalText,
                        style: dayType(
                          13.5,
                          color: const Color(0xffd9ece3),
                          weight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              );
              bars.add(
                Semantics(
                  container: true,
                  label: preview
                      ? '$name, $quantity$goalText'
                      : '$name, ${change ? (amount > goal ? l.dayAboveGoal : l.dayEnergyLeft) : l.dayEaten} $quantity$goalText',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (vertical)
                        Wrap(
                          spacing: 12,
                          alignment: WrapAlignment.spaceBetween,
                          children: [label, amountText],
                        )
                      else ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(fit: BoxFit.scaleDown, child: label),
                        ),
                        const SizedBox(height: 3),
                        SizedBox(
                          height: MediaQuery.textScalerOf(context).scale(20),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: amountText,
                            ),
                          ),
                        ),
                      ],
                      if (goal != null && amount != null) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: ColoredBox(
                            color: const Color(0x29ffffff),
                            child: AnimatedFractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: _fraction(value, goal),
                              duration: starterMotion(context, 560),
                              curve: dayEase,
                              child: Container(
                                height: 6,
                                decoration: BoxDecoration(
                                  color: color,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }
            final layout = vertical
                ? Column(spacing: 12, children: bars)
                : Row(
                    spacing: 12,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [for (final bar in bars) Expanded(child: bar)],
                  );
            return loading ? LoadingShimmer(child: layout) : layout;
          },
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  const _Ring(this.fraction, this.accent);
  final Color accent;
  final double fraction;
  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / 160;
    final center = size.center(Offset.zero);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * 8
      ..strokeCap = StrokeCap.round
      ..color = const Color(0x29ffffff);
    canvas.drawCircle(center, 73 * unit, paint);
    for (var i = 0; i < 24; i++) {
      final angle = math.pi * 2 * i / 24 - math.pi / 2;
      canvas.drawCircle(
        center + Offset.fromDirection(angle, 64.5 * unit),
        unit * (i.isEven ? 1.05 : .68),
        Paint()..color = const Color(0x55ffffff),
      );
    }
    if (fraction <= 0) return;
    final sweep = math.pi * 2 * fraction;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: 73 * unit),
      -math.pi / 2,
      sweep,
      false,
      paint..color = accent,
    );
    final tip = center + Offset.fromDirection(sweep - math.pi / 2, 73 * unit);
    canvas.drawCircle(
      tip,
      10 * unit,
      Paint()..color = accent.withValues(alpha: .21),
    );
    canvas.drawCircle(
      tip,
      4.25 * unit,
      paint
        ..style = PaintingStyle.fill
        ..color = const Color(0xff174d3b),
    );
    canvas.drawCircle(
      tip,
      4.25 * unit,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 * unit
        ..color = accent,
    );
  }

  @override
  bool shouldRepaint(_Ring oldDelegate) =>
      oldDelegate.fraction != fraction || oldDelegate.accent != accent;
}

class _Halo extends CustomPainter {
  const _Halo(this.complete);
  final bool complete;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(.63, -.16),
          radius: .55,
          colors: [
            complete ? const Color(0x9cffe39a) : const Color(0x70c7ea90),
            Colors.transparent,
          ],
        ).createShader(rect),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0x29d6ffbc);
    for (final (x, y, angle, a, b) in [
      (.76, .52, .36, .64, .94),
      (.79, .49, -.31, .77, 1.27),
    ]) {
      canvas.save();
      canvas.translate(x * w, y * h);
      canvas.rotate(angle);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: w * a, height: h * b),
        line,
      );
      canvas.restore();
    }
    for (final (x, y, r) in [
      (.545, .14, 9.0),
      (.594, .082, 4.0),
      (.89, .5, 6.0),
    ]) {
      canvas.save();
      canvas.translate(w * x, h * y);
      final star = Path()
        ..moveTo(0, -r)
        ..quadraticBezierTo(1, -1, r, 0)
        ..quadraticBezierTo(1, 1, 0, r)
        ..quadraticBezierTo(-1, 1, -r, 0)
        ..quadraticBezierTo(-1, -1, 0, -r);
      canvas.drawPath(star, Paint()..color = const Color(0xd3fbffc3));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Halo oldDelegate) => oldDelegate.complete != complete;
}
