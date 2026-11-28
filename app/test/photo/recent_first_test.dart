// Every iOS background run offers the photos just taken first (RecentFirst,
// 2026-11-28): the Check new photos action runs as the Camera closes, and
// its 15 s should go to the photo just taken, not to the oldest one waiting.
//
// Pinned here on the real watcher, the real pipeline and the in-memory
// ledger, through the real background scan (headlessBackfillWith):
//   - the order: the recent photos first, behind the same day's photos not
//     checked yet (so a meal photo goes before its leftovers photo, and the
//     leftover check finds the meal), then the recent screenshots, then the
//     rest of the window oldest first;
//   - the watermark never passes a photo that was not checked, also when
//     the run is cut after the recent pass, and the next run checks it;
//   - each image is read and sent at most once per run, and the ledger
//     answers it in the next;
//   - a photo a meal already names is skipped unread, and counted once;
//   - what the budget turned away is counted once;
//   - with no photo in the last 15 minutes, or on Android, the order is
//     strict oldest first, as it was.
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/photo_scan_rig.dart'
    show ScreenshotAsset, ScriptedAnalyzer, foodReply, leftoverReply,
        serverBusyReply;
import '../ui/background_glue_test.dart' show EmittingIntake;
import '../ui/fakes.dart' show FakeAnalyzer, FakeDao;
import 'watcher_test.dart' show FakeAsset, FakePhotoLibrary;

class _Keys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// Today at [h]:[m] in the tests' world: the run starts at 12:15.
DateTime at(int h, [int m = 0, int day = 20]) => DateTime(2026, 11, day, h, m);

final DateTime runStart = at(12, 15);

class RecentRun {
  RecentRun(this.prefs, this.library, this.dao, this.analyzer);
  final SharedPreferences prefs;
  final FakePhotoLibrary library;
  final FakeDao dao;
  final ScriptedAnalyzer analyzer;
  final List<String> reads = [];
  final List<String> offered = [];
  late BackgroundRunRecorder recorder;

  FakeAsset photo(String id, int n, DateTime when) => FakeAsset(
      id, 'IMG_$id.HEIC', when, Uint8List.fromList([n, 0, 0]),
      onRead: () => reads.add(id));

  ScreenshotAsset shot(String id, int n, DateTime when) => ScreenshotAsset(
      id, 'IMG_$id.PNG', when, Uint8List.fromList([n, 0, 0]),
      onRead: () => reads.add(id));

  DateTime? get watermark =>
      readStoredInstant(prefs.getString(backgroundWatermarkPrefsKey));

  /// One background run, as iOS's runs make it: [recent] for the recent
  /// pass (null: Android's), the stored watermark as it stands.
  /// [stopAfter]: the run's time for starting photos is over once this
  /// many photos were sent (a run its time cut short).
  Future<void> run(
      {Duration? recent = iosRecentFirstWindow,
      int? stopAfter,
      bool skipsLogged = true}) async {
    final settings = await AppSettings.load(
        prefs: prefs, keyStore: _Keys()..data['gemini_api_key'] = 'k');
    recorder =
        BackgroundRunRecorder(prefs, platform: 'ios', clock: () => runStart);
    await recorder.begin(watermarkBefore: watermark);
    final intake = LibraryPhotoIntake(
        lookbackDays: () => 2,
        library: library,
        clock: () => runStart,
        onBackfillListed: recorder.listed,
        loggedAssetIds: dao.loggedAssetIds,
        scanSkipsLogged: skipsLogged,
        onScanSkippedLogged: recorder.alreadyLogged);
    await headlessBackfillWith(
      settings: settings,
      prefs: prefs,
      intake: intake,
      pipeline: () async => PhotoPipeline(
          dao: dao,
          analyzer: analyzer,
          hasher: (bytes) async => 'hash-${bytes.first}',
          thumbnailer: (_) async => null),
      showMealCard: (_, _, {payload}) async {},
      // Past the offer budget once [stopAfter] photos were sent.
      clock: () => stopAfter != null && offered.length >= stopAfter
          ? runStart.add(const Duration(minutes: 1))
          : runStart,
      budget: iosBackgroundBudget,
      startedAt: runStart,
      launchRecorded: true,
      recorder: recorder,
      recentFirstWindow: recent,
    );
  }
}

