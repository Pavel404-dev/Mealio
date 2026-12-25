import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:mealio/app/app.dart';
import 'package:mealio/app/router/app_router.dart';
import 'package:mealio/core/localization/locale_controller.dart';
import 'package:mealio/features/auth/data/auth_repository.dart';
import 'package:mealio/features/auth/domain/auth_failure.dart';
import 'package:mealio/features/auth/domain/auth_user.dart';
import 'package:mealio/features/auth/presentation/welcome_screen.dart';
import 'package:mealio/features/pantry/data/pantry_repository.dart';
import 'package:mealio/features/pantry/domain/pantry_failure.dart';
import 'package:mealio/features/pantry/domain/pantry_item.dart';
import 'package:mealio/l10n/generated/app_localizations.dart';

import '../../helpers/auth_test_fakes.dart';
import '../../helpers/locale_test_fakes.dart';

void main() {
  Future<ProviderContainer> pumpApp(
    WidgetTester tester, {
    MemoryLocaleStorage? storage,
    FakeAuthRepository? auth,
    _PantryRepository? pantry,
    bool settle = true,
  }) async {
    final container = ProviderContainer(
      overrides: [
        localeStorageProvider.overrideWithValue(
          storage ?? MemoryLocaleStorage(),
        ),
        authRepositoryProvider.overrideWithValue(auth ?? FakeAuthRepository()),
        // Model a returning visitor without relying on a secure storage timeout.
        showWelcomeProvider.overrideWith((ref) async => false),
        pantryRepositoryProvider.overrideWithValue(
          pantry ?? _PantryRepository(),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const MealioApp()),
    );
    if (settle) await tester.pumpAndSettle();
    return container;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> changeLocale(
    WidgetTester tester,
    ProviderContainer container,
    String code,
  ) async {
    await container
        .read(localeControllerProvider.notifier)
        .setLocale(Locale(code));
    await tester.pumpAndSettle();
  }

  void expectLanguageMenu(WidgetTester tester, String selectedCode) {
    const names = {
      'en': 'English',
      'ru': 'Русский',
      'uk': 'Українська',
      'sk': 'Slovenčina',
    };
    for (final entry in names.entries) {
      final option = find.byKey(Key('language-option-${entry.key}'));
      expect(option, findsOneWidget);
      expect(
        find.descendant(of: option, matching: find.text(entry.value)),
        findsOneWidget,
      );
      final item = tester.widget<Semantics>(option);
      expect(item.properties.button, isTrue);
      expect(item.properties.selected, entry.key == selectedCode);
    }
  }

  testWidgets(
    'picker moves into view and rapid taps only commit one language',
    (tester) async {
      final storage = MemoryLocaleStorage('en');
      await pumpApp(tester, storage: storage);
      final button = find.byKey(const Key('language-button'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(tester.getSize(button), const Size(76, 48));
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final title = find.byKey(const Key('language-sheet-title'));
      final opening = tester.getTopLeft(title);
      await tester.pumpAndSettle();
      expect(opening.dy, greaterThan(tester.getTopLeft(title).dy));

      final option = find.byKey(const Key('language-option-ru'));
      final point = tester.getCenter(option);
      await tester.tapAt(point);
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(storage.writes, ['ru']);
      expect(title, findsNothing);
      expect(
        find.descendant(of: button, matching: find.text('RU')),
        findsOneWidget,
      );
      await tap(tester, 'language-button');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      expect(storage.writes, ['ru']);
    },
  );

  testWidgets('a swipe dismisses language selection and restores form focus', (
    tester,
  ) async {
    final storage = MemoryLocaleStorage('ru');
    await pumpApp(tester, storage: storage);
    final email = find.byKey(const Key('login-email-field'));
    await tester.enterText(email, 'hello@sample.test');
    final focused = FocusManager.instance.primaryFocus;
    await tap(tester, 'language-button');
    expectLanguageMenu(tester, 'ru');
    final title = find.byKey(const Key('language-sheet-title'));
    await tester.fling(title, const Offset(0, 360), 1200);
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(storage.writes, isEmpty);
    expect(FocusManager.instance.primaryFocus, same(focused));
    await tap(tester, 'language-button');
    await tap(tester, 'language-option-sk');
    expect(FocusManager.instance.primaryFocus, same(focused));
    expect(find.text('hello@sample.test'), findsOneWidget);
    expect(storage.writes, ['sk']);
  });

  testWidgets(
    'language sheet works on a small screen with large text and reduced motion',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final platform = tester.binding.platformDispatcher;
      platform.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      platform.textScaleFactorTestValue = 1.6;
      addTearDown(platform.clearAccessibilityFeaturesTestValue);
      addTearDown(platform.clearTextScaleFactorTestValue);
      final storage = MemoryLocaleStorage('uk');
      await pumpApp(tester, storage: storage);
      expect(
        tester.getSize(find.byKey(const Key('language-button'))).width,
        lessThanOrEqualTo(78),
      );
      await tap(tester, 'language-button');
      expectLanguageMenu(tester, 'uk');
      final route = ModalRoute.of(
        tester.element(find.byKey(const Key('language-sheet-title'))),
      )!;
      expect(route.transitionDuration, Duration.zero);
      await tap(tester, 'language-option-sk');
      expect(storage.writes, ['sk']);
      expect(tester.takeException(), isNull);
    },
  );

  for (final code in ['en', 'ru', 'uk', 'sk']) {
    testWidgets(
      '$code system locale localizes login, validators and safe auth errors',
      (tester) async {
        tester.binding.platformDispatcher.localesTestValue = [
          Locale(code, 'XX'),
        ];
        addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
        final l10n = await AppLocalizations.delegate.load(Locale(code));
        final container = await pumpApp(
          tester,
          auth: FakeAuthRepository(
            loginHandler: ({required email, required password}) async =>
                throw const AuthFailure(
                  type: AuthFailureType.invalidCredentials,
                  message: 'synthetic-private',
                ),
          ),
        );
        final screen = tester.element(find.byKey(const Key('login-screen')));
        expect(Localizations.localeOf(screen).languageCode, code);
        expect(find.text(l10n.welcome), findsOneWidget);
        expect(find.bySemanticsIdentifier('login-email-field'), findsOneWidget);
        expect(
          find.bySemanticsIdentifier('login-password-field'),
          findsOneWidget,
        );
        expect(find.bySemanticsIdentifier('login-button'), findsOneWidget);
        await tap(tester, 'login-button');
        expect(find.text(l10n.emailRequired), findsOneWidget);
        expect(find.text(l10n.passwordRequired), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('login-email-field')),
          'test@example.com',
        );
        await tester.enterText(
          find.byKey(const Key('login-password-field')),
          'synthetic password',
        );
        await tap(tester, 'login-button');
        expect(find.text(l10n.authInvalidCredentials), findsOneWidget);
        expect(find.text('synthetic-private'), findsNothing);
        expect(container.read(appRouterProvider).state.uri.path, '/login');
      },
    );

    testWidgets(
      '$code localizes home, pantry empty state, add form and search error',
      (tester) async {
        final l10n = await AppLocalizations.delegate.load(Locale(code));
        final pantry = _PantryRepository();
        final container = await pumpApp(
          tester,
          storage: MemoryLocaleStorage(code),
          auth: FakeAuthRepository(restoreHandler: () async => testAuthUser),
          pantry: pantry,
        );
        expect(
          find.text(l10n.greetingNamed(testAuthUser.fullName!)),
          findsOneWidget,
        );
        expect(find.byTooltip(l10n.logout), findsOneWidget);
        expect(find.byTooltip(l10n.language), findsOneWidget);
        await tap(tester, 'pantry-card');
        expect(find.text(l10n.pantryEmpty), findsOneWidget);
        await tap(tester, 'pantry-add-button');
        expect(find.text(l10n.searchIngredients), findsOneWidget);
        expect(find.text(l10n.noIngredients), findsOneWidget);
        await tap(tester, 'add-pantry-submit-button');
        expect(find.text(l10n.quantityRequired), findsOneWidget);
        expect(find.text(l10n.selectIngredient), findsOneWidget);
        pantry.searchFailure = true;
        await tester.enterText(
          find.byKey(const Key('ingredient-search-field')),
          'oats',
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(find.text(l10n.pantrySearchError), findsOneWidget);
        pantry.searchFailure = false;
        pantry.ingredients = [_ingredient];
        await tap(tester, 'ingredient-search-retry-button');
        await tap(tester, 'ingredient-result-ingredient-1');
        expect(find.text('Server Oats'), findsWidgets);
        await tester.enterText(
          find.byKey(const Key('pantry-quantity-field')),
          '500,25',
        );
        await tap(tester, 'add-pantry-submit-button');
        expect(find.text(l10n.pantryCreateError), findsOneWidget);
        expect(pantry.lastQuantity, '500.25');

        expect(container.read(appRouterProvider).state.uri.path, '/pantry/add');
      },
    );

    testWidgets('$code localizes splash during session restoration', (
      tester,
    ) async {
      final pending = Completer<AuthUser?>();
      final l10n = await AppLocalizations.delegate.load(Locale(code));
      await pumpApp(
        tester,
        storage: MemoryLocaleStorage(code),
        auth: FakeAuthRepository(restoreHandler: () => pending.future),
        settle: false,
      );
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.splashTagline), findsOneWidget);
      pending.complete(null);
      await tester.pumpAndSettle();
    });

    testWidgets(
      '$code localizes pantry edit, interpolation, update and delete errors',
      (tester) async {
        final l10n = await AppLocalizations.delegate.load(Locale(code));
        final pantry = _PantryRepository()..items = [_item];
        await pumpApp(
          tester,
          storage: MemoryLocaleStorage(code),
          auth: FakeAuthRepository(restoreHandler: () async => testAuthUser),
          pantry: pantry,
        );
        await tap(tester, 'pantry-card');
        expect(
          find.text(
            l10n.quantityWithExpiry(
              code == 'en' ? '250.5' : '250,5',
              DateFormat.yMMMd(code).format(DateTime.utc(2026, 10, 1)),
            ),
          ),
          findsOneWidget,
        );
        expect(find.text('Server Oats'), findsOneWidget);
        await tap(tester, 'pantry-item-pantry-1');
        expect(find.text(l10n.editIngredient), findsOneWidget);
        await tap(tester, 'edit-pantry-save-button');
        expect(find.text(l10n.pantryUpdateError), findsOneWidget);
        await tap(tester, 'edit-pantry-delete-button');
        expect(
          find.text(l10n.deletePantryConfirmation('Server Oats')),
          findsOneWidget,
        );
        expect(find.text(l10n.cancel), findsOneWidget);
        await tap(tester, 'edit-pantry-delete-confirm-button');
        expect(find.text(l10n.pantryDeleteError), findsOneWidget);
        expect(find.text(l10n.pantryUpdateError), findsNothing);
      },
    );
  }

  testWidgets(
    'starter choices and visible pantry error survive locale changes',
    (tester) async {
      final pantry = _PantryRepository()..listFailure = true;
      final container = await pumpApp(
        tester,
        auth: FakeAuthRepository(restoreHandler: () async => testAuthUser),
        pantry: pantry,
      );
      await tap(tester, 'starter-card');
      await tap(tester, 'starter-eggs');
      await changeLocale(tester, container, 'uk');
      final uk = await AppLocalizations.delegate.load(const Locale('uk'));
      expect(find.text(uk.starterTitle), findsOneWidget);
      for (final id in ['starter-eggs', 'starter-remove-eggs']) {
        expect(
          find.descendant(
            of: find.byKey(Key(id)),
            matching: find.text(uk.itemEggs),
          ),
          findsOneWidget,
        );
      }
      // This legacy session is unverified. No profile has been loaded.
      expect(find.text(uk.reviewMatches), findsOneWidget);
      expect(find.text(uk.starterFind(1)), findsNothing);
      container.read(appRouterProvider).pop();
      await tester.pumpAndSettle();
      await tap(tester, 'pantry-card');
      expect(find.text(uk.pantryLoadError), findsOneWidget);
      await changeLocale(tester, container, 'sk');
      final sk = await AppLocalizations.delegate.load(const Locale('sk'));
      expect(find.text(sk.pantryLoadError), findsOneWidget);
      pantry.listFailure = false;
      await tap(tester, 'pantry-retry-button');
      expect(find.text(sk.pantryEmpty), findsOneWidget);
    },
  );

  testWidgets('unsupported system language falls back to checked English', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [
      const Locale('de', 'DE'),
    ];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    await pumpApp(tester);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(
      Localizations.localeOf(
        tester.element(find.byKey(const Key('login-screen'))),
      ),
      const Locale('en'),
    );
    await tap(tester, 'language-button');
    expectLanguageMenu(tester, 'en');
  });

  testWidgets('device Russian is checked, and choosing it saves an override', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [
      const Locale('ru', 'RU'),
    ];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    final storage = MemoryLocaleStorage();
    final container = await pumpApp(tester, storage: storage);
    expect(container.read(localeControllerProvider), isNull);
    await tap(tester, 'language-button');
    expectLanguageMenu(tester, 'ru');
    await tester.tap(find.byKey(const Key('language-option-ru')));
    await tester.pumpAndSettle();
    expect(storage.writes, ['ru']);
    expect(storage.value, 'ru');

    tester.binding.platformDispatcher.localesTestValue = [const Locale('uk')];
    await tester.pumpAndSettle();
    expect(find.text('С возвращением'), findsOneWidget);
    await tap(tester, 'language-button');
    expectLanguageMenu(tester, 'ru');
  });

  testWidgets('saved override is checked instead of the device language', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [const Locale('ru')];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    await pumpApp(tester, storage: MemoryLocaleStorage('sk'));
    expect(find.text('Vitajte späť'), findsOneWidget);
    await tap(tester, 'language-button');
    expectLanguageMenu(tester, 'sk');
  });

  testWidgets('system locale list chooses the first supported language', (
    tester,
  ) async {
    tester.binding.platformDispatcher.localesTestValue = [
      const Locale('de'),
      const Locale('uk', 'UA'),
      const Locale('ru'),
    ];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    await pumpApp(tester);
    expect(find.text('З поверненням'), findsOneWidget);
  });

  testWidgets(
    'login selector changes immediately and keeps fields and navigation',
    (tester) async {
      tester.binding.platformDispatcher.localesTestValue = [const Locale('sk')];
      addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
      final storage = MemoryLocaleStorage();
      final container = await pumpApp(tester, storage: storage);
      final router = container.read(appRouterProvider);
      await tester.enterText(
        find.byKey(const Key('login-email-field')),
        'invalid-email',
      );
      await tester.enterText(
        find.byKey(const Key('login-password-field')),
        '  synthetic password  ',
      );
      await tap(tester, 'login-button');
      await tap(tester, 'language-button');
      expectLanguageMenu(tester, 'sk');
      await tester.tap(find.byKey(const Key('language-option-ru')));
      await tester.pumpAndSettle();
      expect(find.text('С возвращением'), findsOneWidget);
      expect(find.text('Введите корректный email.'), findsOneWidget);
      expect(find.text('invalid-email'), findsOneWidget);
      final field = tester.widget<TextFormField>(
        find.byKey(const Key('login-password-field')),
      );
      expect(field.controller!.text, '  synthetic password  ');
      expect(container.read(appRouterProvider), same(router));
      expect(storage.value, 'ru');
      await tap(tester, 'language-button');
      expectLanguageMenu(tester, 'ru');
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      tester.binding.platformDispatcher.localesTestValue = [const Locale('uk')];
      await tester.pumpAndSettle();
      expect(find.text('С возвращением'), findsOneWidget);
      expect(find.text('Введите корректный email.'), findsOneWidget);
      expect(storage.value, 'ru');
      expect(field.controller!.text, '  synthetic password  ');
      expect(router.state.uri.path, '/login');
    },
  );

  testWidgets(
    'locale rebuild preserves router, back stack and registration form state',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final container = await pumpApp(tester);
      final router = container.read(appRouterProvider);
      await tap(tester, 'open-register-button');
      await tester.enterText(
        find.byKey(const Key('register-email-field')),
        'retained@example.com',
      );
      await tester.enterText(
        find.byKey(const Key('register-password-field')),
        ' short ',
      );
      await tap(tester, 'register-button');
      await changeLocale(tester, container, 'uk');
      expect(container.read(appRouterProvider), same(router));
      expect(router.state.uri.path, '/register');
      expect(router.canPop(), isTrue);
      expect(find.text('retained@example.com'), findsOneWidget);
      expect(
        find.text('Пароль має містити щонайменше 15 символів.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const Key('register-password-field')),
            )
            .controller!
            .text,
        ' short ',
      );
      await tap(tester, 'register-back-button');
      expect(router.state.uri.path, '/login');
      expect(find.text('З поверненням'), findsOneWidget);
    },
  );

  testWidgets(
    'write failure keeps selected language and reports a localized message',
    (tester) async {
      final storage = MemoryLocaleStorage()..failWrite = true;
      await pumpApp(tester, storage: storage);
      await tap(tester, 'language-button');
      await tester.tap(find.byKey(const Key('language-option-uk')));
      await tester.pumpAndSettle();
      final l10n = await AppLocalizations.delegate.load(const Locale('uk'));
      expect(find.text(l10n.welcome), findsOneWidget);
      expect(find.text(l10n.languageSaveFailed), findsOneWidget);
    },
  );

  testWidgets(
    'home selector persists through logout without changing auth state on switch',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final auth = FakeAuthRepository(restoreHandler: () async => testAuthUser);
      final storage = MemoryLocaleStorage();
      final container = await pumpApp(tester, storage: storage, auth: auth);
      final router = container.read(appRouterProvider);
      await tap(tester, 'language-button');
      await tester.tap(find.byKey(const Key('language-option-sk')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('pantry-card')),
        180,
      );
      expect(find.text('Zásoby'), findsOneWidget);
      expect(auth.restoreCalls, 1);
      expect(auth.logoutCalls, 0);
      expect(container.read(appRouterProvider), same(router));
      await tap(tester, 'home-logout-button');
      expect(find.text('Vitajte späť'), findsOneWidget);
      expect(storage.value, 'sk');
    },
  );

  testWidgets('pantry draft and delete dialog survive a locale change', (
    tester,
  ) async {
    final pantry = _PantryRepository()..items = [_item];
    final container = await pumpApp(
      tester,
      auth: FakeAuthRepository(restoreHandler: () async => testAuthUser),
      pantry: pantry,
    );
    final router = container.read(appRouterProvider);
    await tap(tester, 'pantry-card');
    await tap(tester, 'pantry-item-pantry-1');
    await tester.enterText(
      find.byKey(const Key('edit-pantry-quantity-field')),
      '123,45',
    );
    await tap(tester, 'edit-pantry-delete-button');
    await changeLocale(tester, container, 'ru');
    expect(find.text('Удалить Server Oats из запасов?'), findsOneWidget);
    await tap(tester, 'edit-pantry-delete-cancel-button');
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const Key('edit-pantry-quantity-field')),
          )
          .controller!
          .text,
      '123,45',
    );
    expect(
      find.text(DateFormat.yMMMd('ru').format(DateTime.utc(2026, 10, 1))),
      findsOneWidget,
    );
    expect(container.read(appRouterProvider), same(router));
    expect(router.state.uri.path, '/pantry/pantry-1/edit');
  });

  testWidgets(
    'verification success and OTP input retranslate without another request',
    (tester) async {
      final auth = FakeAuthRepository();
      final container = await pumpApp(tester, auth: auth);
      container
          .read(appRouterProvider)
          .go('/verify-email', extra: 'test@example.com');
      await tester.pumpAndSettle();
      await tap(tester, 'verify-email-use-code-button');
      await tap(tester, 'verify-email-otp-request-button');
      await tester.enterText(
        find.byKey(const Key('verify-email-otp-field')),
        '001234',
      );
      await changeLocale(tester, container, 'sk');
      expect(
        find.text(
          'O kód ste požiadali. Skontrolujte si doručenú poštu aj spam.',
        ),
        findsOneWidget,
      );
      expect(find.text('001234'), findsOneWidget);
      expect(auth.requestEmailVerificationOtpCalls, 1);
      await tap(tester, 'verify-email-otp-confirm-button');
      expect(auth.lastVerificationOtpCode, '001234');
      expect(find.text('E-mail bol overený'), findsOneWidget);
    },
  );

  testWidgets('password recovery success and reset failures retranslate', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = await pumpApp(tester);
    final router = container.read(appRouterProvider);
    await tap(tester, 'forgot-password-button');
    await tester.enterText(
      find.byKey(const Key('forgot-password-email-field')),
      'test@example.com',
    );
    await tap(tester, 'forgot-password-link-button');
    await changeLocale(tester, container, 'ru');
    final l10n = await AppLocalizations.delegate.load(const Locale('ru'));
    expect(find.text(l10n.resetInstructionsSent), findsOneWidget);
    router.go('/reset-password');
    await tester.pumpAndSettle();
    expect(find.text(l10n.authPasswordResetInvalid), findsOneWidget);
    router.go('/reset-password/code', extra: 'test@example.com');
    await tester.pumpAndSettle();
    await tap(tester, 'password-reset-otp-continue-button');
    expect(find.text(l10n.otpInvalidInput), findsOneWidget);
    await changeLocale(tester, container, 'uk');
    final uk = await AppLocalizations.delegate.load(const Locale('uk'));
    expect(find.text(uk.otpInvalidInput), findsOneWidget);
  });
}

