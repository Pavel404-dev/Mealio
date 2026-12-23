import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/app_colors.dart';
import '../../../core/localization/l10n.dart';
import '../../../core/localization/language_button.dart';
import '../../auth/presentation/tarelino_header.dart';
import '../../starter/presentation/starter_widgets.dart';

const dayPaper = AppColors.cream;
const dayInk = AppColors.ink;
const dayLeaf = AppColors.forest;
const dayMuted = AppColors.muted;
const dayMint = Color(0xffe2f1e2);
const dayLine = AppColors.border;
const daySoft = Color(0xffeff3ea);
const dayOrange = AppColors.peach;
const dayLime = Color(0xffd8f697);
const dayEase = Cubic(.18, .77, .23, 1);

TextStyle dayType(
  double size, {
  Color color = dayInk,
  FontWeight weight = FontWeight.w600,
  double height = 1.2,
}) => starterType(
  size,
  color: color,
  weight: weight,
  height: height,
).copyWith(letterSpacing: size * (size >= 25 ? -.05 : -.025));

BoxDecoration dayPanel({double radius = 24, Color color = Colors.white}) =>
    BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      boxShadow: const [
        BoxShadow(
          color: Color(0x12183527),
          offset: Offset(0, 7),
          blurRadius: 18,
          spreadRadius: -6,
        ),
      ],
    );

String dayNumber(BuildContext context, num value, {int decimals = 2}) =>
    (NumberFormat.decimalPattern(
      Localizations.localeOf(context).toString(),
    )..maximumFractionDigits = decimals).format(value);

enum DayTab { today, plan, add, diary, more }

class DayDock extends StatelessWidget {
  const DayDock({super.key, required this.tab, required this.onTap});
  final DayTab tab;
  final ValueChanged<DayTab> onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final labels = [
      l.dayToday,
      l.dayPlan,
      l.dayAddEntry,
      l.dayDiary,
      l.dayMore,
    ];
    const icons = [
      CupertinoIcons.house,
      CupertinoIcons.calendar,
      CupertinoIcons.plus,
      CupertinoIcons.book,
      CupertinoIcons.square_grid_2x2,
    ];
    final narrow = MediaQuery.sizeOf(context).width < 360;
    return SafeArea(
      minimum: EdgeInsets.fromLTRB(narrow ? 5 : 10, 3, narrow ? 5 : 10, 10),
      top: false,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: DecoratedBox(
            decoration: dayPanel(radius: 32).copyWith(
              border: Border.all(color: dayLine),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x24152e27),
                  blurRadius: 24,
                  offset: Offset(0, 6),
                  spreadRadius: -9,
                ),
                BoxShadow(
                  color: Color(0x0b152e27),
                  blurRadius: 18,
                  offset: Offset(0, -6),
                  spreadRadius: -7,
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 1),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AnimatedAlign(
                      duration: starterMotion(context, 315),
                      curve: dayEase,
                      alignment: Alignment(tab.index / 2 - 1, 0),
                      child: FractionallySizedBox(
                        widthFactor: .2,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(26),
                            color: dayMint,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      for (final item in DayTab.values)
                        Expanded(
                          child: Semantics(
                            identifier: 'nav-${item.name}',
                            label: labels[item.index],
                            button: true,
                            selected: tab == item,
                            excludeSemantics: true,
                            onTap: () => onTap(item),
                            child: PressFeedback(
                              child: Material(
                                type: MaterialType.transparency,
                                child: InkWell(
                                  key: Key('nav-${item.name}'),
                                  borderRadius: BorderRadius.circular(24),
                                  onTap: () {
                                    if (!MediaQuery.disableAnimationsOf(
                                      context,
                                    )) {
                                      HapticFeedback.selectionClick();
                                    }
                                    onTap(item);
                                  },
                                  child: item == DayTab.add
                                      ? Center(
                                          heightFactor: 1,
                                          child: Container(
                                            width: narrow ? 48 : 52,
                                            height: narrow ? 48 : 52,
                                            decoration: const BoxDecoration(
                                              shape: BoxShape.circle,
                                              gradient: RadialGradient(
                                                center: Alignment(-.32, -.8),
                                                radius: 1.04,
                                                colors: [
                                                  Color(0xffffd59c),
                                                  Color(0xffffb36a),
                                                  Color(0xffff9051),
                                                ],
                                              ),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Color(0x60e9813c),
                                                  blurRadius: 15,
                                                  offset: Offset(0, 6),
                                                  spreadRadius: -4,
                                                ),
                                              ],
                                            ),
                                            child: const Icon(
                                              Icons.add_rounded,
                                              size: 29,
                                              color: Color(0xff442410),
                                            ),
                                          ),
                                        )
                                      : ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            minHeight: 55,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 5,
                                              horizontal: 2,
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                AnimatedScale(
                                                  scale: tab == item ? 1.08 : 1,
                                                  duration: starterMotion(
                                                    context,
                                                  ),
                                                  curve: Curves.easeOutBack,
                                                  child: Icon(
                                                    icons[item.index],
                                                    size: 22,
                                                    color: tab == item
                                                        ? dayLeaf
                                                        : dayMuted,
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  child: Text(
                                                    labels[item.index],
                                                    textAlign: TextAlign.center,
                                                    style: dayType(
                                                      narrow ? 12 : 13.5,
                                                      color: tab == item
                                                          ? dayLeaf
                                                          : dayMuted,
                                                      weight: tab == item
                                                          ? FontWeight.w700
                                                          : FontWeight.w500,
                                                      height: 1.08,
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
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DayHeader extends StatelessWidget {
  const DayHeader({
    super.key,
    required this.title,
    required this.avatar,
    required this.profileLabel,
    required this.onProfile,
    this.date,
    this.onDate,
    this.onInbox,
    this.noticeCount = 0,
  });
  final String title, avatar, profileLabel;
  final VoidCallback onProfile;
  final DateTime? date;
  final VoidCallback? onDate, onInbox;
  final int noticeCount;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final lang = Localizations.localeOf(context).toString();
    final selected = date;
    final weekday = selected == null ? '' : DateFormat.E(lang).format(selected);
    final fullDate = selected == null
        ? ''
        : '${weekday[0].toUpperCase()}${weekday.substring(1)} · ${DateFormat.MMMMd(lang == 'en' ? 'en_GB' : lang).format(selected)}';
    final dateLine = selected == null
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  fullDate,
                  style: dayType(14, color: dayMuted, weight: FontWeight.w500),
                ),
              ),
              const SizedBox(width: 3),
              const Icon(Icons.expand_more_rounded, size: 16, color: dayMuted),
            ],
          );
    return LayoutBuilder(
      builder: (context, box) {
        final factor = MediaQuery.textScalerOf(context).scale(14) / 14;
        final compact = box.maxWidth < 325 || factor > 1.12;
        final stack = box.maxWidth < 295 || factor > 1.3;
        final heading = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    title,
                    style: dayType(29.5, weight: FontWeight.w800, height: 1.07),
                  ),
                ),
                const SizedBox(width: 4),
                const CustomPaint(size: Size(19, 20), painter: _Sprout()),
              ],
            ),
            if (dateLine != null) ...[const SizedBox(height: 5), dateLine],
          ],
        );
        final caption = selected == null
            ? heading
            : Semantics(
                button: true,
                hint: l.dayPickDay,
                child: InkWell(
                  key: const Key('day-date'),
                  onTap: onDate,
                  borderRadius: BorderRadius.circular(12),
                  child: heading,
                ),
              );
        final buttons = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            LanguageButton(compact: compact, showChevron: true),
            if (onInbox != null) ...[
              const SizedBox(width: 6),
              Badge(
                isLabelVisible: noticeCount > 0,
                offset: const Offset(-3, 1),
                backgroundColor: const Color(0xffffb677),
                textColor: const Color(0xff41260f),
                label: Text(
                  '$noticeCount',
                  style: dayType(11, weight: FontWeight.w700),
                ),
                child: IconButton.filled(
                  key: const Key('day-inbox'),
                  tooltip: l.dayNotifications,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: dayLeaf,
                    minimumSize: const Size.square(44),
                  ),
                  onPressed: onInbox,
                  icon: const Icon(CupertinoIcons.bell, size: 21),
                ),
              ),
            ],
            const SizedBox(width: 6),
            Semantics(
              label: profileLabel,
              button: true,
              identifier: 'day-profile',
              onTap: onProfile,
              excludeSemantics: true,
              child: InkWell(
                key: const Key('day-profile'),
                onTap: onProfile,
                customBorder: const CircleBorder(),
                child: Container(
                  height: 48,
                  width: 48,
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                  child: ClipOval(
                    child: Image.asset(
                      'assets/tarelino/avatar-$avatar.webp',
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
        if (stack) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerRight, child: buttons),
              const SizedBox(height: 8),
              caption,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: caption),
            const SizedBox(width: 5),
            buttons,
          ],
        );
      },
    );
  }
}

