import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../home/presentation/day_style.dart';

/// One session per open recipe. Only the displayed time ticks. A delayed frame
/// or a language change never subtracts the wrong number of seconds.
class CookingTimer extends ChangeNotifier {
  CookingTimer({DateTime Function()? now}) : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  static const maximum = Duration(hours: 1);
  Duration _held = Duration.zero;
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

  void start(int minutes) => _set(Duration(minutes: minutes), run: true);
  void addMinute() =>
      _set(_remaining + const Duration(minutes: 1), run: running);
  void resume() => _set(_held, run: true);
  void pause() {
    if (!running) return;
    final left = _remaining;
    _set(left, elapsed: left == Duration.zero);
  }

  void reset() => _set(Duration.zero);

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
      return DecoratedBox(
        decoration: BoxDecoration(
          color: clock.done ? const Color(0xffffebcc) : daySoft,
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
                  Text(
                    clock.label,
                    key: const Key('timer-label'),
                    style: dayType(24, color: dayLeaf, weight: FontWeight.w700)
                        .copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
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
                            icon: Icon(
                              clock.running
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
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
