import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_config.dart';
import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../data/auth_repository.dart';
import '../domain/auth_failure.dart';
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

  Future<void> _requestOtp() async {
    if (_isSubmitting) {
      return;
    }

    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSubmitting = true;
      _failure = null;
    });

    try {
      final email = _emailController.text.trim().toLowerCase();
      await ref
          .read(authRepositoryProvider)
          .requestPasswordResetOtp(
            email: email,
            languageCode: Localizations.localeOf(context).languageCode,
          );

      if (!mounted) {
        return;
      }

      context.go('/reset-password/code', extra: email);
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isSubmitting = false;
        _failure = failure;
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
    if (_isSubmitting) {
      return;
    }

    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSubmitting = true;
      _isSendingLink = true;
      _failure = null;
    });

    try {
      await ref
          .read(authRepositoryProvider)
          .requestPasswordReset(
            email: _emailController.text.trim().toLowerCase(),
          );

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

      setState(() {
        _isSubmitting = false;
        _isSendingLink = false;
        _failure = failure;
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
    return RecoveryPage(
      screenKey: const Key('forgot-password-screen'),
      title: _isComplete ? l.checkEmail : l.forgotPassword,
      subtitle: _isComplete
          ? _successMessage
          : AppConfig.codeOnlyAlpha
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
          AuthFieldLabel(l.registrationEmail),
          const SizedBox(height: 7),
          Semantics(
            label: l.registrationEmail,
            child: TextFormField(
              key: const Key('forgot-password-email-field'),
              controller: _emailController,
              validator: _validateEmail,
              enabled: !_isSubmitting,
              keyboardType: TextInputType.emailAddress,
              enableSuggestions: false,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.email],
              onFieldSubmitted: (_) => _requestOtp(),
              decoration: InputDecoration(
                hintText: l.emailHint,
                prefixIcon: const Icon(Icons.mail_outline_rounded),
              ),
            ),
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
            label: l.sendResetCode,
            buttonKey: const Key('forgot-password-submit-button'),
            onPressed: _isSubmitting ? null : _requestOtp,
            busyLabel: l.sending,
            busy: _isSubmitting && !_isSendingLink,
            progressKey: const Key('forgot-password-loading-indicator'),
          ),
          if (!AppConfig.codeOnlyAlpha) ...[
            const SizedBox(height: 10),
            TextButton(
              key: const Key('forgot-password-link-button'),
              onPressed: _isSubmitting ? null : _sendResetLink,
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
            onPressed: () => context.go(
              '/login',
              extra: _emailController.text.trim().toLowerCase(),
            ),
            busy: false,
            progressKey: const Key('forgot-password-login-progress'),
          ),
        ],
      ],
    );
  }
}
