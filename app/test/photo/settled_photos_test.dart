// A photo that has its verdict is not read again by the next start of the
// app (or by the background run) only to learn that: its md5 is remembered
// (photo_hash_memory_test) and the ledger is asked by it.
//
// The scan, the photo pipeline and the ledger here are the real ones, over
// a real database; the photo library and the AI service are fakes. The
// second group is the one that matters most: a photo wrongly taken for a
// settled one is a meal missing from the log, and nothing would say so.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/services/photo/photo_changes.dart';
import 'package:calorie_tracker/services/photo/photo_hash.dart';
import 'package:calorie_tracker/services/photo/photo_hash_memory.dart';
import 'package:calorie_tracker/services/photo/scan_status.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/ui/background_glue.dart' show drainBackfill;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/dated_asset.dart';
import '../support/meal_writes.dart';
import '../support/photo_scan_rig.dart'
    show ScriptedAnalyzer, foodReply, serverBusyReply, shownOf;
import 'watcher_test.dart' show FakePhotoLibrary;

/// A failure the pipeline keeps: the automatic scans never try it again.
const AnalysisOutcome _failureKept = AnalysisOutcome(
    error: 'The reply could not be read.', wall: Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory root;
  late Database db;
  late SqfliteMealsDao dao;
  late FakePhotoLibrary library;
  late ScriptedAnalyzer analyzer;

  /// What the phone's clock says.
  late DateTime now;

  /// The ids of the originals read, in order, and how often the document of
  /// remembered hashes was written, by every start of a test.
  late List<String> reads;
  late int writes;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('settled_photos_test');
    now = DateTime(2026, 12, 21, 19, 30);
    db = await openAppDatabase(path: inMemoryDatabasePath);
    dao = SqfliteMealsDao(db, clock: () => now);
    library = FakePhotoLibrary();
    analyzer = ScriptedAnalyzer();
    reads = [];
    writes = 0;
  });
  tearDown(() async {
    await db.close();
    root.deleteSync(recursive: true);
  });

  LocalNoBackupStore store() => LocalNoBackupStore(
      root: () async => root,
      createMissingDirectory: true,
      beforeRename: (temp) async {
        if (temp.path.contains('/$photoHashesDocument.json.')) writes++;
      });

  Uint8List bytesOf(int n) => Uint8List.fromList([n, 7, 7]);
  String md5Of(int n) => originalBytesMd5(bytesOf(n));

  /// Photo number [n] (its bytes, and what [ScriptedAnalyzer.script] answers
  /// for it), taken at [at] and last changed at [changed], or when taken.
  DatedAsset photo(String id, int n, DateTime at, {DateTime? changed}) =>
      DatedAsset(id, 'IMG_$id.HEIC', at, bytesOf(n),
          changed: changed, onRead: () => reads.add(id));

  Future<IngestionStatus?> statusOf(int n) async =>
      (await dao.photoStatus(md5Of(n)))?.status;

  /// One start of the app, or of the background run: nothing in memory yet,
  /// over the same library, ledger and document. [remembers] false: as if
  /// nothing were ever remembered. [limit]: how long a lookup may take
  /// (long enough here for the slowest machine).
  ({
    LibraryPhotoIntake intake,
    PhotoPipeline pipeline,
    PhotoScanStatus status,
    List<(String, PhotoOutcomeKind)> outcomes,
  }) start(
      {bool remembers = true,
      Future<IngestionStatus?> Function(String hash)? ledgerStatus,
      Duration limit = const Duration(minutes: 1),
      LateImportCursor? lateImports,
      void Function(int count)? onSkipped}) {
    Future<IngestionStatus?> ledger(String hash) async =>
        (await dao.photoStatus(hash))?.status;
    final status = PhotoScanStatus(ledgerStatus: ledger);
    final outcomes = <(String, PhotoOutcomeKind)>[];
    final intake = LibraryPhotoIntake(
        lookbackDays: () => 3,
        library: library,
        clock: () => now,
        lateImports: lateImports,
        loggedAssetIds: dao.loggedAssetIds,
        onScanSkippedLogged: onSkipped,
        loggedTimeout: limit,
        photoHashes: remembers
            ? PhotoHashMemory(store: store(), clock: () => now)
            : null,
        ledgerStatus: ledgerStatus ?? ledger,
        scanStatus: status);
    final pipeline = PhotoPipeline(
        dao: dao,
        analyzer: analyzer,
        hasher: (bytes) async => originalBytesMd5(bytes),
        thumbnailer: (_) async => null,
        scanReports: scanStatusReports(status),
        onOutcome: (photo, o) => outcomes.add((photo.assetId, o.kind)),
        clock: () => now);
    pipeline.bind(intake);
    return (
      intake: intake,
      pipeline: pipeline,
      status: status,
      outcomes: outcomes,
    );
  }

  /// The app's catch-up in a new start; the frontier it reached.
  Future<DateTime?> catchUp() =>
      start().intake.backfillScan(newestDayFirst: true);

  final yesterday = DateTime(2026, 12, 20);
  final today = DateTime(2026, 12, 21);
  DateTime at(DateTime day, int hour, [int minute = 0]) =>
      DateTime(day.year, day.month, day.day, hour, minute);

  /// A lunch logged, a chat screenshot that is no food, a photo the AI
  /// service failed on for good, and a dinner whose meal was deleted since.
  Future<void> settleFour() async {
    library.assets = [
      photo('lunch', 1, at(yesterday, 12)),
      photo('chat', 2, at(yesterday, 14)),
      photo('blurred', 3, at(yesterday, 16)),
      photo('dinner', 4, at(today, 18)),
    ];
    analyzer.script[1] = (_) => foodReply('Noodles', 650);
    analyzer.script[3] = (_) => _failureKept;
    analyzer.script[4] = (_) => foodReply('Rice', 500);
    await catchUp();
    final rice = (await dao.mealsBetween('2026-12-21', '2026-12-21')).single;
    await dao.deleteMeal(rice.id);
    expect([for (var n = 1; n <= 4; n++) await statusOf(n)], [
      IngestionStatus.saved,
      IngestionStatus.skipped,
      IngestionStatus.failed,
      IngestionStatus.deleted,
    ]);
    expect(reads, ['dinner', 'lunch', 'chat', 'blurred']);
    reads.clear();
    analyzer.sent.clear();
  }

  group('the next start', () {
    test('reads no photo that has its verdict, whichever it is, and covers '
        'them as if it had', () async {
      await settleFour();
      final covered = await catchUp();
      expect(reads, isEmpty);
      expect(analyzer.sent, isEmpty);
      // The same frontier as a start that remembers nothing.
      final all = await start(remembers: false)
          .intake
          .backfillScan(newestDayFirst: true);
      expect(reads, hasLength(4));
      expect(covered, at(today, 18));
      expect(covered, all);
    });

    test('reads the new photo alone, and the start after that not even it',
        () async {
      await settleFour();
      library.assets = [...library.assets, photo('late', 5, at(today, 19))];
      analyzer.script[5] = (_) => foodReply('Yoghurt', 120);
      expect(await catchUp(), at(today, 19));
      expect(reads, ['late']);
      expect(analyzer.sent, [5]);
      await catchUp();
      expect(reads, ['late']);
    });

    test('a photo a library gives no dates for is read each time', () async {
      library.assets = [
        photo('dated', 1, at(yesterday, 12)),
        photo('undated', 2, at(yesterday, 13),
            changed: DateTime.fromMillisecondsSinceEpoch(0)),
      ];
      await catchUp();
      reads.clear();
      await catchUp();
      expect(reads, ['undated']);
    });

    test('a photo with its verdict costs none of the scan\'s time: it is not '
        'asked for, and one behind the last photo there was time for still '
        'counts', () async {
      await settleFour();
      library.assets = [...library.assets, photo('new', 5, at(today, 10))];
      var asked = 0;
      final covered = await start().intake.backfillScan(shouldContinue: () {
        asked++;
        return false;
      });
      expect(asked, 1, reason: 'for the new photo');
      expect(reads, isEmpty);
      expect(covered, at(yesterday, 16), reason: 'it waits before the new one');
    });

    test('says how many it did not read, one by one', () async {
      await settleFour();
      final skipped = <int>[];
      await start(onSkipped: skipped.add)
          .intake
          .backfillScan(newestDayFirst: true);
      expect(skipped, [1, 1, 1, 1]);
      // A hook that throws changes nothing.
      await start(onSkipped: (_) => throw StateError('no record'))
          .intake
          .backfillScan();
      expect(reads, isEmpty);
    });

    test('writes what it read once, however many passes and photos; nothing '
        'when it read nothing new', () async {
      await settleFour();
      expect(writes, 1);
      await catchUp();
      expect(writes, 1);
      library.assets = [...library.assets, photo('late', 5, at(today, 19))];
      await catchUp();
      expect(writes, 2);
    });

    test('a photo logged by the live watcher is known to the next start',
        () async {
      final app = start();
      await app.intake.start();
      // Taken a few seconds before the library tells of it.
      library.assets = [photo('now', 1, now.add(const Duration(seconds: 1)))];
      now = now.add(const Duration(seconds: 5));
      analyzer.script[1] = (_) => foodReply('Toast', 200);
      library.changeListener!();
      await _until(() => writes == 1);
      expect(app.outcomes, [('now', PhotoOutcomeKind.saved)]);
      await app.intake.stop();
      reads.clear();
      await catchUp();
      expect(reads, isEmpty);
    });

    test('the late-import pass lets a settled photo go from its carry '
        'without reading it, and what it does read is known to the next '
        'start', () async {
      final history = FakePhotoChangeSource();
      LateImportCursor cursor() => LateImportCursor(
          source: history, store: store(), clock: () => now);
      // Nothing imported yet: the cursor starts from here.
      await start(lateImports: cursor()).intake.lateImportScan();
      library.assets = [photo('scanned', 2, at(yesterday, 9))];
      await catchUp(); // not food
      library.assets = [
        ...library.assets,
        photo('late', 3, at(yesterday, 8)),
      ];
      history.onInsertedImagesSince = (_, _, _, _) => InsertedImages(
              PhotoChangeStatus.ok,
              token: history.nextToken(),
              deviceTag: history.deviceTag,
              ids: [
                for (final a in library.assets)
                  InsertedImage(a.id, created: a.createDateTime),
              ]);
      await start(lateImports: cursor()).intake.lateImportScan();
      expect(reads, ['scanned', 'late']);
      expect((await cursor().read())!.carry, isEmpty);
      await catchUp();
      expect(reads, ['scanned', 'late']);
    });

    test('a start that goes on for days learns what the background run read '
        'meanwhile: its next catch-up does not read it either', () async {
      library.assets = [photo('breakfast', 1, at(today, 8))];
      final app = start();
      await app.intake.backfillScan();
      library.assets = [...library.assets, photo('chat', 2, at(today, 12))];
      await start().intake.backfillScan(); // the background run
      expect(reads, ['breakfast', 'chat']);
      await app.intake.backfillScan();
      expect(reads, ['breakfast', 'chat']);
    });

    test('Today\'s row: a photo the live watcher let go while another run '
        'held it, and which that run settles during the next scan, is no '
        'longer "not checked yet", with no second read', () async {
      now = at(today, 10);
      final app = start();
      await app.intake.start();
      now = at(today, 13);
      // The background run holds it.
      final held =
          await dao.reservePhotoHash(md5Of(1), source: MealSource.appWatch);
      library.assets = [photo('lunch', 1, at(today, 12))];
      library.changeListener!();
      await _until(() => shownOf(app.status).startsWith('waiting 1'));
      expect(app.outcomes, [('lunch', PhotoOutcomeKind.inFlight)]);

      library.assets = [photo('new', 5, at(today, 11)), ...library.assets];
      analyzer.onSend = (_) => dao.markPhotoHash(
          md5Of(1), IngestionStatus.skipped,
          ownerStamp: held.stamp);
      library.changeListener!();
      await _until(() => app.outcomes.length == 2);
      await _until(() => shownOf(app.status) == 'idle');
      expect(reads, ['lunch', 'new']);
    });
  });

  group('what must be read all the same', () {
    test('a photo edited since: one that was no food is checked again', () async {
      await settleFour();
      library.assets = [
        for (final a in library.assets)
          a.id == 'chat'
              ? photo('chat', 9, at(yesterday, 14), changed: at(today, 9))
              : a,
      ];
      analyzer.script[9] = (_) => foodReply('Cake', 400);
      await catchUp();
      expect(reads, ['chat']);
      expect(await statusOf(9), IngestionStatus.saved);
    });

    test('a logged photo edited since is read once more: its new bytes are '
        'that meal\'s, as before, and the start after knows them', () async {
      await settleFour();
      library.assets = [
        photo('lunch', 9, at(yesterday, 12), changed: at(today, 9)),
      ];
      await catchUp();
      expect(reads, ['lunch']);
      expect(analyzer.sent, isEmpty, reason: 'one photo, one lunch');
      final edited = await dao.photoStatus(md5Of(9));
      expect(edited?.status, IngestionStatus.saved);
      expect(edited?.mealId, (await dao.photoStatus(md5Of(1)))?.mealId);
      await catchUp();
      expect(reads, ['lunch']);
    });

    test('another photo under the id of a settled one (Android rebuilt its '
        'media index, or the photos moved to another phone)', () async {
      await settleFour();
      library.assets = [photo('chat', 5, at(yesterday, 15))];
      analyzer.script[5] = (_) => foodReply('Soup', 300);
      await catchUp();
      expect(reads, ['chat']);
      expect(await statusOf(5), IngestionStatus.saved);
    });

    test('a photo whose verdict was taken back: the ledger is asked each '
        'time, never remembered', () async {
      await settleFour();
      expect(
          await dao.reofferUnsavedVerdicts(source: MealSource.appWatch), 2);
      analyzer.script[2] = (_) => foodReply('Dumplings', 450);
      await catchUp();
      expect(reads, unorderedEquals(['chat', 'blurred']));
      expect(await statusOf(2), IngestionStatus.saved);
    });

    test('a photo analyzed again by hand that got no answer', () async {
      await settleFour();
      analyzer.script[2] = (_) => serverBusyReply;
      final again = await start().pipeline.process(IntakePhoto(
          bytesOf(2), 'chat', 'IMG_chat.HEIC',
          capturedAt: at(yesterday, 14), deliberate: true));
      expect(again.retryable, isTrue);
      expect(await statusOf(2), isNull, reason: 'its old verdict is gone');
      analyzer.script[2] = (_) => foodReply('Dumplings', 450);
      await catchUp();
      expect(reads, ['chat']);
      expect(await statusOf(2), IngestionStatus.saved);
    });

    test('a verdict taken back while the scan is on its way: each photo is '
        'asked about when its turn comes', () async {
      await settleFour();
      library.assets = [
        photo('new', 5, at(yesterday, 8)), // first in line
        ...library.assets,
      ];
      analyzer.onSend = (n) async {
        if (n == 5) {
          await dao.reofferUnsavedVerdicts(source: MealSource.appWatch);
        }
      };
      await start().intake.backfillScan();
      expect(reads, ['new', 'chat', 'blurred']);
    });

    test('a photo no answer came for: no row, so it is read and sent again',
        () async {
      library.assets = [photo('lunch', 1, at(today, 12))];
      analyzer.script[1] = (_) => serverBusyReply;
      expect(await catchUp(), isNull);
      expect(await statusOf(1), isNull);
      analyzer.script[1] = (_) => foodReply('Noodles', 650);
      expect(await catchUp(), at(today, 12));
      expect(reads, ['lunch', 'lunch']);
      expect(await statusOf(1), IngestionStatus.saved);
    });

    test('a photo another run is analyzing: read as before, and nothing '
        'passes it', () async {
      library.assets = [
        photo('held', 1, at(yesterday, 12)),
        photo('chat', 2, at(yesterday, 14)),
      ];
      await catchUp();
      reads.clear();
      await dao.reofferUnsavedVerdicts(source: MealSource.appWatch);
      await dao.reservePhotoHash(md5Of(1), source: MealSource.appWatch);
      final app = start();
      expect(await app.intake.backfillScan(), isNull);
      expect(app.outcomes.first, ('held', PhotoOutcomeKind.inFlight));
      expect(reads, ['held', 'chat']);
    });

    test('everything, when the ledger cannot be asked or does not answer',
        () async {
      await settleFour();
      for (final broken in <Future<IngestionStatus?> Function(String)>[
        (_) async => throw StateError('database is locked'),
        (_) => throw StateError('no database'),
        (_) => Completer<IngestionStatus?>().future,
      ]) {
        reads.clear();
        final app = start(
            ledgerStatus: broken, limit: const Duration(milliseconds: 20));
        expect(await app.intake.backfillScan(), at(today, 18));
        expect(reads, ['lunch', 'chat', 'blurred', 'dinner']);
        expect({for (final (_, kind) in app.outcomes) kind},
            {PhotoOutcomeKind.alreadyTracked});
      }
      expect(analyzer.sent, isEmpty);
    });

    test('everything, when the document is gone or broken; then it is whole '
        'again', () async {
      await settleFour();
      final file =
          File('${root.path}/$localStoreDirName/$photoHashesDocument.json');
      for (final breakIt in <void Function()>[
        file.deleteSync,
        () => file.writeAsStringSync('{"v":1,"photos":{"lunch":['),
      ]) {
        breakIt();
        reads.clear();
        await catchUp();
        expect(reads, hasLength(4));
        await catchUp();
        expect(reads, hasLength(4));
      }
      expect(analyzer.sent, isEmpty);
    });

    test('the new photo alone, too, when the clock was set ahead or back',
        () async {
      await settleFour();
      library.assets = [...library.assets, photo('late', 5, at(today, 19))];
      now = now.add(const Duration(hours: 4));
      await catchUp();
      expect(reads, ['late']);
      now = now.subtract(const Duration(hours: 12));
      await catchUp();
      expect(reads, ['late']);
    });
  });

  test('Watch Camera Roll switched off while the ledger is asked: the scan '
      'ends there, whatever the answer', () async {
    await settleFour();
    // 'lunch' has its verdict; 'chat', the next one, has none any more.
    await dao.reofferUnsavedVerdicts(source: MealSource.appWatch);
    for (final (n, frontier) in [(1, null), (2, at(yesterday, 12))]) {
      late final LibraryPhotoIntake intake;
      final app = start(ledgerStatus: (hash) async {
        if (hash == md5Of(n)) await intake.stop();
        return (await dao.photoStatus(hash))?.status;
      });
      intake = app.intake;
      expect(await intake.backfillScan(), frontier, reason: 'photo $n');
      expect(reads, isEmpty, reason: 'photo $n');
      expect(shownOf(app.status), 'idle');
    }
  });

  // The hour behind the watermark is listed again by every run. Reading its
  // photos again takes the few seconds in which an iPhone's run may start a
  // photo.
  test('the background run: its time goes to the new photo, not to the ones '
      'of the last hour again', () async {
    library.assets = [
      for (var n = 10; n < 14; n++) photo('chat$n', n, at(today, 18, n)),
    ];
    await catchUp();
    reads.clear();
    library.assets = [...library.assets, photo('dinner', 1, at(today, 19))];
    analyzer.script[1] = (_) => foodReply('Rice', 500);

    // Each original takes three seconds to read, and none is sent after ten:
    // three of the last hour's go through, and the fourth comes too late.
    Future<(bool, DateTime?)> run({required bool remembers}) async {
      final begin = now;
      final run = start(remembers: remembers);
      final drain = await drainBackfill(run.intake, run.pipeline,
          since: at(today, 18),
          deadline: begin.add(const Duration(seconds: 10)),
          clock: () => begin.add(Duration(seconds: 3 * reads.length)));
      return (drain.cutShort, drain.frontier);
    }

    expect(await run(remembers: false), (true, at(today, 18, 12)));
    expect(reads, ['chat10', 'chat11', 'chat12', 'chat13'],
        reason: 'and dinner waits for a later run');
    reads.clear();
    expect(await run(remembers: true), (false, at(today, 19)));
    expect(reads, ['dinner']);
    expect(await statusOf(1), IngestionStatus.saved);
  });

  group('Photo Coverage', () {
    CoverageAuditor auditor(
            {bool remembers = true, Future<String?> Function(String)? copies}) =>
        CoverageAuditor(
            library: library,
            dao: dao,
            hasher: (bytes) async => originalBytesMd5(bytes),
            photoHashes: remembers
                ? PhotoHashMemory(store: store(), clock: () => now)
                : null,
            includeGlasses: () => false,
            nearCopyOriginalOf: copies,
            clock: () => now);

    /// One check of the window in a new start of the app.
    Future<CoverageReport> check(
            {bool remembers = true, Future<String?> Function(String)? copies}) =>
        auditor(remembers: remembers, copies: copies).audit(lookbackDays: 3);

    /// All a report says.
    Map<String, Object?> said(CoverageReport r) {
      List<Object?> items(List<CoverageItem> all) =>
          [for (final i in all) (i.assetId, i.fileName, i.createDate, i.mealId)];
      return {
        'scanned': r.scanned,
        'logged': items(r.logged),
        'not food': items(r.skippedNonFood),
        'leftovers': r.leftoverApplied,
        'failed': items(r.failed),
        'deleted': r.deleted,
        'in flight': r.inFlight,
        'missing': items(r.missing),
        'glasses off': items(r.glassesOff),
        'unreadable': r.unreadable,
        'too large': r.tooLargeToAnalyze,
        'covered': r.fullyCovered,
      };
    }

    test('reads only the photos with no verdict, and says the same as one '
        'that reads them all', () async {
      await settleFour();
      // Also: what was left of the lunch, a second shot of it, a photo
      // another run is analyzing, one never scanned, one that was no food
      // and was edited since, and one the glasses switch keeps out.
      const glassesName = 'photo-1_singular_display_fullPicture.HEIC';
      library.assets = [
        for (final a in library.assets)
          a.id == 'chat'
              ? photo('chat', 9, at(yesterday, 14), changed: at(today, 9))
              : a,
        photo('leftovers', 5, at(yesterday, 13)),
        photo('second shot', 6, at(yesterday, 12, 1)),
        photo('held', 7, at(today, 12)),
        photo('never', 8, at(today, 13)),
        DatedAsset('glasses', glassesName, at(today, 14), bytesOf(10),
            onRead: () => reads.add('glasses')),
      ];
      final lunch = (await dao.mealsBetween('2026-12-20', '2026-12-20')).single;
      await dao.updateMealAnalysis(lunch.id, {
        ...lunch.analysis,
        'leftover': {'leftover_photo_md5': md5Of(5)},
      });
      for (final n in [5, 6]) {
        await dao.markPhotoHash(md5Of(n), IngestionStatus.skipped);
      }
      await dao.reservePhotoHash(md5Of(7), source: MealSource.appWatch);
      Future<String?> copies(String hash) async =>
          hash == md5Of(6) ? md5Of(1) : null;

      final all = said(await check(remembers: false, copies: copies));
      expect(all, {
        'scanned': 9,
        'logged': [
          ('lunch', 'IMG_lunch.HEIC', at(yesterday, 12), lunch.id),
          ('second shot', 'IMG_second shot.HEIC', at(yesterday, 12, 1), lunch.id),
        ],
        'not food': isEmpty,
        'leftovers': 1,
        'failed': [('blurred', 'IMG_blurred.HEIC', at(yesterday, 16), null)],
        'deleted': 1,
        'in flight': 1,
        'missing': [
          ('chat', 'IMG_chat.HEIC', at(yesterday, 14), null),
          ('never', 'IMG_never.HEIC', at(today, 13), null),
        ],
        'glasses off': [('glasses', glassesName, at(today, 14), null)],
        'unreadable': 0,
        'too large': 0,
        'covered': isFalse,
      });
      expect(reads, hasLength(9));
      reads.clear();

      // The scan read four of them; of those, 'chat' was edited since.
      expect(said(await check(copies: copies)), all);
      expect(
          reads,
          unorderedEquals([
            'chat', 'leftovers', 'second shot', 'held', 'never', 'glasses', //
          ]));
      reads.clear();
      // Now each photo with a verdict is known.
      expect(said(await check(copies: copies)), all);
      expect(reads, unorderedEquals(['chat', 'held', 'never', 'glasses']));
    });

    test('remembers what it read, for the scans too: the two share what '
        'either learned', () async {
      await settleFour();
      File('${root.path}/$localStoreDirName/$photoHashesDocument.json')
          .deleteSync();
      writes = 0;
      expect((await check()).fullyCovered, isTrue);
      expect(reads, hasLength(4));
      expect(writes, 1);
      await catchUp();
      expect((await check()).fullyCovered, isTrue);
      expect(reads, hasLength(4));
      expect(writes, 1);
      // One that is open for days, too, learns what a scan read since.
      final open = auditor();
      await open.audit(lookbackDays: 3);
      library.assets = [...library.assets, photo('late', 5, at(today, 19))];
      await catchUp();
      expect((await open.audit(lookbackDays: 3)).fullyCovered, isTrue);
      expect(reads.skip(4), ['late']);
    });

    test('a photo whose verdict was taken back is one never scanned again',
        () async {
      await settleFour();
      await dao.reofferUnsavedVerdicts(source: MealSource.appWatch);
      final report = await check();
      expect(report.missing.map((i) => i.assetId), ['chat', 'blurred']);
      expect(reads, ['chat', 'blurred']);
    });

    test('a photo that cannot be read now (its original is in iCloud, and '
        'the phone offline) counts by its verdict; with none, or never read '
        'before, it cannot be checked', () async {
      await settleFour();
      library.assets = [
        for (final a in [...library.assets, photo('never', 8, at(today, 13))])
          DatedAsset(a.id, a.name, a.createDateTime, null, throwOnRead: true),
      ];
      final report = await check();
      expect(report.logged.map((i) => i.assetId), ['lunch']);
      expect(report.failed.map((i) => i.assetId), ['blurred']);
      expect(report.unreadable, 1);
      expect(report.fullyCovered, isFalse);
      expect((await check(remembers: false)).unreadable, 5);
    });
  });

  group('the photo pipeline tells the scan the photo\'s md5', () {
    IntakePhoto handed(void Function(String hash) onHashed) => IntakePhoto(
        bytesOf(1), 'lunch', 'IMG_lunch.HEIC',
        capturedAt: at(today, 12), onHashed: onHashed);

    test('once it has it, whatever the verdict then is', () async {
      final heard = <String>[];
      analyzer.script[1] = (_) => serverBusyReply;
      final pipeline = start().pipeline;
      await pipeline.process(handed(heard.add));
      analyzer.script[1] = (_) => foodReply('Noodles', 650);
      await pipeline.process(handed(heard.add));
      await pipeline.process(handed(heard.add)); // already logged
      expect(heard, [md5Of(1), md5Of(1), md5Of(1)]);
    });

    test('not of a photo it lets go unread, and a hook that throws changes '
        'nothing', () async {
      var allowed = false;
      final pipeline = PhotoPipeline(
          dao: dao,
          analyzer: analyzer,
          hasher: (bytes) async => originalBytesMd5(bytes),
          thumbnailer: (_) async => null,
          sendGate: AiSendGate(allowed: () => allowed),
          clock: () => now);
      final heard = <String>[];
      await pipeline.process(handed(heard.add));
      expect(heard, isEmpty);
      allowed = true;
      analyzer.script[1] = (_) => foodReply('Noodles', 650);
      final o = await pipeline
          .process(handed((_) => throw StateError('no memory')));
      expect(o.kind, PhotoOutcomeKind.saved);
    });
  });
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 4000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue, reason: 'timed out');
}
