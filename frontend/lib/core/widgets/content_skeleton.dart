import 'package:flutter/material.dart';

import 'loading_motion.dart';

enum SkeletonLayout {
  pantry,
  ingredients,
  recipes,
  recipeDetail,
  suggestions,
  diary,
  plans,
  planDetail,
  shopping,
  profile,
}

/// A single noninteractive mask for the pending content region. Search, date,
/// retry and navigation controls stay outside it. Nothing depends on user data.
class ContentSkeleton extends StatelessWidget {
  const ContentSkeleton(this.layout, {super.key, this.semanticsLabel});

  final SkeletonLayout layout;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) => LoadingShimmer(
    semanticsLabel: semanticsLabel,
    child: SizedBox(
      width: double.infinity,
      // Diary and profile sit in scrollable columns. The rest can fill their
      // viewport, including when it shrinks to make room for the keyboard.
      height: switch (layout) {
        SkeletonLayout.diary => 380,
        SkeletonLayout.profile => 280,
        _ => double.infinity,
      },
      child: CustomPaint(painter: _ContentMask(layout)),
    ),
  );
}

class _ContentMask extends CustomPainter {
  const _ContentMask(this.layout);
  final SkeletonLayout layout;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 120 || size.height == 0) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final ink = Paint()..color = Colors.white;
    final outline = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final margin = switch (layout) {
      SkeletonLayout.diary || SkeletonLayout.profile => 1.0,
      SkeletonLayout.ingredients || SkeletonLayout.suggestions => 16.0,
      _ => 20.0,
    };
    final width = size.width - 2 * margin;

    void bar(double y, double fraction, {double x = 0, double h = 10}) {
      final rect = Rect.fromLTWH(margin + x, y, (width - x) * fraction, h);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(h / 2)),
        ink,
      );
    }

    void card(double y, double height) {
      final rect = Rect.fromLTWH(margin, y, width, height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(20)),
        outline,
      );
    }

    void nutrition(double top) {
      card(top, 162);
      bar(top + 18, .64, x: 16, h: 15);
      for (var n = 0; n < 4; n++) {
        bar(top + 51 + n * 24, .38 + (n % 3) * .085, x: 16);
      }
    }

    var y = 12.0;
    switch (layout) {
      case SkeletonLayout.profile:
        bar(2, .28);
        bar(29, .55, h: 19);
        card(76, 56);
        card(150, 56);
        bar(230, 1, h: 48);
      case SkeletonLayout.recipeDetail:
        bar(16, .79, h: 24);
        bar(64, .93);
        bar(84, .64);
        bar(125, .45, h: 15);
        for (var i = 0; i < 4; i++) {
          bar(157 + 23.0 * i, .35 + (i % 3) * .09);
        }
        bar(280, .52, h: 19);
        y = 311;
      case SkeletonLayout.diary:
        nutrition(2);
        y = 178;
      case SkeletonLayout.shopping || SkeletonLayout.planDetail:
        bar(14, .74, h: 21);
        bar(62, .46, h: 14);
        y = 94;
        if (layout == SkeletonLayout.planDetail) {
          nutrition(y);
          y += 176;
        }
      default:
        break;
    }

    // The last row may be cropped by the keyboard, like the loaded list.
    final rowHeight = switch (layout) {
      SkeletonLayout.profile => 0.0,
      SkeletonLayout.ingredients || SkeletonLayout.recipeDetail => 60.0,
      SkeletonLayout.recipes => 222.0,
      SkeletonLayout.suggestions || SkeletonLayout.planDetail => 150.0,
      SkeletonLayout.diary || SkeletonLayout.shopping => 106.0,
      SkeletonLayout.pantry => 96.0,
      SkeletonLayout.plans => 82.0,
    };
    for (var i = 0; rowHeight > 0 && y < size.height; i++) {
      final plain =
          layout == SkeletonLayout.ingredients ||
          layout == SkeletonLayout.recipeDetail;
      if (!plain) card(y, rowHeight - 12);
      if (layout == SkeletonLayout.pantry) {
        canvas.drawCircle(Offset(margin + 36, y + 42), 20, ink);
      }
      final x = plain
          ? 0.0
          : layout == SkeletonLayout.pantry
          ? 70.0
          : 17.0;
      final title = const [.59, .73, .48, .64][i % 4];
      bar(y + 15, title, x: x, h: 14);
      bar(y + 40, title * .6, x: x);
      if (rowHeight > 100) bar(y + 64, .44, x: x);
      if (rowHeight > 130) bar(y + 96, .7, x: x);
      if (layout == SkeletonLayout.recipes) {
        for (var n = 0; n < 4; n++) {
          bar(y + 116 + 21.0 * n, .34 + (n % 3) * .08, x: x);
        }
      }
      y += rowHeight;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ContentMask oldDelegate) => oldDelegate.layout != layout;
}
