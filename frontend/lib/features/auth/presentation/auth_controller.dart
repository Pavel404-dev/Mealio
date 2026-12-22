import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/session_invalidation.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../data/auth_repository.dart';
import '../domain/auth_failure.dart';
import '../domain/auth_user.dart';

final authControllerProvider =
    AsyncNotifierProvider<AuthController, AuthSession>(AuthController.new);

class AuthSession {
  const AuthSession._({
    required this.user,
    required this.isLoginInProgress,
    required this.failure,
    this.canRetryRestore = false,
  });

  const AuthSession.authenticated(AuthUser user)
    : this._(user: user, isLoginInProgress: false, failure: null);

  const AuthSession.unauthenticated({
    bool isLoginInProgress = false,
    AuthFailure? failure,
    bool canRetryRestore = false,
  }) : this._(
         user: null,
         isLoginInProgress: isLoginInProgress,
         failure: failure,
         canRetryRestore: canRetryRestore,
       );

  final AuthUser? user;
  final bool isLoginInProgress;
  final bool canRetryRestore;
  final AuthFailure? failure;

  bool get isAuthenticated => user != null;
}

class AuthController extends AsyncNotifier<AuthSession> {
  int _operation = 0;

  bool _canPublish(int operation) => ref.mounted && operation == _operation;

  AuthSession _currentSession() => ref.mounted
      ? state.asData?.value ?? const AuthSession.unauthenticated()
      : const AuthSession.unauthenticated();

  @override
  Future<AuthSession> build() async {
    ref.watch(sessionInvalidationProvider);
    final operation = ++_operation;
    ref.onDispose(() => _operation++);
    return _restore(ref.watch(authRepositoryProvider), operation);
  }

  Future<AuthSession> _restore(AuthRepository repository, int operation) async {
    try {
      final user = await repository.restoreSession();
      if (!_canPublish(operation)) return _currentSession();
      return user == null
          ? const AuthSession.unauthenticated()
          : AuthSession.authenticated(user);
    } on SessionSuperseded {
      return _canPublish(operation)
          ? const AuthSession.unauthenticated()
          : _currentSession();
    } on AuthFailure catch (failure) {
      if (!_canPublish(operation)) return _currentSession();
      return AuthSession.unauthenticated(
        failure: failure,
        canRetryRestore:
            failure.type == AuthFailureType.connection ||
            failure.type == AuthFailureType.unexpected,
      );
    } catch (_) {
      if (!_canPublish(operation)) return _currentSession();
      return AuthSession.unauthenticated(
        failure: AuthFailure.unexpected(),
        canRetryRestore: true,
      );
    }
  }

  Future<void> retryRestore() async {
    final session = state.asData?.value;
    if (session == null ||
        !session.canRetryRestore ||
        session.isLoginInProgress) {
      return;
    }
    final operation = ++_operation;
    state = AsyncData(
      AuthSession.unauthenticated(
        isLoginInProgress: true,
        canRetryRestore: true,
        failure: session.failure,
      ),
    );
    final restored = await _restore(
      ref.read(authRepositoryProvider),
      operation,
    );
    if (_canPublish(operation)) state = AsyncData(restored);
  }

  Future<void> login({required String email, required String password}) =>
      _login(
        (repository) => repository.login(email: email, password: password),
      );

  Future<void> loginWithGoogle({required String idToken, String? password}) =>
      _login(
        (repository) =>
            repository.loginWithGoogle(idToken: idToken, password: password),
        reportToCaller: true,
      );

  Future<void> _login(
    Future<AuthUser> Function(AuthRepository) authenticate, {
    bool reportToCaller = false,
  }) async {
    final currentSession = state.asData?.value;
    if (currentSession?.isAuthenticated == true ||
        currentSession?.isLoginInProgress == true) {
      return;
    }

    final operation = ++_operation;
    final repository = ref.read(authRepositoryProvider);
    final lifetime = repository.sessionLifetime;
    state = const AsyncData(
      AuthSession.unauthenticated(isLoginInProgress: true),
    );
    try {
      final user = await authenticate(repository);
      if (_canPublish(operation)) {
        state = AsyncData(AuthSession.authenticated(user));
      }
    } on SessionSuperseded {
      // A newer lifecycle operation owns state publication.
      if (_canPublish(operation)) {
        state = const AsyncData(AuthSession.unauthenticated());
      }
    } catch (error) {
      if (!_canPublish(operation)) return;
      if (reportToCaller) {
        // Google may reject an exchange before replacing the stored session.
        state =
            currentSession != null &&
                currentSession.canRetryRestore &&
                repository.sessionLifetime == lifetime
            ? AsyncData(currentSession)
            : const AsyncData(AuthSession.unauthenticated());
        rethrow;
      }
      state = AsyncData(
        AuthSession.unauthenticated(
          failure: error is AuthFailure ? error : AuthFailure.unexpected(),
        ),
      );
    }
  }

  Future<AuthUser?> reloadCurrentUser() async {
    final owner = state.asData?.value.user;
    if (owner == null) return null;
    final operation = ++_operation;
    try {
      final user = await ref
          .read(authRepositoryProvider)
          .getCurrentUser(expectedUserId: owner.id);
      if (!_canPublish(operation)) return null;
      if (user.id != owner.id) throw AuthFailure.unexpected();
      state = AsyncData(AuthSession.authenticated(user));
      return user;
    } on SessionSuperseded {
      return null;
    } catch (_) {
      if (!_canPublish(operation)) return null;
      rethrow;
    }
  }

  /// The reset may finish after another link has replaced its form. Only the
  /// original session owns cleanup, even if the same account has signed in again.
  Future<void> completePasswordReset(
    Future<void> Function(AuthRepository repository) confirm,
  ) async {
    final session = _currentSession();
    final repository = ref.read(authRepositoryProvider);
    final lifetime = repository.sessionLifetime;
    await confirm(repository);

    // A failed restore can leave credentials on disk even without a loaded user.
    if (!session.isAuthenticated && session.failure == null) return;
    if (!ref.mounted ||
        !identical(repository, ref.read(authRepositoryProvider)) ||
        repository.sessionLifetime != lifetime) {
      return;
    }
    try {
      await logout();
    } catch (_) {
      // Local logout is published synchronously. A successful reset cannot be
      // retried just because best-effort session cleanup failed.
    }
  }

  Future<void> logout() async {
    ++_operation;
    // Publish local logout immediately. A delayed remote revoke owns no state.
    final logout = ref.read(authRepositoryProvider).logout();
    state = const AsyncData(AuthSession.unauthenticated());
    await logout;
  }
}
