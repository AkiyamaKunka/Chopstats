/// Pure decision logic for the data layer (no sqflite dependency).
///
/// Everything with pinned semantics that does not need a live Database lives
/// here so it can be unit-tested off-device: the reservation decision tree
/// (spec §2.3), the 5-minute duplicate window (spec §2.3), stored-analysis
/// coercion (spec §2.2), Python-truthiness is_food filtering (spec §3.5),
/// date windows (spec §1.2/§5.3), row→Meal mapping, and export shaping
/// (spec §8 / MealsDao.exportJson).
library;

import 'dart:convert';

import '../core/coerce.dart';
import '../core/contracts.dart';
import '../core/meal_search.dart' show MealName;
import '../core/restaurant_assist_logic.dart' show appliedChainNames;
import '../core/shared_generated.dart';
import 'db.dart' show kExportTables;

export '../core/coerce.dart' show isFoodTruthy, isoDate;

/// Spec §2: chat_id kept for schema/export parity; one constant local user.
const int localChatId = 1;

/// How long a 'processing' row counts as somebody's LIVE analysis before
/// any reservation may reclaim it. App-only (spec §2.3 adjusted): the
/// server's PHOTO_RESERVATION_STALE_SECONDS = 6 h (database.py:11) was
/// built for a process that is never killed mid-analysis. On the phone,
/// iOS expires BGAppRefresh runs and kills the app, and only a COLD launch
/// sweeps (reclaimStaleProcessing) — so under the server value an orphan
/// parked the photo for up to 6 h on every warm resume, background run and
/// deliberate pick (2026-10-12). The longest legitimate hold is ~15.3 min
/// (ServerAnalyzer: 3 attempts × the 5-min deadline + backoffs); 30 min
/// clears it with room to spare. Reclaiming a run that is still alive —
/// merely suspended, or a row that reads older than it is because
/// last_seen_at is a zone-less wall clock (a DST fall-back, an eastbound
/// zone change) — is harmless: that run's settling writes fail its
/// ownership stamp (PhotoReservationResult) and it drops its verdict
/// instead of saving a second time, at the cost of one redundant upload.
/// A longer age would only park the common orphan (iOS ends a background
/// grant mid-analysis, and the app is then only resumed) for longer.
const Duration appProcessingStaleAge = Duration(minutes: 30);

/// Spec §2.3: DUPLICATE_WINDOW_MINUTES (config.py:95), from shared/.
const int duplicateWindowMinutes = SharedConstants.duplicateWindowMinutes;

/// Spec §2.2: stored `analysis` is JSON text; a parse result that is not an
/// object/map coerces to {} — a poison row must never crash a reader.
Map<String, dynamic> coerceStoredAnalysis(dynamic stored) {
  if (stored is! String || stored.isEmpty) return <String, dynamic>{};
  dynamic parsed;
  try {
    parsed = jsonDecode(stored);
  } on FormatException {
    return <String, dynamic>{};
  }
  if (parsed is Map) return Map<String, dynamic>.from(parsed);
  return <String, dynamic>{};
}

/// What analysis.capture.shutter_key holds (services/photo/glasses.dart
/// shutterKey): 16 lowercase hex characters. Nothing else is ever looked
/// up — the key also goes into a LIKE pattern, where it must carry no
/// wildcard.
final RegExp shutterKeyShape = RegExp(r'^[0-9a-f]{16}$');

/// Whether a stored meal [analysis] names [key] as its shutter press
/// (analysis.capture.shutter_key, design G2a/G2b). Stored analyses are
/// untrusted: any other shape is a no.
bool analysisHasShutterKey(Map<String, dynamic> analysis, String key) {
  if (!shutterKeyShape.hasMatch(key)) return false;
  final capture = analysis['capture'];
  return capture is Map && capture['shutter_key'] == key;
}

