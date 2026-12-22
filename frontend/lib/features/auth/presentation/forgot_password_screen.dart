import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_config.dart';
import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../data/auth_repository.dart';
import '../domain/auth_failure.dart';
import 'password_reset_otp_screen.dart' show resetRequestDelayProvider;
import 'recovery_page.dart';
import 'tarelino_header.dart';

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key, this.initialEmail = ''});

  final String initialEmail;

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  static final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  String get _successMessage => context.l10n.resetInstructionsSent;

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final _emailFocus = FocusNode();
  late final _emailController = TextEditingController(
    text: widget.initialEmail,
  );

  bool _isSubmitting = false;
  bool _isSendingLink = false;
  bool _isComplete = false;
  AuthFailure? _failure;

  @override
  void dispose() {
    _emailController.dispose();
    _emailFocus.dispose();
    super.dispose();
  }

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';

    if (email.isEmpty) {
      return context.l10n.emailRequired;
    }

    if (!_emailPattern.hasMatch(email)) {
      return context.l10n.emailInvalid;
    }

    return null;
  }

  String get _email => _emailController.text.trim().toLowerCase();

  bool _validateAddress() {
    if (!_formKey.currentState!.validate()) {
      _emailFocus.requestFocus();
      return false;
    }
    return true;
  }

  void _useExistingCode() {
    if (_isSubmitting || !_validateAddress()) return;
    context.go('/reset-password/code', extra: _email);
  }

  Future<void> _requestOtp() async {
    if (_isSubmitting || !_validateAddress()) return;
    final email = _email;
    final delay = ref.read(resetRequestDelayProvider(email));
    if (delay.active) return;

    setState(() {
      _isSubmitting = true;
      _failure = null;
    });

    try {
      await ref
          .read(authRepositoryProvider)
          .requestPasswordResetOtp(
            email: email,
            languageCode: Localizations.localeOf(context).languageCode,
          );

      if (!mounted) {
        return;
      }

      if (AppConfig.codeOnlyDelivery) {
        delay.start(AppConfig.alphaResendSeconds);
      }
      context.go('/reset-password/code', extra: email);
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      delay.start(failure.retryAfterSeconds);
      setState(() {
        _isSubmitting = false;
        _failure = delay.active ? null : failure;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isSubmitting = false;
        _failure = AuthFailure.unexpected();
      });
    }
  }

  Future<void> _sendResetLink() async {
    if (_isSubmitting || !_validateAddress()) return;
    final email = _email;
    final delay = ref.read(resetRequestDelayProvider(email));
    if (delay.active) return;

    setState(() {
      _isSubmitting = true;
      _isSendingLink = true;
      _failure = null;
    });

    try {
      await ref.read(authRepositoryProvider).requestPasswordReset(email: email);

      if (!mounted) {
        return;
      }

      setState(() {
        _isSubmitting = false;
        _isSendingLink = false;
        _isComplete = true;
      });
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      delay.start(failure.retryAfterSeconds);
      setState(() {
        _isSubmitting = false;
        _isSendingLink = false;
        _failure = delay.active ? null : failure;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isSubmitting = false;
        _isSendingLink = false;
        _failure = AuthFailure.unexpected();
      });
    }
  }

  void _goBack() {
    if (_isSubmitting) {
      return;
    }

    if (context.canPop()) {
      context.pop();
      return;
    }

    context.go('/login');
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final delay = ref.watch(resetRequestDelayProvider(_email));
    return RecoveryPage(
      screenKey: const Key('forgot-password-screen'),
      title: _isComplete ? l.checkEmail : l.forgotPassword,
      subtitle: _isComplete
          ? _successMessage
          : AppConfig.codeOnlyDelivery
          ? l.resetCodePrompt
          : l.forgotPasswordDescription,
      subtitleKey: _isComplete
          ? const Key('forgot-password-success-message')
          : null,
      pose: _isComplete ? MiloPose.mail : MiloPose.retry,
      formKey: _isComplete ? null : _formKey,
      backKey: const Key('forgot-password-back-button'),
      backLabel: l.backToLogin,
      busy: _isSubmitting,
      onBack: _goBack,
      children: [
        if (!_isComplete) ...[
          TextFormField(
            key: const Key('forgot-password-email-field'),
            controller: _emailController,
            focusNode: _emailFocus,
            validator: _validateEmail,
            autovalidateMode: AutovalidateMode.onUserInteractionIfError,
            enabled: !_isSubmitting,
            keyboardType: TextInputType.emailAddress,
            enableSuggestions: false,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.email],
            onChanged: (_) => setState(() => _failure = null),
            onFieldSubmitted: (_) => _requestOtp(),
            decoration: authEmailDecoration(context, _emailFocus),
          ),
          if (_failure != null) ...[
            const SizedBox(height: 12),
            RecoveryNotice(
              _failure!.localized(l),
              key: const Key('forgot-password-error-message'),
            ),
          ],
          const SizedBox(height: 24),
          AuthSubmit(
            label: delay.active
                ? l.authRetryAfter(delay.seconds)
                : l.sendResetCode,
            buttonKey: const Key('forgot-password-submit-button'),
            onPressed: _isSubmitting || delay.active ? null : _requestOtp,
            busyLabel: l.sending,
            busy: _isSubmitting && !_isSendingLink,
            progressKey: const Key('forgot-password-loading-indicator'),
          ),
          const SizedBox(height: 6),
          TextButton(
            key: const Key('forgot-password-have-code-button'),
            onPressed: _isSubmitting ? null : _useExistingCode,
            child: Text(l.alreadyHaveCode, textAlign: TextAlign.center),
          ),
          if (!AppConfig.codeOnlyDelivery) ...[
            TextButton(
              key: const Key('forgot-password-link-button'),
              onPressed: _isSubmitting || delay.active ? null : _sendResetLink,
              child: ActionCaption(
                busy: _isSubmitting && _isSendingLink,
                label: l.sendResetLink,
                pending: l.sending,
                progressKey: const Key(
                  'forgot-password-link-loading-indicator',
                ),
              ),
            ),
          ],
        ] else ...[
          AuthSubmit(
            label: l.backToLogin,
            buttonKey: const Key('forgot-password-login-button'),
            onPressed: () => context.go('/login', extra: _email),
            busy: false,
            progressKey: const Key('forgot-password-login-progress'),
          ),
        ],
      ],
    );
  }
}
