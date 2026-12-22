// One photo that reaches the app as two files (services/photo/
// same_photo.dart): an iPhone keeps a photo as a HEIC, and the app can be
// handed a JPEG copy when it is shared. Shared and found by the scan too,
// it is one meal; two meals whose photos carry the same tags stay two.
//
// Real SQLite, pipeline, intakes and picture comparison over generated
// photos. Stand-ins: the model, and the decoder of a HEIC (ImageIO on a
// phone), which is told what each HEIC here shows.
import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/analyzer/normalize.dart'
    show makeMealThumb;
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/services/photo/glasses.dart'
    show captureMetaFor;
import 'package:calorie_tracker/services/photo/near_print.dart'
    show LibraryNearLooks;
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/services/photo/share_intake.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/near_copy_corpus.dart';
import '../ui/fakes.dart' show FakeAnalyzer;
import 'exif_capture_test.dart' show fillCapture, heic;
import 'share_intake_test.dart' show FakeShareSource;
import 'watcher_test.dart' show FakeAsset, FakePhotoLibrary;

/// A store whose lookup by shutter press fails.
class _LockedDao extends SqfliteMealsDao {
  _LockedDao(super.db);

  @override
  Future<List<int>> mealIdsWithShutterKey(
          String key, String fromDate, String toDate) async =>
      throw StateError('database is locked');
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final now = DateTime.now();
  // Yesterday at 12:30:05, inside every dating window.
  final shot = DateTime(now.year, now.month, now.day - 1, 12, 30, 5);

  /// The tags the camera writes for one shutter press.
  void Function(img.ExifData) tags(
      {DateTime? at, String? subSec = '481', String model = 'iPhone 17'}) {
    String two(int n) => n.toString().padLeft(2, '0');
    final t = at ?? shot;
    return (exif) => fillCapture(exif,
        make: 'Apple',
        model: model,
        original: '${t.year}:${two(t.month)}:${two(t.day)} '
            '${two(t.hour)}:${two(t.minute)}:${two(t.second)}',
        subSec: subSec,
        gps: false);
  }

  /// What each HEIC made here shows, by its md5.
  final shownBy = <String, Uint8List>{};

  /// [picture] as the HEIC the library keeps. No two have the same bytes,
  /// whatever their tags: the size of the small copy inside differs.
  Uint8List heicOf(Uint8List picture, void Function(img.ExifData) tags) {
    final bytes = heic(
        tags: tags, extents: [(4032, 3024), (320, 240 + shownBy.length)]);
    shownBy[originalBytesMd5(bytes)] = picture;
    return bytes;
  }

  /// [picture] as the JPEG copy a share hands over: encoded again, with
  /// the tags of the original.
  Uint8List jpegOf(Uint8List picture, void Function(img.ExifData) tags) {
    final image = img.decodeJpg(picture)!;
    image.exif = img.ExifData();
    tags(image.exif);
    return img.encodeJpg(image, quality: 80);
  }

  Future<Uint8List?> thumbnail(Uint8List original) async =>
      makeMealThumb(shownBy[originalBytesMd5(original)] ?? original);

  late Database db;
  late SqfliteMealsDao dao;
  late int sent;

  setUp(() async {
    db = await openAppDatabase(path: inMemoryDatabasePath);
    dao = SqfliteMealsDao(db);
    sent = 0;
  });
  tearDown(() => db.close());

  PhotoPipeline pipeline(
          {MealsDao? store,
          NearCopyGuard? nearCopies,
          Future<Uint8List?> Function(Uint8List original)? thumbnailer,
          List<PhotoOutcome>? said}) =>
      PhotoPipeline(
          dao: store ?? dao,
          analyzer: FakeAnalyzer()
            ..onAnalyze = (() async => sent++)
            ..nextPhotoOutcome = const AnalysisOutcome(analysis: {
              'is_food': true,
              'meal_description': 'Lunch',
              'total_calories': 800,
            }, isFood: true, wall: Duration.zero),
          nearCopies: nearCopies,
          onOutcome: (_, o) => said?.add(o),
          hasher: (b) async => originalBytesMd5(b),
          thumbnailer: thumbnailer ?? thumbnail);

