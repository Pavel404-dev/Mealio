import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../localization/l10n.dart';

/// One clock for an entire group of placeholders. The static treatment is
/// also the first frame; quick requests finish before the first sweep.
class _Cycle extends StatefulWidget {
  const _Cycle({required this.builder, this.child});
  final Widget Function(BuildContext, double, Widget?) builder;
  final Widget? child;

  @override
  State<_Cycle> createState() => _CycleState();
}

class _CycleState extends State<_Cycle> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1740),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final run =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (run && !_clock.isAnimating) _clock.repeat();
    if (!run && _clock.isAnimating) _clock.stop();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _clock,
    builder: (context, child) => widget.builder(
      context,
      MediaQuery.disableAnimationsOf(context) ? 0 : _clock.value,
      child,
    ),
    child: widget.child,
  );

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }
}

Shader _highlight(Rect bounds, double time, Color base, Color light) {
  final width = bounds.width;
  final progress = const Interval(
    .115,
    1,
    curve: Curves.easeInOutSine,
  ).transform(time);
  final x = width * (-.67 + 2.34 * progress);
  return LinearGradient(
    begin: const Alignment(-1, -.15),
    end: const Alignment(1, .15),
    colors: [base, light, base],
  ).createShader(
    Rect.fromCenter(
      center: Offset(bounds.left + x, bounds.center.dy),
      width: math.max(width * .98, 1),
      height: math.max(bounds.height, 1),
    ),
  );
}

/// The child defines the silhouette. No placeholder is individually announced
/// or focusable, and the parent page keeps its own controls and scroll view.
class LoadingShimmer extends StatelessWidget {
  const LoadingShimmer({super.key, required this.child, this.semanticsLabel});
  final Widget child;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticsLabel ?? context.l10n.loadingContent,
    liveRegion: true,
    excludeSemantics: true,
    child: IgnorePointer(
      child: ExcludeFocus(
        child: RepaintBoundary(
          child: _Cycle(
            builder: (context, time, child) => ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (rect) => _highlight(
                rect,
                time,
                const Color(0xffdeebe5),
                const Color(0xfff6f9f6),
              ),
              child: child,
            ),
            child: child,
          ),
        ),
      ),
    ),
  );
}

/// A broad light passes over the surface, never over the button's caption.
/// It has no numeric value: the duration of a network call is unknown.
class ActionGleam extends StatelessWidget {
  const ActionGleam({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: _Cycle(
        builder: (context, time, _) => CustomPaint(painter: _Glow(time)),
      ),
    ),
  );
}

class _Glow extends CustomPainter {
  const _Glow(this.time);
  final double time;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = _highlight(
        rect,
        time,
        const Color(0x00b8f79c),
        const Color(0x30b8f79c),
      );
    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(_Glow oldDelegate) => oldDelegate.time != time;
}

/// Reserve room for both captions so large text and translations never
/// displace the form. Announce the operation immediately, independently of
/// the delayed visual transition. Returning to idle is always synchronous.
class ActionCaption extends StatelessWidget {
  const ActionCaption({
    super.key,
    required this.label,
    required this.pending,
    required this.busy,
    this.progressKey,
  });
  final String label;
  final String pending;
  final bool busy;
  final Key? progressKey;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      key: busy ? progressKey : null,
      liveRegion: busy,
      label: busy ? pending : label,
      excludeSemantics: true,
      child: TweenAnimationBuilder<double>(
        key: ValueKey(busy),
        tween: Tween(begin: busy && !reduce ? 0.0 : 1.0, end: 1.0),
        duration: busy && !reduce
            ? const Duration(milliseconds: 380)
            : Duration.zero,
        builder: (context, t, _) {
          final mix = busy
              ? const Interval(.53, 1, curve: Curves.easeOutCubic).transform(t)
              : 0.0;
          Widget text(String value, double opacity, double offset) => Opacity(
            opacity: opacity,
            child: Transform.translate(
              offset: Offset(0, offset),
              child: Text(value, textAlign: TextAlign.center),
            ),
          );
          return Stack(
            alignment: Alignment.center,
            children: [
              text(label, 1 - mix, -5 * mix),
              text(pending, mix, 5 * (1 - mix)),
            ],
          );
        },
      ),
    );
  }
}

/// Keep the action's original footprint when an inline editor is saving.
class InlineAction extends StatelessWidget {
  const InlineAction({
    super.key,
    required this.busy,
    required this.label,
    this.progressKey,
  });
  final bool busy;
  final String label;
  final Key? progressKey;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      Visibility(
        visible: !busy,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: Text(label, textAlign: TextAlign.center),
      ),
      if (busy) PendingDots(key: progressKey, size: 20),
    ],
  );
}

/// Sized like an icon for compact actions whose label is already visible.
class PendingDots extends StatelessWidget {
  const PendingDots({super.key, this.size = 21, this.label});
  final double size;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final color =
        IconTheme.of(context).color ?? Theme.of(context).colorScheme.primary;
    return Semantics(
      liveRegion: true,
      label: label ?? context.l10n.loadingContent,
      child: SizedBox.square(
        dimension: size,
        child: RepaintBoundary(
          child: _Cycle(
            builder: (context, t, _) => CustomPaint(painter: _Dots(color, t)),
          ),
        ),
      ),
    );
  }
}

class _Dots extends CustomPainter {
  const _Dots(this.color, this.t);
  final Color color;
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var i = 0; i < 3; i++) {
      final wave = math.max(0.0, math.sin((t * 2 - i * .13) * math.pi * 2));
      paint.color = color.withValues(alpha: .62 + .38 * wave);
      canvas.drawCircle(
        Offset(size.width * (.17 + .33 * i), size.height * (.54 - .18 * wave)),
        size.width * .107,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Dots oldDelegate) =>
      oldDelegate.color != color || oldDelegate.t != t;
}
