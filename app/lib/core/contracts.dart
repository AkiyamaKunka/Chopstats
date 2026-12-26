/// Layer contracts: the seams the feature modules implement and consume.
///
/// These interfaces are the ONLY coupling between data/, services/, and ui/ —
/// each module depends on this file, never on another module's internals.
/// Semantics for every method are specified in docs/APP_PORT_SPEC.md; the
/// section references below are load-bearing.
library;

import 'dart:async' show Zone, runZoned;
import 'dart:typed_data';

import 'meal_correction.dart' show MealCorrectionInput, MealCorrectionReply;
import 'meal_search.dart' show MealName;

/// The `source` column's vocabulary. These strings are WIRE VALUES: they
/// are persisted in `meals.source` / `photo_ingestions.source`, exported by
/// exportJson, and MATCHED IN SQL — the reclaim sweep releases only
/// [appWatch] rows (spec §9). A literal typo in any one call site silently
/// changes intake policy rather than failing loudly, which is why they live
/// here instead of being spelled out at each use.
abstract final class MealSource {
  /// Deliberate photo add: in-app picker or the share sheet. Reclaims
  /// failed/skipped/deleted ledger rows (spec §2.3 deliberate re-send).
  static const String appPhoto = 'app_photo';

  /// Automated camera-roll intake (watcher, background job, catch-up scans).
  /// The strict reservation path — never reclaims.
  static const String appWatch = 'app_watch';

  /// A meal parsed from a TEXT description — the describe-a-meal screen and
  /// the NL new_meal intent. Server parity: telegram_bot uses this string
  /// for the same case (spec §4.6).
  static const String manualText = 'manual_text';

  /// Numbers typed by hand in the meal editor, no description parsed and no
  /// photo involved. Distinct from [manualText] on purpose: it records that
  /// NO model produced these values.
  static const String appManual = 'app_manual';

  /// Hand-entered numbers for a photo the model REFUSED (the coverage
  /// screen's "log it yourself" path): a photo exists and its md5 is
  /// ledgered, but every number came from the user.
  static const String appManualPhoto = 'app_manual_photo';

  /// Logged again from My usual foods: numbers copied on the phone from
  /// earlier meals (your own where you set them). No model, no photo, no
  /// ledger row.
  static const String appRepeat = 'app_repeat';
}

/// A logged meal row (spec §2: meals table).
class Meal {
  final int id;
  final int chatId; // fixed 1 on-device; kept for schema parity/export
  final String date; // user-local YYYY-MM-DD
  final String time; // user-local hh:mm AM/PM (server format parity)
  final String timestamp; // device clock ISO-8601
  final String source; // one of MealSource.* (plus imported/legacy values)
  final String imageHash; // md5 of ORIGINAL bytes, '' for text meals
  final String fileId; // local photo asset id / path hint, '' for text
  final Map<String, dynamic> analysis; // non-dict stored JSON coerced to {}
  final bool corrected;

  const Meal({
    required this.id,
    this.chatId = 1,
    required this.date,
    required this.time,
    required this.timestamp,
    required this.source,
    this.imageHash = '',
    this.fileId = '',
    required this.analysis,
    this.corrected = false,
  });
}

/// Photo-ingestion ledger statuses (spec §2/§6). The dedup contract:
/// one row per md5(original bytes); 'saved'/'processing' block re-ingestion,
/// 'failed'/'skipped'/'deleted' are reclaimable by a DELIBERATE user re-add
/// but not by the automatic watcher.
enum IngestionStatus { processing, saved, skipped, failed, deleted }

/// Answer to [MealsDao.reservePhotoHash].
///
/// Two refusals, told apart on purpose (2026-10-07): a row another run is
/// STILL WORKING ON is not a verdict. iOS can expire the ~30 s background
/// grant mid-analysis, which leaves that run's 'processing' row behind
/// until a cold launch sweeps it or it goes stale (appProcessingStaleAge,
/// 30 min); until then both
/// automated paths read the refusal as "already logged", marched the
/// watermark / seen-set past the photo, and never offered it again.
enum PhotoReservation {
  /// The hash is ours: analyze, then end the row saved/skipped/failed —
  /// or release it (spec §6 ledger rule).
  reserved,

  /// Claimed for good: a saved meal, or a verdict this caller's policy may
  /// not reclaim. Terminal — coverage may pass over the photo.
  claimed,

  /// A FRESH 'processing' row belongs to another run (the foreground app,
  /// a background isolate, or one iOS cut off mid-analysis). Not terminal:
  /// the photo must be offered again once that row is saved or released.
  inFlight,
}

/// [MealsDao.reservePhotoHash]'s answer. On [PhotoReservation.reserved]
/// with a non-empty hash, [stamp] is the exact last_seen_at the DAO wrote:
/// the run's proof that the 'processing' row is still ITS row. A row goes
/// stale after appProcessingStaleAge and another run may reclaim it, but a
/// run is not dead just because its process was SUSPENDED (iOS
/// backgrounding, Android's freezer) — it wakes up later still holding a
/// verdict (2026-10-12). Every write that settles the reservation passes
/// the stamp back; null (empty hash, or a refusal) means "nothing held".
typedef PhotoReservationResult = ({PhotoReservation kind, String? stamp});

/// Thrown by a settling write ([MealsDao.saveMeal], [MealsDao.markPhotoHash],
/// [MealsDao.releasePhotoHash]) given a reservation stamp when the row no
/// longer is 'processing' with that stamp: another run reclaimed it, the
/// user logged the photo by hand, or the launch sweep released it. Nothing
/// was written; the caller drops its verdict without a word.
class ReservationLost implements Exception {
  const ReservationLost();
  @override
  String toString() => 'ReservationLost';
}

/// What [MealsDao.saveMealWithOutcome] did: [inserted] is false when the
/// meals-table backstop found a meal for the same photo hash and returned
/// ITS [id] — nothing from this save was written to the meals table.
typedef MealSaveResult = ({int id, bool inserted});

/// One meal row exactly as stored, for a compare-and-set writer (design
/// R6a, "Write safety"): [meal] decoded as every reader sees it, and
/// [rawAnalysis] — the analysis column's TEXT, byte for byte. A writer
/// hands [rawAnalysis] back as `expectedRaw`, and the write lands only
/// while the column still holds exactly that text: whatever changed the
/// meal in between (an editor save, a leftover deduction, a chat fix, a
/// restaurant lookup) wins, and the stale writer is told so. The raw text,
/// never a re-encoding of [meal]: a row an import or the server wrote with
/// other spacing or key order would never compare equal to Dart's
/// jsonEncode, and its writers would fail forever.
typedef MealSnapshot = ({Meal meal, String rawAnalysis, bool corrected});

/// One day's food meals added up ([MealsDao.dayIntakes]). Each meal's numbers
/// are coerced and count from zero up, as everywhere else in the app.
final class DayIntake {
  const DayIntake({
    required this.date,
    this.kcal = 0,
    this.proteinG = 0,
    this.carbsG = 0,
    this.fatG = 0,
    this.kcalWithMacros = 0,
    this.named = const [],
  });

  /// As stored: an import can leave text here that is not a date.
  final String date;
  final num kcal;
  final num proteinG;
  final num carbsG;
  final num fatG;

  /// The part of [kcal] from meals stored with any protein, carbs or fat. A
  /// meal typed in with calories only has none, and a day full of those
  /// would read as a day without protein.
  final num kcalWithMacros;

  /// Those of its meals that have a name, in the order they were eaten in;
  /// [minute] is the meal's clock.
  final List<({int minute, String name})> named;

  /// What was eaten, for a list of days.
  List<String> get names => [for (final meal in named) meal.name];
}

/// Persistence seam (spec §2, §5 read shapes).
abstract class MealsDao {
  /// [ownerStamp]: the [PhotoReservationResult.stamp] this save settles —
  /// checked in the same transaction, [ReservationLost] when it no longer
  /// holds. Null = an unconditional save (the editor's deliberate log).
  Future<int> saveMeal(Meal meal,
      {IngestionStatus? markStatus, String? ownerStamp});

  /// [saveMeal] that also says whether the row was inserted or an existing
  /// meal for the same photo was returned. The editor's photo save needs
  /// the difference: the user's typed numbers must not vanish silently.
  Future<MealSaveResult> saveMealWithOutcome(Meal meal,
      {IngestionStatus? markStatus, String? ownerStamp});

