/// The Body tab's weight-trend chart painter. Split out of body_screen.dart.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../core/coerce.dart' show isoDate;
import '../../core/contracts.dart';
import '../units.dart';

/// Weight over time: a line through date-proportional x positions (a gap in
/// logging shows as a long segment, not a lie of continuity, and one that
/// breaks a habit as a hole: [pausesIn]), a dot on each
/// weigh-in with room for one, the numbers of the highest and the lowest,
/// and the first and last dates under the baseline (U18: the window can be
/// a week or a year). The latest weight is the card's own big number.
///
/// With [averages] on most of its days the line is the 7-day average
/// ([drawsAverage]) and each weigh-in a small, quiet dot around it: a
/// weight moves more from one day to the next than most weeks change it,
/// so three months of joined weigh-ins were a zigzag and three years a
/// band. The highest, the lowest and the latest keep their full dots.
///
/// Layout, top to bottom, each band one label line tall: the highest's
/// number, the plot, the lowest's number, the dates. The bands are measured
/// from the label style at the caller's (clamped) text scale, so labels
/// never collide at large text sizes; [preferredHeight] gives the box.
class WeightTrendPainter extends CustomPainter {
  WeightTrendPainter({
    required this.entries,
    required this.line,
    required this.axis,
    required this.label,
    required this.textDirection,
    this.dotRing,
    this.labelStyle = const TextStyle(fontSize: 11),
    this.textScaler = TextScaler.noScaling,
    this.startLabel,
    this.endLabel,
    this.imperial = false,
    this.averages = const [],
    this.pauses = const [],
    this.picked,
    this.pickedLabels = const [],
    this.pickedColor,
    this.valueText,
  });

  /// Ascending by date. A date that is not a calendar day is not charted.
  final List<WeightEntry> entries;
  final Color line;
  final Color axis;

  /// The value and date labels' colour (over [labelStyle]).
  final Color label;

  /// A ring around each dot in the card colour, so dots read where the
  /// line runs through them; null draws plain dots.
  final Color? dotRing;

  /// caption2 at the call site; [label] supplies the colour.
  final TextStyle labelStyle;

  /// The caller clamps it (2.0x): chart labels may stop growing, the plot
  /// may not vanish under them.
  final TextScaler textScaler;

  /// The first and last dates, already formatted for display.
  final String? startLabel;
  final String? endLabel;
  final TextDirection textDirection;

  /// Label values convert to lb; geometry stays in kg (linear, so shape
  /// is identical either way).
  final bool imperial;

  /// The 7-day average on the day of each of [entries], in kg, null on a
  /// day whose week holds too few weigh-ins for one. Empty: none is known.
  final List<double?> averages;

  /// Whether the weighing had stopped before each of [entries]
  /// ([pausesIn]): no line goes from the one before to it. Empty: never.
  final List<bool> pauses;

  /// The weigh-in pointed at, as its index in [entries]: a line down to the
  /// axis, a larger dot, and one of [pickedLabels] where the highest's
  /// number stands otherwise.
  final int? picked;

  /// What is said of [picked], the longest wording first; the first one
  /// that fits the width is drawn.
  final List<String> pickedLabels;

  /// The colour of [picked]'s dot and words; null takes [label].
  final Color? pickedColor;

  /// Whether the chart's line is the average: on every one of [entries], or
  /// on a week of them at least and on most, over half of the time shown and
  /// up to a week before the latest. In a first week, in a log with weeks
  /// between the weigh-ins, the line joins the weigh-ins. The time in which
  /// nobody weighed in ([pauses]) does not count: the first weigh-in after
  /// three weeks away turned months of a smooth line into a zigzag.
  static bool drawsAverage(List<WeightEntry> entries, List<double?> averages,
      [List<bool> pauses = const []]) {
    final days = <int>[], known = <int>[];
    var away = 0;
    int? before;
    for (final (i, e) in entries.indexed) {
      final date = _dayNumber(e.date);
      if (date == null) continue;
      if (before != null && i < pauses.length && pauses[i]) {
        away += date - before;
      }
      before = date;
      final day = date - away;
      days.add(day);
      if (i < averages.length && averages[i] != null) known.add(day);
    }
    if (known.length < 2) return false;
    return known.length == days.length ||
        (known.length >= 7 &&
            known.length * 3 >= days.length * 2 &&
            (known.last - known.first) * 2 >= days.last - days.first &&
            days.last - known.last <= 7);
  }

