// The near-copy rule through iPhone background runs as main builds them
// (ui/background_glue.dart, the run after launch): headlessBackfillWith
// with the 15 s offer budget (iosBackgroundBudget) and the 22 s deadline
// (iosRunDeadline) counted from the run's start, the photos just taken
// first (RecentFirst, iosRecentFirstWindow), the photos a meal already
// names skipped unread (scanSkipsLogged), the library's change history
// started (a LateImportCursor), the AI consent at each send, and the rule
// wired as both engines wire it (nearCopyGuardFor). The REAL scan, the
// REAL pipeline and the production comparison (LibraryNearLooks, on a
// worker isolate) over REAL SQLite; the library's thumbnails, and the
// meals' own as the pipeline makes them, from the generated corpus.
//
// The clock moves as on the phone: reading an original takes 0.5 s, and
// the AI service answers in 13.5 s (the own server's usual time). A run
// then has time for one photo, so the second of two shots is decided by a
// later run, against the first one's meal (review, 2026-11-30: the rule
// had not been run through such a run).
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/analyzer/normalize.dart'
    show makeMealThumb;
import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/photo_changes.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/near_copy_corpus.dart';

class _Keys implements SecureKeyStore {
  final Map<String, String> data = {'gemini_api_key': 'k'};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// A camera photo in the library. Its original's bytes name it, so each
/// has its own md5 and the AI service knows which one it was sent.
class _Asset implements LibraryAsset, ScreenshotMarked {
  _Asset(this.id, this.createDateTime, this.onRead);
  @override
  final String id;
  @override
  final DateTime createDateTime;
  final void Function(String id) onRead;
  @override
  bool get isScreenshot => false;
  @override
  Future<String> fileName() async => 'IMG_$id.HEIC';
  @override
  Future<Uint8List?> originBytes() async {
    onRead(id);
    return _original(id);
  }
}

Uint8List _original(String id) => Uint8List.fromList(utf8.encode('photo:$id'));

String _idOf(Uint8List original) => utf8.decode(original).substring(6);

class _Library implements PhotoLibrary {
  final List<_Asset> assets = [];

  /// The library's thumbnails (160 px on the long side, as iOS gives them).
  final Map<String, Uint8List> thumbs = {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId,
          {int size = 160}) async =>
      thumbs[assetId];
  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) async =>
      assets.any((a) => a.id == assetId) ? _original(assetId) : null;
  @override
  Future<bool> hasFullAccess() async => true;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<List<LibraryAsset>> imagesCreatedAfter(DateTime cutoff,
          {int limit = 500}) async =>
      assets
          .where((a) => !a.createDateTime.isBefore(cutoff))
          .take(limit)
          .toList();
  @override
  Future<List<LibraryAsset>> recentImages(int limit) async =>
      assets.take(limit).toList();
  @override
  Future<Map<String, LibraryAsset?>> imagesByIds(List<String> ids) async => {
        for (final id in ids) id: assets.where((a) => a.id == id).firstOrNull,
      };
  @override
  Future<void> startChangeNotify(void Function() onChange) async {}
  @override
  Future<void> stopChangeNotify() async {}
}

/// The AI service: a meal for every photo, the answer taking as long as
/// [onSend] moves the run's clock; records what it was sent.
class _Server implements AnalyzerService {
  _Server(this.onSend);
  final void Function() onSend;
  final List<String> sent = [];

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    sent.add(_idOf(originalBytes));
    onSend();
    return const AnalysisOutcome(analysis: {
      'is_food': true,
      'meal_description': 'Beef noodle soup',
      'total_calories': 650,
      'food_items': [
        {'name': 'Noodles (~300 g)', 'estimated_calories': 450},
        {'name': 'Beef (~100 g)', 'estimated_calories': 200},
      ],
    }, isFood: true, wall: Duration.zero);
  }

  @override
  Future<Map<String, dynamic>?> textIntent(String prompt) async => null;
  @override
  Future<String?> validateKey(String apiKey) async => null;
  @override
  Future<Map<String, dynamic>?> leftoverIntent(
          Uint8List originalBytes, String originalCompact) async =>
      null;
  @override
  Future<KeyProbe> probeKey(String apiKey) async =>
      const KeyProbe(KeyProbeResult.ok);
}

