// Today left open across midnight (h1213 r3time3-1). Today reads the day
// only when it reloads (a return to the app, a tab tap, a saved meal), and
// nothing reloaded it at midnight while the app stayed in front: at 00:03
// it still listed the day before, with that day's totals, and Share day
// then wrote that day's meals into an image named, titled and dated for
// the new day. The Garmin burn had the same root: a reload for the new day
// whose fetch failed kept drawing the day before's burn under the new
// day's meals, and Share day carried it into the image.
//
// Now Today reloads a second past each LOCAL midnight (a calendar step, so
// a 23- or 25-hour DST day rolls at its own midnight), Share day names the
// day it draws, and a burn is drawn only under the day it was fetched for.
//
// The clocks here run with the test's fake time, so the roll's timer fires
// at the wall time it was armed for. Run under TZ=America/Chicago too: the
// DST tests below then cross a real 25- and 23-hour day.
import 'dart:async';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/garmin_client.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/widgets/day_report.dart'
    show ReportMeal, renderDayReport;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show pumpApp;
import 'fakes.dart';

const _pathChannel = MethodChannel('plugins.flutter.io/path_provider');
const _shareChannel = MethodChannel('dev.fluttercommunity.plus/share');

Meal _meal(String date, String time, String desc, num kcal,
        {String imageHash = ''}) =>
    Meal(
      id: 0,
      date: date,
      time: time,
      timestamp: '${date}T12:30:00',
      source: 'app_manual',
      imageHash: imageHash,
      analysis: {
        'is_food': true,
        'total_calories': kcal,
        'total_protein_g': 20,
        'total_carbs_g': 50,
        'total_fat_g': 10,
        'meal_description': desc,
        'food_items': [
          {'name': desc, 'estimated_calories': kcal},
        ],
      },
    );

/// Records Today's list reads (one per reload) and can hold them, and
/// Share day's photo reads.
class _Dao extends FakeDao {
  final List<String> listReads = [];
  Completer<void>? hold;
  Completer<void>? thumbHold;

  @override
  Future<Uint8List?> mealThumb(int mealId) async {
    final h = thumbHold;
    if (h != null) await h.future;
    return super.mealThumb(mealId);
  }

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) async {
    if (startDate == endDate) {
      listReads.add(startDate);
      final h = hold;
      if (h != null) await h.future;
    }
    return super.mealsBetween(startDate, endDate);
  }
}

/// A late snack on 1 Dec and a bowl of oatmeal just after midnight.
_Dao _midnightDao() => _Dao()
  ..put(_meal('2026-12-01', '11:50 PM', 'Late-night snack', 900))
  ..put(_meal('2026-12-02', '12:01 AM', 'Midnight oatmeal', 300));

