/// A phone whose storage is full, in the tests' SQLite.
///
/// After [noMorePages] or [fillUp] a write needs more pages than the
/// database may have, so SQLite gives its own error for a full disk,
/// SQLITE_FULL (13), as it does on a phone. [makeRoom] lets the database
/// grow again.
library;

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// From here on a row finds room in [db] only where its pages have some
/// left: one longer than a page (4 KB) finds none.
Future<void> noMorePages(Database db) =>
    // No more pages than it has: SQLite never goes below that.
    db.rawQuery('PRAGMA max_page_count = 1');

/// Every write to [db] fails from here on for want of room, however small.
Future<void> fillUp(Database db) async {
  final tables = await db.query('sqlite_master',
      columns: ['name'], where: "type = 'table' AND name NOT LIKE 'sqlite_%'");
  await db.execute('CREATE TABLE filler (bytes BLOB)');
  for (final {'name': table} in tables) {
    for (final op in const ['INSERT', 'UPDATE', 'DELETE']) {
      await db.execute('CREATE TRIGGER full_${table}_$op BEFORE $op ON $table '
          'BEGIN INSERT INTO filler VALUES (zeroblob(1000000)); END');
    }
  }
  await noMorePages(db);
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
    await fillUp(db);
    await db.insert('meals', {'analysis': 'Chicken soup'});
  } on DatabaseException catch (e) {
    return e;
  } finally {
    await db.close();
  }
  throw StateError('the write found room');
}
