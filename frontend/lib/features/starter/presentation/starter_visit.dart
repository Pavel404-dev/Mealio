import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/secure_storage_provider.dart';
import '../../auth/presentation/auth_controller.dart';

/// Only a per-account visit flag is persisted. A product selection lives on
/// the picker route, never in the pantry, credentials, or account preferences.
final starterVisitProvider = AsyncNotifierProvider<StarterVisit, bool>(
  StarterVisit.new,
);

class StarterVisit extends AsyncNotifier<bool> {
  String? _pendingKey;

  @override
  FutureOr<bool> build() {
    final owner = ref.watch(
      authControllerProvider.select((session) {
        final user = session.asData?.value.user;
        return user != null && user.emailVerified ? user.id : null;
      }),
    );
    _pendingKey = null;
    if (owner == null) return false;

    final storage = ref.watch(flutterSecureStorageProvider);
    final key = 'tarelino_starter_seen_v1_$owner';
    _pendingKey = key;
    // A broken platform store must never hold a signed-in user on splash.
    final result = Completer<bool>();
    final timer = Timer(
      const Duration(seconds: 1),
      () => result.complete(false),
    );
    ref.onDispose(timer.cancel);
    void finish(bool offer) {
      timer.cancel();
      if (!result.isCompleted) result.complete(offer);
    }

    unawaited(
      Future.sync(() => storage.read(key: key)).then(
        (value) => finish(value == null),
        onError: (Object _) => finish(false),
      ),
    );
    return result.future;
  }

  /// Browsing counts as a visit, but Back must still reopen the same picker.
  Future<void> remember() async {
    final key = _pendingKey;
    if (key == null || state.asData?.value != true) return;
    _pendingKey = null;
    try {
      await ref.read(flutterSecureStorageProvider).write(key: key, value: '1');
    } catch (_) {
      // The collection stays available from Home even without a saved flag.
    }
  }

  void dismiss() {
    unawaited(remember());
    state = const AsyncData(false);
  }
}
