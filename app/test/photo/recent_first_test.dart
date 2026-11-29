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
//   - the overlap hour behind the watermark is re-read first (step 0), and
//     only what the ledger answers goes on: never a model call there;
//   - each image is sent at most once per run, and read once, but for one
//     step 0 let go (the last pass reads it again); the ledger answers it
//     in the next run;
//   - a photo a meal already names is skipped unread, and counted once;
//   - what the budget turned away is counted once;
//   - step 0 waits for no original past its time, and what the last pass
//     leaves of a photo step 0 let go goes to the late-import carry, which
//     the watermark then passes (where there is no carry, it holds it);
//   - with no photo in the last 15 minutes, or on Android, the order is
//     strict oldest first, as it was.
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/photo_changes.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart'
    show LibraryAsset;
import 'package:calorie_tracker/services/photo/scan_status.dart'
    show PhotoScanStatus;
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/intent_scan.dart' show checkNewPhotosLine;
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

/// The library's change history as the late-import cursor reads it: each
/// image the library got, in the order it got them. A token is how many it
/// had got then.
class History {
  History() {
    source.onCurrentToken = () => PhotoChangeToken(PhotoChangeStatus.ok,
        token: 'h${got.length}', deviceTag: source.deviceTag);
    source.onInsertedImagesSince = (token, _, _, _) => InsertedImages(
        PhotoChangeStatus.ok,
        token: 'h${got.length}',
        deviceTag: source.deviceTag,
        ids: [
          for (final a in got.sublist(int.parse(token!.substring(1))).reversed)
            InsertedImage(a.id, created: a.createDateTime),
        ]);
  }

  final FakePhotoChangeSource source = FakePhotoChangeSource();
  final List<LibraryAsset> got = [];

  /// A cursor over this history, its document in [root].
  LateImportCursor cursor(Directory root, DateTime Function() clock) =>
      LateImportCursor(
          source: source,
          store: LocalNoBackupStore(
              root: () async => root, createMissingDirectory: true),
          clock: clock);
}

/// The ids [cursor]'s carry holds; none without a cursor document.
Future<List<String>> carriedBy(LateImportCursor cursor) async => [
      for (final e in (await cursor.read())?.carry ?? const <LateImportEntry>[])
        e.id,
    ];

/// A photo whose original comes from iCloud: the first read starts a
/// download that takes [fetch] (real time); a read while it goes waits for
/// it, and one after it has the original at once.
class FetchedAsset extends FakeAsset {
  FetchedAsset(String id, DateTime when, Uint8List bytes,
      {required this.fetch, required this.events})
      : super(id, 'IMG_$id.HEIC', when, bytes);
  final Duration fetch;
  final List<String> events;
  Future<Uint8List?>? download;

  @override
  Future<Uint8List?> originBytes() {
    events.add('read $id');
    return download ??= Future<Uint8List?>.delayed(fetch, () {
      events.add('fetched $id');
      return bytes;
    });
  }
}

/// A photo whose first read gives its bytes, and every later one [later]:
/// 'no bytes', photo_manager's error ('read fails'), or the bytes again.
class ReadOnceAsset extends FakeAsset {
  ReadOnceAsset(String id, DateTime when, Uint8List bytes, {this.later = ''})
      : super(id, 'IMG_$id.HEIC', when, bytes);
  final String later;
  int reads = 0;

  @override
  Future<Uint8List?> originBytes() async {
    if (++reads == 1) return bytes;
    if (later == 'no bytes') return null;
    if (later == 'read fails') throw StateError('202: get originBytes error');
    return bytes;
  }
}

class RecentRun {
  RecentRun(this.prefs, this.library, this.dao, this.analyzer);
  final SharedPreferences prefs;
  final FakePhotoLibrary library;
  final FakeDao dao;
  final ScriptedAnalyzer analyzer;
  final List<String> reads = [];
  final List<String> offered = [];
  late BackgroundRunRecorder recorder;

  /// The late-import cursor a [timedRun]'s intake reads; null: none, as on
  /// a phone with no change history.
  LateImportCursor? lateImports;

  /// A [timedRun]'s clock: it moves only when a photo is read
  /// ([readTakes]) or sent to the model ([modelTakes]).
  DateTime? now;
  Duration readTakes = Duration.zero;
  Duration modelTakes = Duration.zero;

