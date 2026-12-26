/// ONE in-memory MealsDao for the whole suite.
///
/// Before this existed the 18-method contract was hand-faked three times
/// (for the ui, the nl and the report tests, 368 lines), and two of the last
/// four feature commits had to edit all three in lockstep. Adding a contract
/// method is now a one-file change.
///
/// Deliberate shape, from the design-review judging:
///   * NO `seed` here. The ui suite's `void seed(Meal)` and the nl suite's
///     `int seed(String, num, {...})` have incompatible signatures, so a
///     base declaration would make one of them an illegal override.
///   * [nextId] is public: subclasses allocate ids from the SAME counter, or
///     a subclass-local one would collide with ids handed out here.
///   * Every recorder lives here even if only one suite reads it — recorders
///     are inert, and centralizing them is what lets the subclasses shrink.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show finiteAnalysis;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_search.dart' show MealName;
import 'package:calorie_tracker/core/near_copy.dart';
import 'package:calorie_tracker/data/meals_logic.dart';

export 'meal_writes.dart';

class BaseFakeDao implements MealsDao, NearCopyStore, ActivityLog {
  final List<Meal> meals = [];
  final Map<String, IngestionStatus> ledger = {};

  /// The ownership stamp of each 'processing' row (the real DAO's
  /// last_seen_at): handed out by [reservePhotoHash], cleared by any other
  /// write to that hash, so a stale owner's settling write throws
  /// [ReservationLost] exactly like the SQLite one.
  final Map<String, String> stamps = {};
  int _stampSeq = 0;

  void _requireHeld(String hash, String? ownerStamp) {
    if (ownerStamp == null || hash.isEmpty) return;
    if (ledger[hash] != IngestionStatus.processing ||
        stamps[hash] != ownerStamp) {
      throw const ReservationLost();
    }
  }

  String _stamp(String hash) => stamps[hash] = 'fake-stamp-${++_stampSeq}';
  final Map<int, Uint8List> thumbs = {};

  /// Rows inserted via [saveMeal] only — lets a test tell an INSERT from an
  /// in-place edit (an editor save must never do both).
  final List<Meal> saved = [];

  /// Alias for suites that named the same list `savedMeals`.
  List<Meal> get savedMeals => saved;

  /// Editor saves, in order: (id, analysis, date, time).
  final List<(int, Map<String, dynamic>?, String?, String?)> fieldUpdates = [];

  /// NL-style recorders.
  final List<(int, Map<String, dynamic>)> updates = [];
  final List<int> deletedIds = [];
  final List<(String, double)> savedWeights = [];
  final Map<String, WeightEntry> weightsByDate = {};
  final Map<String, BodyMeasurements> measurementsByDate = {};
  final List<Map<String, dynamic>> savedActivities = [];

  /// Knobs.
  bool duplicatePhoto = false;
  bool throwOnUpdate = false;
  int? lastRecentDays;

  /// Public so subclasses' own seed() helpers share the id sequence.
  int nextId = 1;

  Meal byId(int id) => meals.firstWhere((m) => m.id == id);

  /// Insert [meal] with a fresh id (or keep a non-zero one), returning it.
  int put(Meal meal) {
    final id = meal.id == 0 ? nextId++ : meal.id;
    meals.add(Meal(
      id: id,
      date: meal.date,
      time: meal.time,
      timestamp: meal.timestamp,
      source: meal.source,
      imageHash: meal.imageHash,
      fileId: meal.fileId,
      analysis: meal.analysis,
      corrected: meal.corrected,
    ));
    return id;
  }

  @override
  Future<int> saveMeal(Meal meal,
          {IngestionStatus? markStatus, String? ownerStamp}) =>
      saveMealWithOutcome(meal, markStatus: markStatus, ownerStamp: ownerStamp)
          .then((r) => r.id);

