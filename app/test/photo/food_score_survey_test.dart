// SPIKE BUILD ONLY (2026-11-29): the food-score survey
// (lib/services/photo/food_score_survey.dart): which photos it scores, how
// each is labelled from the meals and the ledger, the summary's numbers
// (the threshold that would skip no meal among them), a CSV that carries
// no id, name or image, the full-size copies its own reads leave, and its
// stop when the app leaves the screen.
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/photo/food_prefilter.dart';
import 'package:calorie_tracker/services/photo/food_score_survey.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_meals_dao.dart';

class _Asset implements LibraryAsset, ScreenshotMarked {
  _Asset(this.id, this.createDateTime,
      {this.name = 'IMG_0001.HEIC', this.isScreenshot = false, this.onRead});
  @override
  final String id;
  @override
  final DateTime createDateTime;
  final String name;
  @override
  final bool isScreenshot;

  /// Runs as the original is read: as photo_manager's iOS read, which
  /// writes a full-size copy into the temporary folder first.
  final void Function(_Asset asset)? onRead;
  @override
  Future<String> fileName() async => name;
  @override
  Future<Uint8List?> originBytes() async {
    onRead?.call(this);
    return Uint8List.fromList(id.codeUnits);
  }
}

class _Library implements PhotoLibrary {
  _Library(this.assets);
  final List<LibraryAsset> assets;
  DateTime? cutoff;
  @override
  Future<List<LibraryAsset>> imagesCreatedAfter(DateTime cutoff,
      {int limit = 500}) async {
    this.cutoff = cutoff;
    return assets;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Meal fakeMeal(
        {required int id, required String fileId, required String imageHash}) =>
    Meal(
        id: id,
        date: '2026-11-28',
        time: '12:00 PM',
        timestamp: '2026-11-28T12:00:00',
        source: 'app_watch',
        imageHash: imageHash,
        fileId: fileId,
        analysis: const {});

SurveyPhoto p(double? score, SurveyLabel label, {int ms = 100, int h = 12}) =>
    SurveyPhoto(
        taken: DateTime(2026, 11, 28, h),
        score: score,
        ms: ms,
        label: label,
        hash: 'abc');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the summary: counts, the lowest meal score and the not-food photos '
      'below it, the check\'s time, and the score table', () {
    final s = summarizeSurvey([
      p(0.91, SurveyLabel.meal, ms: 120),
      p(0.18, SurveyLabel.meal, ms: 300),
      p(0.01, SurveyLabel.notFood, ms: 90),
      p(0.04, SurveyLabel.notFood, ms: 110),
      p(0.30, SurveyLabel.notFood, ms: 80),
      p(0.50, SurveyLabel.unknown, ms: 100),
      p(null, SurveyLabel.unknown, ms: 0),
    ]);
    expect((s.total, s.meals, s.notFood, s.unknown, s.failed), (6, 2, 3, 1, 1));
    expect(s.lowestMealScore, 0.18);
    expect(s.skippedNotFood, 2);
    expect(s.meanMs, 133); // (120+300+90+110+80+100)/6
    expect(s.maxMs, 300);
    expect(s.buckets.map((b) => b.range), [
      '0.00–0.02',
      '0.02–0.05',
      '0.05–0.10',
      '0.10–0.20',
      '0.20–0.40',
      '0.40–0.70',
      '0.70–1.00',
    ]);
    expect(s.buckets[0].notFood, 1);
    expect(s.buckets[1].notFood, 1);
    expect(s.buckets[3].meals, 1);
    expect(s.buckets[4].notFood, 1);
    expect(s.buckets[5].unknown, 1);
    expect(s.buckets[6].meals, 1);
  });

  test('no meal scored: no threshold', () {
    final s = summarizeSurvey([p(0.2, SurveyLabel.notFood)]);
    expect(s.lowestMealScore, isNull);
    expect(s.skippedNotFood, 0);
  });

