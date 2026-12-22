// Quick check, the arithmetic (core/meal_check_logic.dart). The user says
// what a photo cannot show: how much they ate, how much oil went in, how
// sweet the drink was. What must hold:
//   * every choice is worked out from the whole meal as the AI counted it,
//     so choices never add up, and the first choice brings the stored
//     values back exactly;
//   * a number the user typed, or a chain published, is never moved, and an
//     old block never writes over a newer number: it speaks for the foods
//     that still are as it wrote them (more in meal_check_edits_test.dart);
//   * nothing is offered where the reply contradicts itself, nor where a
//     block has anything wrong in it.
import 'dart:convert';
import 'dart:math';

import 'package:calorie_tracker/core/coerce.dart';
import 'package:calorie_tracker/core/contracts.dart' show Meal, MealSource;
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart';
import 'package:calorie_tracker/core/meal_correction.dart' show kUserNotesKey;
import 'package:calorie_tracker/core/restaurant_assist_logic.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fuzz/fuzz_support.dart';
import '../support/assist_fixtures.dart';

final _now = DateTime.utc(2026, 12, 21, 18);

/// As the meal comes back from the database.
Map<String, dynamic> _stored(Map<String, dynamic> m) =>
    jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

/// Pork and greens with 24 g of oil between them (216 kcal), and rice.
Map<String, dynamic> _dinner() => _stored({
      'is_food': true,
      'meal_description': 'Stir-fried pork, garlic greens and rice',
      'total_calories': 760,
      'total_protein_g': 32,
      'total_carbs_g': 66,
      'total_fat_g': 39.5,
      'portion_state': 'whole',
      'food_items': [
        {
          'name': 'Stir-fried pork with peppers (~280 g)',
          'added_fat_g': 20,
          'added_sugar_g': 0,
          'estimated_calories': 470,
          'protein_g': 26,
          'carbs_g': 12,
          'fat_g': 35,
          'brand': '',
          'qty': 1,
          'unit': 'plate',
        },
        {
          'name': 'Garlic greens (~120 g)',
          'added_fat_g': 4,
          'added_sugar_g': 0,
          'estimated_calories': 60,
          'protein_g': 2,
          'carbs_g': 4,
          'fat_g': 4,
          'brand': '',
          'qty': 1,
          'unit': 'plate',
        },
        {
          'name': 'Steamed rice (~180 g)',
          'added_fat_g': 0,
          'added_sugar_g': 0,
          'estimated_calories': 230,
          'protein_g': 4,
          'carbs_g': 50,
          'fat_g': 0.5,
          'brand': '',
          'qty': 1,
          'unit': 'bowl',
        },
      ],
    });

/// 40 g of sugar stirred in (160 kcal).
Map<String, dynamic> _milkTea() => {
      'name': 'Milk tea with pearls (~500 mL)',
      'added_fat_g': 0,
      'added_sugar_g': 40,
      'estimated_calories': 360,
      'protein_g': 5,
      'carbs_g': 62,
      'fat_g': 9,
      'brand': '',
      'qty': 1,
      'unit': 'cup',
    };

Map<String, dynamic> _drink() => _stored({
      'is_food': true,
      'meal_description': 'Milk tea',
      'total_calories': 360,
      'total_protein_g': 5,
      'total_carbs_g': 62,
      'total_fat_g': 9,
      'food_items': [_milkTea()],
    });

Map<String, dynamic> _dinnerWithTea() {
  final m = _dinner();
  (m['food_items'] as List).add(_milkTea());
  return m
    ..['total_calories'] = 1120
    ..['total_protein_g'] = 37
    ..['total_carbs_g'] = 128
    ..['total_fat_g'] = 48.5;
}

MealCheck _read(Map<String, dynamic> m) => readMealCheck(m, now: _now);

/// [analysis] as a meal of the log, from a photo unless told otherwise.
Meal _meal(int id, Map<String, dynamic> analysis,
        {String source = MealSource.appWatch,
        String imageHash = 'a photo',
        bool corrected = false}) =>
    Meal(
      id: id,
      date: '2026-12-21',
      time: '12:42 PM',
      timestamp: '2026-12-21 12:42:00',
      source: source,
      imageHash: imageHash,
      corrected: corrected,
      analysis: analysis,
    );

/// The meal after one tap, as it is stored.
Map<String, dynamic> _tap(Map<String, dynamic> m,
        {double? share, double? oil, double? sugar}) =>
    _stored(
        withMealCheck(m, share: share, oil: oil, sugar: sugar, now: _now)!);

List<Map> _rows(Map m) => (m['food_items'] as List).cast<Map>();

/// [kcal, protein, carbs, fat] of the meal.
List<num> _totals(Map m) => [
      for (final k in const [
        'total_calories',
        'total_protein_g',
        'total_carbs_g',
        'total_fat_g'
      ])
        m[k] as num
    ];

/// [kcal, protein, carbs, fat] of one row.
List<num> _row(Map m, int i) => [
      for (final k in const [
        'estimated_calories',
        'protein_g',
        'carbs_g',
        'fat_g'
      ])
        _rows(m)[i][k] as num
    ];

/// [m] with keys of its first food changed; a null value removes the key.
Map<String, dynamic> _withFirst(
    Map<String, dynamic> m, Map<String, Object?> keys) {
  final first = _rows(m).first;
  keys.forEach((k, v) => v == null ? first.remove(k) : first[k] = v);
  return m;
}

