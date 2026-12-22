import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../domain/auth_failure.dart';
import 'auth_controller.dart';
import 'recovery_page.dart';
import 'retry_countdown.dart';
import 'tarelino_header.dart';

class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key, this.token});

  final String? token;

  @override
  State<ResetPasswordScreen> createState() => _ResetRouteState();
}

class _ResetRouteState extends State<ResetPasswordScreen> {
  Key _attempt = UniqueKey();

  @override
  void didUpdateWidget(ResetPasswordScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A second link can reuse the same route. Retire the old form and all
    // pending callbacks without putting a credential in the widget key.
    if (widget.token != oldWidget.token) _attempt = UniqueKey();
  }

  @override
  Widget build(BuildContext context) =>
      _ResetForm(key: _attempt, token: widget.token);
}

class _ResetForm extends ConsumerStatefulWidget {
  const _ResetForm({super.key, required this.token});

  final String? token;

  @override
  ConsumerState<_ResetForm> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<_ResetForm> {
  static const int _maximumTokenLength = 512;

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final _confirmDelay = RetryCountdown()
    ..addListener(() => setState(() {}));
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();

  bool _isSubmitting = false;
  bool _isComplete = false;
  bool _isInvalidLink = false;
  AuthFailure? _failure;

  @override
  void dispose() {
    _confirmDelay.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  bool _isUsableToken(String token) {
    return token.trim().isNotEmpty && token.runes.length <= _maximumTokenLength;
  }

  Future<void> _submit() async {
    if (_isSubmitting || _confirmDelay.active) {
      return;
    }

    final token = widget.token;
    if (token == null || !_isUsableToken(token)) {
      setState(() {
        _isInvalidLink = true;
      });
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
      await ref.read(authControllerProvider.future);

      if (!mounted) {
        return;
      }

      await ref
          .read(authControllerProvider.notifier)
          .completePasswordReset(
            (repository) => repository.confirmPasswordReset(
              token: token,
              newPassword: _passwordController.text,
            ),
          );

      if (!mounted) {
        return;
      }

      _passwordController.clear();
      _confirmPasswordController.clear();

      setState(() {
        _isSubmitting = false;
        _isComplete = true;
      });
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      _confirmDelay.start(failure.retryAfterSeconds);
      setState(() {
        _isSubmitting = false;
        _failure = _confirmDelay.active ? null : failure;
        _isInvalidLink = failure.type == AuthFailureType.passwordResetInvalid;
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

  @override
  Widget build(BuildContext context) {
    final token = widget.token;
    final hasUsableToken = token != null && _isUsableToken(token);

    if (_isComplete) {
      return _buildSuccess(context);
    }

    if (!hasUsableToken || _isInvalidLink) {
      return _buildUnavailable(context);
    }

    final l = context.l10n;
    return RecoveryPage(
      screenKey: const Key('reset-password-screen'),
      title: l.newPasswordTitle,
      subtitle: l.newPasswordDescription,
      pose: MiloPose.shy,
      formKey: _formKey,
      busy: _isSubmitting,
      onBack: () => context.go('/login'),
      backLabel: l.backToLogin,
      children: [
        ResetPasswordFields(
          password: _passwordController,
          confirmation: _confirmPasswordController,
          passwordKey: const Key('reset-password-field'),
          confirmationKey: const Key('reset-password-confirm-field'),
          busy: _isSubmitting,
          onSubmit: _submit,
        ),
        if (_failure != null) ...[
          const SizedBox(height: 16),
          RecoveryNotice(
            _failure!.localized(l),
            key: const Key('reset-password-error-message'),
          ),
        ],
        const SizedBox(height: 24),
        AuthSubmit(
          label: _confirmDelay.active
              ? l.authRetryAfter(_confirmDelay.seconds)
              : l.resetPassword,
          buttonKey: const Key('reset-password-submit-button'),
          onPressed: _isSubmitting || _confirmDelay.active ? null : _submit,
          busyLabel: l.authSavingPassword,
          busy: _isSubmitting,
          progressKey: const Key('reset-password-loading-indicator'),
        ),
      ],
    );
  }

  Widget _buildUnavailable(BuildContext context) {
    final l = context.l10n;
    return RecoveryPage(
      screenKey: const Key('reset-password-screen'),
      title: l.resetLinkUnavailable,
      subtitle: AuthFailure.invalidPasswordReset().localized(l),
      pose: MiloPose.retry,
      children: [
        AuthSubmit(
          label: l.requestNewResetLink,
          buttonKey: const Key('reset-password-request-new-button'),
          onPressed: () => context.go('/forgot-password'),
          busy: false,
          progressKey: const Key('recovery-request-progress'),
        ),
        const SizedBox(height: 10),
        TextButton(
          key: const Key('reset-password-unavailable-login-button'),
          onPressed: () => context.go('/login'),
          child: Text(l.backToLogin),
        ),
      ],
    );
  }

  Widget _buildSuccess(BuildContext context) {
    final l = context.l10n;
    return RecoveryPage(
      screenKey: const Key('reset-password-screen'),
      title: l.resetComplete,
      subtitle: l.resetCompleteDescription,
      pose: MiloPose.success,
      children: [
        AuthSubmit(
          label: l.goToLogin,
          buttonKey: const Key('reset-password-success-login-button'),
          onPressed: () => context.go('/login'),
          busy: false,
          progressKey: const Key('recovery-login-progress'),
        ),
      ],
    );
  }
}
