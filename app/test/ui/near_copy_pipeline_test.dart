// The near-copy rule (core/near_copy.dart) through the REAL photo pipeline
// and REAL SQLite, with the real comparison over library thumbnails made
// from the generated corpus (test/support/near_copy_corpus.dart): each
// rule the owner's request comes to, the owner's own case with two engines
// on one database, and the switch that turns it all off.
import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io' show Directory;
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/near_copy.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/analyzer/normalize.dart'
    show makeMealThumb;
import 'package:calorie_tracker/services/photo/glasses_check.dart'
    show GlassesCheckOutcome;
import 'package:calorie_tracker/services/photo/near_print.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/scan_status.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/similar_photos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/meal_writes.dart';
import '../support/near_copy_corpus.dart';

/// The library's thumbnails, by asset id (the corpus's photos), as each
/// test starts: a test changes its own copy ([thumbs] in main).
final Map<String, Uint8List> _thumbs = {};

/// The camera's photos, by key: what the app's meal thumbnail is made from
/// (normalize.dart makeMealThumb), as the pipeline makes it at a save.
final Map<String, Uint8List> _cameras = {};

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
  @override
  Future<Set<String>> settledAssetIds(List<String> assetIds) async => const {};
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
  @override
  Future<Set<String>> settledAssetIds(List<String> assetIds) =>
      inner.settledAssetIds(assetIds);
}

/// Two shots of the plate ("plate…") look alike, nothing else does; it
/// records which neighbours each photo was compared with.
class _PlateLooks implements NearLooks {
  final List<List<String>> asked = [];
  @override
  Future<List<bool?>> compare(String assetId, List<NearOther> others) async {
    asked.add([for (final o in others) o.assetId]);
    return [
      for (final o in others)
        assetId.startsWith('plate') && o.assetId.startsWith('plate'),
    ];
  }
}

