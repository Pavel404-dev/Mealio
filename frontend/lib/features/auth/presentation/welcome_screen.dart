import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/storage/secure_storage_provider.dart';
import 'auth_controller.dart';
import 'tarelino_header.dart';

const _welcomeSeenKey = 'tarelino_welcome_seen';

final showWelcomeProvider = FutureProvider<bool>((ref) async {
  // Check this optional preference only on a signed-out cold start. A
  // restored session must not wait for, or start a read of, onboarding state.
  final initial = await ref.read(authControllerProvider.future);
  if (!ref.mounted || initial.isAuthenticated || initial.failure != null) {
    return false;
  }
  final result = Completer<bool>();
  final timeout = Timer(const Duration(seconds: 2), () {
    if (!result.isCompleted) result.complete(false);
  });
  ref.onDispose(timeout.cancel);
  void finish(bool show) {
    timeout.cancel();
    if (!result.isCompleted) result.complete(show);
  }

  final storage = ref.read(flutterSecureStorageProvider);
  unawaited(
    Future.sync(() => storage.read(key: _welcomeSeenKey)).then(
      (value) => finish(value == null),
      onError: (Object _) => finish(false),
    ),
  );
  return result.future;
});

class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  Future<void> _remember(WidgetRef ref) async {
    try {
      await ref
          .read(flutterSecureStorageProvider)
          .write(key: _welcomeSeenKey, value: '1');
    } catch (_) {
      // This optional preference must never block either entry point.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = tarelinoAuthTheme(context);
    final m = MediaQuery.of(context);
    final compact = m.size.height < 670;
    final hero = (m.size.height - m.viewPadding.vertical - 335).clamp(
      170.0,
      448.0,
    );
    final titleStyle = theme.textTheme.headlineLarge!.copyWith(
      color: ink,
      fontWeight: FontWeight.w800,
      fontSize: m.size.width < 370 ? 30 : 34,
      height: 1.10,
      letterSpacing: -1.35,
    );
    void open(String route) {
      unawaited(_remember(ref));
      context.push(route);
    }

    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: sheet,
        key: const Key('welcome-screen'),
        body: SingleChildScrollView(
          child: Column(
            children: [
              TarelinoHeader(
                height: hero,
                pose: MiloPose.welcome,
                goBack: null,
                hideBack: true,
              ),
              SafeArea(
                top: false,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 490),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(22, compact ? 0 : 9, 22, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          header: true,
                          child: Text.rich(
                            TextSpan(
                              text: '${l.welcomeFirst}\n',
                              children: [
                                TextSpan(
                                  text: l.welcomeSecond,
                                  style: titleStyle.copyWith(color: spruce),
                                ),
                              ],
                            ),
                            textAlign: TextAlign.center,
                            style: titleStyle,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(
                            l.welcomeIntro,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyLarge!.copyWith(
                              color: const Color(0xff49695c),
                              height: 1.42,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        SizedBox(height: compact ? 22 : 32),
                        Semantics(
                          identifier: 'welcome-register-button',
                          child: AuthSubmit(
                            buttonKey: const Key('welcome-register-button'),
                            label: l.createAccount,
                            onPressed: () => open('/register'),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Semantics(
                          identifier: 'welcome-login-button',
                          child: TextButton(
                            key: const Key('welcome-login-button'),
                            onPressed: () => open('/login'),
                            child: Text(
                              l.verificationExistingLogin,
                              textAlign: TextAlign.center,
                            ),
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
    );
  }
}
