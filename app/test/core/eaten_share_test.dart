// "I ate half": a share the user picks, worked out by the leftover rules
// (core/leftover_logic.dart withEatenShare / eatenShareOf). What must hold:
//   * every share is worked out from the whole meal, never from the share
//     before it, and the whole meal comes back exactly;
//   * the block names no photo, so deleting the meal, Photo Coverage and
//     the leftovers undo never take it for one a photo made;
//   * a number typed since stays, and the share is still the other foods'
//     (more in meal_check_edits_test.dart);
//   * a leftovers photo the user picks later is measured from the whole
//     meal, and its undo brings the share back;
//   * one the app finds by itself changes no number of such a meal;
//   * the grams of added oil and sugar in a row are cut with the row.
import 'dart:convert';

import 'package:calorie_tracker/core/coerce.dart'
    show kLeftFractionKey, safeFoodItems;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:flutter_test/flutter_test.dart';

const _at = '2026-12-21T18:00:00.000Z';

Map<String, dynamic> _meal() => {
      'is_food': true,
      'meal_description': 'Chicken rice bowl with egg',
      'total_calories': 552,
      'total_protein_g': 38,
      'total_carbs_g': 52,
      'total_fat_g': 18,
      'portion_state': 'whole',
      'food_items': [
        {
          'name': 'Grilled chicken (~140 g)',
          'added_fat_g': 6,
          'added_sugar_g': 0,
          'estimated_calories': 257,
          'protein_g': 30,
          'carbs_g': 0,
          'fat_g': 14.5,
          'brand': '',
        },
        {
          'name': 'White rice (~200 g)',
          'added_fat_g': 0,
          'added_sugar_g': 0,
          'estimated_calories': 295,
          'protein_g': 8,
          'carbs_g': 52,
          'fat_g': 3.5,
          'brand': '',
        },
      ],
    };

List<Map> _rows(Map analysis) => (analysis['food_items'] as List).cast<Map>();

num _sum(Map analysis, String key) =>
    _rows(analysis).fold<num>(0, (a, r) => a + (r[key] as num));

Map<String, dynamic> _ate(Map<String, dynamic> meal, double share) =>
    withEatenShare(meal, share, atIso: _at);

