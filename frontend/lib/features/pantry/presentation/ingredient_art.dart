import 'package:flutter/material.dart';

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

class IngredientCard extends StatelessWidget {
  const IngredientCard(this.item, {super.key, this.onClear});
  final Ingredient item;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
    decoration: dayPanel(color: dayMint),
    child: Row(
      children: [
        ExcludeSemantics(child: IngredientArt(item.name, size: 66)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.name, style: dayType(18, weight: FontWeight.w700)),
              if (item.category case final category?) ...[
                const SizedBox(height: 5),
                Text(
                  category,
                  style: dayType(14, color: dayMuted, weight: FontWeight.w500),
                ),
              ],
            ],
          ),
        ),
        if (onClear != null)
          IconButton(
            key: const Key('pantry-change-ingredient'),
            onPressed: onClear,
            tooltip: MaterialLocalizations.of(context).clearButtonTooltip,
            icon: const Icon(Icons.close_rounded, color: dayLeaf),
          ),
      ],
    ),
  );
}