  void _read(String id) {
    reads.add(id);
    final t = now;
    if (t != null) now = t.add(readTakes);
  }

  FakeAsset photo(String id, int n, DateTime when) => FakeAsset(
      id, 'IMG_$id.HEIC', when, Uint8List.fromList([n, 0, 0]),
      onRead: () => _read(id));

  ScreenshotAsset shot(String id, int n, DateTime when) => ScreenshotAsset(
      id, 'IMG_$id.PNG', when, Uint8List.fromList([n, 0, 0]),
      onRead: () => _read(id));

  /// One iOS background run as the phone makes it, begun at [at]: the
  /// clock moves as photos are read and analyzed, the offer budget and the
  /// run's deadline count from [at], and the scan reports the photos it
  /// leaves waiting. What the action would say.
  Future<BackgroundRunSummary> timedRun(DateTime at) async {
    now = at;
    reads.clear();
    offered.clear();
    final settings = await AppSettings.load(
        prefs: prefs, keyStore: _Keys()..data['gemini_api_key'] = 'k');
    recorder = BackgroundRunRecorder(prefs,
        platform: 'ios',
        clock: () => now!,
        trigger: BackgroundTrigger.shortcuts);
    await recorder.begin(watermarkBefore: watermark);
    final tally = RunTally();
    final intake = LibraryPhotoIntake(
        lookbackDays: () => 2,
        library: library,
        clock: () => now!,
        onBackfillListed: recorder.listed,
        loggedAssetIds: dao.loggedAssetIds,
        scanSkipsLogged: true,
        onScanSkippedLogged: recorder.alreadyLogged,
        onScanWaiting: tally.waitingNow,
        lateImports: lateImports);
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
      clock: () => now!,
      budget: iosBackgroundBudget,
      startedAt: at,
      finishBy: at.add(iosRunDeadline),
      launchRecorded: true,
      recorder: recorder,
      recentFirstWindow: iosRecentFirstWindow,
      tally: tally,
    );
    return tally.summary(
        ok: true,
        record: recorder.current,
        trigger: BackgroundTrigger.shortcuts);
  }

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
  analyzer.onSend = (n) async {
    r.offered.add('$n');
    final t = r.now;
    if (t != null) r.now = t.add(r.modelTakes);
  };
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

  // Review, 2026-11-28: the photo at or before the watermark used to be
  // read after lunch, in the last pass; one slow model call later the
  // budget had no room for it, and the watermark stayed in front of it all
  // day. It is re-read first now, and the ledger answers it.
  test('a recent photo a meal already names is skipped unread and counted '
      'once; one at or before the watermark is re-read first', () async {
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
    expect(r.reads, ['checked', 'lunch'],
        reason: 'the logged photo is not read, and the one checked before '
            'is re-read ahead of lunch, in the overlap hour');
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

  // Review, 2026-11-28 (data and privacy): the tests above never let a
  // photo take time. With one model call of 13.5 s (the own server), the
  // overlap hour's photos at or before the watermark met an empty budget
  // in the last pass, were left unread, and held the watermark in front
  // of them for the rest of the day; every later run read the day's
  // photos again, and every line said a photo was "not checked yet" that
  // an earlier run had checked.
  group('a slow model call (13.5 s)', () {
    final en = AppLocalizationsEn();

    test('the overlap hour is re-checked first, the watermark moves past '
        'the photo just taken, and the line says only what is new',
        () async {
      for (final food in [true, false]) {
        final r = await rig(watermark: at(12, 5));
        r.modelTakes = const Duration(milliseconds: 13500);
        r.readTakes = const Duration(milliseconds: 100);
        // Not food, checked by the run before.
        r.dao.ledger['hash-5'] = IngestionStatus.skipped;
        if (food) r.analyzer.script[2] = (_) => foodReply('Pho', 650);
        r.library.assets = [
          r.photo('checked', 5, at(12, 3)),
          r.photo('lunch', 2, at(12, 10)),
        ];
        final s = await r.timedRun(at(12, 11));
        expect(r.reads, ['checked', 'lunch'], reason: '$food');
        expect(r.offered, ['2'], reason: 'the ledger answers the checked one');
        expect(r.watermark, at(12, 10), reason: 'past the photo just taken');
        expect(s.waiting, 0);
        expect(
            checkNewPhotosLine(en, s),
            food
                ? 'Logged 1 meal.'
                : 'Checked 1 new photo. No meal was logged.');
      }
    });

    test('a day of Camera closes: each run re-reads only the hour behind '
        'its watermark, the watermark follows, and every line is right',
        () async {
      final r = await rig(watermark: at(7, 50));
      r.modelTakes = const Duration(milliseconds: 13500);
      r.readTakes = const Duration(milliseconds: 100);
      r.dao.ledger['hash-1'] = IngestionStatus.skipped;
      r.library.assets = [r.photo('p7', 1, at(7, 45))];
      // Lunch at 12 and dinner at 19; the rest is not food.
      final reads = {
        8: ['p7', 'p8'],
        9: ['p7', 'p8', 'p9'],
        10: ['p8', 'p9', 'p10'],
        11: ['p9', 'p10', 'p11'],
        12: ['p10', 'p11', 'p12'],
        15: ['p11', 'p15'],
        19: ['p15', 'p19'],
      };
      var n = 10;
      for (final MapEntry(key: h, value: expected) in reads.entries) {
        n++;
        final meal = h == 12 || h == 19;
        if (meal) r.analyzer.script[n] = (_) => foodReply('Meal $h', 600);
        r.library.assets.add(r.photo('p$h', n, at(h)));
        final s = await r.timedRun(at(h, 1));
        expect(r.reads, expected,
            reason: '$h:00: the logged ones are skipped unread');
        expect(r.offered, ['$n'], reason: '$h:00: one model call');
        expect(r.watermark, at(h), reason: '$h:00');
        expect(s.waiting, 0, reason: '$h:00');
        expect(
            checkNewPhotosLine(en, s),
            meal
                ? 'Logged 1 meal.'
                : 'Checked 1 new photo. No meal was logged.',
            reason: '$h:00');
      }
    });

    test('what the run leaves after its watermark is waiting; what it left '
        'before the watermark is not', () async {
      final r = await rig(watermark: at(12, 5));
      r.modelTakes = const Duration(milliseconds: 13500);
      r.dao.ledger['hash-5'] = IngestionStatus.skipped;
      r.analyzer.script[2] = (_) => foodReply('Pho', 650);
      r.library.assets = [
        r.photo('checked', 5, at(12, 3)),
        r.photo('lunch', 2, at(12, 10)),
        r.photo('dessert', 3, at(12, 12)),
      ];
      final s = await r.timedRun(at(12, 13));
      expect(r.offered, ['2'], reason: 'no time for a second model call');
      expect(s.waiting, 1, reason: 'dessert');
      expect(checkNewPhotosLine(en, s),
          'Logged 1 meal. 1 more photo is not checked yet.');
      expect(r.watermark, at(12, 10));
    });

    test("a dense overlap hour gets step 0's few seconds, and the photo just "
        'taken still has time for its model call', () async {
      final r = await rig(watermark: at(12));
      r.modelTakes = const Duration(milliseconds: 13500);
      // Originals in iCloud, say.
      r.readTakes = const Duration(milliseconds: 500);
      for (var i = 0; i < 20; i++) {
        r.dao.ledger['hash-${100 + i}'] = IngestionStatus.skipped;
        r.library.assets.add(r.shot('s$i', 100 + i, at(11, 10 + i * 2)));
      }
      r.analyzer.script[2] = (_) => foodReply('Ramen', 700);
      r.library.assets.add(r.photo('lunch', 2, at(12, 10)));
      final s = await r.timedRun(at(12, 11));
      expect(recentFirstRecheckFor, const Duration(seconds: 3));
      expect(r.reads.indexOf('lunch'), 6,
          reason: '3 s of re-reads at 0.5 s each, then lunch');
      expect(r.offered, ['2']);
      expect((s.meals, s.waiting), (1, 0),
          reason: 'the overlap photos left unread were checked before');
      expect(checkNewPhotosLine(en, s), 'Logged 1 meal.');
      expect(r.watermark, at(12),
          reason: 'no time for the rest of the hour: that run leaves the '
              'watermark, and the next one tries again');
    });

    // Recheck, 2026-11-28: step 0 sent on every photo at or before the
    // watermark it met, and its 3 s only keeps a photo from starting, not a
    // model call already begun. A photo the library got late (a Meta
    // glasses import, iCloud from another device, AirDrop), dated before
    // the watermark and unknown to the ledger, took the run's one model
    // call, and the photo just taken waited for a later run.
    test('a photo of the overlap hour the ledger does not know is let go '
        'unsent: the photo just taken is the one sent, and the next run '
        'checks the other', () async {
      final r = await rig(watermark: at(12, 5));
      r.modelTakes = const Duration(milliseconds: 13500);
      r.readTakes = const Duration(milliseconds: 100);
      r.analyzer.script[7] = (_) => foodReply('Bagel', 300);
      r.analyzer.script[2] = (_) => foodReply('Pho', 650);
      r.library.assets = [
        r.photo('late', 7, at(12)),
        r.photo('lunch', 2, at(12, 10)),
      ];
      final s = await r.timedRun(at(12, 11));
      expect(r.offered, ['2'], reason: 'the photo just taken');
      expect(r.reads, ['late', 'lunch'],
          reason: 'read once by step 0, for the ledger; no time for it in '
              'the last pass');
      expect(r.dao.ledger.containsKey('hash-7'), isFalse,
          reason: 'nothing reserved or written for it');
      expect(r.recorder.current!.offered, 1, reason: 'lunch alone');
      expect(r.recorder.current!.left, {BackgroundLeft.notOffered: 1},
          reason: 'the last pass met it with no time left, once');
      expect(r.watermark, at(12, 5),
          reason: 'in front of the photo the run did not check');
      expect(checkNewPhotosLine(en, s), 'Logged 1 meal.');
      // The next run, with no photo of its last 15 minutes: no step 0, and
      // the last pass checks the late photo first.
      await r.timedRun(at(12, 30));
      expect(r.offered, ['7']);
      expect(r.dao.meals.map((m) => m.analysis['meal_description']),
          ['Pho', 'Bagel']);
      expect(r.watermark, at(12, 10));
    });

    test('with time for both, the last pass meets the photo step 0 let go '
        'as before, and checks it in the same run', () async {
      final r = await rig(watermark: at(12, 5));
      r.modelTakes = const Duration(seconds: 2);
      r.readTakes = const Duration(milliseconds: 100);
      r.analyzer.script[2] = (_) => foodReply('Pho', 650);
      r.library.assets = [
        r.photo('late', 7, at(12)),
        r.photo('lunch', 2, at(12, 10)),
      ];
      await r.timedRun(at(12, 11));
      expect(r.offered, ['2', '7'],
          reason: 'lunch first; the late photo is not held back for the run');
      expect(r.reads, ['late', 'lunch', 'late']);
      expect(r.recorder.current!.offered, 2);
      expect(r.recorder.current!.released, 0);
      expect(r.watermark, at(12, 10));
    });
  });

  // Recheck, 2026-11-28: step 0 hands the sink only the photos its
  // question says need no model call (the run's pipeline asks the ledger),
  // and with no question there is no step 0: nothing would keep the model
  // out of it.
  test('step 0 hands on only what its question says yes for; a no, a '
      'throw, or no question at all leaves the photo to the last pass',
      () async {
    final library = FakePhotoLibrary();
    final reads = <String>[];
    FakeAsset photo(String id, int n, DateTime when) => FakeAsset(
        id, 'IMG_$id.HEIC', when, Uint8List.fromList([n]),
        onRead: () => reads.add(id));
    library.assets = [
      photo('known', 1, at(11, 50)),
      photo('late', 2, at(11, 55)),
      photo('odd', 3, at(11, 58)),
      photo('lunch', 4, at(12, 10)),
    ];
    // Today's row as lunch is sent: what it counts as still to check.
    int? lunchTotal;
    Future<List<String>> scan(
        Future<bool> Function(IntakePhoto photo)? question) async {
      reads.clear();
      final status = PhotoScanStatus();
      final intake = LibraryPhotoIntake(
          lookbackDays: () => 2,
          library: library,
          clock: () => runStart,
          scanStatus: status);
      final order = <String>[];
      intake.attachSink((p, _) async {
        order.add(p.assetId);
        if (p.assetId == 'lunch') lunchTotal = status.total;
        return true;
      });
      await intake.backfillScan(
          since: at(11),
          recentFirst: RecentFirst(
              since: runStart.subtract(iosRecentFirstWindow),
              checkedThrough: at(12),
              answersWithoutModel: question));
      return order;
    }

    final asked = <String>[];
    expect(
        await scan((p) async {
          asked.add(p.assetId);
          if (p.assetId == 'odd') throw StateError('database is locked');
          return p.assetId == 'known';
        }),
        ['known', 'lunch', 'late', 'odd']);
    expect(asked, ['known', 'late', 'odd'],
        reason: 'asked in step 0 only, once each');
    expect(reads, ['known', 'late', 'odd', 'lunch', 'late', 'odd'],
        reason: 'what step 0 let go, the last pass reads again');
    expect(lunchTotal, 3,
        reason: 'Today\'s row still counts the two step 0 let go, and lunch');
    expect(await scan(null), ['lunch', 'known', 'late', 'odd'],
        reason: 'no step 0: the overlap hour comes in the last pass');
    expect(reads, ['lunch', 'known', 'late', 'odd']);
    expect(lunchTotal, 4);
  });

  // Review, 2026-11-28: the action's line counts the photos still waiting
  // from what the scan itself left after its watermark. Told from the
  // listing on, so a run the deadline ends mid-scan still has the count,
  // and the logged ones are asked about first, so they are never in it.
  test('the photos waiting are told from the listing, without the logged '
      'ones or those at or before the watermark, and drop with each '
      'verdict', () async {
    final library = FakePhotoLibrary();
    final dao = FakeDao()
      ..meals.add(const Meal(
          id: 3,
          date: '2026-11-20',
          time: '12:07 PM',
          timestamp: '2026-11-20T12:07:00',
          source: 'photo',
          imageHash: 'hash-9',
          fileId: 'logged',
          analysis: {'meal_description': 'Rice', 'total_calories': 300}));
    library.assets = [
      FakeAsset('old', 'IMG_old.HEIC', at(11, 30), Uint8List.fromList([1])),
      FakeAsset('logged', 'IMG_logged.HEIC', at(12, 7), Uint8List.fromList([9])),
      FakeAsset('a', 'IMG_a.HEIC', at(12, 9), Uint8List.fromList([2])),
      FakeAsset('b', 'IMG_b.HEIC', at(12, 12), Uint8List.fromList([3])),
    ];
    final counts = <int>[];
    final intake = LibraryPhotoIntake(
        lookbackDays: () => 2,
        library: library,
        clock: () => runStart,
        loggedAssetIds: dao.loggedAssetIds,
        scanSkipsLogged: true,
        onScanWaiting: counts.add);
    intake.attachSink((p, _) async => true);
    await intake.backfillScan(
        since: at(11),
        recentFirst: RecentFirst(
            since: runStart.subtract(iosRecentFirstWindow),
            checkedThrough: at(12, 5)));
    expect(counts, [2, 1, 0]);
  });

  // Second recheck, 2026-11-28. Step 0 let a late photo go unsent, and the
  // last pass then left it unread (one model call had used the time) and
  // halted its frontier there. Every Camera close after that had a new
  // photo, so the watermark stayed where it was all day, each run read
  // more of the day's photos again ahead of the photo just taken, and the
  // run that checked the late photo at last said the day's photos were
  // "not checked yet". The late-import carry keeps such a photo now, and
  // the watermark passes it.
  group('a photo step 0 let go, and the late-import carry', () {
    final en = AppLocalizationsEn();

    test('a late photo, then a Camera close an hour all afternoon, then a '
        'run with no new photo: the watermark follows every run, the photo '
        'just taken is the one sent, the late photo is sent once, by the '
        'late-import pass, and every line is right', () async {
      final r = await rig(watermark: at(12, 5));
      r.modelTakes = const Duration(milliseconds: 13500);
      r.readTakes = const Duration(milliseconds: 400);
      final root = Directory.systemTemp.createTempSync('recent_first_late');
      addTearDown(() => root.deleteSync(recursive: true));
      final history = History();
      final cursor =
          r.lateImports = history.cursor(root, () => r.now ?? runStart);
      // Not food, checked by the 12:06 run, whose late-import pass started
      // the cursor.
      r.dao.ledger['hash-3'] = IngestionStatus.skipped;
      r.library.assets = [r.photo('checked', 3, at(12, 3))];
      history.got.addAll(r.library.assets);
      await LibraryPhotoIntake(
              lookbackDays: () => 2,
              library: r.library,
              clock: () => at(12, 6),
              lateImports: cursor)
          .lateImportScan();
      // At 12:20, a photo taken at 12:00 reaches the library (glasses).
      r.analyzer.script[7] = (_) => foodReply('Bagel', 300);
      final late = r.photo('late', 7, at(12));
      r.library.assets.add(late);
      history.got.add(late);
      r.analyzer.script[29] = (_) => foodReply('Dinner', 800);
      final sent = <String>[];
      for (final (n, taken) in [
        (21, at(12, 30)),
        (22, at(13)),
        (23, at(14)),
        (24, at(15)),
        (25, at(16)),
        (29, at(19)),
      ]) {
        final shot = r.photo('p$n', n, taken);
        r.library.assets.add(shot);
        history.got.add(shot);
        final s = await r.timedRun(taken.add(const Duration(minutes: 1)));
        sent.addAll(r.offered);
        final when = '${taken.hour}:${taken.minute}';
        expect(r.offered, ['$n'], reason: '$when: the photo just taken');
        expect(r.reads.indexOf('p$n'), lessThanOrEqualTo(4),
            reason: '$when: behind the overlap hour alone, ${r.reads}');
        expect(r.watermark, taken, reason: '$when: past the late photo');
        expect(s.waiting, 0, reason: when);
        expect(
            checkNewPhotosLine(en, s),
            n == 29
                ? 'Logged 1 meal.'
                : 'Checked 1 new photo. No meal was logged.',
            reason: when);
      }
      expect(await carriedBy(cursor), contains('late'));
      // Nothing new: the late-import pass has room, and the late photo,
      // long out of the scan's window, is the one it sends.
      final s = await r.timedRun(at(19, 30));
      sent.addAll(r.offered);
      expect(r.offered, ['7']);
      expect(checkNewPhotosLine(en, s), 'Logged 1 meal.');
      expect(r.watermark, at(19));
      expect(sent.where((n) => n == '7'), hasLength(1), reason: 'sent once');
      expect(sent.toSet(), hasLength(sent.length),
          reason: 'no photo sent twice: $sent');
      expect(r.dao.meals.map((m) => m.analysis['meal_description']),
          ['Dinner', 'Bagel']);
      expect(await carriedBy(cursor), isNot(contains('late')),
          reason: 'it left the carry with its verdict');
    });

    test('whatever the last pass leaves of a photo step 0 let go (no time '
        'for it, released, over the glasses allowance, unreadable), the '
        'carry keeps, and the frontier passes it; with no cursor yet, or '
        'none, the frontier halts in front of it as before', () async {
      for (final way in [
        'no time',
        'released',
        'over the allowance',
        'no bytes',
        'read fails',
      ]) {
        for (final carry in ['started', 'not started', 'none']) {
          final root = Directory.systemTemp.createTempSync('recent_first_ways');
          addTearDown(() => root.deleteSync(recursive: true));
          final cursor =
              carry == 'none' ? null : History().cursor(root, () => runStart);
          final library = FakePhotoLibrary()
            ..assets = [
              FakeAsset('early', 'IMG_early.HEIC', at(11, 50),
                  Uint8List.fromList([1])),
              // Step 0 reads it; the last pass's read is [way]'s.
              ReadOnceAsset('late', at(12), Uint8List.fromList([2]),
                  later: way),
              FakeAsset('lunch', 'IMG_lunch.HEIC', at(12, 10),
                  Uint8List.fromList([3])),
            ];
          final intake = LibraryPhotoIntake(
              lookbackDays: () => 2,
              library: library,
              clock: () => runStart,
              lateImports: cursor,
              glassesPerScan: way == 'over the allowance' ? 0 : 15);
          if (carry == 'started') await intake.lateImportScan();
          final sent = <String>[];
          intake.attachSink((p, _) async {
            sent.add(p.assetId);
            if (p.assetId != 'late') return true;
            // As the pipeline does when the scan's allowance is used up.
            if (way == 'over the allowance') p.glassesQuota!.take(p.assetId);
            return false;
          });
          final label = '$way, carry $carry';
          final frontier = await intake.backfillScan(
              since: at(11, 5),
              shouldContinue:
                  way == 'no time' ? () => !sent.contains('lunch') : null,
              recentFirst: RecentFirst(
                  since: runStart.subtract(iosRecentFirstWindow),
                  checkedThrough: at(12, 5),
                  answersWithoutModel: (p) async => p.assetId != 'late'));
          expect(sent.first, 'early', reason: label);
          expect(sent.contains('late'),
              way == 'released' || way == 'over the allowance',
              reason: '$label: $sent');
          if (carry == 'started') {
            expect(frontier, at(12, 10), reason: '$label: past the late photo');
            expect(await carriedBy(cursor!), ['late'], reason: label);
          } else {
            expect(frontier, at(11, 50), reason: '$label: in front of it');
            if (cursor != null) expect(await cursor.read(), isNull);
          }
        }
      }
    });

    test('only a photo step 0 let go goes to the carry: a photo taken after '
        'the watermark that the last pass leaves (no time for it, or '
        'released) halts the frontier as before, and the next run has it',
        () async {
      for (final way in ['no time', 'released']) {
        final root = Directory.systemTemp.createTempSync('recent_first_new');
        addTearDown(() => root.deleteSync(recursive: true));
        final cursor = History().cursor(root, () => runStart);
        // Checked through yesterday 20:00: yesterday's 21:00 photo is not
        // in the recent pass, so the last pass alone meets it.
        final library = FakePhotoLibrary()
          ..assets = [
            FakeAsset('yesterday', 'IMG_yesterday.HEIC', at(21, 0, 19),
                Uint8List.fromList([1])),
            FakeAsset('lunch', 'IMG_lunch.HEIC', at(12, 10),
                Uint8List.fromList([2])),
          ];
        final intake = LibraryPhotoIntake(
            lookbackDays: () => 2,
            library: library,
            clock: () => runStart,
            lateImports: cursor);
        await intake.lateImportScan();
        final sent = <String>[];
        intake.attachSink((p, _) async {
          sent.add(p.assetId);
          return p.assetId == 'lunch';
        });
        final frontier = await intake.backfillScan(
            since: at(19, 0, 19),
            shouldContinue:
                way == 'no time' ? () => !sent.contains('lunch') : null,
            recentFirst: RecentFirst(
                since: runStart.subtract(iosRecentFirstWindow),
                checkedThrough: at(20, 0, 19),
                answersWithoutModel: (_) async => true));
        expect(sent, way == 'no time' ? ['lunch'] : ['lunch', 'yesterday']);
        expect(frontier, isNull, reason: '$way: in front of yesterday\'s');
        expect(await carriedBy(cursor), isEmpty, reason: way);
      }
    });

    test('behind a photo that already halted the frontier, one step 0 let go '
        'is not handed to the carry', () async {
      final root = Directory.systemTemp.createTempSync('recent_first_behind');
      addTearDown(() => root.deleteSync(recursive: true));
      final cursor = History().cursor(root, () => runStart);
      final library = FakePhotoLibrary()
        ..assets = [
          FakeAsset(
              'early', 'IMG_early.HEIC', at(11, 50), Uint8List.fromList([1])),
          FakeAsset('late', 'IMG_late.HEIC', at(12), Uint8List.fromList([2])),
          FakeAsset(
              'lunch', 'IMG_lunch.HEIC', at(12, 10), Uint8List.fromList([3])),
        ];
      final intake = LibraryPhotoIntake(
          lookbackDays: () => 2,
          library: library,
          clock: () => runStart,
          lateImports: cursor);
      await intake.lateImportScan();
      // The early photo is released (another engine is analyzing it).
      intake.attachSink((p, _) async => p.assetId == 'lunch');
      final frontier = await intake.backfillScan(
          since: at(11, 5),
          recentFirst: RecentFirst(
              since: runStart.subtract(iosRecentFirstWindow),
              checkedThrough: at(12, 5),
              answersWithoutModel: (p) async => p.assetId != 'late'));
      expect(frontier, isNull);
      expect(await carriedBy(cursor), isEmpty,
          reason: 'no watermark passes it in this run anyway');
    });

    // Second recheck, 2026-11-28: step 0's 3 s kept a photo from starting,
    // but not a read already begun. A late photo whose original came from
    // iCloud held the photo just taken for the whole download, and its
    // model call was then cut off at the run's 22 s.
    test("step 0 waits for no original past its time: that photo is let go "
        'unread, the photo just taken is sent, and the last pass reads the '
        'other once its download is done', () async {
      final events = <String>[];
      final library = FakePhotoLibrary()
        ..assets = [
          FetchedAsset('late', at(12), Uint8List.fromList([2]),
              fetch: const Duration(milliseconds: 600), events: events),
          FakeAsset(
              'lunch', 'IMG_lunch.HEIC', at(12, 10), Uint8List.fromList([3]),
              onRead: () => events.add('read lunch')),
        ];
      final status = PhotoScanStatus();
      final intake = LibraryPhotoIntake(
          lookbackDays: () => 2,
          library: library,
          clock: () => runStart,
          scanStatus: status);
      int? lunchTotal;
      intake.attachSink((p, _) async {
        events.add('sent ${p.assetId}');
        if (p.assetId == 'lunch') lunchTotal = status.total;
        return true;
      });
      final frontier = await intake.backfillScan(
          since: at(11, 5),
          recentFirst: RecentFirst(
              since: runStart.subtract(iosRecentFirstWindow),
              checkedThrough: at(12, 5),
              recheckFor: const Duration(milliseconds: 50),
              // The ledger would answer it: only its read's time counts.
              answersWithoutModel: (_) async => true));
      expect(events, [
        'read late',
        'read lunch',
        'sent lunch',
        'read late',
        'fetched late',
        'sent late',
      ]);
      expect(frontier, at(12, 10),
          reason: 'nothing was marked or released for it in step 0');
      expect(lunchTotal, 2,
          reason: 'Today\'s row still counts the photo step 0 let go');
    });

    test('a photo whose original step 0 had no time for, and the last pass '
        'had no time for either, goes to the carry, and the frontier passes '
        'it', () async {
      final root = Directory.systemTemp.createTempSync('recent_first_fetch');
      addTearDown(() => root.deleteSync(recursive: true));
      final cursor = History().cursor(root, () => runStart);
      final events = <String>[];
      final late = FetchedAsset('late', at(12), Uint8List.fromList([2]),
          fetch: const Duration(milliseconds: 300), events: events);
      final library = FakePhotoLibrary()
        ..assets = [
          late,
          FakeAsset(
              'lunch', 'IMG_lunch.HEIC', at(12, 10), Uint8List.fromList([3])),
        ];
      final intake = LibraryPhotoIntake(
          lookbackDays: () => 2,
          library: library,
          clock: () => runStart,
          lateImports: cursor);
      await intake.lateImportScan();
      intake.attachSink((p, _) async {
        events.add('sent ${p.assetId}');
        return true;
      });
      final frontier = await intake.backfillScan(
          since: at(11, 5),
          // One model call uses the run's time.
          shouldContinue: () => !events.contains('sent lunch'),
          recentFirst: RecentFirst(
              since: runStart.subtract(iosRecentFirstWindow),
              checkedThrough: at(12, 5),
              recheckFor: const Duration(milliseconds: 50),
              answersWithoutModel: (_) async => true));
      expect(events, ['read late', 'sent lunch']);
      expect(frontier, at(12, 10));
      expect(await carriedBy(cursor), ['late']);
      await late.download; // the fetch goes on; let it end with the test
      expect(events.last, 'fetched late');
    });
  });

  // The drain hands its pass to the intake through answeredBy (nit,
  // second recheck): a copy that lost recheckFor gave step 0 the default.
  test('answeredBy keeps the pass as it was, and adds the question', () {
    Future<bool> question(IntakePhoto _) async => true;
    final gate = question;
    final asked = RecentFirst(
            since: at(12),
            checkedThrough: at(11),
            recheckFor: const Duration(seconds: 7))
        .answeredBy(gate);
    expect(asked.since, at(12));
    expect(asked.checkedThrough, at(11));
    expect(asked.recheckFor, const Duration(seconds: 7));
    expect(asked.answersWithoutModel, same(gate));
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
