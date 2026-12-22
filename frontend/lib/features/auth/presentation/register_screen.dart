import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_config.dart';
import '../../../core/localization/l10n.dart';
import '../data/auth_repository.dart';
import '../domain/auth_failure.dart';
import 'retry_countdown.dart';
import 'tarelino_header.dart';

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({this.initialEmail, super.key});

  final String? initialEmail;

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  static final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static const int _minimumPasswordLength = 15;
  static const int _maximumPasswordLength = 128;

  final _formKey = GlobalKey<FormState>();
  final _noticeKey = GlobalKey();
  final _email = FocusNode();
  final _pw = FocusNode();
  final _passwordController = TextEditingController();
  late final TextEditingController _emailController;
  final _retry = RetryCountdown();

  bool _obscurePassword = true;
  bool _checkEmail = false;
  bool _checkPassword = false;
  bool _isSubmitting = false;
  AuthFailure? _failure;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail);
    _email.addListener(() {
      if (!_email.hasFocus) setState(() => _checkEmail = true);
    });
    _pw.addListener(() {
      setState(() {
        if (!_pw.hasFocus) _checkPassword = true;
      });
    });
    _retry.addListener(() {
      setState(() {
        if (!_retry.active) _failure = null;
      });
    });
  }

  @override
  void dispose() {
    _retry.dispose();
    _pw.dispose();
    _email.dispose();
    _emailController.dispose();
    _passwordController.dispose();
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

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) {
      return context.l10n.passwordRequired;
    }

    if (value.trim().isEmpty) {
      return context.l10n.passwordWhitespace;
    }

    final length = value.runes.length;

    if (length < _minimumPasswordLength) {
      return context.l10n.passwordMinimum(_minimumPasswordLength);
    }

    if (length > _maximumPasswordLength) {
      return context.l10n.passwordMaximum(_maximumPasswordLength);
    }

    return null;
  }

  void _reveal({FocusNode? field}) {
    field?.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = field?.context ?? _noticeKey.currentContext;
      if (target != null) Scrollable.ensureVisible(target, alignment: .32);
    });
  }

  bool get _updateRequired =>
      _failure?.type == AuthFailureType.registrationUpdateRequired;

  void _edited(String _) {
    if (_failure != null && !_retry.active && !_updateRequired) {
      setState(() => _failure = null);
    }
  }

  void _showFailure(AuthFailure failure) {
    if (!mounted) return;
    setState(() {
      _isSubmitting = false;
      _failure = failure;
    });
    _retry.start(failure.retryAfterSeconds);
    _reveal(
      field: failure.type == AuthFailureType.passwordTooCommon ? _pw : null,
    );
  }

  Future<void> _submit() async {
    if (_isSubmitting || _retry.active || _updateRequired) return;
    if (!_formKey.currentState!.validate()) {
      setState(() {
        _checkEmail = true;
        _checkPassword = true;
      });
      _reveal(
        field: _validateEmail(_emailController.text) != null ? _email : _pw,
      );
      return;
    }

    final email = _emailController.text.trim().toLowerCase();
    setState(() {
      _isSubmitting = true;
      _failure = null;
    });

    try {
      await ref
          .read(authRepositoryProvider)
          .register(email: email, password: _passwordController.text);
    } on AuthFailure catch (failure) {
      _showFailure(failure);
      return;
    } catch (_) {
      _showFailure(AuthFailure.unexpected());
      return;
    }

    if (!mounted) return;
    // An accepted request may refer to an existing account. Only a successful
    // login can confirm that the submitted password belongs to this address.
    TextInput.finishAutofillContext(shouldSave: false);
    context.go('/verify-email', extra: email);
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

  Widget _passwordGuidance(ThemeData theme) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _passwordController,
      builder: (context, value, _) {
        final l = context.l10n;
        final count = value.text.runes.length;
        final valid = _validatePassword(value.text) == null;
        final hint = count == 0
            ? l.registrationPasswordHint(_minimumPasswordLength)
            : valid
            ? l.registrationPasswordLengthOk(count, _maximumPasswordLength)
            : l.registrationPasswordProgress(_minimumPasswordLength, count);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (count == 0)
              const Padding(
                padding: EdgeInsets.only(right: 6, top: 2),
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 15,
                  color: Color(0xff5d766d),
                ),
              ),
            if (count > 0) ...[
              Padding(
                padding: const EdgeInsets.only(right: 7, top: 2),
                child: SizedBox.square(
                  dimension: 14,
                  child: valid
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: spruce,
                          size: 14,
                        )
                      : TweenAnimationBuilder<double>(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 170),
                          tween: Tween(
                            begin: 0,
                            end: (count / _minimumPasswordLength).clamp(0, 1.0),
                          ),
                          builder: (context, progress, child) =>
                              CircularProgressIndicator(
                                value: progress,
                                strokeWidth: 2,
                                backgroundColor: const Color(0xffdce7df),
                                color: spruce,
                              ),
                        ),
                ),
              ),
            ],
            Expanded(
              child: Text(
                hint,
                key: const Key('password-length-guidance'),
                style: theme.inputDecorationTheme.helperStyle?.copyWith(
                  color: valid ? spruce : null,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final available = media.size.height - media.viewPadding.vertical;
    final heroHeight = (available - 448 - media.viewInsets.bottom * .69).clamp(
      138.0,
      372.0,
    );
    final theme = tarelinoAuthTheme(context);

    final shy = _pw.hasFocus || !_obscurePassword;
    return Theme(
      data: theme,
      child: PopScope(
        canPop: !_isSubmitting,
        child: Scaffold(
          key: const Key('register-screen'),
          backgroundColor: sheet,
          body: AutofillGroup(
            onDisposeAction: AutofillContextAction.cancel,
            child: LocalizedForm(
              key: _formKey,
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: Column(
                  children: [
                    TarelinoHeader(
                      height: heroHeight,
                      pose: shy ? MiloPose.shy : MiloPose.wave,
                      goBack: _isSubmitting ? null : _goBack,
                      backLabel: MaterialLocalizations.of(
                        context,
                      ).backButtonTooltip,
                    ),
                    SizedBox(
                      width: double.infinity,
                      child: SafeArea(
                        top: false,
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 490),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                media.size.width < 360 ? 18 : 26,
                                available < 660 ? 0 : 4,
                                media.size.width < 360 ? 18 : 26,
                                12,
                              ),
                              child: _fields(theme),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fields(ThemeData theme) {
    final l = context.l10n;
    final uncertain = _failure?.type == AuthFailureType.connection;
    final common = _failure?.type == AuthFailureType.passwordTooCommon;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            l.createAccountTitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium!.copyWith(
              color: ink,
              fontSize: 32,
              fontWeight: FontWeight.w800,
              height: 1.15,
              letterSpacing: -1.25,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          l.createAccountDescription,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium!.copyWith(
            fontSize: 15,
            color: const Color(0xff53695f),
            height: 1.4,
            letterSpacing: -.2,
          ),
        ),
        SizedBox(height: MediaQuery.sizeOf(context).height < 680 ? 16 : 27),
        TextFormField(
          key: const Key('register-email-field'),
          controller: _emailController,
          focusNode: _email,
          autofocus: widget.initialEmail?.isNotEmpty == true,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.none,
          autovalidateMode: _checkEmail
              ? AutovalidateMode.always
              : AutovalidateMode.disabled,
          onChanged: _edited,
          readOnly: _isSubmitting,
          validator: _validateEmail,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.email, AutofillHints.newUsername],
          decoration: InputDecoration(
            labelText: l.registrationEmail,
            hintText: l.emailHint,
            prefixIcon: AuthIcon(Icons.mail_outline_rounded, _email),
            suffixIcon: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _emailController,
              builder: (context, value, _) => AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                child: _validateEmail(value.text) == null
                    ? const Icon(
                        Icons.check_circle_rounded,
                        size: 21,
                        color: spruce,
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextFormField(
          key: const Key('register-password-field'),
          controller: _passwordController,
          readOnly: _isSubmitting,
          focusNode: _pw,
          autocorrect: false,
          enableSuggestions: false,
          smartQuotesType: SmartQuotesType.disabled,
          smartDashesType: SmartDashesType.disabled,
          enableIMEPersonalizedLearning: false,
          autovalidateMode: _checkPassword
              ? AutovalidateMode.always
              : AutovalidateMode.disabled,
          forceErrorText: common ? l.authPasswordTooCommon : null,
          onChanged: _edited,

          validator: _validatePassword,
          obscureText: _obscurePassword,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
          autofillHints: const [AutofillHints.newPassword],
          decoration: InputDecoration(
            labelText: l.password,
            hintText: l.registrationPasswordPlaceholder,
            helper: _passwordGuidance(theme),
            prefixIcon: AuthIcon(Icons.lock_outline_rounded, _pw),
            suffixIcon: IconButton(
              tooltip: _obscurePassword
                  ? context.l10n.showPassword
                  : context.l10n.hidePassword,
              onPressed: _isSubmitting
                  ? null
                  : () {
                      setState(() {
                        _obscurePassword = !_obscurePassword;
                      });
                    },
              icon: PasswordEye(_obscurePassword),
            ),
          ),
        ),
        if (_failure != null && !common) ...[
          const SizedBox(height: 13),
          Semantics(
            key: _noticeKey,
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: uncertain || _retry.active
                    ? const Color(0xfffff2da)
                    : const Color(0xffffebe4),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    uncertain
                        ? Icons.wifi_off_rounded
                        : _retry.active
                        ? Icons.schedule_rounded
                        : Icons.info_outline_rounded,
                    size: 20,
                    color: ink,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _retry.active
                          ? l.authRetryAfter(_retry.seconds)
                          : uncertain
                          ? (AppConfig.codeOnlyAlpha
                                ? l.registrationRetryCode
                                : l.registrationUncertain)
                          : _failure!.localized(l),
                      key: const Key('register-error-message'),
                      style: theme.textTheme.bodyMedium!.copyWith(
                        color: uncertain || _retry.active
                            ? ink
                            : theme.colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (uncertain)
            TextButton(
              key: const Key('register-edit-email-button'),
              onPressed: () => _reveal(field: _email),
              child: Text(l.registrationEditEmail),
            ),
        ],
        SizedBox(height: MediaQuery.sizeOf(context).height < 680 ? 16 : 28),
        AuthSubmit(
          buttonKey: const Key('register-button'),
          progressKey: const Key('register-loading-indicator'),
          onPressed: _isSubmitting || _retry.active || _updateRequired
              ? null
              : _submit,
          busy: _isSubmitting,
          busyLabel: l.registrationSubmitting,
          label: uncertain ? l.registrationContinue : l.createAccount,
        ),
        const SizedBox(height: 7),
        TextButton(
          key: const Key('register-login-button'),
          onPressed: _isSubmitting
              ? null
              : () => context.go('/login', extra: _emailController.text.trim()),
          child: Text.rich(
            TextSpan(
              text: '${l.existingAccount} ',
              style: theme.textTheme.bodyMedium!.copyWith(
                fontSize: 15,
                color: const Color(0xff53695f),
              ),
              children: [
                TextSpan(
                  text: l.registrationSignIn,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: spruce,
                  ),
                ),
              ],
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}
