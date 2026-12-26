/// Manual photo-coverage audit (spec §9 app-only): "has every photo in the
/// window been through intake?"
///
/// The check is md5-based like all photo identity (spec §6.2): each library
/// photo's ORIGINAL bytes are hashed and looked up in the ingestion ledger.
/// That means the audit reads bytes (unavoidable — identity IS the bytes),
/// once: a photo whose md5 is remembered from an earlier read, a scan's or
/// an audit's, and whose verdict the ledger holds, is not read again
/// ([CoverageAuditor.photoHashes]), but for the few that a photo shared
/// since may be a copy of (same_photo.dart). It never calls a model: it only
/// CLASSIFIES. Acting on the result (logging missing photos, retrying
/// failed ones) goes through the normal pipeline, one photo at a time.
library;

// ignore_for_file: prefer_initializing_formals

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;

import '../../core/coerce.dart' show isoDate, normalizeImageHash;
import '../../core/contracts.dart';
import '../../core/leftover_logic.dart' show allLeftoverPhotosOf;
import '../analyzer/platform_decode.dart' show makeMealThumbAny;
import 'filename_dates.dart';
import 'glasses.dart' show captureMetaFor;
import 'photo_hash_memory.dart';
import 'photo_library.dart';
import 'same_photo.dart';
import 'watcher.dart'
    show
        backfillQueryLimit,
        clampLookbackDays,
        lookbackCutoff,
        metaAlbumLookupTimeout;

/// One photo the audit could not account for (or that needs the user).
class CoverageItem {
  const CoverageItem({
    required this.assetId,
    required this.fileName,
    required this.createDate,
    this.mealId,
  });

  final String assetId;
  final String fileName;
  final DateTime createDate;

  /// For logged photos: the meal the hash resolved to.
  final int? mealId;
}

class CoverageReport {
  const CoverageReport({
    required this.windowDays,
    required this.scanned,
    required this.logged,
    required this.skippedNonFood,
    required this.leftoverApplied,
    required this.failed,
    required this.deleted,
    required this.inFlight,
    required this.missing,
    required this.glassesOff,
    required this.unreadable,
    required this.truncated,
    required this.tooLargeToAnalyze,
    required this.limitedAccess,
  });

  final int windowDays;

  /// Photos the library returned inside the window.
  final int scanned;

  /// Hash ledgered as saved → a meal exists.
  final List<CoverageItem> logged;

  /// Ledgered skipped: the model said "not food". LISTED, not just
  /// counted — drinks and ambiguous dishes land here routinely, and a
  /// tombstoned photo is otherwise unloggable forever (the automated path
  /// never re-offers it and a re-analysis repeats the verdict).
  /// Leftover photos are NOT here (see [leftoverApplied]).
  final List<CoverageItem> skippedNonFood;

  /// Ledgered skipped too, but the photo is a leftover photo a meal's
  /// deduction recorded (core/leftover_logic.dart allLeftoverPhotosOf): both the
  /// automatic leftover check and the manual flow tombstone it 'skipped',
  /// the same status as "not food". Counted apart so the screen never calls
  /// it "not food" or offers to re-analyze it — a re-analysis would log the
  /// remains as a NEW meal on top of the already-reduced original.
  final int leftoverApplied;

  /// Ledgered failed — eligible for a deliberate retry (spec §6.5).
  final List<CoverageItem> failed;

  /// Ledgered deleted (user removed the meal) — deliberately NOT offered
  /// for re-logging in bulk: the user already decided about these.
  final int deleted;

  /// Ledgered processing — an analysis is (or was) in flight.
  final int inFlight;

  /// No ledger row at all: intake NEVER saw this photo. The reason this
  /// feature exists.
  final List<CoverageItem> missing;

  /// No ledger row either, but a Meta glasses photo while the 'Meta
  /// glasses photos' switch is off (design G3; off until turned on on
  /// Android, owner decision 8). Automatic intake lets such a photo go
  /// before hashing it, without a ledger row on purpose: turning the
  /// switch on lets the look-back pick it up. The user's setting keeps it
  /// out, so it is not "never scanned", Log all never sends it, and it
  /// does not hold back [fullyCovered].
  final List<CoverageItem> glassesOff;

  /// Bytes could not be read (cloud-offloaded, permission edge, corrupt).
  final int unreadable;

