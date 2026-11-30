// The near-copy rule's store (core/near_copy.dart NearCopyStore) against
// REAL SQLite: the rows, the states read from the ledger beside them, the
// deciding transaction, Edit meal's list, and the schema upgrade from what
// 1.6.0 and 1.8.0 phones have.
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/near_copy.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/data/meals_logic.dart' show localChatId;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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

  test('a near-copy: its row names the photo and the meal, and its ledger '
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
    expect(row['meal_id'], meal);
    expect(row['claimed_ms'], now.millisecondsSinceEpoch);
    // No engine checks it again: the automatic reservation is refused.
    expect(
        (await dao.reservePhotoHash('copy', source: MealSource.appWatch))
            .kind,
        PhotoReservation.claimed);
    // A near-copy of the near-copy, beyond the first photo's window but
    // inside the near-copy's, stands for the same meal.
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
    expect(d2.of, 'copy');
    expect(d2.mealId, meal);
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
    expect(row['meal_id'], isNull);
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

  test('Photo Coverage\'s read: the meal a near-copy stands for while it '
      'is one and the meal is there', () async {
    final meal = await logged('orig', taken);
    final stamp = await reserve('copy');
    await dao.claimNearCopy(NearCopyClaim(
        imageHash: 'copy',
        assetId: 'c',
        takenAt: taken.add(const Duration(seconds: 9)),
        ownerStamp: stamp,
        looksNear: const {'orig': true}));
    expect(await dao.nearCopyMealOf('copy'), meal);
    expect(await dao.nearCopyMealOf('orig'), isNull, reason: 'no near-copy');
    expect(await dao.nearCopyMealOf('unknown'), isNull);
    await dao.deleteMeal(meal);
    expect(await dao.nearCopyMealOf('copy'), isNull, reason: 'meal gone');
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
          'idx_near_copy_photos_meal',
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
