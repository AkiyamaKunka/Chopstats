// "I ate half": a share the user picks, worked out by the leftover rules
// (core/leftover_logic.dart withEatenShare / eatenShareOf). What must hold:
//   * every share is worked out from the whole meal, never from the share
//     before it, and the whole meal comes back exactly;
//   * the block names no photo, so deleting the meal, Photo Coverage and
//     the leftovers undo never take it for one a photo made;
//   * a number typed since makes the meal, as it stands, the whole meal;
//   * a leftovers photo taken later is measured from the whole meal, and
//     its undo brings the share back;
//   * the grams of added oil and sugar in a row are cut with the row.
import 'dart:convert';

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

  test('a number typed since: the meal as it stands is the whole meal', () {
    final edited = jsonDecode(jsonEncode(_ate(_meal(), 0.5)))
        as Map<String, dynamic>;
    (edited['food_items'] as List)[0]['estimated_calories'] = 200;
    edited['total_calories'] = 347;
    expect(eatenShareOf(edited), 1);
    expect(_ate(edited, 0.5)['total_calories'], 174);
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

  test('the AI is told the whole meal, as the shares are worked out from it',
      () {
    final half = _ate(_meal(), 0.5);
    expect(recentMealCompact(time: '12:30 PM', analysis: half),
        recentMealCompact(time: '12:30 PM', analysis: _meal()));
    expect(compactOriginalAnalysis(half), compactOriginalAnalysis(_meal()));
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

  test('a block that is not one is no share', () {
    for (final (block, share) in <(Object?, double?)>[
      ('half', 1),
      (const {}, 1),
      (const {'eaten_fraction': 0.5}, 1), // no whole meal, no stamp
      // It holds the numbers and the whole meal, but says no share.
      (
        {
          'applied_total': 552,
          'original': _meal(),
          'leftover_photo_md5': '',
          'eaten_fraction': 'half',
        },
        null
      ),
      (
        {
          'applied_total': 552,
          'original': _meal(),
          'leftover_photo_md5': '',
          'eaten_fraction': 7,
        },
        null
      ),
    ]) {
      expect(eatenShareOf({..._meal(), 'leftover': block}), share,
          reason: '$block');
    }
  });
}
