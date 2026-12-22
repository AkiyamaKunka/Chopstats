// MealsDao.dayIntakes against real SQLite: each day's food meals, added up.
//
// History reads its numbers from here, for 7 days or for every meal ever
// logged, so the sums must be the ones the rest of the app shows for the
// same meals (dailyCalorieTotals), whatever an import stored; a long log is
// read in pages, and no meal may fall between two of them or be counted in
// both; and the answer kept from the last read must never outlive a write.
import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:math' show Random;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/ui/format.dart'
    show dailyCalorieTotals, isFoodMeal, safeMacro;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/fake_meals_dao.dart';

/// The database, noting each query (table and rows answered) and calling
/// [afterRead] once a page of meals is read, before the next one is asked
/// for: where another engine's write can land.
class _WatchedDb implements Database {
  _WatchedDb(this._db);
  final Database _db;
  final List<(String, int)> reads = [];
  Future<void> Function()? afterRead;

  Iterable<int> get mealPages => [
        for (final (table, rows) in reads)
          if (table == 'meals') rows,
      ];

  @override
  Future<List<Map<String, Object?>>> query(String table,
      {bool? distinct,
      List<String>? columns,
      String? where,
      List<Object?>? whereArgs,
      String? groupBy,
      String? having,
      String? orderBy,
      int? limit,
      int? offset}) async {
    final rows = await _db.query(table,
        distinct: distinct,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        groupBy: groupBy,
        having: having,
        orderBy: orderBy,
        limit: limit,
        offset: offset);
    reads.add((table, rows.length));
    if (table == 'meals') await afterRead?.call();
    return rows;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late _WatchedDb watched;

  /// The reader under test, and the engine that writes beside it.
  late SqfliteMealsDao dao;
  late SqfliteMealsDao writer;

  setUp(() async {
    db = await openAppDatabase(path: inMemoryDatabasePath);
    watched = _WatchedDb(db);
    dao = SqfliteMealsDao(watched);
    writer = SqfliteMealsDao(db);
  });
  tearDown(() => db.close());

  Map<String, Object?> row(String date, Object? analysis, {int chat = 1}) => {
        'chat_id': chat,
        'date': date,
        'time': '12:00 PM',
        'timestamp': '${date}T12:00:00.000',
        'source': 'app_photo',
        'image_hash': '',
        'file_id': '',
        'analysis': analysis is String ? analysis : jsonEncode(analysis),
      };

  Map<String, Object?> food(num kcal,
          {num? protein, num? carbs, num? fat, Object? isFood = true}) =>
      {
        'is_food': isFood,
        'total_calories': kcal,
        'total_protein_g': ?protein,
        'total_carbs_g': ?carbs,
        'total_fat_g': ?fat,
      };

  Future<int> insert(String date, Object? analysis, {int chat = 1}) =>
      db.insert('meals', row(date, analysis, chat: chat));

  Future<void> insertAll(Iterable<Map<String, Object?>> rows) async {
    final batch = db.batch();
    for (final r in rows) {
      batch.insert('meals', r);
    }
    await batch.commit(noResult: true);
  }

  Map<String, num> kcalOf(Iterable<DayIntake> days) =>
      {for (final d in days) d.date: d.kcal};

  test('adds up each day\'s food meals: calories, protein, carbs and fat',
      () async {
    await insert('2026-12-03', food(500, protein: 20, carbs: 60, fat: 15));
    await insert('2026-12-04', food(300, protein: 10.5, carbs: 30, fat: 5));
    await insert('2026-12-04', food(250));
    await insert('2026-12-04', food(200, protein: 5, carbs: 20.25, fat: 7));

    final days = await dao.dayIntakes(from: '2026-12-01', to: '2026-12-31');
    expect(days.map((d) => d.date), ['2026-12-03', '2026-12-04']);
    final friday = days.last;
    expect(friday.kcal, 750);
    expect(friday.proteinG, 15.5);
    expect(friday.carbsG, 50.25);
    expect(friday.fatG, 12);
    expect(friday.kcalWithMacros, 500,
        reason: 'the 250 kcal meal was stored with calories only');
  });

  test('both bounds are days it reads, and no bound reads them all', () async {
    for (final d in ['1970-01-01', '2026-12-01', '2026-12-04', '2062-05-06']) {
      await insert(d, food(100));
    }
    Future<List<String>> dates({String? from, String? to}) async =>
        [for (final d in await dao.dayIntakes(from: from, to: to)) d.date];
    expect(await dates(from: '2026-12-01', to: '2026-12-04'),
        ['2026-12-01', '2026-12-04']);
    expect(await dates(from: '2026-12-04'), ['2026-12-04', '2062-05-06']);
    expect(await dates(to: '2026-12-01'), ['1970-01-01', '2026-12-01']);
    expect(await dates(),
        ['1970-01-01', '2026-12-01', '2026-12-04', '2062-05-06']);
  });

  test('whatever an import stored, the calories are the ones every other '
      'screen adds up', () async {
    const day = '2026-12-04';
    await insertAll([
      row(day, food(400, protein: 10)),
      // Numbers as text, below zero, too large or not finite.
      row(day, {'is_food': true, 'total_calories': '500'}),
      row(day, food(-900, protein: -30, carbs: 12)),
      row(day, food(2e9, fat: 4)),
      row(day, '{"is_food": true, "total_calories": 1e999}'),
      row(day, {'is_food': true, 'total_calories': true}),
      row(day, {'is_food': true}),
      // Python's truthiness decides what is food.
      row(day, food(30, isFood: 1)),
      row(day, food(40, isFood: 'yes')),
      row(day, food(5000, isFood: false)),
      row(day, food(6000, isFood: 0)),
      row(day, food(7000, isFood: null)),
      // Not an analysis at all.
      row(day, '{"is_food": true, "total_cal'),
      row(day, '[1, 2]'),
      row(day, ''),
      // Dates an import kept as they were.
      row('2026-12-5', food(70)),
      row('2026-02-30', food(80)),
      row('sometime', food(90)),
      row('', food(60)),
      // Another chat's meal is nobody's here.
      row(day, food(9999), chat: 2),
    ]);

    final all = await writer.mealsBetween('', '\u{10FFFF}');
    expect(kcalOf(await dao.dayIntakes()), dailyCalorieTotals(all));
    expect(kcalOf(await dao.dayIntakes(from: day, to: day)),
        {day: 470});
    expect(dailyCalorieTotals(await writer.mealsBetween(day, day)), {day: 470});

    final friday = (await dao.dayIntakes(from: day, to: day)).single;
    final meals =
        (await writer.mealsBetween(day, day)).where(isFoodMeal).toList();
    for (final (key, got) in [
      ('total_protein_g', friday.proteinG),
      ('total_carbs_g', friday.carbsG),
      ('total_fat_g', friday.fatG),
    ]) {
      expect(got, meals.fold<num>(0, (a, m) => a + safeMacro(m.analysis, key)),
          reason: key);
    }
  });

  test('a day whose meals are all not food is no day', () async {
    await insert('2026-12-04', food(500, isFood: false));
    expect(await dao.dayIntakes(), isEmpty);
  });

  test('a date an import stored as bytes is passed over, as every other '
      'read does', () async {
    await insert('2026-12-04', food(500));
    await db.rawInsert(
        'INSERT INTO meals (chat_id, date, time, timestamp, analysis) '
        "VALUES (1, x'0102', '', '', '{\"is_food\": true}')");
    expect(kcalOf(await dao.dayIntakes()), {'2026-12-04': 500});
  });

  test('6,000 meals are read in pages, each meal once', () async {
    // Three years: five or six meals a day, and one day with 700, so that
    // several pages end in the middle of a day and three inside one day.
    final first = DateTime(2023, 12, 13);
    final rows = <Map<String, Object?>>[];
    final want = <String, num>{};
    for (var i = 0; i < 5300; i++) {
      final d = DateTime(first.year, first.month, first.day + i * 1095 ~/ 5300);
      final date = d.toIso8601String().substring(0, 10);
      rows.add(row(date, food(1 + i % 97)));
      want[date] = (want[date] ?? 0) + 1 + i % 97;
    }
    for (var i = 0; i < 700; i++) {
      rows.add(row('2025-06-15', food(3)));
    }
    want['2025-06-15'] = want['2025-06-15']! + 2100;
    // Stored out of order, as an import leaves them.
    rows.shuffle(Random(7));
    await insertAll(rows);

    expect(kcalOf(await dao.dayIntakes()), want);
    expect(watched.mealPages.reduce((a, b) => a + b), 6000);
    expect(watched.mealPages.every((n) => n <= 250), isTrue,
        reason: '${watched.mealPages}: one read of 6,000 analyses would hold '
            'up the page that waits for it');
  });

  test('a number of meals that fills its last page is read to the end',
      () async {
    await insertAll([for (var i = 0; i < 500; i++) row('2026-12-04', food(1))]);
    expect(kcalOf(await dao.dayIntakes()), {'2026-12-04': 500});
  });

  test('asked again with nothing written, it reads no meal', () async {
    await insert('2026-12-04', food(500));
    final first = await dao.dayIntakes(from: '2026-12-01');
    watched.reads.clear();
    expect(await dao.dayIntakes(from: '2026-12-01'), same(first));
    expect(watched.mealPages, isEmpty);

    // Other bounds are another question.
    expect(kcalOf(await dao.dayIntakes()), {'2026-12-04': 500});
    expect(watched.mealPages, isNotEmpty);
  });

  test('asked twice at once, it reads each meal once, and both get the answer',
      () async {
    // Closing a day's page does that: the meals-changed signal reloads
    // History, and so does the return to it.
    await insertAll([for (var i = 0; i < 600; i++) row('2026-12-04', food(1))]);
    final answers = await Future.wait([dao.dayIntakes(), dao.dayIntakes()]);
    expect(watched.mealPages, [250, 250, 100]);
    expect(answers.map(kcalOf), everyElement({'2026-12-04': 600}));
  });

  test('other dates asked for at the same time are a read of their own',
      () async {
    for (final d in ['2026-12-03', '2026-12-04', '2026-12-05']) {
      await insert(d, food(100));
    }
    final answers = await Future.wait([
      dao.dayIntakes(from: '2026-12-03', to: '2026-12-04'),
      dao.dayIntakes(from: '2026-12-04', to: '2026-12-04'),
      dao.dayIntakes(from: '2026-12-04'),
      dao.dayIntakes(),
    ]);
    expect(answers.map((days) => days.map((d) => d.date)), [
      ['2026-12-03', '2026-12-04'],
      ['2026-12-04'],
      ['2026-12-04', '2026-12-05'],
      ['2026-12-03', '2026-12-04', '2026-12-05'],
    ]);
  });

  test('asked again once a meal is written, it does not take the answer of the '
      'read still under way', () async {
    await insertAll([for (var i = 0; i < 300; i++) row('2026-12-04', food(1))]);
    // Once the first read has its last page, a meal is logged and the log is
    // asked for again.
    late Future<List<DayIntake>> second;
    var pages = 0;
    watched.afterRead = () async {
      if (++pages != 2) return;
      await insert('2026-12-05', food(7));
      second = dao.dayIntakes();
    };
    const both = {'2026-12-04': 300, '2026-12-05': 7};
    expect(kcalOf(await dao.dayIntakes()), both);
    expect(kcalOf(await second), both);
  });

  test('a read that fails fails for everyone who waits for it, and the next '
      'one reads again', () async {
    await insert('2026-12-04', food(500));
    watched.afterRead = () async => throw StateError('disk I/O error');
    final reads = [dao.dayIntakes(), dao.dayIntakes()];
    for (final read in reads) {
      unawaited(read.then((_) {}, onError: (Object _) {}));
    }
    for (final read in reads) {
      await expectLater(read, throwsStateError);
    }
    watched.afterRead = null;
    expect(kcalOf(await dao.dayIntakes()), {'2026-12-04': 500});
  });

  test('any write drops the kept answer, whoever makes it', () async {
    final id = await insert('2026-12-04', food(500));
    expect(kcalOf(await dao.dayIntakes()), {'2026-12-04': 500});

    await writer.updateMealAnalysis(id, food(450).cast<String, dynamic>());
    expect(kcalOf(await dao.dayIntakes()), {'2026-12-04': 450});

    await writer.updateMealFields(id, date: '2026-12-03');
    expect(kcalOf(await dao.dayIntakes()), {'2026-12-03': 450});

    await insert('2026-12-04', food(100));
    expect(kcalOf(await dao.dayIntakes()),
        {'2026-12-03': 450, '2026-12-04': 100});

    await writer.deleteMeal(id);
    expect(kcalOf(await dao.dayIntakes()), {'2026-12-04': 100});
  });

  test('without its change counter it reads every time', () async {
    await db.delete('data_changes');
    await insert('2026-12-04', food(500));
    expect(kcalOf(await dao.dayIntakes()), {'2026-12-04': 500});
    await insert('2026-12-05', food(100));
    expect(kcalOf(await dao.dayIntakes()),
        {'2026-12-04': 500, '2026-12-05': 100});
  });

  test('a meal moved while the pages are read is counted once', () async {
    // The meal is on the last day when the first page is read, and on the
    // first day before the second is: read once, it would be on neither.
    await insertAll([
      for (var i = 0; i < 400; i++) row('2026-12-01', food(1)),
    ]);
    final moved = await insert('2026-12-20', food(500));
    var moves = 0;
    watched.afterRead = () async {
      if (moves++ > 0) return;
      await db.update('meals', {'date': '2026-11-01'},
          where: 'id = ?', whereArgs: [moved]);
    };
    expect(kcalOf(await dao.dayIntakes()),
        {'2026-11-01': 500, '2026-12-01': 400});
  });

  test('a log that never stops changing is still answered, and that answer '
      'is not kept', () async {
    await insert('2026-12-04', food(500));
    watched.afterRead = () => insert('2026-12-05', food(1));
    expect((await dao.dayIntakes()).first.kcal, 500);
    expect(watched.mealPages, hasLength(3));

    watched.afterRead = null;
    expect(kcalOf(await dao.dayIntakes()),
        {'2026-12-04': 500, '2026-12-05': 3});
  });

  test('the tests\' fake answers the same', () async {
    await insertAll([
      row('2026-12-05', food(300, protein: 10, carbs: 30, fat: 5)),
      row('2026-12-04', food(500, protein: 20)),
      row('2026-12-04', food(250)),
      row('2026-12-04', food(900, isFood: false)),
      row('2026-12-5', food(70)),
    ]);
    final fake = BaseFakeDao();
    (await writer.mealsBetween('', '\u{10FFFF}')).forEach(fake.put);

    List<Object> plain(List<DayIntake> days) => [
          for (final d in days)
            (d.date, d.kcal, d.proteinG, d.carbsG, d.fatG, d.kcalWithMacros),
        ];
    expect(plain(await fake.dayIntakes()), plain(await dao.dayIntakes()));
    expect(plain(await fake.dayIntakes(from: '2026-12-05', to: '2026-12-31')),
        plain(await dao.dayIntakes(from: '2026-12-05', to: '2026-12-31')));
  });
}
