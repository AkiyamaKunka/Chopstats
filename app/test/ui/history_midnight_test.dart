// History left open across midnight (h4-flows2, the twin of Today's
// h1213 r3time3-1). History read its 30-day window [today-29, today] only
// when it reloaded (a tab tap, a return to the app while on History), so
// left open across midnight it kept the old window: the new day had no
// row ("nothing logged yet today" is the gap worth noticing), the Today
// label stood on yesterday, and the oldest day stayed in the average.
//
// Now History reloads a second past each LOCAL midnight, the way Today
// does (today_screen.dart _armDayRoll): a calendar step, a one-second
// floor, cancelled with the screen, and only while the app is in front.
//
// The clocks here run with the test's fake time, so the roll's timer fires
// at the wall time it was armed for.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/screens/history_screen.dart';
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

/// Records History's window reads (one per reload).
class _Dao extends FakeDao {
  final List<String> windows = [];

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) {
    windows.add('$startDate..$endDate');
    return super.mealsBetween(startDate, endDate);
  }
}

/// 2 Nov (the first day of the 1 Dec window), 1 Dec, and just after
/// midnight on 2 Dec.
_Dao _midnightDao() => _Dao()
  ..put(_meal('2026-11-02', 2000))
  ..put(_meal('2026-12-01', 900))
  ..put(_meal('2026-12-02', 300));

/// [date]'s row labelled Today.
Finder _label(String date) => find.descendant(
    of: find.byKey(Key('historyDay$date')), matching: find.text('Today'));

/// A clock that reads [start] now and runs with the test's fake time.
DateTime Function() _runningClock(WidgetTester tester, DateTime start) {
  final origin = tester.binding.clock.now();
  return () => start.add(tester.binding.clock.now().difference(origin));
}

void main() {
  // Rows are built as they near the screen: this one has room for every day.
  Future<void> pumpHistory(
          WidgetTester tester, _Dao dao, DateTime Function() clock,
          {Key? key}) =>
      pumpApp(tester,
          Scaffold(body: HistoryScreen(key: key, dao: dao, clock: clock)),
          size: const Size(800, 2800));

  testWidgets('History left open across midnight shows the new window',
      (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final dao = _midnightDao();
    await pumpHistory(tester, dao, clock);
    // The window reads tomorrow too (history_tomorrow_test.dart): 2 Dec's
    // meal is tomorrow's, the first row, labelled as a day.
    expect(dao.windows, ['2026-10-03..2026-12-02']);
    expect(find.byKey(const Key('historyDay2026-11-02')), findsOneWidget);
    expect(_label('2026-12-02'), findsNothing);

    // The app stays in front; nothing else reloads History.
    await tester.pump(const Duration(minutes: 1, seconds: 59));
    expect(dao.windows, ['2026-10-03..2026-12-02'],
        reason: 'one second before midnight it is still 1 Dec');
    await tester.pump(const Duration(minutes: 3));
    await tester.pump();
    expect(isoDate(clock()), '2026-12-02');
    expect(dao.windows, ['2026-10-03..2026-12-02', '2026-10-04..2026-12-03'],
        reason: 'one reload, at midnight, for the new window');
    expect(_label('2026-12-02'), findsOneWidget,
        reason: 'the new day is Today');
    expect(find.byKey(const Key('historyDay2026-11-02')), findsNothing,
        reason: 'the day that left the window is gone');
  });

  // Today's review rule: on Android Dart timers run in the background,
  // where a roll gains nothing (the shell reloads History, when it is the
  // tab on screen, at every return to the app: app.dart _reloadOnReturn).
  testWidgets('no roll while the app is in the background', (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final dao = _midnightDao();
    final key = GlobalKey<HistoryScreenState>();
    await pumpHistory(tester, dao, clock, key: key);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(minutes: 5));
    await tester.pump();
    expect(dao.windows, ['2026-10-03..2026-12-02'],
        reason: 'no reload in the background');

    // The return: the shell's reload, which arms the next roll.
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await key.currentState!.reload();
    await tester.pump();
    expect(_label('2026-12-02'), findsOneWidget);

    // In front, the next midnight rolls as before.
    await tester.pump(DateTime(2026, 12, 3, 0, 0, 2).difference(clock()));
    await tester.pump();
    expect(dao.windows, [
      '2026-10-03..2026-12-02',
      '2026-10-04..2026-12-03',
      '2026-10-05..2026-12-04',
    ]);
  });

  testWidgets('no roll is left running once History is gone',
      (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final dao = _midnightDao();
    await pumpHistory(tester, dao, clock);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(days: 2));
    expect(dao.windows, ['2026-10-03..2026-12-02']);
  });

  testWidgets('each reload arms one roll, not one more', (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final dao = _midnightDao();
    final key = GlobalKey<HistoryScreenState>();
    await pumpHistory(tester, dao, clock, key: key);
    // Two more reloads before midnight (tab taps).
    await key.currentState!.reload();
    await key.currentState!.reload();
    await tester.pump(const Duration(minutes: 5));
    await tester.pump();
    expect(dao.windows.where((w) => w.endsWith('2026-12-03')), hasLength(1),
        reason: 'one roll at midnight, whatever reloaded before it');
  });
}
