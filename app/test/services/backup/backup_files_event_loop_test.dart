// Backup and export files are encoded on the UI isolate (iCloud Backup's
// records file, Settings › Export): a long history must leave the event
// loop room to draw frames, and a file that cannot be written must end in
// an error, never in a hang.
//
// Counted, not timed: a ticker re-arms Timer.run, and each row notes the
// ticker's turn when jsonEncode walks it. Before 2026-12-13 every row of
// the history was encoded in one turn: 26,000 rows at 20,000 meals, about
// 0.7 s with no frame, two minutes after a change (the backup debounce),
// on a launch more than an hour after the last backup, and on each Export.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/meals_logic.dart' show parseExportEnvelope;
import 'package:calorie_tracker/services/backup/backup_files.dart';
import 'package:flutter_test/flutter_test.dart';

const _me = '0123456789abcdef0123456789abcdef';

int _turn = 0;
final Map<int, int> _rowsInTurn = {};

/// A row that notes the ticker turn in which jsonEncode walks it.
class _CountingRow extends MapBase<String, Object?> {
  _CountingRow(this._inner);
  final Map<String, Object?> _inner;
  @override
  Object? operator [](Object? key) => _inner[key];
  @override
  void operator []=(String key, Object? value) => _inner[key] = value;
  @override
  void clear() => _inner.clear();
  @override
  Iterable<String> get keys => _inner.keys;
  @override
  Object? remove(Object? key) => _inner.remove(key);
  @override
  int get length => _inner.length;
  @override
  void forEach(void Function(String key, Object? value) action) {
    _rowsInTurn[_turn] = (_rowsInTurn[_turn] ?? 0) + 1;
    _inner.forEach(action);
  }
}

class _Dao implements MealsDao {
  _Dao(this.tables, {this.months = const {}});
  final Map<String, List<Map<String, Object?>>> tables;
  final Map<String, ThumbMonthPrint> months;

  @override
  Future<Map<String, List<Map<String, Object?>>>> backupRecordTables() async =>
      tables;

  @override
  Future<Map<String, ThumbMonthPrint>> thumbMonthPrints() async => months;

  @override
  Future<List<BackupThumb>> thumbsForMonth(String month) async {
    // A real query is a round trip to sqflite: event-loop turns pass.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A photo meal's analysis as stored (about 900 bytes of JSON text).
String _analysis(int i) => jsonEncode({
      'is_food': true,
      'meal_description': 'Beef noodle soup with bok choy and a fried egg #$i',
      'food_items': [
        for (var k = 0; k < 4; k++)
          {
            'name': 'Item $k of meal $i (~${150 + k * 20} g)',
            'grams': 150 + k * 20,
            'calories': 120 + k * 35,
            'protein_g': 8.5 + k,
            'carbs_g': 20.0 + k,
            'fat_g': 4.5 + k,
            'confidence': 'medium',
          }
      ],
      'total_calories': 640 + i % 90,
      'total_protein_g': 38.5,
      'total_carbs_g': 82.0,
      'total_fat_g': 21.5,
      'notes': 'Portion judged from the bowl size; broth counted lightly.',
    });

/// About three years of use at [meals] meals: a photo row for every
/// fourth meal and a weigh-in for every twentieth.
Map<String, List<Map<String, Object?>>> _history(int meals) {
  final start = DateTime(2023, 12, 13, 8);
  return {
    'meals': [
      for (var i = 0; i < meals; i++)
        _CountingRow({
          'id': i + 1,
          'chat_id': 0,
          'date': start
              .add(Duration(hours: 1 + i))
              .toIso8601String()
              .substring(0, 10),
          'time': '12:30 PM',
          'timestamp': start.add(Duration(hours: 1 + i)).toIso8601String(),
          'source': i % 4 == 0 ? 'app_watch' : 'manual_text',
          'image_hash': i % 4 == 0 ? i.toRadixString(16).padLeft(32, '0') : '',
          'file_id': i % 4 == 0 ? 'ABCD-$i/L0/001' : '',
          'analysis': _analysis(i),
          'corrected': i % 3 == 0 ? 1 : 0,
        })
    ],
    'photo_ingestions': [
      for (var i = 0; i < meals ~/ 4; i++)
        _CountingRow({
          'chat_id': 0,
          'image_hash': i.toRadixString(16).padLeft(32, '0'),
          'first_seen_at': '2025-01-01T12:00:00',
          'last_seen_at': '2025-01-01T12:00:00',
          'source': 'app_watch',
          'status': 'saved',
          'meal_id': i * 4 + 1,
        })
    ],
    'body_weight': [
      for (var i = 0; i < meals ~/ 20; i++)
        _CountingRow({
          'id': i + 1,
          'chat_id': 0,
          'date': '2025-01-01',
          'weight_kg': 72.4,
          'source': 'manual',
          'note': '',
          'logged_at': '2025-01-01T07:00:00',
        })
    ],
    'body_measurements': const [],
    'workouts': const [],
    'activities': const [],
    'fitness_profile': const [],
  };
}

/// Runs [write] with a ticker going; returns how many rows were encoded
/// in the busiest turn and how many in all.
Future<(int, int)> _rowsPerTurn(
    Future<WrittenBackupFile> Function() write) async {
  _turn = 0;
  _rowsInTurn.clear();
  var ticking = true;
  void tick() {
    if (!ticking) return;
    _turn++;
    Timer.run(tick);
  }

  Timer.run(tick);
  try {
    await write();
  } finally {
    ticking = false;
  }
  final most = _rowsInTurn.values.fold<int>(0, (a, b) => a > b ? a : b);
  final all = _rowsInTurn.values.fold<int>(0, (a, b) => a + b);
  return (most, all);
}

/// Runs [write] against a path that cannot be written; returns what it
/// threw (a TimeoutException when it hung) and the uncaught errors.
Future<(Object?, List<Object>)> _failing(
    Future<WrittenBackupFile> Function(String path) write) async {
  final dir = Directory.systemTemp.createTempSync('ct_backup_fail');
  addTearDown(() => dir.deleteSync(recursive: true));
  final uncaught = <Object>[];
  Object? thrown;
  await runZonedGuarded(() async {
    try {
      // The path is a directory: opening it for writing fails, as a full
      // disk fails a write.
      await write(dir.path).timeout(const Duration(seconds: 10));
      thrown = 'returned';
    } catch (e) {
      thrown = e;
    }
  }, (e, s) => uncaught.add(e));
  // An error the sink reports late still lands in the zone.
  await Future<void>.delayed(const Duration(milliseconds: 50));
  expect(dir.listSync(), isEmpty, reason: 'nothing is left behind');
  return (thrown, uncaught);
}

void main() {
  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ct_backup_turns');
  });
  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  // 20,000 meals, 5,000 photo rows, 1,000 weigh-ins: 26,000 rows.
  const meals = 20000;
  const rows = meals + meals ~/ 4 + meals ~/ 20;

