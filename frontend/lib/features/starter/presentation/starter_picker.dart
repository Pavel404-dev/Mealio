import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/localization/language_button.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../auth/presentation/milo_scene.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../domain/starter_recipe.dart';
import 'starter_art.dart';
import 'starter_labels.dart';
import 'starter_visit.dart';
import 'starter_widgets.dart';

enum _Group {
  all,
  produce,
  protein,
  grains,
  fruit;

  String label(AppLocalizations l) => switch (this) {
    all => l.starterAll,
    produce => l.starterProduce,
    protein => l.starterProtein,
    grains => l.starterGrains,
    fruit => l.starterFruit,
  };

  static _Group? of(Product p) => switch (p) {
    Product.tomato ||
    Product.cucumber ||
    Product.broccoli ||
    Product.carrot ||
    Product.avocado => produce,
    Product.berries ||
    Product.banana ||
    Product.mango ||
    Product.apple => fruit,
    Product.eggs ||
    Product.chicken ||
    Product.yogurt ||
    Product.salmon ||
    Product.chickpeas ||
    Product.edamame ||
    Product.tofu ||
    Product.hummus => protein,
    Product.bread ||
    Product.oats ||
    Product.rice ||
    Product.pasta ||
    Product.buckwheat ||
    Product.granola ||
    Product.chia => grains,
    Product.water || Product.oil => null,
  };
}

class StarterPicker extends ConsumerStatefulWidget {
  const StarterPicker({super.key, this.firstVisit = false});
  final bool firstVisit;
  @override
  ConsumerState<StarterPicker> createState() => _StarterPickerState();
}

class _StarterPickerState extends ConsumerState<StarterPicker> {
  final _selected = <Product>{};
  var _group = _Group.all;
  bool _opening = false;
  final _tray = ScrollController();
  @override
  void dispose() {
    _tray.dispose();
    super.dispose();
  }

  void _exit() {
    if (!widget.firstVisit && context.canPop()) {
      context.pop();
    } else {
      finishStarter(context, ref);
    }
  }

  Future<void> _open() async {
    if (_opening) return;
    _opening = true;
    if (widget.firstVisit) {
      unawaited(ref.read(starterVisitProvider.notifier).remember());
    }
    try {
      await context.push<void>(
        '/ideas/results',
        extra: Set<Product>.unmodifiable(_selected),
      );
    } finally {
      _opening = false;
    }
  }

