import 'package:flutter/material.dart';

import '../../auth/presentation/milo_scene.dart';
import '../../home/presentation/day_style.dart';

class MiloPanel extends StatelessWidget {
  const MiloPanel({
    super.key,
    required this.paused,
    required this.label,
    required this.children,
  });
  final bool paused;
  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final big = MediaQuery.textScalerOf(context).scale(14) > 19;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: dayPanel(radius: 29).copyWith(
        gradient: const LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [Color(0xff0d392e), Color(0xff155340), Color(0xff659c64)],
        ),
      ),
      constraints: const BoxConstraints(minHeight: 151),
      child: Stack(
        children: [
          if (!big)
            Positioned(
              right: 0,
              bottom: 0,
              width: MediaQuery.sizeOf(context).width.clamp(285, 390) * .40,
              height: 153,
              child: TickerMode(
                enabled: !paused && (ModalRoute.isCurrentOf(context) ?? true),
                child: IgnorePointer(
                  ignoring: paused,
                  child: ExcludeSemantics(
                    excluding:
                        paused || MediaQuery.disableAnimationsOf(context),
                    child: const MiloScene(
                      pose: MiloPose.welcome,
                      top: 0,
                      showBackdrop: false,
                    ),
                  ),
                ),
              ),
            ),
          FractionallySizedBox(
            widthFactor: big ? 1 : .62,
            child: Padding(
              padding: EdgeInsets.fromLTRB(17, 17, big ? 17 : 0, 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    children: [
                      const Icon(
                        Icons.auto_awesome_rounded,
                        color: dayLime,
                        size: 18,
                      ),
                      Text(label, style: dayType(14, color: dayLime)),
                    ],
                  ),
                  const SizedBox(height: 7),
                  ...children,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