/// Start date of an inclusive N-calendar-day window ending today
/// (spec §1.2 / §5.3: "last N days including today" → [today−(N−1), today]).
String windowStartDate(DateTime today, int days) =>
    isoDate(DateTime(today.year, today.month, today.day - (days - 1)));

/// Spec §2.3 pre-reservation dedup: given today's meal rows sharing the
/// photo's hash, "same photo again within 5 minutes" is a duplicate. A row
/// with a missing/blank timestamp counts as a duplicate; an unparseable
/// timestamp does not (telegram_bot.py:2854-2872).
bool hasDuplicateInWindow(Iterable<Map<String, Object?>> todaysRows, DateTime now) {
  for (final row in todaysRows) {
    final ts = row['timestamp'];
    if (ts is! String || ts.trim().isEmpty) return true;
    final parsed = DateTime.tryParse(ts);
    if (parsed == null) continue;
    if (now.difference(parsed) < const Duration(minutes: duplicateWindowMinutes)) {
      return true;
    }
  }
  return false;
}

/// Outcome of the reserve_photo_hash decision tree (spec §2.3).
enum ReserveDecision {
  /// Empty hash: nothing to reserve, reservation trivially succeeds.
  allowNoop,

  /// Hash already claimed (meals-table backstop or unreclaimable ledger row).
  refuse,

  /// A FRESH 'processing' row is in the way: another run holds the photo
  /// right now (or did, until iOS cut it off). Refused like [refuse], but
  /// the caller must NOT treat the photo as handled (2026-10-07).
  refuseInFlight,

  /// Existing ledger row flips back to 'processing' (stale or reclaimable).
  reclaim,

  /// No ledger row: insert a fresh 'processing' reservation.
  insert,
}

/// Port of the reserve_photo_hash decision tree (database.py:205-268, spec
/// §2.3), evaluated over a pre-read snapshot; the caller applies the decision
/// inside one transaction. [ledgerStatus] is null when no ledger row exists.
///
/// [reclaimDeliberate] maps the caller policies: a deliberate user re-add
/// reclaims {failed, skipped, deleted} (telegram_bot.py:4669-4674); the
/// automated intake passes false — strict, no reclaim (telegram_bot.py:4882).
ReserveDecision decideReservation({
  required bool hashEmpty,
  required bool mealRowExists,
  required String? ledgerStatus,
  required DateTime? ledgerLastSeenAt,
  required bool reclaimDeliberate,
  required DateTime now,
}) {
  // §2.3 step 1: empty-after-normalization hash means "no hash".
  if (hashEmpty) return ReserveDecision.allowNoop;
  // §2.3 step 2: meals-table backstop catches ledger/meal divergence.
  if (mealRowExists) return ReserveDecision.refuse;
  // §2.3 step 4: no ledger row → fresh reservation.
  if (ledgerStatus == null) return ReserveDecision.insert;
  // §2.3 step 3a: stale 'processing' rows are reclaimable — stale after
  // [appProcessingStaleAge], not the server's 6 h. An unparseable
  // last_seen_at reads as stale — a corrupt row must not block forever.
  // A FRESH one is somebody's live analysis: refused, but as IN FLIGHT,
  // so the automated paths wait in front of the photo instead of counting
  // it covered. (Only here — the backstop above is a real verdict.)
  if (ledgerStatus == IngestionStatus.processing.name) {
    final last = ledgerLastSeenAt;
    final stale = last == null ||
        // abs(): last_seen_at is a zone-less local wall clock, so after a
        // westbound flight an orphan sits HOURS in the future and would
        // never age; a row that far ahead is a moved clock, not a live run.
        now.difference(last).abs() > appProcessingStaleAge;
    return stale ? ReserveDecision.reclaim : ReserveDecision.refuseInFlight;
  }
  // §2.3 step 3b: deliberate re-send may re-log failed/skipped/deleted.
  const deliberateReclaim = {'failed', 'skipped', 'deleted'};
  if (reclaimDeliberate && deliberateReclaim.contains(ledgerStatus)) {
    return ReserveDecision.reclaim;
  }
  return ReserveDecision.refuse;
}