  /// Logs [meals], which belong together (one description can be several),
  /// in one transaction: all of them or, when it throws, none. Their ids, in
  /// the same order. For meals without a photo: no photo ledger is read or
  /// written.
  Future<List<int>> saveMeals(List<Meal> meals);

  /// The meal [mealId] as stored ([MealSnapshot]), or null when no such
  /// meal exists. Read-only.
  Future<MealSnapshot?> mealSnapshot(int mealId);

  /// The restaurant assist's write (design R6a/R6b): [analysis] lands only
  /// while the meal is still uncorrected (corrected=0) and its analysis
  /// column still holds exactly [expectedRaw] — one conditional UPDATE, so
  /// nothing can slip between the check and the write. NEVER sets
  /// corrected: published numbers are not the user's own edit, and an
  /// Undo goes through here too. False — nothing written — when the meal
  /// is gone, was corrected, or changed since [expectedRaw] was read.
  Future<bool> applyAssist(int mealId,
      {required String expectedRaw, required Map<String, dynamic> analysis});

  /// A correction, as a compare-and-set: sets corrected=1 and writes
  /// [analysis] only while the analysis column still holds exactly
  /// [expectedRaw]. False — nothing written — when the meal is gone or
  /// changed since.
  Future<bool> updateMealAnalysisIfUnchanged(int mealId,
      {required String expectedRaw, required Map<String, dynamic> analysis});

  /// The editor's save (spec §9), a compare-and-set against [expectedRaw]
  /// too: sets corrected=1, rewrites the analysis and can move the meal's
  /// local date/time — a mis-dated meal must be fixable in place rather
  /// than by delete + re-add (which would burn the photo's ledger row to
  /// 'deleted' and lose the original intake provenance). False — nothing
  /// written — when the meal is gone or its analysis changed since the
  /// editor loaded it.
  Future<bool> updateMealFieldsIfUnchanged(int mealId,
      {required String expectedRaw,
      Map<String, dynamic>? analysis,
      String? date,
      String? time});
  Future<void> deleteMeal(int mealId); // tombstones the ledger row (spec §2)
  Future<List<Meal>> mealsBetween(String startDate, String endDate);

  /// The food meals of each day from [from] to [to] (both included, null: no
  /// bound), added up, oldest day first. A day without any is not in the
  /// list. For the screens that show many days at once: it never builds a
  /// [Meal], and a long log is read in pages.
  Future<List<DayIntake>> dayIntakes({String? from, String? to});

  /// Every food meal's names, newest first (by day, then by the meal's
  /// clock): what Search looks through (core/meal_search.dart). Read in pages
  /// and without a [Meal] built, as [dayIntakes]; nothing is searched in SQL,
  /// where a stored analysis is one text: its keys would match too, and the
  /// server exports Chinese as \u escapes.
  Future<List<MealName>> mealNames();
  Future<List<Meal>> recentMeals({int days = 7}); // food-only, oldest-first
  Future<bool> isDuplicatePhoto(String imageHash); // 5-min same-hash window
  /// Reserve the hash before analysis (see [PhotoReservation]). Set
  /// [reclaimDeliberate] on user-initiated adds (reclaims failed/skipped/
  /// deleted rows, the "deliberate re-send" rule).
  ///
  /// [assetId] and [capturedAt], automatic intake only: the photo's library
  /// asset and when it was taken. A photo edited in Photos after its meal
  /// was logged reads back as new bytes, so a new hash. When no meal and no
  /// settled ledger row knows [imageHash] but a meal dated within a day of
  /// [capturedAt] already names [assetId] as its photo (meals.file_id), the
  /// hash is ledgered 'saved' for THAT meal and the answer is
  /// [PhotoReservation.claimed]. The day bound keeps a restored backup's
  /// asset ids (Android's are small integers) from claiming a new photo.
  ///
  /// [separateMeal], with [reclaimDeliberate]: the user asked for a meal of
  /// this photo's own ([IntakePhoto.separateMeal]). A 'saved' row that names
  /// the meal of another file (an edited copy as above, or same_photo.dart)
  /// is reclaimed too. A photo that has its own meal never is.
  Future<PhotoReservationResult> reservePhotoHash(String imageHash,
      {required String source,
      bool reclaimDeliberate = false,
      bool separateMeal = false,
      String assetId = '',
      DateTime? capturedAt});

  /// With [ownerStamp], only a 'processing' row carrying that stamp is
  /// settled, else [ReservationLost] (see [PhotoReservationResult]). A
  /// 'skipped' or 'failed' verdict settled so for a photo that has a meal
  /// here by then (an import landed it mid-analysis) is written as 'saved'
  /// naming that meal: the meal outranks the verdict, as at the import. A
  /// 'saved' one whose meal [mealId] is gone by then is written as 'deleted'.
  Future<void> markPhotoHash(String imageHash, IngestionStatus status,
      {int? mealId, String? ownerStamp});

  /// Deletes the photo's 'processing' row (with [ownerStamp], only the
  /// row that stamp still holds, else [ReservationLost]), so the photo is
  /// offered again. A photo that has a meal here by then (an import landed
  /// it mid-analysis) is settled 'saved' naming that meal instead, as
  /// [markPhotoHash]'s verdicts yield.
  Future<void> releasePhotoHash(String imageHash, {String? ownerStamp});

  /// An automatic leftover verdict, settled in ONE transaction: the
  /// [ownerStamp] check, the 'skipped' tombstone for [imageHash] and the
  /// deduction written to meal [mealId] (with corrected=1). Two
  /// separate writes lost the deduction silently when the app was killed,
  /// or the update threw, between them. [ReservationLost] as [markPhotoHash].
  /// With [ownerStamp] the tombstone yields as [markPhotoHash]'s held
  /// 'skipped' does: a photo that has a meal here by then is written as
  /// 'saved' naming that meal, and the deduction still lands.
  ///
  /// [expectedRaw] (design R6a): the deduction lands only while meal
  /// [mealId]'s analysis column still holds exactly that text, checked in
  /// the same transaction after the [ownerStamp] check. False — nothing
  /// written, the photo still held — when it no longer does (or the meal
  /// is gone); the caller re-reads, re-bases and tries once more. True
  /// otherwise, including every call without [expectedRaw].
  Future<bool> applyLeftoverVerdict(
      String imageHash, int mealId, Map<String, dynamic> analysis,
      {String? ownerStamp, String? expectedRaw});

  /// The launch-time sweep (spec §2 delta), run once as the app's own
  /// engine starts, before anything reserves: 'processing' rows whose run
  /// is gone. A deliberate row (picked or shared) younger than the stale
  /// age is released, since only the app's engine reserves those and the
  /// one that held it is gone: the photo is free for a deliberate add, and
  /// for the camera-roll scan when it is in the library. Older ones are
  /// failed (the user-visible retry: a deliberate add, or Photo Coverage
  /// for a photo in the library, outside the Play build). Automatic rows
  /// are released only once stale, since the background run may still own
  /// them. A row whose photo has a meal here by then is settled 'saved'
  /// naming that meal, never released or failed, as [releasePhotoHash]
  /// settles it. The near-copy rule's rows past their 45 days go too
  /// (core/near_copy.dart nearCopyKeep), whatever its switch says.
  Future<void> reclaimStaleProcessing();

  /// Forget every verdict from [source] that did not become a meal
  /// (skipped / failed), so the next scan re-offers those photos. Saved
  /// and user-deleted rows are never touched. Returns how many were
  /// released. One-time repair tool: verdicts reached while the model was
  /// being sent bytes it could not read are worthless (migrations.dart).
  Future<int> reofferUnsavedVerdicts({required String source});

  /// Read-only ledger lookup for the coverage audit (and for a pipeline run
  /// that lost its reservation): the status of one photo hash (and the meal
  /// it became, when saved). Null = never seen — the photo has NOT been
  /// through intake.
  Future<({IngestionStatus status, int? mealId})?> photoStatus(
      String imageHash);

  /// Those of [assetIds] a meal row already names as its photo
  /// (meals.file_id): logged, so the late-import pass (design G1b) need not
  /// read their bytes to find out. Read-only; empty ids never match.
  Future<Set<String>> loggedAssetIds(List<String> assetIds);