  /// The library query hit its cap — older photos in the window were not
  /// examined and the report cannot promise completeness.
  final bool truncated;

  /// No ledger row AND intake refuses them by the §8 25 MB byte cap: they
  /// can never be auto-logged, and calling them "not food" (the earlier
  /// behavior) was a lie the green summary then repeated.
  final int tooLargeToAnalyze;

  /// The OS granted only a photo SUBSET (iOS limited / Android selected
  /// photos): the audit can only vouch for what it can see.
  final bool limitedAccess;

  bool get fullyCovered =>
      !truncated &&
      !limitedAccess &&
      missing.isEmpty &&
      unreadable == 0 &&
      tooLargeToAnalyze == 0;
}

/// Digest function seam (production: md5 over original bytes via a compute
/// isolate — the audit hashes up to 2000 originals back-to-back, which
/// would freeze the UI thread if done synchronously).
typedef PhotoHasher = Future<String> Function(Uint8List bytes);

class CoverageAuditor {
  CoverageAuditor({
    required PhotoLibrary library,
    required MealsDao dao,
    required PhotoHasher hasher,
    DateTime Function()? clock,
    this.photoHashes,
    this.includeGlasses,
    this.metaAlbumIds,
    this.nearCopyOriginalOf,
    Future<Uint8List?> Function(Uint8List original)? thumbnailer,
  })  : _library = library,
        _dao = dao,
        _hasher = hasher,
        _samePhoto = SamePhotoMeals(dao, thumbnailer ?? makeMealThumbAny),
        _clock = clock ?? DateTime.now;

  /// The photos the page is sending to the AI, how many of them are done; null
  /// when none are. The run goes on after its page is left, so it is kept
  /// here: a page opened meanwhile shows it, and starts no second one.
  final ValueNotifier<({int done, int total})?> sending = ValueNotifier(null);

  final PhotoLibrary _library;
  final MealsDao _dao;
  final PhotoHasher _hasher;
  final SamePhotoMeals _samePhoto;
  final DateTime Function() _clock;

  /// The md5 of the photos read before (photo_hash_memory.dart), shared
  /// with the scans. A photo known there counts by its ledger row without
  /// being read, while that row holds a verdict; with no row, or one an
  /// analysis still holds, it is read like a photo that is not known. So a
  /// photo that cannot be read now, its original in iCloud and the phone
  /// offline, still counts by the verdict it has. One that failed or was
  /// no food is read all the same when a meal of a shared photo is dated
  /// around it: the two can be one photo. Null (tests): every photo is
  /// read.
  final PhotoHashMemory? photoHashes;

  /// The 'Meta glasses photos' switch (AppSettings.watchGlasses), read
  /// live as PhotoPipeline.includeGlasses reads it. Off, a Meta glasses
  /// photo no ledger row or meal accounts for goes to
  /// [CoverageReport.glassesOff] instead of [CoverageReport.missing]. Null
  /// (tests), or a throw: included, as in the pipeline.
  final bool Function()? includeGlasses;

  /// The ids of the images created at or after `since` in the Meta glasses
  /// albums, which the watcher also recognizes a glasses photo by
  /// (watcher.dart metaAlbumAssetIds; iOS only). Asked once per audit, and
  /// only when a photo needs it. Null: no album signal (Android, tests).
  final Future<Set<String>> Function(DateTime since)? metaAlbumIds;

  /// The photo a photo is a recorded near-copy of (core/near_copy.dart
  /// NearCopyStore.nearCopyOriginalOf). Its ledger row says 'skipped', as
  /// a "not food" verdict's does: listed there, its Analyze again sent a
  /// second shot of a logged meal to the AI and logged the meal twice, the
  /// very thing the rule is for, or deducted leftovers a second time. A
  /// near-copy is counted as that photo is instead: with its meal, with
  /// the leftovers, as deleted, or as not food. Null (tests, the Play
  /// build), a throw, or no such photo in the ledger: as any skipped photo.
  final Future<String?> Function(String imageHash)? nearCopyOriginalOf;

