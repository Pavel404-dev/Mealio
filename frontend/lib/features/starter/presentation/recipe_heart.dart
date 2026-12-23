import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../home/presentation/day_preferences.dart';
import '../../home/presentation/day_style.dart';
import 'starter_widgets.dart';

class RecipeHeart extends ConsumerWidget {
  const RecipeHeart({super.key, required this.reference, required this.id});
  final String reference, id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final verified = ref.watch(
      authControllerProvider.select(
        (session) => session.asData?.value.user?.emailVerified == true,
      ),
    );
    if (!verified) return const SizedBox.shrink();
    final favorite = ref.watch(
      dayPreferencesProvider.select((p) => p.favorites.contains(reference)),
    );
    final l = context.l10n;
    return Semantics(
      identifier: id,
      toggled: favorite,
      child: IconButton.filled(
        key: Key(id),
        tooltip: favorite ? l.dayRemoveFav : l.dayAddFav,
        onPressed: () => changeDayPreferences(
          context,
          ref,
          (p) => p.change(toggle: reference),
        ),
        style: IconButton.styleFrom(
          minimumSize: const Size.square(48),
          backgroundColor: const Color(0xfafdfdf7),
        ),
        icon: AnimatedSwitcher(
          duration: starterMotion(context),
          transitionBuilder: (child, a) =>
              ScaleTransition(scale: a, child: child),
          child: Icon(
            favorite ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
            key: ValueKey(favorite),
            size: 23,
            color: favorite ? const Color(0xffc44234) : dayInk,
          ),
        ),
      ),
    );
  }
}