  /// The meals dated [fromDate]..[toDate] (YYYY-MM-DD, both inclusive)
  /// whose analysis.capture.shutter_key is [key] — another file of the same
  /// shutter press is already a meal (design G2b, the duplicate-capture
  /// guard). A cheap text prefilter, then the stored JSON itself decides;
  /// a [key] that is not 16 lowercase hex characters matches nothing.
  /// Ascending ids. Read-only.
  Future<List<int>> mealIdsWithShutterKey(
      String key, String fromDate, String toDate);

  /// Tiny per-meal JPEG (spec §9 app-only): written by the pipeline at
  /// save time, deleted with the meal, shown beside the analysis so the
  /// user can check the numbers against the actual photo.
  Future<void> saveMealThumb(int mealId, Uint8List jpeg);
  Future<Uint8List?> mealThumb(int mealId);
  // Fitness (phase 1: weight + activity only)
  /// One canonical weigh-in per user-local day (upsert on chat_id+date,
  /// spec §7.1). [source] is 'nl' for executor writes, 'manual' for the
  /// Body page.
  Future<void> saveBodyWeight(String date, double kg, {String source});

  /// Weigh-ins with [startDate] <= date <= [endDate], ascending — the
  /// same window shape as the server's get_body_weights.
  Future<List<WeightEntry>> listBodyWeights(String startDate, String endDate);
  Future<void> deleteBodyWeight(String date);

  /// App-only (spec §9): full-row upsert of the day's girth measurements.
  /// Null means "no value for this metric that day" and OVERWRITES — the
  /// Body page's sheet is prefilled with the existing row, so unchanged
  /// fields carry through and a cleared field really clears.
  Future<void> saveBodyMeasurements(String date,
      {double? waistCm, double? chestCm, double? hipCm});
  Future<List<BodyMeasurements>> listBodyMeasurements(
      String startDate, String endDate);
  Future<void> deleteBodyMeasurements(String date);
  Future<void> saveActivity(String date,
      {num? activeCalories, int? steps, double? distanceKm});
  Future<String> exportJson(); // full data export (spec §8)

  /// Merge a previously exported envelope into THIS database (§9 app-only).
  /// Never destructive: existing rows win, new rows are added, and the
  /// result reports what happened. Throws [FormatException] on a payload
  /// that is not a CalorieTracker export. A row's date is stored as
  /// YYYY-MM-DD ('2026-9-3' gets its zeros, and so does a row that 1.9.0 or
  /// before stored here without them); a row whose date names no calendar
  /// day is skipped.
  ///
  /// Since 1.7.0 a `meal_thumbs` table (iCloud Backup and full exports:
  /// `{chat_id, image_hash, jpeg_b64}` rows) is imported too, each picture
  /// onto the local meal of the same photo, never replacing one; and a
  /// photo meal deleted on this phone (its ledger row says deleted, no meal
  /// is left) is not brought back. Nor is one whose photo this phone set
  /// aside as a near-copy of a photo that has a meal here: the other phone
  /// logged another shot of a plate already logged. One the user logged
  /// there beside another meal of the plate (Log as a separate meal, a
  /// second helping) comes in.
  Future<ImportSummary> importJson(String json);

  /// How many meals the user logged: every one but those the app logged on
  /// its own ([MealSource.appWatch]).
  Future<int> mealsLoggedByUser();

  // ------------------------------------------------- iCloud Backup (1.7.0)

  /// How many records each backed-up table holds, the meal date range and
  /// the change counters the triggers keep (schema v4, data_changes).
  Future<BackupCounts> backupCounts();

  /// Every row of the export tables (data/db.dart kExportTables), read in
  /// one transaction so the backup is one moment's state.
  Future<Map<String, List<Map<String, Object?>>>> backupRecordTables();

  /// Per month (`YYYY-MM` of the meal's date): how many photo meals have a
  /// picture, their bytes and the highest meal id — what tells a changed
  /// month from an unchanged one.
  Future<Map<String, ThumbMonthPrint>> thumbMonthPrints();

  /// The pictures of the photo meals dated in [month], by meal id.
  Future<List<BackupThumb>> thumbsForMonth(String month);
}

/// A food log that can let go of the photos a closed app left in the middle
/// of their check (SqfliteMealsDao).
abstract interface class InterruptedPhotoStore {
  /// Releases every automatic photo that has been in work since before
  /// [before], so that the next scan takes it up again. Only when no run can
  /// still be working on one (background_glue.dart
  /// releaseInterruptedPhotos).
  Future<void> releaseInterrupted(DateTime before);
}

/// [MealsDao.backupCounts].
class BackupCounts {
  const BackupCounts({
    this.meals = 0,
    this.bodyWeight = 0,
    this.bodyMeasurements = 0,
    this.workouts = 0,
    this.activities = 0,
    this.thumbs = 0,
    this.firstDate,
    this.lastDate,
    this.recordsChange = 0,
    this.thumbsChange = 0,
  });
  final int meals;
  final int bodyWeight;
  final int bodyMeasurements;
  final int workouts;
  final int activities;
  final int thumbs;
  final String? firstDate;
  final String? lastDate;

  /// Bumped by every insert, update and delete on the export tables.
  final int recordsChange;

  /// Bumped by every change to meal_thumbs.
  final int thumbsChange;

  /// What the user logged (the ledger and the fitness profile are not
  /// counted): zero means there is nothing worth backing up.
  int get records =>
      meals + bodyWeight + bodyMeasurements + workouts + activities;
}

/// One month's pictures, as [MealsDao.thumbMonthPrints] sums them.
class ThumbMonthPrint {
  const ThumbMonthPrint(this.count, this.bytes, this.maxMealId);
  final int count;
  final int bytes;
  final int maxMealId;

  /// Stored in the backup prefs to tell whether the month changed.
  String get key => '$count:$bytes:$maxMealId';
}

/// One picture for a backup file: the photo it belongs to and its JPEG.
class BackupThumb {
  const BackupThumb(this.chatId, this.imageHash, this.jpeg);
  final int chatId;
  final String imageHash;
  final Uint8List jpeg;
}

/// One weigh-in row (body_weight): a date and the kilograms recorded for it.
class WeightEntry {
  const WeightEntry(this.date, this.kg, {this.source = 'manual'});
  final String date; // YYYY-MM-DD
  final double kg;
  final String source;
}

/// An activity logged in words in Fix a meal ("burned 450 calories on my
/// 5 km run"), a row of `activities`. Each number is null where it was not
/// said.
class LoggedActivity {
  const LoggedActivity(this.id, {this.kcal, this.steps, this.km});
  final int id;
  final double? kcal;
  final int? steps;
  final double? km;
}

/// The activities a day holds, for the pages that show the day. Its own
/// interface beside [MealsDao], as NearCopyStore.
abstract interface class ActivityLog {
  /// Those logged on [date], in the order they were logged. Not what a watch
  /// reported (a server's export brings such rows): Today asks for that.
  Future<List<LoggedActivity>> activitiesOn(String date);
  Future<void> deleteActivity(int id);
}

/// One day's girth measurements (body_measurements, app-only spec §9).
/// Any subset of the three may be present.
class BodyMeasurements {
  const BodyMeasurements(this.date, {this.waistCm, this.chestCm, this.hipCm});
  final String date; // YYYY-MM-DD
  final double? waistCm;
  final double? chestCm;
  final double? hipCm;

  bool get isEmpty => waistCm == null && chestCm == null && hipCm == null;
}

/// Outcome of [MealsDao.importJson] — per-table added/skipped counts so the
/// UI can say "142 meals added, 3 already here" instead of "done".
class ImportSummary {
  const ImportSummary(this.added, this.skipped,
      {this.exportedAt,
      this.thumbsAdded = 0,
      this.thumbsSkipped = 0,
      this.mealsSkippedDeleted = 0,
      this.mealsCorrected = 0,
      this.mealsDiffer = 0,
      this.refused = const {},
      this.noMatchingMeals = false});
  final Map<String, int> added;

  /// The rows not added, for whatever reason: already here, left out (a
  /// meal deleted here, or another shot of a plate logged here), or not a
  /// row this schema can store.
  final Map<String, int> skipped;
  final String? exportedAt;

