import 'package:flutter/material.dart';

import '../../home/presentation/day_style.dart';

class FoodPreferenceNotice extends StatelessWidget {
  const FoodPreferenceNotice({
    super.key,
    required this.message,
    this.title,
    this.messageKey,
    this.actions = const [],
  });

  final String message;
  final String? title;
  final Key? messageKey;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xfffff5df),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline,
                    size: 20,
                    color: Color(0xff795119),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (title case final heading?) ...[
                          Text(
                            heading,
                            style: dayType(16, weight: FontWeight.w700),
                          ),
                          const SizedBox(height: 5),
                        ],
                        Text(
                          message,
                          key: messageKey,
                          style: dayType(
                            15,
                            height: 1.35,
                            weight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (actions.isNotEmpty) Wrap(spacing: 6, children: actions),
            ],
          ),
        ),
      ),
    );
  }
}
