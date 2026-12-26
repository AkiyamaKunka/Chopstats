// Quick check and Edit meal in turn. The user answers a question, then edits
// the meal (adds a forgotten food, types a number, renames or removes a
// food, corrects it with a note), then answers again. What must hold:
//   * an answer stays in use for the foods it changed, so giving it twice is
//     giving it once, and the first answer brings those foods back;
//   * a number typed since stays as typed, whatever is answered next;
//   * where a share was given and nothing of it is left, the meal is whole
//     as it stands, and is asked about as any other.
// Every edit goes through the form Edit meal uses (ui/meal_edit_logic.dart).
import 'dart:convert';
import 'dart:math';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fuzz/fuzz_support.dart';

final _now = DateTime.utc(2026, 12, 21, 18);

Map<String, dynamic> _stored(Map<String, dynamic> m) =>
    jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

Meal _meal(Map<String, dynamic> analysis, {bool corrected = true}) => Meal(
      id: 7,
      date: '2026-12-21',
      time: '12:30 PM',
      timestamp: '2026-12-21T12:30:00.000',
      source: MealSource.appPhoto,
      imageHash: 'abc',
      corrected: corrected,
      analysis: analysis,
    );

const _eggplant = 'Braised eggplant (~300 g)';
const _rice = 'Steamed rice (~180 g)';

/// Eggplant with 24 g of oil (216 kcal), and rice: 660 kcal.
Map<String, dynamic> _supper() => _stored({
      'is_food': true,
      'meal_description': 'Braised eggplant and rice',
      'total_calories': 660,
      'total_protein_g': 10,
      'total_carbs_g': 74,
      'total_fat_g': 34.5,
      'food_items': [
        {
          'name': _eggplant,
          'added_fat_g': 24,
          'added_sugar_g': 0,
          'estimated_calories': 430,
          'protein_g': 6,
          'carbs_g': 24,
          'fat_g': 34,
        },
        {
          'name': _rice,
          'added_fat_g': 0,
          'added_sugar_g': 0,
          'estimated_calories': 230,
          'protein_g': 4,
          'carbs_g': 50,
          'fat_g': 0.5,
        },
      ],
    });

MealCheck _read(Map<String, dynamic> m) => readMealCheck(m, now: _now);

/// The meal after one answer, as it is stored.
Map<String, dynamic> _tap(Map<String, dynamic> m,
        {double? share, double? oil, double? sugar}) =>
    _stored(
        withMealCheck(m, share: share, oil: oil, sugar: sugar, now: _now)!);

/// The meal after [change] in Edit meal and Save, its totals the foods' sums
/// as the form shows them once a food's number changed.
Map<String, dynamic> _edit(
    Map<String, dynamic> m, void Function(MealDraft form) change) {
  final form = MealDraft.fromMeal(_meal(m));
  change(form);
  final sums = form.itemTotals();
  form
    ..calories = '${sums.calories}'
    ..protein = '${sums.protein}'
    ..carbs = '${sums.carbs}'
    ..fat = '${sums.fat}';
  expect(form.validate(), isEmpty);
  return _stored(form.toAnalysis(now: _now));
}

Map<String, dynamic> _add(Map<String, dynamic> m, String name, int kcal) =>
    _edit(
        m,
        (form) => form.addItem()
          ..name = name
          ..calories = '$kcal');

/// [kcal] typed over the food at [place].
Map<String, dynamic> _type(Map<String, dynamic> m, int place, int kcal) =>
    _edit(m, (form) => form.items[place].calories = '$kcal');

Map<String, dynamic> _remove(Map<String, dynamic> m, int place) =>
    _edit(m, (form) => form.items.removeAt(place));

/// Each food's calories by name, and the total.
Map<String, num> _kcal(Map<String, dynamic> m) => {
      for (final food in (m['food_items'] as List).cast<Map>())
        '${food['name']}': food['estimated_calories'] as num,
      'total': m['total_calories'] as num,
    };

