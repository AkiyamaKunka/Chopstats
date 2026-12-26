// Body left open into another day. The weight card counts its 7-day average
// back from today, and the tab keeps its last state while the app is open: a
// morning later it would still show the average of the day before, and after
// a week away one of days that are long over.
//
// Body reads again at each return to the app, when it is the tab on screen,
// and a second past each LOCAL midnight while the app is in front, the way
// History does (history_midnight_test.dart).
//
// The Log sheet left open over it was handed the moment it opened at: the
// next morning its calendar still ended on the day before, and the new
// weight could only be saved over yesterday's.
//
// The clocks here run with the test's fake time, so the roll's timer fires
// at the wall time it was armed for.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show pumpApp;
import '../support/body_sheet.dart';
import 'fakes.dart';

/// Counts Body's reads of the weigh-ins (one per reload).
class _Dao extends FakeDao {
  int reads = 0;

  @override
  Future<List<WeightEntry>> listBodyWeights(String startDate, String endDate) {
    reads++;
    return super.listBodyWeights(startDate, endDate);
  }
}

/// A weigh-in on each day from 8 to 21 December: 79 kg in the first week,
/// 80 on the 15th, 78 from then on.
_Dao _twoWeeks() {
  final dao = _Dao();
  for (var day = 8; day <= 21; day++) {
    final date = isoDate(DateTime(2026, 12, day));
    dao.weightsByDate[date] = WeightEntry(
        date, day < 15 ? 79 : (day == 15 ? 80 : 78),
        source: 'manual');
  }
  return dao;
}

/// The average and, after a bar, its change; null when there is neither.
String? _average(WidgetTester tester) {
  final texts = [
    for (final key in const ['bodyWeightAverage', 'bodyWeightAverageChange'])
      for (final found in find.byKey(Key(key)).evaluate())
        (found.widget as Text).data!,
  ];
  return texts.isEmpty ? null : texts.join(' | ');
}

/// A clock that reads [start] now and runs with the test's fake time.
DateTime Function() _runningClock(WidgetTester tester, DateTime start) {
  final origin = tester.binding.clock.now();
  return () => start.add(tester.binding.clock.now().difference(origin));
}

void _leave(WidgetTester tester) => [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);

void _comeBack(WidgetTester tester) => [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);

