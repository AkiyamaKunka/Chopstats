// The near-copy rule's store (core/near_copy.dart NearCopyStore) against
// REAL SQLite: the rows, the states read from the ledger beside them, the
// deciding transaction, Edit meal's list, and the schema upgrade from what
// 1.6.0 and 1.8.0 phones have.
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/near_copy.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/data/meals_logic.dart'
    show kExportFormat, localChatId;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fake_meals_dao.dart' show BaseFakeDao;
import '../support/shipped_schemas.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  var now = DateTime(2026, 11, 30, 12, 0);
  late Database db;
  late SqfliteMealsDao dao;
  final taken = DateTime(2026, 11, 30, 11, 58);

  setUp(() async {
    now = DateTime(2026, 11, 30, 12, 0);
    db = await openAppDatabase(path: inMemoryDatabasePath);
    dao = SqfliteMealsDao(db, clock: () => now);
  });
  tearDown(() async => db.close());

  /// [hash] reserved by an automatic run, its stamp.
  Future<String> reserve(String hash) async {
    final r = await dao.reservePhotoHash(hash, source: MealSource.appWatch);
    expect(r.kind, PhotoReservation.reserved);
    return r.stamp!;
  }

  /// [hash]'s claim at [at], as the pipeline makes it: every neighbour
  /// the window holds now compared, none of them alike.
  Future<NearCopyDecision> claimUnlike(String hash, DateTime at, String stamp,
      {String? asset}) async {
    return dao.claimNearCopy(NearCopyClaim(
        imageHash: hash,
        assetId: asset ?? 'asset-$hash',
        takenAt: at,
        ownerStamp: stamp,
        looksNear: {
          for (final n in await dao.nearCopyNeighbours(hash, at))
            n.imageHash: false,
        }));
  }

  /// [hash] reserved, claimed (sent) and logged as a meal; its meal id.
  Future<int> logged(String hash, DateTime at, {String? asset}) async {
    final stamp = await reserve(hash);
    expect((await claimUnlike(hash, at, stamp, asset: asset)).action,
        NearCopyAction.send);
    return dao.saveMeal(
        Meal(
            id: 0,
            date: '2026-11-30',
            time: '11:58 AM',
            timestamp: now.toIso8601String(),
            source: MealSource.appWatch,
            imageHash: hash,
            fileId: asset ?? 'asset-$hash',
            analysis: const {'is_food': true, 'total_calories': 600}),
        markStatus: IngestionStatus.saved,
        ownerStamp: stamp);
  }

  test('a claim writes the photo\'s row; its neighbours read it with the '
      'ledger\'s verdict and the meal it stands for', () async {
    final meal = await logged('aaa1', taken);
    final ns = await dao.nearCopyNeighbours(
        'bbb2', taken.add(const Duration(seconds: 20)));
    expect(ns, hasLength(1));
    expect(ns.single.imageHash, 'aaa1');
    expect(ns.single.assetId, 'asset-aaa1');
    expect(ns.single.takenAt, taken);
    expect(ns.single.state, NearCopyState.decided);
    expect(ns.single.mealId, meal);
    // Never itself.
    expect(await dao.nearCopyNeighbours('aaa1', taken), isEmpty);
  });

  test('the window is 3 minutes either side of when the photo was taken, '
      'nearest first', () async {
    await logged('m1', taken);
    await logged('m2', taken.add(const Duration(minutes: 2)));
    await logged('m3', taken.add(const Duration(minutes: 3, seconds: 1)));
    // m3 is 3 minutes and 1 second away: out; exactly 3 minutes is in.
    final ns = await dao.nearCopyNeighbours('new', taken);
    expect([for (final n in ns) n.imageHash], ['m1', 'm2']);
    final edge = await dao.nearCopyNeighbours(
        'new', taken.subtract(const Duration(minutes: 3)));
    expect([for (final n in edge) n.imageHash], ['m1']);
  });

  test('states: being analyzed, let go, failed, not food', () async {
    final s1 = await reserve('inflight');
    await claimUnlike('inflight', taken, s1);
    final s2 = await reserve('released');
    await claimUnlike('released', taken, s2);
    await dao.releasePhotoHash('released', ownerStamp: s2);
    final s3 = await reserve('failed');
    await claimUnlike('failed', taken, s3);
    await dao.markPhotoHash('failed', IngestionStatus.failed, ownerStamp: s3);
    final s4 = await reserve('notfood');
    await claimUnlike('notfood', taken, s4);
    await dao.markPhotoHash('notfood', IngestionStatus.skipped,
        ownerStamp: s4);
    Future<Map<String, NearCopyState>> read() async => {
          for (final n in await dao.nearCopyNeighbours('x', taken))
            n.imageHash: n.state,
        };
    expect(await read(), {
      'inflight': NearCopyState.pending,
      'released': NearCopyState.pending,
      'failed': NearCopyState.free,
      'notfood': NearCopyState.decided,
    });
    // 31 minutes on: the analysis that never settled is somebody's
    // abandoned run, and the let-go photo's wait has run out.
    now = now.add(const Duration(minutes: 31));
    expect(await read(), {
      'inflight': NearCopyState.free,
      'released': NearCopyState.free,
      'failed': NearCopyState.free,
      'notfood': NearCopyState.decided,
    });
  });

  test('a near-copy claim for a photo an import logged meanwhile names '
      'that meal, as the import does (h1213 r3db-1 review)', () async {
    final original = await logged('orig', taken);
    final stamp = await reserve('copy');
    // The other phone logged this shot; its file lands while it is held.
    final summary = await dao.importJson(jsonEncode({
      'format': kExportFormat,
      'version': 1,
      'tables': {
        'meals': [
          {
            'chat_id': localChatId,
            'date': '2026-11-30',
            'time': '11:59 AM',
            'timestamp': '2026-11-30T11:59:30.000',
            'source': MealSource.appWatch,
            'image_hash': 'copy',
            'file_id': 'asset-copy',
            'analysis': '{"is_food":true,"total_calories":580}',
            'corrected': 0,
          }
        ],
      },
    }));
    expect(summary.added['meals'], 1);
    final d = await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'copy',
        assetId: 'asset-copy',
        takenAt: taken.add(const Duration(seconds: 60)),
        ownerStamp: stamp,
        looksNear: const {'orig': true}));
    expect(d.action, NearCopyAction.copy);
    final own = (await db.query('meals',
            where: 'image_hash = ?', whereArgs: ['copy']))
        .single['id'];
    final status = await dao.photoStatus('copy');
    expect(status?.status, IngestionStatus.saved,
        reason: 'its own meal is on Today');
    expect(status?.mealId, own);
    expect(await dao.nearCopiesOfMeal(original), isEmpty,
        reason: 'Edit meal of the first shot does not list a photo that '
            'is a meal of its own');
  });

  test('a near-copy: its row names the photo it copies, and its ledger '
      'row is skipped, in the same transaction', () async {
    final meal = await logged('orig', taken);
    final stamp = await reserve('copy');
    final d = await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'copy',
        assetId: 'asset-copy',
        takenAt: taken.add(const Duration(seconds: 60)),
        ownerStamp: stamp,
        looksNear: const {'orig': true}));
    expect(d.action, NearCopyAction.copy);
    expect(d.of, 'orig');
    expect(d.mealId, meal);
    expect((await dao.photoStatus('copy'))?.status, IngestionStatus.skipped);
    final row = (await db.query('near_copy_photos',
            where: 'image_hash = ?', whereArgs: ['copy']))
        .single;
    expect(row['copy_of'], 'orig');
    // The meal is not kept: it is read from the original's ledger row.
    expect(row.containsKey('meal_id'), isFalse);
    expect(row['claimed_ms'], now.millisecondsSinceEpoch);
    // No engine checks it again: the automatic reservation is refused.
    expect(
        (await dao.reservePhotoHash('copy', source: MealSource.appWatch))
            .kind,
        PhotoReservation.claimed);
    // A near-copy of the near-copy, beyond the first photo's window but
    // inside the near-copy's, stands for the same meal, and names the
    // first photo: no chain to follow (review, 2026-11-30).
    final s3 = await reserve('copy2');
    final at2 = taken.add(const Duration(minutes: 3, seconds: 30));
    expect([for (final n in await dao.nearCopyNeighbours('copy2', at2))
      n.imageHash], ['copy']);
    final d2 = await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'copy2',
        assetId: 'asset-copy2',
        takenAt: at2,
        ownerStamp: s3,
        looksNear: const {'copy': true}));
    expect(d2.action, NearCopyAction.copy);
    expect(d2.of, 'orig');
    expect(d2.mealId, meal);
    expect(
        (await db.query('near_copy_photos',
                where: 'image_hash = ?', whereArgs: ['copy2']))
            .single['copy_of'],
        'orig');
    expect([for (final p in await dao.nearCopiesOfMeal(meal)) p.imageHash],
        ['copy', 'copy2']);
  });

  test('a lost reservation writes nothing: no row, the ledger as it was',
      () async {
    await logged('orig', taken);
    await reserve('copy');
    await expectLater(
        dao.claimNearCopy(NearCopyClaim(
            imageHash: 'copy',
            assetId: 'c',
            takenAt: taken,
            ownerStamp: 'not-the-stamp',
            looksNear: const {'orig': true})),
        throwsA(isA<ReservationLost>()));
    expect(
        await db.query('near_copy_photos',
            where: 'image_hash = ?', whereArgs: ['copy']),
        isEmpty);
    expect(
        (await dao.photoStatus('copy'))?.status, IngestionStatus.processing);
  });

  test('a wait writes nothing (the caller releases the photo)', () async {
    final s1 = await reserve('first');
    await claimUnlike('first', taken, s1);
    final s2 = await reserve('second');
    final d = await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'second',
        assetId: 's',
        takenAt: taken,
        ownerStamp: s2,
        looksNear: const {'first': true}));
    expect(d.action, NearCopyAction.wait);
    expect(d.of, 'first');
    expect(
        await db.query('near_copy_photos',
            where: 'image_hash = ?', whereArgs: ['second']),
        isEmpty);
    expect((await dao.photoStatus('second'))?.status,
        IngestionStatus.processing);
  });

  test('which library photos have a verdict: one being analyzed, one let go '
      'and one never claimed have none', () async {
    await logged('meal', taken);
    for (final (hash, status) in const [
      ('notfood', IngestionStatus.skipped),
      ('failed', IngestionStatus.failed),
      ('deleted', IngestionStatus.deleted),
    ]) {
      final stamp = await reserve(hash);
      await claimUnlike(hash, taken, stamp);
      await dao.markPhotoHash(hash, status);
    }
    await claimUnlike('inflight', taken, await reserve('inflight'));
    final released = await reserve('released');
    await claimUnlike('released', taken, released);
    await dao.releasePhotoHash('released', ownerStamp: released);
    expect(
        await dao.settledAssetIds([
          for (final hash in const [
            'meal',
            'notfood',
            'failed',
            'deleted',
            'inflight',
            'released',
            'new',
          ])
            'asset-$hash',
          for (var i = 0; i < 1200; i++) 'other$i',
        ]),
        {'asset-meal', 'asset-notfood', 'asset-failed', 'asset-deleted'});
    expect(await dao.settledAssetIds(const []), isEmpty);
  });

  // One scan after the other asks about the first shot and gets no answer.
  test('a photo that is never answered holds its near-copy back for 30 '
      'minutes from its first try, not from each', () async {
    Future<void> firstTriedAgain() async {
      final stamp = await reserve('first');
      expect((await claimUnlike('first', taken, stamp)).action,
          NearCopyAction.send);
      await dao.releasePhotoHash('first', ownerStamp: stamp);
    }

    Future<NearCopyDecision> offered(String hash, String other) async {
      final stamp = await reserve(hash);
      final d = await dao.claimNearCopy(NearCopyClaim(
          imageHash: hash,
          assetId: 'asset-$hash',
          takenAt: taken,
          ownerStamp: stamp,
          looksNear: {other: true}));
      if (d.action == NearCopyAction.wait) {
        await dao.releasePhotoHash(hash, ownerStamp: stamp);
      }
      return d;
    }

    await firstTriedAgain();
    now = now.add(const Duration(minutes: 20));
    await firstTriedAgain();
    expect((await offered('second', 'first')).action, NearCopyAction.wait);
    now = now.add(const Duration(minutes: 11));
    await firstTriedAgain();
    expect((await offered('second', 'first')).action, NearCopyAction.send);

    // While the second is being analyzed the first waits for it, and is its
    // near-copy once it has a verdict: one meal.
    expect((await offered('first', 'second')).action, NearCopyAction.wait);
    await dao.markPhotoHash('second', IngestionStatus.saved);
    expect(await offered('first', 'second'),
        (action: NearCopyAction.copy, of: 'second', mealId: null));
  });

  test('two engines that compared against an empty window: the second '
      'claim finds the first one\'s row and waits', () async {
    // Both read the window before either claimed (nothing to compare);
    // the transaction reads it again.
    final s1 = await reserve('engine1');
    final s2 = await reserve('engine2');
    final d1 = await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'engine1', assetId: 'e1', takenAt: taken, ownerStamp: s1));
    final d2 = await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'engine2',
        assetId: 'e2',
        takenAt: taken.add(const Duration(seconds: 3)),
        ownerStamp: s2));
    expect(d1.action, NearCopyAction.send);
    expect(d2.action, NearCopyAction.wait);
    expect(d2.of, 'engine1');
  });

  test('a deliberate claim is always sent, and only gets its row', () async {
    await logged('orig', taken);
    final r = await dao.reservePhotoHash('picked',
        source: MealSource.appPhoto, reclaimDeliberate: true);
    final d = await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'picked',
        assetId: 'p',
        takenAt: taken,
        ownerStamp: r.stamp,
        looksNear: const {'orig': true},
        deliberate: true));
    expect(d, nearCopySend);
    final row = (await db.query('near_copy_photos',
            where: 'image_hash = ?', whereArgs: ['picked']))
        .single;
    expect(row['copy_of'], isNull);
  });

  test('rows of photos taken more than 45 days ago go at each launch, with '
      'no claim at all (Skip near-copy photos or Watch Camera Roll off)',
      () async {
    // Review, 2026-11-30: only a claim deleted them, so with the switch off
    // a row stayed for ever, and the policy says 45 days.
    final old = taken.subtract(const Duration(days: 46));
    for (final (hash, at) in [
      ('old', old),
      ('kept', taken.subtract(const Duration(days: 44))),
    ]) {
      await db.insert('near_copy_photos', {
        'chat_id': localChatId,
        'image_hash': hash,
        'asset_id': 'a-$hash',
        'taken_ms': at.millisecondsSinceEpoch,
        'claimed_ms': at.millisecondsSinceEpoch,
      });
    }
    await dao.reclaimStaleProcessing();
    expect(
        [
          for (final r in await db.query('near_copy_photos')) r['image_hash'],
        ],
        ['kept']);
  });

  test('rows of photos taken more than 45 days ago go at the next claim',
      () async {
    final old = taken.subtract(const Duration(days: 46));
    await db.insert('near_copy_photos', {
      'chat_id': localChatId,
      'image_hash': 'old',
      'asset_id': 'o',
      'taken_ms': old.millisecondsSinceEpoch,
      'claimed_ms': old.millisecondsSinceEpoch,
    });
    await db.insert('near_copy_photos', {
      'chat_id': localChatId,
      'image_hash': 'kept',
      'asset_id': 'k',
      'taken_ms': taken.subtract(const Duration(days: 44)).millisecondsSinceEpoch,
      'claimed_ms': old.millisecondsSinceEpoch,
    });
    await logged('new', taken);
    final hashes = [
      for (final r in await db.query('near_copy_photos', orderBy: 'image_hash'))
        r['image_hash'],
    ];
    expect(hashes, ['kept', 'new']);
  });

  test('Edit meal\'s list: the meal\'s near-copies while they still are, '
      'oldest first', () async {
    final meal = await logged('orig', taken);
    for (final (hash, s) in [('c2', 40), ('c1', 20)]) {
      final stamp = await reserve(hash);
      await dao.claimNearCopy(NearCopyClaim(
          imageHash: hash,
          assetId: 'asset-$hash',
          takenAt: taken.add(Duration(seconds: s)),
          ownerStamp: stamp,
          looksNear: const {'orig': true}));
    }
    var list = await dao.nearCopiesOfMeal(meal);
    expect([for (final p in list) p.imageHash], ['c1', 'c2']);
    expect(list.first.assetId, 'asset-c1');
    expect(list.first.takenAt, taken.add(const Duration(seconds: 20)));
    // Logged as a separate meal (a deliberate add reclaims the 'skipped'
    // row and saves): no longer a near-copy of this meal.
    final r = await dao.reservePhotoHash('c1',
        source: MealSource.appPhoto, reclaimDeliberate: true);
    expect(r.kind, PhotoReservation.reserved);
    await dao.saveMeal(
        Meal(
            id: 0,
            date: '2026-11-30',
            time: '11:58 AM',
            timestamp: now.toIso8601String(),
            source: MealSource.appPhoto,
            imageHash: 'c1',
            fileId: 'asset-c1',
            analysis: const {'is_food': true}),
        markStatus: IngestionStatus.saved,
        ownerStamp: r.stamp);
    list = await dao.nearCopiesOfMeal(meal);
    expect([for (final p in list) p.imageHash], ['c2']);
    expect(await dao.nearCopiesOfMeal(meal + 100), isEmpty);
  });

  test('Photo Coverage\'s read: the photo a near-copy copies, while it is '
      'one, whatever became of that photo', () async {
    final meal = await logged('orig', taken);
    final stamp = await reserve('copy');
    await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'copy',
        assetId: 'c',
        takenAt: taken.add(const Duration(seconds: 9)),
        ownerStamp: stamp,
        looksNear: const {'orig': true}));
    expect(await dao.nearCopyOriginalOf('copy'), 'orig');
    expect(await dao.nearCopyOriginalOf('orig'), isNull,
        reason: 'no near-copy');
    expect(await dao.nearCopyOriginalOf('unknown'), isNull);
    // The meal deleted: Coverage counts the copy as deleted, as it counts
    // the original, not as "not food".
    await dao.deleteMeal(meal);
    expect(await dao.nearCopyOriginalOf('copy'), 'orig');
    // Logged as a separate meal: no near-copy any more.
    final r = await dao.reservePhotoHash('copy',
        source: MealSource.appPhoto, reclaimDeliberate: true);
    expect(r.kind, PhotoReservation.reserved);
    expect(await dao.nearCopyOriginalOf('copy'), isNull);
  });

  // One plate shot twice, on two phones that share a photo library: this
  // phone logged the first shot and set the second aside as its near-copy,
  // and the other phone logged the second. Its file (an export, an iCloud
  // restore or a Combine) must not add the plate again.
  group('an import and the other shot of a plate logged here', () {
    late int meal;

    /// The other phone's file: the meals it logged, one per photo, in this
    /// order; its scan's, or for a photo in [picked] the user's own (picked
    /// by hand, or Log as a separate meal), corrected to 350 kcal.
    String fileOf(List<String> hashes, {Set<String> picked = const {}}) =>
        jsonEncode({
          'format': kExportFormat,
          'version': 1,
          'tables': {
            'meals': [
              for (final hash in hashes)
                {
                  'chat_id': localChatId,
                  'date': '2026-11-30',
                  'time': '11:59 AM',
                  'timestamp': '2026-11-30T11:59:30.000',
                  'source': picked.contains(hash)
                      ? MealSource.appPhoto
                      : MealSource.appWatch,
                  'image_hash': hash,
                  'file_id': 'their-$hash',
                  'analysis': picked.contains(hash)
                      ? '{"is_food":true,"total_calories":350}'
                      : '{"is_food":true,"total_calories":580}',
                  'corrected': picked.contains(hash) ? 1 : 0,
                },
            ],
            'photo_ingestions': [
              for (final hash in hashes)
                {
                  'chat_id': localChatId,
                  'image_hash': hash,
                  'first_seen_at': '2026-11-30T11:59:20.000',
                  'last_seen_at': '2026-11-30T11:59:30.000',
                  'source': picked.contains(hash)
                      ? MealSource.appPhoto
                      : MealSource.appWatch,
                  'status': 'saved',
                },
            ],
          },
        });

    /// The day's meals: photo → kcal.
    Future<Map<String, Object?>> plates() async => {
          for (final m in await dao.mealsBetween('2026-11-30', '2026-11-30'))
            m.imageHash: m.analysis['total_calories'],
        };

    Future<List<Object?>> photosOfMeals() async => [
          for (final r in await db.query('meals', orderBy: 'id'))
            r['image_hash'],
        ];

    Future<void> setAside(String hash, {required String as}) async {
      final stamp = await reserve(hash);
      final d = await dao.claimNearCopy(NearCopyClaim(
          imageHash: hash,
          assetId: 'asset-$hash',
          takenAt: taken.add(const Duration(seconds: 9)),
          ownerStamp: stamp,
          looksNear: {as: true}));
      expect(d.action, NearCopyAction.copy);
    }

    setUp(() async {
      meal = await logged('orig', taken);
      await setAside('copy', as: 'orig');
    });

    test('its meal is left out, and counted with the rows already here',
        () async {
      for (var time = 1; time <= 2; time++) {
        // Its own scan logged both shots (the rule off there, or a
        // version before it): the second is the same plate here.
        final s = await dao.importJson(fileOf(['orig', 'copy', 'elsewhere']));
        expect(await photosOfMeals(), ['orig', 'elsewhere']);
        expect(s.added['meals'], time == 1 ? 1 : 0);
        expect(s.skipped['meals'], time == 1 ? 2 : 3);
        // Not a meal the user deleted, which has a line of its own.
        expect(s.mealsSkippedDeleted, 0);
      }
      // Still the near-copy it was: Edit meal lists it.
      expect((await dao.photoStatus('copy'))?.status, IngestionStatus.skipped);
      expect([for (final p in await dao.nearCopiesOfMeal(meal)) p.imageHash],
          ['copy']);
      expect((await dao.photoStatus('elsewhere'))?.status,
          IngestionStatus.saved);
    });

    test('its picture has no meal to go on', () async {
      await dao.importJson(fileOf(['copy']));
      final s = await dao.importJson(jsonEncode({
        'format': kExportFormat,
        'version': 2,
        'tables': {
          'meal_thumbs': [
            {
              'chat_id': localChatId,
              'image_hash': 'copy',
              'jpeg_b64': base64Encode([0xFF, 0xD8, 0xFF, 0xE0, 1, 2]),
            },
          ],
        },
      }));
      expect(s.thumbsAdded, 0);
      expect(await db.query('meal_thumbs'), isEmpty);
    });

    test('with the meal here deleted, the plate is not logged here: the '
        'file\'s meal comes in', () async {
      await dao.deleteMeal(meal);
      final s = await dao.importJson(fileOf(['copy']));
      expect(s.added['meals'], 1);
      expect(await photosOfMeals(), ['copy']);
      expect((await dao.photoStatus('copy'))?.status, IngestionStatus.saved);
      // The deleted photo itself stays deleted, with the other shot in.
      final again = await dao.importJson(fileOf(['orig']));
      expect(again.mealsSkippedDeleted, 1);
      expect(await photosOfMeals(), ['copy']);
    });

    // A second helping on the same plate, photographed from the same spot,
    // is set aside there too, and logged with Log as a separate meal. The
    // file has a meal of each photo: left out, the helping was gone with
    // its corrected numbers, and nothing said so.
    for (final order in const [
      ['orig', 'copy'],
      ['copy', 'orig'],
    ]) {
      test('a meal the user logged there on purpose beside the plate\'s own '
          'comes in (${order.join(' before ')} in the file)', () async {
        final s = await dao.importJson(fileOf(order, picked: {'copy'}));
        expect(await plates(), {'orig': 600, 'copy': 350});
        expect(s.added['meals'], 1);
        // A meal of its own now, no similar photo of the other one.
        expect((await dao.photoStatus('copy'))?.status, IngestionStatus.saved);
        expect(await dao.nearCopiesOfMeal(meal), isEmpty);
        expect(
            (await dao.importJson(fileOf(order, picked: {'copy'})))
                .added['meals'],
            0);
        expect(await plates(), {'orig': 600, 'copy': 350});
      });
    }

    // Neither phone's first shot need be the other's: of the plate's meals
    // in the file, one is the meal here.
    for (final order in const [
      ['copy', 'copy2'],
      ['copy2', 'copy'],
    ]) {
      test('the other phone\'s own first shot is the plate, and the helping '
          'logged there on purpose comes in (${order.join(' before ')} in '
          'the file)', () async {
        await setAside('copy2', as: 'orig');
        for (var time = 1; time <= 2; time++) {
          final s = await dao.importJson(fileOf(order, picked: {'copy2'}));
          expect(await plates(), {'orig': 600, 'copy2': 350});
          expect(s.added['meals'], time == 1 ? 1 : 0);
        }
      });
    }

    // The second file has its row twice, as two exports joined by hand do.
    for (final shots in const [
      ['copy'],
      ['copy', 'copy'],
    ]) {
      test('the only shot of the plate the user picked there is the plate '
          '(${shots.length} in the file)', () async {
        final s = await dao.importJson(fileOf(shots, picked: {'copy'}));
        // With the number the user gave it there, over the estimate here.
        expect(await plates(), {'orig': 350});
        expect(s.mealsCorrected, 1);
        expect(s.added['meals'], 0);
        expect(s.skipped['meals'], shots.length);
      });
    }

    test('of two picked there, neither the shot logged here, one is the '
        'plate', () async {
      await setAside('copy2', as: 'orig');
      for (var time = 1; time <= 2; time++) {
        final s = await dao.importJson(
            fileOf(['copy', 'copy2'], picked: {'copy', 'copy2'}));
        expect(await plates(), {'orig': 350, 'copy2': 350});
        expect(s.added['meals'], time == 1 ? 1 : 0);
      }
    });

    group('of a photo that is no meal here (found not food)', () {
      setUp(() async {
        final stamp = await reserve('notfood');
        await claimUnlike(
            'notfood', taken.add(const Duration(hours: 1)), stamp);
        await dao.markPhotoHash('notfood', IngestionStatus.skipped,
            ownerStamp: stamp);
        final s2 = await reserve('notfood2');
        expect(
            (await dao.claimNearCopy(NearCopyClaim(
                    imageHash: 'notfood2',
                    assetId: 'asset-notfood2',
                    takenAt: taken.add(const Duration(hours: 1, seconds: 5)),
                    ownerStamp: s2,
                    looksNear: const {'notfood': true})))
                .action,
            NearCopyAction.copy);
      });

      test('the file\'s meal comes in', () async {
        final s = await dao.importJson(fileOf(['notfood2']));
        expect(s.added['meals'], 1);
        expect(await photosOfMeals(), ['orig', 'notfood2']);
      });

      // What is logged here is what was before the import: the first
      // shot's meal came in, and then refused the second's.
      for (final order in const [
        ['notfood', 'notfood2'],
        ['notfood2', 'notfood'],
      ]) {
        test('both the file\'s meals come in (${order.join(' before ')})',
            () async {
          final s = await dao.importJson(fileOf(order, picked: {'notfood2'}));
          expect(s.added['meals'], 2);
          expect(await plates(),
              {'orig': 600, 'notfood': 580, 'notfood2': 350});
        });
      }
    });

    test('one logged here as a separate meal is a meal like any other',
        () async {
      final r = await dao.reservePhotoHash('copy',
          source: MealSource.appPhoto, reclaimDeliberate: true);
      final own = await dao.saveMeal(
          Meal(
              id: 0,
              date: '2026-11-30',
              time: '11:58 AM',
              timestamp: now.toIso8601String(),
              source: MealSource.appPhoto,
              imageHash: 'copy',
              fileId: 'asset-copy',
              analysis: const {'is_food': true}),
          markStatus: IngestionStatus.saved,
          ownerStamp: r.stamp);
      final here = await dao.importJson(fileOf(['copy']));
      expect(here.skipped['meals'], 1);
      expect(await photosOfMeals(), ['orig', 'copy']);
      // Deleted here, it is refused as deleted, and said so.
      await dao.deleteMeal(own);
      final gone = await dao.importJson(fileOf(['copy']));
      expect(gone.mealsSkippedDeleted, 1);
      expect(await photosOfMeals(), ['orig']);
    });
  });

  test('a near-copy follows its original\'s meal: deleted and logged again, '
      'the meal has a new id, and Edit meal lists the copy under it', () async {
    // Review, 2026-11-30: the meal id was kept at the decision, so Edit
    // meal lost the copy and Photo Coverage called it "not food", where
    // Analyze again logged the meal a second time.
    final first = await logged('orig', taken);
    final stamp = await reserve('copy');
    await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'copy',
        assetId: 'asset-copy',
        takenAt: taken.add(const Duration(seconds: 9)),
        ownerStamp: stamp,
        looksNear: const {'orig': true}));
    expect([for (final p in await dao.nearCopiesOfMeal(first)) p.imageHash],
        ['copy']);
    await dao.deleteMeal(first);
    expect(await dao.nearCopiesOfMeal(first), isEmpty);
    expect(
        (await dao.nearCopyNeighbours(
                'new', taken.add(const Duration(seconds: 30))))
            .firstWhere((n) => n.imageHash == 'copy')
            .mealId,
        isNull,
        reason: 'its original is no meal now');
    // The user picks the first shot again: a new meal.
    final r = await dao.reservePhotoHash('orig',
        source: MealSource.appPhoto, reclaimDeliberate: true);
    final again = await dao.saveMeal(
        Meal(
            id: 0,
            date: '2026-11-30',
            time: '11:58 AM',
            timestamp: now.toIso8601String(),
            source: MealSource.appPhoto,
            imageHash: 'orig',
            fileId: 'asset-orig',
            analysis: const {'is_food': true}),
        markStatus: IngestionStatus.saved,
        ownerStamp: r.stamp);
    expect(again, isNot(first));
    expect([for (final p in await dao.nearCopiesOfMeal(again)) p.imageHash],
        ['copy']);
    expect(
        (await dao.nearCopyNeighbours(
                'new', taken.add(const Duration(seconds: 30))))
            .firstWhere((n) => n.imageHash == 'copy')
            .mealId,
        again);
  });

  test('Edit meal\'s list: one entry per library photo (a near-copy edited '
      'in Photos has two md5s), none once it was logged as a separate meal',
      () async {
    final meal = await logged('orig', taken);
    Future<void> copy(String hash, String asset) async {
      final stamp = await reserve(hash);
      expect(
          (await dao.claimNearCopy(NearCopyClaim(
                  imageHash: hash,
                  assetId: asset,
                  takenAt: taken.add(const Duration(seconds: 20)),
                  ownerStamp: stamp,
                  looksNear: const {'orig': true})))
              .action,
          NearCopyAction.copy);
    }

    await copy('p2', 'asset-p2');
    // Edited in Photos: the same library photo, new bytes.
    await copy('p2-edited', 'asset-p2');
    final list = await dao.nearCopiesOfMeal(meal);
    expect([for (final p in list) p.assetId], ['asset-p2']);
    // Log as a separate meal reads the photo as it is now (the edit): its
    // deliberate claim rewrites that row as no near-copy, and the photo
    // leaves the list under both md5s.
    final r = await dao.reservePhotoHash('p2-edited',
        source: MealSource.appPhoto, reclaimDeliberate: true);
    await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'p2-edited',
        assetId: 'asset-p2',
        takenAt: taken.add(const Duration(seconds: 20)),
        ownerStamp: r.stamp,
        deliberate: true));
    expect(await dao.nearCopiesOfMeal(meal), isEmpty);
  });

  group('a photo is never a near-copy of itself', () {
    // Bug hunt, 2026-12-12 (photo-1): the first shot lost its ledger row
    // (a deliberate re-add whose send failed, or one the app was killed
    // in), the next scan offered it, its own near-copy looked like it and
    // read as a verdict, and the transaction recorded it as a near-copy of
    // ITSELF: its ledger row 'skipped', never sent, never logged.
    for (final how in ['let go after its send failed', 'swept at launch']) {
      test('the first shot, its meal deleted, picked again and $how: the '
          'scan sends it, and its near-copy follows its new meal', () async {
        final meal = await logged('orig', taken);
        final s = await reserve('copy');
        expect(
            (await dao.claimNearCopy(NearCopyClaim(
                    imageHash: 'copy',
                    assetId: 'asset-copy',
                    takenAt: taken.add(const Duration(seconds: 5)),
                    ownerStamp: s,
                    looksNear: const {'orig': true})))
                .of,
            'orig');
        await dao.deleteMeal(meal);
        now = now.add(const Duration(minutes: 1));
        final picked = await dao.reservePhotoHash('orig',
            source: MealSource.appPhoto, reclaimDeliberate: true);
        expect(picked.kind, PhotoReservation.reserved);
        expect(
            await dao.claimNearCopy(NearCopyClaim(
                imageHash: 'orig',
                assetId: 'asset-orig',
                takenAt: taken,
                ownerStamp: picked.stamp,
                deliberate: true)),
            nearCopySend);
        if (how.startsWith('let go')) {
          await dao.releasePhotoHash('orig', ownerStamp: picked.stamp);
        } else {
          await dao.reclaimStaleProcessing();
        }
        expect(await dao.photoStatus('orig'), isNull);
        // The next session's scan offers it as an automatic photo: its
        // only neighbour is its own near-copy, which of course looks like
        // it.
        now = now.add(const Duration(minutes: 40));
        final stamp = await reserve('orig');
        final d = await dao.claimNearCopy(NearCopyClaim(
            imageHash: 'orig',
            assetId: 'asset-orig',
            takenAt: taken,
            ownerStamp: stamp,
            looksNear: const {'copy': true}));
        expect(d, nearCopySend);
        expect(
            (await db.query('near_copy_photos',
                    where: 'image_hash = ?', whereArgs: ['orig']))
                .single['copy_of'],
            isNull);
        expect(await dao.nearCopyOriginalOf('orig'), isNull);
        expect(
            (await dao.photoStatus('orig'))?.status, IngestionStatus.processing,
            reason: 'still its reservation: the pipeline sends it');
        // Logged: its near-copy is that meal's similar photo again.
        final again = await dao.saveMeal(
            Meal(
                id: 0,
                date: '2026-11-30',
                time: '11:58 AM',
                timestamp: now.toIso8601String(),
                source: MealSource.appWatch,
                imageHash: 'orig',
                fileId: 'asset-orig',
                analysis: const {'is_food': true}),
            markStatus: IngestionStatus.saved,
            ownerStamp: stamp);
        expect([for (final p in await dao.nearCopiesOfMeal(again)) p.imageHash],
            ['copy']);
      });
    }
  });

  test('a near-copy stands for the photo it copies: it holds another photo '
      'as that photo would, never with a verdict that photo no longer has',
      () async {
    // Bug hunt, 2026-12-12 (photo-1): a near-copy read as a verdict from
    // its own 'skipped' row, so while the photo it copies was being
    // analyzed again, or had been let go for a retry, a third shot became
    // a near-copy of a photo with no verdict: never sent, never logged.
    final meal = await logged('orig', taken);
    final s = await reserve('copy');
    await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'copy',
        assetId: 'asset-copy',
        takenAt: taken.add(const Duration(seconds: 60)),
        ownerStamp: s,
        looksNear: const {'orig': true}));
    // Inside the near-copy's window, beyond the first photo's.
    final at = taken.add(const Duration(minutes: 3, seconds: 30));
    Future<NearCopyNeighbour> copy() async =>
        (await dao.nearCopyNeighbours('third', at)).single;
    expect((await copy()).imageHash, 'copy');
    expect((await copy()).copyOf, 'orig');
    expect((await copy()).state, NearCopyState.decided);
    expect((await copy()).mealId, meal);
    await dao.deleteMeal(meal);
    expect((await copy()).state, NearCopyState.decided,
        reason: 'a meal the user deleted is a verdict');
    expect((await copy()).mealId, isNull);
    // Picked again: being analyzed, so the third photo waits for it.
    now = now.add(const Duration(minutes: 1));
    final picked = await dao.reservePhotoHash('orig',
        source: MealSource.appPhoto, reclaimDeliberate: true);
    await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'orig',
        assetId: 'asset-orig',
        takenAt: taken,
        ownerStamp: picked.stamp,
        deliberate: true));
    expect((await copy()).state, NearCopyState.pending);
    final s3 = await reserve('third');
    final d = await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'third',
        assetId: 'asset-third',
        takenAt: at,
        ownerStamp: s3,
        looksNear: const {'copy': true}));
    expect(d.action, NearCopyAction.wait);
    expect(d.of, 'copy');
    await dao.releasePhotoHash('third', ownerStamp: s3);
    // Its send failed: let go for a retry, waited for 30 minutes from its
    // claim, as the first photo itself is, then no longer.
    await dao.releasePhotoHash('orig', ownerStamp: picked.stamp);
    expect((await copy()).state, NearCopyState.pending);
    now = now.add(const Duration(minutes: 31));
    expect((await copy()).state, NearCopyState.free);
    final s4 = await reserve('third');
    expect(
        await dao.claimNearCopy(NearCopyClaim(
            imageHash: 'third',
            assetId: 'asset-third',
            takenAt: at,
            ownerStamp: s4,
            looksNear: const {})),
        nearCopySend);
    await dao.releasePhotoHash('third', ownerStamp: s4);
    // A failure kept as failed holds nothing either; a meal again is a
    // verdict, and the near-copy stands for it.
    final failed = await dao.reservePhotoHash('orig',
        source: MealSource.appPhoto, reclaimDeliberate: true);
    await dao.markPhotoHash('orig', IngestionStatus.failed,
        ownerStamp: failed.stamp);
    expect((await copy()).state, NearCopyState.free);
    final logged2 = await dao.reservePhotoHash('orig',
        source: MealSource.appPhoto, reclaimDeliberate: true);
    final again = await dao.saveMeal(
        Meal(
            id: 0,
            date: '2026-11-30',
            time: '11:58 AM',
            timestamp: now.toIso8601String(),
            source: MealSource.appPhoto,
            imageHash: 'orig',
            fileId: 'asset-orig',
            analysis: const {'is_food': true}),
        markStatus: IngestionStatus.saved,
        ownerStamp: logged2.stamp);
    expect((await copy()).state, NearCopyState.decided);
    expect((await copy()).mealId, again);
  });

  group('a near-copy recorded hours before the photo it copies lost its '
      'verdict waits as that photo does now, not by its own old stamps', () {
    // Review, 2026-12-12: in the test above the near-copy is recorded a
    // minute before the photo it copies is picked again, so its own claim
    // and its own 'skipped' stamp gave the same answers as that photo's,
    // and reading them passed every test. Read so, a third shot of the
    // plate was sent while the first was still waiting for its answer,
    // and the plate was logged twice when that answer came.
    final at = taken.add(const Duration(minutes: 3, seconds: 30));
    Future<NearCopyNeighbour> copy() async =>
        (await dao.nearCopyNeighbours('third', at)).single;

    /// The third shot, offered now; it looks like the near-copy only.
    Future<NearCopyDecision> third() async {
      final s = await reserve('third');
      final d = await dao.claimNearCopy(NearCopyClaim(
          imageHash: 'third',
          assetId: 'asset-third',
          takenAt: at,
          ownerStamp: s,
          looksNear: const {'copy': true}));
      if (d.action == NearCopyAction.wait) {
        await dao.releasePhotoHash('third', ownerStamp: s);
      }
      return d;
    }

    setUp(() async {
      final meal = await logged('orig', taken);
      final s = await reserve('copy');
      await dao.claimNearCopy(NearCopyClaim(
          imageHash: 'copy',
          assetId: 'asset-copy',
          takenAt: taken.add(const Duration(seconds: 60)),
          ownerStamp: s,
          looksNear: const {'orig': true}));
      // Two hours on, the user deletes the meal to log the photo again.
      now = now.add(const Duration(hours: 2));
      await dao.deleteMeal(meal);
    });

    test('picked again, sent, and let go when the send failed: the '
        'near-copy waits 30 minutes from that claim', () async {
      final picked = await dao.reservePhotoHash('orig',
          source: MealSource.appPhoto, reclaimDeliberate: true);
      expect(
          await dao.claimNearCopy(NearCopyClaim(
              imageHash: 'orig',
              assetId: 'asset-orig',
              takenAt: taken,
              ownerStamp: picked.stamp,
              deliberate: true)),
          nearCopySend);
      await dao.releasePhotoHash('orig', ownerStamp: picked.stamp);
      expect(await dao.photoStatus('orig'), isNull);
      now = now.add(const Duration(minutes: 1));
      expect((await copy()).state, NearCopyState.pending);
      expect(await third(),
          (action: NearCopyAction.wait, of: 'copy', mealId: null));
      now = now.add(const Duration(minutes: 30));
      expect((await copy()).state, NearCopyState.free);
    });

    test('shared from Photos (no claim): the near-copy waits while that '
        'photo is being analyzed', () async {
      final shared = await dao.reservePhotoHash('orig',
          source: MealSource.appPhoto, reclaimDeliberate: true);
      expect(shared.kind, PhotoReservation.reserved);
      now = now.add(const Duration(minutes: 1));
      expect((await copy()).state, NearCopyState.pending);
      expect(await third(),
          (action: NearCopyAction.wait, of: 'copy', mealId: null));
      // No answer 30 minutes on: somebody's abandoned run.
      now = now.add(const Duration(minutes: 30));
      expect((await copy()).state, NearCopyState.free);
    });
  });

  test('a row that names a photo it no longer copies (logged as a meal of '
      'its own, shared from Photos, so no claim rewrote it) stands for '
      'itself', () async {
    // A shared photo has no library id and gets no claim: its row still
    // names the photo it copied while its own ledger row says 'saved'.
    final first = await logged('orig', taken);
    final s = await reserve('copy');
    await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'copy',
        assetId: 'asset-copy',
        takenAt: taken.add(const Duration(seconds: 5)),
        ownerStamp: s,
        looksNear: const {'orig': true}));
    final shared = await dao.reservePhotoHash('copy',
        source: MealSource.appPhoto, reclaimDeliberate: true);
    final own = await dao.saveMeal(
        Meal(
            id: 0,
            date: '2026-11-30',
            time: '11:58 AM',
            timestamp: now.toIso8601String(),
            source: MealSource.appPhoto,
            imageHash: 'copy',
            fileId: '',
            analysis: const {'is_food': true}),
        markStatus: IngestionStatus.saved,
        ownerStamp: shared.stamp);
    expect(own, isNot(first));
    final n = (await dao.nearCopyNeighbours(
            'new', taken.add(const Duration(minutes: 3, seconds: 4))))
        .single;
    expect(n.imageHash, 'copy');
    expect(n.copyOf, isNull, reason: 'no near-copy any more');
    expect(n.state, NearCopyState.decided);
    expect(n.mealId, own);
    // A photo that looks like it is ITS near-copy, standing for its meal.
    final s2 = await reserve('new');
    final d = await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'new',
        assetId: 'asset-new',
        takenAt: taken.add(const Duration(minutes: 3, seconds: 4)),
        ownerStamp: s2,
        looksNear: const {'copy': true}));
    expect(d.action, NearCopyAction.copy);
    expect(d.of, 'copy');
    expect(d.mealId, own);
    expect([for (final p in await dao.nearCopiesOfMeal(own)) p.imageHash],
        ['new']);
  });

  test('the in-memory fake (support/fake_meals_dao.dart) reads a near-copy '
      'as this store does, and never makes a photo its own near-copy',
      () async {
    final fake = BaseFakeDao()..nearClock = () => now;
    fake.meals.add(Meal(
        id: 5,
        date: '2026-11-30',
        time: '11:58 AM',
        timestamp: now.toIso8601String(),
        source: MealSource.appWatch,
        imageHash: 'orig',
        fileId: 'asset-orig',
        analysis: const {'is_food': true}));
    fake.ledger['orig'] = IngestionStatus.saved;
    fake.ledger['copy'] = IngestionStatus.skipped;
    fake.nearRows['orig'] =
        (assetId: 'asset-orig', takenAt: taken, claimedAt: now, copyOf: null);
    fake.nearRows['copy'] = (
      assetId: 'asset-copy',
      takenAt: taken.add(const Duration(seconds: 60)),
      claimedAt: now.subtract(const Duration(hours: 2)),
      copyOf: 'orig',
    );
    final at = taken.add(const Duration(minutes: 3, seconds: 30));
    Future<NearCopyNeighbour> copy() async =>
        (await fake.nearCopyNeighbours('third', at)).single;
    expect((await copy()).state, NearCopyState.decided);
    expect((await copy()).mealId, 5);
    expect((await copy()).copyOf, 'orig');
    fake.ledger['orig'] = IngestionStatus.processing;
    expect((await copy()).state, NearCopyState.pending);
    expect((await copy()).mealId, isNull);
    fake.ledger.remove('orig');
    expect((await copy()).state, NearCopyState.pending,
        reason: 'let go less than 30 minutes after its own claim');
    now = now.add(const Duration(minutes: 31));
    expect((await copy()).state, NearCopyState.free);
    fake.ledger['orig'] = IngestionStatus.failed;
    expect((await copy()).state, NearCopyState.free);
    // Logged as a meal of its own with no claim: it stands for itself.
    fake.ledger['copy'] = IngestionStatus.saved;
    expect((await copy()).copyOf, isNull);
    expect((await copy()).state, NearCopyState.decided);
    // The first shot offered again: its own near-copy counts for nothing.
    fake.ledger['copy'] = IngestionStatus.skipped;
    fake.ledger['orig'] = IngestionStatus.processing;
    expect(
        await fake.claimNearCopy(NearCopyClaim(
            imageHash: 'orig',
            assetId: 'asset-orig',
            takenAt: taken,
            looksNear: const {'copy': true})),
        nearCopySend);
    expect(fake.nearRows['orig']!.copyOf, isNull);
  });

  test('the rows are never exported, backed up or counted as a change',
      () async {
    final before = (await dao.backupCounts()).recordsChange;
    await db.insert('near_copy_photos', {
      'chat_id': localChatId,
      'image_hash': 'h',
      'asset_id': 'a',
      'taken_ms': taken.millisecondsSinceEpoch,
      'claimed_ms': taken.millisecondsSinceEpoch,
    });
    expect((await dao.backupCounts()).recordsChange, before);
    expect(kExportTables, isNot(contains('near_copy_photos')));
    expect(await dao.exportJson(), isNot(contains('near_copy_photos')));
    expect((await dao.backupRecordTables()).keys,
        isNot(contains('near_copy_photos')));
  });

  group('the upgrade from what phones have', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('near_copy_upgrade');
    });
    tearDown(() async => tmp.delete(recursive: true));

    for (final (label, version, ddl) in [
      ('1.6.0 (schema v3)', 3, schemaDdlAt160),
      ('1.8.0 (schema v4)', 4, schemaDdlAt180),
    ]) {
      test('from $label: the table and its indexes arrive, the data stays, '
          'and the rule works', () async {
        final path = '${tmp.path}/v$version.db';
        final old = await databaseFactory.openDatabase(path,
            options: OpenDatabaseOptions(
              version: version,
              onCreate: (db, v) async {
                for (final s in ddl) {
                  await db.execute(s);
                }
              },
            ));
        final mealId = await old.insert('meals', {
          'chat_id': localChatId,
          'date': '2026-11-30',
          'time': '11:58 AM',
          'timestamp': '2026-11-30T12:00:00',
          'source': MealSource.appWatch,
          'image_hash': 'orig',
          'file_id': 'asset-orig',
          'analysis': '{"is_food": true}',
        });
        await old.insert('photo_ingestions', {
          'chat_id': localChatId,
          'image_hash': 'orig',
          'first_seen_at': '2026-11-30T12:00:00',
          'last_seen_at': '2026-11-30T12:00:00',
          'source': MealSource.appWatch,
          'status': 'saved',
          'meal_id': mealId,
        });
        expect(
            await old.rawQuery("SELECT name FROM sqlite_master WHERE "
                "name = 'near_copy_photos'"),
            isEmpty);
        await old.close();

        final upgraded = await openAppDatabase(path: path);
        addTearDown(upgraded.close);
        expect(await upgraded.getVersion(), kSchemaVersion);
        expect(kSchemaVersion, 5);
        final names = {
          for (final r in await upgraded.rawQuery(
              "SELECT name FROM sqlite_master WHERE tbl_name = "
              "'near_copy_photos'"))
            r['name'],
        };
        expect(names, {
          'near_copy_photos',
          'idx_near_copy_photos_taken',
          'idx_near_copy_photos_copy_of',
          // The primary key's own index.
          'sqlite_autoindex_near_copy_photos_1',
        });
        final up = SqfliteMealsDao(upgraded, clock: () => now);
        expect((await up.mealsBetween('2026-11-30', '2026-11-30')).single.id,
            mealId);
        expect((await up.photoStatus('orig'))?.status, IngestionStatus.saved);
        // A meal logged before the upgrade has no row: the rule cannot see
        // it (its near-copies are sent as before), and nothing breaks.
        expect(await up.nearCopyNeighbours('new', taken), isEmpty);
        final r = await up.reservePhotoHash('new',
            source: MealSource.appWatch);
        expect(
            (await up.claimNearCopy(NearCopyClaim(
                    imageHash: 'new',
                    assetId: 'n',
                    takenAt: taken,
                    ownerStamp: r.stamp)))
                .action,
            NearCopyAction.send);
        expect((await up.nearCopyNeighbours('other', taken)).single.imageHash,
            'new');
      });
    }
  });
}
