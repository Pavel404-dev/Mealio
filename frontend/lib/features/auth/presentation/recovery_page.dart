import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import 'new_password_guidance.dart';
import 'tarelino_header.dart';

/// A password reset may open directly from an email, outside the login route.
class RecoveryPage extends StatelessWidget {
  const RecoveryPage({
    required this.screenKey,
    required this.title,
    required this.subtitle,
    required this.pose,
    required this.children,
    this.formKey,
    this.subtitleKey,
    this.backKey,
    this.backLabel,
    this.onBack,
    this.busy = false,
    this.interceptBack = false,
    this.scrollController,
    super.key,
  });

  final Key screenKey;
  final String title;
  final String subtitle;
  final MiloPose pose;
  final List<Widget> children;
  final GlobalKey<FormState>? formKey;
  final Key? subtitleKey;
  final Key? backKey;
  final String? backLabel;
  final VoidCallback? onBack;
  final bool busy;
  final bool interceptBack;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final theme = tarelinoAuthTheme(context);
    final media = MediaQuery.of(context);
    final compact = media.size.width < 360;
    final contentHeight = switch (pose) {
      MiloPose.code => 416.0,
      MiloPose.shy => 516.0,
      _ => 445.0,
    };
    final height =
        (media.size.height -
                media.viewPadding.vertical -
                media.viewInsets.bottom -
                contentHeight)
            .clamp(116.0, 330.0);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: theme.textTheme.headlineMedium!.copyWith(
              fontSize: compact ? 27 : 31,
              height: 1.12,
              letterSpacing: -1,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          key: subtitleKey,
          style: theme.textTheme.bodyLarge!.copyWith(
            color: const Color(0xff48645a),
            fontSize: 15,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 22),
        ...children,
      ],
    );
    return Theme(
      data: theme,
      child: PopScope(
        canPop: !busy && !interceptBack,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !busy && interceptBack) onBack?.call();
        },
        child: Scaffold(
          key: screenKey,
          backgroundColor: sheet,
          body: SingleChildScrollView(
            key: scrollController == null ? ValueKey(pose) : null,
            controller: scrollController,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(end: height),
                  curve: Curves.easeOutCubic,
                  duration: media.disableAnimations
                      ? Duration.zero
                      : const Duration(milliseconds: 230),
                  builder: (context, current, _) => TarelinoHeader(
                    height: current,
                    pose: pose,
                    hideBack: onBack == null,
                    backKey: backKey ?? const Key('recovery-back-button'),
                    backLabel: backLabel ?? context.l10n.back,
                    goBack: busy ? null : onBack,
                  ),
                ),
                SafeArea(
                  top: false,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 490),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        compact ? 16 : 24,
                        compact ? 2 : 6,
                        compact ? 16 : 24,
                        20,
                      ),
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey(pose),
                        tween: Tween(
                          begin: media.disableAnimations ? 1.0 : 0.0,
                          end: 1.0,
                        ),
                        duration: media.disableAnimations
                            ? Duration.zero
                            : const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                        builder: (context, progress, child) => Opacity(
                          opacity: progress,
                          child: Transform.translate(
                            offset: Offset(
                              (pose == MiloPose.code ? -20 : 20) *
                                  (1 - progress),
                              0,
                            ),
                            child: child,
                          ),
                        ),
                        child: formKey == null
                            ? content
                            : LocalizedForm(key: formKey, child: content),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Both reset methods enforce the same policy and use separate visibility
/// controls. The parent owns the exact submitted text and clears it on success.
class ResetPasswordFields extends StatefulWidget {
  const ResetPasswordFields({
    required this.password,
    required this.confirmation,
    required this.passwordKey,
    required this.confirmationKey,
    required this.busy,
    required this.onSubmit,
    this.onEdited,
    super.key,
  });
  final TextEditingController password;
  final TextEditingController confirmation;
  final Key passwordKey;
  final Key confirmationKey;
  final bool busy;
  final VoidCallback onSubmit;
  final VoidCallback? onEdited;

