// iCloud Backup on a log updated from 1.6.x, and the shrink guard at its
// edge (review N5, 2026-12-12).
//
// Every coordinator test starts from a fresh database, where saving a meal
// bumps the change counter. A 1.6.x user updates with rows on disk and the
// counter at 0 (the upgrade inserts data_changes (1, 0, 0) under them). For
// a log of typed meals only (no picture month to mark the run dirty), the
// first backup happens only because BackupPrefs.lastRecordsChange starts
// at -1; at 0 the run said "never" and wrote nothing until the next meal.
//
// G5 never replaces a file of 20+ meals with one of under half. The only
// other G5 test goes from 24 meals to 5, so `>=` -> `>` and `<` -> `<=`
// both passed it.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_logic.dart' show localChatId;
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/backup_coordinator_rig.dart';

/// The tables of the 1.6.0 schema (v3; app/lib/data/db.dart at v1.6.0).
const _v160Tables = {
  'meals',
  'photo_ingestions',
  'body_weight',
  'body_measurements',
  'workouts',
  'activities',
  'fitness_profile',
  'meal_thumbs',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  BackupCoordinatorRig.initFfi();

  late BackupCoordinatorRig rig;
  setUp(() async {
    rig = BackupCoordinatorRig();
    await rig.setUp();
  });
  tearDown(() => rig.tearDown());

  test('a 1.6.x log (schema v3) gets its first backup without a new write',
      () async {
    // The 1.6.0 schema: today's DDL without what v4 (the change counter
    // and its triggers) and v5 (near-copy photos) added.
    final path = '${rig.tmp.path}/v160.db';
    final old = await databaseFactory.openDatabase(path,
        options: OpenDatabaseOptions(
          version: 3,
          onCreate: (db, v) async {
            for (final ddl in kSchemaDdl) {
              if (ddl.contains('data_changes') ||
                  ddl.contains('near_copy_photos')) {
                continue;
              }
              await db.execute(ddl);
            }
          },
        ));
    final tables = await old.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name NOT LIKE 'sqlite_%'");
    expect({for (final t in tables) t['name']}, _v160Tables,
        reason: 'the database this test updates is 1.6.0\'s');
    // TYPED meals only: a picture would make the run dirty through its
    // month, and this test would no longer pin the -1 start.
    for (final (date, name) in [
      ('2026-10-01', 'oatmeal'),
      ('2026-10-02', 'noodles'),
    ]) {
      await old.insert('meals', {
        'chat_id': localChatId,
        'date': date,
        'time': '12:00 PM',
        'timestamp': '${date}T12:00:00',
        'source': MealSource.manualText,
        'analysis': '{"is_food": true, "total_calories": 300, '
            '"meal_description": "$name"}',
      });
    }
    await old.close();

    // The update: the app opens it at today's version.
    final updated = await rig.openLog('v160');
    final counts = await updated.backupCounts();
    expect(counts.meals, 2);
    expect(counts.recordsChange, 0,
        reason: 'an updated log starts with the counter at 0');

    await rig.c.stop();
    rig.dao = updated;
    rig.c = rig.make();
    await rig.ready();
    expect(await rig.run(), BackupState.uploading);
    expect(rig.cloud.headerOf(kRecordsFileName)!.meals, 2);
  });

  group('G5 at its edge', () {
    final floor = BackupCoordinator.shrinkFloor;

    /// A backup of exactly [floor] typed meals, then all but [keep] of
    /// them deleted.
    Future<void> backUpThenKeep(int keep) async {
      for (var i = 1; i <= floor; i++) {
        await rig.seed(rig.dao, '2026-10-${i.toString().padLeft(2, '0')}');
      }
      await rig.ready();
      expect(await rig.run(), BackupState.uploading);
      expect(rig.cloud.headerOf(kRecordsFileName)!.meals, floor);
      final all = await rig.dao.mealsBetween('2026-10-01', '2026-10-31');
      for (final m in all.skip(keep)) {
        await rig.dao.deleteMeal(m.id);
      }
      expect((await rig.dao.backupCounts()).meals, keep);
    }

    test('the floor is the 20 the guard documents', () {
      expect(floor, 20);
    });

    test('a backup of exactly the floor, down to under half: paused, the '
        'file untouched', () async {
      await backUpThenKeep(floor ~/ 2 - 1); // 9 of 20
      expect(await rig.run(), BackupState.shrink);
      expect(rig.cloud.headerOf(kRecordsFileName)!.meals, floor);
    });

    test('down to exactly half: written', () async {
      await backUpThenKeep(floor ~/ 2); // 10 of 20
      expect(await rig.run(), BackupState.uploading);
      expect(rig.cloud.headerOf(kRecordsFileName)!.meals, floor ~/ 2);
    });
  });
}