  Future<List<Meal>> meals() => dao.mealsBetween(
      isoDate(DateTime(now.year, now.month, now.day - 10)), isoDate(now));

  /// A photo as a share hands it over: the user's choice, no library id.
  IntakePhoto shared(Uint8List bytes) => IntakePhoto(bytes, '', 'IMG_4321.JPG',
      deliberate: true, capture: captureMetaFor(bytes, 'IMG_4321.JPG'));

  /// A photo as the scan of the library finds it.
  IntakePhoto scanned(Uint8List bytes, {String id = 'A1/L0/001'}) =>
      IntakePhoto(bytes, id, 'IMG_4321.HEIC',
          capturedAt: shot,
          capture: captureMetaFor(bytes, 'IMG_4321.HEIC', createDate: shot));

  final lunch = cameraJpeg(CorpusScene(1), firstShot);

  group('one photo in two files is one meal', () {
    final original = heicOf(lunch, tags());
    final copy = jpegOf(lunch, tags());

    for (final shareFirst in [true, false]) {
      test(
          shareFirst
              ? 'shared as a JPEG, then found by the scan as a HEIC'
              : 'found by the scan as a HEIC, then shared as a JPEG', () async {
        final said = <PhotoOutcome>[];
        final p = pipeline(said: said);
        final library = FakePhotoLibrary()
          ..assets = [FakeAsset('A1/L0/001', 'IMG_4321.HEIC', shot, original)];
        final source = FakeShareSource();
        p.bindStream(ShareIntake(
                source: source,
                readBytes: (_) async => copy,
                cleanup: (_) async {})
            .photos());
        final intake =
            LibraryPhotoIntake(lookbackDays: () => 3, library: library);
        intake.attachSink((photo, _) async => !(await p.enqueue(photo)).retryable);

        Future<void> share() async {
          final before = said.length;
          source.controller.add(['/shared/IMG_4321.JPG']);
          while (said.length == before) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        }

        if (shareFirst) {
          await share();
          await intake.backfillScan();
        } else {
          await intake.backfillScan();
          await share();
        }

        final meal = (await meals()).single;
        expect(meal.date, isoDate(shot));
        expect(sent, 1, reason: 'one photo, one request');
        expect([for (final o in said) o.kind],
            [PhotoOutcomeKind.saved, PhotoOutcomeKind.alreadyTracked]);
        for (final file in [original, copy]) {
          expect(await dao.photoStatus(originalBytesMd5(file)),
              (status: IngestionStatus.saved, mealId: meal.id),
              reason: 'both files are that meal\'s');
        }
        await p.dispose();
      });
    }

    test('shared as a JPEG, then as the HEIC itself', () async {
      final p = pipeline();
      await p.process(shared(copy));
      expect((await p.process(shared(original))).kind,
          PhotoOutcomeKind.alreadyTracked);
      expect(await meals(), hasLength(1));
      expect(sent, 1);
    });

    test('the meal deleted settles both files: no scan brings it back, and '
        'the user can still log the photo again', () async {
      final p = pipeline();
      await p.process(shared(copy));
      await p.process(scanned(original));
      await dao.deleteMeal((await meals()).single.id);
      expect((await p.process(scanned(original))).kind,
          PhotoOutcomeKind.alreadyTracked);
      expect(await meals(), isEmpty);
      expect((await p.process(shared(copy))).kind, PhotoOutcomeKind.saved);
      expect(await meals(), hasLength(1));
    });

    test('a second shot of the plate seconds later is a near-copy of it',
        () async {
      final again = heicOf(cameraJpeg(CorpusScene(1), duplicateShots[7]),
          tags(at: shot.add(const Duration(seconds: 4)), subSec: '120'));
      final files = {'A1/L0/001': original, 'A2/L0/001': again};
      final p = pipeline(
          nearCopies: NearCopyGuard(
              store: dao,
              looks: LibraryNearLooks((id) => thumbnail(files[id]!)),
              enabled: () => true));
      await p.process(shared(copy));
      await p.process(scanned(original));
      await p.process(scanned(again, id: 'A2/L0/001'));
      final meal = (await meals()).single;
      expect(sent, 1);
      expect([
        for (final c in await dao.nearCopiesOfMeal(meal.id)) c.assetId
      ], ['A2/L0/001'], reason: 'Edit meal offers it as a separate meal');
    });

    test('Photo Coverage counts it as logged, and only it', () async {
      // Shared with Watch Camera Roll off: no scan has settled the HEIC.
      await pipeline().process(shared(copy));
      final other = heicOf(cameraJpeg(CorpusScene(1001), firstShot), tags());
      final library = FakePhotoLibrary()
        ..assets = [
          FakeAsset('A2/L0/001', 'IMG_4322.HEIC', shot, other),
          FakeAsset('A1/L0/001', 'IMG_4321.HEIC', shot, original),
        ];
      final report = await CoverageAuditor(
              library: library,
              dao: dao,
              hasher: (b) async => originalBytesMd5(b),
              thumbnailer: thumbnail)
          .audit(lookbackDays: 3);
      expect(report.logged.single.assetId, 'A1/L0/001');
      expect(report.logged.single.mealId, (await meals()).single.id);
      expect(report.missing.single.assetId, 'A2/L0/001',
          reason: 'another picture with the same tags is another photo');
    });
  });

