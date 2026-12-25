import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../domain/starter_recipe.dart';
import '../domain/starter_batch.dart';
import 'starter_art.dart';
import 'starter_widgets.dart';
import 'starter_labels.dart';

Future<StarterBatch?> reviewStarter(BuildContext context, StarterBatch batch) =>
    showModalBottomSheet<StarterBatch>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: sheet,
      constraints: const BoxConstraints(maxWidth: 580),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) =>
          Theme(data: tarelinoAuthTheme(context), child: _Weights(batch)),
    );

class _Weights extends StatefulWidget {
  const _Weights(this.batch);
  final StarterBatch batch;
  @override
  State<_Weights> createState() => _WeightsState();
}

class _WeightsState extends State<_Weights> {
  final _form = GlobalKey<FormState>();
  late int _eggs = switch (widget.batch) {
    ToastBatch(:final eggs) => eggs,
    _ => 0,
  };
  final _amounts = <Product, int>{};
  late int _bread, _avocado, _egg;
  bool _closing = false;

  void _apply() {
    if (_closing || ModalRoute.of(context)?.isCurrent != true) return;
    final form = _form.currentState!;
    final errors = form.validateGranularly();
    if (errors.isNotEmpty) {
      Scrollable.ensureVisible(errors.first.context, alignment: .5);
      return;
    }
    _closing = true;
    form.save();
    Navigator.pop(
      context,
      widget.batch is MealBatch
          ? MealBatch(
              widget.batch.template,
              servings: widget.batch.servings,
              amounts: _amounts,
            )
          : ToastBatch(
              servings: widget.batch.servings,
              eggs: _eggs,
              sliceG: _bread,
              eggG: _egg,
              avocadoG: _avocado,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          key: Key('${widget.batch.slug}-weights'),
          padding: const EdgeInsets.fromLTRB(21, 14, 21, 18),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(l.toastReview, style: starterType(25)),
                      ),
                    ),
                    IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonLabel,
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (widget.batch case final ToastBatch toast) ...[
                  TarelinoPanel(
                    radius: 21,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 12, 14, 12),
                      child: Row(
                        children: [
                          Image.asset(
                            'assets/tarelino/avatar-milo.webp',
                            width: 60,
                            height: 60,
                            semanticLabel: l.dayAvatarMilo,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l.toastMiloHint,
                              style: starterType(
                                15,
                                height: 1.32,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      Text(l.toastEggCount, style: starterType(16)),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: paleMint,
                          borderRadius: BorderRadius.circular(26),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final n in [1, 2])
                              Semantics(
                                identifier: 'toast-eggs-$n',
                                selected: n == _eggs,
                                label: '${l.toastEggCount} · $n',
                                excludeSemantics: true,
                                button: true,
                                onTap: () => setState(() => _eggs = n),
                                child: TextButton(
                                  key: Key('toast-eggs-$n'),
                                  style: TextButton.styleFrom(
                                    shape: const StadiumBorder(),
                                    backgroundColor: n == _eggs ? spruce : null,
                                    foregroundColor: n == _eggs
                                        ? Colors.white
                                        : spruce,
                                    minimumSize: const Size(54, 48),
                                  ),
                                  onPressed: () => setState(() => _eggs = n),
                                  child: Text('$n'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 17),
                  Text(l.toastDefaults, style: starterType(14, color: softInk)),
                  _weight(
                    Product.bread,
                    l.toastSlice,
                    toast.sliceG,
                    250,
                    (g) => _bread = g,
                  ),
                  _weight(
                    Product.avocado,
                    l.toastAvocado,
                    toast.avocadoG,
                    500,
                    (g) => _avocado = g,
                  ),
                  _weight(
                    Product.eggs,
                    l.toastEgg,
                    toast.eggG,
                    150,
                    (g) => _egg = g,
                  ),
                ] else ...[
                  Text(
                    l.starterMealWeights,
                    style: starterType(
                      15,
                      height: 1.36,
                      weight: FontWeight.w500,
                    ),
                  ),
                  for (final item in widget.batch.portions)
                    _weight(
                      item.product,
                      item.product.fullLabel(l),
                      item.amount,
                      MealBatch.maximum(item.product),
                      (amount) => _amounts[item.product] = amount,
                      ml: item.measure == Measure.ml,
                    ),
                ],
                const SizedBox(height: 15),
                Text(
                  l.toastEstimate,
                  style: starterType(
                    14,
                    color: softInk,
                    height: 1.38,
                    weight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 15),
                Semantics(
                  identifier: '${widget.batch.slug}-calculate',
                  child: FilledButton(
                    key: Key('${widget.batch.slug}-calculate'),
                    onPressed: _apply,
                    child: Text(l.toastCalculate, textAlign: TextAlign.center),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _weight(
    Product item,
    String label,
    int amount,
    int max,
    ValueChanged<int> save, {
    bool ml = false,
  }) {
    final l = context.l10n;
    final unit = ml ? 'ml' : 'grams';
    final id = '${widget.batch.slug}-$unit-${item.name}';
    final error = ml ? l.starterMlError(max) : l.toastWeightError(max);
    final field = Semantics(
      identifier: id,
      label: label,
      child: TextFormField(
        key: Key(id),
        initialValue: amount.toString(),
        keyboardType: TextInputType.number,
        textInputAction: item == widget.batch.portions.last.product
            ? TextInputAction.done
            : TextInputAction.next,
        textAlign: TextAlign.center,
        style: starterType(17),
        decoration: InputDecoration(
          suffixText: ml ? l.starterMlUnit : l.dayGram,
          suffixStyle: starterType(16, color: spruce, weight: FontWeight.w600),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 14,
          ),
        ),
        validator: (text) {
          if (text == null ||
              text.length > max.toString().length ||
              !RegExp(r'^[0-9]+$').hasMatch(text)) {
            return error;
          }
          final n = int.tryParse(text);
          return n == null || n < 1 || n > max ? error : null;
        },
        onSaved: (text) => save(int.parse(text!)),
      ),
    );
    final title = Row(
      children: [
        SizedBox.square(dimension: 40, child: StarterArt.product(item)),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            label,
            style: starterType(15, height: 1.32, weight: FontWeight.w500),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < MediaQuery.textScalerOf(context).scale(16) * 18) {
            return Column(spacing: 8, children: [title, field]);
          }
          return Row(
            spacing: 12,
            children: [
              Expanded(child: title),
              SizedBox(width: 106, child: field),
            ],
          );
        },
      ),
    );
  }
}
