import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../domain/auth_failure.dart';
import 'auth_controller.dart';
import 'google_sign_in.dart';
import 'google_sign_in_button.dart';
import 'retry_countdown.dart';
import 'tarelino_header.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.initialEmail});

  final String? initialEmail;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  static final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final _formKey = GlobalKey<FormState>();
  final _noticeKey = GlobalKey();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  late final _emailController = TextEditingController(
    text: widget.initialEmail,
  );
  final _passwordController = TextEditingController();

  bool _obscurePassword = true;
  final _retry = RetryCountdown();

  @override
  void initState() {
    super.initState();
    _retry.addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(covariant LoginScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialEmail != oldWidget.initialEmail) {
      _emailController.text = widget.initialEmail ?? '';
      _passwordController.clear();
      _obscurePassword = true;
    }
  }

  @override
  void dispose() {
    _retry.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) return context.l10n.emailRequired;
    if (!_emailPattern.hasMatch(email)) return context.l10n.emailInvalid;
    return null;
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return context.l10n.passwordRequired;
    return null;
  }

  void _reveal([FocusNode? field]) {
    field?.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = field?.context ?? _noticeKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  bool _loginPending() =>
      ref.read(authControllerProvider).asData?.value.isLoginInProgress == true;

  Future<void> _submit() async {
    if (_retry.active ||
        _loginPending() ||
        ref.read(googleInProgressProvider)) {
      return;
    }
    if (!_formKey.currentState!.validate()) {
      _reveal(
        _validateEmail(_emailController.text) == null
            ? _passwordFocus
            : _emailFocus,
      );
      return;
    }

    await ref
        .read(authControllerProvider.notifier)
        .login(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
    if (!mounted) return;
    final result = ref.read(authControllerProvider).asData?.value;
    if (result?.isAuthenticated == true) {
      TextInput.finishAutofillContext();
    } else if (result?.failure != null) {
      _retry.start(result?.failure?.retryAfterSeconds);
      _reveal();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authControllerProvider).asData?.value;
    final google = ref.watch(googleSignInEnabledProvider);
    final googleBusy = ref.watch(googleInProgressProvider);
    final busy = googleBusy || session?.isLoginInProgress == true;
    final restore = session?.canRetryRestore == true;
    final failure = session?.failure;
    final timedLimit =
        failure?.type == AuthFailureType.rateLimited &&
        failure?.retryAfterSeconds != null;
    final media = MediaQuery.of(context);
    final available =
        media.size.height -
        media.viewPadding.vertical -
        media.viewInsets.bottom;
    final compact = available < 660;
    final hero = (available - (google ? 501 : 435) - (restore ? 98 : 0)).clamp(
      138.0,
      372.0,
    );
    final canPop = GoRouter.maybeOf(context)?.canPop() ?? false;
    final theme = tarelinoAuthTheme(context);
    final l = context.l10n;

    return Theme(
      data: theme,
      child: PopScope(
        canPop: !busy,
        child: Scaffold(
          key: const Key('login-screen'),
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
                    SizedBox(
                      height: hero + media.padding.top,
                      child: ListenableBuilder(
                        listenable: _passwordFocus,
                        builder: (context, _) => TarelinoHeader(
                          height: hero,
                          pose: _passwordFocus.hasFocus || !_obscurePassword
                              ? MiloPose.shy
                              : MiloPose.retry,
                          hideBack: !canPop,
                          backKey: const Key('login-back-button'),
                          backLabel: MaterialLocalizations.of(
                            context,
                          ).backButtonTooltip,
                          goBack: canPop && !busy ? () => context.pop() : null,
                        ),
                      ),
                    ),
                    SafeArea(
                      top: false,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            media.size.width < 360 ? 16 : 24,
                            compact ? 0 : 4,
                            media.size.width < 360 ? 16 : 24,
                            16,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Semantics(
                                header: true,
                                child: Text(
                                  l.welcome,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.headlineMedium!
                                      .copyWith(
                                        fontSize: 32,
                                        fontWeight: FontWeight.w800,
                                        height: 1.15,
                                        letterSpacing: -1.3,
                                      ),
                                ),
                              ),
                              if (restore) ...[
                                const SizedBox(height: 14),
                                _restoreNotice(
                                  busy: busy,
                                  checking: session!.isLoginInProgress,
                                ),
                              ],
                              if (google) ...[
                                SizedBox(height: compact ? 14 : 22),
                                GoogleSignInButton(emailBusy: _loginPending),
                              ] else if (!compact && !restore) ...[
                                const SizedBox(height: 7),
                                Text(
                                  l.loginDescription,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyLarge!.copyWith(
                                    color: const Color(0xff506a60),
                                    fontSize: 15,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                              if (!google) SizedBox(height: compact ? 14 : 27),
                              _emailField(busy),
                              SizedBox(height: compact ? 12 : 16),
                              _passwordField(busy),
                              SizedBox(height: compact ? 10 : 14),
                              Semantics(
                                identifier: 'login-button',
                                child: AuthSubmit(
                                  label: _retry.active
                                      ? l.authRetryAfter(_retry.seconds)
                                      : l.login,
                                  buttonKey: const Key('login-button'),
                                  onPressed: busy || _retry.active
                                      ? null
                                      : _submit,
                                  busyLabel: l.authSigningIn,
                                  busy: busy && !googleBusy && !restore,
                                  progressKey: const Key(
                                    'login-loading-indicator',
                                  ),
                                ),
                              ),
                              if (!restore &&
                                  failure != null &&
                                  !timedLimit) ...[
                                const SizedBox(height: 12),
                                Semantics(
                                  key: _noticeKey,
                                  liveRegion: true,
                                  child: Text(
                                    failure.localized(l),
                                    key: const Key('login-error-message'),
                                    style: theme.textTheme.bodyMedium!.copyWith(
                                      color: theme.colorScheme.error,
                                    ),
                                  ),
                                ),
                              ],
                              SizedBox(height: compact ? 4 : 10),
                              TextButton(
                                key: const Key('open-register-button'),
                                onPressed: busy
                                    ? null
                                    : () => context.push(
                                        '/register',
                                        extra: _emailController.text.trim(),
                                      ),
                                child: Text(
                                  l.newAccount,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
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

  Widget _restoreNotice({required bool busy, required bool checking}) {
    final l = context.l10n;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
      decoration: BoxDecoration(
        color: const Color(0xffe6f4eb),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              l.authRestoreFailed,
              textAlign: TextAlign.center,
              style: const TextStyle(color: ink, fontSize: 14, height: 1.35),
            ),
          ),
          TextButton.icon(
            key: const Key('retry-session-button'),
            onPressed: busy
                ? null
                : () {
                    FocusScope.of(context).unfocus();
                    ref.read(authControllerProvider.notifier).retryRestore();
                  },
            icon: const Icon(Icons.refresh_rounded, size: 20),
            label: Text(checking ? l.authSigningIn : l.retry),
          ),
        ],
      ),
    );
  }

  Widget _emailField(bool busy) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          identifier: 'login-email-field',

          child: TextFormField(
            key: const Key('login-email-field'),
            controller: _emailController,
            focusNode: _emailFocus,
            validator: _validateEmail,
            readOnly: busy,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username, AutofillHints.email],
            decoration: authEmailDecoration(context, _emailFocus),
          ),
        ),
      ],
    );
  }

  Widget _passwordField(bool busy) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          identifier: 'login-password-field',

          child: TextFormField(
            key: const Key('login-password-field'),
            controller: _passwordController,
            focusNode: _passwordFocus,
            scrollPadding: passwordScrollPadding(MediaQuery.of(context)),
            validator: _validatePassword,
            readOnly: busy,
            obscureText: _obscurePassword,
            enableSuggestions: false,
            autocorrect: false,
            keyboardType: TextInputType.visiblePassword,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            onFieldSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: l.password,
              hintText: l.loginPasswordHint,
              prefixIcon: AuthIcon(Icons.lock_outline_rounded, _passwordFocus),
              suffixIcon: IconButton(
                tooltip: _obscurePassword ? l.showPassword : l.hidePassword,
                onPressed: busy
                    ? null
                    : () => setState(() {
                        _obscurePassword = !_obscurePassword;
                      }),
                icon: PasswordEye(_obscurePassword),
              ),
            ),
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            key: const Key('forgot-password-button'),
            onPressed: busy
                ? null
                : () => context.push(
                    '/forgot-password',
                    extra: _emailController.text.trim(),
                  ),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              textStyle: const TextStyle(
                fontFamily: 'Onest',
                fontFamilyFallback: ['OnestCyr', 'OnestExt'],
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: Text(l.forgotPassword, textAlign: TextAlign.end),
          ),
        ),
      ],
    );
  }
}