void main() {
  group('a return to the app', () {
    // The reload of Today and History waits for this look and is left out
    // when it finds a meal, whose own signal reloads them. Body shows no
    // meals, so that signal does not reach it.
    for (final (meanwhile, look) in <(String, Future<bool> Function()?)>[
      ('no look for other meals (Google Play)', null),
      ('nothing logged meanwhile', () async => false),
      (
        'the background run logged a meal meanwhile',
        () async {
          signalMealsChanged();
          return true;
        }
      ),
    ]) {
      testWidgets('reads Body again when it is the tab on screen: $meanwhile',
          (tester) async {
        final dao = _Dao();
        await tester.pumpWidget(MaterialApp(
          home: HomeShell(
            services: UiServices(
              dao: dao,
              analyzer: FakeAnalyzer(),
              executor: FakeExecutor(),
              settings: FakeSettings(apiKey: 'k', watcherEnabled: false),
              picker: FakePicker(),
              requestPhotoPermission: () async => true,
              mealsChangedElsewhere: look,
            ),
          ),
        ));
        await tester.pumpAndSettle();
        Future<int> readsAtReturn() async {
          final before = dao.reads;
          _leave(tester);
          await tester.pump(const Duration(hours: 1));
          _comeBack(tester);
          await tester.pumpAndSettle();
          return dao.reads - before;
        }

        expect(await readsAtReturn(), 0,
            reason: 'Today is on screen; the tap on its tab reads Body');
        await tester.tap(find.descendant(
            of: find.byType(NavigationBar), matching: find.text('Body')));
        await tester.pumpAndSettle();
        expect(await readsAtReturn(), 1);
      });
    }

    testWidgets('days later: no average of days that are over',
        (tester) async {
      final clock = _runningClock(tester, DateTime(2026, 12, 21, 23, 58));
      final dao = _twoWeeks();
      final key = GlobalKey<BodyScreenState>();
      await pumpApp(tester, BodyScreen(key: key, dao: dao, clock: clock));
      expect(_average(tester),
          '78.3 kg | 0.7 kg less in a week');
      _leave(tester);
      await tester.pump(const Duration(days: 5));
      expect(dao.reads, 1, reason: 'no roll in the background');
      _comeBack(tester);
      await key.currentState!.reload(); // the shell's
      await tester.pumpAndSettle();
      expect(isoDate(clock()), '2026-12-26');
      expect(_average(tester), isNull,
          reason: 'two weigh-ins in the last 7 days');

      // The return armed the next roll.
      await tester.pump(const Duration(days: 1));
      expect(dao.reads, 3);
    });
  });

  testWidgets('the Log sheet left open overnight can be moved to the new day',
      (tester) async {
    var now = DateTime(2026, 12, 1, 21, 30);
    final dao = _Dao()
      ..weightsByDate['2026-12-01'] =
          const WeightEntry('2026-12-01', 78, source: 'manual');
    final key = GlobalKey<BodyScreenState>();
    await pumpApp(tester, BodyScreen(key: key, dao: dao, clock: () => now));
    await tester.tap(find.byKey(const Key('logBodyButton')));
    await tester.pumpAndSettle();
    expect(bodySheet('Edit entry', 'Today'), findsOneWidget);
    _leave(tester);
    now = DateTime(2026, 12, 2, 7, 5);
    _comeBack(tester);
    await key.currentState!.reload(); // the shell's
    await tester.pumpAndSettle();
    expect(bodySheet('Edit entry', 'Yesterday'), findsOneWidget,
        reason: 'the day it logs is no longer today');

    await tester.tap(find.byKey(const Key('bodySheetDateRow')));
    await tester.pumpAndSettle();
    final picker =
        tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
    expect(picker.initialDate, DateTime(2026, 12, 1),
        reason: 'the day the sheet is open on');
    expect(picker.currentDate, DateTime(2026, 12, 2));
    expect(picker.lastDate, DateTime(2026, 12, 2), reason: 'today');
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(bodySheet('Log weight', 'Today'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('bodyWeightField')), '77.5');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('bodySheetSave')));
    await tester.pumpAndSettle();
    expect(dao.weightsByDate['2026-12-02']?.kg, 77.5);
    expect(dao.weightsByDate['2026-12-01']?.kg, 78,
        reason: "yesterday's weight stays");
  });

  group('midnight', () {
    testWidgets('left open across it, Body counts from the new day',
        (tester) async {
      final clock = _runningClock(tester, DateTime(2026, 12, 21, 23, 58));
      final dao = _twoWeeks();
      await pumpApp(tester, BodyScreen(dao: dao, clock: clock));
      expect(_average(tester),
          '78.3 kg | 0.7 kg less in a week');
      await tester.pump(const Duration(minutes: 1, seconds: 59));
      expect(dao.reads, 1, reason: 'one second before midnight');

      // The app stays in front; nothing else reloads Body.
      await tester.pump(const Duration(minutes: 3));
      await tester.pumpAndSettle();
      expect(isoDate(clock()), '2026-12-22');
      expect(dao.reads, 2);
      expect(_average(tester),
          '78.0 kg | 1.1 kg less in a week',
          reason: 'the 80 kg of the 15th belong to the week before now');
    });

    testWidgets('one roll however often Body reloads, and none once it is '
        'gone', (tester) async {
      final clock = _runningClock(tester, DateTime(2026, 12, 21, 23, 58));
      final dao = _twoWeeks();
      final key = GlobalKey<BodyScreenState>();
      await pumpApp(tester, BodyScreen(key: key, dao: dao, clock: clock));
      await key.currentState!.reload();
      await key.currentState!.reload();
      expect(dao.reads, 3);
      await tester.pump(const Duration(minutes: 5));
      expect(dao.reads, 4);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(days: 2));
      expect(dao.reads, 4);
    });
  });
}
