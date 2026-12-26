/// Camera-roll watcher: the native re-implementation of the Android photo
/// watcher (spec §6).
///
/// Emits [IntakePhoto]s with `deliberate=false` — automated intake NEVER
/// reclaims failed/skipped/deleted ledger rows (spec §2.3 caller policy);
/// the downstream pipeline enforces that via `reservePhotoHash`.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart'
    show SharedPreferences;

import '../../core/contracts.dart';
import '../local_store.dart';
import '../settings/app_settings.dart' show AppSettings;
import 'background_time.dart' show appEngineInForeground;
import 'catch_up_reach.dart' show ReachesBack, notePhotoAccess;
import 'filename_dates.dart';
import 'glasses.dart';
import 'photo_changes.dart';
import 'photo_hash_memory.dart';
import 'photo_library.dart';
import 'scan_status.dart';

/// §8: SYNC_LOOKBACK_DAYS range 1–30.
const int widestLookbackDays = 30;
int clampLookbackDays(int days) =>
    days < 1 ? 1 : (days > widestLookbackDays ? widestLookbackDays : days);

/// Backfill query cap. The library query returns the NEWEST assets first,
/// so hitting the cap means the window's oldest photos were not seen.
const int backfillQueryLimit = 2000;

/// Thrown AFTER emitting a capped result set: everything returned still
/// processes, but callers tracking coverage (the background watermark) must
/// treat the window as not fully scanned.
class BackfillWindowTruncated implements Exception {
  const BackfillWindowTruncated();
  @override
  String toString() =>
      'BackfillWindowTruncated: >$backfillQueryLimit images in the window';
}

/// One round of Today's "Checking photos" row for the app's catch-up
/// (ui/background_glue.dart foregroundCatchUp), held from the catch-up's
/// start to its end ([PhotoScanStatus.begin], untilEnd); null when [intake]
/// reports its scans to no status (the background run's, a test's).
PhotoScan? beginCatchUpRound(Object intake) => intake is ReportsPhotoScans
    ? intake.scanStatus?.begin(untilEnd: true)
    : null;

/// Backfill window math (spec §6.4): include photos whose create-date DAY
/// falls within the last [lookbackDays] days — i.e. the cutoff is local
/// midnight (lookbackDays − 1) days before today, so lookbackDays=2 means
/// today + yesterday exactly (upload_photo.py sync_photos semantics).
/// Calendar-component arithmetic, NOT Duration subtraction: a Duration is
/// 24 absolute hours, which lands an hour off local midnight across a DST
/// transition (the device may travel even though China skips DST).
DateTime lookbackCutoff(DateTime now, int lookbackDays) {
  final days = clampLookbackDays(lookbackDays);
  return DateTime(now.year, now.month, now.day - (days - 1));
}

/// Integration-contract factory: the integrator wires this with the
/// settings module's [AppSettings]. The lookback window is read through a
/// closure so later settings edits apply to the next scan without rewiring.
/// [onBackfillListed], [passOver], [loggedAssetIds], [scanSkipsLogged],
/// [onScanSkippedLogged], [photoHashes], [ledgerStatus]: see
/// [LibraryPhotoIntake]. On iOS the intake also reads the library's change
/// history for late imports (design G1b), its cursor in the backup-excluded
/// local store, and asks the same channel which photos sit in a Meta
/// glasses album (G2a) and, for a glasses photo the dating guard could
/// re-date, when it joined the library (G2b); elsewhere
/// [PhotoIntake.lateImportScan] does nothing and nothing is asked: on
/// Android the library keeps a late import while it was taken inside the
/// window, which it is given the start of (PhotoManagerLibrary). The
/// live watcher's late-import pass reads a photo only while an automatic
/// analysis could succeed and the app is open
/// ([LibraryPhotoIntake.liveLateShouldContinue]), as every other automatic
/// trigger does, and its scan after each change only while an automatic
/// analysis could succeed and, on iOS, the app is open
/// ([LibraryPhotoIntake.liveScanShouldContinue]): an Android pipeline
/// analyzes in the background, an iPhone's lets the photo go there.
/// [liveHeld]: see [LibraryPhotoIntake.liveHeld].
/// [scanStatus], [checkedThrough]: the app's own engine only, for Today's
/// "Checking photos" row (see [LibraryPhotoIntake.scanStatus]).
PhotoIntake createPhotoIntake(AppSettings settings,
    {FutureOr<void> Function(int count)? onBackfillListed,
    bool Function(String assetId)? passOver,
    Future<Set<String>> Function(List<String> assetIds)? loggedAssetIds,
    bool scanSkipsLogged = false,
    FutureOr<void> Function(int count)? onScanSkippedLogged,
    PhotoHashMemory? photoHashes,
    Future<IngestionStatus?> Function(String hash)? ledgerStatus,
    bool Function()? liveHeld,
    PhotoScanStatus? scanStatus,
    FutureOr<DateTime?> Function()? checkedThrough,
    @visibleForTesting bool? isIOS}) {
  final changes = platformPhotoChangeSource(isIOS: isIOS);
  return LibraryPhotoIntake(
      lookbackDays: () => settings.lookbackDays,
      library: PhotoManagerLibrary(
          windowStart: () =>
              lookbackCutoff(DateTime.now(), settings.lookbackDays)),
      onBackfillListed: onBackfillListed,
      passOver: passOver,
      lateImports: changes == null
          ? null
          : LateImportCursor(
              source: changes, store: LocalNoBackupStore.platform()),
      loggedAssetIds: loggedAssetIds,
      scanSkipsLogged: scanSkipsLogged,
      onScanSkippedLogged: onScanSkippedLogged,
      photoHashes: photoHashes,
      ledgerStatus: ledgerStatus,
      onLateImportPass: changes == null ? null : recordLateImportPass,
      // The background engine's intake is never started, so it has no
      // live pass; its own passes take the run's budget.
      liveLateShouldContinue: changes == null
          ? null
          : () => settings.canAutoAnalyze && appEngineInForeground(),
      liveScanShouldContinue: () =>
          settings.canAutoAnalyze &&
          (changes == null || appEngineInForeground()),
      liveHeld: liveHeld,
      scanStatus: scanStatus,
      checkedThrough: checkedThrough,
      fullAccess: fullPhotoLibraryAccess,
      metaAlbumIds: changes == null
          ? null
          : (since) => metaAlbumAssetIds(changes, since: since),
      assetAddedDate:
          changes == null ? null : (id) => assetAddedDate(changes, id));
}

/// When the image [id] joined the library (PHAsset.addedDate, iOS 26+);
/// null when the channel could not say, or the OS does not know. Never
/// throws.
Future<DateTime?> assetAddedDate(PhotoChangeSource source, String id) async {
  try {
    final found = await source.assetDates([id]);
    if (found.status != PhotoChangeStatus.ok) return null;
    for (final image in found.ids) {
      if (image.id == id) return image.added;
    }
  } catch (_) {}
  return null;
}

/// The ids of the images created at or after [since] in the Meta glasses
/// albums ([MetaGlassesStrings.albumTitles]); empty when the channel could
/// not say. Never throws.
Future<Set<String>> metaAlbumAssetIds(PhotoChangeSource source,
    {required DateTime since}) async {
  try {
    final found = await source.albumAssetIds(MetaGlassesStrings.albumTitles,
        since: since, limit: albumAssetIdsMaxLimit);
    return found.status == PhotoChangeStatus.ok
        ? found.ids.toSet()
        : const <String>{};
  } catch (_) {
    return const <String>{};
  }
}

/// How long one scan waits for the album answer before it reads every
/// photo as outside the albums (the filename and EXIF still recognize a
/// glasses photo). The native lookup takes milliseconds; this only bounds a
/// stuck channel, which must not hold the scan.
const Duration metaAlbumLookupTimeout = Duration(seconds: 2);

/// How long a photo waits for its added date (design G2b) before it goes on
/// without it — dated exactly as before.
const Duration addedDateLookupTimeout = Duration(seconds: 2);

/// How long one scan waits to hear which of its photos a meal already names
/// ([LibraryPhotoIntake.scanSkipsLogged]) before it reads them all as it
/// always did, and how long it waits for one photo's verdict
/// ([LibraryPhotoIntake.photoHashes]) before it reads that photo. One read
/// of the database each; this only bounds one the other engine is holding.
const Duration loggedLookupTimeout = Duration(seconds: 2);

