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
//   - with the library's change history started, a run with a recent photo
//     does not list the photos at or before its watermark: nothing is read
//     for them, the watermark follows the photo just taken however dense
//     that hour is, and a late photo there is sent once, by a later pass;
//     without the change history, the last pass reads them if the run has
//     time, and one it has no time for holds the watermark;
//   - such a run, having read none of those photos, never settles a rescan
//     by date the late-import cursor owes, and the rescan finds them;
//   - a watermark never stands on a second one of whose photos was left;
//   - each image is sent at most once per run, and read once;
//   - a photo a meal already names is skipped unread, and counted once;
//   - what the budget turned away is counted once;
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

/// A directory for a cursor's document, gone with the test.
Directory cursorRoot() {
  final root = Directory.systemTemp.createTempSync('recent_first');
  addTearDown(() => root.deleteSync(recursive: true));
  return root;
}

/// A photo whose original cannot be read now: no bytes ('no bytes'), or
/// photo_manager's error ('read fails'); for anything else, its bytes.
class BadReadAsset extends FakeAsset {
  BadReadAsset(String id, DateTime when, Uint8List bytes,
      {required this.fails, void Function()? onRead})
      : super(id, 'IMG_$id.HEIC', when, bytes, onRead: onRead);
  final String fails;

  @override
  Future<Uint8List?> originBytes() async {
    onRead?.call();
    if (fails == 'no bytes') return null;
    if (fails == 'read fails') throw StateError('202: get originBytes error');
    return bytes;
  }
}