  /// Before which of [entries] the weighing had stopped: more than a week
  /// went by, and more than four times what lay between any of the four
  /// weigh-ins before. Three weeks after daily weigh-ins are a break; a month
  /// between monthly ones is not.
  static List<bool> pausesIn(List<WeightEntry> entries) {
    final gaps = <int>[];
    int? before;
    return [
      for (final e in entries)
        () {
          final day = _dayNumber(e.date);
          if (day == null) return false;
          final last = before;
          before = day;
          if (last == null) return false;
          final gap = day - last;
          final usual = gaps.length < 3
              ? null
              : gaps.sublist(gaps.length - 3).reduce(math.max);
          gaps.add(gap);
          return usual != null && gap > 7 && gap > 4 * usual;
        }(),
    ];
  }

  /// The weigh-in nearest to [dx] on a chart [width] wide, as its index in
  /// [entries]: of two as near, the later. Null when none is charted.
  int? entryAt(double dx, double width) {
    int? first, last, nearest;
    final days = [for (final e in entries) _dayNumber(e.date)];
    for (final day in days.nonNulls) {
      first ??= day;
      last = day;
    }
    if (first == null || last == null) return null;
    const reach = _dotRadius + _ringWidth;
    final along = ((dx - reach) / math.max(1.0, width - 2 * reach))
        .clamp(0.0, 1.0);
    final at = first + along * (last - first);
    for (var i = 0; i < days.length; i++) {
      final day = days[i];
      if (day == null) continue;
      if (nearest == null ||
          (day - at).abs() <= (days[nearest]! - at).abs()) {
        nearest = i;
      }
    }
    return nearest;
  }

  /// How a value is written when it is no weight: the page of one
  /// measurement draws centimetres. Null writes a weight.
  final String Function(double value)? valueText;

  /// The plot's own height; label bands are added around it.
  static const double plotHeight = 104;
  static const double _labelGap = 4;
  static const double _dotRadius = 3;
  static const double _ringWidth = 1.5;

  /// How strong a quiet weigh-in's dot is, of [line] over the card.
  static const double _quiet = 0.45;

  /// One label band: a label line plus its gap.
  static double labelBand(TextStyle style, TextScaler scaler) =>
      lineHeight(style, scaler) + _labelGap;

