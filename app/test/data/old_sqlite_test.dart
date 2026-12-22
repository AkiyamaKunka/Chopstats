// The app's SQL must run on the oldest phone it installs on.
//
// The app brings no SQLite of its own: sqflite uses the system's. Android 7
// (minSdk 24) has SQLite 3.9, Android 8 to 10 have 3.18 to 3.22, and 3.28
// came with Android 11
// (developer.android.com/reference/android/database/sqlite/package-summary).
// The tests run on a new SQLite that understands everything, so SQL that an
// old phone refuses with a syntax error passes here and fails there: with
// INSERT … ON CONFLICT DO UPDATE (3.24) no weight and no measurement could
// be saved on Android 7 to 10.
//
// So the statements in lib/ are searched for what SQLite learned after 3.9
// (sqlite.org/changes.html). To use one of these anyway, first raise minSdk
// to an Android version that has it, or find the older way to say it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/source_code.dart';

/// SQL that came after SQLite 3.9: its name, its version, how it looks in a
/// statement, and a statement that has it.
typedef _Newer = ({String name, String since, RegExp looks, String sample});

_Newer _newer(String name, String since, String looks, String sample) => (
      name: name,
      since: since,
      looks: RegExp(looks, caseSensitive: false, dotAll: true),
      sample: sample,
    );

final List<_Newer> _afterAndroid7 = [
  _newer('row values', '3.15',
      r'(?<!\w)\(\s*[\w.]+(\s*,\s*[\w.]+)+\s*\)\s*(=|<|>|!=|\bIN\b|\bIS\b)',
      'SELECT * FROM meals WHERE (chat_id, date) = (?, ?)'),
  _newer('PRAGMA functions', '3.16', r'\bpragma_\w+',
      "SELECT name FROM pragma_table_info('meals')"),
  _newer('TRUE and FALSE', '3.23', r'\b(TRUE|FALSE)\b',
      'SELECT * FROM meals WHERE corrected = TRUE'),
  _newer('ON CONFLICT … DO', '3.24',
      r'\bON\s+CONFLICT\b.*?\bDO\s+(NOTHING|UPDATE)\b', '''
INSERT INTO body_weight (chat_id, date, weight_kg) VALUES (?, ?, ?)
ON CONFLICT(chat_id, date) DO UPDATE SET weight_kg = excluded.weight_kg
'''),
  _newer('window functions', '3.25', r'\bOVER\s*(\(|\w)',
      'SELECT date, row_number() OVER (PARTITION BY date) FROM meals'),
  _newer('RENAME COLUMN and DROP COLUMN', '3.25 and 3.35',
      r'\b(RENAME|DROP)\s+COLUMN\b', 'ALTER TABLE meals DROP COLUMN file_id'),
  _newer('VACUUM INTO', '3.27', r'\bVACUUM\b.*?\bINTO\b', 'VACUUM INTO ?'),
  _newer('FILTER (WHERE …)', '3.30', r'\bFILTER\s*\(\s*WHERE\b',
      'SELECT count(*) FILTER (WHERE corrected = 1) FROM meals'),
  _newer('NULLS FIRST and NULLS LAST', '3.30', r'\bNULLS\s+(FIRST|LAST)\b',
      'SELECT * FROM workouts ORDER BY duration_min NULLS LAST'),
  _newer('generated columns', '3.31',
      r'\bGENERATED\s+ALWAYS\b|\)\s*(STORED|VIRTUAL)\b',
      'CREATE TABLE t (kg REAL, lb REAL AS (kg * 2.2) STORED)'),
  _newer('newer functions', '3.32 to 3.44',
      r'\b(iif|substring|ceil|ceiling|floor|sqrt|pow|power|mod|sign|trunc|'
      r'format|unixepoch|unhex|octet_length|timediff|concat|concat_ws|'
      r'string_agg)\s*\(',
      'SELECT iif(corrected, 1, 0) FROM meals'),
  _newer('JSON functions (built in since 3.38) and -> ->>', '3.38',
      r'\bjsonb?(_\w+)?\s*\(|->',
      r"SELECT json_extract(analysis, '$.total_calories') FROM meals"),
  _newer('UPDATE … FROM', '3.33',
      r'\bUPDATE\b[^;]*?\bSET\b((?!\b(SELECT|WHERE)\b|;).)*?\bFROM\b',
      'UPDATE meals SET date = t.date FROM t WHERE meals.id = t.id'),
  _newer('RETURNING', '3.35', r'\bRETURNING\b',
      'INSERT INTO meals (date) VALUES (?) RETURNING id'),
  _newer('AS MATERIALIZED', '3.35', r'\bAS\s+(NOT\s+)?MATERIALIZED\b',
      'WITH m AS MATERIALIZED (SELECT * FROM meals) SELECT * FROM m'),
  _newer('STRICT tables', '3.37',
      r'\)\s*(WITHOUT\s+ROWID\s*,\s*)?STRICT\b',
      'CREATE TABLE t (id INTEGER PRIMARY KEY) STRICT'),
  _newer('RIGHT and FULL JOIN', '3.39', r'\b(RIGHT|FULL)\s+(OUTER\s+)?JOIN\b',
      'SELECT * FROM meals FULL OUTER JOIN meal_thumbs ON id = meal_id'),
  _newer('IS DISTINCT FROM', '3.39', r'\bIS\s+(NOT\s+)?DISTINCT\s+FROM\b',
      'SELECT * FROM meals WHERE image_hash IS NOT DISTINCT FROM ?'),
];

