import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_motion.dart';
import 'tarelino_header.dart';

const _minimum = 15;
const passwordMaxLength = 128;

/// Registration and both reset paths use the backend's Unicode scalar count.
/// Spaces are part of the password, including at the beginning and end.
String? validateNewPassword(BuildContext context, String? value) {
  final l = context.l10n;
  if (value == null || value.isEmpty) return l.passwordRequired;
  if (value.trim().isEmpty) return l.passwordWhitespace;
  final length = value.runes.length;
  if (length < _minimum) return l.passwordMinimum(_minimum);
  if (length > passwordMaxLength) return l.passwordMaximum(passwordMaxLength);
  return null;
}

class NewPasswordGuidance extends StatelessWidget {
  const NewPasswordGuidance(this.controller, {super.key, this.emptyHint});

  final TextEditingController controller;
  final String? emptyHint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final count = value.text.runes.length;
        final issue = validateNewPassword(context, value.text);
        final valid = issue == null;
        final warning = !valid && count >= _minimum;
        final hint = switch (count) {
          0 => emptyHint ?? l.registrationPasswordHint(_minimum),
          < _minimum => l.registrationPasswordProgress(_minimum, count),
          _ when warning => '$count / $passwordMaxLength · $issue',
          _ => l.registrationPasswordLengthOk(count, passwordMaxLength),
        };
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The localized count already conveys progress to screen readers.
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.only(right: 7, top: 2),
                child: SelectionSpark(
                  selected: valid,
                  color: spruce,
                  child: SizedBox.square(
                    dimension: 15,
                    child: switch (count) {
                      0 => const Icon(
                        Icons.info_outline_rounded,
                        size: 15,
                        color: Color(0xff5d766d),
                      ),
                      < _minimum => TweenAnimationBuilder<double>(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 170),
                        tween: Tween(begin: 0, end: count / _minimum),
                        builder: (context, progress, child) =>
                            CircularProgressIndicator(
                              value: progress,
                              strokeWidth: 2,
                              backgroundColor: const Color(0xffdce7df),
                              color: spruce,
                            ),
                      ),
                      _ when warning => Icon(
                        Icons.error_outline_rounded,
                        color: theme.colorScheme.error,
                        size: 15,
                      ),
                      _ => const Icon(
                        Icons.check_circle_rounded,
                        color: spruce,
                        size: 15,
                      ),
                    },
                  ),
                ),
              ),
            ),
            Expanded(
              child: Text(
                hint,
                key: const Key('password-length-guidance'),
                style: theme.inputDecorationTheme.helperStyle?.copyWith(
                  color: valid
                      ? spruce
                      : warning
                      ? theme.colorScheme.error
                      : null,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// InputDecoration replaces its helper on validation failure. Keep the count
/// visible while the user corrects a rejected submission.
class NewPasswordError extends StatelessWidget {
  const NewPasswordError(this.message, this.count, {super.key});

  final String message;
  final int count;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).inputDecorationTheme.errorStyle;
    return Wrap(
      spacing: 8,
      children: [
        Text(message, style: style),
        if (count > 0) Text('$count / $passwordMaxLength', style: style),
      ],
    );
  }
}
