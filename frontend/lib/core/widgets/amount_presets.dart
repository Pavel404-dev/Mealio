import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../app/theme/app_colors.dart';
import '../localization/l10n.dart';
import 'tarelino_motion.dart';

/// Shortcuts fill the same editable field. They never submit a record.
class AmountPresets extends StatelessWidget {
  const AmountPresets({
    super.key,
    required this.controller,
    required this.enabled,
    required this.onSelected,
    this.grams = true,
  });
  final TextEditingController controller;
  final bool enabled, grams;
  final VoidCallback onSelected;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final format = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toString(),
    );
    final values = grams ? const [50, 100, 200] : const [.5, 1.0, 2.0];
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, child) {
        final current = double.tryParse(value.text.trim().replaceAll(',', '.'));
        return Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final n in values)
              ChoiceChip(
                key: ValueKey('amount-preset-$n'),
                label: grams
                    ? Text('${format.format(n)} ${l.dayGram}')
                    : Semantics(
                        label: l.foodLogEntryServings(format.format(n)),
                        excludeSemantics: true,
                        child: Text('× ${format.format(n)}'),
                      ),
                labelStyle: TextStyle(
                  color: current == n ? Colors.white : AppColors.forest,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                showCheckmark: false,
                shape: const StadiumBorder(),
                side: BorderSide(
                  color: current == n ? AppColors.forest : AppColors.border,
                ),
                selectedColor: AppColors.forest,
                backgroundColor: Colors.white,
                selected: current == n,
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 7),
                chipAnimationStyle: ChipAnimationStyle(
                  selectAnimation: AnimationStyle(
                    duration: motionTime(context, 180),
                  ),
                ),
                onSelected: !enabled
                    ? null
                    : (_) {
                        final text = format.format(n);
                        controller.value = TextEditingValue(
                          text: text,
                          selection: TextSelection.collapsed(
                            offset: text.length,
                          ),
                        );
                        onSelected();
                      },
              ),
          ],
        );
      },
    );
  }
}