  // Every way two different meals can end up with photos of one shutter
  // press, as their tags tell it. Each is logged, whichever comes first.
  group('two meals whose photos carry the same tags are two meals:', () {
    Uint8List crop(Uint8List jpeg, int x, int y, int w, int h) =>
        img.encodeJpg(img.copyCrop(img.decodeJpg(jpeg)!,
            x: x, y: y, width: w, height: h));
    final dinner = cameraJpeg(CorpusScene(1001), firstShot);
    Uint8List collage() {
      final sheet = img.Image(width: 400, height: 300);
      for (final (i, jpeg) in [lunch, dinner].indexed) {
        img.compositeImage(sheet, img.decodeJpg(crop(jpeg, 100, 0, 200, 300))!,
            dstX: 200 * i);
      }
      return img.encodeJpg(sheet);
    }

    for (final (name, first, second, subSec) in [
      (
        'two shots of one second, from a camera that keeps no fraction',
        lunch,
        cameraJpeg(CorpusScene(1), const CorpusShot('next', noiseSeed: 7)),
        null
      ),
      (
        'two shots of one second, from a camera whose fraction is always 0',
        lunch,
        cameraJpeg(CorpusScene(1), const CorpusShot('next', noiseSeed: 7)),
        '000'
      ),
      (
        'two phones of one model at the same instant',
        lunch,
        dinner,
        '481',
      ),
      (
        'a camera whose clock stands still: the plate, and what is left of it',
        lunch,
        cameraJpeg(CorpusScene(1), firstShot, extra: CorpusExtra.leftovers),
        '481',
      ),
      (
        'the photo, and one dish cropped out of it to another shape',
        lunch,
        crop(lunch, 100, 0, 160, 300),
        '481',
      ),
      (
        'the photo, and one dish cropped out of it to the same shape',
        lunch,
        crop(lunch, 60, 40, 280, 210),
        '481',
      ),
      (
        'the two halves of one photo of two plates',
        crop(lunch, 0, 0, 200, 300),
        crop(lunch, 200, 0, 200, 300),
        '481',
      ),
      (
        'the photo, and a collage made of it and another',
        lunch,
        collage(),
        '481',
      ),
    ]) {
      for (final shareFirst in [true, false]) {
        test('$name (${shareFirst ? 'shared, scanned' : 'scanned, shared'})',
            () async {
          final press = tags(subSec: subSec);
          final p = pipeline();
          final photos = shareFirst
              ? [
                  shared(jpegOf(first, press)),
                  scanned(heicOf(second, press)),
                ]
              : [
                  scanned(heicOf(first, press)),
                  shared(jpegOf(second, press)),
                ];
          for (final photo in photos) {
            expect((await p.process(photo)).kind, PhotoOutcomeKind.saved);
          }
          expect(await meals(), hasLength(2));
        });
      }
    }

    test('another camera at the same instant', () async {
      final p = pipeline();
      await p.process(shared(jpegOf(lunch, tags())));
      final other = heicOf(lunch, tags(model: 'iPhone 16'));
      expect(
          (await p.process(scanned(other))).kind, PhotoOutcomeKind.saved);
    });

    test('two photos of the library', () async {
      // Each has a library id of its own: one duplicated in Photos, say.
      final p = pipeline();
      await p.process(scanned(heicOf(lunch, tags())));
      final duplicate = heicOf(lunch, tags());
      expect((await p.process(scanned(duplicate, id: 'A2/L0/001'))).kind,
          PhotoOutcomeKind.saved);
      expect(await meals(), hasLength(2));
    });

    for (final (days, kind) in [
      (2, PhotoOutcomeKind.alreadyTracked),
      (3, PhotoOutcomeKind.saved),
    ]) {
      test('the meal moved $days days away: ${kind.name}', () async {
        final p = pipeline();
        await p.process(shared(jpegOf(lunch, tags())));
        await db.update('meals', {
          'date': isoDate(DateTime(shot.year, shot.month, shot.day - days))
        });
        expect((await p.process(scanned(heicOf(lunch, tags())))).kind, kind);
      });
    }
  });

