/// A database that shows what is read from it, for the tests of the reads
/// that take a long log a page at a time (MealsDao.dayIntakes, mealNames).
library;

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The database, noting each query (table and rows answered) and calling
/// [afterRead] once a page of meals is read, before the next one is asked
/// for: where another engine's write can land.
class WatchedDb implements Database {
  WatchedDb(this._db);
  final Database _db;
  final List<(String, int)> reads = [];
  Future<void> Function()? afterRead;

  Iterable<int> get mealPages => [
        for (final (table, rows) in reads)
          if (table == 'meals') rows,
      ];

  @override
  Future<List<Map<String, Object?>>> query(String table,
      {bool? distinct,
      List<String>? columns,
      String? where,
      List<Object?>? whereArgs,
      String? groupBy,
      String? having,
      String? orderBy,
      int? limit,
      int? offset}) async {
    final rows = await _db.query(table,
        distinct: distinct,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        groupBy: groupBy,
        having: having,
        orderBy: orderBy,
        limit: limit,
        offset: offset);
    reads.add((table, rows.length));
    if (table == 'meals') await afterRead?.call();
    return rows;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
