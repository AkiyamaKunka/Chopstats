// Import cost on a big history (h1213 r3db-2).
//
// Restore From iCloud, Combine and Settings › Import hand the whole records
// file to ONE importJson call, in ONE transaction that every other read of
// the database waits for. A lookup made once per row of the file must
// therefore be an index search bounded by more than the user. The
// edited-meal check for photoless meals searched idx_chat_hash on chat_id
// alone (no index has timestamp), so every text meal of the file walked
// every meal of the user: 8,000 text meals took ~7 s to import and ~17 s
// to re-import, and a Today read issued meanwhile waited ~11 s.
//
// The pin is the query plan of every per-row SELECT on meals, recorded
// through sqflite's logger: deterministic, unlike a stopwatch on a shared
// machine.
//
// The photo ledger (a row for every photo ever looked at) and the body
// tables go to the database in batches: each call to it is a round trip to
// another thread, and two calls for each of their rows took more than half
// of the time of a restore. They are counted in calls, by the same logger.
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/data/meals_logic.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// An export of [n] meals a day apart: every [photoEvery]th one a photo
/// meal, the rest typed; one typed meal in three corrected.
String history(int n, {int photoEvery = 0}) {
  final start = DateTime(2024, 1, 1, 8);
  final meals = <Map<String, Object?>>[];
  for (var i = 0; i < n; i++) {
    final t = start.add(Duration(hours: 7 * i, microseconds: i));
    final photo = photoEvery > 0 && i % photoEvery == 0;
    meals.add({
      'id': i + 1,
      'chat_id': localChatId,
      'date': isoDate(t),
      'time': '${t.hour}:${t.minute.toString().padLeft(2, '0')}',
      'timestamp': t.toIso8601String(),
      'source': photo ? 'app_watch' : 'manual_text',
      'image_hash': photo ? i.toRadixString(16).padLeft(32, '0') : '',
      'file_id': '',
      'analysis': jsonEncode({
        'is_food': true,
        'meal_description': 'Oatmeal with banana number $i',
        'total_calories': 420 + i % 50,
      }),
      'corrected': (!photo && i % 3 == 0) ? 1 : 0,
    });
  }
  return jsonEncode({
    'format': kExportFormat,
    'version': kExportVersion,
    'exported_at': '2026-12-13T09:00:00',
    'tables': {'meals': meals},
  });
}