class _Sprout extends CustomPainter {
  const _Sprout();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..moveTo(7, 15)
        ..quadraticBezierTo(1, 14, 0, 6)
        ..quadraticBezierTo(7, 6, 7, 15),
      Paint()..color = dayOrange,
    );
    canvas.drawPath(
      Path()
        ..moveTo(10, 15)
        ..quadraticBezierTo(9, 4, 18, 2)
        ..quadraticBezierTo(18, 13, 10, 15),
      Paint()..color = dayLeaf,
    );
  }

  @override
  bool shouldRepaint(_Sprout oldDelegate) => false;
}

class DayLink extends StatelessWidget {
  const DayLink({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.subtitle,
    this.trailing,
    this.leading,
    this.identifier,
  });
  final IconData icon;
  final String label;
  final String? subtitle, identifier;
  final Widget? trailing;
  final Widget? leading;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    identifier: identifier,
    child: ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      leading:
          leading ??
          DecoratedBox(
            decoration: BoxDecoration(
              color: daySoft,
              borderRadius: BorderRadius.circular(15),
            ),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Icon(icon, color: dayLeaf, size: 21),
            ),
          ),
      title: Text(label, style: dayType(16)),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: dayType(13, color: dayMuted, weight: FontWeight.w500),
            ),
      trailing:
          trailing ??
          const Icon(Icons.chevron_right_rounded, size: 20, color: dayMuted),
    ),
  );
}

class DayGroup extends StatelessWidget {
  const DayGroup({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: dayPanel(),
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: dayLine, indent: 66),
            children[i],
          ],
        ],
      ),
    ),
  );
}