Future<RecentRun> rig({DateTime? watermark}) async {
  SharedPreferences.setMockInitialValues({
    'settings.watcher_enabled': true,
    'settings.lookback_days': 2,
    if (watermark != null)
      backgroundWatermarkPrefsKey: watermark.toUtc().toIso8601String(),
  });
  final prefs = await SharedPreferences.getInstance();
  final analyzer = ScriptedAnalyzer();
  final r = RecentRun(prefs, FakePhotoLibrary(), FakeDao(), analyzer);
  analyzer.onSend = (n) async => r.offered.add('$n');
  return r;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the photo just taken goes first, then the recent screenshots, then '
      'the rest of the window oldest first; each read once', () async {
    // Checked through 10:00. Yesterday's photo and this morning's
    // screenshot are still waiting; the lunch photo was taken 5 minutes
    // before the run, a screenshot 2 minutes before.
    final r = await rig(watermark: at(10));
    r.library.assets = [
      r.photo('yesterday', 1, at(20, 0, 19)),
      r.shot('morning-shot', 2, at(10, 30)),
      r.photo('lunch', 3, at(12, 10)),
      r.shot('menu-shot', 4, at(12, 13)),
    ];
    await r.run();
    expect(r.offered, ['3', '4', '2'],
        reason: 'lunch, then the recent screenshot, then the morning one; '
            "yesterday's photo is behind the watermark's overlap hour, so "
            'it was not listed');
    expect(r.reads, ['lunch', 'menu-shot', 'morning-shot'],
        reason: 'no photo read twice');
  });

  test('the same day\'s photos not checked yet go before the recent one: '
      'the leftover check finds the meal', () async {
    // The 11:30 lunch was never checked (no run since 11:00); its
    // leftovers were photographed at 12:10.
    final r = await rig(watermark: at(11));
    r.analyzer.script[1] = (_) => foodReply('Ramen', 700);
    r.analyzer.script[2] = (_) => leftoverReply();
    r.library.assets = [
      r.photo('lunch', 1, at(11, 30)),
      r.photo('leftovers', 2, at(12, 10)),
    ];
    await r.run();
    expect(r.offered, ['1', '2']);
    expect(r.analyzer.recentSeen[2], ['Ramen'],
        reason: 'the leftovers photo was sent with the meal it shows');
    expect(r.dao.meals, hasLength(1), reason: 'one meal, cut for leftovers');
  });

  test('a run cut after the recent pass leaves the watermark in front of '
      'the older photo it did not check, and the next run checks it',
      () async {
    final r = await rig(watermark: at(10));
    r.analyzer.script[2] = (_) => foodReply('Salad', 400);
    r.library.assets = [
      r.photo('older', 1, at(11)),
      r.photo('lunch', 2, at(12, 10)),
    ];
    // In the same day, unchecked: the older photo is in the recent pass
    // too, ahead of lunch. Cut before any photo: nothing moves.
    await r.run(stopAfter: 0);
    expect(r.offered, isEmpty);
    expect(r.watermark, at(10));
    // Older than the day: yesterday's photo is not in the recent pass.
    final y = await rig(watermark: at(20, 0, 19));
    y.analyzer.script[2] = (_) => foodReply('Salad', 400);
    y.library.assets = [
      y.photo('yesterday', 1, at(21, 0, 19)),
      y.photo('lunch', 2, at(12, 10)),
    ];
    await y.run(stopAfter: 1);
    expect(y.offered, ['2'], reason: 'lunch first, then the time was over');
    expect(y.dao.meals, hasLength(1));
    expect(y.watermark, at(20, 0, 19),
        reason: 'the recent pass reports no frontier, and the photo before '
            'lunch was not checked');
    expect(y.recorder.current!.released, 1,
        reason: "yesterday's photo, counted once although both passes met it");
    expect(y.recorder.current!.left, {BackgroundLeft.notOffered: 1});
    // The next run: lunch is answered by the ledger, yesterday's photo is
    // checked, and the watermark moves past both.
    y.offered.clear();
    await y.run();
    expect(y.offered, ['1']);
    expect(y.dao.meals, hasLength(1), reason: 'lunch is not logged twice');
    expect(y.watermark, at(12, 10));
  });

  test('a recent photo the time ran out for is counted once, though both '
      'passes meet it', () async {
    final r = await rig(watermark: at(12));
    r.analyzer.script[1] = (_) => foodReply('Tea', 80);
    r.library.assets = [
      r.photo('first', 1, at(12, 5)),
      r.photo('second', 2, at(12, 10)),
    ];
    await r.run(stopAfter: 1);
    expect(r.offered, ['1']);
    expect(r.recorder.current!.released, 1);
    expect(r.recorder.current!.left, {BackgroundLeft.notOffered: 1});
    expect(r.reads, ['first'], reason: 'the second photo was never read');
  });

  test('a photo the recent pass released is not offered again in that run, '
      'halts the watermark, and is offered by the next run', () async {
    final r = await rig(watermark: at(20, 0, 19));
    var busy = true;
    r.analyzer.script[2] = (_) => busy ? serverBusyReply : foodReply('Soup', 300);
    r.library.assets = [
      r.photo('yesterday', 1, at(21, 0, 19)),
      r.photo('lunch', 2, at(12, 10)),
    ];
    await r.run();
    expect(r.offered, ['2', '1'], reason: 'lunch once, then the rest');
    expect(r.watermark, at(21, 0, 19),
        reason: "past yesterday's photo, in front of lunch");
    busy = false;
    r.offered.clear();
    await r.run();
    expect(r.offered, ['2']);
    expect(r.dao.meals.map((m) => m.analysis['meal_description']), ['Soup']);
    expect(r.watermark, at(12, 10));
  });

  test('a recent photo a meal already names is skipped unread and counted '
      'once; one at or before the watermark does not go first', () async {
    final r = await rig(watermark: at(12, 5));
    r.library.assets = [
      r.photo('logged', 1, at(12, 2)),
      // Checked by the run before (not food): behind the watermark.
      r.photo('checked', 5, at(12, 3)),
      r.photo('lunch', 2, at(12, 10)),
    ];
    r.dao.ledger['hash-5'] = IngestionStatus.skipped;
    r.dao.meals.add(const Meal(
        id: 99,
        date: '2026-11-20',
        time: '12:02 PM',
        timestamp: '2026-11-20T12:02:00',
        source: 'photo',
        imageHash: 'hash-1',
        fileId: 'logged',
        analysis: {'meal_description': 'Toast', 'total_calories': 200}));
    await r.run();
    expect(r.reads, ['lunch', 'checked'],
        reason: 'the logged photo is not read, and the one checked before '
            'is read after lunch, in the overlap hour');
    expect(r.offered, ['2'], reason: 'the ledger answers the checked one');
    expect(r.recorder.current!.alreadyLogged, 1);
  });

  test('with no photo in the last 15 minutes, and on Android, the order is '
      'strict oldest first', () async {
    for (final recent in [iosRecentFirstWindow, null]) {
      final r = await rig(watermark: at(10));
      r.library.assets = [
        r.photo('b', 2, at(11, 30)),
        r.photo('a', 1, at(10, 30)),
        if (recent == null) r.photo('c', 3, at(12, 10)),
      ];
      await r.run(recent: recent);
      expect(r.offered, recent == null ? ['1', '2', '3'] : ['1', '2'],
          reason: '$recent');
    }
  });

  test('a recent photo taken before 04:00 brings the day before\'s photos '
      'not checked yet with it (the leftover check looks there too)',
      () async {
    final r = await rig(watermark: at(21, 0, 19));
    r.library.assets = [
      r.photo('late-dinner', 1, at(23, 40, 19)),
      r.photo('remains', 2, at(0, 5)),
    ];
    // The run starts at 12:15 in this world; move the remains into its
    // last 15 minutes with a run start just after it.
    final intake = LibraryPhotoIntake(
        lookbackDays: () => 2, library: r.library, clock: () => at(0, 10));
    final order = <String>[];
    intake.attachSink((p, _) async {
      order.add(p.assetId);
      return true;
    });
    await intake.backfillScan(
        since: at(20, 0, 19),
        recentFirst: RecentFirst(
            since: at(0, 10).subtract(iosRecentFirstWindow),
            checkedThrough: at(21, 0, 19)));
    expect(order, ['late-dinner', 'remains']);
  });

  test("the run's recent pass starts 15 minutes before its scan and goes no "
      'further back than its watermark; Android\'s run asks for none',
      () async {
    final r = await rig(watermark: at(11));
    final settings = await AppSettings.load(
        prefs: r.prefs, keyStore: _Keys()..data['gemini_api_key'] = 'k');
    for (final window in [iosRecentFirstWindow, null]) {
      final intake = EmittingIntake();
      await headlessBackfillWith(
        settings: settings,
        prefs: r.prefs,
        intake: intake,
        pipeline: () async =>
            PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer()),
        showMealCard: (_, _, {payload}) async {},
        clock: () => runStart,
        recentFirstWindow: window,
      );
      final asked = intake.recentFirstArgs.single;
      if (window == null) {
        expect(asked, isNull);
      } else {
        expect(asked!.since, at(12));
        expect(asked.checkedThrough, at(11));
      }
    }
    expect(iosRecentFirstWindow, const Duration(minutes: 15));
  });

  test('the leftover check\'s 04:00 rule and the recent pass agree', () {
    expect(recentFirstPreviousDayHour, 4);
    // PhotoPipeline's own rule (a literal there).
    expect(
        RegExp(r'when\.hour < 4 && \(previousDayContext').hasMatch(
            _pipelineSource()),
        isTrue);
  });
}

String _pipelineSource() {
  // Read through the test's working directory (app/).
  return File('lib/ui/photo_pipeline.dart').readAsStringSync();
}