  /// The ledger row a recorded near-copy [hash] is counted by: its
  /// original's, with that photo's md5; null when it is no near-copy, or
  /// the lookup cannot say.
  Future<(String, ({IngestionStatus status, int? mealId}))?>
      _nearCopyOriginal(String hash) async {
    final lookup = nearCopyOriginalOf;
    if (lookup == null) return null;
    try {
      final original = await lookup(hash);
      if (original == null) return null;
      final row = await _dao.photoStatus(original);
      return row == null ? null : (original, row);
    } catch (_) {
      return null;
    }
  }

  /// The md5 and the ledger row of [asset] when both are known without a
  /// read ([photoHashes]) and the row holds a verdict; else null.
  Future<(String, ({IngestionStatus status, int? mealId}))?> _settled(
      LibraryAsset asset) async {
    final hash = await photoHashes?.hashOf(asset);
    if (hash == null) return null;
    final row = await _dao.photoStatus(hash);
    return row == null || row.status == IngestionStatus.processing
        ? null
        : (hash, row);
  }

  /// Sequential sweep: one photo's bytes resident at a time (the same
  /// backpressure lesson as the intake path — a parallel map would hold the
  /// whole window's originals in memory).
  ///
  /// [shouldContinue] is asked before each photo: a no ends the sweep there,
  /// with a report of the photos up to it only. The page passes "still on
  /// the screen": left behind, it went on reading every original, and
  /// fetching from iCloud those that are not on the phone.
  Future<CoverageReport> audit({
    required int lookbackDays,
    void Function(int done, int total)? onProgress,
    bool Function()? shouldContinue,
  }) async {
    photoHashes?.reload(); // the background run may have read photos since
    try {
      return await _audit(lookbackDays, onProgress, shouldContinue);
    } finally {
      await photoHashes?.save();
    }
  }