const Duration _readTakes = Duration(milliseconds: 500);
const Duration _answerTakes = Duration(milliseconds: 13500);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  // One plate, two shots of it seconds apart (moved, brighter, noisier and
  // re-encoded: a near-copy), and another dish.
  late final Uint8List plate, plate2, otherDish;
  setUpAll(() {
    final scene = CorpusScene(4);
    plate = cameraJpeg(scene, firstShot);
    plate2 = cameraJpeg(scene, duplicateShots[13]);
    otherDish = cameraJpeg(CorpusScene(2), firstShot);
  });

  // Sunday 2026-11-30: the owner's two shots of lunch at noon, 3 s apart.
  final t = DateTime(2026, 11, 30, 12);
  late DateTime now;
  late Database db;
  late SharedPreferences prefs;
  late _Library library;
  late LateImportCursor cursor;
  late Directory cursorRoot;
  // What the library got, in order: its change history.
  late List<_Asset> got;
  // The camera's photo for each asset: what a meal's thumbnail is made of.
  final cameras = <String, Uint8List>{};
  // Over all runs: what was sent to the AI service. This run: what was read.
  final sent = <String>[];
  final reads = <String>[];

  setUp(() async {
    now = t.subtract(const Duration(hours: 1));
    db = await openAppDatabase(path: inMemoryDatabasePath);
    SharedPreferences.setMockInitialValues({
      'settings.watcher_enabled': true,
      'settings.lookback_days': 2,
    });
    prefs = await SharedPreferences.getInstance();
    final settings = await AppSettings.load(prefs: prefs, keyStore: _Keys());
    await settings.setAiConsent(settings.activeAiConsentRoute, granted: true);
    library = _Library();
    cameras.clear();
    sent.clear();
    reads.clear();
    got = [];
    // The library's change history as the cursor reads it: a token is how
    // many images the library had got then.
    final source = FakePhotoChangeSource();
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
    cursorRoot = Directory.systemTemp.createTempSync('near_copy_ios_run');
    cursor = LateImportCursor(
        source: source,
        store: LocalNoBackupStore(
            root: () async => cursorRoot, createMissingDirectory: true),
        clock: () => now);
    // The app's first late-import pass started the history an hour ago.
    await LibraryPhotoIntake(
            lookbackDays: () => 2,
            library: library,
            clock: () => now,
            lateImports: cursor)
        .lateImportScan();
    expect(await cursor.read(), isNotNull, reason: 'the history has started');
  });

  tearDown(() async {
    await db.close();
    cursorRoot.deleteSync(recursive: true);
  });

  /// The camera saves [camera] as [id], taken at [taken].
  void shoot(String id, DateTime taken, Uint8List camera) {
    final asset = _Asset(id, taken, (id) {
      reads.add(id);
      now = now.add(_readTakes);
    });
    library.assets.add(asset);
    got.add(asset);
    cameras[id] = camera;
    library.thumbs[id] = libraryThumb(camera);
  }

  /// The user deletes [id] in Photos.
  void delete(String id) {
    library.assets.removeWhere((a) => a.id == id);
    library.thumbs.remove(id);
  }

  SqfliteMealsDao dao() => SqfliteMealsDao(db, clock: () => now);

  DateTime? watermark() =>
      readStoredInstant(prefs.getString(backgroundWatermarkPrefsKey));

  /// One iPhone background run that iOS starts at [at], as main's run
  /// after launch builds it: its settings loaded at the start, its own
  /// database handles, and its budgets counted from [at].
  Future<void> runAt(DateTime at) async {
    now = at;
    reads.clear();
    final settings = await AppSettings.load(prefs: prefs, keyStore: _Keys());
    final recorder =
        BackgroundRunRecorder(prefs, platform: 'ios', clock: () => now);
    await recorder.begin(watermarkBefore: watermark());
    final runDao = dao();
    final server = _Server(() => now = now.add(_answerTakes));
    await headlessBackfillWith(
      settings: settings,
      prefs: prefs,
      intake: LibraryPhotoIntake(
          lookbackDays: () => settings.lookbackDays,
          library: library,
          clock: () => now,
          onBackfillListed: recorder.listed,
          loggedAssetIds: runDao.loggedAssetIds,
          scanSkipsLogged: true,
          onScanSkippedLogged: recorder.alreadyLogged,
          lateImports: cursor),
      pipeline: () async => PhotoPipeline(
          dao: runDao,
          analyzer: server,
          sendGate: aiSendGateFor(settings, rereadFromDisk: true),
          nearCopies: nearCopyGuardFor(settings, dao(), library),
          hasher: (b) async => originalBytesMd5(b),
          thumbnailer: (original) async {
            final camera = cameras[_idOf(original)];
            return camera == null ? null : makeMealThumb(camera);
          },
          clock: () => now),
      showMealCard: (_, _, {payload}) async {},
      clock: () => now,
      budget: iosBackgroundBudget,
      startedAt: at,
      finishBy: at.add(iosRunDeadline),
      launchRecorded: true,
      recorder: recorder,
      recentFirstWindow: iosRecentFirstWindow,
      stopWithoutConsent: true,
    );
    sent.addAll(server.sent);
  }

  Future<List<Meal>> meals() async =>
      dao().mealsBetween('2026-11-29', '2026-12-01');

  Future<List<String>> mealPhotos() async =>
      [for (final m in await meals()) m.fileId]..sort();

  Future<IngestionStatus?> ledger(String id) async =>
      (await dao().photoStatus(originalBytesMd5(_original(id))))?.status;

  test('the owner\'s case: two shots 3 s apart, sent by no run but the '
      'first: one server call, one meal, the second its near-copy', () async {
    shoot('p1', t, plate);
    shoot('p2', t.add(const Duration(seconds: 3)), plate2);

    // Run 1, half a minute on: time for one photo. p2 is not even read:
    // started at p1's pace it could not end by the deadline.
    await runAt(t.add(const Duration(seconds: 30)));
    expect(reads, ['p1']);
    expect(sent, ['p1']);
    expect(await ledger('p2'), isNull);
    expect(watermark(), t, reason: 'p1 is covered; p2 holds the watermark');

    // Run 2, twenty minutes on: p1 is a meal's photo, skipped unread; p2
    // is read, compared with p1 and its meal, and set aside.
    await runAt(t.add(const Duration(minutes: 20)));
    expect(reads, ['p2']);
    expect(sent, ['p1'], reason: 'one server call');
    expect(await mealPhotos(), ['p1'], reason: 'one meal');
    expect(await ledger('p2'), IngestionStatus.skipped);
    final meal = (await meals()).single;
    expect([for (final c in await dao().nearCopiesOfMeal(meal.id)) c.assetId],
        ['p2'],
        reason: 'Edit meal lists it under the meal');
    expect(watermark()!.isBefore(t.add(const Duration(seconds: 3))), isFalse,
        reason: 'p2 has its verdict: the watermark may pass it');

    // And no later run sends it.
    await runAt(t.add(const Duration(minutes: 40)));
    expect(sent, ['p1']);
    expect(await mealPhotos(), ['p1']);
  });

  test('the control: with Skip near-copy photos off, the same runs send '
      'both shots and log two meals', () async {
    final settings = await AppSettings.load(prefs: prefs, keyStore: _Keys());
    await settings.setSkipNearCopies(false);
    shoot('p1', t, plate);
    shoot('p2', t.add(const Duration(seconds: 3)), plate2);
    await runAt(t.add(const Duration(seconds: 30)));
    await runAt(t.add(const Duration(minutes: 20)));
    expect(sent, ['p1', 'p2']);
    expect(await mealPhotos(), ['p1', 'p2']);
    expect(await db.query('near_copy_photos'), isEmpty,
        reason: 'off, the rule writes nothing');
  });

  test('a photo of another dish taken since goes in the recent pass, '
      'behind the second shot: that is set aside, the new one is sent',
      () async {
    shoot('p1', t, plate);
    shoot('p2', t.add(const Duration(seconds: 3)), plate2);
    await runAt(t.add(const Duration(seconds: 30)));
    shoot('p3', t.add(const Duration(minutes: 15)), otherDish);
    await runAt(t.add(const Duration(minutes: 16)));
    expect(reads, ['p2', 'p3'],
        reason: 'the recent pass in shooting order; p1, at the watermark, '
            'is not listed');
    expect(sent, ['p1', 'p3']);
    expect(await mealPhotos(), ['p1', 'p3']);
    expect(await ledger('p2'), IngestionStatus.skipped);
  });

  test('the first shot deleted in Photos between the runs: the second is '
      'held against its meal\'s thumbnail, and still not sent', () async {
    shoot('p1', t, plate);
    shoot('p2', t.add(const Duration(seconds: 3)), plate2);
    await runAt(t.add(const Duration(seconds: 30)));
    delete('p1');
    await runAt(t.add(const Duration(minutes: 20)));
    expect(sent, ['p1']);
    expect(await mealPhotos(), ['p1']);
    expect(await ledger('p2'), IngestionStatus.skipped);
  });
}
