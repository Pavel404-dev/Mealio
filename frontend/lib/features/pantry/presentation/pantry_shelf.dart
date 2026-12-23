import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/localization/l10n.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../../home/presentation/day_style.dart';
import 'ingredient_art.dart';
import 'pantry_catalog.dart';

class PantryShelf extends StatelessWidget {
  const PantryShelf({
    super.key,
    required this.entries,
    required this.columns,
    required this.first,
    required this.last,
  });

  final List<StockEntry> entries;
  final int columns;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    if (columns == 1) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: DecoratedBox(
          decoration: dayPanel(radius: 22),
          child: _Item(entry: entries.single, compact: false),
        ),
      );
    }
    const corner = Radius.circular(26);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.vertical(
          top: first ? corner : Radius.zero,
          bottom: last ? corner : Radius.zero,
        ),
        border: Border.all(color: const Color(0x186c9c8b), width: .75),
        gradient: const LinearGradient(
          colors: [
            Color(0xffdfefe8),
            Color(0xfff5fbf4),
            Color(0xffe6f4f1),
            Color(0xffdbeee9),
          ],
          stops: [0, .28, .76, 1],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: 76,
            left: 7,
            right: 7,
            height: 18,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xffc8e3d8),
                    Colors.white,
                    Color(0xfff8fffc),
                    Color(0xffb3d5ca),
                    Color(0xffa3c4b8),
                  ],
                  stops: [0, .5, .61, .89, 1],
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x1831614c),
                    blurRadius: 9,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in entries)
                  Expanded(child: _Item(entry: entry, compact: true)),
                if (columns > entries.length)
                  Spacer(flex: columns - entries.length),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({required this.entry, required this.compact});
  final StockEntry entry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final item = entry.item;
    final name = item.ingredient.name;
    final date = entry.expiry;
    final grams = formatStockQuantity(item.quantityG);
    final details = date == null
        ? l.quantityGrams(grams)
        : l.quantityWithExpiry(grams, formatStockDate(date));
    final status = switch (entry.group) {
      StockFilter.undated => l.stockNoDate,
      StockFilter.expired => l.stockExpired,
      StockFilter.soon => l.stockSoon,
      StockFilter.all => '',
    };
    void edit() {
      FocusScope.of(context).unfocus();
      context.push('/pantry/${Uri.encodeComponent(item.id)}/edit', extra: item);
    }

    return Semantics(
      button: true,
      excludeSemantics: true,
      label: [name, details, if (status.isNotEmpty) status].join(', '),
      hint: l.editIngredient,
      onTap: edit,
      child: PressFeedback(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: Key('pantry-item-${item.id}'),
            onTap: edit,
            borderRadius: BorderRadius.circular(19),
            child: compact
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(3, 10, 3, 15),
                    child: Column(
                      children: [
                        IngredientArt(name, size: 78),
                        const SizedBox(height: 17),
                        Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: dayType(15, weight: FontWeight.w700),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          l.quantityGrams(grams),
                          textAlign: TextAlign.center,
                          style: dayType(
                            14,
                            color: const Color(0xff425f55),
                            weight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 7),
                        _DatePill(entry: entry),
                      ],
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        IngredientArt(name, size: 60),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: dayType(17, weight: FontWeight.w700),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                details,
                                style: dayType(
                                  15,
                                  color: dayMuted,
                                  weight: FontWeight.w500,
                                ),
                              ),
                              if (entry.group == StockFilter.expired ||
                                  entry.group == StockFilter.soon) ...[
                                const SizedBox(height: 7),
                                _DatePill(entry: entry, label: status),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 5),
                        const Icon(Icons.chevron_right_rounded, color: dayLeaf),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _DatePill extends StatelessWidget {
  const _DatePill({required this.entry, this.label});
  final StockEntry entry;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final date = entry.expiry;
    final (paper, ink) = switch (entry.group) {
      StockFilter.expired => (const Color(0xffffe5df), const Color(0xff922f22)),
      StockFilter.soon => (const Color(0xffffedc5), const Color(0xff744410)),
      StockFilter.undated => (const Color(0xc9ffffff), dayMuted),
      StockFilter.all => (const Color(0xffcef0d5), dayLeaf),
    };
    final shortDate = date == null
        ? l.stockNoDate
        : DateFormat.MMMd(
            Localizations.localeOf(context).toString(),
          ).format(date);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: paper,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 8),
        child: Text(
          label ??
              (entry.group == StockFilter.expired ? l.stockExpired : shortDate),
          textAlign: TextAlign.center,
          style: dayType(12, color: ink),
        ),
      ),
    );
  }
}