/// A clock that reads [start] now and runs with the test's fake time.
DateTime Function() _runningClock(WidgetTester tester, DateTime start) {
  final origin = tester.binding.clock.now();
  return () => start.add(tester.binding.clock.now().difference(origin));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  late List<Map<String, Object?>> shares;
  // The image each share got, read as the sheet opens (on Android, which
  // tests run as, Share day deletes it once the sheet closes).
  late List<Uint8List> sharedPngs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('today_midnight_');
    shares = [];
    sharedPngs = [];
    messenger.setMockMethodCallHandler(
        _pathChannel,
        (call) async =>
            call.method == 'getTemporaryDirectory' ? tmp.path : null);
    messenger.setMockMethodCallHandler(_shareChannel, (call) async {
      final args = (call.arguments as Map).cast<String, Object?>();
      shares.add(args);
      final paths = (args['paths'] as List?)?.cast<String>() ?? const [];
      for (final p in paths) {
        if (File(p).existsSync()) sharedPngs.add(File(p).readAsBytesSync());
      }
      return 'dev.fluttercommunity.plus/share/unavailable';
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_pathChannel, null);
    messenger.setMockMethodCallHandler(_shareChannel, null);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> pumpToday(WidgetTester tester, _Dao dao, DateTime Function() now,
          {GarminDailyFetch? garmin, Key? key}) =>
      pumpApp(
          tester,
          Scaffold(
              body: TodayScreen(
                  key: key, dao: dao, now: now, garminDaily: garmin)),
          size: const Size(800, 2400));

  /// Taps Share day and returns what the share sheet got. Drawing and
  /// writing the image are real, so real time is waited.
  Future<({String path, String subject})> shareDay(
      WidgetTester tester) async {
    final before = shares.length;
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('shareDayButton')));
      final until = DateTime.now().add(const Duration(seconds: 30));
      while (shares.length == before && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(shares, hasLength(before + 1),
        reason: 'the share sheet got the image');
    final last = shares.last;
    return (
      path: (last['paths'] as List).cast<String>().single,
      subject: '${last['subject']}',
    );
  }

  testWidgets('Today left open across midnight lists the new day',
      (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final dao = _midnightDao();
    await pumpToday(tester, dao, clock);
    expect(find.text('Late-night snack'), findsOneWidget);
    expect(find.text('Midnight oatmeal'), findsNothing);

    // The app stays in front; nothing else reloads Today.
    await tester.pump(const Duration(minutes: 1, seconds: 59));
    expect(find.text('Late-night snack'), findsOneWidget,
        reason: 'one second before midnight it is still 1 Dec');
    await tester.pump(const Duration(minutes: 3));
    await tester.pump();
    expect(isoDate(clock()), '2026-12-02');
    expect(find.text('Late-night snack'), findsNothing,
        reason: 'at 00:03 Today listed 1 Dec, with its totals');
    expect(find.text('Midnight oatmeal'), findsOneWidget);
    expect(dao.listReads, ['2026-12-01', '2026-12-02'],
        reason: 'one reload, at midnight');
  });

  testWidgets(
      'Share day after the roll sends the new day under its own date',
      (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final dao = _midnightDao();
    await pumpToday(tester, dao, clock);

    await tester.pump(const Duration(minutes: 5));
    await tester.pump();
    expect(find.text('Midnight oatmeal'), findsOneWidget);
    expect(find.text('Late-night snack'), findsNothing,
        reason: "the image draws what Today lists: 2 Dec's meals only");

    final share = await shareDay(tester);
    await tester.pumpAndSettle();
    expect(share.path, '${tmp.path}/intake_2026-12-02.png');
    expect(share.subject, endsWith(' 2026-12-02'));
  });

  testWidgets(
      'Share day tapped past midnight before the roll names the day it '
      'draws', (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final dao = _midnightDao();
    await pumpToday(tester, dao, clock);

    // Half a second past midnight: the roll's reload is due a second past.
    await tester.pump(const Duration(minutes: 2, milliseconds: 500));
    expect(isoDate(clock()), '2026-12-02');
    expect(find.text('Late-night snack'), findsOneWidget,
        reason: 'not rolled yet: Today still lists 1 Dec');

    final share = await shareDay(tester);
    // The image draws 1 Dec's meals, so it is 1 Dec's image: its name,
    // the share's subject and the date printed on it (the same value).
    expect(share.path, '${tmp.path}/intake_2026-12-01.png');
    expect(share.subject, endsWith(' 2026-12-01'));
    await tester.pumpAndSettle();
  });

  testWidgets(
      "a reload for a new day whose burn cannot be fetched draws no burn, "
      "not the day before's", (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final asked = <String>[];
    Future<GarminDaily?> fetch(String date) async {
      asked.add(date);
      if (date == '2026-12-01') {
        return const GarminDaily(
            activeCalories: 777, steps: 1, distanceM: 1, activityCount: 1);
      }
      throw StateError('offline');
    }

    final dao = _midnightDao();
    final key = GlobalKey<TodayScreenState>();
    await pumpToday(tester, dao, clock, garmin: fetch, key: key);
    expect(find.byKey(const Key('garminBurnLine')), findsOneWidget,
        reason: 'control: 1 Dec shows its burn');
    expect(find.textContaining('777'), findsWidgets);

    // Just past midnight, before the roll: the shell's resume reload.
    await tester.pump(const Duration(minutes: 2, milliseconds: 500));
    expect(find.text('Late-night snack'), findsOneWidget);
    await key.currentState!.reload();
    await tester.pumpAndSettle();
    expect(find.text('Midnight oatmeal'), findsOneWidget);
    expect(asked, contains('2026-12-02'));
    expect(find.textContaining('777'), findsNothing,
        reason: "2 Dec lists its own meals under 1 Dec's burn");
    expect(find.byKey(const Key('garminBurnLine')), findsNothing);
    expect(find.byKey(const Key('garminIdleLine')), findsNothing,
        reason: '2 Dec has no burn yet: no line, not a zero');
  });

  testWidgets(
      "the new day's burn that lands before its meals is drawn with them",
      (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    Future<GarminDaily?> fetch(String date) async => GarminDaily(
        activeCalories: date == '2026-12-01' ? 777 : 555,
        steps: 1,
        distanceM: 1,
        activityCount: 1);

    final dao = _midnightDao();
    final key = GlobalKey<TodayScreenState>();
    await pumpToday(tester, dao, clock, garmin: fetch, key: key);
    expect(find.textContaining('777'), findsWidgets);

    // Just past midnight, before the roll: a reload whose list read waits,
    // so the burn's reply lands first.
    await tester.pump(const Duration(minutes: 2, milliseconds: 500));
    dao.hold = Completer<void>();
    final reloaded = key.currentState!.reload();
    await tester.pump(); // the reply lands
    await tester.pump(); // and is drawn
    expect(find.text('Late-night snack'), findsOneWidget);
    expect(find.textContaining('555'), findsNothing,
        reason: "2 Dec's burn is not drawn under 1 Dec's meals");

    dao.hold!.complete();
    dao.hold = null;
    await reloaded;
    await tester.pumpAndSettle();
    expect(find.text('Midnight oatmeal'), findsOneWidget);
    expect(find.textContaining('555'), findsWidgets,
        reason: 'the reply that came first is kept for its day');
  });

  // Review of r3time3-1: Share day read the typical day and the burn only
  // after its photo reads, and the roll's reload can land in between. The
  // image then had 1 Dec's name, date and meals with 2 Dec's typical day
  // (a window that holds 1 Dec itself) and without 1 Dec's burn.
  testWidgets(
      'Share day whose photo reads span the roll draws one day: its typical '
      'day and burn too', (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    Future<GarminDaily?> fetch(String date) async {
      if (date == '2026-12-01') {
        return const GarminDaily(
            activeCalories: 777, steps: 1, distanceM: 1, activityCount: 1);
      }
      throw StateError('offline');
    }

    // 1 Dec's typical day (24-30 Nov) is 3000; 2 Dec's (25 Nov-1 Dec)
    // drops a 5000 day and takes 1 Dec's 900: 1000.
    final dao = _Dao()
      ..put(_meal('2026-11-24', '12:00 PM', 'Feast', 5000))
      ..put(_meal('2026-11-25', '12:00 PM', 'Feast', 5000))
      ..put(_meal('2026-11-26', '12:00 PM', 'Soup', 1000))
      ..put(_meal('2026-11-27', '12:00 PM', 'Soup', 1000))
      ..put(_meal('2026-12-01', '11:50 PM', 'Late photo', 900,
          imageHash: 'abc123'));
    final key = GlobalKey<TodayScreenState>();
    await pumpToday(tester, dao, clock, garmin: fetch, key: key);
    expect(find.text('Late photo'), findsOneWidget);
    expect(find.byKey(const Key('garminBurnLine')), findsOneWidget);

    // Half a second past midnight, before the roll; the photo read waits.
    await tester.pump(const Duration(minutes: 2, milliseconds: 500));
    final ctx = tester.element(find.byType(TodayScreen));
    final theme = Theme.of(ctx);
    final locale = Localizations.localeOf(ctx);
    final before = shares.length;
    late List<Meal> dayMeals;
    await tester.runAsync(() async {
      dayMeals = await dao.mealsBetween('2026-12-01', '2026-12-01');
      dao.thumbHold = Completer<void>();
      await tester.tap(find.byKey(const Key('shareDayButton')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    // The roll's reload lands while Share day waits on the photo.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Late photo'), findsNothing, reason: 'rolled to 2 Dec');
    await tester.runAsync(() async {
      dao.thumbHold!.complete();
      final until = DateTime.now().add(const Duration(seconds: 30));
      while (shares.length == before && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    dao.thumbHold = null;
    await tester.pump();
    expect(shares, hasLength(before + 1));
    expect((shares.last['paths'] as List).single,
        '${tmp.path}/intake_2026-12-01.png');
    expect(sharedPngs, hasLength(1));

    late Uint8List oneDay, mixed;
    await tester.runAsync(() async {
      final report = [for (final m in dayMeals) ReportMeal(meal: m)];
      oneDay = await renderDayReport(
          date: '2026-12-01',
          meals: report,
          typicalKcal: 3000,
          burnKcal: 777,
          theme: theme,
          locale: locale);
      mixed = await renderDayReport(
          date: '2026-12-01',
          meals: report,
          typicalKcal: 1000,
          burnKcal: 0,
          theme: theme,
          locale: locale);
    });
    expect(oneDay, isNot(equals(mixed)),
        reason: 'control: the two images differ');
    expect(sharedPngs.single, equals(oneDay),
        reason: "1 Dec's image carries 1 Dec's typical day (3000) and burn "
            "(777), not 2 Dec's typical day (1000) and no burn");
    await tester.pumpAndSettle();
  });

  // Review of r3time3-1: the roll is a timer, and on Android Dart timers
  // run while the app is in the background, so Today reloaded there at
  // midnight and asked the user's own server for the new day's burn. The
  // shell reloads Today at every return to the app (app.dart
  // _reloadOnReturn, pinned in other_engine_meals_test.dart), so a roll
  // made in the background gained nothing.
  testWidgets(
      'no roll while the app is in the background: nothing is read or asked '
      'for until the return', (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final asked = <String>[];
    Future<GarminDaily?> fetch(String date) async {
      asked.add(date);
      return null;
    }

    final dao = _midnightDao();
    final key = GlobalKey<TodayScreenState>();
    await pumpToday(tester, dao, clock, garmin: fetch, key: key);
    expect(asked, ['2026-12-01']);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(minutes: 5));
    await tester.pump();
    expect(dao.listReads, ['2026-12-01'], reason: 'no reload in the background');
    expect(asked, ['2026-12-01'],
        reason: 'no request to the own server from the background');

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
    expect(find.text('Midnight oatmeal'), findsOneWidget);
    expect(find.text('Late-night snack'), findsNothing);
    expect(asked, ['2026-12-01', '2026-12-02']);

    // In front, the next midnight rolls as before.
    await tester.pump(DateTime(2026, 12, 3, 0, 0, 2).difference(clock()));
    await tester.pump();
    expect(dao.listReads, ['2026-12-01', '2026-12-02', '2026-12-03']);
    expect(asked, ['2026-12-01', '2026-12-02', '2026-12-03']);
  });

  testWidgets('no roll is left running once Today is gone', (tester) async {
    final clock = _runningClock(tester, DateTime(2026, 12, 1, 23, 58));
    final dao = _midnightDao();
    await pumpToday(tester, dao, clock);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(days: 2));
    expect(dao.listReads, ['2026-12-01']);
  });

  // DST: the roll comes at the next LOCAL midnight, a calendar step. A
  // 24-hour step from midnight lands an hour early on the 25-hour day DST
  // ends (and the roll then reloads every second until midnight) and an
  // hour late on the 23-hour day it starts. America/Chicago: 1 Nov 2026
  // (02:00 CDT -> 01:00 CST) and 8 Mar 2026 (02:00 CST -> 03:00 CDT).
  for (final (name, day, next) in const [
    ('the 25-hour day DST ends', (2026, 11, 1), '2026-11-02'),
    ('the 23-hour day DST starts', (2026, 3, 8), '2026-03-09'),
  ]) {
    testWidgets('on $name Today rolls at its own midnight, once',
        (tester) async {
      final (y, m, d) = day;
      final start = DateTime(y, m, d, 0, 30);
      final clock = _runningClock(tester, start);
      final today = isoDate(start);
      final dao = _Dao()
        ..put(_meal(today, '12:15 AM', 'Night owl noodles', 600))
        ..put(_meal(next, '12:02 AM', 'Next day toast', 250));
      await pumpToday(tester, dao, clock);
      expect(find.text('Night owl noodles'), findsOneWidget);

      // Across the DST change, to two minutes before midnight.
      await tester.pump(DateTime(y, m, d, 23, 58).difference(start));
      expect(isoDate(clock()), today);
      expect(find.text('Night owl noodles'), findsOneWidget);
      expect(dao.listReads, [today],
          reason: 'no reload before midnight (a 24-hour step fired an hour '
              'early, then every second)');

      await tester.pump(const Duration(minutes: 5));
      await tester.pump();
      expect(isoDate(clock()), next);
      expect(find.text('Next day toast'), findsOneWidget,
          reason: 'at 00:03 the new day is listed (a 24-hour step rolled '
              'an hour late)');
      expect(find.text('Night owl noodles'), findsNothing);
      expect(dao.listReads, [today, next]);
    });
  }
}
