import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_config.dart';
import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../data/auth_repository.dart';
import '../domain/auth_failure.dart';
import 'auth_controller.dart';
import 'auth_email_summary.dart';
import 'email_code_field.dart';
import 'recovery_page.dart';
import 'retry_countdown.dart';
import 'tarelino_header.dart';

// Keep the request cooldown across the address and code screens. An existing
// code can still be confirmed while sending another one is rate limited.
final resetRequestDelayProvider = Provider.autoDispose
    .family<RetryCountdown, String>((ref, email) {
      final delay = RetryCountdown();
      // A temporary edit can leave this address without a listener. Keep
      // only active delays alive, never the entered code or the password.
      VoidCallback? release;
      delay.addListener(() {
        if (delay.active) {
          release ??= ref.keepAlive().close;
        } else {
          release?.call();
          release = null;
        }
        ref.notifyListeners();
      });
      ref.onDispose(delay.dispose);
      return delay;
    });

class PasswordResetOtpScreen extends StatefulWidget {
  const PasswordResetOtpScreen({super.key, this.email});

  final String? email;

  @override
  State<PasswordResetOtpScreen> createState() => _OtpRouteState();
}

class _OtpRouteState extends State<PasswordResetOtpScreen> {
  Key _attempt = UniqueKey();

  @override
  void didUpdateWidget(PasswordResetOtpScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A replacement address must never inherit the previous code or password.
    if (widget.email != oldWidget.email) _attempt = UniqueKey();
  }

  @override
  Widget build(BuildContext context) =>
      _OtpAttempt(key: _attempt, email: widget.email);
}

class _OtpAttempt extends ConsumerStatefulWidget {
  const _OtpAttempt({super.key, required this.email});
  final String? email;

  @override
  ConsumerState<_OtpAttempt> createState() => _PasswordResetOtpScreenState();
}

enum _Step { code, password, complete }

class _PasswordResetOtpScreenState extends ConsumerState<_OtpAttempt> {
  static final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final RegExp _otpPattern = RegExp(r'^[0-9]{6}$');
  String get _requestSuccessMessage => AppConfig.codeOnlyDelivery
      ? context.l10n.alphaCodeRequested
      : context.l10n.resetCodeSent;

  final _confirmDelay = RetryCountdown();
  final _scroll = ScrollController(keepScrollOffset: false);
  final _codeForm = GlobalKey<FormState>();
  final _passwordForm = GlobalKey<FormState>();
  final TextEditingController _otpController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();
  final FocusNode _otpFocusNode = FocusNode();

  bool _isRequestingOtp = false;
  bool _isSubmitting = false;
  _Step _step = _Step.code;
  bool _showRequestMessage = false;
  AuthFailure? _requestFailure;
  AuthFailure? _confirmationFailure;

  String? get _normalizedEmail {
    final email = widget.email?.trim().toLowerCase();
    if (email == null || !_emailPattern.hasMatch(email)) {
      return null;
    }

    return email;
  }

  bool get _operationInProgress => _isRequestingOtp || _isSubmitting;

  @override
  void initState() {
    super.initState();
    _confirmDelay.addListener(() => setState(() {}));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _normalizedEmail != null) {
        _otpFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _otpController.clear();
    _passwordController.clear();
    _confirmPasswordController.clear();
    _confirmDelay.dispose();
    _scroll.dispose();
    _otpController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _otpFocusNode.dispose();
    super.dispose();
  }

  String? _validateOtp(String? value) {
    if (value == null || !_otpPattern.hasMatch(value)) {
      return context.l10n.otpInvalidInput;
    }

    return null;
  }

  // Reset the viewport while keeping the same animated Milo and keyboard insets.
  void _startStep() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _continue() {
    if (_operationInProgress ||
        _step != _Step.code ||
        _normalizedEmail == null) {
      return;
    }
    if (_codeForm.currentState?.validate() != true) {
      _otpFocusNode.requestFocus();
      return;
    }
    // Only the format is known here. The server verifies the code and replaces
    // the password atomically on final submission. Neither value is stored in the route.
    _otpFocusNode.unfocus();
    _startStep();
    setState(() {
      _step = _Step.password;
      _showRequestMessage = false;
      _requestFailure = null;
      _confirmationFailure = null;
    });
  }

