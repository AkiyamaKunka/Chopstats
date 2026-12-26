// The line an export carries for whoever opens it (backup_format.dart
// envelopePrefix, notice). The app and every version before it read the
// file as if the line were not there, and without one the file is the same
// to the byte.
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/backup/backup_files.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _me = '0123456789abcdef0123456789abcdef';
const _notice = '热量和营养由AI生成，仅供参考';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final now = DateTime.utc(2026, 11, 11, 9);

  test('the line stands before the header, and only when there is one', () {
    const header = BackupHeader(
        kind: BackupKind.full, installId: _me, seq: 0, platform: 'ios');
    final plain = header.envelopePrefix(now);
    expect(
        plain,
        startsWith('{"format":"calorie_tracker_export","version":2,'
            '"exported_at":"2026-11-11T09:00:00.000Z","backup":{'));
    expect(header.envelopePrefix(now, notice: _notice),
        plain.replaceFirst(',"backup":', ',"notice":"$_notice","backup":'));
  });

  test('a file with it is read, and imported, like any other', () async {
    final tmp = await Directory.systemTemp.createTemp('ct_notice');
    addTearDown(() => tmp.delete(recursive: true));
    final from = await openAppDatabase(path: '${tmp.path}/a.db');
    addTearDown(from.close);
    final to = await openAppDatabase(path: '${tmp.path}/b.db');
    addTearDown(to.close);
    final log = SqfliteMealsDao(from, clock: () => now);
    await log.saveMeal(const Meal(
      id: 0,
      date: '2026-11-09',
      time: '12:00 PM',
      timestamp: '2026-11-09T12:00:00.000',
      source: MealSource.appPhoto,
      analysis: {
        'is_food': true,
        'total_calories': 400,
        'meal_description': 'Noodles',
      },
    ));
    final file = await BackupFileWriter(
            dao: log, platform: 'ios', clock: () => now)
        .writeFull('${tmp.path}/export.json', installId: _me, notice: _notice);
    final text = await File(file.path).readAsString();
    expect((jsonDecode(text) as Map)['notice'], _notice);
    expect(parseBackupHeader(utf8.encode(text))!.meals, 1);
    final summary =
        await SqfliteMealsDao(to, clock: () => now).importJson(text);
    expect(summary.added['meals'], 1);
  });
}
