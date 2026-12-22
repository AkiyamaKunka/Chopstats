// A day's page left open into another day. It is titled "Today" while its
// day is today, and what its + logs goes on ITS day. The title was worked
// out only when the page was built: left open overnight, it still said
// "Today" over yesterday's meals, and a breakfast logged there went on
// yesterday.
//
// The title now follows the phone's day: a second past each LOCAL midnight,
// as History and Body do (history_midnight_test.dart), and at each return
// to the app. The shell reloads its own tabs then, not a page over them.
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/history_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show pumpApp;
import 'fakes.dart';

FakeDao _noodles(String date) => FakeDao()
  ..put(foodMeal(id: 1, date: date, items: [foodItem('Noodles', 1150)]))
  ..nextId = 50;

String? _title(WidgetTester tester) => tester
    .widget<Text>(find.descendant(
        of: find.descendant(
            of: find.byType(DayDetailScreen), matching: find.byType(AppBar)),
        matching: find.byType(Text)))
    .data;

/// Leaves the app and comes back; [meanwhile] happens while it is away.
Future<void> _away(WidgetTester tester, VoidCallback meanwhile) async {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  meanwhile();
  for (final state in const [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pumpAndSettle();
}

void main() {
  group('midnight, with the page in front', () {
    /// Opens the page of [date] at 23:58 on Dec 1. Its clock runs with the
    /// test's fake time, so a timer fires at the wall time it was armed for.
    Future<void> open(WidgetTester tester, String date) {
      final origin = tester.binding.clock.now();
      return pumpApp(
          tester,
          DayDetailScreen(
              dao: _noodles(date),
              date: date,
              now: () => DateTime(2026, 12, 1, 23, 58)
                  .add(tester.binding.clock.now().difference(origin))));
    }

    testWidgets('the page of today gets the name of its day', (tester) async {
      await open(tester, '2026-12-01');
      await tester.pump(const Duration(minutes: 1, seconds: 59));
      expect(_title(tester), 'Today', reason: 'one second before midnight');
      await tester.pump(const Duration(seconds: 2));
      expect(_title(tester), 'Tuesday, Dec 1');
    });

    testWidgets('each one counts: the page of the day after tomorrow',
        (tester) async {
      await open(tester, '2026-12-03');
      final titles = [_title(tester)];
      for (var night = 0; night < 3; night++) {
        await tester.pump(const Duration(days: 1));
        titles.add(_title(tester));
      }
      expect(titles, [
        'Thursday, Dec 3',
        'Thursday, Dec 3',
        'Today',
        'Thursday, Dec 3',
      ]);
    });
  });

  // On an iPhone nothing runs while the app is away, no timer either: the
  // clock jumps here, and no fake time passes.
  testWidgets('back in the app the next morning, the page has the name of '
      'the day its + logs on', (tester) async {
    var now = DateTime(2026, 12, 1, 21, 30);
    final logsOn = <String>[];
    await pumpApp(
        tester,
        Scaffold(
            body: HistoryScreen(
                dao: _noodles('2026-12-01'),
                clock: () => now,
                onAddMeal: (context, day) async {
                  logsOn.add(day);
                  return const <int>[];
                })));
    await tester.tap(find.byKey(const Key('historyDay2026-12-01')));
    await tester.pumpAndSettle();
    expect(_title(tester), 'Today');

    await _away(tester, () => now = DateTime(2026, 12, 2, 8, 5));
    expect(_title(tester), 'Tuesday, Dec 1');
    await tester.tap(find.byKey(const Key('addMealToDay')));
    await tester.pumpAndSettle();
    expect(logsOn, ['2026-12-01']);

    // Closed, the page hears of no return any more: it would throw.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(DayDetailScreen), findsNothing);
    await _away(tester, () {});
  });
}
