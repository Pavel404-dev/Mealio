import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import 'google_sign_in.dart';
import 'new_password_guidance.dart' show passwordMaxLength;
import 'tarelino_header.dart';

/// Lock competing form actions while the picker or the link dialog is open.
final googleInProgressProvider = Provider.autoDispose<bool>((ref) {
  if (!ref.watch(googleSignInEnabledProvider)) return false;
  final flow = ref.watch(googleSignInProvider);
  return flow.busy || flow.needsPassword;
});

class GoogleSignInButton extends ConsumerStatefulWidget {
  const GoogleSignInButton({
    super.key,
    this.emailBusy,
    this.onStarted,
    this.showEmailDivider = true,
  });

  final bool Function()? emailBusy;
  final VoidCallback? onStarted;
  final bool showEmailDivider;

  @override
  ConsumerState<GoogleSignInButton> createState() => _GoogleSignInButtonState();
}

class _GoogleSignInButtonState extends ConsumerState<GoogleSignInButton> {
  bool _attempted = false;

  Future<void> _start() async {
    if (widget.emailBusy?.call() == true ||
        ref.read(googleInProgressProvider) ||
        (ref.read(googleSignInProvider).retryAfterSeconds ?? 0) > 0) {
      return;
    }
    FocusScope.of(context).unfocus();
    widget.onStarted?.call();
    setState(() => _attempted = true);
    final controller = ref.read(googleSignInProvider.notifier);
    await controller.start();

    // Only the route that opened the account picker owns this dialog. The
    // welcome page may still be mounted below the email form in the stack.
    if (!mounted || !ref.read(googleSignInProvider).needsPassword) return;
    if (ModalRoute.isCurrentOf(context) == true) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (_) => const _LinkGoogleDialog(),
      );
    }
    if (!mounted) return;
    final flow = ref.read(googleSignInProvider);
    if (flow.needsPassword && !flow.busy) controller.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final flow = ref.watch(googleSignInProvider);
    final blocked =
        ref.watch(googleInProgressProvider) ||
        (flow.retryAfterSeconds ?? 0) > 0 ||
        widget.emailBusy?.call() == true;
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton(
          key: const Key('google-sign-in-button'),
          onPressed: blocked ? null : _start,
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xff1f1f1f),
            backgroundColor: Colors.white,
            side: const BorderSide(color: Color(0xff747775)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Image.asset(
                'assets/tarelino/google.webp',
                width: 22,
                height: 22,
                excludeFromSemantics: true,
                filterQuality: FilterQuality.high,
              ),
              const SizedBox(width: 12),
              Flexible(
                child: ActionCaption(
                  label: l.continueWithGoogle,
                  pending: l.authSigningIn,
                  busy: flow.busy && !flow.needsPassword,
                  progressKey: const Key('google-sign-in-progress'),
                ),
              ),
            ],
          ),
        ),
        if (!flow.needsPassword &&
            (_attempted || flow.failure == GoogleSignInIssue.rateLimited))
          _GoogleNotice(flow),
        if (widget.showEmailDivider)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Expanded(child: Divider(color: Color(0xffdbe7e0))),
                Flexible(
                  flex: 2,
                  fit: FlexFit.loose,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      l.orWithEmail,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                        color: const Color(0xff53695f),
                      ),
                    ),
                  ),
                ),
                const Expanded(child: Divider(color: Color(0xffdbe7e0))),
              ],
            ),
          ),
      ],
    );
  }
}

