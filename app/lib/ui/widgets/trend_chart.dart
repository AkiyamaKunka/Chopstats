/// What Body's weight and the page of one measurement share: the chart that
/// a finger can point at, and a day's name in their lists.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/coerce.dart' show isoDate;
import '../../core/contracts.dart' show WeightEntry;
import '../app_formats.dart';
import '../l10n.dart';
import '../large_text.dart';
import '../theme/tokens.dart';
import '../unit_text.dart' show unitText;
import 'weight_trend_painter.dart';

/// A [WeightTrendPainter]'s chart on which a finger names the day under it
/// and its value; a drag up or down still scrolls the page. A screen reader
/// gets nothing from it: the rows below say every day.
class TrendChart extends StatefulWidget {
  const TrendChart({
    super.key,
    required this.entries,
    required this.range,
    required this.height,
    required this.chartKey,
    required this.painter,
  });

  /// What [painter] draws.
  final List<WeightEntry> entries;

  /// The range chosen: another one puts away the day pointed at.
  final Object range;
  final double height;

  /// The key of the [CustomPaint].
  final Key chartKey;

  /// The chart with the entry of index [picked] pointed at, or with none.
  final WeightTrendPainter Function(int? picked) painter;

  /// What is said of [entry] over the chart: the day and [value], the
  /// longest wording first. The weekday's wording names no year, so a day of
  /// another year has only the one that does.
  static List<String> pickedLabels(BuildContext context, WeightEntry entry,
          String value,
          {required String shortDate, required DateTime now}) =>
      [
        if (entry.date.startsWith('${now.year}-'))
          '${context.friendlyDay(entry.date, now: now)} · $value',
        '$shortDate · $value',
      ];

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  /// The day a finger on the chart points at. It stays when the finger
  /// lifts, until that day is tapped again or another range is chosen.
  String? _picked;

  /// The finger went down on the day already pointed at.
  bool _again = false;

  @override
  void didUpdateWidget(TrendChart old) {
    super.didUpdateWidget(old);
    if (old.range != widget.range) _picked = null;
  }

  void _pointAt(WeightTrendPainter chart, double dx, double width) {
    final i = chart.entryAt(dx, width);
    final day = i == null ? null : chart.entries[i].date;
    if (day == null || day == _picked) return;
    HapticFeedback.selectionClick();
    setState(() => _picked = day);
  }

  @override
  Widget build(BuildContext context) {
    final at = widget.entries.indexWhere((e) => e.date == _picked);
    final chart = widget.painter(at < 0 ? null : at);
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      return GestureDetector(
        excludeFromSemantics: true,
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) {
          final before = _picked;
          _pointAt(chart, details.localPosition.dx, width);
          _again = before != null && before == _picked;
        },
        onTapUp: (_) {
          if (_again) setState(() => _picked = null);
        },
        onHorizontalDragStart: (details) =>
            _pointAt(chart, details.localPosition.dx, width),
        onHorizontalDragUpdate: (details) =>
            _pointAt(chart, details.localPosition.dx, width),
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: CustomPaint(key: widget.chartKey, painter: chart),
        ),
      );
    });
  }
}

/// 'Friday, Dec 4' with the weekday in w600 and the rest quiet, 'Today' all
/// in w600: History's own day (history_body.dart).
class DayName extends StatelessWidget {
  const DayName(this.date, {super.key, required this.now});

  /// As stored.
  final String date;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style =
        Theme.of(context).textTheme.bodyLarge?.copyWith(color: colors.label);
    const strong = TextStyle(fontWeight: FontWeight.w600);
    final text = context.friendlyDay(date, now: now);
    if (date == isoDate(now)) return Text(text, style: style?.merge(strong));
    final comma = text.indexOf(', ');
    if (comma < 0) return unitText(context.l10n, text, style: style);
    final weekday = text.substring(0, comma);
    final named = Text.rich(TextSpan(style: style, children: [
      TextSpan(text: weekday, style: strong),
      TextSpan(
          text: text.substring(comma),
          style: TextStyle(color: colors.secondaryLabel)),
    ]));
    if (!isLargeText(context)) return named;
    // At the largest sizes 'Wednesday' alone is wider than the row, and
    // broke inside the word: the date stands without it then.
    return LayoutBuilder(
        builder: (context, constraints) =>
            textWidth(context, weekday, style?.merge(strong)) <=
                    constraints.maxWidth
                ? named
                : Text(AppFormats.shortDate(context, date, now: now),
                    style: style));
  }
}
