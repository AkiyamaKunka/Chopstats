/// armOsDailySummary — the delivery on both phones (the OS holds the card
/// for the next slot) — against the daily summary off switch (2026-10-10),
/// the nights armed ahead, and Android's extras (the Play push and its
/// review, 2026-11-13): day-named titles, a card still pending past its slot
/// posted once (arms serialized, the set armed before the post, a card the
/// OS fires mid-arm not posted again, both engines agreeing), and the
/// update day. Behaviour against a fake OS, not source pins.
library;

import 'dart:async';

import 'package:calorie_tracker/core/app_channel.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/report/notifications.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/coach_strings.dart' show localizationsFor;
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/os_summary.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show PendingNotificationRequest;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import 'fakes.dart';

const _id = ReportNotifier.dailyReportNotificationId;

/// The ids of the first [n] nights of the set.
List<int> _nights(int n) => ReportNotifier.dailySetIds.take(n).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeOs os;
  late ReportNotifier notifier;
  late _HookDao dao;

  Future<AppSettings> settingsAt({
    bool summary = true,
    String reportTime = '21:30',
    String language = 'en',
    String? postedDate,
  }) async {
    SharedPreferences.setMockInitialValues({
      'settings.summary_enabled': summary,
      'settings.report_time': reportTime,
      'settings.app_language': language,
      'settings.summary_posted_date': ?postedDate,
    });
    return AppSettings.load(
        prefs: await SharedPreferences.getInstance(),
        keyStore: MemoryKeyStore());
  }

  setUp(() {
    os = _FakeOs();
    notifier = os.notifier();
    // Thursday's dinner: nothing logged since, Friday to Sunday get a card,
    // the last before the summary goes quiet.
    dao = _HookDao()..seed(_meal('2026-11-12', 500));
  });

  // 2026-11-13 is a Friday.
  final fri19 = DateTime(2026, 11, 13, 19, 0);

  group('iPhone (android: false)', () {
    // It armed one card, so a day the app was not opened had no summary
    // unless iOS ran it in the background: none at all for an app swiped
    // away, or with Background App Refresh off.
    test('the weekend with the app never opened: a card each evening, '
        'tonight\'s for today, the others with their day', () async {
      dao.seed(_meal('2026-11-13', 650));
      await armOsDailySummary(
          dao: dao,
          settings: await settingsAt(),
          notifier: notifier,
          now: () => fri19);
      expect(await notifier.scheduledDailyAt(),
          DateTime(2026, 11, 13, 21, 30));
      expect(os.pending.keys, _nights(4));
      os.deliverDue(DateTime(2026, 12, 31));
      expect(os.delivered.map((c) => c.title), [
        'Today: 650 kcal',
        'Sat: no meals logged',
        'Sun: no meals logged',
        'Mon: no meals logged',
      ]);
      expect([for (final c in os.delivered) c.when.day], [13, 14, 15, 16]);
    });

    test('every arm hands its card over, changed or not', () async {
      final s = await settingsAt();
      for (var visit = 0; visit < 3; visit++) {
        await armOsDailySummary(
            dao: dao, settings: s, notifier: notifier, now: () => fri19);
      }
      expect(os.handedOver(), [..._nights(3), ..._nights(3), ..._nights(3)]);
    });

    test('off: arms nothing and withdraws the card the OS still holds',
        () async {
      os.pending[_id] = os.card('t', 'b', DateTime(2026, 10, 10, 21, 30));
      await armOsDailySummary(
          dao: dao,
          settings: await settingsAt(summary: false),
          notifier: notifier,
          now: () => DateTime(2026, 10, 10, 12, 0));
      expect(os.pending, isEmpty, reason: 'the pre-switch card is withdrawn');
      expect(await notifier.scheduledDailyAt(), isNull);
    });

    // Hunt 2026-12-12 (notif-4): the time moved to before now replaced
    // today's card, armed for the old, later time, with tomorrow's: today
    // had no summary. Android posts it then (review 2026-11-19, R7).
    group('the time moved to before now', () {
      Future<void> arm(AppSettings s, DateTime at, {ReportNotifier? via}) =>
          armOsDailySummary(
              dao: dao, settings: s, notifier: via ?? notifier, now: () => at);

      setUp(() {
        os = _FakeOs(ios: true);
        notifier = os.notifier();
      });

      test('today\'s card is posted then, once, clear of the armed card',
          () async {
        final s = await settingsAt(); // 21:30
        dao.seed(_meal('2026-11-13', 1200));
        await arm(s, fri19);
        await s.setReportTime('20:00');
        await arm(s, DateTime(2026, 11, 13, 20, 30));
        expect(os.shown.map((c) => c.title), ['Today: 1,200 kcal']);
        expect(os.shown.single.id, isNot(_id),
            reason: 'on iOS a card on the armed card\'s id replaces it');
        expect(os.pending.keys, _nights(3));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 20, 0));
        // Later arms, from either engine, post nothing more, and the OS
        // has no second Friday card to deliver.
        for (final at in [
          DateTime(2026, 11, 13, 20, 31),
          DateTime(2026, 11, 13, 21, 45),
        ]) {
          await arm(s, at);
          await arm(s, at, via: os.notifier());
        }
        await s.setReportTime('21:30'); // later again that evening
        await arm(s, DateTime(2026, 11, 13, 21, 0));
        os.deliverDue(DateTime(2026, 11, 14, 23, 0));
        expect(os.shown, hasLength(1));
        expect(os.delivered.map((c) => c.title), ['Today: no meals logged']);
      });

      test('after midnight it is about yesterday, and says so', () async {
        final s = await settingsAt(reportTime: '01:00');
        dao.seed(_meal('2026-11-13', 900));
        await arm(s, fri19); // Sat 01:00 holds Friday
        await s.setReportTime('00:15');
        await arm(s, DateTime(2026, 11, 14, 0, 30));
        expect(os.shown.map((c) => c.title), ['Yesterday: 900 kcal']);
        expect(os.pending[_id]!.when, DateTime(2026, 11, 15, 0, 15));
      });

      test('a later time is armed for today; nothing posted', () async {
        final s = await settingsAt();
        await arm(s, fri19);
        await s.setReportTime('22:00');
        await arm(s, DateTime(2026, 11, 13, 20, 30));
        expect(os.shown, isEmpty);
        expect(os.pending[_id]!.when, DateTime(2026, 11, 13, 22, 0));
      });
    });

    test('a card past its slot is never posted; a 00:30 card says Yesterday',
        () async {
      final s = await settingsAt(reportTime: '00:30');
      dao.seed(_meal('2026-11-13', 650));
      await armOsDailySummary(
          dao: dao, settings: s, notifier: notifier, now: () => fri19);
      expect(os.pending[_id]!.title, 'Yesterday: 650 kcal');
      await armOsDailySummary(
          dao: dao,
          settings: s,
          notifier: notifier,
          now: () => DateTime(2026, 11, 14, 0, 50));
      expect(os.shown, isEmpty);
    });
  });

  // Hunt 2026-12-12 (notif-2): with Watch Camera Roll off — the default —
  // nothing logs on its own, so the card says how to log a meal. With it
  // on, the photos of that day may still wait for a scan: the card said
  // 'Snap your next meal and it lands here automatically' to somebody who
  // had, and it had not. It says to open the app, which logs them.
  // The version before armed a card for every evening. Nobody told a user
  // with no meal for days that the summary now waits for the next one.
  for (final android in [false, true]) {
    test('${android ? 'Android' : 'iPhone'}: the card an older version armed '
        'for tonight still comes, once, and says when the next one does',
        () async {
      final s = await settingsAt();
      final nov20 = DateTime(2026, 11, 20, 12);
      for (var k = 0; k < (android ? 8 : 1); k++) {
        final slot = DateTime(2026, 11, 20 + k, 21, 30);
        os.pending[_id + k] = os.card('Today: 0 kcal', 'old', slot);
      }
      Future<void> arm(DateTime at) => armOsDailySummary(
          dao: dao,
          settings: s,
          notifier: notifier,
          now: () => at,
          android: android);
      await arm(nov20);
      await arm(nov20.add(const Duration(hours: 1)));
      expect(os.pending.keys, [_id]);
      expect(os.pending[_id]!.when, DateTime(2026, 11, 20, 21, 30));
      expect(os.pending[_id]!.body,
          contains('The next summary comes after your next meal.'));
      expect(notifier.summaryWaitsForMeal, isFalse);
      os.deliverDue(DateTime(2026, 11, 20, 22));
      await arm(DateTime(2026, 11, 20, 22));
      expect(os.pending, isEmpty);
      expect(os.shown, isEmpty);
      expect(notifier.summaryWaitsForMeal, isTrue);
    });
  }

  group('the empty-day card follows Watch Camera Roll', () {
    Future<AppSettings> watching(bool? on, String language,
        {String reportTime = '21:30'}) async {
      SharedPreferences.setMockInitialValues({
        'settings.summary_enabled': true,
        'settings.report_time': reportTime,
        'settings.app_language': language,
        'settings.watcher_enabled': ?on,
      });
      return AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: MemoryKeyStore());
    }

    Future<List<String>> bodies(AppSettings s, {required bool android}) async {
      os = _FakeOs();
      notifier = os.notifier();
      await armOsDailySummary(
          dao: dao,
          settings: s,
          notifier: notifier,
          now: () => fri19,
          android: android);
      return [
        for (final id in ReportNotifier.dailySetIds)
          if (os.pending[id] case final c?) c.body,
      ];
    }

    tearDown(() => debugAppChannelOverride = null);

    for (final language in ['en', 'zh']) {
      final l = localizationsFor(language);

      for (final (on, line) in [
        (null, l.coachEmptyPlay), // off, the default
        (true, l.coachEmpty),
      ]) {
        test('[$language] Watch Camera Roll ${on == null ? 'off' : 'on'}',
            () async {
          final lines = [line, line, '$line\n${l.coachEmptyLast}'];
          final s = await watching(on, language);
          expect(s.watcherEnabled, on ?? false, reason: 'off by default');
          expect(await bodies(s, android: false), lines);
          expect(await bodies(s, android: true), lines);
          final night = await watching(on, language, reportTime: '00:30');
          expect(await bodies(night, android: false), lines);
        });
      }

      // The card armed before the switch moved kept its line until the
      // next re-arm (a return to the app, a meal saved): Settings re-arms
      // it as the switch moves, while the summary is on.
      test('[$language] switched in Settings: the armed card follows at '
          'once', () async {
        final s = await watching(null, language);
        var arms = 0;
        Future<void> arm() {
          arms++;
          return armOsDailySummary(
              dao: dao, settings: s, notifier: notifier, now: () => fri19);
        }

        final store = createSettingsStore(s,
            notifier: notifier, onReportTimeChanged: arm);
        await arm(); // the app opened
        expect(os.pending[_id]!.body, l.coachEmptyPlay);
        await store.update(watcherEnabled: true);
        expect(os.pending[_id]!.body, l.coachEmpty);
        await store.update(watcherEnabled: false);
        expect(os.pending[_id]!.body, l.coachEmptyPlay);
        expect(arms, 3);

        await store.update(summaryEnabled: false);
        arms = 0;
        await store.update(watcherEnabled: true);
        expect(arms, 0, reason: 'the summary off: nothing armed');
        expect(os.pending, isEmpty);
      });

      test('[$language] the Play build: the manual wording either way',
          () async {
        debugAppChannelOverride = AppChannel.play;
        for (final on in [true, false]) {
          final s = await watching(on, language);
          expect((await bodies(s, android: true)).toSet(), {
            l.coachEmptyPlay,
            '${l.coachEmptyPlay}\n${l.coachEmptyLast}',
          });
        }
      });
    }
  });

  // Hunt 2026-12-12 (notif-3): 'one card a day' knew only the cards the
  // app posted itself. A card the OS delivered at its time was recorded
  // nowhere, so the time moved later that evening armed the same day
  // again, and a second card for it came, on both phones.
  group('a day whose card the OS delivered is not armed again', () {
    for (final android in [false, true]) {
      final phone = android ? 'Android' : 'iPhone';
      Future<void> arm(AppSettings s, DateTime at, {ReportNotifier? via}) =>
          armOsDailySummary(
              dao: dao,
              settings: s,
              notifier: via ?? notifier,
              now: () => at,
              android: android);

      test('$phone: the card came at 20:00, then the time moved to 21:30',
          () async {
        final s = await settingsAt(reportTime: '20:00');
        dao.seed(_meal('2026-11-13', 1200));
        await arm(s, fri19);
        os.deliverDue(DateTime(2026, 11, 13, 20, 5)); // on time
        await s.setReportTime('21:30');
        await arm(s, DateTime(2026, 11, 13, 20, 45));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 21, 30));
        os.deliverDue(DateTime(2026, 11, 14, 23, 0));
        expect(
            os.delivered.map((c) => c.title),
            android
                ? ['Fri: 1,200 kcal', 'Sat: no meals logged']
                : ['Today: 1,200 kcal', 'Today: no meals logged']);
        expect(os.shown, isEmpty);
      });

      test('$phone: the 21:30 card came, then the time moved to 01:00, '
          'with the other engine arming between', () async {
        final s = await settingsAt();
        dao.seed(_meal('2026-11-13', 1200));
        await arm(s, fri19);
        os.deliverDue(DateTime(2026, 11, 13, 21, 35)); // on time
        await arm(s, DateTime(2026, 11, 13, 21, 40), via: os.notifier());
        await s.setReportTime('01:00');
        await arm(s, DateTime(2026, 11, 13, 22, 0));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 15, 1, 0),
            reason: 'Sunday 01:00, about Saturday');
        os.deliverDue(DateTime(2026, 11, 14, 23, 0));
        expect(os.delivered, hasLength(1));
        expect(os.shown, isEmpty);
      });

      test('$phone: switched off before the slot and on after it, at a '
          'later time: that day\'s card is armed (withdrawn, not '
          'delivered)', () async {
        final s = await settingsAt();
        dao.seed(_meal('2026-11-13', 1200));
        await arm(s, fri19);
        await s.setSummaryEnabled(false);
        await arm(s, DateTime(2026, 11, 13, 20, 0));
        expect(os.pending, isEmpty);
        await s.setSummaryEnabled(true);
        await s.setReportTime('23:00');
        await arm(s, DateTime(2026, 11, 13, 22, 0));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 13, 23, 0));
      });

      // W2 review: Settings' switch withdraws the cards itself (di.dart),
      // with no arm between, and the next arm read the card withdrawn
      // before its slot for delivered: that day had no summary at all.
      test('$phone: switched off in Settings before the slot, on after it, '
          'the time moved later: that day\'s card comes', () async {
        final s = await settingsAt();
        dao.seed(_meal('2026-11-13', 1200));
        var at = fri19;
        final store = createSettingsStore(s,
            notifier: notifier, onReportTimeChanged: () => arm(s, at));
        await arm(s, at); // the app opened: Friday 21:30 armed
        at = DateTime(2026, 11, 13, 21, 0);
        await store.update(summaryEnabled: false);
        expect(os.pending, isEmpty);
        at = DateTime(2026, 11, 13, 21, 45); // still in the app
        await store.update(summaryEnabled: true);
        at = DateTime(2026, 11, 13, 21, 46);
        await store.update(reportTime: '23:00');
        os.deliverDue(DateTime(2026, 11, 14, 23, 59));
        expect(os.delivered.first.when, DateTime(2026, 11, 13, 23, 0));
        expect(os.delivered.first.title,
            android ? 'Fri: 1,200 kcal' : 'Today: 1,200 kcal');
        expect(
            os.delivered.where((c) => c.when.day == 13), hasLength(1));
        expect(os.shown, isEmpty);
      });

      // The record keeps the day the card described: read back from the
      // slot, the 03:30 card the OS delivered on the night DST starts
      // (04:30 in Europe/Athens) would be Sunday's, and Sunday never
      // armed. Meaningful under TZ=Europe/Athens; true everywhere.
      test('$phone: the night DST starts, the 03:30 card came: the next '
          'night is armed', () async {
        final s = await settingsAt(reportTime: '03:30');
        dao.seed(_meal('2026-03-28', 900)); // Saturday
        dao.seed(_meal('2026-03-29', 700)); // Sunday
        await arm(s, DateTime(2026, 3, 28, 19, 0));
        os.deliverDue(DateTime(2026, 3, 29, 4, 45)); // on time
        await arm(s, DateTime(2026, 3, 29, 9, 0)); // the app opened
        expect(os.pending[_id]!.when, DateTime(2026, 3, 30, 3, 30));
        expect(os.pending[_id]!.title,
            android ? 'Sun: 700 kcal' : 'Yesterday: 700 kcal');
      });
    }

    for (final android in [false, true]) {
      final phone = android ? 'Android' : 'iPhone';
      Future<void> arm(AppSettings s, DateTime at, {ReportNotifier? via}) =>
          armOsDailySummary(
              dao: dao,
              settings: s,
              notifier: via ?? notifier,
              now: () => at,
              android: android);

      // A card that came long before the evening has not said the day: it
      // held breakfast, and the evening had no summary.
      test('$phone: the time tried out in the afternoon: the evening\'s '
          'card comes all the same, with the whole day', () async {
        final s = await settingsAt(reportTime: '14:02');
        dao.seed(_meal('2026-11-13', 400));
        await arm(s, DateTime(2026, 11, 13, 14, 0));
        os.deliverDue(DateTime(2026, 11, 13, 14, 3));
        await s.setReportTime('21:30');
        await arm(s, DateTime(2026, 11, 13, 14, 5));
        dao.seed(_meal('2026-11-13', 1600));
        await arm(s, fri19);
        os.deliverDue(DateTime(2026, 11, 13, 22, 0));
        expect(os.delivered.map((c) => c.title), [
          for (final kcal in ['400', '2,000'])
            android ? 'Fri: $kcal kcal' : 'Today: $kcal kcal',
        ]);
      });

      // The same for one the app posted, as the time moved to before now:
      // it came at 14:05, whatever slot it stood for.
      test('$phone: the card posted as the time moved to 14:00: the '
          'evening\'s comes too', () async {
        final s = await settingsAt();
        dao.seed(_meal('2026-11-13', 400));
        await arm(s, DateTime(2026, 11, 13, 13, 0));
        await s.setReportTime('14:00');
        await arm(s, DateTime(2026, 11, 13, 14, 5));
        expect(os.shown, hasLength(1));
        await s.setReportTime('21:30');
        await arm(s, DateTime(2026, 11, 13, 14, 6));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 13, 21, 30));
      });

      // A phone that shows no notifications drops the cards.
      test('$phone: the card nobody saw, for notifications were off, does '
          'not count', () async {
        final s = await settingsAt();
        dao.seed(_meal('2026-11-13', 1200));
        os.allowed = false;
        await arm(s, fri19);
        os.deliverDue(DateTime(2026, 11, 13, 21, 31));
        await arm(s, DateTime(2026, 11, 13, 21, 40));
        os.allowed = true; // allowed, and tried at once
        await s.setReportTime('21:50');
        await arm(s, DateTime(2026, 11, 13, 21, 42));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 13, 21, 50));
      });
    }

    Future<void> arm(AppSettings s, DateTime at, {ReportNotifier? via}) =>
        armOsDailySummary(
            dao: dao,
            settings: s,
            notifier: via ?? notifier,
            now: () => at,
            android: true);

    test('Android: days with the app closed, then opened after that day\'s '
        'card came and the time moved later: no second card', () async {
      final s = await settingsAt();
      dao.seed(_meal('2026-11-13', 650));
      await arm(s, fri19);
      os.deliverDue(DateTime(2026, 11, 15, 21, 40)); // Fri, Sat, Sun came
      await arm(s, DateTime(2026, 11, 15, 21, 50)); // the app opened
      await s.setReportTime('23:00');
      await arm(s, DateTime(2026, 11, 15, 22, 0));
      expect(os.pending[_id]!.when, DateTime(2026, 11, 16, 23, 0));
      os.deliverDue(DateTime(2026, 11, 16, 23, 30));
      expect(os.delivered.map((c) => c.title),
          ['Fri: 650 kcal', 'Sat: no meals logged', 'Sun: no meals logged', 'Mon: no meals logged']);
    });

    test('Android: a card the OS still lists past its slot (a force stop '
        'took the alarm) was not delivered: its day is armed', () async {
      final s = await settingsAt(reportTime: '12:00');
      await arm(s, DateTime(2026, 11, 13, 11, 0)); // Friday 12:00
      await s.setReportTime('23:00');
      await arm(s, DateTime(2026, 11, 13, 20, 30)); // past the grace window
      expect(os.shown, isEmpty);
      expect(os.pending[_id]!.when, DateTime(2026, 11, 13, 23, 0));
    });

    test('Android: a card found delivered is recorded apart from the '
        'posts: a claim the other engine made meanwhile stays', () async {
      final s = await settingsAt();
      await arm(s, fri19);
      os.deliverDue(DateTime(2026, 11, 13, 21, 35)); // Friday's came
      final prefs = await SharedPreferences.getInstance();
      final claim = '${DateTime(2026, 11, 14, 21, 30).toUtc()
          .toIso8601String()}@2026-11-14'; // Saturday's, claimed
      await prefs.setString(summaryLastPostedSlotPrefsKey, claim);
      await arm(s, DateTime(2026, 11, 14, 20, 0), via: os.notifier());
      expect(prefs.getString(summaryLastPostedSlotPrefsKey), claim);
      expect(prefs.getString(summaryLastDeliveredSlotPrefsKey),
          '${DateTime(2026, 11, 13, 21, 30).toUtc().toIso8601String()}'
          '@2026-11-13');
      expect(os.pending[_id]!.when, DateTime(2026, 11, 15, 21, 30),
          reason: 'Saturday is said: its claim');
    });
  });

  group('Android', () {
    Future<void> arm(AppSettings s, DateTime at, {ReportNotifier? via}) =>
        armOsDailySummary(
            dao: dao,
            settings: s,
            notifier: via ?? notifier,
            now: () => at,
            android: true);

    group('the nights armed ahead (no background job needed)', () {
      test('one arm holds the next nights: the next with the day, the '
          'rest with the empty-day text, each titled with its day', () async {
        dao.seed(_meal('2026-11-13', 650));
        await arm(await settingsAt(), fri19);
        expect(os.pending.keys, _nights(4));
        final byDay = [
          for (final id in _nights(4)) os.pending[id]!
        ];
        expect(byDay.first.when, DateTime(2026, 11, 13, 21, 30));
        expect(byDay.first.title, 'Fri: 650 kcal');
        expect(byDay.last.when, DateTime(2026, 11, 16, 21, 30));
        expect(byDay.map((c) => c.title).skip(1).toList(), [
          'Sat: no meals logged',
          'Sun: no meals logged',
          'Mon: no meals logged',
        ]);
        expect(byDay[1].body,
            'Log your next meal from a photo, a description or by hand.');
        expect(byDay.last.body,
            '${byDay[1].body}\nThe next summary comes after your next meal.');
      });

      test('nothing logged for weeks: three evenings say so, then it is quiet '
          'until the next meal', () async {
        final s = await settingsAt();
        await arm(s, fri19);
        os.deliverDue(DateTime(2026, 11, 19, 23, 0));
        expect(os.delivered.map((c) => c.title), [
          'Fri: no meals logged',
          'Sat: no meals logged',
          'Sun: no meals logged',
        ]);
        await arm(s, DateTime(2026, 11, 20, 9, 0)); // opened, nothing logged
        expect(os.pending, isEmpty);
        expect(await notifier.scheduledDailyAt(), isNull);
        expect(notifier.summaryWaitsForMeal, isTrue);
        final arms = notifier.summaryArms.value;
        dao.seed(_meal('2026-11-20', 700));
        await arm(s, DateTime(2026, 11, 20, 12, 0));
        expect(notifier.summaryWaitsForMeal, isFalse);
        expect(notifier.summaryArms.value, greaterThan(arms));
        expect(os.pending[_id]!.title, 'Fri: 700 kcal');
        expect(os.pending.keys, _nights(4));
      });

      test('never logged a meal: no card', () async {
        dao = _HookDao();
        await arm(await settingsAt(), fri19);
        expect(os.pending, isEmpty);
        expect(notifier.summaryWaitsForMeal, isTrue);
      });

      test('a meal logged on day 3 rebuilds the set from that day', () async {
        final s = await settingsAt();
        await arm(s, fri19);
        os.deliverDue(DateTime(2026, 11, 15, 23, 0)); // Fri, Sat, Sun came
        dao.seed(_meal('2026-11-16', 700));
        await arm(s, DateTime(2026, 11, 16, 12, 0)); // Monday, a meal saved
        expect(os.pending.keys.toList()..sort(), _nights(4));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 16, 21, 30));
        expect(os.pending[_id]!.title, 'Mon: 700 kcal');
        expect(os.pending[_id + 3]!.when, DateTime(2026, 11, 19, 21, 30));
        os.deliverDue(DateTime(2026, 11, 17, 23, 0));
        expect(os.delivered.map((c) => c.title).skip(3),
            ['Mon: 700 kcal', 'Tue: no meals logged']);
      });

      // Hunt 2026-12-12 (notif-1): a meal can be dated ahead — the editor
      // allows tomorrow; an import or a camera clock set ahead, any day —
      // and the nights ahead were built empty without reading it: with
      // the app not opened, Saturday's card said 'Sat: no meals logged, Nothing
      // logged that day' over a 650 kcal breakfast.
      test('a meal already dated ahead is in its night\'s card', () async {
        dao.seed(_meal('2026-11-13', 900));
        dao.seed(_meal('2026-11-14', 650)); // Saturday, logged on Friday
        dao.seed(_meal('2026-11-17', 300)); // Tuesday, imported
        await arm(await settingsAt(), fri19);
        expect(os.pending.keys, ReportNotifier.dailySetIds);
        expect(os.pending[_id]!.title, 'Fri: 900 kcal');
        expect(os.pending[_id + 1]!.title, 'Sat: 650 kcal');
        expect(os.pending[_id + 1]!.body,
            isNot(startsWith('Log your next meal')));
        expect(os.pending[_id + 2]!.title, 'Sun: no meals logged');
        expect(os.pending[_id + 4]!.title, 'Tue: 300 kcal');
        expect(os.pending[_id + 5]!.title, 'Wed: no meals logged');
        os.deliverDue(DateTime(2026, 11, 14, 23, 0)); // app never opened
        expect(os.delivered.map((c) => c.title),
            ['Fri: 900 kcal', 'Sat: 650 kcal']);
      });

      test('a night slot: the card about the day dated ahead carries it',
          () async {
        dao.seed(_meal('2026-11-14', 650)); // Saturday, logged on Friday
        await arm(await settingsAt(reportTime: '01:00'), fri19);
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 1, 0));
        expect(os.pending[_id]!.title, 'Fri: no meals logged');
        expect(os.pending[_id + 1]!.when, DateTime(2026, 11, 15, 1, 0));
        expect(os.pending[_id + 1]!.title, 'Sat: 650 kcal');
        expect(os.pending[_id + 2]!.title, 'Sun: no meals logged');
      });

      test('switching the summary off withdraws the whole set', () async {
        await arm(await settingsAt(), fri19);
        await arm(await settingsAt(summary: false), fri19);
        expect(os.pending, isEmpty);
        os.deliverDue(DateTime(2026, 12, 31));
        expect(os.delivered, isEmpty);
      });

      test('a new time moves the whole set', () async {
        await arm(await settingsAt(), fri19);
        await arm(await settingsAt(reportTime: '20:00'), fri19);
        expect(os.pending.keys, _nights(3));
        for (final c in os.pending.values) {
          expect((c.when.hour, c.when.minute), (20, 0));
        }
      });
    });

    // Every visit to the app arms up to four times, two arms as it is left
    // and two as it comes back, and each card handed over is a call to
    // Android's alarm service and a rewrite of the plugin's list.
    group('a card the OS holds as it is now is not handed over again', () {
      final noon = DateTime(2026, 11, 13, 12, 0);

      test('leaving the app and coming back: none', () async {
        final s = await settingsAt();
        dao.seed(_meal('2026-11-13', 650));
        await arm(s, noon); // the app opened
        expect(os.handedOver(), _nights(4));
        os.asked = 0;
        for (final at in [
          noon.add(const Duration(minutes: 2)), // inactive, hidden, paused
          noon.add(const Duration(minutes: 9)), // hidden, inactive, resumed
        ]) {
          await Future.wait([arm(s, at), arm(s, at), arm(s, at)]);
        }
        expect(os.handedOver(), isEmpty);
        expect(os.asked, 4, reason: 'four arms, one question each');
        os.deliverDue(DateTime(2026, 11, 20, 23, 0));
        expect(os.delivered.map((c) => c.title), [
          'Fri: 650 kcal',
          'Sat: no meals logged',
          'Sun: no meals logged',
          'Mon: no meals logged',
        ]);
      });

      test('a meal logged: that night\'s card, and the last ones, which '
          'move on', () async {
        final s = await settingsAt();
        await arm(s, noon);
        os.handedOver();
        dao.seed(_meal('2026-11-13', 650));
        await arm(s, noon.add(const Duration(minutes: 5)));
        // Friday's; Sunday's, no longer the last; Monday's, which is.
        expect(os.handedOver(), [_id, _id + 2, _id + 3]);
        expect(os.pending[_id]!.title, 'Fri: 650 kcal');
        dao.seed(_meal('2026-11-15', 300)); // dated ahead: Sunday
        await arm(s, noon.add(const Duration(minutes: 6)));
        expect(os.handedOver(), [_id + 2, _id + 3, _id + 4, _id + 5]);
        expect(os.pending[_id + 2]!.title, 'Sun: 300 kcal');
      });

      test('another time, language or day is another card: all of them',
          () async {
        final s = await settingsAt();
        await arm(s, noon);
        os.handedOver();
        await s.setReportTime('20:00');
        await arm(s, noon);
        expect(os.handedOver(), _nights(3));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 13, 20, 0));
        await s.setAppLanguage('zh');
        await arm(s, noon);
        expect(os.handedOver(), _nights(3));
        expect(os.pending[_id]!.title, '周五：没有记录');
        os.deliverDue(DateTime(2026, 11, 13, 20, 30));
        await arm(s, DateTime(2026, 11, 14, 9, 0)); // the next day
        expect(os.handedOver(), _nights(2));
        expect(os.pending.keys.toList()..sort(), _nights(2),
            reason: 'Sunday\'s old id: gone');
        expect(os.pending[_id]!.title, '周六：没有记录');
      });

      test('the empty-day text follows Watch Camera Roll: the empty days\' '
          'cards', () async {
        final s = await settingsAt();
        dao.seed(_meal('2026-11-13', 650));
        await arm(s, noon);
        os.handedOver();
        await s.setWatcherEnabled(!s.watcherEnabled);
        await arm(s, noon);
        expect(os.handedOver(), _nights(4).skip(1));
      });

      test('a card the OS no longer holds, or holds as another engine armed '
          'it: that one', () async {
        final s = await settingsAt();
        dao.seed(_meal('2026-11-13', 650));
        await arm(s, noon);
        os.handedOver();
        os.pending.remove(_id + 3);
        final tomorrow = os.pending[_id + 1]!;
        os.pending[_id + 1] = (
          title: tomorrow.title,
          body: 'an older text',
          when: tomorrow.when,
          payload: tomorrow.payload,
        );
        await arm(s, noon);
        expect(os.handedOver(), [_id + 1, _id + 3]);
        expect(os.pending[_id + 1]!.body, tomorrow.body);
      });

      // A force stop takes the alarms and tells nobody: the plugin's list,
      // which is all the app can ask, still names every card.
      test('each start of the app hands over all of them, whatever the list '
          'says', () async {
        final s = await settingsAt();
        await arm(s, noon);
        os.handedOver();
        final reopened = os.notifier(); // the app stopped, opened again
        await arm(s, noon, via: reopened);
        expect(os.handedOver(), _nights(3));
        await arm(s, noon, via: reopened);
        expect(os.handedOver(), isEmpty);
      });

      test('a first arm that was cut short: the next one hands over the '
          'cards it did not get to', () async {
        final s = await settingsAt();
        dao.seed(_meal('2026-11-13', 650));
        await arm(s, noon);
        os.handedOver();
        var refused = false;
        final reopened = os.notifier(onSchedule: () async {
          if (refused || os.log.length < 3) return;
          refused = true;
          throw StateError('the alarm service refused');
        });
        await expectLater(arm(s, noon, via: reopened), throwsStateError);
        expect(os.handedOver(), _nights(4).take(3));
        await arm(s, noon, via: reopened);
        expect(os.handedOver(), _nights(4).skip(3));
        await arm(s, noon, via: reopened);
        expect(os.handedOver(), isEmpty);
      });

      // Android settles how late an inexact alarm may come when it is set:
      // three quarters of the time then left, and only since Android 12 an
      // hour at most. Tonight's card as it was set at 08:00 may come ten
      // hours late, and one set again at 18:00 two and a half.
      group('a card whose slot has come closer is handed over again', () {
        test('the app opened in the morning and looked at in the evening, '
            'with nothing logged: tonight\'s card, once', () async {
          final s = await settingsAt(); // 21:30
          await arm(s, DateTime(2026, 11, 13, 8, 0));
          os.handedOver();
          await arm(s, DateTime(2026, 11, 13, 9, 0));
          expect(os.handedOver(), isEmpty, reason: 'next to nothing gained');
          await arm(s, DateTime(2026, 11, 13, 18, 0));
          expect(os.handedOver(), contains(_id));
          await arm(s, DateTime(2026, 11, 13, 18, 1));
          expect(os.handedOver(), isEmpty);
          await arm(s, DateTime(2026, 11, 13, 21, 0)); // half an hour before
          expect(os.handedOver(), contains(_id));
        });

        test('a new time counts from when it was set', () async {
          final s = await settingsAt(); // 21:30
          await arm(s, DateTime(2026, 11, 13, 8, 0));
          await s.setReportTime('23:30');
          os.handedOver();
          await arm(s, DateTime(2026, 11, 13, 20, 30)); // three hours before
          expect(os.handedOver(), _nights(3));
          await arm(s, DateTime(2026, 11, 13, 20, 40));
          expect(os.handedOver(), isEmpty);
          await arm(s, DateTime(2026, 11, 13, 22, 0)); // half of them gone
          expect(os.handedOver(), contains(_id));
        });

        test('over two days of visits no card may come much later than one '
            'set at that visit, and few are set', () async {
          final s = await settingsAt();
          final setAt = <int, DateTime>{};
          var visits = 0, handed = 0;
          for (var at = DateTime(2026, 11, 13, 7, 0);
              at.isBefore(DateTime(2026, 11, 15, 0, 0));
              at = at.add(const Duration(minutes: 47))) {
            os.deliverDue(at);
            visits++;
            // Leaving the app and coming back: four arms.
            for (var k = 0; k < 4; k++) {
              final now = at.add(Duration(minutes: k));
              await arm(s, now);
              for (final id in os.handedOver()) {
                setAt[id] = now;
                handed++;
              }
              for (final id in os.pending.keys) {
                final slot = os.pending[id]!.when;
                final allowed = slot.difference(setAt[id]!) * 0.75;
                expect(allowed * 0.9,
                    lessThanOrEqualTo(slot.difference(now) * 0.75),
                    reason: 'card $id at $now, set at ${setAt[id]}');
              }
            }
          }
          expect(visits, 53);
          expect(handed, lessThan(visits * 3),
              reason: 'of 12 a visit, were every arm to hand over all');
        });
      });

      test('Settings still shows the next summary when the OS will not say',
          () async {
        final s = await settingsAt();
        await arm(s, noon);
        await arm(s, noon);
        expect(notifier.nextDailyFire, DateTime(2026, 11, 13, 21, 30));
      });
    });

    group('day-named titles (a late card names the right day)', () {
      test('a 23:45 card that comes after midnight still says Friday',
          () async {
        dao.seed(_meal('2026-11-13', 1850));
        await arm(await settingsAt(reportTime: '23:45'), fri19);
        // The inexact alarm comes at 00:40; the title names the day.
        os.deliverDue(DateTime(2026, 11, 14, 0, 40));
        expect(os.delivered.single.title, 'Fri: 1,850 kcal');
      });

      test('in Chinese', () async {
        dao.seed(_meal('2026-11-13', 1850));
        await arm(await settingsAt(language: 'zh'), fri19);
        expect(os.pending[_id]!.title, '周五：1,850 千卡');
        expect(os.pending[_id + 1]!.title, '周六：没有记录');
        expect(os.pending[_id + 1]!.body, startsWith('下一餐可以用'));
      });

      test('a 00:30 card names the day that ended; so does an 08:00 '
          'one; 12:00 its own', () async {
        dao.seed(_meal('2026-11-13', 650));
        await arm(await settingsAt(reportTime: '00:30'), fri19);
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 0, 30));
        expect(os.pending[_id]!.title, 'Fri: 650 kcal');
        await arm(await settingsAt(reportTime: '08:00'), fri19);
        expect(os.pending[_id]!.title, 'Fri: 650 kcal');
        await arm(await settingsAt(reportTime: '12:00'), fri19);
        expect(os.pending[_id]!.title, 'Sat: no meals logged');
      });
    });

    group('a card still pending past its slot', () {
      test('is posted with the day as it stands — after the set is armed',
          () async {
        final s = await settingsAt();
        await arm(s, fri19);
        dao.seed(_meal('2026-11-13', 650)); // dinner at 21:40, alarm late
        os.log.clear();
        await arm(s, DateTime(2026, 11, 13, 21, 40));
        expect(os.shown.single.title, 'Fri: 650 kcal');
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 21, 30));
        expect(os.log.last, 'show:$_id',
            reason: 'every card is re-armed first: ${os.log}');
        expect(os.log.where((e) => e.startsWith('schedule')),
            hasLength(3));
      });

      test('a card the OS delivered is not posted again', () async {
        final s = await settingsAt();
        await arm(s, fri19);
        os.deliverDue(DateTime(2026, 11, 13, 21, 50));
        await arm(s, DateTime(2026, 11, 13, 22, 5));
        expect(os.shown, isEmpty);
      });

      test('a card the OS fires mid-arm is not posted as well', () async {
        final s = await settingsAt();
        await arm(s, fri19);
        // The alarm goes off while the arm reads the day's meals.
        dao.onRead = () => os.deliverDue(DateTime(2026, 11, 13, 21, 41));
        await arm(s, DateTime(2026, 11, 13, 21, 40));
        expect(os.delivered, hasLength(1), reason: 'the OS card');
        expect(os.shown, isEmpty, reason: 'one alert, not two');
      });

      test('three arms at once (a resume: hidden, inactive, resumed) post '
          'it once', () async {
        final s = await settingsAt();
        await arm(s, fri19);
        final at = DateTime(2026, 11, 13, 21, 40);
        await Future.wait([arm(s, at), arm(s, at), arm(s, at)]);
        expect(os.shown, hasLength(1));
        expect(os.pending.keys, _nights(2));
      });

      // Across engines (separate isolates) the record of the slot posted
      // is what both read: a background run that finds the plugin still
      // listing a card the app already posted — force-stopped alarms stay
      // in the plugin's list — does not post it again.
      test('a background run after the app posted it does not post it again',
          () async {
        final s = await settingsAt();
        await arm(s, fri19);
        await arm(s, DateTime(2026, 11, 13, 21, 40)); // the app posts it
        expect(os.shown, hasLength(1));
        os.pending[_id + 5] =
            os.card('t', 'b', DateTime(2026, 11, 13, 21, 30)); // still listed
        final background = os.notifier(); // another engine, same OS
        await arm(s, DateTime(2026, 11, 13, 21, 45), via: background);
        expect(os.shown, hasLength(1));
        expect(os.pending.keys.toList()..sort(), _nights(2),
            reason: 'the stale entry goes');
      });

      // W2 review (hunt 2026-12-12): the record of a card the OS delivered
      // went into the record of the posts, from what the arm had read as it
      // began. Two engines at once over a late card, the day after the OS
      // delivered one: the engine that read first put that day back over
      // the other's claim of the late card, claimed it as well, and both
      // posted it.
      test('two engines at once, the day after a card the OS delivered: '
          'the late card is posted once', () async {
        final s = await settingsAt();
        final disk = <String, Object>{};
        final appPrefs = _EnginePrefs(disk);
        Future<void> armVia(ReportNotifier via, SharedPreferences store,
                MealsDao from, DateTime at) =>
            armOsDailySummary(
                dao: from,
                settings: s,
                notifier: via,
                now: () => at,
                android: true,
                prefs: () async => store);
        dao.seed(_meal('2026-11-14', 800));
        await armVia(notifier, appPrefs, dao, fri19); // Friday first
        os.deliverDue(DateTime(2026, 11, 13, 21, 35)); // Friday's came
        // Saturday 21:40, its alarm late: the app (A) and a background run
        // (B) arm together. B reads the store first and looks for the
        // cards delivered once A has claimed Saturday's; neither replaces
        // the set before both have decided whether to post it.
        Future<void> upTo(Completer<void> c) =>
            c.future.timeout(const Duration(seconds: 2), onTimeout: () {});
        final aClaimed = Completer<void>(),
            aArming = Completer<void>(),
            bArming = Completer<void>();
        final appDao = _HookDao()
          ..seed(_meal('2026-11-14', 800))
          ..beforeRead = () async {
            aClaimed.complete(); // A's first read comes after its claim
            await upTo(bArming);
          };
        var bLooked = false;
        final background = os.notifier(
          onPending: () async {
            if (bLooked) return;
            bLooked = true;
            await upTo(aClaimed);
          },
          onSchedule: () async {
            if (bArming.isCompleted) return;
            bArming.complete();
            await upTo(aArming);
          },
        );
        final app = os.notifier(onSchedule: () async {
          if (!aArming.isCompleted) aArming.complete();
        });
        final at = DateTime(2026, 11, 14, 21, 40);
        await Future.wait([
          armVia(background, _EnginePrefs(disk), dao, at),
          armVia(app, appPrefs, appDao, at),
        ]);
        expect(os.shown.map((c) => c.title), ['Sat: 800 kcal']);
        expect(disk[summaryLastPostedSlotPrefsKey],
            '${DateTime(2026, 11, 14, 21, 30).toUtc().toIso8601String()}'
            '@2026-11-14@${at.toUtc().toIso8601String()}',
            reason: 'the claim of the post stands');
      });

      // Wave-1 review (hunt 2026-12-12): the night DST starts where clocks
      // jump at 03:00 (Europe/Athens, 2026-03-29), a 03:30 slot normalises
      // to 04:30. The record of a late card the app posted was read back
      // as that hour's own day — Sunday, not the Saturday it described —
      // so Sunday was taken for said and never armed. Meaningful under
      // TZ=Europe/Athens; true everywhere:
      //   TZ=Europe/Athens flutter test test/ui/os_summary_test.dart
      test('the night DST starts: a late 03:30 card the app posted does '
          'not take the next day with it', () async {
        final s = await settingsAt(reportTime: '03:30');
        dao.seed(_meal('2026-03-28', 900)); // Saturday
        dao.seed(_meal('2026-03-29', 700)); // Sunday
        await arm(s, DateTime(2026, 3, 28, 19, 0));
        expect(os.pending[_id]!.title, 'Sat: 900 kcal');
        await arm(s, DateTime(2026, 3, 29, 5, 0)); // the alarm is late
        expect(os.shown.single.title, 'Sat: 900 kcal');
        expect(os.pending[_id]!.when, DateTime(2026, 3, 30, 3, 30));
        expect(os.pending[_id]!.title, 'Sun: 700 kcal');
      });

      test('a record from before it kept the day is still read', () async {
        final s = await settingsAt();
        dao.seed(_meal('2026-11-13', 1200));
        // The app posted Friday's card (1.9.0 wrote the slot alone).
        SharedPreferences.setMockInitialValues({
          'settings.summary_enabled': true,
          'settings.report_time': '21:30',
          'settings.app_language': 'en',
          summaryLastPostedSlotPrefsKey:
              DateTime(2026, 11, 13, 21, 30).toUtc().toIso8601String(),
        });
        await arm(s, DateTime(2026, 11, 13, 21, 0));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 21, 30),
            reason: 'Friday is said');
        os.pending[_id] = os.card('t', 'b', DateTime(2026, 11, 13, 21, 30));
        await arm(s, DateTime(2026, 11, 13, 21, 40));
        expect(os.shown, isEmpty, reason: 'that slot is claimed already');
      });

      test('past the grace window it is dropped, and the set armed',
          () async {
        final s = await settingsAt();
        await arm(s, fri19);
        // A force stop at 20:00 took the alarms; the plugin still lists them.
        await arm(s, DateTime(2026, 11, 14, 9, 0));
        expect(os.shown, isEmpty, reason: 'eleven and a half hours late');
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 21, 30));
      });

      test('no in-process Timer: the OS card is the only delivery', () async {
        await notifier.scheduleDaily('21:30');
        await arm(await settingsAt(), fri19);
        expect(await notifier.scheduledDailyAt(),
            DateTime(2026, 11, 13, 21, 30));
        os.pending.clear();
        expect(await notifier.scheduledDailyAt(), isNull,
            reason: 'with no Timer, nothing pending means nothing armed');
      });
    });

    // Review 2026-11-19 (R10): with a slot after midnight, an arm between
    // midnight and the slot armed the next night's card — about the day
    // already begun — with the empty-day text, and with the watcher off
    // nothing rebuilt it unless the app was opened.
    group('a night slot armed between midnight and the slot', () {
      test('the next night\'s card carries the day already begun',
          () async {
        final s = await settingsAt(reportTime: '01:00');
        dao.seed(_meal('2026-11-15', 900)); // Sunday
        dao.seed(_meal('2026-11-16', 420)); // Monday, a 00:05 snack
        await arm(s, DateTime(2026, 11, 16, 0, 20));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 16, 1, 0));
        expect(os.pending[_id]!.title, 'Sun: 900 kcal');
        expect(os.pending[_id + 1]!.when, DateTime(2026, 11, 17, 1, 0));
        expect(os.pending[_id + 1]!.title, 'Mon: 420 kcal');
        expect(os.pending[_id + 1]!.body,
            isNot(startsWith('Log your next meal')));
        expect(os.pending[_id + 2]!.title, 'Tue: no meals logged',
            reason: 'a day not begun yet');
        os.deliverDue(DateTime(2026, 11, 17, 1, 30)); // app never opened
        expect(os.delivered.map((c) => c.title),
            ['Sun: 900 kcal', 'Mon: 420 kcal']);
      });

      test('at 03:30 too; a day slot\'s nights ahead stay empty', () async {
        dao.seed(_meal('2026-11-16', 610));
        await arm(await settingsAt(reportTime: '03:30'),
            DateTime(2026, 11, 16, 2, 0));
        expect(os.pending[_id + 1]!.title, 'Mon: 610 kcal');
        await arm(await settingsAt(reportTime: '12:00'),
            DateTime(2026, 11, 16, 2, 0));
        expect(os.pending[_id]!.title, 'Mon: 610 kcal');
        expect(os.pending[_id + 1]!.title, 'Tue: no meals logged');
      });
    });

    // Review 2026-11-19 (R8): Settings' Next summary row read only the
    // first id, and this engine's own note of what it armed.
    group('the next summary Settings shows', () {
      test('tonight\'s card came: the next armed night, not "Not scheduled"',
          () async {
        await arm(await settingsAt(), fri19);
        os.deliverDue(DateTime(2026, 11, 13, 21, 40));
        expect(os.pending.keys, isNot(contains(_id)));
        expect(await notifier.scheduledDailyAt(),
            DateTime(2026, 11, 14, 21, 30));
      });

      test('the other engine re-armed past the slot: its next card, not '
          'this engine\'s passed one', () async {
        final s = await settingsAt();
        await arm(s, fri19);
        os.deliverDue(DateTime(2026, 11, 13, 21, 40));
        await arm(s, DateTime(2026, 11, 13, 21, 45), via: os.notifier());
        expect(await notifier.scheduledDailyAt(),
            DateTime(2026, 11, 14, 21, 30));
      });

      test('while an arm replaces the set (its own note cleared first): '
          'what the OS still holds', () async {
        await arm(await settingsAt(), fri19);
        notifier.cancelDaily(); // as the arm does before re-arming
        expect(await notifier.scheduledDailyAt(),
            DateTime(2026, 11, 13, 21, 30));
      });
    });

    // Review 2026-11-19 (R7): the set re-armed for a time already passed
    // today starts tomorrow, and replaced today's card, armed for the old
    // time and not come yet: that day had no summary. The 30-minute job of
    // the old scheme posted the passed slot that evening.
    group('the time moved to before now', () {
      test('today\'s card is posted then, once, with the day as it stands',
          () async {
        final s = await settingsAt(); // 21:30
        dao.seed(_meal('2026-11-13', 1200));
        await arm(s, fri19);
        await s.setReportTime('20:00');
        os.log.clear();
        await arm(s, DateTime(2026, 11, 13, 20, 30));
        expect(os.shown.map((c) => c.title), ['Fri: 1,200 kcal']);
        expect(os.log.last, 'show:$_id',
            reason: 'the set is re-armed first: ${os.log}');
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 20, 0));
        expect(os.pending[_id]!.title, 'Sat: no meals logged');
        // Later arms, from either engine, post nothing more, and the OS
        // has no second Friday card to deliver.
        for (final at in [
          DateTime(2026, 11, 13, 20, 31),
          DateTime(2026, 11, 13, 21, 45),
          DateTime(2026, 11, 14, 1, 0),
        ]) {
          await arm(s, at);
          await arm(s, at, via: os.notifier());
        }
        os.deliverDue(DateTime(2026, 11, 14, 23, 0));
        expect(os.shown, hasLength(1));
        expect(os.delivered.map((c) => c.title), ['Sat: no meals logged']);
      });

      test('a night slot moved to the evening: the day it would have '
          'described is posted', () async {
        final s = await settingsAt(reportTime: '01:00');
        dao.seed(_meal('2026-11-13', 900));
        await arm(s, fri19); // Sat 01:00 holds Friday
        await s.setReportTime('20:00');
        await arm(s, DateTime(2026, 11, 13, 20, 30));
        expect(os.shown.map((c) => c.title), ['Fri: 900 kcal']);
        expect(os.pending[_id]!.title, 'Sat: no meals logged');
      });

      test('a later time is armed for today; nothing posted', () async {
        final s = await settingsAt();
        await arm(s, fri19);
        await s.setReportTime('22:00');
        await arm(s, DateTime(2026, 11, 13, 20, 30));
        expect(os.shown, isEmpty);
        expect(os.pending[_id]!.when, DateTime(2026, 11, 13, 22, 0));
      });

      test('a card already past its slot is the overdue rule\'s: posted '
          'once', () async {
        final s = await settingsAt();
        await arm(s, fri19);
        await s.setReportTime('20:00');
        await arm(s, DateTime(2026, 11, 13, 21, 40)); // 21:30 alarm late
        await arm(s, DateTime(2026, 11, 13, 21, 41), via: os.notifier());
        expect(os.shown, hasLength(1));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 20, 0));
      });

      // Review of the fix: moved back later the same evening, the set
      // armed Friday's card again for the later time, and the OS delivered
      // a second Friday card after the one the app had posted.
      for (final (old, sunday) in [
        ('21:30', false), // Friday's slot
        ('01:00', true), // Saturday 01:00, which describes Friday
      ]) {
        test('moved later again the same evening ($old): no second card for '
            'the day already posted', () async {
          final s = await settingsAt(reportTime: old);
          dao.seed(_meal('2026-11-13', 1200));
          await arm(s, fri19);
          await s.setReportTime('20:00');
          await arm(s, DateTime(2026, 11, 13, 20, 30));
          expect(os.shown.map((c) => c.title), ['Fri: 1,200 kcal']);
          await s.setReportTime(old);
          await arm(s, DateTime(2026, 11, 13, 20, 45));
          await arm(s, DateTime(2026, 11, 13, 20, 50), via: os.notifier());
          expect(os.pending.keys.toList()..sort(), _nights(3));
          final next = os.pending[_id]!;
          expect(next.title, 'Sat: no meals logged', reason: 'the night after');
          expect(next.when.day, sunday ? 15 : 14);
          os.deliverDue(DateTime(2026, 11, 15, 23, 0));
          expect(os.shown, hasLength(1));
          expect(os.delivered.map((c) => c.title),
              ['Sat: no meals logged', if (!sunday) 'Sun: no meals logged']);
        });
      }

      test('a late card the app posted, then a later time that evening: no '
          'second card either', () async {
        final s = await settingsAt(reportTime: '20:00');
        dao.seed(_meal('2026-11-13', 1200));
        await arm(s, fri19);
        await arm(s, DateTime(2026, 11, 13, 20, 40)); // the alarm is late
        expect(os.shown.map((c) => c.title), ['Fri: 1,200 kcal']);
        await s.setReportTime('21:30');
        await arm(s, DateTime(2026, 11, 13, 20, 45));
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 21, 30));
        os.deliverDue(DateTime(2026, 11, 14, 23, 0));
        expect(os.shown, hasLength(1));
        expect(os.delivered.map((c) => c.title), ['Sat: no meals logged']);
      });
    });

    group('the update day', () {
      test('today\'s slot passed and the old scheme had not posted it: '
          'posted once', () async {
        final s = await settingsAt(postedDate: '2026-11-12');
        dao.seed(_meal('2026-11-13', 900));
        await arm(s, DateTime(2026, 11, 13, 22, 0));
        expect(os.shown.single.title, 'Fri: 900 kcal');
        expect(await s.freshSummaryPostedDate(), '2026-11-13');
        await arm(s, DateTime(2026, 11, 13, 22, 30));
        expect(os.shown, hasLength(1));
      });

      test('already posted today by the old scheme, or a fresh install: '
          'nothing', () async {
        await arm(await settingsAt(postedDate: '2026-11-13'),
            DateTime(2026, 11, 13, 22, 0));
        expect(os.shown, isEmpty);
        await arm(await settingsAt(), DateTime(2026, 11, 13, 22, 0));
        expect(os.shown, isEmpty, reason: 'never posted: a new install');
      });

      test('only on the first arm of this scheme', () async {
        final s = await settingsAt(postedDate: '2026-11-11');
        await arm(s, fri19); // before the slot: nothing to catch up
        os.deliverDue(DateTime(2026, 11, 13, 21, 35)); // the OS card came
        await arm(s, DateTime(2026, 11, 13, 22, 0));
        expect(os.shown, isEmpty,
            reason: 'the 21:30 card was armed by the first arm');
        expect(os.delivered.single.title, 'Fri: no meals logged');
      });

      test('two engines\' first arms post it once', () async {
        final s = await settingsAt(postedDate: '2026-11-12');
        await arm(s, DateTime(2026, 11, 13, 22, 0));
        await arm(s, DateTime(2026, 11, 13, 22, 1), via: os.notifier());
        expect(os.shown, hasLength(1));
      });

      // Review 2026-11-19 (R11): the old scheme stored the slot's own date
      // (before the night rule a 00:30 summary was 'Today'), which the
      // night rule's day never equals, and today's slot had no grace
      // bound: a 00:30 user got a card about Thursday at whatever hour the
      // app first ran on Friday, after the old build's own 00:30 card.
      test('a night slot the old scheme posted: nothing, whenever the first '
          'arm comes', () async {
        for (final at in [
          DateTime(2026, 11, 13, 7, 0), // inside the grace window
          DateTime(2026, 11, 13, 15, 0),
          DateTime(2026, 11, 13, 23, 50),
        ]) {
          os = _FakeOs();
          notifier = os.notifier();
          final s = await settingsAt(
              reportTime: '00:30', postedDate: '2026-11-13'); // Fri 00:30
          dao.seed(_meal('2026-11-12', 1850));
          await arm(s, at);
          expect(os.shown, isEmpty, reason: 'first arm at $at');
        }
      });

      test('a night slot the old scheme missed: the day it describes, '
          'inside the grace window only', () async {
        dao = _HookDao()..seed(_meal('2026-11-12', 1850));
        // The old scheme last posted Thursday's 00:30 slot.
        var s = await settingsAt(reportTime: '00:30', postedDate: '2026-11-12');
        await arm(s, DateTime(2026, 11, 13, 7, 0));
        expect(os.shown.single.title, 'Thu: 1,850 kcal');
        expect(await s.freshSummaryPostedDate(), '2026-11-13',
            reason: 'in the old scheme\'s terms: that slot is posted');
        os = _FakeOs();
        notifier = os.notifier();
        s = await settingsAt(reportTime: '00:30', postedDate: '2026-11-12');
        await arm(s, DateTime(2026, 11, 13, 15, 0));
        expect(os.shown, isEmpty, reason: 'fourteen and a half hours late');
      });

      test('a day slot past the grace window: nothing', () async {
        final s = await settingsAt(reportTime: '08:00', postedDate: '2026-11-12');
        await arm(s, DateTime(2026, 11, 13, 16, 1));
        expect(os.shown, isEmpty);
        expect(os.pending[_id]!.when, DateTime(2026, 11, 14, 8, 0));
      });
    });
  });
}