  test('the CSV: date, hash, score, ms and label, oldest first, nothing '
      'else', () {
    final csv = surveyCsv([
      p(0.5, SurveyLabel.meal, h: 13),
      p(null, SurveyLabel.unknown, h: 9),
    ]);
    expect(csv.split('\n'), [
      'taken_local,photo_hash,score,check_ms,label',
      '2026-11-28 09:00,abc,,100,unknown',
      '2026-11-28 13:00,abc,0.5000,100,meal',
    ]);
    expect(surveyHash('ABC-123/L0/001'), hasLength(10));
    expect(surveyHash('ABC-123/L0/001'), isNot(contains('ABC')));
  });

  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('survey'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a run: the photos of the last 7 days but screenshots and glasses '
      'photos, each scored, timed and labelled from the meals and the '
      'ledger; kept for the page', () async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime(2026, 11, 29, 12);
    final dao = BaseFakeDao();
    // a1 is a meal by its id, a2's ledger row is a not-food skip, a3 was
    // never checked; the screenshot and the glasses photo are left out.
    dao.meals.add(fakeMeal(id: 7, fileId: 'a1', imageHash: 'h-a1'));
    dao.ledger['h-a2'] = IngestionStatus.skipped;
    final library = _Library([
      _Asset('a3', DateTime(2026, 11, 28, 20)),
      _Asset('a1', DateTime(2026, 11, 28, 12)),
      _Asset('a2', DateTime(2026, 11, 28, 15)),
      _Asset('shot', DateTime(2026, 11, 28, 16), isScreenshot: true),
      _Asset('glass', DateTime(2026, 11, 28, 17),
          name: 'photo-12_singular_display_fullPicture.HEIC'),
    ]);
    final scored = <String>[];
    final survey = FoodScoreSurvey(
      dao: dao,
      lookbackDays: () => 2,
      tempDir: () => tmp,
      library: library,
      clock: () => now,
      access: () async => true,
      hasher: (b) async => 'h-${String.fromCharCodes(b)}',
      check: (b) async {
        final id = String.fromCharCodes(b);
        scored.add(id);
        return FoodCheck(FoodCheckStatus.ok,
            score: switch (id) { 'a1' => 0.8, 'a2' => 0.03, _ => 0.4 });
      },
    );
    final progress = <(int, int)>[];
    final r = await survey.run(progress: (d, t) => progress.add((d, t)));
    expect(library.cutoff, now.subtract(const Duration(days: 7)));
    expect(scored, ['a1', 'a2', 'a3']); // oldest first
    expect(r.screenshots, 1);
    expect(r.glasses, 1);
    expect(r.photos.map((x) => (x.label, x.score)), [
      (SurveyLabel.meal, 0.8),
      (SurveyLabel.notFood, 0.03),
      (SurveyLabel.unknown, 0.4),
    ]);
    expect(progress.last, (3, 3));
    final kept = await survey.last();
    expect(kept!.photos.length, 3);
    expect(kept.encode(), isNot(contains('a1')));
  });

  test('leftovers of a meal count as a meal; a failed or deleted one is not '
      'known', () async {
    final dao = BaseFakeDao();
    dao.meals.add(fakeMeal(id: 3, fileId: 'other', imageHash: 'h-left'));
    dao.ledger['h-left'] = IngestionStatus.skipped;
    dao.ledger['h-fail'] = IngestionStatus.failed;
    dao.ledger['h-del'] = IngestionStatus.deleted;
    expect(await surveyLabelFor(dao, assetId: 'x', imageHash: 'h-left'),
        SurveyLabel.meal);
    expect(await surveyLabelFor(dao, assetId: 'x', imageHash: 'h-fail'),
        SurveyLabel.unknown);
    expect(await surveyLabelFor(dao, assetId: 'x', imageHash: 'h-del'),
        SurveyLabel.unknown);
    expect(await surveyLabelFor(dao, assetId: 'x', imageHash: 'h-none'),
        SurveyLabel.unknown);
  });

  test('without photo access nothing is read', () async {
    SharedPreferences.setMockInitialValues({});
    final r = await FoodScoreSurvey(
            dao: BaseFakeDao(),
            lookbackDays: () => 2,
            tempDir: () => tmp,
            library: _Library(const []),
            access: () async => false)
        .run();
    expect(r.noAccess, isTrue);
    expect(r.photos, isEmpty);
  });

  // Data review, 2026-11-29: photo_manager's iOS read writes each original
  // it reads, EXIF and all, to <tmp>/.image/<id, / as _>_<date>_o_<name>,
  // and the launch prune keeps a copy for the automatic window plus a day:
  // a week of photos the scans never read stayed on the phone for days.
  test('the copies its own reads made of photos older than the automatic '
      'window are deleted at once; every other copy is left', () async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime(2026, 11, 29, 12);
    final cache = Directory('${tmp.path}/.image')..createSync();
    File cacheFile(String id, String rest) =>
        File('${cache.path}/${originCachePrefix(id)}$rest');
    // As photo_manager names them (PMManager.m makeAssetOutputPath).
    void copy(_Asset a) => cacheFile(a.id, '1764400000.123456_o_IMG_0001.HEIC')
        .writeAsBytesSync([1, 2, 3]);
    // Taken 5 days ago (outside the 2-day window): one with a copy an
    // earlier read left, one without; one taken today (inside it). While
    // the first is read, a scan writes its copy of another photo whose id
    // starts the same: that one is the scan's.
    final kept = cacheFile('OLD-1/L0/001', '1700000000.000000_o_IMG_0001.HEIC')
      ..writeAsBytesSync([9]);
    final neighbour =
        cacheFile('OLD-1/L0/0010', '1700000000.000000_o_IMG_0002.HEIC');
    final library = _Library([
      _Asset('OLD-1/L0/001', DateTime(2026, 11, 24, 9), onRead: (a) {
        copy(a);
        neighbour.writeAsBytesSync([9]);
      }),
      _Asset('OLD-2/L0/001', DateTime(2026, 11, 24, 10), onRead: copy),
      _Asset('NEW-3/L0/001', DateTime(2026, 11, 29, 8), onRead: copy),
    ]);
    final r = await FoodScoreSurvey(
      dao: BaseFakeDao(),
      lookbackDays: () => 2,
      tempDir: () => tmp,
      library: library,
      clock: () => now,
      access: () async => true,
      hasher: (b) async => 'h',
      check: (_) async => const FoodCheck(FoodCheckStatus.ok, score: 0.5),
    ).run();
    expect(r.photos, hasLength(3), reason: 'every photo is still scored');
    final left = {
      for (final f in cache.listSync()) f.uri.pathSegments.last,
    };
    expect(left, {
      kept.uri.pathSegments.last,
      neighbour.uri.pathSegments.last,
      '${originCachePrefix('NEW-3/L0/001')}1764400000.123456_o_IMG_0001.HEIC',
    });
    expect(originCachePrefix('ABC-1/L0/001'), 'ABC-1_L0_001_');
  });

  test('a read that fails still has its copy deleted, and is counted as '
      'not scored', () async {
    SharedPreferences.setMockInitialValues({});
    final cache = Directory('${tmp.path}/.image')..createSync();
    final asset = _ThrowingAsset('OLD-9/L0/001', DateTime(2026, 11, 23),
        cache: cache);
    final r = await FoodScoreSurvey(
      dao: BaseFakeDao(),
      lookbackDays: () => 2,
      tempDir: () => tmp,
      library: _Library([asset]),
      clock: () => DateTime(2026, 11, 29, 12),
      access: () async => true,
    ).run();
    expect(r.photos.single.score, isNull);
    expect(cache.listSync(), isEmpty);
  });

  // Data review, 2026-11-29: the page stops the survey once the app leaves
  // the screen, and no test passed keepGoing.
  test('keepGoing turning false stops it before the next original is read',
      () async {
    SharedPreferences.setMockInitialValues({});
    var reads = 0;
    var going = true;
    final library = _Library([
      for (var i = 0; i < 3; i++)
        _Asset('P-$i/L0/001', DateTime(2026, 11, 28, 9 + i), onRead: (_) {
          reads++;
          going = false; // the app left the screen during this read
        }),
    ]);
    final r = await FoodScoreSurvey(
      dao: BaseFakeDao(),
      lookbackDays: () => 2,
      tempDir: () => tmp,
      library: library,
      clock: () => DateTime(2026, 11, 29, 12),
      access: () async => true,
      hasher: (b) async => 'h',
      check: (_) async => const FoodCheck(FoodCheckStatus.ok, score: 0.5),
    ).run(keepGoing: () => going);
    expect(reads, 1);
    expect(r.photos, hasLength(1));
  });
}

/// An asset whose read writes its copy, then fails.
class _ThrowingAsset implements LibraryAsset {
  _ThrowingAsset(this.id, this.createDateTime, {required this.cache});
  @override
  final String id;
  @override
  final DateTime createDateTime;
  final Directory cache;
  @override
  Future<String> fileName() async => 'IMG_0009.HEIC';
  @override
  Future<Uint8List?> originBytes() async {
    File('${cache.path}/${originCachePrefix(id)}1.0_o_IMG_0009.HEIC')
        .writeAsBytesSync([1]);
    throw const FileSystemException('read failed');
  }
}
