// The leftover deduction MATH (user feature 2026-08-04). The model only
// supplies fractions; these pin that every stored number is computed,
// clamped, and re-basable here — and that hostile model output can never
// inflate a meal or crash the flow.
import 'dart:convert';
import 'dart:math' as math;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/shared_generated.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart' show MealDraft;
import 'package:calorie_tracker/ui/meal_link_logic.dart'
    show LinkField, LinkFlags, RowTexts, linkTotals;
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> meal() => {
      'is_food': true,
      'meal_description': 'Cafeteria tray',
      'total_calories': 965,
      'total_protein_g': 46,
      'total_carbs_g': 90,
      'total_fat_g': 47,
      'food_items': [
        {'name': 'Mapo tofu (~200 g)', 'estimated_calories': 285},
        {'name': 'Braised pork ribs (~150 g)', 'estimated_calories': 380},
        {'name': 'Steamed rice (~200 g)', 'estimated_calories': 300},
      ],
    };

Map<String, dynamic> riceAndPork() => {
      'is_food': true,
      'meal_description': 'Rice and pork',
      'total_calories': 700,
      'total_protein_g': 40,
      'total_carbs_g': 80,
      'total_fat_g': 20,
      'food_items': [
        {'name': 'Rice', 'estimated_calories': 300},
        {'name': 'Pork', 'estimated_calories': 400},
      ],
    };

List<Map> rowsOf(LeftoverResult r) =>
    (r.adjusted['food_items'] as List).cast<Map>();

