import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/features/starter/presentation/cooking_timer.dart';

void main() {
  testWidgets(
    'a delayed timer tick reconciles the entire elapsed interval once',
    (tester) async {
      var now = DateTime.utc(2026, 1, 1);
      final timer = CookingTimer(now: () => now);
      var completed = 0;
      timer.addListener(() {
        if (timer.done) completed++;
      });
      timer.start(3);
      expect(timer.label, '03:00');
      now = now.add(const Duration(seconds: 95, milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      expect(timer.label, '01:25');
      now = now.add(const Duration(minutes: 11));
      await tester.pump(const Duration(seconds: 1));
      expect(timer.label, '00:00');
      expect(timer.done, isTrue);
      expect(timer.running, isFalse);
      await tester.pump(const Duration(seconds: 5));
      expect(completed, 1);
      timer.start(1);
      expect(timer.done, isFalse);
      expect(timer.label, '01:00');
      timer.dispose();
      await tester.pump(const Duration(minutes: 2));
    },
  );

  testWidgets(
    'paused and running additions respect the hour limit and never start a second clock',
    (tester) async {
      var now = DateTime.utc(2026);
      final timer = CookingTimer(now: () => now);
      timer.start(1);
      now = now.add(const Duration(seconds: 13));
      timer.pause();
      now = now.add(const Duration(hours: 12));
      expect(timer.label, '00:47');
      expect(timer.fraction, closeTo(47 / 60, .0001));
      timer.addMinute();
      expect(timer.running, isFalse);
      expect(timer.label, '01:47');
      expect(timer.fraction, closeTo(107 / 120, .0001));
      timer.resume();
      now = now.add(const Duration(seconds: 40));
      timer.addMinute();
      expect(timer.label, '02:07');
      expect(timer.fraction, closeTo(127 / 180, .0001));
      expect(timer.running, isTrue);
      for (int i = 0; i < 60; i++) {
        timer.addMinute();
      }
      expect(timer.label, '60:00');
      expect(timer.canAdd, isFalse);
      timer.reset();
      expect(timer.fraction, 0);
      expect(timer.running, isFalse);
      expect(timer.active, isFalse);
      expect(timer.done, isFalse);
      expect(timer.label, '00:00');
      timer.dispose();
    },
  );
}
