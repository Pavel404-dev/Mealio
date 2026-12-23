import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../home/presentation/day_style.dart';
import 'starter_widgets.dart';

class CollectionSearch extends StatelessWidget {
  const CollectionSearch({
    super.key,
    required this.id,
    required this.controller,
    required this.focus,
    required this.hint,
    required this.onChanged,
  });
  final String id, hint;
  final TextEditingController controller;
  final FocusNode focus;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context) => TextField(
    key: Key(id),
    controller: controller,
    focusNode: focus,
    autocorrect: false,
    textInputAction: TextInputAction.search,
    style: dayType(16, weight: FontWeight.w500),
    onChanged: (_) => onChanged(),
    decoration: InputDecoration(
      hintText: hint,
      hintStyle: dayType(16, color: dayMuted, weight: FontWeight.w500),
      prefixIcon: const Icon(CupertinoIcons.search, color: dayLeaf),
      suffixIcon: controller.text.isEmpty
          ? null
          : IconButton(
              tooltip: MaterialLocalizations.of(context).clearButtonTooltip,
              icon: const Icon(CupertinoIcons.clear_circled_solid),
              onPressed: () {
                controller.clear();
                onChanged();
              },
            ),
      filled: true,
      fillColor: Colors.white,
      enabledBorder: _border(dayLine, 1),
      focusedBorder: _border(dayLeaf, 2),
    ),
  );

  OutlineInputBorder _border(Color color, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(20),
    borderSide: BorderSide(color: color, width: width),
  );
}

class CollectionFilter extends StatelessWidget {
  const CollectionFilter({
    super.key,
    required this.id,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String id, label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    identifier: id,
    button: true,
    selected: selected,
    child: InkWell(
      key: Key(id),
      borderRadius: BorderRadius.circular(30),
      onTap: onTap,
      child: AnimatedContainer(
        duration: starterMotion(context, 170),
        constraints: const BoxConstraints(
          minWidth: kMinInteractiveDimension,
          minHeight: kMinInteractiveDimension,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? dayLeaf : Colors.white,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: selected ? dayLeaf : dayLine),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            label,
            style: dayType(14, color: selected ? Colors.white : dayInk),
          ),
        ),
      ),
    ),
  );
}