  Future<CoverageReport> _audit(
      int lookbackDays,
      void Function(int done, int total)? onProgress,
      bool Function()? shouldContinue) async {
    final days = clampLookbackDays(lookbackDays);
    final cutoff = lookbackCutoff(_clock(), days);
    final assets =
        await _library.imagesCreatedAfter(cutoff, limit: backfillQueryLimit);
    final truncated = listedCount(assets) >= backfillQueryLimit;

    final logged = <CoverageItem>[];
    final failed = <CoverageItem>[];
    final missing = <CoverageItem>[];
    final glassesOff = <CoverageItem>[];
    final skipped = <CoverageItem>[];
    // Design G3: whether automatic intake keeps [asset] out as a Meta
    // glasses photo, switched off — the pipeline's own test
    // (_excludesGlasses) on the capture the watcher would read. Asked only
    // of a photo nothing else accounts for: one EXIF header read, and the
    // album lookup at most once per audit.
    Future<Set<String>>? albumIds;
    Future<bool> glassesSwitchedOff(
        Uint8List bytes, String name, LibraryAsset asset) async {
      final include = includeGlasses;
      if (include == null) return false;
      try {
        if (include()) return false;
      } catch (_) {
        return false;
      }
      final lookup = metaAlbumIds;
      final inAlbum = lookup != null &&
          (await (albumIds ??= _albumIds(lookup, cutoff))).contains(asset.id);
      return captureMetaFor(bytes, name,
              createDate: asset.createDateTime, inMetaAlbum: inAlbum)
          .isMetaGlasses;
    }

    var deleted = 0, inFlight = 0, unreadable = 0, done = 0;
    var tooLarge = 0, leftovers = 0;
    // One day before the cutoff: the manual leftover flow deducts from
    // YESTERDAY's meals too, so a leftover photo in the window can belong
    // to a meal dated just outside it.
    final leftoverHashes = await _leftoverPhotoHashes(
        DateTime(cutoff.year, cutoff.month, cutoff.day - 1), _clock());
    // Each capture day's meals, read once per audit (_mealOfAsset), and
    // whether one of them may be a library photo's in another file.
    final mealsAround = <String, Future<List<Meal>>>{};
    final sharedAround = <String, Future<bool>>{};

    for (final asset in assets) {
      if (!(shouldContinue?.call() ?? true)) break;
      onProgress?.call(done++, assets.length);
      var (hash, row) = await _settled(asset) ?? (null, null);
      Uint8List? bytes; // of a photo that is read
      if (hash == null) {
        final readFrom = _clock();
        bytes = await _originalOrNull(asset);
        if (bytes == null || bytes.isEmpty) {
          unreadable++;
          continue;
        }
        // Size gate BEFORE hashing: intake refuses these by design (§8), so
        // spending an md5 over 25+ MB just to learn that is pure waste.
        if (bytes.length > maxPhotoBytes) {
          tooLarge++;
          continue;
        }
        hash = await _hasher(bytes);
        photoHashes?.remember(asset, hash, readFrom: readFrom);
        row = await _dao.photoStatus(hash);
      }
      String name;
      try {
        name = await asset.fileName();
      } catch (_) {
        name = '';
      }
      final item = CoverageItem(
        assetId: asset.id,
        fileName: name,
        createDate: asset.createDateTime,
      );
      // The md5 the leftovers check reads: the photo's own, or for a
      // near-copy its original's.
      var key = normalizeImageHash(hash);
      if (row != null &&
          row.status == IngestionStatus.skipped &&
          !leftoverHashes.contains(key)) {
        final original = await _nearCopyOriginal(hash);
        if (original != null) {
          key = normalizeImageHash(original.$1);
          row = original.$2;
        }
      }
      if (row == null) {
        // An edit in Photos gives a logged photo new bytes, so a hash no
        // ledger row knows. Automatic intake settles that copy by its asset
        // (reservePhotoHash's asset rule), but with the watcher off nothing
        // has, and "Log all" sends deliberate photos, which skip the rule,
        // so it logged the meal a second time. The audit applies the rule.
        final capturedAt = _capturedAt(item);
        final mealId =
            await _mealOfAsset(asset.id, capturedAt, mealsAround) ??
                (bytes == null
                    ? null
                    : await _mealOfSamePhoto(
                        asset.id, name, bytes, capturedAt));
        if (mealId != null) {
          logged.add(CoverageItem(
            assetId: asset.id,
            fileName: name,
            createDate: asset.createDateTime,
            mealId: mealId,
          ));
        } else if (bytes != null &&
            await glassesSwitchedOff(bytes, name, asset)) {
          glassesOff.add(item);
        } else {
          missing.add(item);
        }
        continue;
      }
      // No meal came of this file, yet a copy of the photo that was shared
      // since can be one. Listed as failed or not food, its Retry or
      // Analyze again logged the meal a second time.
      if (row.status == IngestionStatus.failed ||
          (row.status == IngestionStatus.skipped &&
              !leftoverHashes.contains(key))) {
        final capturedAt = _capturedAt(item);
        if (capturedAt != null &&
            await sharedAround.putIfAbsent(isoDate(capturedAt),
                () => anyMealOfASharedPhoto(_dao, capturedAt))) {
          bytes ??= await _originalOrNull(asset);
          final mealId = bytes == null
              ? null
              : await _mealOfSamePhoto(asset.id, name, bytes, capturedAt);
          if (mealId != null) {
            row = (status: IngestionStatus.saved, mealId: mealId);
          }
        }
      }
      switch (row.status) {
        case IngestionStatus.saved:
          logged.add(CoverageItem(
            assetId: asset.id,
            fileName: name,
            createDate: asset.createDateTime,
            mealId: row.mealId,
          ));
        case IngestionStatus.skipped:
          if (leftoverHashes.contains(key)) {
            leftovers++;
          } else {
            skipped.add(item);
          }
        case IngestionStatus.failed:
          failed.add(item);
        case IngestionStatus.deleted:
          deleted++;
        case IngestionStatus.processing:
          inFlight++;
      }
    }
    onProgress?.call(assets.length, assets.length);
    final limited = !await _library.hasFullAccess();
    return CoverageReport(
      windowDays: days,
      scanned: assets.length,
      logged: logged,
      skippedNonFood: skipped,
      leftoverApplied: leftovers,
      failed: failed,
      deleted: deleted,
      inFlight: inFlight,
      missing: missing,
      glassesOff: glassesOff,
      unreadable: unreadable,
      truncated: truncated,
      tooLargeToAnalyze: tooLarge,
      limitedAccess: limited,
    );
  }

