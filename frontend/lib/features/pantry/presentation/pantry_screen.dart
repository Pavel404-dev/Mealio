import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/content_skeleton.dart';
import '../../home/presentation/collection_page.dart';
import '../../home/presentation/day_preferences.dart';
import '../../home/presentation/day_style.dart';
import '../../starter/presentation/milo_panel.dart';
import '../../starter/presentation/starter_widgets.dart';
import '../domain/pantry_failure.dart';
import 'pantry_inventory.dart';
import 'pantry_providers.dart';

class PantryScreen extends ConsumerStatefulWidget {
  const PantryScreen({super.key});
  @override
  ConsumerState<PantryScreen> createState() => _PantryScreenState();
}

class _PantryScreenState extends ConsumerState<PantryScreen> {
  int _revision = 0;

  Future<void> _add() async {
    FocusScope.of(context).unfocus();
    final added = await context.push<bool>('/pantry/add');
    // A previous search or expiry filter could hide the new item.
    if (added == true && mounted) setState(() => _revision++);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final pantry = ref.watch(pantryItemsProvider);
    return Scaffold(
      key: const Key('pantry-screen'),
      backgroundColor: dayPaper,
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 650),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(onAdd: _add),
                Expanded(
                  child: pantry.when(
                    loading: () => const ContentSkeleton(
                      SkeletonLayout.pantry,
                      key: Key('pantry-loading-indicator'),
                    ),
                    error: (error, stackTrace) {
                      final failure = error is PantryFailure
                          ? error
                          : PantryFailure.unexpected();
                      return SingleChildScrollView(
                        key: const Key('pantry-error-state'),
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          children: [
                            const Icon(
                              Icons.cloud_off_rounded,
                              size: 52,
                              color: dayMuted,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              failure.localized(l, PantryOperation.list),
                              key: const Key('pantry-error-message'),
                              style: dayType(17),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 20),
                            FilledButton(
                              key: const Key('pantry-retry-button'),
                              onPressed: () =>
                                  ref.invalidate(pantryItemsProvider),
                              child: Text(l.retry),
                            ),
                          ],
                        ),
                      );
                    },
                    data: (items) => items.isEmpty
                        ? _Empty(onAdd: _add)
                        : PantryInventory(
                            key: ValueKey(_revision),
                            items: items,
                            hero: const _Welcome(),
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

class _Header extends StatelessWidget {
  const _Header({required this.onAdd});
  final VoidCallback onAdd;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(13, 8, 13, 12),
      child: Row(
        children: [
          StarterTopButton(
            key: const Key('pantry-back'),
            label: MaterialLocalizations.of(context).backButtonTooltip,
            icon: Icons.arrow_back_rounded,
            onPressed: () {
              if (Navigator.canPop(context)) {
                Navigator.of(context).maybePop();
              } else {
                GoRouter.maybeOf(context)?.go('/home');
              }
            },
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Semantics(
              header: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  l.pantry,
                  style: dayType(28, weight: FontWeight.w800),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          StarterTopButton(
            key: const Key('pantry-shopping'),
            label: l.shoppingList,
            icon: Icons.shopping_bag_outlined,
            onPressed: () {
              FocusScope.of(context).unfocus();
              context.push('/shopping-list');
            },
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            key: const Key('pantry-add-button'),
            tooltip: l.addIngredient,
            onPressed: onAdd,
            style: IconButton.styleFrom(
              backgroundColor: dayLeaf,
              foregroundColor: Colors.white,
              minimumSize: const Size.square(48),
            ),
            icon: const Icon(Icons.add_rounded, size: 27),
          ),
        ],
      ),
    );
  }
}

class _Welcome extends ConsumerWidget {
  const _Welcome({this.onAdd});
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final paused = ref.watch(dayPreferencesProvider.select((p) => p.paused));
    return MiloPanel(
      paused: paused,
      label: l.dayAvatarMilo,
      children: [
        Text(
          onAdd == null ? l.stockQuestion : l.stockEmptyHelp,
          style: dayType(22, color: Colors.white, weight: FontWeight.w700),
        ),
        if (onAdd == null) ...[
          const SizedBox(height: 4),
          Text(
            l.stockHint,
            style: dayType(
              14,
              color: const Color(0xffe6f4e3),
              weight: FontWeight.w500,
            ),
          ),
        ],
        const SizedBox(height: 10),
        FilledButton(
          key: Key(onAdd == null ? 'pantry-cook-button' : 'pantry-start'),
          style: FilledButton.styleFrom(
            foregroundColor: dayInk,
            backgroundColor: dayLime,
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          onPressed: onAdd ?? () => context.push('/pantry/recipes'),
          child: Text(
            onAdd == null ? l.stockSee : l.addIngredient,
            style: dayType(15, weight: FontWeight.w700),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SingleChildScrollView(
      key: const Key('pantry-empty-state'),
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Welcome(onAdd: onAdd),
          const SizedBox(height: 18),
          CollectionEmpty(
            art: DayShortcut.pantry,
            title: l.pantryEmpty,
            body: l.pantryEmptyDescription,
            action: TextButton(
              key: const Key('pantry-cook-button'),
              onPressed: () => context.push('/pantry/recipes'),
              child: Text(
                l.cookFromPantry,
                style: dayType(16, color: dayLeaf),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
