// The Check new photos action's answer (lib/ui/intent_scan.dart,
// 2026-11-28): one line, true in every state, in the app's language, and
// the map iOS reads. The trial build's lines were false in some states
// (review, 2026-11-28): "No new meal photos." over photos that were never
// read, "Logged 1 meal." for a leftovers photo, and nothing that said the
// open app had taken the photo.
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/shortcuts_runs.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/intent_scan.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

BackgroundRunSummary s(
        {String? stop = BackgroundStop.done,
        int meals = 0,
        int leftovers = 0,
        int waiting = 0,
        int checked = 0,
        int listed = 3,
        bool overlapped = false,
        Object? error}) =>
    BackgroundRunSummary(
        ok: true,
        stop: stop,
        trigger: BackgroundTrigger.shortcuts,
        meals: meals,
        leftovers: leftovers,
        waiting: waiting,
        checkedNoMeal: checked,
        listed: listed,
        overlapped: overlapped,
        error: error);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final AppLocalizations en = AppLocalizationsEn(), zh = AppLocalizationsZh();

  test('every way a run ends has its own line, in both languages', () {
    final cases = <(BackgroundRunSummary, bool, String, String)>[
      (s(meals: 1), false, 'Logged 1 meal.', '已记录 1 餐。'),
      (s(meals: 3, waiting: 2), false,
          'Logged 3 meals. 2 more photos are not checked yet.',
          '已记录 3 餐。还有 2 张照片没有检查。'),
      (s(leftovers: 1), false, 'Deducted leftovers from 1 meal.',
          '已从 1 餐中扣除剩菜。'),
      (s(meals: 1, leftovers: 2, waiting: 1), true,
          'Logged 1 meal. Deducted leftovers from 2 meals. 1 more photo is '
              'not checked yet.',
          '已记录 1 餐。已从 2 餐中扣除剩菜。还有 1 张照片没有检查。'),
      (s(waiting: 1), false, 'No meal logged. 1 photo is not checked yet.',
          '没有记录餐食，1 张照片还没有检查。'),
      (s(waiting: 4, stop: BackgroundStop.budget), false,
          'No meal logged. 4 photos are not checked yet.',
          '没有记录餐食，4 张照片还没有检查。'),
      (s(waiting: 1), true,
          'Chopstats is open now and checks new photos itself.',
          '筷拍已经打开，会自己检查新照片。'),
      (s(checked: 2), false, 'Checked 2 new photos. No meal was logged.',
          '检查了 2 张新照片，没有记录餐食。'),
      (s(), false, 'No new photos to check.', '没有需要检查的新照片。'),
      (s(stop: BackgroundStop.budget, listed: 0), false,
          'The check ran out of time. Open Chopstats to check new photos.',
          '这次检查的时间用完了。打开筷拍检查新照片。'),
      (s(stop: 'error:DatabaseException'), false,
          'The check stopped on an error. See Recent background scans in '
              'Chopstats.',
          '这次检查因错误停止了，详见筷拍的「最近的后台扫描」。'),
      (s(overlapped: true, stop: null), false,
          'Another photo check is running. Try again in a minute.',
          '另一次照片检查正在进行，请过一分钟再试。'),
    ];
    for (final (summary, onScreen, english, chinese) in cases) {
      expect(checkNewPhotosLine(en, summary, onScreen: onScreen), english);
      expect(checkNewPhotosLine(zh, summary, onScreen: onScreen), chinese);
    }
  });

  test('"no new photos" only when nothing was waiting, checked or logged',
      () {
    for (final summary in [
      s(waiting: 1),
      s(checked: 1),
      s(meals: 1),
      s(leftovers: 1),
      s(stop: BackgroundStop.budget, listed: 0),
    ]) {
      expect(checkNewPhotosLine(en, summary), isNot('No new photos to check.'));
    }
  });

  test('a guard says why whatever else, and the open app is named only for '
      'a run that passed the guards', () {
    expect(
        checkNewPhotosLine(en, s(stop: BackgroundStop.watcherOff),
            onScreen: true),
        'Watch Camera Roll is off in Chopstats, so no photo was checked.');
    expect(checkNewPhotosLine(en, s(meals: 1), onScreen: true),
        'Logged 1 meal.');
  });

  test("the map iOS reads: the value, the line and the log's fields", () {
    final reply = intentScanReply(s(meals: 2, leftovers: 1, waiting: 3), en);
    expect(reply, {
      'meals': 2,
      'leftovers': 1,
      'waiting': 3,
      'stop': 'done',
      'overlapped': false,
      'line': 'Logged 2 meals. Deducted leftovers from 1 meal. 3 more '
          'photos are not checked yet.',
    });
    expect(intentScanReply(s(stop: null, error: StateError('x')), en)['stop'],
        'error:StateError');
  });

  group('answerIntentScan', () {
    const channel = MethodChannel('test/intentscan/answer');
    late List<MethodCall> calls;
    late bool onScreen;

    setUp(() {
      calls = [];
      onScreen = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'onScreen' ? onScreen : null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    Future<SharedPreferences> prefs(String language) async {
      SharedPreferences.setMockInitialValues(
          {'settings.app_language': language});
      return SharedPreferences.getInstance();
    }

    test('Chopstats coming to the screen stops the run starting photos, and '
        'the line says the open app checks them', () async {
      final store = await prefs('en');
      final reply = await answerIntentScan(channel,
          loadPrefs: () async => store,
          scan: ({nativeLaunch, stopOffering}) async {
        expect(stopOffering!(), isFalse);
        // iOS: UIApplication.didBecomeActive during the run.
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
                channel.name,
                const StandardMethodCodec()
                    .encodeMethodCall(const MethodCall('appOnScreen')),
                (_) {});
        expect(stopOffering(), isTrue);
        return s(waiting: 1);
      });
      expect(reply['line'],
          'Chopstats is open now and checks new photos itself.');
      expect(calls.map((c) => c.method), ['done'],
          reason: 'known already: no need to ask');
    });

    test('asks iOS once at the end, and answers in the app language', () async {
      onScreen = true;
      final store = await prefs('zh');
      final reply = await answerIntentScan(channel,
          loadPrefs: () async => store,
          scan: ({nativeLaunch, stopOffering}) async => s(waiting: 2));
      expect(reply['line'], '筷拍已经打开，会自己检查新照片。');
      expect(calls.map((c) => c.method), ['onScreen', 'done']);
      expect(calls.last.arguments, reply);
    });

    // Settings' set-up page says when Shortcuts last ran the action and
    // what it did (2026-11-28). The run records keep 20 runs of either
    // kind, and a run that found another one going writes none, so the
    // answer is kept on its own, before iOS hears it and ends the engine.
    test('keeps its answer for Settings, from when the action began',
        () async {
      final store = await prefs('en');
      await answerIntentScan(channel,
          nativeLaunch: '2026-11-28T18:07:01.250Z',
          loadPrefs: () async => store,
          clock: () => DateTime.utc(2030),
          scan: ({nativeLaunch, stopOffering}) async =>
              s(meals: 1, waiting: 2, listed: 4, stop: BackgroundStop.budget));
      final note =
          decodeShortcutsRunNote(store.getString(shortcutsLastRunPrefsKey))!;
      expect(note.at, DateTime.utc(2026, 11, 28, 18, 7, 1, 250));
      expect(note.meals, 1);
      expect(note.waiting, 2);
      expect(note.listed, 4);
      expect(note.stop, BackgroundStop.budget);
      expect(calls.map((c) => c.method), ['onScreen', 'done']);
      // The same line again, from the note.
      expect(
          checkNewPhotosLine(en, summaryOfShortcutsNote(note),
              onScreen: note.onScreen),
          'Logged 1 meal. 2 more photos are not checked yet.');
    });

    test('a run that found another one going is kept too, and an error by '
        'its name', () async {
      final store = await prefs('en');
      await answerIntentScan(channel,
          loadPrefs: () async => store,
          clock: () => DateTime.utc(2026, 11, 28, 9),
          scan: ({nativeLaunch, stopOffering}) async =>
              s(overlapped: true, stop: null));
      var note =
          decodeShortcutsRunNote(store.getString(shortcutsLastRunPrefsKey))!;
      expect(note.at, DateTime.utc(2026, 11, 28, 9));
      expect(note.overlapped, isTrue);
      expect(checkNewPhotosLine(en, summaryOfShortcutsNote(note)),
          'Another photo check is running. Try again in a minute.');

      await answerIntentScan(channel,
          loadPrefs: () async => store,
          scan: ({nativeLaunch, stopOffering}) async =>
              throw StateError('boom'));
      note = decodeShortcutsRunNote(store.getString(shortcutsLastRunPrefsKey))!;
      expect(note.stop, 'error:StateError');
      expect(checkNewPhotosLine(en, summaryOfShortcutsNote(note)),
          'The check stopped on an error. See Recent background scans in '
          'Chopstats.');
    });

    test('a store that cannot be read still answers iOS', () async {
      final reply = await answerIntentScan(channel,
          loadPrefs: () async => throw StateError('locked'),
          scan: ({nativeLaunch, stopOffering}) async => s(meals: 1));
      expect(reply['meals'], 1);
      expect(calls.map((c) => c.method), ['onScreen', 'done']);
    });
  });

  // The page's fallback for a run that wrote no note (iOS ended it before
  // it answered; the trial build): its record, said with the same lines.
  test('a run record Shortcuts started says one of the same lines', () {
    final start = DateTime.utc(2026, 11, 28, 18);
    BackgroundRunRecord r(
            {bool finished = true,
            String stop = BackgroundStop.done,
            int listed = 0,
            int analyzed = 0,
            int saved = 0,
            int released = 0}) =>
        BackgroundRunRecord(
            start: start,
            end: finished ? start.add(const Duration(seconds: 20)) : null,
            platform: 'ios',
            enumerated: listed,
            analyzed: analyzed,
            saved: saved,
            released: released,
            stopReason: finished ? stop : null,
            trigger: BackgroundTrigger.shortcuts);
    String line(BackgroundRunRecord record) =>
        checkNewPhotosLine(en, summaryOfShortcutsRecord(record));
    expect(line(r(listed: 2, analyzed: 1, saved: 1, released: 1)),
        'Logged 1 meal. 1 more photo is not checked yet.');
    // A record's saved count is meals and leftover deductions together:
    // one deduction reads as a meal logged (review, 2026-11-28: the doc
    // said leftovers counted as photos checked).
    expect(summaryOfShortcutsRecord(r(listed: 1, analyzed: 1, saved: 1)).meals,
        1);
    // A run the action started that stopped because Chopstats came to the
    // screen names the open app, from the record too.
    expect(line(r(listed: 3, analyzed: 1, stop: BackgroundStop.appOpened)),
        'Chopstats is open now and checks new photos itself.');
    expect(line(r(listed: 3, analyzed: 2, released: 0)),
        'Checked 2 new photos. No meal was logged.');
    expect(line(r(listed: 3, released: 3, stop: BackgroundStop.budget)),
        'No meal logged. 3 photos are not checked yet.');
    expect(line(r(stop: BackgroundStop.noConsent)),
        'Sharing with your AI service is stopped in Chopstats, so no photo '
        'was checked.');
    expect(line(r(listed: 4)), 'No new photos to check.');
    expect(line(r(finished: false, listed: 3, analyzed: 1)),
        'The check ran out of time. Open Chopstats to check new photos.');
    expect(line(r(finished: false, listed: 3, analyzed: 1, saved: 1)),
        'Logged 1 meal.');
  });
}
