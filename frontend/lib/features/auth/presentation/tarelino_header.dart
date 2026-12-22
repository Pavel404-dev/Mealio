import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/localization/l10n.dart';
import '../../../core/widgets/loading_motion.dart';
import '../../../core/localization/language_button.dart';
import 'milo_scene.dart';

export 'milo_scene.dart' show MiloPose;

const ink = Color(0xff093f34);
const spruce = Color(0xff00684e);
const sheet = Color(0xfffffefa);

ThemeData tarelinoAuthTheme(BuildContext context) {
  final base = Theme.of(context);
  OutlineInputBorder border(Color color, [double size = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: BorderSide(color: color, width: size),
      );
  const text = TextStyle(
    fontFamily: 'Onest',
    fontFamilyFallback: ['OnestCyr', 'OnestExt'],
    color: ink,
    letterSpacing: -0.3,
  );
  const inactive = Color(0xff536d64);
  Widget feedback(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) {
    return PressFeedback(
      enabled: !states.contains(WidgetState.disabled),
      child: child ?? const SizedBox.shrink(),
    );
  }

  return base.copyWith(
    textTheme: base.textTheme.apply(
      fontFamily: 'Onest',
      fontFamilyFallback: ['OnestCyr', 'OnestExt'],
      bodyColor: ink,
      displayColor: ink,
    ),
    iconTheme: const IconThemeData(size: 23, color: ink),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: ink, iconSize: 22),
    ),
    colorScheme: base.colorScheme.copyWith(primary: spruce, onSurface: ink),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xfff0f6f3),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      prefixIconConstraints: const BoxConstraints(minWidth: 53, minHeight: 48),
      suffixIconConstraints: const BoxConstraints(minWidth: 54, minHeight: 48),
      prefixIconColor: const Color(0xff547168),
      hintStyle: text.copyWith(
        color: const Color(0xff647970),
        fontSize: 15.5,
        fontWeight: FontWeight.w400,
      ),
      suffixIconColor: inactive,
      labelStyle: text.copyWith(
        color: inactive,
        fontSize: 16,
        fontWeight: FontWeight.w500,
      ),
      floatingLabelStyle: text.copyWith(
        color: spruce,
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
      helperStyle: text.copyWith(color: inactive, fontSize: 13, height: 1.35),
      errorMaxLines: 4,
      helperMaxLines: 3,
      errorStyle: text.copyWith(
        fontSize: 13,
        height: 1.4,
        color: base.colorScheme.error,
      ),
      border: border(const Color(0xffe4efea)),
      enabledBorder: border(const Color(0xffe4efea)),
      focusedBorder: border(spruce, 1.7),
      errorBorder: border(base.colorScheme.error),
      focusedErrorBorder: border(base.colorScheme.error, 1.7),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundBuilder: feedback,
        foregroundColor: spruce,
        minimumSize: const Size.fromHeight(54),
        side: const BorderSide(color: Color(0xffc6dcd0), width: 1.3),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        textStyle: text.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(19)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundBuilder: feedback,
        foregroundColor: spruce,
        disabledForegroundColor: inactive,
        minimumSize: const Size(48, 48),
        textStyle: text.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        backgroundColor: spruce,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(19)),
        textStyle: text.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    ),
  );
}

class AuthFieldLabel extends StatelessWidget {
  const AuthFieldLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: Theme.of(context).textTheme.labelLarge!.copyWith(
      fontSize: 14.5,
      height: 1.3,
      fontWeight: FontWeight.w600,
      letterSpacing: -.24,
      color: ink,
    ),
  );
}

/// A short tap must be visible even when down and up fall within one frame.
class PressFeedback extends StatefulWidget {
  const PressFeedback({
    super.key,
    required this.child,
    this.enabled = true,
    this.back = false,
  });
  final Widget child;
  final bool back;
  final bool enabled;
  @override
  State<PressFeedback> createState() => _PressFeedbackState();
}

class _PressFeedbackState extends State<PressFeedback>
    with SingleTickerProviderStateMixin {
  late final _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 84),
    reverseDuration: const Duration(milliseconds: 235),
  );
  bool _held = false;
  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _down(PointerDownEvent event) {
    if (!widget.enabled || MediaQuery.disableAnimationsOf(context)) return;
    _held = true;
    _press.forward().then((_) {
      if (mounted && !_held) _press.reverse();
    });
  }

  void _up(PointerEvent event) {
    _held = false;
    if (_press.isCompleted) _press.reverse();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerUp: _up,
    onPointerCancel: _up,
    child: AnimatedBuilder(
      animation: _press,
      builder: (context, child) {
        final f = _press.status == AnimationStatus.reverse
            ? 1 - Curves.easeOutBack.transform(1 - _press.value)
            : _press.value;
        return Transform.translate(
          offset: Offset(widget.back ? -3 * f : 0, widget.back ? 0 : 1.6 * f),
          child: Transform.scale(
            scale: 1 - (widget.back ? .105 : .037) * f,
            child: child,
          ),
        );
      },
      child: widget.child,
    ),
  );
}

class AuthSubmit extends StatelessWidget {
  const AuthSubmit({
    super.key,
    required this.label,
    required this.buttonKey,
    required this.onPressed,
    this.busy = false,
    this.progressKey,
    this.busyLabel,
  });
  final String label;
  final Key buttonKey;
  final VoidCallback? onPressed;
  final bool busy;
  final Key? progressKey;
  final String? busyLabel;

