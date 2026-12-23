import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/widgets/tarelino_motion.dart';

void main() {
  const box = SizedBox(
    width: 120,
    height: 60,
    child: ColoredBox(color: Colors.teal),
  );

  Widget render(Widget child, {bool reduced = false}) {
    return MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: child),
      ),
    );
  }

  double scale(WidgetTester tester) =>
      tester.widget<Transform>(find.byType(Transform)).transform.entry(0, 0);

  testWidgets('a drag and a second press start at the current scale', (
    tester,
  ) async {
    await tester.pumpWidget(render(const PressFeedback(child: box)));
    final target = find.byType(PressFeedback);
    final first = await tester.startGesture(tester.getCenter(target));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 36));
    final pressed = scale(tester);
    expect(pressed, lessThan(1));
    expect(tester.getSize(target), const Size(120, 60));
    await first.moveBy(const Offset(0, 40));
    await tester.pump();
    expect(scale(tester), closeTo(pressed, .0001));
    await first.up();
    await tester.pump(const Duration(milliseconds: 18));
    final releasing = scale(tester);
    expect(releasing, greaterThan(pressed));
    final second = await tester.startGesture(tester.getCenter(target));
    await tester.pump();
    expect(scale(tester), closeTo(releasing, .0001));
    await second.cancel();
    await tester.pumpAndSettle();
    expect(scale(tester), 1);
  });

  testWidgets('a button becoming disabled during a press cannot stay sunken', (
    tester,
  ) async {
    await tester.pumpWidget(render(const PressFeedback(child: box)));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressFeedback)),
    );
    await tester.pumpAndSettle();
    expect(scale(tester), lessThan(1));
    await tester.pumpWidget(
      render(const PressFeedback(enabled: false, child: box)),
    );
    await tester.pumpAndSettle();
    expect(scale(tester), 1);
    await gesture.up();
    await tester.tap(find.byType(PressFeedback));
    await tester.pump(const Duration(milliseconds: 70));
    expect(scale(tester), 1);
  });

  testWidgets('reduced motion stops a running press and skips entrances', (
    tester,
  ) async {
    const press = PressFeedback(child: box);
    await tester.pumpWidget(render(press));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressFeedback)),
    );
    await tester.pumpAndSettle();
    expect(scale(tester), lessThan(1));
    await tester.pumpWidget(render(press, reduced: true));
    expect(scale(tester), 1);
    await gesture.up();
    await tester.pumpWidget(
      render(const Arrive(delay: 300, child: box), reduced: true),
    );
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 1);
    expect(
      tester.getCenter(find.byType(ColoredBox)),
      tester.getCenter(find.byType(Arrive)),
    );
  });

  testWidgets(
    'a restored selection stays still and a fresh selection animates only once',
    (tester) async {
      Widget spark(bool selected, {bool reduced = false}) => render(
        SelectionSpark(selected: selected, color: Colors.green, child: box),
        reduced: reduced,
      );
      await tester.pumpWidget(spark(true));
      expect(scale(tester), 1);
      await tester.pumpWidget(spark(false));
      await tester.pumpWidget(spark(true));
      expect(scale(tester), lessThan(1));
      await tester.pumpAndSettle();
      await tester.pumpWidget(spark(true));
      expect(scale(tester), 1);
      await tester.pumpWidget(spark(false, reduced: true));
      await tester.pumpWidget(spark(true, reduced: true));
      expect(scale(tester), 1);
    },
  );
}
