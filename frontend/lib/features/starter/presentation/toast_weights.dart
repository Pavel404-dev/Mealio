import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../domain/starter_recipe.dart';
import '../domain/toast_batch.dart';
import 'starter_art.dart';
import 'starter_widgets.dart';

Future<ToastBatch?> reviewToast(BuildContext context, ToastBatch batch) =>
    showModalBottomSheet<ToastBatch>(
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
  final ToastBatch batch;
  @override
  State<_Weights> createState() => _WeightsState();
}

class _WeightsState extends State<_Weights> {
  final _form = GlobalKey<FormState>();
  late int _eggs = widget.batch.eggs;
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
      ToastBatch(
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
          key: const Key('toast-weights'),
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
                  widget.batch.sliceG,
                  250,
                  (g) => _bread = g,
                ),
                _weight(
                  Product.avocado,
                  l.toastAvocado,
                  widget.batch.avocadoG,
                  500,
                  (g) => _avocado = g,
                ),
                _weight(
                  Product.eggs,
                  l.toastEgg,
                  widget.batch.eggG,
                  150,
                  (g) => _egg = g,
                ),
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
                  identifier: 'toast-calculate',
                  child: FilledButton(
                    key: const Key('toast-calculate'),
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
    int grams,
    int max,
    ValueChanged<int> save,
  ) {
    final l = context.l10n;
    final field = Semantics(
      identifier: 'toast-grams-${item.name}',
      label: label,
      child: TextFormField(
        key: Key('toast-grams-${item.name}'),
        initialValue: grams.toString(),
        keyboardType: TextInputType.number,
        textInputAction: item == Product.eggs
            ? TextInputAction.done
            : TextInputAction.next,
        textAlign: TextAlign.center,
        style: starterType(17),
        decoration: InputDecoration(
          suffixText: l.dayGram,
          suffixStyle: starterType(16, color: spruce, weight: FontWeight.w600),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 14,
          ),
        ),
        validator: (text) {
          if (text == null || !RegExp(r'^[0-9]{1,3}$').hasMatch(text)) {
            return l.toastWeightError(max);
          }
          final n = int.tryParse(text);
          return n == null || n < 1 || n > max ? l.toastWeightError(max) : null;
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