  @override
  Widget build(BuildContext context) {
    final active = busy || onPressed != null;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 200);
    final radius = BorderRadius.circular(20);
    final color = active ? Colors.white : const Color(0xff536960);
    return PressFeedback(
      enabled: onPressed != null && !busy,
      child: AnimatedContainer(
        duration: duration,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: active
                ? const [
                    Color(0xff0a8668),
                    Color(0xff00684f),
                    Color(0xff005240),
                  ]
                : const [
                    Color(0xffe6ece8),
                    Color(0xffe6ece8),
                    Color(0xffe6ece8),
                  ],
          ),
          boxShadow: !active
              ? const []
              : const [
                  BoxShadow(
                    color: Color(0x33007356),
                    blurRadius: 19,
                    spreadRadius: -5,
                    offset: Offset(0, 9),
                  ),
                  BoxShadow(color: Color(0x99004d39), offset: Offset(0, 2)),
                ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (busy)
              Positioned.fill(
                child: ClipRRect(
                  borderRadius: radius,
                  child: const ActionGleam(),
                ),
              ),
            FilledButton(
              key: buttonKey,
              onPressed: busy || onPressed == null
                  ? null
                  : () {
                      if (!reduce) HapticFeedback.lightImpact();
                      onPressed!();
                    },
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: radius),
                padding: const EdgeInsets.symmetric(
                  horizontal: 17,
                  vertical: 15,
                ),
                backgroundColor: Colors.transparent,
                disabledBackgroundColor: Colors.transparent,
                disabledForegroundColor: color,
                elevation: 0,
                shadowColor: Colors.transparent,
                minimumSize: const Size.fromHeight(60),
              ),
              child: busyLabel == null && !busy
                  ? Text(label, textAlign: TextAlign.center)
                  : ActionCaption(
                      progressKey: progressKey,
                      busy: busy,
                      label: label,
                      pending: busyLabel ?? context.l10n.loadingContent,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

InputDecoration authEmailDecoration(
  BuildContext context,
  FocusNode focus, {
  Widget? suffixIcon,
}) {
  final l = context.l10n;
  return InputDecoration(
    labelText: l.registrationEmail,
    hintText: l.emailHint,
    prefixIcon: AuthIcon(Icons.mail_outline_rounded, focus),
    suffixIcon: suffixIcon,
  );
}

class AuthIcon extends StatelessWidget {
  const AuthIcon(this.icon, this.focus, {super.key});
  final IconData icon;
  final FocusNode focus;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: focus,
    builder: (context, _) {
      final active = focus.hasFocus;
      return Padding(
        padding: const EdgeInsetsDirectional.only(
          start: 12,
          end: 11,
          top: 6,
          bottom: 6,
        ),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 215),
          curve: Curves.easeOutCubic,
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(active ? 18 : 12),
            color: active ? const Color(0xffc7f69a) : Colors.white,
          ),
          child: Icon(icon, color: active ? ink : spruce, size: 20),
        ),
      );
    },
  );
}

class PasswordEye extends StatelessWidget {
  const PasswordEye(this.hidden, {super.key});
  final bool hidden;
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 175),
    transitionBuilder: (child, t) => ScaleTransition(
      scale: CurvedAnimation(parent: t, curve: Curves.easeOutBack),
      child: child,
    ),
    child: Icon(
      hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
      key: ValueKey(hidden),
    ),
  );
}

class _Shoulders extends CustomClipper<Path> {
  const _Shoulders();
  @override
  Path getClip(Size size) {
    final w = size.width, h = size.height;
    final r = 23.0 + 11 * ((h - 160) / 72).clamp(0, 1);
    return Path()
      ..moveTo(0, 0)
      ..lineTo(w, 0)
      ..lineTo(w, h)
      ..quadraticBezierTo(w, h - r, w - r, h - r)
      ..lineTo(r, h - r)
      ..quadraticBezierTo(0, h - r, 0, h)
      ..close();
  }

  @override
  bool shouldReclip(_Shoulders oldClipper) => false;
}

class TarelinoHeader extends StatelessWidget {
  const TarelinoHeader({
    required this.height,
    required this.pose,
    this.backLabel,
    this.backKey = const Key('register-back-button'),
    this.hideBack = false,
    this.showLanguage = true,
    required this.goBack,
    super.key,
  });
  final double height;
  final MiloPose pose;
  final String? backLabel;
  final Key backKey;
  final bool hideBack;
  final bool showLanguage;
  final VoidCallback? goBack;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final openness = ((height - 135) / 80).clamp(0.0, 1.0);
    final reduce = MediaQuery.disableAnimationsOf(context);
    return SizedBox(
      height: height + top,
      child: Stack(
        children: [
          Positioned.fill(
            child: ClipPath(
              clipper: const _Shoulders(),
              child: MiloScene(pose: pose, top: top + 31 + 16 * openness),
            ),
          ),
          Positioned(
            top: top + 5,
            left: 17,
            right: 17,
            child: Row(
              children: [
                SizedBox(
                  width: 76,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: hideBack
                        ? null
                        : PressFeedback(
                            enabled: goBack != null,
                            back: true,
                            child: Material(
                              color: const Color(0xdfffffff),
                              shape: const CircleBorder(
                                side: BorderSide(color: Color(0x18093f34)),
                              ),
                              child: IconButton(
                                key: backKey,
                                tooltip: backLabel ?? context.l10n.backToLogin,
                                onPressed: goBack == null
                                    ? null
                                    : () {
                                        if (!reduce) {
                                          HapticFeedback.selectionClick();
                                        }
                                        goBack!();
                                      },
                                constraints: const BoxConstraints.tightFor(
                                  width: 48,
                                  height: 48,
                                ),
                                icon: const Icon(Icons.arrow_back_rounded),
                              ),
                            ),
                          ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Image.asset(
                        'assets/tarelino/logo.png',
                        width: 104 + 29 * openness,
                        filterQuality: FilterQuality.high,
                        semanticLabel: 'Tarelino',
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 76,
                  height: 48,
                  child: !showLanguage
                      ? null
                      : const Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: LanguageButton(),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
