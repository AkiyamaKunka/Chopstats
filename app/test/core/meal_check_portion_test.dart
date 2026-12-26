// Quick check and Edit meal's Portion field in turn (core/meal_check_logic
// .dart withPortions, ui/meal_edit_logic.dart). 250 g of a fried rice the AI
// took for 350 g is the same rice: the oil in it is that much less and is
// still asked about, and the answers and the amount can come in any order
// for the same meal. A number typed by hand ends the question.
import 'dart:convert';

import 'package:calorie_tracker/core/coerce.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/edit_meal_form.dart';

final _now = DateTime(2026, 12, 21, 18);

Map<String, dynamic> _food(String name, List<num> n,
        {num? oil, num? sugar, Map<String, dynamic> extra = const {}}) =>
    {
      'name': name,
      'added_fat_g': ?oil,
      'added_sugar_g': ?sugar,
      'estimated_calories': n[0],
      'protein_g': n[1],
      'carbs_g': n[2],
      'fat_g': n[3],
      'brand': '',
      'qty': 1,
      'unit': '',
      ...extra,
    };

Map<String, dynamic> _plate(List<Map<String, dynamic>> foods) {
  num sum(String key) =>
      roundTenth(foods.fold<num>(0, (a, f) => a + (f[key] as num)));
  return _stored({
    'is_food': true,
    'meal_description': 'Lunch',
    'total_calories': sum('estimated_calories'),
    'total_protein_g': sum('protein_g'),
    'total_carbs_g': sum('carbs_g'),
    'total_fat_g': sum('fat_g'),
    'food_items': foods,
  });
}

Map<String, dynamic> _stored(Map<String, dynamic> m) =>
    jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

Meal _meal(Map<String, dynamic> analysis,
        {bool corrected = true, String date = '2026-12-21', int id = 7}) =>
    Meal(
      id: id,
      date: date,
      time: '12:30 PM',
      timestamp: '${date}T12:30:00.000',
      source: MealSource.appPhoto,
      corrected: corrected,
      analysis: analysis,
    );

/// Fried rice with 18 g of oil (162 kcal of its 620).
Map<String, dynamic> _friedRice() =>
    _food('Fried rice (~350 g)', [620, 18, 78, 26], oil: 18, sugar: 0);
const _miso = 'Miso soup (~300 ml)';
Map<String, dynamic> _soup() => _food(_miso, [80, 4, 6, 4], oil: 0, sugar: 0);

/// Milk tea with 40 g of sugar (160 kcal of its 360).
Map<String, dynamic> _milkTea() =>
    _food('Milk tea (~500 ml)', [360, 5, 62, 9], oil: 0, sugar: 40);

Map<String, dynamic> _lunch() => _plate([_friedRice(), _soup()]);

MealCheck _read(Map<String, dynamic> m) => readMealCheck(m, now: _now);

/// [m] after an answer, or as it is when that one is in use already.
Map<String, dynamic> _tap(Map<String, dynamic> m,
        {double? share, double? oil, double? sugar}) =>
    _stored(
        withMealCheck(m, share: share, oil: oil, sugar: sugar, now: _now) ?? m);

/// [m] after [amount] typed into the Portion field of food [at], and Save.
Map<String, dynamic> _portion(Map<String, dynamic> m, String amount,
        [int at = 0]) =>
    (EditMealForm(_meal(m))..portion(at, amount)).save(_now);

List<num> _numbers(Map m) =>
    [for (final k in kFoodNumberKeys) m[k] as num];

/// Each food's calories by name, and the total.
Map<String, num> _kcal(Map<String, dynamic> m) => {
      for (final food in safeFoodItems(m))
        '${food['name']}': food['estimated_calories'] as num,
      'total': m['total_calories'] as num,
    };

