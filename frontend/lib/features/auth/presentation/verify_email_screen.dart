import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_config.dart';
import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../data/auth_repository.dart';
import '../domain/auth_failure.dart';
import '../domain/auth_user.dart';
import 'auth_controller.dart';
import 'retry_countdown.dart';
import 'tarelino_header.dart';

class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key, this.email, this.token});

  final String? email;
  final String? token;

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerificationRouteState();
}

// The router can reuse this page when only the link or address changes.
// A new destination must not inherit input, requests or errors from the old
// one. Keep secrets out of keys and preserve state on language changes.
class _VerificationRouteState extends ConsumerState<VerifyEmailScreen> {
  (String?, String?)? _owner;
  bool _ignoreOldRoute = false;
  Key _flowKey = UniqueKey();
  @override
  void didUpdateWidget(VerifyEmailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.email != oldWidget.email || widget.token != oldWidget.token) {
      _flowKey = UniqueKey();
      _owner = null;
      _ignoreOldRoute = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Initial session restoration is not an account change. After that, a
    // different account/address must not inherit the previous OTP or replay a link.
    final session = ref.watch(authControllerProvider).asData?.value;
    if (session != null) {
      final owner = (
        session.user?.id,
        session.user?.email.trim().toLowerCase(),
      );
      if (_owner != null && _owner != owner) {
        _ignoreOldRoute = true;
        _flowKey = UniqueKey();
      }
      _owner = owner;
    }
    return _VerificationFlow(
      key: _flowKey,
      email: _ignoreOldRoute ? null : widget.email,
      token: _ignoreOldRoute ? null : widget.token,
    );
  }
}

class _VerificationFlow extends ConsumerStatefulWidget {
  const _VerificationFlow({
    required super.key,
    required this.email,
    required this.token,
  });
  final String? email;
  final String? token;

  @override
  ConsumerState<_VerificationFlow> createState() => _VerifyEmailScreenState();
}

enum _VerificationMode { link, requestCode, otp }

enum _ConfirmationStatus {
  idle,
  loading,
  success,
  invalid,
  error,
  syncError,
  checkAccount,
}

class _VerifyEmailScreenState extends ConsumerState<_VerificationFlow> {
  static const int _maximumTokenLength = 512;
  static final RegExp _otpPattern = RegExp(r'^[0-9]{6}$');
  String get _resendSuccessMessage => context.l10n.verificationInstructionsSent;
  String get _otpRequestSuccessMessage => context.l10n.verificationCodeSent;

  final TextEditingController _otpController = TextEditingController();
  final FocusNode _otpFocusNode = FocusNode();
  final ScrollController _scroll = ScrollController();
  MiloPose? _lastPose;

  // Limits are per operation. Switching between the link and code must
  // neither reset a server delay nor block a different permitted action.
  late final _resendDelay = RetryCountdown()..addListener(_onTick);
  late final _codeRequestDelay = RetryCountdown()..addListener(_onTick);
  late final _codeConfirmDelay = RetryCountdown()..addListener(_onTick);
  late final _linkConfirmDelay = RetryCountdown()..addListener(_onTick);
  void _onTick() => setState(() {});
  bool _requestedCode = false;
  bool _leaving = false;

  bool get _gated {
    final user = ref.read(authControllerProvider).asData?.value.user;
    return user != null &&
        user.emailVerificationRequired &&
        !user.emailVerified;
  }

  bool _isResending = false;
  bool _isRefreshingStatus = false;
  bool _isRequestingOtp = false;
  bool _isConfirmingOtp = false;
  bool _resendMessageVisible = false;
  AuthFailure? _resendFailure;
  bool _statusMessageVisible = false;
  AuthFailure? _statusFailure;
  bool _otpRequestMessageVisible = false;
  AuthFailure? _otpRequestFailure;
  AuthFailure? _otpConfirmationFailure;

  static const _initialMode = AppConfig.codeOnlyAlpha
      ? _VerificationMode.requestCode
      : _VerificationMode.link;
  _VerificationMode _verificationMode = _initialMode;

  late _ConfirmationStatus _confirmationStatus;
  AuthFailure? _confirmationFailure;