/// Map a meals-table row to the contract [Meal]: corrected 0/1 → bool
/// (database.py:435), analysis coerced per spec §2.2, hash normalized per
/// spec §2.2 (`(hash ?? '').trim().toLowerCase()`). A corrected that is not
/// a number (text an import before 2026-12-12 could store) reads as false:
/// the cast threw for every read of that meal's day.
Meal mealFromRow(Map<String, Object?> row) => Meal(
      id: (row['id'] as num?)?.toInt() ?? 0,
      chatId: (row['chat_id'] as num?)?.toInt() ?? localChatId,
      date: (row['date'] as String?) ?? '',
      time: switch (row['time']) {
        final String time => time,
        _ => '', // bytes, from an old import
      },
      timestamp: (row['timestamp'] as String?) ?? '',
      source: (row['source'] as String?) ?? '',
      imageHash: normalizeImageHash(row['image_hash'] as String?),
      fileId: (row['file_id'] as String?) ?? '',
      analysis: coerceStoredAnalysis(row['analysis']),
      corrected: switch (row['corrected']) {
        final num n => n != 0,
        _ => false,
      },
    );

/// Adds a meal's stored [analysis] to its [date]'s sums in [days]
/// ([MealsDao.dayIntakes]). Food only, and each number coerced and never
/// below zero: the calories are those `dailyCalorieTotals` (ui/format.dart)
/// gives for the same meals, the grams those `safeMacro` charts. [time], the
/// meal's clock as stored, gives its name its place in the day: where
/// `byMealClock` puts the meal, one without a clock last.
void addToDayIntakes(
    Map<String, DayIntake> days, String date, Map<String, dynamic> analysis,
    {String time = ''}) {
  if (!isFoodTruthy(analysis['is_food'])) return;
  num counted(String key) {
    final v = safeNumber(analysis[key]);
    return v > 0 ? v : 0;
  }

  final kcal = counted('total_calories');
  final protein = counted('total_protein_g');
  final carbs = counted('total_carbs_g');
  final fat = counted('total_fat_g');
  final day = days[date] ?? DayIntake(date: date);
  var named = day.named;
  if (storedMealName(analysis) case final name?) {
    final clock = parseClock(time);
    final minute =
        clock == null ? 24 * 60 + 1 : clock.hour * 60 + clock.minute;
    final later = named.indexWhere((meal) => meal.minute > minute);
    named = [...named]
      ..insert(later < 0 ? named.length : later, (minute: minute, name: name));
  }
  days[date] = DayIntake(
    date: date,
    kcal: day.kcal + kcal,
    proteinG: day.proteinG + protein,
    carbsG: day.carbsG + carbs,
    fatG: day.fatG + fat,
    kcalWithMacros:
        day.kcalWithMacros + (protein + carbs + fat > 0 ? kcal : 0),
    named: named,
  );
}

/// The names of a stored meal ([MealsDao.mealNames]), or null when it is not
/// food. The chain's are there while its published numbers are, as on the
/// meal's card. The restaurant on a receipt or an order, and the brand on a
/// package, are there whenever the photo named them: the AI keeps both out
/// of the meal's own name.
MealName? mealNameOf(
    int id, String date, String time, Map<String, dynamic> analysis) {
  if (!isFoodTruthy(analysis['is_food'])) return null;
  return MealName(
    id: id,
    date: date,
    time: time,
    title: storedMealName(analysis) ?? '',
    otherNames: [
      for (final item in safeFoodItems(analysis))
        if (item['name'] case final String name when name.trim().isNotEmpty)
          name.trim(),
      ...{
        ...appliedChainNames(analysis),
        for (final name in [
          cleanOrderMerchant(analysis['order_merchant']),
          for (final item in safeFoodItems(analysis)) cleanBrand(item['brand']),
        ])
          if (name.isNotEmpty) name,
      },
    ],
    kcal: analysis['total_calories'],
  );
}