typedef _Card = ({String title, String body, DateTime when, String payload});

/// The OS side: the pending cards by id, what was posted and delivered,
/// and the order of the calls.
class _FakeOs {
  _FakeOs({this.ios = false});

  /// iOS: a card posted on an id the OS holds a pending card on replaces
  /// that card (a UNNotificationRequest's identifier is its id). Android
  /// posts it beside the alarm.
  final bool ios;

  final pending = <int, _Card>{};
  final shown = <({int id, String title, String body})>[];
  final delivered = <_Card>[];
  final log = <String>[];

  /// Whether the phone shows the app's notifications.
  bool allowed = true;

  /// How often the pending cards were asked for.
  int asked = 0;

  /// The ids of the cards handed over since the last look.
  List<int> handedOver() {
    final ids = [
      for (final e in log)
        if (e.startsWith('schedule:')) int.parse(e.split(':').last)
    ];
    log.clear();
    return ids;
  }

  _Card card(String title, String body, DateTime when) => (
        title: title,
        body: body,
        when: when,
        payload: ReportNotifier.dailySlotPayload(when)
      );

  /// An engine's notifier over this OS. [onPending] and [onSchedule], when
  /// given, are awaited before each read of the pending cards and each
  /// card handed over: an engine held at that point.
  ReportNotifier notifier({
    Future<void> Function()? onPending,
    Future<void> Function()? onSchedule,
  }) =>
      ReportNotifier(
        presenter: (id, title, body) async {
          log.add('show:$id');
          shown.add((id: id, title: title, body: body));
          if (ios) pending.remove(id);
        },
        scheduler: (id, title, body, when, payload) async {
          if (onSchedule != null) await onSchedule();
          log.add('schedule:$id');
          pending[id] =
              (title: title, body: body, when: when, payload: payload);
        },
        canceller: (id) async {
          log.add('cancel:$id');
          pending.remove(id);
        },
        enabledProbe: () async => allowed,
        pendingIds: () async => pending.keys.toList(),
        pendingRequests: () async {
          asked++;
          if (onPending != null) await onPending();
          return [
            for (final MapEntry(key: id, value: c) in pending.entries)
              PendingNotificationRequest(id, c.title, c.body, c.payload),
          ];
        },
      );

