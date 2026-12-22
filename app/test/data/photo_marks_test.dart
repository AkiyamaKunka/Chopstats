// What the phone knows about each photo of the "Recent photos" grid
// (core/photo_marks.dart), read from REAL SQLite: the meals, the near-copy
// rows and the ledger beside them. Every rule, and what each leaves unsaid.
import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/near_copy.dart';
import 'package:calorie_tracker/core/photo_marks.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final taken = DateTime(2026, 11, 30, 11, 58);
  var now = DateTime(2026, 11, 30, 12, 0);
  late Database db;
  late SqfliteMealsDao dao;

  setUp(() async {
    now = DateTime(2026, 11, 30, 12, 0);
    db = await openAppDatabase(path: inMemoryDatabasePath);
    dao = SqfliteMealsDao(db, clock: () => now);
  });
  tearDown(() async => db.close());

  /// An iPhone's library id: it names one photo on one phone.
  String iphone(String name) => '$name/L0/001';

  Future<int> meal(String date,
          {String hash = '',
          String asset = '',
          Map<String, dynamic> extra = const {}}) =>
      dao.saveMeal(Meal(
          id: 0,
          date: date,
          time: '11:58 AM',
          timestamp: now.toIso8601String(),
          source: MealSource.appWatch,
          imageHash: hash,
          fileId: asset,
          analysis: {'is_food': true, 'total_calories': 600, ...extra}));

  /// The photo [hash] of the library photo [asset], reserved and about to be
  /// sent: its reservation's stamp.
  Future<String> sent(String hash, String asset, {DateTime? at}) async {
    final r = await dao.reservePhotoHash(hash,
        source: MealSource.appPhoto, reclaimDeliberate: true);
    expect(r.kind, PhotoReservation.reserved, reason: hash);
    final d = await dao.claimNearCopy(NearCopyClaim(
        imageHash: hash,
        assetId: asset,
        takenAt: at ?? taken,
        ownerStamp: r.stamp,
        deliberate: true));
    expect(d.action, NearCopyAction.send);
    return r.stamp!;
  }

  /// [hash] sent and settled as [verdict].
  Future<void> settled(String hash, String asset, IngestionStatus verdict,
      {DateTime? at}) async {
    final stamp = await sent(hash, asset, at: at);
    await dao.markPhotoHash(hash, verdict, ownerStamp: stamp);
  }

  /// [hash] sent and logged, under no library id: the meals table alone
  /// cannot answer for [asset]. The meal's id.
  Future<int> logged(String hash, String asset, {DateTime? at}) async {
    final stamp = await sent(hash, asset, at: at);
    return dao.saveMeal(
        Meal(
            id: 0,
            date: isoDate(at ?? taken),
            time: '11:58 AM',
            timestamp: now.toIso8601String(),
            source: MealSource.appPhoto,
            imageHash: hash,
            analysis: const {'is_food': true, 'total_calories': 600}),
        markStatus: IngestionStatus.saved,
        ownerStamp: stamp);
  }

  /// [hash] skipped by the scan as a near-copy of [original].
  Future<void> copyOf(String original, String hash, String asset) async {
    final r = await dao.reservePhotoHash(hash, source: MealSource.appWatch);
    final d = await dao.claimNearCopy(NearCopyClaim(
        imageHash: hash,
        assetId: asset,
        takenAt: taken.add(const Duration(seconds: 20)),
        ownerStamp: r.stamp,
        looksNear: {
          for (final n in await dao.nearCopyNeighbours(hash, taken))
            n.imageHash: n.imageHash == original,
        }));
    expect(d.action, NearCopyAction.copy);
    expect(d.of, original);
  }

  Future<PhotoMark?> markOf(String asset, {DateTime? at}) async =>
      (await dao.photoMarks({asset: at ?? taken}))[asset];

  group('a meal that names the photo', () {
    test('logged, with that meal; the first of two', () async {
      final first = await meal('2026-11-30', asset: iphone('a'));
      await meal('2026-11-30', asset: iphone('a'));
      expect(await markOf(iphone('a')),
          PhotoMark(PhotoMarkKind.logged, mealId: first));
    });

    test('a photo the app has never seen has no mark', () async {
      await meal('2026-11-30', asset: iphone('a'));
      expect(await dao.photoMarks({iphone('b'): taken}), isEmpty);
      expect(await dao.photoMarks({}), isEmpty);
      // A photo with no library id is nobody's.
      await meal('2026-11-30');
      expect(await dao.photoMarks({'': taken}), isEmpty);
    });

    // Android's ids are small numbers that repeat on another phone, and a
    // restored backup brings the old phone's.
    test('an Android id counts only for a meal of about the photo\'s day',
        () async {
      await meal('2026-08-30', asset: '1234');
      expect(await markOf('1234'), isNull,
          reason: 'the meal of another photo, three months before');
      for (final (id, date, counts) in [
        ('1', '2026-11-28', false),
        ('2', '2026-11-29', true),
        ('3', '2026-12-01', true),
        ('4', '2026-12-02', false),
      ]) {
        final mealId = await meal(date, asset: id);
        expect(await markOf(id),
            counts ? PhotoMark(PhotoMarkKind.logged, mealId: mealId) : null,
            reason: date);
      }
      // The photo's own meal, behind the other phone's.
      final own = await meal('2026-11-30', asset: '1234');
      expect(await markOf('1234'),
          PhotoMark(PhotoMarkKind.logged, mealId: own));
    });

    // Such a photo is logged for the day it was picked, not for its own.
    test('an iPhone photo taken long before its meal is logged all the same',
        () async {
      final id = await meal('2026-11-30', asset: iphone('old'));
      expect(await markOf(iphone('old'), at: DateTime(2026, 6, 2, 19)),
          PhotoMark(PhotoMarkKind.logged, mealId: id));
    });
  });

  group('a photo the app sent', () {
    test('logged: the meal the ledger names', () async {
      final id = await logged('h1', iphone('a'));
      expect(await markOf(iphone('a')),
          PhotoMark(PhotoMarkKind.logged, mealId: id));
    });

    test('no food, and a failed analysis', () async {
      await settled('h1', iphone('sky'), IngestionStatus.skipped);
      await settled('h2', iphone('blur'), IngestionStatus.failed);
      expect(await dao.photoMarks({iphone('sky'): taken, iphone('blur'): taken}),
          {
            iphone('sky'): const PhotoMark(PhotoMarkKind.noFood),
            iphone('blur'): const PhotoMark(PhotoMarkKind.failed),
          });
    });

    test('leftovers: the meal they were taken off says so, also when that '
        'meal is the evening before', () async {
      await settled('AB12', iphone('box'), IngestionStatus.skipped);
      await settled('ab13', iphone('sky'), IngestionStatus.skipped);
      await meal('2026-11-29', extra: {
        'leftover': {'leftover_photo_md5': ' ab12 ', 'fraction': 0.4},
      });
      expect(await dao.photoMarks({iphone('box'): taken, iphone('sky'): taken}),
          {
            iphone('box'): const PhotoMark(PhotoMarkKind.leftovers),
            iphone('sky'): const PhotoMark(PhotoMarkKind.noFood),
          });
    });

    test('two photos of the leftovers of one dinner: both say so, and both '
        'go with the dinner', () async {
      final photos = {iphone('box'): taken, iphone('plate'): taken};
      final dinner = await meal('2026-11-30');
      Future<void> cutBy(String hash, String asset, double left) async {
        final stamp = await sent(hash, asset);
        final stands = (await dao.mealSnapshot(dinner))!;
        final cut = applyLeftover(
            stands.meal.analysis, {'leftover_fraction': left},
            leftoverPhotoMd5: hash, appliedAtIso: now.toIso8601String())!;
        expect(
            await dao.applyLeftoverVerdict(hash, dinner, cut.adjusted,
                expectedRaw: stands.rawAnalysis, ownerStamp: stamp),
            isTrue);
      }

      await cutBy('h1', iphone('box'), 0.5);
      await cutBy('h2', iphone('plate'), 0.25);
      expect(await dao.photoMarks(photos), {
        for (final id in photos.keys)
          id: const PhotoMark(PhotoMarkKind.leftovers),
      });

      await dao.deleteMeal(dinner);
      expect(await dao.photoMarks(photos), isEmpty);
      for (final hash in ['h1', 'h2']) {
        expect((await dao.photoStatus(hash))!.status, IngestionStatus.deleted,
            reason: hash);
      }
    });

    // A copy of the photo that was shared, or the photo as it was before an
    // edit. This file has no meal of its own, so it can still get one.
    test('logged by the meal of another file: like a photo that looks the '
        'same, until it has a meal of its own', () async {
      final shared = await meal('2026-11-30', hash: 'shared');
      final stamp = await sent('h1', iphone('a'));
      await dao.markPhotoHash('h1', IngestionStatus.saved,
          mealId: shared, ownerStamp: stamp);
      expect(await markOf(iphone('a')),
          PhotoMark(PhotoMarkKind.nearCopy, mealId: shared));

      final own = await meal('2026-11-30', hash: 'h1');
      await dao.markPhotoHash('h1', IngestionStatus.saved, mealId: own);
      expect(await markOf(iphone('a')),
          PhotoMark(PhotoMarkKind.logged, mealId: own));
    });

    // No verdict says that there is no food on it: the try the user asked
    // for never got an answer.
    test('sent as a meal of its own, and that failed: so it says, and the '
        'scan leaves it alone', () async {
      await settled('h1', iphone('a'), IngestionStatus.skipped);
      const offline = PhotoOutcome(PhotoOutcomeKind.failed, 'no network',
          retryable: true);
      await processPicked(
          IntakePhoto(Uint8List(8), iphone('a'), '', deliberate: true)
              .asSeparateMeal(),
          process: (_) async {
            final stamp = await sent('h1', iphone('a'));
            await dao.releasePhotoHash('h1', ownerStamp: stamp);
            return offline;
          },
          dao: dao,
          hashPhoto: (_) async => 'h1');
      expect(await markOf(iphone('a')), const PhotoMark(PhotoMarkKind.failed));
      final scan =
          await dao.reservePhotoHash('h1', source: MealSource.appWatch);
      expect(scan.kind, PhotoReservation.claimed);
    });

    test('being analyzed: only while the run that holds it can be alive',
        () async {
      await sent('h1', iphone('a'));
      expect(await markOf(iphone('a')),
          const PhotoMark(PhotoMarkKind.analyzing));
      now = now.add(const Duration(minutes: 30));
      expect(await markOf(iphone('a')),
          const PhotoMark(PhotoMarkKind.analyzing));
      // A clock set back leaves the stamp in the future: no live run.
      for (final moved in [
        DateTime(2026, 11, 30, 12, 31),
        DateTime(2026, 11, 30, 11, 29),
      ]) {
        now = moved;
        expect(await markOf(iphone('a')), isNull, reason: '$moved');
      }
    });

    test('no mark for a photo let go, and for one whose meal was deleted',
        () async {
      final stamp = await sent('h1', iphone('a'));
      await dao.releasePhotoHash('h1', ownerStamp: stamp);
      expect(await markOf(iphone('a')), isNull);

      final id = await logged('h2', iphone('b'));
      await dao.deleteMeal(id);
      expect(await markOf(iphone('b')), isNull,
          reason: 'the user took it back');
      // A row that still says "saved" with no meal behind it.
      await logged('h3', iphone('c'));
      await db.delete('meals');
      expect(await markOf(iphone('c')), isNull);
    });

    test('edited in Photos and sent again: what became of it last', () async {
      await settled('h1', iphone('a'), IngestionStatus.failed);
      now = now.add(const Duration(minutes: 5));
      await settled('h2', iphone('a'), IngestionStatus.skipped);
      expect(await markOf(iphone('a')), const PhotoMark(PhotoMarkKind.noFood));
      // The meals table comes first: a logged photo stays logged.
      final id = await meal('2026-11-30', asset: iphone('a'));
      expect(await markOf(iphone('a')),
          PhotoMark(PhotoMarkKind.logged, mealId: id));
    });

    test('a number this phone gave to another photo since is not it',
        () async {
      await settled('h1', '77', IngestionStatus.skipped,
          at: DateTime(2026, 11, 3, 9));
      expect(await markOf('77'), isNull);
      expect(await markOf('77', at: DateTime(2026, 11, 4, 8)),
          const PhotoMark(PhotoMarkKind.noFood));
    });
  });

  group('a near-copy is what the photo it copies is', () {
    test('of a meal: that meal, also after it was logged again', () async {
      final id = await logged('orig', iphone('a'));
      await copyOf('orig', 'copy', iphone('b'));
      expect(await markOf(iphone('b')),
          PhotoMark(PhotoMarkKind.nearCopy, mealId: id));

      await dao.deleteMeal(id);
      expect(await markOf(iphone('b')), isNull);
      final again = await logged('orig', iphone('a'));
      expect(again, isNot(id));
      expect(await markOf(iphone('b')),
          PhotoMark(PhotoMarkKind.nearCopy, mealId: again));
    });

    test('of a photo with no food, and of leftovers', () async {
      await settled('sky', iphone('a'), IngestionStatus.skipped);
      await copyOf('sky', 'sky2', iphone('b'));
      expect(await markOf(iphone('b')), const PhotoMark(PhotoMarkKind.noFood));
      await meal('2026-11-30', extra: {
        'leftover': {'leftover_photo_md5': 'sky'},
      });
      expect(
          await markOf(iphone('b')), const PhotoMark(PhotoMarkKind.leftovers));
    });

    test('logged as a separate meal, it is a meal of its own', () async {
      await logged('orig', iphone('a'));
      await copyOf('orig', 'copy', iphone('b'));
      now = now.add(const Duration(minutes: 1));
      final own = await logged('copy', iphone('b'));
      expect(await markOf(iphone('b')),
          PhotoMark(PhotoMarkKind.logged, mealId: own));
    });

    test('no mark of a photo whose analysis failed: nobody tried the copy',
        () async {
      await settled('orig', iphone('a'), IngestionStatus.skipped);
      await copyOf('orig', 'copy', iphone('b'));
      await settled('orig', iphone('a'), IngestionStatus.failed);
      expect(await markOf(iphone('a')), const PhotoMark(PhotoMarkKind.failed));
      expect(await markOf(iphone('b')), isNull);
    });
  });

  test('more photos than SQLite takes in one question', () async {
    final ids = {for (var i = 0; i < 1203; i++) iphone('p$i'): taken};
    final first = await meal('2026-11-30', asset: iphone('p0'));
    final last = await meal('2026-11-30', asset: iphone('p1202'));
    await settled('h700', iphone('p700'), IngestionStatus.skipped);
    expect(await dao.photoMarks(ids), {
      iphone('p0'): PhotoMark(PhotoMarkKind.logged, mealId: first),
      iphone('p700'): const PhotoMark(PhotoMarkKind.noFood),
      iphone('p1202'): PhotoMark(PhotoMarkKind.logged, mealId: last),
    });
  });

  test('reading the marks writes nothing', () async {
    final id = await logged('orig', iphone('a'));
    await copyOf('orig', 'copy', iphone('b'));
    await sent('busy', iphone('c'));
    await settled('sky', iphone('d'), IngestionStatus.skipped);
    Future<List<Object>> all() async => [
          for (final table in ['meals', 'photo_ingestions', 'near_copy_photos'])
            await db.query(table),
        ];
    final before = await all();
    // Late enough that a claim would prune rows and take over the busy one.
    now = now.add(const Duration(days: 60));
    expect(
        await dao.photoMarks({
          for (final p in ['a', 'b', 'c', 'd']) iphone(p): taken,
        }),
        {
          iphone('a'): PhotoMark(PhotoMarkKind.logged, mealId: id),
          iphone('b'): PhotoMark(PhotoMarkKind.nearCopy, mealId: id),
          iphone('d'): const PhotoMark(PhotoMarkKind.noFood),
        });
    expect(await all(), before);
  });
}
