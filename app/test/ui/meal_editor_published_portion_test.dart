// Edit meal's Portion field on a food that has a restaurant's published
// numbers. They are for the size that was used, "10 pieces", while the food's
// name keeps the amount the AI saw, "(~8 pieces)". 10 typed over the 8 scaled
// the chain's 410 kcal to 513, and that was saved.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/restaurant_assist_logic.dart';
import 'package:calorie_tracker/ui/item_portion.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart';
import 'package:calorie_tracker/ui/meal_link_logic.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/editor_rows.dart';
import 'fakes.dart';

DateTime _clock() => DateTime(2026, 12, 4, 19, 5);

/// A published size: its label, its serving, then kcal, protein, carbs, fat.
typedef _Size = (String, String, int, num, num, num);

const _Size _tenPiece = ('10 piece', '10 pieces', 410, 23, 25, 24);
const _Size _large = ('Large', '1 large (150 g)', 480, 7, 65, 23);
const _Size _grande = ('Grande', '16 fl oz', 130, 9, 13, 4.5);

Map<String, dynamic> _numbers(num kcal, num p, num c, num f) => {
      'estimated_calories': kcal,
      'protein_g': p,
      'carbs_g': c,
      'fat_g': f,
    };

/// A meal of the food [name], which the AI put at 340 kcal, once "Use
/// published numbers" wrote [size], [qty] of it, over that.
Map<String, dynamic> _published(String name, _Size size, {num qty = 1}) {
  final (label, serving, kcal, p, c, f) = size;
  final ai = _numbers(340, 19, 20, 20);
  final a = <String, dynamic>{
    'is_food': true,
    'meal_description': 'Lunch',
    'total_calories': 340,
    'total_protein_g': 19,
    'total_carbs_g': 20,
    'total_fat_g': 20,
    'food_items': [
      {'name': name, ...ai},
    ],
    'assist': {
      'v': kAssistVersion,
      'status': AssistStatus.suggested,
      'trigger': 'photo',
      'chain_key': 'mcdonalds',
      'brand_name': "McDonald's",
      'matches': [
        {
          'item_index': 0,
          'menu_item': name,
          'match_type': 'exact_item',
          'option_label': label,
          'serving': serving,
          'qty': qty,
          'published': {
            'calories': kcal,
            'protein_g': p,
            'carbs_g': c,
            'fat_g': f,
          },
          'before': ai,
        },
      ],
      'source': {'url': 'https://www.mcdonalds.com/us/en-us/x.html'},
      'grounded': true,
      'provider': 'gemini',
      'decided_on': '2026-12-04',
      'reason': AssistReason.sizeAmbiguous,
      'notes': '',
    },
  };
  return acceptAssistSuggestion(a, now: _clock())!;
}

Meal _meal(Map<String, dynamic> analysis) => Meal(
      id: 1,
      date: '2026-12-04',
      time: '12:04 PM',
      timestamp: '2026-12-04T12:04:00.000',
      source: MealSource.appPhoto,
      imageHash: 'h1',
      analysis: analysis,
    );

/// The meal's one food, with [text] typed into its Portion field: its name
/// and kcal. [kcal] was typed into the row before that.
(String, String) _typed(Map<String, dynamic> analysis, String text,
    {String? kcal}) {
  final draft = MealDraft.fromMeal(_meal(analysis));
  final item = draft.items.single;
  final texts = (
    name: item.name,
    calories: kcal ?? item.calories,
    protein: item.protein,
    carbs: item.carbs,
    fat: item.fat,
  );
  final out = PortionEdit.of((
    totals: texts.numbers,
    flags: LinkFlags.linked,
    rows: [
      (item: item, texts: texts, flags: LinkFlags.linked, shared: null),
    ],
  ), 0)
      .typed(text);
  return (out.rows.single.texts.name, out.rows.single.texts.calories);
}

