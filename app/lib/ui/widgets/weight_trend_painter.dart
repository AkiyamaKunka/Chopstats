/// The Body tab's weight-trend chart painter. Split out of body_screen.dart.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/coerce.dart' show isoDate;
import '../../core/contracts.dart';
import '../units.dart';

/// Weight over time: a line through date-proportional x positions (a gap in
/// logging shows as a long segment, not a lie of continuity), a dot on each
/// weigh-in with room for one, the numbers of the highest and the lowest,
/// and the first and last dates under the baseline (U18: the window can be
/// a week or a year). The latest weight is the card's own big number.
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

  /// The plot's own height; label bands are added around it.
  static const double plotHeight = 104;
  static const double _labelGap = 4;
  static const double _dotRadius = 3;
  static const double _ringWidth = 1.5;

  /// One label band: a label line plus its gap.
  static double labelBand(TextStyle style, TextScaler scaler) {
    final tp = TextPainter(
      text: TextSpan(text: '0', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final h = tp.height;
    tp.dispose();
    return h + _labelGap;
  }

  /// The height that fits the plot and its three label bands.
  static double preferredHeight(TextStyle style, TextScaler scaler) =>
      plotHeight + 3 * labelBand(style, scaler);

  TextPainter _text(String text) => TextPainter(
        text: TextSpan(text: text, style: labelStyle.copyWith(color: label)),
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
    for (final e in entries) {
      final day = _dayNumber(e.date);
      if (day == null) continue;
      charted.add(e);
      days.add(day);
    }
    if (charted.length < 2) return;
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
    // Half-kilo floor on the domain: a flat week must read flat, not as
    // dramatic swings across a 0.1 kg range.
    if (maxV - minV < 1.0) {
      final mid = (maxV + minV) / 2;
      minV = mid - 0.5;
      maxV = mid + 0.5;
    }

    Offset at(int i) {
      final x = plot.left + (days[i] - minDay) / span * plot.width;
      final y = plot.bottom -
          (values[i] - minV) / (maxV - minV) * plot.height;
      return Offset(x, y);
    }

    // Recessive baseline.
    canvas.drawLine(Offset(0, plot.bottom), Offset(size.width, plot.bottom),
        Paint()..color = axis..strokeWidth = 1);

    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < charted.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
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
        if (i == minI || i == maxI || i == last || roomy(i)) at(i),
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
    for (final i in {maxI, minI}) {
      final tp =
          _text(weightForDisplay(values[i], imperial).toStringAsFixed(1));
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
        old.startLabel != startLabel ||
        old.endLabel != endLabel ||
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
