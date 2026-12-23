import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_motion.dart';
import 'day_preferences.dart';
import 'day_style.dart';

extension _Appearance on DayShortcut {
  String label(BuildContext context) {
    final l = context.l10n;
    return switch (this) {
      DayShortcut.recipes => l.recipes,
      DayShortcut.pantry => l.pantry,
      DayShortcut.shopping => l.shoppingList,
      DayShortcut.favorites => l.dayFavorites,
      DayShortcut.plans => l.mealPlanSavedPlans,
      DayShortcut.ideas => l.starterTitle,
    };
  }

  ({String asset, Color tint, IconData icon}) get art => switch (this) {
    DayShortcut.recipes => (
      asset: 'tool-book',
      tint: const Color(0xffffdfb7),
      icon: Icons.menu_book_rounded,
    ),
    DayShortcut.pantry => (
      asset: 'tool-fridge',
      tint: const Color(0xffc4eedc),
      icon: Icons.kitchen_rounded,
    ),
    DayShortcut.shopping => (
      asset: 'tool-bag',
      tint: const Color(0xffffe5a4),
      icon: Icons.shopping_bag_outlined,
    ),
    DayShortcut.favorites => (
      asset: 'tool-heart',
      tint: const Color(0xffffd5db),
      icon: Icons.favorite_border_rounded,
    ),
    DayShortcut.plans => (
      asset: 'tool-date',
      tint: const Color(0xffcde7ff),
      icon: Icons.calendar_month_rounded,
    ),
    // A single icon avoids decoding the entire ingredient sheet for one badge.
    DayShortcut.ideas => (
      asset: 'avatar-avo',
      tint: const Color(0xffd8f697),
      icon: Icons.restaurant_rounded,
    ),
  };
}

class ToolArt extends StatelessWidget {
  const ToolArt(this.item, {super.key, this.size = 46, this.badge = false});
  final bool badge;
  final DayShortcut item;
  final double size;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: size,
      height: size,
      padding: badge ? const EdgeInsets.all(3) : null,
      decoration: badge
          ? BoxDecoration(
              color: item.art.tint.withValues(alpha: .72),
              borderRadius: BorderRadius.circular(17),
            )
          : null,
      child: Image.asset(
        'assets/tarelino/${item.art.asset}.webp',
        filterQuality: FilterQuality.high,
        frameBuilder: (context, child, frame, _) => frame == null
            ? Icon(item.art.icon, color: dayLeaf, size: size * .54)
            : child,
      ),
    ),
  );
}

class DayShortcuts extends StatelessWidget {
  const DayShortcuts({
    super.key,
    required this.preferences,
    required this.onTap,
  });
  final DayPreferences preferences;
  final ValueChanged<DayShortcut> onTap;

  @override
  Widget build(BuildContext context) {
    final items = preferences.shortcuts;
    return Column(
      spacing: 11,
      children: [
        for (int i = 0; i < items.length; i += 2)
          IntrinsicHeight(
            child: Row(
              spacing: 11,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in items.skip(i).take(2))
                  Expanded(
                    child: Arrive(
                      key: ValueKey(item),
                      delay: items.indexOf(item) * 32,
                      offset: const Offset(0, 15),
                      child: _tile(context, item),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _tile(BuildContext context, DayShortcut item) {
    final tint = item.art.tint;
    final count = preferences.favorites.length;
    return Semantics(
      identifier: 'shortcut-${item.name}',
      child: PressFeedback(
        child: Material(
          color: tint,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: Key('shortcut-${item.name}'),
            onTap: () => onTap(item),
            child: Ink(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0x66ffffff), Color(0x00ffffff)],
                ),
              ),
              child: Stack(
                children: [
                  Positioned(
                    right: -12,
                    bottom: -36,
                    child: Container(
                      height: 123,
                      width: 123,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0x2effffff),
                        border: Border.all(color: const Color(0x72ffffff)),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 4,
                    bottom: 0,
                    child: ToolArt(item, size: 82),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 123),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 14, 9, 71),
                      child: Text(
                        item.label(context),
                        style: dayType(
                          17.5,
                          weight: FontWeight.w700,
                          height: 1.13,
                        ),
                      ),
                    ),
                  ),
                  if (item == DayShortcut.favorites && count > 0)
                    Positioned(
                      left: 14,
                      bottom: 14,
                      child: Text(
                        '$count',
                        style: dayType(16, color: const Color(0xff8a283c)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ShortcutPicker extends StatefulWidget {
  const ShortcutPicker({super.key, required this.initial});
  final List<DayShortcut> initial;
  @override
  State<ShortcutPicker> createState() => _ShortcutPickerState();
}

class _ShortcutPickerState extends State<ShortcutPicker> {
  late final _draft = [...widget.initial];
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final full = _draft.length == DayPreferences.defaults.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l.dayChooseFour, style: dayType(15, color: dayMuted)),
        const SizedBox(height: 10),
        for (final item in DayShortcut.values)
          CheckboxListTile(
            key: Key('pin-${item.name}'),
            secondary: ToolArt(item, size: 42),
            title: Text(item.label(context), style: dayType(16)),
            contentPadding: EdgeInsets.zero,
            value: _draft.contains(item),
            onChanged: full && !_draft.contains(item)
                ? null
                : (checked) => setState(() {
                    if (checked == true) {
                      _draft.add(item);
                    } else {
                      _draft.remove(item);
                    }
                  }),
          ),
        const SizedBox(height: 10),
        FilledButton(
          key: const Key('save-shortcuts'),
          onPressed: full ? () => Navigator.pop(context, _draft) : null,
          child: Text(l.saveChanges),
        ),
      ],
    );
  }
}
