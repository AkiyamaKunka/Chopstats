// Opening databases of other schema versions (h1213 db lane): one a NEWER
// build wrote (user_version 6, an extra table, an extra nullable column),
// as after going back to an older build from TestFlight, and an old v1
// file with realistic rows that must gain every later table and trigger.
// The one-step upgrades have their own tests (body_metrics_test v2→v3,
// backup_dao_test v3→v4, near_copy_store_test v4→v5).
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ct_schema_versions');
  });
  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  Meal meal(String hash, num kcal) => Meal(
        id: 0,
        date: '2026-12-13',
        time: '12:00 PM',
        timestamp: '2026-12-13T12:00:00.000$kcal',
        source: hash.isEmpty ? MealSource.manualText : MealSource.appWatch,
        imageHash: hash,
        fileId: '',
        analysis: {'is_food': true, 'total_calories': kcal},
      );

  test('a newer build\'s database (v6) opens, reads and writes', () async {
    final path = '${tmp.path}/newer.db';
    var db = await openAppDatabase(path: path);
    var dao = SqfliteMealsDao(db);
    await dao.saveMeal(meal('', 500));
    await db.execute('ALTER TABLE meals ADD COLUMN future_note TEXT');
    await db.execute('CREATE TABLE future_things (id INTEGER PRIMARY KEY)');
    await db.execute('PRAGMA user_version = 6');
    await db.close();

    db = await openAppDatabase(path: path);
    dao = SqfliteMealsDao(db);
    // sqflite writes this build's version back (no onDowngrade); a later
    // upgrade re-runs the IF NOT EXISTS list, which only adds.
    expect(await db.getVersion(), kSchemaVersion);
    await dao.saveMeal(meal('', 600));
    final meals = await dao.mealsBetween('2026-12-13', '2026-12-13');
    expect(meals.map((m) => m.analysis['total_calories']), [500, 600]);
    // The backup reads every column: the extra one rides along.
    final export = await dao.exportJson();
    expect(export, contains('future_note'));
    await db.close();
  });

  test('a v1 database with rows gains every later table and trigger', () async {
    final path = '${tmp.path}/v1.db';
    // v1 = the first five tables' DDL (no meal_thumbs, body_measurements,
    // data_changes, triggers or near_copy_photos).
    final v1 = await databaseFactory.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 1,
            onCreate: (db, _) async {
              for (final ddl in kSchemaDdl) {
                if (ddl.contains('meal_thumbs') ||
                    ddl.contains('body_measurements') ||
                    ddl.contains('data_changes') ||
                    ddl.contains('near_copy_photos')) {
                  continue;
                }
                await db.execute(ddl);
              }
            }));
    await v1.insert('meals', {
      'chat_id': 1,
      'date': '2026-07-20',
      'time': '08:05 AM',
      'timestamp': '2026-07-20T08:05:00.000',
      'source': 'app_watch',
      'image_hash': 'ab' * 16,
      'file_id': '42',
      'analysis': '{"is_food":true,"total_calories":350}',
      'corrected': 0,
    });
    await v1.insert('photo_ingestions', {
      'chat_id': 1,
      'image_hash': 'ab' * 16,
      'first_seen_at': '2026-07-20T08:05:00.000',
      'last_seen_at': '2026-07-20T08:05:00.000',
      'source': 'app_watch',
      'status': 'saved',
      'meal_id': 1,
    });
    await v1.close();

    final db = await openAppDatabase(path: path);
    final dao = SqfliteMealsDao(db);
    expect(await db.getVersion(), kSchemaVersion);
    final names = {
      for (final r in await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type IN ('table','trigger')"))
        r['name'] as String
    };
    expect(names, containsAll(['meal_thumbs', 'body_measurements',
        'data_changes', 'near_copy_photos', 'dc_meals_insert']));
    final before = (await dao.backupCounts()).recordsChange;
    await dao.saveMeal(meal('', 200));
    expect((await dao.backupCounts()).recordsChange, before + 1);
    expect((await dao.photoStatus('ab' * 16))?.status, IngestionStatus.saved);
    await dao.deleteMeal(1);
    expect((await dao.photoStatus('ab' * 16))?.status, IngestionStatus.deleted);
    await db.close();
  });
}