  test('the records file of a long history is encoded a few hundred rows '
      'per event-loop turn', () async {
    final writer = BackupFileWriter(
        dao: _Dao(_history(meals)),
        platform: 'ios',
        clock: () => DateTime.utc(2026, 12, 13, 9));
    late WrittenBackupFile f;
    final (most, all) = await _rowsPerTurn(() async => f = await writer
        .writeRecords('${tmp.path}/records.json',
            installId: _me, seq: 1, months: const {}));
    expect(all, rows);
    expect(most, lessThanOrEqualTo(500),
        reason: '$most of $all rows were encoded in one turn of the UI '
            'isolate');
    // Still the whole log, and the size and hash are those on disk.
    final bytes = await File(f.path).readAsBytes();
    expect(f.bytes, bytes.length);
    final tables = parseExportEnvelope(utf8.decode(bytes)).tables;
    expect(tables['meals'], hasLength(meals));
    expect(tables['body_weight'], hasLength(meals ~/ 20));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Settings › Export of a long history is encoded a few hundred rows '
      'per event-loop turn', () async {
    final writer = BackupFileWriter(
        dao: _Dao(_history(meals)),
        platform: 'ios',
        clock: () => DateTime.utc(2026, 12, 13, 9));
    late WrittenBackupFile f;
    final (most, all) = await _rowsPerTurn(() async => f =
        await writer.writeFull('${tmp.path}/chopstats.json', installId: _me));
    expect(all, rows);
    expect(most, lessThanOrEqualTo(500),
        reason: '$most of $all rows were encoded in one turn of the UI '
            'isolate');
    final bytes = await File(f.path).readAsBytes();
    expect(f.bytes, bytes.length);
    expect(parseExportEnvelope(utf8.decode(bytes)).tables['meals'],
        hasLength(meals));
  }, timeout: const Timeout(Duration(minutes: 2)));

  group('a file that cannot be written ends in an error, not a hang', () {
    // The encode lets the event loop run, so the sink's failure can land
    // while no flush waits for it: the sink then reports it only through
    // `done`, and a flush() after it never completes.
    final writer = BackupFileWriter(
        dao: _Dao(_history(2000), months: const {
          '2026-11': ThumbMonthPrint(1, 10, 1),
          '2026-12': ThumbMonthPrint(1, 10, 2),
        }),
        platform: 'ios',
        clock: () => DateTime.utc(2026, 12, 13, 9));

    test('the records file', () async {
      final (thrown, uncaught) = await _failing((path) =>
          writer.writeRecords(path, installId: _me, seq: 1, months: const {}));
      expect(thrown, isA<FileSystemException>());
      expect(uncaught, isEmpty);
    });

    test('Settings › Export', () async {
      final (thrown, uncaught) =
          await _failing((path) => writer.writeFull(path, installId: _me));
      expect(thrown, isA<FileSystemException>());
      expect(uncaught, isEmpty);
    });
  });
}
