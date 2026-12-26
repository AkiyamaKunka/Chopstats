// The Body page's change marks agree with the numbers it prints (bug hunt
// 2026-12-12, ui-3). The weight chip and each girth row's delta rounded
// the DIFFERENCE of the stored values, while the page prints each value
// rounded on its own (the headline, the history rows, the chart's
// labels): 72.34 then 72.36 kg printed '72.3 kg' and '72.4' beside 'no
// change', and 70.1 then 70.2 kg shown in lb printed '154.5 lb' and
// '154.8' beside '▲ +0.2 lb'. A mark now states the change between the
// two numbers as printed, in kg, lb, cm and in alike; 'no change' means
// the page prints the same number twice.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/units.dart' show lbToKg;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  const day1 = '2026-12-10';
  const day2 = '2026-12-11';

  /// The Body page on [day2] (or on [now]'s day), in [units].
  Future<FakeDao> pump(WidgetTester tester,
      {FakeDao? dao,
      Map<String, double> weights = const {},
      List<BodyMeasurements> measurements = const [],
      String units = 'metric',
      DateTime? now}) async {
    final clock = now ?? DateTime(2026, 12, 11, 10);
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    dao ??= FakeDao();
    weights.forEach((date, kg) =>
        dao!.weightsByDate[date] = WeightEntry(date, kg, source: 'manual'));
    for (final m in measurements) {
      dao.measurementsByDate[m.date] = m;
    }
    await tester.pumpWidget(MaterialApp(
        home: BodyScreen(
            key: UniqueKey(),
            dao: dao,
            settings: FakeSettings()..units = units,
            clock: () => clock)));
    await tester.pumpAndSettle();
    return dao;
  }

  String headline(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('bodyWeightHeadline'))).data!;

  String chip(WidgetTester tester) => tester
      .widget<Text>(find.descendant(
          of: find.byKey(const Key('bodyWeightDelta')),
          matching: find.byType(Text)))
      .data!;

  /// The values line of [date]'s history row ('72.3 kg', 'W 31.5', a
  /// no-break space after the W).
  String history(WidgetTester tester, String date) => tester
      .widgetList<Text>(find.descendant(
          of: find.byKey(Key('bodyDay$date')), matching: find.byType(Text)))
      .last
      .data!;

  /// The ▲/▼ marks in the [metric] row ('bodyWaist', …).
  List<String> girthDeltas(WidgetTester tester, String metric) => tester
      .widgetList<Text>(find.descendant(
          of: find.byKey(Key('${metric}Row')), matching: find.byType(Text)))
      .map((t) => t.data!)
      .where((s) => s.startsWith('▲') || s.startsWith('▼'))
      .toList();

  group('the weight chip', () {
    // (stored before, stored now, units, the earlier row, the headline,
    // the chip)
    final cases = [
      // Two decimals, as typed from a scale.
      (72.34, 72.36, 'metric', '72.3 kg', '72.4', '▲ +0.1 kg'),
      (72.36, 72.34, 'metric', '72.4 kg', '72.3', '▼ 0.1 kg'),
      // Each value rounds on its own: 72.35 prints 72.3, 72.45 72.5.
      (72.35, 72.45, 'metric', '72.3 kg', '72.5', '▲ +0.2 kg'),
      // The same number printed twice is no change, whatever the raw
      // difference rounds to.
      (72.26, 72.34, 'metric', '72.3 kg', '72.3', 'no change'),
      // Weigh-ins in kg, shown in lb.
      (70.1, 70.2, 'imperial', '154.5 lb', '154.8', '▲ +0.3 lb'),
      // Weigh-ins typed in lb, shown in kg (the Chinese UI is always kg).
      (lbToKg(160.1), lbToKg(160.2), 'metric', '72.6 kg', '72.7',
          '▲ +0.1 kg'),
      // Unchanged: an ordinary drop.
      (82.4, 81.6, 'metric', '82.4 kg', '81.6', '▼ 0.8 kg'),
    ];
    for (final (before, now, units, row, head, expected) in cases) {
      testWidgets('$row then $head: "$expected"', (tester) async {
        await pump(tester,
            weights: {day1: before, day2: now}, units: units);
        expect(history(tester, day1), row);
        expect(headline(tester), head);
        expect(chip(tester), expected,
            reason: 'the change between the two numbers on the page');
      });
    }

    testWidgets('two decimals typed into the Log sheet', (tester) async {
      // The sheet stores what was typed: the page then prints both days
      // rounded, and the chip follows what it prints.
      final dao = FakeDao();
      Future<void> logOn(DateTime now, String kg) async {
        await pump(tester, dao: dao, now: now);
        await tester.tap(find.byKey(const Key('logBodyButton')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('bodyWeightField')), kg);
        await tester.tap(find.byKey(const Key('bodySheetSave')));
        await tester.pumpAndSettle();
      }

      await logOn(DateTime(2026, 12, 10, 8), '72.34');
      await logOn(DateTime(2026, 12, 11, 8), '72.36');
      expect(dao.weightsByDate[day1]!.kg, 72.34);
      expect(dao.weightsByDate[day2]!.kg, 72.36);
      expect(history(tester, day1), '72.3 kg');
      expect(headline(tester), '72.4');
      expect(chip(tester), '▲ +0.1 kg');
    });
  });

  group("a girth row's mark", () {
    // (stored before, stored now, units, the earlier row, the latest
    // value, the marks)
    const cases = [
      // Waists in cm, shown in inches.
      (80.1, 80.2, 'imperial', 'W\u00A031.5', '31.6 in', ['▲ +0.1 in']),
      // Two decimals.
      (80.04, 80.06, 'metric', 'W\u00A080.0', '80.1 cm', ['▲ +0.1 cm']),
      (80.06, 80.04, 'metric', 'W\u00A080.1', '80.0 cm', ['▼ 0.1 cm']),
      // The same number printed twice: no mark.
      (80.06, 80.14, 'metric', 'W\u00A080.1', '80.1 cm', <String>[]),
      // Unchanged: an ordinary drop.
      (84.0, 83.5, 'metric', 'W\u00A084', '83.5 cm', ['▼ 0.5 cm']),
    ];
    for (final (before, now, units, row, latest, expected) in cases) {
      testWidgets('$row then $latest: $expected', (tester) async {
        await pump(tester, measurements: [
          BodyMeasurements(day1, waistCm: before),
          BodyMeasurements(day2, waistCm: now),
        ], units: units);
        expect(history(tester, day1), row);
        expect(
            tester.widget<Text>(find.byKey(const Key('bodyWaistLatest'))).data,
            latest);
        expect(girthDeltas(tester, 'bodyWaist'), expected,
            reason: 'the change between the two numbers on the page');
      });
    }
  });
}
