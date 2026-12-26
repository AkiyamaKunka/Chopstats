// Editor rules (spec §9 app-only divergence: hand-edited meals). Field
// parsing/bounds, item sums, and the analysis merge that decides what is
// persisted — the merge is where a bug silently corrupts a meal row.
import 'dart:convert' show jsonEncode;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart'
    show applyLeftover, kLeftoverItemMacrosScaled, withEatenShare;
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:calorie_tracker/ui/format.dart' show kStoredMealPlaceholder;
import 'package:calorie_tracker/ui/meal_edit_logic.dart';
import 'package:flutter_test/flutter_test.dart';

Meal mealWith(Map<String, dynamic> analysis,
        {String date = '2026-07-24', String time = '01:30 PM'}) =>
    Meal(
      id: 7,
      date: date,
      time: time,
      timestamp: '2026-07-24T13:30:00.000',
      source: 'app_photo',
      imageHash: 'a' * 32,
      analysis: analysis,
    );

void main() {
  group('parseNumberField', () {
    test('blank is null with no error (caller treats as 0)', () {
      final p = parseNumberField('  ', label: 'Calories', max: 100);
      expect(p.value, isNull);
      expect(p.ok, isTrue);
    });

    test('accepts integers and decimals', () {
      expect(parseNumberField('450', label: 'x', max: 1000).value, 450);
      expect(parseNumberField(' 12.5 ', label: 'x', max: 1000).value, 12.5);
    });

    test('rejects text, negatives, and over-max with a named message', () {
      expect(parseNumberField('abc', label: 'Protein', max: 100).error,
          contains('Protein'));
      expect(parseNumberField('-1', label: 'Protein', max: 100).error,
          contains('negative'));
      expect(parseNumberField('101', label: 'Protein', max: 100).error,
          contains('too large'));
    });

    // RC 1.6.0: the decimal pad types the phone region's separator and
    // digits; "12,5" and "٣٥٠" were "not a number", so in a comma region
    // no decimal could be typed and with native digits no number at all.
    test('reads a decimal comma and native digits as the decimal pad types '
        'them', () {
      num? v(String s) =>
          parseNumberField(s, label: 'x', max: maxMealCalories).value;
      expect(v('12,5'), 12.5);
      expect(v('0,25'), 0.25);
      expect(v('12,'), 12);
      expect(v('٣٥٠'), 350); // Arabic-Indic
      expect(v('۳۵۰'), 350); // Extended Arabic-Indic (Persian)
      expect(v('३५०'), 350); // Devanagari
      expect(v('৩৫০'), 350); // Bengali
      expect(v('３５０'), 350); // full-width
      expect(v('١٢٫٥'), 12.5); // Arabic decimal separator
      expect(v('١٢,٥'), 12.5);
      // A Chinese IME in full-width mode types the point full-width too.
      expect(v('３５．５'), 35.5);
      expect(v('35．5'), 35.5);
    });

    // No test typed a 9 in any of these: one read as 0-8 only went unseen,
    // and '٩٠' (90 kcal) would have been "not a number" (bug hunt
    // 2026-12-12, mut-2).
    test('every digit 0-9 of every numbering system the decimal pad types '
        'reads as its value, and the next code point is no digit', () {
      num? v(String s) =>
          parseNumberField(s, label: 'x', max: maxMealCalories).value;
      const zeros = {
        'Arabic-Indic': 0x0660,
        'Extended Arabic-Indic': 0x06F0,
        'Devanagari': 0x0966,
        'Bengali': 0x09E6,
        'Gurmukhi': 0x0A66,
        'Gujarati': 0x0AE6,
        'Oriya': 0x0B66,
        'Tamil': 0x0BE6,
        'Telugu': 0x0C66,
        'Kannada': 0x0CE6,
        'Malayalam': 0x0D66,
        'Thai': 0x0E50,
        'Lao': 0x0ED0,
        'Tibetan': 0x0F20,
        'Myanmar': 0x1040,
        'Khmer': 0x17E0,
        'full-width': 0xFF10,
      };
      for (final MapEntry(key: script, value: zero) in zeros.entries) {
        String typed(String ascii) => String.fromCharCodes(
            [for (final c in ascii.codeUnits) zero + c - 0x30]);
        for (var digit = 0; digit <= 9; digit++) {
          expect(v(typed('$digit')), digit, reason: '$script $digit');
        }
        expect(v(typed('90')), 90, reason: script);
        expect(v(typed('19')), 19, reason: script);
        expect(
            parseNumberField(String.fromCharCode(zero + 10),
                    label: 'x', max: maxMealCalories)
                .ok,
            isFalse,
            reason: '$script: the code point after its 9');
      }
    });

    test('a comma that may be a thousands separator stays an error', () {
      for (final s in ['1,200', '1,234,567', '1.2,5', '1,2,3', '١,٢٠٠']) {
        final p = parseNumberField(s, label: 'Calories', max: maxMealCalories);
        expect(p.ok, isFalse, reason: '$s must never be read as a decimal');
        expect(p.error, contains('number'));
      }
    });

    // Where a point groups thousands, 1.200 is 1,200. Read as 1.2 kcal, it
    // scales the rest of the meal down to nothing, and Save takes it.
    test('calories with a point and exactly three digits are no number '
        'either; grams keep their thousandths', () {
      FieldParse kcal(String s) => parseNumberField(s,
          label: 'Calories', max: maxMealCalories, calories: true);
      for (final s in [
        '1.200', ' 1.200 ', '12.000', '482.125', '1．200', '١.٢٠٠', '١٫٢٠٠', //
      ]) {
        expect(kcal(s).error, 'Calories must be a number.', reason: s);
      }
      for (final (s, value) in [
        ('1200', 1200),
        ('1.2', 1.2),
        ('1.20', 1.2),
        ('1,2', 1.2),
        ('1.2005', 1.2005),
        ('0.200', 0.2),
        ('1200.000', 1200),
      ]) {
        expect(kcal(s).value, value, reason: s);
      }
      expect(kcal('').ok, isTrue);
      expect(
          parseNumberField('1.200', label: 'Protein', max: maxMacroGrams)
              .value,
          1.2);
    });

    // Only a comma followed by exactly three digits may be a thousands
    // separator (bug hunt 2026-12-12, mut-8).
    test('a comma followed by four or more digits is a decimal comma', () {
      num? v(String s) =>
          parseNumberField(s, label: 'x', max: maxMealCalories).value;
      expect(v('1,2345'), 1.2345);
      expect(v('0,1234'), 0.1234);
    });

    test('a decimal comma is saved as the number it reads as', () {
      final d = MealDraft.fromMeal(mealWith({
        'meal_description': 'Lunch',
        'total_calories': 300,
        'food_items': [
          {'name': 'Rice', 'estimated_calories': 300},
        ],
      }))
        ..protein = '12,5';
      d.items[0].protein = '٢,٥';
      expect(d.validate(), isEmpty);
      final a = d.toAnalysis(now: DateTime.utc(2026, 7, 24));
      expect(a['total_protein_g'], 12.5);
      expect(((a['food_items'] as List)[0] as Map)['protein_g'], 2.5);
    });

    test('Save names calories typed as 1.200, the total and an item\'s', () {
      final d = MealDraft.fromMeal(mealWith({
        'meal_description': 'Lunch',
        'total_calories': 800,
        'food_items': [
          {'name': 'Rice', 'estimated_calories': 800},
        ],
      }))
        ..calories = '1.200'
        ..protein = '1.200';
      d.items[0]
        ..calories = '1.200'
        ..fat = '1.200';
      expect(d.validate(), [
        'Calories must be a number.',
        'Item 1 calories must be a number.',
      ]);
      expect(d.itemTotals().calories, 0,
          reason: 'a text that is no number adds nothing');
    });

    test('calories stored with three decimals open as a number and are saved '
        'as they were', () {
      final d = MealDraft.fromMeal(mealWith({
        'meal_description': 'Soup',
        'total_calories': 482.125,
        'food_items': [
          {'name': 'Broth', 'estimated_calories': 482.125, 'protein_g': 1.125},
        ],
      }));
      expect(d.validate(), isEmpty);
      expect(num.parse(d.calories), 482.125);
      expect(d.items[0].protein, '1.125');
      final a = d.toAnalysis(now: DateTime.utc(2026, 7, 24));
      expect(a['total_calories'], 482.125);
      final item = (a['food_items'] as List)[0] as Map;
      expect(item['estimated_calories'], 482.125);
      expect(item['protein_g'], 1.125);
      expect(item.containsKey('user'), isFalse, reason: 'nothing was typed');
    });

    test('rejects NaN/Infinity spellings', () {
      for (final s in ['NaN', 'Infinity', '-Infinity']) {
        expect(parseNumberField(s, label: 'x', max: 1e6).ok, isFalse,
            reason: '$s must not reach the coercion layer');
      }
    });
  });

  group('MealDraft.fromMeal', () {
    test('loads totals, items and leaves an unset description blank', () {
      final draft = MealDraft.fromMeal(mealWith({
        'is_food': true,
        'total_calories': 450,
        'total_protein_g': 50,
        'total_carbs_g': 12,
        'total_fat_g': 22.5,
        'food_items': [
          {'name': 'Chicken', 'estimated_calories': 280, 'protein_g': 43},
        ],
      }));
      expect(draft.description, ''); // NOT the display fallback 'Meal'
      expect(draft.calories, '450');
      expect(draft.fat, '22.5');
      expect(draft.items.single.name, 'Chicken');
      expect(draft.items.single.carbs, ''); // absent → blank, not '0'
    });

    test('survives hostile analysis shapes', () {
      final draft = MealDraft.fromMeal(mealWith({
        'total_calories': 'lots',
        'total_protein_g': double.infinity,
        'food_items': 'not a list',
        'meal_description': 42,
      }));
      expect(draft.calories, '');
      expect(draft.protein, '');
      expect(draft.items, isEmpty);
      expect(draft.description, '');
    });

    // Save stores 'Meal' for a meal with no description, the word every
    // other screen reads as unnamed (ui/format.dart kStoredMealPlaceholder:
    // 未命名的一餐 / Unnamed meal). Loaded again, the editor's field showed
    // the English word, also in the Chinese UI, and a note went with it as
    // the meal's name (bug hunt 2026-12-12, link-2).
    test('a meal Save stored with no description loads with none, a note '
        'goes with none, and a save keeps it as stored', () {
      final at = DateTime.utc(2026, 12, 12, 19, 5);
      final saved = (MealDraft.blank(DateTime(2026, 12, 12, 12))
            ..calories = '300')
          .toAnalysis(now: at);
      expect(saved['meal_description'], kStoredMealPlaceholder);
      final d = MealDraft.fromMeal(mealWith(saved));
      expect(d.description, '');
      expect(d.correctionInput().description, '');
      expect(d.toAnalysis(now: at)['meal_description'], kStoredMealPlaceholder);
      // A note that names it holds while the name stays; the field cleared
      // again, the meal is unnamed as before and the note is not kept.
      final named = d.withCorrection(
          const MealCorrectionProposal(description: '番茄炒蛋'),
          step: 1);
      bool holds() =>
          named.holdsNote(1, descBefore: d.correctionInput().description);
      expect(holds(), isTrue);
      named.description = '';
      expect(holds(), isFalse);
      expect(
          MealDraft.fromMeal(mealWith({'meal_description': ' Meal '}))
              .description,
          '');
      // A name with the word in it is a name.
      expect(
          MealDraft.fromMeal(mealWith({'meal_description': 'Meal deal'}))
              .description,
          'Meal deal');
    });
  });

  group('validate', () {
    MealDraft good() => MealDraft(
          description: 'Lunch',
          dateIso: '2026-07-24',
          time: '01:30 PM',
          calories: '500',
          protein: '30',
          carbs: '40',
          fat: '10',
          items: [],
        );

    test('a clean draft has no errors', () {
      expect(good().validate(), isEmpty);
    });

    test('catches bad dates, times, and fields', () {
      final d = good()
        ..dateIso = '2026-13-40'
        ..time = '99:99'
        ..calories = '-5';
      final errors = d.validate();
      expect(errors.any((e) => e.contains('Date')), isTrue);
      expect(errors.any((e) => e.contains('Time')), isTrue);
      expect(errors.any((e) => e.contains('Calories')), isTrue);
    });

    test('rejects dates that do not exist (Dart parse rolls them over)', () {
      for (final bad in ['2026-13-40', '2026-02-30', '2026-00-10', '26-07-24']) {
        expect((good()..dateIso = bad).validate(), isNotEmpty, reason: bad);
      }
      expect((good()..dateIso = '2024-02-29').validate(), isEmpty,
          reason: 'a real leap day must be accepted');
    });

    // A note's answer may leave exactly 40 foods (kMealNoteMaxFoods), and
    // Save must take the form it filled; only 41 is refused. Pinned at 41
    // only, ">=" would have refused 40 (bug hunt 2026-12-12, mut-6).
    test('exactly maxItemsPerMeal foods save; one more does not', () {
      expect(maxItemsPerMeal, kMealNoteMaxFoods);
      MealDraft foods(int n) => good()
        ..items = [
          for (var i = 0; i < n; i++)
            MealItemDraft(name: 'Food $i', calories: '10'),
        ];
      expect(foods(maxItemsPerMeal).validate(), isEmpty);
      expect(foods(maxItemsPerMeal + 1).validate(),
          ['Too many items (max $maxItemsPerMeal).']);
      // A blank row is no food.
      expect((foods(maxItemsPerMeal)..items.add(MealItemDraft())).validate(),
          isEmpty);
    });

    test('blank item rows are ignored, filled ones are validated', () {
      final d = good()
        ..items = [
          MealItemDraft(), // untouched row the user added and left alone
          MealItemDraft(name: 'Rice', calories: 'abc'),
        ];
      final errors = d.validate();
      expect(errors, hasLength(1));
      // Numbered by the ROW the user sees (the blank row counts), so the
      // message points at the right field.
      expect(errors.single, contains('Item 2 calories'));
    });

    // The editor shows an item as one line, its name and kcal, and opens a
    // row whose hidden protein, carbs or fat stops the save. The row says
    // so exactly when validate names one of those three.
    test('hasMacroError: a row whose protein, carbs or fat validate rejects',
        () {
      bool named(MealItemDraft row) => (good()..items = [row])
          .validate()
          .any((e) => RegExp(r'Item 1 (protein|carbs|fat)').hasMatch(e));
      final rows = [
        MealItemDraft(),
        MealItemDraft(name: 'Rice'),
        MealItemDraft(name: 'Rice', calories: '200', carbs: '44'),
        MealItemDraft(name: 'Rice', protein: '4,5', carbs: '٤٤', fat: ' 0 '),
        MealItemDraft(name: 'Rice', protein: '2000'),
        MealItemDraft(name: 'Rice', calories: 'abc'),
        MealItemDraft(name: 'Rice', calories: '-1', carbs: '44'),
        MealItemDraft(name: 'Rice', protein: 'abc'),
        MealItemDraft(name: 'Rice', carbs: '-1'),
        MealItemDraft(name: 'Rice', fat: '2000.5'),
        MealItemDraft(name: 'Rice', carbs: '1,200'),
        MealItemDraft(name: 'Rice', protein: 'NaN'),
        MealItemDraft(fat: 'x'),
        MealItemDraft(carbs: ' '),
      ];
      for (final row in rows) {
        expect(row.hasMacroError, named(row), reason: '${row.texts}');
      }
      // What that list says, spelled out.
      expect([for (final row in rows) row.hasMacroError], [
        false, false, false, false, false, // blank, or every number fine
        false, false, // only kcal is wrong: the field that always shows
        true, true, true, true, true, true, // protein, carbs or fat
        false, // a space is blank: the row is blank
      ]);
    });

    // The amount itself lives in the row's name. What the Portion field
    // still holds when it is no amount is named, like any other field, and
    // the closed row opens to show it.
    test('a text left in the Portion field is named after the kcal of its row',
        () {
      List<String> errors(String portion, {String name = 'Rice'}) => (good()
            ..items = [
              MealItemDraft(),
              MealItemDraft(name: name, calories: 'abc', fat: '-1')
                ..portion = portion,
            ])
          .validate();
      expect(errors('5..5'), [
        'Item 2 calories must be a number.',
        'Item 2 portion must be a number.',
        'Item 2 fat cannot be negative.',
      ]);
      expect(errors('-2')[1], 'Item 2 portion cannot be negative.');
      expect(errors('10001')[1],
          'Item 2 portion looks too large (max 10000).');
      for (final none in ['0', '0.0', '0.004']) {
        expect(
            errors(none)[1],
            "Item 2 portion cannot be 0. If you didn't eat it, remove the "
            'item.');
      }
      for (final fine in ['', ' ', '200', '12,5', '10000']) {
        expect(errors(fine), hasLength(2), reason: '"$fine"');
      }

      // 1.200 g may be 1,200 g; 1.200 of what is counted is not.
      expect(errors('1.200', name: 'Rice (~180 g)')[1],
          'Item 2 portion must be a number.');
      expect(errors('1.200', name: 'Rice (2 cups)'), hasLength(2));

      bool opens(String portion, {String name = 'Rice'}) =>
          (MealItemDraft(name: name)..portion = portion).hasMacroError;
      expect(opens('1.200', name: 'Rice (~180 g)'), isTrue);
      expect(opens('1.200'), isFalse);
      expect(opens('5..5'), isTrue);
      expect(opens('99999'), isTrue);
      expect(opens('0'), isTrue);
      expect(opens(''), isFalse);
      expect(opens('200'), isFalse);
    });
  });

  group('toAnalysis', () {
    test('preserves unknown keys and forces is_food true', () {
      final draft = MealDraft.fromMeal(mealWith({
        'is_food': false, // e.g. a mis-detected photo the user is fixing
        'analyzed_by': 'claude',
        'total_calories': 0,
      }))
        ..description = 'Congee'
        ..calories = '320'
        ..protein = '9';
      final out = draft.toAnalysis();
      expect(out['analyzed_by'], 'claude'); // untouched passenger key
      expect(out['is_food'], isTrue); // else every read path hides the meal
      expect(out['meal_description'], 'Congee');
      expect(out['total_calories'], 320);
      expect(out['total_protein_g'], 9);
      expect(out['total_carbs_g'], 0); // blank means zero for a curated meal
      expect(out['food_items'], isEmpty);
    });

    test('empty description falls back to the display default', () {
      final out = (MealDraft.blank(DateTime(2026, 7, 24))..calories = '10')
          .toAnalysis();
      expect(out['meal_description'], 'Meal');
    });

    test('items are normalized with numeric fields', () {
      // Usual-foods spec §3.1: an added row's numbers are the user's, so it
      // carries the mark (updated on purpose for that change).
      final out = (MealDraft.blank(DateTime(2026, 7, 24))
            ..items = [
              MealItemDraft(name: ' Toast ', calories: '90', fat: '2'),
              MealItemDraft(), // dropped
            ])
          .toAnalysis(now: DateTime.utc(2026, 7, 24, 12));
      final items = out['food_items'] as List;
      expect(items, hasLength(1));
      expect(items.single, {
        'name': 'Toast',
        'estimated_calories': 90,
        'protein_g': 0,
        'carbs_g': 0,
        'fat_g': 2,
        'user': {
          'set': true,
          'at': '2026-07-24T12:00:00.000Z',
          'n': [90, 0, 0, 2],
          'qty': 1,
        },
      });
    });
  });

  test('numeric STRING totals load into the fields (no silent zeroing)', () {
    // The analyzer stores model output raw, so "450" is a real stored shape.
    // Loading it as blank made a no-op save persist 0 and wipe the meal.
    final draft = MealDraft.fromMeal(mealWith({
      'is_food': true,
      'total_calories': '450',
      'total_protein_g': '50.5',
      'food_items': [
        {'name': 'Chicken', 'estimated_calories': '280'},
      ],
    }));
    expect(draft.calories, '450');
    expect(draft.protein, '50.5');
    expect(draft.items.single.calories, '280');
    // And a save round-trips the numbers instead of zeroing them.
    final out = draft.toAnalysis();
    expect(out['total_calories'], 450);
    expect(out['total_protein_g'], 50.5);
  });

  test('item sums are tidied, not float garbage', () {
    final d = MealDraft.blank(DateTime(2026, 7, 24))
      ..items = [
        MealItemDraft(name: 'A', fat: '0.1'),
        MealItemDraft(name: 'B', fat: '0.2'),
      ];
    expect(d.itemTotals().fat, 0.3); // not 0.30000000000000004
  });

  test('itemTotals sums only filled rows', () {
    final d = MealDraft.blank(DateTime(2026, 7, 24))
      ..items = [
        MealItemDraft(name: 'A', calories: '100', protein: '10'),
        MealItemDraft(name: 'B', calories: '50.5', fat: '3'),
        MealItemDraft(),
      ];
    final t = d.itemTotals();
    expect(t.calories, 150.5);
    expect(t.protein, 10);
    expect(t.fat, 3);
    expect(t.carbs, 0);
  });

  group('addItem', () {
    test('the first row inherits the hand-typed totals, later rows are blank',
        () {
      // Found 2026-10-07: with no rows the totals are the only source of
      // truth; deriving them from one empty row zeroed a 450 kcal meal the
      // moment "Add item" was tapped.
      final d = MealDraft.blank(DateTime(2026, 7, 24))
        ..calories = '450'
        ..protein = '50'
        ..carbs = '12'
        ..fat = '22';
      final first = d.addItem();
      expect(d.items, [same(first)]);
      expect(first.name, '');
      expect(first.calories, '450');
      expect(first.protein, '50');
      expect(first.carbs, '12');
      expect(first.fat, '22');
      // Re-deriving the totals from the rows gives back what was typed.
      final t = d.itemTotals();
      expect(t.calories, 450);
      expect(t.protein, 50);
      expect(t.carbs, 12);
      expect(t.fat, 22);

      final second = d.addItem();
      expect(d.items, hasLength(2));
      expect(second.isBlank, isTrue,
          reason: 'seeding again would double the totals');
      expect(d.itemTotals().calories, 450);
    });

    test('with blank totals the first row is blank too', () {
      final d = MealDraft.blank(DateTime(2026, 7, 24));
      expect(d.addItem().isBlank, isTrue);
      expect(d.itemTotals().calories, 0);
    });
  });

  // Design R6a (and the R1 note "R6a decides any finer rule"): an item row
  // the user did not touch keeps what it says about itself.
  group('untouched item rows', () {
    final stored = <String, dynamic>{
      'is_food': true,
      'meal_description': 'Burrito bowl',
      'total_calories': 1150,
      'food_items': [
        {
          'name': 'Burrito bowl',
          'estimated_calories': 1050,
          'protein_g': 50,
          'carbs_g': 110,
          'fat_g': 40,
          'brand': 'Chipotle',
          'qty': 1,
          'unit': 'bowl',
          'published': true,
        },
        {
          'name': 'Chips',
          'estimated_calories': '100', // a raw model string
          'brand': 'Chipotle',
          'leftover_left_fraction': 0.5,
        },
      ],
      'assist': {'v': 2, 'status': 'applied', 'chain_key': 'chipotle'},
    };

    test('keep every stored key when only the date or name changed', () {
      final d = MealDraft.fromMeal(mealWith(stored))
        ..dateIso = '2026-07-23'
        ..description = 'Lunch bowl';
      final items = d.toAnalysis()['food_items'] as List;
      expect(items[0], {
        'name': 'Burrito bowl',
        'estimated_calories': 1050,
        'protein_g': 50,
        'carbs_g': 110,
        'fat_g': 40,
        'brand': 'Chipotle',
        'qty': 1,
        'unit': 'bowl',
        'published': true,
      });
      expect(items[1]['brand'], 'Chipotle');
      expect(items[1]['leftover_left_fraction'], 0.5);
      expect(items[1]['estimated_calories'], 100,
          reason: 'the numbers are still normalized as the row read them');
      expect(items[1]['protein_g'], 0);
    });

    test('a row the user changed is rebuilt from what the editor shows', () {
      final d = MealDraft.fromMeal(mealWith(stored));
      d.items[0].calories = '980';
      d.items[1].name = 'Tortilla chips';
      final items =
          d.toAnalysis(now: DateTime.utc(2026, 7, 24, 13, 30))['food_items']
              as List;
      // Updated on purpose for the usual-foods mark (spec §3.1): the user's
      // new numbers are marked as theirs.
      expect(items[0], {
        'name': 'Burrito bowl',
        'estimated_calories': 980,
        'protein_g': 50,
        'carbs_g': 110,
        'fat_g': 40,
        'user': {
          'set': true,
          'at': '2026-07-24T13:30:00.000Z',
          'n': [980, 50, 110, 40],
          'qty': 1,
        },
      }, reason: 'no longer the published numbers, nor a printed-brand claim');
      expect((items[1] as Map).containsKey('brand'), isFalse);
      expect((items[1] as Map).containsKey('leftover_left_fraction'), isFalse);
      expect(items[1]['user'], {'qty': 1, 'ai_name': 'Chips'},
          reason: 'a rename alone marks no numbers, only the old name');
    });

    test('what was left of a food stays with another portion or name of it, '
        'not with a number of the user\'s', () {
      Map chips(void Function(MealItemDraft row) edit) {
        final d = MealDraft.fromMeal(mealWith({
          ...stored,
          'leftover': {'leftover_photo_md5': 'left', 'item_macros_scaled': true},
        }));
        expect(d.items[0].eaten, isNull, reason: 'nothing of it was left');
        expect(d.items[1].eaten, (share: 0.5, byPhoto: true));
        edit(d.items[1]);
        return (d.toAnalysis()['food_items'] as List)[1] as Map;
      }

      expect(
          chips((row) {
            row.calories = '200';
            row.scaled = (numbers: row.numbers, by: 2);
          })['leftover_left_fraction'],
          0.5);
      expect(chips((row) => row.name = 'Tortilla chips'),
          containsPair('leftover_left_fraction', 0.5));
      expect(
          chips((row) => row.calories = '200')
              .containsKey('leftover_left_fraction'),
          isFalse);
    });

    test('a row typed back to its loaded text counts as untouched; added '
        'rows carry nothing', () {
      final d = MealDraft.fromMeal(mealWith(stored));
      d.items[0].calories = '980';
      d.items[0].calories = '1050';
      d.addItem()
        ..name = 'Salsa'
        ..calories = '25';
      final items =
          d.toAnalysis(now: DateTime.utc(2026, 7, 24, 13, 30))['food_items']
              as List;
      expect(items[0]['published'], isTrue);
      expect((items[0] as Map).containsKey('user'), isFalse);
      // Updated on purpose (usual-foods spec §3.1): an added row's numbers
      // are the user's.
      expect(items[2], {
        'name': 'Salsa',
        'estimated_calories': 25,
        'protein_g': 0,
        'carbs_g': 0,
        'fat_g': 0,
        'user': {
          'set': true,
          'at': '2026-07-24T13:30:00.000Z',
          'n': [25, 0, 0, 0],
          'qty': 1,
        },
      });
    });

    test('a stored draft starts with no compare-and-set basis', () {
      // The editor sets expectedRaw once the stored row confirmed it.
      expect(MealDraft.fromMeal(mealWith(stored)).expectedRaw, isNull);
      expect(MealDraft.blank(DateTime(2026, 7, 24)).expectedRaw, isNull);
    });
  });
  // Usual-foods spec §3.1 (T25): the editor's save is the one writer that
  // knows which numbers are the user's.
  group('usual-foods marks', () {
    final now = DateTime.utc(2026, 11, 6, 13, 40, 12, 345);
    const stamp = '2026-11-06T13:40:12.345Z';
    Map<String, dynamic> aiRow({Object? qty, Object? kcal = 300}) => {
          'name': 'Oatmeal (~250 g)',
          'estimated_calories': kcal,
          'protein_g': 10,
          'carbs_g': 54,
          'fat_g': 6,
          'qty': ?qty,
        };
    Map<String, dynamic> analysisOf(List<Map<String, dynamic>> items) => {
          'is_food': true,
          'meal_description': 'Breakfast',
          'total_calories': 300,
          'food_items': items,
        };
    Map<String, dynamic> saveRow(Map<String, dynamic> row,
        void Function(MealItemDraft it) edit,
        {DateTime? at}) {
      final d = MealDraft.fromMeal(mealWith(analysisOf([row])));
      edit(d.items.single);
      return (d.toAnalysis(now: at ?? now)['food_items'] as List).single
          as Map<String, dynamic>;
    }

    test('changed numbers give set, at, n, and qty from the stored row', () {
      final out = saveRow(aiRow(qty: 2), (it) => it.calories = '350');
      expect(out['user'], {
        'set': true,
        'at': stamp,
        'n': [350, 10, 54, 6],
        'qty': 2,
      });
      expect(out.containsKey('qty'), isFalse,
          reason: 'toMap drops qty; the mark keeps it');
      expect(usualMarkValid(out, now), isTrue);
    });

    test('at is the injected clock, in UTC with milliseconds', () {
      final out = saveRow(aiRow(), (it) => it.fat = '8',
          at: DateTime.utc(2026, 1, 2, 3, 4, 5, 6));
      expect((out['user'] as Map)['at'], '2026-01-02T03:04:05.006Z');
    });

    test('"450" saved as 450 is no change', () {
      final out = saveRow(aiRow(kcal: '450'), (it) {
        it.calories = '451';
        it.calories = '450.0';
      });
      expect(out['estimated_calories'], 450);
      expect(out.containsKey('user'), isFalse,
          reason: 'the same number, so nothing is the user\'s yet');
    });

    test('a name-only edit of an AI row gives ai_name only', () {
      final out = saveRow(aiRow(), (it) => it.name = 'Overnight oats');
      expect(out['name'], 'Overnight oats');
      expect(out['user'], {'qty': 1, 'ai_name': 'Oatmeal (~250 g)'});
    });

    test('a name-only edit of a validly set row keeps set, at and n', () {
      final row = {
        ...aiRow(kcal: 350),
        'user': {
          'set': true,
          'at': '2026-11-01T08:00:00.000Z',
          'n': [350, 10, 54, 6],
          'qty': 1,
        },
      };
      final out = saveRow(row, (it) => it.name = 'Overnight oats');
      expect(out['user'], {
        'set': true,
        'at': '2026-11-01T08:00:00.000Z',
        'n': [350, 10, 54, 6],
        'qty': 1,
        'ai_name': 'Oatmeal (~250 g)',
      });
    });

    test('a touched row whose stored mark is void gets no set', () {
      // The numbers moved under the mark (a lookup or a deduction).
      final row = {
        ...aiRow(kcal: 590),
        'user': {
          'set': true,
          'at': '2026-11-01T08:00:00.000Z',
          'n': [350, 10, 54, 6],
          'qty': 1,
          'ai_name': 'Oatmeal',
        },
      };
      final out = saveRow(row, (it) => it.name = 'Porridge');
      expect(out['user'], {'qty': 1, 'ai_name': 'Oatmeal'},
          reason: 'the stored ai_name wins over the stored name');
    });

    test('an untouched row keeps user byte for byte', () {
      final user = {
        'set': true,
        'at': '2020-01-01T00:00:00Z',
        'n': [1, 2, 3, 4],
        'qty': 1,
        'extra': 'kept',
      };
      final d = MealDraft.fromMeal(mealWith(analysisOf([
        {...aiRow(), 'user': user},
      ])))
        ..description = 'Renamed meal';
      final out =
          (d.toAnalysis(now: now)['food_items'] as List).single as Map;
      expect(out['user'], user);
    });

    test('an added row gives set with qty 1', () {
      // Updated on purpose: this row was a 5 kcal coffee, and a row under
      // the 10 kcal minimum is no longer marked (the test below).
      final d = MealDraft.fromMeal(mealWith(analysisOf([aiRow()])));
      d.addItem()
        ..name = 'Latte'
        ..calories = '190';
      final out = (d.toAnalysis(now: now)['food_items'] as List)[1] as Map;
      expect(out['user'], {
        'set': true,
        'at': stamp,
        'n': [190, 0, 0, 0],
        'qty': 1,
      });
    });

    test('an added row left blank, or under 10 kcal, gets no mark', () {
      final d = MealDraft.fromMeal(mealWith(analysisOf([aiRow()])));
      d.addItem().name = 'Toast';
      d.addItem()
        ..name = 'Black coffee'
        ..calories = '5';
      d.addItem()
        ..name = 'Mints'
        ..calories = '9.9'
        ..carbs = '2';
      final rows = (d.toAnalysis(now: now)['food_items'] as List).skip(1);
      expect([for (final r in rows) (r as Map).containsKey('user')],
          [false, false, false]);
      expect([for (final r in rows) (r as Map)['estimated_calories']],
          [0, 5, 9.9]);
    });

    test('a blank row added to a lunch is never re-logged as 0 kcal', () {
      // Toast and eggs on two mornings (listed in My usual foods).
      Meal breakfast(int id, String date) => Meal(
            id: id,
            date: date,
            time: '08:00 AM',
            timestamp: '${date}T08:00:00.000',
            source: MealSource.appWatch,
            analysis: {
              'is_food': true,
              'meal_description': 'Toast and eggs',
              'total_calories': 320,
              'food_items': [
                {
                  'name': 'Toast',
                  'estimated_calories': 120,
                  'protein_g': 4,
                  'carbs_g': 20,
                  'fat_g': 2,
                },
                {
                  'name': 'Scrambled eggs',
                  'estimated_calories': 200,
                  'protein_g': 12,
                  'carbs_g': 2,
                  'fat_g': 15,
                },
              ],
            },
          );
      // Today's lunch photo: the user adds a "Toast" row by name only.
      final lunch = MealDraft.fromMeal(mealWith(analysisOf([aiRow()]),
          date: '2026-11-07', time: '12:00 PM'))
        ..items.add(MealItemDraft(name: 'Toast'));
      expect(lunch.validate(), isEmpty, reason: 'blank numbers are allowed');
      final saved = Meal(
          id: 12,
          date: '2026-11-07',
          time: '12:00 PM',
          timestamp: '2026-11-07T12:00:00.000',
          source: MealSource.appPhoto,
          corrected: true,
          analysis: lunch.toAnalysis(now: now));
      final at = DateTime(2026, 11, 7, 12, 30);
      final index = buildUsualIndex(
          [breakfast(10, '2026-11-03'), breakfast(11, '2026-11-05'), saved],
          now: at);
      expect(index.records['toast'], isNull);
      final list =
          usualMealList(index, now: at, choices: UsualChoicesView.empty);
      final row = [...list.around, ...list.more]
          .firstWhere((m) => m.title == 'Toast and eggs');
      final relog = usualLogAnalysis(row, index, now: at);
      expect((relog['food_items'] as List).first['estimated_calories'], 120);
      expect(relog['total_calories'], 320);
    });

    group('the first row "Add item" seeds from the totals', () {
      // A photo meal the AI gave totals only (no rows).
      Meal pho() => mealWith({
            'is_food': true,
            'meal_description': 'Beef pho',
            'total_calories': 640,
            'total_protein_g': 30,
            'total_carbs_g': 70,
            'total_fat_g': 25,
          });

      test('on a stored meal it is not yours while it holds the meal\'s '
          'totals', () {
        final d = MealDraft.fromMeal(pho());
        d.addItem().name = 'Pho';
        final saved = d.toAnalysis(now: now);
        final row = (saved['food_items'] as List).single as Map;
        expect(row['estimated_calories'], 640);
        expect(row.containsKey('user'), isFalse,
            reason: 'the AI\'s 640 was seeded, never typed: ${row['user']}');
        final edited = Meal(
            id: 7,
            date: '2026-11-06',
            time: '12:10 PM',
            timestamp: '2026-11-06T12:10:00.000',
            source: MealSource.appPhoto,
            corrected: true,
            analysis: saved);
        expect(
            buildUsualIndex([edited], now: DateTime(2026, 11, 7, 12))
                .records['pho'],
            isNull);
      });

      test('on a stored meal it is yours once one of its numbers differs',
          () {
        final d = MealDraft.fromMeal(pho());
        d.addItem()
          ..name = 'Pho'
          ..fat = '20';
        final row = (d.toAnalysis(now: now)['food_items'] as List).single;
        expect(row['user'], {
          'set': true,
          'at': stamp,
          'n': [640, 30, 70, 20],
          'qty': 1,
        });
        // Totals the user typed before the tap differ from the meal's too.
        final typed = MealDraft.fromMeal(pho())..calories = '700';
        typed.addItem().name = 'Pho';
        final row2 =
            (typed.toAnalysis(now: now)['food_items'] as List).single as Map;
        expect((row2['user'] as Map)['n'], [700, 30, 70, 25]);
      });

      test('on a new hand-typed meal it is yours', () {
        final d = MealDraft.blank(DateTime(2026, 11, 6, 12))
          ..calories = '450'
          ..protein = '20'
          ..carbs = '50'
          ..fat = '18';
        d.addItem().name = 'Toast and eggs';
        final row = (d.toAnalysis(now: now)['food_items'] as List).single;
        expect(row['user'], {
          'set': true,
          'at': stamp,
          'n': [450, 20, 50, 18],
          'qty': 1,
        });
      });
    });

    test('a stored qty-2 row edited twice keeps qty: 2', () {
      final once = saveRow(aiRow(qty: 2), (it) => it.calories = '400');
      final twice = saveRow(once, (it) => it.calories = '420',
          at: DateTime.utc(2026, 11, 7));
      expect(twice['user'], {
        'set': true,
        'at': '2026-11-07T00:00:00.000Z',
        'n': [420, 10, 54, 6],
        'qty': 2,
      });
      expect(usualItemQty(twice), 2);
    });

    test('a qty-only row says its count, a qty-1 row with nothing says '
        'nothing', () {
      // '300.0' touches the row without changing its number.
      final counted = saveRow(aiRow(qty: 3), (it) => it.calories = '300.0');
      expect(counted['user'], {'qty': 3});
      final plain = saveRow(aiRow(qty: 1), (it) => it.calories = '300.0');
      expect(plain.containsKey('user'), isFalse);
    });
  });

  // RC 1.6.0: a meal typed by hand on 1.5.0 has no marks and taught only
  // while never corrected; the editor's save sets corrected, so a save
  // with the numbers as typed made the meal forget them.
  group('a meal typed by hand before 1.6.0', () {
    Meal typed({
      String source = 'app_manual',
      bool corrected = false,
      int id = 7,
      String timestamp = '2026-07-24T08:00:00.000Z',
      List<Map<String, dynamic>>? items,
      Map<String, dynamic>? extra,
    }) =>
        Meal(
          id: id,
          date: '2026-07-24',
          time: '08:00 AM',
          timestamp: timestamp,
          source: source,
          corrected: corrected,
          analysis: {
            'is_food': true,
            'meal_description': 'Breakfast',
            'total_calories': 355,
            'food_items': items ??
                [
                  {
                    'name': 'Oatmeal',
                    'estimated_calories': 350,
                    'protein_g': 12,
                    'carbs_g': 55,
                    'fat_g': 8,
                  },
                  {'name': 'Salt', 'estimated_calories': 5},
                ],
            ...?extra,
          },
        );
    final now = DateTime.utc(2026, 7, 25, 9);

    List<Map<String, dynamic>> save(MealDraft d) => [
          for (final it in d.toAnalysis(now: now)['food_items'] as List)
            (it as Map).cast<String, dynamic>()
        ];

    test('saved unchanged: each row it taught gains the mark at the meal\'s '
        'own moment', () {
      final d = MealDraft.fromMeal(typed())..description = 'Oats';
      final items = save(d);
      expect(items[0]['user'], {
        'set': true,
        'at': '2026-07-24T08:00:00.000Z',
        'n': [350, 12, 55, 8],
        'qty': 1,
      });
      expect(usualMarkValid(items[0], now), isTrue);
      expect(items[1].containsKey('user'), isFalse,
          reason: 'under the usual-foods minimum it taught nothing');
    });

    test('a rename keeps the numbers the user\'s, and the old name', () {
      final d = MealDraft.fromMeal(typed());
      d.items[0].name = 'Porridge';
      final user = save(d)[0]['user'] as Map;
      expect(user['set'], isTrue);
      expect(user['at'], '2026-07-24T08:00:00.000Z');
      expect(user['ai_name'], 'Oatmeal');
    });

    test('a changed number is stamped now, as on any meal', () {
      final d = MealDraft.fromMeal(typed());
      d.items[0].calories = '360';
      expect((save(d)[0]['user'] as Map)['at'], usualStamp(now));
    });

    test('no mark where it taught nothing before', () {
      for (final m in [
        typed(corrected: true), // fixed by chat: re-estimated by a model
        typed(source: 'app_photo'),
        typed(source: 'manual_text'),
        typed(id: 0), // the describe preview's synthetic row
        typed(timestamp: 'not a time'),
        typed(timestamp: '2026-07-27T08:00:00.000Z'), // days ahead
        typed(extra: {'leftover': {}}),
        typed(items: [
          {'name': 'Eggs', 'estimated_calories': 140, 'qty': 2},
          {'name': 'Fries', 'estimated_calories': 320, 'published': true},
        ]),
      ]) {
        final items = save(MealDraft.fromMeal(m));
        for (final it in items) {
          final user = it['user'];
          expect(user is Map && user['set'] == true, isFalse,
              reason: '${m.source} corrected=${m.corrected} id=${m.id} '
                  '${m.timestamp}: ${it['name']}');
        }
      }
    });

    test('a row that already has a mark keeps it byte for byte', () {
      final mark = {
        'set': true,
        'at': '2026-07-24T08:01:00.000Z',
        'n': [350, 12, 55, 8],
        'qty': 1,
      };
      final d = MealDraft.fromMeal(typed(items: [
        {
          'name': 'Oatmeal',
          'estimated_calories': 350,
          'protein_g': 12,
          'carbs_g': 55,
          'fat_g': 8,
          'user': mark,
        },
      ]));
      expect(save(d)[0]['user'], mark);
    });
  });

  // Correct with a note (Edit meal): the answer fills a NEW draft; the
  // rows it set are the AI's until the user changes a number; every other
  // row stays exactly as it was; the save keeps the base and the basis.
  group('a note in Edit meal', () {
    final stored = <String, dynamic>{
      'is_food': true,
      'meal_description': 'Braised pork with rice',
      'total_calories': 700, // the rows sum to 660
      'total_protein_g': 32,
      'total_carbs_g': 70,
      'total_fat_g': 26,
      'capture': {'device': 'phone'},
      'food_items': [
        {
          'name': 'Steamed rice (~200 g)',
          'estimated_calories': 260,
          'protein_g': 5,
          'carbs_g': 57,
          'fat_g': 0.5,
          'brand': '',
        },
        {
          'name': 'Braised pork (~120 g)',
          'estimated_calories': 400,
          'protein_g': 27,
          'carbs_g': 13,
          'fat_g': 25.5,
          'published': true,
        },
      ],
      kUserNotesKey: [
        {'text': 'the pork was lean', 'at': '2026-11-20T12:00:00.000Z'},
      ],
    };
    const halfRice = MealCorrectionProposal(changed: {
      0: MealCorrectionItem(
          name: 'Steamed rice (~100 g)',
          calories: 130,
          protein: 2.5,
          carbs: 28.5,
          fat: 0.3),
    });
    final at = DateTime.utc(2026, 11, 24, 19, 5);

    test('correctionInput reads the form: filled rows only, numbers as '
        'validate reads them, nothing else', () {
      final d = MealDraft.fromMeal(mealWith(stored))
        ..description = '  Pork, rice  '
        ..calories = '';
      d.items.insert(1, MealItemDraft()); // a blank row on screen
      d.items[2].protein = '';
      final input = d.correctionInput(earlierNotes: ['the pork was lean']);
      expect(input.description, 'Pork, rice');
      expect([for (final i in input.items) [i.name, ...i.numbers]], [
        ['Steamed rice (~200 g)', 260, 5, 57, 0.5],
        ['Braised pork (~120 g)', 400, 0, 13, 25.5],
      ]);
      expect(input.totals.numbers, [0, 32, 70, 26]);
      expect(input.earlierNotes, ['the pork was lean']);
    });

    test('correctionInput names each food at the amount that was eaten: the '
        'numbers beside it are for that', () {
      List<String> sent(Map<String, dynamic> analysis,
          [void Function(MealDraft)? edit]) {
        final d = MealDraft.fromMeal(mealWith(analysis));
        edit?.call(d);
        return [for (final i in d.correctionInput().items) i.name];
      }

      Map<String, dynamic> left(Map<String, num> fractions) => applyLeftover(
            stored,
            {
              'leftover_fraction': 0,
              'items': [
                for (final e in fractions.entries)
                  {'name': e.key, 'left_fraction': e.value},
              ],
            },
            leftoverPhotoMd5: 'abc',
            appliedAtIso: '2026-11-24T19:00:00Z',
          )!
              .adjusted;
      const rice = 'Steamed rice (~200 g)', pork = 'Braised pork (~120 g)';
      final quarter = withEatenShare(stored, 0.25, atIso: '2026-11-24T19:00Z');

      expect(sent(stored), [rice, pork]);
      expect(sent(quarter), ['Steamed rice (~50 g)', 'Braised pork (~30 g)']);
      // A photo says it food by food. All of one eaten, or none of it: the
      // name has no other amount to say.
      expect(sent(left({rice: 0.33})), ['Steamed rice (~134 g)', pork]);
      expect(sent(left({rice: 1, pork: 0.95})), [rice, 'Braised pork (~6 g)']);
      // Another amount served, typed into Portion: the same part of it.
      expect(sent(quarter, (d) => d.items[0].name = 'Steamed rice (~300 g)'),
          ['Steamed rice (~75 g)', 'Braised pork (~30 g)']);
      // What an answer wrote is what was eaten already, and stays so.
      final d = MealDraft.fromMeal(mealWith(quarter)).withCorrection(
          const MealCorrectionProposal(changed: {
            0: MealCorrectionItem(
                name: 'Fried rice (~50 g)',
                calories: 90,
                protein: 2,
                carbs: 12,
                fat: 3.5),
          }),
          step: 1);
      expect([for (final i in d.correctionInput().items) i.name],
          ['Fried rice (~50 g)', 'Braised pork (~30 g)']);
      expect(d.items[1].name, pork);
    });

    test('withCorrection: a new draft with the same base, basis, typed '
        'moment, day and time; totals are the rows\' sums', () {
      final d = MealDraft.fromMeal(mealWith(stored))..expectedRaw = 'RAW';
      final after = d.withCorrection(halfRice, step: 1);
      expect(identical(after, d), isFalse);
      expect(identical(after.base, d.base), isTrue);
      expect(after.expectedRaw, 'RAW');
      expect((after.dateIso, after.time), (d.dateIso, d.time));
      expect(after.items.map((i) => i.name),
          ['Steamed rice (~100 g)', 'Braised pork (~120 g)']);
      expect([after.calories, after.protein, after.carbs, after.fat],
          ['530', '29.5', '41.5', '25.8']);
      // The draft it came from is untouched.
      expect(d.items[0].name, 'Steamed rice (~200 g)');
      expect(d.calories, '700');
    });

    test('the AI row carries no mark until a number is the user\'s; the '
        'other row keeps every stored key', () {
      final d =
          MealDraft.fromMeal(mealWith(stored)).withCorrection(halfRice, step: 1);
      var items = d.toAnalysis(now: at)['food_items'] as List;
      expect(items[0], {
        'name': 'Steamed rice (~100 g)',
        'estimated_calories': 130,
        'protein_g': 2.5,
        'carbs_g': 28.5,
        'fat_g': 0.3,
      });
      expect(items[1], (stored['food_items'] as List)[1]);
      d.items[0].calories = '125';
      items = d.toAnalysis(now: at)['food_items'] as List;
      expect((items[0] as Map)['user'], {
        'set': true,
        'at': '2026-11-24T19:05:00.000Z',
        'n': [125, 2.5, 28.5, 0.3],
        'qty': 1,
      });
    });

    test('removed and blank rows go; added foods come last', () {
      final d = MealDraft.fromMeal(mealWith(stored));
      d.items.add(MealItemDraft()); // blank
      final after = d.withCorrection(
          const MealCorrectionProposal(removed: {1}, added: [
            MealCorrectionItem(
                name: 'Fried egg', calories: 90, protein: 6, carbs: 0, fat: 7),
          ]),
          step: 3);
      expect(after.items.map((i) => i.name),
          ['Steamed rice (~200 g)', 'Fried egg']);
      expect(after.calories, '350');
    });

    test('a meal with only totals takes the answer\'s, and Add item then '
        'seeds the AI\'s totals, not the user\'s', () {
      final d = MealDraft.fromMeal(mealWith({
        'is_food': true,
        'meal_description': 'Coffee and a pastry',
        'total_calories': 420,
        'total_protein_g': 8,
        'total_carbs_g': 50,
        'total_fat_g': 20,
      }));
      final after = d.withCorrection(
          const MealCorrectionProposal(
              totals: MealCorrectionTotals(
                  calories: 300, protein: 8, carbs: 35, fat: 14)),
          step: 1);
      expect([after.calories, after.carbs, after.fat], ['300', '35', '14']);
      after.addItem().name = 'Coffee and a pastry';
      final row = (after.toAnalysis(now: at)['food_items'] as List).single;
      expect((row as Map).containsKey('user'), isFalse);
      expect(row['estimated_calories'], 300);
    });

    // An answer gives only the numbers the note changes; the others stay
    // the meal's own. Calories stored with exactly three decimals must come
    // out of it as a number the form takes, or Save names a text nobody
    // typed.
    group('an answer that leaves out calories stored with three decimals',
        () {
      MealDraft corrected(
          Map<String, dynamic> analysis, Map<String, dynamic> answer) {
        final d = MealDraft.fromMeal(mealWith(analysis));
        final reply = parseMealCorrectionReply(answer, d.correctionInput());
        return d.withCorrection((reply as MealCorrected).proposal, step: 1);
      }

      test('can be saved, a food\'s number as it was', () {
        final d = corrected({
          'is_food': true,
          'meal_description': 'Soup',
          'total_calories': 482.125,
          'food_items': [
            {'name': 'Broth', 'estimated_calories': 482.125, 'fat_g': 20},
          ],
        }, {
          'status': 'corrected',
          'changed': [
            {'id': 0, 'fat_g': 12},
          ],
        });
        expect(d.validate(), isEmpty);
        final item =
            (d.toAnalysis(now: at)['food_items'] as List).single as Map;
        expect(item['estimated_calories'], 482.125);
        expect(item['fat_g'], 12);
        expect(item.containsKey('user'), isFalse, reason: 'nothing was typed');
      });

      test('can be saved, the total of a meal without foods as it was', () {
        final d = corrected({
          'is_food': true,
          'meal_description': 'Soup',
          'total_calories': 482.125,
          'total_fat_g': 20,
        }, {
          'status': 'corrected',
          'totals': {'total_fat_g': 12},
        });
        expect(d.validate(), isEmpty);
        final saved = d.toAnalysis(now: at);
        expect(saved['total_calories'], 482.125);
        expect(saved['total_fat_g'], 12);
      });
    });

    test('copy is apart, and a copied untouched row is still untouched', () {
      final d = MealDraft.fromMeal(mealWith(stored))..expectedRaw = 'RAW';
      final c = d.copy();
      c.items[0].calories = '1';
      c.description = 'x';
      expect(d.items[0].calories, '260');
      expect(d.description, 'Braised pork with rice');
      expect(c.expectedRaw, 'RAW');
      final again = d.copy();
      expect(again.items[1].untouched, isTrue);
      expect((again.toAnalysis(now: at)['food_items'] as List)[1],
          (stored['food_items'] as List)[1]);
    });

    test('a legacy leftover row the note left alone is not scaled twice', () {
      final legacy = <String, dynamic>{
        'is_food': true,
        'meal_description': 'Noodles and tea',
        'total_calories': 340,
        'leftover': {'applied_total': 340, 'eaten_fraction': 0.5},
        'food_items': [
          {
            'name': 'Noodles',
            'estimated_calories': 300,
            'protein_g': 20,
            'carbs_g': 80,
            'fat_g': 10,
            'leftover_left_fraction': 0.5,
          },
          {
            'name': 'Tea',
            'estimated_calories': 40,
            'protein_g': 0,
            'carbs_g': 10,
            'fat_g': 0,
          },
        ],
      };
      final d = MealDraft.fromMeal(mealWith(legacy));
      expect(d.items[0].protein, '10', reason: 'the eaten half shown');
      final after = d.withCorrection(
          const MealCorrectionProposal(changed: {
            1: MealCorrectionItem(
                name: 'Milk tea', calories: 120, protein: 3, carbs: 20, fat: 4),
          }),
          step: 1);
      final out = after.toAnalysis(now: at);
      final items = out['food_items'] as List;
      expect(items[0]['protein_g'], 10);
      expect((out['leftover'] as Map)[kLeftoverItemMacrosScaled], isTrue);
      expect(MealDraft.fromMeal(mealWith(out)).items[0].protein, '10',
          reason: 'loaded again, not halved again');
    });

    test('a typed meal\'s kept rows still gain the typed mark', () {
      final typed = Meal(
        id: 9,
        date: '2026-11-20',
        time: '08:00 AM',
        timestamp: '2026-11-20T08:00:00.000Z',
        source: MealSource.appManual,
        analysis: {
          'is_food': true,
          'meal_description': 'Toast and juice',
          'total_calories': 300,
          'food_items': [
            {'name': 'Toast', 'estimated_calories': 180},
            {'name': 'Orange juice', 'estimated_calories': 120},
          ],
        },
      );
      final after = MealDraft.fromMeal(typed).withCorrection(
          const MealCorrectionProposal(changed: {
            1: MealCorrectionItem(
                name: 'Orange juice (small)',
                calories: 80,
                protein: 1,
                carbs: 18,
                fat: 0),
          }),
          step: 1);
      final items = after.toAnalysis(now: at)['food_items'] as List;
      expect((items[0] as Map)['user'], {
        'set': true,
        'at': '2026-11-20T08:00:00.000Z',
        'n': [180, 0, 0, 0],
        'qty': 1,
      });
      expect((items[1] as Map).containsKey('user'), isFalse);
    });

    group('holdsNote', () {
      test('a row it set, until typed back to what it was', () {
        final d = MealDraft.fromMeal(mealWith(stored))
            .withCorrection(halfRice, step: 1);
        bool holds() => d.holdsNote(1);
        expect(holds(), isTrue);
        d.items[0].calories = '125'; // adjusted: still the note's change
        expect(holds(), isTrue);
        d.items[0]
          ..name = ' Steamed rice (~200 g) '
          ..calories = '260.0'
          ..protein = '5'
          ..carbs = '57'
          ..fat = '0.50';
        expect(holds(), isFalse, reason: 'typed back');
        // Typed back means the name and every number.
        d.items[0].name = 'Steamed rice (~100 g)';
        expect(holds(), isTrue, reason: 'the new name stays');
        d.items[0]
          ..name = 'Steamed rice (~200 g)'
          ..calories = '260.5';
        expect(holds(), isTrue, reason: 'half a kcal off is not the same');
      });

      test('an added row, until removed', () {
        final d = MealDraft.fromMeal(mealWith(stored)).withCorrection(
            const MealCorrectionProposal(added: [
              MealCorrectionItem(
                  name: 'Egg', calories: 90, protein: 6, carbs: 0, fat: 7),
            ]),
            step: 2);
        expect(d.holdsNote(2), isTrue);
        d.items.removeLast();
        expect(d.holdsNote(2), isFalse);
      });

      test('a row a later note changed again still holds the earlier one',
          () {
        final d = MealDraft.fromMeal(mealWith(stored))
            .withCorrection(halfRice, step: 1)
            .withCorrection(
                const MealCorrectionProposal(changed: {
                  0: MealCorrectionItem(
                      name: 'Brown rice (~100 g)',
                      calories: 125,
                      protein: 2.6,
                      carbs: 26,
                      fat: 1),
                }),
                step: 2);
        expect(d.holdsNote(1), isTrue);
        expect(d.holdsNote(2), isTrue);
        d.items[0]
          ..name = 'Steamed rice (~100 g)'
          ..calories = '130'
          ..protein = '2.5'
          ..carbs = '28.5'
          ..fat = '0.3';
        expect(d.holdsNote(2), isFalse);
        expect(d.holdsNote(1), isTrue);
      });

      test('a removal, while the food stays gone', () {
        final before = MealDraft.fromMeal(mealWith(stored));
        final d = before.withCorrection(
            const MealCorrectionProposal(removed: {1}), step: 4);
        bool holds() =>
            d.holdsNote(4, removed: const {1}, removedFrom: before);
        expect(holds(), isTrue);
        d.items[0].calories = '250'; // another change: still gone
        expect(holds(), isTrue);
        // Typed back by hand: the same name and numbers.
        d.items.add(MealItemDraft()
          ..name = ' Braised pork (~120 g)'
          ..calories = '400'
          ..protein = '27'
          ..carbs = '13'
          ..fat = '25.50');
        expect(holds(), isFalse);
        d.items.last.calories = '380';
        expect(holds(), isTrue, reason: 'another food than the one removed');
      });

      test('a removal of one of two alike rows, until it is back', () {
        final two = mealWith({
          ...stored,
          'food_items': [
            ...stored['food_items'] as List,
            (stored['food_items'] as List)[1],
          ],
        });
        final before = MealDraft.fromMeal(two);
        final d = before.withCorrection(
            const MealCorrectionProposal(removed: {2}), step: 6);
        bool holds() =>
            d.holdsNote(6, removed: const {2}, removedFrom: before);
        expect(d.items, hasLength(2));
        expect(holds(), isTrue, reason: 'one alike row is left, not two');
        d.items.add(before.items[2].copy());
        expect(holds(), isFalse);
      });

      test('a description and a row-less meal\'s totals', () {
        final d = MealDraft.fromMeal(mealWith(stored));
        expect(
            d.holdsNote(5, descBefore: 'Braised pork with rice'),
            isFalse);
        d.description = 'Braised pork';
        expect(
            d.holdsNote(5, descBefore: 'Braised pork with rice'),
            isTrue);
        expect(
            d.holdsNote(5, totalsBefore: ['700', '32', '70', '26']),
            isFalse);
        expect(
            d.holdsNote(5, totalsBefore: ['650', '32', '70', '26']),
            isTrue);
      });

      // How the form is compared with what it was before the note: the old
      // description typed back with a space around it is the old one, and a
      // total a few hundredths of a gram off is not (bug hunt 2026-12-12,
      // mut-7: neither was pinned).
      test('the old description typed back with spaces; a total 0.04 g off',
          () {
        final d = MealDraft.fromMeal(mealWith({
          'is_food': true,
          'meal_description': 'Coffee and a pastry',
          'total_calories': 420,
          'total_protein_g': 8,
          'total_carbs_g': 50,
          'total_fat_g': 20,
        }));
        d.description = ' Coffee and a pastry ';
        expect(d.holdsNote(5, descBefore: 'Coffee and a pastry'), isFalse);
        const before = ['420', '8', '50', '20'];
        d.protein = '8.04';
        expect(d.holdsNote(5, totalsBefore: before), isTrue);
        d.protein = '8.0';
        expect(d.holdsNote(5, totalsBefore: before), isFalse);
      });
    });

    test('toAnalysis writes the notes only when given them', () {
      final d = MealDraft.fromMeal(mealWith(stored));
      expect(d.toAnalysis(now: at)[kUserNotesKey], stored[kUserNotesKey]);
      final out = d.toAnalysis(now: at, notes: const [
        MealNote('the pork was lean', '2026-11-20T12:00:00.000Z'),
        MealNote('only half the rice', '2026-11-24T19:05:00.000Z'),
      ]);
      expect(out[kUserNotesKey], [
        {'text': 'the pork was lean', 'at': '2026-11-20T12:00:00.000Z'},
        {'text': 'only half the rice', 'at': '2026-11-24T19:05:00.000Z'},
      ]);
      expect(d.toAnalysis(now: at, notes: const []).containsKey(kUserNotesKey),
          isFalse);
    });

    test('a save that changes the notes leaves no copy of them in a '
        "leftover deduction's snapshot (an earlier build kept one there)",
        () {
      final withCopy = {
        ...stored,
        'leftover': {
          'applied_total': 700,
          'original': {...stored, 'total_calories': 1000},
        },
      };
      final d = MealDraft.fromMeal(mealWith(withCopy));
      // No change to the notes: the meal as stored.
      expect(d.toAnalysis(now: at)['leftover'], withCopy['leftover']);
      final out = d.toAnalysis(now: at, notes: const []);
      expect(jsonEncode(out), isNot(contains('the pork was lean')));
      final block = out['leftover'] as Map;
      expect(block['applied_total'], 700);
      expect((block['original'] as Map)['total_calories'], 1000);
      expect(((withCopy['leftover'] as Map)['original'] as Map)[kUserNotesKey],
          stored[kUserNotesKey],
          reason: 'the loaded meal is not edited in place');
    });

    test("an answer's description fills a form Save takes", () {
      final p = parseMealCorrectionReply({
        'status': 'corrected',
        'meal_description': '🍚' * 299,
        'changed': [
          {'id': 0, 'estimated_calories': 130}
        ],
      }, MealDraft.fromMeal(mealWith(stored)).correctionInput());
      final d = MealDraft.fromMeal(mealWith(stored))
          .withCorrection((p as MealCorrected).proposal, step: 1);
      expect(d.validate(), isEmpty);
    });

    test('copy keeps the loaded totals and the typed moment', () {
      // A meal with only totals: Add item on a copy seeds the meal's own
      // totals, which are not the user's.
      final totalsOnly = MealDraft.fromMeal(mealWith({
        'is_food': true,
        'meal_description': 'Coffee and a pastry',
        'total_calories': 420,
        'total_protein_g': 8,
        'total_carbs_g': 50,
        'total_fat_g': 20,
      })).copy();
      totalsOnly.addItem().name = 'Coffee and a pastry';
      final row =
          (totalsOnly.toAnalysis(now: at)['food_items'] as List).single as Map;
      expect(row.containsKey('user'), isFalse);
      // A typed meal's copy still marks its kept rows at the meal's moment.
      final typed = MealDraft.fromMeal(Meal(
        id: 9,
        date: '2026-11-20',
        time: '08:00 AM',
        timestamp: '2026-11-20T08:00:00.000Z',
        source: MealSource.appManual,
        analysis: {
          'is_food': true,
          'meal_description': 'Toast',
          'total_calories': 180,
          'food_items': [
            {'name': 'Toast', 'estimated_calories': 180},
          ],
        },
      )).copy();
      final toast =
          (typed.toAnalysis(now: at)['food_items'] as List).single as Map;
      expect((toast['user'] as Map)['at'], '2026-11-20T08:00:00.000Z');
    });
  });

  // A meal whose totals hold a number none of its foods holds: typed by
  // hand in 1.8.0 (each food's kcal, the meal's protein, carbs and fat), or
  // a provider that gives each food's calories only. A note's answer makes
  // the totals the rows' sums, so such a total is shared between the rows
  // first, as Remove shares it (meal_link_logic.dart shareLacking), and the
  // note goes with the shares: the AI sees foods that add up to the totals.
  // Before, "also had a coke" set the meal's protein and fat to 0, and a
  // slice of toast added to 500 kcal of soup and bread saved 80 kcal (bug
  // hunt 2026-12-12, link-1).
  group('a note over foods that lack a total', () {
    final at = DateTime.utc(2026, 12, 12, 19, 5);
    // Stored with keys of its own and a mark from an earlier save (350 kcal
    // and nothing else then).
    Map<String, dynamic> chicken() => {
          'name': 'Chicken',
          'estimated_calories': 350,
          'brand': "Nando's",
          'qty': 2,
          'user': {
            'set': true,
            'at': '2026-12-01T12:00:00.000Z',
            'n': [350, 0, 0, 0],
            'qty': 2,
          },
        };
    Map<String, dynamic> rice() =>
        {'name': 'Rice', 'estimated_calories': 250, 'note': 'x'};
    // 600 / 40 / 70 / 20 over two foods with their calories only.
    MealDraft plate() => MealDraft.fromMeal(mealWith({
          'is_food': true,
          'meal_description': 'Chicken and rice',
          'total_calories': 600,
          'total_protein_g': 40,
          'total_carbs_g': 70,
          'total_fat_g': 20,
          'food_items': [chicken(), rice()],
        }));
    // Two foods with their names only, under 500 / 20 / 30 / 10.
    MealDraft soupAndBread() => MealDraft.fromMeal(mealWith({
          'is_food': true,
          'meal_description': 'Soup and bread',
          'total_calories': 500,
          'total_protein_g': 20,
          'total_carbs_g': 30,
          'total_fat_g': 10,
          'food_items': [
            {'name': 'Soup'},
            {'name': 'Bread'},
          ],
        }));
    const coke = MealCorrectionProposal(added: [
      MealCorrectionItem(
          name: 'Coke', calories: 140, protein: 0, carbs: 39, fat: 0),
    ]);
    const halfRice = MealCorrectionProposal(changed: {
      1: MealCorrectionItem(
          name: 'Rice (half)',
          calories: 125,
          protein: 8.4,
          carbs: 14.6,
          fat: 4.2),
    });
    List<String> totals(MealDraft d) => [d.calories, d.protein, d.carbs, d.fat];
    List<Object?> savedTotals(Map<String, dynamic> a) => [
          a['total_calories'],
          a['total_protein_g'],
          a['total_carbs_g'],
          a['total_fat_g'],
        ];
    List<List<String>> rows(MealDraft d) => [
          for (final it in d.items)
            [it.name, it.calories, it.protein, it.carbs, it.fat]
        ];
    // The shares Remove writes (meal_editor_link_test): protein, carbs and
    // fat in proportion to the foods' calories, to 0.1 g, adding up.
    const sharedPlate = [
      ['Chicken', '350', '23.3', '40.8', '11.7'],
      ['Rice', '250', '16.7', '29.2', '8.3'],
    ];

    test('the note goes with each food holding its share; the form is not '
        'touched', () {
      final d = plate();
      final input = d.correctionInput();
      expect([for (final i in input.items) [i.name, ...i.numbers]], [
        ['Chicken', 350, 23.3, 40.8, 11.7],
        ['Rice', 250, 16.7, 29.2, 8.3],
      ]);
      expect(input.totals.numbers, [600, 40, 70, 20]);
      expect(rows(d), [
        ['Chicken', '350', '', '', ''],
        ['Rice', '250', '', '', ''],
      ]);
      expect(d.items.map((i) => i.shared), [null, null]);
      expect(totals(d), ['600', '40', '70', '20']);
    });

    test('a food added: the totals the foods lacked stay', () {
      final after = plate().withCorrection(coke, step: 1);
      expect(totals(after), ['740', '40', '109', '20']);
      expect(rows(after), [
        ...sharedPlate,
        ['Coke', '140', '0', '39', '0'],
      ]);
    });

    test('a food removed takes its share with it, as Remove does', () {
      final after = plate()
          .withCorrection(const MealCorrectionProposal(removed: {1}), step: 1);
      expect(totals(after), ['350', '23.3', '40.8', '11.7']);
      expect(rows(after), [sharedPlate.first]);
    });

    test("a food changed is the AI's; the other keeps its share", () {
      final after = plate().withCorrection(halfRice, step: 1);
      expect(totals(after), ['475', '31.7', '55.4', '15.9']);
      expect(rows(after), [
        sharedPlate.first,
        ['Rice (half)', '125', '8.4', '14.6', '4.2'],
      ]);
    });

    test('a number the answer leaves out is the share that was sent', () {
      final d = plate();
      final reply = parseMealCorrectionReply({
        'status': 'corrected',
        'changed': [
          {'id': 1, 'name': 'Rice (half)', 'estimated_calories': 125},
        ],
      }, d.correctionInput());
      final after = d.withCorrection((reply as MealCorrected).proposal, step: 1);
      expect(rows(after).last, ['Rice (half)', '125', '16.7', '29.2', '8.3']);
      expect(totals(after), ['475', '40', '70', '20']);
    });

    test('foods with their names only, a slice of toast added: 580 kcal, '
        'not 80', () {
      final d = soupAndBread();
      expect([for (final i in d.correctionInput().items) i.numbers], [
        [250, 10, 15, 5],
        [250, 10, 15, 5],
      ]);
      final after = d.withCorrection(
          const MealCorrectionProposal(added: [
            MealCorrectionItem(
                name: 'Toast', calories: 80, protein: 3, carbs: 15, fat: 1),
          ]),
          step: 1);
      expect(totals(after), ['580', '23', '45', '11']);
      expect(savedTotals(after.toAnalysis(now: at)), [580, 23, 45, 11]);
    });

    test('Save: a row that only took its share is stored as it was, with the '
        'share: every key, its mark as it was, and no mark for the share', () {
      final after = plate().withCorrection(coke, step: 1);
      expect(after.items.map((i) => i.holdsShareOnly), [true, true, false]);
      final out = after.toAnalysis(now: at);
      expect(savedTotals(out), [740, 40, 109, 20]);
      expect(out['food_items'], [
        {...chicken(), 'protein_g': 23.3, 'carbs_g': 40.8, 'fat_g': 11.7},
        {...rice(), 'protein_g': 16.7, 'carbs_g': 29.2, 'fat_g': 8.3},
        {
          'name': 'Coke',
          'estimated_calories': 140,
          'protein_g': 0,
          'carbs_g': 39,
          'fat_g': 0,
        },
      ]);
    });

    test('a row the note changed remembers what the form showed before it: '
        'typed back to that, the note is no longer held', () {
      final after = plate().withCorrection(halfRice, step: 1);
      expect(after.items[1].noteBefore[1], ('Rice', '250', '', '', ''));
      expect(after.holdsNote(1), isTrue);
      after.items[1]
        ..name = 'Rice'
        ..calories = '250'
        ..protein = ''
        ..carbs = ''
        ..fat = '';
      expect(after.holdsNote(1), isFalse);
    });
  });
}