  /// Pictures (meal_thumbs rows) put on a local meal, and those that were
  /// not: no matching meal, one already there, or not a usable JPEG.
  final int thumbsAdded;
  final int thumbsSkipped;

  /// Photo meals in the file that were deleted on this phone and so not
  /// brought back; counted in [skipped] too.
  final int mealsSkippedDeleted;

  /// Meals here that nobody had changed and that now have the numbers the
  /// user corrected in the file's copy; counted in [skipped] too.
  final int mealsCorrected;

  /// Meals corrected here and in the file, to different numbers: the ones
  /// here stay, as no row says which correction is the later one. Counted in
  /// [skipped] too.
  final int mealsDiffer;

  /// By table, the file's rows this version of the app cannot store;
  /// counted in [skipped] too.
  final Map<String, int> refused;

  /// [refused] in the tables whose rows a user knows as records (not the
  /// list of photos looked at).
  int get refusedRecords => refused.entries
      .where((e) => e.key != 'photo_ingestions')
      .fold(0, (a, e) => a + e.value);

  /// The import changed something here.
  bool get changedAnything =>
      totalAdded > 0 || thumbsAdded > 0 || mealsCorrected > 0;

  /// A file that held pictures only, none of which belongs to a meal on
  /// this phone (import the records file first).
  final bool noMatchingMeals;

  int get totalAdded => added.values.fold(0, (a, b) => a + b);
  int get totalSkipped => skipped.values.fold(0, (a, b) => a + b);
}

/// Why [MealsDao.importJson] refused a payload. The settings screen maps
/// each reason to a sentence in the user's language; the English
/// [ExportFormatException.message] is for logs and tests.
enum ExportRefusal { notJson, notExport, wrongFormatTag, badVersion, noTables }

/// The import parser's refusal — still a [FormatException], so every
/// `on FormatException` catcher and `throwsA(isA<FormatException>())` test
/// keeps working, but one that says WHY. Until 2026-10-07 the UI echoed
/// this English message straight into the Chinese UI.
class ExportFormatException extends FormatException {
  const ExportFormatException(this.refusal, String message) : super(message);
  final ExportRefusal refusal;
}

/// Result of one photo analysis (spec §3).
class AnalysisOutcome {
  final Map<String, dynamic>? analysis; // null = failed (kept for retry)
  final bool isFood; // already coerced via coerceIsFood
  final String? error; // user-facing failure summary

  /// True when the failure is transient (rate limit, network, quota pause,
  /// missing key) — the photo itself is fine and a later attempt can
  /// succeed. Automated intake RELEASES the reservation instead of burning
  /// it to 'failed' (which the watcher never reclaims, spec §2.3): on
  /// EMUI-class OSes mid-analysis kills and quota pauses are routine, and
  /// burning on them silently drops the user's photos forever.
  final bool retryable;

  /// How long the service asked to wait before the next request (its
  /// Retry-After header), when it said so with a [retryable] failure.
  final Duration? retryAfter;
  final Duration wall;
  const AnalysisOutcome(
      {this.analysis,
      this.isFood = false,
      this.error,
      this.retryable = false,
      this.retryAfter,
      required this.wall});
}

/// Runs [analyze] for a photo that the automatic scan found, so that nobody
/// waits for the answer. The own server is told ([isScanPhoto]) and may
/// answer such a photo out of what it remembers of a closed usage window; a
/// photo the user added always makes its run there.
///
/// A zone value, not a parameter of [AnalyzerService.analyzePhoto]: only
/// the own server's analyzer reads it, and it holds for this photo alone
/// while the user's own requests run beside it.
T forScanPhoto<T>(T Function() analyze) =>
    runZoned(analyze, zoneValues: {_scanPhoto: true});

/// Whether the analysis this runs in is a [forScanPhoto] one.
bool get isScanPhoto => Zone.current[_scanPhoto] == true;

final Object _scanPhoto = Object();

/// The analysis seam (spec §3). FOUR implementations satisfy it — Gemini
/// REST, OpenAI, Anthropic, and the user's own server running Claude Code —
/// so the contract is deliberately transport-agnostic: callers hand ORIGINAL
/// bytes; the implementation normalizes (1568px q85 JPEG), asks its provider
/// for JSON, applies the §3.3 retry/quota-pause rules, and returns COERCED
/// output. Never throws for model/network trouble.
abstract class AnalyzerService {
  /// [recentMeals]: compact same-day meal summaries (leftover_logic
  /// .recentMealCompact shape) for the AUTOMATIC leftover check
  /// (2026-08-05) — direct providers format them into the prompt's
  /// RECENT MEALS block; the server provider ships them as data and the
  /// server composes its own block. Null/empty = no check.
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals});
  Future<Map<String, dynamic>?> textIntent(String prompt); // raw JSON or null
  Future<String?> validateKey(String apiKey); // null = OK, else error text

  /// Leftover-photo estimation (spec §9, 2026-08-04): given the leftover
  /// photo and the COMPACT original analysis, return the model's
  /// {same_meal, leftover_fraction, items, note} JSON, or null when this
  /// provider cannot estimate. Default null keeps existing fakes and
  /// third-party implementations compiling; real providers override.
  Future<Map<String, dynamic>?> leftoverIntent(
          Uint8List originalBytes, String originalCompact) async =>
      null;

  /// Richer probe for the diagnostics page. [validateKey] deliberately
  /// ACCEPTS a quota-class reply (it proves the key authenticated), which
  /// makes "key fine, account empty" indistinguishable from "all good" —
  /// so diagnostics could never name the out-of-credit case it promises
  /// to name. Default: derive from validateKey so third-party/fake
  /// implementations keep working.
  Future<KeyProbe> probeKey(String apiKey) async {
    final error = await validateKey(apiKey);
    return error == null
        ? const KeyProbe(KeyProbeResult.ok)
        : KeyProbe(KeyProbeResult.rejected, message: error);
  }
}

/// A text-intent reply that keeps WHY it failed. [json] is exactly what
/// [AnalyzerService.textIntent] returns; [error] is the analyzer's English
/// failure summary (the same prose the photo path shows, so
/// `classifyAnalysisError` reads it), or null when the cause is unknown or
/// the reply simply would not parse.
class TextIntentOutcome {
  const TextIntentOutcome(this.json, {this.error, this.notJson = false});
  final Map<String, dynamic>? json;
  final String? error;

  /// The AI did answer, but with no JSON object or array: prose, or a
  /// bare value. The request itself went through. A note in Edit meal
  /// says the answer could not be used; Fix meals and Describe keep spec
  /// §4 step 4's wording for it.
  final bool notJson;
}

/// Optional companion to [AnalyzerService.textIntent] for analyzers that can
/// say why a text request failed. textIntent folds EVERY failure into null,
/// so the chat and describe paths told a friend with a wrong key "联系 AI
/// 失败，请重试" forever, while the photo path on the same key said the key
/// was rejected (loop find 2026-10-08). A separate interface rather than a
/// default method on [AnalyzerService]: the test fakes `implements` it, and
/// an outcome VALUE (not a "last error" field) keeps the shared analyzer
/// free of per-call state.
///
/// [stillWanted] is asked before the text goes out again: the own server is
/// asked for up to two minutes while it is busy. False ends the call with the
/// failure it has.
abstract interface class TextIntentExplainer {
  Future<TextIntentOutcome> textIntentOutcome(String prompt,
      {bool Function()? stillWanted});
}

/// [AnalyzerService.textIntent] with its failure reason when [analyzer] can
/// give one; otherwise the plain reply with no reason. [stillWanted]: see
/// [TextIntentExplainer].
Future<TextIntentOutcome> askTextIntent(AnalyzerService analyzer, String prompt,
    {bool Function()? stillWanted}) async {
  if (analyzer is TextIntentExplainer) {
    return (analyzer as TextIntentExplainer)
        .textIntentOutcome(prompt, stillWanted: stillWanted);
  }
  return TextIntentOutcome(await analyzer.textIntent(prompt));
}

/// A leftover estimate that keeps WHY there is none. [json] is exactly what
/// [AnalyzerService.leftoverIntent] returns; [error] is the English line the
/// same photo added as a meal fails with (`classifyAnalysisError` reads it),
/// or null when the AI answered but the answer cannot be used.
class LeftoverOutcome {
  const LeftoverOutcome(this.json, {this.error});
  final Map<String, dynamic>? json;
  final String? error;
}

