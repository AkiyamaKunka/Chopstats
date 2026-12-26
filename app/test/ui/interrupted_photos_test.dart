// The app is closed while it checks a photo and opened again soon after: the
// photo is checked again at once (releaseInterruptedPhotos). Its ledger row
// used to say "in work" for 20 minutes, since a background run might hold
// it; the runs' own record tells whether one can.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final photo = 'a' * 32;
  late DateTime clock;
  late Database db;
  late SqfliteMealsDao dao;
  setUp(() async {
    clock = DateTime(2026, 7, 24, 12);
    db = await openAppDatabase(path: inMemoryDatabasePath);
    dao = SqfliteMealsDao(db, clock: () => clock);
  });
  tearDown(() => db.close());

  /// The app takes the photo up at 12:00, is closed, and starts again after
  /// [later] with [runs] on record; what a scan is then told of the photo.
  Future<PhotoReservation> openedAgain(Duration later,
      {List<BackgroundRunRecord> runs = const [],
      bool iPhone = true,
      Future<void> Function()? whileLooking}) async {
    expect(
        (await dao.reservePhotoHash(photo, source: MealSource.appWatch)).kind,
        PhotoReservation.reserved);
    clock = clock.add(later);
    await dao.reclaimStaleProcessing();
    await releaseInterruptedPhotos(dao, clock: () => clock, iPhone: iPhone,
        loadRuns: () async {
      await whileLooking?.call();
      return runs;
    });
    return (await dao.reservePhotoHash(photo, source: MealSource.appWatch))
        .kind;
  }

  BackgroundRunRecord run(Duration ago, {bool finished = false}) =>
      BackgroundRunRecord(
          start: DateTime(2026, 7, 24, 12, 1).subtract(ago).toUtc(),
          end: finished ? DateTime(2026, 7, 24, 12).toUtc() : null,
          platform: 'x');

  test('a minute later the photo is free again', () async {
    expect(await openedAgain(const Duration(minutes: 1)),
        PhotoReservation.reserved);
  });

  test('a run that has ended, or is past its time, holds nothing', () async {
    expect(
        await openedAgain(const Duration(minutes: 1), runs: [
          run(const Duration(seconds: 30), finished: true),
          run(const Duration(minutes: 5)),
        ]),
        PhotoReservation.reserved);
  });

  test('a run that may still be at work keeps it: seconds old on iPhone, '
      'minutes on Android', () async {
    expect(
        await openedAgain(const Duration(minutes: 1),
            runs: [run(const Duration(seconds: 30))]),
        PhotoReservation.inFlight);
  });

  test('Android: a run of five minutes ago may still be at work', () async {
    expect(
        await openedAgain(const Duration(minutes: 1),
            iPhone: false, runs: [run(const Duration(minutes: 5))]),
        PhotoReservation.inFlight);
  });

  test('a run that begins while the app looks keeps the photo it takes',
      () async {
    final other = 'b' * 32;
    await openedAgain(const Duration(minutes: 1), whileLooking: () async {
      clock = clock.add(const Duration(seconds: 1));
      await dao.reservePhotoHash(other, source: MealSource.appWatch);
    });
    expect((await dao.photoStatus(other))?.status, IngestionStatus.processing);
  });

  test('a record that cannot be read leaves the photo its 20 minutes',
      () async {
    await dao.reservePhotoHash(photo, source: MealSource.appWatch);
    clock = clock.add(const Duration(minutes: 1));
    await releaseInterruptedPhotos(dao,
        clock: () => clock, loadRuns: () async => throw StateError('no store'));
    expect((await dao.photoStatus(photo))?.status, IngestionStatus.processing);
  });
}
