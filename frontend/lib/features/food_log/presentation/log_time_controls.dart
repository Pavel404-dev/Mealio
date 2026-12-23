import 'package:flutter/material.dart';
import '../../home/presentation/day_style.dart';

class LogTimeControls extends StatelessWidget {
  const LogTimeControls({
    super.key,
    required this.scope,
    required this.time,
    required this.onDate,
    required this.onTime,
  });
  final String scope;
  final DateTime time;
  final VoidCallback? onDate, onTime;
  @override
  Widget build(BuildContext context) {
    final style = OutlinedButton.styleFrom(
      backgroundColor: daySoft,
      foregroundColor: dayLeaf,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      side: BorderSide.none,
      minimumSize: const Size(0, 50),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    );
    final date = OutlinedButton.icon(
      key: Key('food-log-$scope-date'),
      onPressed: onDate,
      style: style,
      icon: const Icon(Icons.calendar_today_outlined, size: 18),
      label: Text(
        MaterialLocalizations.of(context).formatMediumDate(time),
        textAlign: TextAlign.center,
      ),
    );
    final clock = OutlinedButton.icon(
      key: Key('food-log-$scope-time'),
      onPressed: onTime,
      style: style,
      icon: const Icon(Icons.schedule_outlined, size: 19),
      label: Text(TimeOfDay.fromDateTime(time).format(context)),
    );
    // AlertDialog measures the intrinsic height before it lays out content.
    final available =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal -
        (scope == 'entry' ? 74 : 34);
    if (available.clamp(0, 370) <
        MediaQuery.textScalerOf(context).scale(16) * 16) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [date, clock],
      );
    }
    return Row(
      spacing: 9,
      children: [
        Expanded(flex: 3, child: date),
        Expanded(flex: 2, child: clock),
      ],
    );
  }
}
