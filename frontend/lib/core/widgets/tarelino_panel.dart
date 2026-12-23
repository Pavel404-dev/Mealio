import 'package:flutter/material.dart';

import 'tarelino_motion.dart';
import '../../app/theme/app_colors.dart';

/// The same light and orbital motif as Milo's sky, cropped to the card.
class TarelinoPanel extends StatelessWidget {
  const TarelinoPanel({
    super.key,
    required this.child,
    this.dark = false,
    this.radius = 27,
  });
  final Widget child;
  final bool dark;
  final double radius;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: dark
              ? const [Color(0xff0d382f), Color(0xff105342), Color(0xff337d5c)]
              : const [Color(0xffeff8d7), Color(0xffd5f6df), Color(0xffaeecdb)],
        ),
      ),
      child: CustomPaint(painter: _Orbit(dark), child: child),
    ),
  );
}

class _Orbit extends CustomPainter {
  const _Orbit(this.dark);
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = dark ? const Color(0x20ddffed) : const Color(0x88ffffff);
    canvas.save();
    canvas.translate(w * .89, h * .35);
    canvas.rotate(-.43);
    for (final r in [.38, .49]) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: w * 1.04,
          height: w * r * 1.6,
        ),
        ring,
      );
    }
    canvas.restore();
    final fill = Paint()
      ..color = dark ? const Color(0x98e7ffba) : const Color(0xd0ffffff);
    for (final (x, y, r) in const [
      (.59, .15, 4.0),
      (.66, .32, 6.0),
      (.935, .67, 4.5),
      (.91, .18, 7.0),
    ]) {
      canvas.save();
      canvas.translate(w * x, h * y);
      canvas.drawPath(
        Path()
          ..moveTo(0, -r)
          ..quadraticBezierTo(0, 0, r, 0)
          ..quadraticBezierTo(0, 0, 0, r)
          ..quadraticBezierTo(0, 0, -r, 0)
          ..quadraticBezierTo(0, 0, 0, -r),
        fill,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Orbit oldDelegate) => oldDelegate.dark != dark;
}

/// One primary action for an empty list. Keep the illustration out of the
/// reading order and give the title the full card width on large type.
class NextStepPanel extends StatelessWidget {
  const NextStepPanel({
    super.key,
    required this.title,
    required this.artwork,
    required this.action,
    this.message,
  });
  final String title;
  final String? message;
  final Widget artwork, action;
  @override
  Widget build(BuildContext context) => TarelinoPanel(
    child: Padding(
      padding: const EdgeInsets.all(17),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final tight =
              width < 10 * MediaQuery.textScalerOf(context).scale(20) + 80;
          final art = ExcludeSemantics(
            child: SizedBox.square(
              dimension: tight ? 76 : (width * .32).clamp(84, 132),
              child: artwork,
            ),
          );
          final copy = Column(
            crossAxisAlignment: tight
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Text(
                title,
                textAlign: tight ? TextAlign.center : TextAlign.start,
                style: const TextStyle(
                  color: AppColors.ink,
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                  letterSpacing: -.65,
                ),
              ),
              if (message case final text?) ...[
                const SizedBox(height: 8),
                Text(
                  text,
                  textAlign: tight ? TextAlign.center : TextAlign.start,
                  style: const TextStyle(
                    color: AppColors.forest,
                    fontSize: 14.5,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (tight) ...[
                Center(child: art),
                const SizedBox(height: 10),
                copy,
              ] else
                Row(
                  children: [
                    Expanded(child: copy),
                    const SizedBox(width: 8),
                    art,
                  ],
                ),
              const SizedBox(height: 15),
              action,
            ],
          );
        },
      ),
    ),
  );
}

class StepSegments extends StatelessWidget {
  const StepSegments({
    super.key,
    required this.step,
    required this.count,
    this.dark = false,
  });
  final int step, count;
  final bool dark;
  @override
  Widget build(BuildContext context) => Row(
    spacing: 6,
    children: [
      for (var i = 0; i < count; i++)
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: ColoredBox(
              color: dark ? Colors.white24 : const Color(0xa6ffffff),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: i < step ? 1 : 0, end: i <= step ? 1 : 0),
                duration: motionTime(context, 410),
                curve: settleCurve,
                builder: (context, value, child) => FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: value,
                  child: child,
                ),
                child: ColoredBox(
                  color: dark ? const Color(0xffdaf594) : AppColors.forest,
                  child: const SizedBox(height: 6),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
