import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/app/theme/app_theme.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/presentation/forgot_password_screen.dart';
import 'package:mealio/features/auth/presentation/password_reset_otp_screen.dart';
import 'package:mealio/features/auth/presentation/reset_password_screen.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

import '../../../helpers/auth_test_fakes.dart';

void main() {
  testWidgets(
    'Recovery remains reachable with a 320px screen, 130% text, a keyboard and a long address',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.physicalSize = const Size(320, 640);
      view.viewInsets = const FakeViewPadding(bottom: 290);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const email = 'long.address.narrow.phone.for.recovery@example.com';
      final repo = FakeAuthRepository();

      Future<void> reach(String id) async {
        final item = find.byKey(Key(id));
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        final target = id.endsWith('-field')
            ? find.descendant(of: item, matching: find.byType(EditableText))
            : item;
        expect(
          target.hitTestable(),
          findsOneWidget,
          reason: '$id at ${tester.getRect(target)}',
        );
        expect(tester.getBottomLeft(item).dy, lessThanOrEqualTo(350.1));
        expect(tester.takeException(), isNull);
      }

      Future<void> mount(Widget screen, String lang) async {
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [authRepositoryProvider.overrideWithValue(repo)],
            child: MaterialApp(
              locale: Locale(lang),
              theme: AppTheme.light,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: screen,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      for (final lang in ['ru', 'uk', 'en', 'sk']) {
        await mount(const ForgotPasswordScreen(initialEmail: email), lang);
        await reach('forgot-password-email-field');
        await reach('forgot-password-submit-button');
        await reach('forgot-password-link-button');
        await mount(const PasswordResetOtpScreen(email: email), lang);
        expect(find.bySemanticsLabel(email), findsOneWidget);
        expect(find.text(email.split('@').first), findsOneWidget);
        expect(find.text('@example.com'), findsOneWidget);
        await reach('password-reset-otp-code-field');
        expect(
          find.byKey(const Key('password-reset-otp-password-field')),
          findsNothing,
        );
        await reach('password-reset-otp-resend-button');
        await tester.enterText(
          find.byKey(const Key('password-reset-otp-code-field')),
          '001234',
        );
        await reach('password-reset-otp-continue-button');
        await tester.tap(
          find.byKey(const Key('password-reset-otp-continue-button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('password-reset-otp-code-field')),
          findsNothing,
        );
        final step = Scrollable.of(
          tester.element(
            find.byKey(const Key('password-reset-otp-submit-button')),
          ),
        );
        expect(
          step.position.pixels,
          0,
          reason:
              'The new step starts at the top even after scrolling to Continue',
        );
        await reach('password-reset-otp-password-field');
        await reach('password-reset-otp-confirm-password-field');
        await reach('password-reset-otp-submit-button');
        await tester.tap(
          find.byKey(const Key('password-reset-otp-submit-button')),
        );
        await tester.pumpAndSettle();
        await reach('password-reset-otp-back-button');
        await tester.tap(
          find.byKey(const Key('password-reset-otp-back-button')),
        );
        await tester.pumpAndSettle();
        await reach('password-reset-otp-code-field');
        await reach('password-reset-otp-resend-button');
        await mount(
          const ResetPasswordScreen(token: 'synthetic-recovery-trial'),
          lang,
        );
        await reach('reset-password-field');
        await reach('reset-password-confirm-field');
        await reach('reset-password-submit-button');
      }
      expect(repo.requestPasswordResetCalls, 0);
      expect(repo.requestPasswordResetOtpCalls, 0);
      expect(repo.confirmPasswordResetOtpCalls, 0);
      expect(repo.confirmPasswordResetCalls, 0);
    },
  );
}