/// What in [sql] is newer than SQLite 3.9, one line for each.
List<String> _tooNew(String sql) => [
      for (final n in _afterAndroid7)
        if (n.looks.firstMatch(sql) case final m?)
          '${n.name} (SQLite ${n.since}): ${squeezed(m[0]!)}',
    ];

void main() {
  test('the search finds each of them, in every way Dart writes a string', () {
    for (final n in _afterAndroid7) {
      expect(_tooNew(n.sample), contains(startsWith('${n.name} ')),
          reason: n.sample);
      expect(_tooNew(n.sample.toLowerCase()), contains(startsWith(n.name)));
    }
    final split = stringsOf("db.rawInsert('INSERT INTO t (a) VALUES (?) '\n"
        "    // the day's row\n"
        "    'ON CONFLICT(a) '\n"
        "    'DO NOTHING', [a]);");
    expect(split, ['INSERT INTO t (a) VALUES (?) ON CONFLICT(a) DO NOTHING']);
    expect(_tooNew(split.single), hasLength(1));
    expect(stringsOf("// 'ON CONFLICT(a) DO NOTHING'\nfinal a = 'x', b = 'y';"),
        ['x', 'y']);
  });

  test('SQL that Android 7 knows passes', () {
    for (final sql in [
      'INSERT OR IGNORE INTO data_changes (id) VALUES (1)',
      'CREATE TABLE t (a TEXT, UNIQUE(a) ON CONFLICT REPLACE)',
      'CREATE TABLE t (a TEXT, b TEXT, PRIMARY KEY (a, b)) WITHOUT ROWID',
      'WITH d AS (SELECT 1 AS n) SELECT n FROM d',
      'SELECT * FROM a LEFT JOIN b ON a.id = b.id WHERE a.id IN (?, ?)',
      'SELECT * FROM a WHERE COALESCE(b, 0) = 1 AND substr(c, 1, 7) = ?',
      'UPDATE t SET a = (SELECT b FROM u) WHERE id IN (SELECT id FROM u)',
      'CREATE TRIGGER x AFTER UPDATE ON t BEGIN DELETE FROM u; END',
    ]) {
      expect(_tooNew(sql), isEmpty, reason: sql);
    }
  });

  test('no statement in lib/ needs a newer SQLite than Android 7 has', () {
    final root = appRoot().path;
    // Running SQL takes a database, and these are the files that can have
    // one: lib/data, and whoever imports it or sqflite.
    final files = {
      for (final f in Directory('$root/lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')))
        f.path.substring(root.length + 1): f.readAsStringSync(),
    }..removeWhere((path, source) =>
        !path.startsWith('lib/data/') &&
        !source.contains('package:sqflite') &&
        !source.contains("data/db.dart'"));
    expect(
        files.keys,
        containsAll(
            ['lib/data/db.dart', 'lib/data/meals_dao_impl.dart']));

    final tooNew = [
      for (final MapEntry(key: path, value: source) in files.entries)
        for (final text in stringsOf(source))
          for (final line in _tooNew(text)) '$path: $line',
    ];
    expect(tooNew, isEmpty,
        reason: 'Android 7 to 10 answer these with a syntax error');
  });
}
