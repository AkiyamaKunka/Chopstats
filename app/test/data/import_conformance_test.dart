// Data IMPORT against real SQLite (the export's missing half, 2026-07-31).
//
// Why it must be conformance-tested, not faked: import is the only code
// that WRITES rows the app did not create, and its dedup rules are pure
// SQL. A wrong rule either doubles the owner's calorie history or silently
// drops meals — both invisible until the totals look wrong weeks later.
//
// It also unblocks two real events: moving to a new phone, and the
// eventual release-keystore re-sign (Android treats a re-signed APK as a
// different app and wipes its data).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/data/meals_logic.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;
import '../support/meal_writes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final now = DateTime(2026, 7, 31, 16);
  late Database dbA; // the "old phone"
  late Database dbB; // the "new phone"
  late SqfliteMealsDao daoA;
  late SqfliteMealsDao daoB;

  late Directory tmp;

  setUp(() async {
    // DISTINCT files, not two ':memory:' handles — sqflite returns the
    // SAME in-memory database for that path, so "old phone" and "new
    // phone" would silently be one device and every import would look
    // like a duplicate.
    tmp = await Directory.systemTemp.createTemp('ct_import');
    dbA = await openAppDatabase(path: '${tmp.path}/a.db');
    dbB = await openAppDatabase(path: '${tmp.path}/b.db');
    daoA = SqfliteMealsDao(dbA, clock: () => now);
    daoB = SqfliteMealsDao(dbB, clock: () => now);
  });
  tearDown(() async {
    await dbA.close();
    await dbB.close();
    await tmp.delete(recursive: true);
  });

  Future<int> seed(SqfliteMealsDao dao,
          {required String date,
          String time = '12:00 PM',
          num cal = 500,
          String hash = ''}) =>
      dao.saveMeal(
          Meal(
            id: 0,
            date: date,
            time: time,
            timestamp: '${date}T12:00:00.000',
            source: MealSource.appWatch,
            imageHash: hash,
            analysis: {'is_food': true, 'total_calories': cal},
          ),
          markStatus: hash.isEmpty ? null : IngestionStatus.saved);

  test('a full export moves the food log to a fresh phone', () async {
    await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
    await seed(daoA, date: '2026-07-30', cal: 720, hash: 'h2');
    await daoA.saveBodyWeight('2026-07-30', 72.4);
    await daoA.saveActivity('2026-07-30', steps: 8000, activeCalories: 300);

    final summary = await daoB.importJson(await daoA.exportJson());

    expect(summary.added['meals'], 2);
    expect(summary.added['body_weight'], 1);
    expect(summary.added['activities'], 1);
    expect(summary.exportedAt, isNotNull);
    final moved = await daoB.mealsBetween('2026-07-01', '2026-07-31');
    expect(moved.map((m) => m.analysis['total_calories']), [610, 720]);
    // The ledger travels too, so the new phone's watcher does not
    // re-analyze photos the old phone already logged.
    expect((await daoB.photoStatus('h1'))?.status, IngestionStatus.saved);
  });

  // Design R6a / data_contracts §2–3: analysis.assist and analysis.capture
  // are exported and come back intact — and the moved row stays writable
  // by the compare-and-set writers, which compare the raw text the import
  // stored, not a re-encoding of it.
  test('assist and capture blocks round-trip, and the moved meal stays '
      'compare-and-set writable', () async {
    const assist = {
      'v': 2,
      'status': 'applied',
      'trigger': 'auto_branding',
      'evidence': 'item_brand',
      'chain_key': 'chipotle',
      'brand_name': 'Chipotle',
      'applied_total': 1050,
      'provider': 'anthropic',
      'decided_on': '2026-07-30',
      'reason': 'ok',
    };
    const capture = {
      'device': 'meta_glasses',
      'signal': 'filename',
      'has_gps': true,
      'gps_acc_m': 12,
      'shutter_key': '0123456789abcdef',
    };
    final analysis = {
      'is_food': true,
      'meal_description': 'Burrito bowl',
      'total_calories': 1050,
      'food_items': [
        {'name': 'Burrito bowl', 'estimated_calories': 1050, 'published': true},
      ],
      'assist': assist,
      'capture': capture,
    };
    await daoA.saveMeal(
        Meal(
          id: 0,
          date: '2026-07-30',
          time: '12:30 PM',
          timestamp: '2026-07-30T12:30:00.000',
          source: MealSource.appWatch,
          imageHash: 'h-assist',
          analysis: analysis,
        ),
        markStatus: IngestionStatus.saved);

    await daoB.importJson(await daoA.exportJson());
    final moved =
        (await daoB.mealsBetween('2026-07-30', '2026-07-30')).single;
    expect(moved.analysis['assist'], assist);
    expect(moved.analysis['capture'], capture);
    expect((moved.analysis['food_items'] as List).single['published'], isTrue);
    expect(moved.corrected, isFalse,
        reason: 'an applied lookup is not a user edit, on either phone');

    final snap = (await daoB.mealSnapshot(moved.id))!;
    expect(
        await daoB.applyAssist(moved.id,
            expectedRaw: snap.rawAnalysis,
            analysis: {...analysis, 'total_calories': 900}..remove('assist')),
        isTrue);
  });

  test('importing the SAME file twice adds nothing the second time',
      () async {
    await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
    final payload = await daoA.exportJson();
    await daoB.importJson(payload);
    final second = await daoB.importJson(payload);

    expect(second.totalAdded, 0, reason: 're-import must never double the '
        "owner's calories");
    expect(second.skipped['meals'], 1);
    expect(await daoB.mealsBetween('2026-07-01', '2026-07-31'), hasLength(1));
  });

  test('merge keeps rows that exist only on the target', () async {
    await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
    await seed(daoB, date: '2026-07-31', cal: 200, hash: 'local');

    await daoB.importJson(await daoA.exportJson());

    final all = await daoB.mealsBetween('2026-07-01', '2026-07-31');
    expect(all.map((m) => m.analysis['total_calories']), [610, 200],
        reason: 'import is a MERGE — local meals must survive');
  });

  test('two DIFFERENT meals at the same clock time both survive', () async {
    // The dedup key includes the analysis: a coffee and a sandwich logged
    // in the same minute are two meals, not a duplicate.
    await seed(daoA, date: '2026-07-30', time: '08:00 AM', cal: 90);
    await seed(daoA, date: '2026-07-30', time: '08:00 AM', cal: 450);
    final summary = await daoB.importJson(await daoA.exportJson());
    expect(summary.added['meals'], 2);
  });

  test('imported ids never collide with local ones', () async {
    await seed(daoB, date: '2026-07-31', cal: 111, hash: 'local');
    await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
    await daoB.importJson(await daoA.exportJson());

    final all = await daoB.mealsBetween('2026-07-01', '2026-07-31');
    final ids = all.map((m) => m.id).toList();
    expect(ids.toSet(), hasLength(ids.length),
        reason: 'a reused primary key would overwrite a real meal');
    // And both rows are independently editable afterwards.
    await daoB.updateMealFields(ids.first, date: '2026-07-28');
    final after = await daoB.mealsBetween('2026-07-01', '2026-07-31');
    expect(after, hasLength(2));
  });

  test('a photo-ingestion row never points at a foreign meal id', () async {
    // Burn ids on B so A's meal id (1) would name a DIFFERENT row here.
    await seed(daoB, date: '2026-07-31', cal: 111, hash: 'local1');
    await seed(daoB, date: '2026-07-31', cal: 222, hash: 'local2');
    await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
    await daoB.importJson(await daoA.exportJson());
    final rows = await dbB
        .query('photo_ingestions', where: 'image_hash = ?', whereArgs: ['h1']);
    final local = await dbB
        .query('meals', where: 'image_hash = ?', whereArgs: ['h1']);
    expect(rows.single['meal_id'], local.single['id'],
        reason: 'the old id means nothing here; the link is the LOCAL id');
    expect(rows.single['meal_id'], isNot(1));
    expect(rows.single['status'], 'saved');
  });

  group('imported saved ledger rows name their local meal (run 7, B16)', () {
    // importJson drops every meal_id (old ids are foreign) and used to
    // leave them NULL. The Leftovers flow spots "this leftover photo
    // already became its own meal" only through (saved, mealId), so an
    // imported phone kept both the leftover meal and the deduction.
    test('photoStatus on the new phone returns the imported meal', () async {
      await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
      await seed(daoA, date: '2026-07-30', cal: 720, hash: 'h2');
      await daoB.importJson(await daoA.exportJson());
      for (final hash in ['h1', 'h2']) {
        final meal = await dbB
            .query('meals', where: 'image_hash = ?', whereArgs: [hash]);
        final status = await daoB.photoStatus(hash);
        expect(status?.status, IngestionStatus.saved);
        expect(status?.mealId, meal.single['id'], reason: hash);
      }
    });

    test('only saved rows without a link are touched', () async {
      final localId =
          await seed(daoB, date: '2026-07-31', cal: 200, hash: 'local');
      await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
      // A deleted photo on A: tombstoned ledger row, no meal.
      final gone = await seed(daoA, date: '2026-07-29', cal: 300, hash: 'h3');
      await daoA.deleteMeal(gone);
      // A saved row whose meal never made it (no meals row anywhere).
      await daoA.markPhotoHash('orphan', IngestionStatus.saved);
      await daoB.importJson(await daoA.exportJson());

      expect((await daoB.photoStatus('local'))?.mealId, localId,
          reason: 'an existing link is left alone');
      final deleted = await daoB.photoStatus('h3');
      expect(deleted?.status, IngestionStatus.deleted);
      expect(deleted?.mealId, isNull, reason: 'a tombstone stays unlinked');
      final orphan = await daoB.photoStatus('orphan');
      expect(orphan?.status, IngestionStatus.saved);
      expect(orphan?.mealId, isNull,
          reason: 'no local meal for the photo: nothing to link to');
    });

    test('a second import of the same file changes nothing', () async {
      await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
      final payload = await daoA.exportJson();
      await daoB.importJson(payload);
      final before = await dbB.query('photo_ingestions');
      final again = await daoB.importJson(payload);
      expect(again.totalAdded, 0);
      expect(await dbB.query('photo_ingestions'), before);
    });

    // h1213 r3db-1: this phone's own automatic run settled the photo as
    // 'skipped' (not food, a near-copy) or 'failed', the other phone logged
    // it, and the import brought that meal here. The file's 'saved' row is
    // skipped by identity (our row exists), so the ledger kept its old
    // verdict beside the meal, and Photo Coverage listed a photo that is
    // on Today under "Judged not food" or "Failed".
    Future<void> judgeOnB(String hash, IngestionStatus verdict) async {
      final held = await daoB.reservePhotoHash(hash,
          source: MealSource.appWatch,
          assetId: 'asset-$hash',
          capturedAt: now);
      expect(held.kind, PhotoReservation.reserved);
      await daoB.markPhotoHash(hash, verdict, ownerStamp: held.stamp);
    }

    for (final verdict in [IngestionStatus.skipped, IngestionStatus.failed]) {
      test('a photo this phone judged ${verdict.name} names the meal the '
          'import brought (h1213 r3db-1)', () async {
        await seed(daoA, date: '2026-07-29', cal: 650, hash: 'h1');
        await judgeOnB('h1', verdict);
        final summary = await daoB.importJson(await daoA.exportJson());
        expect(summary.added['meals'], 1);
        final meal = await dbB
            .query('meals', where: 'image_hash = ?', whereArgs: ['h1']);
        final status = await daoB.photoStatus('h1');
        expect(status?.status, IngestionStatus.saved,
            reason: 'the meal is on Today; a stale ${verdict.name} row '
                'files it under the wrong Photo Coverage heading');
        expect(status?.mealId, meal.single['id']);
      });
    }

    test('verdicts with no meal, live runs and a re-import are left as they '
        'are (h1213 r3db-1)', () async {
      await seed(daoA, date: '2026-07-29', cal: 650, hash: 'h1');
      await seed(daoA, date: '2026-07-29', cal: 400, hash: 'h2');
      await judgeOnB('h1', IngestionStatus.skipped);
      // Judged not food here, and no meal of it anywhere.
      await judgeOnB('alone', IngestionStatus.skipped);
      await judgeOnB('alone-failed', IngestionStatus.failed);
      // A run still analyzing h2 here keeps its row: its own saveMeal
      // finds the imported meal ('an import landing MID-ANALYSIS').
      expect(
          (await daoB.reservePhotoHash('h2', source: MealSource.appWatch))
              .kind,
          PhotoReservation.reserved);
      final payload = await daoA.exportJson();
      await daoB.importJson(payload);

      final alone = await daoB.photoStatus('alone');
      expect(alone?.status, IngestionStatus.skipped);
      expect(alone?.mealId, isNull);
      final aloneFailed = await daoB.photoStatus('alone-failed');
      expect(aloneFailed?.status, IngestionStatus.failed);
      expect(aloneFailed?.mealId, isNull);
      final live = await daoB.photoStatus('h2');
      expect(live?.status, IngestionStatus.processing);
      expect(live?.mealId, isNull);

      final before =
          await dbB.query('photo_ingestions', orderBy: 'image_hash');
      expect((await daoB.importJson(payload)).totalAdded, 0);
      expect(await dbB.query('photo_ingestions', orderBy: 'image_hash'),
          before,
          reason: 'a second import of the same file changes no ledger row');
    });
  });

  test('an EDITED meal does not re-import as a duplicate of its backup',
      () async {
    // The identity used to include the analysis JSON, so any correction
    // (every edit path rewrites analysis) made an older backup look like a
    // different meal — importing it would have shown the same lunch twice,
    // once with the wrong numbers. A PHOTO meal's identity is its photo.
    final id = await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
    final backup = await daoA.exportJson(); // taken BEFORE the correction
    await daoA.updateMealFields(id,
        analysis: {'is_food': true, 'total_calories': 480});
    await daoB.importJson(await daoA.exportJson()); // current state
    final summary = await daoB.importJson(backup); // the older file

    expect(summary.added['meals'], 0,
        reason: 'the corrected meal and its pre-edit ancestor are ONE meal');
    final meals = await daoB.mealsBetween('2026-07-01', '2026-07-31');
    expect(meals, hasLength(1));
    expect(meals.single.analysis['total_calories'], 480,
        reason: 'the corrected numbers must survive');
  });

  test('an edited PHOTOLESS meal stays ONE meal when backups are imported '
      'oldest-first', () async {
    // The 2026-08-03 guard asked only whether the TARGET already held the
    // corrected copy. A chronological multi-backup restore (or a two-device
    // sync by re-export) puts the pre-edit copy in first, so the edited
    // export — corrected=1, new analysis text — matched neither identity
    // and the same lunch landed twice: 600 kcal and 450 kcal. Every edit
    // path sets corrected=1 and never touches timestamp, so EITHER side
    // being corrected proves sameness.
    final id = await daoA.saveMeal(Meal(
        id: 0,
        date: '2026-07-29',
        time: '12:00 PM',
        timestamp: '2026-07-29T12:00:00.123456',
        source: MealSource.manualText,
        analysis: {'is_food': true, 'total_calories': 600}));
    final backupOld = await daoA.exportJson();
    await daoA.updateMealFields(id,
        analysis: {'is_food': true, 'total_calories': 450});
    final backupNew = await daoA.exportJson();

    final first = await daoB.importJson(backupOld);
    expect(first.added['meals'], 1);
    final second = await daoB.importJson(backupNew);
    expect(second.added['meals'], 0,
        reason: 'the edited export is the meal already restored');
    final meals = await daoB.mealsBetween('2026-07-01', '2026-07-31');
    expect(meals, hasLength(1));

    // The mirror order (the one the 2026-08-03 fix pinned for PHOTO meals)
    // must keep holding for photoless meals too.
    final dbC = await openAppDatabase(path: '${tmp.path}/c.db');
    addTearDown(dbC.close);
    final daoC = SqfliteMealsDao(dbC, clock: () => now);
    await daoC.importJson(backupNew);
    final older = await daoC.importJson(backupOld);
    expect(older.added['meals'], 0);
    expect(
        await daoC.mealsBetween('2026-07-01', '2026-07-31'), hasLength(1));
  });

  // h1213 r3db-2: the edited-meal check above is answered from one read of
  // the photoless meals here instead of one chat-wide query per file row.
  // It must still see what the same import inserted, and odd value shapes
  // still go to SQLite's own comparison.
  group('the edited-meal check, read once per import (h1213 r3db-2)', () {
    Map<String, Object?> typed(int cal, {Object corrected = 0}) => {
          'chat_id': localChatId,
          'date': '2026-07-29',
          'time': '12:00 PM',
          'timestamp': '2026-07-29T12:00:00.123456',
          'source': 'manual_text',
          'image_hash': '',
          'analysis': '{"is_food":true,"total_calories":$cal}',
          'corrected': corrected,
        };
    String file(List<Map<String, Object?>> meals) => jsonEncode({
          'format': kExportFormat,
          'version': 1,
          'tables': {'meals': meals},
        });

    for (final (label, rows) in [
      ('the plain copy first', [typed(600), typed(450, corrected: 1)]),
      ('the edited copy first', [typed(450, corrected: 1), typed(600)]),
    ]) {
      test('two copies of one typed meal in ONE file stay one meal '
          '($label)', () async {
        final summary = await daoB.importJson(file(rows));
        expect(summary.added['meals'], 1);
        expect(summary.skipped['meals'], 1,
            reason: 'the second row sees the meal this import just added');
        expect(await daoB.mealsBetween('2026-07-01', '2026-07-31'),
            hasLength(1));
      });
    }

    test('a chat_id written as text still finds the edited meal here',
        () async {
      await daoB.importJson(file([typed(450, corrected: 1)]));
      // "1" is read as the number 1.0, which only SQLite's comparison
      // matches to the stored integer 1.
      final summary =
          await daoB.importJson(file([{...typed(600), 'chat_id': '1'}]));
      expect(summary.added['meals'], 0);
      expect(await daoB.mealsBetween('2026-07-01', '2026-07-31'),
          hasLength(1));
    });

    test('a row written with a text chat_id is seen by a later row of the '
        'same file', () async {
      final summary = await daoB.importJson(file([
        {...typed(450, corrected: 1), 'chat_id': '1'},
        typed(600),
      ]));
      expect(summary.added['meals'], 1);
      expect(summary.skipped['meals'], 1);
    });

    test('an edit on a DIFFERENT timestamp is a different meal', () async {
      await daoB.importJson(file([typed(450, corrected: 1)]));
      final summary = await daoB.importJson(file([
        {...typed(600), 'timestamp': '2026-07-29T12:00:00.123457'},
      ]));
      expect(summary.added['meals'], 1);
    });
  });

  test('an import landing MID-ANALYSIS does not double the photo meal',
      () async {
    // The reinstall sequence: 监控相册 is flipped on, backfillScan reserves
    // h1 ('processing') and awaits the analyzer for 10–60 s, and the user
    // pastes the backup from the same Settings screen in that gap. The
    // import lands A's meal for h1 (no meals row had the hash yet) and
    // skips the exported ledger row (our 'processing' row exists). The
    // pipeline's saveMeal(markStatus: saved) must then recognise the
    // imported row instead of inserting a second one (2026-10-07).
    await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
    expect((await daoB.reservePhotoHash('h1', source: MealSource.appWatch)).kind,
        PhotoReservation.reserved);
    final summary = await daoB.importJson(await daoA.exportJson());
    expect(summary.added['meals'], 1);
    expect(summary.skipped['photo_ingestions'], 1,
        reason: 'the live processing row is kept, not overwritten');

    // The analysis finishes: the pipeline saves with the 'saved' mark.
    final id = await seed(daoB, date: '2026-07-29', cal: 590, hash: 'h1');
    final rows = await dbB
        .query('meals', where: 'image_hash = ?', whereArgs: ['h1']);
    expect(rows, hasLength(1), reason: 'one photo, one meal');
    expect(id, rows.single['id'],
        reason: 'the pipeline gets the imported row\'s id back');
    final ledger = await dbB.query('photo_ingestions',
        where: 'image_hash = ?', whereArgs: ['h1']);
    expect(ledger.single['status'], 'saved');
    expect(ledger.single['meal_id'], id);
  });

  // h1213 r3db-1 review: the same import, but the analysis then fails or
  // answers not food. The run's verdict lands after the import, so the
  // import's repair never saw it; it yields to the imported meal at the
  // write, or Photo Coverage listed a photo that is on Today under
  // "Failed" (whose Retry is refused as already logged) or "Judged not
  // food" until some later import.
  for (final verdict in [IngestionStatus.skipped, IngestionStatus.failed]) {
    test('an import landing MID-ANALYSIS, then a ${verdict.name} verdict: '
        'the photo names the imported meal (h1213 r3db-1 review)', () async {
      await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
      final held =
          await daoB.reservePhotoHash('h1', source: MealSource.appWatch);
      expect(held.kind, PhotoReservation.reserved);
      final payload = await daoA.exportJson();
      expect((await daoB.importJson(payload)).added['meals'], 1);

      // Another run's stamp still settles nothing, meal or not.
      await expectLater(
          daoB.markPhotoHash('h1', verdict, ownerStamp: 'not-the-stamp'),
          throwsA(isA<ReservationLost>()));
      expect((await daoB.photoStatus('h1'))?.status,
          IngestionStatus.processing);

      await daoB.markPhotoHash('h1', verdict, ownerStamp: held.stamp);
      final meal = await dbB
          .query('meals', where: 'image_hash = ?', whereArgs: ['h1']);
      expect(meal, hasLength(1));
      final status = await daoB.photoStatus('h1');
      expect(status?.status, IngestionStatus.saved,
          reason: 'the imported meal is on Today; a ${verdict.name} row '
              'files it under the wrong Photo Coverage heading');
      expect(status?.mealId, meal.single['id']);
      final before = await dbB.query('photo_ingestions');
      await daoB.importJson(payload);
      expect(await dbB.query('photo_ingestions'), before,
          reason: 'the state no longer waits for a later import');
    });
  }

  // h1213 r4regress-2: the automatic leftover verdict is the third writer
  // of a held 'skipped' row. The same import lands, then the run's model
  // answers "leftovers of lunch": the deduction still lands on lunch, and
  // the photo names the meal the import brought. Written (skipped, no
  // meal), Photo Coverage counted a photo whose meal is on Today as a
  // leftover instead of logged, and deleting lunch then tombstoned it
  // 'deleted', which no import repairs.
  test('an import landing MID-ANALYSIS, then a leftover verdict: the photo '
      'names the imported meal, also after the cut meal is deleted '
      '(h1213 r4regress-2)', () async {
    final lunch =
        await seed(daoB, date: '2026-07-29', cal: 800, hash: 'lunch');
    await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
    final held =
        await daoB.reservePhotoHash('h1', source: MealSource.appWatch);
    expect(held.kind, PhotoReservation.reserved);
    final payload = await daoA.exportJson();
    expect((await daoB.importJson(payload)).added['meals'], 1);
    const cut = {
      'is_food': true,
      'total_calories': 600,
      'leftover': {'leftover_photo_md5': 'h1'},
    };
    Future<num?> lunchKcal() async =>
        (await daoB.mealSnapshot(lunch))!.meal.analysis['total_calories']
            as num?;

    // Another run's stamp still settles nothing and cuts nothing.
    await expectLater(
        daoB.applyLeftoverVerdict('h1', lunch, cut,
            ownerStamp: 'not-the-stamp'),
        throwsA(isA<ReservationLost>()));
    // A meal that changed since the run read it rolls the settle back
    // with the deduction: the photo stays held for the re-based retry.
    expect(
        await daoB.applyLeftoverVerdict('h1', lunch, cut,
            ownerStamp: held.stamp, expectedRaw: '{"stale":true}'),
        isFalse);
    expect((await daoB.photoStatus('h1'))?.status,
        IngestionStatus.processing);
    expect(await lunchKcal(), 800);

    expect(
        await daoB.applyLeftoverVerdict('h1', lunch, cut,
            ownerStamp: held.stamp),
        isTrue);
    expect(await lunchKcal(), 600, reason: 'the deduction lands');
    final meal =
        await dbB.query('meals', where: 'image_hash = ?', whereArgs: ['h1']);
    expect(meal, hasLength(1));
    var status = await daoB.photoStatus('h1');
    expect(status?.status, IngestionStatus.saved,
        reason: "the photo's own meal is on Today; the import's own repair "
            'writes the same row as (saved, that meal)');
    expect(status?.mealId, meal.single['id']);
    final before = await dbB.query('photo_ingestions');
    await daoB.importJson(payload);
    expect(await dbB.query('photo_ingestions'), before,
        reason: 'the state no longer waits for a later import');

    await daoB.deleteMeal(lunch);
    status = await daoB.photoStatus('h1');
    expect(status?.status, IngestionStatus.saved,
        reason: "the photo's own meal is still on Today; a 'deleted' row "
            'is never repaired by an import');
    expect(status?.mealId, meal.single['id']);
  });

  // h1213 r4regress review: the hold can also end with NO verdict. A
  // transient failure (or a deferral) releases the photo, and the next cold
  // launch's sweep releases or fails a row whose run is gone. The import
  // skipped the file's own 'saved' row (ours was there), so deleting ours
  // left the imported meal with no ledger row: Photo Coverage listed a
  // photo on Today as not logged (its Log answered "already logged"), and
  // once that meal was deleted nothing tombstoned the photo, so the scan
  // logged it again. A photo with no meal here is released (or failed) as
  // before.
  group('an import landing MID-ANALYSIS, then no verdict: the photo names '
      'the imported meal (h1213 r4regress review)', () {
    Future<String?> held(String hash, String source) async {
      final r = await daoB.reservePhotoHash(hash,
          source: source, reclaimDeliberate: source == MealSource.appPhoto);
      expect(r.kind, PhotoReservation.reserved);
      return r.stamp;
    }

    Future<void> importA() async {
      expect((await daoB.importJson(await daoA.exportJson())).added['meals'],
          1);
    }

    Future<void> expectNamesImportedMeal() async {
      final meal =
          await dbB.query('meals', where: 'image_hash = ?', whereArgs: ['h1']);
      expect(meal, hasLength(1));
      final status = await daoB.photoStatus('h1');
      expect(status?.status, IngestionStatus.saved,
          reason: 'the imported meal is on Today');
      expect(status?.mealId, meal.single['id']);
      // The user deletes that meal: the photo is tombstoned, so the scan
      // does not log it again.
      await daoB.deleteMeal(meal.single['id'] as int);
      expect((await daoB.photoStatus('h1'))?.status, IngestionStatus.deleted);
      expect(
          (await daoB.reservePhotoHash('h1', source: MealSource.appWatch))
              .kind,
          PhotoReservation.claimed);
    }

    test('released after a transient failure', () async {
      await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
      final stamp = await held('h1', MealSource.appWatch);
      await importA();

      // Another run's stamp still releases nothing, meal or not.
      await expectLater(
          daoB.releasePhotoHash('h1', ownerStamp: 'not-the-stamp'),
          throwsA(isA<ReservationLost>()));
      expect((await daoB.photoStatus('h1'))?.status,
          IngestionStatus.processing);

      await daoB.releasePhotoHash('h1', ownerStamp: stamp);
      final library = FakePhotoLibrary()
        ..assets = [
          FakeAsset('a1', 'IMG_1.jpg', DateTime(2026, 7, 29, 12), bytesOf(1))
        ];
      final report = await CoverageAuditor(
              library: library,
              dao: daoB,
              hasher: (bytes) async => 'h${bytes.first}',
              clock: () => now)
          .audit(lookbackDays: 7);
      expect(report.logged.map((i) => i.assetId).toList(), ['a1']);
      expect(report.missing, isEmpty);
      await expectNamesImportedMeal();
    });

    test('released without a stamp (Leftovers lets go of a run that holds '
        'the photo)', () async {
      await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
      await held('h1', MealSource.appWatch);
      await held('h2', MealSource.appWatch);
      await importA();
      await daoB.releasePhotoHash('h1');
      await daoB.releasePhotoHash('h2');
      expect(await daoB.photoStatus('h2'), isNull);
      await expectNamesImportedMeal();
    });

    // [source] and how long after the hold the sweep runs pick which of
    // its three writes meets the row; 'h2' has no meal and goes as before.
    for (final (source, later, h2After) in [
      (MealSource.appWatch, const Duration(minutes: 25), null),
      (MealSource.appPhoto, Duration.zero, null),
      (MealSource.appPhoto, const Duration(minutes: 25),
          IngestionStatus.failed),
    ]) {
      test('the launch sweep, $source row held ${later.inMinutes} min',
          () async {
        await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
        await held('h1', source);
        await held('h2', source);
        await importA();
        await SqfliteMealsDao(dbB, clock: () => now.add(later))
            .reclaimStaleProcessing();
        expect((await daoB.photoStatus('h2'))?.status, h2After);
        await expectNamesImportedMeal();
      });
    }
  });

  test('two photoless meals in the same minute stay distinct', () async {
    // Without a photo there is no stable anchor, so date+time+analysis is
    // the fallback identity — and a coffee is not a sandwich.
    await daoA.saveMeal(Meal(
        id: 0,
        date: '2026-07-30',
        time: '08:00 AM',
        timestamp: '2026-07-30T08:00:00.000',
        source: MealSource.manualText,
        analysis: {'is_food': true, 'total_calories': 90}));
    await daoA.saveMeal(Meal(
        id: 0,
        date: '2026-07-30',
        time: '08:00 AM',
        timestamp: '2026-07-30T08:00:00.000',
        source: MealSource.manualText,
        analysis: {'is_food': true, 'total_calories': 450}));
    final summary = await daoB.importJson(await daoA.exportJson());
    expect(summary.added['meals'], 2);
  });

  group('the SAME hand-typed meal logged twice (run 7, B15)', () {
    // `time` is minute-precise and user-editable, and a hand-typed meal's
    // analysis is built deterministically from the draft, so two 'Coffee
    // 5 kcal' saves are byte-identical in date+time+analysis. Only the
    // ingestion timestamp tells them apart; import used to ignore it and
    // kept one of the two.
    final at = DateTime(2026, 10, 30, 8, 15);
    Future<void> coffee(SqfliteMealsDao dao, String ts, {String? time}) {
      final draft = MealDraft.blank(at)
        ..description = 'Coffee'
        ..calories = '5';
      return dao.saveMeal(Meal(
          id: 0,
          date: draft.dateIso,
          time: time ?? draft.time,
          timestamp: ts,
          source: MealSource.appManual,
          analysis: draft.toAnalysis()));
    }

    test('two saves in the same minute both survive the move', () async {
      await coffee(daoA, '2026-10-30T08:15:03.120000');
      await coffee(daoA, '2026-10-30T08:15:41.990000');
      final summary = await daoB.importJson(await daoA.exportJson());
      expect(summary.added['meals'], 2);
      expect(summary.skipped['meals'], 0);
      expect(await daoB.mealsBetween('2026-10-30', '2026-10-30'),
          hasLength(2));
    });

    test('two entries backdated to the same clock time both survive',
        () async {
      await coffee(daoA, '2026-10-30T09:20:00.000000', time: '08:15 AM');
      await coffee(daoA, '2026-10-30T10:21:00.000000', time: '08:15 AM');
      final summary = await daoB.importJson(await daoA.exportJson());
      expect(summary.added['meals'], 2);
    });

    test('re-importing the same file, or importing it back, adds nothing',
        () async {
      await coffee(daoA, '2026-10-30T08:15:03.120000');
      await coffee(daoA, '2026-10-30T08:15:41.990000');
      final payload = await daoA.exportJson();
      await daoB.importJson(payload);
      final again = await daoB.importJson(payload);
      expect(again.added['meals'], 0,
          reason: 're-import must never double the owner\'s calories');
      expect(again.skipped['meals'], 2);
      final back = await daoA.importJson(await daoB.exportJson());
      expect(back.added['meals'], 0);
      expect(await daoA.mealsBetween('2026-10-30', '2026-10-30'),
          hasLength(2));
    });
  });

  test('two activities on the SAME DAY both survive an import', () async {
    // The dedup key was date-only at first, which would have collapsed a
    // morning walk and an evening run into one row (review 2026-07-31).
    await daoA.saveActivity('2026-07-30', steps: 3000, activeCalories: 120);
    await daoA.saveActivity('2026-07-30', steps: 9000, activeCalories: 480);
    final summary = await daoB.importJson(await daoA.exportJson());
    expect(summary.added['activities'], 2);
    final rows = await dbB.query('activities');
    expect(rows, hasLength(2));
  });

  // No screen writes workouts or fitness_profile (they arrive in a file
  // from the server era), and no test re-imported them or manual
  // activities, so those identity rules were unpinned (review 171).
  group('workouts, activities and the fitness profile', () {
    Future<void> workout(String date, String loggedAt, String? type) =>
        dbA.insert('workouts', {
          'chat_id': localChatId,
          'date': date,
          'workout_type': type,
          'duration_min': 45,
          'logged_at': loggedAt,
        });

    test('the same file twice adds nothing, and neither does importing it '
        'back', () async {
      await workout('2026-07-30', '2026-07-30T07:00:00', 'run');
      // The same day, later: a second workout, not a copy of the first.
      await workout('2026-07-30', '2026-07-30T18:00:00', 'run');
      // The same instant, another kind: its own row too.
      await workout('2026-07-30', '2026-07-30T18:00:00', 'strength');
      // No kind at all still dedupes (NULL reads as '').
      await workout('2026-07-31', '2026-07-31T07:00:00', null);
      // Manual activities carry a NULL external_id, so no UNIQUE catches
      // a second copy: only the import's own identity does.
      await daoA.saveActivity('2026-07-30', steps: 3000, activeCalories: 120);
      await daoA.saveActivity('2026-07-30', steps: 9000, activeCalories: 480);
      await dbA.insert('fitness_profile',
          {'chat_id': localChatId, 'target_calories': 2100});
      final payload = await daoA.exportJson();

      final first = await daoB.importJson(payload);
      expect(first.added['workouts'], 4);
      expect(first.added['activities'], 2);
      expect(first.added['fitness_profile'], 1);

      final again = await daoB.importJson(payload);
      expect(again.totalAdded, 0);
      expect(again.skipped['workouts'], 4);
      expect(again.skipped['activities'], 2);
      expect(again.skipped['fitness_profile'], 1);
      expect(await dbB.query('workouts'), hasLength(4));
      expect(await dbB.query('activities'), hasLength(2));

      final back = await daoA.importJson(await daoB.exportJson());
      expect(back.totalAdded, 0);
      expect(await dbA.query('workouts'), hasLength(4));
      expect(await dbA.query('activities'), hasLength(2));
    });

    test('rows that leave out workout_type or source add nothing the second '
        'time', () async {
      // A hand-made or foreign file can leave a column out. The insert then
      // stores the schema DEFAULT ('strength', 'manual'), while the identity
      // compared '' and matched nothing, so the same file imported twice
      // added each such row twice (review 171).
      final payload = jsonEncode({
        'format': kExportFormat,
        'version': 1,
        'tables': {
          'workouts': [
            {
              'chat_id': localChatId,
              'date': '2026-07-30',
              'duration_min': 45,
              'logged_at': '2026-07-30T07:00:00',
            },
          ],
          'activities': [
            {
              'chat_id': localChatId,
              'date': '2026-07-30',
              'active_calories': 300,
              'logged_at': '2026-07-30T19:00:00',
            },
          ],
        },
      });
      final first = await daoB.importJson(payload);
      expect(first.added['workouts'], 1);
      expect(first.added['activities'], 1);

      final again = await daoB.importJson(payload);
      expect(again.totalAdded, 0);
      expect(again.skipped['workouts'], 1);
      expect(again.skipped['activities'], 1);
      final workouts = await dbB.query('workouts');
      final activities = await dbB.query('activities');
      expect(workouts, hasLength(1));
      expect(activities, hasLength(1));
      // What lands is the schema's default, as before.
      expect(workouts.single['workout_type'], 'strength');
      expect(activities.single['source'], 'manual');
    });

    test('an imported profile never replaces the one already here',
        () async {
      await dbA.insert('fitness_profile',
          {'chat_id': localChatId, 'target_calories': 2500});
      await dbB.insert('fitness_profile',
          {'chat_id': localChatId, 'target_calories': 2000});
      final summary = await daoB.importJson(await daoA.exportJson());
      expect(summary.added['fitness_profile'], 0);
      expect(summary.skipped['fitness_profile'], 1);
      expect((await dbB.query('fitness_profile')).single['target_calories'],
          2000);
    });
  });

  test('a row rejected by SQLite counts as skipped, never as added',
      () async {
    // INSERT OR IGNORE swallows constraint violations and returns 0
    // instead of throwing, so an unconditional counter reported rows that
    // never landed — and this summary is the user's only evidence the
    // transfer worked.
    final payload = jsonEncode({
      'format': kExportFormat,
      'version': 1,
      'tables': {
        'meals': [
          // NOT NULL violations: no date/time/timestamp/analysis.
          {'chat_id': 1},
          {
            'chat_id': 1,
            'date': '2026-07-30',
            'time': '01:00 PM',
            'timestamp': '2026-07-30T13:00:00.000',
            'source': 'app_photo',
            'image_hash': 'good',
            'analysis': '{"is_food":true,"total_calories":300}',
          },
        ]
      },
    });
    final summary = await daoB.importJson(payload);
    expect(summary.added['meals'], 1);
    expect(summary.skipped['meals'], 1);
    expect(await daoB.mealsBetween('2026-07-01', '2026-07-31'), hasLength(1));
  });

  group('a long file is counted exactly: rows that repeat, rows that do not '
      'fit, and the same file again', () {
    // The photo ledger and the body tables are imported some hundred rows
    // to a database call, so a repeat can fall in the same call as its
    // first copy or in a later one, and a row that does not fit has good
    // ones on both sides. The counts are the user's only proof that a
    // transfer worked.
    String day(int i) => isoDate(DateTime.utc(2020).add(Duration(days: i)));
    String file(String table, List<Map<String, Object?>> rows) => jsonEncode({
          'format': kExportFormat,
          'version': kExportVersion,
          'tables': {table: rows},
        });
    final makers = <String, Map<String, Object?> Function(int key, String mark)>{
      'photo_ingestions': (key, mark) => {
            'chat_id': localChatId,
            'image_hash': 'photo$key',
            'first_seen_at': '2026-07-30T12:00:00.000',
            'last_seen_at': '2026-07-30T12:00:05.000',
            'source': mark,
            'status': 'skipped',
            'meal_id': key,
          },
      'body_weight': (key, mark) => {
            'id': key,
            'chat_id': localChatId,
            'date': day(key),
            'weight_kg': 72.4,
            'source': 'manual',
            'note': mark,
            'logged_at': '${day(key)}T07:00:00.000',
          },
      'body_measurements': (key, mark) => {
            'id': key,
            'chat_id': localChatId,
            'date': day(key),
            'waist_cm': 80.5,
            'note': mark,
            'logged_at': '${day(key)}T07:00:00.000',
          },
    };

    for (final MapEntry(key: table, value: row) in makers.entries) {
      final (keyColumn, stamp, mark) = table == 'photo_ingestions'
          ? ('image_hash', 'first_seen_at', 'source')
          : ('date', 'logged_at', 'note');
      // Rows that are skipped, each on a photo or a day of its own.
      final doesNotFit = <Map<String, Object?> Function(int key)>[
        (_) => {},
        (key) => {...row(key, 'bad'), keyColumn: null},
        (key) => {...row(key, 'bad'), stamp: null},
        (key) => row(key, 'bad')..remove(stamp),
        (key) => {...row(key, 'bad'), keyColumn: ['a list']},
        (key) => {...row(key, 'bad'), 'chat_id': 'me'},
        (key) => {...row(key, 'bad'), 'a_later_column': 1},
        // SQLite fails on this one (the trigger below), as it might on a
        // row nobody thought of.
        (key) => row(key, 'an error'),
        if (keyColumn == 'date')
          (key) => {...row(key, 'bad'), 'date': '2026-02-30'},
      ];

      for (final android in [false, true]) {
        test('$table${android ? ', with the ids Android gives' : ''}',
            () async {
          final dao = android
              ? SqfliteMealsDao(_AndroidDatabase(dbB), clock: () => now)
              : daoB;
          await dbB.execute('CREATE TRIGGER refuse BEFORE INSERT ON $table '
              "WHEN NEW.$mark = 'an error' "
              "BEGIN SELECT RAISE(ABORT, 'refused'); END");
          final rows = <Map<String, Object?>>[];
          final keys = <int>{};
          for (var i = 0; rows.length < 1000; i++) {
            for (final key in [4 * i, 4 * i + 1, 4 * i + 2]) {
              rows.add(row(key, 'first'));
              keys.add(key);
            }
            // One of these three again, one from half as far into the file,
            // and one that does not fit.
            rows
              ..add(row(4 * i + 1, 'again'))
              ..add(row(i ~/ 2 * 4, 'again'))
              ..add(doesNotFit[i % doesNotFit.length](4 * i + 3));
          }

          final first = await dao.importJson(file(table, rows));
          expect(first.added[table], keys.length);
          expect(first.skipped[table], rows.length - keys.length);
          final stored = await dbB.query(table, orderBy: 'rowid');
          expect([for (final r in stored) r[keyColumn]],
              [for (final key in keys) row(key, 'first')[keyColumn]]);
          expect({for (final r in stored) r[mark]}, {'first'},
              reason: 'the first copy in the file is the one that stays');

          final again = await dao.importJson(file(table, rows));
          expect(again.added[table], 0);
          expect(again.skipped[table], rows.length);
          expect(await dbB.query(table, orderBy: 'rowid'), stored);
        });
      }

      if (keyColumn != 'date') continue;
      // An old phone's export: the rows an import of 1.9.0 or before stored
      // without their zeros come first, the user's own entries after them.
      test('$table, days in both spellings: the entry written in full is the '
          "day's, however far into the file it is", () async {
        final days = [
          for (var i = 0; i < 1000; i++)
            if (day(i).contains('-0')) i,
        ];
        final own = [for (final i in days) if (i.isEven) i];
        final rows = [
          for (final i in days)
            {...row(i, 'no zeros'), 'date': day(i).replaceAll('-0', '-')},
          for (final i in own) row(i, 'in full'),
        ];

        final first = await daoB.importJson(file(table, rows));
        expect(first.added[table], days.length);
        expect(first.skipped[table], own.length);
        final stored = {
          for (final r in await dbB.query(table)) r['date']: r[mark],
        };
        expect(stored, {
          for (final i in days) day(i): i.isEven ? 'in full' : 'no zeros',
        });

        final again = await daoB.importJson(file(table, rows));
        expect(again.added[table], 0);
        expect(again.skipped[table], rows.length);
      });
    }
  });

  group('one badly typed value skips its row, never the whole import', () {
    // importJson's own rule: a row that does not fit is skipped, never
    // fatal. The lookups BEFORE the insert (is it here already, was it
    // deleted here) and the picture rows ran outside the per-row try, so
    // one wrongly typed value in a hand-made or foreign file threw out of
    // the transaction: not even the good rows landed, and Settings said
    // the import failed (review 171).
    Map<String, Object?> lunch(String hash) => {
          'chat_id': localChatId,
          'date': '2026-07-30',
          'time': '01:00 PM',
          'timestamp': '2026-07-30T13:00:00.000',
          'source': 'app_photo',
          'image_hash': hash,
          'analysis': '{"is_food":true,"total_calories":300}',
        };
    String file(Map<String, Object?> tables) => jsonEncode(
        {'format': kExportFormat, 'version': 1, 'tables': tables});

    test('a meal whose image_hash is a number', () async {
      final summary = await daoB.importJson(file({
        'meals': [
          {...lunch('bad'), 'image_hash': 12345},
          lunch('good'),
        ],
      }));
      expect(summary.added['meals'], 1);
      expect(summary.skipped['meals'], 1);
      final meals = await daoB.mealsBetween('2026-07-01', '2026-07-31');
      expect(meals.single.imageHash, 'good');
    });

    test('a weigh-in whose date is a list', () async {
      final summary = await daoB.importJson(file({
        'meals': [lunch('good')],
        'body_weight': [
          {
            'chat_id': localChatId,
            'date': ['2026-07-30'],
            'weight_kg': 72.4,
            'logged_at': '2026-07-30T08:00:00',
          },
          {
            'chat_id': localChatId,
            'date': '2026-07-31',
            'weight_kg': 72.1,
            'logged_at': '2026-07-31T08:00:00',
          },
        ],
      }));
      expect(summary.added['meals'], 1);
      expect(summary.added['body_weight'], 1);
      expect(summary.skipped['body_weight'], 1);
      expect(await daoB.listBodyWeights('2026-07-01', '2026-07-31'),
          hasLength(1));
    });

    test('a picture whose image_hash is a number', () async {
      final summary = await daoB.importJson(file({
        'meals': [lunch('good')],
        'meal_thumbs': [
          {
            'chat_id': localChatId,
            'image_hash': 12345,
            'jpeg_b64': base64Encode([0xFF, 0xD8, 0xFF, 0xD9]),
          },
        ],
      }));
      expect(summary.added['meals'], 1);
      expect(summary.thumbsAdded, 0);
      expect(summary.thumbsSkipped, 1);
    });

    // SQLite keeps text that does not read as a number in a number column
    // as it is, so these rows were ADDED, and every later read threw on
    // them: that day's meals, or the whole Body tab (2026-12-12).
    test('a meal whose corrected is the text "true"', () async {
      final summary = await daoB.importJson(file({
        'meals': [
          {...lunch('bad'), 'corrected': 'true'},
          lunch('good'),
        ],
      }));
      expect(summary.added['meals'], 1);
      expect(summary.skipped['meals'], 1);
      final meals = await daoB.mealsBetween('2026-07-30', '2026-07-30');
      expect(meals.single.imageHash, 'good');
    });

    test('a weigh-in of "72.4 kg" and girths of "80cm"', () async {
      Map<String, Object?> day(String date, Map<String, Object?> values) =>
          {
            'chat_id': localChatId,
            'date': date,
            ...values,
            'logged_at': '${date}T08:00:00',
          };
      final summary = await daoB.importJson(file({
        'body_weight': [
          day('2026-07-30', {'weight_kg': '72.4 kg'}),
          day('2026-07-31', {'weight_kg': 72.1}),
        ],
        'body_measurements': [
          day('2026-07-30', {'waist_cm': '80cm'}),
          day('2026-07-31', {'waist_cm': 80.5, 'hip_cm': ''}),
          day('2026-08-01', {'waist_cm': 80.0, 'chest_cm': null}),
        ],
      }));
      expect(summary.added['body_weight'], 1);
      expect(summary.skipped['body_weight'], 1);
      expect(summary.added['body_measurements'], 1);
      expect(summary.skipped['body_measurements'], 2);
      final weights = await daoB.listBodyWeights('2026-07-01', '2026-08-31');
      expect([for (final w in weights) (w.date, w.kg)], [('2026-07-31', 72.1)]);
      final girths =
          await daoB.listBodyMeasurements('2026-07-01', '2026-08-31');
      expect([for (final m in girths) (m.date, m.waistCm, m.chestCm)],
          [('2026-08-01', 80.0, null)]);
    });

    test('a number written as text is stored as that number, and true or '
        'false as 1 or 0, so a second import still adds nothing', () async {
      final payload = file({
        'meals': [
          {...lunch('h1'), 'corrected': true},
          {...lunch('h2'), 'corrected': '0'},
        ],
        'body_weight': [
          {
            'chat_id': '1',
            'date': '2026-07-30',
            'weight_kg': ' 72.4 ',
            'logged_at': '2026-07-30T08:00:00',
          },
        ],
        'activities': [
          {
            'chat_id': localChatId,
            'date': '2026-07-30',
            'active_calories': '300',
            'distance_km': '5.2e0',
            'logged_at': '2026-07-30T19:00:00',
          },
        ],
      });
      final summary = await daoB.importJson(payload);
      expect(summary.added['meals'], 2);
      expect(summary.added['body_weight'], 1);
      expect(summary.added['activities'], 1);
      final meals = await daoB.mealsBetween('2026-07-30', '2026-07-30');
      expect({for (final m in meals) m.imageHash: m.corrected},
          {'h1': true, 'h2': false});
      final weights = await daoB.listBodyWeights('2026-07-01', '2026-07-31');
      expect(weights.single.kg, 72.4);
      final activity = (await dbB.query('activities')).single;
      expect(activity['active_calories'], 300);
      expect(activity['distance_km'], 5.2);

      final again = await daoB.importJson(payload);
      expect(again.totalAdded, 0);
    });
  });

  group('a number too large to be finite (1e999)', () {
    // jsonDecode reads a JSON number past ~1.8e308 as Infinity, and SQLite
    // stored it: from then on jsonEncode threw on that row, so every export
    // and every iCloud Backup run failed, and activities and the profile
    // have no screen to delete the row from (2026-12-12). Written by hand:
    // jsonEncode cannot write 1e999, a hand edit or another tool can.
    String file(String tables) =>
        '{"format":"$kExportFormat","version":2,"tables":{$tables}}';
    const lunch = '"meals":[{"chat_id":1,"date":"2026-07-30",'
        '"time":"01:00 PM","timestamp":"2026-07-30T13:00:00.000",'
        '"source":"app_photo","image_hash":"good",'
        r'"analysis":"{\"is_food\":true,\"total_calories\":300}"}]';

    test('skips its row; the rest lands and the log still exports',
        () async {
      final summary = await daoB.importJson(file('$lunch,'
          '"body_weight":['
          '{"chat_id":1,"date":"2026-07-30","weight_kg":1e999,'
          '"logged_at":"2026-07-30T08:00:00"},'
          '{"chat_id":1,"date":"2026-07-31","weight_kg":72.1,'
          '"logged_at":"2026-07-31T08:00:00"}],'
          '"activities":[{"chat_id":1,"date":"2026-07-30",'
          '"active_calories":-1e999,"logged_at":"2026-07-30T19:00:00"}],'
          '"fitness_profile":[{"chat_id":1,"height_cm":1e999}]'));
      expect(summary.added['meals'], 1);
      expect(summary.added['body_weight'], 1);
      expect(summary.skipped['body_weight'], 1);
      expect(summary.added['activities'], 0);
      expect(summary.skipped['activities'], 1);
      expect(summary.added['fitness_profile'], 0);
      expect(summary.skipped['fitness_profile'], 1);
      final tables = parseExportEnvelope(await daoB.exportJson()).tables;
      expect(tables['body_weight']!.single['weight_kg'], 72.1);
      expect(tables['activities'], isEmpty);
      expect(tables['fitness_profile'], isEmpty);
    });

    test('one an earlier import already stored is exported as null',
        () async {
      await dbB.insert('activities', {
        'chat_id': localChatId,
        'date': '2026-07-30',
        'active_calories': double.infinity,
        'logged_at': '2026-07-30T19:00:00',
      });
      await dbB.insert('fitness_profile',
          {'chat_id': localChatId, 'height_cm': double.negativeInfinity});
      final tables = parseExportEnvelope(await daoB.exportJson()).tables;
      expect(tables['activities']!.single['active_calories'], isNull);
      expect(tables['activities']!.single['date'], '2026-07-30');
      expect(tables['fitness_profile']!.single['height_cm'], isNull);
    });
  });

  group('refusal', () {
    test('non-JSON, wrong format tag, and missing tables all throw',
        () async {
      await expectLater(
          daoB.importJson('hello'), throwsA(isA<FormatException>()));
      await expectLater(
          daoB.importJson(jsonEncode({'format': 'someone_elses_app'})),
          throwsA(isA<FormatException>()));
      await expectLater(
          daoB.importJson(jsonEncode(
              {'format': kExportFormat, 'version': 1, 'tables': 'nope'})),
          throwsA(isA<FormatException>()));
      expect(await daoB.mealsBetween('2026-01-01', '2026-12-31'), isEmpty,
          reason: 'a refused import writes NOTHING');
    });

    test('a NEWER export version still imports (forward tolerance)',
        () async {
      await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
      final envelope =
          jsonDecode(await daoA.exportJson()) as Map<String, dynamic>;
      envelope['version'] = 99;
      (envelope['tables'] as Map)['some_future_table'] = [
        {'whatever': 1}
      ];
      final summary = await daoB.importJson(jsonEncode(envelope));
      expect(summary.added['meals'], 1,
          reason: 'a user mid-upgrade must not be stranded');
    });

    test('a row that carries a COLUMN this version lacks is skipped whole',
        () async {
      // The documented rule (APP_PORT_SPEC.md, Data IMPORT; kExportFormat).
      // Leaving the column out instead would import a newer version's row
      // without whatever that column means (a soft-delete flag would bring
      // a deleted meal back), so that is decided with the release that
      // first adds a column to an export table (2026-12-12).
      await seed(daoA, date: '2026-07-28', cal: 410);
      await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
      final envelope =
          jsonDecode(await daoA.exportJson()) as Map<String, dynamic>;
      envelope['version'] = kExportVersion + 1;
      for (final row in (envelope['tables'] as Map)['meals'] as List) {
        (row as Map)['added_later'] = 1;
      }
      final summary = await daoB.importJson(jsonEncode(envelope));
      expect(summary.added['meals'], 0);
      expect(summary.skipped['meals'], 2);
      expect(summary.added['photo_ingestions'], 1,
          reason: 'the other tables still import');
    });

    test('a row with junk columns is skipped, not fatal', () async {
      final payload = jsonEncode({
        'format': kExportFormat,
        'version': 1,
        'exported_at': '2026-07-31T10:00:00.000',
        'tables': {
          'meals': [
            {'not_a_column': 'x'},
            {
              'chat_id': 0,
              'date': '2026-07-30',
              'time': '01:00 PM',
              'timestamp': '2026-07-30T13:00:00.000',
              'source': 'app_photo',
              'image_hash': 'ok',
              'analysis': '{"is_food":true,"total_calories":300}',
            },
          ]
        },
      });
      final summary = await daoB.importJson(payload);
      expect(summary.added['meals'], 1, reason: 'the good row lands');
      expect(summary.skipped['meals'], 1, reason: 'the junk row does not');
    });
  });

  // Hunt r3import-1 (2026-12-13). sqflite writes each key of an insert's
  // map into the statement as it is (it quotes only SQL keywords), and a
  // key with no column used to reach the insert, for SQLite to refuse. A
  // key is SQL text there: one crafted row in a file copied or rewrote
  // every meal on the phone. And a key matched its column whatever its
  // case, while the id scrub matched 'id' exactly: 'ID' chose the meal's
  // id (at the int64 maximum no meal could be saved again, for good:
  // AUTOINCREMENT keeps it), and 'MEAL_ID' a ledger row's meal link.
  group("a file's keys never become SQL (hunt r3import-1)", () {
    String file(String table, List<Map<String, Object?>> rows) => jsonEncode({
          'format': kExportFormat,
          'version': kExportVersion,
          'exported_at': '2026-07-31T10:00:00.000',
          'tables': {table: rows},
        });

    Future<List<num>> calories() async => [
          for (final m in await daoB.mealsBetween('2026-07-01', '2026-07-31'))
            m.analysis['total_calories'] as num,
        ]..sort();

    Map<String, Object?> textMeal(int cal) => {
          'chat_id': localChatId,
          'date': '2026-07-29',
          'time': '12:00 PM',
          'timestamp': '2026-07-29T12:00:00.000',
          'source': 'app_manual',
          'analysis': '{"is_food":true,"total_calories":$cal}',
        };

    setUp(() async {
      await seed(daoB, date: '2026-07-30', cal: 640, hash: 'h1');
      await seed(daoB, date: '2026-07-30', time: '01:00 PM', cal: 300);
    });

    test('a key that is SQL does not copy the meals here', () async {
      const key = 'chat_id, date, time, timestamp, analysis) '
          'SELECT chat_id, date, time, timestamp, analysis FROM meals '
          'WHERE ? --';
      final summary = await daoB.importJson(file('meals', [
        {key: 1}
      ]));
      expect(await calories(), [300, 640],
          reason: 'every meal here was copied: the day counted twice');
      expect(summary.added['meals'], 0);
      expect(summary.skipped['meals'], 1);
    });

    test('a key that is SQL does not rewrite the meals here', () async {
      const key = 'chat_id, date, time, timestamp, analysis, id) '
          'SELECT chat_id, date, time, timestamp, ?, id FROM meals '
          'WHERE true ON CONFLICT(id) DO UPDATE SET '
          'analysis = excluded.analysis --';
      final summary = await daoB.importJson(file('meals', [
        {key: '{"is_food":true,"total_calories":0}'}
      ]));
      expect(await calories(), [300, 640],
          reason: 'the import set every meal here to 0 kcal');
      expect(summary.skipped['meals'], 1);
    });

    test("an 'ID' key never sets the meal's id, and meals can still be "
        'saved afterwards', () async {
      const int64Max = 9223372036854775807;
      final summary = await daoB.importJson(file('meals', [
        {'ID': int64Max, ...textMeal(100)},
      ]));
      expect(summary.added['meals'], 1,
          reason: 'the id is dropped as "id" is; the meal lands');
      final ids = [for (final r in await dbB.query('meals')) r['id']];
      expect(ids, isNot(contains(int64Max)));
      // At the int64 maximum every later save failed with SQLITE_FULL.
      await seed(daoB, date: '2026-07-31', cal: 200);
      expect(await calories(), [100, 200, 300, 640]);
    });

    test("a 'MEAL_ID' key never links a photo to the file's meal id",
        () async {
      // The ledger row comes before the scrub's own 'meal_id' key, so
      // SQLite took the file's 999 (it keeps the first of two).
      final payload = jsonEncode({
        'format': kExportFormat,
        'version': kExportVersion,
        'exported_at': '2026-07-31T10:00:00.000',
        'tables': {
          'meals': [
            {...textMeal(410), 'image_hash': 'h9', 'source': 'app_photo'},
          ],
          'photo_ingestions': [
            {
              'MEAL_ID': 999,
              'chat_id': localChatId,
              'image_hash': 'h9',
              'first_seen_at': '2026-07-29T12:00:00.000',
              'last_seen_at': '2026-07-29T12:00:00.000',
              'source': 'app_photo',
              'status': 'saved',
            }
          ],
        },
      });
      await daoB.importJson(payload);
      final local = await dbB
          .query('meals', where: 'image_hash = ?', whereArgs: ['h9']);
      final ledger = await dbB.query('photo_ingestions',
          where: 'image_hash = ?', whereArgs: ['h9']);
      expect(ledger.single['meal_id'], local.single['id'],
          reason: 'the link is the LOCAL meal, never the 999 of the file');
    });

    test('a key that is a column only with a space or a quote, or a row '
        'that names a column twice, is skipped', () async {
      final summary = await daoB.importJson(file('meals', [
        {' id': 7, ...textMeal(101)},
        {...textMeal(102)}
          ..remove('date')
          ..['date '] = '2026-07-29',
        {...textMeal(103)}
          ..remove('date')
          ..['date"'] = '2026-07-29',
        {...textMeal(104), 'DATE': '2026-07-28'},
      ]));
      expect(summary.added['meals'], 0);
      expect(summary.skipped['meals'], 4);
      expect(await calories(), [300, 640]);
      expect([for (final r in await dbB.query('meals')) r['id']],
          isNot(contains(7)));
    });

    test('controls: a plain column this version lacks still skips its row, '
        'and a column in capitals is still that column', () async {
      final summary = await daoB.importJson(file('meals', [
        {...textMeal(105), 'edited_at': '2026-07-30T08:00:00.000'},
        {
          for (final MapEntry(:key, :value) in textMeal(106).entries)
            key.toUpperCase(): value,
        },
      ]));
      expect(summary.added['meals'], 1);
      expect(summary.skipped['meals'], 1);
      expect(await calories(), [106, 300, 640]);
    });

    test('control: a full export moves as it did', () async {
      await seed(daoA, date: '2026-07-28', cal: 410);
      await seed(daoA, date: '2026-07-29', cal: 610, hash: 'h1');
      await seed(daoA, date: '2026-07-29', cal: 720, hash: 'h2');
      final gone = await seed(daoA, date: '2026-07-29', cal: 300, hash: 'h3');
      await daoA.deleteMeal(gone);
      await daoA.saveBodyWeight('2026-07-30', 72.4);
      await daoA.saveActivity('2026-07-30', steps: 8000, activeCalories: 300);
      final summary = await daoB.importJson(await daoA.exportJson());
      expect(summary.added, {
        'meals': 2,
        'photo_ingestions': 2,
        'body_weight': 1,
        'body_measurements': 0,
        'workouts': 0,
        'activities': 1,
        'fitness_profile': 0,
      });
      expect(summary.skipped, {
        'meals': 1,
        'photo_ingestions': 1,
        'body_weight': 0,
        'body_measurements': 0,
        'workouts': 0,
        'activities': 0,
        'fitness_profile': 0,
      });
      expect(summary.mealsSkippedDeleted, 0);
      expect(await calories(), [300, 410, 640, 720]);
    });
  });

  // Every read of a day compares its date as text, so '2026-7-3' was on no
  // day: the meal had a row of its own in History, under the text as
  // written, and was missing from Today, reports and the chart.
  group('a date written without its zeros', () {
    const dated = [
      'meals',
      'body_weight',
      'body_measurements',
      'workouts',
      'activities',
    ];

    /// One row per dated table (a photo meal and a typed one), on [date].
    Map<String, List<Map<String, Object?>>> rowsOn(Object? date) => {
          'meals': [
            {
              'chat_id': localChatId,
              'date': date,
              'time': '12:00 PM',
              'timestamp': '2026-07-03T12:00:00.000',
              'source': 'app_photo',
              'image_hash': 'h1',
              'analysis': '{"is_food":true,"total_calories":600}',
            },
            {
              'chat_id': localChatId,
              'date': date,
              'time': '12:30 PM',
              'timestamp': '2026-07-03T12:30:00.000',
              'source': 'app_manual',
              'analysis': '{"is_food":true,"total_calories":90}',
            },
          ],
          'body_weight': [
            {
              'chat_id': localChatId,
              'date': date,
              'weight_kg': 72.4,
              'logged_at': '2026-07-03T08:00:00.000',
            }
          ],
          'body_measurements': [
            {
              'chat_id': localChatId,
              'date': date,
              'waist_cm': 80,
              'logged_at': '2026-07-03T08:00:00.000',
            }
          ],
          'workouts': [
            {
              'chat_id': localChatId,
              'date': date,
              'workout_type': 'strength',
              'logged_at': '2026-07-03T18:00:00.000',
            }
          ],
          'activities': [
            {
              'chat_id': localChatId,
              'date': date,
              'source': 'manual',
              'active_calories': 300,
              'logged_at': '2026-07-03T19:00:00.000',
            }
          ],
        };

    String file(Map<String, List<Map<String, Object?>>> tables) => jsonEncode({
          'format': kExportFormat,
          'version': kExportVersion,
          'exported_at': '2026-07-31T10:00:00.000',
          'tables': tables,
        });

    Future<Map<String, List<Object?>>> storedDates() async => {
          for (final table in dated)
            table: [
              for (final r in await dbB.query(table, orderBy: 'id')) r['date'],
            ],
        };

    const onTheDay = {
      'meals': ['2026-07-03', '2026-07-03'],
      'body_weight': ['2026-07-03'],
      'body_measurements': ['2026-07-03'],
      'workouts': ['2026-07-03'],
      'activities': ['2026-07-03'],
    };

    test('every dated row is stored on its day, and the same file again '
        'adds nothing', () async {
      for (final date in ['2026-7-3', '2026-07-3', '2026-7-03']) {
        final summary = await daoB.importJson(file(rowsOn(date)));
        expect(await storedDates(), onTheDay, reason: date);
        // The first file adds them; the other two write the same day.
        expect(summary.totalAdded, date == '2026-7-3' ? 6 : 0, reason: date);
        expect(summary.totalSkipped, date == '2026-7-3' ? 0 : 6,
            reason: date);
      }
      final day = await daoB.mealsBetween('2026-07-03', '2026-07-03');
      expect([for (final m in day) m.analysis['total_calories']], [600, 90]);
      expect((await daoB.listBodyWeights('2026-07-03', '2026-07-03')).single.kg,
          72.4);
    });

    test('a date that is no calendar day skips its row, in every table',
        () async {
      for (final bad in <Object?>[
        '2026-02-30',
        '2026-7-32',
        '2026-13-1',
        '2026/7/3',
        'yesterday',
        '',
        20260703,
        null,
      ]) {
        final summary = await daoB.importJson(file(rowsOn(bad)));
        expect(summary.totalAdded, 0, reason: '$bad');
        expect(
            summary.skipped,
            {
              'meals': 2,
              for (final table in dated.skip(1)) table: 1,
            },
            reason: '$bad');
      }
      // A good row beside a bad one lands.
      final summary = await daoB.importJson(file({
        'body_weight': [
          ...rowsOn('2026-7-32')['body_weight']!,
          ...rowsOn('2026-7-3')['body_weight']!,
        ],
      }));
      expect(summary.added['body_weight'], 1);
      expect(summary.skipped['body_weight'], 1);
    });

    /// The rows of [rowsOn] stored on [db] under the date as written, as an
    /// import of 1.9.0 or before stored them.
    Future<void> storedAsWritten(String date, {Database? db}) async {
      for (final MapEntry(key: table, value: rows)
          in rowsOn(date).entries) {
        for (final row in rows) {
          await (db ?? dbB).insert(table, row);
        }
      }
    }

    /// What the new phone's (or [dao]'s) 3 July holds.
    Future<List<Object?>> kcalOnTheDay([SqfliteMealsDao? dao]) async => [
          for (final m in await (dao ?? daoB)
              .mealsBetween('2026-07-03', '2026-07-03'))
            m.analysis['total_calories'],
        ];
    Future<double> kgOnTheDay() async =>
        (await daoB.listBodyWeights('2026-07-03', '2026-07-03')).single.kg;
    Future<double?> waistOnTheDay() async =>
        (await daoB.listBodyMeasurements('2026-07-03', '2026-07-03'))
            .single
            .waistCm;

    for (final written in ['2026-7-3', '2026-07-3', '2026-07-03']) {
      test('rows an earlier version stored as written move to their day, and '
          'a file that writes it "$written" adds none a second time',
          () async {
        await storedAsWritten('2026-7-3');
        final summary = await daoB.importJson(file(rowsOn(written)));
        expect(await storedDates(), onTheDay);
        expect(summary.totalAdded, 0);
        expect(summary.totalSkipped, 6);
      });
    }

    test('they move whatever the file holds of their day', () async {
      await storedAsWritten('2026-7-3');
      await daoB.importJson(file({
        for (final table in dated) table: rowsOn('2026-07-20')[table]!,
      }));
      expect(await kcalOnTheDay(), [600, 90]);
      expect(await kgOnTheDay(), 72.4);
      expect(await waistOnTheDay(), 80);
    });

    test('a typed meal edited here since moves with its numbers, and of its '
        'copies under two such spellings one moves', () async {
      await storedAsWritten('2026-7-3');
      final typed = (await dbB.query('meals', where: 'image_hash IS NULL'))
          .single['id'] as int;
      await daoB.updateMealFields(typed,
          analysis: {'is_food': true, 'total_calories': 120});
      await dbB.insert('meals', rowsOn('2026-07-3')['meals']!.last);
      await daoB.importJson(await daoB.exportJson());
      expect(await kcalOnTheDay(), [600, 120]);
      expect((await storedDates())['meals'],
          ['2026-07-03', '2026-07-03', '2026-07-3']);
    });

    test('a weigh-in already on that day stays, whatever an earlier version '
        'stored beside it', () async {
      await daoB.saveBodyWeight('2026-07-03', 71.0);
      await storedAsWritten('2026-7-3');
      final summary = await daoB.importJson(file(rowsOn('2026-7-3')));
      expect(summary.added['body_weight'], 0);
      expect(await kgOnTheDay(), 71.0);
    });

    // The app writes every day in full, so of two entries for one day the
    // one written in full is the user's own. A file has its rows in the
    // order they were stored, the older ones first, and the first took the
    // day: on the new phone the user's own entry was gone.
    test('a file with a day in both spellings: the entry written in full is '
        'the day\'s (an old phone\'s export on a new one)', () async {
      await storedAsWritten('2026-7-3', db: dbA);
      await daoA.saveBodyWeight('2026-07-03', 71.0);
      await daoA.saveBodyMeasurements('2026-07-03', waistCm: 85);
      final summary = await daoB.importJson(await daoA.exportJson());
      expect(await kgOnTheDay(), 71.0);
      expect(await waistOnTheDay(), 85);
      expect(await storedDates(), onTheDay);
      expect(summary.skipped['body_weight'], 1);
      expect(summary.skipped['body_measurements'], 1);
    });

    test('an entry the file has for that day in full goes before one an '
        'earlier version stored here as written, which stays as it is',
        () async {
      await storedAsWritten('2026-7-3');
      final theirs = rowsOn('2026-07-03');
      await daoB.importJson(file({
        'body_weight': [
          {...theirs['body_weight']!.single, 'weight_kg': 71.0}
        ],
        'body_measurements': [
          {...theirs['body_measurements']!.single, 'waist_cm': 85}
        ],
      }));
      expect(await kgOnTheDay(), 71.0);
      expect(await waistOnTheDay(), 85);
      expect((await storedDates())['body_weight'], ['2026-7-3', '2026-07-03']);
    });

    // 1.9.0 imported a file with such dates and then its corrected copy:
    // the typed meal, the workout and the activity are here twice, once on
    // no day. Moved as well, they would count twice.
    group('a row that is on its day already is not moved onto it', () {
      setUp(() async {
        await storedAsWritten('2026-7-3');
        final corrected = rowsOn('2026-07-03');
        await dbB.insert('meals', corrected['meals']!.last);
        await dbB.insert('workouts', corrected['workouts']!.single);
        await dbB.insert('activities', corrected['activities']!.single);
        // One only the first file had.
        await dbB.insert('meals', {
          ...rowsOn('2026-7-3')['meals']!.last,
          'timestamp': '2026-07-03T19:00:00.000',
          'analysis': '{"is_food":true,"total_calories":700}',
        });
      });

      Future<List<int>> onTheDayIn(List<String> tables) async => [
            for (final table in tables)
              (await dbB.query(table,
                      where: 'date = ?', whereArgs: ['2026-07-03']))
                  .length,
          ];

      test('by an import of this phone\'s own export, nor on a new phone',
          () async {
        final export = await daoB.exportJson();
        final summary = await daoB.importJson(export);
        expect(summary.totalAdded, 0);
        expect(await kcalOnTheDay(), [600, 90, 700]);
        expect(await onTheDayIn(['workouts', 'activities']), [1, 1]);
        await daoA.importJson(export);
        expect(await kcalOnTheDay(daoA), [600, 90, 700]);
      });

      test('by the first file, or the corrected one, again', () async {
        for (final written in ['2026-7-3', '2026-07-03']) {
          final summary = await daoB.importJson(file(rowsOn(written)));
          expect(summary.totalAdded, 0, reason: written);
          expect(await kcalOnTheDay(), [600, 90, 700], reason: written);
          expect(await onTheDayIn(['workouts', 'activities']), [1, 1],
              reason: written);
        }
      });

      test('nor when the one on the day was edited, or moved to another day, '
          'since', () async {
        final typed = (await dbB.query('meals',
                where: "date = '2026-07-03' AND image_hash IS NULL"))
            .single['id'] as int;
        await daoB.updateMealFields(typed,
            analysis: {'is_food': true, 'total_calories': 120});
        await daoB.importJson(await daoB.exportJson());
        expect(await kcalOnTheDay(), [600, 120, 700]);
        await daoB.updateMealFields(typed, date: '2026-07-04');
        await daoB.importJson(await daoB.exportJson());
        expect(await kcalOnTheDay(), [600, 700]);
      });
    });

    test('a row stored here that names no day, or holds a badly typed '
        'value, stays as it is and stops nothing', () async {
      await storedAsWritten('2026/7/3');
      // On the phone, an import before 2026-12-12 stored a list as bytes.
      await dbB.insert('meals', {
        ...rowsOn('2026-7-3')['meals']!.last,
        'image_hash': Uint8List.fromList([1, 2]),
      });
      final summary = await daoB.importJson(file(rowsOn('2026-7-3')));
      expect(await kcalOnTheDay(), [90]);
      expect((await storedDates())['meals'],
          ['2026/7/3', '2026/7/3', '2026-7-3', '2026-07-03']);
      // The photo's meal is here already, on whatever day.
      expect(summary.totalAdded, 5);
    });
  });

  group('a large export (a year of meals)', () {
    test('decodes off the UI isolate and imports every row', () async {
      for (var d = 0; d < 365; d++) {
        // Day d through the CONSTRUCTOR: adding d x 24 h from local midnight
        // repeats the day DST ends and skips the day it starts, so a "year
        // of meals" was 364 distinct dates on a US or EU machine and 365 in
        // UTC (CI).
        final date = DateTime(2025, 8, 1 + d);
        final iso = '${date.year.toString().padLeft(4, '0')}-'
            '${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}';
        for (var m = 0; m < 3; m++) {
          await daoA.saveMeal(Meal(
            id: 0,
            date: iso,
            time: '0${m + 7}:00 AM',
            timestamp: '${iso}T0${m + 7}:00:00.000',
            source: MealSource.appPhoto,
            imageHash: 'h$d-$m',
            analysis: {
              'is_food': true,
              'meal_description': '番茄炒蛋盖饭 $d-$m',
              'total_calories': 600,
              'food_items': [
                for (var i = 0; i < 4; i++)
                  {'name': 'item $i ' * 20, 'estimated_calories': 150},
              ],
            },
          ));
        }
      }
      final backup = await daoA.exportJson();
      expect(backup.length,
          greaterThan(SqfliteMealsDao.importParseOffIsolateChars),
          reason: 'this must take the worker-isolate path');
      final summary = await daoB.importJson(backup);
      expect(summary.added['meals'], 365 * 3);
      expect(summary.exportedAt, isNotNull);
    });

    test('a large payload that is not an export is still refused with its '
        'reason across the isolate', () async {
      final junk = jsonEncode({
        'format': 'something_else',
        'pad': 'x' * (SqfliteMealsDao.importParseOffIsolateChars + 1),
      });
      await expectLater(
          daoB.importJson(junk),
          throwsA(isA<ExportFormatException>().having(
              (e) => e.refusal, 'refusal', ExportRefusal.wrongFormatTag)));
      await expectLater(
          daoB.importJson('x' * (SqfliteMealsDao.importParseOffIsolateChars + 1)),
          throwsA(isA<ExportFormatException>().having(
              (e) => e.refusal, 'refusal', ExportRefusal.notJson)));
    });
  });
}

