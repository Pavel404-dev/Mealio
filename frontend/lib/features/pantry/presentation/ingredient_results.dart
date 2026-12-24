import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../home/presentation/day_style.dart';
import '../data/pantry_repository.dart';
import '../domain/pantry_failure.dart';
import '../domain/pantry_item.dart';

class EmptyIngredientSearch extends StatelessWidget {
  const EmptyIngredientSearch({super.key, required this.clear});
  final VoidCallback? clear;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SingleChildScrollView(
      child: clear == null
          ? Center(child: Text(l.noIngredients, textAlign: TextAlign.center))
          : Column(
              children: [
                TarelinoPanel(
                  radius: 21,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      spacing: 12,
                      children: [
                        Image.asset(
                          'assets/tarelino/inspect.webp',
                          width: 64,
                          height: 72,
                          excludeFromSemantics: true,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              Text(
                                l.noIngredients,
                                style: dayType(17, weight: FontWeight.w700),
                              ),
                              Text(
                                l.ingredientSearchHint,
                                style: dayType(15, weight: FontWeight.w500),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('ingredient-clear-search'),
                  onPressed: clear,
                  child: Text(l.ingredientBrowse),
                ),
              ],
            ),
    );
  }
}

/// The picker owns the first lookup and selection. Extra pages belong
/// only to that result set, even if an old response arrives much later.
class IngredientResults extends ConsumerStatefulWidget {
  IngredientResults({
    required this.firstPage,
    required this.search,
    required this.choice,
    this.serverCount,
    this.padding,
    this.listKey,
  }) : super(key: ObjectKey(firstPage));

  final List<Ingredient> firstPage;
  final String search;
  final Widget Function(Ingredient) choice;
  // Pantry can append local translations. Only server rows advance the offset.
  final int? serverCount;
  final EdgeInsets? padding;
  final Key? listKey;

  @override
  ConsumerState<IngredientResults> createState() => _IngredientResultsState();
}

class _IngredientResultsState extends ConsumerState<IngredientResults> {
  late final _items = [...widget.firstPage];
  late int _offset = widget.serverCount ?? _items.length;
  late bool _more = _offset == ingredientPageSize;
  bool _loading = false;
  PantryFailure? _error;

  Future<void> _next() async {
    if (_loading || !_more) return;
    final storage = ref.read(secureStorageServiceProvider);
    final lifetime = storage.sessionLifetime;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await ref
          .read(pantryRepositoryProvider)
          .searchIngredients(search: widget.search, offset: _offset);
      if (!mounted || !storage.ownsSession(lifetime)) return;
      final seen = _items.map((item) => item.id).toSet();
      setState(() {
        _items.addAll(rows.where((item) => seen.add(item.id)));
        _offset += rows.length;
        _more = rows.length == ingredientPageSize;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || !storage.ownsSession(lifetime)) return;
      setState(() {
        _loading = false;
        _error = error is PantryFailure
            ? error
            : PantryFailure.searchUnexpected();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListView.builder(
      key: widget.listKey,
      padding: widget.padding,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: _items.length + (_more ? 1 : 0),
      itemBuilder: (context, index) {
        if (index < _items.length) return widget.choice(_items[index]);
        return Column(
          children: [
            if (_error case final failure?)
              Text(
                failure.localized(l, PantryOperation.search),
                textAlign: TextAlign.center,
              ),
            TextButton(
              key: const Key('ingredient-load-more'),
              onPressed: _loading ? null : _next,
              child: InlineAction(
                busy: _loading,
                label: _error == null ? l.recipesLoadMore : l.retry,
              ),
            ),
          ],
        );
      },
    );
  }
}
