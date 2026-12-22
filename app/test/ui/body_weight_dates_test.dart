// Body's weight card reads weigh-ins on calendar days only (C17). An import
// of 1.9.0 or before stored any date text, so a weigh-in can be dated
// '2026-11-1', and as text that sorts after '2026-10-26' and before
// '2026-11-10'. The chart skips a date that is not a calendar day
// (WeightTrendPainter, C17's chart half), but the card read the stored list
// as it came: such a weigh-in became the headline and its date line, the
// earlier weigh-in the chip measured from, a chart date label, and a second
// point that drew a chart box with nothing in it. The card now reads what
// the chart reads, by the painter's rule; the weigh-in keeps its History
// row, where it can be opened and deleted.
// The measurements card reads the same days (its group below), and a date
// needs a four-digit year: DateTime takes five and six.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/widgets/weight_trend_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  final clock = DateTime(2026, 11, 12, 10);

  Future<void> pump(WidgetTester tester,
      {Map<String, double> weights = const {},
      List<BodyMeasurements> measurements = const []}) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dao = FakeDao();
    weights.forEach((date, kg) =>
        dao.weightsByDate[date] = WeightEntry(date, kg, source: 'import'));
    for (final m in measurements) {
      dao.measurementsByDate[m.date] = m;
    }
    await tester.pumpWidget(MaterialApp(
        home: BodyScreen(key: UniqueKey(), dao: dao, clock: () => clock)));
    await tester.pumpAndSettle();
  }

  String text(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  String chip(WidgetTester tester) => tester
      .widget<Text>(find.descendant(
          of: find.byKey(const Key('bodyWeightDelta')),
          matching: find.byType(Text)))
      .data!;

  String chipSince(WidgetTester tester) => tester
      .widget<Tooltip>(find.descendant(
          of: find.byKey(const Key('bodyWeightDelta')),
          matching: find.byType(Tooltip)))
      .message!;

  WeightTrendPainter chart(WidgetTester tester) => tester
      .widget<CustomPaint>(find.byKey(const Key('weightTrendChart')))
      .painter! as WeightTrendPainter;

  group('weigh-ins dated other than a calendar day (C17)', () {
    testWidgets(
        "'2026-11-1' sorting last is not the headline, the chip's base or "
        "the end label, and '2026-1-5' sorting first is not the start "
        'label', (tester) async {
      await pump(tester, weights: {
        '2026-1-5': 80.0,
        '2026-10-24': 72.0,
        '2026-10-26': 71.5,
        '2026-11-1': 90.0,
      });
      expect(tester.takeException(), isNull);
      expect(text(tester, 'bodyWeightHeadline'), '71.5');
      expect(text(tester, 'bodyWeightDate'), 'on Oct 26');
      expect(chip(tester), '▼ 0.5 kg');
      expect(chipSince(tester), 'since Oct 24');
      final painter = chart(tester);
      expect([for (final e in painter.entries) e.date],
          ['2026-10-24', '2026-10-26']);
      expect(painter.startLabel, 'Oct 24');
      expect(painter.endLabel, 'Oct 26');
      // Each keeps its History row, labelled as stored.
      expect(find.byKey(const Key('bodyDay2026-11-1')), findsOneWidget);
      expect(find.byKey(const Key('bodyDay2026-1-5')), findsOneWidget);
    });

    testWidgets(
        "'2026-11-1' between calendar days is not the chip's earlier "
        'weigh-in', (tester) async {
      await pump(tester, weights: {
        '2026-10-24': 72.0,
        '2026-11-1': 90.0,
        '2026-11-10': 71.6,
      });
      expect(tester.takeException(), isNull);
      expect(text(tester, 'bodyWeightHeadline'), '71.6');
      expect(text(tester, 'bodyWeightDate'), 'on Nov 10');
      expect(chip(tester), '▼ 0.4 kg');
      expect(chipSince(tester), 'since Oct 24');
      final painter = chart(tester);
      expect([for (final e in painter.entries) e.date],
          ['2026-10-24', '2026-11-10']);
      expect(painter.startLabel, 'Oct 24');
      expect(painter.endLabel, 'Nov 10');
    });

    testWidgets('one calendar day among two weigh-ins: no chip, no chart box',
        (tester) async {
      await pump(tester, weights: {'2026-10-26': 71.5, '2026-11-1': 90.0});
      expect(tester.takeException(), isNull);
      expect(text(tester, 'bodyWeightHeadline'), '71.5');
      expect(text(tester, 'bodyWeightDate'), 'on Oct 26');
      expect(find.byKey(const Key('bodyWeightDelta')), findsNothing);
      expect(find.byKey(const Key('weightTrendChart')), findsNothing,
          reason: 'one point is not a trend; the box drew nothing');
    });

    testWidgets(
        'no calendar day at all: no weight card and no exception; the rows '
        'stay in History', (tester) async {
      await pump(tester, weights: {'2026-11-1': 90.0, '2026-11-00': 91.0});
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('bodyWeightCard')), findsNothing);
      expect(find.byKey(const Key('bodyWeightHeadline')), findsNothing);
      expect(find.byKey(const Key('weightTrendChart')), findsNothing);
      expect(find.byKey(const Key('bodyDay2026-11-1')), findsOneWidget);
      expect(find.byKey(const Key('bodyDay2026-11-00')), findsOneWidget);
      expect(find.byKey(const Key('logBodyButton')), findsOneWidget);
    });

    testWidgets(
        "a five-digit year ('20026-11-05') is not a calendar day of the card: "
        'it sorts first as text but is a day 18,000 years on', (tester) async {
      // DateTime.parse takes 4- to 6-digit years and isoDate prints them
      // back, so the round trip alone let it through: it was the chart's
      // start label, as stored, and its first point.
      await pump(tester, weights: {
        '20026-11-05': 95.0,
        '2026-10-24': 72.0,
        '2026-10-26': 71.5,
      });
      expect(tester.takeException(), isNull);
      expect(text(tester, 'bodyWeightHeadline'), '71.5');
      expect(chip(tester), '▼ 0.5 kg');
      expect(chipSince(tester), 'since Oct 24');
      final painter = chart(tester);
      expect([for (final e in painter.entries) e.date],
          ['2026-10-24', '2026-10-26']);
      expect(painter.startLabel, 'Oct 24');
      expect(painter.endLabel, 'Oct 26');
      expect(find.byKey(const Key('bodyDay20026-11-05')), findsOneWidget);
    });

    testWidgets(
        'no calendar day at all: the measurements card sits where it does '
        'with no weigh-ins', (tester) async {
      const waist = BodyMeasurements('2026-11-10', waistCm: 84);
      await pump(tester, measurements: const [waist]);
      final alone =
          tester.getTopLeft(find.byKey(const Key('bodyMeasurementsCard')));
      await pump(tester,
          weights: {'2026-11-1': 90.0}, measurements: const [waist]);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('bodyWeightCard')), findsNothing);
      expect(tester.getTopLeft(find.byKey(const Key('bodyMeasurementsCard'))),
          alone,
          reason: 'no gap is left for a weight card that is not drawn');
    });
  });

  // The measurements card had the same fault: each girth's latest and
  // previous value were the last two of the list as stored, so the delta's
  // direction flipped and the footnote printed the stored text.
  group('measurements dated other than a calendar day (C17)', () {
    List<String> deltas(WidgetTester tester, String metric) => tester
        .widgetList<Text>(find.descendant(
            of: find.byKey(Key('${metric}Row')), matching: find.byType(Text)))
        .map((t) => t.data!)
        .where((s) => s.startsWith('▲') || s.startsWith('▼'))
        .toList();

    testWidgets(
        "'2026-11-1' between calendar days is not the waist's earlier value",
        (tester) async {
      await pump(tester, measurements: const [
        BodyMeasurements('2026-10-26', waistCm: 80),
        BodyMeasurements('2026-11-1', waistCm: 95),
        BodyMeasurements('2026-11-10', waistCm: 81),
      ]);
      expect(tester.takeException(), isNull);
      expect(text(tester, 'bodyWaistLatest'), '81 cm');
      expect(deltas(tester, 'bodyWaist'), ['▲ +1.0'],
          reason: 'up 1 cm since Oct 26, not down 14 since the import');
      expect(text(tester, 'bodyMeasurementsAsOf'), 'as of Nov 10');
      expect(find.byKey(const Key('bodyDay2026-11-1')), findsOneWidget);
    });

    testWidgets(
        "'2026-11-1' sorting last is not the latest value, nor the footnote's "
        'date', (tester) async {
      await pump(tester, measurements: const [
        BodyMeasurements('2026-10-26', waistCm: 80),
        BodyMeasurements('2026-11-1', waistCm: 95),
      ]);
      expect(tester.takeException(), isNull);
      expect(text(tester, 'bodyWaistLatest'), '80 cm');
      expect(deltas(tester, 'bodyWaist'), isEmpty);
      expect(text(tester, 'bodyMeasurementsAsOf'), 'as of Oct 26');
      expect(
          find.descendant(
              of: find.byKey(const Key('bodyMeasurementsCard')),
              matching: find.textContaining('2026-11-1')),
          findsNothing,
          reason: 'the stored text is not a date the card prints');
      // Its History row keeps it, labelled as stored.
      expect(find.byKey(const Key('bodyDay2026-11-1')), findsOneWidget);
    });

    testWidgets("a five-digit year is not the waist's earlier value",
        (tester) async {
      await pump(tester, measurements: const [
        BodyMeasurements('20026-11-05', waistCm: 95),
        BodyMeasurements('2026-10-26', waistCm: 80),
      ]);
      expect(tester.takeException(), isNull);
      expect(text(tester, 'bodyWaistLatest'), '80 cm');
      expect(deltas(tester, 'bodyWaist'), isEmpty);
      expect(text(tester, 'bodyMeasurementsAsOf'), 'as of Oct 26');
    });

    testWidgets(
        'no calendar day at all: no measurements card, the rows stay in '
        'History, and the History section sits where it does without one',
        (tester) async {
      await pump(tester, weights: {'2026-11-10': 71.6});
      final alone =
          tester.getTopLeft(find.byKey(const Key('bodyDay2026-11-10')));
      await pump(tester, weights: {'2026-11-10': 71.6}, measurements: const [
        BodyMeasurements('2026-11-1', waistCm: 95),
        BodyMeasurements('2026-11-00', hipCm: 99),
      ]);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('bodyWeightCard')), findsOneWidget);
      expect(find.byKey(const Key('bodyMeasurementsCard')), findsNothing);
      expect(find.byKey(const Key('bodyDay2026-11-1')), findsOneWidget);
      expect(find.byKey(const Key('bodyDay2026-11-00')), findsOneWidget);
      // Newest first by text: '2026-11-10' still heads the list.
      expect(tester.getTopLeft(find.byKey(const Key('bodyDay2026-11-10'))),
          alone,
          reason: 'no gap is left for a measurements card not drawn');
    });
  });
}
