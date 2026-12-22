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
      expect(_drawn(tester), (30, 'Nov 22', 'Dec 21'));
      await _pump(tester, _dao(_daily(31)));
      expect(_tab(30), findsOneWidget);
      expect(_drawn(tester), (31, 'Nov 21', 'Dec 21'));
    });

    testWidgets('it opens on 90 days, and each range draws its own weigh-ins; '
        'the rest of the page stays as it is', (tester) async {
      await _pump(tester, _dao(_daily(120)));
      List<String?> rest() => [
            _text(tester, 'bodyWeightHeadline'),
            _text(tester, 'bodyWeightDate'),
            _text(tester, 'bodyWeightSince'),
            _average(tester),
          ];
      final before = rest();
      expect(_drawn(tester), (90, 'Sep 23', 'Dec 21'));
      for (final (range, drawn) in const [
        (7, (7, 'Dec 15', 'Dec 21')),
        (30, (30, 'Nov 22', 'Dec 21')),
        ('All', (120, 'Aug 24', 'Dec 21')),
        (90, (90, 'Sep 23', 'Dec 21')),
      ]) {
        await _pick(tester, range);
        expect(_drawn(tester), drawn, reason: '$range');
        expect(rest(), before, reason: '$range');
        expect(find.byKey(Key('bodyDay${_ago(8)}')), findsOneWidget,
            reason: 'the History list is not cut');
      }
    });

    testWidgets('someone who weighs in once a month sees every one first',
        (tester) async {
      await _pump(tester,
          _dao({for (var month = 0; month < 14; month++) month * 29: 80}));
      expect(_drawn(tester), (14, 'Dec 9, 2025', 'Dec 21'));
      await _pick(tester, 90);
      expect(_drawn(tester), (4, 'Sep 25', 'Dec 21'));
    });

    testWidgets('one old weigh-in does not flatten the new ones',
        (tester) async {
      await _pump(tester, _dao({365: 85, ..._daily(12)}));
      expect(_drawn(tester), (12, 'Dec 10', 'Dec 21'));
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
          await _pump(tester, _dao(log), locale: Locale(lang));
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
      expect(_drawn(tester), (7, 'Dec 15', 'Dec 21'));
      dao.weightsByDate.remove(_ago(30));
      await key.currentState!.reload();
      await tester.pumpAndSettle();
      expect(_tab(7), findsNothing);
      expect(_drawn(tester), (30, 'Nov 22', 'Dec 21'));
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
      final card = spoken.indexWhere((s) => s.startsWith('Weight | '));
      expect(spoken.sublist(card + 1, card + 6), [
        '7 days',
        '30 days',
        '90 days',
        'All',
        'Weight chart from Sep 23 to Dec 21: highest 80.0 kg, lowest 78.0 kg',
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
            7: 'Weight chart from Dec 15 to Dec 21: '
                'highest 78.3 kg, lowest 78.0 kg',
            30: 'Weight chart from Nov 22 to Dec 21: '
                'highest 78.8 kg, lowest 78.0 kg',
            'All': 'Weight chart from Aug 24 to Dec 21: '
                'highest 80.6 kg, lowest 78.0 kg',
          }
        ),
        (
          'en',
          'imperial',
          {
            7: 'Weight chart from Dec 15 to Dec 21: '
                'highest 172.6 lb, lowest 172.0 lb',
          }
        ),
        (
          'zh',
          'metric',
          {30: '11月22日到12月21日的体重走势图：最高 78.8 kg，最低 78.0 kg'}
        ),
      ]) {
        await _pump(tester, _dao(_daily(120)),
            locale: Locale(lang), units: units);
        for (final MapEntry(key: range, value: label) in spoken.entries) {
          await _pick(tester, range);
          final stops = spokenLabels(tester);
          expect(stops[stops.lastIndexOf(lang == 'zh' ? '全部' : 'All') + 1],
              label);
        }
      }
      // A log without the control has the same stop, right after the card.
      await _pump(tester, _dao(const {0: 78.4, 9: 79}));
      final stops = spokenLabels(tester);
      expect(stops[stops.indexWhere((s) => s.startsWith('Weight | ')) + 1],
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
      ({0: 78, 3: 79, 6: 78}, 'metric', '7-day average: 78.3 kg'),
      // The week before needs three of its own.
      (
        {0: 78, 3: 79, 6: 78, 7: 80, 13: 80, 14: 80, 15: 80},
        'metric',
        '7-day average: 78.3 kg'
      ),
      (
        {0: 78, 3: 79, 6: 78, 7: 80, 10: 80, 13: 80},
        'metric',
        '7-day average: 78.3 kg | down 1.7 kg from the 7 days before'
      ),
      (
        {0: 80, 3: 80, 6: 80, 7: 78, 10: 79, 13: 78},
        'metric',
        '7-day average: 80.0 kg | up 1.7 kg from the 7 days before'
      ),
      // Between the two averages as printed: 78.34 and 78.36 are 78.3 and
      // 78.4, and 78.26 and 78.34 are both 78.3.
      (
        {0: 78.34, 1: 78.34, 2: 78.34, 7: 78.36, 8: 78.36, 9: 78.36},
        'metric',
        '7-day average: 78.3 kg | down 0.1 kg from the 7 days before'
      ),
      (
        {0: 78.26, 1: 78.26, 2: 78.26, 7: 78.34, 8: 78.34, 9: 78.34},
        'metric',
        '7-day average: 78.3 kg | the same as the 7 days before'
      ),
      // 70.1 and 70.2 kg are 154.5 and 154.8 lb.
      (
        {0: 70.2, 1: 70.2, 2: 70.2, 7: 70.1, 8: 70.1, 9: 70.1},
        'imperial',
        '7-day average: 154.8 lb | up 0.3 lb from the 7 days before'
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
        (78.4, '最近 7 天平均 78.4 kg | 比之前 7 天少 0.4 kg'),
        (79.0, '最近 7 天平均 79.0 kg | 比之前 7 天多 0.2 kg'),
        (78.8, '最近 7 天平均 78.8 kg | 和之前 7 天一样'),
      ]) {
        await _pump(tester, _dao({0: kg, 1: kg, 2: kg, ...before}),
            locale: zh);
        expect(_average(tester), line);
      }
      await _pump(tester, _dao(const {0: 78.4, 1: 78.4, 2: 78.4}), locale: zh);
      expect(_average(tester), '最近 7 天平均 78.4 kg');
      expect(_text(tester, 'bodyWeightSince'), '较 12月20日');
    });

    testWidgets('it is of the last 7 days up to today, not up to the last '
        'weigh-in', (tester) async {
      await _pump(tester, _dao({for (var i = 5; i < 20; i++) i: 80}));
      expect(_text(tester, 'bodyWeightDate'), 'on Dec 16');
      expect(_average(tester), isNull, reason: 'two weigh-ins in them');
    });
  });

  testWidgets('the day the change counts from is on the card, and VoiceOver '
      'reads each number with its day, then the average', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(
        tester, _dao({0: 78.4, 1: 78.8, 5: 78.9, 8: 79, 9: 79, 10: 79}));
    expect(_text(tester, 'bodyWeightSince'), 'since Dec 20');
    expect(
        spokenLabels(tester),
        contains('Weight | 78.4 | kg | on Dec 21 | ▼ 0.4 kg | since Dec 20 | '
            '7-day average: 78.7 kg | down 0.3 kg from the 7 days before'));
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
              'bodyWeightAverage',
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
