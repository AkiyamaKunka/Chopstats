// SPIKE BUILD ONLY (2026-11-29): the mealtime reminders' scheduling
// (lib/services/report/mealtime_reminders.dart): two days of one-shot cards
// at the two times, each day on its own id, the button's category on each
// card, registered once per language, re-arms that withdraw only cards
// still pending, and the test card.
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/services/report/mealtime_reminders.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mealtimeSlots', () {
    // Data review, 2026-11-29: a week of cards kept coming after another
    // build was installed over this one, and only this one withdraws them.
    test('two days of both times from now, the past ones left out, earliest '
        'first, each on its own day and time id', () {
      expect(mealtimeDaysAhead, 2);
      final now = DateTime(2026, 11, 29, 14, 0);
      final slots = mealtimeSlots(mealtimeDefaultTimes, now);
      // Today's 13:30 has passed: 20:00 today, then tomorrow's two.
      expect(slots.first.when, DateTime(2026, 11, 29, 20, 0));
      expect(slots.length, 3);
      expect(slots.map((s) => s.id).toSet().length, slots.length);
      expect(slots[1].when, DateTime(2026, 11, 30, 13, 30));
      expect(slots[1].slot, 0);
      expect(slots[2].slot, 1);
      expect(slots.last.when, DateTime(2026, 11, 30, 20, 0));
      for (final s in slots) {
        expect(isMealtimeId(s.id), isTrue);
        expect(s.id, lessThan(mealtimeTestIdBase));
        expect(s.when.isAfter(now), isTrue);
      }
      // The same day and time is always the same id: a re-arm replaces it.
      expect(mealtimeIdFor(DateTime(2026, 11, 30, 13, 30), 0),
          slots[1].id);
      expect(mealtimeIdFor(DateTime(2026, 11, 30), 1),
          mealtimeIdFor(DateTime(2026, 11, 30), 0) + 1);
    });

    test('a time equal to now is the next day\'s; a bad time is left out',
        () {
      final now = DateTime(2026, 11, 29, 13, 30);
      final slots = mealtimeSlots(['13:30', '25:00'], now, days: 2);
      expect(slots.map((s) => s.when), [DateTime(2026, 11, 30, 13, 30)]);
    });

    test('built from each day\'s own wall clock (DST)', () {
      // US DST starts 2027-03-14: the card stays at 13:30 local.
      final slots =
          mealtimeSlots(['13:30'], DateTime(2027, 3, 13, 14), days: 3);
      expect(slots.map((s) => (s.when.hour, s.when.minute)).toSet(),
          {(13, 30)});
    });
  });

  group('settings', () {
    test('off and 13:30 / 20:00 by default; a bad time keeps its default',
        () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      var s = readMealtimeSettings(p);
      expect(s.on, isFalse);
      expect(s.times, ['13:30', '20:00']);
      await p.setString(mealtimeTimesPrefsKey, '12:15,junk');
      s = readMealtimeSettings(p);
      expect(s.times, ['12:15', '20:00']);
      await writeMealtimeSettings(
          p, const MealtimeSettings(on: true, times: ['11:45', '19:05']));
      s = readMealtimeSettings(p);
      expect(s.on, isTrue);
      expect(s.times, ['11:45', '19:05']);
    });
  });

  group('MealtimeReminders', () {
    late Map<int, ({DateTime when, String body, String payload})> scheduled;
    late List<int> cancelled;
    late List<int> pending;
    late List<String> categories;

    MealtimeReminders make(DateTime now) => MealtimeReminders(
          body: () => 'Took a photo of your meal? Tap Check photos to log it.',
          language: () => 'zh',
          clock: () => now,
          scheduler: (id, when, body, payload) async =>
              scheduled[id] = (when: when, body: body, payload: payload),
          pendingIds: () async => pending,
          canceller: (id) async => cancelled.add(id),
          ensureCategory: (lang) async => categories.add(lang),
        );

    setUp(() {
      scheduled = {};
      cancelled = [];
      pending = [];
      categories = [];
    });

    test('off: nothing armed, and the pending reminders are withdrawn, '
        'never another card nor a test card', () async {
      SharedPreferences.setMockInitialValues({});
      pending = [9001, 9100, 920123, 920124, 930555, 10001];
      await make(DateTime(2026, 11, 29, 9)).arm();
      expect(scheduled, isEmpty);
      expect(cancelled, [920123, 920124]);
      expect(categories, ['zh']);
    });

    test('on: two days, with the fixed text and a payload naming the slot',
        () async {
      SharedPreferences.setMockInitialValues({mealtimeOnPrefsKey: true});
      final now = DateTime(2026, 11, 29, 9);
      await make(now).arm();
      expect(scheduled.length, 4);
      final first = mealtimeIdFor(DateTime(2026, 11, 29), 0);
      expect(scheduled[first]!.when, DateTime(2026, 11, 29, 13, 30));
      expect(scheduled[first]!.body,
          'Took a photo of your meal? Tap Check photos to log it.');
      expect(scheduled[first]!.payload,
          startsWith('$mealtimePayloadPrefix${DateTime(2026, 11, 29, 13, 30).toUtc().toIso8601String()}'));
      expect(cancelled, isEmpty);
    });

    test('a re-arm withdraws only pending cards the new set does not have',
        () async {
      SharedPreferences.setMockInitialValues({
        mealtimeOnPrefsKey: true,
        mealtimeTimesPrefsKey: '12:00,20:00',
      });
      final now = DateTime(2026, 11, 29, 9);
      final keep = mealtimeIdFor(DateTime(2026, 11, 29), 1);
      // A pending card for a day past the week (the times were edited on
      // a later day before) and today's two.
      final stale = mealtimeIdFor(DateTime(2026, 12, 20), 0);
      pending = [keep, mealtimeIdFor(DateTime(2026, 11, 29), 0), stale];
      await make(now).arm();
      expect(cancelled, [stale]);
      expect(scheduled.keys, contains(keep));
    });

    test('the test card: a minute from now, in the test range, the same '
        'text and button, whether the reminders are on or not', () async {
      SharedPreferences.setMockInitialValues({});
      final now = DateTime(2026, 11, 29, 9, 0, 10);
      final when = await make(now).sendTest();
      expect(when, now.add(const Duration(minutes: 1)));
      expect(scheduled.length, 1);
      final id = scheduled.keys.single;
      expect(id, greaterThanOrEqualTo(mealtimeTestIdBase));
      expect(isMealtimeId(id), isTrue);
      expect(scheduled[id]!.when, when);
      expect(scheduled[id]!.payload, startsWith('${mealtimePayloadPrefix}test:'));
      expect(categories, ['zh']);
    });

    // iOS review, 2026-11-29: every lifecycle change and every background
    // run registered the category again.
    test('the category is registered again only when the language changes, '
        'and a failed one is tried again', () async {
      SharedPreferences.setMockInitialValues({mealtimeOnPrefsKey: true});
      var lang = 'zh';
      var fail = true;
      final calls = <String>[];
      final r = MealtimeReminders(
        body: () => 'b',
        language: () => lang,
        clock: () => DateTime(2026, 11, 29, 9),
        scheduler: (_, _, _, _) async {},
        pendingIds: () async => const [],
        canceller: (_) async {},
        ensureCategory: (l) async {
          calls.add(l);
          if (fail) throw StateError('no channel');
        },
      );
      await r.arm();
      fail = false;
      await r.arm();
      await r.arm();
      await r.sendTest();
      expect(calls, ['zh', 'zh']);
      lang = 'en';
      await r.arm();
      await r.arm();
      expect(calls, ['zh', 'zh', 'en']);
    });

    test('every card carries the button\'s category and shows while the app '
        'is open', () {
      expect(MealtimeReminders.iosDetails.categoryIdentifier, 'MEALTIME');
      expect(MealtimeReminders.iosDetails.presentBanner, isTrue);
      expect(MealtimeReminders.iosDetails.presentList, isTrue);
    });
  });

  // The native category survives only while Dart registers none: the
  // plugin calls setNotificationCategories, which replaces every category,
  // only when Dart passes some (FlutterLocalNotificationsPlugin.m 22.0.1,
  // configureNotificationCategories). No Dart code may pass any.
  test('no Dart code hands the plugin notification categories', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final text = f.readAsStringSync();
      if (text.contains('notificationCategories') ||
          text.contains('DarwinNotificationCategory(')) {
        offenders.add(f.path);
      }
    }
    expect(offenders, isEmpty);
    // And the names agree with the native side.
    final swift =
        File('ios/Runner/MealtimeSpike.swift').readAsStringSync();
    expect(swift, contains('static let categoryId = "$mealtimeCategoryId"'));
    expect(swift, contains('static let actionId = "$mealtimeActionId"'));
    expect(swift, contains('static let channelName = "$mealtimeChannelName"'));
  });

  test("the button's name, and the card's line after a meal and no time "
      "left, are the ARB files' own, in both languages", () {
    for (final (lproj, arb) in [('en', 'app_en.arb'), ('zh-Hans', 'app_zh.arb')]) {
      final strings =
          File('ios/Runner/$lproj.lproj/Localizable.strings').readAsStringSync();
      String? native(String key) =>
          RegExp('^"$key" = "([^"]*)";\$', multiLine: true)
              .firstMatch(strings)
              ?.group(1);
      final dart = jsonDecode(File('lib/l10n/$arb').readAsStringSync())
          as Map<String, dynamic>;
      expect(native('mealtimeCheckPhotos'), dart['reminderActionCheckPhotos'],
          reason: lproj);
      // Data review, 2026-11-29: an expiry after a meal was saved said only
      // that the check ran out of time.
      expect(native('reminderOutOfTimeAfterMeal'),
          dart['reminderOutOfTimeAfterMeal'],
          reason: lproj);
      expect(native('reminderOutOfTimeAfterMeal'), isNotNull, reason: lproj);
    }
    expect(
        (jsonDecode(File('lib/l10n/app_zh.arb').readAsStringSync())
            as Map)['reminderActionCheckPhotos'],
        '检查照片');
  });

  // Data review, 2026-11-29: the hosted test builds its own runner, so
  // nothing held the reminder's taps and the action to the one engine that
  // keeps their runs one at a time.
  test("the reminder's live run and cancel are the shared runner's", () {
    final swift = File('ios/Runner/MealtimeSpike.swift')
        .readAsStringSync()
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(
        swift,
        contains('run: { started, stamp, step in await '
            'HeadlessScanRunner.shared.request( started: started, stamp: '
            'stamp, trigger: "reminder", onSpike: step) },'));
    expect(
        swift,
        contains('cancelRun: { stamp in MainActor.assumeIsolated { '
            'HeadlessScanRunner.shared.cancel(stamp: stamp) } },'));
    final intent = File('ios/Runner/CheckNewPhotosIntent.swift')
        .readAsStringSync()
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(intent,
        contains('await HeadlessScanRunner.shared.request(started: started, stamp: stamp)'));
  });

  // iOS review, 2026-11-29: the app delegate hands a forwarded response, or
  // a card shown while the app is open, to every plugin instance, one per
  // engine, and each completes it: twice while a background run's engine
  // is alive. The proxy completes each once (RunnerTests test once()).
  test('the proxy forwards completion handlers that complete once', () {
    final swift = File('ios/Runner/MealtimeSpike.swift')
        .readAsStringSync()
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(
        swift,
        contains('next.userNotificationCenter?( center, willPresent: '
            'notification, withCompletionHandler: '
            'MealtimeSpike.once(completionHandler))'));
    expect(
        swift,
        contains('next.userNotificationCenter?( center, didReceive: response, '
            'withCompletionHandler: MealtimeSpike.once(completionHandler))'));
  });
}
