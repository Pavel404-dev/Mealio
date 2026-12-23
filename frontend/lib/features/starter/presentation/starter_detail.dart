import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/localization/language_button.dart';
import '../../auth/presentation/milo_scene.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../domain/starter_recipe.dart';
import 'cooking_timer.dart';
import 'recipe_heart.dart';
import 'starter_art.dart';
import 'starter_labels.dart';
import 'starter_widgets.dart';

class StarterDetail extends ConsumerStatefulWidget {
  const StarterDetail({super.key, required this.recipe});
  final StarterRecipe recipe;
  @override
  ConsumerState<StarterDetail> createState() => _StarterDetailState();
}

class _StarterDetailState extends ConsumerState<StarterDetail> {
  int _servings = 1;
  int _step = -1;
  final _clock = CookingTimer();

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  void _leaveCooking() {
    _clock.pause();
    setState(() => _step = -1);
  }

  void _back() {
    if (_step < 0) {
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/ideas');
      }
    } else if (_step == 0) {
      _leaveCooking();
    } else {
      setState(() => _step--);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final recipe = widget.recipe;
    final steps = recipe.steps(l);
    final shownStep = _step;
    final finished = _step == steps.length;
    final action = _step < 0
        ? l.starterCook
        : finished
        ? l.starterHome
        : _step == steps.length - 1
        ? l.starterFinish
        : l.starterNext;
    return PopScope(
      canPop: _step < 0 && context.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Theme(
        data: tarelinoAuthTheme(context),
        child: Scaffold(
          key: const Key('starter-detail'),
          backgroundColor: sheet,
          bottomNavigationBar: StarterBar(
            child: Semantics(
              identifier: 'cook-action',
              child: AuthSubmit(
                buttonKey: const Key('cook-action'),
                label: action,
                onPressed: () {
                  // Ignore a second tap before the next step has been laid out.
                  if (shownStep != _step) return;
                  if (finished) {
                    finishStarter(context, ref);
                  } else {
                    if (shownStep == steps.length - 1) _clock.reset();
                    setState(() => _step = shownStep + 1);
                  }
                },
              ),
            ),
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 580),
                child: AnimatedSwitcher(
                  duration: starterMotion(context, 275),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: _step < 0
                      ? _overview(context)
                      : _CookingStep(
                          key: const Key('guided-cooking'),
                          recipe: recipe,
                          step: _step,
                          servings: _servings,
                          back: _back,
                          close: _leaveCooking,
                          clock: _clock,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _overview(BuildContext context) {
    final l = context.l10n;
    final recipe = widget.recipe;
    final steps = recipe.steps(l);
    return SingleChildScrollView(
      key: PageStorageKey('overview-${recipe.name}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              Hero(
                tag: recipe,
                child: AspectRatio(
                  aspectRatio: 1.28,
                  child: StarterArt.dish(recipe),
                ),
              ),
              SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(17, 8, 17, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      StarterTopButton(
                        key: const Key('recipe-back'),
                        onPressed: _back,
                        icon: Icons.arrow_back_rounded,
                        label: l.back,
                      ),
                      const Spacer(),
                      RecipeHeart(
                        id: 'idea-heart',
                        reference: 'idea:${recipe.name}',
                      ),
                      const SizedBox(width: 8),
                      const LanguageButton(),
                    ],
                  ),
                ),
              ),
              const Positioned(
                left: 0,
                right: 0,
                bottom: -1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: sheet,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(32),
                    ),
                  ),
                  child: SizedBox(height: 30),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    recipe.title(l),
                    style: starterType(
                      30,
                      weight: FontWeight.w800,
                      height: 1.1,
                    ),
                  ),
                ),
                const SizedBox(height: 13),
                Wrap(
                  spacing: 16,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    CookTime(recipe),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        color: paleMint,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: const Key('fewer-portions'),
                            tooltip: l.starterLess,
                            onPressed: _servings == 1
                                ? null
                                : () => setState(
                                    () =>
                                        _servings = (_servings - 1).clamp(1, 6),
                                  ),
                            icon: const Icon(Icons.remove_rounded, size: 20),
                          ),
                          Flexible(
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                l.recipeServings(_servings),
                                style: starterType(15),
                              ),
                            ),
                          ),
                          Semantics(
                            identifier: 'more-portions',
                            child: IconButton(
                              key: const Key('more-portions'),
                              tooltip: l.starterMore,
                              onPressed: _servings == 6
                                  ? null
                                  : () => setState(
                                      () => _servings = (_servings + 1).clamp(
                                        1,
                                        6,
                                      ),
                                    ),
                              icon: const Icon(Icons.add_rounded, size: 20),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                Semantics(
                  header: true,
                  child: Text(l.recipeIngredients, style: starterType(21)),
                ),
                const SizedBox(height: 9),
                _Ingredients(recipe: recipe, servings: _servings),
                const SizedBox(height: 22),
                Semantics(
                  header: true,
                  child: Text(l.starterHow, style: starterType(21)),
                ),
                for (final (index, step) in steps.indexed)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          backgroundColor: paleMint,
                          radius: 15,
                          child: Text(
                            '${index + 1}',
                            style: starterType(14, color: spruce),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            step,
                            style: starterType(
                              16,
                              height: 1.45,
                              weight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Ingredients extends StatelessWidget {
  const _Ingredients({required this.recipe, required this.servings});
  final StarterRecipe recipe;
  final int servings;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      children: [
        for (final portion in recipe.ingredients)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: mintBorder)),
            ),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 40,
                  child: StarterArt.product(portion.product),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final name = Text(
                        portion.product.fullLabel(l),
                        style: starterType(16, weight: FontWeight.w500),
                      );
                      final quantity = Text(
                        portion.quantity(l, servings),
                        key: Key('amount-${portion.product.name}'),
                        style: starterType(16),
                      );
                      if (box.maxWidth <
                          MediaQuery.textScalerOf(context).scale(16) * 13.5) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [name, const SizedBox(height: 4), quantity],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: name),
                          const SizedBox(width: 12),
                          quantity,
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _CookingStep extends StatelessWidget {
  const _CookingStep({
    super.key,
    required this.recipe,
    required this.step,
    required this.servings,
    required this.back,
    required this.close,
    required this.clock,
  });
  final StarterRecipe recipe;
  final int step;
  final int servings;
  final VoidCallback back;
  final VoidCallback close;
  final CookingTimer clock;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final steps = recipe.steps(l);
    final finished = step == steps.length;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Row(
              children: [
                StarterTopButton(
                  key: const Key('step-back'),
                  onPressed: back,
                  icon: Icons.arrow_back_rounded,
                  label: l.back,
                ),
                const Spacer(),
                const LanguageButton(),
                const SizedBox(width: 8),
                StarterTopButton(
                  key: const Key('cook-close'),
                  onPressed: close,
                  icon: Icons.close_rounded,
                  label: MaterialLocalizations.of(context).closeButtonLabel,
                ),
              ],
            ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: starterMotion(context),
              layoutBuilder: (active, previous) => Stack(
                alignment: finished ? Alignment.center : Alignment.topCenter,
                children: [...previous, ?active],
              ),
              child: SingleChildScrollView(
                key: ValueKey(step),
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (finished) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(32),
                        child: const SizedBox(
                          height: 232,
                          child: MiloScene(pose: MiloPose.success, top: 0),
                        ),
                      ),
                      const SizedBox(height: 32),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          l.starterEnjoy,
                          textAlign: TextAlign.center,
                          style: starterType(
                            MediaQuery.textScalerOf(context).scale(32) > 46
                                ? 24
                                : 32,
                            weight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        recipe.title(l),
                        textAlign: TextAlign.center,
                        style: starterType(
                          18,
                          weight: FontWeight.w500,
                          color: softInk,
                        ),
                      ),
                    ] else ...[
                      Row(
                        children: [
                          ClipRRect(
                            key: const Key('step-dish'),
                            borderRadius: BorderRadius.circular(20),
                            child: SizedBox.square(
                              dimension: 68,
                              child: StarterArt.dish(recipe),
                            ),
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(recipe.title(l), style: starterType(18)),
                                const SizedBox(height: 6),
                                Text(
                                  l.recipeServings(servings),
                                  style: starterType(
                                    15,
                                    color: softInk,
                                    weight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 34),
                      Row(
                        children: [
                          for (int i = 0; i < steps.length; i++) ...[
                            if (i > 0) const SizedBox(width: 7),
                            Expanded(
                              child: Container(
                                height: 6,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(5),
                                  color: i <= step ? spruce : paleMint,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 24),
                      Semantics(
                        liveRegion: true,
                        header: true,
                        child: Text(
                          l.starterStep(step + 1, steps.length),
                          style: starterType(17, color: spruce),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        steps[step],
                        style: starterType(
                          23,
                          weight: FontWeight.w600,
                          height: 1.36,
                        ),
                      ),
                      const SizedBox(height: 24),
                      CookingTimerPanel(clock),
                      const SizedBox(height: 8),
                      ExpansionTile(
                        key: const Key('step-ingredients'),
                        tilePadding: EdgeInsets.zero,
                        expansionAnimationStyle: reduce
                            ? AnimationStyle.noAnimation
                            : null,
                        title: Text(
                          l.recipeIngredients,
                          style: starterType(17),
                        ),
                        children: [
                          _Ingredients(recipe: recipe, servings: servings),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
