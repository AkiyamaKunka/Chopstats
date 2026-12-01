// The near-copy rule end to end: the REAL camera-roll scan
// (LibraryPhotoIntake) feeding the REAL pipeline over REAL SQLite, with
// the library's thumbnails made from the generated corpus. An iPhone-shaped
// library (photo ids, thumbnails 160 px on the long side, dates from the
// library) and an Android-shaped one (number ids, camera file names that
// carry the time, thumbnails 160 px on the short side, as Glide gives
// them), and two engines scanning at once.
import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/photo/near_print.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/near_copy_corpus.dart';

class _Asset implements LibraryAsset, ScreenshotMarked {
  _Asset(this.id, this.createDateTime, this.name,
      {this.isScreenshot = false});
  @override
  final String id;
  @override
  final DateTime createDateTime;
  final String name;
  @override
  final bool isScreenshot;
  @override
  Future<String> fileName() async => name;
  @override
  Future<Uint8List?> originBytes() async =>
      Uint8List.fromList(utf8.encode('photo:$id'));
}

class _Library implements PhotoLibrary {
  final List<_Asset> assets = [];
  final Map<String, Uint8List> thumbs = {};
  final List<String> thumbReads = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId,
      {int size = 160}) async {
    thumbReads.add(assetId);
    expect(size, nearCopyThumbSize);
    return thumbs[assetId];
  }

  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) async =>
      Uint8List.fromList(utf8.encode('photo:$assetId'));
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
  Future<void> startChangeNotify(void Function() onChange) async {}
  @override
  Future<void> stopChangeNotify() async {}
}

