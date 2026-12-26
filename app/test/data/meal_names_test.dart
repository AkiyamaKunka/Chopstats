// MealsDao.mealNames against real SQLite: what History's Search looks
// through. Every food meal's names, newest first, whatever an import stored;
// a long log is read in pages, and no meal is listed twice or lost when one
// is moved meanwhile.
import 'dart:convert';
import 'dart:math' show Random;
import 'dart:typed_data' show Uint8List;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_search.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/assist_fixtures.dart';
import '../support/fake_meals_dao.dart';
import '../support/watched_db.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late WatchedDb watched;

  /// The reader under test, and the engine that writes beside it.
  late SqfliteMealsDao dao;
  late SqfliteMealsDao writer;

  setUp(() async {
    db = await openAppDatabase(path: inMemoryDatabasePath);
    watched = WatchedDb(db);
    dao = SqfliteMealsDao(watched);
    writer = SqfliteMealsDao(db);
  });
  tearDown(() => db.close());

  Map<String, Object?> row(Object? analysis,
          {String date = '2026-12-04',
          String time = '12:00 PM',
          int chat = 1}) =>
      {
        'chat_id': chat,
        'date': date,
        'time': time,
        'timestamp': '${date}T12:00:00.000',
        'source': 'app_photo',
        'image_hash': '',
        'file_id': '',
        'analysis': analysis is String ? analysis : jsonEncode(analysis),
      };

  Map<String, Object?> food(Object? name,
          {Object? items, Object? kcal = 500}) =>
      {
        'is_food': true,
        'meal_description': name,
        'food_items': items ?? const [],
        'total_calories': kcal,
      };

  Future<int> insert(Object? analysis,
          {String date = '2026-12-04', String time = '12:00 PM'}) =>
      db.insert('meals', row(analysis, date: date, time: time));

  Future<void> insertAll(Iterable<Map<String, Object?>> rows) async {
    final batch = db.batch();
    for (final r in rows) {
      batch.insert('meals', r);
    }
    await batch.commit(noResult: true);
  }

  Future<List<String>> titles() async =>
      [for (final m in await dao.mealNames()) m.title];

  test('a clock stored as bytes by an old import is no clock, and keeps no '
      'meal from Search or from its day', () async {
    await insert(food('Soup'));
    await db.insert('meals',
        {...row(food('Rice')), 'time': Uint8List.fromList(const [1, 2])});
    expect(await titles(), ['Soup', 'Rice']);
    expect((await dao.dayIntakes()).single.names, ['Soup', 'Rice']);
    expect(
        [for (final m in await dao.mealsBetween('2026-12-04', '2026-12-04')) m.time],
        unorderedEquals(['12:00 PM', '']));
  });

  test('a meal\'s name, its foods\' names, its day, clock and calories',
      () async {
    final id = await insert(
        food(' Lunch set ', kcal: 910, items: [
          {'name': 'Shoyu ramen, small', 'estimated_calories': 600},
          {'name': 'Boiled egg'},
        ]),
        time: '12:42 PM');
    final meal = (await dao.mealNames()).single;
    expect(meal.id, id);
    expect((meal.date, meal.time), ('2026-12-04', '12:42 PM'));
    expect(meal.title, 'Lunch set');
    expect(meal.otherNames, ['Shoyu ramen, small', 'Boiled egg']);
    expect(meal.kcal, 910);
  });

  test('its restaurant\'s names too, while the published numbers are in use',
      () async {
    await insert(appliedBigMac(), time: '01:00 PM');
    // Another number than the one applied: no longer McDonald's own.
    await insert({...appliedBigMac(), 'total_calories': 700},
        time: '12:00 PM');
    await insert(suggestedBigMac(), time: '11:00 AM');
    expect([for (final m in await dao.mealNames()) m.otherNames], [
      ['Big Mac', "McDonald's", '麦当劳'],
      // The brand on the package stays.
      ['Big Mac', "McDonald's"],
      ['Big Mac', "McDonald's"],
    ]);
  });

  test('the restaurant on a receipt and the brand on a package, once each, '
      'whether or not any published numbers are in use', () async {
    await insert({
      ...food('Chicken burrito bowl', items: [
        {'name': 'Burrito bowl', 'brand': 'Chipotle'},
        {'name': 'Iced latte', 'brand': ' Starbucks '},
        {'name': 'Cold brew', 'brand': 'Starbucks'},
        {'name': 'Water', 'brand': 42},
      ]),
      'order_merchant': 'Chipotle',
    });
    final meals = await dao.mealNames();
    expect(meals.single.otherNames, [
      'Burrito bowl', 'Iced latte', 'Cold brew', 'Water', //
      'Chipotle', 'Starbucks',
    ]);
    final query = MealQuery('chipotle');
    expect(query.matches(meals.single), isTrue);
    expect(query.why(meals.single), ['Chipotle'],
        reason: 'what its row says it was found by');
    expect(MealQuery('starbucks latte').matches(meals.single), isTrue);
  });

  test('a restaurant the chain table no longer holds, by the name its numbers '
      'were stored with', () async {
    final meal = appliedBigMac();
    final assist = {
      ...meal['assist'] as Map,
      'chain_key': 'no_such_chain',
      'brand_name': 'Hank’s Burgers',
    };
    await insert({...meal, 'assist': assist});
    final found = (await dao.mealNames()).where(MealQuery('hanks').matches);
    expect(found.single.otherNames,
        ['Big Mac', 'Hank’s Burgers', "McDonald's"], reason: 'and its brand');
  });

  test('no name is none: missing, blank or the placeholder Edit meal stores',
      () async {
    await insertAll([
      row({'is_food': true}),
      row(food('')),
      row(food('  ')),
      row(food('Meal')),
      row(food(null)),
      row(food(42)),
      row(food(['Ramen'])),
    ]);
    expect(await titles(), List.filled(7, ''));
    // Still found by its food.
    await insert(food('Meal', items: [
      {'name': 'Fried rice'}
    ]));
    final found = (await dao.mealNames()).where(MealQuery('rice').matches);
    expect(found.single.otherNames, ['Fried rice']);
    expect((await dao.mealNames()).where(MealQuery('meal').matches), isEmpty);
  });

  test('newest first: by day, then by the meal\'s clock, not by when it was '
      'added', () async {
    await insert(food('Friday dinner'), time: '07:10 PM');
    await insert(food('Thursday lunch'), date: '2026-12-03', time: '12:10 PM');
    await insert(food('Friday breakfast'), time: '08:00 AM');
    await insert(food('Friday, no clock'), time: '');
    await insert(food('Friday, after midnight'), time: '12:30 AM');
    await insert(food('Friday lunch'), time: '12:15 PM');
    await insert(food('Friday lunch, added later'), time: '12:15 PM');
    await insert(food('Last year'), date: '2025-12-05', time: '11:59 PM');
    expect(await titles(), [
      'Friday dinner',
      'Friday lunch, added later',
      'Friday lunch',
      'Friday breakfast',
      'Friday, after midnight',
      'Friday, no clock',
      'Thursday lunch',
      'Last year',
    ]);
  });

  test('Chinese the server exported as \\u escapes is found as it is typed',
      () async {
    const stored = r'{"is_food": true, "meal_description": '
        r'"\u7ea2\u70e7\u725b\u8089\u9762", "food_items": '
        r'[{"name": "\u5364\u86cb"}]}';
    await insert(stored);
    final meals = await dao.mealNames();
    expect(meals.where(MealQuery('牛肉面').matches), hasLength(1));
    expect(meals.where(MealQuery('卤蛋').matches), hasLength(1));
    expect(meals.where(MealQuery('u725b').matches), isEmpty);
    expect(meals.where(MealQuery('name').matches), isEmpty,
        reason: 'what a meal is stored under is no part of its names');
  });

  test('whatever an import stored, it reads on; what is not food stays out',
      () async {
    await insertAll([
      row(food('Ramen')),
      // Not an analysis at all, or not food.
      row('{"is_food": true, "meal_desc'),
      row('[1, 2]'),
      row(''),
      row({...food('Cat photo'), 'is_food': false}),
      row({...food('Receipt'), 'is_food': null}),
      // Another chat's meal is nobody's here.
      row(food('Another chat'), chat: 2),
      // Foods in any shape.
      row(food('Soup', items: 'noodles')),
      row(food('Soup', items: {'name': 'noodles'})),
      row(food('Soup', items: [
        null,
        7,
        'noodles',
        ['name', 'noodles'],
        <String, Object?>{},
        {'name': null},
        {'name': 7},
        {'name': '  '},
        {
          'name': {'en': 'noodles'}
        },
        {'name': ' Udon '},
      ])),
      // An assist block in no known shape.
      for (final assist in [
        7,
        'applied',
        ['applied'],
        {'v': 2},
        {'v': 2, 'status': 'applied'},
        {'v': 2, 'status': 'applied', 'chain_key': 7, 'matches': 7},
        {'v': 2, 'status': 'applied', 'chain_key': 'kfc', 'matches': []},
        {
          'v': 2,
          'status': 'applied',
          'chain_key': 'kfc',
          'matches': [null]
        },
      ])
        row({...food('Soup'), 'assist': assist}),
      // A day and a clock that are none.
      row(food('Someday'), date: 'sometime', time: 'noon'),
      row(food('No day'), date: '', time: ''),
    ]);
    final meals = await dao.mealNames();
    expect({for (final m in meals) m.title},
        {'Ramen', 'Soup', 'Someday', 'No day'});
    expect(meals.where((m) => m.title == 'Soup'), hasLength(11));
    expect({for (final m in meals) ...m.otherNames}, {'Udon'});
  });

  test('calories as they are stored: what is shown for them is the page\'s',
      () async {
    for (final (i, stored) in [910, 512.5, 0, null, '910', '约910'].indexed) {
      await insert(food('Ramen', kcal: stored), time: '0${i + 1}:00 PM');
      expect((await dao.mealNames()).first.kcal, stored, reason: '$stored');
    }
  });

  test('6,000 meals are read in pages, each meal once', () async {
    // Three years: five or six meals a day, and one day with 700, so that
    // several pages end in the middle of a day and three inside one day.
    final first = DateTime(2023, 12, 13);
    final rows = [
      for (var i = 0; i < 5300; i++)
        row(food('Meal no. $i'),
            date: DateTime(
                    first.year, first.month, first.day + i * 1095 ~/ 5300)
                .toIso8601String()
                .substring(0, 10)),
      for (var i = 5300; i < 6000; i++)
        row(food('Meal no. $i'), date: '2025-06-15'),
      // Stored out of order, as an import leaves them.
    ]..shuffle(Random(7));
    await insertAll(rows);

    final meals = await dao.mealNames();
    expect({for (final m in meals) m.title},
        {for (var i = 0; i < 6000; i++) 'Meal no. $i'});
    expect(meals, hasLength(6000));
    for (var i = 1; i < meals.length; i++) {
      expect(meals[i].date.compareTo(meals[i - 1].date), lessThanOrEqualTo(0));
    }
    expect(watched.mealPages.reduce((a, b) => a + b), 6000);
    expect(watched.mealPages.every((n) => n <= 250), isTrue,
        reason: '${watched.mealPages}');
  });

  test('a meal moved while the pages are read is listed once, on its new day',
      () async {
    // On the first day while the first page is read, and on the last before
    // the second is: read once, it would be listed on both.
    final moved = await insert(food('Moved'), date: '2026-11-01');
    await insertAll([
      for (var i = 0; i < 400; i++) row(food('Ramen'), date: '2026-12-01'),
    ]);
    var moves = 0;
    watched.afterRead = () async {
      if (moves++ > 0) return;
      await writer.updateMealFields(moved, date: '2026-12-20');
    };
    final meals = await dao.mealNames();
    expect(meals, hasLength(401));
    expect((meals.first.title, meals.first.date), ('Moved', '2026-12-20'));
  });

  test('a meal moved back meanwhile, past the pages still to come, is not lost',
      () async {
    final moved = await insert(food('Moved'), date: '2026-12-20');
    await insertAll([
      for (var i = 0; i < 400; i++) row(food('Ramen'), date: '2026-12-01'),
    ]);
    var moves = 0;
    watched.afterRead = () async {
      if (moves++ > 0) return;
      await writer.updateMealFields(moved, date: '2026-11-01');
    };
    final meals = await dao.mealNames();
    expect(meals, hasLength(401));
    expect((meals.last.title, meals.last.date), ('Moved', '2026-11-01'));
  });

  test('a log that never stops changing is still answered, no meal twice',
      () async {
    final moved = await insert(food('Moved'), date: '2026-11-01');
    await insertAll([
      for (var i = 0; i < 400; i++) row(food('Ramen'), date: '2026-12-01'),
    ]);
    // Between any two pages it moves to the other end of the log.
    var there = false;
    watched.afterRead = () async {
      there = !there;
      await writer.updateMealFields(moved,
          date: there ? '2026-12-20' : '2026-11-01');
    };
    final meals = await dao.mealNames();
    expect({for (final m in meals) m.id}, hasLength(meals.length));
    expect(watched.mealPages.length, lessThanOrEqualTo(6),
        reason: 'three reads of two pages at most');
  });

  test('asked again with nothing changed, the log is not read again',
      () async {
    final id = await insert(food('Ramen'));
    expect(await titles(), ['Ramen']);
    watched.reads.clear();
    // The list is the caller's own to sort or empty.
    (await dao.mealNames()).clear();
    expect(await titles(), ['Ramen']);
    expect(watched.mealPages, isEmpty);
    // Any engine's write counts.
    await writer.deleteMeal(id);
    await insert(food('Soup'));
    expect(await titles(), ['Soup']);
  });

  test('a read that fails says so', () async {
    await insert(food('Ramen'));
    watched.afterRead = () async => throw StateError('disk I/O error');
    await expectLater(dao.mealNames(), throwsStateError);
  });

  test('the tests\' fake answers the same', () async {
    final fake = BaseFakeDao();
    for (final (date, time, analysis) in [
      ('2026-12-03', '07:10 PM', food('Tonkotsu ramen', kcal: 780)),
      ('2026-12-04', '08:00 AM', food('Meal', kcal: null)),
      ('2026-12-04', '12:42 PM', appliedBigMac()),
      ('2026-12-04', '01:00 PM', {...food('Cat photo'), 'is_food': false}),
    ]) {
      final id = await insert(analysis, date: date, time: time);
      fake.meals.add(Meal(
          id: id,
          date: date,
          time: time,
          timestamp: '',
          source: MealSource.appPhoto,
          analysis: analysis.cast<String, dynamic>()));
    }
    List<Object?> shown(MealName m) =>
        [m.id, m.date, m.time, m.title, m.otherNames, m.kcal];
    final meals = await dao.mealNames();
    expect(meals, hasLength(3));
    expect([for (final m in await fake.mealNames()) shown(m)],
        [for (final m in meals) shown(m)]);
  });
}