  /// Delivers every card due by [at], earliest first, as the OS would.
  void deliverDue(DateTime at) {
    final due = pending.entries.where((e) => !e.value.when.isAfter(at)).toList()
      ..sort((a, b) => a.value.when.compareTo(b.value.when));
    for (final e in due) {
      delivered.add(e.value);
      pending.remove(e.key);
    }
  }
}

class _HookDao extends FakeDao {
  void Function()? onRead;

  /// Awaited once, before the next read: an engine held there.
  Future<void> Function()? beforeRead;

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) {
    final hook = onRead;
    onRead = null;
    hook?.call();
    final gate = beforeRead;
    beforeRead = null;
    if (gate != null) {
      return gate().then((_) => super.mealsBetween(startDate, endDate));
    }
    return super.mealsBetween(startDate, endDate);
  }
}

/// One engine's SharedPreferences: its own cache over a store both
/// engines share ([disk]), as two isolates' are. A read sees the store as
/// the last [reload] found it; a write reaches the store a round trip
/// later.
class _EnginePrefs implements SharedPreferences {
  _EnginePrefs(this.disk) {
    cache.addAll(disk);
  }

  final Map<String, Object> disk;
  final Map<String, Object> cache = {};

  Future<void> _roundTrip() => Future<void>.delayed(Duration.zero);

