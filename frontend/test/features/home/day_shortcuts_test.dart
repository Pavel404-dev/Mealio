import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/features/home/presentation/day_preferences.dart';
import 'package:mealio/features/home/presentation/day_shortcuts.dart';

void main() {
  testWidgets('a cold shortcut never shows a blank badge while decoding', (
    tester,
  ) async {
    for (final item in DayShortcut.values) {
      await tester.pumpWidget(
        MaterialApp(home: Center(child: ToolArt(item, size: 50, badge: true))),
      );
      final art = find.byType(ToolArt);
      expect(tester.getSize(art), const Size.square(50));
      expect(
        find.descendant(of: art, matching: find.byType(Icon)),
        findsOneWidget,
        reason: item.name,
      );
      final picture = find.descendant(of: art, matching: find.byType(Image));
      final widget = tester.widget<Image>(picture);
      final asset = widget.image as AssetImage;
      expect(asset.assetName, startsWith('assets/tarelino/'));
      const decoded = SizedBox.expand();
      expect(
        widget.frameBuilder!(tester.element(picture), decoded, 0, false),
        same(decoded),
      );
    }
  });
}
