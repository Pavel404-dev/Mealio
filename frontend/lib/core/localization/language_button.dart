import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/tarelino_motion.dart';
import 'l10n.dart';
import 'locale_controller.dart';

const _ink = Color(0xff093f34);
const _emerald = Color(0xff08775b);
const _lime = Color(0xffd6fa9d);
const _type = TextStyle(
  fontFamily: 'Onest',
  fontFamilyFallback: ['OnestCyr', 'OnestExt'],
  color: _ink,
  fontWeight: FontWeight.w600,
);

Map<String, String> _languages(BuildContext context) => {
  'en': context.l10n.languageEnglish,
  'ru': context.l10n.languageRussian,
  'uk': context.l10n.languageUkrainian,
  'sk': context.l10n.languageSlovak,
};

class LanguageButton extends ConsumerStatefulWidget {
  const LanguageButton({
    super.key,
    this.compact = false,
    this.showChevron = false,
  });

  final bool compact;
  final bool showChevron;

  @override
  ConsumerState<LanguageButton> createState() => _LanguageButtonState();
}

class _LanguageButtonState extends ConsumerState<LanguageButton> {
  bool _open = false;
  bool _pressed = false;

  Future<void> _showLanguages() async {
    if (_open) return;
    setState(() => _open = true);
    final code = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 520),
      backgroundColor: const Color(0xfffffef9),
      barrierColor: const Color(0x6605221c),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      clipBehavior: Clip.antiAlias,
      showDragHandle: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 320),
              reverseDuration: Duration(milliseconds: 230),
            ),
      builder: (_) => const _LanguageSheet(),
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (code == null) return;
    final saved = await ref
        .read(localeControllerProvider.notifier)
        .setLocale(Locale(code));
    if (!saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Builder(
            builder: (context) => Text(context.l10n.languageSaveFailed),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = Localizations.localeOf(context).languageCode;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 210);
    final compact =
        widget.compact || MediaQuery.textScalerOf(context).scale(13) > 18;
    return TextFieldTapRegion(
      child: Semantics(
        value: _languages(context)[code],
        expanded: _open,
        child: Tooltip(
          message: context.l10n.language,
          child: AnimatedScale(
            duration: _pressed && !reduce
                ? const Duration(milliseconds: 85)
                : duration,
            curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
            scale: _pressed && !reduce ? .93 : 1,
            child: Material(
              animationDuration: duration,
              color: _open ? _lime : const Color(0xdfffffff),
              shape: const StadiumBorder(
                side: BorderSide(color: Color(0x18093f34)),
              ),
              child: InkWell(
                key: const Key('language-button'),
                onHighlightChanged: (value) => setState(() => _pressed = value),
                onTap: _showLanguages,
                customBorder: const StadiumBorder(),
                splashFactory: reduce ? NoSplash.splashFactory : null,
                child: SizedBox(
                  width: compact
                      ? 48
                      : widget.showChevron
                      ? 82
                      : 76,
                  height: 48,
                  child: ExcludeSemantics(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedRotation(
                          duration: duration,
                          curve: Curves.easeOutCubic,
                          turns: _open && !reduce ? .125 : 0,
                          child: const Icon(
                            Icons.language_rounded,
                            size: 21,
                            color: _ink,
                          ),
                        ),
                        if (!compact) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: AnimatedSwitcher(
                              duration: duration,
                              transitionBuilder: _codeTransition,
                              child: Text(
                                code.toUpperCase(),
                                key: ValueKey(code),
                                maxLines: 1,
                                style: _type.copyWith(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          if (widget.showChevron)
                            AnimatedRotation(
                              duration: duration,
                              turns: _open ? .5 : 0,
                              child: const Icon(
                                Icons.expand_more_rounded,
                                size: 16,
                                color: _ink,
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _codeTransition(Widget child, Animation<double> animation) {
    return FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: Tween(begin: .78, end: 1.0).animate(animation),
        child: child,
      ),
    );
  }
}

class _LanguageSheet extends StatefulWidget {
  const _LanguageSheet();

  @override
  State<_LanguageSheet> createState() => _LanguageSheetState();
}

class _LanguageSheetState extends State<_LanguageSheet> {
  String? _choice;

  void _select(String code) {
    if (_choice != null || ModalRoute.isCurrentOf(context) != true) return;
    if (!MediaQuery.disableAnimationsOf(context)) {
      HapticFeedback.selectionClick();
    }
    setState(() => _choice = code);
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _choice ?? Localizations.localeOf(context).languageCode;
    final animation = ModalRoute.of(context)!.animation!;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        context.l10n.language,
                        key: const Key('language-sheet-title'),
                        style: _type.copyWith(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.8,
                        ),
                      ),
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xffeef3ed),
                      foregroundColor: _ink,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 22),
                  ),
                ],
              ),
            ),
            for (final (index, entry) in _languages(context).entries.indexed)
              SlideTransition(
                position: reduce
                    ? const AlwaysStoppedAnimation(Offset.zero)
                    : Tween(begin: const Offset(0, .28), end: Offset.zero)
                          .chain(
                            CurveTween(
                              curve: Interval(
                                .07 * index,
                                1,
                                curve: Curves.easeOutCubic,
                              ),
                            ),
                          )
                          .animate(animation),
                child: _LanguageOption(
                  code: entry.key,
                  name: entry.value,
                  selected: selected == entry.key,
                  onTap: () => _select(entry.key),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LanguageOption extends StatelessWidget {
  const _LanguageOption({
    required this.code,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final String code;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 155);
    const radius = BorderRadius.all(Radius.circular(21));
    return Semantics(
      key: Key('language-option-$code'),
      selected: selected,
      button: true,
      child: PressFeedback(
        depth: .018,
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeOut,
          margin: const EdgeInsets.only(top: 5),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: selected
                  ? const [Color(0xffeffaca), Color(0xffccf6e8)]
                  : const [Color(0x00effaca), Color(0x00ccf6e8)],
            ),
            borderRadius: radius,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: radius,
              splashFactory: reduce ? NoSplash.splashFactory : null,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 18, 12),
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: AnimatedContainer(
                        duration: duration,
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected ? _lime : const Color(0xffeef3ed),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          code.toUpperCase(),
                          textScaler: TextScaler.noScaling,
                          style: _type.copyWith(fontSize: 13),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(name, style: _type.copyWith(fontSize: 17)),
                    ),
                    const SizedBox(width: 8),
                    SelectionSpark(
                      selected: selected,
                      color: _emerald,
                      child: AnimatedContainer(
                        duration: duration,
                        width: 25,
                        height: 25,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected ? _emerald : Colors.transparent,
                          border: Border.all(
                            width: 1.5,
                            color: selected
                                ? _emerald
                                : const Color(0xff90a79d),
                          ),
                        ),
                        child: AnimatedScale(
                          scale: selected ? 1 : 0,
                          curve: Curves.easeOutBack,
                          duration: duration,
                          child: const Icon(
                            Icons.check_rounded,
                            size: 18,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