class _GoogleNotice extends StatelessWidget {
  const _GoogleNotice(this.flow);
  final GoogleSignInState flow;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final seconds = flow.retryAfterSeconds ?? 0;
    final message = switch (flow.failure) {
      GoogleSignInIssue.network => l.connectionError,
      GoogleSignInIssue.unavailable => l.googleUnavailable,
      GoogleSignInIssue.blocked => l.googleBlocked,
      GoogleSignInIssue.expired => l.googleExpired,
      GoogleSignInIssue.wrongPassword => l.googleLinkWrongPassword,
      GoogleSignInIssue.rateLimited =>
        seconds > 0 ? l.authRetryAfter(seconds) : l.rateLimited,
      GoogleSignInIssue.unexpected => l.unexpectedError,
      null => null,
    };
    if (message == null) return const SizedBox.shrink();
    return Semantics(
      liveRegion: seconds == 0,
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          message,
          key: const Key('google-sign-in-error'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium!.copyWith(
            color: seconds > 0 ? ink : Theme.of(context).colorScheme.error,
          ),
        ),
      ),
    );
  }
}

class _LinkGoogleDialog extends ConsumerStatefulWidget {
  const _LinkGoogleDialog();

  @override
  ConsumerState<_LinkGoogleDialog> createState() => _LinkGoogleDialogState();
}

class _LinkGoogleDialogState extends ConsumerState<_LinkGoogleDialog> {
  final _password = TextEditingController();
  final _focus = FocusNode();
  bool _obscure = true;
  bool _showError = false;

  @override
  void dispose() {
    _password.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _link() async {
    final flow = ref.read(googleSignInProvider);
    if (flow.busy || !flow.needsPassword || (flow.retryAfterSeconds ?? 0) > 0) {
      return;
    }
    if (_password.text.isEmpty ||
        _password.text.runes.length > passwordMaxLength) {
      setState(() => _showError = true);
      _focus.requestFocus();
      return;
    }
    _focus.unfocus();
    setState(() => _obscure = true);
    await ref.read(googleSignInProvider.notifier).link(_password.text);
  }

  @override
  Widget build(BuildContext context) {
    final flow = ref.watch(googleSignInProvider);
    // A challenge may also expire while the user is still typing.
    ref.listen(googleSignInProvider.select((s) => s.needsPassword), (
      _,
      needed,
    ) {
      if (!needed && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context);
      }
    });
    final l = context.l10n;
    final theme = tarelinoAuthTheme(context);
    return Theme(
      data: theme,
      child: PopScope(
        canPop: !flow.busy,
        child: Dialog(
          backgroundColor: sheet,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 12,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 26, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    l.googleLinkTitle,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall!.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.7,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  l.googleLinkDescription,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: const Color(0xff49695c),
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 20),
                AutofillGroup(
                  onDisposeAction: AutofillContextAction.cancel,
                  child: TextField(
                    key: const Key('google-link-password'),
                    focusNode: _focus,
                    controller: _password,
                    readOnly: flow.busy,
                    obscureText: _obscure,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    keyboardType: TextInputType.visiblePassword,
                    autofillHints: const [AutofillHints.password],
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _link(),
                    onChanged: (_) {
                      if (_showError) setState(() => _showError = false);
                      if (flow.failure == GoogleSignInIssue.wrongPassword) {
                        ref.read(googleSignInProvider.notifier).clearError();
                      }
                    },
                    decoration: InputDecoration(
                      labelText: l.googleLinkPassword,
                      errorText: !_showError
                          ? null
                          : _password.text.isEmpty
                          ? l.passwordRequired
                          : l.passwordMaximum(passwordMaxLength),
                      errorMaxLines: 3,
                      suffixIcon: IconButton(
                        tooltip: _obscure ? l.showPassword : l.hidePassword,
                        onPressed: flow.busy
                            ? null
                            : () => setState(() => _obscure = !_obscure),
                        icon: PasswordEye(_obscure),
                      ),
                    ),
                  ),
                ),
                _GoogleNotice(flow),
                const SizedBox(height: 18),
                AuthSubmit(
                  buttonKey: const Key('google-link-submit'),
                  onPressed: (flow.retryAfterSeconds ?? 0) > 0 ? null : _link,
                  busy: flow.busy,
                  busyLabel: l.authSigningIn,
                  label: l.googleLinkSubmit,
                ),
                TextButton(
                  key: const Key('google-link-cancel'),
                  onPressed: flow.busy ? null : () => Navigator.pop(context),
                  child: Text(l.cancel),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
