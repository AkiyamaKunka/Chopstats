// One photo that reaches the app as two files (services/photo/
// same_photo.dart): an iPhone keeps a photo as a HEIC, and the app can be
// handed a JPEG copy when it is shared. Shared and found by the scan too,
// it is one meal; two meals whose photos carry the same tags stay two.
//
// Real SQLite, pipeline, intakes and picture comparison over generated
// photos. Stand-ins: the model, and the decoder of a HEIC (ImageIO on a
// phone), which is told what each HEIC here shows.
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/photo_marks.dart' show PhotoMarkKind;
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/analyzer/normalize.dart'
    show makeMealThumb;
import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/services/photo/glasses.dart'
    show captureMetaFor;
import 'package:calorie_tracker/services/photo/near_print.dart'
    show LibraryNearLooks;
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/services/photo/photo_hash_memory.dart';
import 'package:calorie_tracker/services/photo/share_intake.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/dated_asset.dart';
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

  const lunchReply = AnalysisOutcome(analysis: {
    'is_food': true,
    'meal_description': 'Lunch',
    'total_calories': 800,
  }, isFood: true, wall: Duration.zero);

  PhotoPipeline pipeline(
          {MealsDao? store,
          NearCopyGuard? nearCopies,
          Future<Uint8List?> Function(Uint8List original)? thumbnailer,
          AnalysisOutcome reply = lunchReply,
          List<PhotoOutcome>? said}) =>
      PhotoPipeline(
          dao: store ?? dao,
          analyzer: FakeAnalyzer()
            ..onAnalyze = (() async => sent++)
            ..nextPhotoOutcome = reply,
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

  /// A photo of the library as the user picks it inside the app.
  IntakePhoto picked(Uint8List bytes, {String id = 'A1/L0/001'}) =>
      IntakePhoto(bytes, id, 'IMG_4321.HEIC',
          capturedAt: shot,
          deliberate: true,
          capture: captureMetaFor(bytes, 'IMG_4321.HEIC', createDate: shot));

  CoverageAuditor auditor(FakePhotoLibrary library,
          {PhotoHashMemory? photoHashes}) =>
      CoverageAuditor(
          library: library,
          dao: dao,
          hasher: (b) async => originalBytesMd5(b),
          photoHashes: photoHashes,
          thumbnailer: thumbnail);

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
      final report = await auditor(library).audit(lookbackDays: 3);
      expect(report.logged.single.assetId, 'A1/L0/001');
      expect(report.logged.single.mealId, (await meals()).single.id);
      expect(report.missing.single.assetId, 'A2/L0/001',
          reason: 'another picture with the same tags is another photo');
    });

    // Its Retry and Analyze again send the photo as one the user chose, so
    // listed there it was logged a second time.
    for (final (reply, name) in const [
      (
        AnalysisOutcome(
            error: 'The reply could not be read.', wall: Duration.zero),
        'failed',
      ),
      (
        AnalysisOutcome(
            analysis: {'is_food': false}, isFood: false, wall: Duration.zero),
        'found no food in it',
      ),
    ]) {
      test('Photo Coverage counts it as logged when the scan $name and it was '
          'then shared', () async {
        final other = heicOf(cameraJpeg(CorpusScene(1001), firstShot), tags());
        final scan = pipeline(reply: reply);
        await scan.process(scanned(original));
        await scan.process(scanned(other, id: 'A2/L0/001'));
        await pipeline().process(shared(copy));
        final meal = (await meals()).single;
        final library = FakePhotoLibrary()
          ..assets = [
            FakeAsset('A1/L0/001', 'IMG_4321.HEIC', shot, original),
            FakeAsset('A2/L0/001', 'IMG_4322.HEIC', shot, other),
          ];
        final report = await auditor(library).audit(lookbackDays: 3);
        expect([for (final i in report.logged) (i.assetId, i.mealId)],
            [('A1/L0/001', meal.id)]);
        expect([
          for (final i in [...report.failed, ...report.skippedNonFood])
            i.assetId
        ], ['A2/L0/001'], reason: 'the other photo has no meal');
      });
    }

    test('Photo Coverage reads a photo it knows again only when a photo '
        'shared around then may be the same one', () async {
      final root = Directory.systemTemp.createTempSync('same_photo_test');
      addTearDown(() => root.deleteSync(recursive: true));
      final memory = PhotoHashMemory(
          store: LocalNoBackupStore(
              root: () async => root, createMissingDirectory: true));
      final reads = <String>[];
      final weekBefore = DateTime(shot.year, shot.month, shot.day - 7, 12, 30);
      final earlier = heicOf(lunch, tags(at: weekBefore));
      final library = FakePhotoLibrary()
        ..assets = [
          DatedAsset('A1/L0/001', 'IMG_4321.HEIC', shot, original,
              onRead: () => reads.add('lunch')),
          DatedAsset('A2/L0/001', 'IMG_4200.HEIC', weekBefore, earlier,
              onRead: () => reads.add('a week before')),
        ];
      for (final file in [original, earlier]) {
        await dao.markPhotoHash(
            originalBytesMd5(file), IngestionStatus.failed);
      }
      final audits = auditor(library, photoHashes: memory);
      expect((await audits.audit(lookbackDays: 10)).failed, hasLength(2));
      expect(reads, ['lunch', 'a week before']);
      reads.clear();
      expect((await audits.audit(lookbackDays: 10)).failed, hasLength(2));
      expect(reads, isEmpty);

      await pipeline().process(shared(copy));
      final report = await audits.audit(lookbackDays: 10);
      expect(report.logged.single.assetId, 'A1/L0/001');
      expect(report.failed.single.assetId, 'A2/L0/001');
      expect(reads, ['lunch']);

      // Its original in iCloud now, and the phone offline.
      library.assets = [
        DatedAsset('A1/L0/001', 'IMG_4321.HEIC', shot, null, throwOnRead: true),
      ];
      expect((await audits.audit(lookbackDays: 10)).failed, hasLength(1),
          reason: 'it still has the verdict it got');
    });

    // The two are compared for a moment, and the meal can go meanwhile.
    test('its meal deleted while the two files are compared: the scan leaves '
        'the photo alone, and picked it is logged', () async {
      await pipeline().process(shared(copy));
      final meal = (await meals()).single;
      final scan = pipeline(thumbnailer: (b) async {
        await dao.deleteMeal(meal.id);
        return thumbnail(b);
      });
      expect((await scan.process(scanned(original))).retryable, isFalse);
      expect(await dao.photoStatus(originalBytesMd5(original)),
          (status: IngestionStatus.deleted, mealId: null),
          reason: 'as the shared file\'s row: its meal is gone');
      expect((await pipeline().process(scanned(original))).kind,
          PhotoOutcomeKind.alreadyTracked);
      expect(sent, 1);
      expect((await pipeline().process(picked(original))).kind,
          PhotoOutcomeKind.saved);
      expect(await meals(), hasLength(1));
    });
  });

  // The log counts a file as the meal of another one. The user can still
  // want a meal of it: a second serving, or two photos that were never one.
  group('"already logged" by the meal of another file:', () {
    final original = heicOf(lunch, tags());
    final copy = jpegOf(lunch, tags());

    /// [again] is told so, and logged once it is sent as a meal of its own.
    Future<void> expectWayOut(PhotoPipeline p, IntakePhoto again) async {
      final before = await meals();
      final requests = sent;
      final told = await p.process(again);
      expect((told.kind, told.reason),
          (PhotoOutcomeKind.alreadyTracked, otherFileReason));
      expect(sent, requests);

      final own = await p.process(again.asSeparateMeal());
      expect(own.kind, PhotoOutcomeKind.saved);
      expect(sent, requests + 1);
      final after = await meals();
      expect(after, hasLength(before.length + 1));
      expect(await dao.photoStatus(originalBytesMd5(again.bytes)),
          (status: IngestionStatus.saved, mealId: own.mealId));
      for (final meal in after) {
        expect((await dao.photoStatus(meal.imageHash))?.mealId, meal.id,
            reason: 'each file is its own meal\'s now');
      }

      // One meal of its own is all a file can have.
      final twice = await p.process(again.asSeparateMeal());
      expect((twice.kind, twice.reason),
          (PhotoOutcomeKind.alreadyTracked, null));
      expect(await meals(), hasLength(after.length));
    }

    test('shared, found by the scan, then picked in the app', () async {
      final p = pipeline();
      await p.process(shared(copy));
      await p.process(scanned(original));
      await expectWayOut(p, picked(original));
    });

    // Watch Camera Roll is off at first: nothing has seen the photo itself,
    // and nothing on it says that a copy of it is in the log.
    test('shared, then picked in Recent photos', () async {
      final p = pipeline();
      await p.process(shared(copy));
      final again = picked(original).withCallerAnnouncing();
      await expectWayOut(p, again);
      expect((await dao.photoMarks({'A1/L0/001': shot}))['A1/L0/001']?.kind,
          PhotoMarkKind.logged);
    });

    test('another lunch, picked after a shared one, is a meal', () async {
      final p = pipeline();
      await p.process(shared(copy));
      final other = heicOf(
          cameraJpeg(CorpusScene(1), duplicateShots[7]),
          tags(subSec: '777'));
      expect(
          (await p.process(
                  picked(other, id: 'A9/L0/001').withCallerAnnouncing()))
              .kind,
          PhotoOutcomeKind.saved);
    });

    test('found by the scan, shared, then shared again or chosen in the '
        'system picker', () async {
      final p = pipeline();
      await p.process(scanned(original));
      await p.process(shared(copy));
      await expectWayOut(p, shared(copy));
    });

    test('two bowls that look alike, cut out of one photo and shared one '
        'after the other: the second one, picked in the app', () async {
      final p = pipeline();
      final second = jpegOf(
          cameraJpeg(CorpusScene(1), duplicateShots[7]), tags());
      await p.process(shared(copy));
      final told = await p.process(shared(second));
      expect((told.kind, told.reason),
          (PhotoOutcomeKind.alreadyTracked, otherFileReason));
      await expectWayOut(p, picked(second, id: 'A3/L0/001'));
    });

    test('no answer to the photo sent as a meal of its own: the scan counts '
        'it with the other file again, and one more try logs it', () async {
      final p = pipeline();
      await p.process(shared(copy));
      await p.process(scanned(original));
      final own = picked(original).asSeparateMeal();
      final failed = await pipeline(
              reply: const AnalysisOutcome(
                  error: 'Network error',
                  retryable: true,
                  wall: Duration.zero))
          .process(own);
      expect((failed.kind, failed.retryable), (PhotoOutcomeKind.failed, true));
      expect((await p.process(scanned(original))).kind,
          PhotoOutcomeKind.alreadyTracked);
      final meal = (await meals()).single;
      expect((await dao.photoStatus(originalBytesMd5(original)))?.mealId,
          meal.id);
      expect((await p.process(own)).kind, PhotoOutcomeKind.saved);
      expect(await meals(), hasLength(2));
    });

    test('not said of a photo whose own meal is in the log', () async {
      final p = pipeline();
      await p.process(scanned(original));
      final told = await p.process(picked(original));
      expect((told.kind, told.reason),
          (PhotoOutcomeKind.alreadyTracked, null));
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

    test('sent from Photo Coverage, which has compared it and knows no way '
        'on from "already logged"', () async {
      final p = pipeline();
      final original = heicOf(lunch, tags());
      await p.process(shared(jpegOf(lunch, tags())));
      expect((await p.process(picked(original))).kind, PhotoOutcomeKind.saved);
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
