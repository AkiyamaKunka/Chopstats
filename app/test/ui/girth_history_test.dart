// The waist, the chest and the hip on Body: a row of the Measurements card
// opens the page of that measurement (its line, how much it changed, its
// days), the row never cuts its date, and a screen reader hears one stop a
// row with the direction of the change in words.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/widgets/headings.dart';
import 'package:calorie_tracker/ui/widgets/weight_trend_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

final _now = DateTime(2026, 12, 25, 10);

FakeDao _dao(List<BodyMeasurements> measurements) => FakeDao()
  ..measurementsByDate.addAll({for (final m in measurements) m.date: m});

/// The waist once a month for two years, down 1 cm a month from 104 cm; the
/// chest twice, the hip once.
FakeDao _twoYears() => _dao([
      for (var i = 0; i < 24; i++)
        BodyMeasurements(
          DateTime.utc(2025, 1 + i, 20).toIso8601String().substring(0, 10),
          waistCm: 104.0 - i,
          chestCm: i == 3 || i == 23 ? 100.5 - i / 10 : null,
          hipCm: i == 23 ? 98 : null,
        ),
    ]);

Future<void> _pump(WidgetTester tester, FakeDao dao,
    {String lang = 'en',
    double scale = 1,
    Size size = const Size(390, 844),
    String units = 'metric'}) async {
  await tester.pumpWidget(const SizedBox());
  await pumpApp(
      tester,
      BodyScreen(
          dao: dao, settings: FakeSettings()..units = units, clock: () => _now),
      size: size,
      scale: scale,
      locale: Locale(lang));
}

Finder _key(String key) => find.byKey(Key(key));

Future<void> _open(WidgetTester tester, [String value = 'bodyWaistLatest']) async {
  await tester.tap(_key(value));
  await tester.pumpAndSettle();
  // Past the moment in which a second tap is left alone.
  await tester.pump(const Duration(milliseconds: 400));
}

String _text(WidgetTester tester, String key) {
  final text = tester.widget<Text>(_key(key));
  return (text.data ?? text.textSpan!.toPlainText()).replaceAll('\u2060', '');
}

WeightTrendPainter _chart(WidgetTester tester) => tester
    .widget<CustomPaint>(_key('girthTrendChart'))
    .painter! as WeightTrendPainter;

