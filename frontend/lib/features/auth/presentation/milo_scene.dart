import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum MiloPose {
  idle('idle'),
  welcome('apple'),
  wave('wave'),
  shy('shy'),
  mail('chime'),
  code('inspect'),
  success('yay'),
  retry('wink');

  const MiloPose(this.asset);
  final String asset;
}

/// Contains only the interactive illustration. Never forwards field contents.
class MiloScene extends StatefulWidget {
  const MiloScene({
    super.key,
    required this.pose,
    required this.top,
    this.showBackdrop = true,
  });
  final bool showBackdrop;
  final MiloPose pose;
  final double top;

  @override
  State<MiloScene> createState() => _MiloSceneState();
}

class _MiloSceneState extends State<MiloScene> with TickerProviderStateMixin {
  static const _channel = MethodChannel('tarelino/milo');
  static final _live = <int, VoidCallback>{};
  static const _actions = [
    'cherish',
    'five',
    'apple',
    'cheer',
    'wink',
    'wave',
    'clap',
    'chime',
    'inspect',
  ];
  late final _sky = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 16),
  );
  late final _burst = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 760),
    value: 1,
  );
  int? _texture;
  int _gesture = 0;
  int _requestedWidth = 0;
  Timer? _resize;
  bool _loading = false;
  bool _active = false;
  bool _reduce = false;
  Offset? _look;
  Timer? _returnGaze;
  Timer? _restore;
  String? _pendingAction;
  String? _fallback;
  int? _pointer;
  Offset _touch = Offset.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    final active = TickerMode.valuesOf(context).enabled && !reduce;
    if (_active != active) {
      _active = active;
      _send('visible', {'visible': active});
      _animateSky();
    }
    _reduce = reduce;
    if (_reduce) {
      _fallback = null;
      _pendingAction = null;
      _burst.value = 1;
    }
  }

  void _fitTexture(double physicalWidth) {
    _resize?.cancel();
    if (!_active ||
        _loading ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }

    // Sample the actual 5:4 camera frame, including the part outside the clip.
    // Leave room for subpixel motion but bound fill rate and MSAA memory.
    final pixels = (physicalWidth * 1.18).clamp(480.0, 1280.0);
    final width = (pixels / 5).ceil() * 5;
    if (_requestedWidth == 0) {
      unawaited(_open(width));
    } else if (_texture != null &&
        physicalWidth > _requestedWidth &&
        width > _requestedWidth) {
      // Reuse the full frame while the keyboard shrinks the header. Only grow
      // after a larger layout or a change of display density has settled.
      _resize = Timer(const Duration(milliseconds: 320), () {
        if (_active && _texture != null) unawaited(_open(width));
      });
    }
  }

  static Future<void> _lost(MethodCall call) async {
    if (call.method == 'lost') _live.remove(call.arguments)?.call();
  }

  Future<void> _open(int width) async {
    _requestedWidth = width;
    _loading = true;
    final initial = widget.pose;
    if (_live.isEmpty) _channel.setMethodCallHandler(_lost);
    int? id;
    try {
      id = await _channel.invokeMethod<int>('create', {
        'width': width,
        'height': width * 4 ~/ 5,
        'pose': initial.name,
      });
    } on PlatformException {
      // Keep the poster on devices without a compatible EGL surface.
    } on MissingPluginException {
      // Headless widget tests and platforms without an attached renderer.
    }
    if (id == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    _loading = false;
    if (!mounted) {
      await _invoke('dispose', {'id': id});
      return;
    }
    final previous = _texture;
    if (previous != null && previous != id) {
      _live.remove(previous);
      // Keep the old surface until Flutter has painted the new producer.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_invoke('dispose', {'id': previous}));
      });
    }
    _live[id] = () {
      if (!mounted) return;
      setState(() => _texture = null);
      _animateSky();
    };
    setState(() => _texture = id);
    if (!_active) _send('visible', {'visible': false});
    if (initial != widget.pose) _send('pose', {'pose': widget.pose.name});
    final action = _pendingAction;
    _pendingAction = null;
    if (action != null) _send('act', {'action': action});
    _animateSky();
  }

  void _animateSky() {
    if (widget.showBackdrop && _active && _texture != null) {
      _sky.repeat();
    } else {
      _sky.stop();
    }
  }

  static Future<void> _invoke(String method, Map<String, Object> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on PlatformException {
      // The host may already have released a texture during a lifecycle change.
    } on MissingPluginException {
      // No attached Android engine.
    }
  }

  void _send(String method, Map<String, Object> args) {
    final id = _texture;
    if (id != null) unawaited(_invoke(method, {'id': id, ...args}));
  }

  @override
  void didUpdateWidget(MiloScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pose == oldWidget.pose) return;
    _fallback = null;
    _pendingAction = null;
    _send('pose', {'pose': widget.pose.name});
  }

  @override
  void dispose() {
    _resize?.cancel();
    _returnGaze?.cancel();
    _restore?.cancel();
    _live.remove(_texture);
    _send('dispose', {});
    _sky.dispose();
    _burst.dispose();
    super.dispose();
  }

  void _track(PointerEvent e, Size size) {
    if (e.pointer != _pointer || !_active || _texture == null) return;
    final p = e.localPosition;
    final point = Offset(
      (2 * p.dx / size.width - 1).clamp(-1, 1),
      (2 * p.dy / size.height - 1).clamp(-1, 1),
    );
    if (_look == null) {
      WidgetsBinding.instance.scheduleFrameCallback((_) {
        if (!mounted || _look == null) return;
        _send('look', {'x': _look!.dx, 'y': _look!.dy});
        _look = null;
      });
    }
    _look = point;
  }

  void _lift(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    _returnGaze = Timer(const Duration(milliseconds: 340), () {
      _send('look', {'x': 0.0, 'y': 0.0});
    });
  }

  void _tap() {
    if (!_active) return;
    HapticFeedback.selectionClick();
    final shy = widget.pose == MiloPose.shy;
    final action = shy ? 'wink' : _actions[_gesture++ % _actions.length];
    if (_texture != null) {
      _send('act', {'action': action});
    }
    // A replacement may still be preparing its first frame. React on the
    // current surface immediately and carry this tap across the handoff.
    if (_texture == null || _loading) {
      _pendingAction = action;
      _restore?.cancel();
      if (_texture == null && !shy) {
        _fallback = _gesture.isOdd ? 'yay' : 'wink';
      }
      _restore = Timer(const Duration(milliseconds: 840), () {
        setState(() {
          _pendingAction = _fallback = null;
        });
      });
    }
    setState(() {});
    _burst.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final h = size.height - widget.top;
      final room = size.width / h;
      final inset = widget.showBackdrop
          ? 6 + 9 * ((h - 115) / 75).clamp(0.0, 1.0)
          : 0.0;
      final artHeight = math.min(h - inset, size.width * .93);
      final art = Size(artHeight * 1.25, artHeight);
      final density = MediaQuery.devicePixelRatioOf(context);
      double snap(double value) => (value * density).round() / density;
      _fitTexture(art.width * density);
      final poster =
          _fallback ??
          (_loading &&
                  !_reduce &&
                  const {
                    MiloPose.welcome,
                    MiloPose.mail,
                    MiloPose.code,
                    MiloPose.success,
                  }.contains(widget.pose)
              ? 'idle'
              : widget.pose.asset);
      final id = _reduce ? null : _texture;
      return Stack(
        alignment: Alignment.bottomCenter,
        children: [
          if (widget.showBackdrop)
            Positioned.fill(
              child: RepaintBoundary(child: CustomPaint(painter: _Sky(_sky))),
            ),
          if (widget.showBackdrop && h > 113 && room > 1.13) ...[
            _fruit('strawberry', -.81, .625, h * .135, -.38, h),
            _fruit('citrus', .82, .265, h * .151, .32, h),
          ],
          if (widget.showBackdrop && h > 113 && room <= 1.13) ...[
            _fruit('citrus', -.9, .145, h * .12, -.46, h),
            _fruit('blueberries', .9, .605, h * .12, .32, h),
          ],
          Positioned(
            left: snap((size.width - art.width) / 2),
            top: snap(size.height - inset - art.height),
            width: art.width,
            height: art.height,
            child: Semantics(
              key: Key('milo-${widget.pose.name}'),
              label: 'Milo',
              button: !_reduce,
              onTap: _reduce ? null : _tap,
              excludeSemantics: true,
              child: Listener(
                onPointerDown: (e) {
                  if (_pointer != null || !_active) return;
                  _pointer = e.pointer;
                  _returnGaze?.cancel();
                  _track(e, art);
                },
                onPointerMove: (e) => _track(e, art),
                onPointerUp: _lift,
                onPointerCancel: _lift,
                child: GestureDetector(
                  key: const Key('milo-interactive'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: _reduce
                      ? null
                      : (e) {
                          _touch = e.localPosition;
                          _tap();
                        },
                  child: CustomPaint(
                    foregroundPainter: _Spark(_burst, _touch, _gesture),
                    child: RepaintBoundary(
                      child: id != null
                          ? Texture(
                              textureId: id,
                              filterQuality: FilterQuality.low,
                            )
                          : AnimatedSwitcher(
                              duration: _reduce
                                  ? Duration.zero
                                  : const Duration(milliseconds: 165),
                              child: Image.asset(
                                'assets/tarelino/$poster.webp',
                                key: ValueKey(poster),
                                fit: BoxFit.contain,
                                filterQuality: FilterQuality.high,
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
  );

  Widget _fruit(
    String name,
    double side,
    double y,
    double size,
    double tilt,
    double h,
  ) => Positioned(
    top: widget.top + y * h,
    left: side < 0 ? 13 : null,
    right: side > 0 ? 13 : null,
    child: ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _sky,
        builder: (context, child) {
          final t = _sky.value * math.pi * 2;
          return Transform.translate(
            offset: Offset(
              5 * math.sin(2 * t + side),
              8 * math.cos(3 * t + side * 2),
            ),
            child: Transform.rotate(
              angle: tilt + .14 * math.sin(2 * t + side),
              child: child,
            ),
          );
        },
        child: Image.asset(
          'assets/tarelino/$name.webp',
          width: size.clamp(24, 62),
          filterQuality: FilterQuality.high,
        ),
      ),
    ),
  );
}

void _glint(Canvas canvas, Offset p, double r, Paint paint) {
  final path = Path()..moveTo(p.dx, p.dy - r);
  for (var i = 1; i <= 4; i++) {
    final end = p + Offset.fromDirection((i - 1) * math.pi / 2, r);
    path.quadraticBezierTo(p.dx, p.dy, end.dx, end.dy);
  }
  canvas.drawPath(path, paint);
}

class _Sky extends CustomPainter {
  _Sky(this.clock) : super(repaint: clock);
  final Animation<double> clock;
  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value * math.pi * 2;
    final rect = Offset.zero & size;
    final w = size.width, h = size.height;
    const aqua = Color(0xff74e4d1);
    final background = Paint()
      ..shader = LinearGradient(
        begin: Alignment(-.9 + math.sin(t) * .5, -1),
        end: Alignment(1, .7 + .22 * math.cos(t)),
        colors: const [Color(0xffc7f6eb), aqua, Color(0xff50ceb5)],
      ).createShader(rect);
    canvas.drawRect(rect, background);
    final golden = paintGlow(
      Alignment(-.72 + .38 * math.sin(t), .84 + .24 * math.cos(t)),
      const Color(0xfffaffac),
      rect,
    );
    canvas.drawRect(rect, golden);
    canvas.drawRect(
      rect,
      paintGlow(
        Alignment(.44 + .26 * math.sin(t), .08),
        const Color(0x75eeffa6),
        rect,
      ),
    );
    final center = Offset(w * .5, h * .83);
    final light = Paint()..color = const Color(0x44ffffff);
    canvas.drawCircle(center, h * .595, light);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-.27 + .045 * math.cos(t));
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x99ffffff);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: w * 1.42, height: h * .61),
      line,
    );
    canvas.restore();
    final dots = Paint();
    for (final (x, y, r) in const [
      (0.235, .32, 9.0),
      (.86, .64, 10.0),
      (.795, .69, 4.0),
      (.14, .55, 4.5),
      (.73, .26, 4.5),
      (.245, .78, 5.5),
    ]) {
      final peak = math.sin(t * 4 + x * 18);
      dots.color = Colors.white.withValues(alpha: .77 + .2 * peak);
      _glint(
        canvas,
        Offset(w * x, h * y + 4 * math.cos(t * 2 + y * 12)),
        r * (1 + .18 * peak),
        dots,
      );
    }
  }

  Paint paintGlow(Alignment center, Color color, Rect rect) => Paint()
    ..shader = RadialGradient(
      center: center,
      radius: 1,
      colors: [color, color.withAlpha(0)],
    ).createShader(rect);
  @override
  bool shouldRepaint(_Sky oldDelegate) => oldDelegate.clock != clock;
}

class _Spark extends CustomPainter {
  _Spark(this.progress, this.center, this.step) : super(repaint: progress);
  final Animation<double> progress;
  final Offset center;
  final int step;
  @override
  void paint(Canvas canvas, Size size) {
    final v = progress.value;
    if (v >= 1 || v <= 0) return;
    final p = center == Offset.zero ? size.center(Offset.zero) : center;
    final fade = math.sin(math.pi * math.sqrt(v));
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * (1 - v)
      ..color = Colors.white.withValues(alpha: .8 * (1 - v));
    canvas.drawCircle(
      p,
      Curves.easeOutCubic.transform(v) * size.shortestSide * .21,
      ink,
    );
    ink.style = PaintingStyle.fill;
    for (int i = 0; i < 9; i++) {
      final a = 2 * math.pi * i / 9 + step;
      final d =
          (.25 + .06 * (i % 3)) *
          size.shortestSide *
          Curves.easeOutQuart.transform(v);
      final pos =
          p + Offset.fromDirection(a, d) + Offset(0, 30 * v * v - 26 * v);
      ink.color = const [
        Colors.white,
        Color(0xffffee88),
        Color(0xffff9980),
      ][i % 3].withValues(alpha: fade);
      if (i.isEven) {
        _glint(canvas, pos, (7 + i % 4) * fade, ink);
      } else {
        canvas.drawCircle(pos, 3 * fade, ink);
      }
    }
  }

  @override
  bool shouldRepaint(_Spark oldDelegate) =>
      oldDelegate.center != center || oldDelegate.step != step;
}
