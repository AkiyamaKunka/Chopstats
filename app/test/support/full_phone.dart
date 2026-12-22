/// A phone whose storage is full, in the tests' SQLite.
///
/// After [fillUp] a write to a table needs more pages than the database may
/// have, so SQLite gives its own error for a full disk, SQLITE_FULL (13),
/// as it does on a phone. [makeRoom] lets the database grow again.
library;

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Every write to [table] of [db] fails from here on for want of room.
Future<void> fillUp(Database db, String table) async {
  await db.execute('CREATE TABLE IF NOT EXISTS filler (bytes BLOB)');
  for (final op in const ['INSERT', 'UPDATE', 'DELETE']) {
    await db.execute('CREATE TRIGGER full_${table}_$op BEFORE $op ON $table '
        'BEGIN INSERT INTO filler VALUES (zeroblob(1000000)); END');
  }
  // No more pages than it has: SQLite never goes below that.
  await db.rawQuery('PRAGMA max_page_count = 1');
}

/// Space was freed.
Future<void> makeRoom(Database db) =>
    db.rawQuery('PRAGMA max_page_count = 1000000');

/// The error of a write that found no room, as sqflite gives it: its text
/// holds the statement and what was being written (Chicken soup).
Future<DatabaseException> storageFullError() async {
  sqfliteFfiInit();
  final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false));
  try {
    await db.execute('CREATE TABLE meals (analysis TEXT)');
    await fillUp(db, 'meals');
    await db.insert('meals', {'analysis': 'Chicken soup'});
  } on DatabaseException catch (e) {
    return e;
  } finally {
    await db.close();
  }
  throw StateError('the write found room');
}