void main() {
  group('an amount typed over a published size\'s numbers', () {
    const nuggets = 'Chicken McNuggets (~8 pieces)';

    test('scales from what they are for, not from what the AI saw', () {
      final a = _published(nuggets, _tenPiece);
      expect(_typed(a, '10'), ('Chicken McNuggets (~10 pieces)', '410'));
      expect(_typed(a, '20'), ('Chicken McNuggets (~20 pieces)', '820'));
      expect(_typed(a, '5'), ('Chicken McNuggets (~5 pieces)', '205'));
      // The amount in the name, typed back: the row as it was.
      expect(_typed(a, '8'), (nuggets, '410'));
    });

    for (final (name, size, typed, kcal) in const <(String, _Size, String, String)>[
      ('French fries (~117 g)', _large, '150', '480'),
      ('French fries (~117 g)', _large, '75', '240'),
      ('Fries (1 medium, ~117 g)', _large, '150', '480'),
      ('Iced latte (~350 mL)', _grande, '473', '130'),
      ('麦乐鸡（约8块）', _tenPiece, '10', '410'),
      ('披萨（2片）', ('Regular', '1 slice (107 g)', 285, 12, 36, 10), '1', '285'),
      // Only the label says how many.
      (nuggets, ('10 pc', '', 410, 23, 25, 24), '10', '410'),
      (nuggets, ('Regular', '10 pieces (162 g)', 410, 23, 25, 24), '10', '410'),
      ('Nuggets (4 pieces)', ('20 piece', '20 pieces', 830, 46, 50, 48), '20', '830'),
      ('Nuggets (~130 g)', ('10 pc', '10 pieces (162 g)', 410, 23, 25, 24),
          '162', '410'),
    ]) {
      test('$name at $typed, with ${size.$1} "${size.$2}"', () {
        expect(_typed(_published(name, size), typed).$2, kcal);
      });
    }

    test('scales from the name where the size says nothing in its unit, or '
        'nothing that can be right', () {
      expect(_typed(_published('French fries (1 carton)', _large), '2').$2,
          '960');
      expect(_typed(_published('French fries (large)', _large), '0.5').$2,
          '240');
      expect(
          _typed(_published(nuggets, ('Box', '1 piece', 410, 23, 25, 24)), '4')
              .$2,
          '205');
      // A serving or a box is no piece.
      for (final name in ['麦乐鸡（1份）', '麦乐鸡（1盒）', 'McNuggets (1 box)']) {
        expect(
            _typed(_published(name, ('4 piece', '4 pieces', 170, 9, 10, 10)),
                    '2')
                .$2,
            '340',
            reason: name);
      }
      // Two of a size: the name may state the amount of one.
      expect(_typed(_published(nuggets, _tenPiece, qty: 2), '4').$2, '410');
    });

    test('scales from the name once the numbers are not the size\'s any more',
        () {
      final a = _published(nuggets, _tenPiece);
      expect(_typed(a, '4', kcal: '500').$2, '250');
      expect(_typed(revertAssist(a)!, '4').$2, '170');
      expect(_typed({...a, 'total_calories': 600}, '4').$2, '205');
    });
  });

  test('a published size is found by its food\'s place among the foods', () {
    final a = _published('Nuggets (~8 pieces)', _tenPiece);
    expect(appliedSizes(a), {
      0: ['10 pieces', '10 piece'],
    });
    final block = a['assist'] as Map;
    final after = {
      ...a,
      'food_items': ['junk', ...a['food_items'] as List],
      'assist': {
        ...block,
        'matches': [
          {...(block['matches'] as List).single as Map, 'item_index': 1},
        ],
      },
    };
    expect(appliedSizes(after).keys, [0]);
    expect(appliedSizes({...a}..remove('assist')), isEmpty);
    expect(appliedSizes(null), isEmpty);
  });

  testWidgets('10 typed over the 8 the AI saw keeps the chain\'s number for 10',
      (tester) async {
    Finder key(String k) => find.byKey(Key(k));
    String text(String k) =>
        tester.widget<TextField>(key(k)).controller!.text;
    final dao = FakeDao()
      ..seed(_meal(_published('Chicken McNuggets (~8 pieces)', _tenPiece)));
    await pumpApp(
        tester,
        MealEditorScreen(
            dao: dao,
            meal: dao.meals.first,
            now: _clock,
            settings: FakeSettings(apiKey: 'k')),
        size: const Size(390, 6000));
    await tester.pumpAndSettle();
    await openAllItemRows(tester);
    expect((text('itemPortion0'), text('itemCal0')), ('8', '410'));
    for (final typed in ['1', '10']) {
      await tester.enterText(key('itemPortion0'), typed);
      await tester.pump();
    }
    expect(text('itemName0'), 'Chicken McNuggets (~10 pieces)');
    expect((text('itemCal0'), text('editorCalories')), ('410', '410'));

    await tester.tap(key('saveMealButton'));
    await tester.pumpAndSettle();
    final saved = dao.meals.single.analysis;
    expect(saved['total_calories'], 410);
    expect(((saved['food_items'] as List).single as Map)['name'],
        'Chicken McNuggets (~10 pieces)');
    // The chain's numbers still stand, and so does the way back.
    expect(revertAssist(saved)!['total_calories'], 340);
  });
}
