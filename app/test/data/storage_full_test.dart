// Saving on a phone whose storage is full, on real SQLite.
//
// A save fails there, at the statement or at its transaction's COMMIT. That
// must stay one failed save: sqflite's plugins before 2.4.5 kept a
// transaction whose COMMIT failed, and every later read and save waited
// behind it until the app was force-quit (pubspec.yaml's floor).
import 'dart:convert' show jsonEncode;
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/data/meals_logic.dart' show localChatId;
import 'package:calorie_tracker/services/photo/photo_hash.dart'
    show originalBytesMd5;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
// The phones' error texts are only read by sqflite's own class.
// ignore: depend_on_referenced_packages, implementation_imports
import 'package:sqflite_common/src/exception.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/full_phone.dart';
import '../ui/fakes.dart' show FakeAnalyzer;

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late SqfliteMealsDao dao;
  late Directory tmp;
  late DateTime now;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ct_full');
    db = await openAppDatabase(path: '${tmp.path}/t.db');
    now = DateTime(2026, 8, 2, 10);
    dao = SqfliteMealsDao(db, clock: () => now);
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
    await fillUp(db);
    final error = await errorOf(() => dao.saveBodyWeight('2026-08-02', 81.6));
    expect(error, isA<DatabaseException>());
    expect(isStorageFull(error!), isTrue, reason: '$error');
    expect(await weights(), [82.0]);

    await makeRoom(db);
    await dao.saveBodyWeight('2026-08-02', 81.6);
    expect(await weights(), [82.0, 81.6]);
  });

  // One description can be several meals (ui/described_meals.dart): a day
  // with one of them in it would look whole.
  test('several meals saved together are all there, or none is', () async {
    Meal meal(String name) => Meal(
        id: 0,
        date: '2026-08-02',
        time: '10:00 AM',
        timestamp: '2026-08-02T10:00:00.000',
        source: MealSource.manualText,
        analysis: {
          'is_food': true,
          'meal_description': name,
          'total_calories': 200,
        });
    Future<List<Object?>> names() async => [
          for (final m in await dao.mealsBetween('2026-08-02', '2026-08-02'))
            m.analysis['meal_description'],
        ];
    await noMorePages(db);
    await dao.saveMeals([meal('Eggs')]);
    expect(await names(), ['Eggs'], reason: 'premise: a short one fits');
    final long = 'Salad' * 2000;
    final error =
        await errorOf(() => dao.saveMeals([meal('Soup'), meal(long)]));
    expect(isStorageFull(error!), isTrue, reason: '$error');
    expect(await names(), ['Eggs']);

    await makeRoom(db);
    final ids = await dao.saveMeals([meal('Soup'), meal(long)]);
    expect(await names(), ['Eggs', 'Soup', long]);
    expect([for (final id in ids) (await dao.mealSnapshot(id))!.meal.analysis['meal_description']],
        ['Soup', long]);
  });

  // The phone fills up while a photo is with the AI. Neither the meal nor
  // the photo's own row, which says it is being analyzed, can be written.
  group('a photo whose meal did not fit', () {
    final bytes = Uint8List.fromList([7, 7, 7]);
    final hash = originalBytesMd5(bytes);
    late FakeAnalyzer analyzer;
    late PhotoPipeline pipeline;
    setUp(() {
      analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {
              'is_food': true,
              'meal_description': 'Chicken soup',
              'total_calories': 520,
            },
            isFood: true,
            wall: Duration.zero);
      pipeline = PhotoPipeline(
          dao: dao,
          analyzer: analyzer,
          hasher: (b) async => originalBytesMd5(b),
          thumbnailer: (_) async => null);
    });

    /// The photo, [picked] by the user or found by the automatic scan.
    Future<PhotoOutcome> offer({required bool picked}) =>
        pipeline.process(IntakePhoto(bytes, 'p1', 'IMG_1.jpg',
            capturedAt: DateTime(2026, 8, 2, 9), deliberate: picked));

    Future<void> failFirst({required bool picked}) async {
      analyzer.onAnalyze = () => fillUp(db);
      final out = await offer(picked: picked);
      analyzer.onAnalyze = null;
      expect(out.reason, intakeStorageFullReason);
      expect((await dao.photoStatus(hash))?.status, IngestionStatus.processing,
          reason: 'premise: the row could not be written either');
    }

    for (final (first, picked) in const [
      ('picked by the user', true),
      ('found by the scan', false),
    ]) {
      test('$first: picked again, it says so while there is no room, and is '
          'logged once there is', () async {
        await failFirst(picked: picked);

        final full = await offer(picked: true);
        expect(full.kind, PhotoOutcomeKind.failed);
        expect(full.reason, intakeStorageFullReason);
        expect(full.retryable, isTrue, reason: 'the add flow offers Retry');

        await makeRoom(db);
        expect((await offer(picked: true)).kind, PhotoOutcomeKind.saved);
        expect(await dao.mealsBetween('2026-08-02', '2026-08-02'),
            hasLength(1));
        expect(
            (await dao.photoStatus(hash))?.status, IngestionStatus.saved);
      });
    }

    test('stays for a later scan when nobody picks it', () async {
      await failFirst(picked: false);
      await makeRoom(db);
      expect((await offer(picked: false)).kind, PhotoOutcomeKind.inFlight);

      now = now.add(const Duration(minutes: 31));
      expect((await offer(picked: false)).kind, PhotoOutcomeKind.saved,
          reason: 'its row went stale');
    });

    test('is not taken from a run that has it now', () async {
      await failFirst(picked: true);
      await makeRoom(db);
      now = now.add(const Duration(minutes: 31));
      final other =
          await dao.reservePhotoHash(hash, source: MealSource.appWatch);
      expect(other.kind, PhotoReservation.reserved);

      expect((await offer(picked: true)).kind, PhotoOutcomeKind.inFlight);
      // Throws ReservationLost if the photo were not that run's any more.
      await dao.markPhotoHash(hash, IngestionStatus.skipped,
          ownerStamp: other.stamp);
    });
  });

  // SQLite undoes the whole import at the first row it has no room for. The
  // statement after that row fails as well, with an error that no longer
  // says why.
  group('an import that runs out of room fails as full storage, adds '
      'nothing, and brings all of it in once there is room:', () {
    final long = 'x' * 100000; // needs pages of its own
    Map<String, Object?> meal(String date, [String name = 'Oatmeal']) => {
          'chat_id': localChatId,
          'date': date,
          'time': '08:00 AM',
          'timestamp': '2026-07-30T08:00:00',
          'analysis': jsonEncode({'is_food': true, 'meal_description': name}),
        };
    Map<String, Object?> weight(String date, [String note = '']) => {
          'chat_id': localChatId,
          'date': date,
          'weight_kg': 82.5,
          'note': note,
          'logged_at': '2026-07-30T08:00:00',
        };
    for (final (what, stored, runOut, file, after) in [
      (
        'at the second meal',
        null,
        noMorePages,
        {
          'meals': [meal('2026-07-30'), meal('2026-07-31', long)],
        },
        ['2026-07-30', '2026-07-31'],
      ),
      (
        'at the second weight',
        null,
        noMorePages,
        {
          'body_weight': [weight('2026-07-30'), weight('2026-07-31', long)],
        },
        ['2026-07-30', '2026-07-31'],
      ),
      (
        'at a meal here whose date gets its zeros',
        meal('2026-7-30'),
        fillUp,
        {
          'meals': [meal('2026-07-30')],
        },
        ['2026-07-30'],
      ),
    ]) {
      test(what, () async {
        Future<List<String>> days() async => [
              for (final m
                  in await dao.mealsBetween('2026-07-01', '2026-07-31'))
                m.date,
              for (final w
                  in await dao.listBodyWeights('2026-07-01', '2026-07-31'))
                w.date,
            ];
        final json = jsonEncode(
            {'format': 'calorie_tracker_export', 'version': 1, 'tables': file});
        if (stored != null) await db.insert('meals', stored);
        await runOut(db);
        final error = await errorOf(() => dao.importJson(json));
        expect(error, isA<DatabaseException>());
        expect(isStorageFull(error!), isTrue, reason: '$error');
        expect(await days(), isEmpty);

        await makeRoom(db);
        await dao.importJson(json);
        expect(await days(), after);
      });
    }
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
