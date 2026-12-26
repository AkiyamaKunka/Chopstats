// History's ranges: 7 days, 30 days, 90 days and All, and the page of one
// week or month. Which bar or row stands for what is pure and tested in
// test/core/history_logic_test.dart; here is what the screen reads, when,
// and what it shows while it reads, when it cannot, and when there is
// nothing.
import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:calorie_tracker/core/coerce.dart' show addCalendarDays, isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/screens/history_period_screen.dart';
import 'package:calorie_tracker/ui/screens/history_screen.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart';
import 'package:calorie_tracker/ui/widgets/history_body.dart';
import 'package:calorie_tracker/ui/widgets/macro_chart.dart';
import 'package:calorie_tracker/ui/widgets/states.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';
import 'theme_contrast_test.dart' show contrast;

/// A Monday, past midday.
final _now = DateTime(2026, 12, 21, 15);

Meal _meal(String date, num kcal,
        {num protein = 0,
        num carbs = 0,
        num fat = 0,
        bool food = true,
        String name = 'Lunch'}) =>
    Meal(
      id: 0,
      date: date,
      time: '12:00 PM',
      timestamp: '${date}T12:00:00',
      source: 'app_manual',
      imageHash: 'h$date$kcal',
      analysis: {
        'is_food': food,
        'meal_description': name,
        'total_calories': kcal,
        'total_protein_g': protein,
        'total_carbs_g': carbs,
        'total_fat_g': fat,
      },
    );

/// Notes each read's dates ('from..to', nothing for no bound), and holds
/// one back or fails it when asked.
class _Dao extends FakeDao {
  _Dao([Iterable<Meal> meals = const []]) {
    meals.forEach(put);
  }

  final List<String> reads = [];

  /// Read by its first date ('' for All) → when it may answer.
  final Map<String, Completer<void>> held = {};
  bool fail = false;

  @override
  Future<List<DayIntake>> dayIntakes({String? from, String? to}) async {
    reads.add('${from ?? ''}..${to ?? ''}');
    if (fail) throw StateError('disk I/O error');
    await held[from ?? '']?.future;
    return super.dayIntakes(from: from, to: to);
  }
}

/// 1,000 kcal on every day of [count] up to 21 December 2026.
List<Meal> _daily(int count, {num kcal = 1000}) => [
      for (var i = 0; i < count; i++)
        _meal(isoDate(DateTime(2026, 12, 21 - i)), kcal),
    ];

Finder _segment(Object range) => find.byKey(Key('historyRange$range'));
Finder _day(String date) => find.byKey(Key('historyDay$date'));
Finder _title(String text) => find.descendant(
    of: find.byType(SliverAppBar), matching: find.text(text));

CalorieTrendChart _chart(WidgetTester tester) =>
    tester.widget(find.byType(CalorieTrendChart));

/// What stands under the chart's first and last bar.
(String?, String?) _ends(WidgetTester tester) {
  final painter = tester
      .widget<CustomPaint>(find.byKey(const Key('calorieTrendChart')))
      .painter as dynamic;
  return (painter.startLabel as String?, painter.endLabel as String?);
}

String _average(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const Key('historyAverage')))
    .textSpan!
    .toPlainText();

/// How much of its length the thin bar of [row] fills.
double _filled(WidgetTester tester, Finder row) => tester
    .widget<FractionallySizedBox>(
        find.descendant(of: row, matching: find.byType(FractionallySizedBox)))
    .widthFactor!;

/// The place the list gives [row] among its rows, for a screen reader.
int? _place(WidgetTester tester, Finder row) {
  SemanticsNode? node = tester.getSemantics(row);
  while (node != null && node.indexInParent == null) {
    node = node.parent;
  }
  return node?.indexInParent;
}

/// The range the control shows as chosen.
Object? _chosen(WidgetTester tester) {
  final on = [
    for (final range in const [7, 30, 90, 'All'])
      if (tester
              .getSemantics(_segment(range))
              .getSemanticsData()
              .flagsCollection
              .isSelected ==
          Tristate.isTrue)
        range,
  ];
  expect(on, hasLength(1), reason: 'one range at a time');
  return on.single;
}

Future<void> _pick(WidgetTester tester, Object range) async {
  await tester.tap(_segment(range));
  await tester.pumpAndSettle();
}

/// What the chart's chosen bar says, in the average's place.
final _reading = find.byKey(const Key('historyChosen'));

/// Opens what bar [i] stands for: of many bars the first tap only reads one.
Future<void> _openBar(WidgetTester tester, int i) async {
  await _tapBar(tester, i);
  if (_reading.evaluate().isEmpty) return;
  await tester.tap(_reading);
  await tester.pumpAndSettle();
}

/// Taps bar [i] of the chart on screen.
Future<void> _tapBar(WidgetTester tester, int i) async {
  final rect = tester.getRect(find.byKey(const Key('calorieTrendChart')));
  final slot = rect.width / _chart(tester).dayTotals.length;
  await tester.tapAt(Offset(rect.left + slot * (i + 0.5), rect.center.dy));
  await tester.pumpAndSettle();
}

/// A clock that reads [start] now and runs with the test's fake time.
DateTime Function() _runningClock(WidgetTester tester, DateTime start) {
  final origin = tester.binding.clock.now();
  return () => start.add(tester.binding.clock.now().difference(origin));
}

Future<void> _pumpHistory(
  WidgetTester tester,
  _Dao dao, {
  Key? key,
  DateTime Function()? clock,
  Size size = const Size(800, 5000),
  Locale locale = const Locale('en'),
  double scale = 1,
  Brightness brightness = Brightness.light,
}) =>
    pumpApp(
      tester,
      Scaffold(
          body: HistoryScreen(key: key, dao: dao, clock: clock ?? () => _now)),
      size: size,
      locale: locale,
      scale: scale,
      brightness: brightness,
    );