/// What the photo of the same [foods] is offered for the first of them on the
/// next day, with [m] in the log: the user's calories, and the name with the
/// amount they are for.
(num, String?)? _offered(
    Map<String, dynamic> m, List<Map<String, dynamic>> foods) {
  final photo =
      _meal(_plate(foods), corrected: false, date: '2026-12-22', id: 9);
  final at = DateTime(2026, 12, 22, 13);
  final item = usualOfferFor(
          photo, buildUsualIndex([_meal(m), photo], now: at),
          now: at, lookupTakesIt: false, choices: UsualChoicesView.empty)
      ?.items
      .first;
  return item == null ? null : (item.mine.kcal, item.nameAtMine);
}

/// [a] and [b] are one meal: the same foods with the same numbers, up to
/// rounding, the same answers in use, and after any other answer they still
/// are.
void _expectSameMeal(Map<String, dynamic> a, Map<String, dynamic> b) {
  void same(Map<String, dynamic> a, Map<String, dynamic> b, String when) {
    final x = safeFoodItems(a), y = safeFoodItems(b);
    expect(x.map((f) => f['name']), y.map((f) => f['name']), reason: when);
    for (final (i, food) in x.indexed) {
      for (final k in [...kFoodNumberKeys, kAddedFatKey, kAddedSugarKey]) {
        expect(food[k] ?? 0, closeTo((y[i][k] ?? 0) as num, 1),
            reason: '$when, ${food['name']}, $k');
      }
    }
    for (final k in kMealTotalKeys) {
      expect(a[k], closeTo(b[k] as num, 2), reason: '$when, $k');
    }
    final p = _read(a), q = _read(b);
    expect(p.share, q.share, reason: when);
    expect(p.oil?.choice, q.oil?.choice, reason: when);
    expect(p.oil?.mostGrams ?? 0, closeTo(q.oil?.mostGrams ?? 0, 0.3),
        reason: when);
    expect(p.sugar?.choice, q.sugar?.choice, reason: when);
    expect(p.sugar?.mostGrams ?? 0, closeTo(q.sugar?.mostGrams ?? 0, 0.3),
        reason: when);
  }

  same(a, b, 'as saved');
  final can = _read(a);
  for (final share in kMealCheckShares) {
    same(_tap(a, share: share), _tap(b, share: share), 'then $share eaten');
  }
  for (final oil in [if (can.oil != null) ...kMealCheckOils]) {
    same(_tap(a, oil: oil), _tap(b, oil: oil), 'then oil $oil');
    same(_tap(a, oil: oil, share: 1), _tap(b, oil: oil, share: 1),
        'then all of it, oil $oil');
  }
  for (final sugar in [if (can.sugar != null) ...kMealCheckSugars]) {
    same(_tap(a, sugar: sugar), _tap(b, sugar: sugar), 'then sugar $sugar');
  }
}

