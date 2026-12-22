// Saving on a phone whose storage is full, on real SQLite.
//
// A save fails there, at the statement or at its transaction's COMMIT. That
// must stay one failed save: sqflite's plugins before 2.4.5 kept a
// transaction whose COMMIT failed, and every later read and save waited
// behind it until the app was force-quit (pubspec.yaml's floor).
import 'dart:io';

import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:flutter_test/flutter_test.dart';
// The phones' error texts are only read by sqflite's own class.
// ignore: depend_on_referenced_packages, implementation_imports
import 'package:sqflite_common/src/exception.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/full_phone.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late SqfliteMealsDao dao;
  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ct_full');
    db = await openAppDatabase(path: '${tmp.path}/t.db');
    dao = SqfliteMealsDao(db, clock: () => DateTime(2026, 8, 2, 10));
    await dao.saveBodyWeight('2026-08-01', 82.0);
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<List<double>> weights() async => [
        for (final w in await dao.listBodyWeights('2026-01-01', '2026-12-31'))
          w.kg,
      ];

  /// What [write] ended with; null when it went through.
  Future<Object?> errorOf(Future<void> Function() write) async {
    try {
      await write();
      return null;
    } catch (e) {
      return e;
    }
  }

  test('a COMMIT that fails holds nothing up', () async {
    // Here a reference SQLite checks at COMMIT makes it fail. On a phone it
    // is the disk; the plugins treat the two alike.
    await db.execute('CREATE TABLE late (meal INTEGER REFERENCES meals(id) '
        'DEFERRABLE INITIALLY DEFERRED)');
    expect(
        await errorOf(() =>
            db.transaction((txn) => txn.insert('late', {'meal': 99}))),
        isA<DatabaseException>());

    const soon = Duration(seconds: 5);
    expect(await weights().timeout(soon), [82.0], reason: 'reading goes on');
    await dao.saveBodyWeight('2026-08-02', 81.6).timeout(soon);
    expect(await weights().timeout(soon), [82.0, 81.6]);
    expect(await db.query('late').timeout(soon), isEmpty,
        reason: 'the transaction that failed is undone');
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('a save without room fails as full storage, and works once there is '
      'room', () async {
    await fillUp(db, 'body_weight');
    final error = await errorOf(() => dao.saveBodyWeight('2026-08-02', 81.6));
    expect(error, isA<DatabaseException>());
    expect(isStorageFull(error!), isTrue, reason: '$error');
    expect(await weights(), [82.0]);

    await makeRoom(db);
    await dao.saveBodyWeight('2026-08-02', 81.6);
    expect(await weights(), [82.0, 81.6]);
  });

  test("full storage is known by sqflite's code on each phone, and nothing "
      'else is taken for it', () async {
    for (final text in const [
      // Android, iOS.
      'database or disk is full (code 13 SQLITE_FULL)',
      'Error Domain=SqfliteDarwinDatabase Code=13 "database or disk is full" '
          'UserInfo={NSLocalizedDescription=database or disk is full}',
    ]) {
      expect(isStorageFull(SqfliteDatabaseException(text, null)), isTrue,
          reason: text);
    }
    expect(
        isStorageFull(const FileSystemException(
            'writeFrom failed', 'f', OSError('No space left on device', 28))),
        isTrue);

    final syntax = await errorOf(() => db.execute('INSERT INTO nowhere'));
    for (final other in [
      syntax!,
      SqfliteDatabaseException('database is locked (code 5 SQLITE_BUSY)', null),
      SqfliteDatabaseException('disk I/O error (code 4618)', null),
      const FileSystemException(
          'open failed', 'f', OSError('No such file or directory', 2)),
      const FileSystemException('read failed'),
      StateError('database or disk is full (code 13)'),
    ]) {
      expect(isStorageFull(other), isFalse, reason: '$other');
    }
  });
}
