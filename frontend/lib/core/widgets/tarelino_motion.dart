import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';

const settleCurve = Cubic(.17, .81, .26, 1);

Duration motionTime(BuildContext context, int milliseconds) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: milliseconds);

/// Leave the gesture arena to the button. A quick tap still compresses,
/// but cancel the response if a scroll or system gesture takes over.
class PressFeedback extends StatefulWidget {
  const PressFeedback({
    super.key,
    required this.child,
    this.enabled = true,
    this.back = false,
    this.depth = .037,
  });
  final Widget child;
  final bool back;
  final bool enabled;
  final double depth;
  @override
  State<PressFeedback> createState() => _PressFeedbackState();
}

class _PressFeedbackState extends State<PressFeedback>
    with SingleTickerProviderStateMixin {
  late final _press = AnimationController(
    vsync: this,
    lowerBound: -.15,
    value: 0,
  );
  int? _pointer;
  Offset _origin = Offset.zero;
  bool _enabled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (!_enabled) {
      _pointer = null;
      _press.value = 0;
    }
  }

  @override
  void didUpdateWidget(PressFeedback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && _pointer != null) {
      _pointer = null;
      _returnToRest();
    }
  }

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _down(PointerDownEvent event) {
    if (!widget.enabled || !_enabled || _pointer != null) return;
    _pointer = event.pointer;
    _origin = event.position;
    _press
        .animateTo(
          1,
          duration: const Duration(milliseconds: 88),
          curve: Curves.easeOutCubic,
        )
        .then((_) {
          if (mounted && _pointer == null) _returnToRest();
        });
  }

  // Both directions start at the actual scale, even when a drag
  // interrupts compression or a second tap catches the rebound.
  void _returnToRest() {
    _press.animateBack(
      0,
      duration: const Duration(milliseconds: 210),
      curve: Curves.easeOutBack,
    );
  }

  void _release(PointerEvent e, {bool cancel = false}) {
    if (_pointer != e.pointer) return;
    _pointer = null;
    if (cancel || _press.isCompleted) _returnToRest();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerMove: (e) {
      if ((e.position - _origin).distance > kTouchSlop) {
        _release(e, cancel: true);
      }
    },
    onPointerCancel: (e) => _release(e, cancel: true),
    onPointerUp: _release,
    child: AnimatedBuilder(
      animation: _press,
      builder: (context, child) {
        final f = _press.value;
        return Transform.scale(
          scale: 1 - (widget.back ? .105 : widget.depth) * f,
          transformHitTests: false,
          child: child,
        );
      },
      child: widget.child,
    ),
  );
}

Widget buttonFeedback(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) => PressFeedback(
  enabled: !states.contains(WidgetState.disabled),
  child: child ?? const SizedBox.shrink(),
);

/// A single, interruptible entrance. Changing data does not replay it.
class Arrive extends StatelessWidget {
  const Arrive({
    super.key,
    required this.child,
    this.offset = const Offset(0, 12),
    this.delay = 0,
    this.milliseconds = 325,
  });
  final Widget child;
  final Offset offset;
  final int delay, milliseconds;
  @override
  Widget build(BuildContext context) {
    final total = delay + milliseconds;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: motionTime(context, total),
      curve: Interval(delay / total, 1, curve: settleCurve),
      builder: (context, value, child) {
        final distance = reduced ? 0.0 : 1 - value;
        return Transform.translate(
          offset: offset * distance,
          child: Opacity(opacity: 1 - .52 * distance, child: child),
        );
      },
      child: child,
    );
  }
}

/// One short accent on a new selection, never on a restored favorite.
class SelectionSpark extends StatefulWidget {
  const SelectionSpark({
    super.key,
    required this.selected,
    required this.color,
    required this.child,
  });
  final bool selected;
  final Color color;
  final Widget child;
  @override
  State<SelectionSpark> createState() => _SelectionSparkState();
}

class _SelectionSparkState extends State<SelectionSpark>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 440),
    value: 1,
  );
  bool _enabled = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (!_enabled) _clock.value = 1;
  }

  @override
  void didUpdateWidget(SelectionSpark oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected == oldWidget.selected) return;
    if (widget.selected && _enabled) {
      _clock.forward(from: 0);
    } else {
      _clock.value = 1;
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _clock,
    builder: (context, child) {
      final time = _clock.value;
      return CustomPaint(
        foregroundPainter: _Rays(time, widget.color),
        child: Transform.scale(
          scale: .8 + .2 * Curves.elasticOut.transform(time),
          transformHitTests: false,
          child: child,
        ),
      );
    },
    child: widget.child,
  );
}

class _Rays extends CustomPainter {
  const _Rays(this.time, this.color);
  final double time;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (time <= 0 || time >= 1 || size.isEmpty) return;
    final paint = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: .85 * math.sin(math.pi * time));
    final center = size.center(Offset.zero);
    final radius =
        size.shortestSide * .47 + 6 * Curves.easeOutCubic.transform(time);
    for (int i = 0; i < 7; i++) {
      final a = 2 * math.pi * i / 7 - .32;
      canvas.drawLine(
        center + Offset.fromDirection(a, radius),
        center +
            Offset.fromDirection(a, radius + 4.8 * math.sin(math.pi * time)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Rays oldDelegate) =>
      oldDelegate.time != time || oldDelegate.color != color;
}