/// Optional companion to [AnalyzerService.leftoverIntent], as
/// [TextIntentExplainer] is to textIntent: leftoverIntent folds every failure
/// into null, and Leftovers blamed the photo for a missing network or a
/// refused key.
///
/// [stillWanted] is asked before each send, the first one included: a busy
/// service is asked again after waits that add up to a minute or more, and a
/// photo is not sent for a screen the user has left. False ends the call with
/// the failure it has so far.
abstract interface class LeftoverExplainer {
  Future<LeftoverOutcome> leftoverOutcome(
      Uint8List originalBytes, String originalCompact,
      {bool Function()? stillWanted});
}

/// [AnalyzerService.leftoverIntent] with its failure reason when [analyzer]
/// can give one; otherwise the plain reply with no reason. [stillWanted]: see
/// [LeftoverExplainer].
Future<LeftoverOutcome> askLeftover(AnalyzerService analyzer,
    Uint8List originalBytes, String originalCompact,
    {bool Function()? stillWanted}) async {
  if (analyzer is LeftoverExplainer) {
    return (analyzer as LeftoverExplainer).leftoverOutcome(
        originalBytes, originalCompact,
        stillWanted: stillWanted);
  }
  return LeftoverOutcome(
      await analyzer.leftoverIntent(originalBytes, originalCompact));
}

/// The answer to a note typed in Edit meal ([MealNoteCorrector]): the
/// AI's [reply] read as a patch (core/meal_correction.dart), or [error],
/// a line for the user (a missing key, a refused request, a failed call).
class MealNoteOutcome {
  const MealNoteOutcome({this.reply, this.error});
  final MealCorrectionReply? reply;
  final String? error;
}

/// Corrects ONE stored meal from a note (Edit meal). A companion to
/// [NlExecutor] rather than a member, so the executors and test fakes
/// that do not offer it keep compiling; the editor shows the note only
/// when it is given one ([noteCorrectorOf]).
///
/// It writes nothing: the answer fills the editor's form, and the user's
/// Save is the only write. It never throws.
abstract interface class MealNoteCorrector {
  /// Why no note can be sent right now (the quota pause, no key, no
  /// server), in the words Fix meals uses; null when one can. Makes no
  /// model call.
  String? noteRefusal();

  /// Sends [note] about [meal] (the form as shown, and the meal's earlier
  /// notes) and reads the answer.
  Future<MealNoteOutcome> correctMeal(MealCorrectionInput meal, String note);
}

/// [executor] as a [MealNoteCorrector], or null when it is not one.
MealNoteCorrector? noteCorrectorOf(Object? executor) =>
    executor is MealNoteCorrector ? executor : null;

/// What a [AnalyzerService.probeKey] learned about the credential.
enum KeyProbeResult {
  ok,

  /// The key authenticated but the account cannot pay — a recharge (or a
  /// free-tier provider) is the fix, NOT a new key.
  outOfCredit,

  /// The key authenticated but the provider is rate-limiting right now.
  rateLimited,

  /// The key was not refused; the MODEL id is wrong, retired or not
  /// activated. Picking a model is the fix, NOT a new key — reporting
  /// this as [rejected] sent users to re-copy a key that worked.
  modelNotFound,

  /// The key was not judged: the provider does not serve the network's
  /// region (Gemini behind a Hong Kong VPN exit). A different VPN node is
  /// the fix, NOT a new key.
  regionBlocked,

  /// The key was not refused; the provider does not let its account or
  /// project use the API or the model yet. Its console is the fix, NOT a new
  /// key ([AnalysisErrorKind.accountBlocked]).
  accountBlocked,

  /// The provider refused the check with an error that is not about the key
  /// and that no rule knows (a parameter it does not take): the key was not
  /// judged. [KeyProbe.message] says what it answered.
  unclear,

  /// The provider refused the credential, or the request could not be made.
  rejected,
}

class KeyProbe {
  const KeyProbe(this.result, {this.message, this.serviceDown = false});
  final KeyProbeResult result;
  final String? message;

  /// [KeyProbeResult.rateLimited] only: the service was reached and failed
  /// itself. The connection, or a VPN, has nothing to do with it.
  final bool serviceDown;
}

/// One executed NL action's user-visible result (spec §4).
class NlReply {
  final String text;
  final bool needsDeleteConfirmation;
  final List<int> pendingDeleteIds; // meal ids awaiting the modal confirm
  final List<String> pendingDeleteLabels;

  /// True only when this reply reports a change the executor already wrote
  /// (a correction, a new meal, a weight or an activity). Refusals, errors,
  /// chat and a STAGED delete are false — a delete applies only once the
  /// modal confirms. The fix screen's "Applied this session" list used to
  /// record every request, so a cancelled delete or an "invalid meal index"
  /// refusal was shown as applied (loop find 2026-10-07).
  final bool applied;
  const NlReply(this.text,
      {this.needsDeleteConfirmation = false,
      this.pendingDeleteIds = const [],
      this.pendingDeleteLabels = const [],
      this.applied = false});
}

/// What helps with a description that could not be estimated.
enum DescribeHelp {
  /// Sending it again may.
  again,

  /// The key, the model, the account or the AI service has to be put right
  /// first.
  settings,

  /// Other words: the same ones would be answered the same.
  words,
}

/// Result of describing a meal in free text: the food analyses the reply
/// holds (coerced, NOT yet saved), else [error] for display.
class DescribeOutcome {
  const DescribeOutcome(
      {this.analysis,
      this.more = const [],
      this.error,
      this.passing = false,
      this.quotaPaused = false,
      this.help = DescribeHelp.again});

  /// The meal; the first one when the text described several.
  final Map<String, dynamic>? analysis;

  /// The other meals of the text ("eggs for breakfast, then a salad for
  /// lunch"). Every one of them is logged: dropping one would under-count
  /// the user's day with no way to notice.
  final List<Map<String, dynamic>> more;

  final String? error;

  /// The same text sent again may be answered: the AI could not be reached,
  /// or was busy. False for a refusal that would come again (a wrong key,
  /// the day's quota), and for every answer the AI did give: the same words
  /// would be paid for again and most likely answered the same.
  final bool passing;

  /// Refused for Gemini's daily limit. [error] names the end of the pause as
  /// of this moment ("tomorrow"): what shows it later words it again.
  final bool quotaPaused;

  /// What the user can do about [error].
  final DescribeHelp help;

  bool get ok => analysis != null;
  List<Map<String, dynamic>> get meals => [?analysis, ...more];
}

/// The hardened NL executor (spec §4): builds the prompt from the meals
/// snapshot, normalizes single/multi/bare-array responses, caps at 5
/// actions, merges duplicate deletes, contains per-action failures, and
/// NEVER deletes without confirmation.
abstract class NlExecutor {
  Future<List<NlReply>> handleText(String userText);
  Future<String> confirmPendingDelete(List<int> mealIds);

  /// Analyze free text as a NEW meal ONLY — never a correction or delete —
  /// and return it without saving (ui/described_meals.dart logs it). Works
  /// in any language (the shared prompt is multilingual). The dedicated
  /// entry exists because
  /// handleText is intent-routed: "a latte and two eggs" against a
  /// non-empty recent-meals list can legitimately parse as a correction of
  /// an existing meal, which is not what someone typing into a "describe a
  /// meal" box means. [stillWanted]: see [TextIntentExplainer].
  Future<DescribeOutcome> describeMeal(String text,
      {bool Function()? stillWanted});
}

/// Photo intake events (spec §6). Implementations: Android background watch
/// (photo_manager change notify + periodic backfill scan), share-sheet
/// intake, and in-app picker. captured-at derives from the camera filename
/// regex with the 45-day/+1h validation before falling back to now.
class IntakePhoto {
  final Uint8List bytes;
  final String assetId;
  final String fileName;
  final DateTime? capturedAt;
  final bool deliberate; // user-picked/shared (reclaims failed/skipped rows)

  /// How the photo was taken, read from the bytes the intake already holds
  /// (design G2a, services/photo/glasses.dart captureMetaFor). Null when
  /// the intake did not look (older call sites, tests): nothing is stored
  /// for it then.
  final CaptureMeta? capture;