/// The library as Log as a separate meal reads it: each photo's original.
class _Lib implements PhotoLibrary {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) async =>
      _bytes(assetId);
  @override
  Future<Map<String, LibraryAsset?>> imagesByIds(List<String> ids) async =>
      const {};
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
    _cameras
      ..['plate'] = cameraJpeg(plate, firstShot)
      // A second shot seconds later: moved, brighter, noisier, re-encoded.
      ..['plate2'] = cameraJpeg(plate, duplicateShots[13])
      // And a third: cropped, darker, turned, resized.
      ..['plate3'] = cameraJpeg(plate, duplicateShots[14])
      ..['leftovers'] =
          cameraJpeg(plate, firstShot, extra: CorpusExtra.leftovers)
      ..['hand'] = cameraJpeg(plate, firstShot, extra: CorpusExtra.hand)
      ..['other'] = cameraJpeg(CorpusScene(5), firstShot);
    _cameras.forEach((key, jpeg) => _thumbs[key] = libraryThumb(jpeg));
  });

  // Sunday 2026-11-30, noon.
  final t0 = DateTime(2026, 11, 30, 12, 0, 0);
  late DateTime now;
  late Database db;
  late List<SqfliteMealsDao> daos;
  late Map<String, Uint8List> thumbs;
  var skip = true;

  setUp(() async {
    now = DateTime(2026, 11, 30, 12, 5);
    skip = true;
    db = await openAppDatabase(path: inMemoryDatabasePath);
    daos = [];
    thumbs = Map.of(_thumbs);
  });
  tearDown(() async => db.close());

  NearLooks looks() => LibraryNearLooks((id) async => thumbs[id],
      scorer: (job) async => nearCopyScores(job));

  /// One engine: its own DAO and pipeline over the shared database, as the
  /// open app and a background run are; another phone's [on] its own.
  /// [mealThumbs]: each meal saved keeps its thumbnail, made from the
  /// camera's photo as the app makes it.
  ({PhotoPipeline pipeline, _Analyzer analyzer, SqfliteMealsDao dao})
      engine({NearCopyStore? store, NearLooks? with_, PhotoTurnReports? reports,
          bool guard = true, bool mealThumbs = false, Database? on}) {
    final dao = SqfliteMealsDao(on ?? db, clock: () => now);
    daos.add(dao);
    final analyzer = _Analyzer();
    return (
      pipeline: PhotoPipeline(
          dao: dao,
          analyzer: analyzer,
          hasher: (b) async => originalBytesMd5(b),
          thumbnailer: (original) async {
            final camera = _cameras[_keyOf(original)];
            return mealThumbs && camera != null ? makeMealThumb(camera) : null;
          },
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

    test('nor while every scan asks about the first one again and gets no '
        'answer: it is sent once 30 minutes have passed since the first try',
        () async {
      final e = engine();
      e.analyzer.answers['plate'] = network;
      // A scan every ten minutes, the oldest photo first.
      Future<PhotoOutcome> scan() async {
        final first = await e.pipeline.process(shot('plate', Duration.zero));
        expect(first.retryable, isTrue);
        return e.pipeline.process(shot('plate2', const Duration(seconds: 5)));
      }

      for (var n = 0; n < 4; n++) {
        expect((await scan()).reason, nearCopyWaitReason, reason: 'scan $n');
        now = now.add(const Duration(minutes: 10));
      }
      expect((await scan()).kind, PhotoOutcomeKind.saved);
      // The first one is no longer asked about: it is the near-copy now.
      final first = await e.pipeline.process(shot('plate', Duration.zero));
      expect(first.reason, nearCopyReason);
      expect(e.analyzer.calls,
          [...List.filled(5, 'plate'), 'plate2']);
      expect(await mealCount(), 1);
    });
  });

  test('a photo found not food and then edited in Photos is not sent again '
      '(the same library photo counts as alike)', () async {
    final e = engine();
    e.analyzer.answers['plate'] =
        const AnalysisOutcome(analysis: {'is_food': false}, wall: Duration.zero);
    await e.pipeline.process(shot('plate', Duration.zero));
    final edited = await e.pipeline
        .process(shot('plate-edited', Duration.zero, asset: 'plate'));
    expect(edited.reason, nearCopyReason);
    expect(e.analyzer.calls, ['plate']);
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

    test('the leftovers photo edited in Photos afterwards is not sent '
        'again: nothing is deducted twice', () async {
      // Review, 2026-11-30 (the same library photo counts as alike): an
      // edit gives the photo new bytes, and before the rule it was sent
      // again and the leftovers deducted a second time.
      final e = engine();
      await e.pipeline.process(shot('plate', Duration.zero));
      e.analyzer.answers['leftovers'] = leftoverReply;
      expect(
          (await e.pipeline
                  .process(shot('leftovers', const Duration(minutes: 25))))
              .kind,
          PhotoOutcomeKind.leftoverApplied);
      final cut = (await e.dao.mealsBetween('2026-11-30', '2026-11-30'))
          .single
          .analysis;
      e.analyzer.answers['leftovers-edited'] = leftoverReply;
      final edited = await e.pipeline.process(shot(
          'leftovers-edited', const Duration(minutes: 25),
          asset: 'leftovers'));
      expect(edited.reason, nearCopyReason);
      expect(e.analyzer.calls, ['plate', 'leftovers']);
      expect(
          (await e.dao.mealsBetween('2026-11-30', '2026-11-30'))
              .single
              .analysis,
          cut);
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

    test('a shared photo, or one chosen in Android\'s system picker, has no '
        'library id: it gets no row, and the camera roll\'s near-copy of it '
        'is sent as before the rule', () async {
      final e = engine();
      // As share_intake.dart (_fromPath) and system_photo_picker.dart build
      // it: deliberate, dated, and '' for the asset id.
      final shared = await e.pipeline.process(IntakePhoto(
          _bytes('plate'), '', 'IMG_plate.JPG',
          capturedAt: t0, deliberate: true));
      expect(shared.kind, PhotoOutcomeKind.saved);
      expect(await db.query('near_copy_photos'), isEmpty);
      final auto =
          await e.pipeline.process(shot('plate2', const Duration(seconds: 15)));
      expect(auto.kind, PhotoOutcomeKind.saved);
      expect(e.analyzer.calls, ['plate', 'plate2']);
      expect(await mealCount(), 2);
      expect([for (final r in await db.query('near_copy_photos')) r['asset_id']],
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

  test('screenshots the scans find are never compared and get no row; one '
      'the user picks is not marked and gets its row', () async {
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
    Future<List<Object?>> rows() async =>
        [for (final r in await db.query('near_copy_photos')) r['asset_id']];
    expect(await rows(), ['plate3']);
    // Picking from the app's grid (di.dart loadOriginal) and Photo
    // Coverage never mark a screenshot: picked there, one is a photo like
    // any other, and gets its row. A shared one, or one chosen in
    // Android's system picker, has no library id and gets none, as any
    // photo without one.
    final picked = await e.pipeline.process(
        shot('other', const Duration(seconds: 40), deliberate: true));
    expect(picked.kind, PhotoOutcomeKind.saved);
    expect(await rows(), unorderedEquals(['plate3', 'other']));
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
      // A background run has the first photo at the AI service (10 to 15 s
      // on the owner's server) when the open app's scan reaches the second
      // photo 3 s later.
      final background = engine(), app = engine();
      background.analyzer.gate = Completer<void>();
      final first = background.pipeline.process(shot('plate', Duration.zero));
      while (background.analyzer.calls.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      now = now.add(const Duration(seconds: 3));
      final second = await app.pipeline
          .process(shot('plate2', const Duration(seconds: 2)));
      expect(second.kind, PhotoOutcomeKind.inFlight);
      expect(app.analyzer.calls, isEmpty);
      background.analyzer.gate!.complete();
      expect((await first).kind, PhotoOutcomeKind.saved);
      // The app's next scan (or the next background run) offers it again.
      final later = await app.pipeline
          .process(shot('plate2', const Duration(seconds: 2)));
      expect(later.reason, nearCopyReason);
      expect(background.analyzer.calls.length + app.analyzer.calls.length, 1);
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
    thumbs['other2'] = thumbs['other']!;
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

  group('the first shot deleted or edited in Photos before the second is '
      'decided', () {
    // Review, 2026-11-30. An iPhone background run sends about one photo,
    // so the second of two shots is often decided by a later run, after
    // the user deleted the first in Photos to keep the better one, or
    // cropped it. Its library thumbnail is then gone, or another picture,
    // and the second shot was logged as a second meal. The thumbnail the
    // app keeps with the first one's meal still answers.

    test('deleted after it became a meal: the second is its near-copy',
        () async {
      final e = engine(mealThumbs: true);
      final first = await e.pipeline.process(shot('plate', Duration.zero));
      expect(first.kind, PhotoOutcomeKind.saved);
      expect(await e.dao.mealThumb(first.mealId!), isNotNull);
      thumbs.remove('plate');
      final copy = await e.pipeline
          .process(shot('plate2', const Duration(seconds: 3)));
      expect(copy.reason, nearCopyReason);
      expect(e.analyzer.calls, ['plate']);
      expect(await mealCount(), 1);
      expect([
        for (final p in await e.dao.nearCopiesOfMeal(first.mealId!)) p.assetId,
      ], [
        'plate2',
      ]);
    });

    test('cropped after it became a meal: the second is its near-copy',
        () async {
      final e = engine(mealThumbs: true);
      await e.pipeline.process(shot('plate', Duration.zero));
      // Edited in place: the same library photo shows the crop now.
      thumbs['plate'] = libraryThumb(
          cameraJpeg(CorpusScene(3), const CorpusShot('cropped', crop: 0.15)));
      final copy = await e.pipeline
          .process(shot('plate2', const Duration(seconds: 3)));
      expect(copy.reason, nearCopyReason);
      expect(e.analyzer.calls, ['plate']);
      expect(await mealCount(), 1);
    });

    test('deleted while it is still being analyzed elsewhere: the second '
        'waits instead of being sent, and is its near-copy once it is a '
        'meal', () async {
      final app = engine(mealThumbs: true),
          background = engine(mealThumbs: true);
      app.analyzer.gate = Completer<void>();
      final inFlight = app.pipeline.process(shot('plate', Duration.zero));
      while (app.analyzer.calls.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      thumbs.remove('plate');
      final waited = await background.pipeline
          .process(shot('plate2', const Duration(seconds: 3)));
      expect(waited.reason, nearCopyWaitReason,
          reason: 'nothing to compare is not "different"');
      expect(background.analyzer.calls, isEmpty);
      expect(await ledgerOf('plate2'), isNull);
      app.analyzer.gate!.complete();
      expect((await inFlight).kind, PhotoOutcomeKind.saved);
      final decided = await background.pipeline
          .process(shot('plate2', const Duration(seconds: 3)));
      expect(decided.reason, nearCopyReason);
      expect(background.analyzer.calls, isEmpty);
      expect(await mealCount(), 1);
    });

    test('a first shot with a verdict and no picture left (not food, then '
        'deleted): the second is sent, as before the rule', () async {
      final e = engine(mealThumbs: true);
      e.analyzer.answers['plate'] = const AnalysisOutcome(
          analysis: {'is_food': false}, wall: Duration.zero);
      await e.pipeline.process(shot('plate', Duration.zero));
      thumbs.remove('plate');
      final sent = await e.pipeline
          .process(shot('plate2', const Duration(seconds: 3)));
      expect(sent.kind, PhotoOutcomeKind.saved);
      expect(e.analyzer.calls, ['plate', 'plate2']);
    });
  });

  group('a photo edited in Photos (new bytes, the same library photo)', () {
    // Review, 2026-11-30: the reservation's asset rule answers only for a
    // photo that became a meal, so an edited near-copy was reserved, read
    // its own old row as "not alike", and was logged as a second meal.

    test('a recorded near-copy, edited: not sent, still that meal\'s '
        'near-copy, listed once', () async {
      final e = engine();
      final first = await e.pipeline.process(shot('plate', Duration.zero));
      expect(
          (await e.pipeline
                  .process(shot('plate2', const Duration(seconds: 20))))
              .reason,
          nearCopyReason);
      // Cropped and moved: its thumbnail no longer looks like the first.
      thumbs['plate2'] = libraryThumb(cameraJpeg(CorpusScene(3),
          const CorpusShot('edited', crop: 0.15, dx: -6, dy: 4)));
      final edited = await e.pipeline.process(
          shot('plate2-edited', const Duration(seconds: 20), asset: 'plate2'));
      expect(edited.reason, nearCopyReason);
      expect(e.analyzer.calls, ['plate']);
      expect(await mealCount(), 1);
      expect([
        for (final p in await e.dao.nearCopiesOfMeal(first.mealId!)) p.assetId,
      ], [
        'plate2',
      ]);
    });

    test('edited while its first version is still being analyzed '
        'elsewhere: waits, and is that meal\'s once it is one', () async {
      final app = engine(), background = engine();
      app.analyzer.gate = Completer<void>();
      final inFlight =
          app.pipeline.process(shot('plate2', const Duration(seconds: 20)));
      while (app.analyzer.calls.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final edited = await background.pipeline.process(
          shot('plate2-edited', const Duration(seconds: 20), asset: 'plate2'));
      expect(edited.reason, nearCopyWaitReason);
      expect(background.analyzer.calls, isEmpty);
      app.analyzer.gate!.complete();
      expect((await inFlight).kind, PhotoOutcomeKind.saved);
      // The edit of a photo that is a meal: the reservation's asset rule.
      final again = await background.pipeline.process(
          shot('plate2-edited', const Duration(seconds: 20), asset: 'plate2'));
      expect(again.kind, PhotoOutcomeKind.alreadyTracked);
      expect(await mealCount(), 1);
    });
  });

  test('Log as a separate meal sends the photo as a meal of its own: no '
      'meal of the day rides along as one it could be the leftovers of',
      () async {
    // Review, 2026-11-30: it went with the day's meals as leftover
    // candidates, its own original (20 s older) among them, and a
    // confident leftover reply cut that meal instead of logging a second.
    final e = engine();
    final first = await e.pipeline.process(shot('plate', Duration.zero));
    await e.pipeline.process(shot('plate2', const Duration(seconds: 20)));
    final similar = SimilarPhotos(
        store: e.dao,
        library: _Lib(),
        process: e.pipeline.enqueue,
        canAnalyze: () => true,
        ensureConsent: (_) async => true,
        clock: () => now);
    final copies = await similar.of(first.mealId!);
    final photo = await similar.load(copies.single);
    expect(photo!.separateMeal, isTrue);
    final out = await similar.process(photo);
    expect(out.kind, PhotoOutcomeKind.saved);
    expect(e.analyzer.calls, ['plate', 'plate2']);
    expect(e.analyzer.candidates, [0, 0]);
    expect(await mealCount(), 2);
    expect(await similar.of(first.mealId!), isEmpty);
    // A picked photo that is no near-copy still offers the day's meals.
    await e.pipeline.process(
        shot('other', const Duration(minutes: 30), deliberate: true));
    expect(e.analyzer.candidates.last, 2);
  });

  // Two phones on one photo library, each with its own database: this one
  // logged the first shot and set the second aside. What the other one's
  // file adds depends on how it logged the second shot, which the pipeline
  // writes as the meal's source.
  group('the other phone\'s file', () {
    late Directory tmp;
    late Database theirs;
    setUp(() async {
      // A file of its own: one in-memory path is one database.
      tmp = await Directory.systemTemp.createTemp('ct_other_phone');
      theirs = await openAppDatabase(path: '${tmp.path}/theirs.db');
    });
    tearDown(() async {
      await theirs.close();
      await tmp.delete(recursive: true);
    });

    /// The plate's two shots through [e]'s scan, [first] first.
    Future<PhotoOutcome> scan(
        ({PhotoPipeline pipeline, _Analyzer analyzer, SqfliteMealsDao dao}) e,
        {required String first, required String second}) async {
      Duration at(String key) =>
          key == 'plate' ? Duration.zero : const Duration(seconds: 20);
      final logged = await e.pipeline.process(shot(first, at(first)));
      expect(logged.kind, PhotoOutcomeKind.saved);
      expect((await e.pipeline.process(shot(second, at(second)))).reason,
          nearCopyReason);
      return logged;
    }

    test('its scan logged the other shot: the plate stays one meal',
        () async {
      await scan(engine(), first: 'plate', second: 'plate2');
      final other = engine(on: theirs);
      await scan(other, first: 'plate2', second: 'plate');
      final s = await daos.first.importJson(await other.dao.exportJson());
      expect(s.added['meals'], 0);
      expect(await mealCount(), 1);
    });

    test('the user logged the second shot there with Log as a separate meal: '
        'that meal comes in, with its numbers', () async {
      await scan(engine(), first: 'plate', second: 'plate2');
      final other = engine(on: theirs);
      final first = await scan(other, first: 'plate', second: 'plate2');
      final similar = SimilarPhotos(
          store: other.dao,
          library: _Lib(),
          process: other.pipeline.enqueue,
          canAnalyze: () => true,
          ensureConsent: (_) async => true,
          clock: () => now);
      final photo =
          await similar.load((await similar.of(first.mealId!)).single);
      final helping = await similar.process(photo!);
      expect(helping.kind, PhotoOutcomeKind.saved);
      await other.dao.updateMealAnalysis(
          helping.mealId!, {..._meal, 'total_calories': 350});
      final s = await daos.first.importJson(await other.dao.exportJson());
      expect(s.added['meals'], 1);
      expect([
        for (final m
            in await daos.first.mealsBetween('2026-11-30', '2026-11-30'))
          m.analysis['total_calories'],
      ], unorderedEquals([650, 350]));
    });
  });

  group('the 8 neighbours nearest in time are compared, not only the '
      'nearest (nearCopyCompareLimit)', () {
    // Bug hunt, 2026-12-12 (mut-1): every near-copy above is of the
    // nearest neighbour in time, so comparing that one alone went
    // unnoticed, and the plate shot again after another dish on the same
    // table was logged as a second meal.

    test('the plate shot again after another dish: the plate\'s near-copy',
        () async {
      final looks = _PlateLooks();
      final e = engine(with_: looks);
      expect((await e.pipeline.process(shot('plate', Duration.zero))).kind,
          PhotoOutcomeKind.saved);
      expect(
          (await e.pipeline.process(shot('soup', const Duration(seconds: 30))))
              .kind,
          PhotoOutcomeKind.saved);
      final again =
          await e.pipeline.process(shot('plate2', const Duration(seconds: 40)));
      expect(looks.asked.last, ['soup', 'plate']);
      expect(again.reason, nearCopyReason);
      expect(e.analyzer.calls, ['plate', 'soup']);
      expect(await mealCount(), 2);
    });

    /// [first] at t0, then [dishes] other dishes 10 s apart from 20 s on,
    /// then [last] 10 s after the last dish: [first] is [last]'s
    /// (dishes + 1)th neighbour in time.
    Future<({PhotoOutcome again, List<String> compared})> behind(int dishes,
        {String first = 'plate', String last = 'plate2'}) async {
      final looks = _PlateLooks();
      final e = engine(with_: looks);
      expect((await e.pipeline.process(shot(first, Duration.zero))).kind,
          PhotoOutcomeKind.saved);
      for (var i = 0; i < dishes; i++) {
        expect(
            (await e.pipeline
                    .process(shot('dish$i', Duration(seconds: 20 + 10 * i))))
                .kind,
            PhotoOutcomeKind.saved);
      }
      final again = await e.pipeline
          .process(shot(last, Duration(seconds: 20 + 10 * dishes)));
      return (again: again, compared: looks.asked.last);
    }

    test('the 8th nearest is compared', () async {
      final r = await behind(7);
      expect(r.compared, hasLength(8));
      expect(r.compared.last, 'plate');
      expect(r.again.reason, nearCopyReason);
    });

    test('the 9th nearest is not: each comparison reads a thumbnail',
        () async {
      final r = await behind(8);
      expect(r.compared, hasLength(8));
      expect(r.compared, isNot(contains('plate')));
      // The plate's second shot is then sent and logged as a second meal:
      // a limit of the bound, not behaviour to keep, so nothing here pins
      // it (review, 2026-12-12). That a neighbour past the bound holds
      // nothing back is pinned below, with a photo like none of them.
    });

    test('the 9th nearest holds nothing back: a photo like none of the '
        'neighbours is sent, never left waiting for one it was not '
        'compared with', () async {
      // Review, 2026-12-12: a neighbour past the bound left out of the
      // comparison's answers reads as "turned up since", and a decided one
      // then holds the photo for ever (every scan meets the same 9).
      final r = await behind(8, first: 'soup', last: 'bowl');
      expect(r.compared, hasLength(8));
      expect(r.compared, isNot(contains('soup')));
      expect(r.again.kind, PhotoOutcomeKind.saved);
    });
  });

  group('a photo is never a near-copy of itself', () {
    // Bug hunt, 2026-12-12 (photo-1). The first of two shots, let go after
    // a deliberate try whose send failed, was offered again by the next
    // scan. Its own near-copy looked like it and read as a verdict, so it
    // was recorded as a near-copy of ITSELF: never sent, never logged, and
    // Photo Coverage listed it under "not food" again.
    const network = AnalysisOutcome(
        error: 'Error contacting the provider (network or service issue).',
        retryable: true,
        wall: Duration.zero);
    final plateHash = originalBytesMd5(_bytes('plate'));

    test('found not food, analyzed again by hand, the send fails: the next '
        'scan sends it, and its near-copy follows its meal', () async {
      final e = engine();
      e.analyzer.answers['plate'] = const AnalysisOutcome(
          analysis: {'is_food': false}, wall: Duration.zero);
      expect((await e.pipeline.process(shot('plate', Duration.zero))).kind,
          PhotoOutcomeKind.skipped);
      expect(
          (await e.pipeline
                  .process(shot('plate2', const Duration(seconds: 5))))
              .reason,
          nearCopyReason);
      // Photo Coverage's Analyze again: a deliberate try, and the server
      // cannot be reached this time.
      e.analyzer.answers['plate'] = network;
      final retry = await e.pipeline
          .process(shot('plate', Duration.zero, deliberate: true));
      expect(retry.retryable, isTrue);
      expect(await ledgerOf('plate'), isNull, reason: 'let go for a retry');
      // The next session's scan; the AI now finds a meal.
      e.analyzer.answers.remove('plate');
      now = now.add(const Duration(minutes: 40));
      final scan = await e.pipeline.process(shot('plate', Duration.zero));
      expect(scan.reason, isNot(nearCopyReason));
      expect(scan.kind, PhotoOutcomeKind.saved);
      expect(e.analyzer.calls, ['plate', 'plate', 'plate']);
      expect(await e.dao.nearCopyOriginalOf(plateHash), isNull);
      expect(await mealCount(), 1);
      expect([
        for (final p in await e.dao.nearCopiesOfMeal(scan.mealId!)) p.assetId,
      ], [
        'plate2',
      ]);
    });

    test('its meal deleted, picked again, the send fails: the next scan '
        'sends it, and its near-copy follows the new meal', () async {
      final e = engine();
      final first = await e.pipeline.process(shot('plate', Duration.zero));
      expect(first.kind, PhotoOutcomeKind.saved);
      expect(
          (await e.pipeline
                  .process(shot('plate2', const Duration(seconds: 5))))
              .reason,
          nearCopyReason);
      await e.dao.deleteMeal(first.mealId!);
      // Picked again in the add flow; the server cannot be reached.
      e.analyzer.answers['plate'] = network;
      final retry = await e.pipeline
          .process(shot('plate', Duration.zero, deliberate: true));
      expect(retry.retryable, isTrue);
      expect(await ledgerOf('plate'), isNull, reason: 'let go for a retry');
      e.analyzer.answers.remove('plate');
      now = now.add(const Duration(minutes: 40));
      final scan = await e.pipeline.process(shot('plate', Duration.zero));
      expect(scan.reason, isNot(nearCopyReason));
      expect(scan.kind, PhotoOutcomeKind.saved);
      expect(e.analyzer.calls, ['plate', 'plate', 'plate']);
      expect(await e.dao.nearCopyOriginalOf(plateHash), isNull);
      expect(await mealCount(), 1);
      expect([
        for (final p in await e.dao.nearCopiesOfMeal(scan.mealId!)) p.assetId,
      ], [
        'plate2',
      ]);
    });
  });
}