  void _returnToCode({AuthFailure? invalid}) {
    FocusScope.of(context).unfocus();
    if (invalid != null) _otpController.clear();
    _startStep();
    setState(() {
      _step = _Step.code;
      _isSubmitting = false;
      _confirmationFailure = invalid;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _step == _Step.code) _otpFocusNode.requestFocus();
    });
  }

  Future<void> _requestOtp() async {
    final email = _normalizedEmail;
    if (email == null ||
        _operationInProgress ||
        ref.read(resetRequestDelayProvider(email)).active ||
        _step != _Step.code) {
      return;
    }

    setState(() {
      _isRequestingOtp = true;
      _showRequestMessage = false;
      _requestFailure = null;
      _confirmationFailure = null;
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
        ref
            .read(resetRequestDelayProvider(email))
            .start(AppConfig.alphaResendSeconds);
      }
      _otpController.clear();
      setState(() {
        _isRequestingOtp = false;
        _showRequestMessage = true;
      });
      _otpFocusNode.requestFocus();
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      final delay = ref.read(resetRequestDelayProvider(email));
      delay.start(failure.retryAfterSeconds);
      setState(() {
        _isRequestingOtp = false;
        _requestFailure = delay.active ? null : failure;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isRequestingOtp = false;
        _requestFailure = AuthFailure.unexpected();
      });
    }
  }

  Future<void> _submit() async {
    final email = _normalizedEmail;
    if (email == null ||
        _operationInProgress ||
        _confirmDelay.active ||
        _step != _Step.password) {
      return;
    }

    if (_passwordForm.currentState?.validate() != true) {
      return;
    }

    setState(() {
      _isSubmitting = true;
      _confirmationFailure = null;
    });

    try {
      await ref.read(authControllerProvider.future);

      if (!mounted) {
        return;
      }

      await ref
          .read(authControllerProvider.notifier)
          .completePasswordReset(
            (repository) => repository.confirmPasswordResetOtp(
              email: email,
              code: _otpController.text,
              newPassword: _passwordController.text,
            ),
          );

      if (!mounted) {
        return;
      }

      _otpController.clear();
      _passwordController.clear();
      _confirmPasswordController.clear();
      FocusScope.of(context).unfocus();
      _startStep();
      setState(() {
        _isSubmitting = false;
        _step = _Step.complete;
      });
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      if (failure.type == AuthFailureType.passwordResetOtpInvalid) {
        _returnToCode(invalid: failure);
        return;
      }

      _confirmDelay.start(failure.retryAfterSeconds);
      setState(() {
        _isSubmitting = false;
        _confirmationFailure = _confirmDelay.active ? null : failure;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isSubmitting = false;
        _confirmationFailure = AuthFailure.unexpected();
      });
    }
  }

  void _goBack() {
    if (_operationInProgress) {
      return;
    }

    if (_step == _Step.password) {
      _returnToCode();
      return;
    }
    if (context.canPop()) {
      context.pop();
      return;
    }

    context.go('/forgot-password', extra: _normalizedEmail);
  }

  @override
  Widget build(BuildContext context) {
    final email = _normalizedEmail;
    if (email == null) {
      return _buildUnavailable(context);
    }

    if (_step == _Step.complete) {
      return _buildSuccess(context);
    }

    final resendDelay = ref.watch(resetRequestDelayProvider(email));
    if (_step == _Step.password) return _buildPassword(context);
    final l = context.l10n;
    return RecoveryPage(
      screenKey: const Key('password-reset-otp-screen'),
      scrollController: _scroll,
      interceptBack: true,
      title: l.resetWithCode,
      subtitle: AppConfig.codeOnlyDelivery
          ? l.alphaCodeEntry
          : l.resetWithCodeDescription,
      pose: MiloPose.code,
      formKey: _codeForm,
      busy: _operationInProgress,
      onBack: _goBack,
      backKey: const Key('password-reset-otp-back-button'),
      children: [
        AuthEmailSummary(
          email: email,
          addressKey: const Key('password-reset-otp-address'),
        ),
        const SizedBox(height: 16),
        EmailCodeField(
          fieldKey: const Key('password-reset-otp-code-field'),
          label: l.resetCodeLabel,
          controller: _otpController,
          focusNode: _otpFocusNode,
          validator: _validateOtp,
          busy: _operationInProgress,
          invalid:
              _confirmationFailure?.type ==
              AuthFailureType.passwordResetOtpInvalid,
          onSubmitted: (_) => _continue(),
          onChanged: (_) {
            if (_confirmationFailure != null ||
                _requestFailure != null ||
                _showRequestMessage) {
              setState(() {
                _confirmationFailure = _requestFailure = null;
                _showRequestMessage = false;
              });
            }
          },
        ),
        if (_confirmationFailure != null) ...[
          const SizedBox(height: 12),
          RecoveryNotice(
            _confirmationFailure!.localized(l),
            key: const Key('password-reset-otp-confirm-error'),
          ),
        ],
        const SizedBox(height: 22),
        AuthSubmit(
          label: l.resetCodeContinue,
          buttonKey: const Key('password-reset-otp-continue-button'),
          onPressed: _operationInProgress ? null : _continue,
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('password-reset-otp-resend-button'),
          onPressed: _operationInProgress || resendDelay.active
              ? null
              : _requestOtp,
          child: ActionCaption(
            label: resendDelay.active
                ? l.verificationResendIn(resendDelay.seconds)
                : l.resendCode,
            pending: l.sending,
            busy: _isRequestingOtp,
            progressKey: const Key('password-reset-otp-resend-loading'),
          ),
        ),
        if (_showRequestMessage)
          RecoveryNotice(
            _requestSuccessMessage,
            key: const Key('password-reset-otp-resend-success'),
            isError: false,
          ),
        if (_requestFailure != null)
          RecoveryNotice(
            _requestFailure!.localized(l),
            key: const Key('password-reset-otp-resend-error'),
          ),
      ],
    );
  }

  Widget _buildPassword(BuildContext context) {
    final l = context.l10n;
    return RecoveryPage(
      screenKey: const Key('password-reset-otp-screen'),
      scrollController: _scroll,
      title: l.newPasswordTitle,
      subtitle: l.newPasswordDescription,
      pose: MiloPose.shy,
      formKey: _passwordForm,
      busy: _operationInProgress,
      onBack: _goBack,
      interceptBack: true,
      backKey: const Key('password-reset-otp-back-button'),
      children: [
        ResetPasswordFields(
          password: _passwordController,
          confirmation: _confirmPasswordController,
          passwordKey: const Key('password-reset-otp-password-field'),
          confirmationKey: const Key(
            'password-reset-otp-confirm-password-field',
          ),
          busy: _operationInProgress,
          onSubmit: _submit,
          onEdited: () {
            if (_confirmationFailure != null) {
              setState(() => _confirmationFailure = null);
            }
          },
        ),
        if (_confirmationFailure != null) ...[
          const SizedBox(height: 14),
          RecoveryNotice(
            _confirmationFailure!.localized(l),
            key: const Key('password-reset-otp-confirm-error'),
          ),
        ],
        const SizedBox(height: 20),
        AuthSubmit(
          label: _confirmDelay.active
              ? l.authRetryAfter(_confirmDelay.seconds)
              : l.saveNewPassword,
          buttonKey: const Key('password-reset-otp-submit-button'),
          onPressed: _operationInProgress || _confirmDelay.active
              ? null
              : _submit,
          busyLabel: l.authSavingPassword,
          busy: _isSubmitting,
          progressKey: const Key('password-reset-otp-submit-loading'),
        ),
      ],
    );
  }

  Widget _buildUnavailable(BuildContext context) {
    final l = context.l10n;
    return RecoveryPage(
      screenKey: const Key('password-reset-otp-screen'),
      scrollController: _scroll,
      title: l.resetCodeUnavailable,
      subtitle: l.requestResetCodeDescription,
      pose: MiloPose.retry,
      children: [
        AuthSubmit(
          label: l.requestNewCode,
          buttonKey: const Key('password-reset-otp-request-new-button'),
          onPressed: () => context.go('/forgot-password'),
          busy: false,
          progressKey: const Key('recovery-request-progress'),
        ),
        const SizedBox(height: 10),
        TextButton(
          key: const Key('password-reset-otp-unavailable-login-button'),
          onPressed: () => context.go('/login'),
          child: Text(l.backToLogin),
        ),
      ],
    );
  }

  Widget _buildSuccess(BuildContext context) {
    final l = context.l10n;
    return RecoveryPage(
      screenKey: const Key('password-reset-otp-screen'),
      scrollController: _scroll,
      title: l.resetComplete,
      subtitle: l.resetCompleteDescription,
      pose: MiloPose.success,
      children: [
        AuthSubmit(
          label: l.goToLogin,
          buttonKey: const Key('password-reset-otp-success-login-button'),
          onPressed: () => context.go('/login', extra: _normalizedEmail),
          busy: false,
          progressKey: const Key('recovery-login-progress'),
        ),
      ],
    );
  }
}
