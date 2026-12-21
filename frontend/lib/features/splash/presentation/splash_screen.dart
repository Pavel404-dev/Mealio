import 'package:flutter/material.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../auth/presentation/tarelino_header.dart';

/// The router owns how long this screen lives. Never hold a completed restore
/// for an animation or show the previous account's profile while it runs.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final available = media.size.height - media.viewPadding.vertical;
    final hero = (available - 435).clamp(138.0, 372.0);
    final compact = available < 660;
    final inset = media.size.width < 360 ? 16.0 : 24.0;
    final openness = ((hero - 135) / 80).clamp(0.0, 1.0);
    final theme = tarelinoAuthTheme(context);
    return Theme(
      data: theme,
      child: Scaffold(
        key: const Key('splash-screen'),
        backgroundColor: sheet,
        body: TickerMode(
          enabled: ModalRoute.isCurrentOf(context) ?? true,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 410),
            builder: (context, value, child) {
              // The common case needs only the wordmark. Start the native
              // character only for a restore that lasts beyond the first beat.
              final show = value > .42;
              final alpha = media.disableAnimations
                  ? (show ? 1.0 : 0.0)
                  : const Interval(
                      .42,
                      1,
                      curve: Curves.easeOutCubic,
                    ).transform(value);
              return SingleChildScrollView(
                child: Column(
                  children: [
                    SizedBox(
                      height: hero + media.padding.top,
                      child: Stack(
                        alignment: Alignment.topCenter,
                        children: [
                          if (alpha < 1)
                            Positioned(
                              top: media.padding.top + 5,
                              height: 48,
                              left: 99,
                              right: 99,
                              child: Center(
                                child: Image.asset(
                                  'assets/tarelino/logo.png',
                                  width: 104 + 29 * openness,
                                  filterQuality: FilterQuality.high,
                                  semanticLabel: 'Tarelino',
                                ),
                              ),
                            ),
                          if (show)
                            Positioned.fill(
                              child: Opacity(
                                opacity: alpha,
                                child: TarelinoHeader(
                                  height: hero,
                                  pose: MiloPose.wave,
                                  goBack: null,
                                  hideBack: true,
                                  showLanguage: false,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Opacity(opacity: alpha, child: child),
                  ],
                ),
              );
            },
            child: SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    inset,
                    compact ? 0 : 4,
                    inset,
                    20,
                  ),
                  child: Column(
                    children: [
                      Text(
                        context.l10n.splashTagline,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge!.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.75,
                          fontSize: 23,
                          height: 1.60,
                          color: ink,
                        ),
                      ),
                      SizedBox(height: compact ? 14 : 55),
                      ExcludeSemantics(
                        child: LoadingShimmer(
                          key: const Key('session-skeleton'),
                          child: _EntryShape(compact: compact),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EntryShape extends StatelessWidget {
  const _EntryShape({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    Widget block(double h, double r, [int alpha = 255]) => Container(
      height: h,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(r),
        color: Colors.white.withAlpha(alpha),
      ),
    );
    Widget field(double width) => Stack(
      alignment: Alignment.centerLeft,
      children: [
        block(60, 20, 123),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              SizedBox(width: 34, child: block(34, 12)),
              const SizedBox(width: 14),
              Expanded(
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: width,
                  child: block(14, 7),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field(.64),
        SizedBox(height: compact ? 12 : 16),
        field(.42),
        const SizedBox(height: 18),
        FractionallySizedBox(
          widthFactor: .37,
          alignment: Alignment.centerRight,
          child: block(13, 7),
        ),
        SizedBox(height: compact ? 27 : 31),
        block(60, 20),
        SizedBox(height: compact ? 21 : 27),
        FractionallySizedBox(widthFactor: .51, child: block(13, 7, 213)),
      ],
    );
  }
}
