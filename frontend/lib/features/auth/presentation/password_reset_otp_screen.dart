import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_config.dart';
import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../data/auth_repository.dart';
import '../domain/auth_failure.dart';
import 'auth_controller.dart';
import 'recovery_page.dart';
import 'retry_countdown.dart';
import 'tarelino_header.dart';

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
  String get _requestSuccessMessage => AppConfig.codeOnlyAlpha
      ? context.l10n.alphaCodeRequested
      : context.l10n.resetCodeSent;

  final _resendDelay = RetryCountdown();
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
    // In a phone build the only route with an address is reached after
    // accepting a reset request. Keep the existing code usable meanwhile.
    if (AppConfig.codeOnlyAlpha && _normalizedEmail != null) {
      _resendDelay.start(AppConfig.alphaResendSeconds);
    }
    _resendDelay.addListener(() => setState(() {}));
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
    _resendDelay.dispose();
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
        _resendDelay.active ||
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
          .requestPasswordResetOtp(email: email);

      if (!mounted) {
        return;
      }

      if (AppConfig.codeOnlyAlpha) {
        _resendDelay.start(AppConfig.alphaResendSeconds);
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

      _resendDelay.start(failure.retryAfterSeconds);
      setState(() {
        _isRequestingOtp = false;
        _requestFailure = _resendDelay.active ? null : failure;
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
    if (email == null || _operationInProgress || _step != _Step.password) {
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

      setState(() {
        _isSubmitting = false;
        _confirmationFailure = failure;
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

    if (_step == _Step.password) return _buildPassword(context);
    final l = context.l10n;
    return RecoveryPage(
      screenKey: const Key('password-reset-otp-screen'),
      scrollController: _scroll,
      interceptBack: true,
      title: l.resetWithCode,
      subtitle: AppConfig.codeOnlyAlpha
          ? l.alphaCodeEntry
          : l.resetWithCodeDescription,
      pose: MiloPose.code,
      formKey: _codeForm,
      busy: _operationInProgress,
      onBack: _goBack,
      backKey: const Key('password-reset-otp-back-button'),
      children: [
        Row(
          children: [
            const Icon(Icons.mail_outline_rounded, color: spruce, size: 19),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                email,
                key: const Key('password-reset-otp-address'),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Semantics(
          label: l.resetCodeLabel,
          child: TextFormField(
            key: const Key('password-reset-otp-code-field'),
            controller: _otpController,
            focusNode: _otpFocusNode,
            validator: _validateOtp,
            enabled: !_operationInProgress,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _continue(),
            autofillHints: const [AutofillHints.oneTimeCode],
            enableSuggestions: false,
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            maxLength: 6,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: 8,
            ),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9]')),
              LengthLimitingTextInputFormatter(6),
            ],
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
            decoration: InputDecoration(
              hintText: '······',
              hintStyle: const TextStyle(
                fontSize: 20,
                letterSpacing: 8,
                color: Color(0xff869e96),
              ),
              counterText: '',
            ),
          ),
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
          onPressed: _operationInProgress || _resendDelay.active
              ? null
              : _requestOtp,
          child: ActionCaption(
            label: _resendDelay.active
                ? l.verificationResendIn(_resendDelay.seconds)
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
          label: l.saveNewPassword,
          buttonKey: const Key('password-reset-otp-submit-button'),
          onPressed: _operationInProgress ? null : _submit,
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
