import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/localization/search_text.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../auth/presentation/milo_scene.dart';
import '../../recipes/data/recipe_repository.dart';
import '../../starter/domain/starter_recipe.dart';
import '../../starter/presentation/food_search.dart';
import '../../starter/presentation/starter_art.dart';
import '../../starter/presentation/starter_labels.dart';
import 'day_preferences.dart';
import 'day_shortcuts.dart';
import 'day_style.dart';

class DayAccount extends StatefulWidget {
  const DayAccount({
    super.key,
    required this.name,
    required this.email,
    required this.preferences,
    required this.onProfile,
    required this.onOpen,
    required this.onSearchIngredient,
    required this.onFavorites,
    required this.onCustomize,
    required this.onMotion,
    required this.onLogout,
  });

  final String name, email;
  final DayPreferences preferences;
  final VoidCallback onProfile, onFavorites, onMotion, onLogout, onCustomize;
  final ValueChanged<String> onOpen;
  final ValueChanged<String> onSearchIngredient;
  @override
  State<DayAccount> createState() => _DayAccountState();
}

class _DayAccountState extends State<DayAccount> {
  final _query = TextEditingController();
  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final tools = <DayShortcut, DayLink>{
      DayShortcut.recipes: DayLink(
        key: const Key('recipes-card'),
        icon: CupertinoIcons.book,
        label: l.recipes,
        onTap: () => widget.onOpen('/ideas/results'),
      ),
      DayShortcut.pantry: DayLink(
        key: const Key('pantry-card'),
        icon: Icons.kitchen_outlined,
        label: l.pantry,
        onTap: () => widget.onOpen('/pantry'),
      ),
      DayShortcut.shopping: DayLink(
        key: const Key('shopping-list-card'),
        icon: CupertinoIcons.bag,
        label: l.shoppingList,
        onTap: () => widget.onOpen('/shopping-list'),
      ),
      DayShortcut.favorites: DayLink(
        icon: CupertinoIcons.heart,
        label: l.dayFavorites,
        onTap: widget.onFavorites,
      ),
      DayShortcut.ideas: DayLink(
        icon: Icons.restaurant_rounded,
        label: l.starterTitle,
        onTap: () => widget.onOpen('/ideas'),
      ),
      DayShortcut.plans: DayLink(
        icon: CupertinoIcons.calendar,
        label: l.mealPlanSavedPlans,
        onTap: () => widget.onOpen('/meal-plan/saved'),
      ),
    };
    final input = _query.text.trim();
    final query = foldSearchText(input);
    final words = foodWords(query);
    final shortcuts = widget.preferences.shortcuts;
    final links = [
      DayLink(
        key: const Key('nutrition-setup-card'),
        identifier: 'nutrition-setup-card',
        icon: CupertinoIcons.slider_horizontal_3,
        label: l.nutritionSetup,
        onTap: () => widget.onOpen('/nutrition/setup'),
      ),
      for (final entry in tools.entries)
        if (query.isNotEmpty || !shortcuts.contains(entry.key)) entry.value,
      DayLink(
        icon: CupertinoIcons.person_crop_circle,
        label: widget.name.isEmpty ? l.dayProfile : widget.name,
        subtitle: widget.email,
        onTap: widget.onProfile,
      ),
      if (!MediaQuery.disableAnimationsOf(context))
        DayLink(
          icon: widget.preferences.paused
              ? CupertinoIcons.play_circle
              : CupertinoIcons.pause_circle,
          label: widget.preferences.paused ? l.dayPlayMotion : l.dayPauseMotion,
          onTap: widget.onMotion,
        ),
    ];
    final found = links
        .where((e) => foldSearchText(e.label).contains(query))
        .toList();
    final dishes = [
      if (query.length >= 2 && words.isNotEmpty)
        for (final recipe in StarterRecipe.values)
          if (matchesStarter(recipe, words))
            DayLink(
              key: Key('day-dish-${recipe.name}'),
              icon: Icons.restaurant_rounded,
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: SizedBox.square(
                  dimension: 48,
                  child: StarterArt.dish(recipe),
                ),
              ),
              label: recipe.title(l),
              subtitle: l.starterTime(recipe.minutes),
              onTap: () => widget.onOpen('/ideas/cook/${recipe.name}'),
            ),
    ];
    return Column(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Search(
          controller: _query,
          name: widget.name,
          paused: widget.preferences.paused,
          onChange: () => setState(() {}),
        ),
        if (query.isEmpty) ...[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l.dayShortcuts,
                style: dayType(19.5, weight: FontWeight.w700),
              ),
              TextButton(
                key: const Key('day-customize'),
                onPressed: widget.onCustomize,
                child: Text(l.dayCustomize, style: dayType(15, color: dayLeaf)),
              ),
            ],
          ),
          DayShortcuts(
            preferences: widget.preferences,
            onTap: (item) => tools[item]!.onTap(),
          ),
        ],
        if (found.isNotEmpty) DayGroup(children: found),
        if (words.isNotEmpty)
          DayGroup(
            children: [
              DayLink(
                key: const Key('day-find-product'),
                icon: CupertinoIcons.search,
                label: l.searchIngredients,
                subtitle: l.foodLogAddIngredient,
                onTap: () => widget.onSearchIngredient(input),
              ),
            ],
          ),
        if (dishes.isNotEmpty) ...[
          Text(l.recipes, style: dayType(19.5, weight: FontWeight.w700)),
          DayGroup(children: dishes),
        ],
        if (found.isEmpty && words.isEmpty)
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(l.dayNothingFound, style: dayType(16, color: dayMuted)),
          ),
        if (query.isEmpty)
          TextButton.icon(
            key: const Key('home-logout-button'),
            onPressed: widget.onLogout,
            icon: const Icon(Icons.logout_rounded, size: 19),
            label: Text(l.logout),
          ),
      ],
    );
  }
}

