// Backup and export files are encoded on the UI isolate (iCloud Backup's
// records file, Settings › Export): a long history must leave the event
// loop room to draw frames (a turn's share is capped in rows and in
// bytes), and a file that cannot be written must end in an error soon
// after the write fails, never in a hang.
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
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/meals_logic.dart' show parseExportEnvelope;
import 'package:calorie_tracker/services/backup/backup_files.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';

import '../../support/declared_pictures.dart';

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
  _Dao(this.tables, {this.months = const {}, this.pictures = const {}});
  final Map<String, List<Map<String, Object?>>> tables;
  final Map<String, ThumbMonthPrint> months;
  final Map<String, List<BackupThumb>> pictures;

  /// How many months of pictures were read.
  int monthsRead = 0;

  @override
  Future<Map<String, List<Map<String, Object?>>>> backupRecordTables() async =>
      tables;

  @override
  Future<Map<String, ThumbMonthPrint>> thumbMonthPrints() async => months;

  @override
  Future<List<BackupThumb>> thumbsForMonth(String month) async {
    monthsRead++;
    // A real query is a round trip to sqflite: event-loop turns pass.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return pictures[month] ?? const [];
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

/// A big meal's analysis as stored: 40 foods and a long note (a row of
/// about 8 KB once encoded).
String _bigAnalysis(int i) => jsonEncode({
      'is_food': true,
      'meal_description': 'Hot pot for four: meats, tofu, greens, noodles #$i',
      'food_items': [
        for (var k = 0; k < 40; k++)
          {
            'name': 'Item $k of meal $i: thin-sliced beef with sesame '
                'sauce (~${40 + k} g)',
            'grams': 40 + k,
            'calories': 90 + k,
            'protein_g': 6.5 + k,
            'carbs_g': 2.0 + k,
            'fat_g': 5.5 + k,
            'confidence': 'medium',
          }
      ],
      'total_calories': 4200 + i % 90,
      'notes': 'Counted from the plates in the photo; the broth is not '
          'counted, the dipping sauce is counted once per person. ' * 6,
    });

/// [meals] meals with big analyses, and nothing else.
Map<String, List<Map<String, Object?>>> _bigMeals(int meals) => {
      'meals': [
        for (var i = 0; i < meals; i++)
          _CountingRow({
            'id': i + 1,
            'chat_id': 0,
            'date': '2026-12-${(1 + i % 12).toString().padLeft(2, '0')}',
            'time': '7:30 PM',
            'timestamp': '2026-12-01T19:30:00',
            'source': 'manual_text',
            'image_hash': '',
            'file_id': '',
            'analysis': _bigAnalysis(i),
            'corrected': 0,
          })
      ],
    };

/// A picture that notes the ticker turn in which the writer reads it to
/// strip and encode it.
class _CountingThumb implements BackupThumb {
  _CountingThumb(this.chatId, this.imageHash, this._jpeg);
  @override
  final int chatId;
  @override
  final String imageHash;
  final Uint8List _jpeg;
  @override
  Uint8List get jpeg {
    _rowsInTurn[_turn] = (_rowsInTurn[_turn] ?? 0) + 1;
    return _jpeg;
  }
}

/// A JPEG of about 30 KB the strip keeps whole: a frame, then a scan of
/// entropy-coded bytes (none of them 0xFF).
Uint8List _picture(int tag) => Uint8List.fromList([
      0xFF, 0xD8, 0xFF, 0xDB, 0x00, 0x04, 1, 1, //
      ...jpegFrame(160, 120), 0xFF, 0xDA, 0x00, 0x04, 0, 0,
      for (var i = 0; i < 30 * 1024; i++) (i * 7 + tag) % 0xFF,
      0xFF, 0xD9,
    ]);

/// A disk that fills up: the sink takes [room] bytes, then fails. As a
/// real IOSink does while no flush waits, it says so only through `done`,
/// and what is added after that goes nowhere.
class _FullDiskSink implements IOSink {
  _FullDiskSink(this.room);
  final int room;
  int _taken = 0;
  final Completer<void> _done = Completer<void>();

  @override
  void add(List<int> data) {
    if (_done.isCompleted) return;
    _taken += data.length;
    if (_taken > room) {
      _done.completeError(const FileSystemException('Write failed',
          'chopstats.json', OSError('No space left on device', 28)));
    }
  }

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() {
    if (!_done.isCompleted) _done.complete();
    return _done.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A file on that disk.
class _FullDiskFile implements File {
  _FullDiskFile(this.path, this.room);
  @override
  final String path;
  final int room;

  @override
  Directory get parent => Directory(FileSystemEntity.parentOf(path));

  @override
  IOSink openWrite(
          {FileMode mode = FileMode.write, Encoding encoding = utf8}) =>
      _FullDiskSink(room);

  @override
  void deleteSync({bool recursive = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final Map<int, int> _bytesInTurn = {};

/// A disk with room to spare: the sink keeps what is added and notes how
/// many bytes are added (encoded, hashed and handed to the file) in each
/// ticker turn, and the size of each piece.
class _CountingSink implements IOSink {
  final BytesBuilder kept = BytesBuilder(copy: true);
  final List<int> pieces = [];
  final Completer<void> _done = Completer<void>();

  @override
  void add(List<int> data) {
    _bytesInTurn[_turn] = (_bytesInTurn[_turn] ?? 0) + data.length;
    pieces.add(data.length);
    kept.add(data);
  }

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() {
    if (!_done.isCompleted) _done.complete();
    return _done.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A file on that disk.
class _CountingFile implements File {
  _CountingFile(this.path, this.sink);
  @override
  final String path;
  final _CountingSink sink;

  @override
  Directory get parent => Directory(FileSystemEntity.parentOf(path));

  @override
  IOSink openWrite(
          {FileMode mode = FileMode.write, Encoding encoding = utf8}) =>
      sink;

  @override
  void deleteSync({bool recursive = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Runs [write] on a disk with 64 KB free (the history is a few MB);
/// returns what it threw and how many rows it encoded.
Future<(Object?, int)> _onFullDisk(
    String dir, Future<WrittenBackupFile> Function(String path) write) async {
  _turn = 0;
  _rowsInTurn.clear();
  Object? thrown;
  await IOOverrides.runZoned(() async {
    try {
      await write('$dir/chopstats.json').timeout(const Duration(seconds: 10));
      thrown = 'returned';
    } catch (e) {
      thrown = e;
    }
  }, createFile: (path) => _FullDiskFile(path, 64 * 1024));
  return (thrown, _rowsInTurn.values.fold<int>(0, (a, b) => a + b));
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

  test('meals with big analyses are encoded about 128 KB per turn, not 200 '
      'rows', () async {
    // About 8 KB a row: 200 of them would be about 1.7 MB in one turn.
    final writer = BackupFileWriter(
        dao: _Dao(_bigMeals(1000)),
        platform: 'ios',
        clock: () => DateTime.utc(2026, 12, 13, 9));
    final (most, all) = await _rowsPerTurn(() => writer.writeRecords(
        '${tmp.path}/records.json',
        installId: _me,
        seq: 1,
        months: const {}));
    expect(all, 1000);
    expect(most, lessThanOrEqualTo(32),
        reason: '$most rows of about 8 KB were encoded in one turn of the UI '
            'isolate');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a file is handed over in pieces of about 64 KB, not a row at a time',
      () async {
    // A real IOSink makes a disk write of its own of each piece it is
    // given, however small, and the hash takes each on its own: with a
    // piece per row and per comma that was most of the time it took to
    // write a long history.
    const meals = 2000;
    const rows = meals + meals ~/ 4 + meals ~/ 20;
    final writer = BackupFileWriter(
        dao: _Dao(_history(meals)),
        platform: 'ios',
        clock: () => DateTime.utc(2026, 12, 13, 9));
    for (final (name, write) in <(
      String,
      Future<WrittenBackupFile> Function(String)
    )>[
      (
        'the records file',
        (path) =>
            writer.writeRecords(path, installId: _me, seq: 1, months: const {})
      ),
      ('Settings › Export', (path) => writer.writeFull(path, installId: _me)),
    ]) {
      final sink = _CountingSink();
      _bytesInTurn.clear();
      late WrittenBackupFile f;
      await IOOverrides.runZoned(
          () => _rowsPerTurn(
              () async => f = await write('${tmp.path}/out.json')),
          createFile: (path) => _CountingFile(path, sink));
      expect(sink.pieces.length, lessThan(rows ~/ 20),
          reason: '$name: $rows rows went out in ${sink.pieces.length} '
              'pieces');
      // A piece ends with the row that fills it (about 1 KB here).
      expect(sink.pieces, everyElement(lessThan(70 * 1024)), reason: name);
      // Nothing is held back while the event loop runs: a turn's rows
      // (over 100 bytes each) are with the file when the turn ends, so a
      // disk that is full is noticed at the next one.
      _rowsInTurn.forEach((turn, n) => expect(
          _bytesInTurn[turn] ?? 0, greaterThan(n * 100),
          reason: '$name: turn $turn encoded $n rows'));
      // The same bytes: the whole log, and the size and hash of the file.
      final written = sink.kept.takeBytes();
      expect(f.bytes, written.length, reason: name);
      expect(f.sha256, sha256.convert(written).toString(), reason: name);
      final tables = parseExportEnvelope(utf8.decode(written)).tables;
      expect(tables['meals'], hasLength(meals), reason: name);
      expect(tables['photo_ingestions'], hasLength(meals ~/ 4), reason: name);
      expect(tables['body_weight'], hasLength(meals ~/ 20), reason: name);
    }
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

  group('a write that fails part-way stops the encode at the next turn', () {
    // The disk fills up while the first turn's rows are written. The
    // writer must stop at its next write: not encode the rest of the
    // history and read every month's pictures before Export says it
    // failed (and when the open failed, the sink holds all of that in
    // memory first).
    const twoMonths = {
      '2026-11': ThumbMonthPrint(1, 10, 1),
      '2026-12': ThumbMonthPrint(1, 10, 2),
    };

    test('the records file', () async {
      final writer = BackupFileWriter(
          dao: _Dao(_history(2000), months: twoMonths),
          platform: 'ios',
          clock: () => DateTime.utc(2026, 12, 13, 9));
      final (thrown, encoded) = await _onFullDisk(
          tmp.path,
          (path) => writer.writeRecords(path,
              installId: _me, seq: 1, months: const {}));
      expect(thrown, isA<FileSystemException>());
      expect(encoded, lessThanOrEqualTo(400),
          reason: '$encoded of 2600 rows were encoded on a disk that was '
              'full after about 60');
    });

    test('Settings › Export', () async {
      final dao = _Dao(_history(2000), months: twoMonths);
      final writer = BackupFileWriter(
          dao: dao,
          platform: 'ios',
          clock: () => DateTime.utc(2026, 12, 13, 9));
      final (thrown, encoded) = await _onFullDisk(
          tmp.path, (path) => writer.writeFull(path, installId: _me));
      expect(thrown, isA<FileSystemException>());
      expect(encoded, lessThanOrEqualTo(400),
          reason: '$encoded of 2600 rows were encoded on a disk that was '
              'full after about 60');
      expect(dao.monthsRead, 0,
          reason: 'no month of pictures is read after the disk was full');
    });
  });

  group('a month of pictures that cannot be cleaned is read a turn\'s share '
      'at a time, not in one', () {
    // 300 pictures the strip refuses (not a JPEG): Settings › Export
    // skipped each before counting it, so the whole month was read and
    // stripped in one turn of the UI isolate (#189's notes). The month
    // file's pre-open loop already counted them.
    const month = '2026-11';
    BackupFileWriter writer() => BackupFileWriter(
        dao: _Dao(_history(0),
            months: const {month: ThumbMonthPrint(300, 300 * 4, 300)},
            pictures: {
              month: [
                for (var i = 0; i < 300; i++)
                  _CountingThumb(
                      i + 1, 'hash-$i', Uint8List.fromList([0, 1, 2, 3])),
              ],
            }),
        platform: 'ios',
        clock: () => DateTime.utc(2026, 12, 13, 9));

    for (final (name, write) in <(
      String,
      Future<WrittenBackupFile> Function(String)
    )>[
      (
        'an iCloud month file',
        (p) => writer().writePictures(p, installId: _me, seq: 2, month: month)
      ),
      ('Settings › Export', (p) => writer().writeFull(p, installId: _me)),
    ]) {
      test(name, () async {
        late WrittenBackupFile f;
        final (most, all) = await _rowsPerTurn(
            () async => f = await write('${tmp.path}/out.json'));
        expect(all, 300);
        expect(most, lessThanOrEqualTo(200),
            reason: '$most of $all pictures were read in one turn of the '
                'UI isolate');
        // The yields change no byte: no picture is in the file.
        final bytes = await File(f.path).readAsBytes();
        expect(f.bytes, bytes.length);
        expect(f.sha256, sha256.convert(bytes).toString());
        expect(utf8.decode(bytes), contains('"meal_thumbs":[]'));
      }, timeout: const Timeout(Duration(minutes: 2)));
    }
  });

  group('a month of pictures is encoded about 128 KB per turn, not in one',
      () {
    // 300 pictures of about 30 KB (40 KB of base64 each): stripped,
    // encoded and hashed in one turn of the UI isolate before (h4-perf
    // handoff).
    const month = '2026-11';
    BackupFileWriter writer() => BackupFileWriter(
        dao: _Dao(_history(0),
            months: const {month: ThumbMonthPrint(300, 300 * 30720, 300)},
            pictures: {
              month: [
                for (var i = 0; i < 300; i++)
                  _CountingThumb(i + 1, 'hash-$i', _picture(i)),
              ],
            }),
        platform: 'ios',
        clock: () => DateTime.utc(2026, 12, 13, 9));

    Future<void> expectWhole(WrittenBackupFile f) async {
      // The yields change no byte: the size and hash are those on disk,
      // and every picture is in it.
      final bytes = await File(f.path).readAsBytes();
      expect(f.bytes, bytes.length);
      expect(f.sha256, sha256.convert(bytes).toString());
      expect('"image_hash":'.allMatches(utf8.decode(bytes)), hasLength(300));
    }

    test('an iCloud month file', () async {
      late WrittenBackupFile f;
      final (most, all) = await _rowsPerTurn(() async => f = await writer()
          .writePictures('${tmp.path}/pictures.json',
              installId: _me, seq: 2, month: month));
      expect(all, 300);
      expect(most, lessThanOrEqualTo(5),
          reason: '$most of $all pictures were encoded in one turn of the '
              'UI isolate');
      await expectWhole(f);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('Settings › Export', () async {
      late WrittenBackupFile f;
      final (most, all) = await _rowsPerTurn(() async => f = await writer()
          .writeFull('${tmp.path}/chopstats.json', installId: _me));
      expect(all, 300);
      expect(most, lessThanOrEqualTo(5),
          reason: '$most of $all pictures were encoded in one turn of the '
              'UI isolate');
      await expectWhole(f);
    }, timeout: const Timeout(Duration(minutes: 2)));

    // The month file's pictures are all read before it is opened, so the
    // test above sees none of its writing: the rows (12 MB of utf8, the
    // sink, SHA-256) are counted here, in bytes per turn. One turn's share
    // is 128 KB and the row that crosses it (40 KB).
    test('the month file and the export are written and hashed about '
        '128 KB per turn', () async {
      for (final (name, write) in <(
        String,
        Future<WrittenBackupFile> Function(String)
      )>[
        (
          'iCloud month file',
          (path) => writer()
              .writePictures(path, installId: _me, seq: 2, month: month)
        ),
        (
          'Settings › Export',
          (path) => writer().writeFull(path, installId: _me)
        ),
      ]) {
        final sink = _CountingSink();
        _bytesInTurn.clear();
        late WrittenBackupFile f;
        await IOOverrides.runZoned(
            () => _rowsPerTurn(
                () async => f = await write('${tmp.path}/out.json')),
            createFile: (path) => _CountingFile(path, sink));
        final written = sink.kept.takeBytes();
        expect(f.bytes, written.length, reason: name);
        expect(f.sha256, sha256.convert(written).toString(), reason: name);
        expect('"image_hash":'.allMatches(utf8.decode(written)),
            hasLength(300),
            reason: name);
        final most = _bytesInTurn.values.fold<int>(0, (a, b) => a > b ? a : b);
        expect(most, lessThanOrEqualTo(200 * 1024),
            reason: '$name: $most of ${written.length} bytes were written '
                'in one turn of the UI isolate');
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a file that cannot be written ends in the error, not a hang',
        () async {
      for (final write in <Future<WrittenBackupFile> Function(String)>[
        (path) => writer()
            .writePictures(path, installId: _me, seq: 2, month: month),
        (path) => writer().writeFull(path, installId: _me),
      ]) {
        final (thrown, uncaught) = await _failing(write);
        expect(thrown, isA<FileSystemException>());
        expect(uncaught, isEmpty);
      }
    });

    test('a disk that fills part-way ends in the error, not a hang',
        () async {
      for (final write in <Future<WrittenBackupFile> Function(String)>[
        (path) => writer()
            .writePictures(path, installId: _me, seq: 2, month: month),
        (path) => writer().writeFull(path, installId: _me),
      ]) {
        final (thrown, _) = await _onFullDisk(tmp.path, write);
        expect(thrown, isA<FileSystemException>());
      }
    });
  });
}
