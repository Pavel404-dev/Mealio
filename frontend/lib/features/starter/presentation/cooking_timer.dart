import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../home/presentation/day_style.dart';

/// One session per open recipe. Only the displayed time ticks. A delayed frame
/// or a language change never subtracts the wrong number of seconds.
class CookingTimer extends ChangeNotifier {
  CookingTimer({DateTime Function()? now}) : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  static const maximum = Duration(hours: 1);
  Duration _held = Duration.zero;
  Duration _total = Duration.zero;
  double get fraction => _total == Duration.zero
      ? 0
      : (_remaining.inMicroseconds / _total.inMicroseconds)
            .clamp(0, 1)
            .toDouble();
  DateTime? _end;
  Timer? _timer;
  bool _done = false;
  bool get done => _done;
  bool get running => _end != null;
  bool get active => running || _held > Duration.zero;
  bool get canAdd => _remaining < maximum;

  Duration get _remaining {
    final time = _end?.difference(_now()) ?? _held;
    if (time.isNegative) return Duration.zero;
    return time > maximum ? maximum : time;
  }

  String get label {
    final seconds = (_remaining.inMicroseconds / Duration.microsecondsPerSecond)
        .ceil();
    final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
    return '$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  void start(int minutes) {
    _total = Duration(minutes: minutes.clamp(1, 60));
    _set(_total, run: true);
  }

  void addMinute() {
    final left = _remaining;
    const minute = Duration(minutes: 1);
    final added = left + minute > maximum ? maximum - left : minute;
    _total += added;
    _set(left + added, run: running);
  }

  void resume() => _set(_held, run: true);
  void pause() {
    if (!running) return;
    final left = _remaining;
    _set(left, elapsed: left == Duration.zero);
  }

  void reset() {
    _total = Duration.zero;
    _set(Duration.zero);
  }

  void _set(Duration value, {bool run = false, bool elapsed = false}) {
    _timer?.cancel();
    _done = elapsed;
    _held = value > maximum ? maximum : value;
    _end = run && _held > Duration.zero ? _now().add(_held) : null;
    if (running) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (_remaining == Duration.zero) {
          _set(Duration.zero, elapsed: true);
        } else {
          notifyListeners();
        }
      });
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class CookingTimerPanel extends StatelessWidget {
  const CookingTimerPanel(this.clock, {super.key});
  final CookingTimer clock;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: clock,
    builder: (context, _) {
      final l = context.l10n;
      return AnimatedContainer(
        duration: motionTime(context, 250),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: clock.done
                ? const [Color(0xffffeed2), Color(0xffffdbb1)]
                : clock.active
                ? const [Color(0xffe6f8db), Color(0xffc7eddc)]
                : const [Color(0xfff0f5e9), Color(0xffe5f4ed)],
          ),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 13, 15, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 9,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                spacing: 10,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      clock.done ? l.chefTimerDone : l.chefTimer,
                      style: dayType(18, weight: FontWeight.w700),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Dial(clock),
                      const SizedBox(width: 9),
                      Flexible(
                        child: Text(
                          clock.label,
                          key: const Key('timer-label'),
                          style:
                              dayType(
                                24,
                                color: dayLeaf,
                                weight: FontWeight.w700,
                              ).copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: clock.active
                    ? [
                        Semantics(
                          identifier: clock.running
                              ? 'timer-pause'
                              : 'timer-resume',
                          child: IconButton.filled(
                            key: const Key('timer-toggle'),
                            style: IconButton.styleFrom(
                              backgroundColor: dayLeaf,
                              foregroundColor: Colors.white,
                              minimumSize: const Size.square(48),
                            ),
                            tooltip: clock.running
                                ? l.chefTimerPause
                                : l.chefTimerPlay,
                            onPressed: clock.running
                                ? clock.pause
                                : clock.resume,
                            icon: AnimatedSwitcher(
                              duration: motionTime(context, 180),
                              child: Icon(
                                clock.running
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                key: ValueKey(clock.running),
                              ),
                            ),
                          ),
                        ),
                        _MinuteButton(
                          id: 'timer-plus',
                          label: '+ ${l.starterTime(1)}',
                          semantics: l.chefTimerAdd,
                          onTap: clock.canAdd ? clock.addMinute : null,
                        ),
                        IconButton(
                          key: const Key('timer-reset'),
                          tooltip: l.chefTimerReset,
                          onPressed: clock.reset,
                          color: dayLeaf,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ]
                    : [
                        for (final n in const [1, 3, 5, 10])
                          _MinuteButton(
                            id: 'timer-$n',
                            label: l.starterTime(n),
                            onTap: () => clock.start(n),
                          ),
                      ],
              ),
              Text(
                l.chefClockNote,
                style: dayType(
                  13,
                  color: dayMuted,
                  weight: FontWeight.w500,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _Dial extends StatelessWidget {
  const _Dial(this.clock);
  final CookingTimer clock;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: 35,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: clock.fraction),
              duration: motionTime(context, 280),
              curve: settleCurve,
              builder: (context, fraction, _) => CircularProgressIndicator(
                value: fraction,
                strokeWidth: 3.2,
                strokeCap: StrokeCap.round,
                backgroundColor: const Color(0x29185d40),
                color: dayLeaf,
              ),
            ),
          ),
          Icon(
            clock.done
                ? Icons.check_rounded
                : clock.active && !clock.running
                ? Icons.pause_rounded
                : Icons.timer_outlined,
            size: 19,
            color: dayLeaf,
          ),
        ],
      ),
    ),
  );
}

class _MinuteButton extends StatelessWidget {
  const _MinuteButton({
    required this.id,
    required this.label,
    required this.onTap,
    this.semantics,
  });
  final String id, label;
  final String? semantics;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    identifier: id,
    child: TextButton(
      key: Key(id),
      style: TextButton.styleFrom(
        minimumSize: const Size(56, 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        backgroundColor: Colors.white,
        foregroundColor: dayLeaf,
        textStyle: dayType(14),
      ),
      onPressed: onTap,
      child: Text(label, semanticsLabel: semantics),
    ),
  );
}
