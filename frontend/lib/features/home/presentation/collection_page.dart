import 'package:flutter/material.dart';

import 'day_preferences.dart';
import 'day_shortcuts.dart';
import 'day_style.dart';

/// Let translated titles use a second line beside the actions.
AppBar collectionBar(
  BuildContext context,
  String title, {
  Widget? leading,
  List<Widget> actions = const [],
}) {
  final large = MediaQuery.textScalerOf(context).scale(16) > 20;
  final style = IconButtonThemeData(
    style: IconButton.styleFrom(
      foregroundColor: dayLeaf,
      backgroundColor: Colors.white,
      minimumSize: const Size.square(48),
    ),
  );
  final back =
      leading ?? (Navigator.canPop(context) ? const BackButton() : null);
  return AppBar(
    toolbarHeight: large ? 89 : 68,
    leadingWidth: 64,
    leading: back == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Center(
              child: IconButtonTheme(data: style, child: back),
            ),
          ),
    titleSpacing: 8,
    title: Text(
      title,
      maxLines: 2,
      style: dayType(21, weight: FontWeight.w700),
    ),
    actions: [
      for (final action in actions)
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: IconButtonTheme(data: style, child: action),
        ),
      const SizedBox(width: 10),
    ],
  );
}

class CollectionEmpty extends StatelessWidget {
  const CollectionEmpty({
    super.key,
    required this.art,
    required this.title,
    this.body,
    this.action,
  });
  final DayShortcut art;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
    decoration: dayPanel(radius: 26),
    child: Column(
      children: [
        ToolArt(art, size: 92),
        const SizedBox(height: 12),
        Text(
          title,
          style: dayType(21, weight: FontWeight.w700),
          textAlign: TextAlign.center,
        ),
        if (body != null) ...[
          const SizedBox(height: 7),
          Text(
            body!,
            style: dayType(
              16,
              color: dayMuted,
              weight: FontWeight.w500,
              height: 1.32,
            ),
            textAlign: TextAlign.center,
          ),
        ],
        if (action != null) ...[const SizedBox(height: 18), action!],
      ],
    ),
  );
}
