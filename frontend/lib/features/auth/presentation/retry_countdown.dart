import 'dart:async';

import 'package:flutter/foundation.dart';

/// Local display of the server's Retry-After delay. Never resends by itself.
class RetryCountdown extends ChangeNotifier {
  Timer? _timer;
  int _seconds = 0;

  int get seconds => _seconds;
  bool get active => _seconds > 0;

  void start(int? delay) {
    if (delay == null || delay <= 0) return;
    _timer?.cancel();
    _seconds = delay;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      // tick includes callbacks missed while the application was backgrounded.
      _seconds = timer.tick >= delay ? 0 : delay - timer.tick;
      if (!active) timer.cancel();
      notifyListeners();
    });
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
