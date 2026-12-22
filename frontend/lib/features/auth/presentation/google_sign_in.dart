import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../data/auth_repository.dart';
import '../data/google_credentials.dart';
import '../domain/auth_failure.dart';
import '../domain/google_sign_in_failure.dart';
import 'auth_controller.dart';
import 'retry_countdown.dart';

export '../domain/google_sign_in_failure.dart' show GoogleSignInIssue;

final googleClientIdProvider = FutureProvider.autoDispose<String?>(
  (ref) async {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        !AppConfig.codeOnlyAlpha) {
      return null;
    }
    try {
      return await ref.watch(authRepositoryProvider).googleClientId();
    } on GoogleSignInFailure {
      if (!ref.mounted) return null;
      // A user returning from network settings can retry even after backoff ends.
      final lifecycle = AppLifecycleListener(
        onResume: () {
          if (ref.mounted) ref.invalidateSelf();
        },
      );
      ref.onDispose(lifecycle.dispose);
      rethrow;
    }
  },
  retry: (count, error) {
    // Retry discovery only. Never open the picker or submit credentials here.
    if (error is! GoogleSignInFailure ||
        error.issue != GoogleSignInIssue.network ||
        count >= 3) {
      return null;
    }
    return Duration(seconds: 2 << count);
  },
);

final googleSignInEnabledProvider = Provider.autoDispose<bool>((ref) {
  return ref.watch(googleClientIdProvider).asData?.value != null;
});

final googleCredentialsProvider = Provider((ref) => const GoogleCredentials());

final googleSignInProvider =
    NotifierProvider.autoDispose<GoogleSignInController, GoogleSignInState>(
      GoogleSignInController.new,
    );

class GoogleSignInState {
  const GoogleSignInState({
    this.busy = false,
    this.failure,
    this.retryAfterSeconds,
    this.needsPassword = false,
  });

  final bool busy;
  final GoogleSignInIssue? failure;
  final int? retryAfterSeconds;
  final bool needsPassword;
}

class GoogleSignInController extends Notifier<GoogleSignInState> {
  int _operation = 0;
  final _retry = RetryCountdown();
  Timer? _expiry;
  GoogleCredentials? _picker;
  String? _pendingToken;
  int? _owner;

  @override
  GoogleSignInState build() {
    _retry.addListener(() {
      if (!ref.mounted) return;
      state = GoogleSignInState(
        failure: _retry.active ? GoogleSignInIssue.rateLimited : null,
        retryAfterSeconds: _retry.active ? _retry.seconds : null,
        needsPassword: _pendingToken != null,
      );
    });
    ref.onDispose(() {
      _reset();
      _retry.dispose();
    });
    return const GoogleSignInState();
  }

  void _reset() {
    _operation++;
    _pendingToken = null;
    _owner = null;
    _expiry?.cancel();
    unawaited(_picker?.cancel());
    _picker = null;
  }

  void cancel() {
    _reset();
    state = _retry.active
        ? GoogleSignInState(
            failure: GoogleSignInIssue.rateLimited,
            retryAfterSeconds: _retry.seconds,
          )
        : const GoogleSignInState();
  }

  void clearError() {
    if (!state.busy && !_retry.active) {
      state = GoogleSignInState(needsPassword: state.needsPassword);
    }
  }

  Future<void> start() => _run(null);

  Future<void> link(String password) => _run(password);

  bool _current(int operation) => ref.mounted && operation == _operation;

  Future<void> _run(String? password) async {
    final linking = password != null;
    if (state.busy || _retry.active || state.needsPassword != linking) return;
    final clientId = ref.read(googleClientIdProvider).asData?.value;
    if (clientId == null) {
      state = const GoogleSignInState(failure: GoogleSignInIssue.unavailable);
      return;
    }
    final session = ref.read(authControllerProvider).asData?.value;
    if (session == null ||
        session.isAuthenticated ||
        session.isLoginInProgress) {
      return;
    }
    final operation = ++_operation;
    final repository = ref.read(authRepositoryProvider);
    state = GoogleSignInState(busy: true, needsPassword: linking);
    final elapsed = Stopwatch()..start();
    String? token = _pendingToken;
    try {
      if (!linking) {
        _owner = repository.sessionLifetime;
        final nonce = await repository.googleChallenge();
        if (!_current(operation)) return;
        final picker = ref.read(googleCredentialsProvider);
        _picker = picker;
        token = await picker.pick(webClientId: clientId, nonce: nonce);
        if (!_current(operation)) return;
        _picker = null;
        if (token == null) {
          cancel();
          return;
        }
      }
      if (token == null || _owner != repository.sessionLifetime) {
        throw const SessionSuperseded();
      }
      await ref
          .read(authControllerProvider.notifier)
          .loginWithGoogle(idToken: token, password: password);
      if (_current(operation)) cancel();
    } on GoogleLinkRequired {
      if (!_current(operation)) return;
      final remaining = const Duration(minutes: 5) - elapsed.elapsed;
      if (remaining <= Duration.zero || token == null || linking) {
        _fail(GoogleSignInIssue.expired);
        return;
      }
      _pendingToken = token;
      _expiry = Timer(remaining, () {
        if (!state.busy) {
          _fail(GoogleSignInIssue.expired);
        } else {
          _pendingToken = null;
        }
      });
      state = const GoogleSignInState(needsPassword: true);
    } on SessionSuperseded {
      if (_current(operation)) cancel();
    } on GoogleSignInFailure catch (failure) {
      if (!_current(operation)) return;
      if (failure.issue == GoogleSignInIssue.rateLimited) {
        _retry.start(failure.retryAfterSeconds ?? 60);
      } else {
        _fail(failure.issue);
      }
    } on AuthFailure catch (failure) {
      if (_current(operation)) {
        _fail(
          failure.type == AuthFailureType.connection
              ? GoogleSignInIssue.network
              : GoogleSignInIssue.unexpected,
        );
      }
    } catch (_) {
      if (_current(operation)) _fail(GoogleSignInIssue.unexpected);
    }
  }

  void _fail(GoogleSignInIssue issue) {
    if (issue != GoogleSignInIssue.wrongPassword || _pendingToken == null) {
      _reset();
    }
    state = GoogleSignInState(
      failure: issue,
      needsPassword: _pendingToken != null,
    );
  }
}
