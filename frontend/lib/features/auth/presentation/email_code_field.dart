import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tarelino_header.dart';

/// Six visual positions with one native editor for paste, autofill and TalkBack.
class EmailCodeField extends StatefulWidget {
  const EmailCodeField({
    super.key,
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.busy,
    required this.invalid,
    required this.onChanged,
    required this.onSubmitted,
    this.validator,
  });

  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool busy;
  final bool invalid;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final FormFieldValidator<String>? validator;

  @override
  State<EmailCodeField> createState() => _EmailCodeFieldState();
}

class _EmailCodeFieldState extends State<EmailCodeField> {
  static const _length = 6;

  // Keep the tap across timer ticks and keyboard-driven rebuilds.
  int? _tapped;

  void _selectDigit() {
    final tapped = _tapped;
    _tapped = null;
    if (widget.busy || tapped == null) return;
    final controller = widget.controller;
    final start = tapped.clamp(0, controller.text.length);
    controller.selection = TextSelection(
      baseOffset: start,
      extentOffset: start < controller.text.length ? start + 1 : start,
    );
    // The cell border already indicates a tap. Leave long-press paste intact.
    widget.focusNode.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.hideToolbar();
  }

  // Pasting a complete replacement must never mix it with an earlier attempt.
  static TextEditingValue _replaceCode(
    TextEditingValue previous,
    TextEditingValue next,
  ) {
    final selection = previous.selection;
    if (next.text.length <= _length || !selection.isValid) return next;
    final prefix = selection.textBefore(previous.text);
    final suffix = selection.textAfter(previous.text);
    if (next.text.length != prefix.length + _length + suffix.length ||
        !next.text.startsWith(prefix) ||
        !next.text.endsWith(suffix)) {
      return next;
    }
    return TextEditingValue(
      text: next.text.substring(prefix.length, prefix.length + _length),
      selection: const TextSelection.collapsed(offset: _length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5);
    final height = (scale.scale(26) + 32).clamp(58.0, 72.0);
    return Semantics(
      label: widget.label,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: LayoutBuilder(
          builder: (context, box) {
            final pitch = box.maxWidth / _length;
            final gap = pitch < 50 ? 6.0 : 8.0;
            return Stack(
              children: [
                SizedBox(
                  height: height,
                  child: ExcludeSemantics(
                    child: IgnorePointer(
                      child: ListenableBuilder(
                        listenable: Listenable.merge([
                          widget.controller,
                          widget.focusNode,
                        ]),
                        builder: (context, _) => _cells(context, gap, scale),
                      ),
                    ),
                  ),
                ),
                _editor(context, pitch, height),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _cells(BuildContext context, double gap, TextScaler scale) {
    final value = widget.controller.value;
    final selection = value.selection;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 170);

    bool active(int index) {
      if (!widget.focusNode.hasFocus || widget.busy) return false;
      if (selection.isCollapsed) {
        return selection.extentOffset == index;
      }
      return index >= selection.start && index < selection.end;
    }

    return Row(
      children: [
        for (var i = 0; i < _length; i++)
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gap / 2),
              child: _CodeCell(
                index: i,
                digit: i < value.text.length ? value.text[i] : null,
                active: active(i),
                invalid: widget.invalid,
                duration: duration,
                scale: scale,
              ),
            ),
          ),
      ],
    );
  }

  Widget _editor(BuildContext context, double pitch, double height) {
    // Match the native selection geometry to the cells. Only the cells paint
    // digits. The editor still owns keyboard, clipboard and selection actions.
    const base = TextStyle(
      fontFamily: 'Onest',
      fontFeatures: [FontFeature.tabularFigures()],
      fontSize: 18,
      height: 1,
      color: Colors.transparent,
      letterSpacing: 0,
    );
    final painter = TextPainter(
      text: const TextSpan(text: '0', style: base),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: TextDirection.ltr,
    )..layout();
    final style = base.copyWith(letterSpacing: pitch - painter.width - .5);
    final padding = ((height - painter.height) / 2).clamp(0.0, height);
    painter.dispose();
    final decoration = InputDecoration(
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      focusedErrorBorder: InputBorder.none,
      errorBorder: InputBorder.none,
      filled: false,
      contentPadding: EdgeInsets.symmetric(vertical: padding),
      counterText: '',
      errorMaxLines: 5,
      isDense: true,
    );
    final filters = [
      FilteringTextInputFormatter.digitsOnly,
      TextInputFormatter.withFunction(_replaceCode),
    ];
    return Listener(
      onPointerDown: (event) =>
          _tapped = (event.localPosition.dx / pitch).floor(),
      onPointerCancel: (_) => _tapped = null,
      child: TextSelectionTheme(
        data: TextSelectionTheme.of(
          context,
        ).copyWith(selectionColor: Colors.transparent),
        child: widget.validator == null
            ? TextField(
                key: widget.fieldKey,
                controller: widget.controller,
                focusNode: widget.focusNode,
                readOnly: widget.busy,
                showCursor: false,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.oneTimeCode],
                enableSuggestions: false,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                maxLength: _length,
                maxLengthEnforcement: MaxLengthEnforcement.enforced,
                inputFormatters: filters,
                style: style,
                decoration: decoration,
                onTap: _selectDigit,
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
              )
            : TextFormField(
                key: widget.fieldKey,
                controller: widget.controller,
                focusNode: widget.focusNode,
                validator: widget.validator,
                autovalidateMode: AutovalidateMode.onUserInteractionIfError,
                enabled: !widget.busy,
                showCursor: false,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.oneTimeCode],
                enableSuggestions: false,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                maxLength: _length,
                maxLengthEnforcement: MaxLengthEnforcement.enforced,
                inputFormatters: filters,
                style: style,
                decoration: decoration,
                onTap: _selectDigit,
                onChanged: widget.onChanged,
                onFieldSubmitted: widget.onSubmitted,
              ),
      ),
    );
  }
}

class _CodeCell extends StatelessWidget {
  const _CodeCell({
    required this.index,
    required this.digit,
    required this.active,
    required this.invalid,
    required this.duration,
    required this.scale,
  });

  final int index;
  final String? digit;
  final bool active;
  final bool invalid;
  final Duration duration;
  final TextScaler scale;

  @override
  Widget build(BuildContext context) {
    final filled = digit != null;
    final accent = invalid ? const Color(0xffbd4b36) : spruce;
    return AnimatedContainer(
      key: ValueKey('email-code-cell-$index'),
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        color: invalid
            ? const Color(0xfffff3ee)
            : active
            ? const Color(0xfff5ffeb)
            : filled
            ? const Color(0xffe6f6ed)
            : const Color(0xfff1f6f3),
        border: Border.all(
          color: active || invalid
              ? accent
              : filled
              ? const Color(0xffc2e7d3)
              : const Color(0xffe0ebe5),
          width: active ? 2 : 1,
        ),
        boxShadow: active
            ? [BoxShadow(color: accent.withValues(alpha: .09), spreadRadius: 3)]
            : const [],
      ),
      child: filled
          ? TweenAnimationBuilder<double>(
              duration: duration,
              tween: Tween(begin: .84, end: 1),
              curve: Curves.easeOutCubic,
              builder: (_, factor, child) =>
                  Transform.scale(scale: factor, child: child),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  digit!,
                  textScaler: scale,
                  style: const TextStyle(
                    fontSize: 26,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: ink,
                  ),
                ),
              ),
            )
          : AnimatedContainer(
              duration: duration,
              width: active ? 8 : 5,
              height: active ? 8 : 5,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: active ? accent : const Color(0xffb0c6bb),
              ),
            ),
    );
  }
}