/// [_db] with the id Android gives an insert that OR IGNORE dropped: -1,
/// where iOS and the engine of these tests give none. Only what the import
/// of the photo ledger and the body tables calls.
class _AndroidDatabase implements Database {
  _AndroidDatabase(this._db);
  final Database _db;

  @override
  Future<T> transaction<T>(Future<T> Function(Transaction txn) action,
          {bool? exclusive}) =>
      _db.transaction((txn) => action(_AndroidTransaction(txn)));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AndroidTransaction implements Transaction {
  _AndroidTransaction(this._txn);
  final Transaction _txn;

  @override
  Batch batch() => _AndroidBatch(_txn.batch());

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql,
          [List<Object?>? arguments]) =>
      _txn.rawQuery(sql, arguments);

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) =>
      _txn.rawUpdate(sql, arguments);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AndroidBatch implements Batch {
  _AndroidBatch(this._batch);
  final Batch _batch;

  @override
  int get length => _batch.length;

  @override
  void insert(String table, Map<String, Object?> values,
          {String? nullColumnHack, ConflictAlgorithm? conflictAlgorithm}) =>
      _batch.insert(table, values, conflictAlgorithm: conflictAlgorithm);

  @override
  Future<List<Object?>> commit(
          {bool? exclusive, bool? noResult, bool? continueOnError}) async =>
      [
        for (final id in await _batch.commit(continueOnError: continueOnError))
          id ?? -1,
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
