/// A [BackupCoordinator] over real SQLite and an in-memory iCloud folder
/// with the Swift owner rule ([FakeCloudTransport]), for test files beside
/// backup_coordinator_test.dart. The same harness as that file's, as a
/// class: this phone's database and another phone's, the folder, the
/// preferences and a fixed clock.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/services/backup/backup_files.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:calorie_tracker/services/backup/backup_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_cloud_transport.dart';

/// Another iPhone's install id.
const otherInstall = 'fedcba9876543210fedcba9876543210';

/// A third iPhone's install id.
const thirdInstall = 'abcdefabcdefabcdefabcdefabcdefab';

/// A tiny valid JPEG, [tag] making each one different.
Uint8List rigJpeg(int tag) => Uint8List.fromList([
      0xFF, 0xD8, 0xFF, 0xDB, 0x00, 0x04, tag, tag, 0xFF, 0xC0, 0x00, 0x04, //
      1, 1, 0xFF, 0xDA, 0x00, 0x04, 0, 0, 1, 2, 3, 0xFF, 0xD9,
    ]);

class BackupCoordinatorRig {
  late Directory tmp;
  late Database db, otherDb;
  late SqfliteMealsDao dao, otherDao;
  late FakeCloudTransport cloud;
  late SharedPreferences prefs;
  late DateTime now;
  late BackupCoordinator c;

  /// Databases opened by the test ([openLog]), closed in [tearDown].
  final List<Database> _extra = [];

  /// Once per test file, before any [setUp].
  static void initFfi() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  BackupCoordinator make({bool ui = true}) => BackupCoordinator(
        dao: dao,
        transport: cloud,
        prefs: prefs,
        tempDir: () async => tmp,
        uiEngine: ui,
        clock: () => now,
        gatherWait: Duration.zero,
      );

  Future<void> setUp() async {
    tmp = await Directory.systemTemp.createTemp('ct_backup_rig');
    db = await openAppDatabase(path: '${tmp.path}/me.db');
    otherDb = await openAppDatabase(path: '${tmp.path}/other.db');
    now = DateTime.utc(2026, 11, 11, 9);
    dao = SqfliteMealsDao(db, clock: () => now);
    otherDao = SqfliteMealsDao(otherDb, clock: () => now);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    cloud = FakeCloudTransport();
    c = make();
  }

  Future<void> tearDown() async {
    await c.stop();
    for (final d in _extra) {
      await d.close();
    }
    await db.close();
    await otherDb.close();
    await tmp.delete(recursive: true);
  }

  /// Another app database under [tmp], closed in [tearDown].
  Future<SqfliteMealsDao> openLog(String name) async {
    final d = await openAppDatabase(path: '${tmp.path}/$name.db');
    _extra.add(d);
    return SqfliteMealsDao(d, clock: () => now);
  }

  /// One meal on [d]'s log: typed when [hash] is empty, else a photo meal
  /// with that hash (saved in the ledger too). [name] is its description.
  Future<int> seed(SqfliteMealsDao d, String date,
          {String hash = '', String? name}) =>
      d.saveMeal(
          Meal(
            id: 0,
            date: date,
            time: '12:00 PM',
            timestamp:
                '${date}T12:00:00.${hash.isEmpty ? date.hashCode % 1000 : 0}',
            source: hash.isEmpty ? MealSource.manualText : MealSource.appWatch,
            imageHash: hash,
            analysis: {
              'is_food': true,
              'total_calories': 300,
              'meal_description': name ?? date,
            },
          ),
          markStatus: hash.isEmpty ? null : IngestionStatus.saved);

  /// The notice answered Keep On (as answerNotice stores it, without the
  /// run it starts).
  Future<void> noticeAnswered() async {
    await prefs.setBool(BackupPrefs.kNoticeSeen, true);
    await prefs.setBool(BackupPrefs.kEnabled, true);
  }

  /// [noticeAnswered], and G4's 24 h passed.
  Future<void> ready() async {
    await noticeAnswered();
    await prefs.setString(BackupPrefs.kFirstEmptyAt,
        now.subtract(const Duration(days: 2)).toIso8601String());
  }

  Future<BackupState> run({bool background = false}) =>
      c.runForTest(background: background);

  /// [from]'s records file as [installId] writes it at [seq], put at
  /// [path] in the folder (its pictures not written).
  Future<void> putRecords(SqfliteMealsDao from,
      {required String installId,
      int seq = 5,
      String path = kRecordsFileName}) async {
    final w = BackupFileWriter(dao: from, platform: 'ios', clock: () => now);
    final prints = await from.thumbMonthPrints();
    final f = await w.writeRecords('${tmp.path}/$installId-$seq.json',
        installId: installId,
        seq: seq,
        months: {for (final e in prints.entries) e.key: e.value.count});
    cloud.files[path] = await File(f.path).readAsBytes();
  }

  /// Another phone's backup, written by the real writer into the folder:
  /// [meals] October photo meals, with their pictures unless
  /// [withPictures] is false.
  Future<void> otherPhoneBackup(
      {int meals = 3,
      String path = kRecordsFileName,
      bool withPictures = true}) async {
    for (var i = 0; i < meals; i++) {
      final id = await seed(
          otherDao, '2026-10-${(i + 1).toString().padLeft(2, '0')}',
          hash: 'o$i');
      if (withPictures) await otherDao.saveMealThumb(id, rigJpeg(i));
    }
    await putRecords(otherDao, installId: otherInstall, path: path);
    final w =
        BackupFileWriter(dao: otherDao, platform: 'ios', clock: () => now);
    final prints = await otherDao.thumbMonthPrints();
    for (final m in prints.keys) {
      final p = await w.writePictures('${tmp.path}/o-$m.json',
          installId: otherInstall, seq: 5, month: m);
      cloud.files[picturesPath(m)] = await File(p.path).readAsBytes();
    }
  }
}