  void _toggle(Product product) {
    if (!MediaQuery.disableAnimationsOf(context)) {
      HapticFeedback.selectionClick();
    }
    final adding = !_selected.contains(product);
    setState(() {
      if (adding) {
        _selected.add(product);
      } else {
        _selected.remove(product);
      }
    });
    if (adding && _tray.hasClients && _tray.offset > 0) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _tray.jumpTo(0);
      } else {
        unawaited(
          _tray.animateTo(
            0,
            duration: const Duration(milliseconds: 245),
            curve: settleCurve,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final visible = Product.values.where(
      (item) =>
          !item.isBasic && (_group == _Group.all || _Group.of(item) == _group),
    );
    final cover = _selected.isEmpty
        ? MiloPose.wave
        : _selected.length == 1
        ? MiloPose.code
        : MiloPose.success;
    return PopScope(
      canPop: !widget.firstVisit && context.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exit();
      },
      child: Theme(
        data: tarelinoAuthTheme(context),
        child: Scaffold(
          key: const Key('starter-picker'),
          backgroundColor: sheet,
          bottomNavigationBar: StarterBar(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_selected.isNotEmpty)
                  _SelectionTray(
                    items: _selected.toList().reversed.toList(),
                    scroll: _tray,
                    remove: _toggle,
                    clear: () => setState(() {
                      _selected.clear();
                      _group = _Group.all;
                    }),
                  ),
                Semantics(
                  identifier: 'starter-show',
                  value: _selected.isEmpty
                      ? null
                      : l.starterSelected(_selected.length),
                  child: AuthSubmit(
                    buttonKey: const Key('starter-show'),
                    label: _selected.isEmpty
                        ? l.starterBrowse
                        : l.starterFind(
                            StarterRecipe.suggestions(_selected).length,
                          ),
                    onPressed: _open,
                  ),
                ),
              ],
            ),
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: SingleChildScrollView(
                  key: const Key('starter-scroll'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _IntroHeader(
                        firstVisit: widget.firstVisit,
                        onExit: _exit,
                        pose: cover,
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(19, 5, 10, 7),
                        child: Row(
                          children: [
                            for (final group in _Group.values)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  key: Key('starter-filter-${group.name}'),
                                  selected: _group == group,
                                  label: Text(group.label(l)),
                                  labelStyle: starterType(
                                    14,
                                    color: _group == group ? Colors.white : ink,
                                    weight: FontWeight.w600,
                                  ),
                                  showCheckmark: false,
                                  shape: const StadiumBorder(),
                                  side: BorderSide(
                                    color: _group == group
                                        ? spruce
                                        : mintBorder,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 8,
                                  ),
                                  backgroundColor: sheet,
                                  selectedColor: spruce,
                                  onSelected: (_) =>
                                      setState(() => _group = group),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 3, 18, 24),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            const gap = 10.0;
                            final minWidth =
                                MediaQuery.textScalerOf(context).scale(14) *
                                6.5;
                            final columns =
                                ((constraints.maxWidth + gap) /
                                        (minWidth + gap))
                                    .floor()
                                    .clamp(1, 4);
                            final items = visible.toList(growable: false);
                            return Column(
                              key: ValueKey(_group),
                              children: [
                                for (
                                  var start = 0;
                                  start < items.length;
                                  start += columns
                                ) ...[
                                  if (start > 0) const SizedBox(height: gap),
                                  Arrive(
                                    delay: (start ~/ columns).clamp(0, 3) * 28,
                                    offset: const Offset(0, 9),
                                    child: IntrinsicHeight(
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          for (
                                            var i = start;
                                            i < start + columns;
                                            i++
                                          ) ...[
                                            if (i > start)
                                              const SizedBox(width: gap),
                                            if (i >= items.length)
                                              const Spacer()
                                            else
                                              Expanded(
                                                key: ValueKey(items[i]),
                                                child: _ProductTile(
                                                  product: items[i],
                                                  horizontal: columns == 1,
                                                  selected: _selected.contains(
                                                    items[i],
                                                  ),
                                                  onTap: () =>
                                                      _toggle(items[i]),
                                                ),
                                              ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IntroHeader extends StatelessWidget {
  const _IntroHeader({
    required this.firstVisit,
    required this.onExit,
    required this.pose,
  });
  final bool firstVisit;
  final VoidCallback onExit;
  final MiloPose pose;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final showBrand =
        !firstVisit ||
        MediaQuery.sizeOf(context).width >=
            170 + MediaQuery.textScalerOf(context).scale(14) * 11.4;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xfff1ffd5), Color(0xffd0f7df), Color(0xff9aebd9)],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 5, 15, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: firstVisit
                          ? Semantics(
                              identifier: 'starter-skip',
                              child: TextButton(
                                key: const Key('starter-skip'),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                ),
                                onPressed: onExit,
                                child: Text(
                                  l.starterSkip,
                                  style: starterType(
                                    14,
                                    weight: FontWeight.w600,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          : StarterTopButton(
                              onPressed: onExit,
                              icon: Icons.arrow_back_rounded,
                              label: l.back,
                            ),
                    ),
                  ),
                  if (showBrand)
                    Image.asset(
                      'assets/tarelino/logo.png',
                      width: 108,
                      semanticLabel: 'Tarelino',
                      filterQuality: FilterQuality.high,
                    ),
                  if (showBrand)
                    const Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: LanguageButton(),
                      ),
                    )
                  else
                    const LanguageButton(),
                ],
              ),
            ),
            LayoutBuilder(
              builder: (context, box) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(16) / 16;
                final hideArt = textScale > 1.45 || box.maxWidth < 310;
                final side = (box.maxWidth * .455).clamp(128.0, 198.0);
                return Stack(
                  children: [
                    if (!hideArt)
                      Positioned(
                        bottom: 0,
                        right: -3,
                        width: side,
                        height: side,
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0x55ffffff),
                          ),
                          child: TickerMode(
                            enabled: ModalRoute.isCurrentOf(context) ?? true,
                            child: MiloScene(
                              pose: pose,
                              top: 0,
                              showBackdrop: false,
                            ),
                          ),
                        ),
                      ),
                    Container(
                      width: double.infinity,
                      constraints: BoxConstraints(
                        minHeight: hideArt ? 0 : side * .97,
                      ),
                      alignment: Alignment.centerLeft,
                      padding: EdgeInsets.fromLTRB(
                        22,
                        16,
                        hideArt ? 20 : side - 2,
                        24,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.starterTitle,
                            style: starterType(
                              box.maxWidth < 365 ? 30 : 34,
                              weight: FontWeight.w800,
                              height: 1.04,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            l.starterHint,
                            style: starterType(
                              15,
                              color: const Color(0xff375f53),
                              weight: FontWeight.w500,
                              height: 1.34,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                color: sheet,
                borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
              ),
              child: SizedBox(height: 17, width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectionTray extends StatelessWidget {
  const _SelectionTray({
    required this.items,
    required this.scroll,
    required this.remove,
    required this.clear,
  });
  final List<Product> items;
  final ScrollController scroll;
  final ValueChanged<Product> remove;
  final VoidCallback clear;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final delete = MaterialLocalizations.of(context).deleteButtonTooltip;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              controller: scroll,
              child: Row(
                spacing: 7,
                children: [
                  for (final item in items)
                    Arrive(
                      key: ValueKey(item),
                      milliseconds: 230,
                      offset: const Offset(0, 7),
                      child: Semantics(
                        label: '$delete · ${item.label(l)}',
                        button: true,
                        excludeSemantics: true,
                        onTap: () => remove(item),
                        child: PressFeedback(
                          child: Material(
                            color: paleMint,
                            borderRadius: BorderRadius.circular(18),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: Key('starter-remove-${item.name}'),
                              onTap: () => remove(item),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 48,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    7,
                                    4,
                                    12,
                                    4,
                                  ),
                                  child: Row(
                                    spacing: 7,
                                    children: [
                                      SizedBox.square(
                                        dimension: 32,
                                        child: StarterArt.product(item),
                                      ),
                                      Text(
                                        item.label(l),
                                        style: starterType(
                                          14,
                                          color: spruce,
                                          weight: FontWeight.w600,
                                        ),
                                      ),
                                      const Icon(
                                        Icons.close_rounded,
                                        size: 17,
                                        color: spruce,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 5),
          IconButton(
            key: const Key('starter-clear'),
            tooltip: l.starterReset,
            onPressed: clear,
            icon: const Icon(Icons.restart_alt_rounded),
            style: IconButton.styleFrom(
              minimumSize: const Size.square(48),
              foregroundColor: spruce,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile({
    required this.product,
    required this.horizontal,
    required this.selected,
    required this.onTap,
  });
  final Product product;
  final bool horizontal;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final duration = starterMotion(context);
    const radius = BorderRadius.all(Radius.circular(22));
    final label = product.label(context.l10n);
    final image = AnimatedScale(
      duration: duration,
      curve: Curves.easeOutBack,
      scale: selected ? 1.09 : 1,
      child: SizedBox.square(dimension: 64, child: StarterArt.product(product)),
    );
    final caption = Text(
      label,
      style: starterType(14, weight: FontWeight.w600),
      textAlign: horizontal ? TextAlign.start : TextAlign.center,
    );
    return Semantics(
      identifier: 'starter-${product.name}',
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: PressFeedback(
        child: AnimatedContainer(
          duration: duration,
          decoration: BoxDecoration(
            color: selected ? const Color(0xffe6f8dc) : const Color(0xfff8f9f4),
            borderRadius: radius,
            border: Border.all(
              width: 1.7,
              color: selected ? spruce : const Color(0xffeef0e9),
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: Key('starter-${product.name}'),
              borderRadius: radius,
              onTap: onTap,
              child: Stack(
                children: [
                  Padding(
                    padding: horizontal
                        ? const EdgeInsets.fromLTRB(12, 6, 25, 6)
                        : const EdgeInsets.fromLTRB(4, 8, 4, 12),
                    child: horizontal
                        ? Row(
                            children: [
                              image,
                              const SizedBox(width: 10),
                              Expanded(child: caption),
                            ],
                          )
                        : Column(
                            children: [
                              Center(child: image),
                              const SizedBox(height: 4),
                              caption,
                            ],
                          ),
                  ),
                  Positioned(
                    top: 5,
                    right: 5,
                    child: SelectionSpark(
                      selected: selected,
                      color: spruce,
                      child: AnimatedScale(
                        duration: duration,
                        curve: Curves.easeOutBack,
                        scale: selected ? 1 : 0,
                        child: const CircleAvatar(
                          radius: 10.5,
                          backgroundColor: spruce,
                          child: Icon(
                            Icons.check_rounded,
                            color: Colors.white,
                            size: 15,
                          ),
                        ),
                      ),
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