void main() {
  setUpAll(loadIphoneFonts);

  group('the ranges', () {
    testWidgets('30 days first; each reads its own dates and as many before '
        'them, in one read, and All only when it is chosen', (tester) async {
      final handle = tester.ensureSemantics();
      final dao = _Dao(_daily(3));
      await _pumpHistory(tester, dao);
      expect(_chosen(tester), 30);
      expect(dao.reads, ['2026-10-23..2026-12-22']);

      await _pick(tester, 7);
      expect(_chosen(tester), 7);
      await _pick(tester, 90);
      expect(_chosen(tester), 90);
      await _pick(tester, 'All');
      expect(_chosen(tester), 'All');
      expect(dao.reads.skip(1), [
        '2026-12-08..2026-12-22',
        '2026-06-25..2026-12-22',
        '..',
      ]);

      await _pick(tester, 'All');
      expect(dao.reads, hasLength(4), reason: 'it is chosen already');
      handle.dispose();
    });

    testWidgets('a range has its own days and its own average', (tester) async {
      final dao = _Dao([
        _meal('2026-12-20', 1000),
        _meal('2026-12-10', 2000),
        _meal('2026-10-30', 6000),
      ]);
      await _pumpHistory(tester, dao);
      expect(_average(tester), 'Average: ~1,500 kcal / day');

      await _pick(tester, 7);
      expect(_average(tester), 'Average: ~1,000 kcal / day');
      expect(_day('2026-12-10'), findsNothing);

      await _pick(tester, 90);
      expect(_average(tester), 'Average: ~3,000 kcal / day');
      expect(_day('2026-10-30'), findsOneWidget);
    });

    testWidgets('ten days of meals look the same in 30 days, 90 days and All',
        (tester) async {
      await _pumpHistory(tester, _Dao(_daily(10)));
      final days = _chart(tester).dayTotals;
      expect(days, hasLength(10));
      for (final range in const [90, 'All']) {
        await _pick(tester, range);
        expect(_chart(tester).dayTotals, days);
        expect(find.textContaining('Each bar is'), findsNothing);
        expect(find.byType(SliverGroupedSection), findsOneWidget);
      }
    });

    testWidgets('the choice stays through a reload and midnight',
        (tester) async {
      final handle = tester.ensureSemantics();
      final clock = _runningClock(tester, DateTime(2026, 12, 21, 23, 58));
      final dao = _Dao(_daily(3));
      final key = GlobalKey<HistoryScreenState>();
      await _pumpHistory(tester, dao, key: key, clock: clock);
      await _pick(tester, 7);
      await key.currentState!.reload();
      await tester.pumpAndSettle();
      expect(_chosen(tester), 7);
      dao.reads.clear();
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
      expect(_chosen(tester), 7);
      expect(dao.reads, ['2026-12-09..2026-12-23']);
      expect(find.descendant(of: _day('2026-12-22'), matching: find.text('Today')),
          findsOneWidget);
      handle.dispose();
    });

    testWidgets('in the app: the choice stays through a visit to Today',
        (tester) async {
      final handle = tester.ensureSemantics();
      final today = isoDate(DateTime.now());
      await tester.pumpWidget(CalorieTrackerApp(
          services: makeServices(
              settings: FakeSettings(apiKey: 'k')..mealLogged = true,
              dao: FakeDao()..seed(_meal(today, 650)))));
      await tester.pumpAndSettle();
      Future<void> tab(String name) async {
        await tester.tap(find.descendant(
            of: find.byType(NavigationBar), matching: find.text(name)));
        await tester.pumpAndSettle();
      }

      await tab('History');
      expect(_chosen(tester), 30);
      await _pick(tester, 90);
      await tab('Today');
      await tab('History');
      expect(_chosen(tester), 90);
      handle.dispose();
    });
  });

  // Which days are averaged is history_logic_test's; here is what the card
  // says of it.
  group('today, still going on,', () {
    const note = "Doesn't include today yet.";
    final log = [
      _meal('2026-11-05', 1000),
      _meal('2026-12-19', 1000),
      _meal('2026-12-20', 2000),
      _meal('2026-12-21', 400),
    ];

    testWidgets('is not in the average, and the card says so under it, to a '
        'screen reader too', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpHistory(tester, _Dao(log));
      await _pick(tester, 7);
      expect(_average(tester), 'Average: ~1,500 kcal / day');
      expect(_chart(tester).average, 1500, reason: 'the dashed line');
      expect(_chart(tester).dayTotals['2026-12-21'], 400,
          reason: 'its bar stays');
      expect(find.text(note), findsOneWidget);
      final spoken = spokenLabels(tester);
      expect(spoken.indexOf(note),
          spoken.indexOf('Average: ~1,500 kcal / day') + 1);
      handle.dispose();
    });

    testWidgets('is named on the page of its own month, not of another',
        (tester) async {
      await _pumpHistory(
          tester, _Dao([_meal('2026-07-01', 1000), ...log]));
      await _pick(tester, 'All');
      expect(find.text(note), findsOneWidget);
      await tester.tap(find.byKey(const Key('historyMonth2026-12')));
      await tester.pumpAndSettle();
      expect(_average(tester), 'Average: ~1,500 kcal / day');
      expect(find.text(note), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('historyMonth2026-11')));
      await tester.pumpAndSettle();
      expect(_average(tester), 'Average: ~1,000 kcal / day');
      expect(find.text(note), findsNothing);
    });

    testWidgets('is not named when it has no meals, or is all there is',
        (tester) async {
      await _pumpHistory(tester, _Dao([_meal('2026-12-20', 2000)]),
          key: UniqueKey());
      expect(_average(tester), 'Average: ~2,000 kcal / day');
      expect(find.text(note), findsNothing);
      await _pumpHistory(tester, _Dao([_meal('2026-12-21', 400)]),
          key: UniqueKey());
      expect(_average(tester), 'Average: ~400 kcal / day');
      expect(find.text(note), findsNothing);
    });

    testWidgets('fits the card at the largest text, in both languages',
        (tester) async {
      for (final (locale, text) in const [
        (Locale('en'), note),
        (Locale('zh'), '暂不含今天。'),
      ]) {
        await _pumpHistory(tester, _Dao(log),
            key: UniqueKey(),
            size: const Size(320, 3000),
            locale: locale,
            scale: 3.1);
        expect(find.text(text), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });

  testWidgets('under the average: how it differs from as many days before; '
      'not in All', (tester) async {
    final dao = _Dao([
      for (var i = 0; i < 60; i++)
        _meal(isoDate(DateTime(2026, 12, 21 - i)), i < 30 ? 1900 : 1849),
    ]);
    const line = Key('historyChange');
    String said() => tester.widget<Text>(find.byKey(line)).data!;
    await _pumpHistory(tester, dao);
    expect(said(), 'Up 51 kcal from the 30 days before.');
    await _pick(tester, 7);
    expect(said(), 'The same as the 7 days before.');
    await _pick(tester, 90);
    expect(find.byKey(line), findsNothing, reason: 'no days before these');
    await _pick(tester, 'All');
    expect(find.byKey(line), findsNothing);

    await _pumpHistory(
        tester,
        _Dao([
          for (var i = 0; i < 60; i++)
            _meal(isoDate(DateTime(2026, 12, 21 - i)), i < 30 ? 1700 : 2849),
        ]),
        key: UniqueKey(),
        locale: const Locale('zh'));
    expect(find.bySemanticsLabel('比之前 30 天少 1,149 千卡。'), findsOneWidget);
  });

  group('a bar that is read before it is opened', () {
    Meal named(String date, String name, num kcal, String time) {
      final m = _meal(date, kcal);
      return Meal(
          id: 0,
          date: date,
          time: time,
          timestamp: m.timestamp,
          source: m.source,
          imageHash: 'h$date$name',
          analysis: {...m.analysis, 'meal_description': name});
    }

    _Dao log() => _Dao([
          for (final m in _daily(30))
            if (m.date != '2026-12-10' && m.date != '2026-12-12') m,
          named('2026-12-10', 'Ramen', 700, '7:00 PM'),
          named('2026-12-10', 'Oatmeal', 834, '8:00 AM'),
        ]);
    // Bar 0 is 22 November.
    const tenth = 18;
    const twelfth = 20;

    testWidgets('a tap says its day, its calories and its meals in the '
        'average\'s place, and the page stays still; a tap on that opens it',
        (tester) async {
      await _pumpHistory(tester, log());
      expect(_reading, findsNothing);
      final chart = find.byKey(const Key('calorieTrendChart'));
      final place = tester.getRect(chart);

      await _tapBar(tester, tenth);
      expect(find.byKey(const Key('addMealToDay')), findsNothing);
      Finder says(String text) => find.descendant(
          of: _reading, matching: find.textContaining(text));
      expect(says('Thursday, Dec 10\n~1,534 kcal'), findsOneWidget);
      expect(says('Oatmeal · Ramen'), findsOneWidget);
      expect(find.byKey(const Key('historyAverage')), findsNothing);
      expect(tester.getRect(chart), place);

      await _tapBar(tester, twelfth);
      expect(says('Saturday, Dec 12\nNo meals logged'), findsOneWidget);
      expect(tester.getRect(chart), place);

      await tester.tap(_reading);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addMealToDay')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(says('Saturday, Dec 12'), findsOneWidget,
          reason: 'Back comes to the bar that was read');
    });

    testWidgets('a second tap, or another range, brings the average back',
        (tester) async {
      await _pumpHistory(tester, log());
      await _tapBar(tester, tenth);
      expect(_reading, findsOneWidget);
      await _tapBar(tester, tenth);
      expect(_reading, findsNothing);
      expect(find.byKey(const Key('historyAverage')), findsOneWidget);

      await _tapBar(tester, tenth);
      await _pick(tester, 90);
      await _pick(tester, 30);
      expect(_reading, findsNothing);
    });

    testWidgets('its close button brings the average back, on a month\'s page '
        'too', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpHistory(tester, _Dao(_daily(300)));
      final close = find.byKey(const Key('historyChosenClose'));
      final average = find.byKey(const Key('historyAverage'));
      await _tapBar(tester, tenth);
      expect(average, findsNothing);
      expect(find.byTooltip('Show the average'), findsOneWidget);
      expect(tester.getSize(close).shortestSide, greaterThanOrEqualTo(44));
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(_reading, findsNothing);
      expect(average, findsOneWidget);
      expect(find.byKey(const Key('addMealToDay')), findsNothing);

      await _pick(tester, 'All');
      await tester.tap(find.byKey(const Key('historyMonth2026-10')));
      await tester.pumpAndSettle();
      await _tapBar(tester, tenth);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(average, findsOneWidget);
      handle.dispose();
    });

    testWidgets('the average day\'s macros are not shown as that day\'s',
        (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpHistory(
          tester,
          _Dao([
            for (final m in _daily(30))
              _meal(m.date, 1000, protein: 50, carbs: 100, fat: 40),
          ]));
      final macros = find.byType(MacroBreakdownBar);
      final said = find.semantics.byLabel(RegExp('Protein'));
      final place = tester.getRect(macros);
      expect(said.evaluate(), isNotEmpty);
      await _tapBar(tester, tenth);
      expect(macros.hitTestable(), findsNothing);
      expect(said.evaluate(), isEmpty);
      final hidden = tester.widget<Visibility>(
          find.ancestor(of: macros, matching: find.byType(Visibility)).first);
      expect(hidden.visible, isFalse);
      expect(tester.getRect(macros), place, reason: 'the page stays still');
      handle.dispose();
    });

    for (final (width, scale, locale) in const [
      (320.0, 1.0, 'en'),
      (390.0, 1.3, 'en'),
      (320.0, 53 / 17, 'en'),
      (375.0, 53 / 17, 'zh'),
    ]) {
      testWidgets('the chart holds still under each bar: $locale, $width pt, '
          'text x${scale.toStringAsFixed(1)}', (tester) async {
        await _pumpHistory(
            tester,
            _Dao([
              for (final (i, m) in _daily(30).indexed)
                if (i != 11) named(m.date, i.isEven ? 'Ramen' : '牛肉面',
                    i == 0 ? 346 : 2296, '7:00 PM'),
            ]),
            size: Size(width, 3000),
            scale: scale,
            locale: Locale(locale));
        final chart = find.byKey(const Key('calorieTrendChart'));
        final tops = {tester.getRect(chart).top};
        for (var i = 0; i < 30; i++) {
          await _tapBar(tester, i);
          expect(_reading, findsOneWidget);
          tops.add(tester.getRect(chart).top);
        }
        expect(tops, hasLength(1));
      });
    }

    testWidgets('each bar the finger comes over is felt; a drag up scrolls',
        (tester) async {
      final felt = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await _pumpHistory(tester, log(), size: const Size(390, 844));
      final chart = tester.getRect(find.byKey(const Key('calorieTrendChart')));
      final bar = chart.width / 30;
      final finger = await tester.startGesture(chart.center);
      for (var i = 1; i <= 8; i++) {
        await finger.moveBy(Offset(bar / 2, 0));
        await tester.pump();
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(_reading, findsOneWidget);
      expect(felt.length, inInclusiveRange(2, 5));
      expect(felt.toSet(), {'HapticFeedbackType.selectionClick'});

      await _tapBar(tester, 0);
      felt.clear();
      await tester.dragFrom(chart.center, const Offset(4, -200));
      await tester.pumpAndSettle();
      expect(felt, isEmpty);
      expect(tester.getRect(find.byKey(const Key('calorieTrendChart'))).top,
          lessThan(chart.top - 100));
    });

    testWidgets('7 days: a bar is as wide as a finger, and a tap opens its '
        'day', (tester) async {
      await _pumpHistory(tester, log());
      await _pick(tester, 7);
      expect(_chart(tester).barLabels,
          ['Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun', 'Today']);
      await _tapBar(tester, 0);
      expect(find.byKey(const Key('addMealToDay')), findsOneWidget);
    });

    testWidgets('a week and a month say that it is the average day',
        (tester) async {
      await _pumpHistory(tester, _Dao(_daily(300)));
      await _pick(tester, 90);
      await _tapBar(tester, 3);
      expect(
          find.descendant(
              of: _reading, matching: find.text('Average per day')),
          findsOneWidget);
      expect(
          find.descendant(
              of: _reading,
              matching: find.text('Oct 13 – Oct 19\n~1,000 kcal')),
          findsOneWidget);
    });
  });

  testWidgets('at the largest text a week still says whole that its number is '
      'the average day', (tester) async {
    await _pumpHistory(tester, _Dao(_daily(300)),
        size: const Size(375, 3000), scale: 53 / 17);
    await _pick(tester, 90);
    await _tapBar(tester, 3);
    final line = find.descendant(
        of: _reading, matching: find.text('Average per day'));
    expect(tester.renderObject<RenderParagraph>(line).didExceedMaxLines,
        isFalse);
  });

  testWidgets('the number of a chosen day is whole at the largest text',
      (tester) async {
    await _pumpHistory(tester, _Dao(_daily(30, kcal: 2218)),
        size: const Size(320, 3000), scale: 53 / 17);
    await _tapBar(tester, 18);
    final text = tester.renderObject<RenderParagraph>(find.descendant(
        of: _reading, matching: find.textContaining('~2,218')));
    final at = text.text.toPlainText().indexOf('2,218');
    final digits = text.getBoxesForSelection(
        TextSelection(baseOffset: at, extentOffset: at + 5));
    expect({for (final box in digits) box.top}, hasLength(1));
  }, skip: !haveIphoneFonts);

  testWidgets('a day\'s row says what was eaten', (tester) async {
    final handle = tester.ensureSemantics();
    await _pumpHistory(tester, _Dao([
      _meal('2026-12-20', 1000),
      _meal('2026-12-20', 1100),
    ]));
    expect(tester.getSemantics(_day('2026-12-20')).label,
        contains('Lunch · Lunch'));
    handle.dispose();
  });

  testWidgets('a line of a day\'s foods never begins with the dot between two',
      (tester) async {
    await _pumpHistory(tester, _Dao([
      for (var i = 0; i < 28; i++)
        for (final (n, name) in [
          'Chicken soup ${'n' * i}',
          'Flat white',
          'Rice',
        ].indexed)
          _meal(isoDate(addCalendarDays(_now, -i)), 500 + n, name: name),
    ]), size: const Size(390, 5000));
    await _pick(tester, 30);
    var dots = 0;
    for (final text in tester.renderObjectList<RenderParagraph>(find.descendant(
        of: find.byType(SliverHistoryBody),
        matching: find.byType(RichText)))) {
      final drawn = text.text.toPlainText(includeSemanticsLabels: false);
      if (!drawn.contains('Flat white')) continue;
      for (final dot in '·'.allMatches(drawn)) {
        final box = text.getBoxesForSelection(TextSelection(
            baseOffset: dot.start, extentOffset: dot.end));
        if (box.isEmpty) continue;
        dots++;
        expect(box.first.left, greaterThan(1), reason: drawn);
      }
    }
    expect(dots, greaterThan(28));
  });

  testWidgets('a scrolled page does not paint the chart again', (tester) async {
    await _pumpHistory(tester, _Dao(_daily(30)), size: const Size(390, 844));
    final chart =
        tester.renderObject(find.byKey(const Key('calorieTrendChart')));
    var paints = 0;
    debugOnProfilePaint = (object) {
      if (object == chart) paints++;
    };
    addTearDown(() => debugOnProfilePaint = null);
    final finger = await tester.startGesture(const Offset(195, 700));
    for (var i = 0; i < 5; i++) {
      await finger.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    debugOnProfilePaint = null;
    expect(paints, 0);
  });

  group('the calendar', () {
    testWidgets('opens any day: one before the first meal, over an empty log '
        'too', (tester) async {
      for (final dao in [_Dao(), _Dao(_daily(2))]) {
        await _pumpHistory(tester, dao,
            key: UniqueKey(), size: const Size(390, 844));
        await tester.tap(find.byTooltip('Go to a day'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('3').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(
            find.descendant(
                of: find.byType(AppBar),
                matching: find.text('Thursday, Dec 3')),
            findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    });
  });

  group('while a range is read', () {
    testWidgets('it is chosen at once; the old numbers are faint, take no '
        'tap and are not read out', (tester) async {
      final handle = tester.ensureSemantics();
      final dao = _Dao(_daily(3))..held[''] = Completer();
      await _pumpHistory(tester, dao);
      double opacity() =>
          tester.widget<SliverOpacity>(find.byType(SliverOpacity)).opacity;
      expect(opacity(), 1);

      await tester.tap(_segment('All'));
      await tester.pump();
      expect(_chosen(tester), 'All');
      expect(_average(tester), 'Average: ~1,000 kcal / day',
          reason: 'still drawn: the page does not jump');
      expect(opacity(), 0.4);
      expect(spokenLabels(tester).where((s) => s.contains('kcal')), isEmpty);
      await tester.tap(_day('2026-12-20'), warnIfMissed: false);
      await _tapBar(tester, 0);
      expect(find.byKey(const Key('addMealToDay')), findsNothing,
          reason: 'no day opens from the old list');

      dao.held['']!.complete();
      await tester.pumpAndSettle();
      expect(opacity(), 1);
      expect(spokenLabels(tester), contains('Average: ~1,000 kcal / day'));
      await tester.tap(_day('2026-12-20'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addMealToDay')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('the last range chosen wins, whichever read lands first',
        (tester) async {
      final handle = tester.ensureSemantics();
      final dao = _Dao([_meal('2026-12-20', 1000), _meal('2020-01-01', 5000)])
        ..held[''] = Completer()
        ..held['2026-12-08'] = Completer();
      await _pumpHistory(tester, dao);
      await tester.tap(_segment('All'));
      await tester.pump();
      await tester.tap(_segment(7));
      await tester.pump();

      dao.held['']!.complete();
      await tester.pumpAndSettle();
      expect(_chosen(tester), 7);
      expect(find.byKey(const Key('historyMonth2020-01')), findsNothing,
          reason: 'All landed after a tap on 7 days');

      dao.held['2026-12-08']!.complete();
      await tester.pumpAndSettle();
      expect(_chosen(tester), 7);
      expect(_average(tester), 'Average: ~1,000 kcal / day');
      expect(_day('2026-12-20'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a reload of the same range keeps its numbers as they are',
        (tester) async {
      final dao = _Dao(_daily(3));
      final key = GlobalKey<HistoryScreenState>();
      await _pumpHistory(tester, dao, key: key);
      dao.held['2026-10-23'] = Completer();
      unawaited(key.currentState!.reload());
      await tester.pump();
      expect(tester.widget<SliverOpacity>(find.byType(SliverOpacity)).opacity,
          1);
      dao.held['2026-10-23']!.complete();
      await tester.pumpAndSettle();
    });
  });

  group('a read that a newer one overtakes', () {
    testWidgets('is over once the newer numbers are shown, not before',
        (tester) async {
      final dao = _Dao([_meal('2026-12-20', 1000), _meal('2026-12-01', 3000)]);
      final key = GlobalKey<HistoryScreenState>();
      await _pumpHistory(tester, dao, key: key);
      final month = dao.held['2026-10-23'] = Completer();
      final week = dao.held['2026-12-08'] = Completer();
      // What a pull waits for, its spinner turning.
      var over = false;
      unawaited(key.currentState!.reload().then((_) => over = true));
      await tester.tap(_segment(7));
      await tester.pump();

      month.complete();
      await tester.pumpAndSettle();
      expect(over, isFalse, reason: 'the 7 days are still read');
      expect(_average(tester), 'Average: ~2,000 kcal / day');

      week.complete();
      await tester.pumpAndSettle();
      expect(over, isTrue);
      expect(_average(tester), 'Average: ~1,000 kcal / day');
    });
  });

  group('a read that fails', () {
    testWidgets('keeps the control; no old number stays; Retry reads again',
        (tester) async {
      final handle = tester.ensureSemantics();
      final dao = _Dao(_daily(3));
      await _pumpHistory(tester, dao);
      dao.fail = true;
      await _pick(tester, 90);
      expect(find.byType(InlineError), findsOneWidget);
      expect(find.byKey(const Key('historyAverage')), findsNothing);
      expect(_chosen(tester), 90);

      dao.fail = false;
      await tester.tap(find.byKey(const Key('historyRetry')));
      await tester.pumpAndSettle();
      expect(find.byType(InlineError), findsNothing);
      expect(_average(tester), 'Average: ~1,000 kcal / day');
      expect(dao.reads.last, '2026-06-25..2026-12-22');
      handle.dispose();
    });

    testWidgets('another range reads again too, also after a first read that '
        'failed', (tester) async {
      final dao = _Dao(_daily(3))..fail = true;
      await _pumpHistory(tester, dao);
      expect(find.byType(InlineError), findsOneWidget);
      dao.fail = false;
      dao.held['2026-12-08'] = Completer();
      await tester.tap(_segment(7));
      await tester.pump();
      expect(find.byType(InlineError), findsNothing);
      expect(find.byType(LoadingState), findsOneWidget);
      expect(_segment(7), findsOneWidget);
      dao.held['2026-12-08']!.complete();
      await tester.pumpAndSettle();
      expect(_average(tester), 'Average: ~1,000 kcal / day');
    });
  });

  group('nothing to show', () {
    testWidgets('a range without meals says so and keeps the control',
        (tester) async {
      final dao = _Dao([_meal('2026-11-11', 900)]);
      await _pumpHistory(tester, dao, size: const Size(390, 844));
      expect(find.text('No meals logged in the past 30 days.'), findsOneWidget);
      await _pick(tester, 7);
      expect(find.text('No meals logged in the past 7 days.'), findsOneWidget);
      await _pick(tester, 90);
      expect(_average(tester), 'Average: ~900 kcal / day');
    });

    testWidgets('an empty log has today\'s empty state, and no control',
        (tester) async {
      final dao = _Dao();
      final key = GlobalKey<HistoryScreenState>();
      await _pumpHistory(tester, dao, key: key, size: const Size(390, 844));
      expect(find.text('No meals yet. Every day you log will be listed here.'),
          findsOneWidget,
          reason: 'not "in the past 30 days", as if there were older ones');
      expect(_segment(30), findsNothing);

      dao.put(_meal('2026-12-21', 650));
      await key.currentState!.reload();
      await tester.pumpAndSettle();
      expect(_segment(30), findsOneWidget);
      expect(_day('2026-12-21'), findsOneWidget);
    });

    testWidgets('photos that were no food are no meals, in All too',
        (tester) async {
      final dao = _Dao([_meal('2026-12-20', 0, food: false)]);
      await _pumpHistory(tester, dao, size: const Size(390, 844));
      await _pick(tester, 'All');
      expect(find.text('No meals logged.'), findsOneWidget);
      expect(_segment('All'), findsOneWidget);
    });
  });

  testWidgets('at the largest text no weekday or month of a row is cut inside',
      (tester) async {
    final dao = _Dao([
      for (var i = 0; i < 7; i++) _meal('2026-12-${14 + i}', 1000),
      for (var i = 1; i <= 12; i++)
        _meal('2025-${i.toString().padLeft(2, '0')}-10', 1000),
    ]);
    for (final width in const [320.0, 375.0]) {
      await _pumpHistory(tester, dao,
          key: UniqueKey(), size: Size(width, 9000), scale: 3.12);
      for (final range in const [30, 'All']) {
        await _pick(tester, range);
        final rows = find.byType(GroupedRow);
        expect(rows, findsNWidgets(range == 30 ? 8 : 13));
        for (final e in find
            .descendant(of: rows, matching: find.byType(RichText))
            .evaluate()) {
          final text = e.renderObject! as RenderParagraph;
          expect(text.getMinIntrinsicWidth(double.infinity),
              lessThanOrEqualTo(text.constraints.maxWidth),
              reason: '${text.text.toPlainText()} at $width pt');
        }
      }
    }
  }, skip: !haveIphoneFonts);

  group('90 days', () {
    testWidgets('week bars over day rows under their months; a bar opens its '
        'week, and Back returns', (tester) async {
      final dao = _Dao([
        ..._daily(40),
        _meal('2026-12-10', 750),
      ]);
      await _pumpHistory(tester, dao);
      await _pick(tester, 90);
      final chart = _chart(tester);
      expect(chart.dayTotals, {
        '2026-11-12': 1000,
        '2026-11-17': 1000,
        '2026-11-24': 1000,
        '2026-12-01': 1000,
        '2026-12-08': 1107,
        '2026-12-15': 1000,
      });
      expect(_ends(tester), ('Nov 12', 'Today'));
      expect(
          find.text("Each bar is one week's daily average. "
              'Tap a bar to see that week.'),
          findsOneWidget);
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.text('November 2026'), findsOneWidget);
      expect(find.byType(GroupedRow), findsNWidgets(40));

      await _openBar(tester, 4);
      expect(_title('Dec 8 – Dec 14'), findsWidgets);
      expect(_average(tester), 'Average: ~1,107 kcal / day',
          reason: 'what the bar said');
      expect(_chart(tester).dayTotals.keys.first, '2026-12-08');
      expect(_ends(tester), ('Dec 8', 'Dec 14'));
      expect(find.byType(GroupedRow), findsNWidgets(7));
      expect(find.textContaining('Each bar is'), findsNothing);

      // A day opened from the week returns to the week.
      await tester.tap(_day('2026-12-10'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addMealToDay')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_title('Dec 8 – Dec 14'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_title('History'), findsWidgets);
      expect(_chart(tester).dayTotals, hasLength(6));
    });

    testWidgets('to a screen reader each week is a button with its dates and '
        'its average, which opens it', (tester) async {
      final handle = tester.ensureSemantics();
      // Nothing from 1 to 7 December.
      final dao = _Dao([
        for (final m in _daily(40))
          if (m.date.compareTo('2026-12-01') < 0 ||
              m.date.compareTo('2026-12-07') > 0)
            m,
      ]);
      await _pumpHistory(tester, dao);
      expect(find.semantics.byLabel(RegExp('Average: ~1,000')).evaluate(),
          hasLength(1),
          reason: 'a day bar has its row: only the headline says it');
      await _pick(tester, 90);
      final empty =
          find.semantics.byLabel('Dec 1 – Dec 7, no meals logged').evaluate();
      expect(empty, hasLength(1));
      final week = find.semantics
          .byLabel('Dec 8 – Dec 14, Average: ~1,000 kcal / day')
          .evaluate()
          .single;
      expect(week.getSemanticsData().flagsCollection.isButton, isTrue);
      week.owner!.performAction(week.id, SemanticsAction.tap);
      await tester.pumpAndSettle();
      expect(_title('Dec 8 – Dec 14'), findsWidgets);
      handle.dispose();
    });

    testWidgets('a screen reader counts its rows through, across the months',
        (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpHistory(tester, _Dao(_daily(40)));
      await _pick(tester, 90);
      expect(find.text('November 2026'), findsOneWidget);
      expect([
        for (var i = 0; i < 40; i++)
          _place(tester, _day(isoDate(DateTime(2026, 12, 21 - i)))),
      ], [
        for (var i = 0; i < 40; i++) i,
      ]);
      handle.dispose();
    });

    testWidgets('its rows are built as they near the screen', (tester) async {
      await _pumpHistory(tester, _Dao(_daily(90)),
          size: const Size(390, 844));
      await _pick(tester, 90);
      expect(find.byType(GroupedRow, skipOffstage: false).evaluate().length,
          lessThan(30));
      for (final last in [find.text('September 2026'), _day('2026-09-23')]) {
        await tester.scrollUntilVisible(last, 300,
            scrollable: find.byType(Scrollable).first);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('a page of the oldest week keeps its first day past midnight',
        (tester) async {
      final clock = _runningClock(tester, DateTime(2026, 12, 21, 23, 58));
      final dao = _Dao(_daily(90));
      await _pumpHistory(tester, dao, clock: clock);
      await _pick(tester, 90);
      await _openBar(tester, 0);
      expect(_title('Sep 23 – Sep 28'), findsWidgets);
      final before = _chart(tester).dayTotals;
      expect(before['2026-09-23'], 1000);

      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
      expect(_title('Sep 23 – Sep 28'), findsWidgets);
      expect(_chart(tester).dayTotals, before);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_chart(tester).dayTotals.keys.first, '2026-09-24',
          reason: 'the range itself moved on');
    });
  });

  group('All', () {
    /// Two years and more: 1,000 kcal on the 5th of each month, 400 more on
    /// 7 March 2026.
    _Dao longLog() => _Dao([
          for (var m = 0; m < 28; m++)
            _meal(isoDate(DateTime(2024, 9 + m, 5)), 1000,
                protein: 50, carbs: 125, fat: 33),
          _meal('2026-03-07', 400, protein: 40, carbs: 20, fat: 18),
        ]);

    testWidgets('month bars and month rows; a month opens its page',
        (tester) async {
      final handle = tester.ensureSemantics();
      final dao = longLog();
      await _pumpHistory(tester, dao);
      await _pick(tester, 'All');
      final chart = _chart(tester);
      expect(chart.dayTotals, hasLength(28));
      expect(chart.dayTotals['2026-03-01'], 700);
      expect(_ends(tester), ('Sep 2024', 'Dec 2026'));
      expect(find.text("Each bar is one month's daily average."),
          findsOneWidget);
      expect(find.byType(GroupedRow), findsNWidgets(28));

      final march = find.byKey(const Key('historyMonth2026-03'));
      final row = tester.getSemantics(march).getSemanticsData();
      expect(row.label, 'March 2026\nAverage: ~700 kcal / day');
      expect(row.flagsCollection.isButton, isTrue);
      expect(_filled(tester, march), 0.7, reason: 'against the highest row');

      await tester.tap(march);
      await tester.pumpAndSettle();
      expect(_title('March 2026'), findsWidgets);
      expect(_average(tester), 'Average: ~700 kcal / day');
      expect(_chart(tester).dayTotals, hasLength(31));
      expect(_day('2026-03-31'), findsOneWidget);
      expect(_day('2026-03-01'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Its bar opens the same page.
      await _openBar(tester, chart.dayTotals.keys.toList().indexOf('2026-03-01'));
      expect(_title('March 2026'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _pick(tester, 7);
      expect(dao.reads.last, '2026-12-08..2026-12-22',
          reason: 'its own days: the page of March is closed');
      handle.dispose();
    });

    testWidgets('a double tap on a month opens the month, not a day in it',
        (tester) async {
      final dao = longLog();
      await _pumpHistory(tester, dao, size: const Size(390, 844));
      await _pick(tester, 'All');
      final row = find.byKey(const Key('historyMonth2026-12'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      final at = tester.getCenter(row);
      await tester.tapAt(at);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(_title('December 2026'), findsWidgets);
      expect(find.byKey(const Key('addMealToDay')), findsNothing);
      // Once it stands, a day of it opens.
      await tester.tap(find.byType(GroupedRow).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addMealToDay')), findsOneWidget);
    });

    testWidgets('a day of another year has the year on its page; its row '
        'stands under the month that says it', (tester) async {
      await _pumpHistory(tester, longLog());
      await _pick(tester, 'All');
      await tester.tap(find.byKey(const Key('historyMonth2025-12')));
      await tester.pumpAndSettle();
      expect(_title('December 2025'), findsWidgets);
      final day = _day('2025-12-05');
      expect(find.descendant(of: day, matching: find.text('Friday, Dec 5')),
          findsOneWidget);
      await tester.tap(day);
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: find.byType(AppBar),
              matching: find.text('Fri, Dec 5, 2025')),
          findsOneWidget);
    });

    testWidgets('a month\'s page follows its days: an edit, then the last '
        'meal deleted', (tester) async {
      final dao = longLog();
      await _pumpHistory(tester, dao);
      await _pick(tester, 'All');
      await tester.tap(find.byKey(const Key('historyMonth2026-03')));
      await tester.pumpAndSettle();

      Future<void> visit(String date, void Function() change) async {
        await tester.tap(_day(date));
        await tester.pumpAndSettle();
        change();
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      await visit('2026-03-07',
          () => dao.meals.removeWhere((m) => m.date == '2026-03-07'));
      expect(_average(tester), 'Average: ~1,000 kcal / day');

      await visit('2026-03-05',
          () => dao.meals.removeWhere((m) => m.date == '2026-03-05'));
      expect(find.text('No meals logged.'), findsOneWidget);
      expect(find.byKey(const Key('historyAverage')), findsNothing);
      expect(find.byType(CalorieTrendChart), findsNothing);
      expect(_day('2026-03-05'), findsOneWidget,
          reason: 'its days still open, to log a meal on');

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('historyMonth2026-03')), findsNothing);
      final bars = _chart(tester).dayTotals;
      expect(bars['2026-03-01'], 0);

      // Its empty place in the chart opens its days too.
      await _openBar(tester, bars.keys.toList().indexOf('2026-03-01'));
      expect(_title('March 2026'), findsWidgets);
      expect(find.text('No meals logged.'), findsOneWidget);
      expect(find.byType(GroupedRow), findsNWidgets(31));
    });

    testWidgets('a month after today has a row and a page, and no bar',
        (tester) async {
      await _pumpHistory(tester, longLog()..put(_meal('2062-05-05', 800)));
      await _pick(tester, 'All');
      expect(_average(tester), 'Average: ~979 kcal / day',
          reason: '(28 x 1,000 + 400) / 29: a day to come is not averaged');
      expect(_chart(tester).dayTotals.keys.last, '2026-12-01');
      await tester.tap(find.byKey(const Key('historyMonth2062-05')));
      await tester.pumpAndSettle();
      expect(_title('May 2062'), findsWidgets);
      expect(_average(tester), 'Average: ~800 kcal / day');
      expect(find.byType(CalorieTrendChart), findsNothing);
      expect(find.byType(GroupedRow), findsOneWidget);
      expect(_day('2062-05-05'), findsOneWidget);
    });

    testWidgets('a month\'s page pulled down reads again', (tester) async {
      final dao = longLog();
      await _pumpHistory(tester, dao, size: const Size(390, 844));
      await _pick(tester, 'All');
      await tester.tap(find.byKey(const Key('historyMonth2026-12')));
      await tester.pumpAndSettle();
      expect(_title('December 2026'), findsWidgets);
      expect(_average(tester), 'Average: ~1,000 kcal / day');

      // Saved by a background run, which only Today looks out for.
      dao.put(_meal('2026-12-06', 2000));
      dao.reads.clear();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(dao.reads, ['..']);
      expect(_title('December 2026'), findsWidgets);
      expect(_average(tester), 'Average: ~1,500 kcal / day');
    });

    testWidgets('a month\'s page says when a read failed, and Retry brings it '
        'back', (tester) async {
      final dao = longLog();
      await _pumpHistory(tester, dao);
      await _pick(tester, 'All');
      await tester.tap(find.byKey(const Key('historyMonth2026-03')));
      await tester.pumpAndSettle();
      dao.fail = true;
      await tester.tap(_day('2026-03-07'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_title('March 2026'), findsWidgets);
      expect(find.byType(InlineError), findsOneWidget);
      expect(find.byKey(const Key('historyAverage')), findsNothing);

      dao.fail = false;
      await tester.tap(find.byKey(const Key('historyRetry')));
      await tester.pumpAndSettle();
      expect(_average(tester), 'Average: ~700 kcal / day');
    });

    testWidgets('this month\'s page has the new day after midnight',
        (tester) async {
      final clock = _runningClock(tester, DateTime(2026, 12, 21, 23, 58));
      await _pumpHistory(tester, longLog(), clock: clock);
      await _pick(tester, 'All');
      await tester.tap(find.byKey(const Key('historyMonth2026-12')));
      await tester.pumpAndSettle();
      expect(_day('2026-12-22'), findsNothing);
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: _day('2026-12-22'), matching: find.text('Today')),
          findsOneWidget);
    });

    testWidgets('a date that is no date has its row after the months, and '
        'opens its meals', (tester) async {
      final dao = longLog()..put(_meal('2026-3-9', 300));
      await _pumpHistory(tester, dao);
      await _pick(tester, 'All');
      final stray = _day('2026-3-9');
      expect(
          tester.getTopLeft(stray).dy,
          greaterThan(tester
              .getBottomLeft(find.byKey(const Key('historyMonth2024-09')))
              .dy));
      await tester.tap(stray);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addMealToDay')), findsOneWidget);
    });
  });

  group('the average day\'s protein, carbs and fat', () {
    testWidgets('stand under the chart, in every range and on a month\'s '
        'page', (tester) async {
      final dao = _Dao([
        for (var i = 1; i <= 100; i++)
          _meal(isoDate(DateTime(2026, 12, 21 - i)), 1600,
              protein: i <= 30 ? 92 : 60, carbs: 190, fat: 52),
      ]);
      await _pumpHistory(tester, dao);
      // 368, 760 and 468 kcal of 1,596.
      expect(find.text('Protein 92 g · 23%'), findsOneWidget);
      expect(find.text('Carbs 190 g · 48%'), findsOneWidget);
      expect(find.text('Fat 52 g · 29%'), findsOneWidget);
      final bar = tester.getRect(find.byKey(const Key('macroBar')));
      final chart =
          tester.getRect(find.byKey(const Key('calorieTrendChart')));
      expect(chart.top,
          greaterThan(tester.getRect(find.byKey(const Key('historyAverage'))).bottom));
      expect(bar.top, greaterThan(chart.bottom));

      await _pick(tester, 'All');
      expect(find.textContaining('Protein 70 g'), findsOneWidget,
          reason: '(30 x 92 + 70 x 60) / 100, rounded');
      await tester.tap(find.byKey(const Key('historyMonth2026-10')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Protein 60 g'), findsOneWidget,
          reason: 'October\'s own');
    });

    testWidgets('are left out when too many calories have none',
        (tester) async {
      final dao = _Dao([
        _meal('2026-12-19', 790, protein: 40, carbs: 90, fat: 30),
        _meal('2026-12-20', 210),
      ]);
      await _pumpHistory(tester, dao);
      expect(_average(tester), 'Average: ~500 kcal / day');
      expect(find.byType(MacroBreakdownBar), findsNothing);
      expect(find.byKey(const Key('macroBarEmpty')), findsNothing);
    });
  });

  group('the control', () {
    testWidgets('four buttons of one choice, 44 pt tall on iPhone and 48 on '
        'Android', (tester) async {
      final handle = tester.ensureSemantics();
      for (final (platform, height) in [
        (TargetPlatform.iOS, 44.0),
        (TargetPlatform.android, 48.0),
      ]) {
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(platform: platform),
          home: Scaffold(
              body: HistoryScreen(
                  key: ValueKey(platform),
                  dao: _Dao(_daily(3)),
                  clock: () => _now)),
        ));
        await tester.pumpAndSettle();
        final tops = <double>{};
        for (final (range, label) in const [
          (7, '7 days'),
          (30, '30 days'),
          (90, '90 days'),
          ('All', 'All'),
        ]) {
          final data = tester.getSemantics(_segment(range)).getSemanticsData();
          expect(data.label, label);
          expect(data.flagsCollection.isButton, isTrue);
          expect(data.flagsCollection.isInMutuallyExclusiveGroup, isTrue);
          expect(data.hasAction(SemanticsAction.tap), isTrue);
          expect(tester.getSize(_segment(range)).height, height);
          tops.add(tester.getTopLeft(_segment(range)).dy);
        }
        expect(tops, hasLength(1), reason: 'one line on a wide screen');
      }
      handle.dispose();
    });

    testWidgets('the range that is on stands out from the others without its '
        'hue, and every name reads, in all four colour sets', (tester) async {
      for (final brightness in Brightness.values) {
        for (final highContrast in const [false, true]) {
          final set = '${brightness.name}${highContrast ? ', high contrast' : ''}';
          await tester.pumpWidget(MaterialApp(
            theme: iphoneAppTheme(brightness, highContrast: highContrast),
            home: Scaffold(
                body: HistoryScreen(
                    key: ValueKey(set),
                    dao: _Dao(_daily(3)),
                    clock: () => _now)),
          ));
          await tester.pumpAndSettle();

          /// What a range is drawn on, and the colour of its name.
          (Color, Color) drawn(Object range) {
            Color of(Finder material) =>
                tester.widget<Material>(material.first).color!;
            final control = of(find.ancestor(
                of: _segment(range), matching: find.byType(Material)));
            final own = of(find.descendant(
                of: _segment(range), matching: find.byType(Material)));
            final name = tester.widget<Text>(find.descendant(
                of: _segment(range), matching: find.byType(Text)));
            return (Color.alphaBlend(own, control), name.style!.color!);
          }

          final (on, onName) = drawn(30);
          final (off, offName) = drawn(90);
          expect(contrast(on, off), greaterThanOrEqualTo(3),
              reason: '$set: the one that is on, against the others');
          expect(contrast(onName, on), greaterThanOrEqualTo(4.5),
              reason: '$set: its name');
          expect(contrast(offName, off), greaterThanOrEqualTo(4.5),
              reason: '$set: the names of the others');
        }
      }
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
      await _pumpHistory(tester, _Dao(_daily(3)));
      await _pick(tester, 30);
      expect(felt, isEmpty, reason: 'it is chosen already');
      await _pick(tester, 7);
      expect(felt, ['HapticFeedbackType.selectionClick']);
    });

    testWidgets('on one line on a small iPhone', (tester) async {
      await _pumpHistory(tester, _Dao(_daily(3)), size: const Size(320, 568));
      expect({
        for (final r in const [7, 30, 90, 'All'])
          tester.getTopLeft(_segment(r)).dy,
      }, hasLength(1));
    }, skip: !haveIphoneFonts);

    for (final locale in const [Locale('en'), Locale('zh')]) {
      for (final width in const [320.0, 390.0]) {
        for (final brightness in Brightness.values) {
          testWidgets('$locale at 3.1x on $width pt, ${brightness.name}: two '
              'lines of two, nothing cut, every page', (tester) async {
            final dao = _Dao([
              ..._daily(120),
              _meal('2026-12-21', 780, protein: 160, carbs: 200, fat: 80),
            ]);
            void fits(String what) {
              expect(tester.takeException(), isNull, reason: what);
              for (final e in find.byType(RichText).evaluate()) {
                final p = e.renderObject! as RenderParagraph;
                if (e.findAncestorWidgetOfExactType<SliverAppBar>() != null) {
                  continue; // its title shrinks to one line
                }
                expect(p.didExceedMaxLines, isFalse,
                    reason: '$what: ${p.text.toPlainText()}');
                final box = p.localToGlobal(Offset.zero) & p.size;
                expect(box.left, greaterThanOrEqualTo(0), reason: what);
                expect(box.right, lessThanOrEqualTo(width), reason: what);
              }
            }

            await _pumpHistory(tester, dao,
                size: Size(width, 9000),
                locale: locale,
                scale: 3.1,
                brightness: brightness);
            fits('30 days');
            final (a, b) = (tester.getRect(_segment(7)), tester.getRect(_segment(90)));
            expect(b.top, greaterThanOrEqualTo(a.bottom));
            expect(tester.getRect(_segment(30)).top, a.top);
            expect(tester.getRect(_segment('All')).top, b.top);
            for (final r in const [7, 30, 90, 'All']) {
              final label = tester.getRect(find.descendant(
                  of: _segment(r), matching: find.byType(RichText)));
              final segment = tester.getRect(_segment(r));
              expect(segment.contains(label.topLeft), isTrue);
              expect(segment.contains(label.bottomRight - const Offset(1, 1)),
                  isTrue);
            }
            await _pick(tester, 90);
            fits('90 days');
            await _pick(tester, 'All');
            fits('All');
            await tester.tap(find.byKey(const Key('historyMonth2026-10')));
            await tester.pumpAndSettle();
            fits('a month');
          });
        }
      }
    }
  });

  testWidgets('an average over days with little logged says so, on the tab and '
      'on a month\'s page', (tester) async {
    final meals = [
      for (var i = 1; i <= 9; i++)
        _meal(isoDate(DateTime(2026, 12, 21 - i)), i > 2 ? 2000 : 300),
    ];
    final line = find.byKey(const Key('historyUnfinished'));
    String said() => tester.widget<Text>(line).data ??
        tester.widget<Text>(line).textSpan!.toPlainText();
    await _pumpHistory(tester, _Dao(meals));
    expect(_average(tester), 'Average: ~1,622 kcal / day');
    expect(said(), '2 days have little logged. Without them: ~2,000 kcal.');

    await tester.pumpWidget(const SizedBox());
    await _pumpHistory(tester, _Dao(meals.skip(2)));
    expect(_average(tester), 'Average: ~2,000 kcal / day');
    expect(line, findsNothing);

    // The oldest meal makes the rows months.
    await tester.pumpWidget(const SizedBox());
    await _pumpHistory(
        tester, _Dao([...meals.skip(1), _meal('2026-01-10', 2000)]));
    await _pick(tester, 'All');
    await tester.tap(find.byKey(const Key('historyMonth2026-12')));
    await tester.pumpAndSettle();
    expect(find.byType(HistoryPeriodScreen), findsOneWidget);
    expect(said(), '1 day has little logged. Without it: ~2,000 kcal.');
  });

  testWidgets('a week of the year before says its year once, one over New '
      'Year\'s Eve on the day that needs it', (tester) async {
    final now = DateTime(2027, 1, 20, 15);
    final meals = [
      for (var i = 0; i < 40; i++)
        _meal(isoDate(DateTime(2027, 1, 20 - i)), 1000),
    ];
    for (final (lang, old, turn, own) in const [
      ('en', 'Dec 24 – Dec 30, 2026', 'Dec 31, 2026 – Jan 6', 'Jan 7 – Jan 13'),
      ('zh', '2026年12月24日 – 12月30日', '2026年12月31日 – 1月6日', '1月7日 – 1月13日'),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await _pumpHistory(tester, _Dao(meals),
          clock: () => now, locale: Locale(lang));
      await _pick(tester, 90);
      final names = _chart(tester).barNames!;
      expect(names[2], startsWith(old));
      expect(names[3], startsWith(turn));
      expect(names[4], startsWith(own));
      final bars = tester.getRect(find.byType(CalorieTrendChart));
      await tester.tapAt(
          Offset(bars.left + bars.width * 2.5 / names.length, bars.center.dy));
      await tester.pumpAndSettle();
      expect(_title(old), findsWidgets);
    }
  });
}
