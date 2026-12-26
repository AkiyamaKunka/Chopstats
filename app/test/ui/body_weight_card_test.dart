// The weight card over a long log: how far back its chart goes (7, 30 or 90
// days, or All) and how that is read out, the average of the last 7 days, and
// the day the change counts from. The painter's own rules are in
// weight_trend_painter_test.dart, a page left open into another day in
// body_new_day_test.dart.
import 'dart:ui' show Tristate;

import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart' show AppSpace;
import 'package:calorie_tracker/ui/widgets/weight_trend_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

final _now = DateTime(2026, 12, 21, 9);

String _ago(int days) => isoDate(DateTime(2026, 12, 21 - days));

/// A log of [kg] by how many days ago.
FakeDao _dao(Map<int, double> kg) {
  final dao = FakeDao();
  kg.forEach((days, kg) => dao.weightsByDate[_ago(days)] =
      WeightEntry(_ago(days), kg, source: 'manual'));
  return dao;
}

/// A weigh-in on each of the last [days] days.
Map<int, double> _daily(int days) =>
    {for (var i = days - 1; i >= 0; i--) i: 78 + i / 50 + (i % 3) / 10};

Future<void> _pump(
  WidgetTester tester,
  FakeDao dao, {
  Key? key,
  Size size = const Size(393, 3000),
  Locale locale = const Locale('en'),
  double scale = 1,
  String units = 'metric',
}) =>
    pumpApp(
      tester,
      BodyScreen(
          key: key ?? UniqueKey(),
          dao: dao,
          settings: FakeSettings()..units = units,
          clock: () => _now),
      size: size,
      locale: locale,
      scale: scale,
    );

Finder _tab(Object range) => find.byKey(Key('bodyRange$range'));

Future<void> _pick(WidgetTester tester, Object range) async {
  await tester.tap(_tab(range));
  await tester.pumpAndSettle();
}

WeightTrendPainter _chart(WidgetTester tester) => tester
    .widget<CustomPaint>(find.byKey(const Key('weightTrendChart')))
    .painter! as WeightTrendPainter;

/// How many weigh-ins the chart draws, and the dates under its ends.
(int, String?, String?) _drawn(WidgetTester tester) {
  final chart = _chart(tester);
  return (chart.entries.length, chart.startLabel, chart.endLabel);
}

String _text(WidgetTester tester, String key) {
  final text = tester.widget<Text>(find.byKey(Key(key)));
  return text.data ?? text.textSpan!.toPlainText();
}

/// The average and, after a bar, its change; null when there is neither.
String? _average(WidgetTester tester) {
  final texts = [
    for (final key in const ['bodyWeightAverage', 'bodyWeightAverageChange'])
      if (find.byKey(Key(key)).evaluate().isNotEmpty) _text(tester, key),
  ];
  return texts.isEmpty ? null : texts.join(' | ');
}