class _Search extends StatelessWidget {
  const _Search({
    required this.controller,
    required this.onChange,
    required this.paused,
    required this.name,
  });
  final TextEditingController controller;
  final VoidCallback onChange;
  final String name;
  final bool paused;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final first = name.split(' ').first;
    final short = first.isNotEmpty && first.characters.length <= 10;
    final compact = MediaQuery.textScalerOf(context).scale(14) > 19;
    return TarelinoPanel(
      dark: true,
      radius: 29,
      child: Column(
        children: [
          Stack(
            children: [
              Positioned(
                right: 0,
                top: 4,
                bottom: 0,
                width: MediaQuery.sizeOf(context).width.clamp(290, 460) * .46,
                child: TickerMode(
                  enabled: !paused && (ModalRoute.isCurrentOf(context) ?? true),
                  child: IgnorePointer(
                    ignoring: paused,
                    child: ExcludeSemantics(
                      excluding:
                          paused || MediaQuery.disableAnimationsOf(context),
                      child: const MiloScene(
                        pose: MiloPose.code,
                        top: 0,
                        showBackdrop: false,
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      alignment: Alignment.centerLeft,
                      constraints: const BoxConstraints(minHeight: 137),
                      padding: const EdgeInsets.fromLTRB(19, 15, 0, 15),
                      child: Text(
                        short && !compact ? l.dayAsk(first) : l.dayAskShort,
                        style: dayType(
                          compact ? 18 : 24,
                          color: Colors.white,
                          weight: FontWeight.w700,
                          height: 1.10,
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                ],
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 0, 13, 13),
            child: TextField(
              key: const Key('day-search'),
              controller: controller,
              onChanged: (_) => onChange(),
              autocorrect: false,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(CupertinoIcons.search),
                filled: true,
                fillColor: Colors.white,
                hintText: l.daySearch,
                suffixIcon: controller.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).deleteButtonTooltip,
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          controller.clear();
                          onChange();
                        },
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AvatarPicker extends StatelessWidget {
  const AvatarPicker({super.key, required this.selected, required this.email});
  final String selected, email;
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final labels = {
      'avo': l.itemAvocado,
      'milo': l.dayAvatarMilo,
      'egg': l.itemEggs,
      'berry': l.dayAvatarBerry,
      'blue': l.dayAvatarBlue,
      'orange': l.dayAvatarOrange,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: SelectableText(
            email,
            style: dayType(16, color: dayMuted),
            textAlign: TextAlign.center,
          ),
        ),
        Wrap(
          spacing: 13,
          runSpacing: 13,
          alignment: WrapAlignment.center,
          children: [
            for (final name in DayPreferences.avatars)
              Semantics(
                label: labels[name],
                selected: name == selected,
                button: true,
                child: InkWell(
                  key: Key('avatar-$name'),
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.of(context).pop(name),
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: name == selected ? dayLeaf : Colors.transparent,
                        width: 3,
                      ),
                    ),
                    padding: const EdgeInsets.all(3),
                    child: ClipOval(
                      child: Image.asset(
                        'assets/tarelino/avatar-$name.webp',
                        width: 80,
                        height: 80,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(l.dayThisDevice, style: dayType(14, color: dayMuted)),
      ],
    );
  }
}

final _savedTitle = FutureProvider.autoDispose
    .family<String, ({String id, int lifetime})>((ref, input) async {
      final r = await ref
          .watch(recipeRepositoryProvider)
          .getRecipe(recipeId: input.id, lifetime: input.lifetime);
      return r.title;
    }, retry: (_, _) => null);

class FavoriteList extends ConsumerStatefulWidget {
  const FavoriteList({
    super.key,
    required this.lifetime,
    required this.ids,
    required this.onRemove,
  });
  final int lifetime;
  final Set<String> ids;
  final Future<bool> Function(String) onRemove;
  @override
  ConsumerState<FavoriteList> createState() => _FavoriteListState();
}

class _FavoriteListState extends ConsumerState<FavoriteList> {
  late final _entries = widget.ids.toList().reversed.toList();
  bool _saving = false;
  Future<void> _remove(String value) async {
    if (_saving) return;
    setState(() => _saving = true);
    final saved = await widget.onRemove(value);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved) _entries.remove(value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    if (_entries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          l.dayNoFavorites,
          textAlign: TextAlign.center,
          style: dayType(16, color: dayMuted),
        ),
      );
    }
    return ListView.separated(
      shrinkWrap: true,
      itemCount: _entries.length,
      separatorBuilder: (_, _) => const Divider(color: dayLine, height: 1),
      itemBuilder: (context, index) {
        final key = _entries[index], id = key.substring(key.indexOf(':') + 1);
        final local = key.startsWith('idea:');
        final idea = local
            ? StarterRecipe.values.where((r) => r.name == id).firstOrNull
            : null;
        final name = local
            ? null
            : ref.watch(_savedTitle((id: id, lifetime: widget.lifetime)));
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: idea == null
              ? const Icon(CupertinoIcons.book, color: dayLeaf)
              : ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox.square(
                    dimension: 48,
                    child: StarterArt.dish(idea),
                  ),
                ),
          title: Text(
            idea?.title(l) ??
                name?.asData?.value ??
                (name?.isLoading == true
                    ? l.loadingContent
                    : l.recipeUnavailable),
            style: dayType(16),
          ),
          trailing: IconButton(
            tooltip: l.dayRemoveFav,
            onPressed: _saving ? null : () => _remove(key),
            icon: const Icon(
              CupertinoIcons.heart_fill,
              color: Color(0xffc44234),
            ),
          ),
          onTap: _saving || local && idea == null
              ? null
              : () => Navigator.of(context).pop(
                  local
                      ? '/ideas/cook/$id'
                      : '/recipes/${Uri.encodeComponent(id)}',
                ),
        );
      },
    );
  }
}
