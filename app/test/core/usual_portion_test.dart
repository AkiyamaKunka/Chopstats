// A portion the user corrected and the user's usual numbers
// (core/usual_foods_logic.dart). The numbers learned from "Grilled chicken
// (~200 g)" are for 200 g, whatever amount the AI writes next, so the amount
// travels with them: Use and Log again write it into the food's name, the
// offer says it, and Undo takes it back. Otherwise the next amount typed
// scales 321 kcal from the AI's 140 g, and usual foods learns 459.
import 'dart:convert';

import 'package:calorie_tracker/core/coerce.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/edit_meal_form.dart';

const _chicken = 'Grilled chicken breast (~140 g)';
const _salad = 'Side salad (~80 g)';

Map<String, dynamic> _food(String name, num kcal, num p, num c, num f) => {
      'name': name,
      'estimated_calories': kcal,
      'protein_g': p,
      'carbs_g': c,
      'fat_g': f,
      'brand': '',
      'qty': 1,
      'unit': '',
    };

/// A lunch of [foods] at half past twelve on [day] of December.
Meal _lunch(int day, List<Map<String, dynamic>> foods,
    {bool corrected = false, String source = MealSource.appPhoto}) {
  num sum(String key) =>
      roundTenth(foods.fold<num>(0, (a, f) => a + (f[key] as num)));
  return _meal(
      day,
      {
        'is_food': true,
        'meal_description': 'Lunch',
        'total_calories': sum('estimated_calories'),
        'total_protein_g': sum('protein_g'),
        'total_carbs_g': sum('carbs_g'),
        'total_fat_g': sum('fat_g'),
        'food_items': foods,
      },
      corrected: corrected,
      source: source);
}

Meal _meal(int day, Map<String, dynamic> analysis,
        {bool corrected = true, String source = MealSource.appPhoto}) =>
    Meal(
      id: day,
      date: isoDate(_noon(day)),
      time: '12:30 PM',
      timestamp: '${isoDate(_noon(day))}T12:30:00.000',
      source: source,
      corrected: corrected,
      analysis: jsonDecode(jsonEncode(analysis)) as Map<String, dynamic>,
    );

DateTime _noon(int day) => DateTime(2026, 12, day, 12, 40);

/// The photo of [day]: the AI's chicken, and a salad nobody touches.
Meal _photo(int day, [int grams = 140]) => _lunch(day, [
      _food(
          'Grilled chicken breast (~$grams g)',
          (225 * grams / 140).round(),
          roundTenth(42.3 * grams / 140),
          0,
          roundTenth(5 * grams / 140)),
      _food(_salad, 30, 1, 5, 1),
    ]);

/// [meal] after [amount] typed into the Portion field of its first food.
Meal _portion(Meal meal, String amount) => _meal(
    meal.id, (EditMealForm(meal)..portion(0, amount)).save(_noon(meal.id)));

UsualOffer? _offer(Meal meal, List<Meal> log) => usualOfferFor(
    meal, buildUsualIndex([...log, meal], now: _noon(meal.id)),
    now: _noon(meal.id),
    lookupTakesIt: false,
    choices: UsualChoicesView.empty);

/// [meal] after Use my numbers.
Meal _use(Meal meal, List<Meal> log) => _meal(
    meal.id,
    applyUsualOffer(meal.analysis, _offer(meal, log)!, now: _noon(meal.id))!);

/// The first food's name and calories.
(String, num) _first(Meal meal) {
  final food = safeFoodItems(meal.analysis).first;
  return (food['name'] as String, food['estimated_calories'] as num);
}

/// The first food's four numbers.
List<num> _numbers(Meal meal) => [
      for (final k in kFoodNumberKeys)
        safeFoodItems(meal.analysis).first[k] as num,
    ];

/// What Log again writes on [day] for the one meal the list has.
Meal _logAgain(int day, List<Meal> log) {
  final index = buildUsualIndex(log, now: _noon(day));
  final list = usualMealList(index,
      now: _noon(day), choices: UsualChoicesView.empty);
  final row = [...list.around, ...list.more].single;
  return _meal(day, usualLogAnalysis(row, index, now: _noon(day)),
      corrected: false, source: MealSource.appRepeat);
}