/// The meal [Meal] a photo logged at [h]:[m] already has.
Meal mealOf(int id, String assetId, int n, int h, int m) {
  final hh = h.toString().padLeft(2, '0');
  final mm = m.toString().padLeft(2, '0');
  return Meal(
      id: id,
      date: '2026-11-20',
      time: '$h:$mm PM',
      timestamp: '2026-11-20T$hh:$mm:00',
      source: 'photo',
      imageHash: 'hash-$n',
      fileId: assetId,
      analysis: {'meal_description': 'Toast $n', 'total_calories': 200});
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

  /// The late-import cursor a run's intake reads; null: none, as on a
  /// phone with no change history.
  LateImportCursor? lateImports;

  /// The library's change history once [startHistory] started it.
  History? history;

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

  /// Starts the library's change history as the app's first late-import
  /// pass does: what the library holds now is behind its token, and each
  /// photo [add]ed from here on is one it hands over.
  Future<LateImportCursor> startHistory() async {
    final h = history = History()..got.addAll(library.assets);
    final cursor = lateImports = h.cursor(cursorRoot(), () => now ?? runStart);
    await LibraryPhotoIntake(
            lookbackDays: () => 2,
            library: library,
            clock: () => now ?? runStart,
            lateImports: cursor)
        .lateImportScan();
    expect(await cursor.read(), isNotNull, reason: 'the cursor has started');
    return cursor;
  }

  /// [a] reaches the library now (and its change history, once started).
  void add(FakeAsset a) {
    library.assets.add(a);
    history?.got.add(a);
  }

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
    reads.clear();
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
        onScanSkippedLogged: recorder.alreadyLogged,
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

  // Review, 2026-11-28, and its third round: a photo at or before the
  // watermark is read after the photo just taken, in the last pass; once
  // the change history has started, a run with a recent photo does not
  // list it at all.
  test('a recent photo a meal already names is skipped unread and counted '
      'once; a photo checked before the watermark is read after the photo '
      'just taken, or not listed once the change history has started',
      () async {
    for (final started in [false, true]) {
      final r = await rig(watermark: at(12, 5));
      r.library.assets = [
        r.photo('logged', 1, at(12, 2)),
        // Checked by the run before (not food): behind the watermark.
        r.photo('checked', 5, at(12, 3)),
        r.photo('logged-new', 6, at(12, 7)),
        r.photo('lunch', 2, at(12, 10)),
      ];
      if (started) await r.startHistory();
      r.dao.ledger['hash-5'] = IngestionStatus.skipped;
      r.dao.meals
        ..add(mealOf(99, 'logged', 1, 12, 2))
        ..add(mealOf(98, 'logged-new', 6, 12, 7));
      await r.run();
      final label = started ? 'history started' : 'no history';
      expect(r.reads, started ? ['lunch'] : ['lunch', 'checked'],
          reason: '$label: the logged photos are not read, and the one '
              'checked before comes after lunch, if at all');
      expect(r.offered, ['2'], reason: '$label: the ledger answers the rest');
      expect(r.recorder.current!.alreadyLogged, started ? 1 : 2,
          reason: '$label: the recent one counted once, though both passes '
              'met it');
      expect(r.recorder.current!.enumerated, started ? 2 : 4,
          reason: '$label: listed');
    }
  });

  test('with no photo in the last 15 minutes, and on Android, the order is '
      'strict oldest first, the hour behind the watermark included, also '
      'once the change history has started', () async {
    for (final started in [false, true]) {
      for (final recent in [iosRecentFirstWindow, null]) {
        final r = await rig(watermark: at(10));
        r.dao.ledger['hash-9'] = IngestionStatus.skipped;
        r.library.assets = [
          r.photo('b', 2, at(11, 30)),
          // Checked before: behind the watermark, in its overlap hour.
          r.photo('old', 9, at(9, 45)),
          r.photo('a', 1, at(10, 30)),
          if (recent == null) r.photo('c', 3, at(12, 10)),
        ];
        if (started) await r.startHistory();
        await r.run(recent: recent);
        final label = '$recent, history ${started ? 'started' : 'none'}';
        expect(r.offered, recent == null ? ['1', '2', '3'] : ['1', '2'],
            reason: label);
        expect(r.reads,
            recent == null ? ['old', 'a', 'b', 'c'] : ['old', 'a', 'b'],
            reason: label);
      }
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

    test('with the change history started, nothing is read for the hour '
        'behind the watermark: the watermark moves past the photo just '
        'taken, the line says only what is new, and nothing is left for '
        'later', () async {
      for (final food in [true, false]) {
        final r = await rig(watermark: at(12, 5));
        r.modelTakes = const Duration(milliseconds: 13500);
        r.readTakes = const Duration(milliseconds: 100);
        // Not food, checked by the run before.
        r.dao.ledger['hash-5'] = IngestionStatus.skipped;
        if (food) r.analyzer.script[2] = (_) => foodReply('Pho', 650);
        r.library.assets = [r.photo('checked', 5, at(12, 3))];
        await r.startHistory();
        r.add(r.photo('lunch', 2, at(12, 10)));
        final s = await r.timedRun(at(12, 11));
        expect(r.reads, ['lunch'], reason: '$food');
        expect(r.offered, ['2']);
        expect(r.watermark, at(12, 10), reason: 'past the photo just taken');
        expect(s.waiting, 0);
        expect(
            checkNewPhotosLine(en, s),
            food
                ? 'Logged 1 meal.'
                : 'Checked 1 new photo. No meal was logged.');
        // The record says what the run did: one photo listed and read,
        // none left, and not "Used its time".
        final record = r.recorder.current!;
        expect(record.enumerated, 1, reason: 'the photo just taken alone');
        expect(record.released, 0);
        expect(record.left, isEmpty);
        expect(record.stopReason, BackgroundStop.done);
      }
    });

    test('without the change history (none, or no cursor yet), the hour '
        'behind the watermark comes after the photo just taken: read when '
        'the run has time, and holding the watermark when it has none',
        () async {
      for (final history in ['none', 'not started']) {
        for (final slow in [true, false]) {
          final r = await rig(watermark: at(12, 5));
          r.modelTakes = slow
              ? const Duration(milliseconds: 13500)
              : const Duration(seconds: 2);
          r.readTakes = const Duration(milliseconds: 100);
          r.dao.ledger['hash-5'] = IngestionStatus.skipped;
          r.analyzer.script[2] = (_) => foodReply('Pho', 650);
          if (history == 'not started') {
            r.lateImports =
                History().cursor(cursorRoot(), () => r.now ?? runStart);
          }
          r.library.assets = [
            r.photo('checked', 5, at(12, 3)),
            r.photo('lunch', 2, at(12, 10)),
          ];
          final label = '$history, ${slow ? 'slow' : 'fast'}';
          await r.timedRun(at(12, 11));
          expect(r.offered, ['2'], reason: label);
          if (!slow) {
            expect(r.reads, ['lunch', 'checked'], reason: '$label: both');
            expect(r.watermark, at(12, 10), reason: label);
            continue;
          }
          expect(r.reads, ['lunch'], reason: '$label: no time after lunch');
          expect(r.watermark, at(12, 5),
              reason: '$label: in front of the photo left unread');
          expect(r.recorder.current!.left, {BackgroundLeft.notOffered: 1},
              reason: label);
          // The next run, with no photo of its last 15 minutes: oldest
          // first, and lunch is a meal now, skipped unread.
          await r.timedRun(at(12, 30));
          expect(r.reads, ['checked'], reason: label);
          expect(r.watermark, at(12, 10), reason: label);
        }
      }
    });

    test('a day of Camera closes: each run reads only the photo just taken, '
        'the watermark follows, and every line is right', () async {
      final r = await rig(watermark: at(7, 50));
      r.modelTakes = const Duration(milliseconds: 13500);
      r.readTakes = const Duration(milliseconds: 100);
      r.dao.ledger['hash-1'] = IngestionStatus.skipped;
      r.library.assets = [r.photo('p7', 1, at(7, 45))];
      await r.startHistory();
      // Lunch at 12 and dinner at 19; the rest is not food.
      var n = 10;
      for (final h in [8, 9, 10, 11, 12, 15, 19]) {
        n++;
        final meal = h == 12 || h == 19;
        if (meal) r.analyzer.script[n] = (_) => foodReply('Meal $h', 600);
        r.add(r.photo('p$h', n, at(h)));
        final s = await r.timedRun(at(h, 1));
        expect(r.reads, ['p$h'],
            reason: '$h:00: nothing read for the hour behind the watermark');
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

    test('what the run leaves after its watermark is waiting; what is at or '
        'before the watermark is not', () async {
      for (final started in [true, false]) {
        final r = await rig(watermark: at(12, 5));
        r.modelTakes = const Duration(milliseconds: 13500);
        r.dao.ledger['hash-5'] = IngestionStatus.skipped;
        r.analyzer.script[2] = (_) => foodReply('Pho', 650);
        r.library.assets = [r.photo('checked', 5, at(12, 3))];
        if (started) await r.startHistory();
        r.add(r.photo('lunch', 2, at(12, 10)));
        r.add(r.photo('dessert', 3, at(12, 12)));
        final s = await r.timedRun(at(12, 13));
        final label = started ? 'history started' : 'no history';
        expect(r.offered, ['2'],
            reason: '$label: no time for a second model call');
        expect(s.waiting, 1, reason: '$label: dessert');
        expect(checkNewPhotosLine(en, s),
            'Logged 1 meal. 1 more photo is not checked yet.',
            reason: label);
        expect(r.watermark, started ? at(12, 10) : at(12, 5),
            reason: started
                ? 'past lunch, in front of dessert'
                : 'in front of the photo checked before, left unread');
      }
    });

    // Third review, 2026-11-28: a dense hour behind the watermark (more
    // checked photos than the re-check of that hour read in its 3 s) left
    // the photos it never reached to the last pass, which had no time
    // after the model call: the watermark stayed all day, each run re-read
    // more of the day ahead of the photo just taken, and from the 16th
    // Camera close that photo's model call began at 8.7 s and was cut off
    // at 22 s in every run.
    test('a dense hour behind the watermark: every Camera close sends the '
        'photo just taken, reads nothing else, moves the watermark, and '
        'ends in time', () async {
      for (final (count, ms) in [(15, 300), (40, 100)]) {
        final r = await rig(watermark: at(12));
        r.modelTakes = const Duration(milliseconds: 13500);
        r.readTakes = Duration(milliseconds: ms);
        for (var i = 0; i < count; i++) {
          r.dao.ledger['hash-${100 + i}'] = IngestionStatus.skipped;
          r.library.assets.add(r.photo(
              'd$i', 100 + i, at(11, 2).add(Duration(seconds: 85 * i))));
        }
        await r.startHistory();
        for (var k = 0; k < 18; k++) {
          final n = 21 + k;
          final taken = at(12, 20).add(Duration(minutes: 20 * k));
          r.add(r.photo('p$n', n, taken));
          final start = taken.add(const Duration(minutes: 1));
          await r.timedRun(start);
          final label = '$count photos at $ms ms, $taken';
          expect(r.reads, ['p$n'], reason: label);
          expect(r.offered, ['$n'], reason: label);
          expect(r.watermark, taken, reason: '$label: the watermark follows');
          expect(r.now!.difference(start), lessThan(iosRunDeadline),
              reason: '$label: over before the run\'s deadline');
        }
      }
    });

    // Recheck, 2026-11-28: a photo the library got late (a Meta glasses
    // import, iCloud from another device, AirDrop), dated before the
    // watermark and unknown to the ledger, took the run's one model call
    // from the photo just taken.
    test('a photo the library got late, dated at or before the watermark, '
        'waits behind the photo just taken, and a later run sends it once',
        () async {
      for (final started in [true, false]) {
        final r = await rig(watermark: at(12, 5));
        r.modelTakes = const Duration(milliseconds: 13500);
        r.readTakes = const Duration(milliseconds: 100);
        r.analyzer.script[7] = (_) => foodReply('Bagel', 300);
        r.analyzer.script[2] = (_) => foodReply('Pho', 650);
        if (started) await r.startHistory();
        r.add(r.photo('late', 7, at(12)));
        r.add(r.photo('lunch', 2, at(12, 10)));
        final label = started ? 'history started' : 'no history';
        final s = await r.timedRun(at(12, 11));
        expect(r.offered, ['2'], reason: '$label: the photo just taken');
        expect(r.reads, ['lunch'], reason: '$label: the late one is not read');
        expect(r.dao.ledger.containsKey('hash-7'), isFalse,
            reason: '$label: nothing reserved or written for it');
        expect(r.watermark, started ? at(12, 10) : at(12, 5),
            reason: started
                ? 'past it: the change history hands it over'
                : 'in front of the photo the run did not check');
        expect(checkNewPhotosLine(en, s), 'Logged 1 meal.', reason: label);
        final sent = [...r.offered];
        // The next run, with no photo of its last 15 minutes: oldest first.
        await r.timedRun(at(12, 30));
        sent.addAll(r.offered);
        expect(r.offered, ['7'], reason: label);
        expect(sent, ['2', '7'], reason: '$label: each sent once');
        expect(r.dao.meals.map((m) => m.analysis['meal_description']),
            ['Pho', 'Bagel'],
            reason: label);
        expect(r.watermark, at(12, 10), reason: label);
      }
    });

    test('with time for both, the late photo is checked in the same run, '
        'after the photo just taken: by the late-import pass once the change '
        'history has started, else by the last pass', () async {
      for (final started in [true, false]) {
        final r = await rig(watermark: at(12, 5));
        r.modelTakes = const Duration(seconds: 2);
        r.readTakes = const Duration(milliseconds: 100);
        r.analyzer.script[2] = (_) => foodReply('Pho', 650);
        if (started) await r.startHistory();
        r.add(r.photo('late', 7, at(12)));
        r.add(r.photo('lunch', 2, at(12, 10)));
        await r.timedRun(at(12, 11));
        final label = started ? 'history started' : 'no history';
        expect(r.offered, ['2', '7'],
            reason: '$label: lunch first; the late photo is not held back');
        expect(r.reads, ['lunch', 'late'], reason: '$label: each read once');
        expect(r.recorder.current!.offered, 2, reason: label);
        expect(r.recorder.current!.released, 0, reason: label);
        expect(r.watermark, at(12, 10), reason: label);
      }
    });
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

  // Second recheck and third review, 2026-11-28. The re-check of the hour
  // behind the watermark let a late photo go unsent, and the last pass
  // then left it unread (one model call had used the time) and halted its
  // frontier there. Every Camera close after that had a new photo, so the
  // watermark stayed where it was all day, each run read more of the
  // day's photos again ahead of the photo just taken, and the run that
  // checked the late photo at last said the day's photos were "not checked
  // yet". With the change history started, such a scan does not list the
  // photos at or before its watermark: the history hands a late one over.
  group('the change history and the hour behind the watermark', () {
    final en = AppLocalizationsEn();

    test('a late photo, then a Camera close an hour all afternoon, then a '
        'run with no new photo: the watermark follows every run, the photo '
        'just taken is the one sent and the only one read, the late photo '
        'is sent once, by the late-import pass, and every line is right',
        () async {
      final r = await rig(watermark: at(12, 5));
      r.modelTakes = const Duration(milliseconds: 13500);
      r.readTakes = const Duration(milliseconds: 400);
      // Not food, checked by the 12:06 run, whose late-import pass started
      // the cursor.
      r.dao.ledger['hash-3'] = IngestionStatus.skipped;
      r.library.assets = [r.photo('checked', 3, at(12, 3))];
      final cursor = await r.startHistory();
      // At 12:20, a photo taken at 12:00 reaches the library (glasses).
      r.analyzer.script[7] = (_) => foodReply('Bagel', 300);
      r.add(r.photo('late', 7, at(12)));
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
        r.add(r.photo('p$n', n, taken));
        final s = await r.timedRun(taken.add(const Duration(minutes: 1)));
        sent.addAll(r.offered);
        final when = '${taken.hour}:${taken.minute}';
        expect(r.offered, ['$n'], reason: '$when: the photo just taken');
        expect(r.reads, ['p$n'], reason: '$when: and nothing else read');
        expect(r.watermark, taken, reason: '$when: past the late photo');
        expect(s.waiting, 0, reason: when);
        expect(
            checkNewPhotosLine(en, s),
            n == 29
                ? 'Logged 1 meal.'
                : 'Checked 1 new photo. No meal was logged.',
            reason: when);
      }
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

    test('without a started change history, whatever the last pass leaves '
        'of a photo at or before the watermark (no time for it, released, '
        'over the glasses allowance, unreadable) holds the frontier; with '
        'one, the scan does not list it, and the frontier passes it unread',
        () async {
      for (final way in [
        'no time',
        'released',
        'over the allowance',
        'no bytes',
        'read fails',
      ]) {
        for (final history in ['started', 'not started', 'none']) {
          final cursor = history == 'none'
              ? null
              : History().cursor(cursorRoot(), () => runStart);
          final reads = <String>[];
          final library = FakePhotoLibrary()
            ..assets = [
              FakeAsset('early', 'IMG_early.HEIC', at(11, 50),
                  Uint8List.fromList([1]),
                  onRead: () => reads.add('early')),
              BadReadAsset('late', at(12), Uint8List.fromList([2]),
                  fails: way, onRead: () => reads.add('late')),
              FakeAsset('lunch', 'IMG_lunch.HEIC', at(12, 10),
                  Uint8List.fromList([3]),
                  onRead: () => reads.add('lunch')),
            ];
          final intake = LibraryPhotoIntake(
              lookbackDays: () => 2,
              library: library,
              clock: () => runStart,
              lateImports: cursor,
              glassesPerScan: way == 'over the allowance' ? 0 : 15);
          if (history == 'started') await intake.lateImportScan();
          final sent = <String>[];
          intake.attachSink((p, _) async {
            sent.add(p.assetId);
            if (p.assetId != 'late') return true;
            // As the pipeline does when the scan's allowance is used up.
            if (way == 'over the allowance') p.glassesQuota!.take(p.assetId);
            return false;
          });
          final label = '$way, history $history';
          final frontier = await intake.backfillScan(
              since: at(11, 5),
              shouldContinue:
                  way == 'no time' ? () => !sent.contains('early') : null,
              recentFirst: RecentFirst(
                  since: runStart.subtract(iosRecentFirstWindow),
                  checkedThrough: at(12, 5)));
          expect(sent.first, 'lunch', reason: '$label: the photo just taken');
          if (history == 'started') {
            expect(reads, ['lunch'],
                reason: '$label: nothing at or before the watermark listed');
            expect(frontier, at(12, 10), reason: label);
            expect(await carriedBy(cursor!), isEmpty,
                reason: '$label: the scan writes nothing to the cursor');
          } else {
            expect(
                reads,
                way == 'no time'
                    ? ['lunch', 'early']
                    : ['lunch', 'early', 'late'],
                reason: label);
            expect(sent.contains('late'),
                way == 'released' || way == 'over the allowance',
                reason: '$label: $sent');
            expect(frontier, at(11, 50), reason: '$label: in front of it');
            if (cursor != null) expect(await cursor.read(), isNull);
          }
        }
      }
    });

    test('a photo taken after the watermark that the last pass leaves (no '
        'time for it, or released) halts the frontier, with the change '
        'history started too, and the scan hands nothing to the carry',
        () async {
      for (final way in ['no time', 'released']) {
        final cursor = History().cursor(cursorRoot(), () => runStart);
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
                checkedThrough: at(20, 0, 19)));
        expect(sent, way == 'no time' ? ['lunch'] : ['lunch', 'yesterday']);
        expect(frontier, isNull, reason: '$way: in front of yesterday\'s');
        expect(await carriedBy(cursor), isEmpty, reason: way);
      }
    });

    // Third review, 2026-11-28: creation dates have whole seconds. The
    // watermark stood on the second of lunch's first photo though another
    // photo taken in that same second was left for later, and the next
    // Camera close, which does not list the photos at or before its
    // watermark once the change history has started, never checked it.
    test('two photos taken in the same second, and time for one: the '
        'watermark stays before that second, and the next Camera close '
        'checks the other first', () async {
      final r = await rig(watermark: at(12));
      r.modelTakes = const Duration(milliseconds: 13500);
      r.readTakes = const Duration(milliseconds: 100);
      r.analyzer.script[1] = (_) => foodReply('Ramen', 700);
      await r.startHistory();
      final second = at(12, 10).add(const Duration(seconds: 7));
      r.add(r.photo('lunch', 1, second));
      r.add(r.photo('menu', 2, second));
      await r.timedRun(at(12, 11));
      expect(r.offered, ['1'], reason: 'time for one model call');
      expect(r.watermark, at(12),
          reason: 'not on the second the menu photo was left in');
      r.add(r.photo('tea', 3, at(12, 30)));
      await r.timedRun(at(12, 31));
      expect(r.offered, ['2'],
          reason: "the menu photo, the same day's photo not checked yet, "
              'before the photo just taken');
      expect(r.watermark, second);
      // No photo of its last 15 minutes: the tea photo, oldest first.
      await r.timedRun(at(12, 51));
      expect(r.offered, ['3']);
      expect(r.watermark, at(12, 30));
    });

    // Fourth review, 2026-11-28: a run that leaves out the photos at or
    // before its watermark reads none of them. With that watermark in the
    // window's first hour the scan was not narrowed, and it was taken for a
    // read of the whole window: it settled the rescan by date the
    // late-import cursor owed (its history expired, a full carry, a capped
    // read), and no background run found the late photo it was owed for.
    test('a run that leaves out the photos at or before its watermark, that '
        "watermark in the window's first hour, does not settle a rescan by "
        'date the late-import cursor owes: the rescan finds the late photo',
        () async {
      // The window starts 11-19 00:00 (two days), the watermark 30 minutes
      // later, so the scan is not narrowed by it.
      final r = await rig(watermark: at(0, 30, 19));
      r.modelTakes = const Duration(seconds: 2);
      r.dao.ledger['hash-3'] = IngestionStatus.skipped;
      r.analyzer.script[7] = (_) => foodReply('Toast', 250);
      // Checked at the watermark; and a meal photo taken before it that the
      // library got late, and that a full carry let go.
      r.library.assets = [
        r.photo('checked', 3, at(0, 30, 19)),
        r.photo('late', 7, at(0, 10, 19)),
      ];
      final cursor = await r.startHistory();
      final owed = at(7);
      await cursor.store.write(
          photoChangeCursorDocument,
          (await cursor.read())!
              .withRescan(before: owed, requested: owed, at: owed)
              .toJson(),
          version: photoChangeCursorVersion);
      // A Camera close, with time left after the photo just taken.
      r.add(r.photo('breakfast', 9, at(12, 30)));
      await r.timedRun(at(12, 31));
      expect(r.reads.first, 'breakfast', reason: 'the photo just taken first');
      expect(r.offered, ['9', '7'],
          reason: 'then the late-import pass, the rescan finding the late '
              'photo');
      expect(r.dao.meals.map((m) => m.analysis['meal_description']), ['Toast']);
      expect(r.watermark, at(12, 30));
    });

    // Third review, 2026-11-28: a meal photo the library got late, dated
    // at or before the watermark, is not in the recent pass. Leftovers
    // photographed after it are applied when the scan reads oldest first,
    // and logged as a meal of their own when they are the photo just taken
    // (the Leftovers flow repairs that).
    test('a meal photo the library got late, then its leftovers: with no '
        'photo just taken the meal goes first and the leftovers are '
        'applied; when the leftovers are the photo just taken, they go '
        'first and are logged as a meal of their own', () async {
      for (final camera in [false, true]) {
        final r = await rig(watermark: at(12, 20));
        r.modelTakes = const Duration(seconds: 2);
        r.dao.ledger['hash-3'] = IngestionStatus.skipped;
        r.library.assets = [r.photo('p1220', 3, at(12, 20))];
        await r.startHistory();
        // 12:30: a glasses meal photo taken at 12:00 reaches the library.
        r.analyzer.script[7] = (_) => foodReply('Pasta', 700);
        r.add(r.photo('meal', 7, at(12)));
        // 12:45: the leftovers photo.
        r.analyzer.script[9] = (recent) {
          final i = recent.indexWhere((m) => m['meal_description'] == 'Pasta');
          return i < 0 ? foodReply('Pasta', 700) : leftoverReply(index: i);
        };
        r.add(r.photo('leftovers', 9, at(12, 45)));
        // Right after the Camera closed, or once the leftovers are no
        // longer a photo of the run's last 15 minutes.
        await r.timedRun(camera ? at(12, 46) : at(13, 10));
        final label = camera ? 'the Camera close' : 'no photo just taken';
        expect(r.offered, camera ? ['9', '7'] : ['7', '9'], reason: label);
        expect(
            r.dao.meals.map((m) =>
                '${m.analysis['meal_description']} '
                '${m.analysis['total_calories']}'),
            camera ? ['Pasta 700', 'Pasta 700'] : ['Pasta 350'],
            reason: label);
      }
    });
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