  Future<bool> _write(String key, Object? value) async {
    void put(Map<String, Object> to) {
      if (value == null) {
        to.remove(key);
      } else {
        to[key] = value;
      }
    }

    put(cache);
    await _roundTrip();
    put(disk);
    return true;
  }

  @override
  Future<void> reload() async {
    await _roundTrip();
    cache
      ..clear()
      ..addAll(disk);
  }

  @override
  String? getString(String key) => cache[key] as String?;
  @override
  bool? getBool(String key) => cache[key] as bool?;
  @override
  List<String>? getStringList(String key) =>
      (cache[key] as List<String>?)?.toList();
  @override
  Future<bool> setString(String key, String value) => _write(key, value);
  @override
  Future<bool> setBool(String key, bool value) => _write(key, value);
  @override
  Future<bool> setStringList(String key, List<String> value) =>
      _write(key, List<String>.of(value));
  @override
  Future<bool> remove(String key) => _write(key, null);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

Meal _meal(String date, num kcal) => Meal(
      id: 1,
      date: date,
      time: '7:00 PM',
      timestamp: '${date}T19:00:00',
      source: 'app_photo',
      imageHash: '',
      analysis: {
        'is_food': true,
        'total_calories': kcal,
        'total_protein_g': 30,
        'meal_description': 'Dinner',
      },
    );