  @override
  void initState() {
    super.initState();

    final token = widget.token;
    if (token == null) {
      _confirmationStatus = _ConfirmationStatus.idle;
      return;
    }

    if (!_isUsableToken(token)) {
      _confirmationStatus = _ConfirmationStatus.invalid;
      return;
    }

    _confirmationStatus = _ConfirmationStatus.loading;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_confirmEmail(token));
      }
    });
  }

  bool _isUsableToken(String token) {
    final normalizedToken = token.trim();
    return normalizedToken.isNotEmpty &&
        normalizedToken.runes.length <= _maximumTokenLength;
  }

  @override
  void dispose() {
    _otpController.clear();
    _otpController.dispose();
    _otpFocusNode.dispose();
    _scroll.dispose();
    _resendDelay.dispose();
    _codeRequestDelay.dispose();
    _codeConfirmDelay.dispose();
    _linkConfirmDelay.dispose();
    super.dispose();
  }

  void _showOtpMode() {
    if (_verificationMode == _VerificationMode.otp ||
        _isResending ||
        _isRequestingOtp ||
        _isRefreshingStatus) {
      return;
    }

    setState(() {
      _verificationMode = _VerificationMode.otp;
      _otpRequestMessageVisible = false;
      _otpRequestFailure = null;
      _otpConfirmationFailure = null;
    });
    if (AppConfig.codeOnlyAlpha) _focusCode();
  }

  void _focusCode() {
    // The field is inserted by the next frame and may already have been
    // dismissed or replaced when the request finishes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _verificationMode == _VerificationMode.otp &&
          _otpFocusNode.context != null) {
        _otpFocusNode.requestFocus();
      }
    });
  }

  void _leaveCodeEntry() {
    if (_isRequestingOtp || _isConfirmingOtp) {
      return;
    }

    _otpController.clear();
    _otpFocusNode.unfocus();
    setState(() {
      _verificationMode = _initialMode;
      _otpRequestMessageVisible = false;
      _otpRequestFailure = null;
      _otpConfirmationFailure = null;
    });
  }

  Future<void> _requestOtp(String email) async {
    if (_isRequestingOtp ||
        _isConfirmingOtp ||
        _isRefreshingStatus ||
        _codeRequestDelay.active ||
        _verificationMode == _VerificationMode.link ||
        _confirmationStatus != _ConfirmationStatus.idle) {
      return;
    }

    setState(() {
      _isRequestingOtp = true;
      _otpRequestMessageVisible = false;
      _otpRequestFailure = null;
    });

    try {
      final retryAfter = await ref
          .read(authRepositoryProvider)
          .requestEmailVerificationOtp(email: email);

      if (!mounted) {
        return;
      }

      // The legacy staging route silently ignores resends for one minute
      // and does not send Retry-After on 202. Prefer any server value.
      _codeRequestDelay.start(
        retryAfter ??
            (AppConfig.stagingAlpha ? AppConfig.alphaResendSeconds : null),
      );
      _otpController.clear();
      setState(() {
        _isRequestingOtp = false;
        _otpConfirmationFailure = null;
        _otpRequestMessageVisible = true;
        _requestedCode = true;
        _verificationMode = _VerificationMode.otp;
      });
      _focusCode();
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      _codeRequestDelay.start(failure.retryAfterSeconds);
      setState(() {
        _isRequestingOtp = false;
        _otpRequestFailure = _codeRequestDelay.active ? null : failure;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isRequestingOtp = false;
        _otpRequestFailure = AuthFailure.unexpected();
      });
    }
  }

  Future<void> _confirmOtp(String email) async {
    if (_isRequestingOtp ||
        _isConfirmingOtp ||
        _codeConfirmDelay.active ||
        _confirmationStatus != _ConfirmationStatus.idle ||
        _verificationMode != _VerificationMode.otp) {
      return;
    }

    final code = _otpController.text;
    if (!_otpPattern.hasMatch(code)) {
      return;
    }

    setState(() {
      _isConfirmingOtp = true;
      _otpConfirmationFailure = null;
    });

    try {
      await ref
          .read(authRepositoryProvider)
          .confirmEmailVerificationOtp(email: email, code: code);

      if (!mounted) {
        return;
      }

      _otpController.clear();
      _otpFocusNode.unfocus();
      setState(() {
        _isConfirmingOtp = false;
        _confirmationStatus = _ConfirmationStatus.success;
      });

      unawaited(_synchronizeAuthenticatedUser());
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      _codeConfirmDelay.start(failure.retryAfterSeconds);
      setState(() {
        _isConfirmingOtp = false;
        _otpConfirmationFailure = _codeConfirmDelay.active ? null : failure;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isConfirmingOtp = false;
        _otpConfirmationFailure = AuthFailure.unexpected();
      });
    }
  }

  Future<void> _confirmEmail(String token) async {
    final session = await ref.read(authControllerProvider.future);

    if (!mounted) {
      return;
    }

    if (session.user?.emailVerified == true) {
      // The public token may belong to a different account. Leave it usable
      // after sign-out instead of reporting an unattempted confirmation.
      setState(() {
        _confirmationStatus = _ConfirmationStatus.checkAccount;
        _confirmationFailure = null;
      });
      return;
    }

    try {
      await ref
          .read(authRepositoryProvider)
          .confirmEmailVerification(token: token);

      if (!mounted) {
        return;
      }

      setState(() {
        _confirmationStatus = _ConfirmationStatus.success;
        _confirmationFailure = null;
      });

      unawaited(_synchronizeAuthenticatedUser());
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      _linkConfirmDelay.start(failure.retryAfterSeconds);
      setState(() {
        _confirmationFailure = failure;
        _confirmationStatus =
            failure.type == AuthFailureType.emailVerificationInvalid
            ? _ConfirmationStatus.invalid
            : _ConfirmationStatus.error;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _confirmationFailure = AuthFailure.unexpected();
        _confirmationStatus = _ConfirmationStatus.error;
      });
    }
  }

  _ConfirmationStatus _profileStatus(AuthUser? user) {
    if (user?.emailVerified == true ||
        ref.read(authControllerProvider).asData?.value.isAuthenticated !=
            true) {
      return _ConfirmationStatus.success;
    }
    // A real, still-pending profile after a public link is not a network
    // failure. Let the member return to their own email without replaying it.
    if (user != null && widget.token != null) {
      return _ConfirmationStatus.checkAccount;
    }
    return _ConfirmationStatus.syncError;
  }

  Future<void> _synchronizeAuthenticatedUser() async {
    try {
      final session = await ref.read(authControllerProvider.future);

      if (!mounted || !session.isAuthenticated) {
        return;
      }

      final user = await ref
          .read(authControllerProvider.notifier)
          .reloadCurrentUser();

      if (!mounted) {
        return;
      }

      setState(() {
        _confirmationStatus = _profileStatus(user);
      });
    } on AuthFailure {
      if (!mounted) {
        return;
      }

      setState(() {
        _confirmationStatus = _ConfirmationStatus.syncError;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _confirmationStatus = _ConfirmationStatus.syncError;
      });
    }
  }

  Future<void> _retrySynchronization() async {
    if (_isRefreshingStatus) {
      return;
    }

    setState(() {
      _isRefreshingStatus = true;
    });

    try {
      final user = await ref
          .read(authControllerProvider.notifier)
          .reloadCurrentUser();

      if (!mounted) {
        return;
      }

      setState(() {
        _confirmationStatus = _profileStatus(user);
        _isRefreshingStatus = false;
      });
    } on AuthFailure {
      if (!mounted) {
        return;
      }

      setState(() {
        _confirmationStatus = _ConfirmationStatus.syncError;
        _isRefreshingStatus = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _confirmationStatus = _ConfirmationStatus.syncError;
        _isRefreshingStatus = false;
      });
    }
  }

  Future<void> _resend(String email) async {
    if (_isResending ||
        _isRefreshingStatus ||
        _resendDelay.active ||
        _verificationMode != _VerificationMode.link) {
      return;
    }

    setState(() {
      _isResending = true;
      _resendMessageVisible = false;
      _resendFailure = null;
    });

    try {
      await ref
          .read(authRepositoryProvider)
          .requestEmailVerification(email: email);

      if (!mounted) {
        return;
      }

      setState(() {
        _isResending = false;
        _resendMessageVisible = true;
      });
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      _resendDelay.start(failure.retryAfterSeconds);
      setState(() {
        _isResending = false;
        _resendFailure = _resendDelay.active ? null : failure;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isResending = false;
        _resendFailure = AuthFailure.unexpected();
      });
    }
  }

  Future<void> _refreshVerificationStatus() async {
    if (_isRefreshingStatus || _isResending || _isRequestingOtp) {
      return;
    }

    setState(() {
      _isRefreshingStatus = true;
      _statusMessageVisible = false;
      _statusFailure = null;
    });

    try {
      final user = await ref
          .read(authControllerProvider.notifier)
          .reloadCurrentUser();

      if (!mounted) {
        return;
      }

      setState(() {
        _isRefreshingStatus = false;
        if (user?.emailVerified != true) {
          _statusMessageVisible = true;
        }
      });
    } on AuthFailure catch (failure) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isRefreshingStatus = false;
        _statusFailure = failure;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isRefreshingStatus = false;
        _statusFailure = AuthFailure.unexpected();
      });
    }
  }

  Future<void> _signOut({String? editEmail}) async {
    if (_leaving ||
        ref.read(authControllerProvider).asData?.value.user == null ||
        (editEmail != null && !_gated)) {
      return;
    }
    _leaving = true;
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final message = context.l10n.unexpectedError;
    // AuthController publishes local sign-out synchronously. A late remote
    // response must not navigate over a newly opened screen.
    final cleanup = ref.read(authControllerProvider.notifier).logout();
    router.go(editEmail == null ? '/login' : '/register', extra: editEmail);
    try {
      await cleanup;
    } catch (_) {
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  void _continue({required bool isAuthenticated}) {
    if (_gated || _leaving) return;
    if (isAuthenticated) {
      context.go('/home');
      return;
    }

    final email = widget.email?.trim().toLowerCase();
    context.go(
      '/login',
      extra: email != null && email.isNotEmpty ? email : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final authSession = ref.watch(authControllerProvider).asData?.value;
    final currentUser = authSession?.user;
    final isAuthenticated = currentUser != null;
    final routeEmail = widget.email?.trim().toLowerCase();
    final email =
        currentUser?.email.trim().toLowerCase() ??
        (routeEmail != null && routeEmail.isNotEmpty ? routeEmail : null);

    if (currentUser != null && currentUser.emailVerified) {
      if (widget.token != null &&
          _confirmationStatus != _ConfirmationStatus.success) {
        return _buildAccountNotice(context, currentUser);
      }
      return _buildVerified(
        context,
        isAuthenticated: true,
        email: currentUser.email,
      );
    }

    if (widget.token != null) {
      return _buildConfirmation(
        context,
        currentUser: currentUser,
        isAuthenticated: isAuthenticated,
      );
    }

    if (_confirmationStatus == _ConfirmationStatus.success ||
        _confirmationStatus == _ConfirmationStatus.syncError) {
      return _buildConfirmation(
        context,
        currentUser: currentUser,
        isAuthenticated: isAuthenticated,
      );
    }

    if (email == null) {
      return _buildMissingLink(context, isAuthenticated: isAuthenticated);
    }

    return _buildPending(
      context,
      email: email,
      isAuthenticated: isAuthenticated,
    );
  }

  Widget _address(
    String email, {
    required Key key,
    required bool isAuthenticated,
    required bool busy,
  }) {
    final guest = !isAuthenticated;
    final pill = Container(
      padding: EdgeInsets.fromLTRB(
        14,
        guest ? 4 : 15,
        guest ? 4 : 14,
        guest ? 4 : 15,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xffdce7df)),
        borderRadius: BorderRadius.circular(17),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.mail_outline_rounded, color: spruce, size: 21),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              email,
              key: key,
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 16,
                color: ink,
                letterSpacing: -.3,
              ),
            ),
          ),
          if (guest)
            IconButton(
              key: const Key('verify-email-edit-button'),
              tooltip: context.l10n.registrationEditEmail,
              onPressed: busy
                  ? null
                  : () => context.go('/register', extra: email),
              icon: const Icon(Icons.edit_outlined, size: 20),
            ),
        ],
      ),
    );
    if (!_gated) return pill;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        pill,
        TextButton(
          key: const Key('verify-email-edit-button'),
          onPressed: busy ? null : () => _signOut(editEmail: email),
          child: Text(
            context.l10n.verificationExitAndEdit,
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }

  Widget _buildPending(
    BuildContext context, {
    required String email,
    required bool isAuthenticated,
  }) {
    if (_verificationMode == _VerificationMode.otp) {
      return _buildOtpPending(
        context,
        email: email,
        isAuthenticated: isAuthenticated,
      );
    }
    final l = context.l10n;
    final codeOnly = _verificationMode == _VerificationMode.requestCode;
    final busy = _isResending || _isRefreshingStatus || _isRequestingOtp;
    return _buildShell(
      context,
      pose: MiloPose.mail,
      title: codeOnly ? l.verificationPrompt : l.checkEmail,
      subtitle: codeOnly
          ? l.verificationCodeFirst
          : _gated
          ? l.verificationRequiredDescription
          : l.verifyEmailDescription,
      children: [
        _address(
          email,
          key: const Key('verify-email-address'),
          isAuthenticated: isAuthenticated,
          busy: busy,
        ),
        if (codeOnly) ...[
          if (_otpRequestFailure != null) ...[
            const SizedBox(height: 14),
            _requestError(context),
          ],
          const SizedBox(height: 22),
          AuthSubmit(
            buttonKey: const Key('verify-email-otp-request-button'),
            onPressed: busy || _codeRequestDelay.active
                ? null
                : () => _requestOtp(email),
            label: _requestLabel,
            busy: _isRequestingOtp,
            busyLabel: l.sending,
            progressKey: const Key('verify-email-otp-request-loading'),
          ),
          const SizedBox(height: 6),
          TextButton(
            key: const Key('verify-email-have-code-button'),
            onPressed: busy ? null : _showOtpMode,
            child: Text(l.alreadyHaveCode, textAlign: TextAlign.center),
          ),
        ] else ...[
          const SizedBox(height: 14),
          if (_resendFailure != null)
            _buildErrorMessage(
              context,
              key: const Key('verify-email-resend-error'),
              message: _resendFailure!.localized(l),
            )
          else if (_resendMessageVisible)
            _buildInfoMessage(
              context,
              key: const Key('verify-email-resend-success'),
              icon: Icons.mark_email_read_outlined,
              message: _resendSuccessMessage,
            )
          else
            Text(
              isAuthenticated
                  ? l.verificationInitialHint
                  : l.verificationReturning,
              textAlign: TextAlign.center,
              style: _muted,
            ),
        ],
        if (_statusMessageVisible) ...[
          const SizedBox(height: 12),
          _buildInfoMessage(
            context,
            key: const Key('verify-email-status-message'),
            icon: Icons.schedule_rounded,
            message: l.emailNotVerified,
          ),
        ],
        if (_statusFailure != null) ...[
          const SizedBox(height: 12),
          _buildErrorMessage(
            context,
            key: const Key('verify-email-status-error'),
            message: _statusFailure!.localized(l),
          ),
        ],
        if (codeOnly)
          TextButton(
            key: Key(
              isAuthenticated
                  ? 'verify-email-refresh-button'
                  : 'verify-email-continue-button',
            ),
            onPressed: busy
                ? null
                : isAuthenticated
                ? _refreshVerificationStatus
                : () => _continue(isAuthenticated: false),
            child: isAuthenticated
                ? ActionCaption(
                    label: l.alreadyVerified,
                    pending: l.authCheckingStatus,
                    busy: _isRefreshingStatus,
                    progressKey: const Key('verify-email-refresh-loading'),
                  )
                : Text.rich(
                    TextSpan(
                      text: '${l.existingAccount} ',
                      style: _muted,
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
          )
        else ...[
          const SizedBox(height: 22),
          if (isAuthenticated)
            AuthSubmit(
              buttonKey: const Key('verify-email-refresh-button'),
              onPressed: busy ? null : _refreshVerificationStatus,
              busy: _isRefreshingStatus,
              busyLabel: l.authCheckingStatus,
              progressKey: const Key('verify-email-refresh-loading'),
              label: l.alreadyVerified,
            )
          else
            AuthSubmit(
              buttonKey: const Key('verify-email-continue-button'),
              onPressed: busy ? null : () => _continue(isAuthenticated: false),
              label: l.goToLogin,
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('verify-email-resend-button'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xffe6f1e9),
              foregroundColor: spruce,
              disabledForegroundColor: const Color(0xff496359),
              textStyle: const TextStyle(
                fontFamily: 'Onest',
                fontFamilyFallback: ['OnestCyr', 'OnestExt'],
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: busy || _resendDelay.active
                ? null
                : () => _resend(email),
            icon: _isResending
                ? _progress('verify-email-resend-loading')
                : const Icon(Icons.refresh_rounded, size: 20),
            label: Text(
              _isResending
                  ? l.sending
                  : _resendDelay.active
                  ? l.authRetryAfter(_resendDelay.seconds)
                  : l.resendEmail,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            key: const Key('verify-email-use-code-button'),
            onPressed: busy ? null : _showOtpMode,
            icon: const Icon(Icons.pin_outlined, size: 21),
            label: Text(l.verifyWithCode, textAlign: TextAlign.center),
          ),
        ],
        if (isAuthenticated && !_gated)
          TextButton(
            key: const Key('verify-email-continue-button'),
            onPressed: busy ? null : () => _continue(isAuthenticated: true),
            child: Text(l.continueToMealio, textAlign: TextAlign.center),
          ),
      ],
    );
  }

  Widget _progress(String id) =>
      ExcludeSemantics(child: PendingDots(key: Key(id)));

  Widget _verificationPlaceholder(String id) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: LoadingShimmer(
      key: Key(id),
      semanticsLabel: context.l10n.verifyingEmail,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const FractionallySizedBox(
            widthFactor: .64,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: StadiumBorder(),
                color: Colors.white,
              ),
              child: SizedBox(height: 18),
            ),
          ),
          const SizedBox(height: 24),
          Container(
            height: 60,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: Colors.white,
            ),
          ),
        ],
      ),
    ),
  );

  String get _requestLabel {
    final l = context.l10n;
    if (_codeRequestDelay.active) {
      return l.verificationResendIn(_codeRequestDelay.seconds);
    }
    return _requestedCode ? l.resendMailCode : l.sendVerificationCode;
  }

  Widget _requestError(BuildContext context) => _buildErrorMessage(
    context,
    key: const Key('verify-email-otp-request-error'),
    message: _otpRequestFailure!.localized(context.l10n),
  );

  Widget _buildOtpPending(
    BuildContext context, {
    required String email,
    required bool isAuthenticated,
  }) {
    final busy = _isRequestingOtp || _isConfirmingOtp;
    final ready = _otpPattern.hasMatch(_otpController.text);
    final l = context.l10n;
    final retry =
        _requestedCode ||
        _otpConfirmationFailure?.type ==
            AuthFailureType.emailVerificationOtpInvalid;
    return _buildShell(
      context,
      pose: MiloPose.code,
      title: l.mailCodeTitle,
      subtitle: AppConfig.codeOnlyAlpha
          ? l.alphaCodeEntry
          : l.verifyCodeDescription,
      children: [
        _address(
          email,
          key: const Key('verify-email-otp-address'),
          isAuthenticated: isAuthenticated,
          busy: busy,
        ),
        if (!AppConfig.codeOnlyAlpha) ...[
          const SizedBox(height: 6),
          TextButton.icon(
            key: const Key('verify-email-otp-request-button'),
            style: !retry && !ready
                ? TextButton.styleFrom(
                    backgroundColor: spruce,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      vertical: 14,
                      horizontal: 16,
                    ),
                  )
                : null,
            onPressed: busy || _codeRequestDelay.active
                ? null
                : () => _requestOtp(email),
            icon: _isRequestingOtp
                ? _progress('verify-email-otp-request-loading')
                : Icon(
                    retry ? Icons.refresh_rounded : Icons.send_outlined,
                    size: 19,
                  ),
            label: Text(
              _isRequestingOtp
                  ? l.sending
                  : _codeRequestDelay.active
                  ? l.authRetryAfter(_codeRequestDelay.seconds)
                  : retry
                  ? l.resendMailCode
                  : l.sendVerificationCode,
              textAlign: TextAlign.center,
            ),
          ),
        ],
        if (_otpRequestFailure != null)
          _requestError(context)
        else if (!AppConfig.codeOnlyAlpha &&
            _otpRequestMessageVisible &&
            _otpConfirmationFailure == null)
          _buildInfoMessage(
            context,
            key: const Key('verify-email-otp-request-success'),
            icon: Icons.mark_email_read_outlined,
            message: _otpRequestSuccessMessage,
          ),
        const SizedBox(height: 12),
        _codeField(email, busy),
        if (_otpConfirmationFailure != null) ...[
          const SizedBox(height: 12),
          _buildErrorMessage(
            context,
            key: const Key('verify-email-otp-confirm-error'),
            message: _otpConfirmationFailure!.localized(l),
          ),
        ],
        const SizedBox(height: 19),
        AuthSubmit(
          buttonKey: const Key('verify-email-otp-confirm-button'),
          progressKey: const Key('verify-email-otp-confirm-loading'),
          busy: _isConfirmingOtp,
          busyLabel: l.authCheckingCode,
          onPressed: busy || !ready || _codeConfirmDelay.active
              ? null
              : () => _confirmOtp(email),
          label: _codeConfirmDelay.active
              ? l.authRetryAfter(_codeConfirmDelay.seconds)
              : l.confirmCode,
        ),
        const SizedBox(height: 6),
        if (AppConfig.codeOnlyAlpha)
          TextButton(
            key: const Key('verify-email-otp-request-button'),
            onPressed: busy || _codeRequestDelay.active
                ? null
                : () => _requestOtp(email),
            child: ActionCaption(
              label: _requestLabel,
              pending: l.sending,
              busy: _isRequestingOtp,
              progressKey: const Key('verify-email-otp-request-loading'),
            ),
          )
        else
          TextButton(
            key: const Key('verify-email-use-link-button'),
            onPressed: busy ? null : _leaveCodeEntry,
            child: Text(l.useVerificationLink, textAlign: TextAlign.center),
          ),
      ],
    );
  }

  // A single editable field keeps paste, accessibility, and leading zeroes intact.
  Widget _codeField(String email, bool busy) {
    final l = context.l10n;
    final scale = MediaQuery.textScalerOf(context).scale(26) / 26;
    return Semantics(
      label: l.verificationCodeLabel,
      child: TextField(
        key: const Key('verify-email-otp-field'),
        controller: _otpController,
        focusNode: _otpFocusNode,
        readOnly: busy,
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        style: TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w700,
          letterSpacing: scale > 1.3 ? 5 : 13,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: ink,
        ),
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        autofillHints: const [AutofillHints.oneTimeCode],
        enableSuggestions: false,
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
        maxLength: 6,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        onChanged: (_) => setState(() {
          _otpConfirmationFailure = null;
          _otpRequestFailure = null;
        }),
        onSubmitted: (_) => unawaited(_confirmOtp(email)),
        decoration: InputDecoration(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 16,
          ),
          hintText: '······',
          counterText: '',
          hintStyle: TextStyle(
            fontWeight: FontWeight.w800,
            color: const Color(0xff78988b),
            fontSize: 26,
            letterSpacing: scale > 1.3 ? 8 : 17,
          ),
        ),
      ),
    );
  }

  Widget _buildConfirmation(
    BuildContext context, {
    required AuthUser? currentUser,
    required bool isAuthenticated,
  }) {
    switch (_confirmationStatus) {
      case _ConfirmationStatus.loading:
        return _buildShell(
          context,
          pose: MiloPose.code,
          title: context.l10n.verifyingEmail,
          subtitle: context.l10n.verifyingEmailDescription,
          children: [_verificationPlaceholder('verify-email-confirm-loading')],
        );
      case _ConfirmationStatus.success:
        // A successful public link can belong to a different address.
        // Wait for the signed-in profile before declaring this email verified.
        if (isAuthenticated && currentUser?.emailVerified != true) {
          return _buildShell(
            context,
            pose: MiloPose.code,
            title: context.l10n.verifyingEmail,
            subtitle: context.l10n.verifyingEmailDescription,
            children: [_verificationPlaceholder('verify-email-sync-loading')],
          );
        }
        return _buildVerified(
          context,
          isAuthenticated: isAuthenticated,
          email:
              currentUser?.email ??
              (widget.token == null
                  ? widget.email?.trim().toLowerCase()
                  : null),
        );
      case _ConfirmationStatus.invalid:
        return _buildConfirmationError(
          context,
          title: context.l10n.verificationLinkUnavailable,
          message: AuthFailure.invalidEmailVerification().localized(
            context.l10n,
          ),
          isAuthenticated: isAuthenticated,
          retryable: false,
        );
      case _ConfirmationStatus.error:
        return _buildConfirmationError(
          context,
          title: context.l10n.couldNotVerifyEmail,
          message: (_confirmationFailure ?? AuthFailure.unexpected()).localized(
            context.l10n,
          ),
          isAuthenticated: isAuthenticated,
          retryable: _isUsableToken(widget.token ?? ''),
        );
      case _ConfirmationStatus.syncError:
        return _buildShell(
          context,
          pose: MiloPose.retry,
          title: context.l10n.refreshAccount,
          subtitle: context.l10n.verificationSyncError,
          children: [
            _buildInfoMessage(
              context,
              key: const Key('verify-email-sync-message'),
              icon: Icons.sync_problem_rounded,
              message: context.l10n.verificationSyncHint,
            ),
            const SizedBox(height: 24),
            AuthSubmit(
              buttonKey: const Key('verify-email-sync-retry-button'),
              onPressed: _isRefreshingStatus ? null : _retrySynchronization,
              label: context.l10n.refreshAccount,
              busyLabel: context.l10n.authCheckingStatus,
              busy: _isRefreshingStatus,
              progressKey: const Key('verify-email-sync-loading'),
            ),
            const SizedBox(height: 12),
            if (!_gated)
              TextButton(
                key: const Key('verify-email-sync-continue-button'),
                onPressed: () => _continue(isAuthenticated: isAuthenticated),
                child: Text(
                  isAuthenticated
                      ? context.l10n.continueToMealio
                      : context.l10n.goToLogin,
                ),
              ),
          ],
        );
      case _ConfirmationStatus.checkAccount:
        if (currentUser != null) {
          return _buildAccountNotice(context, currentUser);
        }
        return _buildMissingLink(context, isAuthenticated: isAuthenticated);
      case _ConfirmationStatus.idle:
        return _buildMissingLink(context, isAuthenticated: isAuthenticated);
    }
  }

  Widget _buildAccountNotice(BuildContext context, AuthUser user) {
    final l = context.l10n;
    return _buildShell(
      context,
      pose: MiloPose.retry,
      title: l.verificationAccountTitle,
      subtitle: user.emailVerified
          ? l.verificationAccountActive
          : l.verificationAccountPending,
      allowLogout: true,
      children: [
        _buildInfoMessage(
          context,
          key: const Key('verify-email-account-address'),
          icon: Icons.alternate_email_rounded,
          message: user.email,
        ),
        const SizedBox(height: 24),
        AuthSubmit(
          buttonKey: const Key('verify-email-account-return-button'),
          onPressed: user.emailVerified
              ? () => _continue(isAuthenticated: true)
              : () => context.go('/verify-email'),
          label: user.emailVerified
              ? l.continueToMealio
              : l.verificationAccountReturn,
        ),
      ],
    );
  }

  Widget _buildVerified(
    BuildContext context, {
    required bool isAuthenticated,
    String? email,
  }) {
    return _buildShell(
      context,
      pose: MiloPose.success,
      title: context.l10n.emailVerified,
      subtitle: isAuthenticated
          ? context.l10n.verifiedMemberDescription
          : context.l10n.emailVerifiedDescription,
      children: [
        if (email != null) ...[
          _buildInfoMessage(
            context,
            key: const Key('verify-email-verified-address'),
            icon: Icons.alternate_email_rounded,
            message: email,
          ),
          const SizedBox(height: 24),
        ],
        AuthSubmit(
          buttonKey: const Key('verify-email-success-continue-button'),
          onPressed: () => _continue(isAuthenticated: isAuthenticated),
          label: isAuthenticated
              ? context.l10n.continueToMealio
              : context.l10n.goToLogin,
        ),
      ],
    );
  }

  Widget _buildMissingLink(
    BuildContext context, {
    required bool isAuthenticated,
  }) {
    return _buildShell(
      context,
      pose: MiloPose.retry,
      title: context.l10n.verificationLinkUnavailable,
      subtitle: context.l10n.missingVerificationLink,
      children: [
        if (!isAuthenticated) _restartRegistration(context),
        FilledButton(
          key: const Key('verify-email-missing-continue-button'),
          onPressed: () => _continue(isAuthenticated: isAuthenticated),
          child: Text(
            isAuthenticated
                ? context.l10n.continueToMealio
                : context.l10n.goToLogin,
          ),
        ),
      ],
    );
  }

  Widget _restartRegistration(BuildContext context) => TextButton(
    key: const Key('verify-email-restart-registration'),
    onPressed: () => context.go('/register', extra: widget.email),
    child: Text(
      context.l10n.verificationStartAgain,
      textAlign: TextAlign.center,
    ),
  );

  Widget _buildConfirmationError(
    BuildContext context, {
    required String title,
    required String message,
    required bool isAuthenticated,
    required bool retryable,
  }) {
    return _buildShell(
      context,
      pose: MiloPose.retry,
      title: title,
      subtitle: message,
      children: [
        if (!retryable && !isAuthenticated) ...[
          Text(
            context.l10n.replaceExpiredLink,
            style: _muted,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          _restartRegistration(context),
        ],
        if (!retryable && isAuthenticated) ...[
          FilledButton(
            key: const Key('verify-email-expired-new-link'),
            onPressed: () => context.go('/verify-email'),
            child: Text(context.l10n.verifyEmail),
          ),
          const SizedBox(height: 12),
        ],
        if (retryable) ...[
          FilledButton(
            key: const Key('verify-email-confirm-retry-button'),
            onPressed: _linkConfirmDelay.active
                ? null
                : () {
                    if (_confirmationStatus != _ConfirmationStatus.error ||
                        _linkConfirmDelay.active) {
                      return;
                    }
                    final token = widget.token;
                    if (token == null || !_isUsableToken(token)) {
                      return;
                    }

                    setState(() {
                      _confirmationStatus = _ConfirmationStatus.loading;
                      _confirmationFailure = null;
                    });
                    unawaited(_confirmEmail(token));
                  },
            child: Text(
              _linkConfirmDelay.active
                  ? context.l10n.authRetryAfter(_linkConfirmDelay.seconds)
                  : context.l10n.tryAgain,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (retryable && isAuthenticated)
          TextButton(
            key: const Key('verify-email-other-method'),
            onPressed: () => context.go('/verify-email'),
            child: Text(
              context.l10n.verificationRestart,
              textAlign: TextAlign.center,
            ),
          ),
        if (!_gated)
          TextButton(
            key: const Key('verify-email-error-continue-button'),
            onPressed: () => _continue(isAuthenticated: isAuthenticated),
            child: Text(
              isAuthenticated
                  ? context.l10n.continueToMealio
                  : context.l10n.goToLogin,
            ),
          ),
      ],
    );
  }

  static const _muted = TextStyle(
    color: Color(0xff516c62),
    fontSize: 14,
    height: 1.42,
    letterSpacing: -.15,
  );
  Widget _buildInfoMessage(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String message,
  }) => _notice(key, icon, message, false);

  Widget _buildErrorMessage(
    BuildContext context, {
    required Key key,
    required String message,
  }) => _notice(key, Icons.error_outline_rounded, message, true);

  Widget _notice(Key key, IconData icon, String message, bool error) {
    final tone = error ? const Color(0xff92381f) : spruce;
    return Semantics(
      key: key,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: error ? const Color(0xffffefe4) : const Color(0xffedf6ec),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: tone),
            const SizedBox(width: 10),
            Expanded(
              child: Text(message, style: _muted.copyWith(color: tone)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildShell(
    BuildContext context, {
    required MiloPose pose,
    required String title,
    required String subtitle,
    required List<Widget> children,
    bool allowLogout = false,
  }) {
    final media = MediaQuery.of(context);
    final theme = tarelinoAuthTheme(context);
    // A profile refresh uses the same illustration as the code entry screen.
    final coding =
        pose == MiloPose.code &&
        _confirmationStatus == _ConfirmationStatus.idle &&
        _verificationMode == _VerificationMode.otp;
    if (_lastPose != null && _lastPose != pose) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.jumpTo(0);
        }
      });
    }
    _lastPose = pose;
    final celebrating = pose == MiloPose.success;
    final busy =
        _isResending ||
        _isRefreshingStatus ||
        _isRequestingOtp ||
        _isConfirmingOtp ||
        _confirmationStatus == _ConfirmationStatus.loading;
    final loggedIn =
        ref.read(authControllerProvider).asData?.value.isAuthenticated ?? false;
    final l = context.l10n;
    final hero =
        (media.size.height -
                media.viewPadding.vertical -
                (coding
                    ? 568
                    : celebrating
                    ? 440
                    : _gated
                    ? 548
                    : 480) -
                (_gated && coding
                    ? 48
                    : (loggedIn && !_gated && !celebrating ? 68 : 0)) -
                media.viewInsets.bottom * .44)
            .clamp(138.0, celebrating ? 342.0 : 304.0);
    final gap = media.size.width < 360 ? 18.0 : 26.0;
    final back = coding
        ? _leaveCodeEntry
        : () => _continue(isAuthenticated: loggedIn);
    return Theme(
      data: theme,
      child: PopScope(
        canPop: !coding && !busy && !_gated,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && coding && !busy) _leaveCodeEntry();
        },
        child: Scaffold(
          key: const Key('verify-email-screen'),
          backgroundColor: sheet,
          body: SingleChildScrollView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(end: hero),
                  curve: Curves.easeOutCubic,
                  duration: media.disableAnimations
                      ? Duration.zero
                      : const Duration(milliseconds: 260),
                  builder: (context, value, child) => TarelinoHeader(
                    height: value,
                    pose: pose,
                    backKey: const Key('verify-email-back-button'),
                    hideBack: celebrating || (_gated && !coding),
                    backLabel: coding
                        ? (AppConfig.codeOnlyAlpha
                              ? l.back
                              : l.useVerificationLink)
                        : loggedIn
                        ? l.continueToMealio
                        : l.backToLogin,
                    goBack: busy ? null : back,
                  ),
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
                            gap,
                            celebrating ? 12 : 5,
                            gap,
                            16,
                          ),
                          child: TweenAnimationBuilder<double>(
                            key: ValueKey(pose),
                            tween: Tween(
                              begin: media.disableAnimations ? 1.0 : 0.0,
                              end: 1.0,
                            ),
                            curve: Curves.easeOutCubic,
                            duration: media.disableAnimations
                                ? Duration.zero
                                : const Duration(milliseconds: 260),
                            builder: (context, value, child) =>
                                Transform.translate(
                                  offset: Offset(0, 8 * (1 - value)),
                                  child: Opacity(
                                    opacity: .55 + .45 * value,
                                    child: child,
                                  ),
                                ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (celebrating) ...[
                                  const Center(
                                    child: Icon(
                                      Icons.check_circle_rounded,
                                      color: spruce,
                                      size: 48,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                Semantics(
                                  header: true,
                                  liveRegion: true,
                                  child: Text(
                                    title,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.headlineMedium!
                                        .copyWith(
                                          color: ink,
                                          fontSize: media.size.width < 360
                                              ? 26
                                              : 29,
                                          height: 1.15,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -.95,
                                        ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  subtitle,
                                  textAlign: TextAlign.center,
                                  style: _muted.copyWith(fontSize: 16),
                                ),
                                const SizedBox(height: 22),
                                ...children,
                                if (_gated || allowLogout)
                                  TextButton.icon(
                                    key: const Key(
                                      'verify-email-logout-button',
                                    ),
                                    onPressed: _leaving
                                        ? null
                                        : () => _signOut(),
                                    icon: const Icon(
                                      Icons.logout_rounded,
                                      size: 20,
                                    ),
                                    label: Text(
                                      l.logout,
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                              ],
                            ),
                          ),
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
    );
  }
}