  /// [asset]'s original bytes; null when they cannot be read. photo_manager
  /// replies an error, not null, for an original it cannot hand over: on
  /// iOS an iCloud original the phone cannot fetch now, or a cached copy
  /// deleted between the plugin naming its file and the read
  /// (origin_cache.dart); on Android 11+ an unreadable or deleted asset.
  /// One such photo ended the whole audit with no report; now it counts as
  /// unreadable, as a null read does, and the watcher skips it the same way.
  static Future<Uint8List?> _originalOrNull(LibraryAsset asset) async {
    try {
      return await asset.originBytes();
    } catch (_) {
      return null;
    }
  }

  /// The Meta album members created from a minute before [since] (a
  /// creation date rounded either way stays inside), within the watcher's
  /// time limit; empty when the lookup fails or runs out of time.
  static Future<Set<String>> _albumIds(
      Future<Set<String>> Function(DateTime since) lookup,
      DateTime since) async {
    try {
      // Through then<Set<String>>, as the watcher does: a lookup typed
      // narrower would reject timeout's onTimeout.
      return await lookup(since.subtract(const Duration(minutes: 1)))
          .then<Set<String>>((ids) => ids)
          .timeout(metaAlbumLookupTimeout, onTimeout: () => const <String>{});
    } catch (_) {
      return const <String>{};
    }
  }

  /// md5s of the leftover photos recorded on meals dated [from]..[to]
  /// (applyLeftover stores them; core/leftover_logic.dart).
  Future<Set<String>> _leftoverPhotoHashes(DateTime from, DateTime to) async {
    final meals = await _dao.mealsBetween(isoDate(from), isoDate(to));
    return {for (final m in meals) ...allLeftoverPhotosOf(m.analysis)};
  }

  /// The meal [assetId] already became, dated within a day of [capturedAt]
  /// (reservePhotoHash's asset rule, data/meals_dao_impl.dart); null when
  /// there is none. The day bound keeps a restored backup's asset ids
  /// (Android's are small integers that repeat on another phone) from
  /// vouching for a new photo. [around] holds each day's meals for one
  /// audit.
  Future<int?> _mealOfAsset(String assetId, DateTime? capturedAt,
      Map<String, Future<List<Meal>>> around) async {
    if (assetId.isEmpty || capturedAt == null) return null;
    final c = capturedAt;
    final meals = await around.putIfAbsent(
        isoDate(c),
        () => _dao.mealsBetween(isoDate(DateTime(c.year, c.month, c.day - 1)),
            isoDate(DateTime(c.year, c.month, c.day + 1))));
    int? id;
    for (final m in meals) {
      if (m.fileId == assetId && (id == null || m.id < id)) id = m.id;
    }
    return id;
  }

  /// The meal the photo already is in another file: a JPEG copy of it that
  /// was shared, say (same_photo.dart). The scan settles such a photo as
  /// that meal's; listed as never scanned while Watch Camera Roll is off,
  /// Log all logged the meal twice.
  Future<int?> _mealOfSamePhoto(String assetId, String name, Uint8List bytes,
          DateTime? capturedAt) async =>
      capturedAt == null
          ? null
          : _samePhoto.mealOf(
              IntakePhoto(bytes, assetId, name,
                  capture: captureMetaFor(bytes, name)),
              capturedAt);

  /// When [item] was taken, as intake dates it (spec §6.3).
  DateTime? _capturedAt(CoverageItem item) => deriveCapturedAt(
        fileName: item.fileName,
        assetCreateDate: item.createDate,
        now: _clock(),
        maxAgeDays: 45,
      );

  /// Re-fetch one audited photo as an [IntakePhoto] for processing —
  /// DIRECTLY by asset id (a windowed re-query capped at 2000 newest could
  /// miss the target in a large library). [deliberate] true: the user
  /// explicitly asked to log/retry it — the reservation may reclaim failed
  /// rows (spec §2.3 deliberate re-send).
  Future<IntakePhoto?> loadForProcessing(CoverageItem item,
      {bool deliberate = true}) async {
    final bytes = await _library.originBytesByAssetId(item.assetId);
    if (bytes == null || bytes.isEmpty || bytes.length > maxPhotoBytes) {
      return null; // vanished, unreadable, or refused by the §8 cap
    }
    return IntakePhoto(bytes, item.assetId, item.fileName,
        capturedAt: _capturedAt(item),
        deliberate: deliberate,
        // How it was taken (design G2a), as the scan would have read it.
        capture: captureMetaFor(bytes, item.fileName,
            createDate: item.createDate));
  }
}