void main() {
  group('another amount of a food', () {
    test('has that much less oil, which is still asked about', () {
      final saved = _portion(_lunch(), '250');
      final rice = safeFoodItems(saved).first;
      expect(rice['name'], 'Fried rice (~250 g)');
      expect(_numbers(rice), [443, 12.9, 55.7, 18.6]);
      expect(rice[kAddedFatKey], 12.9);
      final c = _read(saved);
      expect(c.canShare, isTrue);
      expect(c.oil!.grams, 12.9);
      expect(c.oil!.choice, isNull);
      final light = _tap(saved, oil: 0.5);
      expect(_kcal(light),
          {'Fried rice (~250 g)': 385, _miso: 80, 'total': 465});
      expect(_kcal(_tap(light, oil: 1)), _kcal(saved));
      expect(_kcal(_tap(light, oil: 1.5))['total'], 581);
    });

    test('has that much more sugar', () {
      final saved = _portion(_plate([_milkTea()]), '700');
      expect(_numbers(safeFoodItems(saved).single), [504, 7, 86.8, 12.6]);
      expect(_read(saved).sugar!.grams, 56);
      expect(_kcal(_tap(saved, sugar: 0.5))['total'], 392);
      expect(_kcal(_tap(saved, sugar: 0))['total'], 280);
    });

    test('again, on another day, goes on from the last one', () {
      final once = _portion(_lunch(), '250');
      final twice = _portion(once, '300');
      expect(_read(twice).oil!.grams, closeTo(15.4, 0.15));
      final back = _portion(twice, '350');
      expect(_kcal(back)['Fried rice (~350 g)'], closeTo(620, 2));
      expect(_read(back).oil!.grams, closeTo(18, 0.2));
    });

    test('is the user\'s to be offered next time, as any number of theirs',
        () {
      final saved = _portion(_lunch(), '250');
      expect(usualMarkValid(safeFoodItems(saved).first, _now), isTrue);
      final photo =
          _meal(_lunch(), corrected: false, date: '2026-12-22', id: 9);
      final at = DateTime(2026, 12, 22, 13);
      final offer = usualOfferFor(
          photo, buildUsualIndex([_meal(saved), photo], now: at),
          now: at, lookupTakesIt: false, choices: UsualChoicesView.empty)!;
      expect(offer.items.single.mine.kcal, 443);
      expect(offer.items.single.nameAtMine, 'Fried rice (~250 g)');
      // Used there, they are the user's numbers alone: no oil is asked about.
      final used = applyUsualOffer(photo.analysis, offer, now: at)!;
      expect(_read(used).oil, isNull);
      expect(safeFoodItems(used).first['user'], isNot(contains('by')));
    });

    test('is logged again without the mark that says how it came about', () {
      final log = [
        _meal(_portion(_lunch(), '250'), date: '2026-12-19', id: 5),
        _meal(_portion(_lunch(), '250'), date: '2026-12-20', id: 6),
      ];
      final index = buildUsualIndex(log, now: _now);
      final list =
          usualMealList(index, now: _now, choices: UsualChoicesView.empty);
      final again = usualLogAnalysis([...list.around, ...list.more].single,
          index, now: _now);
      final rice = safeFoodItems(again).first;
      expect(rice['name'], 'Fried rice (~250 g)');
      expect((rice['user'] as Map).keys,
          unorderedEquals(['set', 'at', 'n', 'qty', 'ai_name']));
    });
  });

  group('a number typed by hand still ends the question', () {
    void expectNoOil(Map<String, dynamic> saved, num kcal) {
      expect(safeFoodItems(saved).first['estimated_calories'], kcal);
      expect(_read(saved).oil, isNull);
      expect(safeFoodItems(saved).first, isNot(contains(kAddedFatKey)));
      expect(_read(saved).canShare, isTrue);
    }

    test('alone, before the amount and after it, in one visit', () {
      expectNoOil(
          (EditMealForm(_meal(_lunch()))..calories(0, 500)).save(_now), 500);
      expectNoOil(
          (EditMealForm(_meal(_lunch()))
                ..calories(0, 500)
                ..portion(0, '175'))
              .save(_now),
          250);
      expectNoOil(
          (EditMealForm(_meal(_lunch()))
                ..portion(0, '250')
                ..calories(0, 500))
              .save(_now),
          500);
    });

    test('before the amount and after it, in two visits', () {
      final typed =
          (EditMealForm(_meal(_lunch()))..calories(0, 500)).save(_now);
      expectNoOil(_portion(typed, '175'), 250);
      final portion = _portion(_lunch(), '250');
      expectNoOil(
          (EditMealForm(_meal(portion))..calories(0, 500)).save(_now), 500);
    });

    test('a restaurant\'s own numbers have no such question at any amount',
        () {
      final chain = _plate([
        _food('Fried rice (~350 g)', [620, 18, 78, 26],
            oil: 18, extra: {'published': true}),
        _soup(),
      ]);
      expect(_read(chain).oil, isNull);
      expect(_read(_portion(chain, '250')).oil, isNull);
    });
  });

  // The amount before the answer is the plain way: the food is asked about at
  // its new amount. The other way round has to give the same meal.
  group('an answer and an amount', () {
    test('portion, then oil', () {
      final a = _tap(_portion(_lunch(), '250'), oil: 0.5);
      expect(_kcal(a),
          {'Fried rice (~250 g)': 385, _miso: 80, 'total': 465});
      _expectSameMeal(a, _portion(_tap(_lunch(), oil: 0.5), '250'));
    });

    test('oil, then portion', () {
      for (final oil in [0.0, 0.5, 1.5]) {
        for (final amount in ['250', '700', '1000']) {
          final light = _tap(_lunch(), oil: oil);
          final b = _portion(light, amount);
          // Save writes what the form showed.
          expect(_kcal(b)['Fried rice (~$amount g)'],
              (_kcal(light)['Fried rice (~350 g)']! * num.parse(amount) / 350)
                  .round());
          expect(_read(b).oil!.choice, oil);
          _expectSameMeal(b, _tap(_portion(_lunch(), amount), oil: oil));
        }
      }
    });

    test('half, then portion', () {
      for (final foods in [
        [_friedRice(), _soup()],
        [_friedRice()],
      ]) {
        for (final amount in ['250', '800']) {
          final half = _tap(_plate(foods), share: 0.5);
          expect(_kcal(half)['Fried rice (~350 g)'], 310);
          final b = _portion(half, amount);
          expect(_kcal(b)['Fried rice (~$amount g)'],
              (310 * num.parse(amount) / 350).round());
          expect(_read(b).share, 0.5);
          expect(_kcal(_tap(b, share: 1))['Fried rice (~$amount g)'],
              closeTo(620 * num.parse(amount) / 350, 1));
          _expectSameMeal(b, _tap(_portion(_plate(foods), amount), share: 0.5));
        }
      }
    });

    test('portion, then half', () {
      final a = _tap(_portion(_lunch(), '250'), share: 0.5);
      expect(_kcal(a)['Fried rice (~250 g)'], 222);
      expect(_kcal(a)[_miso], 40);
      expect(_kcal(_tap(a, share: 1)),
          {'Fried rice (~250 g)': 443, _miso: 80, 'total': 523});
      _expectSameMeal(a, _portion(_tap(_lunch(), share: 0.5), '250'));
    });

    test('sweetness, then size', () {
      for (final sugar in [0.0, 0.3, 0.5, 0.7]) {
        final b = _portion(_tap(_plate([_milkTea()]), sugar: sugar), '700');
        expect(_kcal(b)['total'], ((200 + 160 * sugar) * 1.4).round());
        expect(_read(b).sugar!.choice, sugar);
        _expectSameMeal(
            b, _tap(_portion(_plate([_milkTea()]), '700'), sugar: sugar));
      }
    });

    test('all three answers, then the amounts of both foods', () {
      final plate = _plate([_friedRice(), _milkTea()]);
      Map<String, dynamic> amounts(Map<String, dynamic> m) =>
          _portion(_portion(m, '250'), '700', 1);
      Map<String, dynamic> answers(Map<String, dynamic> m) =>
          _tap(m, share: 0.75, oil: 1.5, sugar: 0.3);
      _expectSameMeal(amounts(answers(plate)), answers(amounts(plate)));
      // In one visit, too.
      final both = (EditMealForm(_meal(answers(plate)))
            ..portion(0, '250')
            ..portion(1, '700'))
          .save(_now);
      _expectSameMeal(both, answers(amounts(plate)));
    });
  });

  group('the next photo is offered the food as the user left it', () {
    test('the amount with the answer, whichever came first', () {
      for (final (oil, kcal) in [(0.0, 327), (0.5, 385), (1.5, 501)]) {
        final rice = [_friedRice(), _soup()];
        for (final m in [
          _tap(_portion(_lunch(), '250'), oil: oil),
          _portion(_tap(_lunch(), oil: oil), '250'),
        ]) {
          expect(_kcal(m)['Fried rice (~250 g)'], kcal);
          expect(_offered(m, rice), (kcal, 'Fried rice (~250 g)'));
        }
      }
      for (final (sugar, kcal) in [(0.0, 280), (0.3, 347), (0.7, 437)]) {
        final tea = _plate([_milkTea()]);
        for (final m in [
          _tap(_portion(tea, '700'), sugar: sugar),
          _portion(_tap(tea, sugar: sugar), '700'),
        ]) {
          expect(_kcal(m)['total'], kcal);
          expect(_offered(m, [_milkTea()]), (kcal, 'Milk tea (~700 ml)'));
        }
      }
    });

    test('as it stands after every further answer, and not while half of it '
        'was eaten', () {
      const name = 'Fried rice (~250 g)';
      (num, String?)? offered(Map<String, dynamic> m) =>
          _offered(m, [_friedRice(), _soup()]);
      final saved = _portion(_lunch(), '250');
      final light = _tap(saved, oil: 0.5);
      expect(offered(light), (385, name));
      // The first answer brings everything back, the mark included.
      expect(_tap(light, oil: 1), saved);
      expect(offered(saved), (443, name));
      final half = _tap(light, share: 0.5);
      expect(offered(half), isNull);
      expect(offered(_tap(half, share: 1)), (385, name));
      expect(offered(_tap(_tap(half, oil: 0), share: 1)), (327, name));
      expect(offered(_tap(_tap(half, oil: 1), share: 1)), (443, name));
      // Another amount of the half is one of the whole, with the answer.
      final more = _portion(half, '300');
      expect(offered(more), isNull);
      final all = _tap(more, share: 1);
      expect(_kcal(all)['Fried rice (~300 g)'], closeTo(462, 2));
      expect(offered(all),
          (_kcal(all)['Fried rice (~300 g)'], 'Fried rice (~300 g)'));
    });

    test('and logged again as that', () {
      final light = _tap(_portion(_lunch(), '250'), oil: 0.5);
      final log = [
        _meal(light, date: '2026-12-19', id: 5),
        _meal(light, date: '2026-12-20', id: 6),
      ];
      final index = buildUsualIndex(log, now: _now);
      final list =
          usualMealList(index, now: _now, choices: UsualChoicesView.empty);
      final again = _stored(usualLogAnalysis(
          [...list.around, ...list.more].single, index, now: _now));
      expect(_kcal(again), {'Fried rice (~250 g)': 385, _miso: 80, 'total': 465});
      expect(usualMarkValid(safeFoodItems(again).first, _now), isTrue);
      expect(_offered(again, [_friedRice(), _soup()]),
          (385, 'Fried rice (~250 g)'));
    });
  });

  // Some providers give a food's calories only, and the protein, carbs and
  // fat of the meal. An amount typed shares these out between the foods.
  test('foods with calories only: the amount of one leaves the others in '
      'the share', () {
    Map<String, dynamic> food(String name, num kcal) =>
        {'name': name, 'estimated_calories': kcal, 'qty': 1};
    final plate = _stored({
      'is_food': true,
      'meal_description': 'Lunch',
      'total_calories': 760,
      'total_protein_g': 40,
      'total_carbs_g': 60,
      'total_fat_g': 40,
      'food_items': [
        food('Pork (~200 g)', 440),
        food('Greens (~120 g)', 90),
        food('Steamed rice (~180 g)', 230),
      ],
    });
    final b = _portion(_tap(plate, share: 0.5), '300');
    expect(_kcal(b)['total'], 490);
    expect(_kcal(_tap(b, share: 1)), {
      'Pork (~300 g)': 660,
      'Greens (~120 g)': 90,
      'Steamed rice (~180 g)': 230,
      'total': 980,
    });
    expect(_kcal(_tap(b, share: 0.25))['total'], 245);
    _expectSameMeal(b, _tap(_portion(plate, '300'), share: 0.5));
    // No number of the others is the user's.
    expect(
        buildUsualIndex([_meal(_tap(b, share: 1))], now: _now).records.keys,
        ['pork']);
  });

  group('an answer in use stays about the foods it moved', () {
    // 0.01 g of oil a gram: counted from 2 g on.
    Map<String, dynamic> chicken(int grams) => _food(
        'Grilled chicken breast (~$grams g)',
        [1.6 * grams, .3 * grams, 0, .04 * grams],
        oil: .01 * grams);

    test('also where one gets too little oil to count', () {
      final none = _tap(_plate([_friedRice(), chicken(400)]), oil: 0);
      expect(_kcal(none)['Grilled chicken breast (~400 g)'], 604);
      final small = _portion(none, '100', 1);
      expect(_kcal(small)['Grilled chicken breast (~100 g)'], 151);
      expect(_read(small).oil!.choice, 0);
      expect(_kcal(_tap(small, oil: 1)), {
        'Fried rice (~350 g)': 620,
        'Grilled chicken breast (~100 g)': 160,
        'total': 780,
      });
    });

    test('also where one gets another name after its amount', () {
      const name = 'Egg fried rice (~250 g)';
      for (final m in [
        _tap(_portion(_lunch(), '250'), oil: 0.5),
        _portion(_tap(_lunch(), oil: 0.5), '250'),
      ]) {
        final form = EditMealForm(_meal(m));
        form.draft.items[0].name = name;
        final named = form.save(_now);
        expect(usualMarkValid(safeFoodItems(named).first, _now), isTrue);
        expect(_read(named).oil!.choice, 0.5);
        expect(_kcal(_tap(named, oil: 1))[name], 443);
        expect(_kcal(_tap(named, oil: 0))[name], 327);
      }
    });

    test('and where one got its new name before, on another visit', () {
      Map<String, dynamic> named(Map<String, dynamic> m) =>
          (EditMealForm(_meal(m))
                ..draft.items[0].name = 'Egg fried rice (~350 g)')
              .save(_now);
      const name = 'Egg fried rice (~250 g)';
      final light = _portion(named(_tap(_lunch(), oil: 0.5)), '250');
      expect(_kcal(light)[name], 385);
      expect(_read(light).oil!.choice, 0.5);
      expect(_kcal(_tap(light, oil: 1))[name], 443);
      final half = _portion(named(_tap(_lunch(), share: 0.5)), '250');
      expect(_kcal(half)[name], 221);
      final all = _tap(half, share: 1);
      expect(_kcal(all), {name: 443, _miso: 80, 'total': 523});
      expect(_kcal(_tap(all, oil: 0.5))[name], 385);
    });

    test('and not about one that has enough only now', () {
      final none = _tap(_plate([_friedRice(), chicken(150)]), oil: 0);
      final large = _portion(none, '400', 1);
      expect(_kcal(large)['Grilled chicken breast (~400 g)'], 640);
      expect(_read(large).oil!.choice, 0);
      expect(_kcal(_tap(large, oil: 1)), {
        'Fried rice (~350 g)': 620,
        'Grilled chicken breast (~400 g)': 640,
        'total': 1260,
      });
    });

    test('however often the amounts of a large meal are rounded', () {
      var m = _tap(
          _plate([
            _food('Fried rice (~400 g)', [720, 20, 88, 32], oil: 20),
            _food('Milk tea (~200 ml)', [150, 2, 26, 4], sugar: 16),
            chicken(350),
          ]),
          oil: 0);
      m = _portion(_portion(_portion(m, '450.5'), '120', 2), '450.5', 2);
      expect(_read(m).oil!.choice, 0);
      expect(_kcal(_tap(m, oil: 1)), {
        'Fried rice (~450.5 g)': closeTo(811, 2),
        'Milk tea (~200 ml)': 150,
        'Grilled chicken breast (~450.5 g)': closeTo(721, 2),
        'total': closeTo(1682, 4),
      });
    });
  });

  group('while half of the meal is said to be eaten', () {
    test('an amount teaches nothing of the half, and all of the whole', () {
      Map<String, UsualRecord> learned(Map<String, dynamic> m) =>
          buildUsualIndex([_meal(m)], now: _now).records;
      final b = _portion(_tap(_plate([_friedRice()]), share: 0.5), '250');
      expect(_kcal(b)['total'], 221);
      expect(learned(b), isEmpty);
      final all = learned(_tap(b, share: 1)).values.single;
      expect(all.name, 'Fried rice (~250 g)');
      expect(all.numbers.kcal, 443);
    });

    test('a food added since, or typed over, was eaten as it stands: its '
        'amount changes that', () {
      final half = _tap(_lunch(), share: 0.5);
      final form = EditMealForm(_meal(half));
      form.draft.addItem().name = 'Pickles (~40 g)';
      form.calories(2, 20);
      final more = _portion(form.save(_now), '80', 2);
      expect(_kcal(more), {
        'Fried rice (~350 g)': 310,
        _miso: 40,
        'Pickles (~80 g)': 40,
        'total': 390,
      });
      expect(_read(more).share, 0.5);
      expect(_kcal(_tap(more, share: 1)), {
        'Fried rice (~350 g)': 620,
        _miso: 80,
        'Pickles (~80 g)': 40,
        'total': 740,
      });
      final typed =
          (EditMealForm(_meal(half))..calories(1, 100)).save(_now);
      expect(_kcal(_tap(_portion(typed, '150', 1), share: 1)), {
        'Fried rice (~350 g)': 620,
        'Miso soup (~150 ml)': 50,
        'total': 670,
      });
    });

    test('numbers a note gave since are for the amount that was eaten: the '
        'share is over, and another amount scales them', () {
      final half = _tap(_plate([_friedRice()]), share: 0.5);
      final [rice] = safeFoodItems(half);
      expect(rice['name'], 'Fried rice (~350 g)');
      EditMealForm noted() => EditMealForm(_meal(half))
        ..note(
            0,
            const MealCorrectionItem(
                name: 'Fried rice (~175 g)',
                calories: 280,
                protein: 9,
                carbs: 39,
                fat: 10));
      final b = noted().save(_now);
      expect(b['leftover'], isNull);
      expect(safeFoodItems(b).single.containsKey(kLeftFractionKey), isFalse);
      expect(buildUsualIndex([_meal(b)], now: _now).records, isEmpty,
          reason: 'an estimate is no number of the user');
      // The same amount typed later and in the visit the note was sent in.
      final c = _portion(b, '350');
      expect(_kcal(c)['Fried rice (~350 g)'], 560);
      expect(_kcal((noted()..portion(0, '350')).save(_now)), _kcal(c));
      final learned =
          buildUsualIndex([_meal(c)], now: _now).records.values.single;
      expect((learned.name, learned.numbers.kcal),
          ('Fried rice (~350 g)', 560));
    });

    test('a number typed before the share stays the user\'s, at the new '
        'amount', () {
      final typed =
          (EditMealForm(_meal(_lunch()))..calories(0, 500)).save(_now);
      final b = _portion(_tap(typed, share: 0.5), '700');
      final rice = safeFoodItems(_tap(b, share: 1)).first;
      expect(rice['estimated_calories'], 1000);
      expect(usualMarkValid(rice, _now), isTrue);
      expect(marksOwnNumbers(rice), isTrue);
      expect(_read(b).oil, isNull);
    });

    test('renamed after the amount, it is still the user\'s once whole', () {
      final b = _portion(_tap(_lunch(), share: 0.5), '250');
      final form = EditMealForm(_meal(b));
      form.draft.items[0].name = 'Egg fried rice (~250 g)';
      final rice = safeFoodItems(_tap(form.save(_now), share: 1)).first;
      expect(rice['name'], 'Egg fried rice (~250 g)');
      expect(usualMarkValid(rice, _now), isTrue);
      expect(rice['user'], containsPair('by', kMarkByPortion));
      expect(rice['user'], containsPair('ai_name', 'Fried rice (~350 g)'));
    });

    test('an amount, a new name and another food typed over, in one visit',
        () {
      final form = EditMealForm(_meal(_tap(_lunch(), share: 0.5, oil: 0.5)))
        ..portion(0, '250');
      form.draft.items[0].name = 'Egg fried rice (~250 g)';
      form.calories(1, 100);
      final b = form.save(_now);
      expect(_read(b).share, 0.5);
      expect(_read(b).oil!.choice, 0.5);
      expect(_kcal(_tap(b, share: 1, oil: 1)), {
        'Egg fried rice (~250 g)': closeTo(443, 1),
        _miso: 100,
        'total': closeTo(543, 1),
      });
    });
  });
}
