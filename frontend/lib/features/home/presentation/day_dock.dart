import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_motion.dart';
import 'day_style.dart';

enum DayTab { today, plan, add, diary, more }

class DayDock extends StatelessWidget {
  const DayDock({
    super.key,
    required this.tab,
    this.adding = false,
    required this.onTap,
  });
  final bool adding;
  final DayTab tab;
  final ValueChanged<DayTab> onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final labels = [
      l.dayToday,
      l.dayPlan,
      l.dayAddEntry,
      l.dayDiary,
      l.dayMore,
    ];

    final narrow = MediaQuery.sizeOf(context).width < 360;
    return SafeArea(
      minimum: EdgeInsets.fromLTRB(narrow ? 5 : 10, 3, narrow ? 5 : 10, 10),
      top: false,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: DecoratedBox(
            decoration: dayPanel(radius: 32).copyWith(
              border: Border.all(color: dayLine),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x24152e27),
                  blurRadius: 24,
                  offset: Offset(0, 6),
                  spreadRadius: -9,
                ),
                BoxShadow(
                  color: Color(0x0b152e27),
                  blurRadius: 18,
                  offset: Offset(0, -6),
                  spreadRadius: -7,
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 1),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AnimatedAlign(
                      duration: motionTime(context, 315),
                      curve: dayEase,
                      alignment: Alignment(tab.index / 2 - 1, 0),
                      child: FractionallySizedBox(
                        widthFactor: .2,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(26),
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xffedf8d7), Color(0xffd5f1e4)],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      for (final item in DayTab.values)
                        Expanded(
                          child: Semantics(
                            identifier: 'nav-${item.name}',
                            label: labels[item.index],
                            button: true,
                            selected: tab == item,
                            excludeSemantics: true,
                            onTap: () => onTap(item),
                            child: PressFeedback(
                              depth: item == DayTab.add ? .084 : .046,
                              child: Material(
                                type: MaterialType.transparency,
                                child: InkWell(
                                  key: Key('nav-${item.name}'),
                                  borderRadius: BorderRadius.circular(24),
                                  onTap: () {
                                    if (!MediaQuery.disableAnimationsOf(
                                      context,
                                    )) {
                                      HapticFeedback.selectionClick();
                                    }
                                    onTap(item);
                                  },
                                  child: item == DayTab.add
                                      ? Center(
                                          heightFactor: 1,
                                          child: Container(
                                            width: narrow ? 48 : 52,
                                            height: narrow ? 48 : 52,
                                            decoration: const BoxDecoration(
                                              shape: BoxShape.circle,
                                              gradient: RadialGradient(
                                                center: Alignment(-.32, -.8),
                                                radius: 1.04,
                                                colors: [
                                                  Color(0xffffd59c),
                                                  Color(0xffffb36a),
                                                  Color(0xffff9051),
                                                ],
                                              ),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Color(0x60e9813c),
                                                  blurRadius: 15,
                                                  offset: Offset(0, 6),
                                                  spreadRadius: -4,
                                                ),
                                              ],
                                            ),
                                            child: AnimatedRotation(
                                              turns: adding ? .125 : 0,
                                              duration: motionTime(
                                                context,
                                                280,
                                              ),
                                              curve: settleCurve,
                                              child: const Icon(
                                                Icons.add_rounded,
                                                size: 29,
                                                color: Color(0xff442410),
                                              ),
                                            ),
                                          ),
                                        )
                                      : ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            minHeight: 55,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 5,
                                              horizontal: 2,
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                _DockMark(item, tab == item),
                                                const SizedBox(height: 4),
                                                FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: Text(
                                                    labels[item.index],
                                                    textAlign: TextAlign.center,
                                                    style: dayType(
                                                      narrow ? 12 : 13.5,
                                                      color: tab == item
                                                          ? dayLeaf
                                                          : dayMuted,
                                                      weight: tab == item
                                                          ? FontWeight.w700
                                                          : FontWeight.w600,
                                                      height: 1.08,
                                                    ),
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
                    ],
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

class _DockMark extends StatelessWidget {
  const _DockMark(this.item, this.selected);
  final DayTab item;
  final bool selected;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: TweenAnimationBuilder<double>(
      tween: Tween(end: selected ? 1 : 0),
      duration: motionTime(context, 335),
      curve: settleCurve,
      builder: (context, t, _) => CustomPaint(
        size: const Size.square(24),
        painter: _MarkPainter(item, t),
      ),
    ),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.item, this.t);
  final DayTab item;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final color = Color.lerp(dayMuted, dayLeaf, t)!;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.75 + t * .42;
    final wash = Paint()..color = color.withValues(alpha: .115 * t);
    void box(
      double l,
      double top,
      double r,
      double bottom,
      double radius, {
      bool raised = false,
    }) {
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTRB(l, top, r, bottom),
        Radius.circular(radius),
      );
      canvas.drawRRect(
        rect,
        raised
            ? (Paint()..color = Color.lerp(Colors.transparent, dayLeaf, t)!)
            : wash,
      );
      canvas.drawRRect(rect, line);
    }

    switch (item) {
      case DayTab.today:
        final house = Path()
          ..moveTo(3, 10)
          ..lineTo(12, 3 - t * 1.1)
          ..lineTo(21, 10)
          ..lineTo(21, 19)
          ..quadraticBezierTo(21, 21, 19, 21)
          ..lineTo(5, 21)
          ..quadraticBezierTo(3, 21, 3, 19)
          ..close();
        canvas.drawPath(house, wash);
        canvas.drawPath(house, line);
        canvas.drawPath(
          Path()
            ..moveTo(9, 21)
            ..lineTo(9, 15)
            ..quadraticBezierTo(9, 13, 11, 13)
            ..lineTo(13, 13)
            ..quadraticBezierTo(15, 13, 15, 15)
            ..lineTo(15, 21),
          line,
        );
      case DayTab.plan:
        box(3, 5, 21, 21, 3.8);
        canvas.drawLine(const Offset(3, 10), const Offset(21, 10), line);
        for (final x in [7.0, 17.0]) {
          canvas.drawLine(Offset(x, 2), Offset(x, 6), line);
        }
        final mark = Path()
          ..moveTo(8.7, 15.2)
          ..lineTo(11.1, 17.5)
          ..lineTo(15.7, 13.3);
        final path = mark.computeMetrics().first;
        canvas.drawPath(path.extractPath(0, path.length * t), line);
        if (t < 1) {
          final dots = Paint()..color = color.withValues(alpha: 1 - t);
          for (final x in [8.0, 12.0, 16.0]) {
            canvas.drawCircle(Offset(x, 15.5), 1.05, dots);
          }
        }
      case DayTab.diary:
        final book = Path()
          ..moveTo(2, 4.4)
          ..quadraticBezierTo(7, 3, 12, 5.6)
          ..quadraticBezierTo(17, 3, 22, 4.4)
          ..lineTo(22, 20)
          ..quadraticBezierTo(17, 18.3, 12, 21)
          ..quadraticBezierTo(7, 18.3, 2, 20)
          ..close();
        canvas.drawPath(book, wash);
        canvas.drawPath(book, line);
        canvas.drawLine(const Offset(12, 5.6), const Offset(12, 21), line);
        if (t > 0) {
          final x = 20 - 13 * t;
          final page = Path()
            ..moveTo(12, 5.6)
            ..lineTo(x, 1.9)
            ..lineTo(x, 16.4)
            ..lineTo(12, 20.6)
            ..close();
          canvas.drawPath(page, Paint()..color = dayLeaf.withValues(alpha: t));
        }
      case DayTab.more:
        canvas.translate(12, 12);
        canvas.rotate((t * (1 - t)) * .73);
        for (final (x, y) in const [
          (-9.0, -9.0),
          (2.0, -9.0),
          (-9.0, 2.0),
          (2.0, 2.0),
        ]) {
          final topRight = x > 0 && y < 0;
          box(
            x,
            y,
            x + 7,
            y + 7,
            2.2 + (topRight ? t * 1.4 : 0),
            raised: topRight,
          );
        }
      case DayTab.add:
        break; // The central action has its own control.
    }
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.item != item;
}
