// Coverage audit (spec §9): classification against the ledger, missing
// detection, truncation honesty, and loadForProcessing round-trips.
import 'dart:io' show OSError, PathNotFoundException;
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart' show withMealCheck;
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/watcher.dart'
    show backfillQueryLimit;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';

import '../ui/fakes.dart' show FakeDao;
import 'watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;

/// Test hasher: hex-free but deterministic — `h<firstByte>`.
Future<String> testHash(List<int> bytes) async => 'h${bytes.first}';

/// A photo whose original the library refuses with [error].
class _RefusedAsset extends FakeAsset {
  _RefusedAsset(String id, this.error)
      : super(id, 'IMG_$id.HEIC', DateTime(2026, 7, 26, 9), null);

  final Object error;

  @override
  Future<Uint8List?> originBytes() async => throw error;
}

void main() {
  final now = DateTime(2026, 7, 26, 12, 0);

  late FakePhotoLibrary library;
  late FakeDao dao;
  late CoverageAuditor auditor;

  setUp(() {
    library = FakePhotoLibrary();
    dao = FakeDao();
    auditor = CoverageAuditor(
        library: library, dao: dao, hasher: testHash, clock: () => now);
  });

  FakeAsset asset(int n, {String? name, DateTime? at, Uint8List? bytes}) =>
      FakeAsset('a$n', name ?? 'IMG_$n.jpg',
          at ?? DateTime(2026, 7, 26, 8, n), bytes ?? bytesOf(n));

  /// A meal logged from [fileId] before the photo was edited in Photos:
  /// its image_hash is not the photo's hash now.
  Meal namesAsset(int id, String date, String fileId) => Meal(
        id: id,
        date: date,
        time: '11:50 PM',
        timestamp: 'x',
        source: 'app_photo',
        imageHash: 'h-before-edit-$id',
        fileId: fileId,
        analysis: const {'is_food': true},
      );

  test('classifies every ledger state and finds the missing photo', () async {
    library.assets = [
      asset(1), // saved → logged
      asset(2), // skipped (non-food)
      asset(3), // failed
      asset(4), // deleted
      asset(5), // processing
      asset(6), // NOT in the ledger → missing
    ];
    dao.ledger['h1'] = IngestionStatus.saved;
    dao.ledger['h2'] = IngestionStatus.skipped;
    dao.ledger['h3'] = IngestionStatus.failed;
    dao.ledger['h4'] = IngestionStatus.deleted;
    dao.ledger['h5'] = IngestionStatus.processing;
    dao.seed(Meal(
      id: 42,
      date: '2026-07-26',
      time: '08:01 AM',
      timestamp: 'x',
      source: 'app_watch',
      imageHash: 'h1',
      analysis: const {'is_food': true},
    ));

    final report = await auditor.audit(lookbackDays: 2);
    expect(report.scanned, 6);
    expect(report.logged.single.mealId, 42);
    expect(report.skippedNonFood, hasLength(1));
    expect(report.failed.single.assetId, 'a3');
    expect(report.deleted, 1);
    expect(report.inFlight, 1);
    expect(report.missing.single.assetId, 'a6');
    expect(report.missing.single.fileName, 'IMG_6.jpg');
    expect(report.fullyCovered, isFalse);
  });

  test('a photo no ledger row knows counts as logged when a meal dated '
      'within a day of its capture names its asset', () async {
    // An edit in Photos gives a logged photo new bytes, so a new hash
    // (review 171, C38). The audit applies reservePhotoHash's asset rule,
    // day bound included.
    library.assets = [
      asset(1, at: DateTime(2026, 7, 26, 0, 30)), // edited after logging
      asset(2), // a meal names it too, but three days off
    ];
    dao.seed(namesAsset(9, '2026-07-25', 'a1'));
    dao.seed(namesAsset(10, '2026-07-23', 'a2'));

    final report = await auditor.audit(lookbackDays: 2);
    expect(report.logged.single.assetId, 'a1');
    expect(report.logged.single.mealId, 9);
    expect(report.missing.single.assetId, 'a2');
  });

  test('a meal that names the asset counts only when dated a day either '
      'side of the capture, as in reservePhotoHash', () async {
    // A meal's date is the capture day in the zone the photo was taken in,
    // which can sit a day either side of the device's. Two days off is
    // another meal, such as a restored backup's (Android ids repeat on
    // another phone). The DAO's _mealOfAsset has the same bound.
    final day = DateTime(2026, 7, 22, 12);
    library.assets = [
      asset(1, at: day), // its meal: the next day
      asset(2, at: day), // the day before
      asset(3, at: day), // two days after
      asset(4, at: day), // two days before
      asset(5, at: DateTime(2026, 7, 25, 9)), // another day: its own range
    ];
    dao.seed(namesAsset(11, '2026-07-23', 'a1'));
    dao.seed(namesAsset(12, '2026-07-21', 'a2'));
    dao.seed(namesAsset(13, '2026-07-24', 'a3'));
    dao.seed(namesAsset(14, '2026-07-20', 'a4'));
    dao.seed(namesAsset(15, '2026-07-26', 'a5'));

    final report = await auditor.audit(lookbackDays: 7);
    expect({for (final i in report.logged) i.assetId: i.mealId},
        {'a1': 11, 'a2': 12, 'a5': 15});
    expect(report.missing.map((i) => i.assetId), ['a3', 'a4']);
  });

  test('fully covered when everything is accounted for', () async {
    library.assets = [asset(1), asset(2)];
    dao.ledger['h1'] = IngestionStatus.saved;
    dao.ledger['h2'] = IngestionStatus.skipped;
    final report = await auditor.audit(lookbackDays: 2);
    expect(report.fullyCovered, isTrue);
    expect(report.missing, isEmpty);
  });

  Meal leftoverMeal(int id, String date, String md5) => Meal(
        id: id,
        date: date,
        time: '12:00 PM',
        timestamp: 'x',
        source: 'app_watch',
        analysis: {
          'is_food': true,
          'total_calories': 300,
          'leftover': {'leftover_photo_md5': md5, 'applied_total': 300},
        },
      );

  test('a leftover photo is NOT "not food": its own count, no re-analysis',
      () async {
    // Both leftover paths tombstone the photo 'skipped' — the same status as
    // the model's "not food" verdict. Listed under not-food, its re-analyze
    // button logged the remains as a NEW meal on top of the original that
    // had already been reduced (double count).
    library.assets = [asset(2), asset(3)];
    dao.ledger['h2'] = IngestionStatus.skipped; // leftover of meal 7
    dao.ledger['h3'] = IngestionStatus.skipped; // plain "not food"
    dao.seed(leftoverMeal(7, '2026-07-26', 'H2')); // case-insensitive md5

    final report = await auditor.audit(lookbackDays: 2);
    expect(report.leftoverApplied, 1);
    expect(report.skippedNonFood.single.assetId, 'a3',
        reason: 'a real not-food verdict still gets the re-analyze offer');
    expect(report.fullyCovered, isTrue);
  });

  test('so is one of a meal the user gave their share of, also after they '
      'changed the share', () async {
    final quarter = withMealCheck({'is_food': true, 'total_calories': 1060},
        share: 0.25, now: now)!;
    final found = applyFoundLeftover(quarter, {'leftover_fraction': 0.4},
            leftoverPhotoMd5: 'h2', appliedAtIso: '2026-07-26T12:00:00')!
        .adjusted;
    library.assets = [asset(2)];
    dao.ledger['h2'] = IngestionStatus.skipped;
    for (final (share, kcal) in [(null, 265), (0.5, 530), (1.0, 1060)]) {
      final meal = share == null
          ? found
          : withMealCheck(found, share: share, now: now)!;
      expect(meal['total_calories'], kcal);
      dao.meals.clear();
      dao.seed(Meal(
          id: 7,
          date: '2026-07-26',
          time: '08:02 AM',
          timestamp: 'x',
          source: 'app_watch',
          analysis: meal));
      final report = await auditor.audit(lookbackDays: 2);
      expect(report.leftoverApplied, 1, reason: '$kcal kcal');
      expect(report.skippedNonFood, isEmpty, reason: '$kcal kcal');
    }
  });

  test('each photo of the leftovers of one meal is counted as leftovers',
      () async {
    library.assets = [asset(2), asset(3)];
    dao.ledger['h2'] = IngestionStatus.skipped;
    dao.ledger['h3'] = IngestionStatus.skipped;
    final once = applyLeftover(
        const {'is_food': true, 'total_calories': 600},
        {'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'h2', appliedAtIso: 't1')!;
    final twice = applyLeftover(once.adjusted, {'leftover_fraction': 0.25},
        leftoverPhotoMd5: 'h3', appliedAtIso: 't2')!;
    dao.seed(Meal(
        id: 7,
        date: '2026-07-26',
        time: '12:00 PM',
        timestamp: 'x',
        source: 'app_watch',
        analysis: twice.adjusted));

    final report = await auditor.audit(lookbackDays: 2);
    expect(report.leftoverApplied, 2);
    expect(report.skippedNonFood, isEmpty,
        reason: 'Analyze again would log the remains as a meal of their own');
  });

  test('a near-copy is counted as the photo it copies is: with its meal, '
      'with the leftovers, as deleted, or as not food (core/near_copy.dart)',
      () async {
    // The near-copy rule tombstones the second shot 'skipped', like a "not
    // food" verdict. Listed there, Analyze again sent it and logged the
    // meal twice, or deducted the leftovers twice (review, 2026-11-30: the
    // hook read a meal id kept at the decision, so a near-copy of leftovers
    // or of a deleted meal was "not food").
    library.assets = [asset(3), asset(5), asset(7), asset(9), asset(10)];
    dao.seed(const Meal(
        id: 7,
        date: '2026-07-26',
        time: '08:02 AM',
        timestamp: 'x',
        source: 'app_watch',
        imageHash: 'h2',
        fileId: 'a2',
        analysis: {
          'is_food': true,
          'leftover': {'leftover_photo_md5': 'h4', 'applied_total': 300},
        }));
    dao.ledger['h2'] = IngestionStatus.saved; // meal 7's photo
    dao.ledger['h4'] = IngestionStatus.skipped; // meal 7's leftovers
    dao.ledger['h6'] = IngestionStatus.deleted; // a meal the user deleted
    dao.ledger['h8'] = IngestionStatus.skipped; // not food
    for (final (copy, of) in [
      ('h3', 'h2'),
      ('h5', 'h4'),
      ('h7', 'h6'),
      ('h9', 'h8'),
    ]) {
      dao.ledger[copy] = IngestionStatus.skipped;
      dao.nearRows[copy] = (
        assetId: 'a${copy.substring(1)}',
        takenAt: DateTime(2026, 7, 26, 8, 3),
        claimedAt: now,
        copyOf: of,
      );
    }
    dao.ledger['h10'] = IngestionStatus.skipped; // plain "not food"
    final withRule = CoverageAuditor(
        library: library,
        dao: dao,
        hasher: testHash,
        clock: () => now,
        nearCopyOriginalOf: dao.nearCopyOriginalOf);
    final report = await withRule.audit(lookbackDays: 2);
    expect([for (final i in report.logged) (i.assetId, i.mealId)],
        [('a3', 7)]);
    expect(report.leftoverApplied, 1, reason: 'a5, the leftovers\' copy');
    expect(report.deleted, 1, reason: 'a7, the deleted meal\'s copy');
    expect([for (final i in report.skippedNonFood) i.assetId], ['a9', 'a10']);
    // Without the hook (the Play build, tests), as before.
    final before = await auditor.audit(lookbackDays: 2);
    expect([for (final i in before.skippedNonFood) i.assetId],
        ['a3', 'a5', 'a7', 'a9', 'a10']);
    // A hook that throws counts them as before too.
    final broken = await CoverageAuditor(
            library: library,
            dao: dao,
            hasher: testHash,
            clock: () => now,
            nearCopyOriginalOf: (_) => throw StateError('store'))
        .audit(lookbackDays: 2);
    expect([for (final i in broken.skippedNonFood) i.assetId],
        ['a3', 'a5', 'a7', 'a9', 'a10']);
  });

  test("a leftover deducted from YESTERDAY's meal is recognised at the "
      'window edge', () async {
    // The manual flow offers yesterday's meals; a 1-day window starts today.
    library.assets = [asset(2)];
    dao.ledger['h2'] = IngestionStatus.skipped;
    dao.seed(leftoverMeal(7, '2026-07-25', 'h2'));
    final report = await auditor.audit(lookbackDays: 1);
    expect(report.leftoverApplied, 1);
    expect(report.skippedNonFood, isEmpty);
  });

  test('a leftover md5 only reclassifies SKIPPED rows', () async {
    // The manual flow may record a photo that is some meal's own saved
    // photo; that row stays "logged".
    library.assets = [asset(1)];
    dao.ledger['h1'] = IngestionStatus.saved;
    dao.seed(leftoverMeal(7, '2026-07-26', 'h1'));
    final report = await auditor.audit(lookbackDays: 2);
    expect(report.logged, hasLength(1));
    expect(report.leftoverApplied, 0);
  });

  test('unreadable bytes are counted, not crashed on, not "missing"',
      () async {
    library.assets = [
      asset(1),
      FakeAsset('gone', 'IMG_gone.jpg', DateTime(2026, 7, 26, 9), null),
    ];
    dao.ledger['h1'] = IngestionStatus.saved;
    final report = await auditor.audit(lookbackDays: 2);
    expect(report.unreadable, 1);
    expect(report.missing, isEmpty);
    expect(report.fullyCovered, isFalse); // can't promise coverage
  });

  test('a read that throws counts its photo as unreadable, and the photos '
      'after it are still checked', () async {
    // photo_manager replies an error, not null, for an original it cannot
    // hand over. One such photo ended the whole audit: the screen showed
    // only "Check failed: ..." and no report.
    library.assets = [
      asset(1),
      // iOS: an iCloud original the phone cannot fetch now (offline, with
      // Optimize iPhone Storage on).
      _RefusedAsset(
          'icloud',
          PlatformException(
              code: 'PHPhotosErrorDomain (3164)',
              message: 'Network access required')),
      asset(2),
      // iOS: the cached copy went (origin_cache.dart) between the plugin
      // handing over its path and the read.
      _RefusedAsset(
          'pruned',
          const PathNotFoundException('/tmp/.image/x_1.0_o_IMG.HEIC',
              OSError('No such file or directory', 2))),
      asset(3),
      // Android 11+: an unreadable or deleted asset.
      FakeAsset('gone', 'IMG_gone.jpg', DateTime(2026, 7, 26, 9), null,
          throwOnRead: true),
    ];
    dao.ledger['h1'] = IngestionStatus.saved;
    dao.ledger['h2'] = IngestionStatus.saved;
    final seen = <(int, int)>[];
    final report = await auditor.audit(
        lookbackDays: 2, onProgress: (d, t) => seen.add((d, t)));
    expect(report.scanned, 6);
    expect(report.unreadable, 3);
    expect(report.logged.map((i) => i.assetId), ['a1', 'a2']);
    expect(report.missing.single.assetId, 'a3');
    expect(report.fullyCovered, isFalse); // can't promise coverage
    expect(seen.last, (6, 6));
  });

  test('oversize photos get their OWN honest bucket, never "not food"',
      () async {
    library.assets = [
      FakeAsset('big', 'IMG_big.jpg', DateTime(2026, 7, 26, 9),
          Uint8List(maxPhotoBytes + 1)),
    ];
    final report = await auditor.audit(lookbackDays: 2);
    expect(report.missing, isEmpty); // intake refuses them by design (§8)
    expect(report.skippedNonFood, isEmpty,
        reason: 'calling an unanalyzable photo "not food" was a lie');
    expect(report.tooLargeToAnalyze, 1);
    expect(report.fullyCovered, isFalse,
        reason: 'a photo that can never be logged is not "accounted for"');
  });

  test('limited photo access denies the full-coverage claim', () async {
    library.assets = [asset(1)];
    dao.ledger['h1'] = IngestionStatus.saved;
    library.fullAccess = false;
    final report = await auditor.audit(lookbackDays: 2);
    expect(report.limitedAccess, isTrue);
    expect(report.fullyCovered, isFalse,
        reason: 'the audit only saw the granted subset');
  });

  test('a capped window reports truncated and never claims full coverage',
      () async {
    library.assets = List.generate(
        backfillQueryLimit,
        (i) => FakeAsset('t$i', 'IMG_t$i.jpg',
            DateTime(2026, 7, 26, 6, i ~/ 60, i % 60), bytesOf(1)));
    dao.ledger['h1'] = IngestionStatus.saved; // all share bytesOf(1) → h1
    final report = await auditor.audit(lookbackDays: 30);
    expect(report.truncated, isTrue);
    expect(report.fullyCovered, isFalse);
  });

  test('progress runs 0..total inclusive', () async {
    library.assets = [asset(1), asset(2), asset(3)];
    final seen = <(int, int)>[];
    await auditor.audit(
        lookbackDays: 2, onProgress: (d, t) => seen.add((d, t)));
    expect(seen.first, (0, 3));
    expect(seen.last, (3, 3));
  });

  test('loadForProcessing round-trips a missing item as a DELIBERATE photo',
      () async {
    library.assets = [
      asset(6, name: 'IMG_20260726_080600.jpg'),
    ];
    final report = await auditor.audit(lookbackDays: 2);
    final photo =
        await auditor.loadForProcessing(report.missing.single);
    expect(photo, isNotNull);
    expect(photo!.assetId, 'a6');
    expect(photo.deliberate, isTrue); // user-initiated: may reclaim failed
    expect(photo.bytes, bytesOf(6));
    expect(photo.capturedAt, DateTime(2026, 7, 26, 8, 6, 0));
  });

  test('loadForProcessing returns null when the asset vanished', () async {
    library.assets = [asset(6)];
    final report = await auditor.audit(lookbackDays: 2);
    library.assets = []; // deleted from the gallery meanwhile
    expect(await auditor.loadForProcessing(report.missing.single), isNull);
  });

  // Design G3: with 'Meta glasses photos' off (Android's default, owner
  // decision 8), automatic intake lets a glasses photo go before hashing
  // it, with no ledger row on purpose. The audit called it "never
  // scanned", never covered the window, and Log all sent it to the AI as a
  // deliberate photo (review of #72).
  group('Meta glasses photos switched off', () {
    const glassesName = 'photo-1_singular_display_fullPicture.HEIC';
    late bool include;
    late List<DateTime> albumAsks;
    late Set<String> album;

    CoverageAuditor withSwitch(
            {bool Function()? switchOn,
            Future<Set<String>> Function(DateTime since)? albumIds}) =>
        CoverageAuditor(
            library: library,
            dao: dao,
            hasher: testHash,
            clock: () => now,
            includeGlasses: switchOn ?? () => include,
            metaAlbumIds: albumIds);

    setUp(() {
      include = false;
      albumAsks = [];
      album = {};
    });

    Future<Set<String>> albumLookup(DateTime since) async {
      albumAsks.add(since);
      return album;
    }

    test('are kept out, not "never scanned": no Log all, and the window '
        'is covered', () async {
      library.assets = [asset(1, name: glassesName), asset(2)];
      dao.ledger['h2'] = IngestionStatus.saved;
      final report = await withSwitch().audit(lookbackDays: 2);
      expect(report.missing, isEmpty);
      expect(report.glassesOff.single.assetId, 'a1');
      expect(report.glassesOff.single.fileName, glassesName);
      expect(report.fullyCovered, isTrue);
    });

    test('a camera photo with no ledger row is still never scanned',
        () async {
      library.assets = [asset(1, name: glassesName), asset(2)];
      final report = await withSwitch().audit(lookbackDays: 2);
      expect(report.missing.single.assetId, 'a2');
      expect(report.glassesOff.single.assetId, 'a1');
      expect(report.fullyCovered, isFalse);
    });

    test('switched on, a glasses photo with no ledger row is never scanned',
        () async {
      include = true;
      library.assets = [asset(1, name: glassesName)];
      final report = await withSwitch().audit(lookbackDays: 2);
      expect(report.missing.single.assetId, 'a1');
      expect(report.glassesOff, isEmpty);
    });

    test('read live, at each photo, as the pipeline reads it', () async {
      library.assets = [
        asset(1, name: glassesName),
        asset(2, name: 'photo-2_singular_display_fullPicture.HEIC'),
      ];
      var asked = 0;
      final report = await withSwitch(switchOn: () => ++asked > 1)
          .audit(lookbackDays: 2);
      expect(report.glassesOff.map((i) => i.assetId), ['a1']);
      expect(report.missing.map((i) => i.assetId), ['a2']);
    });

    test('no switch (tests), or one that throws: included, as in the '
        'pipeline', () async {
      library.assets = [asset(1, name: glassesName)];
      expect((await auditor.audit(lookbackDays: 2)).missing, hasLength(1));
      final thrown = await withSwitch(switchOn: () => throw StateError('x'))
          .audit(lookbackDays: 2);
      expect(thrown.missing, hasLength(1));
      expect(thrown.glassesOff, isEmpty);
    });

    test('a glasses photo the ledger or a meal accounts for is counted as '
        'before', () async {
      library.assets = [
        asset(1, name: glassesName), // logged while the switch was on
        asset(2, name: 'photo-2_singular_display_fullPicture.HEIC'),
        asset(3, name: 'photo-3_singular_display_fullPicture.HEIC'),
      ];
      dao.ledger['h1'] = IngestionStatus.saved;
      dao.ledger['h2'] = IngestionStatus.failed; // picked, and it failed
      dao.seed(namesAsset(9, '2026-07-26', 'a3')); // edited after logging
      final report = await withSwitch().audit(lookbackDays: 2);
      expect(report.logged.map((i) => i.assetId), unorderedEquals(['a1', 'a3']));
      expect(report.failed.single.assetId, 'a2');
      expect(report.glassesOff, isEmpty);
      expect(report.missing, isEmpty);
    });

    test('a photo only the Meta album marks counts too, the album asked '
        'once per audit and only when needed', () async {
      library.assets = [asset(1), asset(2), asset(3)];
      album = {'a1', 'a3'};
      dao.ledger['h3'] = IngestionStatus.saved;
      final report =
          await withSwitch(albumIds: albumLookup).audit(lookbackDays: 2);
      expect(report.glassesOff.map((i) => i.assetId), ['a1']);
      expect(report.missing.map((i) => i.assetId), ['a2']);
      // The window of 2 days starts at midnight on the 25th.
      expect(albumAsks, [DateTime(2026, 7, 24, 23, 59)],
          reason: 'once, from a minute before the window');

      albumAsks.clear();
      include = true;
      await withSwitch(albumIds: albumLookup).audit(lookbackDays: 2);
      expect(albumAsks, isEmpty, reason: 'not while the switch is on');
      include = false;
      dao.ledger['h1'] = IngestionStatus.saved;
      dao.ledger['h2'] = IngestionStatus.saved;
      await withSwitch(albumIds: albumLookup).audit(lookbackDays: 2);
      expect(albumAsks, isEmpty, reason: 'nothing needed it');
    });

    test('an album lookup that fails counts no photo as in the album',
        () async {
      library.assets = [asset(1)];
      final report = await withSwitch(
              albumIds: (_) async => throw StateError('channel gone'))
          .audit(lookbackDays: 2);
      expect(report.missing.single.assetId, 'a1');
      expect(report.glassesOff, isEmpty);
    });
  });
}
