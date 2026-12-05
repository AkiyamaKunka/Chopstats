/// RC 1.6.0: the meal editor after a leftover photo.
///
/// applyLeftover (core/leftover_logic.dart) scaled every item's kcal and
/// the meal's four totals, but left the items' protein / carbs / fat as
/// they were. The editor derives all four totals from the item rows the
/// moment any item number changes (_recomputeTotalsFromItems), so fixing
/// one item's kcal on a half-eaten meal wrote the WHOLE plate's macros
/// back: protein, carbs and fat doubled, on the meal and on Today. The
/// same for Add item and for a removed row. Meals 1.5.0 stored that way
/// (rows unscaled, a block without the new stamp) are scaled when the
/// editor loads them.
///
/// Since the numbers move together (owner 2026-12-04), an item's kcal typed
/// here scales that item's protein, carbs and fat with it. What it scales
/// is the eaten part the row shows: the uneaten part is never added back.
library;

import 'dart:convert';

import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../e2e/harness.dart';
import '../support/editor_rows.dart';

/// A photo of fried rice 600 kcal (P20 C80 F20) and orange chicken 400 kcal
/// (P20 C40 F20); the leftover reply [reply] is written the way the manual
/// flow writes it (applyLeftover on the stored meal, compare-and-set). The
/// meal's id.
Future<int> _halvedMeal(Phone phone, WidgetTester tester,
    Map<String, dynamic> reply) async {
  final id = await phone.photo(aiSays([
    foodItem('Fried rice', 600, p: 20, c: 80, f: 20),
    foodItem('Orange chicken', 400, p: 20, c: 40, f: 20),
  ], description: 'Fried rice and orange chicken'));
  await tester.pumpAndSettle();
  final snap = (await phone.dao.mealSnapshot(id))!;
  final result = applyLeftover(snap.meal.analysis, reply,
      leftoverPhotoMd5: 'a' * 32, appliedAtIso: phone.now.toIso8601String())!;
  expect(
      await phone.dao.updateMealAnalysisIfUnchanged(id,
          expectedRaw: snap.rawAnalysis, analysis: result.adjusted),
      isTrue);
  return id;
}

const _half = {'leftover_fraction': 0.5, 'same_meal': true, 'confidence': 0.9};

List<Object?> _macros(Map<String, dynamic> a) =>
    [a['total_protein_g'], a['total_carbs_g'], a['total_fat_g']];

Future<void> _open(WidgetTester tester, Phone phone, int id) async {
  final meal = (await phone.dao.mealSnapshot(id))!.meal;
  await pushFromLog(
      tester, MealEditorScreen(dao: phone.dao, meal: meal, now: phone.clock));
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('saveMealButton')));
  await tester.pumpAndSettle();
  expect(find.byType(MealEditorScreen), findsNothing);
}

String _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