  /// The automatic scan's allowance of Meta glasses photos for the model
  /// (design G3): every photo one scan delivers shares it. Null: no limit
  /// (deliberate adds, older call sites, tests).
  final GlassesQuota? glassesQuota;

  /// A shared photo's delivery: the number the share intake gave the share
  /// it came in (one per plugin batch event — the launch share, each live
  /// share, the start-up batch of copies left unread), counting up from 1.
  /// The consent gate's Not now covers whole deliveries ([ShareDeliveries]).
  /// Null: not a shared photo.
  final int? shareDelivery;

  /// A shared photo whose copy waits on disk until its turn ends
  /// (share_intake.dart): whoever ends the turn calls this — the pipeline
  /// once process() has returned for it (PhotoPipeline.bindStream: its
  /// verdict written, or the photo let go, released or never sent, as
  /// after a transient failure, a refused http:// address, not allowed or
  /// in flight), and a save as soon as the meal row is; the consent gate
  /// for a photo it drops unsent — and the share intake deletes the copy
  /// then. Until then the copy stays, so a photo whose engine stopped
  /// mid-analysis (a swipe from Recents, Android stopped the process) is
  /// offered again at the next start rather than lost. A second call does
  /// nothing. Null: nothing waits (picked and watched photos have no copy).
  final void Function()? onSettled;

  /// Told the photo's md5 once the pipeline has it, whatever the verdict
  /// then is: the camera-roll scans remember it with the photo's library
  /// dates, so that a photo that has its verdict is not read again only to
  /// learn that (photo_hash_memory.dart). Not called for a photo let go
  /// before it was hashed. A throw changes nothing. Null: nobody asks.
  final void Function(String hash)? onHashed;

  /// Asked right before the photo is sent: no lets it go unsent, to be
  /// offered again. The camera-roll scans set it, because a photo can take
  /// seconds to read, and the user can meanwhile switch Watch Camera Roll
  /// off, agree to another AI service or choose to look back less
  /// (services/photo/catch_up_reach.dart). Null: nothing to ask.
  final bool Function()? mayStillGo;

  /// Not a photo: the files of share [shareDelivery] that gave none
  /// ([IntakePhoto.refusedNote]). Null for every photo.
  final RefusedShareFiles? refused;

  /// The library marks it as a screenshot (photo_library.dart
  /// isScreenshotAsset), as the camera-roll scans read it. The near-copy
  /// rule (core/near_copy.dart) leaves such a photo out: it is compared
  /// with nothing and gets no row, so it is never held back as a near-copy
  /// of a camera photo, two order confirmations of one app (which look
  /// alike whatever they say) are both sent, and no later photo is
  /// compared with it. False where the intake did not look (picked in the
  /// app, Photo Coverage, shared, tests). A screenshot picked from the
  /// app's grid (di.dart loadOriginal) or analyzed again from Photo
  /// Coverage then gets its row like any picked photo, and an automatic
  /// photo taken within minutes of it is compared with it. A shared one,
  /// or one chosen in Android's system picker, has no library id
  /// ([assetId] is '') and gets no row, like every photo without one.
  final bool screenshot;

  /// The user asked for this photo to be logged as a meal of its own (Edit
  /// meal's Log as a separate meal, ui/similar_photos.dart, or the add
  /// flow's "Not leftovers, log as a new meal"): it is sent with no meals
  /// of the day for the leftover check. Its own original, seconds older,
  /// was one of them, and a confident leftover reply cut that meal instead
  /// of logging a second one (review, 2026-11-30).
  final bool separateMeal;

  /// Whoever handed the photo in shows its verdict itself (the add flow:
  /// the result sheet, or a dialog), so the photo pipeline says nothing
  /// about it on the snackbar, where the same verdict stood a second time
  /// behind the dialog. That caller owes every verdict one line when the
  /// user has left its screen (photo_pipeline.dart pickedOutcomeToSay).
  /// False: the pipeline says saves, leftover deductions and permanent
  /// failures itself (shares, the automatic scan, Photo Coverage, Log as a
  /// separate meal). Not read from [deliberate]: the last two are
  /// deliberate as well.
  final bool callerAnnounces;
  const IntakePhoto(this.bytes, this.assetId, this.fileName,
      {this.capturedAt,
      this.deliberate = false,
      this.capture,
      this.glassesQuota,
      this.shareDelivery,
      this.onSettled,
      this.onHashed,
      this.mayStillGo,
      this.screenshot = false,
      this.separateMeal = false,
      this.callerAnnounces = false})
      : refused = null;

  /// The share intake's note on share [shareDelivery]'s files that gave no
  /// photo (services/photo/share_intake.dart), handed on after that share's
  /// photos so its one line comes in its turn. Nothing to read, ask about
  /// or send: no bytes, no name. The consent gate passes it without a
  /// question, or drops it with its share's Not now (ui/ai_consent.dart
  /// SharedPhotoConsentGate), and the photo pipeline only says it
  /// (PhotoPipeline.bindStream).
  IntakePhoto.refusedNote(RefusedShareFiles this.refused,
      {required int this.shareDelivery})
      : bytes = Uint8List(0),
        assetId = '',
        fileName = '',
        capturedAt = null,
        deliberate = false,
        capture = null,
        glassesQuota = null,
        onSettled = null,
        onHashed = null,
        mayStillGo = null,
        screenshot = false,
        separateMeal = false,
        callerAnnounces = false;

  /// This photo with [callerAnnounces] set, over the same bytes (never a
  /// second original in memory). The photo itself when it is set already,
  /// so a Retry hands in the very photo of the first try.
  IntakePhoto withCallerAnnouncing() =>
      callerAnnounces ? this : _with(callerAnnounces: true);

  /// This photo with [separateMeal] set, over the same bytes.
  IntakePhoto asSeparateMeal() =>
      separateMeal ? this : _with(separateMeal: true);

  /// This photo with [at] as its [capturedAt], over the same bytes.
  IntakePhoto withCapturedAt(DateTime at) => _with(capturedAt: at);

  IntakePhoto _with(
          {DateTime? capturedAt, bool? separateMeal, bool? callerAnnounces}) =>
      IntakePhoto(bytes, assetId, fileName,
          capturedAt: capturedAt ?? this.capturedAt,
          deliberate: deliberate,
          capture: capture,
          glassesQuota: glassesQuota,
          shareDelivery: shareDelivery,
          onSettled: onSettled,
          mayStillGo: mayStillGo,
          screenshot: screenshot,
          separateMeal: separateMeal ?? this.separateMeal,
          callerAnnounces: callerAnnounces ?? this.callerAnnounces);
}

/// Why a shared file gave no photo: share intake's own checks (an
/// unsupported type, over 25 MB, empty or unreadable) and, on Android,
/// MainActivity's before any copy is made (not an image, over 25 MB, a
/// stream it could not read). The order is the order of preference when
/// two reasons cover as many files ([RefusedShareFiles.mainReason]): a
/// type first, whose line says what Chopstats can't read.
enum ShareRefusal {
  /// An image of a type share intake does not take (AVIF, DNG, …): its
  /// name's extension is one of the formats the line names
  /// (share_intake.dart refusedPhotoExtensions), which gives the type
  /// ([RefusedShareFiles.photoTypes]).
  photoType,

  /// A video.
  video,

  /// Any other kind of file (a PDF), or one whose name gives no image
  /// format share intake knows (no extension, or another one).
  fileType,

  /// Over 25 MB (maxPhotoBytes).
  tooBig,

  /// Empty, or it could not be read or copied.
  unreadable,
}

/// The files of one share that gave no photo, and why
/// ([IntakePhoto.refusedNote]): said in one line, how many and the main
/// reason (ui/outcome_text.dart refusedFilesLine). Never a file's name or
/// path: only the type its name gives.
class RefusedShareFiles {
  const RefusedShareFiles(this.reasons, {this.photoTypes = const []});

  /// One reason per file, in the order the files were looked at.
  final List<ShareRefusal> reasons;

  /// The type of each [ShareRefusal.photoType] file, as its name gives it
  /// ('AVIF', 'DNG'), in the same order.
  final List<String> photoTypes;

  int get count => reasons.length;

  int countOf(ShareRefusal reason) =>
      reasons.where((r) => r == reason).length;