  /// How tall one line of text in [style] is.
  static double lineHeight(TextStyle style, TextScaler scaler) {
    final tp = TextPainter(
      text: TextSpan(text: '0', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final h = tp.height;
    tp.dispose();
    return h;
  }

  /// The height that fits the plot and its three label bands.
  static double preferredHeight(TextStyle style, TextScaler scaler) =>
      plotHeight + 3 * labelBand(style, scaler);

  TextPainter _text(String text, {Color? color, FontWeight? weight}) =>
      TextPainter(
        text: TextSpan(
            text: text,
            style: labelStyle.copyWith(
                color: color ?? label, fontWeight: weight)),
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    // Only calendar days are charted (C17). Body passes every stored
    // weigh-in, and an import of 1.9.0 or before stored any date text: a
    // hand-edited '2026-11-1' threw here on every paint, and '2026-11-00'
    // rolled over to Oct 31 and was drawn there. Such a row keeps its
    // place in Body's list; the chart skips it, value and all.
    final charted = <WeightEntry>[];
    final days = <int>[];
    final means = <double?>[];
    final paused = <bool>[];
    int? pointed;
    for (final (i, e) in entries.indexed) {
      final day = _dayNumber(e.date);
      if (day == null) continue;
      if (i == picked) pointed = charted.length;
      charted.add(e);
      days.add(day);
      means.add(i < averages.length ? averages[i] : null);
      paused.add(charted.length > 1 && i < pauses.length && pauses[i]);
    }
    if (charted.length < 2) return;
    final trend = drawsAverage(charted, means, paused);
    // Weighed in since a break, and no average yet: single values, which
    // nothing joins.
    var single = charted.length;
    if (trend) {
      final back = paused.lastIndexOf(true);
      if (back > 0 && means.skip(back).every((mean) => mean == null)) {
        single = back;
      }
    }
    final band = labelBand(labelStyle, textScaler);
    final hasDates = startLabel != null || endLabel != null;
    // Inset by a dot's reach so the end dots are not cut by the box.
    const reach = _dotRadius + _ringWidth;
    final plotBottom = math.max(
        band + 1, size.height - band - (hasDates ? band : 0));
    final plot = Rect.fromLTRB(reach, band, size.width - reach, plotBottom);

    final minDay = days.first, maxDay = days.last;
    final span = math.max(1, maxDay - minDay);
    final values = [for (final e in charted) e.kg];
    var minV = values.reduce(math.min), maxV = values.reduce(math.max);
    // The line can lie outside the weigh-ins shown: the first averages also
    // count days before them.
    if (trend) {
      for (final mean in means.nonNulls) {
        minV = math.min(minV, mean);
        maxV = math.max(maxV, mean);
      }
    }
    // Half-kilo floor on the domain: a flat week must read flat, not as
    // dramatic swings across a 0.1 kg range.
    if (maxV - minV < 1.0) {
      final mid = (maxV + minV) / 2;
      minV = mid - 0.5;
      maxV = mid + 0.5;
    }

    Offset point(int i, double kg) => Offset(
        plot.left + (days[i] - minDay) / span * plot.width,
        plot.bottom - (kg - minV) / (maxV - minV) * plot.height);
    Offset at(int i) => point(i, values[i]);

    // Recessive baseline.
    canvas.drawLine(Offset(0, plot.bottom), Offset(size.width, plot.bottom),
        Paint()..color = axis..strokeWidth = 1);

    if (trend) {
      final perDay = plot.width / span;
      final radius = perDay >= 6 ? 2.5 : (perDay >= 2 ? 1.75 : 1.0);
      final quiet = Paint()
        ..color = dotRing == null
            ? line.withValues(alpha: _quiet)
            : Color.alphaBlend(line.withValues(alpha: _quiet), dotRing!);
      for (var i = 0; i < charted.length; i++) {
        canvas.drawCircle(at(i), radius, quiet);
      }
    }
    // Joined through every weigh-in, or through every average: at three
    // weigh-ins a week one missed day leaves two of them without one, and
    // a line that stopped there was in pieces. Not over a break: nothing is
    // known of the weeks in it.
    final path = Path();
    var open = false;
    for (var i = 0; i < charted.length; i++) {
      if (paused[i]) open = false;
      final kg = trend ? means[i] : values[i];
      if (kg == null) continue;
      final p = point(i, kg);
      if (!open) path.moveTo(p.dx, p.dy);
      path.lineTo(p.dx, p.dy);
      open = true;
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = trend ? 2.5 : 2
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round);

    // The lowest and the highest; of equals, the latest.
    var minI = 0, maxI = 0;
    for (var i = 1; i < values.length; i++) {
      if (values[i] <= values[minI]) minI = i;
      if (values[i] >= values[maxI]) maxI = i;
    }

    // A dot where its ring meets neither neighbour's, and always on the
    // highest, the lowest and the latest. Rings any closer wipe out the
    // line between the dots: a year of daily weigh-ins, less than 1 pt
    // apart, would show little else. The rings come first, so that none
    // covers a dot.
    final last = charted.length - 1;
    bool roomy(int i) =>
        (i == 0 || at(i).dx - at(i - 1).dx >= 2 * reach) &&
        (i == last || at(i + 1).dx - at(i).dx >= 2 * reach);
    final dots = [
      for (var i = 0; i <= last; i++)
        if (i == minI ||
            i == maxI ||
            i == last ||
            ((!trend || i >= single) && roomy(i)))
          at(i),
    ];
    if (dotRing case final color?) {
      final ring = Paint()..color = color;
      for (final p in dots) {
        canvas.drawCircle(p, reach, ring);
      }
    }
    final dot = Paint()..color = line;
    for (final p in dots) {
      canvas.drawCircle(p, _dotRadius, dot);
    }

    // The highest's number stands above its dot and the lowest's under its
    // own, where the line never is; the latest's would often stand on it.
    // A number that would reach the baseline drops into the band below it:
    // the half-kilo domain floor lifts the lowest dot about 10 pt off the
    // baseline, and a number just under it was struck through by the axis
    // line.
    final valueFloor = plot.bottom + band;
    if (pointed != null) _point(canvas, size, at(pointed), band, plot.bottom);
    for (final i in {maxI, minI}) {
      // The day pointed at is named where the highest's number stands.
      if (pointed != null && i == maxI) continue;
      final tp = _text(valueText?.call(values[i]) ??
          weightForDisplay(values[i], imperial).toStringAsFixed(1));
      final p = at(i);
      final above = i == maxI;
      final x =
          (p.dx - tp.width / 2).clamp(0.0, math.max(0.0, size.width - tp.width))
              .toDouble();
      var y = above ? p.dy - tp.height - _labelGap : p.dy + _labelGap;
      if (!above && y + tp.height > plot.bottom - 1) {
        y = math.max(y, plot.bottom + _labelGap);
      }
      y = y.clamp(0.0, math.max(0.0, valueFloor - tp.height)).toDouble();
      // At the left end the average can pass where the number stands.
      if (trend && dotRing != null) {
        canvas.drawRect(Offset(x, y) & tp.size, Paint()..color = dotRing!);
      }
      tp.paint(canvas, Offset(x, y));
      tp.dispose();
    }

    // First and last dates, left- and right-aligned under the value band.
    // When both do not fit side by side, the latest wins.
    if (hasDates) {
      final start = startLabel == null ? null : _text(startLabel!);
      final end = endLabel == null ? null : _text(endLabel!);
      final y = size.height - band + _labelGap;
      final fitsBoth = start == null ||
          end == null ||
          start.width + end.width + 2 * _labelGap <= size.width;
      if (start != null && fitsBoth) start.paint(canvas, Offset(0, y));
      if (end != null) {
        end.paint(canvas, Offset(math.max(0.0, size.width - end.width), y));
      }
      start?.dispose();
      end?.dispose();
    }
  }

  /// The weigh-in at [p] as pointed at: a line down to the [axis], a dot of
  /// its own colour, and what is said of it in the [band] over the plot.
  void _point(
      Canvas canvas, Size size, Offset p, double band, double axisAt) {
    final color = pickedColor ?? label;
    canvas.drawLine(Offset(p.dx, band), Offset(p.dx, axisAt),
        Paint()..color = label..strokeWidth = 1);
    if (dotRing case final ring?) {
      canvas.drawCircle(
          p, _dotRadius + 2 * _ringWidth, Paint()..color = ring);
    }
    canvas.drawCircle(p, _dotRadius + _ringWidth, Paint()..color = color);
    for (final (i, words) in pickedLabels.indexed) {
      final tp = _text(words, color: color, weight: FontWeight.w600);
      final fits = tp.width <= size.width;
      if (fits || i == pickedLabels.length - 1) {
        final x = (p.dx - tp.width / 2)
            .clamp(0.0, math.max(0.0, size.width - tp.width))
            .toDouble();
        tp.paint(canvas, Offset(x, 0));
      }
      tp.dispose();
      if (fits) break;
    }
  }

  /// Days since epoch for YYYY-MM-DD (UTC — only differences matter), or
  /// null for a date that is not a calendar day in isoDate's own form:
  /// the parse must round-trip, as History's onCalendar does, because
  /// DateTime rolls '2026-11-00' over to Oct 31 and takes '20261105'.
  /// Exact ISO text also sorts by day, so the DAO's ascending order holds.
  static int? _dayNumber(String date) {
    final d = DateTime.tryParse('${date}T00:00:00Z');
    if (d == null || isoDate(d) != date) return null;
    return d.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  }

  /// Compares the DATA, not its size (B11): editing an older weigh-in
  /// keeps the count and the last point, and the chart kept the old line
  /// while the history row showed the new value. WeightEntry has no ==,
  /// so the (date, kg) pairs are compared one by one — at most a year of
  /// points, and only when the card rebuilds.
  @override
  bool shouldRepaint(WeightTrendPainter old) {
    if (old.line != line ||
        old.axis != axis ||
        old.label != label ||
        old.dotRing != dotRing ||
        old.labelStyle != labelStyle ||
        old.textScaler != textScaler ||
        old.textDirection != textDirection ||
        old.imperial != imperial ||
        old.valueText != valueText ||
        old.startLabel != startLabel ||
        old.endLabel != endLabel ||
        old.picked != picked ||
        old.pickedColor != pickedColor ||
        !listEquals(old.pickedLabels, pickedLabels) ||
        !listEquals(old.averages, averages) ||
        !listEquals(old.pauses, pauses) ||
        old.entries.length != entries.length) {
      return true;
    }
    for (var i = 0; i < entries.length; i++) {
      if (old.entries[i].date != entries[i].date ||
          old.entries[i].kg != entries[i].kg) {
        return true;
      }
    }
    return false;
  }
}
