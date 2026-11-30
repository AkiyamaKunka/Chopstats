// The near-copy rule (core/near_copy.dart) through the REAL photo pipeline
// and REAL SQLite, with the real comparison over library thumbnails made
// from the generated corpus (test/support/near_copy_corpus.dart): each
// rule the owner's request comes to, the owner's own case with two engines
// on one database, and the switch that turns it all off.
import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/near_copy.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/photo/glasses_check.dart'
    show GlassesCheckOutcome;
import 'package:calorie_tracker/services/photo/near_print.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/services/photo/scan_status.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/near_copy_corpus.dart';

/// The library's thumbnails, by asset id (the corpus's photos).
final Map<String, Uint8List> _thumbs = {};

/// A photo's original bytes: its own key, so each has its own md5 and the
/// analyzer knows which one it was sent.
Uint8List _bytes(String key) => Uint8List.fromList(utf8.encode('photo:$key'));

String _keyOf(Uint8List bytes) => utf8.decode(bytes).substring(6);

const _meal = {
  'is_food': true,
  'meal_description': 'Beef noodle soup',
  'total_calories': 650,
  'food_items': [
    {'name': 'Noodles (~300 g)', 'estimated_calories': 450},
    {'name': 'Beef (~100 g)', 'estimated_calories': 200},
  ],
};

/// The AI service: answers each photo by its key, records what it was
/// sent, and can be held mid-analysis ([gate]).
class _Analyzer implements AnalyzerService {
  final List<String> calls = [];

  /// How many recent meals each call carried (the leftover check).
  final List<int> candidates = [];

  /// key -> the answer; a meal by default.
  final Map<String, AnalysisOutcome> answers = {};

  /// While set, an analysis waits for it: the photo is in flight.
  Completer<void>? gate;

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    final key = _keyOf(originalBytes);
    calls.add(key);
    candidates.add(recentMeals?.length ?? 0);
    final g = gate;
    if (g != null) await g.future;
    return answers[key] ??
        const AnalysisOutcome(
            analysis: _meal, isFood: true, wall: Duration.zero);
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

/// A store that cannot answer: the rule must let the photo through.
class _BrokenStore implements NearCopyStore {
  @override
  Future<NearCopyDecision> claimNearCopy(NearCopyClaim claim) =>
      throw StateError('store');
  @override
  Future<List<NearCopyNeighbour>> nearCopyNeighbours(
          String imageHash, DateTime takenAt) =>
      throw StateError('store');
  @override
  Future<List<NearCopyPhoto>> nearCopiesOfMeal(int mealId) async => const [];
  @override
  Future<String?> nearCopyOriginalOf(String imageHash) async => null;
}

/// [inner], except that each read of the window waits until [readers]
/// engines have read it: both engines then decide on the same empty
/// window, and only the deciding transaction can tell them apart.
class _BarrierStore implements NearCopyStore {
  _BarrierStore(this.inner, this.barrier);
  final NearCopyStore inner;
  final _Barrier barrier;
  @override
  Future<NearCopyDecision> claimNearCopy(NearCopyClaim claim) =>
      inner.claimNearCopy(claim);
  @override
  Future<List<NearCopyNeighbour>> nearCopyNeighbours(
      String imageHash, DateTime takenAt) async {
    final read = await inner.nearCopyNeighbours(imageHash, takenAt);
    await barrier.arrive();
    return read;
  }

