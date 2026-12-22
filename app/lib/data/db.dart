/// Database open/migration for the on-device SQLite store (spec §2).
///
/// Schema is the verbatim port of the server DDL (spec §2.1, database.py:
/// 20-156) minus the server-only `heartbeats` table (spec §2.1/§2.2: the app
/// has one clock — the device's — so heartbeats have no app role). WAL
/// journal mode and foreign keys ON match database.py:16/25.
library;

import 'dart:io' show File, FileSystemException;
import 'dart:typed_data' show Uint8List;

import 'package:sqflite/sqflite.dart';

/// v1: the full spec §2.1 table set. v2: meal_thumbs (app-only, spec §9 —
/// the server never stores thumbnails; the app keeps a tiny JPEG per photo
/// meal so history can show the picture even after the gallery original is
/// gone). v3: body_measurements (app-only, spec §9 — waist/chest/hip for
/// the Body page; the server tracks weight only). v4: data_changes and its
/// triggers (app-only, 1.7.0 iCloud Backup — a counter every write to the
/// backed-up tables bumps, whichever engine made it, so a backup run can
/// tell "nothing changed" without reading the tables). v5: near_copy_photos
/// (app-only, the near-copy rule, core/near_copy.dart — the automatic
/// photos the rule knows, by md5, with their library asset, when each was
/// taken and claimed, and which photo a near-copy stands for).
const int kSchemaVersion = 5;

const String kDatabaseFileName = 'calorie_tracker.db';