/// Versioned full-export envelope (MealsDao.exportJson, spec §8): every
/// table's raw rows under a stable version so a future importer can migrate.
Map<String, dynamic> buildExportEnvelope(
  Map<String, List<Map<String, Object?>>> tables,
  DateTime exportedAt,
) =>
    <String, dynamic>{
      'format': kExportFormat,
      'version': kExportVersion,
      'exported_at': exportedAt.toIso8601String(),
      'tables': tables,
    };

/// The export format the importer accepts. Bump-tolerant on purpose: a
/// file from a NEWER app version still imports, because refusing outright
/// would strand a user moving between devices mid-upgrade. Tables this
/// version does not know are skipped, and so is a row that carries a
/// column this version lacks: importableRow refuses it whole (a key is
/// never passed to SQLite unless it names a column; APP_PORT_SPEC.md,
/// Data IMPORT). Leaving such a column out instead is decided with the
/// release that first adds a column to an export table: a column an
/// older app drops can change what the row means.
const String kExportFormat = 'calorie_tracker_export';

/// 2 since 1.7.0 (iCloud Backup): a backup file adds a `backup` header
/// before `tables` and may carry a `meal_thumbs` table
/// (services/backup/backup_format.dart). 1.6.0's importer already accepts
/// it: any version from 1 up, and only the tables it knows are read.
const int kExportVersion = 2;

/// One row of an import file ([row], its own `id` already removed) with
/// its values as this schema stores them, or null when a value does not
/// fit and the row is skipped. [columns] is the table's PRAGMA
/// table_info: each column's name in lower case → its declared type.
///
/// - Each key is written as the column it names, matched without regard
///   to case (as SQLite matches column names). A key with no column here
///   refuses the row (kExportFormat), and so do two keys that name one
///   column. Only this schema's own names reach the insert: sqflite
///   writes each key into the statement as SQL text (it quotes only SQL
///   keywords), so a key such as `date) SELECT … FROM meals --` copied
///   or rewrote every meal on the phone (hunt r3import-1, 2026-12-13).
/// - A column of a number type (INTEGER, REAL, BOOLEAN) takes null, a
///   number, true or false (1 or 0, as sqflite binds them on the phone),
///   or text that reads as a number, written as that number. Other text
///   refuses the row: SQLite kept it as text, and every later read of the
///   row threw on it (2026-12-12).
/// - A number that is not finite refuses the row: jsonDecode reads 1e999
///   as Infinity, SQLite stored it, and jsonEncode then threw on the row
///   in every export and iCloud Backup run (2026-12-12).
/// - A list or an object refuses the row, in a text column too. sqflite
///   takes null, numbers, text and bytes: on the phone it bound a list as
///   bytes, and the readers' text casts then threw (the whole Body tab,
///   or that day's meals); an object went in as the platform's printout
///   of it, or the row failed (2026-12-12).
Map<String, Object?>? importableRow(
    Map<String, Object?> row, Map<String, String> columns) {
  final kept = <String, Object?>{};
  for (final MapEntry(:key, :value) in row.entries) {
    final name = key.toLowerCase();
    final type = columns[name];
    if (type == null || kept.containsKey(name)) return null;
    var v = value;
    if (v is List || v is Map) return null;
    if (v != null && _numericAffinity(type)) {
      v = switch (v) {
        final bool b => b ? 1 : 0,
        final num n => n,
        final String s => double.tryParse(s),
        _ => null,
      };
      if (v == null) return null;
    }
    if (v is double && !v.isFinite) return null;
    kept[name] = v;
  }
  return kept;
}

