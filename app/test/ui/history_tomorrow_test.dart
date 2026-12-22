// A meal dated tomorrow showed on no tab (run 2 decision 1, r3time3-2):
// Today shows today, and History read [today-29, today]. A capture time
// from another zone, an import, or the edge of midnight can date a meal
// tomorrow in the phone's zone, and then it was nowhere. History now also
// shows tomorrow, when it has meals, as its first day, labelled the way
// History labels any day.
//
// Tomorrow is a CALENDAR step (addCalendarDays, #26): now + 24 h is the
// same day at 00:xx on the day DST ends (a 25-hour day) and skips a day at
// 23:xx before the day it starts (a 23-hour day). CI runs in UTC; run this
// file under TZ=America/Chicago as well to see those hours.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/screens/history_screen.dart';
import 'package:calorie_tracker/ui/widgets/macro_chart.dart'
    show CalorieTrendChart;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show pumpApp;
import 'fakes.dart';

Meal _meal(String date, num kcal) => Meal(
      id: 0,
      date: date,
      time: '12:00 PM',
      timestamp: '${date}T12:00:00',
      source: 'app_manual',
      imageHash: 'h$date',
      analysis: {'is_food': true, 'total_calories': kcal},
    );

/// The day rows' dates, top to bottom.
List<String> _rows(WidgetTester tester) => tester
    .widgetList(find.byWidgetPredicate((w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('historyDay')))
    .map((w) => (w.key! as ValueKey<String>).value.substring(10))
    .toList();

/// A clock that reads [start] now and runs with the test's fake time.
DateTime Function() _runningClock(WidgetTester tester, DateTime start) {
  final origin = tester.binding.clock.now();
  return () => start.add(tester.binding.clock.now().difference(origin));
}

void main() {
  Future<void> pumpHistory(
          WidgetTester tester, FakeDao dao, DateTime Function() clock) =>
      pumpApp(tester, Scaffold(body: HistoryScreen(dao: dao, clock: clock)),
          size: const Size(800, 2400));

  testWidgets('a meal dated tomorrow is History\'s first day, labelled as '
      'a day', (tester) async {
    final dao = FakeDao()
      ..put(_meal('2026-12-12', 1800))
      ..put(_meal('2026-12-13', 900))
      ..put(_meal('2026-12-14', 400));
    await pumpHistory(tester, dao, () => DateTime(2026, 12, 13, 23, 30));
    expect(_rows(tester), ['2026-12-14', '2026-12-13', '2026-12-12']);
    final row = find.byKey(const Key('historyDay2026-12-14'));
    expect(find.descendant(of: row, matching: find.text('Monday, Dec 14')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const Key('historyDay2026-12-13')),
            matching: find.text('Today')),
        findsOneWidget);
  });

  // The average is over the days with meals that are over (§5.3). The rows
  // and bars of today and tomorrow are shown, but their calories do not
  // move the headline or the dashed line.
  testWidgets('tomorrow is listed and charted, not averaged', (tester) async {
    final dao = FakeDao()
      ..put(_meal('2026-12-11', 1800))
      ..put(_meal('2026-12-12', 900))
      ..put(_meal('2026-12-13', 700))
      ..put(_meal('2026-12-14', 400));
    await pumpHistory(tester, dao, () => DateTime(2026, 12, 13, 23, 30));
    expect(find.text('Average: ~1,350 kcal / day'), findsOneWidget,
        reason: '(1800 + 900) / 2; with today it would read ~1,133');
    final chart =
        tester.widget<CalorieTrendChart>(find.byType(CalorieTrendChart));
    expect(chart.average, 1350);
    expect(chart.dayTotals['2026-12-14'], 400, reason: 'its bar stays');
  });

  testWidgets('no row for tomorrow when it has no meals', (tester) async {
    final dao = FakeDao()
      ..put(_meal('2026-12-12', 1800))
      ..put(_meal('2026-12-15', 700)); // the day after tomorrow
    await pumpHistory(tester, dao, () => DateTime(2026, 12, 13, 23, 30));
    expect(_rows(tester), ['2026-12-13', '2026-12-12'],
        reason: 'the span runs to today, as before');
  });

  testWidgets('only tomorrow has meals: its row, not the empty state',
      (tester) async {
    final dao = FakeDao()..put(_meal('2026-12-14', 400));
    await pumpHistory(tester, dao, () => DateTime(2026, 12, 13, 9, 0));
    expect(find.byKey(const Key('historyEmpty')), findsNothing);
    expect(_rows(tester), ['2026-12-14']);
    expect(find.text('Average: ~400 kcal / day'), findsOneWidget,
        reason: 'no day up to today has meals: the card averages what it '
            'shows instead of dividing by zero');
  });

  // The 25-hour day (US zones: 1 Nov 2026) at 00:30, and the evening
  // before the 23-hour day (14 Mar 2027) at 23:30.
  for (final (now, tomorrow, after) in [
    (DateTime(2026, 11, 1, 0, 30), '2026-11-02', '2026-11-03'),
    (DateTime(2027, 3, 13, 23, 30), '2027-03-14', '2027-03-15'),
  ]) {
    testWidgets('across a DST change, tomorrow is the next calendar day '
        '(${isoDate(now)} ${now.hour}:${now.minute})', (tester) async {
      final today = isoDate(now);
      final dao = FakeDao()
        ..put(_meal(today, 900))
        ..put(_meal(tomorrow, 400))
        ..put(_meal(after, 700));
      await pumpHistory(tester, dao, () => now);
      expect(_rows(tester), [tomorrow, today]);
    });
  }

  testWidgets('left open over midnight, the new tomorrow comes in',
      (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final dao = FakeDao()
      ..put(_meal('2026-12-01', 900))
      ..put(_meal('2026-12-03', 400));
    await pumpHistory(tester, dao, clock);
    expect(_rows(tester), ['2026-12-01']);
    await tester.pump(const Duration(minutes: 5));
    await tester.pump();
    expect(isoDate(clock()), '2026-12-02');
    expect(_rows(tester), ['2026-12-03', '2026-12-02', '2026-12-01'],
        reason: 'the roll reads the new tomorrow too');
  });
}