/// DDL statements, executed in order on create (spec §2.1; idempotent
/// IF NOT EXISTS mirrors database.py:20-156).
final List<String> kSchemaDdl = [
  // database.py:26-43
  '''
CREATE TABLE IF NOT EXISTS meals (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id INTEGER NOT NULL,
    date TEXT NOT NULL,
    time TEXT NOT NULL,
    timestamp TEXT NOT NULL,
    source TEXT,
    image_hash TEXT,
    file_id TEXT,
    analysis TEXT NOT NULL,
    corrected BOOLEAN DEFAULT 0
)''',
  'CREATE INDEX IF NOT EXISTS idx_chat_date ON meals(chat_id, date)',
  'CREATE INDEX IF NOT EXISTS idx_chat_hash ON meals(chat_id, image_hash)',
  // database.py:53-68
  '''
CREATE TABLE IF NOT EXISTS photo_ingestions (
    chat_id INTEGER NOT NULL,
    image_hash TEXT NOT NULL,
    first_seen_at TEXT NOT NULL,
    last_seen_at TEXT NOT NULL,
    source TEXT,
    status TEXT NOT NULL DEFAULT 'processing',
    meal_id INTEGER,
    PRIMARY KEY (chat_id, image_hash)
)''',
  '''
CREATE INDEX IF NOT EXISTS idx_photo_ingestions_status
    ON photo_ingestions(chat_id, status)''',
  // database.py:72-83 — one canonical weigh-in per user-local day
  '''
CREATE TABLE IF NOT EXISTS body_weight (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id INTEGER NOT NULL,
    date TEXT NOT NULL,
    weight_kg REAL NOT NULL,
    source TEXT DEFAULT 'manual',
    note TEXT DEFAULT '',
    logged_at TEXT NOT NULL,
    UNIQUE(chat_id, date)
)''',
  // App-only (spec §9): girth measurements for the Body page. Same
  // one-canonical-row-per-day shape as body_weight; columns nullable so a
  // day can carry any subset. The server has no equivalent table.
  '''
CREATE TABLE IF NOT EXISTS body_measurements (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id INTEGER NOT NULL,
    date TEXT NOT NULL,
    waist_cm REAL,
    chest_cm REAL,
    hip_cm REAL,
    note TEXT DEFAULT '',
    logged_at TEXT NOT NULL,
    UNIQUE(chat_id, date)
)''',
  // database.py:86-100 — append-only, multiple per day allowed
  '''
CREATE TABLE IF NOT EXISTS workouts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id INTEGER NOT NULL,
    date TEXT NOT NULL,
    workout_type TEXT DEFAULT 'strength',
    muscle_groups TEXT DEFAULT '',
    notes TEXT DEFAULT '',
    duration_min REAL,
    source TEXT DEFAULT 'manual',
    details TEXT,
    logged_at TEXT NOT NULL
)''',
  'CREATE INDEX IF NOT EXISTS idx_workouts_chat_date ON workouts(chat_id, date)',
  // database.py:104-124 — UNIQUE(chat_id, source, external_id); manual rows
  // carry NULL external_id and always insert (SQLite NULLs are distinct).
  '''
CREATE TABLE IF NOT EXISTS activities (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id INTEGER NOT NULL,
    date TEXT NOT NULL,
    activity_type TEXT DEFAULT '',
    source TEXT DEFAULT 'manual',
    active_calories REAL,
    distance_km REAL,
    duration_min REAL,
    avg_hr_bpm INTEGER,
    elevation_gain_m REAL,
    start_time TEXT,
    external_id TEXT,
    notes TEXT DEFAULT '',
    raw TEXT,
    logged_at TEXT NOT NULL,
    UNIQUE(chat_id, source, external_id)
)''',
  'CREATE INDEX IF NOT EXISTS idx_activities_chat_date ON activities(chat_id, date)',
  // database.py:127-148 — single config row per user
  '''
CREATE TABLE IF NOT EXISTS fitness_profile (
    chat_id INTEGER PRIMARY KEY,
    diet_mode TEXT,
    target_calories INTEGER,
    target_protein_g INTEGER,
    target_carbs_g INTEGER,
    target_fat_g INTEGER,
    protein_g_per_kg REAL,
    goal_weight_kg REAL,
    height_cm REAL,
    vdot REAL,
    race_distance_km REAL,
    race_time_seconds INTEGER,
    race_label TEXT,
    goal_race_date TEXT,
    plan_start_date TEXT,
    long_run_day INTEGER DEFAULT 6,
    extra TEXT,
    updated_at TEXT
)''',
  // App-only (spec §9): one small JPEG per photo meal, written by the
  // pipeline at save time from the ORIGINAL bytes. Deleted with the meal.
  '''
CREATE TABLE IF NOT EXISTS meal_thumbs (
    meal_id INTEGER PRIMARY KEY,
    jpeg BLOB NOT NULL
)''',
  // App-only (1.7.0 iCloud Backup): ONE row, two counters. Not in
  // kExportTables, so never exported or backed up.
  '''
CREATE TABLE IF NOT EXISTS data_changes (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    records INTEGER NOT NULL DEFAULT 0,
    thumbs INTEGER NOT NULL DEFAULT 0
)''',
  'INSERT OR IGNORE INTO data_changes (id, records, thumbs) VALUES (1, 0, 0)',
  ..._changeTriggers(),
  // App-only (v5, core/near_copy.dart): one row per photo the near-copy
  // rule knows, keyed like the ledger. Times are milliseconds since the
  // epoch: taken_ms is when the photo was taken, claimed_ms when an engine
  // last sent it or recorded it a near-copy (the device clock). copy_of is
  // set on a near-copy: the md5 of the first photo it copies (never itself
  // a near-copy). The meal a near-copy stands for is read from that
  // photo's ledger row when it is needed, so it follows the meal deleted
  // and logged again. No picture and nothing made from one is kept. Not in
  // kExportTables and outside the change triggers: never exported or put
  // in an iCloud Backup file. Rows go 45 days after their photo was taken
  // (nearCopyKeep), at a claim and at each launch.
  '''
CREATE TABLE IF NOT EXISTS near_copy_photos (
    chat_id INTEGER NOT NULL,
    image_hash TEXT NOT NULL,
    asset_id TEXT NOT NULL DEFAULT '',
    taken_ms INTEGER NOT NULL,
    claimed_ms INTEGER NOT NULL,
    copy_of TEXT,
    PRIMARY KEY (chat_id, image_hash)
)''',
  '''
CREATE INDEX IF NOT EXISTS idx_near_copy_photos_taken
    ON near_copy_photos(chat_id, taken_ms)''',
  '''
CREATE INDEX IF NOT EXISTS idx_near_copy_photos_copy_of
    ON near_copy_photos(chat_id, copy_of)''',
];

/// The tables whose writes bump data_changes.records are exactly the
/// export tables, so a table added to kExportTables gets its dc_ triggers
/// with no second list to update (a top-level const may name one declared
/// later).
const List<String> _recordTables = kExportTables;

/// Insert, update and delete triggers on each record table bump
/// `records`; on meal_thumbs they bump `thumbs`: 24 today (7 export
/// tables and meal_thumbs, 3 each). IF NOT EXISTS, so the upgrade path
/// re-runs them like every other statement here.
List<String> _changeTriggers() => [
      for (final (table, column) in [
        for (final t in _recordTables) (t, 'records'),
        ('meal_thumbs', 'thumbs'),
      ])
        for (final op in const ['INSERT', 'UPDATE', 'DELETE'])
          'CREATE TRIGGER IF NOT EXISTS dc_${table}_${op.toLowerCase()} '
              'AFTER $op ON $table BEGIN '
              'UPDATE data_changes SET $column = $column + 1 WHERE id = 1; '
              'END',
    ];