void main() {
  setUpAll(loadIphoneFonts);

  testWidgets('no line goes over a break in measuring, whichever range is '
      'chosen', (tester) async {
    String ago(int days) => DateTime.utc(2026, 12, 25 - days)
        .toIso8601String()
        .substring(0, 10);
    await _pump(
        tester,
        _dao([
          for (final days in const [90, 83, 76, 69, 62, 0])
            BodyMeasurements(ago(days), waistCm: 80 + days / 10),
        ]));
    await _open(tester);
    expect(_chart(tester).pauses, [false, false, false, false, true],
        reason: 'it opens on 90 days');
    await tester.tap(_key('girthRangeAll'));
    await tester.pumpAndSettle();
    expect(_chart(tester).pauses, [false, false, false, false, false, true]);
  });

  testWidgets('Waist opens its line, its change and its days, newest first',
      (tester) async {
    await _pump(tester, _twoYears());
    await _open(tester);
    expect(find.text('Waist'), findsWidgets);
    expect(_text(tester, 'girthLatest'), '81 cm');
    expect(_text(tester, 'girthLatestDate'), 'on Dec 20');
    // Once a month: 90 days hold three values, so it opens on all of them.
    expect(_chart(tester).entries, hasLength(24));
    expect(_text(tester, 'girthRangeChange'), 'Down 23 cm since Jan 20, 2025');

    await tester.tap(_key('girthRange90'));
    await tester.pumpAndSettle();
    expect([for (final e in _chart(tester).entries) e.kg], [83, 82, 81]);
    expect(_text(tester, 'girthRangeChange'), 'Down 2 cm since Oct 20');

    await tester.tap(_key('girthRange30'));
    await tester.pumpAndSettle();
    expect(_key('girthTrendChart'), findsNothing);
    expect(_text(tester, 'girthRangeFew'),
        'Measured only once in the past 30 days.');
    await tester.tap(_key('girthRange7'));
    await tester.pumpAndSettle();
    expect(_text(tester, 'girthRangeFew'),
        'Measured only once in the past 7 days.');

    List<String> row(String day) => [
          for (final text in tester.widgetList<Text>(find.descendant(
              of: _key('girthDay$day'), matching: find.byType(Text))))
            text.data ?? text.textSpan!.toPlainText(),
        ];
    expect(row('2026-12-20'), ['Sunday, Dec 20', '81 cm']);
    expect(row('2026-11-20'), ['Friday, Nov 20', '82 cm']);
    expect(
        tester.getTopLeft(_key('girthDay2026-12-20')).dy,
        lessThan(tester.getTopLeft(_key('girthDay2026-11-20')).dy));
    await tester.scrollUntilVisible(_key('girthDay2025-12-20'), 200);
    expect(row('2025-12-20'), ['Dec 20, 2025', '93 cm'],
        reason: 'a day of another year with its year');
  });

  testWidgets('a finger on the line names the day and the value',
      (tester) async {
    await _pump(tester, _twoYears());
    await _open(tester);
    await tester.tap(_key('girthRange90'));
    await tester.pumpAndSettle();
    final box = tester.getRect(_key('girthTrendChart'));
    await tester.tapAt(box.centerLeft + const Offset(6, 0));
    await tester.pumpAndSettle();
    expect(_chart(tester).pickedLabels.first, 'Tuesday, Oct 20 · 83 cm');
    await tester.tap(_key('girthRangeAll'));
    await tester.pumpAndSettle();
    expect(_chart(tester).pickedLabels, isEmpty);
    await tester.tapAt(box.centerLeft + const Offset(6, 0));
    await tester.pumpAndSettle();
    expect(_chart(tester).pickedLabels, ['Jan 20, 2025 · 104 cm']);
  });

  testWidgets('a day opens its sheet; what is saved there is on the page, and '
      'with nothing left the page closes', (tester) async {
    final dao = _dao(const [
      BodyMeasurements('2026-12-10', waistCm: 84, hipCm: 98),
      BodyMeasurements('2026-12-20', waistCm: 82.5),
    ]);
    await _pump(tester, dao);
    await _open(tester);
    expect(_text(tester, 'girthRangeChange'), 'Down 1.5 cm since Dec 10');
    expect(_key('girthRangeAll'), findsNothing, reason: 'a short log');

    Future<void> openDay(String day) async {
      await tester.ensureVisible(_key('girthDay$day'));
      await tester.tap(_key('girthDay$day'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await openDay('2026-12-20');
    await tester.enterText(_key('bodyWaistField'), '85');
    await tester.ensureVisible(_key('bodySheetSave'));
    await tester.tap(_key('bodySheetSave'));
    await tester.pumpAndSettle();
    expect(dao.measurementsByDate['2026-12-20']!.waistCm, 85);
    expect(_text(tester, 'girthLatest'), '85 cm');
    expect(_text(tester, 'girthRangeChange'), 'Up 1 cm since Dec 10');

    dao.measurementsByDate['2026-12-20'] =
        const BodyMeasurements('2026-12-20', chestCm: 100);
    await openDay('2026-12-10');
    await tester.enterText(_key('bodyWaistField'), '');
    await tester.ensureVisible(_key('bodySheetSave'));
    await tester.tap(_key('bodySheetSave'));
    await tester.pumpAndSettle();
    expect(_key('girthCard'), findsNothing);
    expect(_key('bodyMeasurementsCard'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one value has no page, and a double tap opens no day',
      (tester) async {
    await _pump(tester, _twoYears());
    await tester.tap(_key('bodyHipLatest'));
    await tester.pumpAndSettle();
    expect(_key('girthCard'), findsNothing);

    final at = tester.getCenter(_key('bodyWaistLatest'));
    await tester.tapAt(at);
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    for (final day in ['2026-12-20', '2026-11-20']) {
      await tester.tap(_key('girthDay$day'), warnIfMissed: false);
    }
    await tester.pumpAndSettle();
    expect(_key('girthCard'), findsOneWidget);
    expect(_key('bodySheetSave'), findsNothing);
  });

  testWidgets('inches: the values, the change and the numbers in the chart',
      (tester) async {
    await _pump(tester, _twoYears(), units: 'imperial');
    await _open(tester);
    expect(_text(tester, 'girthLatest'), '31.9 in');
    expect(_text(tester, 'girthRangeChange'), 'Down 9 in since Jan 20, 2025');
    expect(_chart(tester).valueText!(81), '31.9');
  });

  testWidgets('each change names its day where they count from different '
      'ones', (tester) async {
    List<String> row(String name) => [
          for (final text in tester.widgetList<Text>(find.descendant(
              of: _key('${name}Row'), matching: find.byType(Text))))
            text.data!,
        ];
    final dao = _dao(const [
      BodyMeasurements('2026-10-26', waistCm: 84, chestCm: 101, hipCm: 99),
      BodyMeasurements('2026-12-18', waistCm: 82.5),
      BodyMeasurements('2026-12-25', waistCm: 82, chestCm: 100, hipCm: 99),
    ]);
    await _pump(tester, dao);
    expect(row('bodyWaist'), ['Waist', '82 cm', '▼ 0.5 cm', 'since Dec 18']);
    expect(row('bodyChest'), ['Chest', '100 cm', '▼ 1.0 cm', 'since Oct 26']);
    expect(row('bodyHip'), ['Hip', '99 cm'], reason: 'no change to date');
    expect(_text(tester, 'bodyMeasurementsAsOf'), 'Today');
    await _pump(tester, dao, lang: 'zh');
    expect(row('bodyWaist').last, '较 12月18日');
    expect(_text(tester, 'bodyMeasurementsAsOf'), '今天');

    // From one day: once, under them.
    dao.measurementsByDate.remove('2026-12-18');
    await _pump(tester, dao);
    expect(row('bodyWaist'), ['Waist', '82 cm', '▼ 2.0 cm']);
    expect(_text(tester, 'bodyMeasurementsAsOf'),
        'Today, change since Oct 26');

    // Measured on different days, the rows have both.
    dao.measurementsByDate['2026-12-25'] =
        const BodyMeasurements('2026-12-25', waistCm: 82);
    dao.measurementsByDate['2026-12-18'] =
        const BodyMeasurements('2026-12-18', chestCm: 100);
    await _pump(tester, dao);
    expect(row('bodyWaist'),
        ['Waist', '82 cm', 'Today', '▼ 2.0 cm', 'since Oct 26']);
    expect(row('bodyChest'),
        ['Chest', '100 cm', 'on Dec 18', '▼ 1.0 cm', 'since Oct 26']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a screen reader: a heading for each card, one stop for each '
      'measurement, the change in words', (tester) async {
    final handle = tester.ensureSemantics();
    final dao = _dao(const [
      BodyMeasurements('2026-12-10', waistCm: 84, chestCm: 100),
      BodyMeasurements('2026-12-20', waistCm: 83.5, chestCm: 101, hipCm: 98),
    ]);
    dao.weightsByDate['2026-12-20'] = const WeightEntry('2026-12-20', 80);
    await _pump(tester, dao);
    final labels = spokenLabels(tester);
    expect(labels.sublist(labels.indexOf('Weight'), labels.indexOf('December 2026')), [
      'Weight',
      '80 | kg | on Dec 20 | The chart starts with your second weigh-in.',
      'Measurements',
      'Waist | 83.5 cm | down 0.5 cm',
      'Chest | 101 cm | up 1.0 cm',
      'Hip | 98 cm',
      'Dec 20, change since Dec 10',
    ]);
    for (final node in spokenNodes(tester)) {
      final data = node.getSemanticsData();
      if (data.label == 'Weight' || data.label == 'Measurements') {
        expect(data.headingLevel, sectionHeadingLevel);
      }
      if (data.label.startsWith('Waist')) {
        expect(data.flagsCollection.isButton, isTrue);
      }
      if (data.label.startsWith('Hip\n98')) {
        expect(data.flagsCollection.isButton, isFalse,
            reason: 'one value has no page');
      }
    }

    await _open(tester);
    final page = spokenLabels(tester);
    expect(
        page,
        containsAllInOrder([
          'Waist',
          '83.5 cm | on Dec 20',
          'Down 0.5 cm since Dec 10',
          'Waist chart from Dec 10 to Dec 20: largest 84 cm, smallest 83.5 cm',
          'History',
        ]));
    handle.dispose();
  });

  // '2025年1…' for a day of last year read as one of this year.
  for (final lang in ['en', 'zh']) {
    testWidgets('each row shows its whole date, on every phone ($lang)',
        (tester) async {
      final l = lookupAppLocalizations(Locale(lang));
      final dao = _dao(const [
        BodyMeasurements('2025-10-02', chestCm: 118.4, hipCm: 112.5),
        BodyMeasurements('2025-10-31', hipCm: 111.5),
        BodyMeasurements('2025-11-20', chestCm: 116.4),
        BodyMeasurements('2026-11-28', waistCm: 101.5),
        BodyMeasurements('2026-12-20', waistCm: 100.5),
      ]);
      for (final width in [320.0, 360.0, 390.0]) {
        for (final scale in [1.0, 23 / 17, 53 / 17]) {
          await _pump(tester, dao,
              lang: lang, scale: scale, size: Size(width, 1600));
          expect(tester.takeException(), isNull, reason: '$width x$scale');
          final card = find.descendant(
              of: _key('bodyMeasurementsCard'), matching: find.byType(RichText));
          for (final p in tester.renderObjectList<RenderParagraph>(card)) {
            expect(p.didExceedMaxLines, isFalse,
                reason: '"${p.text.toPlainText()}" at $width x$scale');
          }
          for (final name in [l.bodyWaist, l.bodyChest, l.bodyHip]) {
            expect(find.text(name), findsOneWidget);
          }
          await _open(tester, 'bodyChestLatest');
          expect(tester.takeException(), isNull,
              reason: 'the page at $width x$scale');
          expect(_key('girthRangeChange'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        }
      }
    }, skip: !haveIphoneFonts);
  }
}