/// An export of [n] photo ledger rows, [n] weigh-ins and [n] days of
/// measurements.
String ledgerAndBody(int n) {
  String day(int i) => isoDate(DateTime.utc(2020).add(Duration(days: i)));
  return jsonEncode({
    'format': kExportFormat,
    'version': kExportVersion,
    'exported_at': '2026-12-13T09:00:00',
    'tables': {
      'photo_ingestions': [
        for (var i = 0; i < n; i++)
          {
            'chat_id': localChatId,
            'image_hash': i.toRadixString(16).padLeft(32, '0'),
            'first_seen_at': '${day(i)}T12:00:00.000',
            'last_seen_at': '${day(i)}T12:00:05.000',
            'source': 'app_watch',
            'status': 'skipped',
            'meal_id': null,
          }
      ],
      'body_weight': [
        for (var i = 0; i < n; i++)
          {
            'id': i + 1,
            'chat_id': localChatId,
            'date': day(i),
            'weight_kg': 72.4,
            'source': 'manual',
            'note': '',
            'logged_at': '${day(i)}T07:00:00.000',
          }
      ],
      'body_measurements': [
        for (var i = 0; i < n; i++)
          {
            'id': i + 1,
            'chat_id': localChatId,
            'date': day(i),
            'waist_cm': 80.5,
            'logged_at': '${day(i)}T07:00:00.000',
          }
      ],
    },
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final statements = <(String, Object?)>[];
  var calls = 0;
  var recording = false;
  // ignore: experimental_member_use
  databaseFactory = SqfliteDatabaseFactoryLogger(databaseFactoryFfi,
      options: SqfliteLoggerOptions(
          type: SqfliteDatabaseFactoryLoggerType.all,
          log: (event) {
            if (!recording) return;
            calls++;
            if (event is SqfliteLoggerSqlEvent) {
              statements.add((event.sql, event.arguments));
            }
          }));

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ct_import_scale');
    statements.clear();
  });
  tearDown(() async {
    recording = false;
    await tmp.delete(recursive: true);
  });

  /// The SELECTs on meals that [import] made for many rows of the file
  /// ([minCalls] or more times), each with the arguments of its last call.
  Future<Map<String, Object?>> perRowMealReads(
      Future<void> Function() import, int minCalls) async {
    statements.clear();
    recording = true;
    await import();
    recording = false;
    final counts = <String, int>{};
    final args = <String, Object?>{};
    for (final (sql, a) in statements) {
      final s = sql.trimLeft().toUpperCase();
      if (!s.startsWith('SELECT') || !s.contains('FROM MEALS')) continue;
      counts[sql] = (counts[sql] ?? 0) + 1;
      args[sql] = a;
    }
    return {
      for (final e in counts.entries)
        if (e.value >= minCalls) e.key: args[e.key],
    };
  }

  for (final (label, photoEvery) in [
    ('typed meals', 0),
    ('typed and photo meals', 2),
  ]) {
    test('every per-row meals lookup of an import is bounded by more than '
        'the user ($label)', () async {
      const n = 300;
      final db = await openAppDatabase(path: '${tmp.path}/scale.db');
      addTearDown(db.close);
      final dao = SqfliteMealsDao(db, clock: () => DateTime(2026, 12, 13, 9));
      final file = history(n, photoEvery: photoEvery);
      // Import into an empty phone, then again over the full history (the
      // re-import looks every row up against all of it).
      for (final pass in ['first import', 're-import']) {
        final reads =
            await perRowMealReads(() => dao.importJson(file), n ~/ 4);
        expect(reads, pass == 'first import' ? isEmpty : isNotEmpty,
            reason: '$pass: a meal that is not here is known without a '
                'lookup; one that may be is looked up');
        for (final MapEntry(key: sql, value: args) in reads.entries) {
          final plan = await db.rawQuery(
              'EXPLAIN QUERY PLAN $sql', (args as List?)?.cast<Object?>());
          final detail = plan.map((r) => '${r['detail']}').join(' | ');
          expect(detail, isNot(contains('SCAN')), reason: '$pass: $sql');
          expect(detail, isNot(contains('(chat_id=?)')),
              reason: '$pass: a per-row lookup narrowed by the user alone '
                  'walks every meal: $sql → $detail');
        }
      }
      final count = (await db.rawQuery('SELECT COUNT(*) AS n FROM meals'))
          .first['n'];
      expect(count, n, reason: 'the re-import added nothing');
    });
  }

  test('the photo ledger and the body rows go to the database in batches, '
      'not a row at a time', () async {
    const n = 600;
    final db = await openAppDatabase(path: '${tmp.path}/batches.db');
    addTearDown(db.close);
    final dao = SqfliteMealsDao(db, clock: () => DateTime(2026, 12, 13, 9));
    final file = ledgerAndBody(n);
    // Into an empty phone, then again: every row is new, then every row is
    // here already.
    for (final (pass, added) in [('first import', n), ('re-import', 0)]) {
      calls = 0;
      recording = true;
      final summary = await dao.importJson(file);
      recording = false;
      for (final table in [
        'photo_ingestions',
        'body_weight',
        'body_measurements',
      ]) {
        expect(summary.added[table], added, reason: '$pass: $table');
        expect(summary.skipped[table], n - added, reason: '$pass: $table');
      }
      expect(calls, lessThan(3 * n ~/ 50),
          reason: '$pass: ${3 * n} rows took $calls calls to the database');
    }
  });
}
