// SPIKE BUILD ONLY (2026-11-29): what a run the mealtime reminder's Check
// photos button started answers (lib/ui/intent_scan.dart): the card line
// that replaces the reminder, in both languages, the entry point's
// arguments, the steps it sends for the spike log, and no Shortcuts note.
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
        int? kcal,
        DateTime? mealAt,
        bool overlapped = false}) =>
    BackgroundRunSummary(
        ok: true,
        stop: stop,
        trigger: BackgroundTrigger.reminder,
        meals: meals,
        leftovers: leftovers,
        waiting: waiting,
        checkedNoMeal: checked,
        listed: listed,
        kcal: kcal,
        mealAt: mealAt,
        overlapped: overlapped);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final AppLocalizations en = AppLocalizationsEn(), zh = AppLocalizationsZh();
  final noon = DateTime(2026, 11, 29, 12, 10);

  test('the result card says what happened, in both languages', () {
    final cases = <(BackgroundRunSummary, String, String)>[
      (s(meals: 1, kcal: 650, mealAt: noon), 'Lunch logged: 650 kcal',
          '午餐已记录：650 千卡'),
      (s(meals: 1, kcal: 420, mealAt: DateTime(2026, 11, 29, 8)),
          'Breakfast logged: 420 kcal', '早餐已记录：420 千卡'),
      (s(meals: 1, kcal: 1250, mealAt: DateTime(2026, 11, 29, 19, 30)),
          'Dinner logged: 1,250 kcal', '晚餐已记录：1,250 千卡'),
      (s(meals: 1, kcal: 300, mealAt: DateTime(2026, 11, 29, 23, 30)),
          'Meal logged: 300 kcal', '一餐已记录：300 千卡'),
      (s(meals: 1, kcal: 650, mealAt: noon, waiting: 1),
          'Lunch logged: 650 kcal · 1 more photo waiting',
          '午餐已记录：650 千卡 · 还有 1 张照片待检查'),
      (s(meals: 2, kcal: 1150, mealAt: noon), '2 meals logged: 1,150 kcal',
          '已记录 2 餐：1,150 千卡'),
      (s(meals: 1), 'Logged 1 meal.', '已记录 1 餐。'),
      (s(leftovers: 1), 'Deducted leftovers from 1 meal.', '已从 1 餐中扣除剩菜。'),
      (s(), 'Nothing new to log', '没有需要记录的新内容'),
      (s(checked: 2), 'Nothing new to log', '没有需要记录的新内容'),
      (s(waiting: 1, stop: BackgroundStop.budget),
          '1 photo waiting. Tap Check photos again.',
          '1 张照片待检查，请再轻点一次「检查照片」。'),
      (s(stop: BackgroundStop.watcherOff),
          'Watch Camera Roll is off in Chopstats, so no photo was checked.',
          '筷拍的「监控相册」已关闭，没有检查照片。'),
      (s(stop: BackgroundStop.budget, listed: 0),
          'The check ran out of time. Open Chopstats to check new photos.',
          '这次检查的时间用完了。打开筷拍检查新照片。'),
      (s(stop: 'error:DatabaseException'),
          'The check stopped on an error. See Recent background scans in '
              'Chopstats.',
          '这次检查因错误停止了，详见筷拍的「最近的后台扫描」。'),
    ];
    for (final (summary, english, chinese) in cases) {
      expect(reminderCardLine(en, summary), english);
      expect(reminderCardLine(zh, summary), chinese);
    }
    expect(reminderCardLine(en, s(waiting: 1), onScreen: true),
        'Chopstats is open now and checks new photos itself.');
  });

  test('the times of day', () {
    expect(mealSlotOf(null), 'other');
    expect(mealSlotOf(DateTime(2026, 1, 1, 3, 59)), 'other');
    expect(mealSlotOf(DateTime(2026, 1, 1, 4)), 'breakfast');
    expect(mealSlotOf(DateTime(2026, 1, 1, 11)), 'lunch');
    expect(mealSlotOf(DateTime(2026, 1, 1, 16)), 'dinner');
    expect(mealSlotOf(DateTime(2026, 1, 1, 22)), 'other');
  });

  test("the entry point's arguments: the stamp, the trigger, the lock", () {
    expect(intentScanArgs(['2026-11-29T19:30:05.000Z']),
        (stamp: '2026-11-29T19:30:05.000Z', trigger: 'shortcuts', locked: null));
    expect(
        intentScanArgs(['2026-11-29T19:30:05.000Z', 'trigger=reminder', 'locked=1']),
        (stamp: '2026-11-29T19:30:05.000Z', trigger: 'reminder', locked: true));
    expect(intentScanArgs(['x', 'trigger=bogus', 'locked=0']),
        (stamp: 'x', trigger: 'shortcuts', locked: false));
    // Part (d), the timed wake, was left out of the spike: nothing starts a
    // run with its trigger (iOS and data reviews, 2026-11-29).
    expect(intentScanArgs(['x', 'trigger=wake']),
        (stamp: 'x', trigger: 'shortcuts', locked: null));
    expect(intentScanArgs(const []),
        (stamp: null, trigger: 'shortcuts', locked: null));
  });

  test('a reminder run: its steps go to iOS as they happen, its answer has '
      'the card line, and it leaves no Shortcuts note', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    const channel = MethodChannel('test/reminder');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'onScreen' ? false : null;
    });
    final reply = await answerIntentScan(channel,
        nativeLaunch: '2026-11-29T19:30:05.000Z',
        trigger: BackgroundTrigger.reminder,
        lockedAtStart: true,
        loadPrefs: () async => store,
        spikeScan: ({nativeLaunch, stopOffering, spike}) async {
          spike!('dart_start', {'at': '2026-11-29T19:30:06.000Z'});
          spike('photo_end', {'verdict': 'saved', 'ms': 11000});
          return s(meals: 1, kcal: 650, mealAt: noon);
        });
    expect(reply['card'], 'Lunch logged: 650 kcal');
    expect(reply['line'], 'Logged 1 meal.');
    final spikes = calls.where((c) => c.method == 'spike').toList();
    expect(spikes.map((c) => (c.arguments as Map)['event']),
        ['dart_start', 'photo_end']);
    expect((spikes[1].arguments as Map)['ms'], 11000);
    expect(calls.last.method, 'done');
    expect(calls.last.arguments, reply);
    expect(store.getString(shortcutsLastRunPrefsKey), isNull);
  });

  test("the action's own run is as it was: no card, no steps sent",
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    const channel = MethodChannel('test/action');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'onScreen' ? false : null;
    });
    final reply = await answerIntentScan(channel,
        nativeLaunch: '2026-11-29T19:30:05.000Z',
        loadPrefs: () async => store,
        scan: ({nativeLaunch, stopOffering}) async => s(meals: 1));
    expect(reply.containsKey('card'), isFalse);
    expect(calls.map((c) => c.method), ['onScreen', 'done']);
    expect(store.getString(shortcutsLastRunPrefsKey), isNotNull);
  });
}