final _ingredient = Ingredient(
  id: 'ingredient-1',
  name: 'Server Oats',
  category: null,
  createdAt: DateTime.utc(2026),
  nutritionValue: null,
);
final _item = PantryItem(
  id: 'pantry-1',
  userId: 'user-1',
  ingredientId: _ingredient.id,
  quantityG: 250.5,
  expiresAt: DateTime.utc(2026, 10, 1),
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  ingredient: _ingredient,
);

class _PantryRepository implements PantryRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  List<PantryItem> items = [];
  bool searchFailure = false;
  bool listFailure = false;
  List<Ingredient> ingredients = [];
  String? lastQuantity;

  @override
  Future<List<PantryItem>> getPantry() async {
    if (listFailure) throw PantryFailure.backend();
    return items;
  }

  @override
  Future<List<Ingredient>> searchIngredients({
    String? search,
    int offset = 0,
  }) async {
    if (searchFailure) throw PantryFailure.searchBackend();
    return ingredients;
  }

  @override
  Future<PantryItem> addPantryItem({
    required String ingredientId,
    required String quantityG,
    DateTime? expiresAt,
  }) async {
    lastQuantity = quantityG;
    throw PantryFailure.createBackend();
  }

  @override
  Future<PantryItem> updatePantryItem({
    required String pantryItemId,
    required String quantityG,
    DateTime? expiresAt,
  }) async => throw PantryFailure.updateBackend();

  @override
  Future<void> deletePantryItem({required String pantryItemId}) async =>
      throw PantryFailure.deleteBackend();
}