/// Table names included in the full export (spec §8: exportJson covers all
/// tables; order is the DDL order for a stable envelope).
const List<String> kExportTables = [
  'meals',
  'photo_ingestions',
  'body_weight',
  'body_measurements',
  'workouts',
  'activities',
  'fitness_profile',
];

/// Open (creating/migrating as needed) a database at [path], or the default
/// on-device location when null. Exposed with an explicit path so tests and
/// tools can target a temp file.
Future<Database> openAppDatabase({String? path}) async {
  final dbPath = path ?? await _appDatabasePath();
  return databaseFactory.openDatabase(
    dbPath,
    options: OpenDatabaseOptions(
      version: kSchemaVersion,
      // Two isolates share this database (foreground app + the WorkManager
      // backfill isolate) through ONE static native handle (sqflite
      // singleInstance). If either isolate dies between BEGIN and COMMIT
      // (WorkManager's 10-min hard stop, EMUI kill), the handle's
      // transaction state wedges and every later operation queues forever.
      // This flag makes the NEXT open issue the healing ROLLBACK — release
      // builds default it to false, which would freeze the app on every
      // warm start after a mid-transaction kill, with no recovery path.
      rollbackActiveTransactionOnOpen: true,
      // database.py:16 — foreign keys ON.
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, version) async {
        for (final ddl in kSchemaDdl) {
          await db.execute(ddl);
        }
      },
      // Every DDL statement is IF NOT EXISTS, so upgrade = re-run the list;
      // v(n) → v(n+1) only ever ADDS tables/indexes.
      onUpgrade: (db, oldVersion, newVersion) async {
        for (final ddl in kSchemaDdl) {
          await db.execute(ddl);
        }
      },
      // database.py:25 — WAL journal mode. The pragma answers with a row,
      // so it is run as a query.
      onOpen: (db) => db.rawQuery('PRAGMA journal_mode = WAL'),
    ),
  );
}

Future<String> _appDatabasePath() async =>
    '${await getDatabasesPath()}/$kDatabaseFileName';

Future<Database>? _singleton;

/// Process-wide singleton database handle; the memoized future prevents a
/// double-open when two callers race the first access. An open that failed
/// is not kept: the next call opens the file anew, so a phone that had no
/// room for it needs no force-quit once it has.
Future<Database> appDatabase() => _singleton ??= _openSingleton();

Future<Database> _openSingleton() async {
  try {
    return await openAppDatabase();
  } catch (_) {
    _singleton = null;
    rethrow;
  }
}

/// Whether [error] says that the phone's storage is full: SQLite's
/// SQLITE_FULL (13) for the log, the system's ENOSPC (28) for a file.
bool isStorageFull(Object error) => switch (error) {
      DatabaseException() => error.getResultCode() == 13,
      FileSystemException() => error.osError?.errorCode == 28,
      _ => false,
    };

/// The app's start could not open the food log (openFoodLog in
/// meals_dao_impl.dart). Its text is the [cause]'s.
class FoodLogNotOpened implements Exception {
  const FoodLogNotOpened(this.cause, {required this.storageFull});

  /// What the database threw.
  final Object cause;

  /// The phone's storage is full, so the log opens once there is room.
  final bool storageFull;

  @override
  String toString() => '$cause';
}

/// Whether [error], which ended the opening of the log, is for want of
/// room. SQLite says so only for a write; when it finds no 32 KB for its
/// -shm file it says "disk I/O error". So 64 KB are written beside the log
/// and deleted again. Never throws.
Future<bool> noRoomForLog(Object error) async {
  if (isStorageFull(error)) return true;
  File? probe;
  try {
    probe = File('${await _appDatabasePath()}.probe');
    await probe.writeAsBytes(Uint8List(64 * 1024), flush: true);
    return false;
  } catch (e) {
    return isStorageFull(e);
  } finally {
    try {
      await probe?.delete();
    } catch (_) {
      // Never written.
    }
  }
}

// (No reset hook: tests open temp/in-memory databases through
// openAppDatabase(path:) instead of touching the singleton. A hook whose
// name promises a test contract but has no caller invites someone to
// build on it.)