  @override
  Future<MealSaveResult> saveMealWithOutcome(Meal meal,
      {IngestionStatus? markStatus, String? ownerStamp}) async {
    _requireHeld(meal.imageHash, ownerStamp);
    // Mirrors the real DAO's save-time meals-table backstop (2026-10-07):
    // a 'saved' mark for a hash that already has a meal returns that meal
    // instead of inserting a second one.
    if (markStatus == IngestionStatus.saved && meal.imageHash.isNotEmpty) {
      final existing = meals.where((m) => m.imageHash == meal.imageHash);
      if (existing.isNotEmpty) {
        ledger[meal.imageHash] = IngestionStatus.saved;
        stamps.remove(meal.imageHash);
        return (id: existing.first.id, inserted: false);
      }
    }
    saved.add(meal);
    final id = put(Meal(
      id: 0,
      date: meal.date,
      time: meal.time,
      timestamp: meal.timestamp,
      source: meal.source,
      imageHash: meal.imageHash,
      fileId: meal.fileId,
      analysis: meal.analysis,
      corrected: meal.corrected,
    ));
    if (markStatus != null && meal.imageHash.isNotEmpty) {
      ledger[meal.imageHash] = markStatus;
      stamps.remove(meal.imageHash);
    }
    return (id: id, inserted: true);
  }

  @override
  Future<List<int>> saveMeals(List<Meal> meals) async {
    saved.addAll(meals);
    return [for (final meal in meals) put(meal)];
  }

  void _patch(int mealId,
      {Map<String, dynamic>? analysis,
      String? date,
      String? time,
      bool correct = true}) {
    final i = meals.indexWhere((m) => m.id == mealId);
    if (i < 0) return;
    final m = meals[i];
    meals[i] = Meal(
      id: m.id,
      date: date ?? m.date,
      time: time ?? m.time,
      timestamp: m.timestamp, // ingestion time is never moved (spec §2.2)
      source: m.source,
      imageHash: m.imageHash,
      fileId: m.fileId,
      analysis: analysis ?? m.analysis,
      // Any correction write sets corrected=1 (spec §2.4); the assist's
      // write never does (MealsDao.applyAssist).
      corrected: correct || m.corrected,
    );
  }

  // ------------------------------------------- compare-and-set (R6a)

  /// The analysis column's text for [m]: what the SQLite DAO would hand
  /// back as [MealSnapshot.rawAnalysis]. Any write that changes the
  /// analysis changes it.
  String rawOf(Meal m) => jsonEncode(finiteAnalysis(m.analysis));

  /// Test hook: awaited by every compare-and-set write BEFORE it compares,
  /// with the meal id — a test changes the meal here to play the writer
  /// that got in between the caller's read and its write. Writes the hook
  /// itself makes do not call it again.
  Future<void> Function(int mealId)? beforeCompareAndSet;
  bool _inCompareHook = false;

  /// Compare-and-set writes refused because the meal changed (or is gone).
  int compareMisses = 0;

  /// [applyAssist] writes that landed, in order.
  final List<(int, Map<String, dynamic>)> assistWrites = [];

  /// Every [mealSnapshot] read, by meal id.
  final List<int> snapshotReads = [];

  Future<bool> _unchanged(int mealId, String expectedRaw,
      {bool uncorrected = false}) async {
    final hook = beforeCompareAndSet;
    if (hook != null && !_inCompareHook) {
      _inCompareHook = true;
      try {
        await hook(mealId);
      } finally {
        _inCompareHook = false;
      }
    }
    final m = meals.where((m) => m.id == mealId).firstOrNull;
    final ok = m != null &&
        rawOf(m) == expectedRaw &&
        (!uncorrected || !m.corrected);
    if (!ok) compareMisses++;
    return ok;
  }

  @override
  Future<MealSnapshot?> mealSnapshot(int mealId) async {
    snapshotReads.add(mealId);
    final m = meals.where((m) => m.id == mealId).firstOrNull;
    if (m == null) return null;
    return (meal: m, rawAnalysis: rawOf(m), corrected: m.corrected);
  }

  @override
  Future<bool> applyAssist(int mealId,
      {required String expectedRaw,
      required Map<String, dynamic> analysis}) async {
    if (!await _unchanged(mealId, expectedRaw, uncorrected: true)) {
      return false;
    }
    assistWrites.add((mealId, analysis));
    _patch(mealId, analysis: analysis, correct: false);
    return true;
  }

  @override
  Future<bool> updateMealAnalysisIfUnchanged(int mealId,
      {required String expectedRaw,
      required Map<String, dynamic> analysis}) async {
    if (throwOnUpdate) throw StateError('boom');
    if (!await _unchanged(mealId, expectedRaw)) return false;
    updates.add((mealId, analysis));
    _patch(mealId, analysis: analysis);
    return true;
  }