void main() {
  group('what is offered', () {
    test('a dish with oil: the share, and the oil the AI counted', () {
      final c = _read(_dinner());
      expect(c.canShare, isTrue);
      expect(c.share, 1);
      expect(c.oil!.grams, 24);
      expect(c.oil!.kcal, 216);
      expect(c.oil!.choice, isNull, reason: 'nobody answered yet');
      expect(c.sugar, isNull);
      expect(c.offered, isTrue);
    });

    test('a drink: the share, and the sugar the AI counted', () {
      final c = _read(_drink());
      expect(c.canShare, isTrue);
      expect(c.oil, isNull);
      expect(c.sugar!.grams, 40);
      expect(c.sugar!.kcal, 160);
      expect(c.sugar!.choice, isNull);
    });

    test('a reply without the two numbers: only the share', () {
      final m = _dinner();
      for (final r in _rows(m)) {
        r
          ..remove('added_fat_g')
          ..remove('added_sugar_g');
      }
      final c = _read(m);
      expect(c.canShare, isTrue);
      expect(c.oil, isNull);
      expect(c.sugar, isNull);
    });

    test('nothing on a photo of no food, or with no calories', () {
      expect(_read(_dinner()..['is_food'] = false).offered, isFalse);
      expect(_read({'is_food': false}).offered, isFalse);
      for (final none in [0, -5, null, 'many', '760', true]) {
        final m = _dinner()..['total_calories'] = none;
        expect(_read(m).canShare, isFalse, reason: '$none');
      }
    });

    test('nothing on a meal a leftovers photo cut, edited since or not', () {
      final cut = applyLeftover(_dinner(), {'leftover_fraction': 0.4},
              leftoverPhotoMd5: 'a1b2', appliedAtIso: 'x')!
          .adjusted;
      expect(_read(cut).offered, isFalse);
      expect(withMealCheck(cut, share: 0.5, now: _now), isNull);
      expect(withMealCheck(cut, oil: 0.5, now: _now), isNull);
      cut['total_calories'] = 300;
      expect(_read(cut).offered, isFalse);
    });

    test('the oil from 8 g, the sugar from 10 g', () {
      Map<String, dynamic> dish(num fat, num sugar) => {
            'is_food': true,
            'total_calories': 500,
            'total_protein_g': 10,
            'total_carbs_g': 50,
            'total_fat_g': 25,
            'food_items': [
              {
                'name': 'Dish',
                'added_fat_g': fat,
                'added_sugar_g': sugar,
                'estimated_calories': 500,
                'protein_g': 10,
                'carbs_g': 50,
                'fat_g': 25,
              },
            ],
          };
      expect(_read(dish(7.9, 0)).oil, isNull);
      expect(_read(dish(8, 0)).oil!.grams, 8);
      expect(_read(dish(0, 9.9)).sugar, isNull);
      expect(_read(dish(0, 10)).sugar!.grams, 10);
    });

    test('small amounts count towards the sum: 5 g and 4 g are 9', () {
      final m = _withFirst(_dinner(), {'added_fat_g': 5});
      expect(_read(m).oil!.grams, 9);
      // A sum of 8 that is a hair less as a computer adds it.
      expect(2.3 + 2.4 + 3.3, lessThan(8));
      _withFirst(m, {'added_fat_g': 2.3});
      _rows(m)[1]['added_fat_g'] = 2.4;
      _rows(m)[2]
        ..['added_fat_g'] = 3.3
        ..['fat_g'] = 3.3;
      expect(_read(m).oil, isNotNull);
    });

    test('a gram of sugar in a stir-fry is not counted, and its oil is', () {
      final c = _read(_withFirst(_dinner(), {'added_sugar_g': 1}));
      expect(c.oil!.grams, 24);
      expect(c.sugar, isNull);
    });
  });

  group('a choice moves the numbers', () {
    test('oil: calories by 9 kcal a gram, and the fat', () {
      final light = _tap(_dinner(), oil: 0.5);
      expect(_row(light, 0), [380, 26, 12, 25]);
      expect(_row(light, 1), [42, 2, 4, 2]);
      expect(_row(light, 2), [230, 4, 50, 0.5]);
      expect(_totals(light), [652, 32, 66, 27.5]);

      final none = _tap(_dinner(), oil: 0);
      expect(_totals(none), [544, 32, 66, 15.5]);
      expect(_row(none, 1), [24, 2, 4, 0]);

      final heavy = _tap(_dinner(), oil: 1.5);
      expect(_totals(heavy), [868, 32, 66, 51.5]);
    });

    test('sugar: calories by 4 kcal a gram, and the carbs', () {
      expect(_totals(_tap(_drink(), sugar: 0)), [200, 5, 22, 9]);
      expect(_totals(_tap(_drink(), sugar: 0.3)), [248, 5, 34, 9]);
      expect(_totals(_tap(_drink(), sugar: 0.5)), [280, 5, 42, 9]);
      expect(_totals(_tap(_drink(), sugar: 0.7)), [312, 5, 50, 9]);
    });

    test('the share: half of 760 is 380, and every number is halved', () {
      final half = _tap(_dinner(), share: 0.5);
      expect(_totals(half), [380, 16, 33, 19.8]);
      expect(_read(half).share, 0.5);
    });

    test('it says the choice in use, and the amount left for it', () {
      final light = _read(_tap(_dinner(), oil: 0.5));
      expect(light.oil!.choice, 0.5);
      expect(light.oil!.grams, 12);
      expect(light.oil!.kcal, 108);
      final none = _read(_tap(_dinner(), oil: 0));
      expect(none.oil!.choice, 0);
      expect(none.oil!.grams, 0);
      expect(none.oil!.kcal, 0);
      // Half of the plate holds half of its oil.
      final half = _read(_tap(_tap(_dinner(), oil: 0.5), share: 0.5));
      expect(half.oil!.choice, 0.5);
      expect(half.oil!.grams, 6);
      expect(half.oil!.kcal, 54);
      expect(half.share, 0.5);
    });

    test('oil and sugar in one meal move apart', () {
      final m = _dinnerWithTea();
      final both = _tap(_tap(m, oil: 0.5), sugar: 0.3);
      expect(_totals(both), [1120 - 108 - 112, 37, 100, 36.5]);
      final c = _read(both);
      expect(c.oil!.choice, 0.5);
      expect(c.sugar!.choice, 0.3);
      // One goes back, the other stays.
      expect(_tap(both, oil: 1), _tap(m, sugar: 0.3));
    });

    test('a food never goes below 0, and the total follows the foods', () {
      // 9 kcal x 8 g = 72, more than the food's own 65 (within the 15 %).
      final m = <String, dynamic>{
        'is_food': true,
        'total_calories': 265,
        'total_protein_g': 4,
        'total_carbs_g': 44,
        'total_fat_g': 7.4,
        'food_items': [
          {
            'name': 'Dressing',
            'added_fat_g': 8,
            'estimated_calories': 65,
            'protein_g': 0,
            'carbs_g': 1,
            'fat_g': 7.2,
          },
          {
            'name': 'Rice',
            'estimated_calories': 200,
            'protein_g': 4,
            'carbs_g': 43,
            'fat_g': 0.2,
          },
        ],
      };
      final none = _tap(m, oil: 0);
      expect(_row(none, 0), [0, 0, 1, 0]);
      expect(_totals(none), [200, 4, 44, 0.2]);
      expect(_tap(none, oil: 1), m);
    });

    test('the input is never changed in place', () {
      final m = _dinnerWithTea();
      final before = jsonEncode(m);
      withMealCheck(m, share: 0.5, oil: 0, sugar: 0.3, now: _now);
      expect(jsonEncode(m), before);
      final cut = _tap(m, share: 0.5, oil: 0);
      final cutBefore = jsonEncode(cut);
      withMealCheck(cut, share: 1, oil: 1, now: _now);
      expect(jsonEncode(cut), cutBefore);
    });
  });

  group('choices never add up', () {
    test('half, then three quarters, then all of it', () {
      final m = _dinner();
      final half = _tap(m, share: 0.5);
      final more = _tap(half, share: 0.75);
      expect(more['total_calories'], 570);
      expect(_tap(more, share: 1), m);
    });

    test('Light twice is Light', () {
      final light = _tap(_dinner(), oil: 0.5);
      expect(withMealCheck(light, oil: 0.5, now: _now), isNull,
          reason: 'nothing to write');
      final heavy = _tap(light, oil: 1.5);
      expect(heavy, _tap(_dinner(), oil: 1.5));
      expect(_tap(heavy, oil: 0.5), light);
      expect(_tap(heavy, oil: 1), _dinner());
    });

    test('oil then share, and share then oil, are one meal', () {
      final a = _tap(_tap(_dinner(), oil: 0.5), share: 0.5);
      final b = _tap(_tap(_dinner(), share: 0.5), oil: 0.5);
      expect(a, b);
      expect(a['total_calories'], 326);
      expect(a, _tap(_dinner(), share: 0.5, oil: 0.5));
      // Each goes back on its own.
      expect(_tap(a, share: 1), _tap(_dinner(), oil: 0.5));
      expect(_tap(a, oil: 1), _tap(_dinner(), share: 0.5));
      expect(_tap(_tap(a, oil: 1), share: 1), _dinner());
    });

    test('a share that is none of the four stays while the oil changes', () {
      final m = withEatenShare(_dinner(), 0.6, atIso: 'x');
      final c = _read(m);
      expect(c.canShare, isTrue);
      expect(c.share, isNull);
      expect(_tap(m, oil: 0.5)['total_calories'], 391); // 652 x 0.6
      expect(_tap(m, share: 1), _dinner());
    });

    test('a leftovers photo later is measured from the whole plate, with '
        'its oil as chosen', () {
      final m = _tap(_dinner(), oil: 0.5, share: 0.5);
      final cut = applyLeftover(m, {'leftover_fraction': 0.25},
              leftoverPhotoMd5: 'a1b2', appliedAtIso: 'x')!
          .adjusted;
      expect(cut['total_calories'], 489); // 652 x 0.75
      expect(_read(cut).offered, isFalse);
    });
  });

  group('back to the first choice, the stored values are back', () {
    test('a number stored as text, a missing one, a missing total', () {
      final m = _dinner()..remove('total_fat_g');
      _withFirst(m, {'estimated_calories': '470', 'protein_g': null});
      final light = _tap(m, oil: 0.5);
      expect(_rows(light).first['estimated_calories'], 380);
      expect(_rows(light).first.containsKey('protein_g'), isFalse,
          reason: 'the oil says nothing about protein');
      expect(light['total_fat_g'], 27.5,
          reason: "a missing total moves from the foods' sum");
      expect(_tap(light, oil: 1), m);
      expect(_tap(_tap(light, share: 0.5), oil: 1, share: 1), m);
    });

    test('decimals the app would round', () {
      final m = _withFirst(_dinner(), {
        'estimated_calories': 470.6,
        'fat_g': 35.0449,
        'added_fat_g': 19.96,
      })
        ..['total_calories'] = 760.6;
      m['total_protein_g'] = 32.04;
      final heavy = _tap(m, oil: 1.5);
      expect(heavy, isNot(m));
      expect(heavy['total_protein_g'], 32.04,
          reason: 'what does not move stays as it is stored');
      expect(_tap(heavy, oil: 1), m);
    });

    test('entries that are no foods stay where they are', () {
      final m = _dinner();
      (m['food_items'] as List).insert(1, 'salt');
      final light = _tap(m, oil: 0.5);
      expect((light['food_items'] as List)[1], 'salt');
      expect(light['total_calories'], 652);
      expect(_tap(light, oil: 1), m);
    });
  });

  group("a number that is not the AI's is never moved", () {
    test('a food the user typed numbers for', () {
      final m = _withFirst(_dinner(), {
        'user': {
          'set': true,
          'at': usualStamp(_now),
          'n': [470, 26, 12, 35],
          'qty': 1,
        },
      });
      // Only the greens' 4 g are left: too little to ask about.
      expect(_read(m).oil, isNull);
      _withFirst(m, {'user': null});
      expect(_read(m).oil!.grams, 24);
      // The mark speaks for other numbers: they are the AI's again.
      _withFirst(m, {
        'user': {
          'set': true,
          'at': usualStamp(_now),
          'n': [300, 26, 12, 35],
          'qty': 1,
        },
      });
      expect(_read(m).oil!.grams, 24);
    });

    test('a food typed while others still count', () {
      final m = _dinnerWithTea();
      (m['food_items'] as List)[3]['added_fat_g'] = 9;
      _withFirst(m, {
        'user': {
          'set': true,
          'at': usualStamp(_now),
          'n': [470, 26, 12, 35],
          'qty': 1,
        },
      });
      m['total_fat_g'] = 48.53;
      final none = _tap(m, oil: 0);
      expect(_row(none, 0), [470, 26, 12, 35]);
      expect(none['total_calories'], 1120 - 9 * 13);
      expect(_tap(none, oil: 1), m);
    });

    test('a number typed after a choice stays as typed, and the choice is '
        "still the other foods'", () {
      final light = _tap(_dinner(), oil: 0.5);
      final typed = _withFirst(_stored(light), {'estimated_calories': 400})
        ..['total_calories'] = 672;
      final c = _read(typed);
      expect(c.oil!.choice, 0.5);
      expect(c.oil!.grams, 2, reason: "half of the greens' 4 g");
      expect(withMealCheck(typed, oil: 0.5, now: _now), isNull);
      final normal = _tap(typed, oil: 1);
      expect(_row(normal, 0), [400, 26, 12, 25]);
      expect(_row(normal, 1), _row(_dinner(), 1));
      expect(_totals(normal), [690, 32, 66, 29.5]);
    });

    test('a total typed after a choice moves with the foods, also one that '
        'is one kcal beside them', () {
      for (final typed in [700, 653]) {
        final light = _tap(_dinner(), oil: 0.5)..['total_calories'] = typed;
        expect(_read(light).oil!.choice, 0.5);
        final normal = _tap(light, oil: 1);
        expect(_row(normal, 0), _row(_dinner(), 0));
        expect(normal['total_calories'], typed + 108);
        expect(_tap(normal, oil: 0.5)['total_calories'], typed);
      }
      final tea = _tap(_drink(), sugar: 0.5)..['total_calories'] = 281;
      expect(_read(tea).sugar!.choice, 0.5);
      expect(_read(tea).sugar!.grams, 20);
      expect(_tap(tea, sugar: 1)['total_calories'], 361);
    });

    test('a number typed while half was in use: All makes the rest whole '
        'again and leaves that number', () {
      final half = _tap(_dinner(), share: 0.5);
      final typed = _withFirst(_stored(half), {'estimated_calories': 200})
        ..['total_calories'] = 345;
      final c = _read(typed);
      expect(c.share, 0.5);
      expect(c.oil, isNull, reason: "only the greens' 4 g are known");
      expect(withMealCheck(typed, share: 0.5, now: _now), isNull);
      final all = _tap(typed, share: 1);
      expect([for (var i = 0; i < 3; i++) _row(all, i).first], [200, 60, 230]);
      expect(all['total_calories'], 490);
      expect(_tap(all, share: 0.5)['total_calories'], 345);
    });

    test('the same number typed over a changed one is still typed', () {
      final light = _stored(_tap(_dinner(), oil: 0.5));
      _withFirst(light, {
        'user': {
          'set': true,
          'at': usualStamp(_now),
          'n': [380, 26, 12, 25],
          'qty': 1,
        },
      });
      final normal = _tap(light, oil: 1);
      expect(_row(normal, 0), [380, 26, 12, 25]);
      expect(normal['total_calories'], 670, reason: 'the greens went back');
    });

    test('a food of a restaurant that published its numbers', () {
      final m = _withFirst(_dinner(), {'published': true});
      expect(_read(m).oil, isNull);
    });

    test("no oil or sugar while a chain's numbers stand, so that Use AI "
        'estimate keeps working', () {
      // The fries are the AI's, with 14 g of oil.
      final meal = _stored(bigMacAndFriesAnalysis());
      _rows(meal)[1]['added_fat_g'] = 14;
      expect(readMealCheck(meal, now: assistFixtureNow).oil!.grams, 14);
      final applied =
          _stored(applyAssist(meal, decideFixture(meal, bigMacFound()))!);
      expect(applied['total_calories'], 910);
      expect(assistStampValid(applied), isTrue);
      final c = readMealCheck(applied, now: assistFixtureNow);
      expect(c.canShare, isTrue);
      expect(c.oil, isNull);
      // Half of it and all of it again: the block still holds.
      final half = _stored(
          withMealCheck(applied, share: 0.5, now: assistFixtureNow)!);
      expect(assistStampValid(half), isFalse);
      final back =
          _stored(withMealCheck(half, share: 1, now: assistFixtureNow)!);
      expect(back, applied);
      expect(assistStampValid(back), isTrue);
    });
  });

  group('a reply that contradicts itself is not used', () {
    Map<String, dynamic> pork(Map<String, Object?> keys) =>
        _withFirst(_dinner(), keys);

    test('an amount that is no number, or out of bounds', () {
      for (final bad in <Object?>[
        '20', true, null, double.nan, double.infinity, 1e9, -20, 0, 1.9, //
        80.5, [20], {'g': 20},
      ]) {
        final c = _read(pork({'added_fat_g': bad}));
        expect(c.oil, isNull, reason: 'only the greens count with $bad');
      }
      for (final bad in <Object?>['40', false, -40, 2.9, 150.5, 1e300]) {
        final m = _drink();
        _rows(m).first['added_sugar_g'] = bad;
        expect(_read(m).sugar, isNull, reason: '$bad');
      }
    });

    test('more added oil than fat, or than the calories allow', () {
      expect(_read(pork({'fat_g': 18.9})).oil, isNull);
      expect(_read(pork({'fat_g': 19, 'added_fat_g': 20})).oil!.grams, 24);
      expect(_read(pork({'fat_g': null})).oil, isNull);
      // 9 x 20 = 180 kcal of oil in a food of 156 (180 / 1.15 = 156.5).
      final light = pork({'estimated_calories': 156});
      light['total_calories'] = 446;
      expect(_read(light).oil, isNull);
      _withFirst(light, {'estimated_calories': 157});
      expect(_read(light).oil, isNotNull);
    });

    test('more than 80 g of oil in one food, or 150 g of sugar', () {
      Map<String, dynamic> party(num fat, num sugar) => {
            'is_food': true,
            'total_calories': 2000,
            'total_protein_g': 40,
            'total_carbs_g': 250,
            'total_fat_g': 95,
            'food_items': [
              {
                'name': 'Party bowl',
                'added_fat_g': fat,
                'added_sugar_g': sugar,
                'estimated_calories': 2000,
                'protein_g': 40,
                'carbs_g': 250,
                'fat_g': 95,
              },
            ],
          };
      expect(_read(party(80, 150)).oil!.grams, 80);
      expect(_read(party(80, 150)).sugar!.grams, 150);
      expect(_read(party(80.5, 0)).oil, isNull);
      expect(_read(party(0, 150.5)).sugar, isNull);
    });

    test('more sugar than carbs, or than the calories allow', () {
      final m = _drink();
      _rows(m).first['carbs_g'] = 38.9;
      expect(_read(m).sugar, isNull);
      _rows(m).first['carbs_g'] = 39;
      expect(_read(m).sugar!.grams, 40);
      _rows(m).first['estimated_calories'] = 139; // 160 / 1.15 = 139.1
      expect(_read(m).sugar, isNull);
    });

    test('oil and sugar that only fit the calories one by one', () {
      final m = _drink();
      final tea = _rows(m).first
        ..['added_fat_g'] = 9
        ..['estimated_calories'] = 200;
      m['total_calories'] = 200;
      // 81 + 160 = 241 kcal in a food of 200.
      expect(_read(m).oil, isNull);
      expect(_read(m).sugar, isNull);
      tea['estimated_calories'] = 210;
      m['total_calories'] = 210;
      expect(_read(m).oil!.grams, 9);
      expect(_read(m).sugar!.grams, 40);
    });

    test("a food's number that is negative or no number", () {
      for (final k in const ['estimated_calories', 'protein_g', 'carbs_g']) {
        for (final bad in <Object>[-1, 1e9, 'some', true]) {
          expect(_read(pork({k: bad})).oil, isNull, reason: '$k: $bad');
        }
      }
    });

    test('foods that do not add up to the total: only the share', () {
      final m = _dinner()..['total_calories'] = 1000;
      expect(mealCalorieMismatch(m), isNotNull);
      final c = _read(m);
      expect(c.canShare, isTrue);
      expect(c.oil, isNull);
      expect(withMealCheck(m, oil: 0.5, now: _now), isNull);
    });

    test("more added fat than the meal's fat", () {
      expect(_read(_dinner()..['total_fat_g'] = 22.9).oil, isNull);
      expect(_read(_dinner()..['total_fat_g'] = 23).oil, isNotNull);
      expect(_read(_drink()..['total_carbs_g'] = 38).sugar, isNull);
    });
  });

  group('a choice that is not one writes nothing', () {
    test('a number the app does not offer', () {
      final m = _dinnerWithTea();
      for (final bad in [
        -1.0, 0.0, 0.1, 0.33, 1.01, 2.0, double.nan, double.infinity, //
      ]) {
        expect(withMealCheck(m, share: bad, now: _now), isNull,
            reason: 'share $bad');
      }
      for (final bad in [-0.5, 0.3, 2.0, double.nan]) {
        expect(withMealCheck(m, oil: bad, now: _now), isNull,
            reason: 'oil $bad');
      }
      for (final bad in [-0.5, 0.4, 1.5, double.nan]) {
        expect(withMealCheck(m, sugar: bad, now: _now), isNull,
            reason: 'sugar $bad');
      }
      // One bad choice stops the good one beside it.
      expect(withMealCheck(m, share: 0.5, oil: 9, now: _now), isNull);
    });

    test('a row that is not offered, or no choice at all', () {
      expect(withMealCheck(_dinner(), sugar: 0.5, now: _now), isNull);
      expect(withMealCheck(_drink(), oil: 0.5, now: _now), isNull);
      expect(withMealCheck(_dinner(), now: _now), isNull);
      expect(withMealCheck(_dinner(), share: 1, oil: 1, now: _now), isNull);
      expect(withMealCheck({'is_food': false}, share: 0.5, now: _now), isNull);
    });
  });

  group('a block with anything wrong in it writes nothing', () {
    /// [change] made to the block of a meal with Light oil: the oil is not
    /// asked about, since the numbers may hold less of it than the AI
    /// counted, and only the share is.
    void refused(String what, void Function(Map block) change) {
      test(what, () {
        final light = _stored(_tap(_dinner(), oil: 0.5));
        change(light[kMealCheckKey] as Map);
        expect(_read(light).oil, isNull);
        for (final oil in kMealCheckOils) {
          expect(withMealCheck(light, oil: oil, now: _now), isNull);
        }
        final half = _tap(light, share: 0.5);
        expect(half['total_calories'], 326);
        expect(_tap(half, share: 1), light);
      });
    }

    test('the block itself is read (what the cases below change)', () {
      final light = _tap(_dinner(), oil: 0.5);
      expect(light[kMealCheckKey], {
        'v': 1,
        'oil': 0.5,
        'at': '2026-12-21T18:00:00.000Z',
        'base': {
          'rows': [
            {
              'added_fat_g': 20,
              'added_sugar_g': 0,
              'estimated_calories': 470,
              'protein_g': 26,
              'carbs_g': 12,
              'fat_g': 35,
            },
            {
              'added_fat_g': 4,
              'added_sugar_g': 0,
              'estimated_calories': 60,
              'protein_g': 2,
              'carbs_g': 4,
              'fat_g': 4,
            },
            null, // the rice did not move
          ],
          'totals': {
            'total_calories': 760,
            'total_protein_g': 32,
            'total_carbs_g': 66,
            'total_fat_g': 39.5,
          },
        },
        'applied': {
          'rows': [
            [380, 26, 12, 25],
            [42, 2, 4, 2],
            [230, 4, 50, 0.5],
          ],
          'names': [
            'Stir-fried pork with peppers (~280 g)',
            'Garlic greens (~120 g)',
            'Steamed rice (~180 g)',
          ],
          'totals': {
            'total_calories': 652,
            'total_protein_g': 32,
            'total_carbs_g': 66,
            'total_fat_g': 27.5,
          },
        },
      });
      expect(_read(light).oil!.choice, 0.5);
    });

    refused('another version', (b) => b['v'] = 2);
    refused('no version', (b) => b.remove('v'));
    refused('a factor the app does not offer', (b) => b['oil'] = 0.4);
    refused('a factor that is no number', (b) => b['oil'] = '0.5');
    refused('a sugar factor that is no number', (b) => b['sugar'] = true);
    refused('no choice in it', (b) => b.remove('oil'));
    refused('the other choice in it', (b) => b['oil'] = 1.5);
    refused('no start', (b) => b.remove('base'));
    refused('nothing written', (b) => b['applied'] = 'x');
    refused('a food too few', (b) => (b['base']['rows'] as List).removeLast());
    refused('a food too many', (b) => (b['applied']['rows'] as List).add(null));
    refused('no names', (b) => b['applied'].remove('names'));
    refused('a name too few', (b) => (b['applied']['names'] as List).removeLast());
    refused('a start that is not where the numbers came from',
        (b) => (b['base']['rows'] as List)[0]['estimated_calories'] = 9999);
    // Close enough for a meal that adds up.
    refused('a start 90 kcal beside it',
        (b) => (b['base']['rows'] as List)[0]['estimated_calories'] = 560);
    refused('a total that is not where the numbers came from',
        (b) => b['base']['totals']['total_calories'] = 9999);
    refused('a total 40 kcal beside it',
        (b) => b['base']['totals']['total_calories'] = 800);
    refused('a start that is no number',
        (b) => (b['base']['rows'] as List)[0]['fat_g'] = {});
    refused('a food with no start',
        (b) => (b['base']['rows'] as List)[0] = null);
    refused('no totals', (b) => b['base']['totals'] = [760, 32, 66, 39.5]);

    test('a stamp too short: that food is a newer one, and stays', () {
      final light = _stored(_tap(_dinner(), oil: 0.5));
      final rows = light[kMealCheckKey]['applied']['rows'] as List;
      (rows[0] as List).removeLast();
      expect(_read(light).oil!.grams, 2);
      final normal = _tap(light, oil: 1);
      expect(_row(normal, 0), _row(light, 0));
      expect(normal['total_calories'], 670);
    });

    test('a choice stays in reach when its amount would not be asked about '
        'today', () {
      final m = _stored({
        'is_food': true,
        'total_calories': 369,
        'total_protein_g': 10,
        'total_carbs_g': 40,
        'total_fat_g': 16.5,
        'food_items': [
          {
            'name': 'Omelette',
            'added_fat_g': 3.5,
            'estimated_calories': 369,
            'protein_g': 10,
            'carbs_g': 40,
            'fat_g': 16.5,
          },
        ],
        'check': {
          'v': 1,
          'oil': 0.5,
          'at': '2026-12-21T18:00:00.000Z',
          'base': {
            'rows': [
              {
                'added_fat_g': 7,
                'estimated_calories': 400,
                'protein_g': 10,
                'carbs_g': 40,
                'fat_g': 20,
              },
            ],
            'totals': {
              'total_calories': 400,
              'total_protein_g': 10,
              'total_carbs_g': 40,
              'total_fat_g': 20,
            },
          },
          'applied': {
            'rows': [
              [369, 10, 40, 16.5],
            ],
            'names': ['Omelette'],
            'totals': {
              'total_calories': 369,
              'total_protein_g': 10,
              'total_carbs_g': 40,
              'total_fat_g': 16.5,
            },
          },
        },
      });
      expect(_read(m).oil!.choice, 0.5);
      final back = _tap(m, oil: 1);
      expect(back['total_calories'], 400);
      expect(_read(back).oil, isNull);
    });

    test('a choice on a meal with none of it', () {
      final totals = {'total_calories': 500, 'total_fat_g': 20};
      final toast = {
        'name': 'Toast',
        'estimated_calories': 500,
        'fat_g': 20,
      };
      Map<String, dynamic> meal(List foods, Map<String, num> choice) =>
          _stored({
            'is_food': true,
            ...totals,
            'food_items': foods,
            'check': {
              'v': 1,
              ...choice,
              'base': {
                'rows': [for (final _ in foods) null],
                'totals': totals,
              },
              'applied': {
                'rows': [
                  for (final _ in foods) [500, 0, 0, 20]
                ],
                'names': [for (final _ in foods) 'Toast'],
                'totals': totals,
              },
            },
          });
      for (final foods in [
        const [],
        [toast]
      ]) {
        final c = _read(meal(foods, {'oil': 0.5, 'sugar': 0}));
        expect(c.oil, isNull);
        expect(c.sugar, isNull);
      }
    });

    test('a block writes back the numbers alone, whatever else it holds', () {
      final light = _stored(_tap(_dinner(), oil: 0.5));
      final base = light[kMealCheckKey]['base'] as Map;
      (base['rows'] as List)[0]['name'] = 'Planted';
      (base['totals'] as Map)['meal_description'] = 'Planted';
      expect(_tap(light, oil: 1), _dinner());
    });

    test('a share whose whole meal is not one', () {
      for (final original in <Map<String, dynamic>>[
        {},
        {'is_food': true, 'total_calories': 0},
        {'is_food': true, 'total_calories': 760, 'food_items': const []},
        // Not what half of gives 380.
        {..._dinner(), 'total_calories': 5000},
        {..._dinner(), 'total_calories': 'lots'},
      ]) {
        final half = _stored(_tap(_dinner(), share: 0.5));
        half['leftover']['original'] = original;
        expect(_read(half).offered, isFalse, reason: '$original');
        for (final share in kMealCheckShares) {
          expect(withMealCheck(half, share: share, now: _now), isNull,
              reason: 'the numbers are a part already');
        }
      }
    });
  });

  group('what was said since stays', () {
    const note = {'text': 'no rice', 'at': '2026-12-21T18:05:00.000Z'};

    test('a note added while half was in use; a removed one stays gone', () {
      final m = _dinner()
        ..[kUserNotesKey] = [
          {'text': 'spicy', 'at': '2026-12-21T17:00:00.000Z'}
        ];
      final half = _tap(m, share: 0.5)..[kUserNotesKey] = [note];
      expect(half['leftover']['original'], isNot(contains(kUserNotesKey)),
          reason: 'a removed note is gone from the whole row');
      expect(_tap(half, share: 1)[kUserNotesKey], [note]);
      expect(_tap(half, share: 0.75)[kUserNotesKey], [note]);
      expect(_tap(half, oil: 0)[kUserNotesKey], [note]);
      half.remove(kUserNotesKey);
      expect(_tap(half, share: 1).containsKey(kUserNotesKey), isFalse);
    });

    test('a food renamed while a choice was in use', () {
      final m = _tap(_dinner(), oil: 0.5, share: 0.5);
      // Edit meal writes a renamed row without the two numbers.
      _withFirst(m, {
        'name': 'Pork (~280 g)',
        'added_fat_g': null,
        'added_sugar_g': null,
      });
      final whole = _tap(m, share: 1);
      expect(_rows(whole).first['name'], 'Pork (~280 g)');
      expect(whole['total_calories'], 652);
      expect(_read(whole).oil!.choice, 0.5);
      final back = _tap(whole, oil: 1);
      expect(back, _withFirst(_dinner(), {'name': 'Pork (~280 g)'}));
    });

    test('a restaurant suggestion answered while half was in use', () {
      final suggested = suggestedBigMac();
      Map<String, dynamic> tap(Map<String, dynamic> m, double share) =>
          _stored(withMealCheck(m, share: share, now: assistFixtureNow)!);
      final declined = declineAssistSuggestion(tap(suggested, 0.5))!;
      final back = tap(declined, 1);
      expect(back['assist']['status'], AssistStatus.declined);
      expect(back['total_calories'], suggested['total_calories']);
    });

    test("a chain's numbers in use come back with their block, whatever "
        'was recorded on the half', () {
      final applied = appliedBigMac();
      final half =
          _stored(withMealCheck(applied, share: 0.5, now: assistFixtureNow)!)
            ..['assist'] = contextOnlyBigMac()['assist'];
      final back =
          _stored(withMealCheck(half, share: 1, now: assistFixtureNow)!);
      expect(back, _stored(applied));
    });
  });

  group('at stake, for the one question worth asking', () {
    test('one step of the oil, or of the sugar', () {
      expect(mealCheckStake(_read(_dinner())), 108);
      expect(mealCheckStake(_read(_drink())), 80);
      expect(mealCheckAtStake(_read(_dinner()))!.row, MealCheckRow.oil);
      expect(mealCheckAtStake(_read(_drink()))!.row, MealCheckRow.sugar);
    });

    test('half of a shared or buffet meal', () {
      for (final state in ['shared', 'buffet']) {
        final c = _read(_dinner()..['portion_state'] = state);
        expect(mealCheckStake(c), 380);
        expect(mealCheckAtStake(c)!.row, MealCheckRow.share);
      }
    });

    test('nothing once it was answered, and nothing where nothing is asked',
        () {
      final shared = _dinner()..['portion_state'] = 'shared';
      expect(mealCheckStake(_read(_tap(shared, share: 0.5))), 54,
          reason: 'the oil in the half, one step');
      expect(mealCheckStake(_read(_tap(_dinner(), oil: 0.5))), 0);
      expect(mealCheckStake(_read(_dinner()..['total_calories'] = 0)), 0);
      expect(mealCheckAtStake(_read({'is_food': false})), isNull);
      expect(mealCheckAtStake(MealCheck.none), isNull);
      // A whole meal of a plain food: a share is possible, nothing is asked.
      final plain = _dinner();
      for (final r in _rows(plain)) {
        r['added_fat_g'] = 0;
      }
      expect(mealCheckAtStake(_read(plain)), isNull);
    });
  });

  group('the one question for a chip on Today', () {
    ({int mealId, MealCheckRow row, double grams})? ask(List<Meal> meals,
            {Set<int> done = const {}}) =>
        mealCheckForToday(meals, done: done, now: _now);

    /// The dinner with [oil] grams of it all in the pork.
    Map<String, dynamic> dinnerWith(num oil) {
      final m = _dinner();
      final [pork, greens, _] = _rows(m);
      pork['added_fat_g'] = oil;
      greens['added_fat_g'] = 0;
      return m;
    }

    test('is about the meal with the most at stake', () {
      final tea = _meal(1, _drink()), dinner = _meal(2, _dinner());
      expect(ask([tea, dinner]),
          (mealId: 2, row: MealCheckRow.oil, grams: 24.0));
      expect(ask([dinner, tea])!.mealId, 2);
      expect(ask([tea]), (mealId: 1, row: MealCheckRow.sugar, grams: 40.0));
      expect(ask([tea, dinner, _meal(3, _dinner()..['portion_state'] = 'shared')]),
          (mealId: 3, row: MealCheckRow.share, grams: 0.0));
      // Of two alike the first: the chip stays when a like meal follows.
      expect(ask([dinner, _meal(3, _dinner())])!.mealId, 2);
    });

    test('is none under 45 kcal', () {
      expect(ask([_meal(1, dinnerWith(10))])!.grams, 10, reason: '45 kcal');
      expect(ask([_meal(1, dinnerWith(9.9))]), isNull);
      expect(ask([_meal(1, {'is_food': false})]), isNull);
      expect(ask(const []), isNull);
    });

    test('goes past a meal the user corrected, or is done with', () {
      final tea = _meal(1, _drink());
      expect(ask([tea, _meal(2, _dinner(), corrected: true)])!.mealId, 1);
      expect(ask([tea, _meal(2, _dinner())], done: {2})!.mealId, 1);
      expect(ask([tea, _meal(2, _dinner())], done: {1, 2}), isNull);
    });

    test('is about numbers the AI read from a photo, and no others', () {
      for (final source in [MealSource.appWatch, MealSource.appPhoto]) {
        expect(ask([_meal(1, _dinner(), source: source)]), isNotNull,
            reason: source);
      }
      for (final typed in [
        _meal(1, _dinner(), source: MealSource.manualText, imageHash: ''),
        _meal(1, _dinner(), source: MealSource.appRepeat, imageHash: ''),
        _meal(1, _dinner(), source: MealSource.appManualPhoto),
      ]) {
        expect(mealCheckFromPhoto(typed), isFalse, reason: typed.source);
        expect(ask([typed]), isNull, reason: typed.source);
      }
    });
  });

  // ─── Properties ──────────────────────────────────────────────────────

  /// A meal as a reply might hold it: whole calories, macros to 0.1 g,
  /// totals that are the foods' sums.
  Map<String, dynamic> randomMeal(Random r) {
    final sums = [0, 0, 0, 0]; // kcal, and tenths of a gram
    final items = [
      for (var i = r.between(1, 6); i > 0; i--)
        () {
          final fat = r.between(0, 600), carbs = r.between(0, 900);
          final protein = r.between(0, 500);
          final kcal =
              ((9 * fat + 4 * carbs + 4 * protein) / 10).round() + r.nextInt(9);
          sums[0] += kcal;
          sums[1] += protein;
          sums[2] += carbs;
          sums[3] += fat;
          return <String, dynamic>{
            'name': 'Food $i',
            if (r.chance(0.8)) 'added_fat_g': r.nextInt(fat + 12) / 10,
            if (r.chance(0.5)) 'added_sugar_g': r.nextInt(carbs + 12) / 10,
            'estimated_calories': kcal,
            'protein_g': protein / 10,
            'carbs_g': carbs / 10,
            'fat_g': fat / 10,
          };
        }(),
    ];
    return {
      'is_food': true,
      'meal_description': 'Meal',
      'total_calories': sums[0],
      'total_protein_g': sums[1] / 10,
      'total_carbs_g': sums[2] / 10,
      'total_fat_g': sums[3] / 10,
      if (r.chance(0.3))
        'portion_state': r.pick(['whole', 'partial', 'shared', 'buffet']),
      'food_items': items,
    };
  }

  test('for any meal and any taps: the last choices alone decide, the '
      'foods add up, nothing is negative, and the first choices give the '
      'meal back', () {
    var withOil = 0, withSugar = 0, taps = 0;
    for (var seed = 0; seed < 600; seed++) {
      final r = Random(seed);
      final meal = _stored(randomMeal(r));
      final offered = _read(meal);
      var share = 1.0, oil = 1.0, sugar = 1.0;
      var now = meal;
      for (var i = r.between(1, 8); i > 0; i--) {
        double? s, o, g;
        if (offered.canShare && r.chance(0.5)) {
          s = r.pick(const [0.25, 0.5, 0.75, 1.0]);
        }
        if (offered.oil != null && r.chance(0.5)) {
          o = r.pick(const [0.0, 0.5, 1.0, 1.5]);
        }
        if (offered.sugar != null && r.chance(0.5)) {
          g = r.pick(const [0.0, 0.3, 0.5, 0.7, 1.0]);
        }
        final next =
            withMealCheck(now, share: s, oil: o, sugar: g, now: _now);
        final same = (s ?? share) == share &&
            (o ?? oil) == oil &&
            (g ?? sugar) == sugar;
        expect(next == null, same, reason: 'seed $seed');
        if (next == null) continue;
        taps++;
        share = s ?? share;
        oil = o ?? oil;
        sugar = g ?? sugar;
        now = _stored(next);

        final why = 'seed $seed: share $share, oil $oil, sugar $sugar';
        final c = _read(now);
        expect(c.share, share, reason: why);
        expect(c.oil?.choice ?? 1, oil, reason: why);
        expect(c.sugar?.choice ?? 1, sugar, reason: why);
        final rows = [for (var i = 0; i < _rows(now).length; i++) _row(now, i)];
        final totals = _totals(now);
        for (final n in [...totals, for (final row in rows) ...row]) {
          expect(n >= 0 && n.isFinite, isTrue, reason: why);
        }
        for (var k = 0; k < 4; k++) {
          final sum = rows.fold<num>(0, (a, row) => a + row[k]);
          expect(sum, closeTo(totals[k], k == 0 ? 1e-9 : 0.051), reason: why);
        }
      }
      if (offered.oil != null) withOil++;
      if (offered.sugar != null) withSugar++;
      final once = withMealCheck(meal,
          share: share,
          oil: offered.oil == null ? null : oil,
          sugar: offered.sugar == null ? null : sugar,
          now: _now);
      expect(now, once == null ? meal : _stored(once), reason: 'seed $seed');
      if (once != null) {
        expect(
            _tap(now,
                share: 1,
                oil: offered.oil == null ? null : 1,
                sugar: offered.sugar == null ? null : 1),
            meal,
            reason: 'seed $seed');
      }
    }
    expect(withOil, greaterThan(200));
    expect(withSugar, greaterThan(100));
    expect(taps, greaterThan(1000));
  });

  test('junk anywhere never throws, and never writes a number that is none',
      () {
    Object? junk(Random r, [int depth = 0]) => switch (r.nextInt(16)) {
          0 => null,
          1 => true,
          2 => -5,
          3 => 0,
          4 => 1e9,
          5 => 0.5,
          6 => 'half',
          7 => '350',
          8 => '',
          9 => double.maxFinite,
          10 => 1e-300,
          11 => depth > 2 ? 1 : [junk(r, depth + 1), junk(r, depth + 1)],
          12 => depth > 2 ? 1 : {'rows': junk(r, depth + 1), 'v': 1},
          13 => depth > 2
              ? 1
              : {
                  'original': junk(r, depth + 1),
                  'applied_total': junk(r, depth + 1),
                  'eaten_fraction': junk(r, depth + 1),
                },
          _ => r.nextInt(900),
        };
    void spoil(Random r, Object? node) {
      final maps = <Map>[], lists = <List>[];
      void walk(Object? n) {
        if (n is Map) {
          maps.add(n);
          n.values.forEach(walk);
        } else if (n is List) {
          lists.add(n);
          n.forEach(walk);
        }
      }

      walk(node);
      for (var i = r.between(1, 3); i > 0; i--) {
        if (lists.isNotEmpty && r.chance(0.2)) {
          final l = r.pick(lists);
          if (l.isEmpty || r.chance(0.3)) {
            l.add(junk(r));
          } else {
            l[r.nextInt(l.length)] = junk(r);
          }
        } else {
          final m = r.pick(maps);
          if (m.isEmpty) continue;
          final key = r.pick(m.keys.toList());
          r.chance(0.2) ? m.remove(key) : m[key] = junk(r);
        }
      }
    }

    var written = 0;
    for (var seed = 0; seed < 4000; seed++) {
      final r = Random(seed);
      final base = _stored(r.chance(0.5) ? _dinnerWithTea() : randomMeal(r));
      var m = base;
      if (r.chance(0.7)) {
        m = _stored(withMealCheck(m,
                share: r.pick(const [0.25, 0.5, 0.75]), now: _now) ??
            m);
      }
      if (_read(m).oil != null && r.chance(0.7)) {
        m = _tap(m, oil: r.pick(const [0.0, 0.5, 1.5]));
      }
      spoil(r, m);
      final c = _read(m);
      final next = withMealCheck(m,
          share: r.chance(0.7) ? r.pick(const [0.25, 0.5, 0.75, 1.0]) : null,
          oil: c.oil != null && r.chance(0.7)
              ? r.pick(const [0.0, 0.5, 1.0, 1.5])
              : null,
          sugar: c.sugar != null && r.chance(0.7)
              ? r.pick(const [0.0, 0.5, 1.0])
              : null,
          now: _now);
      mealCheckStake(c);
      if (next == null) continue;
      written++;
      final total = next['total_calories'];
      expect(total is num && total.isFinite && total >= 0, isTrue,
          reason: 'seed $seed: $total');
      _read(_stored(finiteAnalysis(next)));
    }
    expect(written, greaterThan(1000));
  });
}