/// The calendar day [value] names, a row's `date` in an import file, as
/// this schema stores a day (YYYY-MM-DD), or null when it names none and
/// the row is skipped. A month or day written without its zero
/// ('2026-9-3', a file edited by hand or made by another program) gets
/// it: every read of a day compares this text, so without it the row is
/// on no day.
String? importedDate(Object? value) {
  final m = value is String ? _yearMonthDay.firstMatch(value.trim()) : null;
  if (m == null) return null;
  final month = int.parse(m[2]!), day = int.parse(m[3]!);
  // DateTime rolls 2026-02-30 over into March; a real day stays itself.
  final date = DateTime.utc(int.parse(m[1]!), month, day);
  return date.month == month && date.day == day ? isoDate(date) : null;
}

final RegExp _yearMonthDay = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$');

/// Whether SQLite gives a column declared as [type] a number affinity
/// (INTEGER, REAL or NUMERIC: sqlite.org/datatype3.html §3.1). This
/// schema's BOOLEAN is NUMERIC.
bool _numericAffinity(String type) {
  final t = type.toUpperCase();
  if (t.contains('INT')) return true;
  return !(t.isEmpty ||
      t.contains('CHAR') ||
      t.contains('CLOB') ||
      t.contains('TEXT') ||
      t.contains('BLOB'));
}

/// jsonEncode's toEncodable for the rows of an export or backup file: a
/// number that is not finite is written as null. An import before
/// 2026-12-12 could store a file's 1e999 as Infinity, and jsonEncode
/// threw on it, so every export and iCloud Backup run failed. Anything
/// else jsonEncode cannot write still throws.
Object? exportEncodable(Object? value) {
  if (value is num && !value.isFinite) return null;
  throw JsonUnsupportedObjectError(value);
}

/// A parsed export: the per-table rows plus the stamp for the UI.
class ParsedExport {
  const ParsedExport(this.tables, this.exportedAt,
      {this.unreadable = const {}});
  final Map<String, List<Map<String, Object?>>> tables;

  /// Entries of a table that are no rows at all, by table.
  final Map<String, int> unreadable;
  final String? exportedAt;
}

/// Strictly validate an export payload — a wrong file is the ONE case
/// where import must refuse loudly, since the alternative is silently
/// writing a stranger's (or a random JSON's) rows into the food log.
/// Each refusal is an [ExportFormatException] with its [ExportRefusal], so
/// the UI can say why in the user's language.
ParsedExport parseExportEnvelope(String json) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    throw const ExportFormatException(
        ExportRefusal.notJson, 'That file is not JSON.');
  }
  if (decoded is! Map) {
    throw const ExportFormatException(ExportRefusal.notExport,
        'That file is not a CalorieTracker export.');
  }
  if (decoded['format'] != kExportFormat) {
    throw const ExportFormatException(ExportRefusal.wrongFormatTag,
        'That file is not a CalorieTracker export (wrong format tag).');
  }
  final version = decoded['version'];
  if (version is! int || version < 1) {
    throw const ExportFormatException(ExportRefusal.badVersion,
        'That export has an unusable version tag.');
  }
  final rawTables = decoded['tables'];
  if (rawTables is! Map) {
    throw const ExportFormatException(
        ExportRefusal.noTables, 'That export has no tables section.');
  }
  final tables = <String, List<Map<String, Object?>>>{};
  final unreadable = <String, int>{};
  rawTables.forEach((key, value) {
    if (key is! String || value is! List) return;
    final rows = tables[key] = [
      for (final row in value)
        if (row is Map) Map<String, Object?>.from(row),
    ];
    if (rows.length < value.length && kExportTables.contains(key)) {
      unreadable[key] = value.length - rows.length;
    }
  });
  // An export writes every table, an empty one too: without one of them
  // the file is not whole, which is not "nothing new".
  if (!kExportTables.any(tables.containsKey) &&
      !tables.containsKey('meal_thumbs')) {
    throw const ExportFormatException(
        ExportRefusal.noTables, 'That export has no tables.');
  }
  final stamp = decoded['exported_at'];
  return ParsedExport(tables, stamp is String ? stamp : null,
      unreadable: unreadable);
}