void main() {
  test('per-item fractions deduct deterministically', () {
    final r = applyLeftover(
        meal(),
        {
          'same_meal': true,
          'confidence': 0.9,
          'leftover_fraction': 0.3,
          'items': [
            {'name': 'Mapo tofu (~200 g)', 'left_fraction': 0.5},
            {'name': 'Braised pork ribs (~150 g)', 'left_fraction': 0.0},
            {'name': 'Steamed rice (~200 g)', 'left_fraction': 1.0},
          ],
        },
        leftoverPhotoMd5: 'aa',
        appliedAtIso: '2026-08-05T12:00:00')!;
    // eaten = 285*0.5 + 380*1.0 + 300*0.0 = 142.5+380 = 522.5 of 965
    expect(r.adjusted['total_calories'], 523);
    expect(r.changeKcal, 965 - 523);
    expect(r.sameMeal, isTrue);
    // Macros scale by the SAME eaten fraction as the calories.
    final frac = 522.5 / 965;
    expect(r.adjusted['total_protein_g'],
        closeTo(46 * frac, 0.06));
    // The original is stashed for re-application.
    expect(r.adjusted['leftover']['original']['total_calories'], 965);
  });

  test('rows carrying macros: each row\'s macros are its eaten part, and '
      'the meal\'s follow the rows; a row never gains a macro', () {
    final m = {
      'total_calories': 1000,
      'total_protein_g': 40,
      'total_carbs_g': 120,
      'total_fat_g': 40,
      'food_items': [
        {
          'name': 'Fried rice',
          'estimated_calories': 600,
          'protein_g': 20,
          'carbs_g': '80', // a raw model string
          'fat_g': 20,
        },
        {
          'name': 'Orange chicken',
          'estimated_calories': 400,
          'protein_g': 20,
          'carbs_g': 40,
        },
      ],
    };
    final r = applyLeftover(
        m,
        {
          'items': [
            {'name': 'Fried rice', 'left_fraction': 1.0},
            {'name': 'Orange chicken', 'left_fraction': 0.25},
          ],
        },
        leftoverPhotoMd5: 'aa',
        appliedAtIso: 't')!;
    final items = r.adjusted['food_items'] as List;
    expect(items[0]['protein_g'], 0);
    expect(items[0]['carbs_g'], 0);
    expect(items[1]['estimated_calories'], 300);
    expect(items[1]['protein_g'], 15);
    expect(items[1]['carbs_g'], 30);
    expect((items[1] as Map).containsKey('fat_g'), isFalse);
    expect(r.adjusted['total_protein_g'], 15);
    expect(r.adjusted['total_carbs_g'], 30);
    // Fat is on one row only: the rows do not speak for the meal's fat,
    // which follows the calories (300 of 1000).
    expect(r.adjusted['total_fat_g'], 12);
    expect(r.adjusted['leftover'][kLeftoverItemMacrosScaled], isTrue);
    // Re-applied: from the ORIGINAL rows, never compounded.
    final again = applyLeftover(r.adjusted, {'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'bb', appliedAtIso: 't2')!;
    expect(((again.adjusted['food_items'] as List)[0] as Map)['carbs_g'], 40);
  });

  test('a block 1.5.0 wrote (no stamp) asks the editor to scale its rows',
      () {
    final row = {'name': 'Rice', 'leftover_left_fraction': 0.25};
    expect(legacyLeftoverMacroScale({'leftover': {}}, row), 0.75);
    expect(
        legacyLeftoverMacroScale({
          'leftover': {kLeftoverItemMacrosScaled: true}
        }, row),
        isNull);
    expect(legacyLeftoverMacroScale(const {}, row), isNull);
    expect(legacyLeftoverMacroScale({'leftover': {}}, {'name': 'Rice'}),
        isNull);
  });

  test('re-application bases on the ORIGINAL, never compounds', () {
    final first = applyLeftover(meal(), {'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'aa', appliedAtIso: 't1')!;
    expect(first.adjusted['total_calories'], 483);
    // Later the user eats more of it: only 10% left now.
    final second = applyLeftover(
        first.adjusted, {'leftover_fraction': 0.1},
        leftoverPhotoMd5: 'bb', appliedAtIso: 't2')!;
    expect(second.adjusted['total_calories'], (965 * 0.9).round(),
        reason: '10% of the ORIGINAL is left → 90% of 965, not 90% of 483');
    expect(second.adjusted['leftover']['original']['total_calories'], 965);
  });

  test('a meal keeps the name of every leftovers photo that cut it', () {
    Map<String, dynamic> cut(Map<String, dynamic> m, String photo) =>
        applyLeftover(m, {'leftover_fraction': 0.5},
                leftoverPhotoMd5: photo, appliedAtIso: 't-$photo')!
            .adjusted;
    final first = cut(meal(), 'aa');
    expect(first['leftover'].containsKey(kEarlierLeftoverPhotosKey), isFalse);
    expect(allLeftoverPhotosOf(first), {'aa'});

    final second = cut(first, 'bb');
    expect(second['leftover']['leftover_photo_md5'], 'bb');
    expect(allLeftoverPhotosOf(second), {'aa', 'bb'});
    expect(second['leftover']['original'].containsKey('leftover'), isFalse);
    // Each of them once, whatever comes again.
    final again = cut(cut(second, 'cc'), 'aa');
    expect(again['leftover']['leftover_photo_md5'], 'aa');
    expect(again['leftover'][kEarlierLeftoverPhotosKey], ['bb', 'cc']);

    // Also when the user has edited the meal in between.
    final edited = {...first, 'total_calories': 700};
    expect(allLeftoverPhotosOf(cut(edited, 'bb')), {'aa', 'bb'});

    // Not leftovers after all: the meal as it was, and its own photo.
    expect(
        allLeftoverPhotosOf(
            revertedLeftover(second, applied: second, before: first)!),
        {'aa'});
  });

  test('a stored block of any other shape names no leftovers photo', () {
    for (final block in <Object?>[
      null,
      'aa',
      ['aa'],
      <String, dynamic>{},
      {'leftover_photo_md5': 5, kEarlierLeftoverPhotosKey: 'aa'},
      {'leftover_photo_md5': '  ', kEarlierLeftoverPhotosKey: [7, null, '', {}]},
    ]) {
      expect(allLeftoverPhotosOf({'leftover': block}), isEmpty,
          reason: '$block');
    }
    expect(allLeftoverPhotosOf(const {}), isEmpty);
    expect(
        allLeftoverPhotosOf({
          'leftover': {
            'leftover_photo_md5': ' BB ',
            kEarlierLeftoverPhotosKey: ['AA', 3, 'bb'],
          }
        }),
        {'aa', 'bb'});
  });

  // h1212 r2reports-1: the cut was measured from the original, so a
  // second photo of a meal already cut said "−150 kcal" on a meal that
  // went from 665 UP to 815, and "−482" on one it left at 483.
  // changeKcal is the one change a result reports.
  group('changeKcal is the change to the meal as passed in', () {
    Map<String, dynamic> tray() => {
          'meal_description': 'Cafeteria tray',
          'total_calories': 965,
          'food_items': [
            {'name': 'Rice', 'estimated_calories': 300},
            {'name': 'Pork', 'estimated_calories': 665},
          ],
        };
    LeftoverResult apply(Map<String, dynamic> m, double rice, double pork) =>
        applyLeftover(
            m,
            {
              'items': [
                {'name': 'Rice', 'left_fraction': rice},
                {'name': 'Pork', 'left_fraction': pork},
              ],
            },
            leftoverPhotoMd5: 'aa',
            appliedAtIso: 't')!;

    test('a first application: the cut', () {
      final first = apply(tray(), 1.0, 0.0);
      expect(first.adjusted['total_calories'], 665);
      expect(first.changeKcal, 300);
    });

    test('more eaten since a cut: the meal goes UP', () {
      final first = apply(tray(), 1.0, 0.0);
      final second = apply(first.adjusted, 0.5, 0.0);
      expect(second.adjusted['total_calories'], 815);
      expect(second.changeKcal, -150);
    });

    test('the same remains again: no change', () {
      final first = applyLeftover(tray(), {'leftover_fraction': 0.5},
          leftoverPhotoMd5: 'aa', appliedAtIso: 't1')!;
      final again = applyLeftover(first.adjusted, {'leftover_fraction': 0.5},
          leftoverPhotoMd5: 'bb', appliedAtIso: 't2')!;
      expect(again.adjusted['total_calories'], 483);
      expect(again.changeKcal, 0);
    });

    test('less left than the first cut said: the further cut', () {
      final first = applyLeftover(tray(), {'leftover_fraction': 0.1},
          leftoverPhotoMd5: 'aa', appliedAtIso: 't1')!;
      expect(first.adjusted['total_calories'], 869);
      final second = applyLeftover(first.adjusted, {'leftover_fraction': 0.5},
          leftoverPhotoMd5: 'bb', appliedAtIso: 't2')!;
      expect(second.adjusted['total_calories'], 483);
      expect(second.changeKcal, 386);
    });

    test('a meal edited since its cut: from the edited total', () {
      final first = apply(tray(), 1.0, 0.0);
      final edited = Map<String, dynamic>.from(first.adjusted)
        ..['total_calories'] = 700;
      final second = applyLeftover(edited, {'leftover_fraction': 0.5},
          leftoverPhotoMd5: 'bb', appliedAtIso: 't2')!;
      expect(second.adjusted['total_calories'], 350);
      expect(second.changeKcal, 350);
    });
  });

  test('hostile fractions clamp; calories can never grow', () {
    final r = applyLeftover(
        meal(),
        {
          'leftover_fraction': -3,
          'items': [
            {'name': 'Mapo tofu (~200 g)', 'left_fraction': 250},
            {'name': 'Braised pork ribs (~150 g)', 'left_fraction': double.nan},
          ],
        },
        leftoverPhotoMd5: 'aa',
        appliedAtIso: 't')!;
    final total = r.adjusted['total_calories'] as int;
    expect(total, inInclusiveRange(0, 965));
    expect(r.changeKcal, 965 - total);
    // Row by row too. The total alone hid an unclamped 250: the tofu row
    // was stored as 285 x (1 - 250) = -70,965 kcal and the meal read 0.
    final before = meal()['food_items'] as List;
    final rows = r.adjusted['food_items'] as List;
    expect(rows, hasLength(before.length));
    for (var i = 0; i < rows.length; i++) {
      expect(rows[i]['estimated_calories'],
          inInclusiveRange(0, before[i]['estimated_calories'] as int),
          reason: '${rows[i]['name']}');
      expect(rows[i]['leftover_left_fraction'], inInclusiveRange(0.0, 1.0),
          reason: '${rows[i]['name']}');
    }
    // 250 means all of the tofu is left; the NaN ribs and the unnamed rice
    // take the overall, -3 read as nothing left (eaten).
    expect(rows[0]['estimated_calories'], 0);
    expect(total, 680);
    expect(r.changeKcal, 285);
  });

  group('one food\'s fraction outside 0..1 is clamped on its own row', () {

    test('50 (a percentage) reads as all of it left, never a negative row',
        () {
      final r = applyLeftover(
          riceAndPork(),
          {
            'leftover_fraction': 0.4,
            'items': [
              {'name': 'Rice', 'left_fraction': 50},
              {'name': 'Pork', 'left_fraction': 0.0},
            ],
          },
          leftoverPhotoMd5: 'aa',
          appliedAtIso: 't')!;
      final rows = rowsOf(r);
      // Unclamped: 300 x (1 - 50) = -14,700 kcal, and a 0 kcal meal.
      expect(rows[0]['estimated_calories'], 0);
      expect(rows[0]['leftover_left_fraction'], 1.0);
      expect(rows[1]['estimated_calories'], 400);
      expect(r.adjusted['total_calories'], 400);
      expect(r.changeKcal, 300);
    });

    test('-0.5 reads as nothing left: a row never grows', () {
      final r = applyLeftover(
          riceAndPork(),
          {
            'items': [
              {'name': 'Rice', 'left_fraction': -0.5},
              {'name': 'Pork', 'left_fraction': 1.0},
            ],
          },
          leftoverPhotoMd5: 'aa',
          appliedAtIso: 't')!;
      final rows = rowsOf(r);
      // Unclamped: 300 x (1 + 0.5) = 450 kcal of rice on a 300 kcal plate.
      expect(rows[0]['estimated_calories'], 300);
      expect(rows[0]['leftover_left_fraction'], 0.0);
      expect(rows[1]['estimated_calories'], 0);
      expect(r.adjusted['total_calories'], 300);
      expect(r.changeKcal, 400);
    });
  });

  // Models omit the overall fraction, and the server sends a NaN one as
  // null with the items kept. Both prompts say "items not visible count
  // as eaten".
  test('a reply with item fractions only: a food it does not name counts '
      'as eaten', () {
    final r = applyLeftover(
        riceAndPork(),
        {
          'items': [
            {'name': 'Rice', 'left_fraction': 1.0},
          ],
        },
        leftoverPhotoMd5: 'aa',
        appliedAtIso: 't')!;
    final rows = rowsOf(r);
    expect(rows[0]['estimated_calories'], 0);
    expect(rows[1]['estimated_calories'], 400,
        reason: 'the pork it does not name was eaten, not left');
    expect(r.adjusted['total_calories'], 400);
    expect(r.changeKcal, 300);
  });

  test('a reply with no usable fraction returns null (never guesses)', () {
    expect(
        applyLeftover(meal(), {'note': 'nice plate'},
            leftoverPhotoMd5: 'aa', appliedAtIso: 't'),
        isNull);
    expect(
        applyLeftover(meal(), {'leftover_fraction': 'lots'},
            leftoverPhotoMd5: 'aa', appliedAtIso: 't'),
        isNull);
  });

  test('itemless meals fall back to the overall fraction', () {
    final m = meal()..remove('food_items');
    final r = applyLeftover(m, {'leftover_fraction': 0.25},
        leftoverPhotoMd5: 'aa', appliedAtIso: 't')!;
    expect(r.adjusted['total_calories'], (965 * 0.75).round());
  });

  test('same_meal false surfaces; absent defaults true', () {
    final no = applyLeftover(meal(), {'same_meal': false, 'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'aa', appliedAtIso: 't')!;
    expect(no.sameMeal, isFalse);
    final absent = applyLeftover(meal(), {'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'aa', appliedAtIso: 't')!;
    expect(absent.sameMeal, isTrue);
  });

  test('compactOriginalAnalysis whitelists, caps, and stays parseable', () {
    final huge = meal();
    huge['secret_blob'] = 'x' * 10000;
    (huge['food_items'] as List).add(
        {'name': 'y' * 6000, 'estimated_calories': 10, 'junk': 'z' * 6000});
    final out = compactOriginalAnalysis(huge);
    expect(out.length, lessThanOrEqualTo(SharedConstants.apiLeftoverMaxChars));
    final parsed = jsonDecode(out) as Map<String, dynamic>;
    expect(parsed.containsKey('secret_blob'), isFalse,
        reason: 'only whitelisted fields ride into the prompt');
    expect(parsed['total_calories'], 965);
  });

  test('compact uses the pre-deduction original after an application', () {
    final applied = applyLeftover(meal(), {'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'aa', appliedAtIso: 't')!;
    final compact =
        jsonDecode(compactOriginalAnalysis(applied.adjusted)) as Map;
    expect(compact['total_calories'], 965,
        reason: 're-analysis must describe the ORIGINAL portions');
  });

  // h1212 r2leftovers-3: the automatic check told the model a cut meal's
  // EATEN numbers, and applied the reply's fractions to the original.
  test('recentMealCompact describes the pre-deduction original after an '
      'application, and a meal edited since as it is', () {
    final applied = applyLeftover(meal(), {'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'aa', appliedAtIso: 't')!;
    final compact =
        recentMealCompact(time: '12:30 PM', analysis: applied.adjusted);
    expect(compact['total_calories'], 965,
        reason: "the reply's fractions are applied to these numbers");
    expect(compact['meal_description'], 'Cafeteria tray');
    expect((compact['food_items'] as List).map((i) => i['estimated_calories']),
        [285, 380, 300]);
    expect(compact.containsKey('leftover'), isFalse);

    // Edited after the deduction: the stamp no longer matches, and the
    // meal as it is now is what a reply's fractions are applied to.
    final edited = Map<String, dynamic>.from(applied.adjusted)
      ..['total_calories'] = 500;
    expect(
        recentMealCompact(time: '12:30 PM', analysis: edited)['total_calories'],
        500);
    // Never cut: as stored.
    expect(recentMealCompact(time: '', analysis: meal())['total_calories'],
        965);
  });

  // ─── Pressure-campaign regressions (2026-08-05 wave 2) ─────────────

  test('negative base totals cannot crash (clamp bounds)', () {
    final r = applyLeftover({'total_calories': -100}, {'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'aa', appliedAtIso: 't');
    expect(r, isNotNull); // and no throw
    expect(r!.changeKcal, -100 - (r.adjusted['total_calories'] as num),
        reason: 'the change to the meal as it was, whatever its total');
  });

  test("a string left_fraction falls back to the overall, never 'eaten'",
      () {
    final r = applyLeftover(
        {
          'total_calories': 500,
          'food_items': [
            {'name': 'Rice', 'estimated_calories': 500}
          ],
        },
        {
          'leftover_fraction': 1.0,
          'items': [
            {'name': 'Rice', 'left_fraction': '1.0'}
          ],
        },
        leftoverPhotoMd5: 'aa',
        appliedAtIso: 't')!;
    expect(r.adjusted['total_calories'], 0,
        reason: 'the model said the WHOLE meal is left');
  });

  test('all-junk fractions are unusable → null, not a zero deduction', () {
    expect(
        applyLeftover(
            meal(),
            {
              'items': [
                {'name': 'Rice (~200 g)', 'left_fraction': 'lots'},
                {'name': 'Pork (~150 g)', 'left_fraction': true},
              ],
            },
            leftoverPhotoMd5: 'aa',
            appliedAtIso: 't'),
        isNull);
  });

  // h1212 r2leftovers-1: the undo of a photo applied twice (the scan, then
  // a pick) found the meal already cut by that photo, and gave that cut
  // back.
  test('the undo of a repeat of the same photo goes back to before its '
      'first cut, only while that cut is unedited and the same photo', () {
    final first = applyLeftover(meal(), {'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'aa', appliedAtIso: 't1')!;
    final repeat = applyLeftover(first.adjusted, {'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'aa', appliedAtIso: 't2')!;
    Map<String, dynamic>? undo(Map<String, dynamic> before) =>
        revertedLeftover(repeat.adjusted,
            applied: repeat.adjusted, before: before);

    final back = undo(first.adjusted)!;
    expect(back['total_calories'], 965);
    expect(back.containsKey('leftover'), isFalse);
    expect(back, meal());

    // A different photo's cut is kept (only this deduction is undone).
    final other = Map<String, dynamic>.from(first.adjusted)
      ..['leftover'] = {
        ...(first.adjusted['leftover'] as Map),
        'leftover_photo_md5': 'zz',
      };
    expect(undo(other)!['total_calories'], 483);
    // The same photo's cut the user edited since: their numbers.
    final edited = Map<String, dynamic>.from(first.adjusted)
      ..['total_calories'] = 500;
    expect(undo(edited)!['total_calories'], 500);
    // A block with no stamp, or a snapshot that is not a map: as found.
    for (final block in [
      {...(first.adjusted['leftover'] as Map)}..remove('applied_total'),
      {...(first.adjusted['leftover'] as Map), 'original': 'junk'},
    ]) {
      final odd = Map<String, dynamic>.from(first.adjusted)
        ..['leftover'] = block;
      expect(undo(odd)!['total_calories'], 483, reason: '$block');
    }
  });

  test('a manual edit AFTER an application becomes the new base', () {
    final applied = applyLeftover(meal(), {'leftover_fraction': 0.5},
        leftoverPhotoMd5: 'aa', appliedAtIso: 't1')!;
    // The user then corrects the total by hand (editor keeps the block).
    final edited = Map<String, dynamic>.from(applied.adjusted)
      ..['total_calories'] = 100;
    final second = applyLeftover(edited, {'leftover_fraction': 0.0},
        leftoverPhotoMd5: 'bb', appliedAtIso: 't2')!;
    expect(second.adjusted['total_calories'], 100,
        reason: 'the manual 100 is the truth — never resurrect the 965');
  });

  // h1212 r2leftovers-6: model output is stored raw, and a row's calories
  // read with safeNumber, where its macros use the editor's reader: a row
  // quoting "500" was written back as 0 kcal with its protein scaled. Only
  // this write is closed; how a string TOTAL is read stays the owner's
  // open P1 (safeNumber '500' -> 0 is a pinned parity vector).
  group('a row whose calories are a numeric string', () {
    test('keeps its eaten part, as its macros do', () {
      final r = applyLeftover({
        'meal_description': 'Noodles',
        'total_calories': 500,
        'food_items': [
          {
            'name': 'Beef noodles',
            'estimated_calories': '500',
            'protein_g': '30',
          },
        ],
      }, {
        'leftover_fraction': 0.5,
        'items': [
          {'name': 'Beef noodles', 'left_fraction': 0.5},
        ],
      }, leftoverPhotoMd5: 'aa', appliedAtIso: 't')!;
      final row = (r.adjusted['food_items'] as List).single as Map;
      expect(row['estimated_calories'], 250);
      expect(row['protein_g'], 15.0);
      expect(r.adjusted['total_calories'], 250);
    });

    test('beside numeric rows: the deduction lands, the row is cut', () {
      final r = applyLeftover({
        'total_calories': 1000,
        'food_items': [
          {'name': 'Fried rice', 'estimated_calories': ' 600 '},
          {'name': 'Wings', 'estimated_calories': 400},
        ],
      }, {
        'leftover_fraction': 0.3,
        'items': [
          {'name': 'Fried rice', 'left_fraction': 0.5},
          {'name': 'Wings', 'left_fraction': 0.0},
        ],
      }, leftoverPhotoMd5: 'aa', appliedAtIso: 't')!;
      expect(r.adjusted['total_calories'], 700);
      expect(r.changeKcal, 300);
      expect(
          [
            for (final row in r.adjusted['food_items'] as List)
              row['estimated_calories']
          ],
          [300, 400]);
    });

    test('per-item fractions alone still give a result', () {
      final r = applyLeftover({
        'total_calories': 500,
        'food_items': [
          {'name': 'Beef noodles', 'estimated_calories': '500'},
        ],
      }, {
        'items': [
          {'name': 'Beef noodles', 'left_fraction': 0.2},
        ],
      }, leftoverPhotoMd5: 'aa', appliedAtIso: 't');
      expect(r, isNotNull);
      expect(r!.adjusted['total_calories'], 400);
    });

    test('a string that is not a number still reads 0', () {
      final r = applyLeftover({
        'total_calories': 400,
        'food_items': [
          {'name': 'Soup', 'estimated_calories': 'about 100'},
          {'name': 'Bread', 'estimated_calories': 300},
        ],
      }, {
        'items': [
          {'name': 'Bread', 'left_fraction': 0.5},
        ],
      }, leftoverPhotoMd5: 'aa', appliedAtIso: 't')!;
      expect((r.adjusted['food_items'] as List).first['estimated_calories'],
          0);
    });
  });

  // h1212 r2leftovers-5: the staleness guard compared the total alone, so
  // an Edit meal Save that kept it (a rename, calories moved between rows,
  // a macro fixed) was undone by the next leftover photo, which re-based
  // on the snapshot taken before the user's edit. The numbers decide now
  // (every row's and the meal's macros); the user's labels carry over.
  group('an Edit meal Save after a cut', () {
    Map<String, dynamic> lunch() => {
          'is_food': true,
          'meal_description': 'Lunch',
          'total_calories': 1000,
          'total_protein_g': 50,
          'total_carbs_g': 100,
          'total_fat_g': 40,
          'food_items': [
            {
              'name': 'Fried rice (~300 g)',
              'estimated_calories': 600,
              'protein_g': 15,
              'carbs_g': 90,
              'fat_g': 20,
            },
            {'name': 'Chicken wings (~150 g)', 'estimated_calories': 400},
          ],
        };

    /// Half the rice left, the wings eaten: 700 kcal.
    Map<String, dynamic> cut() => applyLeftover(
            lunch(),
            {
              'items': [
                {'name': 'Fried rice (~300 g)', 'left_fraction': 0.5},
                {'name': 'Chicken wings (~150 g)', 'left_fraction': 0.0},
              ],
            },
            leftoverPhotoMd5: 'aa',
            appliedAtIso: 't1')!
        .adjusted;

    /// [a] as Edit meal saves it, after [edit] (none: Save unchanged).
    Map<String, dynamic> saved(Map<String, dynamic> a,
        [void Function(MealDraft d)? edit]) {
      final draft = MealDraft.fromMeal(Meal(
          id: 1,
          date: '2026-12-12',
          time: '12:30 PM',
          timestamp: '2026-12-12T12:30:00',
          source: 'app_watch',
          imageHash: 'h1',
          analysis: a));
      edit?.call(draft);
      return draft.toAnalysis(now: DateTime(2026, 12, 12, 13));
    }

    List<Object?> names(Object? rows) =>
        [for (final r in rows as List) (r as Map)['name']];

    test('the application stamps the numbers it stored', () {
      final block = cut()['leftover'] as Map;
      expect(block['applied_rows'], [
        [300, 7.5, 45, 10],
        [400, 0, 0, 0],
      ]);
      expect(block['applied_macros'],
          {'total_protein_g': 35, 'total_carbs_g': 70, 'total_fat_g': 28});
    });

    test("a rename: the original's numbers under the user's names, and "
        'the renamed row keeps its name and usual-foods mark', () {
      final renamed =
          saved(cut(), (d) => d.items[1].name = 'Fried tofu (~150 g)');
      expect(renamed['total_calories'], 700);
      expect(((renamed['food_items'] as List)[1] as Map)['user'],
          containsPair('ai_name', 'Chicken wings (~150 g)'));
      final told = jsonDecode(compactOriginalAnalysis(renamed)) as Map;
      expect(told['total_calories'], 1000);
      expect(names(told['food_items']),
          ['Fried rice (~300 g)', 'Fried tofu (~150 g)']);
      expect([
        for (final r in told['food_items'] as List) r['estimated_calories']
      ], [600, 400]);
      final again = applyLeftover(renamed, {
        'leftover_fraction': 0.1,
        'items': [
          {'name': 'Fried rice (~300 g)', 'left_fraction': 0.2},
          {'name': 'Fried tofu (~150 g)', 'left_fraction': 0.0},
        ],
      }, leftoverPhotoMd5: 'bb', appliedAtIso: 't2')!;
      expect(again.adjusted['total_calories'], 880,
          reason: "the tofu's own fraction, of the original 400");
      final rows = again.adjusted['food_items'] as List;
      expect(names(rows), ['Fried rice (~300 g)', 'Fried tofu (~150 g)']);
      expect((rows[1] as Map)['user'],
          containsPair('ai_name', 'Chicken wings (~150 g)'));
      final original = (again.adjusted['leftover'] as Map)['original'] as Map;
      expect(original['total_calories'], 1000);
      expect(names(original['food_items']),
          ['Fried rice (~300 g)', 'Fried tofu (~150 g)']);
    });

    test('a description the user changed rides along too', () {
      final named = saved(cut(), (d) => d.description = 'Team lunch');
      expect(leftoverBase(named)['meal_description'], 'Team lunch');
      expect(leftoverBase(named)['total_calories'], 1000);
    });

    test('calories moved between rows, the total kept: the new base', () {
      final moved = saved(cut(), (d) {
        d.items[0].calories = '350';
        d.items[1].calories = '350';
      });
      expect(moved['total_calories'], 700);
      expect(leftoverBase(moved), same(moved));
      final again = applyLeftover(moved, {'leftover_fraction': 0.0},
          leftoverPhotoMd5: 'bb', appliedAtIso: 't2')!;
      expect(again.adjusted['total_calories'], 700);
      expect([
        for (final r in again.adjusted['food_items'] as List)
          r['estimated_calories']
      ], [350, 350]);
    });

    test('a macro fixed, the calories kept: the new base', () {
      final fixed = saved(cut(), (d) => d.protein = '60');
      expect(fixed['total_calories'], 700);
      expect(leftoverBase(fixed), same(fixed));
    });

    test('a Save that changes nothing, a row with no macros (the editor '
        'writes 0) and 10 vs 10.0: still the original', () {
      final same = saved(cut());
      expect(((same['food_items'] as List)[1] as Map)['protein_g'], 0);
      expect(leftoverBase(same)['total_calories'], 1000);
      final retyped = cut()..['total_carbs_g'] = 70;
      expect(leftoverBase(retyped)['total_calories'], 1000);
    });

    test('a block with no row stamp (before 2026-12-12) keeps the '
        'total-only rule', () {
      final legacy = cut();
      legacy['leftover'] = Map<String, dynamic>.from(legacy['leftover'] as Map)
        ..remove('applied_rows')
        ..remove('applied_macros');
      final moved = saved(legacy, (d) {
        d.items[0].calories = '350';
        d.items[1].calories = '350';
      });
      expect(leftoverBase(moved)['total_calories'], 1000);
    });

    test("the undo leaves a meal whose rows changed since alone, and a "
        "repeat's undo stops at an edited first cut", () {
      final before = cut();
      final applied = applyLeftover(before, {'leftover_fraction': 0.5},
              leftoverPhotoMd5: 'bb', appliedAtIso: 't2')!
          .adjusted;
      final moved = Map<String, dynamic>.from(applied)
        ..['food_items'] = [
          for (final r in applied['food_items'] as List)
            {...(r as Map), 'estimated_calories': 250},
        ];
      expect(revertedLeftover(moved, applied: applied, before: before),
          isNull);
      // The same photo's first cut, its rows moved before the repeat:
      // the undo of the repeat goes back to that edited cut.
      final edited = saved(cut(), (d) {
        d.items[0].calories = '350';
        d.items[1].calories = '350';
      });
      final repeat = applyLeftover(edited, {'leftover_fraction': 0.0},
              leftoverPhotoMd5: 'aa', appliedAtIso: 't3')!
          .adjusted;
      final undone =
          revertedLeftover(repeat, applied: repeat, before: edited)!;
      expect(undone['total_calories'], 700);
      expect([
        for (final r in undone['food_items'] as List) r['estimated_calories']
      ], [350, 350]);
    });
  });

  // The automatic scan cuts a meal in place on this gate alone, so its
  // line is pinned where it is: docs/ARCHITECTURE.md says "only when the
  // model's confidence is at least 0.75".
  group('autoLeftoverIndex: the 0.75 line and the index', () {
    Map<String, dynamic> reply(num confidence) => {
          'is_food': true,
          'leftover_of': 0,
          'leftover_fraction': 0.3,
          'confidence': confidence,
        };

    test('a confidence of exactly 0.75 is applied', () {
      expect(kAutoLeftoverMinConfidence, 0.75);
      expect(autoLeftoverIndex(reply(0.75), candidateCount: 1), 0);
    });

    test('anything under 0.75 is not', () {
      for (final c in [0.74, 0.7, 0.6, 0.5]) {
        expect(autoLeftoverIndex(reply(c), candidateCount: 1), isNull,
            reason: 'confidence $c');
      }
    });

    test('the index must be a whole number of the list', () {
      expect(
          autoLeftoverIndex({...reply(0.9), 'leftover_of': 0.5},
              candidateCount: 2),
          isNull,
          reason: '0.5 names no meal; read as 0 it would cut the first');
      expect(
          autoLeftoverIndex({...reply(0.9), 'leftover_of': 1.0},
              candidateCount: 2),
          1,
          reason: 'a whole double names its meal');
    });

    // A direct provider's reply is decoded on the phone, where a literal
    // 1e999 reads as Infinity (the own server sends null instead). The
    // gate turned it into an int and threw, failing the whole photo.
    test('an index no number can be is refused, never thrown', () {
      expect((jsonDecode('{"leftover_of": 1e999}') as Map)['leftover_of'],
          double.infinity);
      for (final idx in [
        double.infinity,
        double.negativeInfinity,
        double.nan,
      ]) {
        expect(
            autoLeftoverIndex({...reply(0.9), 'leftover_of': idx},
                candidateCount: 2),
            isNull,
            reason: 'leftover_of $idx');
      }
    });

    test('item fractions with no leftover_fraction are enough', () {
      final itemsOnly = reply(0.9)
        ..remove('leftover_fraction')
        ..['items'] = [
          {'name': 'Rice', 'left_fraction': 1.0},
        ];
      expect(autoLeftoverIndex(itemsOnly, candidateCount: 1), 0);
    });
  });

  // Each row was rounded on its own, so the rows stopped adding up to the
  // meal's new total: 33/33/34 kcal with half left were written 17/17/17
  // (51) under a 50 kcal total, and the first row edit in Edit meal then
  // moved the meal by the hidden difference (h1213 r4math-3). The rows now
  // share the rounded total by largest remainder, as Edit meal's linked
  // numbers share a typed total: kcal whole, grams to 0.1 g.
  group('the rows add up to the meal\'s new total', () {
    Map<String, dynamic> plate(List<num> kcal, {num? total}) {
      final grams = [for (final k in kcal) k / 10];
      num sum(List<num> v) => v.fold<num>(0, (a, b) => a + b);
      return {
        'is_food': true,
        'meal_description': 'Plate',
        'total_calories': total ?? sum(kcal),
        'total_protein_g': sum(grams),
        'total_carbs_g': sum(grams),
        'total_fat_g': sum(grams),
        'food_items': [
          for (var i = 0; i < kcal.length; i++)
            {
              'name': 'Food $i',
              'estimated_calories': kcal[i],
              'protein_g': grams[i],
              'carbs_g': grams[i],
              'fat_g': grams[i],
            },
        ],
      };
    }

    LeftoverResult half(Map<String, dynamic> m) =>
        applyLeftover(m, {'leftover_fraction': 0.5},
            leftoverPhotoMd5: 'aa', appliedAtIso: 't')!;

    List<Object?> column(LeftoverResult r, String key) =>
        [for (final row in rowsOf(r)) row[key]];

    test('33/33/34 kcal, half left: 17/16/17 under 50 kcal, and the grams '
        'add up too', () {
      final r = half(plate([33, 33, 34]));
      expect(column(r, 'estimated_calories'), [17, 16, 17]);
      expect(r.adjusted['total_calories'], 50);
      for (final (row, total) in [
        ('protein_g', 'total_protein_g'),
        ('carbs_g', 'total_carbs_g'),
        ('fat_g', 'total_fat_g'),
      ]) {
        expect(column(r, row), [1.7, 1.6, 1.7], reason: row);
        expect(r.adjusted[total], 5.0, reason: total);
      }
      expect(r.changeKcal, 50);
    });

    test('ten rows of 33 kcal, half left: the rows make the 165 kcal total',
        () {
      final r = half(plate(List<num>.filled(10, 33)));
      final rows = column(r, 'estimated_calories').cast<int>();
      expect(rows.fold<int>(0, (a, b) => a + b), 165);
      expect(r.adjusted['total_calories'], 165);
      expect(rows, [17, 17, 17, 17, 17, 16, 16, 16, 16, 16]);
    });

    test('101 and 99 kcal, half left: 51 and 49 under 100 kcal', () {
      final r = half(plate([101, 99]));
      expect(column(r, 'estimated_calories'), [51, 49]);
      expect(r.adjusted['total_calories'], 100);
    });

    test('the rows are what Edit meal writes when that total is typed', () {
      RowTexts row(String name, String kcal, String grams) => (
            name: name,
            calories: kcal,
            protein: grams,
            carbs: grams,
            fat: grams,
          );
      final rows = [
        row('Food 0', '33', '3.3'),
        row('Food 1', '33', '3.3'),
        row('Food 2', '34', '3.4'),
      ];
      final typed = linkTotals(
        totals: (calories: '100', protein: '10', carbs: '10', fat: '10'),
        rows: rows,
        flags: LinkFlags.linked,
        rowFlags: [for (final _ in rows) LinkFlags.linked],
        field: LinkField.calories,
        typed: '50',
      );
      final r = half(plate([33, 33, 34]));
      expect([for (final k in column(r, 'estimated_calories')) '$k'],
          [for (final t in typed.rows) t.calories]);
    });

    test('a stored total that is not the rows\' sum keeps its own share',
        () {
      final r = half(plate([200, 240], total: 450));
      expect(r.adjusted['total_calories'], 225);
      expect(column(r, 'estimated_calories'), [100, 120]);
    });

    test('right after the cut the meal still re-bases on its original', () {
      final r = half(plate([33, 33, 34]));
      final base = leftoverBase(r.adjusted);
      expect(base['total_calories'], 100);
      final rows = base['food_items'] as List;
      expect([for (final row in rows) row['estimated_calories']],
          [33, 33, 34]);
      // A second photo of the same remains says no change.
      final again = half(r.adjusted);
      expect(again.adjusted['total_calories'], 50);
      expect(again.changeKcal, 0);
      expect(column(again, 'estimated_calories'), [17, 16, 17]);
    });

    test('a seeded sweep: rows add up, stay within their base and their '
        'exact share', () {
      final rnd = math.Random(20261213);
      const fractions = [0.0, 0.1, 0.2, 0.25, 0.33, 0.4, 0.5, 0.6, 0.67,
          0.75, 0.9, 1.0];
      for (var n = 0; n < 400; n++) {
        final count = 1 + rnd.nextInt(7);
        final kcal = [for (var i = 0; i < count; i++) rnd.nextInt(900)];
        final tenths = [for (var i = 0; i < count; i++) rnd.nextInt(800)];
        final m = plate(kcal);
        final rowsIn = m['food_items'] as List;
        for (var i = 0; i < count; i++) {
          rowsIn[i]['protein_g'] = tenths[i] / 10;
        }
        m['total_protein_g'] = tenths.fold<int>(0, (a, b) => a + b) / 10;
        final left = [
          for (var i = 0; i < count; i++)
            fractions[rnd.nextInt(fractions.length)]
        ];
        final r = applyLeftover(m, {
          'leftover_fraction': fractions[rnd.nextInt(fractions.length)],
          'items': [
            for (var i = 0; i < count; i++)
              if (rnd.nextInt(4) > 0)
                {'name': 'Food $i', 'left_fraction': left[i]},
          ],
        }, leftoverPhotoMd5: 'aa', appliedAtIso: 't')!;
        final rows = rowsOf(r);
        final why = 'plate $n: $kcal / $tenths';
        var kcalSum = 0, tenthSum = 0;
        for (var i = 0; i < count; i++) {
          final k = rows[i]['estimated_calories'] as int;
          final f = 1 - (rows[i]['leftover_left_fraction'] as double);
          expect(k, inInclusiveRange(0, kcal[i]), reason: why);
          expect((k - kcal[i] * f).abs(), lessThan(1.01), reason: why);
          kcalSum += k;
          final p = rows[i]['protein_g'] as num;
          final pTenths = (p * 10).round();
          expect((p * 10 - pTenths).abs(), lessThan(1e-9), reason: why);
          expect(pTenths, inInclusiveRange(0, tenths[i]), reason: why);
          tenthSum += pTenths;
        }
        expect(kcalSum, r.adjusted['total_calories'], reason: why);
        expect(r.changeKcal, m['total_calories'] - kcalSum, reason: why);
        final total = r.adjusted['total_protein_g'] as num;
        expect((total * 10).round(), tenthSum, reason: why);
        expect((total * 10 - tenthSum).abs(), lessThan(1e-9), reason: why);
      }
    });
  });
}