void main() {
  group('after Light', () {
    late Map<String, dynamic> light;
    setUp(() {
      light = _tap(_supper(), oil: 0.5);
      expect(_kcal(light), {_eggplant: 322, _rice: 230, 'total': 552});
    });

    /// Light is still the answer, for the eggplant's 24 g; the other
    /// answers move the eggplant alone.
    void expectLight(Map<String, dynamic> edited, Map<String, num> others) {
      Map<String, num> with_(num eggplant) => {
            _eggplant: eggplant,
            ...others,
            'total': eggplant + others.values.fold<num>(0, (a, b) => a + b),
          };
      expect(_kcal(edited), with_(322));
      final c = _read(edited);
      expect(c.oil!.choice, 0.5);
      expect(c.oil!.grams, 12);
      expect(withMealCheck(edited, oil: 0.5, now: _now), isNull,
          reason: 'Light twice is Light');
      expect(_kcal(_tap(edited, oil: 0)), with_(214));
      expect(_kcal(_tap(edited, oil: 1.5)), with_(538));
      final normal = _tap(edited, oil: 1);
      expect(_kcal(normal), with_(430));
      expect(_read(normal).oil!.grams, 24);
      expect(_read(normal).oil!.choice, isNull);
      expect(_kcal(_tap(normal, oil: 0.5)), with_(322));
    }

    test('a forgotten soup is added', () {
      expectLight(_add(light, 'Miso soup', 80), {_rice: 230, 'Miso soup': 80});
    });

    test('the rice is typed over', () {
      expectLight(_type(light, 1, 300), {_rice: 300});
    });

    test('the rice is removed', () {
      expectLight(_remove(light, 1), const {});
    });

    test('the eggplant is renamed and the rice typed over', () {
      final edited = _edit(light, (form) {
        form.items[0].name = 'Eggplant';
        form.items[1].calories = '300';
      });
      expect(_read(edited).oil!.choice, 0.5);
      expect(_kcal(_tap(edited, oil: 1)),
          {'Eggplant': 430, _rice: 300, 'total': 730});
    });

    test('a note changes the rice', () {
      final noted = _edit(light, (form) {
        final answer = form.withCorrection(
            const MealCorrectionProposal(changed: {
              1: MealCorrectionItem(
                  name: 'Fried rice',
                  calories: 340,
                  protein: 6,
                  carbs: 52,
                  fat: 11),
            }),
            step: 1);
        form.items = answer.items;
      });
      expectLight(noted, {'Fried rice': 340});
    });

    test('the eggplant itself is typed over: that number is the user\'s, and '
        'no oil is asked about', () {
      final typed = _type(light, 0, 400);
      expect(_kcal(typed), {_eggplant: 400, _rice: 230, 'total': 630});
      final c = _read(typed);
      expect(c.canShare, isTrue);
      expect(c.oil, isNull);
      for (final oil in kMealCheckOils) {
        expect(withMealCheck(typed, oil: oil, now: _now), isNull);
      }
    });

    test('the eggplant is removed: there is no oil left to ask about', () {
      final c = _read(_remove(light, 0));
      expect(c.canShare, isTrue);
      expect(c.oil, isNull);
    });

    test('calories are moved from one food to the other, and the total stays',
        () {
      final moved = _edit(light, (form) {
        form.items[0].calories = '302';
        form.items[1].calories = '250';
      });
      expect(moved['total_calories'], 552);
      expect(_read(moved).oil, isNull);
      expect(withMealCheck(moved, oil: 1, now: _now), isNull);
    });
  });

  group('after ½', () {
    late Map<String, dynamic> half;
    setUp(() {
      half = _tap(_supper(), share: 0.5);
      expect(_kcal(half), {_eggplant: 215, _rice: 115, 'total': 330});
    });

    test('a forgotten soup is what the user ate of it, whatever share is '
        'said of the rest', () {
      final edited = _add(half, 'Miso soup', 80);
      expect(edited['total_calories'], 410);
      expect(_read(edited).share, 0.5);
      expect(withMealCheck(edited, share: 0.5, now: _now), isNull,
          reason: 'half twice is half');
      final all = _tap(edited, share: 1);
      expect(_kcal(all),
          {_eggplant: 430, _rice: 230, 'Miso soup': 80, 'total': 740});
      expect(_read(all).share, 1);
      expect(_kcal(_tap(edited, share: 0.75)),
          {_eggplant: 323, _rice: 172, 'Miso soup': 80, 'total': 575});
      // Also once the plate was whole in between.
      expect(_kcal(_tap(all, share: 0.5)), _kcal(edited));
      // The soup never had a share, so its number was never put back either.
      expect(_kcal(_tap(_tap(all, share: 0.25), share: 1)), _kcal(all));
    });

    test('a number typed over one food stays, and the other goes back', () {
      final typed = _type(half, 0, 300);
      expect(typed['total_calories'], 415);
      expect(_read(typed).share, 0.5);
      expect(_read(typed).oil, isNull, reason: 'no oil is known in it');
      final all = _tap(typed, share: 1);
      expect(_kcal(all), {_eggplant: 300, _rice: 230, 'total': 530});
      expect(_kcal(_tap(all, share: 0.25)),
          {_eggplant: 300, _rice: 58, 'total': 358});
      expect(_kcal(_tap(all, share: 0.5)), _kcal(typed));
    });

    test('a food removed is gone, and the share is of the rest', () {
      final edited = _remove(half, 1);
      expect(_read(edited).share, 0.5);
      expect(_kcal(_tap(edited, share: 1)), {_eggplant: 430, 'total': 430});
    });

    test('the oil is answered after the soup', () {
      final edited = _add(half, 'Miso soup', 80);
      expect(_read(edited).oil!.grams, 12);
      final light = _tap(edited, oil: 0.5);
      expect(_kcal(light),
          {_eggplant: 161, _rice: 115, 'Miso soup': 80, 'total': 356});
      expect(_kcal(_tap(light, share: 1)),
          {_eggplant: 322, _rice: 230, 'Miso soup': 80, 'total': 632});
      expect(_kcal(_tap(light, share: 1, oil: 1)),
          {_eggplant: 430, _rice: 230, 'Miso soup': 80, 'total': 740});
    });

    test('a number typed before the share is part of the plate, and one typed '
        'since is not', () {
      final typed = _tap(_type(_supper(), 1, 300), share: 0.5);
      expect(_kcal(typed), {_eggplant: 215, _rice: 150, 'total': 365});
      final soup = _add(typed, 'Miso soup', 80);
      final all = _tap(soup, share: 1);
      expect(_kcal(all),
          {_eggplant: 430, _rice: 300, 'Miso soup': 80, 'total': 810});
      // And it is the user's number again, not the AI's.
      final rice = (all['food_items'] as List)[1];
      expect(usualMarkValid(rice, _now), isTrue);
      final renamed = _edit(typed, (form) => form.items[1].name = 'Congee');
      final back = (_tap(renamed, share: 1)['food_items'] as List)[1] as Map;
      expect(back['name'], 'Congee');
      expect(back['estimated_calories'], 300);
      expect(usualMarkValid(back, _now), isTrue);
      expect(back['user'], containsPair('ai_name', _rice));
    });

    test('the number that stood there, typed again, is a typed one', () {
      final typed = _type(_type(half, 0, 216), 0, 215);
      expect(_kcal(typed), _kcal(half));
      expect(_read(typed).share, 0.5);
      expect(_kcal(_tap(typed, share: 1)),
          {_eggplant: 215, _rice: 230, 'total': 445});
    });

    test('a food added with the name and the numbers of another is not that '
        'one', () {
      final lemon = _tap(_add(_supper(), 'Lemon', 6), share: 0.5);
      final two = _add(lemon, 'Lemon', 3);
      expect(two['total_calories'], 336);
      final all = _tap(two, share: 1);
      expect((all['food_items'] as List).map((f) => f['estimated_calories']),
          [430, 230, 6, 3]);
      expect(all['total_calories'], 669);
    });

    test('calories are moved from one food to the other, and the total stays',
        () {
      final three = _tap(_add(_supper(), 'Miso soup', 80), share: 0.5);
      expect(_kcal(three),
          {_eggplant: 215, _rice: 115, 'Miso soup': 40, 'total': 370});
      final moved = _edit(three, (form) {
        form.items[1].calories = '125';
        form.items[2].calories = '30';
      });
      expect(moved['total_calories'], 370);
      expect(_kcal(_tap(moved, share: 1)),
          {_eggplant: 430, _rice: 125, 'Miso soup': 30, 'total': 585});
    });

    test('once all else is gone from the whole plate, a share is of what is '
        'left', () {
      final plate = _edit(_supper(), (form) => form.addItem().name = 'Water');
      final typed = _type(_tap(plate, share: 0.5), 0, 300);
      final left = _remove(_tap(typed, share: 1), 1);
      expect(_kcal(left), {_eggplant: 300, 'Water': 0, 'total': 300});
      final again = _tap(left, share: 0.5);
      expect(_kcal(again), {_eggplant: 150, 'Water': 0, 'total': 150});
      expect(_read(again).share, 0.5);
      expect(_kcal(_tap(again, share: 1)), _kcal(left));
    });

    test('what a note changed is what was eaten, too', () {
      final noted = _edit(half, (form) {
        final answer = form.withCorrection(
            const MealCorrectionProposal(changed: {
              1: MealCorrectionItem(
                  name: 'Fried rice',
                  calories: 170,
                  protein: 3,
                  carbs: 26,
                  fat: 5.5),
            }),
            step: 1);
        form.items = answer.items;
      });
      expect(_read(noted).share, 0.5);
      final all = _tap(noted, share: 1);
      expect(_kcal(all), {_eggplant: 430, 'Fried rice': 170, 'total': 600});
      final again = _tap(all, share: 0.5);
      expect(_kcal(again), _kcal(noted));
      expect(_kcal(_tap(again, share: 1)), _kcal(all));
    });

    test('nothing of the share is left, though the AI gave the numbers since: '
        'the meal is whole as it stands', () {
      // Water is no share of anything.
      final plate = _edit(_supper(), (form) => form.addItem().name = 'Water');
      final noted = _edit(_tap(plate, share: 0.5), (form) {
        final answer = form.withCorrection(
            const MealCorrectionProposal(changed: {
              0: MealCorrectionItem(
                  name: _eggplant,
                  calories: 250,
                  protein: 3,
                  carbs: 14,
                  fat: 20),
              1: MealCorrectionItem(
                  name: _rice,
                  calories: 140,
                  protein: 3,
                  carbs: 30,
                  fat: 0.5),
            }),
            step: 1);
        form.items = answer.items;
      });
      expect(noted['total_calories'], 390);
      expect(noted.containsKey('leftover'), isFalse);
      expect(eatenInPart(noted), isFalse);
      expect(_read(noted).share, 1);
      final half = _tap(noted, share: 0.5);
      expect(half['total_calories'], 195);
      expect(_kcal(_tap(half, share: 1)), _kcal(noted));
    });
  });

  group('every number typed since is the user\'s', () {
    UsualIndex index(Map<String, dynamic> m) => buildUsualIndex([_meal(m)],
        now: DateTime.utc(2026, 12, 21, 19));
    num? learned(Map<String, dynamic> m, String name) => index(m)
        .recordFor(usualNameKey(name)!, excludeMealId: -1)
        ?.record
        .numbers
        .kcal;

    Map<String, dynamic> typedAll(Map<String, dynamic> m) => _edit(m, (form) {
          form.items[0].calories = '300';
          form.items[1].calories = '120';
        });

    test('the share is over: the meal is whole as it stands, and My usual '
        'foods learns from it as from any other', () {
      final typed = typedAll(_tap(_supper(), share: 0.5));
      expect(typed.containsKey('leftover'), isFalse);
      expect(_read(typed).share, 1);
      expect(learned(typed, _eggplant), 300);
      expect(learned(typed, _rice), 120);
      expect(learned(typedAll(_supper()), _eggplant), 300,
          reason: 'as without a share before');
      final half = _tap(typed, share: 0.5);
      expect(half['total_calories'], 210);
      expect(_kcal(_tap(half, share: 1)), _kcal(typed));
    });

    test('while the share stands for one food, the meal teaches nothing', () {
      final typed = _type(_tap(_supper(), share: 0.5), 0, 300);
      expect(typed.containsKey('leftover'), isTrue);
      expect(learned(typed, _eggplant), isNull);
      expect(learned(_tap(typed, share: 1), _eggplant), 300);
    });

    test('another amount of the only food is no number typed: the share '
        'stays, and the app learns nothing from half a portion', () {
      final rice = _stored({
        ..._supper(),
        'total_calories': 230,
        'total_protein_g': 4,
        'total_carbs_g': 50,
        'total_fat_g': 0.5,
        'food_items': [
          (_supper()['food_items'] as List).last,
          {'name': 'Water', 'estimated_calories': 0},
        ],
      });
      Map<String, dynamic> again(String kcal, {double? by}) =>
          _edit(_tap(rice, share: 0.5), (form) {
            final row = form.items.first..calories = kcal;
            if (by == null) return;
            row
              ..name = 'Steamed rice (~360 g)'
              ..scaled = (numbers: row.numbers, by: by);
          });

      final twice = again('230', by: 2);
      expect((twice['leftover'] as Map)[kEatenShareKey], 0.5);
      final food = (twice['food_items'] as List).first as Map<String, dynamic>;
      expect(eatenPartOf(twice, food), (share: 0.5, byPhoto: false));
      expect(learned(twice, _rice), isNull);

      final typed = again('230');
      expect(typed.containsKey('leftover'), isFalse,
          reason: 'half of no water is no part that is left');
      expect(learned(typed, _rice), 230);
    });

    test('a soup typed under the share, then the rest: none is set apart',
        () {
      final soup = _add(_tap(_supper(), share: 0.5), 'Miso soup', 80);
      // An answer in between keeps the soup in the block as eaten whole.
      final typed = typedAll(_tap(soup, share: 0.25));
      expect(_kcal(typed),
          {_eggplant: 300, _rice: 120, 'Miso soup': 80, 'total': 500});
      expect(typed.containsKey('leftover'), isFalse);
      expect(_kcal(_tap(typed, share: 0.5)),
          {_eggplant: 150, _rice: 60, 'Miso soup': 40, 'total': 250});
    });

    test('a food too small to be learned does not hold the share', () {
      final typed = typedAll(_edit(_tap(_supper(), share: 0.5), (form) {
        form.addItem().name = 'Water';
        form.addItem()
          ..name = 'Lemon'
          ..calories = '3';
      }));
      expect(typed.containsKey('leftover'), isFalse);
      expect(learned(typed, _eggplant), 300);
      expect(_tap(typed, share: 0.5)['total_calories'], 212); // 423 / 2
    });

    test('a leftovers photo that is on the meal stays on it', () {
      final found = applyFoundLeftover(
              _tap(_supper(), share: 0.5), {'leftover_fraction': 0.2},
              leftoverPhotoMd5: 'a1b2', appliedAtIso: usualStamp(_now))!
          .adjusted;
      final typed = typedAll(found);
      expect(leftoverPhotoOf(typed), 'a1b2');
      expect(_read(typed).offered, isFalse);
      // The whole plate is one like any other for all that.
      final whole = typedAll(_tap(found, share: 1));
      expect(leftoverPhotoOf(whole), 'a1b2');
      expect(_read(whole).share, 1);
      expect(_tap(whole, share: 0.5)['total_calories'], 210);
    });

    test('a meal without foods, and its total typed', () {
      final plain = _stored({
        'is_food': true,
        'meal_description': 'Lunch',
        'total_calories': 700,
        'total_protein_g': 30,
        'total_carbs_g': 80,
        'total_fat_g': 26,
        'food_items': <Map<String, dynamic>>[],
      });
      final half = _tap(plain, share: 0.5);
      MealDraft form() => MealDraft.fromMeal(_meal(half));
      final same = _stored(form().toAnalysis(now: _now));
      expect(_read(same).share, 0.5);
      expect(_tap(same, share: 1)['total_calories'], 700);
      final typed =
          _stored((form()..calories = '400').toAnalysis(now: _now));
      expect(typed.containsKey('leftover'), isFalse);
      expect(_read(typed).share, 1);
      expect(_tap(typed, share: 0.5)['total_calories'], 200);
    });
  });

  test('oil that is a food of its own, taken out, and water beside it: each '
      'keeps its own way back', () {
    final m = _stored({
      'is_food': true,
      'total_calories': 365,
      'total_protein_g': 4,
      'total_carbs_g': 50,
      'total_fat_g': 15.5,
      'food_items': [
        {
          'name': 'Water',
          'estimated_calories': 0,
          'protein_g': 0,
          'carbs_g': 0,
          'fat_g': 0,
        },
        {
          'name': 'Cooking oil (~15 g)',
          'added_fat_g': 15,
          'estimated_calories': 135,
          'protein_g': 0,
          'carbs_g': 0,
          'fat_g': 15,
        },
        {
          'name': _rice,
          'estimated_calories': 230,
          'protein_g': 4,
          'carbs_g': 50,
          'fat_g': 0.5,
        },
      ],
    });
    final none = _tap(m, oil: 0);
    expect(_kcal(none),
        {'Water': 0, 'Cooking oil (~15 g)': 0, _rice: 230, 'total': 230});
    // Without the water, the oil comes back as the oil.
    final dry = _remove(none, 0);
    expect(_read(dry).oil!.choice, 0);
    expect(_kcal(_tap(dry, oil: 1)),
        {'Cooking oil (~15 g)': 135, _rice: 230, 'total': 365});
    // Without the oil, the water stays water, and nothing else without
    // calories takes the oil's place.
    expect(_read(_remove(none, 1)).oil, isNull);
    final ice = _edit(none, (form) {
      form.items.removeAt(1);
      form.addItem().name = 'Ice';
    });
    expect(_kcal(ice), {'Water': 0, _rice: 230, 'Ice': 0, 'total': 230});
    expect(_read(ice).oil, isNull);
    // Renamed, it is still the oil.
    final renamed = _edit(none, (form) => form.items[1].name = 'Peanut oil');
    expect(_kcal(_tap(renamed, oil: 1))['Peanut oil'], 135);
  });

  test('for any meal, any answers and any edits: an answer counts once, a '
      'number typed since stays, and the first answers bring the rest back',
      () {
    var edits = 0, kept = 0, over = 0;
    for (var seed = 0; seed < 700; seed++) {
      final r = Random(seed);
      final plate = [
        for (var i = r.between(1, 5); i > 0; i--) _Food.random(r, 'Food $i'),
      ];
      var share = 1.0, oil = 1.0, sugar = 1.0;
      var named = plate.length;
      var m = _stored({
        'is_food': true,
        'meal_description': 'Meal',
        ..._totals(plate.map((f) => f.numbers)),
        'food_items': [
          for (final f in plate)
            {
              'name': f.name,
              'added_fat_g': f.oil,
              'added_sugar_g': f.sugar,
              'estimated_calories': f.kcal,
              'protein_g': 5,
              'carbs_g': f.carbs,
              'fat_g': f.fat,
            },
        ],
      });
      num sum(num Function(_Food) of) =>
          plate.fold<num>(0, (a, f) => a + of(f));

      void check(String did) {
        // An answer none of whose food is left is no answer.
        if (sum((f) => f.oil) == 0) oil = 1;
        if (sum((f) => f.sugar) == 0) sugar = 1;
        final why = 'seed $seed, $did: share $share, oil $oil, sugar $sugar';
        final c = _read(m);
        expect(c.share, share, reason: why);
        expect(c.oil?.choice ?? 1, oil, reason: why);
        expect(c.sugar?.choice ?? 1, sugar, reason: why);
        expect(c.oil != null, sum((f) => f.oil) >= 8 || oil != 1, reason: why);
        expect(c.sugar != null, sum((f) => f.sugar) >= 10 || sugar != 1,
            reason: why);
        final foods = (m['food_items'] as List).cast<Map>();
        expect(foods.map((f) => f['name']), plate.map((f) => f.name),
            reason: why);
        num total = 0;
        for (final (i, f) in plate.indexed) {
          final kcal = foods[i]['estimated_calories'] as num;
          total += kcal;
          final whole =
              f.kcal + 9 * f.oil * (oil - 1) + 4 * f.sugar * (sugar - 1);
          if (f.apart || (share == 1 && (f.typed || oil == 1 && sugar == 1))) {
            expect(kcal, f.kcal, reason: '$why, ${f.name}');
          } else {
            // Its own rounding, and its place in the share's.
            expect(kcal, closeTo(whole * share, 1.51),
                reason: '$why, ${f.name}');
          }
        }
        expect(m['total_calories'], total, reason: why);
      }

      /// The share is over once nothing it was taken of is left.
      void settle() {
        if (share < 1 && plate.every((f) => f.apart)) {
          over++;
          share = 1;
          for (final f in plate) {
            f.apart = false;
          }
        }
      }

      check('at first');
      for (var i = r.between(2, 9); i > 0; i--) {
        final place = r.nextInt(plate.length);
        final f = plate[place];
        final what = r.nextInt(10);
        if (what < 5) {
          // On the whole plate, with nothing else left on it, a number typed
          // under a share before is one like any other.
          if (share == 1 && plate.every((f) => f.apart)) {
            for (final f in plate) {
              f.apart = false;
            }
          }
          final c = _read(m);
          final s = r.chance(0.6) ? r.pick(kMealCheckShares) : null;
          final o =
              c.oil != null && r.chance(0.5) ? r.pick(kMealCheckOils) : null;
          final g = c.sugar != null && r.chance(0.5)
              ? r.pick(kMealCheckSugars)
              : null;
          final next = withMealCheck(m, share: s, oil: o, sugar: g, now: _now);
          expect(
              next == null,
              (s ?? share) == share &&
                  (o ?? oil) == oil &&
                  (g ?? sugar) == sugar,
              reason: 'seed $seed');
          if (next == null) continue;
          final was = (share, oil, sugar);
          share = s ?? share;
          oil = o ?? oil;
          sugar = g ?? sugar;
          final back = withMealCheck(_stored(next),
              share: was.$1,
              oil: o == null ? null : was.$2,
              sugar: g == null ? null : was.$3,
              now: _now);
          m = _stored(next);
          check('answered');
          if (back != null) {
            // There and back, twice: the same numbers each time.
            final there = withMealCheck(_stored(back),
                share: share, oil: o, sugar: g, now: _now)!;
            expect(_kcal(_stored(there)), _kcal(m), reason: 'seed $seed');
          }
        } else if (what == 5) {
          m = _stored(MealDraft.fromMeal(_meal(m)).toAnalysis(now: _now));
          check('saved as it was');
        } else if (what == 6 || what == 7) {
          edits++;
          final kcal = r.between(20, 900);
          if ((m['food_items'] as List)[place]['estimated_calories'] == kcal) {
            continue;
          }
          m = _type(m, place, kcal);
          f.type(kcal, apart: share < 1);
          settle();
          check('typed $kcal over ${f.name}');
        } else if (what == 8 && plate.length < 7) {
          edits++;
          final food = _Food('Added ${named++}', kcal: r.between(20, 400))
            ..type(0, apart: share < 1);
          food.kcal = r.between(20, 400);
          m = _add(m, food.name, food.kcal);
          plate.add(food);
          check('added ${food.name}');
        } else if (plate.length > 1 && r.chance(0.5)) {
          edits++;
          m = _remove(m, place);
          plate.removeAt(place);
          settle();
          check('removed ${f.name}');
        } else {
          edits++;
          final name = 'Renamed ${named++}';
          final moved = f.oil * (oil - 1) != 0 || f.sugar * (sugar - 1) != 0;
          m = _edit(m, (form) => form.items[place].name = name);
          f.name = name;
          // A renamed food keeps its numbers, and what a block knows of it.
          if (share == 1) {
            f.apart = false;
            if (!moved) f.oil = f.sugar = 0;
          }
          check('renamed to $name');
        }
        if (share < 1 || oil != 1 || sugar != 1) kept++;
      }
      // The first answers: the plate as it was counted and typed.
      final c = _read(m);
      final first = withMealCheck(m,
          share: 1,
          oil: c.oil == null ? null : 1,
          sugar: c.sugar == null ? null : 1,
          now: _now);
      if (first != null) m = _stored(first);
      share = oil = sugar = 1;
      check('at last');
      expect(_kcal(m), {
        for (final f in plate) f.name: f.kcal,
        'total': sum((f) => f.kcal),
      });
    }
    expect(edits, greaterThan(1000));
    expect(kept, greaterThan(1000));
    expect(over, greaterThan(30));
  });
}

