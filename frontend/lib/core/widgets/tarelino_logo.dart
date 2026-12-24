import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';

/// One decode size even while the header animates between 104 and 133 dp.
/// The lossless WebP has the original PNG's exact pixels. Some Android
/// decoders can read one format but reject the other at startup.
class TarelinoLogo extends StatelessWidget {
  const TarelinoLogo({super.key, required this.width});
  final double width;

  static const _decodeWidth = 133 * 4;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Tarelino',
    image: true,
    excludeSemantics: true,
    child: SizedBox(
      width: width,
      height: width * 580 / 2500,
      child: Image.asset(
        'assets/tarelino/logo.webp',
        cacheWidth: _decodeWidth,
        filterQuality: FilterQuality.high,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => Image.asset(
          'assets/tarelino/logo.png',
          cacheWidth: _decodeWidth,
          filterQuality: FilterQuality.high,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const FittedBox(
            child: Text(
              'tarelino',
              style: TextStyle(
                fontFamily: 'Onest',
                fontWeight: FontWeight.w800,
                color: AppColors.forest,
                height: 1,
                letterSpacing: -.5,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
