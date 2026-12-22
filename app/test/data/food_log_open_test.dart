// Opening the food log at the app's start (openFoodLog).
//
// On a phone with no storage left SQLite cannot open the log: it finds no
// room for its working files, and says only "disk I/O error". So the app
// asks with a small test file whether there is room, for the start-up
// screen to name the cause, and it opens the log anew at the next try: a
// failure that is kept would need a force-quit, also after space is freed.
// Here the log fails to open for another reason: the file is no database.
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/full_phone.dart';

/// Files whose names end in .probe cannot be written: no space is left.
final class _FullPhone extends IOOverrides {
  final List<String> tried = [];

  @override
  File createFile(String path) {
    if (!path.endsWith('.probe')) return super.createFile(path);
    tried.add(path);
    return _NoRoom();
  }
}

class _NoRoom extends Fake implements File {
  @override
  Future<File> writeAsBytes(List<int> bytes,
      {FileMode mode = FileMode.write, bool flush = false}) async {
    expect(bytes.length, greaterThan(32 * 1024),
        reason: 'more than the -shm file the open needs');
    expect(flush, isTrue, reason: 'on the disk, not only in memory');
    throw const FileSystemException(
        'writeFrom failed', 'f', OSError('No space left on device', 28));
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async =>
      throw const FileSystemException(
          'delete failed', 'f', OSError('No such file or directory', 2));
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory dir;
  File log() => File('${dir.path}/$kDatabaseFileName');
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('ct_open');
    await databaseFactory.setDatabasesPath(dir.path);
    log().writeAsStringSync('not a database ' * 100);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<FoodLogNotOpened> failure() async {
    try {
      await openFoodLog();
    } on FoodLogNotOpened catch (e) {
      return e;
    }
    fail('the log opened');
  }

  test('a phone with no room: the error says so', () async {
    final phone = _FullPhone();
    final error = await IOOverrides.runWithIOOverrides(failure, phone);
    expect(error.storageFull, isTrue);
    expect(phone.tried, ['${log().path}.probe'], reason: 'beside the log');
  });

  test('a write that found no room says it by itself', () async {
    expect(await noRoomForLog(await storageFullError()), isTrue);
  });

  test("a phone with room: not full, the database's own text, and nothing "
      'left beside the log', () async {
    final error = await failure();
    expect(error.storageFull, isFalse);
    expect(error.cause, isA<DatabaseException>());
    expect('$error', '${error.cause}');
    expect([for (final f in dir.listSync()) f.path],
        isNot(contains(endsWith('.probe'))));
  });

  // Last: from here on the app's one database is open.
  test('the next try opens the log anew, and sweeps it', () async {
    await failure();
    log().deleteSync();
    // The log as a run that died left it.
    final before = await openAppDatabase(path: log().path);
    await before.insert('photo_ingestions', {
      'chat_id': 1,
      'image_hash': 'a' * 32,
      'first_seen_at': '2026-08-01T08:00:00',
      'last_seen_at': '2026-08-01T08:00:00',
      'source': 'app_watch',
      'status': 'processing',
    });
    await before.close();

    final dao = await openFoodLog();
    expect((await dao.photoStatus('a' * 32))?.status,
        isNot(IngestionStatus.processing));
    final db = await appDatabase();
    expect(await appDatabase(), same(db), reason: 'one handle, as before');
    await db.close();
  });
}