  /// The reason that covers the most files; between two that cover as
  /// many, the earlier one in [ShareRefusal].
  ShareRefusal get mainReason {
    var main = ShareRefusal.values.first;
    var most = -1;
    for (final reason in ShareRefusal.values) {
      final n = countOf(reason);
      if (n > most) {
        main = reason;
        most = n;
      }
    }
    return main;
  }

  /// [photoTypes] once each, the type of the most files first (between
  /// two of as many files, the one seen first).
  List<String> get typesNamed {
    final counts = <String, int>{};
    for (final type in photoTypes) {
      counts[type] = (counts[type] ?? 0) + 1;
    }
    final order = counts.keys.toList();
    return [...order]..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : order.indexOf(a) - order.indexOf(b);
      });
  }
}

/// What the share intake tells the consent gate about its deliveries
/// (IntakePhoto.shareDelivery), so one Not now covers a whole share without
/// reading the rest of it (services/photo/share_intake.dart implements it,
/// ui/ai_consent.dart SharedPhotoConsentGate reads it).
abstract interface class ShareDeliveries {
  /// The latest delivery whose batch event has arrived (0: none yet).
  int get arrivedDelivery;

  /// How many photos [delivery] holds as far as is known now: its copies
  /// whose names give a photo type, less those already found unreadable.
  /// A copy whose name gives none (an AVIF, a DNG, a PDF) never counts. One
  /// not read yet whose name does counts, even when it will turn out
  /// unusable (empty, over 25 MB, a read that fails), so this can be high,
  /// never low. 0: it has no photo left to send (every file refused), and
  /// another share's Not now leaves it out, so its line on those files
  /// still comes.
  int photoCountOf(int delivery);

  /// Every copy of [deliveries] not read yet is deleted unread (at once,
  /// even while the stream is paused), never handed on; so is every one
  /// read and handed on whose photo is not settled yet
  /// (IntakePhoto.onSettled), which the consent gate drops unsent.
  void declineDeliveries(Set<int> deliveries);

  /// Whether [delivery] is only ever covered by an answer about itself:
  /// the start-up batch of copies an earlier run left unread, which is no
  /// share the user is making now, so another share's Not now never
  /// declines it, whenever its sweep finishes.
  bool asksAlone(int delivery);
}

/// Meta glasses photos one automatic scan sends on to the model at most
/// (design G3).
const int glassesPerScanLimit = 15;

/// One automatic scan's allowance of Meta glasses photos for the model
/// (design G3). Folding the glasses can import 20–40 photos at once, and
/// each one the model sees is an upload, plan usage and up to a minute of
/// a pipeline that also serves the camera. The watcher makes one per scan
/// (services/photo/watcher.dart); the pipeline takes a slot for each
/// glasses photo that gets as far as the model — past the duplicate,
/// preview and on-device food checks, so a burst of casual non-food photos
/// costs none. A photo turned away is released, and the watcher leaves it
/// as if unread: the late-import carry keeps it, the frontier waits in
/// front of it, and the next scan offers it.
class GlassesQuota {
  GlassesQuota({this.limit = glassesPerScanLimit});

  final int limit;
  int _taken = 0;
  final Set<String> _turnedAway = {};

  /// Slots taken so far.
  int get taken => _taken;

  /// A slot for [assetId]; false — and [assetId] remembered as turned
  /// away — once every slot is taken.
  bool take(String assetId) {
    if (_taken >= limit) {
      _turnedAway.add(assetId);
      return false;
    }
    _taken++;
    return true;
  }

  /// Whether this scan turned [assetId] away for want of a slot.
  bool turnedAway(String assetId) => _turnedAway.contains(assetId);
}

/// The capture facts a photo's own EXIF holds, as exifCapture
/// (services/photo/filename_dates.dart) reads them (design G2a). There is
/// deliberately NO latitude or longitude here, nor any way to carry one:
/// whether a position exists, how precise it was and when it was fixed are
/// all any later step needs to judge it, and a coordinate kept in memory
/// is one a later change can leak (the upload bytes are stripped of GPS,
/// exif_strip_test).
class ExifCapture {
  const ExifCapture(
      {this.make,
      this.model,
      this.dateTimeOriginal,
      this.subSec,
      this.offsetTimeOriginal,
      this.gpsPresent = false,
      this.gpsAccuracyM,
      this.gpsFixUtc,
      this.pixelW,
      this.pixelH});

  /// TIFF Make / Model, trimmed, at most 64 characters each.
  final String? make;
  final String? model;

  /// DateTimeOriginal: the camera's wall clock at the shutter (local
  /// components, no zone).
  final DateTime? dateTimeOriginal;

  /// SubSecTimeOriginal: its fraction of a second, digits only.
  final String? subSec;

  /// OffsetTimeOriginal: the zone [dateTimeOriginal] was in.
  final Duration? offsetTimeOriginal;

  /// The GPS block names a position (latitude and longitude tags both
  /// present). The position itself is never read.
  final bool gpsPresent;

  /// GPSHPositioningError (tag 0x1F), in metres.
  final double? gpsAccuracyM;

  /// When the position was fixed: GPSDateStamp + GPSTimeStamp, in UTC.
  final DateTime? gpsFixUtc;

  /// The full image's size in pixels (EXIF PixelX/YDimension, else the
  /// JPEG frame header or the HEIF image extents).
  final int? pixelW;
  final int? pixelH;
}

/// The device a photo came from, as far as the phone can tell.
enum CaptureDevice {
  /// Ray-Ban / Oakley Meta glasses, imported by the Meta AI app.
  metaGlasses,
  unknown,
}

/// How much the evidence for [CaptureDevice] is worth. The filename and
/// the album are set by the Meta AI app itself; EXIF Make/Model can be
/// written onto any photo by a converter, so it is only ever [medium].
enum CaptureStrength { strong, medium, none }

/// Which evidence decided [CaptureDevice]. The names are stored
/// (analysis.capture.signal).
enum CaptureSignal { filename, album, exif }

/// What an intake learned about how a photo was taken (design G2a): the
/// device, the evidence for it, the EXIF facts, and the library's
/// creation instant the GPS fix is compared with. The pipeline stores a
/// summary of it as analysis['capture'] (glasses.dart captureAnalysis);
/// none of it is ever a coordinate.
class CaptureMeta {
  const CaptureMeta(
      {this.device = CaptureDevice.unknown,
      this.strength = CaptureStrength.none,
      this.signal,
      this.exif,
      this.createDate,
      this.addedDate,
      this.importPassAt});

  final CaptureDevice device;
  final CaptureStrength strength;
  final CaptureSignal? signal;

  /// Null when the bytes carry no readable EXIF.
  final ExifCapture? exif;

  /// The library asset's creationDate (an instant); null for a shared file,
  /// which has no asset.
  final DateTime? createDate;

  /// When the asset joined the library (PHAsset.addedDate, iOS 26+), as
  /// the watcher learned it for a glasses photo the dating guard could
  /// re-date (design G2b, services/photo/capture_dating.dart): evidence that
  /// [createDate] is only the import time. Null: not asked, or not known.
  final DateTime? addedDate;

  /// Set when the late-import pass (design G1b) offered the photo: when
  /// that pass ran — the guard's evidence where [addedDate] is unknown.
  /// (Not 'lateImportAt': no member here may even read like a position —
  /// exif_capture_test scans the names.)
  final DateTime? importPassAt;

  bool get isMetaGlasses => device == CaptureDevice.metaGlasses;

  /// This reading with the import-time evidence an intake found added.
  CaptureMeta withImportEvidence(
          {DateTime? addedDate, DateTime? importPassAt}) =>
      CaptureMeta(
          device: device,
          strength: strength,
          signal: signal,
          exif: exif,
          createDate: createDate,
          addedDate: addedDate ?? this.addedDate,
          importPassAt: importPassAt ?? this.importPassAt);
}

