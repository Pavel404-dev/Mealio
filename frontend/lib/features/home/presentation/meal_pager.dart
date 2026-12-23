import 'package:flutter/material.dart';

import 'day_style.dart';

/// Let the active card set the height. The neighboring photo follows the
/// finger, but its actions never enter the focus or accessibility tree.
class MealPager extends StatefulWidget {
  const MealPager({
    super.key,
    required this.current,
    required this.count,
    required this.enabled,
    required this.onChanged,
    required this.itemBuilder,
  });
  final int current, count;
  final bool enabled;
  final ValueChanged<int> onChanged;
  final IndexedWidgetBuilder itemBuilder;
  @override
  State<MealPager> createState() => _MealPagerState();
}

class _MealPagerState extends State<MealPager>
    with SingleTickerProviderStateMixin {
  late final _slide = AnimationController(
    vsync: this,
    lowerBound: -1,
    upperBound: 1,
    value: 0,
  );
  bool _moving = false;
  bool _reduce = false;
  int? _previous;
  double _drag = 0;
  bool _available(int item) => item >= 0 && item < widget.count;

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.disableAnimationsOf(context);
    if (_reduce) _slide.value = 0;
  }

  @override
  void didUpdateWidget(MealPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.current != oldWidget.current) {
      _previous = oldWidget.current;
      if (!_reduce) {
        final direction = (widget.current - oldWidget.current).sign;
        _slide.value = direction + (_moving ? _slide.value : 0.0);
      }
      _settle();
    } else if (!widget.enabled || widget.count != oldWidget.count) {
      if (_moving) _settle();
    }
  }

  void _settle() {
    _moving = false;
    if (_reduce || _slide.value == 0) {
      _slide.value = 0;
      return;
    }
    _slide.animateTo(
      0,
      duration: Duration(
        milliseconds: 190 + (140 * _slide.value.abs()).round(),
      ),
      curve: dayEase,
    );
  }

  void _begin(DragStartDetails details) {
    if (!widget.enabled) return;
    _slide.stop();
    _previous = null;
    _moving = true;
    _drag = _slide.value;
  }

  void _move(DragUpdateDetails details) {
    if (!_moving) return;
    _drag += details.delta.dx / context.size!.width;
    if (_reduce) return;
    final other = widget.current - _drag.sign.toInt();
    _slide.value = _available(other)
        ? _drag.clamp(-.98, .98)
        : .08 * _drag / (.16 + _drag.abs());
  }

  void _end(DragEndDetails details) {
    if (!_moving) return;
    final speed = details.primaryVelocity ?? 0;
    final step = speed.abs() > 270
        ? speed.sign.toInt()
        : _drag.abs() > .22
        ? _drag.sign.toInt()
        : 0;
    final next = widget.current - step;
    if (step == 0 || !widget.enabled || !_available(next)) {
      _settle();
      return;
    }
    widget.onChanged(next);
  }

  void _cancel() {
    if (_moving) _settle();
  }

  @override
  Widget build(BuildContext context) {
    final swipe = widget.enabled && widget.count > 1;
    final card = widget.itemBuilder(context, widget.current);
    // Keep a dragged-in recipe intact across animation frames. A rebuild
    // with new data or callbacks gets a fresh set of neighbors.
    final neighbors = <int, Widget>{};
    return Listener(
      // A system-cancelled pointer can still produce a drag-end callback.
      onPointerCancel: (_) => _cancel(),
      child: GestureDetector(
        onHorizontalDragStart: swipe ? _begin : null,
        onHorizontalDragUpdate: swipe ? _move : null,
        onHorizontalDragEnd: swipe ? _end : null,
        onHorizontalDragCancel: _cancel,
        child: DecoratedBox(
          decoration: dayPanel(radius: 27),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(27),
            child: _reduce
                ? card
                : AnimatedSize(
                    alignment: Alignment.topCenter,
                    duration: const Duration(milliseconds: 235),
                    curve: dayEase,
                    child: AnimatedBuilder(
                      animation: _slide,
                      child: card,
                      builder: (context, child) {
                        final x = _slide.value;
                        final other =
                            _previous ?? widget.current - x.sign.toInt();
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            FractionalTranslation(
                              translation: Offset(x, 0),
                              child: IgnorePointer(
                                ignoring: x != 0,
                                child: child,
                              ),
                            ),
                            if (x != 0 && _available(other))
                              Positioned.fill(
                                child: FractionalTranslation(
                                  translation: Offset(x - x.sign, 0),
                                  child: IgnorePointer(
                                    child: ExcludeSemantics(
                                      child: ExcludeFocus(
                                        child: OverflowBox(
                                          alignment: Alignment.topCenter,
                                          maxHeight: double.infinity,
                                          child: neighbors.putIfAbsent(
                                            other,
                                            () => RepaintBoundary(
                                              child: widget.itemBuilder(
                                                context,
                                                other,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