void main() {
  setUpAll(loadIphoneFonts);

  group('how far back the chart goes', () {
    testWidgets('a log of 30 days has no control; a day more, and it has',
        (tester) async {
      await _pump(tester, _dao(_daily(30)));
      expect(_tab(30), findsNothing);
      expect(_drawn(tester), (30, 'Nov 22', 'Today'));
      await _pump(tester, _dao(_daily(31)));
      expect(_tab(30), findsOneWidget);
      expect(_drawn(tester), (31, 'Nov 21', 'Today'));
    });

    testWidgets('it opens on 90 days, and each range draws its own weigh-ins; '
        'the rest of the page stays as it is', (tester) async {
      await _pump(tester, _dao(_daily(120)));
      List<String?> rest() => [
            _text(tester, 'bodyWeightHeadline'),
            _text(tester, 'bodyWeightDate'),
            _text(tester, 'bodyWeightThan'),
            _average(tester),
          ];
      final before = rest();
      expect(_drawn(tester), (90, 'Sep 23', 'Today'));
      for (final (range, drawn) in const [
        (7, (7, 'Dec 15', 'Today')),
        (30, (30, 'Nov 22', 'Today')),
        ('All', (120, 'Aug 24', 'Today')),
        (90, (90, 'Sep 23', 'Today')),
      ]) {
        await _pick(tester, range);
        expect(_drawn(tester), drawn, reason: '$range');
        expect(rest(), before, reason: '$range');
        expect(find.byKey(Key('bodyDay${_ago(8)}')), findsOneWidget,
            reason: 'the list of days is not cut');
      }
    });

    testWidgets('someone who weighs in once a month sees every one first',
        (tester) async {
      await _pump(tester,
          _dao({for (var month = 0; month < 14; month++) month * 29: 80}));
      expect(_drawn(tester), (14, 'Dec 9, 2025', 'Today'));
      await _pick(tester, 90);
      expect(_drawn(tester), (4, 'Sep 25', 'Today'));
    });

    testWidgets('one old weigh-in does not flatten the new ones',
        (tester) async {
      await _pump(tester, _dao({365: 85, ..._daily(12)}));
      expect(_drawn(tester), (12, 'Dec 10', 'Today'));
    });

    for (final (lang, none, one) in const [
      (
        'en',
        'No weight logged in the past 7 days.',
        'Only one weight logged in the past 7 days.'
      ),
      ('zh', '过去 7 天没有体重记录。', '过去 7 天只有一次体重记录。'),
    ]) {
      testWidgets('$lang: a range with fewer than two says so, and the page '
          'does not move', (tester) async {
        final old = _daily(60)..removeWhere((days, _) => days < 10);
        for (final (log, says) in [
          (old, none),
          ({...old, 3: 78.0}, one),
        ]) {
          await _pump(tester, _dao(log),
              locale: Locale(lang),
              // The test font would break the line over the chart in two.
              size: Size(haveIphoneFonts ? 393 : 700, 3000));
          final height =
              tester.getSize(find.byKey(const Key('bodyWeightCard'))).height;
          await _pick(tester, 7);
          expect(find.byKey(const Key('weightTrendChart')), findsNothing);
          expect(_text(tester, 'bodyRangeFew'), says);
          expect(tester.getSize(find.byKey(const Key('bodyWeightCard'))).height,
              height);
          await _pick(tester, 30);
          expect(find.byKey(const Key('bodyRangeFew')), findsNothing);
          expect(find.byKey(const Key('weightTrendChart')), findsOneWidget);
        }
      });
    }

    testWidgets('the choice stays through a reload, and goes with the control '
        'when the older days are deleted', (tester) async {
      final key = GlobalKey<BodyScreenState>();
      final dao = _dao(_daily(31));
      await _pump(tester, dao, key: key);
      await _pick(tester, 7);
      await key.currentState!.reload();
      await tester.pumpAndSettle();
      expect(_drawn(tester), (7, 'Dec 15', 'Today'));
      dao.weightsByDate.remove(_ago(30));
      await key.currentState!.reload();
      await tester.pumpAndSettle();
      expect(_tab(7), findsNothing);
      expect(_drawn(tester), (30, 'Nov 22', 'Today'));
    });

    testWidgets('a tap that chooses another range is felt', (tester) async {
      final felt = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await _pump(tester, _dao(_daily(120)));
      await _pick(tester, 90);
      expect(felt, isEmpty, reason: 'it is chosen already');
      await _pick(tester, 7);
      expect(felt, ['HapticFeedbackType.selectionClick']);
    });

    testWidgets('VoiceOver: the card is read first, then the ranges, one of '
        'them selected, then what the chart shows', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, _dao(_daily(120)));
      final spoken = spokenLabels(tester);
      final card = spoken.indexOf('Weight') + 1;
      expect(spoken.sublist(card + 1, card + 7), [
        '7 days',
        '30 days',
        '90 days',
        'All',
        '7-day average down 1.9 kg since Sep 23',
        'Weight chart from Sep 23 to Dec 21: highest 80.0 kg, lowest 78.0 kg, '
            '7-day average from 80.0 kg to 78.1 kg',
      ]);
      bool selected(Object range) =>
          tester
              .getSemantics(_tab(range))
              .getSemanticsData()
              .flagsCollection
              .isSelected ==
          Tristate.isTrue;
      expect([for (final r in const [7, 30, 90, 'All']) selected(r)],
          [false, false, true, false]);
      await _pick(tester, 'All');
      expect([for (final r in const [7, 30, 90, 'All']) selected(r)],
          [false, false, false, true]);
      handle.dispose();
    });

    // Without it the page is read word for word the same after a tap on
    // another range: the chart is a picture, and the History list stays.
    testWidgets('VoiceOver: the chart is read as it is drawn, whichever range '
        'is chosen', (tester) async {
      final handle = tester.ensureSemantics();
      for (final (lang, units, spoken) in const [
        (
          'en',
          'metric',
          {
            7: '7-day average down 0.2 kg since Dec 15 / '
                'Weight chart from Dec 15 to Dec 21: '
                'highest 78.3 kg, lowest 78.0 kg, '
                '7-day average from 78.3 kg to 78.1 kg',
            30: '7-day average down 0.7 kg since Nov 22 / '
                'Weight chart from Nov 22 to Dec 21: '
                'highest 78.8 kg, lowest 78.0 kg, '
                '7-day average from 78.8 kg to 78.1 kg',
            'All': '7-day average down 2.4 kg since Aug 26 / '
                'Weight chart from Aug 24 to Dec 21: '
                'highest 80.6 kg, lowest 78.0 kg, '
                '7-day average from 80.5 kg to 78.1 kg',
          }
        ),
        (
          'en',
          'imperial',
          {
            7: '7-day average down 0.2 lb since Dec 15 / '
                'Weight chart from Dec 15 to Dec 21: '
                'highest 172.6 lb, lowest 172.0 lb, '
                '7-day average from 172.5 lb to 172.3 lb',
          }
        ),
        (
          'zh',
          'metric',
          {
            30: '7 天平均比 11月22日少 0.7 kg / 11月22日到12月21日的体重走势图：'
                '最高 78.8 kg，最低 78.0 kg，7 天平均从 78.8 kg 到 78.1 kg',
          }
        ),
      ]) {
        await _pump(tester, _dao(_daily(120)),
            locale: Locale(lang), units: units);
        for (final MapEntry(key: range, value: label) in spoken.entries) {
          await _pick(tester, range);
          final stops = spokenLabels(tester);
          final at = stops.lastIndexOf(lang == 'zh' ? '全部' : 'All') + 1;
          expect('${stops[at]} / ${stops[at + 1]}', label);
        }
      }
      // A log without the control has the same stop, right after the card.
      await _pump(tester, _dao(const {0: 78.4, 9: 79}));
      final stops = spokenLabels(tester);
      expect(stops[stops.indexOf('Weight') + 2],
          'Weight chart from Dec 12 to Dec 21: '
          'highest 79.0 kg, lowest 78.4 kg');
      handle.dispose();
    });

    testWidgets('VoiceOver: a range with too few weigh-ins says so by itself, '
        'and its note is read after the ranges', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(
          tester, _dao(_daily(60)..removeWhere((days, _) => days < 10)));
      await _pick(tester, 7);
      final stops = spokenLabels(tester);
      expect(stops[stops.lastIndexOf('All') + 1],
          'No weight logged in the past 7 days.');
      expect(
          stops.where((s) => s.contains('No weight logged')), hasLength(1),
          reason: 'not a part of the card, which is read before the ranges');
      expect(
          tester
              .getSemantics(find.byKey(const Key('bodyRangeFew')))
              .getSemanticsData()
              .flagsCollection
              .isLiveRegion,
          isTrue);
      handle.dispose();
    });
  });

  group('the average of the last 7 days', () {
    // (kg by days ago, units, the line)
    final cases = <(Map<int, double>, String, String?)>[
      // Two weigh-ins say no more than the scale did.
      ({0: 78, 1: 79}, 'metric', null),
      ({0: 78, 1: 79, 7: 78, 8: 78, 9: 78}, 'metric', null),
      ({0: 78, 3: 79, 6: 78}, 'metric', '78.3 kg'),
      // The week before needs three of its own.
      (
        {0: 78, 3: 79, 6: 78, 7: 80, 13: 80, 14: 80, 15: 80},
        'metric',
        '78.3 kg'
      ),
      (
        {0: 78, 3: 79, 6: 78, 7: 80, 10: 80, 13: 80},
        'metric',
        '78.3 kg | 1.7 kg less in a week'
      ),
      (
        {0: 80, 3: 80, 6: 80, 7: 78, 10: 79, 13: 78},
        'metric',
        '80.0 kg | 1.7 kg more in a week'
      ),
      // Between the two averages as printed: 78.34 and 78.36 are 78.3 and
      // 78.4, and 78.26 and 78.34 are both 78.3.
      (
        {0: 78.34, 1: 78.34, 2: 78.34, 7: 78.36, 8: 78.36, 9: 78.36},
        'metric',
        '78.3 kg | 0.1 kg less in a week'
      ),
      (
        {0: 78.26, 1: 78.26, 2: 78.26, 7: 78.34, 8: 78.34, 9: 78.34},
        'metric',
        '78.3 kg | Same as the week before'
      ),
      // 70.1 and 70.2 kg are 154.5 and 154.8 lb.
      (
        {0: 70.2, 1: 70.2, 2: 70.2, 7: 70.1, 8: 70.1, 9: 70.1},
        'imperial',
        '154.8 lb | 0.3 lb more in a week'
      ),
    ];
    for (final (log, units, line) in cases) {
      testWidgets('$log $units: "$line"', (tester) async {
        await _pump(tester, _dao(log), units: units);
        expect(_average(tester), line);
      });
    }

    testWidgets('in Chinese', (tester) async {
      const zh = Locale('zh');
      const before = {7: 78.8, 8: 78.8, 9: 78.8};
      for (final (kg, line) in const [
        (78.4, '78.4 kg | 比之前 7 天少 0.4 kg'),
        (79.0, '79.0 kg | 比之前 7 天多 0.2 kg'),
        (78.8, '78.8 kg | 和之前 7 天一样'),
      ]) {
        await _pump(tester, _dao({0: kg, 1: kg, 2: kg, ...before}),
            locale: zh);
        expect(_average(tester), line);
      }
      await _pump(tester, _dao(const {0: 78.4, 1: 78.4, 2: 78.4}), locale: zh);
      expect(_average(tester), '78.4 kg');
      expect(_text(tester, 'bodyWeightAverageLabel'), '7 天平均');
      expect(_text(tester, 'bodyWeightThan'), '和昨天一样');
    });

    testWidgets('it is of the last 7 days up to today, not up to the last '
        'weigh-in', (tester) async {
      await _pump(tester, _dao({for (var i = 5; i < 20; i++) i: 80}));
      expect(_text(tester, 'bodyWeightDate'), 'on Dec 16');
      expect(_average(tester), isNull, reason: 'two weigh-ins in them');
    });
  });

  group('what the chart says', () {
    testWidgets('back after a break, the line stays the average up to it, and '
        'the sentence is of the weigh-ins', (tester) async {
      final handle = tester.ensureSemantics();
      final log = {
        for (final MapEntry(key: days, value: kg) in _daily(60).entries)
          days + 21: kg + 4,
      };
      await _pump(tester, _dao({...log, 0: 80}));
      for (final range in const [30, 90, 'All']) {
        await _pick(tester, range);
        final chart = _chart(tester);
        expect(
            WeightTrendPainter.drawsAverage(
                chart.entries, chart.averages, chart.pauses),
            isTrue);
        expect(chart.pauses.last, isTrue);
        expect(_text(tester, 'bodyRangeChange'), startsWith('Down '));
        expect(_text(tester, 'bodyChartLineLabel'), '7-day average');
      }
      expect(_text(tester, 'bodyRangeChange'), 'Down 3.4 kg since Oct 2');
      final spoken = spokenLabels(tester);
      expect(spoken.last, isNot(contains('7-day average')));
      expect(spoken.where((s) => s.startsWith('Weight chart')).single,
          isNot(contains('average from')),
          reason: 'that one ended three weeks ago');
      // Three weigh-ins since: the average is of now again.
      await _pump(tester, _dao({...log, 0: 80, 1: 80, 2: 80}));
      expect(_text(tester, 'bodyRangeChange'),
          startsWith('7-day average down '));
      expect(find.byKey(const Key('bodyChartLineLabel')), findsNothing);
      handle.dispose();
    });

    testWidgets('a weigh-in dated tomorrow, after a flight west, is there',
        (tester) async {
      await _pump(tester, _dao(const {-1: 78}));
      expect(find.byKey(const Key('bodyEmpty')), findsNothing);
      expect(_text(tester, 'bodyWeightDate'), 'on Dec 22');
      await _pump(tester, _dao(const {-1: 78, 1: 78.6, 2: 78.2}));
      expect(_text(tester, 'bodyWeightHeadline'), '78');
      expect(_drawn(tester), (3, 'Dec 19', 'Dec 22'));
      // Its average is of the 7 days that end with it, as the line's end is.
      await _pump(tester, _dao({-1: 80, for (var i = 0; i < 9; i++) i: 78}));
      expect(_text(tester, 'bodyWeightAverage'), '78.3 kg');
      expect(_chart(tester).averages.last, closeTo(78.29, 0.01));
      // An import can hold a date years ahead: that is not the latest.
      await _pump(tester, _dao(const {-400: 90, 1: 78.6}));
      expect(_text(tester, 'bodyWeightHeadline'), '78.6');
    });

    testWidgets('over it stands how the weight changed in the range chosen, '
        'between the two ends of its line', (tester) async {
      final log = {
        for (var days = 0; days < 400; days++)
          if (days != 29) days: 74.2 + days / 40 + (days % 2) / 2,
      };
      await _pump(tester, _dao(log), units: 'imperial');
      for (final (range, line) in const [
        (7, '7-day average down 0.4 lb since Dec 15'),
        // Nothing on the first day of the 30: it counts from the next.
        (30, '7-day average down 1.5 lb since Nov 23'),
        // The log's third day is the first with an average.
        ('All', '7-day average down 22.1 lb since Nov 19, 2025'),
      ]) {
        await _pick(tester, range);
        expect(_text(tester, 'bodyRangeChange'), line);
      }
      await _pump(tester, _dao(const {0: 80, 3: 78, 9: 79}));
      expect(_text(tester, 'bodyRangeChange'), 'Up 1.0 kg since Dec 12');
      await _pump(tester, _dao(const {0: 79.02, 3: 78, 9: 79}));
      expect(_text(tester, 'bodyRangeChange'), 'No change since Dec 12',
          reason: 'the two are printed the same');
      await _pump(tester, _dao(const {0: 80, 9: 79}));
      expect(find.byKey(const Key('bodyRangeChange')), findsNothing,
          reason: 'the change is beside the weight already');
    });

    testWidgets('its line is the average once most days have one, and the '
        "average's name then has a dash of it", (tester) async {
      final dash = find.byKey(const Key('bodyAverageDash'));
      await _pump(tester, _dao(_daily(120)));
      final chart = _chart(tester);
      expect(WeightTrendPainter.drawsAverage(chart.entries, chart.averages),
          isTrue);
      expect(chart.averages, hasLength(90));
      expect(chart.averages.first, isNotNull,
          reason: 'the days before the range count too');
      expect(chart.averages.last, closeTo(78.146, 0.001));
      expect(dash, findsOneWidget);
      // Three weigh-ins: the week has an average, the first two days none.
      await _pump(tester, _dao(_daily(3)));
      expect(_average(tester), isNotNull);
      final few = _chart(tester);
      expect(WeightTrendPainter.drawsAverage(few.entries, few.averages),
          isFalse);
      expect(dash, findsNothing);
    });

    testWidgets('over the average it says how that changed, not the scale '
        'on two days', (tester) async {
      // Slowly down, and 1.2 kg too much on the scale today.
      final log = {
        for (var days = 0; days < 40; days++)
          days: 78 + days / 20 + (days == 0 ? 1.2 : 0),
      };
      await _pump(tester, _dao(log));
      await _pick(tester, 7);
      expect(_text(tester, 'bodyRangeChange'),
          '7-day average down 0.2 kg since Dec 15');
      await _pump(tester, _dao(log), locale: const Locale('zh'));
      await _pick(tester, 7);
      expect(_text(tester, 'bodyRangeChange'), '7 天平均比 12月15日少 0.2 kg');
      await _pump(tester, _dao({for (var i = 0; i < 9; i++) i: 78}));
      expect(_text(tester, 'bodyRangeChange'),
          '7-day average unchanged since Dec 15',
          reason: 'the first two days have none');
    });

    testWidgets('with no average on the card, the line is named over the '
        'chart', (tester) async {
      final dash = find.byKey(const Key('bodyAverageDash'));
      await _pump(tester, _dao({for (var i = 5; i < 60; i++) i: 80}));
      expect(_average(tester), isNull);
      expect(_text(tester, 'bodyRangeChange'), startsWith('7-day average'));
      expect(dash, findsOneWidget);
      final line = tester.getRect(dash);
      final words = tester.getRect(find.byKey(const Key('bodyRangeChange')));
      expect(line.right, lessThan(words.left));
      expect(line.center.dy, inInclusiveRange(words.top + 4, words.top + 20),
          reason: 'beside the first line');
    });

    testWidgets('some days after the last weigh-in there is still one '
        'average', (tester) async {
      await _pump(tester,
          _dao({for (var i = 3; i < 60; i++) i: 78 + i / 5}));
      expect(_average(tester), startsWith('78.9 kg'));
      expect(_chart(tester).averages.last, closeTo(78.9, 0.001));
    });

    testWidgets('a finger on it names the day under it and the weight; the '
        'same day again, or another range, puts that away', (tester) async {
      await _pump(tester, _dao(_daily(400)));
      final box = tester.getRect(find.byKey(const Key('weightTrendChart')));
      final start = box.centerLeft + const Offset(6, 0);
      List<String> said() => _chart(tester).pickedLabels;
      expect(said(), isEmpty);
      await tester.tapAt(start);
      await tester.pumpAndSettle();
      expect(said().first, 'Wednesday, Sep 23 · 80.0 kg');
      final drag = await tester.startGesture(start);
      await drag.moveBy(const Offset(40, 0));
      await drag.moveTo(box.centerRight);
      await drag.up();
      await tester.pumpAndSettle();
      expect(said().first, 'Today · 78.0 kg');
      await tester.tapAt(box.centerRight - const Offset(2, 0));
      await tester.pumpAndSettle();
      expect(said(), isEmpty);

      await tester.tapAt(start);
      await tester.pumpAndSettle();
      expect(said(), isNotEmpty);
      await _pick(tester, 'All');
      expect(said(), isEmpty);
      // A day of another year with its year.
      await tester.tapAt(start);
      await tester.pumpAndSettle();
      expect(said(), ['Nov 19, 2025 · 86.0 kg']);
    });

    testWidgets('a drag that starts on it still scrolls the page',
        (tester) async {
      await _pump(tester, _dao(_daily(60)), size: const Size(393, 700));
      await tester.drag(
          find.byKey(const Key('weightTrendChart')), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(
          tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position
              .pixels,
          greaterThan(100));
      expect(_chart(tester).picked, isNull);
    });

    testWidgets('a finger that rests on it before it scrolls names no day',
        (tester) async {
      await _pump(tester, _dao(_daily(60)), size: const Size(393, 700));
      final finger = await tester.startGesture(
          tester.getCenter(find.byKey(const Key('weightTrendChart'))));
      await tester.pump(const Duration(milliseconds: 150));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(0, -20));
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(
          tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position
              .pixels,
          greaterThan(100));
      expect(_chart(tester).picked, isNull);
    });
  });

  testWidgets('the day the change counts from is on the card, and VoiceOver '
      'reads each number with its day, then the average', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(
        tester, _dao({0: 78.4, 1: 78.8, 5: 78.9, 8: 79, 9: 79, 10: 79}));
    expect(
        spokenLabels(tester),
        containsAllInOrder([
          'Weight',
          '78.4 | kg | Today | 0.4 kg less than yesterday | '
              '78.7 kg | 7-day average | 0.3 kg less in a week',
        ]));
    await _pump(
        tester, _dao({1: 78.4, 4: 78.0, 5: 78.9, 8: 79, 9: 79, 10: 79}));
    expect(_text(tester, 'bodyWeightDate'), 'Yesterday');
    expect(_text(tester, 'bodyWeightThan'), '0.4 kg more than on Dec 17');
    await _pump(tester, _dao({0: 78.4, 380: 86.4}));
    expect(_text(tester, 'bodyWeightSince'), 'since Dec 6, 2025');
    await _pump(tester, _dao({0: 78.4}));
    expect(find.byKey(const Key('bodyWeightSince')), findsNothing);
    handle.dispose();
  });

  // Beside the number the change and its day end at the card's right edge;
  // under it, where the two do not fit on one line, they start at its left
  // edge like everything else in the card. The rule holds in any font. The
  // wide number needs the iPhone's: without them every character is as wide
  // as it is high, and '102.4 kg' alone is wider than a narrow card.
  for (final kg in const [78.0, 102.4]) {
    testWidgets('the change lines up with an edge of the card at every width '
        'and text size, beside or under $kg kg', (tester) async {
      final placed = <String>{};
      for (final lang in const ['en', 'zh']) {
        for (final before in const [1, 380]) {
          for (final width in const [320.0, 360.0, 375.0, 393.0, 700.0]) {
            for (final scale in const [1.0, 1.15, 1.3, 1.353, 1.5, 2.353]) {
              await _pump(
                tester,
                _dao({0: kg, before: kg - 0.8}),
                size: Size(width, 2000),
                locale: Locale(lang),
                scale: scale,
              );
              final why = '$lang, $before days before, $width pt, ${scale}x';
              expect(tester.takeException(), isNull, reason: why);
              Rect rect(String key) => tester.getRect(find.byKey(Key(key)));
              final inside = tester
                  .getRect(find
                      .descendant(
                          of: find.byKey(const Key('bodyWeightCard')),
                          matching: find.byType(Material))
                      .first)
                  .deflate(AppSpace.cardPadding);
              final chip = rect('bodyWeightDelta');
              final since = rect('bodyWeightSince');
              final under = chip.top >= rect('bodyWeightDate').bottom;
              for (final r in [chip, since]) {
                expect(under ? r.left : r.right,
                    closeTo(under ? inside.left : inside.right, 0.5),
                    reason: '$why, ${under ? 'under' : 'beside'} the number');
              }
              placed.add('$lang ${under ? 'under' : 'beside'}');
            }
          }
        }
      }
      expect(placed, {'en under', 'en beside', 'zh under', 'zh beside'},
          reason: 'both layouts were looked at');
    }, skip: kg > 100 && !haveIphoneFonts);
  }

  // The iOS body-size ratios: L 1.0, xxxL 1.353, AX3 2.353, AX5 3.118.
  for (final lang in const ['en', 'zh']) {
    for (final width in const [320.0, 393.0]) {
      for (final scale in const [1.0, 1.353, 2.353, 3.118]) {
        testWidgets('$lang on $width pt at ${scale}x: everything is inside '
            'the card and nothing is cut', (tester) async {
          // 300-odd pounds, and the weigh-in before the latest [gap] days
          // ago.
          Future<void> pump(int gap) => _pump(
                tester,
                _dao({
                  for (final MapEntry(key: days, value: kg)
                      in _daily(500).entries)
                    if (days == 0 || days >= gap) days: kg + 60,
                }),
                size: Size(width, 4000),
                locale: Locale(lang),
                scale: scale,
                units: 'imperial',
              );
          void check(String shown) {
            expect(tester.takeException(), isNull, reason: shown);
            final card = find.byKey(const Key('bodyWeightCard'));
            final inside = tester
                .getRect(find
                    .descendant(of: card, matching: find.byType(Material))
                    .first)
                .deflate(AppSpace.cardPadding)
                .inflate(0.5);
            for (final p in tester.renderObjectList<RenderParagraph>(
                find.descendant(of: card, matching: find.byType(RichText)))) {
              final text = '$shown: "${p.text.toPlainText()}"';
              final rect = p.localToGlobal(Offset.zero) & p.size;
              expect(rect.left, greaterThanOrEqualTo(inside.left),
                  reason: text);
              expect(rect.right, lessThanOrEqualTo(inside.right),
                  reason: text);
              expect(p.didExceedMaxLines, isFalse, reason: text);
            }
          }

          await pump(1);
          expect(_drawn(tester).$1, 90);
          check('the chart');
          expect(_average(tester), contains(' | '));
          if (scale == 1) {
            double height(String key) =>
                tester.getSize(find.byKey(Key(key))).height;
            for (final key in const [
              'bodyWeightThan',
              'bodyWeightAverageLabel',
              'bodyWeightAverageChange'
            ]) {
              expect(height(key), height('bodyWeightDate'),
                  reason: '$key is on one line');
            }
          }
          await pump(400);
          await _pick(tester, 30);
          expect(find.byKey(const Key('bodyRangeFew')), findsOneWidget);
          check('no chart');
        }, skip: !haveIphoneFonts);
      }
    }
  }
}