class _Analyzer implements AnalyzerService {
  final List<String> calls = [];
  Completer<void>? gate;
  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    calls.add(utf8.decode(originalBytes).substring(6));
    final g = gate;
    if (g != null) await g.future;
    return const AnalysisOutcome(analysis: {
      'is_food': true,
      'meal_description': 'Beef noodle soup',
      'total_calories': 650,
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  // The scene's photos as the camera took them, once.
  late final Uint8List plate, plate2, plate3, other;
  setUpAll(() {
    final scene = CorpusScene(6);
    plate = cameraJpeg(scene, firstShot);
    plate2 = cameraJpeg(scene, duplicateShots[13]);
    plate3 = cameraJpeg(scene, duplicateShots[7]);
    other = cameraJpeg(CorpusScene(2), firstShot);
  });

  final now = DateTime(2026, 11, 30, 12, 30);
  late Database db;

  setUp(() async {
    db = await openAppDatabase(path: inMemoryDatabasePath);
  });
  tearDown(() async => db.close());

  ({LibraryPhotoIntake intake, PhotoPipeline pipeline, _Analyzer analyzer})
      engine(_Library library) {
    final dao = SqfliteMealsDao(db, clock: () => now);
    final analyzer = _Analyzer();
    final pipeline = PhotoPipeline(
        dao: dao,
        analyzer: analyzer,
        hasher: (b) async => originalBytesMd5(b),
        thumbnailer: (_) async => null,
        nearCopies: NearCopyGuard(
            store: dao,
            looks: LibraryNearLooks(
                (id) => library.thumbnailByAssetId(id,
                    size: nearCopyThumbSize),
                scorer: (job) async => nearCopyScores(job)),
            enabled: () => true));
    final intake = LibraryPhotoIntake(
        lookbackDays: () => 2, library: library, clock: () => now);
    pipeline.bind(intake);
    return (intake: intake, pipeline: pipeline, analyzer: analyzer);
  }

  Future<List<String>> meals() async => [
        for (final m in await SqfliteMealsDao(db, clock: () => now)
            .mealsBetween('2026-11-29', '2026-12-01'))
          m.fileId,
      ];

  test('iPhone: a scan logs the meal once, records its two near-copies, '
      'and covers every photo', () async {
    final library = _Library();
    final t = DateTime(2026, 11, 30, 12, 0);
    library.assets.addAll([
      _Asset('A1B2-plate', t, 'IMG_0101.HEIC'),
      _Asset('A1B2-plate2', t.add(const Duration(seconds: 20)),
          'IMG_0102.HEIC'),
      _Asset('A1B2-plate3', t.add(const Duration(seconds: 50)),
          'IMG_0103.HEIC'),
      _Asset('A1B2-other', t.add(const Duration(minutes: 1)),
          'IMG_0104.HEIC'),
    ]);
    library.thumbs
      ..['A1B2-plate'] = libraryThumb(plate)
      ..['A1B2-plate2'] = libraryThumb(plate2)
      ..['A1B2-plate3'] = libraryThumb(plate3)
      ..['A1B2-other'] = libraryThumb(other);
    final e = engine(library);
    final frontier = await e.intake.backfillScan();
    expect(e.analyzer.calls, ['A1B2-plate', 'A1B2-other']);
    expect(await meals(), ['A1B2-plate', 'A1B2-other']);
    // A near-copy is a verdict: the scan's frontier passes it.
    expect(frontier, t.add(const Duration(minutes: 1)));
    // The next scan reads them all again: the ledger answers, nothing sent.
    final again = engine(library);
    await again.intake.backfillScan();
    expect(again.analyzer.calls, isEmpty);
  });

  test('Android: number ids, the time from the camera file name, '
      'thumbnails 160 px on the short side: the same one meal', () async {
    final library = _Library();
    // Android's library dates a photo by when it joined the library; the
    // camera's file name says when it was taken (filename_dates.dart).
    final added = DateTime(2026, 11, 30, 12, 0, 30);
    library.assets.addAll([
      _Asset('1001', added, 'IMG_20261130_120000.jpg'),
      _Asset('1002', added.add(const Duration(seconds: 1)),
          'IMG_20261130_120012.jpg'),
    ]);
    library.thumbs
      ..['1001'] = libraryThumb(plate, style: ThumbStyle.fitShort)
      ..['1002'] = libraryThumb(plate2, style: ThumbStyle.fitShort);
    final e = engine(library);
    await e.intake.backfillScan();
    expect(e.analyzer.calls, ['1001']);
    expect(await meals(), ['1001']);
    final rows = await db.query('near_copy_photos', orderBy: 'taken_ms');
    expect([for (final r in rows) r['asset_id']], ['1001', '1002']);
    // Dated by the file name, not by when the library got them.
    expect(rows.first['taken_ms'],
        DateTime(2026, 11, 30, 12, 0, 0).millisecondsSinceEpoch);
    expect(rows.last['copy_of'], originalBytesMd5(utf8.encode('photo:1001')));
  });

  test('a screenshot that looks like a camera photo is sent: the rule '
      'leaves screenshots out', () async {
    final library = _Library();
    final t = DateTime(2026, 11, 30, 12, 0);
    library.assets.addAll([
      _Asset('cam', t, 'IMG_0201.HEIC'),
      _Asset('shot', t.add(const Duration(seconds: 10)), 'IMG_0202.PNG',
          isScreenshot: true),
    ]);
    library.thumbs
      ..['cam'] = libraryThumb(plate)
      ..['shot'] = libraryThumb(plate2);
    final e = engine(library);
    await e.intake.backfillScan();
    expect(e.analyzer.calls, ['cam', 'shot']);
    expect(library.thumbReads, isEmpty,
        reason: 'nothing to compare: the screenshot is never checked');
  });

  test('two engines scanning at once: the photo whose original is still '
      'being analyzed is left unread for the next scan, which records it',
      () async {
    final library = _Library();
    final t = DateTime(2026, 11, 30, 12, 0);
    library.assets.addAll([
      _Asset('p1', t, 'IMG_0301.HEIC'),
      _Asset('p2', t.add(const Duration(seconds: 3)), 'IMG_0302.HEIC'),
    ]);
    library.thumbs
      ..['p1'] = libraryThumb(plate)
      ..['p2'] = libraryThumb(plate2);
    // The first engine (a background run) has only p1 in its listing: it
    // scanned before p2 was taken. The second (the open app's scan) sees
    // both, and takes p2 while p1 is at the AI service.
    final firstOnly = _Library()
      ..assets.add(library.assets.first)
      ..thumbs.addAll(library.thumbs);
    final one = engine(firstOnly), two = engine(library);
    one.analyzer.gate = Completer<void>();
    final firstScan = one.intake.backfillScan();
    while (one.analyzer.calls.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final frontier = await two.intake.backfillScan();
    // p1 is in flight (the ledger refuses it), p2 waits: neither covered.
    expect(two.analyzer.calls, isEmpty);
    expect(frontier, isNull);
    one.analyzer.gate!.complete();
    await firstScan;
    final next = await two.intake.backfillScan();
    expect(two.analyzer.calls, isEmpty);
    expect(next, t.add(const Duration(seconds: 3)));
    expect(await meals(), ['p1']);
  });
}
