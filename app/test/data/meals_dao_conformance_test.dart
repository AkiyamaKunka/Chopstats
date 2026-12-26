// Conformance tests against REAL SQLite (sqflite_common_ffi).
//
// Why this file exists: every other suite fakes MealsDao, so the 455 lines
// of actual SQL were essentially unverified. The design review proved it by
// mutation — it made recentMeals ignore its window, drop the is_food filter
// and order by `id DESC`; deleted deleteMeal's ledger tombstone; dropped
// `corrected: 1` from the editor's save; and made isDuplicatePhoto always
// return false. All 597 tests still passed.
//
// The worst of those is recentMeals: it IS the snapshot the NL executor
// shows the model, so a broken window or order silently re-points
// "correct meal 2" at a different row in the owner's real food log. The
// Python side pins this against a real DB; this is the Dart mirror.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/meal_writes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  // Friday 2026-07-17, 20:00 local.
  final now = DateTime(2026, 7, 17, 20);
  late Database db;
  late SqfliteMealsDao dao;

  setUp(() async {
    db = await openAppDatabase(path: inMemoryDatabasePath);
    dao = SqfliteMealsDao(db, clock: () => now);
  });
  tearDown(() async => db.close());

  Future<int> insert({
    required String date,
    String time = '12:00 PM',
    String? timestamp,
    bool isFood = true,
    num cal = 100,
    String hash = '',
    String source = MealSource.appWatch,
  }) =>
      dao.saveMeal(Meal(
        id: 0,
        date: date,
        time: time,
        timestamp: timestamp ?? '${date}T12:00:00.000',
        source: source,
        imageHash: hash,
        analysis: {'is_food': isFood, 'total_calories': cal},
      ));

  group('recentMeals — the NL snapshot (window, filter, ORDER)', () {
    test('includes the edge day, excludes the day before it', () async {
      // days: 7 → window is [today-6 .. today] inclusive.
      await insert(date: '2026-07-11', cal: 111); // edge day: IN
      await insert(date: '2026-07-10', cal: 222); // one day earlier: OUT
      await insert(date: '2026-07-17', cal: 333);
      final rows = await dao.recentMeals();
      final cals =
          rows.map((m) => m.analysis['total_calories']).toList();
      expect(cals, [111, 333]);
    });

    test('excludes non-food rows (Python truthiness, not == true)', () async {
      // The NL new_meal path persists the model's RAW analysis, so is_food
      // can legitimately be 1 / "yes" / a non-empty list. With `== true`
      // those meals vanish from THIS list — the numbered snapshot the model
      // sees — while Today still shows them, so the indices shift and
      // "correct meal 2" edits a different meal. Bool-only inputs cannot
      // tell isFoodTruthy from `== true`: the mutant survived them.
      Future<void> raw(dynamic isFood, num cal) => dao.saveMeal(Meal(
            id: 0,
            date: '2026-07-17',
            time: '12:00 PM',
            timestamp: '2026-07-17T12:00:00.000',
            source: MealSource.manualText,
            analysis: {'is_food': isFood, 'total_calories': cal},
          ));
      await raw(true, 1);
      await raw(1, 2); // truthy int
      await raw('yes', 3); // truthy string
      await raw(const [1], 4); // truthy list
      await raw(false, 90);
      await raw(0, 91);
      await raw('', 92);
      await raw(const <int>[], 93);
      await raw(null, 94);

      final cals = (await dao.recentMeals())
          .map((m) => m.analysis['total_calories'])
          .toList();
      expect(cals, [1, 2, 3, 4]);
    });

    test('orders by timestamp ASC, not by insertion id', () async {
      // Insert newest FIRST so an `id ASC/DESC` order would disagree.
      await insert(
          date: '2026-07-17',
          cal: 999,
          timestamp: '2026-07-17T19:00:00.000');
      await insert(
          date: '2026-07-17',
          cal: 111,
          timestamp: '2026-07-17T07:00:00.000');
      final rows = await dao.recentMeals();
      expect(rows.map((m) => m.analysis['total_calories']), [111, 999],
          reason: 'the model numbers meals in this order — a wrong order '
              'makes "correct meal 2" hit the wrong row');
    });

    test('honors a custom day count', () async {
      await insert(date: '2026-07-16', cal: 1);
      await insert(date: '2026-07-17', cal: 2);
      expect((await dao.recentMeals(days: 1)).length, 1);
    });
  });

  group('mealsBetween', () {
    test('bounds are inclusive on both ends and ordered by timestamp',
        () async {
      await insert(date: '2026-07-15', cal: 1);
      await insert(date: '2026-07-16', cal: 2);
      await insert(date: '2026-07-17', cal: 3);
      final rows = await dao.mealsBetween('2026-07-15', '2026-07-16');
      expect(rows.map((m) => m.analysis['total_calories']), [1, 2]);
    });

    test('returns non-food rows too (views filter, the DAO does not)',
        () async {
      await insert(date: '2026-07-17', isFood: false);
      expect(await dao.mealsBetween('2026-07-17', '2026-07-17'), hasLength(1));
    });

    test('a stored corrected that is not a number reads as not corrected, '
        'and the day still loads (2026-12-12)', () async {
      // An import before 2026-12-12 could store the text 'true' here (a
      // BOOLEAN column keeps text that is not a number as text), and the
      // reader's cast threw for every read of that day.
      await insert(
          date: '2026-07-17', timestamp: '2026-07-17T08:00:00.000', cal: 1);
      final id = await insert(
          date: '2026-07-17',
          timestamp: '2026-07-17T12:00:00.000',
          cal: 2,
          hash: 'h2');
      await db.update('meals', {'corrected': 'true'},
          where: 'id = ?', whereArgs: [id]);
      final rows = await dao.mealsBetween('2026-07-17', '2026-07-17');
      expect([for (final m in rows) m.corrected], [false, false]);
      final recent = await dao.recentMeals();
      expect(recent.map((m) => m.analysis['total_calories']), [1, 2]);
    });
  });

  group("updateMealFieldsIfUnchanged (the editor's save)", () {
    test('touches ONLY the target row — siblings are untouched', () async {
      // Without this, one Save in the editor could rewrite other meals in
      // the log and mark them corrected. [twin] holds the same analysis
      // text as [b], as the same breakfast logged twice does: the write
      // compares that text too, so only a twin shows a WHERE clause that
      // lost its `id = ?`. Verified by mutation.
      final a = await insert(date: '2026-07-17', time: '08:00 AM', cal: 111);
      final b = await insert(date: '2026-07-17', time: '01:00 PM', cal: 222);
      final c = await insert(date: '2026-07-16', time: '07:00 PM', cal: 333);
      final twin =
          await insert(date: '2026-07-16', time: '01:00 PM', cal: 222);

      await dao.updateMealFields(b,
          analysis: {'is_food': true, 'total_calories': 999},
          date: '2026-07-15',
          time: '09:15 AM');

      final all = await dao.mealsBetween('2026-07-01', '2026-07-31');
      final byId = {for (final m in all) m.id: m};
      expect(byId[a]!.analysis['total_calories'], 111);
      expect(byId[a]!.date, '2026-07-17');
      expect(byId[a]!.time, '08:00 AM');
      expect(byId[a]!.corrected, isFalse, reason: 'sibling must not be dirty');
      expect(byId[c]!.analysis['total_calories'], 333);
      expect(byId[c]!.corrected, isFalse);
      expect(byId[twin]!.analysis['total_calories'], 222);
      expect(byId[twin]!.date, '2026-07-16');
      expect(byId[twin]!.corrected, isFalse);
      // ...and the target did change.
      expect(byId[b]!.analysis['total_calories'], 999);
      expect(byId[b]!.date, '2026-07-15');
      expect(byId[b]!.corrected, isTrue);
    });

    test('analysis-only edit sets corrected and leaves date/time/timestamp',
        () async {
      final id = await insert(date: '2026-07-17', time: '01:00 PM');
      await dao.updateMealFields(id, analysis: {'is_food': true, 'x': 1});
      final m = (await dao.mealsBetween('2026-07-17', '2026-07-17')).single;
      expect(m.analysis['x'], 1);
      expect(m.corrected, isTrue);
      expect(m.date, '2026-07-17');
      expect(m.time, '01:00 PM');
      expect(m.timestamp, '2026-07-17T12:00:00.000'); // ingestion time kept
    });

    test('date-only and time-only edits each move just that field', () async {
      final id = await insert(date: '2026-07-17', time: '01:00 PM');
      await dao.updateMealFields(id, date: '2026-07-16');
      var m = (await dao.mealsBetween('2026-07-16', '2026-07-16')).single;
      expect(m.time, '01:00 PM');
      await dao.updateMealFields(id, time: '08:30 AM');
      m = (await dao.mealsBetween('2026-07-16', '2026-07-16')).single;
      expect(m.date, '2026-07-16');
      expect(m.time, '08:30 AM');
    });

    test('an unknown id is false and writes nothing, not an error', () async {
      expect(
          await dao.updateMealFieldsIfUnchanged(9999,
              expectedRaw: '{}', analysis: const {'is_food': true}),
          isFalse);
      expect(await dao.mealsBetween('2000-01-01', '2100-01-01'), isEmpty);
    });
  });

  group('deleteMeal — the anti-resurrection rule', () {
    test('deletes ONLY the target row', () async {
      // Same trap as above: without the id predicate, deleting one meal
      // empties the whole table and every other test still passes.
      final keep1 = await insert(date: '2026-07-17', cal: 1);
      final victim = await insert(date: '2026-07-17', cal: 2);
      final keep2 = await insert(date: '2026-07-16', cal: 3);

      await dao.deleteMeal(victim);

      final left = (await dao.mealsBetween('2026-07-01', '2026-07-31'))
          .map((m) => m.id)
          .toSet();
      expect(left, {keep1, keep2});
    });

    test('removes the row, TOMBSTONES the ledger, and drops the thumb',
        () async {
      const hash = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6';
      final id = await dao.saveMeal(
        Meal(
          id: 0,
          date: '2026-07-17',
          time: '12:00 PM',
          timestamp: '2026-07-17T12:00:00.000',
          source: MealSource.appWatch,
          imageHash: hash,
          analysis: const {'is_food': true},
        ),
        markStatus: IngestionStatus.saved,
      );
      await dao.saveMealThumb(id, Uint8List.fromList([1, 2, 3]));

      await dao.deleteMeal(id);

      expect(await dao.mealsBetween('2026-07-17', '2026-07-17'), isEmpty);
      final row = await dao.photoStatus(hash);
      expect(row!.status, IngestionStatus.deleted,
          reason: 'without the tombstone the §6 backfill re-logs the photo');
      expect(row.mealId, isNull);
      expect(await dao.mealThumb(id), isNull);
      // And the strict automated path must refuse it now — for good.
      expect((await dao.reservePhotoHash(hash, source: MealSource.appWatch)).kind,
          PhotoReservation.claimed);
    });

    // h1212 r2leftovers-4: a deducted meal's leftover photo is 'skipped'
    // and named only in the meal's leftover block. Deleted with the meal,
    // that block is gone and Photo Coverage listed the photo as "not food",
    // offered to Analyze again in bulk, which logged the uneaten remains
    // as a meal of their own.
    group("the meal's recorded leftover photo", () {
      const own = 'a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1';
      const remains = 'b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2';

      Future<int> deducted(Object? leftover, {String hash = own}) =>
          dao.saveMeal(
            Meal(
              id: 0,
              date: '2026-07-17',
              time: '12:00 PM',
              timestamp: '2026-07-17T12:00:00.000',
              source: MealSource.appWatch,
              imageHash: hash,
              analysis: {
                'is_food': true,
                'total_calories': 700,
                'leftover': leftover,
              },
            ),
            markStatus: IngestionStatus.saved,
          );

      test("is tombstoned with the meal: 'deleted', no meal, and the "
          'scan still refuses it', () async {
        final id = await deducted({
          'applied_total': 700,
          'leftover_photo_md5': ' ${remains.toUpperCase()} ',
        });
        await dao.markPhotoHash(remains, IngestionStatus.skipped);

        await dao.deleteMeal(id);

        for (final h in [own, remains]) {
          final row = await dao.photoStatus(h);
          expect(row!.status, IngestionStatus.deleted, reason: h);
          expect(row.mealId, isNull, reason: h);
        }
        expect(
            (await dao.reservePhotoHash(remains, source: MealSource.appWatch))
                .kind,
            PhotoReservation.claimed,
            reason: 'the automatic scan never takes it');
        expect(
            (await dao.reservePhotoHash(remains,
                    source: MealSource.appPhoto, reclaimDeliberate: true))
                .kind,
            PhotoReservation.reserved,
            reason: 'a deliberate pick still may');
      });

      test("only while it is 'skipped': another meal's photo, a live or "
          'failed row, and no row at all are left as they are', () async {
        final other = await insert(date: '2026-07-17', hash: remains);
        await dao.markPhotoHash(remains, IngestionStatus.saved,
            mealId: other);
        final id = await deducted({'leftover_photo_md5': remains});
        await dao.deleteMeal(id);
        final saved = await dao.photoStatus(remains);
        expect(saved!.status, IngestionStatus.saved);
        expect(saved.mealId, other);

        for (final status in [
          IngestionStatus.processing,
          IngestionStatus.failed,
        ]) {
          const h = 'c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3';
          await db.delete('photo_ingestions',
              where: 'image_hash = ?', whereArgs: [h]);
          await dao.markPhotoHash(h, status);
          final m = await deducted({'leftover_photo_md5': h},
              hash: 'd4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4');
          await dao.deleteMeal(m);
          expect((await dao.photoStatus(h))!.status, status, reason: '$status');
        }

        const unseen = 'e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5';
        await dao.deleteMeal(await deducted({'leftover_photo_md5': unseen},
            hash: 'f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6'));
        expect(await dao.photoStatus(unseen), isNull,
            reason: 'no ledger row is made up');
      });

      test("a block naming the meal's own photo: its one tombstone", () async {
        final id = await deducted({'leftover_photo_md5': own});
        await dao.deleteMeal(id);
        final rows = await db.query('photo_ingestions',
            where: 'image_hash = ?', whereArgs: [own]);
        expect(rows, hasLength(1));
        expect(rows.single['status'], IngestionStatus.deleted.name);
      });

      test('any other shape of block or analysis: the meal is still deleted '
          'and nothing else is touched', () async {
        await dao.markPhotoHash(remains, IngestionStatus.skipped);
        for (final leftover in <Object?>[
          'b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2',
          [remains],
          {'leftover_photo_md5': 12345},
          {'leftover_photo_md5': ''},
          {'leftover_photo_md5': '   '},
          {'leftover_photo_md5': null},
          {'leftover_photo_md5': [remains]},
          null,
        ]) {
          final id = await deducted(leftover, hash: '');
          await dao.deleteMeal(id);
          expect(await dao.mealsBetween('2026-07-17', '2026-07-17'), isEmpty,
              reason: '$leftover');
        }
        // The analysis text itself unreadable.
        final id = await deducted({'leftover_photo_md5': remains}, hash: '');
        await db.update('meals', {'analysis': '{"leftover": {"leftover_'},
            where: 'id = ?', whereArgs: [id]);
        await dao.deleteMeal(id);
        expect(await dao.mealsBetween('2026-07-17', '2026-07-17'), isEmpty);
        expect((await dao.photoStatus(remains))!.status,
            IngestionStatus.skipped);
      });
    });
  });

  group('isDuplicatePhoto — the 5-minute same-photo window', () {
    Future<void> seedToday(String timestamp) => dao.saveMeal(Meal(
          id: 0,
          date: '2026-07-17',
          time: '08:00 PM',
          timestamp: timestamp,
          source: MealSource.appPhoto,
          imageHash: 'f' * 32,
          analysis: const {'is_food': true},
        ));

    test('4 minutes ago is a duplicate, 6 minutes ago is not', () async {
      await seedToday('2026-07-17T19:56:00.000'); // 4 min before `now`
      expect(await dao.isDuplicatePhoto('f' * 32), isTrue);
    });

    test('outside the window it is not a duplicate', () async {
      await seedToday('2026-07-17T19:54:00.000'); // 6 min before `now`
      expect(await dao.isDuplicatePhoto('f' * 32), isFalse);
    });

    test('a match on ANOTHER date does not count', () async {
      await dao.saveMeal(Meal(
        id: 0,
        date: '2026-07-16',
        time: '08:00 PM',
        timestamp: '2026-07-17T19:56:00.000',
        source: MealSource.appPhoto,
        imageHash: 'f' * 32,
        analysis: const {'is_food': true},
      ));
      expect(await dao.isDuplicatePhoto('f' * 32), isFalse);
    });

    test('a blank hash is never a duplicate', () async {
      expect(await dao.isDuplicatePhoto('   '), isFalse);
    });
  });

  test('saveMeals: one row each, their ids in order, no photo ledger',
      () async {
    await insert(date: '2026-07-17');
    Meal meal(String at, num cal) => Meal(
        id: 0,
        date: '2026-07-16',
        time: '07:05 PM',
        timestamp: '2026-07-17T20:00:00.$at',
        source: MealSource.manualText,
        analysis: {'is_food': true, 'total_calories': cal});
    final ids = await dao.saveMeals([meal('000', 200), meal('001', 95)]);
    final rows = await dao.mealsBetween('2026-07-16', '2026-07-16');
    expect([
      for (final m in rows)
        (m.id, m.timestamp, m.time, m.source, m.analysis['total_calories'],
            m.corrected),
    ], [
      (ids[0], '2026-07-17T20:00:00.000', '07:05 PM', MealSource.manualText,
          200, false),
      (ids[1], '2026-07-17T20:00:00.001', '07:05 PM', MealSource.manualText,
          95, false),
    ]);
    expect(await db.query('photo_ingestions'), isEmpty);
    expect(await dao.saveMeals(const []), isEmpty);
  });

  group('fitness writes (never executed by any prior test)', () {
    test('saveBodyWeight upserts: one row per day, last value wins', () async {
      await dao.saveBodyWeight('2026-07-17', 72.5);
      await dao.saveBodyWeight('2026-07-17', 71.8);
      final rows = await db.query('body_weight');
      expect(rows, hasLength(1));
      expect(rows.single['weight_kg'], 71.8);
      expect(rows.single['source'], 'nl');
    });

    test('saveActivity stores 0 as NULL and steps inside raw JSON', () async {
      await dao.saveActivity('2026-07-17',
          activeCalories: 0, steps: 9000, distanceKm: 0);
      final row = (await db.query('activities')).single;
      expect(row['active_calories'], isNull);
      expect(row['distance_km'], isNull);
      expect(jsonDecode(row['raw']! as String), {'steps': 9000});
      expect(row['external_id'], isNull, reason: 'manual rows always insert');
    });

    test('activitiesOn: what was logged that day, not a watch\'s, and '
        'deleteActivity takes one away', () async {
      await dao.saveActivity('2026-07-17',
          activeCalories: 450, steps: 8000, distanceKm: 5.25);
      await dao.saveActivity('2026-07-17', distanceKm: 3);
      await dao.saveActivity('2026-07-16', activeCalories: 99);
      // Rows an import can bring.
      Future<void> row(String source, Object? kcal, String? raw) =>
          db.insert('activities', {
            'chat_id': 1,
            'date': '2026-07-17',
            'source': source,
            'active_calories': kcal,
            'raw': raw,
            'logged_at': '2026-07-17T20:00:00',
          });
      await row('garmin', 700, null);
      await row('manual', 'many', '[1]');
      await row('manual', -5, '{');
      final day = await dao.activitiesOn('2026-07-17');
      expect([for (final a in day) (a.kcal, a.steps, a.km)], [
        (450.0, 8000, 5.25),
        (null, null, 3.0),
        (null, null, null),
        (null, null, null),
      ]);
      await dao.deleteActivity(day.first.id);
      expect([for (final a in await dao.activitiesOn('2026-07-17')) a.id],
          [for (final a in day.skip(1)) a.id]);
      expect(await db.query('activities'), hasLength(5));
    });

    test('a zero step count leaves raw NULL', () async {
      await dao.saveActivity('2026-07-17', activeCalories: 300, steps: 0);
      final row = (await db.query('activities')).single;
      expect(row['raw'], isNull);
      expect(row['active_calories'], 300);
    });
  });

  // Design G1b: the late-import pass skips, without reading a byte, the
  // photos a meal already names.
  group('loggedAssetIds — which photos a meal already names', () {
    Future<int> mealFor(String assetId, {String hash = ''}) => dao.saveMeal(
        Meal(
          id: 0,
          date: '2026-07-17',
          time: '12:00 PM',
          timestamp: '2026-07-17T12:00:00.000',
          source: MealSource.appWatch,
          imageHash: hash,
          fileId: assetId,
          analysis: const {'is_food': true, 'total_calories': 100},
        ));

    test('answers only the ids a meal names; text meals name none',
        () async {
      await mealFor('A1/L0/001');
      await mealFor('A2/L0/001', hash: 'a' * 32);
      await insert(date: '2026-07-17'); // a text meal: file_id ''
      expect(
          await dao.loggedAssetIds(
              ['A1/L0/001', 'A2/L0/001', 'B9/L0/001', '']),
          {'A1/L0/001', 'A2/L0/001'});
      expect(await dao.loggedAssetIds(const []), isEmpty);
      expect(await dao.loggedAssetIds(const ['']), isEmpty,
          reason: 'the empty id of every text meal is never a match');
    });

    test('a deleted meal no longer names its photo', () async {
      final id = await mealFor('A1/L0/001', hash: 'b' * 32);
      await dao.deleteMeal(id);
      expect(await dao.loggedAssetIds(['A1/L0/001']), isEmpty);
    });

    test('more ids than one query may bind', () async {
      for (var i = 0; i < 3; i++) {
        await mealFor('id$i');
      }
      await mealFor('id1200');
      final asked = [for (var i = 0; i < 1300; i++) 'id$i'];
      expect(await dao.loggedAssetIds(asked),
          {'id0', 'id1', 'id2', 'id1200'});
    });
  });

  // Design G2b: the duplicate-capture guard asks whether another file of
  // the same shutter press is already a meal.
  group('mealIdsWithShutterKey — the same shutter press, already a meal', () {
    const key = '0123456789abcdef';
    Future<int> shot(String date,
            {Object? capture = const {'shutter_key': key},
            String time = '12:00 PM'}) =>
        dao.saveMeal(Meal(
          id: 0,
          date: date,
          time: time,
          timestamp: '${date}T12:00:00.000',
          source: MealSource.appWatch,
          analysis: {
            'is_food': true,
            'total_calories': 100,
            'capture': ?capture,
          },
        ));

    test('the stored JSON decides, inside the inclusive date range',
        () async {
      final edgeLow = await shot('2026-07-15');
      final inside = await shot('2026-07-17');
      final edgeHigh = await shot('2026-07-19');
      await shot('2026-07-14'); // a day too early
      await shot('2026-07-20'); // a day too late
      expect(await dao.mealIdsWithShutterKey(key, '2026-07-15', '2026-07-19'),
          [edgeLow, inside, edgeHigh]);
    });

    test('a key that only appears elsewhere in the text is no match',
        () async {
      // In a description, under another capture field, as a prefix.
      await dao.saveMeal(Meal(
        id: 0,
        date: '2026-07-17',
        time: '12:00 PM',
        timestamp: '2026-07-17T12:00:00.000',
        source: MealSource.appWatch,
        analysis: const {
          'is_food': true,
          'meal_description': 'noodles $key',
          'capture': {'note': key, 'shutter_key': '${key}00'},
        },
      ));
      await shot('2026-07-17', capture: key); // capture not a map
      await shot('2026-07-17', capture: const {'shutter_key': 'ffffffffffffffff'});
      expect(await dao.mealIdsWithShutterKey(key, '2026-07-17', '2026-07-17'),
          isEmpty);
    });

    test('spacing from another writer (an imported export) still matches',
        () async {
      final id = await shot('2026-07-17');
      await db.update('meals',
          {'analysis': '{"is_food": true, "capture": {"shutter_key": "$key"}}'},
          where: 'id = ?', whereArgs: [id]);
      expect(await dao.mealIdsWithShutterKey(key, '2026-07-17', '2026-07-17'),
          [id]);
    });

    test('a key of the wrong shape never reaches the LIKE', () async {
      await shot('2026-07-17');
      for (final bad in ['', '%', '_' * 16, '0123456789ABCDEF', '${key}0',
          '0123456789abcde%']) {
        expect(await dao.mealIdsWithShutterKey(bad, '2026-07-01', '2026-07-31'),
            isEmpty, reason: bad);
      }
    });

    test('a deleted meal no longer counts', () async {
      final id = await shot('2026-07-17');
      await dao.deleteMeal(id);
      expect(await dao.mealIdsWithShutterKey(key, '2026-07-17', '2026-07-17'),
          isEmpty);
    });
  });

  test('exportJson wraps every table in the versioned envelope', () async {
    await insert(date: '2026-07-17');
    await dao.saveBodyWeight('2026-07-17', 70);
    final decoded = jsonDecode(await dao.exportJson()) as Map<String, dynamic>;
    expect(decoded['format'], 'calorie_tracker_export');
    expect(decoded['version'], 2);
    final tables = decoded['tables'] as Map<String, dynamic>;
    for (final t in kExportTables) {
      expect(tables.containsKey(t), isTrue, reason: t);
    }
    expect(tables['meals'], hasLength(1));
    expect(tables['body_weight'], hasLength(1));
  });
}
