import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../domain/starter_recipe.dart';
import 'starter_art.dart';
import 'starter_visit.dart';

const softInk = Color(0xff48655a);
const mintBorder = Color(0xffdce9e2);
const paleMint = Color(0xffe6f5eb);

Duration starterMotion(BuildContext context, [int ms = 220]) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: ms);

TextStyle starterType(
  double size, {
  Color color = ink,
  FontWeight weight = FontWeight.w700,
  double height = 1.18,
}) => TextStyle(
  fontFamily: 'Onest',
  fontFamilyFallback: const ['OnestCyr', 'OnestExt'],
  fontWeight: weight,
  fontSize: size,
  height: height,
  color: color,
  letterSpacing: size >= 25 ? -1.05 : -.24,
);

void finishStarter(BuildContext context, WidgetRef ref) {
  ref.read(starterVisitProvider.notifier).dismiss();
  context.go('/home');
}

class StarterTopButton extends StatelessWidget {
  const StarterTopButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.label,
  });
  final VoidCallback onPressed;
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    icon: Icon(icon, size: 22, color: ink),
    style: IconButton.styleFrom(
      fixedSize: const Size.square(48),
      minimumSize: const Size.square(48),
      backgroundColor: const Color(0xfafffffc),
      side: const BorderSide(color: Color(0x14093f34)),
    ),
  );
}

class StarterBar extends StatelessWidget {
  const StarterBar({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      color: sheet,
      border: Border(top: BorderSide(color: Color(0x0f103e33))),
      boxShadow: [
        BoxShadow(
          color: Color(0x0c134831),
          blurRadius: 18,
          offset: Offset(0, -6),
        ),
      ],
    ),
    child: SafeArea(
      top: false,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
            child: child,
          ),
        ),
      ),
    ),
  );
}

class CookTime extends StatelessWidget {
  const CookTime(this.recipe, {super.key});
  final StarterRecipe recipe;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.schedule_rounded, size: 17, color: softInk),
      const SizedBox(width: 5),
      Text(
        context.l10n.starterTime(recipe.minutes),
        style: starterType(14, color: softInk, weight: FontWeight.w600),
      ),
    ],
  );
}

/// Entry from Home and from an empty recipe library. A meal selected in a
/// diary editor must come from the server, never from this local collection.
class StarterCard extends StatelessWidget {
  const StarterCard({super.key});
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Semantics(
      identifier: 'starter-card',
      button: true,
      child: PressFeedback(
        child: Material(
          borderRadius: BorderRadius.circular(26),
          clipBehavior: Clip.antiAlias,
          color: paleMint,
          child: Ink(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xffeaf8cf), Color(0xffb0efda)],
              ),
            ),
            child: InkWell(
              key: const Key('starter-card'),
              onTap: () => context.push('/ideas'),
              child: LayoutBuilder(
                builder: (context, box) {
                  final showPhoto =
                      box.maxWidth >=
                      96 + MediaQuery.textScalerOf(context).scale(14) * 11;
                  return Stack(
                    children: [
                      if (showPhoto)
                        Positioned(
                          top: 0,
                          bottom: 0,
                          right: -20,
                          width: 124,
                          child: OverflowBox(
                            maxHeight: 124,
                            minHeight: 124,
                            child: SizedBox.square(
                              dimension: 124,
                              child: ClipOval(
                                child: StarterArt.dish(StarterRecipe.toast),
                              ),
                            ),
                          ),
                        ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          19,
                          20,
                          showPhoto ? 116 : 19,
                          20,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l.starterTitle,
                              style: starterType(22, weight: FontWeight.w800),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              l.starterCard,
                              style: starterType(
                                14,
                                weight: FontWeight.w500,
                                height: 1.32,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