/// A food of the property test's own plate.
class _Food {
  _Food(this.name,
      {required this.kcal,
      this.oil = 0,
      this.sugar = 0,
      this.fat = 0,
      this.carbs = 0});

  /// As the AI may count one: whole numbers, its oil inside its fat and its
  /// sugar inside its carbs, and both inside its calories.
  factory _Food.random(Random r, String name) {
    final oil = r.chance(0.6) ? r.between(2, 40) : 0;
    final sugar = r.chance(0.4) ? r.between(3, 60) : 0;
    final fat = oil + r.between(1, 10), carbs = sugar + r.between(1, 40);
    return _Food(name,
        kcal: 9 * fat + 4 * carbs + 20,
        oil: oil,
        sugar: sugar,
        fat: fat,
        carbs: carbs);
  }

  String name;

  /// The whole food's calories; what was eaten of it when [apart].
  int kcal;
  int oil, sugar;
  final int fat, carbs;
  bool typed = false;

  /// Its number was set while a share was in use.
  bool apart = false;

  List<num> get numbers => [kcal, 5, carbs, fat];

  void type(int kcal, {required bool apart}) {
    this.kcal = kcal;
    this.apart = apart;
    typed = true;
    oil = sugar = 0;
  }
}

Map<String, num> _totals(Iterable<List<num>> foods) => {
      for (final (k, key) in kMealTotalKeys.indexed)
        key: foods.fold<num>(0, (a, f) => a + f[k]),
    };