  group('the user asked for a meal of the photo:', () {
    test('sent as a meal of its own', () async {
      final p = pipeline();
      final copy = jpegOf(lunch, tags());
      await p.process(scanned(heicOf(lunch, tags())));
      final own = IntakePhoto(copy, '', 'IMG_4321.JPG',
          deliberate: true,
          separateMeal: true,
          capture: captureMetaFor(copy, 'IMG_4321.JPG'));
      expect((await p.process(own)).kind, PhotoOutcomeKind.saved);
      expect(await meals(), hasLength(2));
    });

    test('picked from the recent photos', () async {
      final p = pipeline();
      final original = heicOf(lunch, tags());
      await p.process(shared(jpegOf(lunch, tags())));
      final picked = IntakePhoto(original, 'A1/L0/001', 'IMG_4321.HEIC',
          capturedAt: shot,
          deliberate: true,
          capture: captureMetaFor(original, 'IMG_4321.HEIC'));
      expect((await p.process(picked)).kind, PhotoOutcomeKind.saved);
      expect(await meals(), hasLength(2));
    });

    test('shared again in the other format after its meal was deleted',
        () async {
      final p = pipeline();
      await p.process(shared(jpegOf(lunch, tags())));
      await dao.deleteMeal((await meals()).single.id);
      expect((await p.process(shared(heicOf(lunch, tags())))).kind,
          PhotoOutcomeKind.saved);
    });
  });

  group('when it cannot be told, the photo is logged:', () {
    final original = heicOf(lunch, tags());
    final copy = jpegOf(lunch, tags());

    Future<void> logsBoth(PhotoPipeline p) async {
      expect((await p.process(shared(copy))).kind, PhotoOutcomeKind.saved);
      expect((await p.process(scanned(original))).kind, PhotoOutcomeKind.saved);
      expect(await meals(), hasLength(2));
    }

    test('the meal has no picture of its own', () async {
      await logsBoth(pipeline(
          thumbnailer: (b) async =>
              identical(b, copy) ? null : await thumbnail(b)));
    });

    test('the photo cannot be decoded', () async {
      await logsBoth(pipeline(
          thumbnailer: (b) async =>
              identical(b, original) ? null : await thumbnail(b)));
    });

    test('the decoder throws', () async {
      await logsBoth(pipeline(
          thumbnailer: (b) async => identical(b, original)
              ? throw StateError('no decoder')
              : await thumbnail(b)));
    });

    test('the store cannot be asked', () async {
      await logsBoth(pipeline(store: _LockedDao(db)));
    });
  });

  test('a run cut off while it compares lets the photo go for the next',
      () async {
    final original = heicOf(lunch, tags());
    await pipeline().process(shared(jpegOf(lunch, tags())));
    late PhotoPipeline cut;
    cut = pipeline(thumbnailer: (b) async {
      await cut.abandon();
      return thumbnail(b);
    });
    final out = await cut.process(scanned(original));
    expect(out.retryable, isTrue);
    expect(await dao.photoStatus(originalBytesMd5(original)), isNull);
    expect((await pipeline().process(scanned(original))).kind,
        PhotoOutcomeKind.alreadyTracked);
    expect(await meals(), hasLength(1));
  });
}
