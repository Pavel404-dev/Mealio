import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/tarelino_motion.dart';
import '../../../core/widgets/tarelino_panel.dart';
import '../../home/presentation/day_style.dart';
import '../../starter/presentation/starter_art.dart';
import '../domain/pantry_item.dart';
import 'pantry_catalog.dart';

class IngredientArt extends StatelessWidget {
  const IngredientArt(this.name, {super.key, required this.size});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final art = productArtFor(name);
    return SizedBox.square(
      dimension: size,
      child: art != null
          ? StarterArt.product(art)
          : Padding(
              padding: const EdgeInsets.all(5),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xfffff7dd),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 3),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x161a5435),
                      blurRadius: 7,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Center(
                  child: name.isEmpty
                      ? const Icon(Icons.kitchen_outlined, color: dayLeaf)
                      : FittedBox(
                          child: Text(
                            name.characters.first.toUpperCase(),
                            style: dayType(24, color: dayLeaf),
                          ),
                        ),
                ),
              ),
            ),
    );
  }
}

/// Give the label and its action priority over the decorative thumbnail.
class IngredientRow extends StatelessWidget {
  const IngredientRow({
    super.key,
    required this.name,
    required this.description,
    this.trailing,
  });

  final String name;
  final Widget description;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final action = trailing == null ? 0.0 : kMinInteractiveDimension;
      final label = MediaQuery.textScalerOf(context).scale(16) * 6;
      final size = (box.maxWidth - action - label - gap).clamp(0.0, 60.0);
      return Row(
        children: [
          if (size >= 36) ...[
            ExcludeSemantics(child: IngredientArt(name, size: size)),
            const SizedBox(width: gap),
          ],
          Expanded(child: description),
          ?trailing,
        ],
      );
    },
  );
}

class IngredientCard extends StatelessWidget {
  const IngredientCard(this.item, {super.key, this.onClear});
  final Ingredient item;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => Arrive(
    key: ValueKey(item.id),
    offset: const Offset(0, 7),
    child: TarelinoPanel(
      radius: 23,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        child: IngredientRow(
          name: item.displayName(context.l10n),
          description: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.displayName(context.l10n),
                style: dayType(18, weight: FontWeight.w700),
              ),
              if (item.description(context.l10n) case final category?) ...[
                const SizedBox(height: 5),
                Text(
                  category,
                  style: dayType(14, color: dayMuted, weight: FontWeight.w500),
                ),
              ],
            ],
          ),
          trailing: onClear == null
              ? null
              : IconButton(
                  key: const Key('pantry-change-ingredient'),
                  onPressed: onClear,
                  tooltip: MaterialLocalizations.of(context).clearButtonTooltip,
                  icon: const Icon(Icons.close_rounded, color: dayLeaf),
                ),
        ),
      ),
    ),
  );
}

/// Keep search results identical in the diary and the pantry. A missing
/// nutrition value can disable logging without hiding a pantry item.
class IngredientChoice extends StatelessWidget {
  const IngredientChoice({
    super.key,
    required this.id,
    required this.ingredient,
    required this.onTap,
    this.reason,
    this.selected = false,
  });
  final String id;
  final Ingredient ingredient;
  final VoidCallback? onTap;
  final String? reason;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final secondary = reason ?? ingredient.description(context.l10n);
    final large = MediaQuery.textScalerOf(context).scale(16) > 23;
    return PressFeedback(
      enabled: onTap != null,
      depth: .019,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            key: Key(id),
            onTap: onTap,
            enabled: onTap != null,
            contentPadding: EdgeInsets.symmetric(
              horizontal: large ? 13 : 10,
              vertical: 2,
            ),
            horizontalTitleGap: 12,
            leading: large
                ? null
                : ExcludeSemantics(
                    child: IngredientArt(
                      ingredient.displayName(context.l10n),
                      size: 46,
                    ),
                  ),
            title: Text(
              ingredient.displayName(context.l10n),
              style: dayType(16, color: onTap == null ? dayMuted : dayInk),
            ),
            subtitle: secondary == null
                ? null
                : Text(
                    secondary,
                    style: dayType(
                      13,
                      color: dayMuted,
                      weight: FontWeight.w500,
                      height: 1.36,
                    ),
                  ),
            trailing: selected
                ? const Icon(Icons.check_circle_rounded, color: dayLeaf)
                : onTap == null
                ? null
                : const CircleAvatar(
                    radius: 15,
                    backgroundColor: dayMint,
                    child: Icon(Icons.add_rounded, size: 19, color: dayLeaf),
                  ),
          ),
        ),
      ),
    );
  }
}