/// The iOS background run's first pass ([PhotoIntake.backfillScan]
/// recentFirst, 2026-11-28). On 2026-11-27 a noon photo waited behind the
/// rest of the window, oldest first, while each background turn had time
/// for about one photo. Every iOS background run now offers the photo
/// just taken ahead of the rest of the window, behind only the same day's
/// photos not checked yet that the scan lists (1, below).
///
/// The recent photos are those taken at or after [since] and after
/// [checkedThrough], that this session has not handled. Without any, there
/// is no such pass, and the scan lists and reads its whole window oldest
/// first, as before. With some, the pass offers, in shooting order:
///  1. every photo that is not a screenshot, taken after [checkedThrough]
///     and no earlier than the start of the oldest recent photo's day (the
///     day before, for one taken before 04:00): the automatic leftover
///     check compares a photo with the meals eaten before it on its own
///     day (and, before 04:00, the day before), so a meal photo the scan
///     has not checked yet goes before its leftovers photo, however much
///     older it is. When the runs before kept up, that is the recent
///     photos alone: the earlier ones were checked by those runs, and the
///     watermark is past them;
///  2. then the recent screenshots (2026-11-28, #116's rule: a day's
///     other photos before its screenshots).
/// Everything else the scan lists, and anything the pass left, comes in
/// the usual oldest-first pass, which alone reports frontiers.
///
/// With a recent photo, and the library's change history started (the
/// late-import cursor's document is there), the scan does not list the
/// photos taken at or before [checkedThrough] (third review, 2026-11-28).
/// Each of them was done with when the watermark passed it, or reached the
/// library since: a Meta glasses import, iCloud from another device,
/// AirDrop. (Done with: the frontier rule counts a second only once every
/// photo taken in it has a verdict, or was set aside without one: passed
/// over after too many cut-offs, or a glasses photo while those are off.)
/// The change history hands a late one to the late-import pass, whatever
/// its date, as it hands over a late photo dated more than an hour back,
/// which no watermark scan lists. Listed, the photos of the hour behind
/// the watermark came after the photo just taken and met a budget its
/// model call (13.5 s on the own server) had used up. Left unread, they
/// held the watermark where it was: with a new photo before every run it
/// stayed there all day, and each run read more of the day's photos again
/// ahead of the photo just taken, until that photo's model call no longer
/// fitted in the run. (Re-reading that hour first, for at most 3 s,
/// needed a rule for each way it went wrong.)
///
/// So a meal photo that reached the library late, dated at or before the
/// watermark, is not in 1: it is checked after the photo just taken, by
/// the late-import pass, behind any older photo the carry still holds
/// (oldest first, with the time a run has left after its scan, or in the
/// open app), or by a later run with no recent photo while it is still in
/// that run's window (fourth review, 2026-11-28). Leftovers photographed
/// after such a meal and checked first, as the photo just taken, are
/// logged as a meal of their own, as after a meal that exists only as a
/// screenshot; the Leftovers flow repairs that. A photo edited in Photos,
/// or re-dated there to a time at or before the watermark, is not an
/// insert, so the change history does not hand it over: a run with a
/// recent photo leaves it to a later run with none, while it is in that
/// run's window, or to the app's catch-up over the whole window, which
/// alone reads one dated more than an hour back.
///
/// Without the change history (iOS 15 has none; a cursor not started
/// yet), the scan lists the hour behind the watermark as before: the last
/// pass reads those photos if the run still has time, and one it leaves
/// holds the watermark.
class RecentFirst {
  const RecentFirst({required this.since, this.checkedThrough});

  /// The scan's start, less the window (ui/background_glue.dart
  /// iosRecentFirstWindow).
  final DateTime since;

  /// The run's watermark: every photo taken at or before it was done with
  /// (a verdict, or set aside without one: the frontier rule, above) but
  /// one the library got late, so none of those is a recent photo. Null:
  /// no watermark yet.
  final DateTime? checkedThrough;
}

abstract class PhotoIntake {
  Stream<IntakePhoto> get photos;

  /// Backpressured delivery: when a sink is attached, the intake DELIVERS
  /// each photo by awaiting it — reading the next photo's bytes only after
  /// the sink returns — instead of adding to [photos]. Without this, a scan
  /// reads the whole window's original bytes (25 MB each) ahead of a
  /// pipeline that takes 10–20 s per photo: a 200-photo backlog ≈ 1 GB
  /// resident → OOM-killed background runs in a loop.
  ///
  /// [safeFrontier] is the watermark value that is safe to persist IF this
  /// photo terminates successfully: it is createDate-based, halts at any
  /// transient failure earlier in the batch, stays before the photo's
  /// second while another photo taken in that second comes next, and is
  /// null for the whole scan when the window was truncated (unseen older
  /// tail). Consumers
  /// checkpoint EXACTLY this value — deriving a watermark from the photo
  /// itself (e.g. filename dates) diverges from the createDate timebase
  /// the watermark filters on and skips photos permanently.
  ///
  /// The sink returns false when the photo was RELEASED for retry
  /// (transient failure) — the intake then forgets it was seen so a later
  /// scan re-offers it. Pass null to detach.
  void attachSink(
      Future<bool> Function(IntakePhoto photo, DateTime? safeFrontier)? sink);

  /// Scan the lookback window and emit every photo in it. [since], when
  /// LATER than the window cutoff, narrows the scan to photos created after
  /// it — the periodic background job passes its persisted watermark so a
  /// 30-minute cadence doesn't go through the whole window every run.
  /// Returns the coverage FRONTIER: the newest createDate with everything
  /// at/before it terminally handled (a retryable release or transient read
  /// failure halts it) — watermarks must never advance past it. Photos
  /// taken in the same second share a createDate: the frontier stands on
  /// that second only once every one of them is handled. Null = nothing
  /// covered.
  ///
  /// A [since] EARLIER than the window cutoff starts the scan there, at
  /// most 30 days back: photos had to wait since before the window
  /// (services/photo/catch_up_reach.dart decides it).
  ///
  /// [shouldContinue] (the iOS background run's time budget) is asked
  /// before each photo's original bytes are read. False leaves that photo
  /// UNREAD: not offered, not marked seen, not covered — the frontier stops
  /// in front of it and a later scan offers it. Every later unread photo is
  /// asked about too, so the caller can count what it left.
  ///
  /// [onCovered] hears the safeFrontier (see [attachSink]) each time a
  /// delivered photo terminates — the value a caller may persist as a
  /// watermark mid-scan, before the final frontier is known. Never called
  /// for a truncated window. A throwing callback never stops the scan.
  ///
  /// [lookbackDays] 0: the window of the user's setting, also while the scan
  /// runs. Once fewer days are set, the photos from before the shorter
  /// window are left out, neither read nor offered, as if they had not been
  /// listed.
  ///
  /// [newestDayFirst] (the app's launch/resume catch-up): the photos of the
  /// newest day not yet handled this session go first, in shooting order
  /// (where the library marks screenshots, that day's other photos before
  /// its screenshots, each group in shooting order), then the usual
  /// oldest-first pass. Each photo is offered at most once per scan, and
  /// only the last pass reports frontiers, so coverage is exactly as
  /// without it. A whole day, in order, because the automatic leftover
  /// check compares a photo with the meals already logged on its own day.
  ///
  /// [recentFirst] (every iOS background run, 2026-11-28): the photos taken
  /// just before the scan go first, in shooting order, then the usual
  /// oldest-first pass; see [RecentFirst] for which photos and why. Like
  /// the newest-day pass it reports no frontier, each photo is offered at
  /// most once per scan, and a photo that pass left unread is not asked
  /// about again, so a caller's count of what its budget turned away counts
  /// each photo once. With a recent photo and the library's change history
  /// started, the scan lists only the photos taken after the watermark.
  /// Null (Android, the app's own catch-up): no such pass.
  Future<DateTime?> backfillScan(
      {int lookbackDays,
      DateTime? since,
      bool Function()? shouldContinue,
      Future<void> Function(DateTime safeFrontier)? onCovered,
      bool newestDayFirst,
      RecentFirst? recentFirst});

  /// Photos other apps added to the library LATE — keeping a capture date
  /// older than the scans' cutoffs, so neither the live watcher nor a
  /// watermark scan ever lists them: glasses photos the Meta AI app
  /// imports, AirDrop, WeChat, iCloud downloads (design G1b; on iOS, the
  /// library's change history, services/photo/photo_changes.dart). Each one
  /// goes through the attached sink like any automatic photo, but with a
  /// null safeFrontier: it never moves a cutoff or a watermark.
  /// [shouldContinue] as in [backfillScan]. Never throws.
  ///
  /// Default: nothing to do — right for an intake with no such history
  /// (Android's scans filter on the date a photo was ADDED).
  Future<void> lateImportScan({bool Function()? shouldContinue}) async {}
  Future<void> start();
  Future<void> stop();
}