void main() {
  useInProcessSqlite();

  testWidgets('a meal halved by a leftover photo: changing one item\'s kcal '
      'in the editor scales the halved macros, never the whole plate\'s',
      (tester) async {
    final phone = await Phone.boot(DateTime(2026, 11, 10, 12, 0));
    addTearDown(phone.shutDown);
    await pumpApp(tester, phone);
    final id = await _halvedMeal(phone, tester, _half);
    var a = await phone.analysis(id);
    expect(a['total_calories'], 500);
    expect(_macros(a), [20, 60, 20]);

    await _open(tester, phone, id);
    expect(_field(tester, 'itemCal0'), '300');
    // Protein, carbs and fat show in the open row.
    await openItemRow(tester, 0);
    expect(_field(tester, 'itemPro0'), '10',
        reason: 'the row shows the eaten part, as its kcal does');
    // 300 → 310 kcal: the eaten rice's 10 / 40 / 10 g scale by 310 / 300.
    await tester.enterText(find.byKey(const Key('itemCal0')), '310');
    await tester.pumpAndSettle();
    expect(
        [for (final k in ['itemPro0', 'itemCarb0', 'itemFat0']) _field(tester, k)],
        ['10.3', '41.3', '10.3']);
    await _save(tester);

    a = await phone.analysis(id);
    expect(a['total_calories'], 510);
    // With the chicken's eaten 10 / 20 / 10 g. The whole plate's would be
    // 40 / 120 / 40.
    expect(_macros(a), [20.3, 61.3, 20.3],
        reason: 'one kcal fix must not put the uneaten half\'s macros back');
  });

  testWidgets('a total typed on a meal halved by a leftover photo scales '
      'the eaten part of every item', (tester) async {
    final phone = await Phone.boot(DateTime(2026, 11, 10, 12, 0));
    addTearDown(phone.shutDown);
    await pumpApp(tester, phone);
    final id = await _halvedMeal(phone, tester, _half);

    await _open(tester, phone, id);
    expect(_field(tester, 'editorCalories'), '500');
    // 500 → 550 kcal: the rice's eaten 300 kcal and 10 / 40 / 10 g and the
    // chicken's 200 kcal and 10 / 20 / 10 g all scale by 550 / 500.
    await tester.enterText(find.byKey(const Key('editorCalories')), '550');
    await tester.pumpAndSettle();
    await _save(tester);

    final a = await phone.analysis(id);
    expect(a['total_calories'], 550);
    expect(_macros(a), [22, 66, 22],
        reason: 'the eaten half scaled; the whole plate\'s would be 44 / 132 '
            '/ 44');
    expect([
      for (final item in a['food_items'] as List)
        [
          item['estimated_calories'],
          item['protein_g'],
          item['carbs_g'],
          item['fat_g'],
        ],
    ], [
      [330, 11, 44, 11],
      [220, 11, 22, 11],
    ]);
    expect(a['leftover'], isA<Map>(), reason: 'the deduction is still noted');
  });

  testWidgets('Add item alone, or a removed row, keeps the eaten macros',
      (tester) async {
    final phone = await Phone.boot(DateTime(2026, 11, 10, 12, 0));
    addTearDown(phone.shutDown);
    await pumpApp(tester, phone);
    final id = await _halvedMeal(phone, tester, _half);

    await _open(tester, phone, id);
    await tester.tap(find.byKey(const Key('addItemRow')));
    await tester.pumpAndSettle();
    expect([_field(tester, 'editorProtein'), _field(tester, 'editorCarbs')],
        ['20', '60']);
    await _save(tester);
    expect(_macros(await phone.analysis(id)), [20, 60, 20]);

    await _open(tester, phone, id);
    // Remove is in the open row.
    await tapRemoveItem(tester, 1);
    await tester.pumpAndSettle();
    await _save(tester);
    final a = await phone.analysis(id);
    expect(a['total_calories'], 300);
    expect(_macros(a), [10, 40, 10],
        reason: 'the half of the rice that was eaten, nothing more');
  });

  testWidgets('per-item fractions: the totals agree with the rows, so an '
      'edit moves only the item it is in', (tester) async {
    final phone = await Phone.boot(DateTime(2026, 11, 10, 12, 0));
    addTearDown(phone.shutDown);
    await pumpApp(tester, phone);
    // All the rice is left, the chicken is eaten.
    final id = await _halvedMeal(phone, tester, {
      'same_meal': true,
      'confidence': 0.9,
      'items': [
        {'name': 'Fried rice', 'left_fraction': 1.0},
        {'name': 'Orange chicken', 'left_fraction': 0.0},
      ],
    });
    var a = await phone.analysis(id);
    expect(a['total_calories'], 400);
    expect(_macros(a), [20, 40, 20],
        reason: 'the macros of the chicken, not 40% of the plate\'s');

    await _open(tester, phone, id);
    // 400 → 410 kcal: the chicken's 20 / 40 / 20 g scale by 410 / 400. The
    // rice, none of it eaten, stays at nothing.
    await tester.enterText(find.byKey(const Key('itemCal1')), '410');
    await tester.pumpAndSettle();
    expect(_field(tester, 'itemCal0'), '0');
    await _save(tester);
    a = await phone.analysis(id);
    expect(a['total_calories'], 410);
    expect(_macros(a), [20.5, 41, 20.5]);
  });

  testWidgets('a leftover meal 1.5.0 stored (rows kept the whole plate\'s '
      'macros): the editor shows and saves the eaten part, once',
      (tester) async {
    final phone = await Phone.boot(DateTime(2026, 11, 10, 12, 0));
    addTearDown(phone.shutDown);
    await pumpApp(tester, phone);
    final id = await _halvedMeal(phone, tester, _half);
    // Rewrite the meal as 1.5.0 stored it: whole-plate row macros, and a
    // leftover block with no stamp.
    final legacy = await phone.analysis(id);
    final items = [
      for (final (i, it) in (legacy['food_items'] as List).indexed)
        {
          ...(it as Map).cast<String, dynamic>(),
          'protein_g': 20,
          'carbs_g': [80, 40][i],
          'fat_g': 20,
        },
    ];
    legacy['food_items'] = items;
    (legacy['leftover'] as Map).remove(kLeftoverItemMacrosScaled);
    await phone.db.update('meals', {'analysis': jsonEncode(legacy)},
        where: 'id = ?', whereArgs: [id]);

    // A date-only save: the rows are untouched. (Opening a row to read
    // its protein and carbs changes nothing in it.)
    await _open(tester, phone, id);
    await openItemRow(tester, 0);
    expect(_field(tester, 'itemPro0'), '10');
    expect(_field(tester, 'itemCarb0'), '40');
    await _save(tester);
    var a = await phone.analysis(id);
    expect(_macros(a), [20, 60, 20]);
    expect((a['food_items'] as List)[0]['carbs_g'], 40,
        reason: 'the eaten part is stored on the row now');
    expect((a['leftover'] as Map)[kLeftoverItemMacrosScaled], isTrue);

    // Opened again: not halved a second time.
    await _open(tester, phone, id);
    await openItemRow(tester, 0);
    expect(_field(tester, 'itemCarb0'), '40');
    // 300 → 310 kcal scales the eaten 10 / 40 / 10 g the row shows, not
    // the whole plate's 20 / 80 / 20 it was stored with.
    await tester.enterText(find.byKey(const Key('itemCal0')), '310');
    await tester.pumpAndSettle();
    await _save(tester);
    a = await phone.analysis(id);
    expect(a['total_calories'], 510);
    expect(_macros(a), [20.3, 61.3, 20.3]);
    expect(((a['food_items'] as List)[0]['user'] as Map)['n'],
        [310, 10.3, 41.3, 10.3],
        reason: 'the kcal the user typed is theirs, with the protein, carbs '
            'and fat it moved');
    expect(((a['food_items'] as List)[1] as Map).containsKey('user'), isFalse,
        reason: 'an untouched row sets no number of the user\'s');
  });
}