void main() {
  test('half of 552 kcal is 276, and the foods add up to it', () {
    final half = _ate(_meal(), 0.5);
    expect(half['total_calories'], 276);
    expect(half['total_protein_g'], 19);
    expect(half['total_carbs_g'], 26);
    expect(half['total_fat_g'], 9);
    expect(_sum(half, 'estimated_calories'), 276);
    expect(_sum(half, 'fat_g'), 9);
    expect(eatenShareOf(half), 0.5);
  });

  test('another share is worked out from the whole meal, not from the half',
      () {
    final half = _ate(_meal(), 0.5);
    expect(_ate(half, 0.75)['total_calories'], 414);
    expect(_ate(half, 0.25)['total_calories'], 138);
    expect(_ate(_ate(half, 0.25), 0.5), half);
    expect(eatenShareOf(_ate(half, 0.75)), 0.75);
  });

  test('all of it is the meal itself', () {
    final meal = _meal();
    expect(_ate(meal, 1), same(meal));
    expect(eatenShareOf(meal), 1);
    // The whole meal is kept as it was stored, under the half.
    expect(leftoverBase(_ate(meal, 0.5)), _meal());
  });

  test('the whole meal comes back exactly, also one whose total is not the '
      "foods' sum, with a food the user typed and ate whole", () {
    final meal = _meal()..['total_calories'] = 577;
    (meal['food_items'] as List).add({
      'name': 'Miso soup',
      'estimated_calories': 15,
      'protein_g': 1,
      'carbs_g': 2,
      'fat_g': 0.5,
      'user': {
        'set': true,
        'at': _at,
        'n': [15, 1, 2, 0.5],
      },
      kLeftFractionKey: 0,
    });
    final half = _ate(meal, 0.5);
    expect(half['total_calories'], 296); // 15 and half of 562
    expect(_rows(half)[2], _rows(meal)[2]);
    expect(leftoverBase(half), meal);
  });

  test('the block names no photo', () {
    final half = _ate(_meal(), 0.5);
    expect((half['leftover'] as Map)['leftover_photo_md5'], '');
    expect(cutByLeftoversPhoto(half), isFalse);
    expect(cutByLeftoversPhoto(_meal()), isFalse);
    // Two shares in a row are not one photo picked twice: there is nothing
    // for the leftovers undo to take back.
    expect(revertedLeftover(half, applied: half, before: _meal()), isNull);
  });

  test("a row's added oil and sugar are cut with the row", () {
    final meal = _meal();
    (meal['food_items'] as List)[1]['added_sugar_g'] = 10.5;
    final part = _ate(meal, 0.25);
    expect(_rows(part)[0]['added_fat_g'], 1.5);
    expect(_rows(part)[1]['added_sugar_g'], 2.6);
    // Whole again with the meal.
    expect(_rows(leftoverBase(part))[0]['added_fat_g'], 6);
  });

  test('a row with no such grams gains none, and one that is not a number '
      'stays as it is', () {
    final meal = _meal();
    (meal['food_items'] as List)[0].remove('added_fat_g');
    (meal['food_items'] as List)[1]['added_fat_g'] = 'a little';
    final half = _ate(meal, 0.5);
    expect(_rows(half)[0].containsKey('added_fat_g'), isFalse);
    expect(_rows(half)[1]['added_fat_g'], 'a little');
  });

  test("a number typed since stays, and the share is still the other food's",
      () {
    final edited = jsonDecode(jsonEncode(_ate(_meal(), 0.5)))
        as Map<String, dynamic>;
    (edited['food_items'] as List)[0]['estimated_calories'] = 200;
    edited['total_calories'] = 347;
    expect(eatenShareOf(edited), 0.5);
    expect(_ate(edited, 0.5)['total_calories'], 348); // 200 + 295 / 2
    final whole = leftoverBase(edited);
    expect(_rows(whole).map((r) => r['estimated_calories']), [200, 295]);
    expect(whole['total_calories'], 495);
  });

  test('a food renamed since keeps the share, and its new name', () {
    final half = jsonDecode(jsonEncode(_ate(_meal(), 0.5)))
        as Map<String, dynamic>;
    (half['food_items'] as List)[0]['name'] = 'Roast chicken (~140 g)';
    expect(eatenShareOf(half), 0.5);
    final threeQuarters = _ate(half, 0.75);
    expect(threeQuarters['total_calories'], 414);
    expect(_rows(threeQuarters)[0]['name'], 'Roast chicken (~140 g)');
  });

  group('a leftovers photo taken after a share', () {
    Map<String, dynamic> photo(Map<String, dynamic> meal, double left) =>
        applyLeftover(meal, {'leftover_fraction': left},
                leftoverPhotoMd5: 'a1b2', appliedAtIso: _at)!
            .adjusted;

    test('is measured from the whole meal', () {
      final cut = photo(_ate(_meal(), 0.5), 0.2);
      expect(cut['total_calories'], 442); // 552 x 0.8, not 276 x 0.8
      expect(cutByLeftoversPhoto(cut), isTrue);
      // The photo's own cut is not a share the user picked.
      expect(eatenShareOf(cut), isNull);
    });

    test('undone, the share is back', () {
      final half = _ate(_meal(), 0.5);
      final cut = photo(half, 0.2);
      expect(revertedLeftover(cut, applied: cut, before: half), half);
    });

    test('still names its photo once the meal was edited since', () {
      final cut = photo(_meal(), 0.2)..['total_calories'] = 400;
      expect(cutByLeftoversPhoto(cut), isTrue);
      expect(eatenShareOf(cut), isNull);
    });
  });

  group('a leftovers photo the app finds by itself', () {
    LeftoverResult found(Map<String, dynamic> meal, {String md5 = 'a1b2'}) =>
        applyFoundLeftover(meal, {'leftover_fraction': 0.2},
            leftoverPhotoMd5: md5, appliedAtIso: '2026-12-21T20:00:00.000Z')!;

    /// The user ate a quarter of the dishes on the table.
    Map<String, dynamic> quarter() => _ate(_meal(), 0.25);

    test('changes no number of a meal the user gave their share of', () {
      final result = found(quarter());
      expect(result.changeKcal, 0);
      expect(result.eatenFraction, 0.25);
      final meal = result.adjusted;
      for (final k in [...kMealTotalKeys, 'food_items']) {
        expect(meal[k], quarter()[k], reason: k);
      }
      expect(eatenShareOf(meal), 0.25);
      expect(leftoverBase(meal), _meal());
      // The user's share, not the photo's cut: another one can be said.
      expect(cutByLeftoversPhoto(meal), isFalse);
      expect(leftoverPhotoOf(meal), 'a1b2');
      expect(meal['leftover'],
          containsPair('applied_at', '2026-12-21T20:00:00.000Z'));
    });

    test('is still named on the meal after another share, all of it too', () {
      final settled = found(quarter()).adjusted;
      Map<String, dynamic> ate(Map<String, dynamic> meal, double share) =>
          withEatenShare(meal, share, atIso: _at, photoMd5: 'a1b2');
      final all = ate(settled, 1);
      expect(all['total_calories'], 552);
      expect(all['food_items'], _meal()['food_items']);
      expect(eatenShareOf(all), 1);
      expect(leftoverPhotoOf(all), 'a1b2');
      final half = ate(all, 0.5);
      expect(half['total_calories'], 276);
      expect(leftoverPhotoOf(half), 'a1b2');
    });

    test('undone, only its name is gone', () {
      final settled = found(quarter()).adjusted;
      expect(
          revertedLeftover(settled, applied: settled, before: quarter()),
          quarter());
      // What was edited since stays.
      final edited = jsonDecode(jsonEncode(settled)) as Map<String, dynamic>;
      (edited['food_items'] as List)[0]['estimated_calories'] = 200;
      edited['total_calories'] = 274;
      final undone =
          revertedLeftover(edited, applied: settled, before: quarter())!;
      expect(undone, {...edited, 'leftover': quarter()['leftover']});
      expect(eatenShareOf(undone), 0.25);
    });

    test('picked again and undone, it is not on the meal any more', () {
      final once = found(quarter()).adjusted;
      final twice = found(once).adjusted;
      expect(revertedLeftover(twice, applied: twice, before: once)!['leftover'],
          {
            ...once['leftover'] as Map,
            'leftover_photo_md5': '',
          });
      // A second photo's undo leaves the first one's name.
      final other = found(once, md5: 'c3d4').adjusted;
      expect(revertedLeftover(other, applied: other, before: once), once);
    });

    test('cuts a meal without a share, as any leftovers photo does', () {
      final result = found(_meal());
      expect(result.adjusted['total_calories'], 442);
      expect(result.changeKcal, 110);
      expect(cutByLeftoversPhoto(result.adjusted), isTrue);
      expect(
          revertedLeftover(result.adjusted,
              applied: result.adjusted, before: _meal()),
          _meal());
    });
  });

  test('the AI is told the whole meal, as the shares are worked out from it',
      () {
    final half = _ate(_meal(), 0.5);
    expect(recentMealCompact(time: '12:30 PM', analysis: half),
        recentMealCompact(time: '12:30 PM', analysis: _meal()));
    expect(compactOriginalAnalysis(half), compactOriginalAnalysis(_meal()));
    // By the names it has now.
    half['meal_description'] = 'Chicken bowl';
    expect(leftoverBase(half),
        {..._meal(), 'meal_description': 'Chicken bowl'});
  });

  test('usual foods learn nothing from half a meal, and Log again never '
      'copies one', () {
    Meal logged(int id, String date, Map<String, dynamic> analysis,
            {String source = MealSource.appManual}) =>
        Meal(
            id: id,
            date: date,
            time: '12:30 PM',
            timestamp: '${date}T12:30:00',
            source: source,
            analysis: analysis);
    final now = DateTime(2026, 12, 21, 18);
    UsualIndex index(Map<String, dynamic> latest) => buildUsualIndex([
          logged(1, '2026-12-18', _meal()),
          logged(2, '2026-12-19', _meal()),
          logged(3, '2026-12-20', latest),
        ], now: now);
    final key = usualNameKey('Grilled chicken (~140 g)')!;
    expect(index(_meal()).recordFor(key, excludeMealId: -1)!.record.mealId, 3);
    final half = index(_ate(_meal(), 0.5));
    final record = half.recordFor(key, excludeMealId: -1)!.record;
    expect(record.mealId, 2);
    expect(record.numbers.kcal, 257);
    // Log again copies the latest meal that is whole.
    final list = usualMealList(half, now: now, choices: UsualChoicesView.empty);
    final row = [...list.around, ...list.more].single;
    expect(row.template.id, 2);
    expect(row.numbers.kcal, 552);
  });

  test('a share is some of the meal, at most all of it, and the one its '
      'numbers are of', () {
    // 200 kcal of rice, and a soup added since.
    for (final (share, rice, said) in [
      (0.5, 100, 0.5),
      (0.75, 100, null),
      (0, 0, null),
      (1.5, 300, null),
    ]) {
      expect(
          eatenShareOf({
            'total_calories': rice + 80,
            'food_items': [
              {'name': 'Rice', 'estimated_calories': rice},
              {'name': 'Soup', 'estimated_calories': 80},
            ],
            'leftover': {
              kEatenShareKey: share,
              'applied_total': rice,
              'applied_rows': [
                [rice, 0, 0, 0],
              ],
              'applied_macros': const {},
              'original': const {
                'total_calories': 200,
                'food_items': [
                  {'name': 'Rice', 'estimated_calories': 200},
                ],
              },
            },
          }),
          said,
          reason: '$share');
    }
  });

  test('a block that says no share, or not where the numbers came from', () {
    expect(eatenShareOf({..._meal(), 'leftover': 'half'}), 1,
        reason: 'no block at all');
    final block = _ate(_meal(), 0.5)['leftover'] as Map;
    for (final bad in <Map>[
      const {},
      const {'eaten_fraction': 0.5},
      for (final share in <Object?>['0.5', null, 0, -0.5, 7, double.nan])
        {...block, kEatenShareKey: share},
      {...block, kEatenShareKey: 0.75},
      {...block, 'original': 'x'},
      {...block, 'applied_rows': null},
      {...block, 'applied_rows': const []},
      {
        ...block,
        'applied_rows': [
          ...block['applied_rows'] as List,
          [1, 1, 1, 1],
        ],
      },
      {...block, 'applied_macros': 27},
    ]) {
      final half = {..._ate(_meal(), 0.5), 'leftover': bad};
      expect(eatenShareOf(half), isNull, reason: '$bad');
      expect(leftoverBase(half), same(half), reason: 'nothing is written back');
    }
    // One without a share is not the user's, so Edit meal leaves it there.
    final other = {
      ..._meal(),
      'food_items': const [],
      'leftover': {...block}..remove(kEatenShareKey),
    };
    dropSpentShare(other);
    expect(other['leftover'], isNotNull);
  });

  test('the part a food\'s numbers are for: the user\'s share of it, or what '
      'a leftovers photo says of that food', () {
    List<EatenPart?> parts(Map<String, dynamic> meal) =>
        [for (final food in safeFoodItems(meal)) eatenPartOf(meal, food)];

    const half = (share: 0.5, byPhoto: false);
    expect(parts(_ate(_meal(), 0.5)), [half, half]);
    final cut = applyLeftover(
            _meal(),
            const {
              'items': [
                {'name': 'Grilled chicken (~140 g)', 'left_fraction': 0.4},
                {'name': 'White rice (~200 g)', 'left_fraction': 0},
              ],
            },
            leftoverPhotoMd5: 'left',
            appliedAtIso: _at)!
        .adjusted;
    expect(parts(cut), [(share: 0.6, byPhoto: true), null]);

    // The whole meal: as it came, and said of one a leftovers photo is on.
    expect(parts(_meal()), [null, null]);
    expect(
        parts({
          ...cut,
          'leftover': const {'leftover_photo_md5': 'left', kEatenShareKey: 1},
        }),
        [null, null]);
    expect(parts({...cut}..remove('leftover')), [null, null]);

    // From an import: what is no fraction says nothing.
    for (final left in <Object?>[null, 'x', -1, 0, double.nan]) {
      expect(eatenPartOf(cut, {kLeftFractionKey: left}), isNull,
          reason: '$left');
    }
    expect(eatenPartOf(cut, {kLeftFractionKey: 7})?.share, 0);
  });
}
