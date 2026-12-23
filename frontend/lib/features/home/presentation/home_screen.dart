import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../core/localization/l10n.dart';
import '../../../core/localization/language_button.dart';
import '../../../core/storage/secure_storage_provider.dart';
import '../../auth/domain/auth_failure.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../../splash/presentation/splash_screen.dart';
import '../../starter/presentation/starter_picker.dart';
import '../../starter/presentation/starter_visit.dart';
import '../../starter/presentation/starter_widgets.dart';
import 'dashboard.dart';

class HomeLanding extends ConsumerWidget {
  const HomeLanding({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visit = ref.watch(starterVisitProvider);
    if (visit.isLoading) return const SplashScreen();
    if (visit.asData?.value == true) {
      return const StarterPicker(firstVisit: true);
    }
    return const HomeScreen();
  }
}

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(authControllerProvider.notifier).logout();
    } on AuthFailure catch (failure) {
      if (!context.mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Builder(
            builder: (context) => Text(failure.localized(context.l10n)),
          ),
        ),
      );
    } catch (_) {
      if (!context.mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Builder(
            builder: (context) => Text(context.l10n.unexpectedError),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).asData?.value.user;
    if (user != null && user.emailVerified) {
      final lifetime = ref.watch(secureStorageServiceProvider).sessionLifetime;
      return Dashboard(
        key: ValueKey((user.id, lifetime)),
        user: user,
        lifetime: lifetime,
        onLogout: () => _logout(context, ref),
      );
    }

    // Older servers can permit access before verification. Keep their explicit
    // verify action and avoid starting any automatic diary or nutrition reads.
    final fullName = user?.fullName?.trim();
    final greetingTarget = fullName != null && fullName.isNotEmpty
        ? fullName
        : user?.email;

    return Scaffold(
      key: const Key('home-screen'),
      backgroundColor: sheet,
      appBar: AppBar(
        backgroundColor: sheet,
        surfaceTintColor: sheet,
        title: Image.asset(
          'assets/tarelino/logo.png',
          semanticLabel: 'Tarelino',
          width: 116,
          filterQuality: FilterQuality.high,
        ),
        actions: [
          const LanguageButton(),
          IconButton(
            key: const Key('home-logout-button'),
            tooltip: context.l10n.logout,
            onPressed: () async {
              await _logout(context, ref);
            },
            icon: const Icon(Icons.logout_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Text(
              greetingTarget == null
                  ? context.l10n.greeting
                  : context.l10n.greetingNamed(greetingTarget),
              key: const Key('home-greeting'),
              style: starterType(26, weight: FontWeight.w800),
            ),
            if (user != null && !user.emailVerified) ...[
              const SizedBox(height: 4),
              ListTile(
                key: const Key('home-verify-email'),
                minTileHeight: 48,
                minVerticalPadding: 4,
                tileColor: const Color(0xffe6f4e9),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
                leading: const Icon(
                  Icons.mark_email_unread_outlined,
                  color: AppColors.forest,
                ),
                title: Text(
                  context.l10n.verifyEmail,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.forest,
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.forest,
                ),
                onTap: () => context.push('/verify-email'),
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 18),
            const StarterCard(),
            const SizedBox(height: 14),
            _FeatureCard(
              key: const Key('nutrition-setup-card'),
              title: context.l10n.nutritionSetup,
              description: context.l10n.nutritionEntryDescription,
              icon: Icons.tune_rounded,
              accentColor: AppColors.sage,
              onTap: () => context.push('/nutrition/setup'),
            ),
            const SizedBox(height: 14),
            _FeatureCard(
              key: const Key('pantry-card'),
              title: context.l10n.pantry,
              description: context.l10n.pantryDescription,
              icon: Icons.kitchen_outlined,
              accentColor: AppColors.sage,
              onTap: () => context.push('/pantry'),
            ),
            const SizedBox(height: 14),
            _FeatureCard(
              key: const Key('recipes-card'),
              title: context.l10n.recipes,
              description: context.l10n.recipesDescription,
              icon: Icons.menu_book_outlined,
              accentColor: AppColors.peach,
              onTap: () => context.push('/recipes'),
            ),
            const SizedBox(height: 14),
            Semantics(
              identifier: 'meal-plan-card',
              child: _FeatureCard(
                key: const Key('meal-plan-card'),
                title: context.l10n.mealPlan,
                description: context.l10n.mealPlanDescription,
                icon: Icons.calendar_month_outlined,
                accentColor: const Color(0xFFB7C9E2),
                onTap: () => context.push('/meal-plan'),
              ),
            ),
            const SizedBox(height: 14),
            _FeatureCard(
              key: const Key('shopping-list-card'),
              title: context.l10n.shoppingList,
              description: context.l10n.shoppingListDescription,
              icon: Icons.shopping_basket_outlined,
              accentColor: const Color(0xFFD8C4E8),
              onTap: () => context.push('/shopping-list'),
            ),
            const SizedBox(height: 14),
            _FeatureCard(
              key: const Key('food-log-card'),
              title: context.l10n.foodLog,
              description: context.l10n.foodLogDescription,
              icon: Icons.edit_note_outlined,
              accentColor: AppColors.sage,
              onTap: () => context.push('/food-log'),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
    required this.title,
    required this.description,
    required this.icon,
    required this.accentColor,
    required this.onTap,
    super.key,
  });

  final String title;
  final String description;
  final IconData icon;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AppColors.border),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              if (MediaQuery.sizeOf(context).width >
                  MediaQuery.textScalerOf(context).scale(14) * 18) ...[
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Icon(icon, color: AppColors.ink, size: 30),
                ),
                const SizedBox(width: 16),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: starterType(20)),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: starterType(
                        14,
                        weight: FontWeight.w500,
                        color: softInk,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}
