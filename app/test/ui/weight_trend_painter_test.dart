// WeightTrendPainter (run 7). B11: shouldRepaint compared only the count
// and the LAST point, so editing an older weigh-in left the old line on
// screen. It now compares every (date, kg) pair and everything it paints
// with. Also the label bands and the first/last date ticks (U18), which
// weigh-ins get a dot, and which a number.
import 'dart:ui' as ui;

import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/widgets/weight_trend_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records where the painter draws its labels and lines. A label's size is
/// read when it is drawn: the painter disposes its paragraphs right after.
class _Recorder implements Canvas {
  final labels = <Rect>[];
  final lines = <(Offset, Offset)>[];

  /// The weight line.
  final paths = <Path>[];

  /// The centres of the dots, and of those that a ring drawn later covers,
  /// if only in part.
  final dots = <Offset>[];
  final covered = <Offset>[];

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) =>
      labels.add(offset & Size(paragraph.longestLine, paragraph.height));

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) => lines.add((p1, p2));

  @override
  void drawPath(Path path, Paint paint) => paths.add(path);

  @override
  void drawCircle(Offset c, double radius, Paint paint) {
    const dot = 3.0;
    if (radius == dot) {
      dots.add(c);
    } else {
      covered.addAll(dots.where((d) => (d - c).distance < radius + dot));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  const four = [
    WeightEntry('2026-10-24', 72.0, source: 'manual'),
    WeightEntry('2026-10-26', 72.0, source: 'manual'),
    WeightEntry('2026-10-28', 71.8, source: 'manual'),
    WeightEntry('2026-10-30', 71.6, source: 'manual'),
  ];

  WeightTrendPainter painter({
    List<WeightEntry> entries = four,
    Color line = const Color(0xFFA64B2A),
    Color axis = const Color(0xFFC6C6C8),
    Color label = const Color(0xFF6C6C70),
    Color? dotRing = const Color(0xFFFFFFFF),
    TextStyle labelStyle = const TextStyle(fontSize: 11),
    TextScaler textScaler = TextScaler.noScaling,
    TextDirection textDirection = TextDirection.ltr,
    String? startLabel = 'Oct 24',
    String? endLabel = 'Oct 30',
    bool imperial = false,
  }) =>
      WeightTrendPainter(
        // A fresh list every time, as every reload builds one.
        entries: [...entries],
        line: line,
        axis: axis,
        label: label,
        dotRing: dotRing,
        labelStyle: labelStyle,
        textScaler: textScaler,
        textDirection: textDirection,
        startLabel: startLabel,
        endLabel: endLabel,
        imperial: imperial,
      );

  List<WeightEntry> withSecond(WeightEntry e) => [four[0], e, four[2], four[3]];

  /// Weigh-ins [backs] days before 21 December 2026, the oldest first: a
  /// slow fall with a few hundred grams up or down each day. Today's is
  /// 100.2 kg; the lowest, 99.8 kg, is four days before it.
  List<WeightEntry> log(Iterable<int> backs) => [
        for (final back in backs)
          WeightEntry(
              isoDate(DateTime.utc(2026, 12, 21 - back)),
              100.2 +
                  back * 0.03 +
                  const [0.0, 0.4, -0.3, 0.2, -0.5][back % 5],
              source: 'manual'),
      ];

  List<WeightEntry> daily(int days) =>
      log([for (var back = days - 1; back >= 0; back--) back]);

  const labelStyle = TextStyle(fontSize: 11);

  /// [entries] as drawn in the card of a phone 393 pt wide, or [width].
  _Recorder draw(List<WeightEntry> entries,
      {double width = 329, TextScaler scaler = TextScaler.noScaling}) {
    final canvas = _Recorder();
    painter(entries: entries, textScaler: scaler).paint(canvas,
        Size(width, WeightTrendPainter.preferredHeight(labelStyle, scaler)));
    return canvas;
  }

  // Each ring wiped the line and the dots before it once the weigh-ins stood
  // closer than a ring is wide: past a month and a half of daily weigh-ins
  // the chart rubbed itself out, and after a year only scallops were left.
  group('dots', () {
    test('30 daily weigh-ins have one each', () {
      final chart = draw(daily(30));
      expect(chart.dots, hasLength(30));
      expect(chart.covered, isEmpty);
    });

    for (final days in const [60, 90, 365, 730]) {
      test('$days daily weigh-ins: only the highest, the lowest and the '
          'latest, and none under a ring', () {
        final chart = draw(daily(days));
        expect(chart.dots, hasLength(3));
        expect(chart.covered, isEmpty);
        final line = chart.paths.single.getBounds();
        expect(chart.dots.map((d) => d.dx), contains(closeTo(329 - 4.5, 0.01)),
            reason: 'the latest');
        expect(chart.dots.map((d) => d.dy),
            containsAll([closeTo(line.top, 0.01), closeTo(line.bottom, 0.01)]),
            reason: 'the highest and the lowest');
      });
    }

    test('weekly weigh-ins before a week of daily ones keep theirs', () {
      // 11 weekly ones, 27 pt apart, then 7 daily ones 4 pt apart.
      final chart = draw(log([
        for (var week = 12; week >= 2; week--) week * 7,
        for (var back = 6; back >= 0; back--) back,
      ]));
      final weekly = [
        for (var week = 0; week < 11; week++) 4.5 + week * 7 / 84 * 320,
      ];
      expect(chart.dots.map((d) => d.dx),
          containsAll([for (final x in weekly) closeTo(x, 0.01)]));
      expect(chart.dots, hasLength(11 + 2),
          reason: 'of the daily ones the lowest and the latest');
      expect(chart.covered, isEmpty);
    });
  });

  group('shouldRepaint', () {
    test('false for an equal copy (a reload with the same data)', () {
      expect(painter().shouldRepaint(painter()), isFalse);
    });

    test('true when the 2nd of 4 entries changes its kg', () {
      final edited = painter(
          entries: withSecond(
              const WeightEntry('2026-10-26', 66.0, source: 'manual')));
      expect(edited.shouldRepaint(painter()), isTrue);
    });

    test('true when the 2nd of 4 entries changes its date', () {
      final edited = painter(
          entries: withSecond(
              const WeightEntry('2026-10-25', 72.0, source: 'manual')));
      expect(edited.shouldRepaint(painter()), isTrue);
    });

    test('true when the count changes', () {
      expect(painter(entries: four.sublist(1)).shouldRepaint(painter()),
          isTrue);
    });

    test('true for each paint input on its own', () {
      final base = painter();
      for (final (name, p) in [
        ('line', painter(line: const Color(0xFFF2A07B))),
        ('axis', painter(axis: const Color(0xFF38383A))),
        ('label', painter(label: const Color(0xFF98989F))),
        ('dotRing', painter(dotRing: const Color(0xFF1C1C1E))),
        ('labelStyle', painter(labelStyle: const TextStyle(fontSize: 13))),
        ('textScaler', painter(textScaler: const TextScaler.linear(2))),
        ('textDirection', painter(textDirection: TextDirection.rtl)),
        ('startLabel', painter(startLabel: 'Oct 23')),
        ('endLabel', painter(endLabel: '10月30日')),
        ('imperial', painter(imperial: true)),
      ]) {
        expect(p.shouldRepaint(base), isTrue, reason: name);
      }
    });
  });

  group('layout', () {
    test('the box grows with the (clamped) label scale', () {
      const style = TextStyle(fontSize: 11);
      final normal =
          WeightTrendPainter.preferredHeight(style, TextScaler.noScaling);
      final big = WeightTrendPainter.preferredHeight(
          style, const TextScaler.linear(3.1).clamp(maxScaleFactor: 2.0));
      expect(normal, greaterThan(WeightTrendPainter.plotHeight));
      expect(big, greaterThan(normal),
          reason: 'label bands are measured, not a fixed 14 px');
      expect(big - WeightTrendPainter.plotHeight,
          greaterThan(1.5 * (normal - WeightTrendPainter.plotHeight)),
          reason: 'the plot keeps its height; the label bands grow');
    });

    test('a year-long range with both date ticks paints without error', () {
      final year = [
        for (var i = 0; i < 365; i += 3)
          WeightEntry(
              DateTime.utc(2025, 11, 1)
                  .add(Duration(days: i))
                  .toIso8601String()
                  .substring(0, 10),
              70 + (i % 30) / 10,
              source: 'manual'),
      ];
      for (final scaler in const [
        TextScaler.noScaling,
        TextScaler.linear(2),
      ]) {
        final p = painter(
            entries: year,
            textScaler: scaler,
            startLabel: 'Nov 1, 2025',
            endLabel: 'Oct 30');
        const style = TextStyle(fontSize: 11);
        final size =
            Size(311, WeightTrendPainter.preferredHeight(style, scaler));
        final recorder = ui.PictureRecorder();
        p.paint(Canvas(recorder), size);
        recorder.endRecording().dispose();
      }
    });

    // The half-kilo domain floor lifts the lowest dot about 10 pt off the
    // baseline, and its label just under the dot was struck through by
    // the axis line ('71.6' on a typical week; run-7 E2E-1).
    group('value labels', () {
      const style = TextStyle(fontSize: 11);
      ({List<Rect> values, double baseline, double dateTop}) record(
          List<WeightEntry> entries,
          {TextScaler scaler = TextScaler.noScaling,
          double width = 311}) {
        final size = Size(width, WeightTrendPainter.preferredHeight(style, scaler));
        final canvas = _Recorder();
        painter(entries: entries, textScaler: scaler).paint(canvas, size);
        final dateTop =
            size.height - WeightTrendPainter.labelBand(style, scaler);
        return (
          values: [
            for (final r in canvas.labels)
              if (r.top < dateTop) r,
          ],
          baseline: canvas.lines.first.$1.dy,
          dateTop: dateTop,
        );
      }

      final week = [
        for (final (d, kg) in [
          // A 0.8 kg range: the domain floor pads 0.1 kg under the min,
          // about 10 pt over the baseline.
          ('2026-10-24', 72.4), ('2026-10-25', 72.1), ('2026-10-26', 72.2),
          ('2026-10-27', 71.9), ('2026-10-28', 71.8), ('2026-10-29', 72.0),
          ('2026-10-30', 71.6),
        ])
          WeightEntry(d, kg, source: 'manual'),
      ];

      for (final scaler in const [
        TextScaler.noScaling,
        TextScaler.linear(2),
      ]) {
        test('no label crosses the baseline (${scaler.scale(10) / 10}x)', () {
          for (final entries in [four, week]) {
            final r = record(entries, scaler: scaler);
            expect(r.values, hasLength(greaterThanOrEqualTo(2)));
            for (final label in r.values) {
              expect(label.top >= r.baseline || label.bottom <= r.baseline,
                  isTrue,
                  reason: '$label straddles the baseline at ${r.baseline}');
              expect(label.bottom, lessThanOrEqualTo(r.dateTop + 0.01),
                  reason: 'never in the date band');
            }
          }
        });
      }

      /// The numbers [chart] draws, the top one first.
      List<Rect> numbers(_Recorder chart,
              [TextScaler scaler = TextScaler.noScaling]) =>
          chart.labels
              .where((l) =>
                  l.top <
                  WeightTrendPainter.preferredHeight(style, scaler) -
                      WeightTrendPainter.labelBand(style, scaler))
              .toList()
            ..sort((a, b) => a.top.compareTo(b.top));

      // Today's number was always drawn, under its dot: across the line, or
      // below the baseline right under the lowest dot, whose own number then
      // had no room.
      for (final (days, width, scale) in const [
        (30, 329.0, 1.0),
        (30, 329.0, 2.0),
        (30, 256.0, 1.0),
        (90, 329.0, 1.0),
        (90, 256.0, 2.0),
        (365, 329.0, 1.0),
      ]) {
        test('$days days, $width pt wide, ${scale}x text: the highest has its '
            'number above it, the lowest its own under it, and none stands on '
            'the line', () {
          final scaler = TextScaler.linear(scale);
          final chart = draw(daily(days), width: width, scaler: scaler);
          final values = numbers(chart, scaler);
          final byHeight = [...chart.dots]
            ..sort((a, b) => a.dy.compareTo(b.dy));
          expect(values, hasLength(2),
              reason: "the latest is the card's big number");

          // The test font draws every glyph one em wide: '99.8', the
          // lowest, is four, today's '100.2' five.
          double widthOf(String text) => text.length * 11 * scale;
          Matcher at(double x, String text) => closeTo(
              (x - widthOf(text) / 2).clamp(0.0, width - widthOf(text)), 0.01);
          final [highest, lowest] = values;
          expect(highest.width, closeTo(widthOf('100.0'), 0.01));
          expect(highest.left, at(byHeight.first.dx, '100.0'));
          expect(highest.bottom, lessThan(byHeight.first.dy));
          expect(lowest.width, closeTo(widthOf('99.8'), 0.01));
          expect(lowest.left, at(byHeight.last.dx, '99.8'));
          expect(lowest.top, greaterThan(byHeight.last.dy));

          final line = chart.paths.single.computeMetrics().first;
          for (var along = 0.0; along < line.length; along += 0.5) {
            final point = line.getTangentForOffset(along)!.position;
            expect(values.any((l) => l.contains(point)), isFalse,
                reason: 'the line at $point');
          }
        });
      }

      test('of two equal lows the later one has the number', () {
        final chart = draw(const [
          WeightEntry('2026-12-15', 99.8, source: 'manual'),
          WeightEntry('2026-12-18', 101, source: 'manual'),
          WeightEntry('2026-12-21', 99.8, source: 'manual'),
        ]);
        expect(numbers(chart).last.right, closeTo(329, 0.01),
            reason: "today's, at the right edge");
      });
    });

    test('fewer than two points paint nothing (and do not throw)', () {
      final recorder = ui.PictureRecorder();
      painter(entries: four.sublist(3))
          .paint(Canvas(recorder), const Size(311, 160));
      recorder.endRecording().dispose();
    });
  });

  // C17: Body passes every stored weigh-in, and an import of 1.9.0 or
  // before stored any date text. The painter parsed each one strictly on
  // every paint, so a hand-edited '2026-11-1' threw FormatException each
  // frame, and '2026-11-00' rolled over to Oct 31 and was drawn there. Only
  // calendar days in isoDate's own form are charted now.
  group('dates that are not calendar days (C17)', () {
    const style = TextStyle(fontSize: 11);
    final size = Size(
        311, WeightTrendPainter.preferredHeight(style, TextScaler.noScaling));
    // A dot's reach (radius 3 + ring 1.5) insets the plot on both sides.
    const left = 4.5;
    final right = size.width - 4.5;

    /// The dots' centres, left to right.
    List<Offset> dots(List<WeightEntry> entries) {
      final canvas = _Recorder();
      painter(entries: entries).paint(canvas, size);
      return canvas.dots
        ..sort((a, b) => a.dx.compareTo(b.dx));
    }

    test("an imported '2026-11-1' weight is left off; the rest still paints",
        () {
      // The DAO's string order: '2026-11-1' sorts before '2026-11-10'.
      final shown = dots(const [
        WeightEntry('2026-10-24', 72.0, source: 'manual'),
        WeightEntry('2026-10-26', 72.0, source: 'manual'),
        WeightEntry('2026-11-1', 90.0, source: 'manual'),
        WeightEntry('2026-11-10', 71.6, source: 'manual'),
      ]);
      expect(shown, hasLength(3));
      expect(shown.first.dx, closeTo(left, 0.01));
      expect(shown[1].dx, closeTo(left + 2 / 17 * (right - left), 0.01),
          reason: 'Oct 26 is 2 of the 17 days from Oct 24 to Nov 10');
      expect(shown.last.dx, closeTo(right, 0.01));
      // The skipped 90 kg is not in the value domain either: the real
      // 0.4 kg range keeps its height instead of a 2-px sliver.
      expect(shown.last.dy - shown.first.dy, greaterThan(30));
    });

    test("'2026-11-00' is not drawn at Oct 31", () {
      final shown = dots(const [
        WeightEntry('2026-10-30', 72.0, source: 'manual'),
        WeightEntry('2026-11-00', 71.0, source: 'manual'),
        WeightEntry('2026-11-02', 72.0, source: 'manual'),
      ]);
      expect([for (final d in shown) d.dx],
          [closeTo(left, 0.01), closeTo(right, 0.01)]);
    });

    test('one calendar day among two weigh-ins paints nothing', () {
      final canvas = _Recorder();
      painter(entries: const [
        WeightEntry('2026-11-1', 72.0, source: 'manual'),
        WeightEntry('2026-11-05', 71.0, source: 'manual'),
      ]).paint(canvas, size);
      expect(canvas.dots, isEmpty);
      expect(canvas.lines, isEmpty);
    });
  });

  group('the 7-day average as the line', () {
    test('needs a value on every day, or on seven and on most', () {
      List<double?> days(int known, int not) =>
          [for (var i = 0; i < not; i++) null, for (var i = 0; i < known; i++) 78];
      for (final (known, not, drawn) in const [
        (0, 0, false),
        (1, 0, false),
        (2, 0, true),
        (4, 2, false),
        (6, 2, false),
        (7, 2, true),
        (20, 10, true),
        (20, 11, false),
      ]) {
        expect(
            WeightTrendPainter.drawsAverage(
                daily(known + not), days(known, not)),
            drawn,
            reason: '$known known, $not not');
      }
    });

    test('needs to reach the latest weigh-in and to cover half the time', () {
      bool drawn(List<int> backs, bool Function(int back) known) =>
          WeightTrendPainter.drawsAverage(
              log(backs), [for (final b in backs) known(b) ? 78 : null]);
      final days = [for (var b = 59; b >= 0; b--) b];
      // Back after three weeks, and after one.
      expect(drawn([for (final b in days) b + 21, 0], (b) => b > 0), isFalse);
      expect(drawn([for (final b in days) b + 7, 0], (b) => b > 0), isTrue);
      // One weigh-in long before does not count; a year of monthly ones
      // would be dots that nothing joins.
      expect(drawn([90, ...days], (b) => b < 60), isTrue);
      expect(
          drawn([for (var b = 420; b >= 90; b -= 30) b, ...days],
              (b) => b < 60),
          isFalse);
    });

    test('goes from one average to the next in one piece, over a day '
        'without one too; the weigh-ins stay as dots', () {
      final entries = [
        for (var i = 0; i < 12; i++)
          WeightEntry(isoDate(DateTime.utc(2026, 10, 1 + i)), 78 + i % 2,
              source: 'manual'),
      ];
      final canvas = _Recorder();
      WeightTrendPainter(
        entries: entries,
        averages: [for (var i = 0; i < 12; i++) i == 5 ? null : 78.5],
        line: Colors.red,
        axis: Colors.grey,
        label: Colors.black,
        textDirection: TextDirection.ltr,
      ).paint(canvas, const Size(300, 150));
      final runs = canvas.paths.single.computeMetrics().toList();
      expect(runs, hasLength(1),
          reason: 'three weigh-ins a week with one missed were scraps');
      expect(canvas.paths.single.getBounds().height, 0,
          reason: 'the average is level where the scale jumps');
      expect(canvas.dots, hasLength(2),
          reason: 'the lowest, and the highest, which is the latest');
    });

    test('a break is more than a week, and much more than was usual', () {
      List<int> pauses(List<int> backs) {
        final found = WeightTrendPainter.pausesIn(log(backs));
        return [
          for (final (i, back) in backs.indexed)
            if (found[i]) back,
        ];
      }

      final week = [for (var b = 6; b >= 0; b--) b];
      List<int> ago(int days) => [for (final b in week) b + days];
      expect(pauses(week), isEmpty);
      expect(pauses([...ago(13), 5]), [5], reason: '8 days without one');
      expect(pauses([...ago(12), 5]), isEmpty, reason: '7 days');
      expect(pauses([90, 60, 30, 0]), isEmpty, reason: 'once a month');
      expect(pauses([90, 60, 30, ...week]), isEmpty);
      expect(pauses([24, 22, 20, 17, 15, 12, 0]), isEmpty,
          reason: 'three times a week, with one week left out');
      expect(pauses([34, 32, 29, 27, 25, 22, 0]), [0]);
      expect(pauses([60, 0]), isEmpty, reason: 'no habit to break');
      // Daily, then once a month: only the first month is a hole.
      expect(pauses([...ago(120), 90, 60, 30, 0]), [90]);
    });

    test('ends before a break and does not join what came after it', () {
      final entries = log([for (var b = 59; b >= 0; b--) b + 21, 0]);
      final averages = [for (final e in entries.skip(1)) e.kg, null];
      final pauses = WeightTrendPainter.pausesIn(entries);
      expect(WeightTrendPainter.drawsAverage(entries, averages), isFalse);
      expect(
          WeightTrendPainter.drawsAverage(entries, averages, pauses), isTrue);
      for (final trend in [true, false]) {
        final canvas = _Recorder();
        WeightTrendPainter(
          entries: entries,
          averages: trend ? averages : const [],
          pauses: pauses,
          line: Colors.red,
          axis: Colors.grey,
          label: Colors.black,
          textDirection: TextDirection.ltr,
        ).paint(canvas, const Size(309, 150));
        final runs = canvas.paths.single.computeMetrics().toList();
        final last = runs.where((run) => run.length > 0).single;
        // 59 of the 80 days.
        expect(last.getTangentForOffset(last.length)!.position.dx,
            closeTo(4.5 + 300 * 59 / 80, 0.1),
            reason: 'trend: $trend');
        expect(canvas.dots.last.dx, closeTo(304.5, 0.1));
      }
    });

    test('entryAt finds the weigh-in nearest to a finger by day', () {
      const chart = WeightTrendPainter.new;
      final p = chart(
        entries: const [
          WeightEntry('2026-10-01', 78, source: 'manual'),
          WeightEntry('2026-10-1x', 78, source: 'import'),
          WeightEntry('2026-10-11', 79, source: 'manual'),
          WeightEntry('2026-10-31', 80, source: 'manual'),
        ],
        line: Colors.red,
        axis: Colors.grey,
        label: Colors.black,
        textDirection: TextDirection.ltr,
      );
      expect([for (final x in const [-5.0, 40.0, 60.0, 110.0, 190.0, 210.0, 999.0]) p.entryAt(x, 300)],
          [0, 0, 2, 2, 2, 3, 3]);
    });
  });
}