  @override
  Future<bool> updateMealFieldsIfUnchanged(int mealId,
      {required String expectedRaw,
      Map<String, dynamic>? analysis,
      String? date,
      String? time}) async {
    if (throwOnUpdate) throw StateError('boom');
    if (!await _unchanged(mealId, expectedRaw)) return false;
    // The editor suites read fieldUpdates.
    fieldUpdates.add((mealId, analysis, date, time));
    if (analysis != null) updates.add((mealId, analysis));
    _patch(mealId, analysis: analysis, date: date, time: time);
    return true;
  }

  @override
  Future<void> deleteMeal(int mealId) async {
    deletedIds.add(mealId);
    meals.removeWhere((m) => m.id == mealId);
    thumbs.remove(mealId);
  }

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) async =>
      meals
          .where((m) =>
              m.date.compareTo(startDate) >= 0 &&
              m.date.compareTo(endDate) <= 0)
          .toList();

  /// Through [mealsBetween], read once: a suite's override of it (a window
  /// noted, a read held back or failed) holds here too.
  @override
  Future<List<DayIntake>> dayIntakes({String? from, String? to}) async {
    final days = <String, DayIntake>{};
    for (final m in await mealsBetween(from ?? '', to ?? '\uFFFF')) {
      addToDayIntakes(days, m.date, m.analysis, time: m.time);
    }
    return days.values.toList()..sort((a, b) => a.date.compareTo(b.date));
  }

  /// Through [mealsBetween] as well, for the same reason.
  @override
  Future<List<MealName>> mealNames() async => [
        for (final m in await mealsBetween('', '\uFFFF'))
          ?mealNameOf(m.id, m.date, m.time, m.analysis),
      ]..sort(MealName.newestFirst);

  @override
  Future<List<Meal>> recentMeals({int days = 7}) async {
    lastRecentDays = days;
    return List.of(meals);
  }

  @override
  Future<bool> isDuplicatePhoto(String imageHash) async => duplicatePhoto;

  /// Decides by hash alone: the asset rule (an edited copy of a logged
  /// photo) is the SQLite DAO's, tested against it.
  @override
  Future<PhotoReservationResult> reservePhotoHash(String imageHash,
      {required String source,
      bool reclaimDeliberate = false,
      bool separateMeal = false,
      String assetId = '',
      DateTime? capturedAt}) async {
    if (imageHash.isEmpty) {
      return (kind: PhotoReservation.reserved, stamp: null);
    }
    final existing = ledger[imageHash];
    if (existing == null) {
      ledger[imageHash] = IngestionStatus.processing;
      return (kind: PhotoReservation.reserved, stamp: _stamp(imageHash));
    }
    // No last_seen_at here, so every 'processing' row reads as FRESH —
    // another run's live reservation (the real DAO reclaims after 30 min).
    if (existing == IngestionStatus.processing) {
      return (kind: PhotoReservation.inFlight, stamp: null);
    }
    if (reclaimDeliberate &&
        const {
          IngestionStatus.failed,
          IngestionStatus.skipped,
          IngestionStatus.deleted
        }.contains(existing)) {
      ledger[imageHash] = IngestionStatus.processing;
      return (kind: PhotoReservation.reserved, stamp: _stamp(imageHash));
    }
    return (kind: PhotoReservation.claimed, stamp: null);
  }

  @override
  Future<void> markPhotoHash(String imageHash, IngestionStatus status,
      {int? mealId, String? ownerStamp}) async {
    _requireHeld(imageHash, ownerStamp);
    ledger[imageHash] = status;
    stamps.remove(imageHash);
  }

  @override
  Future<void> releasePhotoHash(String imageHash, {String? ownerStamp}) async {
    _requireHeld(imageHash, ownerStamp);
    if (ledger[imageHash] == IngestionStatus.processing) {
      ledger.remove(imageHash);
      stamps.remove(imageHash);
    }
  }

  @override
  Future<bool> applyLeftoverVerdict(
      String imageHash, int mealId, Map<String, dynamic> analysis,
      {String? ownerStamp, String? expectedRaw}) async {
    // All-or-nothing like the SQLite transaction: the stamp, then the
    // meal's text, then the update, and only then the tombstone.
    _requireHeld(imageHash, ownerStamp);
    if (expectedRaw != null && !await _unchanged(mealId, expectedRaw)) {
      return false;
    }
    if (throwOnUpdate) throw StateError('boom');
    updates.add((mealId, analysis));
    _patch(mealId, analysis: analysis);
    if (imageHash.isNotEmpty) {
      ledger[imageHash] = IngestionStatus.skipped;
      stamps.remove(imageHash);
    }
    return true;
  }

  @override
  Future<void> reclaimStaleProcessing() async {}

  @override
  Future<int> reofferUnsavedVerdicts({required String source}) async {
    // The fake ledger has no source column: rows named '<source>:…' belong
    // to that source, unprefixed rows match any.
    final before = ledger.length;
    ledger.removeWhere((h, s) =>
        (s == IngestionStatus.skipped || s == IngestionStatus.failed) &&
        (!h.contains(':') || h.startsWith('$source:')));
    return before - ledger.length;
  }

  @override
  Future<({IngestionStatus status, int? mealId})?> photoStatus(
      String imageHash) async {
    final st = ledger[imageHash];
    if (st == null) return null;
    final match = meals.where((m) => m.imageHash == imageHash).toList();
    return (status: st, mealId: match.isEmpty ? null : match.first.id);
  }

  // ------------------------------------------ near-copies (NearCopyStore)

  /// near_copy_photos, by md5: what the SQLite DAO keeps per row.
  final Map<
      String,
      ({
        String assetId,
        DateTime takenAt,
        DateTime claimedAt,
        String? copyOf,
      })> nearRows = {};

  /// The meal [hash]'s ledger row names, read as the SQLite DAO reads it.
  int? _savedMealOf(String? hash) => hash != null &&
          ledger[hash] == IngestionStatus.saved
      ? meals.where((m) => m.imageHash == hash).firstOrNull?.id
      : null;

  /// A row that is a live near-copy: it names its original, and its own
  /// ledger row still says 'skipped'.
  bool _liveCopy(String hash) =>
      nearRows[hash]?.copyOf != null &&
      ledger[hash] == IngestionStatus.skipped;

  /// The clock the near-copy rows are claimed and aged by.
  DateTime Function() nearClock = DateTime.now;

  /// Every claim, in order.
  final List<NearCopyClaim> nearClaims = [];

  List<NearCopyNeighbour> _neighbours(String hash, DateTime takenAt) {
    final now = nearClock();
    final out = <NearCopyNeighbour>[];
    nearRows.forEach((h, r) {
      if (h == hash) return;
      if (r.takenAt.difference(takenAt).abs() > nearCopyWindow) return;
      // A live near-copy stands for its original: that photo's ledger row
      // and claim, as the SQLite DAO reads them.
      final live = _liveCopy(h);
      final standsFor = live ? r.copyOf! : h;
      final status = ledger[standsFor];
      out.add(NearCopyNeighbour(
          imageHash: h,
          assetId: r.assetId,
          takenAt: r.takenAt,
          claimedAt: r.claimedAt,
          // No last_seen_at here: a 'processing' row is always fresh.
          state: nearCopyStateOf(
              ledger: status,
              ledgerSeenAt: status == IngestionStatus.processing ? now : null,
              claimedAt: nearRows[standsFor]?.claimedAt ?? r.claimedAt,
              now: now,
              processingStaleAge: appProcessingStaleAge),
          copyOf: live ? r.copyOf : null,
          mealId: _savedMealOf(standsFor)));
    });
    out.sort((a, b) => a.takenAt
        .difference(takenAt)
        .abs()
        .compareTo(b.takenAt.difference(takenAt).abs()));
    return out;
  }

  @override
  Future<List<NearCopyNeighbour>> nearCopyNeighbours(
          String imageHash, DateTime takenAt) async =>
      _neighbours(imageHash, takenAt);

  @override
  Future<NearCopyDecision> claimNearCopy(NearCopyClaim claim) async {
    nearClaims.add(claim);
    final hash = claim.imageHash;
    _requireHeld(hash, claim.ownerStamp);
    final decision = claim.deliberate
        ? nearCopySend
        : decideNearCopy(
            hash, _neighbours(hash, claim.takenAt), claim.looksNear);
    if (decision.action == NearCopyAction.wait) return decision;
    final copy = decision.action == NearCopyAction.copy;
    // As the store: an automatic photo tried before keeps its first time.
    final tried = claim.deliberate || copy ? null : nearRows[hash];
    nearRows[hash] = (
      assetId: claim.assetId,
      takenAt: claim.takenAt,
      claimedAt: tried != null && tried.copyOf == null
          ? tried.claimedAt
          : nearClock(),
      copyOf: copy ? decision.of : null,
    );
    if (copy) {
      ledger[hash] = IngestionStatus.skipped;
      stamps.remove(hash);
    }
    return decision;
  }

  @override
  Future<List<NearCopyPhoto>> nearCopiesOfMeal(int mealId) async {
    final byAsset = <String, NearCopyPhoto>{};
    final gone = <String>{};
    nearRows.forEach((hash, r) {
      if (!_liveCopy(hash)) {
        gone.add(r.assetId);
      } else if (_savedMealOf(r.copyOf) == mealId) {
        final had = byAsset[r.assetId];
        if (had == null || r.takenAt.isBefore(had.takenAt)) {
          byAsset[r.assetId] = NearCopyPhoto(
              imageHash: hash, assetId: r.assetId, takenAt: r.takenAt);
        }
      }
    });
    return [
      for (final e in byAsset.entries)
        if (!gone.contains(e.key)) e.value,
    ]..sort((a, b) => a.takenAt.compareTo(b.takenAt));
  }

  @override
  Future<String?> nearCopyOriginalOf(String imageHash) async =>
      _liveCopy(imageHash) ? nearRows[imageHash]!.copyOf : null;

  @override
  Future<Set<String>> settledAssetIds(List<String> assetIds) async => {
        for (final MapEntry(key: hash, value: row) in nearRows.entries)
          if (assetIds.contains(row.assetId) &&
              ledger[hash] != null &&
              ledger[hash] != IngestionStatus.processing)
            row.assetId,
      };

  /// Every call's ids, in order (the late-import pass's pre-filter).
  final List<List<String>> loggedAssetIdsCalls = [];

  @override
  Future<Set<String>> loggedAssetIds(List<String> assetIds) async {
    loggedAssetIdsCalls.add(List.of(assetIds));
    final wanted = assetIds.where((id) => id.isNotEmpty).toSet();
    return {
      for (final m in meals)
        if (wanted.contains(m.fileId)) m.fileId,
    };
  }

  final List<(String, String, String)> shutterKeyCalls = [];

  /// Throws when set: a store that cannot answer the duplicate-capture
  /// lookup (the guard must fail open).
  Object? shutterKeyError;

  @override
  Future<List<int>> mealIdsWithShutterKey(
      String key, String fromDate, String toDate) async {
    shutterKeyCalls.add((key, fromDate, toDate));
    final error = shutterKeyError;
    if (error != null) throw error;
    return [
      for (final m in meals)
        if (m.date.compareTo(fromDate) >= 0 &&
            m.date.compareTo(toDate) <= 0 &&
            analysisHasShutterKey(m.analysis, key))
          m.id,
    ]..sort();
  }

  @override
  Future<void> saveMealThumb(int mealId, Uint8List jpeg) async =>
      thumbs[mealId] = jpeg;

  @override
  Future<Uint8List?> mealThumb(int mealId) async => thumbs[mealId];

  @override
  Future<void> saveBodyWeight(String date, double kg,
      {String source = 'nl'}) async {
    savedWeights.add((date, kg));
    weightsByDate[date] = WeightEntry(date, kg, source: source);
  }

  @override
  Future<List<WeightEntry>> listBodyWeights(
      String startDate, String endDate) async {
    final out = weightsByDate.values
        .where((w) =>
            w.date.compareTo(startDate) >= 0 && w.date.compareTo(endDate) <= 0)
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    return out;
  }

  @override
  Future<void> deleteBodyWeight(String date) async {
    weightsByDate.remove(date);
  }

  @override
  Future<void> saveBodyMeasurements(String date,
      {double? waistCm, double? chestCm, double? hipCm}) async {
    if (waistCm == null && chestCm == null && hipCm == null) {
      measurementsByDate.remove(date);
      return;
    }
    measurementsByDate[date] = BodyMeasurements(date,
        waistCm: waistCm, chestCm: chestCm, hipCm: hipCm);
  }

  @override
  Future<List<BodyMeasurements>> listBodyMeasurements(
      String startDate, String endDate) async {
    final out = measurementsByDate.values
        .where((m) =>
            m.date.compareTo(startDate) >= 0 && m.date.compareTo(endDate) <= 0)
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    return out;
  }

  @override
  Future<void> deleteBodyMeasurements(String date) async {
    measurementsByDate.remove(date);
  }

  @override
  Future<void> saveActivity(String date,
      {num? activeCalories, int? steps, double? distanceKm}) async {
    savedActivities.add({
      'date': date,
      'active_calories': activeCalories,
      'steps': steps,
      'distance_km': distanceKm,
    });
  }

  /// An activity's id is its place in [savedActivities]; a deleted one
  /// leaves its place empty.
  @override
  Future<List<LoggedActivity>> activitiesOn(String date) async => [
        for (final (id, a) in savedActivities.indexed)
          if (a['date'] == date)
            LoggedActivity(id,
                kcal: (a['active_calories'] as num?)?.toDouble(),
                steps: a['steps'] as int?,
                km: a['distance_km'] as double?),
      ];

  @override
  Future<void> deleteActivity(int id) async => savedActivities[id] = const {};

  /// The REAL envelope shape (meals_logic.buildExportEnvelope) — a flat map
  /// here once made the report reader's top-level lookup look correct while
  /// production returned nothing.
  @override
  Future<String> exportJson() async => jsonEncode({
        'format': 'calorie_tracker_export',
        'version': 1,
        'exported_at': '2026-07-17T20:00:00.000',
        'tables': const {'meals': <Object>[]},
      });

  /// Validates like production (a wrong file must throw here too) and
  /// records the payload; row merging is the real DAO's job, pinned by the
  /// conformance suite against real SQLite.
  final List<String> imported = [];

  @override
  Future<ImportSummary> importJson(String json) async {
    final parsed = parseExportEnvelope(json);
    imported.add(json);
    return ImportSummary(
      {
        for (final e in parsed.tables.entries)
          if (e.key != 'meal_thumbs') e.key: e.value.length,
      },
      const {},
      exportedAt: parsed.exportedAt,
      thumbsAdded: parsed.tables['meal_thumbs']?.length ?? 0,
    );
  }

  @override
  Future<int> mealsLoggedByUser() async =>
      meals.where((m) => m.source != MealSource.appWatch).length;

  // iCloud Backup (1.7.0): enough for the screens and the coordinator's
  // fakes; the SQL is pinned by backup_dao_test.dart against real SQLite.
  @override
  Future<BackupCounts> backupCounts() async => BackupCounts(
        meals: meals.length,
        bodyWeight: savedWeights.length,
        thumbs: thumbs.length,
        firstDate: meals.isEmpty ? null : meals.map((m) => m.date).reduce(
            (a, b) => a.compareTo(b) <= 0 ? a : b),
        lastDate: meals.isEmpty ? null : meals.map((m) => m.date).reduce(
            (a, b) => a.compareTo(b) >= 0 ? a : b),
        recordsChange: meals.length + savedWeights.length + deletedIds.length,
        thumbsChange: thumbs.length,
      );

  @override
  Future<Map<String, List<Map<String, Object?>>>> backupRecordTables() async =>
      {
        'meals': [
          for (final m in meals)
            {
              'id': m.id,
              'chat_id': m.chatId,
              'date': m.date,
              'time': m.time,
              'timestamp': m.timestamp,
              'source': m.source,
              'image_hash': m.imageHash,
              'analysis': jsonEncode(m.analysis),
              'corrected': m.corrected ? 1 : 0,
            },
        ],
      };

  @override
  Future<Map<String, ThumbMonthPrint>> thumbMonthPrints() async => const {};

  @override
  Future<List<BackupThumb>> thumbsForMonth(String month) async => const [];
}