  @override
  State<ResetPasswordFields> createState() => _ResetPasswordFieldsState();
}

class _ResetPasswordFieldsState extends State<ResetPasswordFields> {
  bool _hidePassword = true;
  bool _hideConfirmation = true;
  final _first = FocusNode();
  final _second = FocusNode();
  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  String? _validateConfirmation(String? value) {
    if (value == null || value.isEmpty) {
      return context.l10n.passwordConfirmRequired;
    }
    if (value != widget.password.text) return context.l10n.passwordMismatch;
    return null;
  }

  Widget _field({required bool confirmation}) {
    final l = context.l10n;
    final hidden = confirmation ? _hideConfirmation : _hidePassword;
    final label = confirmation ? l.confirmNewPassword : l.newPassword;
    final focus = confirmation ? _second : _first;
    final external =
        MediaQuery.sizeOf(context).width < 365 ||
        MediaQuery.textScalerOf(context).scale(16) > 18;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (external) ...[
          ExcludeSemantics(child: AuthFieldLabel(label)),
          const SizedBox(height: 7),
        ],
        Semantics(
          label: external ? label : null,
          child: TextFormField(
            key: confirmation ? widget.confirmationKey : widget.passwordKey,
            focusNode: focus,
            controller: confirmation ? widget.confirmation : widget.password,
            validator: confirmation
                ? _validateConfirmation
                : (value) => validateNewPassword(context, value),
            autovalidateMode: AutovalidateMode.onUserInteractionIfError,
            errorBuilder: confirmation
                ? null
                : (context, error) => NewPasswordError(
                    error,
                    widget.password.text.runes.length,
                  ),
            enabled: !widget.busy,
            obscureText: hidden,
            onChanged: (_) => widget.onEdited?.call(),
            enableSuggestions: false,
            autocorrect: false,
            smartDashesType: SmartDashesType.disabled,
            smartQuotesType: SmartQuotesType.disabled,
            enableIMEPersonalizedLearning: false,
            textInputAction: confirmation
                ? TextInputAction.done
                : TextInputAction.next,
            autofillHints: const [AutofillHints.newPassword],
            onFieldSubmitted: confirmation ? (_) => widget.onSubmit() : null,
            decoration: InputDecoration(
              labelText: external ? null : label,
              hintText: confirmation
                  ? l.confirmPassword
                  : l.registrationPasswordPlaceholder,
              helper: confirmation
                  ? null
                  : NewPasswordGuidance(
                      widget.password,
                      emptyHint: l.passwordHint,
                    ),
              prefixIcon: AuthIcon(
                confirmation
                    ? Icons.lock_reset_rounded
                    : Icons.lock_outline_rounded,
                focus,
              ),
              suffixIcon: IconButton(
                tooltip: confirmation
                    ? (hidden
                          ? l.showPasswordConfirmation
                          : l.hidePasswordConfirmation)
                    : (hidden ? l.showPassword : l.hidePassword),
                onPressed: widget.busy
                    ? null
                    : () {
                        setState(() {
                          if (confirmation) {
                            _hideConfirmation = !hidden;
                          } else {
                            _hidePassword = !hidden;
                          }
                        });
                      },
                icon: PasswordEye(hidden),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: Column(
        children: [
          _field(confirmation: false),
          const SizedBox(height: 16),
          _field(confirmation: true),
        ],
      ),
    );
  }
}

class RecoveryNotice extends StatelessWidget {
  const RecoveryNotice(this.text, {this.isError = true, super.key});
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final tone = isError ? Theme.of(context).colorScheme.error : spruce;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isError
                  ? Icons.error_outline_rounded
                  : Icons.mark_email_read_outlined,
              size: 20,
              color: tone,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text, style: TextStyle(color: tone)),
            ),
          ],
        ),
      ),
    );
  }
}
