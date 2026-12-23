import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../home/presentation/day_style.dart';
import '../../starter/presentation/collection_controls.dart';
import '../domain/pantry_item.dart';
import 'pantry_catalog.dart';
import 'pantry_shelf.dart';

class PantryInventory extends StatefulWidget {
  const PantryInventory({super.key, required this.items, required this.hero});
  final List<PantryItem> items;
  final Widget hero;

  @override
  State<PantryInventory> createState() => _PantryInventoryState();
}

class _PantryInventoryState extends State<PantryInventory> {
  final _query = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _filterScroll = ScrollController();
  late final AppLifecycleListener _lifecycle;
  Timer? _midnight;
  bool _list = false;
  StockFilter _filter = StockFilter.all;
  late List<StockEntry> _entries;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_searchFocusChanged);
    _lifecycle = AppLifecycleListener(onResume: _checkDay);
    _index();
  }

  @override
  void didUpdateWidget(PantryInventory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items != widget.items) _index();
  }

  void _index() {
    final now = DateTime.now();
    _entries = [for (final item in widget.items) StockEntry(item, now)]
      ..sort(StockEntry.compare);
    _midnight?.cancel();
    if (_entries.any((e) => e.expiry != null)) {
      final next = stockDay(now).add(const Duration(days: 1));
      _midnight = Timer(next.difference(now), _checkDay);
    }
  }

  void _checkDay() {
    if (mounted) setState(_index);
  }

  void _searchFocusChanged() {
    if (_focus.hasFocus && _scroll.hasClients) _scroll.jumpTo(0);
    setState(() {});
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _midnight?.cancel();
    _query.dispose();
    _focus.dispose();
    _scroll.dispose();
    _filterScroll.dispose();
    super.dispose();
  }

  void _reset() {
    _focus.unfocus();
    if (_filterScroll.hasClients) _filterScroll.jumpTo(0);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _query.clear();
      _filter = StockFilter.all;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final words = stockWords(_query.text);
    final visible = _entries.where((e) => e.matches(_filter, words)).toList();
    final large = MediaQuery.textScalerOf(context).scale(15) > 20;
    final searching = _focus.hasFocus || _query.text.isNotEmpty;
    final filters = <Widget>[];
    for (final option in StockFilter.values) {
      final count = _entries.where((e) => e.matches(option, words)).length;
      if (count == 0 && option != StockFilter.all && option != _filter) {
        continue;
      }
      final label = switch (option) {
        StockFilter.all => l.starterAll,
        StockFilter.soon => l.stockSoon,
        StockFilter.expired => l.stockExpired,
        StockFilter.undated => l.stockNoDate,
      };
      filters.add(
        CollectionFilter(
          id: 'pantry-filter-${option.name}',
          label: '$label  $count',
          selected: option == _filter,
          onTap: () => setState(() => _filter = option),
        ),
      );
    }
    final now = DateTime.now();
    final utcDayDiffers = now.day != now.toUtc().day;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final side = width < 360 ? 13.0 : 18.0;
        final allowShelves = !large && width >= 294 && widget.items.length > 1;
        final columns = !allowShelves || _list
            ? 1
            : (width - 2 * side) / 3 <
                  MediaQuery.textScalerOf(context).scale(15) * 6.5
            ? 2
            : 3;
        final rows = (visible.length / columns).ceil();
        return ListView.builder(
          key: const Key('pantry-list'),
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(side, 2, side, 30),
          itemCount: rows + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!searching) ...[widget.hero, const SizedBox(height: 15)],
                  CollectionSearch(
                    id: 'pantry-search',
                    controller: _query,
                    focus: _focus,
                    hint: l.searchIngredients,
                    onChanged: () => setState(() {}),
                  ),
                  if (filters.length > 1) ...[
                    const SizedBox(height: 10),
                    if (large)
                      Wrap(spacing: 7, runSpacing: 7, children: filters)
                    else
                      SingleChildScrollView(
                        key: const Key('pantry-filters'),
                        controller: _filterScroll,
                        scrollDirection: Axis.horizontal,
                        child: Row(spacing: 7, children: filters),
                      ),
                  ],
                  if (_filter == StockFilter.expired ||
                      (utcDayDiffers && _entries.any((e) => e.expiry != null)))
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        [
                          if (_filter == StockFilter.expired) l.stockPastNote,
                          if (utcDayDiffers) l.stockDateNote,
                        ].join(' '),
                        style: dayType(
                          14,
                          color: dayMuted,
                          weight: FontWeight.w500,
                        ),
                      ),
                    ),
                  if (visible.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 28,
                        horizontal: 15,
                      ),
                      child: Column(
                        children: [
                          const Icon(
                            Icons.search_off_rounded,
                            size: 40,
                            color: dayMuted,
                          ),
                          const SizedBox(height: 10),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              l.dayNothingFound,
                              style: dayType(19),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 9),
                          TextButton(
                            key: const Key('pantry-reset'),
                            onPressed: _reset,
                            child: Text(
                              l.bookReset,
                              style: dayType(16, color: dayLeaf),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    const SizedBox(height: 9),
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              l.stockInPantry,
                              style: dayType(20, weight: FontWeight.w700),
                            ),
                          ),
                        ),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            '${visible.length}',
                            style: dayType(16, color: dayMuted),
                          ),
                        ),
                        if (allowShelves) ...[
                          const SizedBox(width: 4),
                          Semantics(
                            identifier: 'pantry-layout',
                            child: IconButton(
                              key: const Key('pantry-layout'),
                              onPressed: () => setState(() => _list = !_list),
                              tooltip: _list ? l.stockShelves : l.stockList,
                              icon: Icon(
                                _list
                                    ? Icons.grid_view_rounded
                                    : Icons.view_list_rounded,
                                color: dayLeaf,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    SizedBox(height: allowShelves ? 4 : 12),
                  ],
                ],
              );
            }
            final start = (index - 1) * columns;
            return Arrive(
              key: ValueKey((columns, visible[start].item.id)),
              offset: const Offset(0, 10),
              delay: index.clamp(1, 3) * 33,
              child: PantryShelf(
                columns: columns,
                entries: visible.sublist(
                  start,
                  (start + columns).clamp(0, visible.length),
                ),
                first: index == 1,
                last: index == rows,
              ),
            );
          },
        );
      },
    );
  }
}