void main() {
  test('three days of one lunch: the amount typed on day 1 is still the '
      'amount on day 3, for the same calories', () {
    // Day 1: the AI says 140 g, the user 200 g.
    final day1 = _portion(_photo(15), '200');
    expect(_first(day1), ('Grilled chicken breast (~200 g)', 321));

    // Day 2: the same guess, and the usual numbers with their amount.
    final offer = _offer(_photo(17), [day1])!.items.single;
    expect(offer.ai.kcal, 225);
    expect(offer.mine, (kcal: 321, p: 60.4, c: 0, f: 7.1));
    expect(offer.nameAtMine, 'Grilled chicken breast (~200 g)');
    final used = _use(_photo(17), [day1]);
    expect(_first(used), ('Grilled chicken breast (~200 g)', 321));
    expect(used.analysis['total_calories'], 351);

    // The field now shows 200, and the same 200 typed again is no change.
    expect(_portion(used, '200').analysis, used.analysis);
    for (final (amount, kcal) in [('100', 161), ('140', 225), ('250', 401)]) {
      expect(_first(_portion(used, amount)),
          ('Grilled chicken breast (~$amount g)', kcal));
    }

    // Day 3: what was learned on day 2 is 321 for 200 g, too.
    final day2 = _portion(used, '200');
    final next = _offer(_photo(19), [day1, day2])!.items.single;
    expect(next.fromDate, '2026-12-17');
    expect(next.mine.kcal, 321);
    expect(_first(_use(_photo(19), [day1, day2])),
        ('Grilled chicken breast (~200 g)', 321));
  });

  test('another guess of the AI\'s gives the same offer: the user\'s '
      'calories for the user\'s amount', () {
    final day1 = _portion(_photo(15), '200');
    for (final grams in [120, 160, 170, 180]) {
      final used = _use(_photo(17, grams), [day1]);
      expect(_first(used), ('Grilled chicken breast (~200 g)', 321),
          reason: 'the AI said $grams g');
      expect(_first(_portion(used, '100')).$2, 161);
    }
  });

  test('the amount stays the user\'s where the AI guesses it too, and where '
      'the first one is typed back another day', () {
    // Day 2: the AI also says 200 g, for fewer calories.
    final day1 = _portion(_photo(15, 170), '200');
    final same = _lunch(
        17, [_food('Grilled chicken breast (~200 g)', 250, 47, 0, 5.6)]);
    final day2 = _use(same, [day1]);
    expect(_first(day2), ('Grilled chicken breast (~200 g)', 321));
    // Day 3: Use was the last word on this food, and it is about 200 g.
    expect(_first(_use(_photo(19, 160), [day1, day2])),
        ('Grilled chicken breast (~200 g)', 321));
    expect(_first(_logAgain(19, [day1, day2, _photo(18, 160)])),
        ('Grilled chicken breast (~200 g)', 321));

    final back = _portion(_portion(_photo(15), '200'), '140');
    expect(_first(back), (_chicken, 225));
    expect(_first(_use(_photo(17, 180), [back])), (_chicken, 225));
  });

  test('offers still compare the AI\'s amounts, so a much larger plate gets '
      'none', () {
    final day1 = _portion(_photo(15), '200');
    expect(_offer(_photo(17, 200), [day1]), isNull,
        reason: '200 g is not what the AI called 140 g');
    final food = safeFoodItems(_use(_photo(17), [day1]).analysis).first;
    expect(food['user'], containsPair('ai_name', _chicken));
    expect(usualMarkValid(food, _noon(17)), isTrue);
  });

  test('calories typed by hand are for the AI\'s own amount: every name keeps '
      'its own', () {
    final typed = _meal(
        15, (EditMealForm(_photo(15))..calories(0, 321)).save(_noon(15)));
    final offer = _offer(_photo(17, 160), [typed])!;
    expect(offer.items.single.nameAtMine, isNull);
    expect(_first(_use(_photo(17, 160), [typed])),
        ('Grilled chicken breast (~160 g)', 321));
  });

  group('the amount is written as the food\'s name has it', () {
    /// The first food of the next photo, [there], after [amount] was typed
    /// over the portion of [here] two days before.
    (String, num) next(String here, num kcal, String amount, String there) =>
        _first(_use(_lunch(17, [_food(there, kcal, 5, 20, 5)]),
            [_portion(_lunch(15, [_food(here, kcal, 5, 20, 5)]), amount)]));

    test('weights, volumes, counts and a name with none', () {
      expect(next('Steamed rice (~180 g)', 234, '260', 'Steamed rice (~200 g)'),
          ('Steamed rice (~260 g)', 338));
      expect(next('米饭（约150克）', 174, '200', '米饭（约160克）'),
          ('米饭（约200克）', 232));
      expect(next('Oat milk (250 ml)', 120, '400', 'Oat milk (~0.25 L)'),
          ('Oat milk (~0.4 L)', 192));
      expect(next('Dumplings (6 pieces)', 300, '10', 'Dumplings (6 pieces)'),
          ('Dumplings (10 pieces)', 500));
      expect(next('Fries (large)', 480, '0.5', 'Fries (large)'),
          ('Fries (large) (0.5 serving)', 240));
      expect(next('Hot pot (1,200 g)', 2100, '1000', 'Hot pot (1,250 g)'),
          ('Hot pot (1000 g)', 1750));
      expect(next('Toast (2 slices, ~60 g)', 160, '90', 'Toast (2 slices, ~60 g)'),
          ('Toast (3 slices, ~90 g)', 240));
    });

    test('a count beside a weight is the user\'s too, where both names count '
        'the same', () {
      expect(
          next('Boiled egg (1 large, ~50 g)', 70, '100',
              'Boiled egg (1 large, ~55 g)'),
          ('Boiled egg (2 large, ~100 g)', 140));
      expect(next('水煮蛋（1个，约50克）', 70, '100', '水煮蛋（1个，约55克）'),
          ('水煮蛋（2个，约100克）', 140));
      expect(
          next('Chicken nuggets (6 pieces, ~100 g)', 290, '50',
              'Chicken nuggets (6 pieces, ~120 g)'),
          ('Chicken nuggets (3 pieces, ~50 g)', 145));
      expect(
          next('Fish finger (2 pieces, ~60 g)', 130, '30',
              'Fish finger (2 pieces, ~70 g)'),
          ('Fish finger (1 piece, ~30 g)', 65));
      // Counted in another way, it moves along with the weight, as when the
      // weight is typed.
      expect(
          next('Boiled egg (1 large, ~50 g)', 70, '100',
              'Boiled egg (3 pieces, ~150 g)'),
          ('Boiled egg (2 pieces, ~100 g)', 140));
    });

    test('ounces beside grams are one kind; a count beside a weight is not',
        () {
      expect(next('Salmon (~5 oz)', 290, '7', 'Salmon (~150 g)'),
          ('Salmon (~198 g)', 406));
      expect(next('Salmon (~150 g)', 290, '200', 'Salmon (~5 oz)'),
          ('Salmon (~7.05 oz)', 387));
      expect(next('Toast (2 slices)', 160, '3', 'Toast (~60 g)'),
          ('Toast (~60 g)', 240));
      expect(next('Toast (~60 g)', 160, '90', 'Toast'), ('Toast', 240));
    });
  });

  test('an amount typed into the name is the user\'s own as well, also where '
      'the AI gave none', () {
    for (final ai in ['Grilled chicken breast', _chicken]) {
      final form = EditMealForm(_lunch(15, [_food(ai, 225, 42.3, 0, 5)]));
      form.draft.items[0].name = 'Grilled chicken breast (200 g)';
      form.calories(0, 330);
      final day1 = _meal(15, form.save(_noon(15)));
      expect(_first(_use(_photo(17), [day1])),
          ('Grilled chicken breast (~200 g)', 330));
    }
  });

  test('an amount is the user\'s in any writing: the AI\'s own, typed back, '
      'reads "0.5" for its "1/2"', () {
    for (final (ai, kcal, other, back, photo, there, name) in [
      ('Cooked oatmeal (1/2 cup)', 150, '1', '0.5', //
          'Cooked oatmeal (2/3 cup)', 200, 'Cooked oatmeal (0.5 cup)'),
      ('Soy milk (1,000 ml)', 500, '500', '1000', //
          'Soy milk (800 ml)', 400, 'Soy milk (1000 ml)'),
      ('Steak (8.0 oz)', 600, '4', '8', 'Steak (10 oz)', 750, 'Steak (8 oz)'),
    ]) {
      final typed = _portion(
          _portion(_lunch(15, [_food(ai, kcal, 5, 20, 5)]), other), back);
      expect(_first(typed), (name, kcal));
      expect(
          _first(_use(_lunch(17, [_food(photo, there, 5, 20, 5)]), [typed])),
          (name, kcal));
    }
  });

  test('an amount typed in the visit a note was sent in is the user\'s, too',
      () {
    const thigh = MealCorrectionItem(
        name: 'Grilled chicken thigh (~140 g)',
        calories: 290, protein: 35, carbs: 0, fat: 16);
    for (final (amount, kcal) in [('180', 373), ('200', 414)]) {
      final form = EditMealForm(_photo(15))
        ..note(0, thigh)
        ..portion(0, amount);
      final day1 = _meal(15, form.save(_noon(15)));
      final name = 'Grilled chicken thigh (~$amount g)';
      expect(_first(day1), (name, kcal));
      final used =
          _use(_lunch(17, [_food(thigh.name, 290, 35, 0, 16)]), [day1]);
      expect(_first(used), (name, kcal));
      expect(_first(_portion(used, amount)).$2, kcal);
    }
  });

  group('numbers used for a food the AI gave no weight', () {
    const bare = ['Grilled chicken breast (1 breast)', 'Grilled chicken breast'];
    Meal counted(int day, String name) =>
        _lunch(day, [_food(name, 225, 42.3, 0, 5)]);

    test('are still for the user\'s 200 g where the AI weighs it again', () {
      for (final name in bare) {
        final day1 = _portion(_photo(15), '200');
        final day2 = _use(counted(17, name), [day1]);
        expect(_first(day2), (name, 321));
        final offer = _offer(_photo(19), [day1, day2])!.items.single;
        expect(offer.fromDate, '2026-12-17');
        final day3 = _use(_photo(19), [day1, day2]);
        expect(_first(day3), ('Grilled chicken breast (~200 g)', 321));
        expect(_first(_portion(day3, '200')).$2, 321);
        expect(_first(_logAgain(19, [day1, day2, _photo(18)])),
            ('Grilled chicken breast (~200 g)', 321));
        // Nor are they for a plate the AI takes for much more than it took
        // the user's 200 g for.
        expect(_offer(_photo(19, 400), [day1, day2]), isNull);
      }
    });

    test('also under the AI\'s name for a food the user calls another', () {
      Meal fillet(int day) {
        final form = EditMealForm(_photo(day));
        form.draft.items[0].name = 'Chicken fillet (~140 g)';
        form.portion(0, '200');
        return _meal(day, form.save(_noon(day)));
      }

      final log = [fillet(8), fillet(9)];
      final day3 = _use(counted(10, bare.first), log);
      expect(_first(day3), (bare.first, 321));
      expect(_first(_use(_photo(12), [...log, day3])),
          ('Grilled chicken breast (~200 g)', 321));
    });

    test('and those the user typed for it are not', () {
      for (final name in bare) {
        final day1 = _portion(_photo(15), '200');
        final typed = _meal(17,
            (EditMealForm(counted(17, name))..calories(0, 400)).save(_noon(17)));
        final offer = _offer(_photo(19), [day1, typed])!.items.single;
        expect(offer.mine.kcal, 400);
        expect(offer.nameAtMine, isNull);
      }
    });
  });

  test('numbers an older version used, under the AI\'s amount, are for the '
      'user\'s as well', () {
    // 1.9.0 had no Portion field: the amount was typed into the name. Its Use
    // left the name alone.
    final form = EditMealForm(_photo(15));
    form.draft.items[0].name = 'Grilled chicken breast (200 g)';
    form.calories(0, 321);
    final day1 = _meal(15, form.save(_noon(15)));
    final n = _numbers(day1);
    final photo = _photo(17);
    final day2 = _meal(17, {
      ...photo.analysis,
      'food_items': [
        {
          ...safeFoodItems(photo.analysis).first,
          for (final (i, k) in kFoodNumberKeys.indexed) k: n[i],
          'user': {'set': true, 'at': usualStamp(_noon(17)), 'n': n, 'qty': 1},
        },
      ],
    });
    expect(_first(day2), (_chicken, 321));
    final day3 = _use(_photo(19), [day1, day2]);
    expect(_first(day3), ('Grilled chicken breast (~200 g)', 321));
    expect(_first(_portion(day3, '200')).$2, 321);
  });

  group('Undo', () {
    test('puts the name back with the numbers', () {
      final photo = _photo(17), day1 = _portion(_photo(15), '200');
      final used = _use(photo, [day1]);
      final undo = UsualUndo(
          before: photo.analysis, after: used.analysis, indices: const [0]);
      expect(revertUsualOffer(used.analysis, undo), photo.analysis);
      // And so another Use has the same to offer.
      expect(_offer(photo, [day1])!.items.single.mine.kcal, 321);
    });

    test('does nothing once another amount or name was given since', () {
      final photo = _photo(17), day1 = _portion(_photo(15), '200');
      final used = _use(photo, [day1]);
      final undo = UsualUndo(
          before: photo.analysis, after: used.analysis, indices: const [0]);
      expect(revertUsualOffer(_portion(used, '250').analysis, undo), isNull);
      final renamed = {
        ...used.analysis,
        'food_items': [
          {...safeFoodItems(used.analysis).first, 'name': 'Turkey (~200 g)'},
          safeFoodItems(used.analysis).last,
        ],
      };
      expect(revertUsualOffer(renamed, undo), isNull);
    });

    test('leaves a name alone that Use left alone', () {
      final typed = _meal(
          15, (EditMealForm(_photo(15))..calories(0, 321)).save(_noon(15)));
      final photo = _photo(17);
      final used = _use(photo, [typed]);
      final undo = UsualUndo(
          before: photo.analysis, after: used.analysis, indices: const [0]);
      final back = revertUsualOffer({
        ...used.analysis,
        'food_items': [
          {...safeFoodItems(used.analysis).first, 'name': 'Turkey (~140 g)'},
          safeFoodItems(used.analysis).last,
        ],
      }, undo)!;
      expect(safeFoodItems(back).first,
          containsPair('name', 'Turkey (~140 g)'));
      expect(safeFoodItems(back).first, containsPair('estimated_calories', 225));
    });
  });

  test('another amount is no other food: the lunch stays one row, also under '
      'a name the user gave it twice', () {
    Meal renamed(int day) {
      final form = EditMealForm(_photo(day));
      form.draft.items[0].name = 'Chicken fillet (~140 g)';
      form.calories(0, 260);
      return _meal(day, form.save(_noon(day)));
    }

    final log = [
      renamed(8),
      renamed(9),
      _photo(10),
      _portion(_photo(11), '200'),
    ];
    final index = buildUsualIndex(log, now: _noon(12));
    expect(index.groups.values.single.meals, hasLength(4));
  });

  group('Log again', () {
    test('writes the amount the numbers are for', () {
      final log = [_portion(_photo(15), '200'), _photo(17)];
      final again = _logAgain(19, log);
      expect(_first(again), ('Grilled chicken breast (~200 g)', 321));
      final food = safeFoodItems(again.analysis).first;
      expect(food['user'], containsPair('ai_name', _chicken));
      expect(usualMarkValid(food, _noon(19)), isTrue);
      expect(_first(_portion(again, '100')).$2, 161);
      // The copy is one more day of the same lunch, and teaches the same.
      final index = buildUsualIndex([...log, again], now: _noon(20));
      expect(index.groups.values.single.meals, hasLength(3));
      expect(_first(_use(_photo(21), [...log, again])),
          ('Grilled chicken breast (~200 g)', 321));
    });

    test('of a food the AI counted by the piece: its count stays the AI\'s',
        () {
      Meal toast(int day, String amount, num kcal) =>
          _lunch(day, [_food('Toast ($amount)', kcal, 5, 20, 5)]);
      final log = [_portion(toast(15, '~60 g', 160), '90')];
      log.addAll([toast(17, '2 slices', 160), toast(18, '2 slices', 160)]);
      final again = _logAgain(19, log);
      expect(_first(again), ('Toast (2 slices)', 240));
      log.add(again);
      // Two slices for those calories say nothing of four.
      expect(_offer(toast(20, '4 slices', 320), log), isNull);
      expect(_offer(toast(20, '2 slices', 160), log)!.items.single.nameAtMine,
          isNull);
      expect(_first(_use(toast(20, '~60 g', 160), log)),
          ('Toast (~90 g)', 240));
    });

    test('of a food the user called something else on another day: the '
        'amount the AI gave it is still the AI\'s', () {
      Meal rice(int day, String name, [num kcal = 250]) =>
          _lunch(day, [_food(name, kcal, 5, 50, 3)]);
      final form = EditMealForm(rice(15, 'Fried rice (~140 g)'))
        ..calories(0, 300);
      form.draft.items.first.name = 'Sticky rice (~140 g)';
      final log = [
        _meal(15, form.save(_noon(15))),
        rice(17, 'Sticky rice (~150 g)'),
        rice(18, 'Sticky rice (~150 g)'),
      ];
      final again = _logAgain(19, log);
      expect(_first(again), ('Sticky rice (~150 g)', 300));
      log.add(again);
      expect(
          _offer(rice(20, 'Sticky rice (~170 g)', 340), log)!
              .items
              .single
              .nameAtMine,
          isNull);
    });

    test('of a meal with another amount of the user\'s: the numbers logged '
        'and the amount beside them are from one meal', () {
      // The lunch of the 15th is corrected on the 18th, after the one of the
      // 17th: its numbers are the newest.
      final late = _meal(
          15, (EditMealForm(_photo(15))..calories(0, 230)).save(_noon(18)));
      final again = _logAgain(19, [late, _portion(_photo(17), '250')]);
      expect(_first(again), ('Grilled chicken breast (~140 g)', 230));
    });
  });

  test('calories without protein, carbs and fat: the amount goes along only '
      'where the food has none of these either', () {
    Meal whisky(int day) => _lunch(day, [_food('Whisky (~45 ml)', 100, 0, 0, 0)]);
    final day1 = _portion(whisky(15), '90');
    expect(_first(day1), ('Whisky (~90 ml)', 200));
    final used = _use(whisky(17), [day1]);
    expect(_first(used), ('Whisky (~90 ml)', 200));
    expect(safeFoodItems(used.analysis).first['user'],
        {'qty': 1, 'ai_name': 'Whisky (~45 ml)'});
    expect(_first(_portion(used, '45')).$2, 100);
    expect(_first(_logAgain(19, [day1, whisky(17)])), ('Whisky (~90 ml)', 200));

    // The AI's carbs beside the user's calories: no amount is right for both.
    final sour = _lunch(17, [_food('Whisky (~45 ml)', 100, 0, 6, 0)]);
    expect(_offer(sour, [day1])!.items.single.nameAtMine, isNull);
    expect(_first(_use(sour, [day1])), ('Whisky (~45 ml)', 200));
  });
}