/// The hour before which a photo's leftover check also looks at the day
/// before's meals (PhotoPipeline, B14), so a [RecentFirst] pass over a
/// photo taken earlier than this begins with the day before's photos.
const int recentFirstPreviousDayHour = 4;

/// What one [LibraryPhotoIntake._emit] call left undone, for a scan that
/// wants to know whether it read its whole window.
class _EmitTally {
  /// Left unread because the caller's budget said stop.
  int unread = 0;

  /// Read (or tried) and released for a retry.
  int released = 0;

  /// stop() (or a closed stream) ended the delivery.
  bool stopped = false;

  bool get complete => unread == 0 && released == 0 && !stopped;

  /// [LibraryPhotoIntake.scanSkipsLogged]: the photos this scan has asked
  /// the meals about, those a meal names, and those it has counted covered
  /// for it. Kept for the whole scan, so each photo is asked about once
  /// and counted once however many passes the scan makes.
  final Set<String> askedLogged = <String>{};
  final Set<String> logged = <String>{};
  final Set<String> skippedLogged = <String>{};
}

class LibraryPhotoIntake
    implements PhotoIntake, ReportsPhotoScans, ReachesBack {
  LibraryPhotoIntake(
      {required this._lookbackDays,
      required this._library,
      DateTime Function()? clock,
      // §8 CAPTURED_AT_MAX_AGE_DAYS: default 45, not user-editable.
      this._capturedAtMaxAgeDays = 45,
      this.onBackfillListed,
      this.passOver,
      this.lateImports,
      this.loggedAssetIds,
      this.scanSkipsLogged = false,
      this.onScanSkippedLogged,
      @visibleForTesting this.loggedTimeout = loggedLookupTimeout,
      this.onLateImportPass,
      this.liveLateShouldContinue,
      this.liveScanShouldContinue,
      this.liveHeld,
      this.photoHashes,
      this.ledgerStatus,
      this.scanStatus,
      this.checkedThrough,
      this.fullAccess,
      this.metaAlbumIds,
      @visibleForTesting this.metaAlbumTimeout = metaAlbumLookupTimeout,
      this.assetAddedDate,
      @visibleForTesting this.addedDateTimeout = addedDateLookupTimeout,
      @visibleForTesting this.glassesPerScan = glassesPerScanLimit})
      : _clock = clock ?? DateTime.now;

  /// Meta glasses photos one scan sends on to the model at most (design
  /// G3, [GlassesQuota]); smaller in tests.
  final int glassesPerScan;

  /// When an image joined the library (design G2b; iOS: [assetAddedDate]
  /// over the change channel). Asked only for a Meta glasses photo, so
  /// nearly every photo costs nothing: the dating guard's evidence
  /// (capture_dating.dart), and the import lag on the Glasses check card
  /// (design G3, glasses_check.dart). A failure, a timeout or null
  /// (Android, tests): unknown, and the photo is dated as before unless
  /// the late-import pass offered it.
  final Future<DateTime?> Function(String assetId)? assetAddedDate;

  /// [addedDateLookupTimeout]; shorter in tests.
  final Duration addedDateTimeout;

  /// The ids of the images created at or after a time that sit in a Meta
  /// glasses album (design G2a; iOS: [metaAlbumAssetIds]). Asked at most
  /// once per batch a scan delivers (a launch catch-up delivers two, or
  /// three when the newest day has screenshots beside its other photos),
  /// when its first photo is read — never for one that reads nothing — and
  /// only to recognize glasses photos: a failure, a timeout or null
  /// (Android, tests) just means "in no album".
  final Future<Set<String>> Function(DateTime since)? metaAlbumIds;

  /// [metaAlbumLookupTimeout]; shorter in tests.
  final Duration metaAlbumTimeout;

  /// The late-import cursor (photo_changes.dart); null where there is no
  /// change history to read (Android, iOS tests): [lateImportScan] then
  /// does nothing. Once its document is there, an iOS background scan with
  /// a recent photo leaves the photos at or before its watermark to it
  /// ([RecentFirst]).
  final LateImportCursor? lateImports;

  /// Those of the ids a meal already names (MealsDao.loggedAssetIds): the
  /// late-import pass skips them without reading a byte. Null: none known.
  final Future<Set<String>> Function(List<String> assetIds)? loggedAssetIds;

  /// Whether [backfillScan] too counts a photo a meal already names
  /// ([loggedAssetIds]) covered WITHOUT reading it (2026-11-28). True in
  /// the iOS background run only (ui/background_glue.dart).
  ///
  /// That run starts an hour behind its watermark, so each one read and
  /// hashed every photo of that hour again, the meal it logged last time
  /// first, out of the 15 s in which it may start a photo. The answer was
  /// the same each time: a photo whose bytes are a meal's is "already
  /// logged", and so is one whose bytes changed since (edited in Photos)
  /// while a meal names its asset (MealsDao.reservePhotoHash's asset
  /// rule). Skipped, the photo counts covered for the frontier exactly as
  /// that answer covers it; nothing is marked seen and the ledger is not
  /// touched. Asked once per scan, for the photos this session has not
  /// handled; a lookup that fails or outlasts [loggedTimeout] names none,
  /// and every photo is read as before.
  ///
  /// Two things the read did that the skip does not. An edited copy is not
  /// ledgered under its new bytes by this run. And the asset rule also
  /// wants the meal dated within a day of the photo (see Android below):
  /// an edited copy whose meal the user has moved further away than that
  /// would be analyzed as a new photo, and here it is left as the one meal.
  /// The app's own catch-up still reads every photo of the look-back
  /// window whose bytes are not known as they are now ([photoHashes]), an
  /// edited one among them, so it has the last word on both.
  ///
  /// Only a meal names an asset. The ledger's other verdicts (not food,
  /// failed, deleted, leftovers) are kept by the bytes' hash alone, so
  /// those photos are recognized by their remembered hash, or read.
  ///
  /// Not on Android: asset ids there are small integers that a restored
  /// backup or an import from another phone can repeat for a different
  /// photo, which is why the reservation's asset rule checks the day. An
  /// iPhone's are random per library, which the late-import pass already
  /// relies on. And not in the app's own engine, whose scans are left as
  /// they were.
  final bool scanSkipsLogged;

  /// Told of each photo a [backfillScan] counts covered without reading it,
  /// because a meal names it ([scanSkipsLogged]) or because it was read
  /// before and has its verdict ([photoHashes]), as it is skipped and before
  /// the next photo is read: the background run's diagnostics record. One
  /// call per photo ([count] is 1), not one at the scan's end: a run whose
  /// deadline cuts off the next photo never reaches that end, and its record
  /// then said nothing of what it had skipped (review, 2026-11-28). A
  /// throwing hook changes nothing.
  final FutureOr<void> Function(int count)? onScanSkippedLogged;

  /// [loggedLookupTimeout]; shorter in tests.
  final Duration loggedTimeout;

  /// Hears what each late-import pass did (the diagnostics record). A
  /// throwing hook changes nothing.
  final FutureOr<void> Function(LateImportReport report)? onLateImportPass;

  /// The live watcher's late-import pass (the one after each library
  /// change) reads the next photo only while this says yes: in
  /// production, while an automatic analysis could succeed (a key, no
  /// quota pause, no rejected-key / region latch) and the app is open —
  /// the gate every other automatic trigger has. Otherwise the pipeline
  /// would release each photo after its original was read in full (an
  /// iCloud download for some), and the carry, which outlives the
  /// session, would have every relaunch read them all again. A "no" still
  /// advances the history token and keeps every photo in the carry; the
  /// next catch-up or pass that can analyze offers them. Null: always.
  final bool Function()? liveLateShouldContinue;

  /// The live watcher's scan after each library change reads the next
  /// photo only while this says yes: in production while an automatic
  /// analysis could succeed (AppSettings.canAutoAnalyze: a key, no quota
  /// pause, no rejected-key / region / balance / profile pause) and, on
  /// iOS, the app is open, where the pipeline lets an automatic photo go
  /// in the background. Otherwise each photo taken since was read in full
  /// only for the pipeline to release it, and since a released photo
  /// halts the cutoff, every later change read them all again (h4
  /// r4scan-1). Left unread, a photo halts the cutoff as a held one does
  /// ([liveHeld]); the next change or catch-up that can analyze it reads
  /// it. A probe that throws reads as yes. Null: always.
  final bool Function()? liveScanShouldContinue;

  /// The live watcher (the scan after each library change, and that
  /// change's late-import pass) reads no photo while this says yes: in
  /// production while iCloud Backup holds the automatic intake
  /// (BackupCoordinator.holdsPhotosNow, as the pipeline's intakeHeld does).
  /// Otherwise each such photo's original was read in full (an iCloud
  /// download for some) only for the pipeline to let it go untouched, and
  /// read again at every change for as long as the hold lasts (a restore
  /// offer waits for its answer). Left unread, a photo halts the scan's
  /// cutoff and stays in the late-import carry; the catch-up after the
  /// hold, or the next change, offers it. A probe that throws holds
  /// nothing. Null: never held.
  final bool Function()? liveHeld;

  /// The md5 of the photos read before, by this start of the app or an
  /// earlier one, or by the other engine (photo_hash_memory.dart). A photo
  /// whose md5 is known here, and settled in the ledger ([ledgerStatus]:
  /// saved, not food, failed or deleted), is handled and covered WITHOUT
  /// reading it, in every kind of scan: read, it would only be "already
  /// tracked", with nothing sent and nothing written. Without this a cold
  /// start reads the original of every photo of the look-back window to
  /// find that out, one after the other, before it gets to the new ones.
  ///
  /// The ledger is asked about each photo as its turn comes, not once for
  /// the scan: a verdict can be taken back while the scan is on its way
  /// ("Analyze again"), and the photo must then be read. A photo that is
  /// not known, that was edited since, or that has no settled row is read
  /// as if nothing were remembered. Written once at the end of a scan.
  /// Null (tests): nothing is remembered.
  final PhotoHashMemory? photoHashes;

  /// What the ledger says of a photo's md5 (MealsDao.photoStatus), for
  /// [photoHashes]; null: no row. A lookup that fails or outlasts
  /// [loggedTimeout] knows nothing, and the photo is read. Null: nothing
  /// is known.
  final Future<IngestionStatus?> Function(String hash)? ledgerStatus;

  /// Hears what each scan is about to read and is done with: Today's
  /// "Checking photos" row (scan_status.dart). The app's own engine only.
  /// Null (the background run, tests): nothing is reported, and no scan
  /// waits a moment for it.
  @override
  final PhotoScanStatus? scanStatus;

  /// The newest creation date up to which every photo is known to have a
  /// verdict: in production the persisted background watermark, which the
  /// app's catch-up and the background run both move, and only over
  /// photos terminally handled (ui/background_glue.dart
  /// cachedBackgroundWatermark). Asked once per scan, and only to tell
  /// [scanStatus] which unread photos look unchecked: a cold launch lists
  /// the whole lookback window, most of it logged long ago, and the row
  /// counts the photos taken since. It never decides what a scan reads.
  /// Null, a throw or a null answer: every photo this session has not
  /// handled looks unchecked.
  final FutureOr<DateTime?> Function()? checkedThrough;

  /// Whether the app may read every photo of the library, for
  /// [hasFullAccess] (photo_library.dart fullPhotoLibraryAccess). Null
  /// (tests): not known.
  final Future<bool?> Function()? fullAccess;

  /// [liveHeld] as a read gate for [_emit] (null when there is none).
  bool Function()? get _liveReads {
    final held = liveHeld;
    if (held == null) return null;
    return () {
      try {
        return !held();
      } catch (_) {
        return true;
      }
    };
  }

  /// The live scan's read gate for [_emit]: [liveScanShouldContinue]
  /// (contained: a throw reads as yes) and [_liveReads]; null when there
  /// is neither.
  bool Function()? get _liveScanReads {
    final gate = liveScanShouldContinue;
    final reads = _liveReads;
    if (gate == null) return reads;
    bool open() {
      try {
        return gate();
      } catch (_) {
        return true;
      }
    }

    return reads == null ? open : () => open() && reads();
  }

  /// The background run's photos to count covered WITHOUT reading them:
  /// the ones it has deferred too often (deferred_assets.dart), so one file
  /// it cannot decode no longer holds its watermark. Nothing is marked
  /// seen; the app's own intake has none of these.
  final bool Function(String assetId)? passOver;

  /// Told how many photos each [backfillScan] listed, before any is read
  /// — the background run's diagnostics record (background_runs.dart):
  /// the photos after the watermark alone where the scan leaves the ones
  /// at or before it to the change history ([RecentFirst]). A throwing
  /// hook never stops the scan.
  final FutureOr<void> Function(int count)? onBackfillListed;

  final int Function() _lookbackDays;
  final PhotoLibrary _library;
  final DateTime Function() _clock;
  final int _capturedAtMaxAgeDays;
  final StreamController<IntakePhoto> _controller =
      StreamController<IntakePhoto>.broadcast();
  // Session-scoped emission dedup; cross-session idempotency belongs to the
  // md5 ledger (spec §6.2/§2.3), not this set.
  final Set<String> _seenAssetIds = <String>{};
  DateTime? _incrementalCutoff;
  bool _scanning = false;
  bool _rescanPending = false;
  bool _started = false;
  Future<bool> Function(IntakePhoto, DateTime?)? _sink;
  // Asset ids whose delivery is still awaiting the sink: a CONCURRENT scan
  // must not count them as covered — their release may still be coming.
  final Set<String> _inFlightIds = <String>{};
  // stop() bumps this; in-flight emission loops observe the change and
  // quiesce instead of auto-logging on after the user disabled the watcher.
  int _generation = 0;
  // Started once and stopped since: the user switched the watcher off, and
  // no late-import pass may offer a photo until it is switched back on.
  bool _everStarted = false;
  // When the latest scan that read the WHOLE lookback window — nothing
  // left out of its listing, left unread or released — started. A rescan
  // the late-import cursor asked for before then is covered by it.
  DateTime? _windowCoveredFrom;
  // Read this session and released for a retry, not settled since: the
  // late-import pass leaves these to the scans' own retries (and to the
  // next session), rather than trying each one twice.
  final Set<String> _releasedIds = <String>{};
  // Late-import passes run one at a time, in call order.
  Future<void> _lateTail = Future<void>.value();
  // A live-watcher pass is waiting its turn: change events coalesce.
  bool _liveLateQueued = false;

  @override
  Stream<IntakePhoto> get photos => _controller.stream;

  @override
  void attachSink(
      Future<bool> Function(IntakePhoto photo, DateTime? safeFrontier)?
          sink) {
    _sink = sink;
  }

  @override
  Future<void> start() async {
    if (_started) return;
    // A stop() while one of the calls below is on its way (the app is on
    // screen while Photos' question waits, and the user switches the
    // watcher off) is the last word: nothing is started behind it.
    final generation = _generation;
    // Before the phone's own question and after it: what the app could not
    // see until the user gave the access back is not sent by itself.
    await _noteAccess();
    if (_generation != generation) return;
    // §6 permission flow: denial is not an error — share/picker intake still
    // works; the watcher just stays silent.
    if (!await _library.requestPermission()) return;
    await _noteAccess();
    if (_generation != generation) return;
    _incrementalCutoff = _clock();
    await _library.startChangeNotify(_onLibraryChange);
    if (_generation != generation) {
      await _library.stopChangeNotify();
      return;
    }
    _started = true;
    _everStarted = true;
  }

  @override
  Future<void> stop() async {
    // Switched off: a scan in progress reads nothing more, and Today's row
    // says nothing more about photos no scan will take up.
    //
    // Both whether or not the live watcher ever started. With no photo
    // access at launch it did not, and once access is granted the
    // catch-ups scan all the same (Android does not restart the app for
    // that). stop() used to return at once then: a catch-up in progress
    // sent the rest of its window, and the row kept "1 photo is not
    // checked yet" with a Retry that did nothing.
    _generation++; // quiesce in-flight emission loops
    scanStatus?.reset();
    if (!_started) return;
    _started = false;
    await _library.stopChangeNotify();
  }

  void _onLibraryChange() {
    unawaited(_incrementalScan());
  }

  Future<void> _incrementalScan() async {
    // A change event racing stop() (queued before the platform unregister
    // completed) must not start a fresh scan with the watcher disabled.
    if (!_started) return;
    if (_scanning) {
      // A scan with a bound sink can run MINUTES (one Gemini call per
      // photo) — dropping this event outright would blind the live
      // watcher to every photo taken mid-scan. Mark dirty and re-scan
      // when the current pass finishes.
      _rescanPending = true;
      return;
    }
    _scanning = true;
    try {
      // The switch as it stands before this scan's first wait (see below).
      final generation = _generation;
      final cutoff = _incrementalCutoff ?? _clock();
      final assets = await _library.imagesCreatedAfter(cutoff);
      // Same truncation rule as backfillScan: a capped result set hides an
      // OLDER tail — the cutoff must not advance over unseen photos
      // (recovered by the full-window backfill layers meanwhile).
      final truncated = listedCount(assets) >= 500;
      // Today's row: what this scan is about to check. Nothing is asked
      // (or waited for) without a status.
      final status = scanStatus;
      final expected =
          status == null ? const <String>[] : await _lookUnchecked(assets);
      // A stop() while the library was listed or the estimate worked out
      // ends the scan here: it reads no photo, and opens no scan on the
      // row stop() has cleared. (The reads used to take their mark only
      // as they began, after both waits, and sent the photo with the
      // watcher off; and a scan opened after the row's reset had it report
      // again the photo another scan still had in flight.)
      if (_generation != generation) return;
      final scan = status?.begin(expected: expected);
      final DateTime? frontier;
      try {
        frontier = await _emit(assets,
            reportFrontier: !truncated,
            shouldContinue: _liveScanReads,
            glassesQuota: GlassesQuota(limit: glassesPerScan));
      } finally {
        scan?.end();
        await photoHashes?.save();
      }
      // Advance ONLY over the contiguous run of successfully-covered
      // photos (oldest-first), and never past the wall clock: a transient
      // read failure must stay inside the window so the next change event
      // retries it, and one future-skewed createDate (camera clock drift)
      // must not blind the live watcher for the skew duration.
      if (!truncated && frontier != null) {
        final now = _clock();
        final capped = frontier.isAfter(now) ? now : frontier;
        final cur = _incrementalCutoff;
        if (cur == null || capped.isAfter(cur)) _incrementalCutoff = capped;
      }
    } catch (_) {
      // Change-notify runs unawaited: a library query failure must not
      // become an unhandled zone error. The cutoff didn't advance, so the
      // next change event retries the same window.
    } finally {
      _scanning = false;
      // The createDate query above cannot see a photo imported late with
      // an old capture date; the change history can (G1b). Queued behind
      // any pass in progress, never awaited here: the live watcher must
      // not wait on it for the next change event.
      if (_started) _queueLiveLateImport();
      if (_rescanPending) {
        _rescanPending = false;
        if (_started) unawaited(_incrementalScan());
      }
    }
  }

  @override
  Future<void> lateImportScan({bool Function()? shouldContinue}) =>
      _queueLateImport(shouldContinue: shouldContinue, rescan: true);

  /// The live watcher's pass: no time budget, only
  /// [liveLateShouldContinue] and [liveHeld], and no rescan by date (that
  /// one lists the whole window; the launch/resume and background passes
  /// do it). One waiting at most.
  void _queueLiveLateImport() {
    if (lateImports == null || _liveLateQueued) return;
    _liveLateQueued = true;
    final gate = liveLateShouldContinue;
    final reads = _liveReads;
    unawaited(_queueLateImport(
        shouldContinue: reads == null
            ? gate
            : () => (gate == null || gate()) && reads(),
        rescan: false,
        live: true));
  }

  Future<void> _queueLateImport(
      {bool Function()? shouldContinue,
      required bool rescan,
      bool live = false}) {
    final cursor = lateImports;
    if (cursor == null) return Future<void>.value();
    final run = _lateTail.then((_) => _lateImportPass(cursor,
        shouldContinue: shouldContinue, rescan: rescan, live: live));
    // A pass never throws; were one to, the next must still run.
    _lateTail = run.catchError((Object _) {});
    return run;
  }

  Future<void> _lateImportPass(LateImportCursor cursor,
      {bool Function()? shouldContinue,
      required bool rescan,
      required bool live}) async {
    if (live) {
      _liveLateQueued = false;
      if (!_started) return;
    }
    // Switched off by the user: offer nothing (the background engine's
    // intake is never started, and is never stopped either).
    if (_everStarted && !_started) return;
    final generation = _generation;
    // One allowance of glasses photos for the whole pass (design G3).
    final quota = GlassesQuota(limit: glassesPerScan);
    try {
      final report = await cursor.pass(
        cutoff: lookbackCutoff(_clock(), _lookbackDays()),
        rescan: rescan,
        windowCoveredFrom: _windowCoveredFrom,
        hooks: LateImportHooks(
          settled: (id) =>
              _seenAssetIds.contains(id) && !_inFlightIds.contains(id),
          retryLater: _releasedIds.contains,
          logged: (ids) async =>
              await loggedAssetIds?.call(ids) ?? const <String>{},
          resolve: _library.imagesByIds,
          listWindow: (cutoff) =>
              _library.imagesCreatedAfter(cutoff, limit: backfillQueryLimit),
          shouldContinue: shouldContinue,
          offer: (assets, onSettled) async {
            if (_generation != generation || (_everStarted && !_started)) {
              return; // stopped meanwhile: they stay in the carry
            }
            // No frontier, no onCovered: a late photo's createDate lies
            // behind every cutoff and watermark, and must not move one.
            // When this pass ran is the dating guard's evidence where the
            // library cannot say when a photo was added (G2b).
            final scan = scanStatus?.begin(
                expected: await _lookUnchecked(assets, late: true));
            try {
              await _emit(assets,
                  reportFrontier: false,
                  shouldContinue: shouldContinue,
                  onSettled: onSettled,
                  importPassAt: _clock(),
                  glassesQuota: quota);
            } finally {
              scan?.end();
            }
          },
        ),
      );
      try {
        await onLateImportPass?.call(report);
      } catch (_) {}
    } catch (_) {
      // Never past here: the next pass, or the app's catch-up over the
      // whole window, finds what this one could not.
    } finally {
      await photoHashes?.save();
    }
  }

  @override
  Future<DateTime?> backfillScan(
      {int lookbackDays = 0,
      DateTime? since,
      bool Function()? shouldContinue,
      Future<void> Function(DateTime safeFrontier)? onCovered,
      bool newestDayFirst = false,
      RecentFirst? recentFirst}) async {
    _leftUnread = true; // until this scan has come to its end
    // 0 (unset) → the configured §8 default from settings.
    final days = lookbackDays > 0 ? lookbackDays : _lookbackDays();
    final scanStart = _clock();
    var cutoff = lookbackCutoff(scanStart, days);
    // [since] is where the scan starts: later than the window (the
    // background run's watermark), or earlier, when photos had to wait
    // since before it (catch_up_reach.dart), but never earlier than §8's
    // widest window.
    final narrowed = since != null && since.isAfter(cutoff);
    if (since != null) {
      final widest = lookbackCutoff(scanStart, widestLookbackDays);
      cutoff = since.isBefore(widest) ? widest : since;
    }
    // The switch as it stands before this scan's first wait: a stop() while
    // the library is being listed ends the scan before it reads a photo,
    // as one during a pass does (below, where the passes begin).
    final generation = _generation;
    // Fewer days set while this scan runs: the photos from before the
    // window as it is now are given up, neither read nor sent, as if the
    // scan had begun with those days. A window the caller named stays.
    bool givenUp(LibraryAsset asset) {
      final now = lookbackDays > 0 ? days : _lookbackDays();
      return now < days &&
          asset.createDateTime.isBefore(lookbackCutoff(_clock(), now));
    }

    // §6.4: EVERY photo in the window is offered downstream; the status
    // ledger (saved/skipped/failed/deleted incl. tombstones) is what makes
    // the re-scan idempotent — keep the window small. The raised limit
    // keeps a heavy-shooter window from being truncated newest-first
    // (a truncated scan under a watermark skips the tail forever).
    final listed =
        await _library.imagesCreatedAfter(cutoff, limit: backfillQueryLimit);
    // Truncation is known BEFORE emission (query hit its cap): the unseen
    // tail is OLDER than everything returned, so no frontier — per-photo
    // or final — may be reported for this scan. The cap counts what the
    // library listed, even the photos Android then left out.
    final truncated = listedCount(listed) >= backfillQueryLimit;
    // The iOS background run's recent pass ([RecentFirst], below), and
    // what the scan lists: with a recent photo to offer and the change
    // history started, the photos taken after the watermark alone.
    final recent = recentFirst == null
        ? const <List<LibraryAsset>>[]
        : _recentPasses(listed, recentFirst);
    final through = recentFirst?.checkedThrough;
    final assets =
        recent.isEmpty || through == null || !await _historyStarted()
            ? listed
            : [
                for (final a in listed)
                  if (a.createDateTime.isAfter(through)) a,
              ];
    try {
      await onBackfillListed?.call(assets.length);
    } catch (_) {}
    // The newest day first (2026-10-19): a cold launch used to walk ~100
    // already-logged originals of the past week, oldest first, before the
    // first new photo — and a quick "did it log?" open was suspended long
    // before it reached today's meal. That pass reports no frontier; what
    // it handled is "seen" by the pass after it, which counts it covered
    // without reading it again, and what it released stays out of that
    // pass (one try per scan) and halts the frontier there.
    //
    // Within that day, screenshots last (2026-11-28): the day's other
    // photos first, then its screenshots, each group in shooting order. On
    // 2026-11-27 a 40-second visit spent its model calls on the pictures
    // ahead of the lunch photo and ended before its turn. Two passes of
    // the kind described above, so coverage is exactly as with one: neither
    // reports a frontier, what they handled is "seen" by the pass after
    // them, and what they released or left unread halts the frontier
    // there. However many photos taken after a screenshot were checked
    // first, no watermark passes it until it was checked itself, and the
    // ledger still answers for each photo once.
    //
    // The automatic leftover check finds a meal photographed before its
    // leftovers as before: both keep their shooting order. What it no
    // longer finds is a meal the scan logs from a SCREENSHOT (an order
    // confirmation) when the leftovers were photographed after it and both
    // were unchecked in the same visit: the leftovers photo is then checked
    // first, and logged as a meal of its own. The Leftovers flow repairs
    // that by hand; a screenshot checked by an earlier scan is found as
    // before. The same goes for a meal photo the AI service refused for now
    // when it answers for the leftovers photo later in the same scan.
    //
    // Only where the library says which photos are screenshots
    // (photo_library.dart isScreenshotAsset: iOS's own mark, Android's
    // Screenshots folder); elsewhere one pass, as before. The background
    // run never asks for the newest day first.
    //
    // The iOS background run's recent pass instead (RecentFirst,
    // 2026-11-28): the photos just taken first, behind the same day's
    // photos not checked yet that the scan lists, then the recent
    // screenshots. One more pass of the kind above: no frontier, what it
    // handled is "seen" by the last pass, what it released halts the
    // frontier there, and what it left unread is left unread there too,
    // without asking the budget again.
    //
    // Such a scan does not list the photos at or before its watermark
    // when the library's change history has started (third review,
    // 2026-11-28). Each of them was done with when the watermark passed
    // it (a verdict, or set aside without one: passed over, or a glasses
    // photo while those are off), or reached the library since, and then
    // the change history hands it to the late-import pass, whatever its
    // date. Listed, they came after the photo just taken, met a budget its
    // model call had used up, and held the watermark where it was; with a
    // new photo before every run it stayed there all day, and each run
    // read more of the day's photos again ahead of the photo just taken.
    // So a meal photo that reached the library late, dated at or before
    // the watermark (a glasses import), is checked after the photo just
    // taken, by the late-import pass behind any older photo its carry
    // holds: leftovers photographed after it and checked first are logged
    // as a meal of their own, as after a meal that exists only as a
    // screenshot (above), and the Leftovers flow repairs that. Having read
    // none of them, such a scan never counts as one of the whole window
    // (below).
    //
    // With no recent photo, the scan lists and reads its whole window
    // oldest first, as before, so a late meal photo there still goes
    // before a later leftovers photo. Without the change history (iOS 15,
    // or no cursor yet), the photos of the hour behind the watermark come
    // in the last pass, read if the run still has time; one left there
    // holds the watermark. Android's run passes no RecentFirst, and keeps
    // strict oldest-first order.
    final released = <String>{};
    final tally = _EmitTally();
    // One allowance of glasses photos for every pass (design G3).
    final quota = GlassesQuota(limit: glassesPerScan);
    // One generation for every pass: each used to take its own as it
    // began, so a stop() during the first pass (Watch Camera Roll switched
    // off mid catch-up) ended that pass, and the next one, begun after the
    // stop, delivered the rest of the window all the same. It is the one
    // taken above, before the library was listed.
    //
    // Today's row (scan_status.dart): what this scan is about to check. A
    // capped listing hides the window's oldest photos, so it cannot say
    // that a photo still waiting is gone. A scan that stop() reached
    // meanwhile opens none: it reads nothing (its generation is gone), and
    // a scan opened on the row stop() has cleared would have it report
    // again the photo another scan still has in flight.
    final status = scanStatus;
    final expected =
        status == null ? const <String>[] : await _lookUnchecked(assets);
    final scan = _generation != generation
        ? null
        : status?.begin(
            expected: expected,
            wholeWindow: lookbackDays <= 0 && !narrowed && !truncated);
    final DateTime? frontier;
    // Photos a first pass left unread: the last pass does not ask the
    // budget about them again (RecentFirst).
    final unreadOnce = recentFirst == null ? null : <String>{};
    photoHashes?.reload(); // the other engine may have read photos since
    try {
      if (recentFirst != null) {
        // This run has time for about two photos. When it starts before the
        // look-back window (catch_up_reach.dart), the window's photos go
        // before the older ones too: today's meals would wait for hours
        // behind them.
        final windowStart = lookbackCutoff(scanStart, days);
        final inWindow = !cutoff.isBefore(windowStart)
            ? const <LibraryAsset>[]
            : [
                for (final a in assets)
                  if (!a.createDateTime.isBefore(windowStart)) a,
              ];
        for (final pass in [...recent, if (inWindow.isNotEmpty) inWindow]) {
          await _emit(pass,
              reportFrontier: false,
              shouldContinue: shouldContinue,
              released: released,
              tally: tally,
              glassesQuota: quota,
              givenUp: givenUp,
              generation: generation,
              unreadOnce: unreadOnce);
        }
      } else if (newestDayFirst) {
        final day = _newestDay(assets);
        final screenshots = [
          for (final a in day)
            if (isScreenshotAsset(a)) a,
        ];
        final passes = screenshots.isEmpty || screenshots.length == day.length
            ? [day]
            : [
                [
                  for (final a in day)
                    if (!isScreenshotAsset(a)) a,
                ],
                screenshots,
              ];
        for (final pass in passes) {
          await _emit(pass,
              reportFrontier: false,
              shouldContinue: shouldContinue,
              released: released,
              tally: tally,
              glassesQuota: quota,
              givenUp: givenUp,
              generation: generation);
        }
      }
      frontier = await _emit(assets,
          reportFrontier: !truncated,
          shouldContinue: shouldContinue,
          onCovered: onCovered,
          released: released,
          tally: tally,
          glassesQuota: quota,
          givenUp: givenUp,
          generation: generation,
          unreadOnce: unreadOnce);
    } finally {
      scan?.end();
      await photoHashes?.save();
    }
    _leftUnread = tally.unread > 0 || tally.stopped;
    // Signal AFTER emitting: the caller processes what was seen, but a
    // watermark must not advance over the unseen tail.
    if (truncated) throw const BackfillWindowTruncated();
    // The whole configured window, every photo in it read and settled:
    // nothing imported before this scan started can be missing from it.
    // Not a scan that left out the photos at or before its watermark
    // (RecentFirst): it read none of them, though with that watermark in
    // the window's first hour it was not narrowed. Taken for the whole
    // window, it settled a rescan by date the late-import cursor owed, and
    // no background run found the late photo the rescan was for (fourth
    // review, 2026-11-28).
    if (lookbackDays <= 0 &&
        !narrowed &&
        tally.complete &&
        assets.length == listed.length) {
      final covered = _windowCoveredFrom;
      if (covered == null || scanStart.isAfter(covered)) {
        _windowCoveredFrom = scanStart;
      }
    }
    return frontier;
  }

  /// [capture] with when the photo joined the library and the late-import
  /// pass that offered it: the dating guard's evidence that its creation
  /// date is only the import time (design G2b, capture_dating.dart), and
  /// the Glasses check card's import lag (design G3). Looked for only for a
  /// Meta glasses photo; the guard itself still re-dates nothing whose
  /// creation date and EXIF shutter clock agree (glassesExifRedate). Never
  /// throws: a failed or slow lookup leaves the photo dated as before.
  Future<CaptureMeta> _withImportEvidence(CaptureMeta capture, String assetId,
      {DateTime? importPassAt}) async {
    try {
      if (!capture.isMetaGlasses) return capture;
      DateTime? added;
      final lookup = assetAddedDate;
      if (lookup != null) {
        try {
          // Through then<DateTime?>: see inMetaAlbum in [_emit].
          added = await lookup(assetId)
              .then<DateTime?>((d) => d)
              .timeout(addedDateTimeout, onTimeout: () => null);
        } catch (_) {
          added = null;
        }
      }
      if (added == null && importPassAt == null) return capture;
      return capture.withImportEvidence(
          addedDate: added, importPassAt: importPassAt);
    } catch (_) {
      return capture;
    }
  }

  @override
  DateTime get windowStart => lookbackCutoff(_clock(), _lookbackDays());

  @override
  DateTime get widestStart => lookbackCutoff(_clock(), widestLookbackDays);

  @override
  bool get leftUnread => _leftUnread;
  bool _leftUnread = false;

  @override
  Future<bool?> hasFullAccess() async {
    try {
      return await fullAccess?.call();
    } catch (_) {
      return null;
    }
  }

  /// [notePhotoAccess] with what the phone says now (catch_up_reach.dart).
  /// Today's row hears it too ([PhotoScanStatus.blind]), unless the watcher
  /// was switched off meanwhile. Never throws: at worst the next catch-up
  /// notes it.
  Future<void> _noteAccess() async {
    final generation = _generation;
    final access = await hasFullAccess();
    if (access == null) return;
    if (_generation == generation) scanStatus?.blind = !access;
    try {
      await notePhotoAccess(
          await SharedPreferences.getInstance(), access, windowStart,
          now: _clock());
    } catch (_) {}
  }

  @override
  bool Function(DateTime takenAt)? maySend;

  /// [maySend] for [asset], now. A rule that throws holds the photo back:
  /// it is about what the user has not agreed to.
  bool _maySendNow(LibraryAsset asset) {
    try {
      return maySend?.call(asset.createDateTime) ?? true;
    } catch (_) {
      return false;
    }
  }

  /// The estimate behind Today's row ([_unlogged]), for the photos a
  /// catch-up may start with (catch_up_reach.dart), without the ones known
  /// to have their verdict ([photoHashes]): behind one photo that fails each
  /// time lie all the others taken since.
  @override
  Future<({int beforeWindow, int all, bool capped})> uncheckedSince(
      DateTime from,
      {DateTime? checkedThrough,
      DateTime? before}) async {
    final window = windowStart;
    final listed =
        await _library.imagesCreatedAfter(from, limit: backfillQueryLimit);
    final unchecked = (await _unlogged([
      for (final a in listed)
        if (!_seenAssetIds.contains(a.id) &&
            (checkedThrough == null ||
                a.createDateTime.isAfter(checkedThrough)) &&
            (before == null || a.createDateTime.isBefore(before)))
          a.id,
    ]))
        .toSet();
    photoHashes?.reload();
    // A ledger that does not answer (the other engine holds it) is waited
    // for once here, not once for each photo.
    final asking = Stopwatch()..start();
    var beforeWindow = 0, all = 0;
    for (final a in listed) {
      if (!unchecked.contains(a.id)) continue;
      if (asking.elapsed < loggedTimeout && await _settledBefore(a)) continue;
      all++;
      if (a.createDateTime.isBefore(window)) beforeWindow++;
    }
    return (
      beforeWindow: beforeWindow,
      all: all,
      capped: listedCount(listed) >= backfillQueryLimit,
    );
  }

  /// Those of [assets] a scan is about to read that look unchecked, for
  /// [scanStatus]: not handled by this session, taken after
  /// [checkedThrough] (or let go for a retry by this session, whatever
  /// their date), and neither a meal's photo already ([loggedAssetIds]) nor
  /// one known to have another verdict (PhotoScanStatus.settledIds): a photo
  /// that was read within seconds of being taken is not remembered
  /// ([photoHashes]), and one the scan leaves unread was counted as waiting.
  /// [late]: a late-import pass's photos, whose dates say nothing (they lie
  /// behind every watermark) and which its cursor has already checked
  /// against the meals. An estimate: no byte is read for it, and the ledger
  /// has the last word (scan_status.dart). Never throws.
  Future<List<String>> _lookUnchecked(List<LibraryAsset> assets,
      {bool late = false}) async {
    try {
      final unread = [
        for (final a in assets)
          if (!_seenAssetIds.contains(a.id)) a,
      ];
      if (late || unread.isEmpty) return [for (final a in unread) a.id];
      DateTime? through;
      try {
        through = await checkedThrough?.call();
      } catch (_) {
        through = null;
      }
      final ids = [
        for (final a in unread)
          if (through == null ||
              a.createDateTime.isAfter(through) ||
              _releasedIds.contains(a.id))
            a.id,
      ];
      if (ids.isEmpty) return ids;
      final waiting = await _unlogged(ids);
      Set<String> settled;
      try {
        settled = await scanStatus?.settledIds?.call(ids) ?? const <String>{};
      } catch (_) {
        settled = const <String>{};
      }
      return [
        for (final id in waiting)
          if (!settled.contains(id)) id,
      ];
    } catch (_) {
      return const <String>[];
    }
  }

  /// Those of [ids] that no meal names ([loggedAssetIds]); all of them when
  /// that is not known.
  Future<List<String>> _unlogged(List<String> ids) async {
    if (ids.isEmpty) return ids;
    Set<String> logged;
    try {
      logged = await loggedAssetIds?.call(ids) ?? const <String>{};
    } catch (_) {
      logged = const <String>{};
    }
    return [
      for (final id in ids)
        if (!logged.contains(id)) id,
    ];
  }

  /// [recentFirst]'s pass over [assets], as the groups it offers in turn:
  /// the photos that are not screenshots, then the recent screenshots
  /// ([RecentFirst] says which). Empty: no recent photo, so no such pass,
  /// and the last pass meets every photo in its own order. [_emit] puts
  /// each group in shooting order.
  List<List<LibraryAsset>> _recentPasses(
      List<LibraryAsset> assets, RecentFirst recentFirst) {
    final through = recentFirst.checkedThrough;
    bool unchecked(LibraryAsset a) =>
        !_seenAssetIds.contains(a.id) &&
        (through == null || a.createDateTime.isAfter(through));
    final recent = [
      for (final a in assets)
        if (unchecked(a) && !a.createDateTime.isBefore(recentFirst.since)) a,
    ];
    if (recent.isEmpty) return const [];
    final oldest = recent
        .map((a) => a.createDateTime)
        .reduce((a, b) => b.isBefore(a) ? b : a);
    // The leftover check's days (PhotoPipeline: the photo's own day, and
    // before 04:00 the day before too).
    final from = DateTime(oldest.year, oldest.month,
        oldest.day - (oldest.hour < recentFirstPreviousDayHour ? 1 : 0));
    final photos = [
      for (final a in assets)
        if (unchecked(a) &&
            !isScreenshotAsset(a) &&
            !a.createDateTime.isBefore(from))
          a,
    ];
    final screenshots = [
      for (final a in recent)
        if (isScreenshotAsset(a)) a,
    ];
    return [
      if (photos.isNotEmpty) photos,
      if (screenshots.isNotEmpty) screenshots,
    ];
  }

  /// Whether the late-import cursor ([lateImports]) has started on this
  /// phone: its document is there, so the library's change history since
  /// then is being read, and it hands every photo the library got late to
  /// the late-import pass, whatever its date ([RecentFirst]). No cursor
  /// (Android, tests), none started yet (iOS 15 never starts one: it has no
  /// change history), or a read that fails: no. Never throws.
  Future<bool> _historyStarted() async {
    final cursor = lateImports;
    if (cursor == null) return false;
    try {
      return await cursor.read() != null;
    } catch (_) {
      return false;
    }
  }

  /// The photos not yet handled this session that were taken on the same
  /// local day as the newest of them.
  List<LibraryAsset> _newestDay(List<LibraryAsset> assets) {
    final unseen = [
      for (final a in assets)
        if (!_seenAssetIds.contains(a.id)) a,
    ];
    if (unseen.isEmpty) return const [];
    final newest = unseen
        .map((a) => a.createDateTime)
        .reduce((a, b) => b.isAfter(a) ? b : a);
    return [
      for (final a in unseen)
        if (a.createDateTime.year == newest.year &&
            a.createDateTime.month == newest.month &&
            a.createDateTime.day == newest.day)
          a,
    ];
  }

  /// Delivers [assets] oldest-first and returns the coverage FRONTIER: the
  /// newest createDate such that every asset at or before it was terminally
  /// handled (delivered, seen before, or permanently skipped). The frontier
  /// halts at the first transient failure or retryable release so callers
  /// never advance a cutoff/watermark past a photo that still needs a
  /// retry. Null = nothing covered.
  /// Photos taken in the same second share their createDate (the library
  /// gives whole seconds), so a photo left with no verdict also takes back
  /// the second it shares with the frontier: the frontier never stands on a
  /// second one of whose photos still needs a verdict (2026-11-28). It used
  /// to, when the first of two such photos was covered and the second
  /// left, and an iOS background run with the change history started does
  /// not list the photos at or before its watermark again ([backfillScan]).
  /// [reportFrontier] false (truncated window): every delivery carries
  /// safeFrontier null — the unseen OLDER tail forbids any watermark claim.
  /// Otherwise a delivery carries the frontier as it would stand were that
  /// photo to terminate: its own createDate, or, while another photo of
  /// the same second comes next, the frontier before that second.
  /// [shouldContinue] false: the photo is left unread; [onCovered] hears
  /// each terminal delivery's safeFrontier (see [PhotoIntake.backfillScan]).
  /// [released]: photos an earlier pass of the same scan left eligible —
  /// skipped here (uncovered, so the frontier halts) — and this pass adds
  /// its own.
  /// [onSettled] hears each photo that reached a verdict here (delivered:
  /// read and handed over, rather than passed over or already handled),
  /// before the next photo is considered — the late-import cursor's
  /// carry. [tally] counts what was left undone. [importPassAt]: the
  /// late-import pass delivering [assets] ran then (design G2b).
  /// [glassesQuota]: the scan's allowance of glasses photos for the model
  /// (design G3), handed to the pipeline with every photo. A photo it
  /// turned away is left as if unread — not released, so the late-import
  /// carry keeps it and the next scan offers it — and a later pass of the
  /// same scan does not read it again.
  /// A [backfillScan]'s passes (the ones that hand in a [tally]) count a
  /// photo a meal already names covered without reading it, where
  /// [scanSkipsLogged] says so. Every pass does for a photo that was read
  /// before and has its verdict ([photoHashes]).
  /// [givenUp]: a photo not handled yet that is no longer asked for (fewer
  /// days were set since the scan began): passed by as if it had not been
  /// listed, so it does not halt the frontier either.
  /// [unreadOnce]: a [RecentFirst] scan's photos left unread by its budget,
  /// shared by its passes: a photo one pass left unread is left unread by
  /// the next without asking [shouldContinue] again, and this pass adds
  /// its own.
  Future<DateTime?> _emit(List<LibraryAsset> assets,
      {bool reportFrontier = true,
      bool Function()? shouldContinue,
      Future<void> Function(DateTime safeFrontier)? onCovered,
      Set<String>? released,
      Future<void> Function(String assetId, {required bool delivered})?
          onSettled,
      _EmitTally? tally,
      DateTime? importPassAt,
      GlassesQuota? glassesQuota,
      bool Function(LibraryAsset asset)? givenUp,
      int? generation,
      Set<String>? unreadOnce}) async {
    // §6: newest-LAST emission — oldest first, so downstream meal rows land
    // in chronological order.
    final ordered = [...assets]
      ..sort((a, b) => a.createDateTime.compareTo(b.createDateTime));
    // The generation a scan of several passes began under (a stop() since
    // then ends this pass before it reads anything); else the one current
    // now.
    generation ??= _generation;
    DateTime? frontier;
    var frontierOpen = true;
    // The frontier before the second it stands on now: where a photo of
    // that same second left with no verdict takes it back to ([halt]).
    DateTime? beforeSecond;
    final settled = <(String, bool)>[];
    // The Meta album members of this batch, looked up once (see
    // [metaAlbumIds]); from a minute before its oldest photo, so a
    // creation date rounded either way is still inside.
    Future<Set<String>>? albumIds;
    Future<bool> inMetaAlbum(String id) async {
      final lookup = metaAlbumIds;
      if (lookup == null || ordered.isEmpty) return false;
      albumIds ??= () async {
        try {
          final since = ordered.first.createDateTime
              .subtract(const Duration(minutes: 1));
          // Through then<Set<String>>: a lookup typed narrower (a
          // Future<Never> that throws) would reject timeout's onTimeout
          // and leave its own error unhandled.
          return await lookup(since)
              .then<Set<String>>((ids) => ids)
              .timeout(metaAlbumTimeout, onTimeout: () => const <String>{});
        } catch (_) {
          return const <String>{};
        }
      }();
      return (await albumIds!).contains(id);
    }

    // The photos of this batch a meal already names, for a scan that
    // skips them ([scanSkipsLogged]). Every other delivery starts as it
    // always did, with no wait before its first photo.
    final logged = scanSkipsLogged && tally != null
        ? await _loggedForScan(ordered, tally)
        : const <String>{};

    void cover(LibraryAsset asset, {bool delivered = false}) {
      if (frontierOpen) {
        final at = asset.createDateTime;
        final f = frontier;
        if (f == null || at.isAfter(f)) {
          beforeSecond = f;
          frontier = at;
        }
      }
      _releasedIds.remove(asset.id);
      if (onSettled != null) settled.add((asset.id, delivered));
    }

    // [asset] is left here with no verdict (or not considered at all): the
    // frontier halts in front of it, and gives back the second it shares
    // with it, if any ([ordered] goes oldest first, so the frontier is
    // never later than [asset]).
    void halt(LibraryAsset asset) {
      if (!frontierOpen) return;
      frontierOpen = false;
      final f = frontier;
      if (f != null && f.isAtSameMomentAs(asset.createDateTime)) {
        frontier = beforeSecond;
      }
    }

    // The safeFrontier for the photo at [i] (see above), asked just before
    // it is handed over.
    DateTime? safeFor(int i) {
      if (!reportFrontier) return null;
      if (!frontierOpen) return frontier;
      final at = ordered[i].createDateTime;
      final sharedNext = i + 1 < ordered.length &&
          ordered[i + 1].createDateTime.isAtSameMomentAs(at);
      if (!sharedNext) return at;
      final f = frontier;
      return f != null && f.isAtSameMomentAs(at) ? beforeSecond : f;
    }

    // stop() (or a closed stream) since this scan began: [asset] was never
    // considered, so its second is not covered, and the pass ends here.
    bool stoppedBefore(LibraryAsset asset) {
      if (!_controller.isClosed && _generation == generation) return false;
      tally?.stopped = true;
      halt(asset);
      return true;
    }

    Future<void> reportSettled(
        Future<void> Function(String assetId, {required bool delivered})
            hook) async {
      final batch = List.of(settled);
      settled.clear();
      for (final (id, delivered) in batch) {
        try {
          await hook(id, delivered: delivered);
        } catch (_) {}
      }
    }

    // Today's row (scan_status.dart) hears each photo the loop is done
    // with. One that got a verdict was counted by the pipeline; any other
    // (handled before, left unread, unreadable) is no longer about to be
    // checked by this pass.
    final status = scanStatus;
    String? behind;
    for (var i = 0; i < ordered.length; i++) {
      final asset = ordered[i];
      if (behind != null) status?.passed(behind);
      behind = asset.id;
      if (onSettled != null) await reportSettled(onSettled);
      if (stoppedBefore(asset)) break; // quiesce mid-batch
      if (released != null && released.contains(asset.id)) {
        halt(asset); // tried once this scan; the next scan retries
        tally?.released++;
        continue;
      }
      if (glassesQuota != null &&
          !_seenAssetIds.contains(asset.id) &&
          glassesQuota.turnedAway(asset.id)) {
        // Turned away by this scan's allowance in an earlier pass: not
        // read again; the next scan offers it.
        halt(asset);
        tally?.unread++;
        continue;
      }
      if (givenUp != null &&
          !_seenAssetIds.contains(asset.id) &&
          givenUp(asset)) {
        continue;
      }
      if (passOver != null &&
          !_seenAssetIds.contains(asset.id) &&
          passOver!(asset.id)) {
        cover(asset);
        continue;
      }
      if (logged.contains(asset.id) && !_seenAssetIds.contains(asset.id)) {
        // A meal names it: logged. Covered as the reservation's "already
        // logged" would cover it, without the read and the hash that led
        // there, and before the budget is asked: it costs none.
        cover(asset);
        if (tally != null && tally.skippedLogged.add(asset.id)) {
          await _saySkipped();
        }
        continue;
      }
      if (!_seenAssetIds.contains(asset.id)) {
        final settled = await _settledBefore(asset);
        // Watch Camera Roll may have been switched off during that wait.
        if (stoppedBefore(asset)) break;
        if (settled) {
          // Handled and covered as the reservation's "already tracked"
          // would have it, without the read, and before the budget is
          // asked: it costs none.
          _seenAssetIds.add(asset.id);
          status?.settled(asset.id);
          cover(asset);
          if (tally != null) await _saySkipped();
          continue;
        }
      }
      // Left as if the scan had not come to it: the user has said something
      // since the scan began that keeps it from going by itself
      // (catch_up_reach.dart).
      if (!_seenAssetIds.contains(asset.id) && !_maySendNow(asset)) {
        halt(asset);
        tally?.unread++;
        continue;
      }
      // The caller's time budget, asked BEFORE the original is read: past
      // it, each remaining photo used to be read in full (multi-MB, an
      // iCloud fetch for some) only for the sink to release it, long after
      // iOS's grant. Unread means not seen and not covered, so the frontier
      // halts here and the next scan offers it. A photo this session
      // already handled costs nothing and still counts below.
      if (shouldContinue != null && !_seenAssetIds.contains(asset.id)) {
        if (unreadOnce != null && unreadOnce.contains(asset.id)) {
          halt(asset); // left unread by an earlier pass
          tally?.unread++;
          continue;
        }
        if (!shouldContinue()) {
          unreadOnce?.add(asset.id);
          halt(asset);
          tally?.unread++;
          continue;
        }
      }
      if (!_seenAssetIds.add(asset.id)) {
        if (_inFlightIds.contains(asset.id)) {
          // A concurrent scan is still delivering it — its release may be
          // coming; nothing may pass it yet.
          halt(asset);
          tally?.released++; // not settled by this scan either
        } else {
          cover(asset); // already terminally handled this session
        }
        continue;
      }
      // In-flight from the same instant it becomes "seen": a concurrent
      // scan meeting this id during our byte-read awaits (seconds for a
      // 25 MB original) must halt its frontier, not count it covered.
      _inFlightIds.add(asset.id);
      try {
        final Uint8List? bytes;
        final String name;
        final readFrom = _clock();
        try {
          bytes = await asset.originBytes(); // ORIGINAL bytes (§6.2)
          if (bytes == null || bytes.isEmpty) {
            _seenAssetIds
                .remove(asset.id); // transient read failure: retryable
            released?.add(asset.id);
            _releasedIds.add(asset.id);
            halt(asset);
            tally?.released++;
            continue;
          }
          if (bytes.length > maxPhotoBytes) {
            cover(asset); // §8 25 MB pre-decode cap: permanent skip
            continue;
          }
          name = await asset.fileName();
        } catch (_) {
          // photo_manager REPLIES an error (not null) for unreadable/
          // deleted assets on Android 11+ — one bad asset must skip, not
          // abort the whole scan (a scan abort loses every photo behind
          // it AND, in the background job, kills the run before its
          // watermark logic).
          _seenAssetIds.remove(asset.id);
          released?.add(asset.id);
          _releasedIds.add(asset.id);
          halt(asset);
          tally?.released++;
          continue;
        }
        final capturedAt = deriveCapturedAt(
            fileName: name,
            assetCreateDate: asset.createDateTime,
            now: _clock(),
            maxAgeDays: _capturedAtMaxAgeDays);
        // How it was taken, from the bytes already in hand (design G2a):
        // a header read, and one album lookup per scan. Neither throws;
        // were one to, the photo goes on without it.
        CaptureMeta? capture;
        try {
          capture = captureMetaFor(bytes, name,
              createDate: asset.createDateTime,
              inMetaAlbum: await inMetaAlbum(asset.id));
        } catch (_) {
          capture = null;
        }
        if (capture != null) {
          capture = await _withImportEvidence(capture, asset.id,
              importPassAt: importPassAt);
        }
        // deliberate=false: automated intake, strict reservation (§2.3).
        // Whether it is a screenshot: the near-copy rule leaves the ones
        // the automatic scans find out (IntakePhoto.screenshot).
        final photo = IntakePhoto(bytes, asset.id, name,
            capturedAt: capturedAt,
            deliberate: false,
            capture: capture,
            glassesQuota: glassesQuota,
            onHashed: (hash) =>
                photoHashes?.remember(asset, hash, readFrom: readFrom),
            // Watch Camera Roll switched off since this scan began: a photo
            // read, hashed or waiting its turn by then is not sent either.
            mayStillGo: () => _generation == generation && _maySendNow(asset),
            screenshot: isScreenshotAsset(asset));
        final sink = _sink;
        if (sink != null) {
          // Backpressured path: the next asset's bytes are read only after
          // this photo fully processed — one photo resident at a time. The
          // safeFrontier is what a consumer may persist if THIS photo
          // terminates: createDate-based and halted at any earlier failure.
          final safe = safeFor(i);
          final terminal = await sink(photo, safe);
          if (terminal) {
            cover(asset, delivered: true);
            if (onCovered != null && safe != null) {
              try {
                await onCovered(safe);
              } catch (_) {}
            }
          } else if (glassesQuota != null &&
              glassesQuota.turnedAway(asset.id)) {
            // Over the scan's allowance of glasses photos (design G3): as
            // if unread, so nothing marks it tried, and the next scan or
            // late-import pass offers it.
            _seenAssetIds.remove(asset.id);
            halt(asset);
            tally?.unread++;
          } else {
            _seenAssetIds.remove(asset.id); // released: re-offer next scan
            released?.add(asset.id);
            _releasedIds.add(asset.id);
            halt(asset);
            tally?.released++;
          }
        } else {
          _controller.add(photo);
          cover(asset, delivered: true);
        }
      } finally {
        _inFlightIds.remove(asset.id);
      }
    }
    if (behind != null) status?.passed(behind);
    if (onSettled != null) await reportSettled(onSettled);
    return frontier;
  }

  /// Whether [asset] has its verdict: its md5 is remembered from the last
  /// time it was read, and the ledger holds a settled row for that md5
  /// ([photoHashes]). Everything short of that is no: a photo not known, no
  /// row, a row another run is still working on, a lookup that fails or
  /// takes longer than [loggedTimeout]. Never throws.
  Future<bool> _settledBefore(LibraryAsset asset) async {
    final hashes = photoHashes, lookup = ledgerStatus;
    if (hashes == null || lookup == null) return false;
    Future<IngestionStatus?> verdict() async {
      final hash = await hashes.hashOf(asset);
      return hash == null ? null : await lookup(hash);
    }

    try {
      return switch (
          await verdict().timeout(loggedTimeout, onTimeout: () => null)) {
        IngestionStatus.saved ||
        IngestionStatus.skipped ||
        IngestionStatus.failed ||
        IngestionStatus.deleted =>
          true,
        IngestionStatus.processing || null => false,
      };
    } catch (_) {
      return false;
    }
  }

  /// A [backfillScan] counted a photo covered without reading it: said at
  /// once, since the scan may never get past the photo after it
  /// ([onScanSkippedLogged]).
  Future<void> _saySkipped() async {
    try {
      await onScanSkippedLogged?.call(1);
    } catch (_) {}
  }

  /// Those of [assets] a meal already names, for a [backfillScan] that
  /// skips them ([scanSkipsLogged]); empty where nothing is known. The
  /// scan's [tally] remembers what was asked, so a second pass asks only
  /// about photos the first did not. Never throws: a lookup that fails
  /// names none, and the photos are read.
  Future<Set<String>> _loggedForScan(
      List<LibraryAsset> assets, _EmitTally tally) async {
    final lookup = loggedAssetIds;
    if (lookup == null) return const <String>{};
    final ask = [
      for (final a in assets)
        if (!_seenAssetIds.contains(a.id) && tally.askedLogged.add(a.id)) a.id,
    ];
    if (ask.isNotEmpty) {
      try {
        // Through then<Set<String>>: see inMetaAlbum in [_emit].
        tally.logged.addAll(await lookup(ask)
            .then<Set<String>>((ids) => ids)
            .timeout(loggedTimeout, onTimeout: () => const <String>{}));
      } catch (_) {
        // Unknown: read them, and the ledger answers.
      }
    }
    return tally.logged;
  }
}
