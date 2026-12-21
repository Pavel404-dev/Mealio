import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/core/widgets/content_skeleton.dart';

void main() {
  testWidgets('a small loading area announces one status and stays passive', (
    tester,
  ) async {
    const area = Size(260, 145);
    for (final layout in SkeletonLayout.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox.fromSize(
              size: area,
              child: ContentSkeleton(layout, semanticsLabel: 'Loading items'),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.takeException(), isNull, reason: layout.name);
      expect(tester.getSize(find.byType(ContentSkeleton)), area);
      expect(find.bySemanticsLabel('Loading items'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ContentSkeleton),
          matching: find.byType(IgnorePointer),
        ),
        findsOneWidget,
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('diary and profile fit within scrollable content', (
    tester,
  ) async {
    for (final layout in [SkeletonLayout.diary, SkeletonLayout.profile]) {
      await tester.pumpWidget(
        MaterialApp(
          home: ListView(
            children: [
              ContentSkeleton(layout, semanticsLabel: 'Loading items'),
              const Text('Next'),
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final skeleton = tester.getRect(find.byType(ContentSkeleton));
      expect(skeleton.height, greaterThan(0));
      expect(tester.getTopLeft(find.text('Next')).dy, skeleton.bottom);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
