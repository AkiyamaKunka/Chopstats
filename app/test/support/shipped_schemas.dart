/// The database schemas the app shipped with, word for word, so an
/// upgrade can be tested from what a phone really has: 1.6.0's (schema v3,
/// tag v1.6.0) and 1.8.0's (schema v4, tag v1.8.0: the iCloud Backup
/// change counter of 1.7.0, unchanged since). Copied from app/lib/data/
/// db.dart at those tags; never edit them to follow a later schema.
library;

/// app/lib/data/db.dart kSchemaDdl at tag v1.6.0 (kSchemaVersion 3).
const List<String> schemaDdlAt160 = [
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
];

/// app/lib/data/db.dart kSchemaDdl at tag v1.8.0 (kSchemaVersion 4).
final List<String> schemaDdlAt180 = [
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
  ..._changeTriggersAt180(),
];

const List<String> _recordTablesAt180 = [
  'meals',
  'photo_ingestions',
  'body_weight',
  'body_measurements',
  'workouts',
  'activities',
  'fitness_profile',
];

List<String> _changeTriggersAt180() => [
      for (final (table, column) in [
        for (final t in _recordTablesAt180) (t, 'records'),
        ('meal_thumbs', 'thumbs'),
      ])
        for (final op in const ['INSERT', 'UPDATE', 'DELETE'])
          'CREATE TRIGGER IF NOT EXISTS dc_${table}_${op.toLowerCase()} '
              'AFTER $op ON $table BEGIN '
              'UPDATE data_changes SET $column = $column + 1 WHERE id = 1; '
              'END',
    ];