  @override
  Future<List<NearCopyPhoto>> nearCopiesOfMeal(int mealId) =>
      inner.nearCopiesOfMeal(mealId);
  @override
  Future<String?> nearCopyOriginalOf(String imageHash) =>
      inner.nearCopyOriginalOf(imageHash);
}

class _Barrier {
  _Barrier(this.parties);
  final int parties;
  int _arrived = 0;
  final _all = Completer<void>();
  Future<void> arrive() {
    if (++_arrived >= parties && !_all.isCompleted) _all.complete();
    return _all.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUpAll(() {
    final plate = CorpusScene(3);
    _thumbs
      ..['plate'] = libraryThumb(cameraJpeg(plate, firstShot))
      // A second shot seconds later: moved, brighter, noisier, re-encoded.
      ..['plate2'] = libraryThumb(cameraJpeg(plate, duplicateShots[13]))
      // And a third: cropped, darker, turned, resized.
      ..['plate3'] = libraryThumb(cameraJpeg(plate, duplicateShots[14]))
      ..['leftovers'] = libraryThumb(
          cameraJpeg(plate, firstShot, extra: CorpusExtra.leftovers))
      ..['hand'] =
          libraryThumb(cameraJpeg(plate, firstShot, extra: CorpusExtra.hand))
      ..['other'] = libraryThumb(cameraJpeg(CorpusScene(5), firstShot));
  });

  // Sunday 2026-11-30, noon.
  final t0 = DateTime(2026, 11, 30, 12, 0, 0);
  late DateTime now;
  late Database db;
  late List<SqfliteMealsDao> daos;
  var skip = true;

  setUp(() async {
    now = DateTime(2026, 11, 30, 12, 5);
    skip = true;
    db = await openAppDatabase(path: inMemoryDatabasePath);
    daos = [];
  });
  tearDown(() async => db.close());

  NearLooks looks() => LibraryNearLooks((id) async => _thumbs[id],
      scorer: (job) async => nearCopyScores(job));

  /// One engine: its own DAO and pipeline over the shared database, as the
  /// open app and a background run are.
  ({PhotoPipeline pipeline, _Analyzer analyzer, SqfliteMealsDao dao})
      engine({NearCopyStore? store, NearLooks? with_, PhotoTurnReports? reports,
          bool guard = true}) {
    final dao = SqfliteMealsDao(db, clock: () => now);
    daos.add(dao);
    final analyzer = _Analyzer();
    return (
      pipeline: PhotoPipeline(
          dao: dao,
          analyzer: analyzer,
          hasher: (b) async => originalBytesMd5(b),
          thumbnailer: (_) async => null,
          scanReports: reports,
          nearCopies: guard
              ? NearCopyGuard(
                  store: store ?? dao,
                  looks: with_ ?? looks(),
                  enabled: () => skip)
              : null),
      analyzer: analyzer,
      dao: dao,
    );
  }

  /// The camera-roll scan's photo [key], taken [after] t0.
  IntakePhoto shot(String key, Duration after,
          {bool screenshot = false, bool deliberate = false, String? asset}) =>
      IntakePhoto(_bytes(key), asset ?? key, 'IMG_$key.JPG',
          capturedAt: t0.add(after),
          deliberate: deliberate,
          screenshot: screenshot);

  Future<IngestionStatus?> ledgerOf(String key) async =>
      (await daos.first.photoStatus(originalBytesMd5(_bytes(key))))?.status;

  Future<int> mealCount() async =>
      (await daos.first.mealsBetween('2026-11-29', '2026-12-01')).length;

  test('a near-copy of a photo that became a meal: not sent, not logged, '
      'recorded as that meal\'s similar photo', () async {
    final e = engine();
    final first = await e.pipeline.process(shot('plate', Duration.zero));
    expect(first.kind, PhotoOutcomeKind.saved);
    final copy =
        await e.pipeline.process(shot('plate2', const Duration(seconds: 20)));
    expect(copy.kind, PhotoOutcomeKind.skipped);
    expect(copy.reason, nearCopyReason);
    expect(copy.retryable, isFalse);
    expect(e.analyzer.calls, ['plate']);
    expect(await mealCount(), 1);
    // Recorded, so no engine checks it again: the ledger says skipped.
    expect(await ledgerOf('plate2'), IngestionStatus.skipped);
    final again =
        await e.pipeline.process(shot('plate2', const Duration(seconds: 20)));
    expect(again.kind, PhotoOutcomeKind.alreadyTracked);
    expect(e.analyzer.calls, ['plate']);
    expect([for (final p in await e.dao.nearCopiesOfMeal(first.mealId!)) p.assetId],
        ['plate2']);
    // A near-copy of the near-copy, later still, is that meal's too.
    final third = await e.pipeline
        .process(shot('plate3', const Duration(minutes: 3, seconds: 10)));
    expect(third.reason, nearCopyReason);
    expect([for (final p in await e.dao.nearCopiesOfMeal(first.mealId!)) p.assetId],
        ['plate2', 'plate3']);
    expect(e.analyzer.calls, ['plate']);
  });

  test('a near-copy of a photo found not food: recorded the same way, not '
      'sent, standing for no meal', () async {
    final e = engine();
    e.analyzer.answers['plate'] =
        const AnalysisOutcome(analysis: {'is_food': false}, wall: Duration.zero);
    expect((await e.pipeline.process(shot('plate', Duration.zero))).kind,
        PhotoOutcomeKind.skipped);
    final copy =
        await e.pipeline.process(shot('plate2', const Duration(seconds: 30)));
    expect(copy.reason, nearCopyReason);
    expect(e.analyzer.calls, ['plate']);
    expect(await ledgerOf('plate2'), IngestionStatus.skipped);
    expect(await mealCount(), 0);
  });

  test('a near-copy of a photo in flight in another engine waits, unsent '
      'and unmarked, and is decided once the first has its answer',
      () async {
    final app = engine(), background = engine();
    app.analyzer.gate = Completer<void>();
    final inFlight = app.pipeline.process(shot('plate', Duration.zero));
    // The first photo reaches the AI service: it is in flight.
    await pumpEventQueue();
    while (app.analyzer.calls.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final waited = await background.pipeline
        .process(shot('plate2', const Duration(seconds: 3)));
    expect(waited.kind, PhotoOutcomeKind.inFlight);
    expect(waited.reason, nearCopyWaitReason);
    expect(waited.retryable, isTrue,
        reason: 'released: the watcher re-offers it and the frontier waits');
    expect(scanVerdictOf(waited), ScanVerdict.waiting);
    expect(background.analyzer.calls, isEmpty);
    expect(await ledgerOf('plate2'), isNull, reason: 'released, not marked');
    app.analyzer.gate!.complete();
    final saved = await inFlight;
    expect(saved.kind, PhotoOutcomeKind.saved);
    // The next scan, in either engine, decides it.
    final decided = await background.pipeline
        .process(shot('plate2', const Duration(seconds: 3)));
    expect(decided.reason, nearCopyReason);
    expect(background.analyzer.calls, isEmpty);
    expect(await mealCount(), 1);
  });

  group('a near-copy of a photo whose analysis failed for a reason that is '
      'retried', () {
    const network = AnalysisOutcome(
        error: 'Error contacting the provider (network or service issue).',
        retryable: true,
        wall: Duration.zero);

    test('waits for that photo\'s retry, then is its near-copy', () async {
      final e = engine();
      e.analyzer.answers['plate'] = network;
      final failed = await e.pipeline.process(shot('plate', Duration.zero));
      expect(failed.retryable, isTrue);
      expect(couldNotBeHad(failed.errorKind), isTrue);
      final waited =
          await e.pipeline.process(shot('plate2', const Duration(seconds: 5)));
      expect(waited.reason, nearCopyWaitReason);
      expect(e.analyzer.calls, ['plate'], reason: 'not sent now');
      expect(await ledgerOf('plate2'), isNull);
      // The retry answers.
      e.analyzer.answers.remove('plate');
      now = now.add(const Duration(minutes: 10));
      expect((await e.pipeline.process(shot('plate', Duration.zero))).kind,
          PhotoOutcomeKind.saved);
      final decided =
          await e.pipeline.process(shot('plate2', const Duration(seconds: 5)));
      expect(decided.reason, nearCopyReason);
      expect(e.analyzer.calls, ['plate', 'plate']);
      expect(await mealCount(), 1);
    });

    test('is never skipped for ever: once the wait runs out it is sent '
        'itself, and the first one is then ITS near-copy', () async {
      final e = engine();
      e.analyzer.answers['plate'] = network;
      await e.pipeline.process(shot('plate', Duration.zero));
      expect(
          (await e.pipeline
                  .process(shot('plate2', const Duration(seconds: 5))))
              .reason,
          nearCopyWaitReason);
      // The first photo never comes back (deleted from the library, say):
      // 31 minutes on, the second is sent.
      now = now.add(const Duration(minutes: 31));
      final sent =
          await e.pipeline.process(shot('plate2', const Duration(seconds: 5)));
      expect(sent.kind, PhotoOutcomeKind.saved);
      expect(e.analyzer.calls, ['plate', 'plate2']);
      // Were the first offered after all, it is the near-copy now.
      final late = await e.pipeline.process(shot('plate', Duration.zero));
      expect(late.reason, nearCopyReason);
      expect(await mealCount(), 1);
    });
  });

  test('a failure kept as failed holds nothing: the near-copy gets its own '
      'chance', () async {
    final e = engine();
    e.analyzer.answers['plate'] = const AnalysisOutcome(
        error: 'The model did not return valid JSON.', wall: Duration.zero);
    final failed = await e.pipeline.process(shot('plate', Duration.zero));
    expect(failed.kind, PhotoOutcomeKind.failed);
    expect(failed.retryable, isFalse);
    final sent =
        await e.pipeline.process(shot('plate2', const Duration(seconds: 5)));
    expect(sent.kind, PhotoOutcomeKind.saved);
    expect(e.analyzer.calls, ['plate', 'plate2']);
  });

  group('leftovers go through the leftovers flow', () {
    const leftoverReply = AnalysisOutcome(analysis: {
      'is_food': true,
      'leftover_of': 0,
      'confidence': 0.9,
      'leftover_fraction': 0.3,
      'items': [
        {'name': 'Noodles (~300 g)', 'left_fraction': 0.3},
        {'name': 'Beef (~100 g)', 'left_fraction': 0.0},
      ],
    }, isFood: true, wall: Duration.zero);

    test('photographed after the meal, outside the window: sent with the '
        'meal, which is cut', () async {
      final e = engine();
      final meal = await e.pipeline.process(shot('plate', Duration.zero));
      e.analyzer.answers['leftovers'] = leftoverReply;
      final cut = await e.pipeline
          .process(shot('leftovers', const Duration(minutes: 25)));
      expect(cut.kind, PhotoOutcomeKind.leftoverApplied);
      expect(cut.mealId, meal.mealId);
      expect(e.analyzer.candidates.last, 1);
    });

    test('inside the window, a near-copy of the meal photo is not sent but '
        'the plate mostly eaten is, and is a leftover cut', () async {
      final e = engine();
      final meal = await e.pipeline.process(shot('plate', Duration.zero));
      final copy = await e.pipeline
          .process(shot('plate2', const Duration(minutes: 1)));
      expect(copy.reason, nearCopyReason);
      e.analyzer.answers['leftovers'] = leftoverReply;
      final cut = await e.pipeline
          .process(shot('leftovers', const Duration(minutes: 2)));
      expect(cut.kind, PhotoOutcomeKind.leftoverApplied);
      expect(cut.mealId, meal.mealId);
      expect(e.analyzer.calls, ['plate', 'leftovers']);
      // Later near-copies of the meal photo still stand for the meal, the
      // leftovers photo is no meal of its own.
      expect(await mealCount(), 1);
    });

    test('a hand reaching in over the plate is not a near-copy', () async {
      final e = engine();
      await e.pipeline.process(shot('plate', Duration.zero));
      final hand =
          await e.pipeline.process(shot('hand', const Duration(seconds: 40)));
      expect(hand.kind, PhotoOutcomeKind.saved);
      expect(e.analyzer.calls, ['plate', 'hand']);
    });
  });

  group('a deliberate pick is never skipped', () {
    test('a picked near-copy of a logged meal\'s photo is sent and logged',
        () async {
      final e = engine();
      await e.pipeline.process(shot('plate', Duration.zero));
      final picked = await e.pipeline.process(
          shot('plate2', const Duration(seconds: 20), deliberate: true));
      expect(picked.kind, PhotoOutcomeKind.saved);
      expect(e.analyzer.calls, ['plate', 'plate2']);
      expect(await mealCount(), 2);
    });

    test('a picked photo gets its row: the camera roll\'s near-copy of it is '
        'not sent', () async {
      final e = engine();
      final picked = await e.pipeline
          .process(shot('plate', Duration.zero, deliberate: true));
      expect(picked.kind, PhotoOutcomeKind.saved);
      final auto =
          await e.pipeline.process(shot('plate2', const Duration(seconds: 15)));
      expect(auto.reason, nearCopyReason);
      expect(e.analyzer.calls, ['plate']);
      expect([for (final p in await e.dao.nearCopiesOfMeal(picked.mealId!)) p.assetId],
          ['plate2']);
    });
  });

  test('Skip near-copy photos off: both photos are sent and logged, and the rule '
      'writes nothing (today\'s behaviour)', () async {
    skip = false;
    final e = engine();
    expect((await e.pipeline.process(shot('plate', Duration.zero))).kind,
        PhotoOutcomeKind.saved);
    expect(
        (await e.pipeline.process(shot('plate2', const Duration(seconds: 20))))
            .kind,
        PhotoOutcomeKind.saved);
    expect(e.analyzer.calls, ['plate', 'plate2']);
    expect(await mealCount(), 2);
    expect(await db.query('near_copy_photos'), isEmpty);
    // Switched on again, the photos logged while it was off are unknown to
    // it: a third shot is sent too.
    skip = true;
    expect(
        (await e.pipeline.process(shot('plate3', const Duration(seconds: 40))))
            .kind,
        PhotoOutcomeKind.saved);
  });

  test('screenshots are left out on both sides', () async {
    final e = engine();
    await e.pipeline.process(shot('plate', Duration.zero, screenshot: true));
    final second = await e.pipeline.process(
        shot('plate2', const Duration(seconds: 20), screenshot: true));
    expect(second.kind, PhotoOutcomeKind.saved);
    // A camera photo never meets a screenshot either: it has no row.
    final camera =
        await e.pipeline.process(shot('plate3', const Duration(seconds: 30)));
    expect(camera.kind, PhotoOutcomeKind.saved);
    expect(e.analyzer.calls, ['plate', 'plate2', 'plate3']);
    expect(
        [for (final r in await db.query('near_copy_photos')) r['asset_id']],
        ['plate3']);
  });

  test('a photo with no capture time or no library asset is sent as before',
      () async {
    final e = engine();
    await e.pipeline.process(shot('plate', Duration.zero));
    final undated = await e.pipeline.process(
        IntakePhoto(_bytes('plate2'), 'plate2', 'IMG_plate2.JPG'));
    expect(undated.kind, PhotoOutcomeKind.saved);
    final noAsset = await e.pipeline.process(IntakePhoto(
        _bytes('plate3'), '', 'shared.jpg',
        capturedAt: t0.add(const Duration(seconds: 9))));
    expect(noAsset.kind, PhotoOutcomeKind.saved);
    expect(e.analyzer.calls, ['plate', 'plate2', 'plate3']);
  });

  test('the rule never costs a photo: a store that cannot answer, or '
      'thumbnails that cannot be read, let it through', () async {
    // The first photo is logged with its row, as usual.
    expect((await engine().pipeline.process(shot('plate', Duration.zero))).kind,
        PhotoOutcomeKind.saved);
    final broken = engine(store: _BrokenStore());
    expect(
        (await broken.pipeline
                .process(shot('plate2', const Duration(seconds: 8))))
            .kind,
        PhotoOutcomeKind.saved);
    final blind = engine(
        with_: LibraryNearLooks((id) async => null,
            scorer: (job) async => nearCopyScores(job)));
    expect(
        (await blind.pipeline
                .process(shot('plate3', const Duration(seconds: 16))))
            .kind,
        PhotoOutcomeKind.saved);
    expect(broken.analyzer.calls, ['plate2']);
    expect(blind.analyzer.calls, ['plate3']);
  });

  group('the owner\'s case: two engines, two near-copies sent 3 s apart',
      () {
    test('ONE server call and ONE meal', () async {
      // The run Shortcuts starts as the Camera closes has the first photo
      // at the AI service (10 to 15 s on the owner's server) when another
      // run reaches the second photo 3 s later.
      final shortcuts = engine(), other = engine();
      shortcuts.analyzer.gate = Completer<void>();
      final first = shortcuts.pipeline.process(shot('plate', Duration.zero));
      while (shortcuts.analyzer.calls.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      now = now.add(const Duration(seconds: 3));
      final second = await other.pipeline
          .process(shot('plate2', const Duration(seconds: 2)));
      expect(second.kind, PhotoOutcomeKind.inFlight);
      expect(other.analyzer.calls, isEmpty);
      shortcuts.analyzer.gate!.complete();
      expect((await first).kind, PhotoOutcomeKind.saved);
      // The next run (or the open app's catch-up) offers it again.
      final later = await other.pipeline
          .process(shot('plate2', const Duration(seconds: 2)));
      expect(later.reason, nearCopyReason);
      expect(shortcuts.analyzer.calls.length + other.analyzer.calls.length, 1);
      expect(await mealCount(), 1);
    });

    test('at the same instant: both read an empty window, the deciding '
        'transaction lets one through', () async {
      final barrier = _Barrier(2);
      final ea = engine(
          store: _BarrierStore(SqfliteMealsDao(db, clock: () => now), barrier));
      final eb = engine(
          store: _BarrierStore(SqfliteMealsDao(db, clock: () => now), barrier));
      ea.analyzer.gate = Completer<void>();
      eb.analyzer.gate = Completer<void>();
      final outcomes = Future.wait([
        ea.pipeline.process(shot('plate', Duration.zero)),
        eb.pipeline.process(shot('plate2', const Duration(seconds: 3))),
      ]);
      // Exactly one reaches the AI service.
      while (ea.analyzer.calls.length + eb.analyzer.calls.length == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(ea.analyzer.calls.length + eb.analyzer.calls.length, 1);
      ea.analyzer.gate!.complete();
      eb.analyzer.gate!.complete();
      final kinds = {for (final o in await outcomes) o.kind};
      expect(kinds, {PhotoOutcomeKind.saved, PhotoOutcomeKind.inFlight});
      expect(await mealCount(), 1);
    });
  });

  test('Today\'s row: a near-copy is counted as checked, one that waits as '
      'not checked yet', () async {
    final status = PhotoScanStatus();
    final e = engine(reports: scanStatusReports(status));
    final scan = status.begin(expected: ['plate', 'plate2']);
    await e.pipeline.process(shot('plate', Duration.zero));
    await e.pipeline.process(shot('plate2', const Duration(seconds: 20)));
    scan.end();
    expect(status.checkedCount, 2);
    expect(status.waitingCount, 0);

    // One whose original is still being analyzed elsewhere waits.
    final other = engine();
    other.analyzer.gate = Completer<void>();
    final inFlight = other.pipeline
        .process(shot('other', const Duration(minutes: 30)));
    while (other.analyzer.calls.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    _thumbs['other2'] = _thumbs['other']!;
    final round = status.begin(expected: ['other2']);
    await e.pipeline
        .process(shot('other2', const Duration(minutes: 30, seconds: 5)));
    round.end();
    expect(status.waitingCount, 1);
    other.analyzer.gate!.complete();
    await inFlight;
  });

  group('Meta glasses photos imported together go by their shutters', () {
    // The Meta AI app imports a batch at once: each photo's creation date
    // is the import moment, and its EXIF shutter says when it was taken.
    final imported = DateTime(2026, 11, 30, 18, 0, 0);
    IntakePhoto glasses(String key, DateTime shutter) => IntakePhoto(
        _bytes(key), key, 'photo-$key.jpg',
        capturedAt: imported,
        capture: CaptureMeta(
            device: CaptureDevice.metaGlasses,
            strength: CaptureStrength.strong,
            signal: CaptureSignal.filename,
            exif: ExifCapture(
                dateTimeOriginal: shutter,
                offsetTimeOriginal: shutter.timeZoneOffset),
            createDate: imported,
            addedDate: imported));

    setUp(() => now = DateTime(2026, 11, 30, 18, 5));

    test('two alike shots taken two hours apart are both sent', () async {
      final e = engine();
      final lunch = await e.pipeline
          .process(glasses('plate', DateTime(2026, 11, 30, 12, 0, 0)));
      final dinner = await e.pipeline
          .process(glasses('plate2', DateTime(2026, 11, 30, 14, 0, 0)));
      expect(lunch.kind, PhotoOutcomeKind.saved);
      expect(dinner.kind, PhotoOutcomeKind.saved);
      expect(e.analyzer.calls, ['plate', 'plate2']);
      final rows = await db.query('near_copy_photos', orderBy: 'taken_ms');
      expect(rows.first['taken_ms'],
          DateTime(2026, 11, 30, 12).millisecondsSinceEpoch);
    });

    test('two alike shots taken 20 s apart are one meal', () async {
      final e = engine();
      await e.pipeline
          .process(glasses('plate', DateTime(2026, 11, 30, 12, 0, 0)));
      final copy = await e.pipeline
          .process(glasses('plate2', DateTime(2026, 11, 30, 12, 0, 20)));
      expect(copy.reason, nearCopyReason);
      expect(glassesCheckOutcome(copy), GlassesCheckOutcome.duplicate);
      expect(e.analyzer.calls, ['plate']);
    });
  });

  test('a near-copy of a Meta glasses photo is a duplicate on the Glasses '
      'check card; one that waits is not recorded', () {
    const copy = PhotoOutcome(PhotoOutcomeKind.skipped, '',
        reason: nearCopyReason);
    expect(glassesCheckOutcome(copy), GlassesCheckOutcome.duplicate);
    expect(scanVerdictOf(copy), ScanVerdict.checked);
    const wait = PhotoOutcome(PhotoOutcomeKind.inFlight, '',
        retryable: true, reason: nearCopyWaitReason);
    expect(glassesCheckOutcome(wait), isNull);
    expect(scanVerdictOf(wait), ScanVerdict.waiting);
    expect(wait.errorKind, AnalysisErrorKind.none);
  });
}
