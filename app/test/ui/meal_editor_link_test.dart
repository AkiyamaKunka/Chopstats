// Edit meal's linked numbers, on the real editor (owner 2026-12-04):
// typing calories scales protein, carbs and fat; typing one of those moves
// the calories by 4 / 4 / 9 kcal a gram; a total typed over items rewrites
// the items, so a meal's totals are always its items' sums; a number typed
// into a field that was empty is the user's, so a label typed by hand
// keeps every number.
//
// The rules themselves are pinned without widgets in
// meal_link_logic_test.dart. Here: that the form drives them as designed.
// Every keystroke is worked out from what the fields held when the focus
// arrived; only the user's typing links, never a write the editor makes
// itself; and what Save stores.
import 'dart:async';
import 'dart:math' show Random, max;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart' show usualStamp;
import 'package:calorie_tracker/services/usual/usual_foods.dart'
    show UsualChoices, UsualFoods, UsualOffer;
import 'package:calorie_tracker/ui/meal_edit_logic.dart'
    show maxMacroGrams, maxMealCalories, parseNumberField;
import 'package:calorie_tracker/ui/meal_link_logic.dart'
    show GroupTexts, LinkField, RowTexts, RowTextsByField, shareLackingTotals;
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/widgets/discard_guard.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../e2e/harness.dart' as story;
import '../support/app_theme_harness.dart';
import '../support/editor_rows.dart';
import 'fakes.dart';

DateTime _clock() => DateTime(2026, 12, 4, 19, 5);

Map<String, dynamic> _item(String name, num kcal, num p, num c, num f) => {
      'name': name,
      'estimated_calories': kcal,
      'protein_g': p,
      'carbs_g': c,
      'fat_g': f,
    };

const _chicken = 'Grilled chicken (~150 g)';
const _rice = 'Steamed rice (~180 g)';

/// A stored photo meal: [totals] (kcal, protein, carbs, fat) over [items].
Meal _meal(List<num?> totals, [List<Map<String, dynamic>> items = const []]) =>
    Meal(
      id: 1,
      date: '2026-12-04',
      time: '10:04 AM',
      timestamp: '2026-12-04T10:04:00.000',
      source: MealSource.appPhoto,
      imageHash: 'h1',
      analysis: {
        'is_food': true,
        'meal_description': 'Lunch',
        'total_calories': ?totals[0],
        'total_protein_g': ?totals[1],
        'total_carbs_g': ?totals[2],
        'total_fat_g': ?totals[3],
        if (items.isNotEmpty) 'food_items': items,
      },
    );

/// The owner's sample meal: 482 kcal over two foods. [totals]: stored
/// totals that differ from the foods' sums.
Meal _bowl({List<num> totals = const [482, 50, 51, 5]}) => _meal(totals, [
      _item(_chicken, 248, 46, 0, 5),
      _item(_rice, 234, 4, 51, 0),
    ]);

Finder _key(String k) => find.byKey(Key(k));

TextField _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key));

String _text(WidgetTester tester, String key) =>
    _field(tester, key).controller!.text;

/// The four totals as the form shows them: kcal, protein, carbs, fat.
List<String> _totals(WidgetTester tester) => [
      for (final k in [
        'editorCalories',
        'editorProtein',
        'editorCarbs',
        'editorFat',
      ])
        _text(tester, k),
    ];

/// Item row [i]'s four numbers: kcal, protein, carbs, fat. The row is
/// opened to read the three it hides; that changes nothing in it.
Future<List<String>> _row(WidgetTester tester, int i) async {
  await openItemRow(tester, i);
  return [
    for (final k in ['itemCal', 'itemPro', 'itemCarb', 'itemFat'])
      _text(tester, '$k$i'),
  ];
}

/// One edit of the field [key]: the focus arrives, then each of
/// [keystrokes] replaces its text, as typing does.
Future<void> _type(
    WidgetTester tester, String key, List<String> keystrokes) async {
  for (final text in keystrokes) {
    await tester.enterText(_key(key), text);
    await tester.pump();
  }
}

/// The focus leaves the form's fields: the edit under way is over.
Future<void> _leaveField(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
}

bool _hasFocus(WidgetTester tester, String key) =>
    _field(tester, key).focusNode!.hasFocus;

/// Whether Back would ask about unsaved changes.
bool _unsaved(WidgetTester tester) => tester
    .widget<DiscardChangesGuard>(find.byType(DiscardChangesGuard))
    .dirty;

Future<void> _save(WidgetTester tester) async {
  await tester.tap(_key('saveMealButton'));
  await tester.pumpAndSettle();
}

/// The editor on [meal], or on a new meal.
Future<FakeDao> _open(
  WidgetTester tester, {
  Meal? meal,
  Locale locale = const Locale('en'),
  // Tall: every row is built and on screen, clear of the Save button.
  Size size = const Size(390, 2400),
  double scale = 1.0,
  FakeDao? dao,
  Listenable? mealsChanged,
  FakeExecutor? noteCorrector,
}) async {
  final store = dao ?? FakeDao();
  if (meal != null) store.seed(meal);
  await pumpApp(
    tester,
    MealEditorScreen(
      dao: store,
      meal: meal == null ? null : store.byId(meal.id),
      now: _clock,
      mealsChanged: mealsChanged,
      settings: noteCorrector == null ? null : FakeSettings(apiKey: 'k'),
      noteCorrector: noteCorrector,
    ),
    size: size,
    locale: locale,
    scale: scale,
  );
  return store;
}

/// Usual foods whose offer for a meal arrives when the test lets it: the
/// "Your usual numbers" card then appears above the totals while the user
/// is already typing.
class _LateOfferUsual extends UsualFoods {
  _LateOfferUsual(BaseFakeDao dao, UsualChoices choices)
      : super(
          dao: dao,
          choices: choices,
          mealsChanged: ValueNotifier<int>(0),
          onMealsChanged: () {},
          lookupTakesIt: (_) => false,
          clock: _clock,
        );

  final Completer<void> arrives = Completer<void>();

  @override
  Future<UsualOffer?> offerFor(Meal meal) async {
    await arrives.future;
    return super.offerFor(meal);
  }
}

/// The analysis the one save wrote.
Map<String, dynamic> _saved(FakeDao dao) => dao.fieldUpdates.single.$2!;

/// The stored [analysis]'s four totals: kcal, protein, carbs, fat.
List<Object?> _totalsOf(Map<String, dynamic> analysis) => [
      analysis['total_calories'],
      analysis['total_protein_g'],
      analysis['total_carbs_g'],
      analysis['total_fat_g'],
    ];

/// The stored [analysis]'s items: each one's name and four numbers.
List<Object?> _itemsOf(Map<String, dynamic> analysis) => [
      for (final item in analysis['food_items'] as List? ?? const [])
        [
          (item as Map)['name'],
          item['estimated_calories'],
          item['protein_g'],
          item['carbs_g'],
          item['fat_g'],
        ],
    ];

/// Stored with 600 kcal and 40 / 70 / 20 g over two items that have their
/// calories only (hand entry in the App Store version, a provider that
/// gives each item's calories only). [items] in place of those two.
Meal _plate([List<Map<String, dynamic>>? items]) => _meal([
      600,
      40,
      70,
      20
    ], items ?? [
      {'name': 'Chicken', 'estimated_calories': 350},
      {'name': 'Rice', 'estimated_calories': 250},
    ]);

/// Save refused by a description over 300 characters, set as the field's
/// text (typing it would move the focus), then put back. The errors go in
/// above the totals: a total that had the focus is drawn anew without it.
Future<void> _saveRefused(WidgetTester tester, FakeDao dao) async {
  final desc = _field(tester, 'editorDescription').controller!;
  final was = desc.text;
  desc.text = 'x' * 301;
  await tester.pump();
  await _save(tester);
  expect(dao.fieldUpdates, isEmpty);
  expect(dao.saved, isEmpty);
  expect(_key('editorErrors'), findsOneWidget);
  desc.text = was;
  await tester.pump();
}

/// Save was refused, and its errors name [message] once.
void _expectNamed(String message) => expect(
    find.descendant(of: _key('editorErrors'), matching: find.text(message)),
    findsOneWidget);

/// The stored [analysis]'s items' sum of [key], as the editor adds them up:
/// to 0.01, and no more than the form's bound [max].
num _sum(Map<String, dynamic> analysis, String key, num max) {
  num sum = 0;
  for (final item in analysis['food_items'] as List) {
    sum += (item as Map)[key] as num;
  }
  return num.parse(sum.toStringAsFixed(2)).clamp(0, max);
}

/// The stored totals are the stored items' sums (design P1).
void _expectTotalsAreSums(Map<String, dynamic> analysis, {String? reason}) {
  for (final (total, each, max) in [
    ('total_calories', 'estimated_calories', maxMealCalories),
    ('total_protein_g', 'protein_g', maxMacroGrams),
    ('total_carbs_g', 'carbs_g', maxMacroGrams),
    ('total_fat_g', 'fat_g', maxMacroGrams),
  ]) {
    expect(analysis[total], _sum(analysis, each, max),
        reason: '${reason ?? 'stored'}: $total');
  }
}

/// How many item rows the form has.
int _rowCount(WidgetTester tester) {
  var count = 0;
  while (_key('itemToggle$count').evaluate().isNotEmpty) {
    count++;
  }
  return count;
}

/// The form as it stands: with at least one item, and every number of the
/// totals and the items readable, the four totals are the items' sums as
/// the editor adds them up (to 0.01, inside the form's bounds). A row with
/// nothing in it is no item. Says nothing of a form that has no item, or
/// a number Save would refuse.
Future<void> _expectTotalsShowSums(WidgetTester tester, String reason) async {
  final items = <List<String>>[];
  for (var i = 0; i < _rowCount(tester); i++) {
    final numbers = await _row(tester, i);
    final blank = _text(tester, 'itemName$i').trim().isEmpty &&
        numbers.every((n) => n.trim().isEmpty);
    if (!blank) items.add(numbers);
  }
  if (items.isEmpty) return;
  final totals = _totals(tester);
  final sums = <num>[];
  for (var f = 0; f < 4; f++) {
    final max = f == 0 ? maxMealCalories : maxMacroGrams;
    num sum = 0;
    for (final text in [totals[f], for (final item in items) item[f]]) {
      if (!parseNumberField(text, label: '', max: max, calories: f == 0).ok) {
        return;
      }
    }
    for (final item in items) {
      sum += parseNumberField(item[f],
                  label: '', max: max, calories: f == 0)
              .value ??
          0;
    }
    sums.add(num.parse(sum.toStringAsFixed(2)).clamp(0, max));
  }
  expect([
    for (var f = 0; f < 4; f++)
      parseNumberField(totals[f],
                  label: '',
                  max: f == 0 ? maxMealCalories : maxMacroGrams,
                  calories: f == 0)
              .value ??
          0,
  ], sums, reason: '$reason: the totals $totals over the items $items');
}

/// Every text of the form's item rows (each row's name and four numbers),
/// after the four totals when [totals] is set.
Future<List<String>> _formTexts(WidgetTester tester,
        {required bool totals}) async =>
    [
      if (totals) ..._totals(tester),
      for (var i = 0; i < _rowCount(tester); i++) ...[
        _text(tester, 'itemName$i'),
        ...await _row(tester, i),
      ],
    ];

/// The seeds of the random edits ([randomEdits]) that run in this file. They
/// take minutes, so the others run in files of their own, which can run beside
/// this one or on another machine: meal_editor_link_random_2_test.dart and
/// meal_editor_link_random_3_test.dart.
const _seedsHere = [1, 2, 3, 4, 5, 6, 7, 8];

void main() {
  setUpAll(loadIphoneFonts);
  story.useInProcessSqlite();

  group('the totals of a meal with no items (R1)', () {
    testWidgets('"6", "60", "600" typed over 500: protein, carbs and fat '
        'scale once, from what the meal had', (tester) async {
      final dao = await _open(tester, meal: _meal([500, 40, 50, 15.5]));
      await _type(tester, 'editorCalories', ['6']);
      expect(_totals(tester), ['6', '0.5', '0.6', '0.2']);
      await _type(tester, 'editorCalories', ['60']);
      expect(_totals(tester), ['60', '4.8', '6', '1.9']);
      await _type(tester, 'editorCalories', ['600']);
      // Exactly 40, 50 and 15.5 × 600 / 500. Worked out from the keystroke
      // before, the fat would read 19: the 1.9 shown at "60", times ten.
      expect(_totals(tester), ['600', '48', '60', '18.6']);
      expect(find.text('~600 kcal'), findsOneWidget);
      // The field being typed is never rewritten: its caret stays put.
      final typed = _field(tester, 'editorCalories').controller!;
      expect(typed.selection, const TextSelection.collapsed(offset: 3));

      await _save(tester);
      final a = _saved(dao);
      expect([
        a['total_calories'],
        a['total_protein_g'],
        a['total_carbs_g'],
        a['total_fat_g'],
      ], [600, 48, 60, 18.6]);
    });

    testWidgets('each gram of protein or carbs moves the calories by 4, of '
        'fat by 9; the other two never change', (tester) async {
      await _open(tester, meal: _meal([500, 40, 50, 15.5]));
      // "4", then "45": each from the 40 g the edit began with.
      await _type(tester, 'editorProtein', ['4']);
      expect(_totals(tester), ['356', '4', '50', '15.5']);
      await _type(tester, 'editorProtein', ['45']);
      expect(_totals(tester), ['520', '45', '50', '15.5']);
      await _type(tester, 'editorCarbs', ['40']);
      expect(_totals(tester), ['480', '45', '40', '15.5']);
      await _type(tester, 'editorFat', ['16.5']);
      expect(_totals(tester), ['489', '45', '40', '16.5']);
      expect(find.text('~489 kcal'), findsOneWidget);
    });

    testWidgets('the calories keep what the meal had beyond 4 / 4 / 9',
        (tester) async {
      // 50 × 4 + 12 × 4 + 22 × 9 is 446; the meal says 450.
      await _open(tester, meal: _meal([450, 50, 12, 22]));
      await _type(tester, 'editorFat', ['23']);
      expect(_totals(tester), ['459', '50', '12', '23']);
    });

    testWidgets('the old number typed back restores every field exactly, '
        'and the form is unchanged', (tester) async {
      await _open(tester, meal: _meal([500, 12.345, 50, 7.5]));
      expect(_unsaved(tester), isFalse);
      await _type(tester, 'editorCalories', ['501']);
      // 12.345 and 50 × 501 / 500, to 0.1 g; 7.515 is still 7.5.
      expect(_totals(tester), ['501', '12.4', '50.1', '7.5']);
      expect(_unsaved(tester), isTrue);
      await _type(tester, 'editorCalories', ['500']);
      expect(_totals(tester), ['500', '12.345', '50', '7.5']);
      expect(_unsaved(tester), isFalse, reason: 'Back would ask about nothing');
      // A macro too.
      await _type(tester, 'editorProtein', ['20', '12.345']);
      expect(_totals(tester), ['500', '12.345', '50', '7.5']);
      expect(_unsaved(tester), isFalse);
    });

    testWidgets('a blank or unreadable number moves nothing: the others go '
        'back to what they were, and Save names the field', (tester) async {
      final dao = await _open(tester, meal: _meal([500, 40, 50, 15.5]));
      await _type(tester, 'editorCalories', ['600', '']);
      expect(_totals(tester), ['', '40', '50', '15.5']);
      await _type(tester, 'editorCalories', ['600', '6oo']);
      expect(_totals(tester), ['6oo', '40', '50', '15.5']);
      await _type(tester, 'editorFat', ['-3']);
      expect(_totals(tester), ['6oo', '40', '50', '-3']);
      await _save(tester);
      expect(find.textContaining('Calories must be a number'), findsOneWidget);
      expect(find.textContaining('Fat cannot be negative'), findsOneWidget);
      expect(dao.fieldUpdates, isEmpty);
    });

    testWidgets('a linked number never passes the form\'s bounds, so a link '
        'cannot stop a save', (tester) async {
      final dao = await _open(tester, meal: _meal([100, 300, 1500, 0.1]));
      await _type(tester, 'editorCalories', ['20000']);
      expect(_totals(tester), ['20000', '2000', '2000', '20']);
      await _save(tester);
      expect(find.byKey(const Key('editorErrors')), findsNothing);
      expect(_saved(dao)['total_carbs_g'], 2000);
    });

    testWidgets('a macro the form cannot read holds 0 g: stored 500 / 20 / 50 '
        '/ 10, carbs "5..5" read 300 kcal while they stand, Save names them, '
        'and 55 typed then stores 520 (was 720)', (tester) async {
      final dao = await _open(tester, meal: _meal([500, 20, 50, 10]));
      await _type(tester, 'editorCarbs', ['5', '5.', '5..', '5..5']);
      expect(_totals(tester), ['300', '20', '5..5', '10']);
      await _leaveField(tester);
      expect(_totals(tester), ['300', '20', '5..5', '10']);
      await _save(tester);
      _expectNamed('Carbs must be a number.');
      expect(dao.fieldUpdates, isEmpty);
      await _type(tester, 'editorCarbs', ['5', '55']);
      expect(_totals(tester), ['520', '20', '55', '10']);
      await _leaveField(tester);
      await _save(tester);
      expect(_totalsOf(_saved(dao)), [520, 20, 55, 10]);

      // Over the bound: protein "2500" reads 400 kcal, and 25 typed then
      // is the meal as stored, unchanged.
      await tester.pumpWidget(const SizedBox());
      final again = await _open(tester, meal: _meal([500, 25, 50, 10]));
      await _type(tester, 'editorProtein', ['2', '25', '250', '2500']);
      expect(_totals(tester), ['400', '2500', '50', '10']);
      await _leaveField(tester);
      await _save(tester);
      _expectNamed('Protein looks too large (max 2000).');
      expect(again.fieldUpdates, isEmpty);
      await _type(tester, 'editorProtein', ['2', '25']);
      expect(_totals(tester), ['500', '25', '50', '10']);
      await _leaveField(tester);
      expect(_unsaved(tester), isFalse);
      await _save(tester);
      expect(_totalsOf(_saved(again)), [500, 25, 50, 10]);
    });
  });

  group('an item\'s row (R2)', () {
    testWidgets('calories typed in a closed row scale its hidden protein, '
        'carbs and fat, and the totals follow', (tester) async {
      final dao = await _open(tester, meal: _bowl());
      expect(itemRowIsOpen(tester, 0), isFalse);
      // Keystroke by keystroke, each from the 248 kcal the edit began with.
      await _type(tester, 'itemCal0', ['3', '31', '310']);
      expect(itemRowIsOpen(tester, 0), isFalse);
      // 46 and 5 g × 310 / 248; the totals are the two rows' sums.
      expect(_totals(tester), ['544', '61.5', '51', '6.3']);
      expect(await _row(tester, 0), ['310', '57.5', '0', '6.3']);
      expect(await _row(tester, 1), ['234', '4', '51', '0']);

      await _save(tester);
      final a = _saved(dao);
      final items = a['food_items'] as List;
      // The row is the user's now, with all four numbers.
      expect(items[0], {
        ..._item(_chicken, 310, 57.5, 0, 6.3),
        'user': {
          'set': true,
          'at': usualStamp(_clock()),
          'n': [310, 57.5, 0, 6.3],
          'qty': 1,
        },
      });
      // The other row is as stored.
      expect(items[1], _item(_rice, 234, 4, 51, 0));
      _expectTotalsAreSums(a);
    });

    testWidgets('protein, carbs or fat typed in a row moves that row\'s '
        'calories, and the totals follow', (tester) async {
      await _open(tester, meal: _bowl());
      await openItemRow(tester, 1);
      await _type(tester, 'itemCarb1', ['6', '60']);
      expect(await _row(tester, 1), ['270', '4', '60', '0']);
      expect(_totals(tester), ['518', '50', '60', '5']);
      await _type(tester, 'itemFat1', ['2']);
      expect(await _row(tester, 1), ['288', '4', '60', '2']);
      expect(_totals(tester), ['536', '50', '60', '7']);
      await _type(tester, 'itemPro1', ['3']);
      expect(await _row(tester, 1), ['284', '3', '60', '2']);
      // The row above was never touched.
      expect(await _row(tester, 0), ['248', '46', '0', '5']);
    });

    testWidgets('a row typed back to what it was is untouched: every key it '
        'was stored with stays', (tester) async {
      final chicken = {
        ..._item(_chicken, 248, 46, 0, 5),
        'published': true,
        'brand': 'Nando\'s',
        'qty': 2,
        'user': {
          'set': true,
          'at': '2026-12-01T12:00:00.000Z',
          'n': [248, 46, 0, 5],
          'qty': 2,
        },
      };
      final rice = _item(_rice, 234, 4, 51, 0);
      final dao =
          await _open(tester, meal: _meal([482, 50, 51, 5], [chicken, rice]));
      await _type(tester, 'itemCal0', ['300', '248']);
      expect(await _row(tester, 0), ['248', '46', '0', '5']);
      expect(_unsaved(tester), isFalse);
      // The same through a total: every row scaled, then back.
      await _type(tester, 'editorCalories', ['600', '482']);
      expect(_unsaved(tester), isFalse);
      await _save(tester);
      expect(_saved(dao)['food_items'], [chicken, rice]);
    });

    testWidgets('an item macro the form cannot read holds 0 g: Chicken 300 / '
        '25 / 40 / 5, its protein "-25" reads 200 kcal while it stands, Save '
        'names it, and 25 typed then is the item as stored, with no mark',
        (tester) async {
      final chicken = _item('Chicken', 300, 25, 40, 5);
      final dao =
          await _open(tester, meal: _meal([300, 25, 40, 5], [chicken]));
      await openItemRow(tester, 0);
      await _type(tester, 'itemPro0', ['-', '-2', '-25']);
      expect(await _row(tester, 0), ['200', '-25', '40', '5']);
      expect(_totals(tester), ['200', '0', '40', '5']);
      await _leaveField(tester);
      await _save(tester);
      _expectNamed('Item 1 protein cannot be negative.');
      expect(dao.fieldUpdates, isEmpty);
      // Not 400: the 25 g are counted once.
      await _type(tester, 'itemPro0', ['2', '25']);
      expect(await _row(tester, 0), ['300', '25', '40', '5']);
      expect(_totals(tester), ['300', '25', '40', '5']);
      await _leaveField(tester);
      expect(_unsaved(tester), isFalse);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [300, 25, 40, 5]);
      // As stored, every key: no mark of the user's numbers.
      expect(a['food_items'], [chicken]);

      // Rice 300 / 5 / 60 / 1: carbs "6..0" read 60 kcal; 65 typed then is
      // 320, the user's numbers.
      await tester.pumpWidget(const SizedBox());
      final rice = await _open(tester,
          meal: _meal([300, 5, 60, 1], [_item('Rice', 300, 5, 60, 1)]));
      await openItemRow(tester, 0);
      await _type(tester, 'itemCarb0', ['6', '6.', '6..', '6..0']);
      expect(await _row(tester, 0), ['60', '5', '6..0', '1']);
      await _leaveField(tester);
      await _save(tester);
      _expectNamed('Item 1 carbs must be a number.');
      expect(rice.fieldUpdates, isEmpty);
      await _type(tester, 'itemCarb0', ['6', '65']);
      expect(await _row(tester, 0), ['320', '5', '65', '1']);
      await _leaveField(tester);
      await _save(tester);
      final b = _saved(rice);
      expect(_totalsOf(b), [320, 5, 65, 1]);
      expect(_itemsOf(b), [
        ['Rice', 320, 5, 65, 1]
      ]);
      expect(((b['food_items'] as List).single as Map)['user']?['n'],
          [320, 5, 65, 1]);
    });
  });

  group('a total typed over items rewrites the items (R3)', () {
    testWidgets('calories: every item scales, and the items add up to '
        'exactly what was typed', (tester) async {
      final dao = await _open(tester, meal: _bowl());
      await _type(tester, 'editorCalories', ['6']);
      expect(_totals(tester), ['6', '0.6', '0.6', '0.1']);
      expect(await _row(tester, 0), ['3', '0.6', '0', '0.1']);
      expect(await _row(tester, 1), ['3', '0', '0.6', '0']);
      await _type(tester, 'editorCalories', ['60']);
      expect(_totals(tester), ['60', '6.2', '6.3', '0.6']);
      expect(await _row(tester, 0), ['31', '5.7', '0', '0.6']);
      expect(await _row(tester, 1), ['29', '0.5', '6.3', '0']);
      await _type(tester, 'editorCalories', ['600']);
      // 248 and 234 × 600 / 482 are 308.7 and 291.3: whole numbers that
      // add up to 600. The other totals show the items' sums.
      expect(_totals(tester), ['600', '62.3', '63.5', '6.2']);
      expect(await _row(tester, 0), ['309', '57.3', '0', '6.2']);
      expect(await _row(tester, 1), ['291', '5', '63.5', '0']);
      expect(_field(tester, 'editorCalories').controller!.selection,
          const TextSelection.collapsed(offset: 3),
          reason: 'the total being typed is never rewritten');
      expect(find.text('~600 kcal'), findsOneWidget);

      // Save, with the keyboard still up.
      expect(_hasFocus(tester, 'editorCalories'), isTrue);
      await _save(tester);
      final a = _saved(dao);
      expect(a['total_calories'], 600);
      _expectTotalsAreSums(a);
      final items = a['food_items'] as List;
      expect((items[0]['user'] as Map)['n'], [309, 57.3, 0, 6.2]);
      expect((items[1]['user'] as Map)['n'], [291, 5, 63.5, 0]);
    });

    for (final (field, typed, totals, chicken, rice) in [
      // 46 → 55.2 and 4 → 4.8 g; each item's kcal moves by its own change
      // × 4, whole and adding up to 482 + 40.
      (
        'editorProtein',
        '60',
        ['522', '60', '51', '5'],
        ['285', '55.2', '0', '5'],
        ['237', '4.8', '51', '0'],
      ),
      // Only the rice has carbs: 11 g less is 44 kcal less, all its own.
      (
        'editorCarbs',
        '40',
        ['438', '50', '40', '5'],
        ['248', '46', '0', '5'],
        ['190', '4', '40', '0'],
      ),
      // Only the chicken has fat: 5 g more is 45 kcal more.
      (
        'editorFat',
        '10',
        ['527', '50', '51', '10'],
        ['293', '46', '0', '10'],
        ['234', '4', '51', '0'],
      ),
    ]) {
      testWidgets('$field $typed: that number scales in every item, and each '
          'item\'s calories move by its own change', (tester) async {
        final dao = await _open(tester, meal: _bowl());
        await _type(tester, field, [typed]);
        expect(_totals(tester), totals);
        expect(await _row(tester, 0), chicken);
        expect(await _row(tester, 1), rice);
        await _save(tester);
        _expectTotalsAreSums(_saved(dao));
      });
    }

    testWidgets('typed with decimals: the items add up to the rounded '
        'number, and the total shows their sum once the edit is over',
        (tester) async {
      await _open(tester, meal: _bowl());
      await _type(tester, 'editorCalories', ['600.5']);
      // As typed while the field is being edited.
      expect(_totals(tester), ['600.5', '62.3', '63.5', '6.2']);
      expect(await _row(tester, 0), ['309', '57.3', '0', '6.2']);
      expect(await _row(tester, 1), ['292', '5', '63.5', '0']);
      // The focus moves to another total: 309 + 292.
      await tester.showKeyboard(_key('editorProtein'));
      await tester.pump();
      expect(_totals(tester), ['601', '62.3', '63.5', '6.2']);
      // 60.26 g is shared at 0.1 g: 55.5 + 4.8.
      await _type(tester, 'editorProtein', ['60.26']);
      expect(_text(tester, 'editorProtein'), '60.26');
      expect([(await _row(tester, 0))[1], (await _row(tester, 1))[1]],
          ['55.5', '4.8']);
      await _leaveField(tester);
      expect(_text(tester, 'editorProtein'), '60.3');
    });

    testWidgets('stored totals that differ from the items\' sums: they stay '
        'until an edit changes the meal, then every total is a sum',
        (tester) async {
      // The AI said 500 kcal and 52 g protein; its items add up to 482
      // and 50.
      await _open(tester, meal: _bowl(totals: [500, 52, 51, 5]));
      expect(_totals(tester), ['500', '52', '51', '5']);
      // Looked at and left, or typed back: nothing moves.
      await tester.showKeyboard(_key('editorCalories'));
      await _leaveField(tester);
      await _type(tester, 'editorCalories', ['501', '500']);
      await _leaveField(tester);
      expect(_totals(tester), ['500', '52', '51', '5']);
      expect(await _row(tester, 0), ['248', '46', '0', '5']);
      expect(_unsaved(tester), isFalse);

      // A change scales the items from their own sum, and the other
      // totals show the sums: 62.3 g of protein, not 52 × 600 / 500.
      await _type(tester, 'editorCalories', ['600']);
      expect(_totals(tester), ['600', '62.3', '63.5', '6.2']);
      expect(await _row(tester, 0), ['309', '57.3', '0', '6.2']);
      await _leaveField(tester);
      expect(_totals(tester), ['600', '62.3', '63.5', '6.2']);
    });

    testWidgets('a total typed that the items already add up to, as nearly '
        'as whole kcal can: no item changes, and the total shows their sum '
        'once the edit is over', (tester) async {
      final dao = await _open(tester, meal: _bowl());
      // 482.3 kcal over items that add up to 482.
      await _type(tester, 'editorCalories', ['482.3']);
      expect(_totals(tester), ['482.3', '50', '51', '5']);
      expect(await _row(tester, 0), ['248', '46', '0', '5']);
      expect(await _row(tester, 1), ['234', '4', '51', '0']);
      await _leaveField(tester);
      expect(_totals(tester), ['482', '50', '51', '5']);
      expect(_unsaved(tester), isFalse, reason: 'the meal is as it was');

      // The same with the keyboard still up at Save: 482 is stored, not a
      // total of 482.3 over items that say 482.
      await _type(tester, 'editorCalories', ['482.3']);
      await _save(tester);
      final a = _saved(dao);
      expect(a['total_calories'], 482);
      _expectTotalsAreSums(a);
    });

    testWidgets('a total left blank over items reads what it read before, '
        'once the edit is over: Save cannot store 0 for a meal with items',
        (tester) async {
      final dao = await _open(tester, meal: _bowl());
      await _type(tester, 'editorCalories', ['600', '']);
      // Blank while it is being edited; the items are back as they were.
      expect(_totals(tester), ['', '50', '51', '5']);
      expect(await _row(tester, 0), ['248', '46', '0', '5']);
      expect(await _row(tester, 1), ['234', '4', '51', '0']);
      await _leaveField(tester);
      expect(_totals(tester), ['482', '50', '51', '5']);
      expect(_unsaved(tester), isFalse);

      // Left blank and saved with the keyboard still up: the same.
      await _type(tester, 'editorProtein', ['']);
      expect(_hasFocus(tester, 'editorProtein'), isTrue);
      await _save(tester);
      final a = _saved(dao);
      expect(a['total_protein_g'], 50);
      _expectTotalsAreSums(a);
    });

    testWidgets('a total that is not a number changes no item and keeps its '
        'text, and Save names it', (tester) async {
      final dao = await _open(tester, meal: _bowl());
      await _type(tester, 'editorCalories', ['600', '6oo']);
      expect(_totals(tester), ['6oo', '50', '51', '5']);
      expect(await _row(tester, 0), ['248', '46', '0', '5']);
      await _leaveField(tester);
      expect(_text(tester, 'editorCalories'), '6oo');
      await _save(tester);
      expect(
          find.descendant(
              of: _key('editorErrors'),
              matching: find.text('Calories must be a number.')),
          findsOneWidget);
      expect(dao.fieldUpdates, isEmpty);
    });

    // Where a point groups thousands, 1.200 is 1,200. Read as 1.2 kcal it
    // takes this lunch to 1 kcal with 0.1 g of protein, and Save stores it.
    for (final typed in const ['1,200', '1.200']) {
      testWidgets('$typed typed as calories is refused: as the total it '
          "moves nothing else, as an item's only the total; Save stores "
          'nothing, and 1200 scales what was there', (tester) async {
        final keystrokes = [
          for (var i = 1; i <= typed.length; i++) typed.substring(0, i)
        ];
        final dao = await _open(tester,
            meal: _meal([800, 40, 90, 30], [
              _item('Chicken', 400, 35, 0, 20),
              _item('Rice', 400, 5, 90, 10),
            ]));
        await _type(tester, 'editorCalories', keystrokes);
        await _save(tester);
        _expectNamed('Calories must be a number.');
        expect(dao.fieldUpdates, isEmpty);
        expect(_totals(tester), [typed, '40', '90', '30']);
        expect(await _row(tester, 0), ['400', '35', '0', '20']);
        expect(await _row(tester, 1), ['400', '5', '90', '10']);

        // An item's calories too: the total leaves the item out until they
        // are a number again.
        await _type(tester, 'editorCalories', ['800']);
        await _type(tester, 'itemCal0', keystrokes);
        await _save(tester);
        _expectNamed('Item 1 calories must be a number.');
        expect(dao.fieldUpdates, isEmpty);
        expect(await _row(tester, 0), [typed, '35', '0', '20']);
        expect(_totals(tester), ['400', '40', '90', '30']);
        await _type(tester, 'itemCal0', ['1200']);
        expect(await _row(tester, 0), ['1200', '105', '0', '60']);
        expect(_totals(tester), ['1600', '110', '90', '70']);

        await _type(tester, 'itemCal0', ['400']);
        await _type(tester, 'editorCalories', ['1200']);
        await _save(tester);
        expect(_totalsOf(_saved(dao)), [1200, 60, 135, 45]);
      });
    }

    testWidgets('a total macro the form cannot read changes no item; the '
        'number typed into it next scales the items from their own sum, not '
        'from its text', (tester) async {
      final dao = await _open(tester, meal: _bowl());
      await _type(tester, 'editorProtein', ['5', '5o', '5o0']);
      expect(_totals(tester), ['482', '5o0', '51', '5']);
      expect(await _row(tester, 0), ['248', '46', '0', '5']);
      expect(await _row(tester, 1), ['234', '4', '51', '0']);
      await _leaveField(tester);
      expect(_totals(tester), ['482', '5o0', '51', '5']);
      await _type(tester, 'editorProtein', ['1', '10', '100']);
      // Twice the items' 50 g: 92 and 8 g, so 184 and 16 kcal more.
      expect(await _row(tester, 0), ['432', '92', '0', '5']);
      expect(await _row(tester, 1), ['250', '8', '51', '0']);
      expect(_totals(tester), ['682', '100', '51', '5']);
      await _leaveField(tester);
      await _save(tester);
      expect(_totalsOf(_saved(dao)), [682, 100, 51, 5]);
    });

    testWidgets('an item macro the form cannot read, then a total typed over '
        'it: its kcal let the old grams go with the typo, and the share moves '
        'them from there, as with 0 typed. Stored 400 / 10 / 40 / 3, A\'s '
        'fat "3..", 8 g of fat typed: 445 (was 472)', (tester) async {
      final seen = <String, Object?>{};
      for (final (way, keystrokes) in [
        ('3..', ['3', '3.', '3..']),
        ('0', ['0']),
      ]) {
        await tester.pumpWidget(const SizedBox());
        final dao = await _open(tester,
            meal: _meal([400, 10, 40, 3], [
              _item('A', 100, 0, 0, 3),
              _item('B', 300, 10, 40, 0),
            ]));
        await openItemRow(tester, 0);
        await _type(tester, 'itemFat0', keystrokes);
        // 3 g of fat less is 27 kcal less.
        expect(await _row(tester, 0), ['73', '0', '0', way], reason: way);
        expect(_totals(tester), ['373', '10', '40', '0'], reason: way);
        await _leaveField(tester);
        await _type(tester, 'editorFat', ['8']);
        // 8 g in proportion to the kcal, 73 : 300.
        expect(await _row(tester, 0), ['87', '0', '0', '1.6'], reason: way);
        expect(await _row(tester, 1), ['358', '10', '40', '6.4'], reason: way);
        expect(_totals(tester), ['445', '10', '40', '8'], reason: way);
        await _leaveField(tester);
        expect(_totals(tester), ['445', '10', '40', '8'], reason: way);
        await _save(tester);
        final a = _saved(dao);
        expect(_totalsOf(a), [445, 10, 40, 8], reason: way);
        expect(_itemsOf(a), [
          ['A', 87, 0, 0, 1.6],
          ['B', 358, 10, 40, 6.4],
        ], reason: way);
        _expectTotalsAreSums(a, reason: way);
        for (final item in a['food_items'] as List) {
          final row = item as Map;
          expect(row['user']?['n'], [
            row['estimated_calories'],
            row['protein_g'],
            row['carbs_g'],
            row['fat_g'],
          ], reason: '$way: ${row['name']} is the user\'s');
        }
        seen[way] = a['food_items'];
      }
      expect(seen['3..'], seen['0']);
    });

    testWidgets('an item macro the form cannot read under kcal typed by hand: '
        'the typo moved nothing, so they may still hold its old grams. A '
        'total typed then gives it no share: Save names it, and the other '
        'item takes the total', (tester) async {
      final dao = await _open(tester,
          meal: _meal([300, 10, 40, 0], [
            {'name': 'A'},
            _item('B', 300, 10, 40, 0),
          ]));
      await openItemRow(tester, 0);
      // A's kcal typed by hand into its empty field: the user's, and a
      // macro typed afterwards moves none of them.
      await _type(tester, 'itemCal0', ['100']);
      await _type(tester, 'itemFat0', ['3']);
      expect(await _row(tester, 0), ['100', '', '', '3']);
      await _leaveField(tester);
      await _type(tester, 'itemFat0', ['3', '3.', '3..']);
      expect(await _row(tester, 0), ['100', '', '', '3..']);
      await _leaveField(tester);
      await _type(tester, 'editorFat', ['8']);
      // Not A 118 kcal over 2 g and B 354 over 6 g.
      expect(await _row(tester, 0), ['100', '', '', '3..']);
      expect(await _row(tester, 1), ['372', '10', '40', '8']);
      expect(_totals(tester), ['472', '10', '40', '8']);
      await _leaveField(tester);
      expect(_totals(tester), ['472', '10', '40', '8']);
      await _save(tester);
      _expectNamed('Item 1 fat must be a number.');
      expect(dao.fieldUpdates, isEmpty);
      // Put right, the fat is A's own again, and its kcal stay as typed.
      await _type(tester, 'itemFat0', ['3']);
      expect(await _row(tester, 0), ['100', '', '', '3']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_itemsOf(a), [
        ['A', 100, 0, 0, 3],
        ['B', 372, 10, 40, 8],
      ]);
      expect(_totalsOf(a), [472, 10, 40, 11]);
    });

    testWidgets('an item macro typed by hand into its empty field under '
        'calories that came with the meal, left as a typo: a breakdown typed '
        'over calories never moves them, nor did the typo, so they may still '
        'hold its grams. A total typed then gives it no share: Save names it, '
        'and the other item takes the total', (tester) async {
      for (final (way, edits) in [
        (
          'in one edit',
          [
            ['3', '3.', '3..'],
          ]
        ),
        (
          '3 left, then "3.." in a later edit',
          [
            ['3'],
            ['3.', '3..'],
          ]
        ),
      ]) {
        await tester.pumpWidget(const SizedBox());
        final dao = await _open(tester,
            meal: _meal([400, 10, 40, 0], [
              {'name': 'A', 'estimated_calories': 100},
              _item('B', 300, 10, 40, 0),
            ]));
        await openItemRow(tester, 0);
        for (final keystrokes in edits) {
          await _type(tester, 'itemFat0', keystrokes);
          await _leaveField(tester);
        }
        // The typo moved nothing: A's calories stay 100.
        expect(await _row(tester, 0), ['100', '', '', '3..'], reason: way);
        expect(_totals(tester), ['400', '10', '40', '0'], reason: way);
        await _type(tester, 'editorFat', ['8']);
        // Not A 118 kcal over 2 g and B 354 over 6 g.
        expect(await _row(tester, 0), ['100', '', '', '3..'], reason: way);
        expect(await _row(tester, 1), ['372', '10', '40', '8'], reason: way);
        expect(_totals(tester), ['472', '10', '40', '8'], reason: way);
        await _leaveField(tester);
        expect(_totals(tester), ['472', '10', '40', '8'], reason: way);
        await _save(tester);
        _expectNamed('Item 1 fat must be a number.');
        expect(dao.fieldUpdates, isEmpty, reason: way);
        // Put right, the fat is A's own again, and its calories stay.
        await _type(tester, 'itemFat0', ['3']);
        expect(await _row(tester, 0), ['100', '', '', '3'], reason: way);
        await _leaveField(tester);
        await _save(tester);
        final a = _saved(dao);
        expect(
            _itemsOf(a),
            [
              ['A', 100, 0, 0, 3],
              ['B', 372, 10, 40, 8],
            ],
            reason: way);
        expect(_totalsOf(a), [472, 10, 40, 11], reason: way);
      }
    });

    testWidgets('edit after edit, through the totals and the rows: the '
        'totals are the items\' sums at every step', (tester) async {
      final dao = await _open(tester, meal: _bowl());
      await _type(tester, 'editorCalories', ['6', '60', '600']);
      // 62.3 → 70 g: 64.4 and 5.6; the kcal 337.4 and 293.4, whole and
      // adding up to 600 + 7.7 × 4.
      await _type(tester, 'editorProtein', ['7', '70']);
      expect(_totals(tester), ['631', '70', '63.5', '6.2']);
      expect(await _row(tester, 0), ['338', '64.4', '0', '6.2']);
      expect(await _row(tester, 1), ['293', '5.6', '63.5', '0']);
      // A row: 2 g of fat is 18 kcal.
      await _type(tester, 'itemFat1', ['2']);
      expect(await _row(tester, 1), ['311', '5.6', '63.5', '2']);
      expect(_totals(tester), ['649', '70', '63.5', '8.2']);
      await _type(tester, 'itemCal1', ['622']);
      expect(await _row(tester, 1), ['622', '11.2', '127', '4']);
      expect(_totals(tester), ['960', '75.6', '127', '10.2']);
      await _save(tester);
      final a = _saved(dao);
      expect(a['total_calories'], 960);
      _expectTotalsAreSums(a);
    });

    // Stored with totals over items that hold none of a number (hand entry
    // in the App Store version, a provider that gives each item's calories
    // only): the first total edit shares that total between the items, so
    // the totals, their sums from then on, keep it.
    testWidgets('a meal stored with totals over an item of zeros: calories '
        'typed scale every total, and Save stores items that add up to '
        'them', (tester) async {
      final dao = await _open(tester,
          meal: _meal([320, 10, 60, 3], [_item('Protein bar', 0, 0, 0, 0)]));
      expect(_totals(tester), ['320', '10', '60', '3']);
      // The stored number typed back: everything as it was.
      await _type(tester, 'editorCalories', ['33', '320']);
      expect(_totals(tester), ['320', '10', '60', '3']);
      expect(await _row(tester, 0), ['0', '0', '0', '0']);
      expect(_unsaved(tester), isFalse);

      await _type(tester, 'editorCalories', ['33', '330']);
      // 10, 60 and 3 g × 330 / 320, in the item and in the totals.
      expect(_totals(tester), ['330', '10.3', '61.9', '3.1']);
      expect(await _row(tester, 0), ['330', '10.3', '61.9', '3.1']);
      await _leaveField(tester);
      expect(_totals(tester), ['330', '10.3', '61.9', '3.1']);
      await _save(tester);
      final a = _saved(dao);
      expect([
        a['total_calories'],
        a['total_protein_g'],
        a['total_carbs_g'],
        a['total_fat_g'],
      ], [330, 10.3, 61.9, 3.1]);
      final item = (a['food_items'] as List).single as Map;
      expect([
        item['estimated_calories'],
        item['protein_g'],
        item['carbs_g'],
        item['fat_g'],
      ], [330, 10.3, 61.9, 3.1]);
      _expectTotalsAreSums(a);
    });

    testWidgets('items with calories but no breakdown: the breakdown the '
        'totals hold is shared in proportion to the calories, and scales '
        'with them; nothing is lost', (tester) async {
      final plate = _meal([600, 40, 70, 20], [
        {'name': 'Chicken', 'estimated_calories': 350},
        {'name': 'Rice', 'estimated_calories': 250},
      ]);
      final dao = await _open(tester, meal: plate);
      expect(await _row(tester, 0), ['350', '', '', '']);
      await _type(tester, 'editorCalories', ['6', '66', '660']);
      // 44 g of protein over 385 and 275 kcal: 25.7 and 18.3 g.
      expect(await _row(tester, 0), ['385', '25.7', '44.9', '12.8']);
      expect(await _row(tester, 1), ['275', '18.3', '32.1', '9.2']);
      expect(_totals(tester), ['660', '44', '77', '22']);
      await _save(tester);
      final a = _saved(dao);
      expect([
        a['total_calories'],
        a['total_protein_g'],
        a['total_carbs_g'],
        a['total_fat_g'],
      ], [660, 44, 77, 22]);
      expect([
        for (final item in a['food_items'] as List)
          [
            item['estimated_calories'],
            item['protein_g'],
            item['carbs_g'],
            item['fat_g'],
          ],
      ], [
        [385, 25.7, 44.9, 12.8],
        [275, 18.3, 32.1, 9.2],
      ]);
      _expectTotalsAreSums(a);

      // A macro typed instead: the kcal move by the change from the
      // shares (4 g more is 16 kcal), and the other macros are kept.
      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: plate);
      await _type(tester, 'editorProtein', ['44']);
      expect(await _row(tester, 0), ['359', '25.7', '40.8', '11.7']);
      expect(await _row(tester, 1), ['257', '18.3', '29.2', '8.3']);
      expect(_totals(tester), ['616', '44', '70', '20']);
    });

    testWidgets('such a meal only opened and saved, or a total looked at and '
        'left, stays as stored', (tester) async {
      final dao = await _open(tester,
          meal: _meal([600, 40, 70, 20], [
            {'name': 'Chicken', 'estimated_calories': 350},
            {'name': 'Rice', 'estimated_calories': 250},
          ]));
      await tester.showKeyboard(_key('editorProtein'));
      await tester.pump();
      await _leaveField(tester);
      expect(_totals(tester), ['600', '40', '70', '20']);
      expect(await _row(tester, 0), ['350', '', '', '']);
      expect(_unsaved(tester), isFalse);
      await _save(tester);
      final a = _saved(dao);
      expect([
        a['total_calories'],
        a['total_protein_g'],
        a['total_carbs_g'],
        a['total_fat_g'],
      ], [600, 40, 70, 20]);
      expect([
        for (final item in a['food_items'] as List) item['estimated_calories']
      ], [350, 250]);
    });

    testWidgets('a total rescales numbers typed by hand into the rows: it '
        'is about the whole meal', (tester) async {
      await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName0'), 'Rice');
      await _type(tester, 'itemCal0', ['200']);
      await _type(tester, 'itemCarb0', ['44']);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName1'), 'Egg');
      await _type(tester, 'itemCal1', ['80']);
      await _type(tester, 'itemPro1', ['7']);
      // Typed by hand into empty fields, every number stayed.
      expect(await _row(tester, 0), ['200', '', '44', '']);
      expect(await _row(tester, 1), ['80', '7', '', '']);
      expect(_totals(tester), ['280', '7', '44', '0']);

      await _type(tester, 'editorCalories', ['560']);
      expect(await _row(tester, 0), ['400', '', '88', '']);
      expect(await _row(tester, 1), ['160', '14', '', '']);
      expect(_totals(tester), ['560', '14', '88', '0']);
    });
  });

  // The totals follow the items' sums after any item edit and Remove, so a
  // total the items lack is shared between them first, as a total edit
  // does (design P1). Before, the first of these set the meal's protein,
  // carbs and fat to 0. Add item adds a blank row, which is no item: it
  // changes nothing.
  group('a meal whose items lack a total keeps it through an item edit, Add '
      'item and Remove (P1)', () {
    testWidgets('an item\'s calories typed: every item takes its share, the '
        'item scales from its share, and Save stores no 0', (tester) async {
      final dao = await _open(tester, meal: _plate());
      await _type(tester, 'itemCal1', ['3', '30', '300']);
      // 40 g of protein over 350 and 250 kcal: 23.3 and 16.7 g; the rice's
      // share then × 300 / 250.
      expect(await _row(tester, 0), ['350', '23.3', '40.8', '11.7']);
      expect(await _row(tester, 1), ['300', '20', '35', '10']);
      expect(_totals(tester), ['650', '43.3', '75.8', '21.7']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [650, 43.3, 75.8, 21.7]);
      expect(_itemsOf(a), [
        ['Chicken', 350, 23.3, 40.8, 11.7],
        ['Rice', 300, 20, 35, 10],
      ]);
      _expectTotalsAreSums(a);
    });

    testWidgets('the item\'s old calories typed back: every item and total as '
        'stored, the form unchanged, and every key the items were stored '
        'with kept', (tester) async {
      final chicken = {
        'name': 'Chicken',
        'estimated_calories': 350,
        'brand': 'Nando\'s',
        'qty': 2,
        'user': {
          'set': true,
          'at': '2026-12-01T12:00:00.000Z',
          'n': [350, 0, 0, 0],
          'qty': 2,
        },
      };
      final rice = {'name': 'Rice', 'estimated_calories': 250, 'note': 'x'};
      final dao = await _open(tester, meal: _plate([chicken, rice]));
      await _type(tester, 'itemCal1', ['3', '300']);
      expect(await _row(tester, 0), ['350', '23.3', '40.8', '11.7']);
      expect(_unsaved(tester), isTrue);
      await _type(tester, 'itemCal1', ['250']);
      expect(await _row(tester, 0), ['350', '', '', '']);
      expect(await _row(tester, 1), ['250', '', '', '']);
      expect(_totals(tester), ['600', '40', '70', '20']);
      expect(_unsaved(tester), isFalse);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [600, 40, 70, 20]);
      // Untouched: as stored, with the macros the save writes as 0.
      const zeros = {'protein_g': 0, 'carbs_g': 0, 'fat_g': 0};
      expect(a['food_items'], [
        {...chicken, ...zeros},
        {...rice, ...zeros},
      ]);
    });

    testWidgets('a macro typed into an item field that showed nothing is the '
        'user\'s, as in hand entry: the item\'s calories stay, and its other '
        'fields hold their shares', (tester) async {
      final dao = await _open(tester, meal: _plate());
      await openItemRow(tester, 0);
      await _type(tester, 'itemPro0', ['3', '30']);
      expect(await _row(tester, 0), ['350', '30', '40.8', '11.7']);
      expect(await _row(tester, 1), ['250', '16.7', '29.2', '8.3']);
      expect(_totals(tester), ['600', '46.7', '70', '20']);
      await _leaveField(tester);
      await _save(tester);
      _expectTotalsAreSums(_saved(dao));
    });

    testWidgets('calories the items lack: an item\'s macro typed moves its '
        'share of them by 4 / 4 / 9', (tester) async {
      final dao = await _open(tester,
          meal: _meal([482, 50, 51, 5], [
            {'name': _chicken, 'protein_g': 46, 'carbs_g': 0, 'fat_g': 5},
            {'name': _rice, 'protein_g': 4, 'carbs_g': 51, 'fat_g': 0},
          ]));
      await openItemRow(tester, 0);
      // The chicken's breakdown is worth 229 kcal, the rice's 220: 246
      // and 236 of the 482. Then 4 g more protein, 16 kcal more.
      await _type(tester, 'itemPro0', ['50']);
      expect(await _row(tester, 0), ['262', '50', '0', '5']);
      expect(await _row(tester, 1), ['236', '4', '51', '0']);
      expect(_totals(tester), ['498', '54', '51', '5']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [498, 54, 51, 5]);
      _expectTotalsAreSums(a);
    });

    testWidgets('Add item changes nothing: the new row is blank, no item, so '
        'nothing is shared, the form is as loaded, and Save stores the meal '
        'as stored', (tester) async {
      final dao = await _open(tester, meal: _plate());
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_totals(tester), ['600', '40', '70', '20']);
      expect(await _row(tester, 0), ['350', '', '', '']);
      expect(await _row(tester, 1), ['250', '', '', '']);
      expect(await _row(tester, 2), ['', '', '', '']);
      expect(_unsaved(tester), isFalse);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [600, 40, 70, 20]);
      expect(_itemsOf(a), [
        ['Chicken', 350, 0, 0, 0],
        ['Rice', 250, 0, 0, 0],
      ]);
    });

    testWidgets('Remove keeps the share of the items left; the last one '
        'removed leaves the totals to be typed by hand', (tester) async {
      final dao = await _open(tester, meal: _plate());
      await tapRemoveItem(tester, 1);
      await tester.pump();
      expect(_totals(tester), ['350', '23.3', '40.8', '11.7']);
      expect(await _row(tester, 0), ['350', '23.3', '40.8', '11.7']);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [350, 23.3, 40.8, 11.7]);
      _expectTotalsAreSums(a);

      // The one item of a stored meal removed: as before, nothing is left.
      await tester.pumpWidget(const SizedBox());
      await _open(tester,
          meal: _plate([
            {'name': 'Chicken', 'estimated_calories': 350}
          ]));
      await tapRemoveItem(tester, 0);
      await tester.pump();
      expect(_totals(tester), ['0', '0', '0', '0']);
    });

    testWidgets('Add item with an item\'s kcal focused and nothing typed yet: '
        'its next keystroke shares the totals and scales its share',
        (tester) async {
      await _open(tester, meal: _plate());
      await tester.showKeyboard(_key('itemCal1'));
      await tester.pump();
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_hasFocus(tester, 'itemCal1'), isTrue);
      expect(await _row(tester, 1), ['250', '', '', '']);
      await _type(tester, 'itemCal1', ['300']);
      expect(await _row(tester, 1), ['300', '20', '35', '10']);
      expect(await _row(tester, 0), ['350', '23.3', '40.8', '11.7']);
      expect(_totals(tester), ['650', '43.3', '75.8', '21.7']);
    });

    testWidgets('such a meal with an item looked at and left, or its old '
        'number typed back: nothing is shared, and Save stores it as stored',
        (tester) async {
      final dao = await _open(tester, meal: _plate());
      await tester.showKeyboard(_key('itemCal0'));
      await tester.pump();
      await _leaveField(tester);
      await _type(tester, 'itemCal0', ['350']);
      await _leaveField(tester);
      expect(await _row(tester, 0), ['350', '', '', '']);
      expect(_totals(tester), ['600', '40', '70', '20']);
      expect(_unsaved(tester), isFalse);
      await _save(tester);
      expect(_totalsOf(_saved(dao)), [600, 40, 70, 20]);
    });

    testWidgets('stored totals that differ from the items\' sums: an item '
        'typed and typed back leaves them as stored', (tester) async {
      await _open(tester, meal: _bowl(totals: [500, 52, 51, 5]));
      await _type(tester, 'itemCal0', ['300']);
      expect(_totals(tester), ['534', '59.6', '51', '6']);
      await _type(tester, 'itemCal0', ['248']);
      expect(_totals(tester), ['500', '52', '51', '5']);
      expect(_unsaved(tester), isFalse);
    });
  });

  group('a share of totals the items lacked is the editor\'s write: a row '
      'that only took one is saved as it was stored (R5, P5)', () {
    // Stored with keys of its own, and a mark from an earlier save of the
    // user's (the chicken's numbers then: 350 kcal and nothing else).
    Map<String, dynamic> chicken() => {
          'name': 'Chicken',
          'estimated_calories': 350,
          'brand': 'Nando\'s',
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
    // The mark a save gives a row the user set, now.
    Map<String, dynamic> mark(List<num> n) =>
        {'set': true, 'at': usualStamp(_clock()), 'n': n, 'qty': 1};

    /// What Save stores for [meal] opened with nothing typed.
    Future<Map<String, dynamic>> savedAsOpened(
        WidgetTester tester, Meal meal) async {
      await tester.pumpWidget(const SizedBox());
      final dao = await _open(tester, meal: meal);
      await _save(tester);
      return _saved(dao);
    }

    testWidgets('another row\'s calories typed: the row that took its share is '
        'stored with it and with every key it had, its mark as it was, and '
        'no mark for the share', (tester) async {
      final dao = await _open(tester, meal: _plate([chicken(), rice()]));
      await _type(tester, 'itemCal1', ['3', '30', '300']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [650, 43.3, 75.8, 21.7]);
      _expectTotalsAreSums(a);
      final items = a['food_items'] as List;
      expect(items[0], {
        ...chicken(),
        'protein_g': 23.3,
        'carbs_g': 40.8,
        'fat_g': 11.7,
      });
      // The rice is the user's: rebuilt from the form, and marked.
      expect(items[1], {
        ..._item('Rice', 300, 20, 35, 10),
        'user': mark([300, 20, 35, 10]),
      });

      // A photo meal's row that took its share stays the AI's: no mark.
      await tester.pumpWidget(const SizedBox());
      final dao2 = await _open(tester, meal: _plate());
      await _type(tester, 'itemCal1', ['300']);
      await _leaveField(tester);
      await _save(tester);
      expect((_saved(dao2)['food_items'] as List)[0],
          _item('Chicken', 350, 23.3, 40.8, 11.7));
    });

    testWidgets('Add item left blank, or added and removed again, and nothing '
        'else: Back does not ask, and Save stores what a Save with nothing '
        'typed does', (tester) async {
      final control = await savedAsOpened(tester, _plate([chicken(), rice()]));
      const zeros = {'protein_g': 0, 'carbs_g': 0, 'fat_g': 0};
      expect(control['food_items'], [
        {...chicken(), ...zeros},
        {...rice(), ...zeros},
      ]);
      expect(_totalsOf(control), [600, 40, 70, 20]);

      await tester.pumpWidget(const SizedBox());
      var dao = await _open(tester, meal: _plate([chicken(), rice()]));
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_unsaved(tester), isFalse);
      await _save(tester);
      expect(_saved(dao), control);

      await tester.pumpWidget(const SizedBox());
      dao = await _open(tester, meal: _plate([chicken(), rice()]));
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tapRemoveItem(tester, 2);
      await tester.pump();
      expect(await _row(tester, 0), ['350', '', '', '']);
      expect(await _row(tester, 1), ['250', '', '', '']);
      expect(_totals(tester), ['600', '40', '70', '20']);
      expect(_unsaved(tester), isFalse);
      await _save(tester);
      expect(_saved(dao), control);
    });

    testWidgets('Remove: the row left holds its share, stored with every key '
        'it had and its mark as it was', (tester) async {
      final dao = await _open(tester, meal: _plate([chicken(), rice()]));
      await tapRemoveItem(tester, 1);
      await tester.pump();
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [350, 23.3, 40.8, 11.7]);
      expect(a['food_items'], [
        {...chicken(), 'protein_g': 23.3, 'carbs_g': 40.8, 'fat_g': 11.7},
      ]);
    });

    testWidgets('Remove while another row\'s calories are half typed: a row '
        'that took its share of what the items lacked, in the meal Remove '
        'leaves, is stored as it was, with that share', (tester) async {
      final dao = await _open(tester,
          meal: _meal([700, 40, 70, 20], [
            chicken(),
            rice(),
            {'name': 'Soup', 'estimated_calories': 100},
          ]));
      await _type(tester, 'itemCal1', ['3']);
      // The keyboard stays up over Remove.
      await tapRemoveItem(tester, 2);
      await tester.pump();
      await _type(tester, 'itemCal1', ['30', '300']);
      expect(await _row(tester, 0), ['350', '20', '35', '10']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [650, 37.2, 65, 18.5]);
      expect(a['food_items'], [
        {...chicken(), 'protein_g': 20, 'carbs_g': 35, 'fat_g': 10},
        {
          ..._item('Rice', 300, 17.2, 30, 8.5),
          'user': mark([300, 17.2, 30, 8.5]),
        },
      ]);
    });

    testWidgets('a total typed over a meal whose items lack calories: a row '
        'the edit left at its share of them is stored as it was, with that '
        'share', (tester) async {
      final dao = await _open(tester,
          meal: _meal([482, 50, 51, 5], [
            {
              'name': _chicken,
              'protein_g': 46,
              'carbs_g': 0,
              'fat_g': 5,
              'brand': 'B',
            },
            {'name': _rice, 'protein_g': 4, 'carbs_g': 51, 'fat_g': 0},
          ]));
      // Only the rice has carbs: they all go to it, and the chicken keeps
      // its share of the 482 kcal.
      await _type(tester, 'editorCarbs', ['6', '60']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [518, 50, 60, 5]);
      expect(a['food_items'], [
        {..._item(_chicken, 246, 46, 0, 5), 'brand': 'B'},
        {..._item(_rice, 272, 4, 60, 0), 'user': mark([272, 4, 60, 0])},
      ]);
    });

    testWidgets('a row that took its share, its calories typed and its share '
        'typed back: stored as it was, with that share', (tester) async {
      final dao = await _open(tester, meal: _plate([chicken(), rice()]));
      await _type(tester, 'itemCal1', ['300']);
      await _leaveField(tester);
      await _type(tester, 'itemCal0', ['4', '40', '400', '350']);
      expect(await _row(tester, 0), ['350', '23.3', '40.8', '11.7']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [650, 43.3, 75.8, 21.7]);
      expect((a['food_items'] as List)[0],
          {...chicken(), 'protein_g': 23.3, 'carbs_g': 40.8, 'fat_g': 11.7});
    });

    testWidgets('calories the items lack: the row typed into is the user\'s; '
        'the other holds its share of them, every key kept, unmarked',
        (tester) async {
      final dao = await _open(tester,
          meal: _meal([482, 50, 51, 5], [
            {'name': _chicken, 'protein_g': 46, 'carbs_g': 0, 'fat_g': 5},
            {
              'name': _rice,
              'protein_g': 4,
              'carbs_g': 51,
              'fat_g': 0,
              'note': 'x',
            },
          ]));
      await openItemRow(tester, 0);
      await _type(tester, 'itemPro0', ['50']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [498, 54, 51, 5]);
      expect(a['food_items'], [
        {..._item(_chicken, 262, 50, 0, 5), 'user': mark([262, 50, 0, 5])},
        {..._item(_rice, 236, 4, 51, 0), 'note': 'x'},
      ]);
    });

    testWidgets('a describe preview: Add item changes nothing Save stores, and '
        'a row that took its share stays the AI\'s', (tester) async {
      Future<FakeDao> preview() async {
        await tester.pumpWidget(const SizedBox());
        final dao = FakeDao();
        await pumpApp(
          tester,
          MealEditorScreen(
            dao: dao,
            now: _clock,
            newMealSource: MealSource.manualText,
            initialAnalysis: {
              'is_food': true,
              'meal_description': 'Chicken and rice',
              'total_calories': 600,
              'total_protein_g': 40,
              'total_carbs_g': 70,
              'total_fat_g': 20,
              'food_items': [
                {'name': 'Chicken', 'estimated_calories': 350},
                {'name': 'Rice', 'estimated_calories': 250},
              ],
            },
          ),
          size: const Size(390, 2400),
        );
        return dao;
      }

      var dao = await preview();
      await _save(tester);
      final control = dao.saved.single.analysis;

      dao = await preview();
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await _save(tester);
      expect(dao.saved.single.analysis, control);

      dao = await preview();
      await _type(tester, 'itemCal1', ['300']);
      await _leaveField(tester);
      await _save(tester);
      final a = dao.saved.single.analysis;
      _expectTotalsAreSums(a);
      expect(a['food_items'], [
        _item('Chicken', 350, 23.3, 40.8, 11.7),
        {..._item('Rice', 300, 20, 35, 10), 'user': mark([300, 20, 35, 10])},
      ]);
    });

    testWidgets('a meal typed by hand: a row that took its share keeps the '
        'numbers typed as its mark, never the share, and Add item alone '
        'saves what a Save with nothing typed does', (tester) async {
      // Typed by hand in the App Store version: the items' calories only,
      // never corrected. Its rows teach what was typed.
      Meal typedPlate() => Meal(
            id: 1,
            date: '2026-10-04',
            time: '12:04 PM',
            timestamp: '2026-10-04T12:04:00.000',
            source: MealSource.appManual,
            analysis: {
              'is_food': true,
              'meal_description': 'Chicken and rice',
              'total_calories': 600,
              'total_protein_g': 40,
              'total_carbs_g': 70,
              'total_fat_g': 20,
              'food_items': [
                {'name': 'Chicken', 'estimated_calories': 350},
                {'name': 'Rice', 'estimated_calories': 250},
              ],
            },
          );
      final typedAt = usualStamp(DateTime.parse('2026-10-04T12:04:00.000'));
      Map<String, dynamic> asTyped(String name, num kcal) => {
            ..._item(name, kcal, 0, 0, 0),
            'user': {
              'set': true,
              'at': typedAt,
              'n': [kcal, 0, 0, 0],
              'qty': 1,
            },
          };

      final control = await savedAsOpened(tester, typedPlate());
      expect(control['food_items'],
          [asTyped('Chicken', 350), asTyped('Rice', 250)]);

      await tester.pumpWidget(const SizedBox());
      var dao = await _open(tester, meal: typedPlate());
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await _save(tester);
      expect(_saved(dao), control);

      await tester.pumpWidget(const SizedBox());
      dao = await _open(tester, meal: typedPlate());
      await _type(tester, 'itemCal1', ['300']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), [650, 43.3, 75.8, 21.7]);
      expect(a['food_items'], [
        {
          ...asTyped('Chicken', 350),
          'protein_g': 23.3,
          'carbs_g': 40.8,
          'fat_g': 11.7,
        },
        {..._item('Rice', 300, 20, 35, 10), 'user': mark([300, 20, 35, 10])},
      ]);
    });

    testWidgets('a total typed over such a meal rewrites every row: each is '
        'the user\'s, as before', (tester) async {
      final dao = await _open(tester, meal: _plate([chicken(), rice()]));
      await _type(tester, 'editorCalories', ['6', '66', '660']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      _expectTotalsAreSums(a);
      final items = [for (final item in a['food_items'] as List) item as Map];
      for (final item in items) {
        final user = item['user'] as Map;
        expect(user['set'], isTrue);
        expect(user['at'], usualStamp(_clock()));
        expect(user['n'], [
          item['estimated_calories'],
          item['protein_g'],
          item['carbs_g'],
          item['fat_g'],
        ]);
      }
      // Rebuilt from the form, the count kept in the mark.
      expect(items[0].containsKey('brand'), isFalse);
      expect((items[0]['user'] as Map)['qty'], 2);
    });
  });

  group('hand entry keeps every typed number (R1c)', () {
    testWidgets('a label typed calories first: 320 kcal over 10 / 60 / 3 g '
        'stays 320', (tester) async {
      final dao = await _open(tester);
      await _type(tester, 'editorCalories', ['3', '32', '320']);
      await _type(tester, 'editorProtein', ['1', '10']);
      await _type(tester, 'editorCarbs', ['6', '60']);
      await _type(tester, 'editorFat', ['3']);
      // 4 × 10 + 4 × 60 + 9 × 3 is 307; the label says 320.
      expect(_totals(tester), ['320', '10', '60', '3']);
      // Still the user's when a field is typed again.
      await _type(tester, 'editorCalories', ['300']);
      await _type(tester, 'editorCarbs', ['65']);
      expect(_totals(tester), ['300', '10', '65', '3']);
      await _save(tester);
      final a = dao.saved.single.analysis;
      expect([
        a['total_calories'],
        a['total_protein_g'],
        a['total_carbs_g'],
        a['total_fat_g'],
      ], [300, 10, 65, 3]);
    });

    testWidgets('macros typed first fill the calories with 4 / 4 / 9; the '
        'label\'s calories typed afterwards keep every number', (tester) async {
      await _open(tester);
      await _type(tester, 'editorProtein', ['3', '30']);
      expect(_totals(tester), ['120', '30', '', '']);
      await _type(tester, 'editorCarbs', ['10']);
      expect(_totals(tester), ['160', '30', '10', '']);
      await _type(tester, 'editorFat', ['5']);
      expect(_totals(tester), ['205', '30', '10', '5']);
      // A macro cleared takes its calories back.
      await _type(tester, 'editorFat', ['']);
      expect(_totals(tester), ['160', '30', '10', '']);
      await _type(tester, 'editorFat', ['5']);
      // The label's own number: every macro stays, and so does it.
      await _type(tester, 'editorCalories', ['2', '22', '220']);
      expect(_totals(tester), ['220', '30', '10', '5']);
      await _type(tester, 'editorFat', ['6']);
      expect(_totals(tester), ['220', '30', '10', '6']);
    });

    testWidgets('a macro typed by hand and deleted on a later visit to its '
        'field gives back the calories the links wrote for it',
        (tester) async {
      final dao = await _open(tester);
      // The carbs, typed into Protein by mistake.
      await _type(tester, 'editorProtein', ['6', '60']);
      expect(_totals(tester), ['240', '60', '', '']);
      // Typed where they belong.
      await _type(tester, 'editorCarbs', ['6', '60']);
      expect(_totals(tester), ['480', '60', '60', '']);
      // Back in Protein, the mistake is deleted: 60 g of carbs is 240 kcal.
      await _type(tester, 'editorProtein', ['6', '']);
      expect(_totals(tester), ['240', '', '60', '']);
      await _save(tester);
      final a = dao.saved.single.analysis;
      expect([
        a['total_calories'],
        a['total_protein_g'],
        a['total_carbs_g'],
        a['total_fat_g'],
      ], [240, 0, 60, 0]);
    });

    testWidgets('deleted, another field visited, typed again: the macro is '
        'counted once', (tester) async {
      final dao = await _open(tester);
      await _type(tester, 'editorProtein', ['30']);
      await _type(tester, 'editorCarbs', ['10']);
      expect(_totals(tester), ['160', '30', '10', '']);
      await _type(tester, 'editorProtein', ['']);
      expect(_totals(tester), ['40', '', '10', '']);
      await tester.showKeyboard(_key('editorCarbs'));
      await tester.pump();
      // 25 g of protein and 10 g of carbs are 140 kcal.
      await _type(tester, 'editorProtein', ['2', '25']);
      expect(_totals(tester), ['140', '25', '10', '']);
      await _save(tester);
      final a = dao.saved.single.analysis;
      expect([a['total_calories'], a['total_protein_g'], a['total_carbs_g']],
          [140, 25, 10]);
    });

    testWidgets('the same in a row filled in by hand, and the totals follow',
        (tester) async {
      await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName0'), 'Egg');
      await _type(tester, 'itemPro0', ['7']);
      await _type(tester, 'itemFat0', ['5']);
      expect(await _row(tester, 0), ['73', '7', '', '5']);
      // The protein is deleted: 5 g of fat is 45 kcal.
      await _type(tester, 'itemPro0', ['']);
      expect(await _row(tester, 0), ['45', '', '', '5']);
      expect(_totals(tester), ['45', '0', '0', '5']);
    });

    testWidgets('a new row filled in by hand keeps its numbers, macros '
        'first or calories first', (tester) async {
      await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName0'), 'Egg');
      await _type(tester, 'itemPro0', ['7']);
      expect(await _row(tester, 0), ['28', '7', '', '']);
      await _type(tester, 'itemFat0', ['5']);
      expect(await _row(tester, 0), ['73', '7', '', '5']);
      await _type(tester, 'itemCal0', ['80']);
      expect(await _row(tester, 0), ['80', '7', '', '5']);
      expect(_totals(tester), ['80', '7', '0', '5']);

      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName1'), 'Toast');
      await _type(tester, 'itemCal1', ['120']);
      await _type(tester, 'itemCarb1', ['22']);
      expect(await _row(tester, 1), ['120', '', '22', '']);
      expect(_totals(tester), ['200', '7', '22', '5']);
    });

    // A row remembers which of its numbers are the user's across an edit of
    // a total: the total hands each row what it remembers afterwards, and
    // is given what each row remembered before.
    testWidgets('calories a total gave a row with no numbers are the '
        'user\'s there: protein typed into the row adds nothing to them',
        (tester) async {
      await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName0'), 'Egg');
      await _type(tester, 'editorCalories', ['80']);
      expect(await _row(tester, 0), ['80', '', '', '']);
      // Not 80 + 7 × 4: the 80 was typed by hand, through the total.
      await _type(tester, 'itemPro0', ['7']);
      expect(await _row(tester, 0), ['80', '7', '', '']);
      expect(_totals(tester), ['80', '7', '0', '0']);
    });

    testWidgets('a row filled in by hand is still the user\'s after a total '
        'rescaled it: its calories typed again leave its carbs',
        (tester) async {
      await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName0'), 'Rice');
      await _type(tester, 'itemCal0', ['200']);
      await _type(tester, 'itemCarb0', ['44']);
      // The total is about the whole meal: it rescales the row.
      await _type(tester, 'editorCalories', ['400']);
      expect(await _row(tester, 0), ['400', '', '88', '']);
      // In the row the 88 g are the user's, as the 44 g were: not 66.
      await _type(tester, 'itemCal0', ['300']);
      expect(await _row(tester, 0), ['300', '', '88', '']);
      expect(_totals(tester), ['300', '0', '88', '0']);
    });

    testWidgets('a number deleted on the way to another one keeps hand '
        'entry: totals typed first, the row then corrected, a macro then '
        'typed in the totals', (tester) async {
      await _open(tester);
      await _type(tester, 'editorCalories', ['450']);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      // The row's only number is deleted, then typed again: for a moment
      // the row holds nothing and the totals read 0.
      await _type(tester, 'itemCal0', ['45', '4', '']);
      expect(_totals(tester), ['0', '0', '0', '0']);
      await _type(tester, 'itemCal0', ['5', '50', '500']);
      expect(_totals(tester), ['500', '0', '0', '0']);
      // The calories were typed by hand: the protein typed in the totals
      // adds nothing to them.
      await _type(tester, 'editorProtein', ['30']);
      expect(await _row(tester, 0), ['500', '30', '', '']);
      expect(_totals(tester), ['500', '30', '0', '0']);
    });

    testWidgets('totals typed over an empty row stay at the next Add item (a '
        'blank row is no item), and stay the user\'s', (tester) async {
      await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_totals(tester), ['', '', '', '']);
      await _type(tester, 'editorCalories', ['600']);
      // The keyboard stays up: the second row is blank too, and the
      // total's edit goes on over both.
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_totals(tester), ['600', '', '', '']);
      expect(_hasFocus(tester, 'editorCalories'), isTrue);
      await _type(tester, 'editorCalories', ['650']);
      expect(_totals(tester), ['650', '', '', '']);
      expect(await _row(tester, 0), ['', '', '', '']);
      expect(await _row(tester, 1), ['', '', '', '']);
      // The calories were typed by hand: a macro typed then adds nothing
      // to them.
      await _type(tester, 'editorProtein', ['30']);
      expect(_totals(tester), ['650', '30', '', '']);
      // Back to blank: Back asks nothing (the blank rows are no items).
      for (final k in ['editorCalories', 'editorProtein']) {
        await _type(tester, k, ['']);
      }
      await _leaveField(tester);
      expect(_unsaved(tester), isFalse);
    });

    testWidgets('the first row Add item fills from totals typed by hand '
        'keeps their numbers; from a stored meal\'s totals it links',
        (tester) async {
      await _open(tester);
      for (final (k, v) in [
        ('editorCalories', '450'),
        ('editorProtein', '50'),
        ('editorCarbs', '12'),
        ('editorFat', '22'),
      ]) {
        await _type(tester, k, [v]);
      }
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(await _row(tester, 0), ['450', '50', '12', '22']);
      await _type(tester, 'itemCal0', ['300']);
      expect(await _row(tester, 0), ['300', '50', '12', '22']);
      // Through the totals too.
      await _type(tester, 'editorCalories', ['350']);
      expect(await _row(tester, 0), ['350', '50', '12', '22']);
      expect(_totals(tester), ['350', '50', '12', '22']);

      // A stored meal with totals only: its numbers are not the user's.
      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: _meal([450, 50, 12, 22]));
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(await _row(tester, 0), ['450', '50', '12', '22']);
      await _type(tester, 'itemCal0', ['300']);
      expect(await _row(tester, 0), ['300', '33.3', '8', '14.7']);
    });

    /// A new meal: Add item first (the row is blank, so no item yet), the
    /// label's numbers typed into the totals, then the row named.
    Future<FakeDao> labelThenName(WidgetTester tester) async {
      final dao = await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_totals(tester), ['', '', '', '']);
      for (final (k, v) in [
        ('editorCalories', '320'),
        ('editorProtein', '10'),
        ('editorCarbs', '60'),
        ('editorFat', '3'),
      ]) {
        await _type(tester, k, [v]);
      }
      expect(await _row(tester, 0), ['', '', '', '']);
      await tester.enterText(_key('itemName0'), 'Protein bar');
      await tester.pump();
      // The row is the meal's first item: the totals are its numbers.
      expect(await _row(tester, 0), ['320', '10', '60', '3']);
      expect(_totals(tester), ['320', '10', '60', '3']);
      return dao;
    }

    List<Object?> totalsOf(Map<String, dynamic> a) => [
          a['total_calories'],
          a['total_protein_g'],
          a['total_carbs_g'],
          a['total_fat_g'],
        ];

    List<Object?> itemsOf(Map<String, dynamic> a) => [
          for (final item in a['food_items'] as List)
            [
              item['name'],
              item['estimated_calories'],
              item['protein_g'],
              item['carbs_g'],
              item['fat_g'],
            ],
        ];

    testWidgets('totals typed over the row Add item made, then the row named: '
        'the row takes them, and Save stores them for the meal and the item',
        (tester) async {
      final dao = await labelThenName(tester);
      await _leaveField(tester);
      await _save(tester);
      final a = dao.saved.single.analysis;
      expect(totalsOf(a), [320, 10, 60, 3]);
      expect(itemsOf(a), [
        ['Protein bar', 320, 10, 60, 3]
      ]);
    });

    testWidgets('the label\'s calories corrected through the total after the '
        'row was named: the macros typed by hand stay', (tester) async {
      final dao = await labelThenName(tester);
      await _type(tester, 'editorCalories', ['33', '330']);
      expect(_totals(tester), ['330', '10', '60', '3']);
      expect(await _row(tester, 0), ['330', '10', '60', '3']);
      await _leaveField(tester);
      await _save(tester);
      final a = dao.saved.single.analysis;
      expect(totalsOf(a), [330, 10, 60, 3]);
      expect(itemsOf(a), [
        ['Protein bar', 330, 10, 60, 3]
      ]);
    });

    testWidgets('a row named while the totals read 0 gets nothing, nor does a '
        'second row named after the first took the totals', (tester) async {
      await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName0'), 'Egg');
      await tester.pump();
      expect(await _row(tester, 0), ['', '', '', '']);
      expect(_totals(tester), ['', '', '', '']);

      // The first row took the totals; the second, named after, takes
      // nothing (the totals are the first row's).
      await tester.pumpWidget(const SizedBox());
      await labelThenName(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName1'), 'Coffee');
      await tester.pump();
      expect(await _row(tester, 1), ['', '', '', '']);
      expect(await _row(tester, 0), ['320', '10', '60', '3']);
      expect(_totals(tester), ['320', '10', '60', '3']);
    });

    // The row named takes the totals while a total's edit is still under
    // way: one drawn anew by a refused Save, so it could not say the focus
    // left. That edit begins again over the row the totals are now.
    testWidgets('a refused Save, the row named, then a total typed again: '
        'the item is the total\'s, and Save stores them both', (tester) async {
      final dao = await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      for (final (k, v) in [
        ('editorCalories', '320'),
        ('editorProtein', '10'),
        ('editorCarbs', '60'),
        ('editorFat', '3'),
      ]) {
        await _type(tester, k, [v]);
      }
      await _saveRefused(tester, dao);
      await tester.enterText(_key('itemName0'), 'Protein bar');
      await tester.pump();
      expect(await _row(tester, 0), ['320', '10', '60', '3']);
      // The fat was typed by hand: one more gram adds no calories.
      await _type(tester, 'editorFat', ['4']);
      expect(await _row(tester, 0), ['320', '10', '60', '4']);
      expect(_totals(tester), ['320', '10', '60', '4']);
      await _leaveField(tester);
      await _save(tester);
      final a = dao.saved.single.analysis;
      expect(_totalsOf(a), [320, 10, 60, 4]);
      expect(_itemsOf(a), [
        ['Protein bar', 320, 10, 60, 4]
      ]);

      // Calories half typed when the Save was refused, then typed again.
      await tester.pumpWidget(const SizedBox());
      final dao2 = await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      for (final (k, v) in [
        ('editorCalories', ''),
        ('editorProtein', '10'),
        ('editorCarbs', '60'),
        ('editorFat', '3'),
      ]) {
        await _type(tester, k, [v]);
      }
      // The macros filled the calories: 307. The label's own number is
      // being typed over them.
      expect(_totals(tester), ['307', '10', '60', '3']);
      await _type(tester, 'editorCalories', ['3', '32']);
      await _saveRefused(tester, dao2);
      await tester.enterText(_key('itemName0'), 'Protein bar');
      await tester.pump();
      expect(await _row(tester, 0), ['32', '10', '60', '3']);
      await _type(tester, 'editorCalories', ['320']);
      expect(await _row(tester, 0), ['320', '10', '60', '3']);
      await _leaveField(tester);
      await _save(tester);
      final b = dao2.saved.single.analysis;
      expect(_totalsOf(b), [320, 10, 60, 3]);
      expect(_itemsOf(b), [
        ['Protein bar', 320, 10, 60, 3]
      ]);
    });

    testWidgets('a row named under calories typed by hand: they stay the '
        'user\'s in the row, and a macro typed there adds nothing to them',
        (tester) async {
      final dao = await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await _type(tester, 'editorCalories', ['3', '32', '320']);
      expect(_totals(tester), ['320', '', '', '']);
      await tester.enterText(_key('itemName0'), 'Bagel');
      await tester.pump();
      expect(await _row(tester, 0), ['320', '', '', '']);
      // Not 320 + 11 × 4: the label's calories.
      await _type(tester, 'itemPro0', ['1', '11']);
      expect(await _row(tester, 0), ['320', '11', '', '']);
      expect(_totals(tester), ['320', '11', '0', '0']);
      await _leaveField(tester);
      await _save(tester);
      final a = dao.saved.single.analysis;
      expect(_totalsOf(a), [320, 11, 0, 0]);
      expect(_itemsOf(a), [
        ['Bagel', 320, 11, 0, 0]
      ]);
    });

    testWidgets('a stored meal\'s totals are not the user\'s: an item with no '
        'numbers renamed takes none of them, and Save marks no number of '
        'the user\'s', (tester) async {
      final soup = _meal([500, 20, 30, 10], [
        {'name': 'Soup'}
      ]);
      final dao = await _open(tester, meal: soup);
      await tester.enterText(_key('itemName0'), 'Soups');
      await tester.pump();
      expect(await _row(tester, 0), ['', '', '', '']);
      expect(_totals(tester), ['500', '20', '30', '10']);
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      // The meal's numbers as stored, and the item renamed only.
      expect(_totalsOf(a), [500, 20, 30, 10]);
      final item = (a['food_items'] as List).single as Map;
      expect(item['name'], 'Soups');
      expect(item['estimated_calories'], 0);
      expect(item['user'], {'qty': 1, 'ai_name': 'Soup'});

      // A describe preview's totals are the AI's: the same.
      await tester.pumpWidget(const SizedBox());
      final dao2 = FakeDao();
      await pumpApp(
        tester,
        MealEditorScreen(
          dao: dao2,
          now: _clock,
          newMealSource: MealSource.manualText,
          initialAnalysis: {
            'is_food': true,
            'meal_description': 'Soup',
            'total_calories': 500,
            'total_protein_g': 20,
            'total_carbs_g': 30,
            'total_fat_g': 10,
            'food_items': [
              {'name': 'Soup'}
            ],
          },
        ),
        size: const Size(390, 2400),
      );
      await tester.enterText(_key('itemName0'), 'Soups');
      await tester.pump();
      expect(await _row(tester, 0), ['', '', '', '']);
      await _leaveField(tester);
      await _save(tester);
      final b = dao2.saved.single.analysis;
      final previewItem = (b['food_items'] as List).single as Map;
      expect((previewItem['user'] as Map?)?['set'], isNull);
      expect(_totalsOf(b), [500, 20, 30, 10]);
    });

    testWidgets('a total that is not a number goes into the row as it is, '
        'named first or typed into first: no readable number is lost, Save '
        'names it once, in the row, which opens, and the row corrected saves',
        (tester) async {
      for (final way in ['named first', 'calories typed first']) {
        await tester.pumpWidget(const SizedBox());
        final dao = await _open(tester);
        await tester.tap(_key('addItemRow'));
        await tester.pump();
        for (final (k, v) in [
          ('editorCalories', '320'),
          ('editorProtein', '10'),
          ('editorCarbs', '60'),
          ('editorFat', '3x'),
        ]) {
          await _type(tester, k, [v]);
        }
        if (way == 'calories typed first') {
          // The label's calories typed again in the row before its name.
          await _type(tester, 'itemCal0', ['3', '32', '320']);
        }
        await tester.enterText(_key('itemName0'), 'Bar');
        await tester.pump();
        // "3x" is the item's now; the total reads it as 0.
        expect(await _row(tester, 0), ['320', '10', '60', '3x'], reason: way);
        expect(_totals(tester), ['320', '10', '60', '0'], reason: way);
        await closeItemRow(tester, 0);
        await _leaveField(tester);
        await _save(tester);
        expect(dao.saved, isEmpty, reason: way);
        final card = _key('editorErrors');
        expect(
            find.descendant(
                of: card, matching: find.text('Item 1 fat must be a number.')),
            findsOneWidget,
            reason: way);
        expect(
            find.descendant(
                of: card, matching: find.textContaining('must be a number')),
            findsOneWidget,
            reason: '$way: named once');
        expect(itemRowIsOpen(tester, 0), isTrue,
            reason: '$way: the field the error names is on the page');
        await _type(tester, 'itemFat0', ['3']);
        expect(await _row(tester, 0), ['320', '10', '60', '3'], reason: way);
        expect(_totals(tester), ['320', '10', '60', '3'], reason: way);
        await _leaveField(tester);
        await _save(tester);
        final a = dao.saved.single.analysis;
        expect(_totalsOf(a), [320, 10, 60, 3], reason: way);
        expect(_itemsOf(a), [
          ['Bar', 320, 10, 60, 3]
        ], reason: way);
      }
    });

    testWidgets('a number typed into the blank row before its name: the row '
        'takes the totals typed by hand first, as naming it does',
        (tester) async {
      final dao = await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      for (final (k, v) in [
        ('editorCalories', '320'),
        ('editorProtein', '10'),
        ('editorCarbs', '60'),
        ('editorFat', '3'),
      ]) {
        await _type(tester, k, [v]);
      }
      // The label's calories typed again in the row: the grams stay.
      await _type(tester, 'itemCal0', ['3', '32', '320']);
      expect(await _row(tester, 0), ['320', '10', '60', '3']);
      expect(_totals(tester), ['320', '10', '60', '3']);
      await tester.enterText(_key('itemName0'), 'Bar');
      await tester.pump();
      await _leaveField(tester);
      await _save(tester);
      final a = dao.saved.single.analysis;
      expect(_totalsOf(a), [320, 10, 60, 3]);
      expect(_itemsOf(a), [
        ['Bar', 320, 10, 60, 3]
      ]);
    });

    // The blank row typed into before its name takes all four totals typed
    // by hand, its own field's included, so what is typed changes the
    // number that field took: the row reads what the totals would have
    // read had it been typed there, and what the row named first reads.
    //
    // [setUp] opens the form, with no item, and types the totals; the focus
    // then leaves them. [keystrokes] go into the blank row's [field] (0
    // kcal, 1 protein, 2 carbs, 3 fat) before it is named [name] ("row
    // first"), into the same field after it is named ("named first"), or
    // into the matching total, the row named after ("the total"). Each way
    // gives the same row and Save stores the same: when given, the row
    // reads [row], and [stored] is the meal's totals and its item's
    // numbers.
    Future<void> threeWays(
      WidgetTester tester, {
      required Future<FakeDao> Function() setUp,
      required int field,
      required List<String> keystrokes,
      String name = 'Bar',
      List<String>? row,
      List<num>? stored,
      String reason = '',
    }) async {
      final rowKey = '${['itemCal', 'itemPro', 'itemCarb', 'itemFat'][field]}0';
      final totalKey = [
        'editorCalories',
        'editorProtein',
        'editorCarbs',
        'editorFat',
      ][field];
      Future<void> nameIt() async {
        await tester.enterText(_key('itemName0'), name);
        await tester.pump();
      }

      final seen = <String, List<Object?>>{};
      for (final way in ['row first', 'named first', 'the total']) {
        final why = '$reason $way';
        await tester.pumpWidget(const SizedBox());
        final dao = await setUp();
        await _leaveField(tester);
        if (way == 'named first') await nameIt();
        if (way != 'the total') await openItemRow(tester, 0);
        await _type(tester, way == 'the total' ? totalKey : rowKey, keystrokes);
        if (way != 'named first') await nameIt();
        final texts = await _row(tester, 0);
        await _leaveField(tester);
        await _save(tester);
        final a = dao.fieldUpdates.isEmpty
            ? dao.saved.single.analysis
            : _saved(dao);
        if (row != null) expect(texts, row, reason: why);
        if (stored != null) {
          expect(_totalsOf(a), stored, reason: why);
          expect(_itemsOf(a), [
            [name, ...stored]
          ], reason: why);
        }
        seen[way] = [texts, _totalsOf(a), a['food_items']];
      }
      expect(seen['named first'], seen['row first'],
          reason: '$reason named first');
      expect(seen['the total'], seen['row first'], reason: '$reason the total');
    }

    testWidgets('protein typed into the totals, then 12 g into the blank row '
        'before its name: 48 kcal, as typed into the total, not 40 + 48',
        (tester) async {
      await threeWays(
        tester,
        setUp: () async {
          final dao = await _open(tester);
          await tester.tap(_key('addItemRow'));
          await tester.pump();
          await _type(tester, 'editorProtein', ['10']);
          // The links filled the calories: 10 g is 40 kcal.
          expect(_totals(tester), ['40', '10', '', '']);
          return dao;
        },
        field: 1,
        keystrokes: ['1', '12'],
        name: 'Shake',
        row: ['48', '12', '', ''],
        stored: [48, 12, 0, 0],
      );
    });

    testWidgets('protein and carbs typed into the totals, then carbs into the '
        'blank row: 25 g is 5 g more than the 20 it took, 140 kcal',
        (tester) async {
      await threeWays(
        tester,
        setUp: () async {
          final dao = await _open(tester);
          await tester.tap(_key('addItemRow'));
          await tester.pump();
          await _type(tester, 'editorProtein', ['10']);
          await _type(tester, 'editorCarbs', ['20']);
          expect(_totals(tester), ['120', '10', '20', '']);
          return dao;
        },
        field: 2,
        keystrokes: ['2', '25'],
        row: ['140', '10', '25', ''],
        stored: [140, 10, 25, 0],
      );
    });

    testWidgets('a stored meal, its row with no numbers cleared, fat typed '
        'into the totals: calories typed into the row rescale the meal\'s '
        'protein and carbs from 500, as the total does', (tester) async {
      await threeWays(
        tester,
        setUp: () async {
          final dao = await _open(tester,
              meal: _meal([500, 20, 30, null], [
                {'name': 'Soup'}
              ]));
          await tester.enterText(_key('itemName0'), '');
          await tester.pump();
          await _type(tester, 'editorFat', ['10']);
          expect(_totals(tester), ['500', '20', '30', '10']);
          return dao;
        },
        field: 0,
        keystrokes: ['4', '45', '450'],
        name: 'Soup',
        row: ['450', '18', '27', '10'],
        stored: [450, 18, 27, 10],
      );
    });

    testWidgets('random totals typed by hand over a blank row: a number typed '
        'into the row, into the row named first, or into the total gives '
        'the same row, and Save stores the same', (tester) async {
      const totalKeys = [
        'editorCalories',
        'editorProtein',
        'editorCarbs',
        'editorFat',
      ];
      final rnd = Random(1209);
      String number(int f) => f == 0
          ? '${1 + rnd.nextInt(900)}'
          : rnd.nextBool()
              ? '${1 + rnd.nextInt(90)}'
              : '${rnd.nextInt(90)}.${1 + rnd.nextInt(9)}';
      for (var n = 0; n < 6; n++) {
        final stored = rnd.nextBool();
        // A total the meal has no number for: what is typed there is the
        // user's, so the totals are typed by hand. (Numbers typed over a
        // stored meal's are still the meal's: its totals never go into an
        // item, and a row typed into is the meal's numbers.)
        final empty = rnd.nextInt(4);
        final mealTotals = [
          for (var f = 0; f < 4; f++)
            f == empty || rnd.nextInt(3) == 0
                ? null
                : f == 0
                    ? 1 + rnd.nextInt(900)
                    : rnd.nextInt(60),
        ];
        final others = [
          for (var f = 0; f < 4; f++)
            if (f != empty) f
        ]..shuffle(rnd);
        final typedTotals = [
          for (final f in [empty, ...others.take(rnd.nextInt(4))]..shuffle(rnd))
            (f, number(f))
        ];
        final field = rnd.nextInt(4);
        final value = number(field);
        await threeWays(
          tester,
          setUp: () async {
            final dao = await _open(tester,
                meal: stored
                    ? _meal(mealTotals, [
                        {'name': 'Soup'}
                      ])
                    : null);
            if (stored) {
              await tester.enterText(_key('itemName0'), '');
              await tester.pump();
            } else {
              await tester.tap(_key('addItemRow'));
              await tester.pump();
            }
            for (final (f, v) in typedTotals) {
              await _type(tester, totalKeys[f], [v]);
              await _leaveField(tester);
            }
            return dao;
          },
          field: field,
          keystrokes: [if (value.length > 1) value.substring(0, 1), value],
          name: 'Soup',
          reason: '#$n ${stored ? mealTotals : 'new'} $typedTotals '
              '$field "$value"',
        );
      }
    });

    testWidgets('a stored meal with calories only: the breakdown filled in '
        'does not count those calories twice', (tester) async {
      // In the totals of a meal with no items.
      await _open(tester, meal: _meal([350, 0, 0, 0]));
      await _type(tester, 'editorProtein', ['3', '30']);
      await _type(tester, 'editorCarbs', ['40']);
      await _type(tester, 'editorFat', ['8']);
      expect(_totals(tester), ['350', '30', '40', '8']);

      // In the totals over one item: the grams go to the item.
      await tester.pumpWidget(const SizedBox());
      final noodles = {'name': 'Beef noodles', 'estimated_calories': 600};
      await _open(tester, meal: _meal([600, null, null, null], [noodles]));
      await _type(tester, 'editorProtein', ['4', '40']);
      await _type(tester, 'editorCarbs', ['70']);
      await _type(tester, 'editorFat', ['15']);
      expect(_totals(tester), ['600', '40', '70', '15']);
      expect(await _row(tester, 0), ['600', '40', '70', '15']);

      // In the item's own row.
      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: _meal([600, null, null, null], [noodles]));
      await openItemRow(tester, 0);
      await _type(tester, 'itemPro0', ['40']);
      await _type(tester, 'itemFat0', ['15']);
      expect(await _row(tester, 0), ['600', '40', '', '15']);
      expect(_text(tester, 'editorCalories'), '600');
    });

    testWidgets('protein 10 typed (40 kcal), carbs not a number, then 20 g of '
        'carbs typed over it: 120 kcal, as from blank carbs (R1b)',
        (tester) async {
      await threeWays(
        tester,
        setUp: () async {
          final dao = await _open(tester);
          await tester.tap(_key('addItemRow'));
          await tester.pump();
          await _type(tester, 'editorProtein', ['10']);
          await _type(tester, 'editorCarbs', ['x']);
          expect(_totals(tester), ['40', '10', 'x', '']);
          return dao;
        },
        field: 2,
        keystrokes: ['2', '20'],
        name: 'Shake',
        row: ['120', '10', '20', ''],
        stored: [120, 10, 20, 0],
      );
    });

    testWidgets('protein 10 typed by hand (40 kcal), then "1..": 0 kcal while '
        'it stands, Save names it, and 12 typed then is 48, not 88; the same '
        'in a row Add item made', (tester) async {
      final dao = await _open(tester);
      await _type(tester, 'editorProtein', ['1', '10']);
      expect(_totals(tester), ['40', '10', '', '']);
      await _leaveField(tester);
      await _type(tester, 'editorProtein', ['1', '1.', '1..']);
      expect(_totals(tester), ['0', '1..', '', '']);
      await _leaveField(tester);
      await _save(tester);
      _expectNamed('Protein must be a number.');
      expect(dao.saved, isEmpty);
      await _type(tester, 'editorProtein', ['1', '12']);
      expect(_totals(tester), ['48', '12', '', '']);
      await _leaveField(tester);
      await _save(tester);
      expect(_totalsOf(dao.saved.single.analysis), [48, 12, 0, 0]);

      // In the row.
      await tester.pumpWidget(const SizedBox());
      final row = await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName0'), 'Shake');
      await tester.pump();
      await _type(tester, 'itemPro0', ['1', '10']);
      expect(await _row(tester, 0), ['40', '10', '', '']);
      await _leaveField(tester);
      await _type(tester, 'itemPro0', ['1', '1.', '1..']);
      expect(await _row(tester, 0), ['0', '1..', '', '']);
      expect(_totals(tester), ['0', '0', '0', '0']);
      await _leaveField(tester);
      await _save(tester);
      _expectNamed('Item 1 protein must be a number.');
      expect(row.saved, isEmpty);
      await _type(tester, 'itemPro0', ['1', '12']);
      expect(await _row(tester, 0), ['48', '12', '', '']);
      await _leaveField(tester);
      await _save(tester);
      final a = row.saved.single.analysis;
      expect(_totalsOf(a), [48, 12, 0, 0]);
      expect(_itemsOf(a), [
        ['Shake', 48, 12, 0, 0]
      ]);
    });

    testWidgets('the protein typo in the totals over the row Add item made, '
        'then 12 typed into the row, into the row named first, or into the '
        'total: 48 every way, not 88', (tester) async {
      await threeWays(
        tester,
        setUp: () async {
          final dao = await _open(tester);
          await tester.tap(_key('addItemRow'));
          await tester.pump();
          await _type(tester, 'editorProtein', ['10']);
          expect(_totals(tester), ['40', '10', '', '']);
          await _leaveField(tester);
          await _type(tester, 'editorProtein', ['1', '1.', '1..']);
          expect(_totals(tester), ['0', '1..', '', '']);
          return dao;
        },
        field: 1,
        keystrokes: ['1', '12'],
        name: 'Shake',
        row: ['48', '12', '', ''],
        stored: [48, 12, 0, 0],
      );
    });

    testWidgets('macros typed first, 10 / 60 / 3 (307 kcal): carbs "6..0" read '
        '67 kcal while they stand, Save names them, and 60 typed again is '
        '307', (tester) async {
      final dao = await _open(tester);
      await _type(tester, 'editorProtein', ['10']);
      await _type(tester, 'editorCarbs', ['60']);
      await _type(tester, 'editorFat', ['3']);
      expect(_totals(tester), ['307', '10', '60', '3']);
      await _type(tester, 'editorCarbs', ['6', '6.', '6..', '6..0']);
      expect(_totals(tester), ['67', '10', '6..0', '3']);
      await _leaveField(tester);
      await _save(tester);
      _expectNamed('Carbs must be a number.');
      expect(dao.saved, isEmpty);
      await _type(tester, 'editorCarbs', ['6', '60']);
      expect(_totals(tester), ['307', '10', '60', '3']);
      await _leaveField(tester);
      await _save(tester);
      expect(_totalsOf(dao.saved.single.analysis), [307, 10, 60, 3]);
    });

    testWidgets('a label typed by hand, its calories cleared, then protein 10 '
        'typed as 12: the calories are filled from the macros as they stand, '
        '315, and the old 10 typed back leaves them blank (R1c)',
        (tester) async {
      Future<FakeDao> label() async {
        final dao = await _open(tester);
        await tester.tap(_key('addItemRow'));
        await tester.pump();
        for (final (k, v) in [
          ('editorCalories', '320'),
          ('editorProtein', '10'),
          ('editorCarbs', '60'),
          ('editorFat', '3'),
        ]) {
          await _type(tester, k, [v]);
        }
        await _type(tester, 'editorCalories', ['']);
        expect(_totals(tester), ['', '10', '60', '3']);
        return dao;
      }

      // 12 × 4 + 60 × 4 + 3 × 9: not 0 + 2 × 4 = 8.
      await threeWays(
        tester,
        setUp: label,
        field: 1,
        keystrokes: ['1', '12'],
        row: ['315', '12', '60', '3'],
        stored: [315, 12, 60, 3],
      );
      // Every keystroke from the baseline: the old text typed back leaves
      // the calories as they were, blank.
      await tester.pumpWidget(const SizedBox());
      await label();
      await _leaveField(tester);
      await _type(tester, 'editorProtein', ['1', '12', '10']);
      expect(_totals(tester), ['', '10', '60', '3']);
    });
  });

  // A row that came with the meal (a stored meal's, a describe preview's)
  // is an item while it is in the form, even with nothing in it: a stored
  // item that has its name only, its name cleared, is still that item. A
  // number typed into it, or a total typed over it, gives what it gives
  // with the name kept, and Save stores the same. Only a row Add item made
  // is no item while it is blank.
  group('an item whose name is cleared is still the item', () {
    /// The editor on a describe preview: [analysis] as the AI wrote it.
    Future<FakeDao> preview(
        WidgetTester tester, Map<String, dynamic> analysis) async {
      await tester.pumpWidget(const SizedBox());
      final dao = FakeDao();
      await pumpApp(
        tester,
        MealEditorScreen(
          dao: dao,
          now: _clock,
          newMealSource: MealSource.manualText,
          initialAnalysis: analysis,
        ),
        size: const Size(390, 2400),
      );
      return dao;
    }

    /// The one item's mark of the user's numbers, as stored: null when
    /// there is none.
    Object? markOf(Map<String, dynamic> analysis) =>
        ((analysis['food_items'] as List).first as Map)['user']?['n'];

    testWidgets('a stored meal of 500 / 20 / 30 / 10 over a name-only item: '
        'its calories typed as 450 give 450 / 20 / 30 / 10 with the name '
        'cleared, as with it kept (was 450 / 0 / 0 / 0)', (tester) async {
      final seen = <String, List<Object?>>{};
      for (final way in ['cleared', 'kept']) {
        await tester.pumpWidget(const SizedBox());
        final dao = await _open(tester,
            meal: _meal([500, 20, 30, 10], [
              {'name': 'Soup'}
            ]));
        if (way == 'cleared') {
          await tester.enterText(_key('itemName0'), '');
          await tester.pump();
        }
        await _type(tester, 'itemCal0', ['4', '45', '450']);
        expect(await _row(tester, 0), ['450', '20', '30', '10'], reason: way);
        expect(_totals(tester), ['450', '20', '30', '10'], reason: way);
        if (way == 'cleared') {
          await tester.enterText(_key('itemName0'), 'Soup');
          await tester.pump();
        }
        await _leaveField(tester);
        await _save(tester);
        final a = _saved(dao);
        expect(_totalsOf(a), [450, 20, 30, 10], reason: way);
        expect(_itemsOf(a), [
          ['Soup', 450, 20, 30, 10]
        ], reason: way);
        expect(markOf(a), [450, 20, 30, 10], reason: way);
        seen[way] = [_totalsOf(a), a['food_items']];
      }
      expect(seen['cleared'], seen['kept']);
    });

    testWidgets('two name-only items under 500 / 20 / 30: the first one\'s '
        'name cleared, 300 typed into it: 550, as with the name kept (was '
        '800)', (tester) async {
      final seen = <String, List<Object?>>{};
      for (final way in ['cleared', 'kept']) {
        await tester.pumpWidget(const SizedBox());
        final dao = await _open(tester,
            meal: _meal([500, 20, 30, null], [
              {'name': 'Soup'},
              {'name': 'Bread'},
            ]));
        if (way == 'cleared') {
          await tester.enterText(_key('itemName0'), '');
          await tester.pump();
        }
        await _type(tester, 'itemCal0', ['3', '30', '300']);
        expect(await _row(tester, 0), ['300', '10', '15', ''], reason: way);
        expect(await _row(tester, 1), ['250', '10', '15', ''], reason: way);
        expect(_totals(tester), ['550', '20', '30', '0'], reason: way);
        if (way == 'cleared') {
          await tester.enterText(_key('itemName0'), 'Soup');
          await tester.pump();
        }
        await _leaveField(tester);
        await _save(tester);
        final a = _saved(dao);
        expect(_totalsOf(a), [550, 20, 30, 0], reason: way);
        expect(_itemsOf(a), [
          ['Soup', 300, 10, 15, 0],
          ['Bread', 250, 10, 15, 0],
        ], reason: way);
        seen[way] = [_totalsOf(a), a['food_items']];
      }
      expect(seen['cleared'], seen['kept']);
    });

    testWidgets('a describe preview of 600 / 25 / 70 / 20 over a name-only '
        'item: its name cleared, 30 g of protein typed into it give 600 / '
        '30 / 70 / 20, as with the name kept (was 120 / 30 / 0 / 0)',
        (tester) async {
      final seen = <String, List<Object?>>{};
      for (final way in ['cleared', 'kept']) {
        final dao = await preview(tester, {
          'is_food': true,
          'meal_description': 'Pizza',
          'total_calories': 600,
          'total_protein_g': 25,
          'total_carbs_g': 70,
          'total_fat_g': 20,
          'food_items': [
            {'name': 'Pizza'}
          ],
        });
        if (way == 'cleared') {
          await tester.enterText(_key('itemName0'), '');
          await tester.pump();
        }
        await openItemRow(tester, 0);
        await _type(tester, 'itemPro0', ['3', '30']);
        // The protein typed into a field that showed nothing is the
        // user's: the preview's calories stay (as hand entry's rule says).
        expect(await _row(tester, 0), ['600', '30', '70', '20'], reason: way);
        expect(_totals(tester), ['600', '30', '70', '20'], reason: way);
        if (way == 'cleared') {
          await tester.enterText(_key('itemName0'), 'Pizza');
          await tester.pump();
        }
        await _leaveField(tester);
        await _save(tester);
        final a = dao.saved.single.analysis;
        expect(_totalsOf(a), [600, 30, 70, 20], reason: way);
        expect(_itemsOf(a), [
          ['Pizza', 600, 30, 70, 20]
        ], reason: way);
        seen[way] = [_totalsOf(a), a['food_items']];
      }
      expect(seen['cleared'], seen['kept']);
    });

    testWidgets('a describe preview with no fat: its item\'s name cleared, '
        'the fat typed into the total goes into the item at once, and the '
        'protein typed into it then moves the calories: 620, as with the '
        'name kept', (tester) async {
      for (final way in ['cleared', 'kept']) {
        final dao = await preview(tester, {
          'is_food': true,
          'meal_description': 'Pizza',
          'total_calories': 600,
          'total_protein_g': 25,
          'total_carbs_g': 70,
          'food_items': [
            {'name': 'Pizza'}
          ],
        });
        if (way == 'cleared') {
          await tester.enterText(_key('itemName0'), '');
          await tester.pump();
        }
        await _type(tester, 'editorFat', ['20']);
        // The item takes the meal's numbers and the fat: it is the item.
        expect(await _row(tester, 0), ['600', '25', '70', '20'], reason: way);
        await _leaveField(tester);
        await _type(tester, 'itemPro0', ['3', '30']);
        expect(await _row(tester, 0), ['620', '30', '70', '20'], reason: way);
        expect(_totals(tester), ['620', '30', '70', '20'], reason: way);
        if (way == 'cleared') {
          await tester.enterText(_key('itemName0'), 'Pizza');
          await tester.pump();
        }
        await _leaveField(tester);
        await _save(tester);
        final a = dao.saved.single.analysis;
        expect(_totalsOf(a), [620, 30, 70, 20], reason: way);
        expect(_itemsOf(a), [
          ['Pizza', 620, 30, 70, 20]
        ], reason: way);
      }
    });

    testWidgets('such an item left blank is still dropped at Save, and a '
        'name cleared and typed back leaves the form as it was',
        (tester) async {
      final dao = await _open(tester,
          meal: _meal([500, 20, 30, 10], [
            {'name': 'Soup'},
            _item('Bread', 100, 4, 20, 1),
          ]));
      await tester.enterText(_key('itemName0'), '');
      await tester.pump();
      expect(_unsaved(tester), isTrue);
      await tester.enterText(_key('itemName0'), 'Soup');
      await tester.pump();
      expect(_unsaved(tester), isFalse);
      expect(_totals(tester), ['500', '20', '30', '10']);
      // Cleared and saved: the blank row goes, the meal's totals stay.
      await tester.enterText(_key('itemName0'), '');
      await tester.pump();
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_itemsOf(a), [
        ['Bread', 100, 4, 20, 1]
      ]);
      expect(_totalsOf(a), [500, 20, 30, 10]);
    });

    testWidgets('a label whose fat is not a number went into the row; 3 g '
        'typed into the total fat replace it, the total stays 3 once the '
        'edit is over, and Save stores 3 (R3e)', (tester) async {
      final dao = await _open(tester);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      for (final (k, v) in [
        ('editorCalories', '320'),
        ('editorProtein', '10'),
        ('editorCarbs', '60'),
        ('editorFat', '3x'),
      ]) {
        await _type(tester, k, [v]);
      }
      await tester.enterText(_key('itemName0'), 'Bar');
      await tester.pump();
      expect(await _row(tester, 0), ['320', '10', '60', '3x']);
      expect(_totals(tester), ['320', '10', '60', '0']);
      await _type(tester, 'editorFat', ['3']);
      expect(await _row(tester, 0), ['320', '10', '60', '3']);
      expect(_totals(tester), ['320', '10', '60', '3']);
      await _leaveField(tester);
      expect(_totals(tester), ['320', '10', '60', '3']);
      await _save(tester);
      final a = dao.saved.single.analysis;
      expect(_totalsOf(a), [320, 10, 60, 3]);
      expect(_itemsOf(a), [
        ['Bar', 320, 10, 60, 3]
      ]);
      // Calories with nothing to scale from: a row whose kcal is not a
      // number takes its share too.
      await tester.pumpWidget(const SizedBox());
      await _open(tester,
          meal: _meal([0, 0, 0, 0], [
            {'name': 'Soup'},
            {'name': 'Bread'},
          ]));
      await openItemRow(tester, 1);
      await _type(tester, 'itemCal1', ['abc']);
      await _leaveField(tester);
      await _type(tester, 'editorCalories', ['100']);
      expect(await _row(tester, 0), ['50', '', '', '']);
      expect(await _row(tester, 1), ['50', '', '', '']);
      await _leaveField(tester);
      expect(_totals(tester), ['100', '0', '0', '0']);
    });

    // The meal's numbers went with the row removed: the totals left hold
    // none, so they are typed by hand again, though a row that came with
    // the meal is still an item.
    Future<FakeDao> soupAndBread(WidgetTester tester, String way) async {
      await tester.pumpWidget(const SizedBox());
      final dao = await _open(tester,
          meal: _meal([100, 4, 20, 1], [
            {'name': 'Soup'},
            _item('Bread', 100, 4, 20, 1),
          ]));
      if (way == 'cleared') {
        await tester.enterText(_key('itemName0'), '');
        await tester.pump();
      }
      return dao;
    }

    Future<void> label(WidgetTester tester, List<String> keys) async {
      const values = {
        'editorCalories': '320',
        'editorProtein': '10',
        'editorCarbs': '60',
        'editorFat': '3',
      };
      for (final k in keys) {
        await _type(tester, k, [values[k]!]);
      }
    }

    Future<void> nameAndSave(
        WidgetTester tester, FakeDao dao, String way, List<num> stored) async {
      if (way == 'cleared') {
        await tester.enterText(_key('itemName0'), 'Soup');
        await tester.pump();
      }
      await _leaveField(tester);
      await _save(tester);
      final a = _saved(dao);
      expect(_totalsOf(a), stored, reason: way);
      expect(_itemsOf(a), [
        ['Soup', ...stored]
      ], reason: way);
      expect(markOf(a), stored, reason: way);
    }

    testWidgets('Soup (its name only) and Bread 100 / 4 / 20 / 1, Bread '
        'removed: a label typed into the totals keeps every number, 320 / '
        '10 / 60 / 3, with Soup\'s name cleared or kept (was 627)',
        (tester) async {
      for (final way in ['cleared', 'kept']) {
        final dao = await soupAndBread(tester, way);
        await tapRemoveItem(tester, 1);
        await tester.pump();
        expect(_totals(tester), ['0', '0', '0', '0'], reason: way);
        await label(tester,
            ['editorCalories', 'editorProtein', 'editorCarbs', 'editorFat']);
        expect(await _row(tester, 0), ['320', '10', '60', '3'], reason: way);
        expect(_totals(tester), ['320', '10', '60', '3'], reason: way);
        await nameAndSave(tester, dao, way, [320, 10, 60, 3]);
      }
      // Macros first: they fill the calories with 4 / 4 / 9, as on a new
      // meal.
      final dao = await soupAndBread(tester, 'kept');
      await tapRemoveItem(tester, 1);
      await tester.pump();
      await label(tester, ['editorProtein', 'editorCarbs', 'editorFat']);
      expect(await _row(tester, 0), ['307', '10', '60', '3']);
      expect(_totals(tester), ['307', '10', '60', '3']);
      await nameAndSave(tester, dao, 'kept', [307, 10, 60, 3]);
    });

    testWidgets('the same with the keyboard up over Remove: the label\'s '
        'calories half typed, or Soup\'s own calories typed and cleared '
        'again; the totals Remove leaves hold no number either way',
        (tester) async {
      // The total's edit goes on over Soup alone, typed by hand.
      for (final way in ['cleared', 'kept']) {
        final dao = await soupAndBread(tester, way);
        await _type(tester, 'editorCalories', ['3']);
        await tapRemoveItem(tester, 1);
        await tester.pump();
        expect(_hasFocus(tester, 'editorCalories'), isTrue, reason: way);
        await _type(tester, 'editorCalories', ['32', '320']);
        await label(tester, ['editorProtein', 'editorCarbs', 'editorFat']);
        expect(await _row(tester, 0), ['320', '10', '60', '3'], reason: way);
        expect(_totals(tester), ['320', '10', '60', '3'], reason: way);
        await nameAndSave(tester, dao, way, [320, 10, 60, 3]);
      }
      // Soup's calories typed while Bread goes, then cleared: the totals
      // are as Remove alone leaves them.
      final dao = await soupAndBread(tester, 'kept');
      await openItemRow(tester, 0);
      await _type(tester, 'itemCal0', ['5']);
      await tapRemoveItem(tester, 1);
      await tester.pump();
      expect(_hasFocus(tester, 'itemCal0'), isTrue);
      await _type(tester, 'itemCal0', ['']);
      expect(_totals(tester), ['0', '0', '0', '0']);
      await _leaveField(tester);
      await label(tester,
          ['editorCalories', 'editorProtein', 'editorCarbs', 'editorFat']);
      expect(await _row(tester, 0), ['320', '10', '60', '3']);
      expect(_totals(tester), ['320', '10', '60', '3']);
      await nameAndSave(tester, dao, 'kept', [320, 10, 60, 3]);
    });

    testWidgets('a describe preview over one name-only item: a label typed '
        'with no totals keeps every number (with totals, the AI\'s numbers '
        'are the meal\'s, as in a meal with no items)', (tester) async {
      final dao = await preview(tester, {
        'is_food': true,
        'meal_description': 'Pizza',
        'food_items': [
          {'name': 'Pizza'}
        ],
      });
      await label(tester,
          ['editorCalories', 'editorProtein', 'editorCarbs', 'editorFat']);
      expect(await _row(tester, 0), ['320', '10', '60', '3']);
      expect(_totals(tester), ['320', '10', '60', '3']);
      await _leaveField(tester);
      await _save(tester);
      final a = dao.saved.single.analysis;
      expect(_totalsOf(a), [320, 10, 60, 3]);
      expect(_itemsOf(a), [
        ['Pizza', 320, 10, 60, 3]
      ]);
    });

    testWidgets('a stored item never takes totals typed by hand when it is '
        'renamed: 500 kcal over a name-only Soup, the protein total typed '
        '"1" and back to "0", Soup renamed: Soup holds no number of the '
        'user\'s', (tester) async {
      for (final way in ['renamed', 'cleared and named']) {
        await tester.pumpWidget(const SizedBox());
        final dao = await _open(tester,
            meal: _meal([500, 0, 0, 0], [
              {'name': 'Soup'}
            ]));
        if (way == 'cleared and named') {
          await tester.enterText(_key('itemName0'), '');
          await tester.pump();
        }
        await _type(tester, 'editorProtein', ['1', '0']);
        await _leaveField(tester);
        expect(_totals(tester), ['500', '0', '0', '0'], reason: way);
        await tester.enterText(_key('itemName0'), 'Soup bowl');
        await tester.pump();
        expect(await _row(tester, 0), ['', '', '', ''], reason: way);
        expect(_totals(tester), ['500', '0', '0', '0'], reason: way);
        await _leaveField(tester);
        await _save(tester);
        final a = _saved(dao);
        expect(_totalsOf(a), [500, 0, 0, 0], reason: way);
        expect(_itemsOf(a), [
          ['Soup bowl', 0, 0, 0, 0]
        ], reason: way);
        expect(markOf(a), isNull, reason: way);
      }
    });
  });

  group('the editor\'s own writes never link, and an edit under way starts '
      'again from them (R4, P5)', () {
    /// A write that lands while the editor is open: a restaurant lookup's
    /// numbers.
    Future<void> lookupLands(FakeDao dao) async {
      final snap = (await dao.mealSnapshot(1))!;
      expect(
          await dao.applyAssist(1, expectedRaw: snap.rawAnalysis, analysis: {
            ...snap.meal.analysis,
            'total_calories': 500,
            'total_protein_g': 54,
            'total_carbs_g': 44,
            'total_fat_g': 10,
            'food_items': [
              _item(_chicken, 300, 50, 0, 10),
              _item(_rice, 200, 4, 44, 0),
            ],
          }),
          isTrue);
    }

    testWidgets('a Save conflict: the field keeps the focus through the '
        'reload, and the next keystroke scales the meal shown now',
        (tester) async {
      final dao = await _open(tester, meal: _bowl());
      await lookupLands(dao);
      await _type(tester, 'editorCalories', ['520']);
      await _save(tester);
      expect(_key('editorSaveConflict'), findsOneWidget);
      await tester.tap(_key('editorSaveConflictOk'));
      await tester.pumpAndSettle();
      // The newer meal, exactly as stored: showing it linked nothing.
      expect(_totals(tester), ['500', '54', '44', '10']);
      expect(await _row(tester, 0), ['300', '50', '0', '10']);
      expect(await _row(tester, 1), ['200', '4', '44', '0']);
      expect(_hasFocus(tester, 'editorCalories'), isTrue);
      // Its caret is at the end of the number shown now.
      expect(_field(tester, 'editorCalories').controller!.selection,
          const TextSelection.collapsed(offset: 3));

      await _type(tester, 'editorCalories', ['1000']);
      // Twice the newer meal, not 1000 / 482 of the older one.
      expect(await _row(tester, 0), ['600', '100', '0', '20']);
      expect(await _row(tester, 1), ['400', '8', '88', '0']);
      expect(_totals(tester), ['1000', '108', '88', '20']);
    });

    testWidgets('a Save refused while a total is half typed: the edit goes '
        'on from where it began, and the old number typed back restores '
        'the form', (tester) async {
      final dao = await _open(tester, meal: _bowl());
      await _type(tester, 'editorCalories', ['6', '60']);
      // The errors go in above the totals: the field is drawn anew, and
      // the next keystroke brings the focus back to it.
      await _saveRefused(tester, dao);
      await _type(tester, 'editorCalories', ['600']);
      // 600 / 482 of the meal, not 600 / 60 of the half-typed one.
      expect(await _row(tester, 0), ['309', '57.3', '0', '6.2']);
      expect(await _row(tester, 1), ['291', '5', '63.5', '0']);
      expect(_totals(tester), ['600', '62.3', '63.5', '6.2']);
      await _type(tester, 'editorCalories', ['482']);
      expect(await _row(tester, 0), ['248', '46', '0', '5']);
      expect(await _row(tester, 1), ['234', '4', '51', '0']);
      expect(_totals(tester), ['482', '50', '51', '5']);
      expect(_unsaved(tester), isFalse);
    });

    testWidgets('a Save refused while the total typed is not yet the items\' '
        'sum: it shows their sum, and the edit begins again from it',
        (tester) async {
      final dao = await _open(tester, meal: _bowl());
      // 600.5 kcal: the items add up to 601.
      await _type(tester, 'editorCalories', ['600.5']);
      await _saveRefused(tester, dao);
      expect(_text(tester, 'editorCalories'), '601');
      // Typed away and back to 601: the rows are as the Save left them.
      // (From the stored 482, 601 scales the chicken's protein to 57.4 g.)
      await _type(tester, 'editorCalories', ['60', '601']);
      expect(await _row(tester, 0), ['309', '57.3', '0', '6.2']);
      expect(await _row(tester, 1), ['292', '5', '63.5', '0']);
      expect(_totals(tester), ['601', '62.3', '63.5', '6.2']);
    });

    // A total drawn anew by the errors of a refused Save cannot say the
    // focus left it. Its edit goes on when the focus comes back, but not
    // once a row was named meanwhile: the row is an item now, and the
    // total typed again is the item's.
    for (final (title, totalKey, typed, refuse, fixed, stored) in [
      (
        'Calories over the bound refused, the row named, the calories '
            'fixed',
        'editorCalories',
        ['2', '25', '250', '2500', '25000'],
        false,
        '2500',
        [2500, 0, 0, 0],
      ),
      (
        'Calories left blank, Save refused for the description, the row '
            'named, Calories typed',
        'editorCalories',
        ['3', ''],
        true,
        '320',
        [320, 0, 0, 0],
      ),
      // Protein filled the calories as it was typed (4 a gram), and gave
      // them back at 2500 g: over the bound, nothing links.
      (
        'Protein over the bound refused, the row named, the protein fixed',
        'editorProtein',
        ['2', '25', '250', '2500'],
        false,
        '25',
        [100, 25, 0, 0],
      ),
    ]) {
      testWidgets('$title: Save stores the item with the totals typed, and '
          'totals that are its sums', (tester) async {
        final dao = await _open(tester);
        await tester.tap(_key('addItemRow'));
        await tester.pump();
        await _type(tester, totalKey, typed);
        if (refuse) {
          await _saveRefused(tester, dao);
        } else {
          await _save(tester);
          expect(dao.saved, isEmpty);
          expect(_key('editorErrors'), findsOneWidget);
        }
        await tester.enterText(_key('itemName0'), 'Pizza');
        await tester.pump();
        await _type(tester, totalKey, [fixed]);
        expect(await _row(tester, 0), [
          '${stored[0]}',
          if (totalKey == 'editorProtein') '${stored[1]}' else '',
          '',
          '',
        ]);
        await _leaveField(tester);
        expect(_totals(tester), [for (final n in stored) '$n']);
        await _save(tester);
        final a = dao.saved.single.analysis;
        expect(_totalsOf(a), stored);
        expect(_itemsOf(a), [
          ['Pizza', ...stored]
        ]);
        _expectTotalsAreSums(a);
      });
    }

    testWidgets('a meal changed elsewhere while a total has the focus: the '
        'form shows it, and the edit starts from it', (tester) async {
      final changed = ValueNotifier<int>(0);
      addTearDown(changed.dispose);
      final dao = await _open(tester, meal: _bowl(), mealsChanged: changed);
      await tester.showKeyboard(_key('editorProtein'));
      await tester.pump();
      await lookupLands(dao);
      changed.value++;
      await tester.pumpAndSettle();
      expect(_totals(tester), ['500', '54', '44', '10']);
      expect(_hasFocus(tester, 'editorProtein'), isTrue);
      // 54 → 108 g: every item's protein doubles, and each item's kcal
      // moves by its own change × 4.
      await _type(tester, 'editorProtein', ['108']);
      expect(await _row(tester, 0), ['500', '100', '0', '10']);
      expect(await _row(tester, 1), ['216', '8', '44', '0']);
      expect(_totals(tester), ['716', '108', '44', '10']);
    });

    testWidgets('a newer meal shown starts the empty-field rule over: its '
        'numbers are the meal\'s, not the user\'s', (tester) async {
      final changed = ValueNotifier<int>(0);
      addTearDown(changed.dispose);
      // Stored with calories only; a breakdown typed in would be the
      // user's and leave the calories alone.
      final dao = await _open(tester,
          meal: _meal([350, 0, 0, 0]), mealsChanged: changed);
      // A lookup gives it a breakdown while the editor is open.
      final snap = (await dao.mealSnapshot(1))!;
      await dao.applyAssist(1, expectedRaw: snap.rawAnalysis, analysis: {
        ...snap.meal.analysis,
        'total_calories': 400,
        'total_protein_g': 30,
        'total_carbs_g': 40,
        'total_fat_g': 8,
      });
      changed.value++;
      await tester.pumpAndSettle();
      expect(_totals(tester), ['400', '30', '40', '8']);
      // The meal has a breakdown now: 5 g more protein is 20 kcal more.
      await _type(tester, 'editorProtein', ['35']);
      expect(_totals(tester), ['420', '35', '40', '8']);
    });

    testWidgets('Use my numbers: the numbers written are shown as stored, '
        'and the next edit starts from them', (tester) async {
      final dao = FakeDao()
        ..seed(foodMeal(
          id: 2,
          date: '2026-12-02',
          source: MealSource.appManual,
          items: [
            foodItem('Oatmeal (~250 g)', 350, p: 12, c: 50, f: 14),
            foodItem('Oat milk latte', 190, p: 4, c: 24, f: 8),
          ],
        ))
        ..seed(foodMeal(
          id: 1,
          date: '2026-12-04',
          description: 'Oatmeal and a latte',
          items: [
            foodItem('Oatmeal (~260 g)', 300, p: 10, c: 45, f: 8),
            foodItem('Oat milk latte', 150, p: 3, c: 18, f: 6),
          ],
        ));
      final usual = await makeUsualFoods(dao, clock: _clock);
      await pumpApp(
        tester,
        MealEditorScreen(
            dao: dao, meal: dao.byId(1), now: _clock, usual: usual),
        size: const Size(390, 2400),
      );
      // A total has the focus when Use is tapped.
      await tester.showKeyboard(_key('editorCalories'));
      await tester.pump();
      await tester.tap(_key('usualUseMine'));
      await tester.pumpAndSettle();
      // Exactly the numbers Use wrote: 350 kcal with the owner's 12 g of
      // protein, not the AI's 10 g scaled by 350 / 300.
      expect(_totals(tester), ['540', '16', '74', '22']);
      expect(await _row(tester, 0), ['350', '12', '50', '14']);
      expect(await _row(tester, 1), ['190', '4', '24', '8']);
      expect(_unsaved(tester), isFalse);

      // Twice the meal as written, not 1080 / 450 of the AI's.
      await _type(tester, 'editorCalories', ['1080']);
      expect(await _row(tester, 0), ['700', '24', '100', '28']);
      expect(await _row(tester, 1), ['380', '8', '48', '16']);
      expect(_totals(tester), ['1080', '32', '148', '44']);
    });

    testWidgets('a card arriving above the totals takes the field being '
        'typed off the page: its edit still ends, at the next field',
        (tester) async {
      final dao = FakeDao()
        ..seed(foodMeal(
          id: 2,
          date: '2026-12-02',
          source: MealSource.appManual,
          items: [
            foodItem('Oatmeal (~250 g)', 350, p: 12, c: 50, f: 14),
            foodItem('Oat milk latte', 190, p: 4, c: 24, f: 8),
          ],
        ))
        ..seed(foodMeal(
          id: 1,
          date: '2026-12-04',
          description: 'Oatmeal and a latte',
          items: [
            foodItem('Oatmeal (~260 g)', 300, p: 10, c: 45, f: 8),
            foodItem('Oat milk latte', 150, p: 3, c: 18, f: 6),
          ],
        ));
      SharedPreferences.setMockInitialValues({});
      final usual = _LateOfferUsual(dao,
          UsualChoices(await SharedPreferences.getInstance(), clock: _clock));
      await pumpApp(
        tester,
        MealEditorScreen(
            dao: dao, meal: dao.byId(1), now: _clock, usual: usual),
        size: const Size(390, 2400),
      );
      expect(_key('usualOfferCard'), findsNothing);
      // 450 → 500.4 kcal: the items are whole and add up to 500.
      await _type(tester, 'editorCalories', ['500.4']);
      expect(_totals(tester), ['500.4', '14.4', '70', '15.6']);

      // The offer arrives: the card goes in above the form's fields, and
      // the field that had the focus is drawn anew without it. It never
      // says the focus left.
      usual.arrives.complete();
      await tester.pumpAndSettle();
      expect(_key('usualOfferCard'), findsOneWidget);
      expect(_text(tester, 'editorCalories'), '500.4');

      // The next number field tapped ends that edit: the total shows the
      // items' sum, and the new edit starts from it.
      await tester.showKeyboard(_key('editorProtein'));
      await tester.pump();
      expect(_totals(tester), ['500', '14.4', '70', '15.6']);
      expect(await _row(tester, 0), ['333', '11.1', '50', '8.9']);
      expect(await _row(tester, 1), ['167', '3.3', '20', '6.7']);
    });

    testWidgets('a note\'s answer fills the form as the AI wrote it, and '
        'Undo with a total focused: the edit starts from the form put back',
        (tester) async {
      final executor = FakeExecutor()
        ..nextNoteOutcome = const MealNoteOutcome(
            reply: MealCorrected(MealCorrectionProposal(
          changed: {
            1: MealCorrectionItem(
                name: 'Steamed rice (~90 g)',
                calories: 117,
                protein: 2,
                carbs: 25.5,
                fat: 0),
          },
          reason: 'Halved the rice.',
        )));
      await _open(tester, meal: _bowl(), noteCorrector: executor);
      await tester.enterText(_key('mealNoteField'), 'only half the rice');
      await tester.pump();
      await tester.tap(_key('mealNoteSend'));
      await tester.pumpAndSettle();
      // The AI's numbers as it gave them, and the totals their sums.
      expect(await _row(tester, 1), ['117', '2', '25.5', '0']);
      expect(await _row(tester, 0), ['248', '46', '0', '5']);
      expect(_totals(tester), ['365', '48', '25.5', '5']);

      // A total takes the focus, nothing is typed, and Undo is tapped.
      await tester.showKeyboard(_key('editorCalories'));
      await tester.pump();
      await tester.ensureVisible(_key('mealNoteUndo'));
      await tester.pump();
      await tester.tap(_key('mealNoteUndo'));
      await tester.pumpAndSettle();
      expect(_totals(tester), ['482', '50', '51', '5']);
      expect(_hasFocus(tester, 'editorCalories'), isTrue);
      // Twice the meal put back, not 964 / 365 of the note's.
      await _type(tester, 'editorCalories', ['964']);
      expect(await _row(tester, 0), ['496', '92', '0', '10']);
      expect(await _row(tester, 1), ['468', '8', '102', '0']);
      expect(_totals(tester), ['964', '100', '102', '10']);
    });

    testWidgets('Add item with a total focused: the total then typed is '
        'the new row\'s too', (tester) async {
      // A new meal: the keyboard stays up over Add item.
      await _open(tester);
      await _type(tester, 'editorCalories', ['450']);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_hasFocus(tester, 'editorCalories'), isTrue);
      expect(await _row(tester, 0), ['450', '', '', '']);
      await _type(tester, 'editorCalories', ['900']);
      expect(await _row(tester, 0), ['900', '', '', '']);
      expect(_totals(tester), ['900', '0', '0', '0']);

      // A stored meal: the blank new row changes no number, the total
      // being typed stays as typed, and the edit goes on from the meal as
      // it was before the typing began: 1200 then is what Add item first
      // and 1200 gives, not twice the half-typed 599.6.
      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: _bowl());
      await _type(tester, 'editorCalories', ['599.6']);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_totals(tester), ['599.6', '62.2', '63.4', '6.2']);
      expect(_hasFocus(tester, 'editorCalories'), isTrue);
      expect(_field(tester, 'editorCalories').controller!.selection,
          const TextSelection.collapsed(offset: 5));
      await _type(tester, 'editorCalories', ['1200']);
      expect(await _row(tester, 0), ['617', '114.5', '0', '12.4']);
      expect(await _row(tester, 1), ['583', '10', '127', '0']);
      expect(await _row(tester, 2), ['', '', '', '']);
      expect(_totals(tester), ['1200', '124.5', '127', '12.4']);
      // The old value typed back: the meal as stored, and no change.
      await _type(tester, 'editorCalories', ['482']);
      expect(await _row(tester, 0), ['248', '46', '0', '5']);
      expect(await _row(tester, 1), ['234', '4', '51', '0']);
      expect(_totals(tester), ['482', '50', '51', '5']);
      expect(_unsaved(tester), isFalse);
    });

    testWidgets('Remove with a total focused: the total then typed scales '
        'the rows that are left', (tester) async {
      await _open(tester, meal: _bowl());
      await tester.showKeyboard(_key('editorCalories'));
      await tester.pump();
      await tapRemoveItem(tester, 0);
      await tester.pump();
      expect(_totals(tester), ['234', '4', '51', '0']);
      expect(_hasFocus(tester, 'editorCalories'), isTrue);
      await _type(tester, 'editorCalories', ['468']);
      expect(await _row(tester, 0), ['468', '8', '102', '0']);
      expect(_totals(tester), ['468', '8', '102', '0']);

      // The last row removed while 468 is typed: the totals are typed by
      // hand again, the 468 as typed and the zeros the removal left, as
      // when the row goes before the typing begins.
      await tapRemoveItem(tester, 0);
      await tester.pump();
      expect(_totals(tester), ['468', '0', '0', '0']);
      await _type(tester, 'editorCalories', ['400']);
      await _type(tester, 'editorProtein', ['30']);
      expect(_totals(tester), ['400', '30', '0', '0']);
    });

    testWidgets('the last food removed with an empty row left: the totals '
        'are typed by hand again', (tester) async {
      await _open(tester, meal: _bowl());
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tapRemoveItem(tester, 0);
      await tester.pump();
      await tapRemoveItem(tester, 0);
      await tester.pump();
      // Only the empty row is left, and it is no item.
      expect(await _row(tester, 0), ['', '', '', '']);
      expect(_totals(tester), ['0', '0', '0', '0']);
      // A label typed over the zeros keeps every number.
      await _type(tester, 'editorCalories', ['400']);
      await _type(tester, 'editorProtein', ['30']);
      await _type(tester, 'editorFat', ['12']);
      expect(_totals(tester), ['400', '30', '0', '12']);
    });

    testWidgets('Add item while a total is half typed: the total typed on is '
        'what Add item first and the total give', (tester) async {
      await _open(tester, meal: _bowl());
      await _type(tester, 'editorCalories', ['6']);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_hasFocus(tester, 'editorCalories'), isTrue);
      await _type(tester, 'editorCalories', ['60', '600']);
      expect(await _row(tester, 0), ['309', '57.3', '0', '6.2']);
      expect(await _row(tester, 1), ['291', '5', '63.5', '0']);
      expect(await _row(tester, 2), ['', '', '', '']);
      expect(_totals(tester), ['600', '62.3', '63.5', '6.2']);
    });

    testWidgets('Add item or Remove while an item\'s number is half typed: '
        'the edit goes on from the meal as it was before the typing began, '
        'and the old number typed back gives the form Add item or Remove '
        'alone gives', (tester) async {
      // Add item after "3": then "300" is what Add item first and "300"
      // give, not 100 times the half-typed row.
      await _open(tester, meal: _plate());
      await _type(tester, 'itemCal1', ['3']);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_hasFocus(tester, 'itemCal1'), isTrue);
      await _type(tester, 'itemCal1', ['30', '300']);
      expect(await _row(tester, 0), ['350', '23.3', '40.8', '11.7']);
      expect(await _row(tester, 1), ['300', '20', '35', '10']);
      expect(await _row(tester, 2), ['', '', '', '']);
      expect(_totals(tester), ['650', '43.3', '75.8', '21.7']);
      // Add item alone changes no number: the meal as stored.
      await _type(tester, 'itemCal1', ['250']);
      expect(await _row(tester, 0), ['350', '', '', '']);
      expect(await _row(tester, 1), ['250', '', '', '']);
      expect(_totals(tester), ['600', '40', '70', '20']);
      expect(_unsaved(tester), isFalse);

      // Remove after "3": the rice goes on from its share of the totals.
      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: _plate());
      await _type(tester, 'itemCal1', ['3']);
      await tapRemoveItem(tester, 0);
      await tester.pump();
      expect(_hasFocus(tester, 'itemCal0'), isTrue);
      await _type(tester, 'itemCal0', ['30', '300']);
      expect(await _row(tester, 0), ['300', '20', '35', '10']);
      expect(_totals(tester), ['300', '20', '35', '10']);
      // Remove alone: the rice holds its share.
      await _type(tester, 'itemCal0', ['250']);
      expect(await _row(tester, 0), ['250', '16.7', '29.2', '8.3']);
      expect(_totals(tester), ['250', '16.7', '29.2', '8.3']);
    });

    testWidgets('Add item while the calories of a meal with no item are half '
        'typed: the first row holds the meal as the edit found it, and the '
        'calories typed on scale it from there', (tester) async {
      await _open(tester, meal: _meal([450, 30, 0, 0]));
      await _type(tester, 'editorCalories', ['4']);
      expect(_totals(tester), ['4', '0.3', '0', '0']);
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      expect(_hasFocus(tester, 'editorCalories'), isTrue);
      expect(await _row(tester, 0), ['4', '0.3', '0', '0']);
      // 450 is what Add item first and 450 give, the meal as stored: not
      // 450 / 4 times the half-typed 0.3 g.
      await _type(tester, 'editorCalories', ['45', '450']);
      expect(await _row(tester, 0), ['450', '30', '0', '0']);
      expect(_totals(tester), ['450', '30', '0', '0']);
    });

    testWidgets('Remove while a row\'s calories the items lacked are half '
        'typed: the field goes on from the blank it showed, not from the '
        'share Remove alone gives it', (tester) async {
      Meal noKcal() => _meal([482, 50, 51, 5], [
            {'name': _chicken, 'protein_g': 46, 'carbs_g': 0, 'fat_g': 5},
            {'name': _rice, 'protein_g': 4, 'carbs_g': 51, 'fat_g': 0},
          ]);
      // Remove alone: the rice holds its share of the 482 kcal, by what its
      // protein, carbs and fat are worth.
      await _open(tester, meal: noKcal());
      await tapRemoveItem(tester, 0);
      await tester.pump();
      expect(await _row(tester, 0), ['236', '4', '51', '0']);

      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: noKcal());
      await _type(tester, 'itemCal1', ['2', '25']);
      await tapRemoveItem(tester, 0);
      await tester.pump();
      expect(_hasFocus(tester, 'itemCal0'), isTrue);
      await _type(tester, 'itemCal0', ['250']);
      // Typed over a blank, the rice's grams stay (from 236 they would
      // scale to 4.2 / 54).
      expect(await _row(tester, 0), ['250', '4', '51', '0']);
      expect(_totals(tester), ['250', '4', '51', '0']);
      // Cleared back: the blank it showed, and the meal 0 kcal, where
      // Remove alone gives 236 (design R4's one exception).
      await _type(tester, 'itemCal0', ['']);
      expect(await _row(tester, 0), ['', '4', '51', '0']);
      expect(_totals(tester), ['0', '4', '51', '0']);
    });

    testWidgets('Remove while the last item\'s own calories are cleared: no '
        'item is left, and the totals are typed by hand again',
        (tester) async {
      await _open(tester,
          meal: _meal([250, 0, 0, 0], [
            {'name': 'Rice', 'estimated_calories': 250},
          ]));
      // A toast added by hand, then emptied, its calories last, the
      // keyboard still up.
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tester.enterText(_key('itemName1'), 'Toast');
      await tester.pump();
      await _type(tester, 'itemCal1', ['100']);
      await _leaveField(tester);
      expect(_totals(tester), ['350', '0', '0', '0']);
      await tester.enterText(_key('itemName1'), '');
      await tester.pump();
      await _type(tester, 'itemCal1', ['']);
      await tapRemoveItem(tester, 0);
      await tester.pump();
      expect(_hasFocus(tester, 'itemCal0'), isTrue);
      expect(await _row(tester, 0), ['', '', '', '']);
      expect(_totals(tester), ['0', '0', '0', '0']);
      // A label typed over the zeros: the protein fills the calories.
      await _type(tester, 'editorProtein', ['30']);
      expect(_totals(tester), ['120', '30', '0', '0']);

      // A stored item emptied the same way is still that item: it came
      // with the meal. The totals stay the meal's, its sums, and the
      // protein typed goes into it over the meal's own calories, as it
      // does with the toast's name kept.
      for (final name in ['', 'Toast']) {
        await tester.pumpWidget(const SizedBox());
        await _open(tester,
            meal: _meal([350, 0, 0, 0], [
              {'name': 'Toast', 'estimated_calories': 100},
              {'name': 'Rice', 'estimated_calories': 250},
            ]));
        await tester.enterText(_key('itemName0'), name);
        await tester.pump();
        await _type(tester, 'itemCal0', ['']);
        await tapRemoveItem(tester, 1);
        await tester.pump();
        expect(_hasFocus(tester, 'itemCal0'), isTrue, reason: '"$name"');
        expect(_totals(tester), ['0', '0', '0', '0'], reason: '"$name"');
        await _type(tester, 'editorProtein', ['30']);
        expect(await _row(tester, 0), ['', '30', '', ''], reason: '"$name"');
        expect(_totals(tester), ['0', '30', '0', '0'], reason: '"$name"');
      }
    });

    testWidgets('a blank row added and removed under a focused total changes '
        'no number, and the total still links', (tester) async {
      await _open(tester, meal: _bowl());
      await tester.showKeyboard(_key('editorCalories'));
      await tester.pump();
      await tester.tap(_key('addItemRow'));
      await tester.pump();
      await tapRemoveItem(tester, 2);
      await tester.pump();
      expect(_totals(tester), ['482', '50', '51', '5']);
      expect(_unsaved(tester), isFalse);
      expect(_hasFocus(tester, 'editorCalories'), isTrue);
      await _type(tester, 'editorCalories', ['600']);
      expect(await _row(tester, 0), ['309', '57.3', '0', '6.2']);
      expect(await _row(tester, 1), ['291', '5', '63.5', '0']);
    });

    testWidgets('Remove of the row being edited: nothing is left to link',
        (tester) async {
      await _open(tester, meal: _bowl());
      await openItemRow(tester, 0);
      await _type(tester, 'itemPro0', ['50']);
      expect(_text(tester, 'itemCal0'), '264');
      await tapRemoveItem(tester, 0);
      await tester.pump();
      expect(tester.takeException(), isNull);
      // The rice is row 0 now, as stored.
      expect(await _row(tester, 0), ['234', '4', '51', '0']);
      await _type(tester, 'itemPro0', ['5']);
      expect(await _row(tester, 0), ['238', '5', '51', '0']);
      expect(_totals(tester), ['238', '5', '51', '0']);
    });

    testWidgets('closing a row ends the edit of the field it hides',
        (tester) async {
      await _open(tester, meal: _bowl());
      await openItemRow(tester, 0);
      // The protein is cleared: an empty field from here on.
      await _type(tester, 'itemPro0', ['']);
      expect(_text(tester, 'itemCal0'), '248');
      await closeItemRow(tester, 0);
      await tester.pump();
      await openItemRow(tester, 0);
      // Typed into the empty field in a new edit, it is the user's and
      // adds nothing to the calories. Had the first edit gone on, the 60 g
      // would have been 14 g more than the 46 it began with: 304 kcal.
      await _type(tester, 'itemPro0', ['60']);
      expect(await _row(tester, 0), ['248', '60', '0', '5']);
    });
  });

  randomEdits(_seedsHere);

  group('everywhere the form is drawn', () {
    testWidgets('Chinese, on a 375 pt phone: the same links, written in '
        'plain digits', (tester) async {
      await _open(tester,
          meal: _bowl(),
          locale: const Locale('zh'),
          size: const Size(375, 2400));
      // A comma for the decimal point, as the decimal pad types it in many
      // regions.
      await _type(tester, 'editorCalories', ['600,4']);
      expect(_totals(tester), ['600,4', '62.3', '63.5', '6.2']);
      expect(await _row(tester, 0), ['309', '57.3', '0', '6.2']);
      expect(await _row(tester, 1), ['291', '5', '63.5', '0']);
      await _leaveField(tester);
      expect(_text(tester, 'editorCalories'), '600');
    });

    testWidgets('at the largest text size, where a row\'s fields stack',
        (tester) async {
      await _open(tester,
          meal: _bowl(), scale: 3.1, size: const Size(390, 9000));
      await _type(tester, 'itemCal0', ['310']);
      expect(await _row(tester, 0), ['310', '57.5', '0', '6.3']);
      await _type(tester, 'itemFat0', ['7.3']);
      expect(await _row(tester, 0), ['319', '57.5', '0', '7.3']);
      expect(_totals(tester), ['553', '61.5', '51', '7.3']);
      expect(tester.takeException(), isNull);
    });
  });

  group('what Save stores, read back from the real database (R5, P1)', () {
    testWidgets('after a total edit the stored totals are the stored '
        'items\' sums', (tester) async {
      final phone = await story.Phone.boot(DateTime(2026, 12, 4, 12, 0));
      addTearDown(phone.shutDown);
      await story.pumpApp(tester, phone);
      final id = await phone.photo(story.aiSays([
        story.foodItem(_chicken, 248, p: 46, c: 0, f: 5),
        story.foodItem(_rice, 234, p: 4, c: 51, f: 0),
      ], description: 'Chicken rice bowl'));
      await tester.pumpAndSettle();

      Future<void> edit(String key, String typed) async {
        final meal = (await phone.dao.mealSnapshot(id))!.meal;
        await story.pushFromLog(tester,
            MealEditorScreen(dao: phone.dao, meal: meal, now: phone.clock));
        await _type(tester, key, [typed]);
        // Save with the keyboard still up.
        await _save(tester);
        expect(find.byType(MealEditorScreen), findsNothing);
      }

      // Calories with decimals: the items are whole and add up to 601.
      await edit('editorCalories', '600.5');
      var a = await phone.analysis(id);
      expect(a['total_calories'], 601);
      expect([
        for (final item in a['food_items'] as List)
          [
            item['estimated_calories'],
            item['protein_g'],
            item['carbs_g'],
            item['fat_g'],
          ],
      ], [
        [309, 57.3, 0, 6.2],
        [292, 5, 63.5, 0],
      ]);
      _expectTotalsAreSums(a);
      expect(await phone.corrected(id), isTrue);

      // Opened again, a total macro: 62.3 → 70 g of protein.
      await edit('editorProtein', '70');
      a = await phone.analysis(id);
      expect(a['total_protein_g'], 70);
      expect(a['total_calories'], 632);
      _expectTotalsAreSums(a);
      // And an item: the totals follow as before.
      await edit('itemCal1', '300');
      a = await phone.analysis(id);
      _expectTotalsAreSums(a);
    });
  });
}

/// The random edits of [seeds], one test each.
void randomEdits(List<int> seeds) {
  group('whatever is typed', () {
    const totalKeys = [
      'editorCalories',
      'editorProtein',
      'editorCarbs',
      'editorFat',
    ];
    const rowKeys = ['itemCal', 'itemPro', 'itemCarb', 'itemFat'];
    const fieldNames = ['calories', 'protein', 'carbs', 'fat'];
    // What a user can leave in a number field: whole numbers, decimals
    // with a point or a comma, nothing at all, and now and then what the
    // form refuses (not a number, negative, over the bound).
    const numbers = [
      '',
      '0',
      '5',
      '48',
      '310',
      '600',
      '1234',
      '12.5',
      '0.4',
      '600,5',
      '482.3',
      '2000',
      ' 7 ',
    ];
    const refused = ['abc', '-3', '25000'];
    const names = ['Rice', 'Egg', 'Toast (~2 slices)', '', ' '];

    /// Meals to start from: the sample meal; stored totals that differ
    /// from its items' sums; items that lack the breakdown the totals
    /// hold (twice: the second time stored with keys of their own and a
    /// mark of the user's); items that lack the calories, with keys of
    /// their own; one item of zeros under a label's totals; items that
    /// have their names only (a name cleared, the row is still the item);
    /// totals and no items; a new meal (null).
    final starts = <Meal? Function()>[
      _bowl,
      () => _bowl(totals: [500, 52, 51, 5]),
      _plate,
      () => _plate([
            {
              'name': 'Chicken',
              'estimated_calories': 350,
              'brand': 'Nando\'s',
              'qty': 2,
              'user': {
                'set': true,
                'at': '2026-12-01T12:00:00.000Z',
                'n': [350, 0, 0, 0],
                'qty': 2,
              },
            },
            {
              'name': 'Rice',
              'estimated_calories': 250,
              'note': 'x',
              'published': true,
            },
          ]),
      () => _meal([482, 50, 51, 5], [
            {
              'name': _chicken,
              'protein_g': 46,
              'carbs_g': 0,
              'fat_g': 5,
              'brand': 'B',
            },
            {'name': _rice, 'protein_g': 4, 'carbs_g': 51, 'fat_g': 0, 'qty': 2},
          ]),
      () => _meal([320, 10, 60, 3], [_item('Protein bar', 0, 0, 0, 0)]),
      () => _meal([500, 20, 30, 10], [
            {'name': 'Soup'},
            {'name': 'Bread', 'note': 'x'},
          ]),
      () => _meal([450, 50, 12, 22]),
      () => null,
    ];
    const numberKeys = {'estimated_calories', 'protein_g', 'carbs_g', 'fat_g'};

    /// [text] of total or item field [f] (0 kcal, 1 protein, 2 carbs, 3
    /// fat) as the form reads it; null when blank or refused.
    num? valueOf(String text, int f) {
      final p = parseNumberField(text,
          label: '',
          max: f == 0 ? maxMealCalories : maxMacroGrams,
          calories: f == 0);
      return p.ok ? p.value : null;
    }

    /// The form's numbers: the four totals, and every row (rows opened to
    /// read them).
    Future<({List<String> totals, List<RowTexts> rows})> formOf(
            WidgetTester tester) async =>
        (
          totals: _totals(tester),
          rows: [
            for (var i = 0; i < _rowCount(tester); i++)
              await () async {
                final n = await _row(tester, i);
                return (
                  name: _text(tester, 'itemName$i'),
                  calories: n[0],
                  protein: n[1],
                  carbs: n[2],
                  fat: n[3],
                );
              }(),
          ],
        );

    /// Whether a number of [now] differs from [loaded]: a row's number,
    /// a row with a number added or removed, or a total's value. A row
    /// with no number holds none, so adding or removing one is not one. A
    /// total left blank over items (a row that came with the meal is one,
    /// blank or not: [came] holds their places in [now]) reads what it
    /// read before once its edit is over (and Save ends it), so it is not
    /// one either.
    bool changedFrom(({List<String> totals, List<RowTexts> rows}) now,
        ({List<String> totals, List<RowTexts> rows}) loaded,
        {required Set<int> came}) {
      List<GroupTexts> numbered(List<RowTexts> rows) => [
            for (final row in rows)
              if (!LinkField.values.every((f) => row[f].trim().isEmpty))
                row.numbers,
          ];
      if (!listEquals(numbered(now.rows), numbered(loaded.rows))) {
        return true;
      }
      final items = now.rows.any((row) => !row.isBlank) || came.isNotEmpty;
      for (var f = 0; f < 4; f++) {
        final text = now.totals[f];
        if (text.trim().isEmpty && items) continue;
        final a = valueOf(text, f);
        final b = valueOf(loaded.totals[f], f);
        if (a == null || b == null) {
          if (text != loaded.totals[f]) return true;
        } else if (a != b) {
          return true;
        }
      }
      return false;
    }

    /// After a Save that went through: what it stored for [meal] (null: a
    /// new one) is, once a number changed ([changed]), totals that are the
    /// items' sums (with items), and otherwise the totals as stored
    /// ([had]); and each total the meal had over 0 is still over 0 unless
    /// the user touched it ([touched], by field). The meal as saved, to go
    /// on with.
    Meal checkSave(FakeDao dao, Meal? meal, List<num> had, Set<int> touched,
        {required bool changed, required String why}) {
      final saved = meal == null ? dao.meals.last : dao.byId(meal.id);
      final a = saved.analysis;
      if (changed) {
        if ((a['food_items'] as List? ?? const []).isNotEmpty) {
          _expectTotalsAreSums(a, reason: why);
        }
      } else if (meal != null) {
        expect(_totalsOf(a), had, reason: '$why: as stored');
      }
      final now = _totalsOf(a);
      for (var f = 0; f < 4; f++) {
        if (had[f] > 0 && now[f] == 0) {
          expect(touched, contains(f),
              reason: '$why: the meal\'s ${fieldNames[f]} ${had[f]} lost, '
                  'untouched');
        }
      }
      return saved;
    }

    for (final seed in seeds) {
      testWidgets('random edits, seed $seed: stored meals (their items '
          'lacking totals too) and new ones, names, Add item, Remove, the '
          'focus moving, refused Saves; nothing throws, the totals are the '
          'items\' sums once a number changed, a field\'s old text typed '
          'back restores the form, a blank row added and removed again '
          'changes nothing, and every Save stores sums, keeps each number '
          'the meal had that the user did not touch, and keeps each row the '
          'user did not touch as stored but for its numbers, with no new '
          'mark',
          (tester) async {
        final random = Random(seed);
        String text() => random.nextInt(20) == 0
            ? refused[random.nextInt(refused.length)]
            : numbers[random.nextInt(numbers.length)];
        List<String> keystrokes() =>
            [for (var n = random.nextInt(3); n >= 0; n--) text()];

        var dao = FakeDao();
        Meal? meal;
        var sequences = 0;
        var saves = 0;
        var lackingStarts = 0;
        // Ten runs of edits, each ending in a Save. A run goes on with the
        // meal the last one saved now and then; otherwise it starts again
        // from one of the meals above.
        for (var run = 0; run < 10; run++) {
          if (run == 0 || random.nextInt(3) > 0) {
            dao = FakeDao();
            final start = starts[random.nextInt(starts.length)]();
            if (start != null) dao.seed(start);
            meal = start == null ? null : dao.byId(start.id);
          }
          await tester.pumpWidget(const SizedBox());
          await pumpApp(
              tester, MealEditorScreen(dao: dao, meal: meal, now: _clock),
              size: const Size(390, 2400));
          sequences++;
          // What the meal had: its stored totals (a new meal, none).
          final had = <num>[
            for (final k in const [
              'total_calories',
              'total_protein_g',
              'total_carbs_g',
              'total_fat_g',
            ])
              (meal?.analysis[k] as num?) ?? 0,
          ];
          final loaded = await formOf(tester);
          final asGroup = (
            calories: loaded.totals[0],
            protein: loaded.totals[1],
            carbs: loaded.totals[2],
            fat: loaded.totals[3],
          );
          if (!listEquals(
              shareLackingTotals(
                  totals: asGroup,
                  rows: loaded.rows,
                  loaded: {for (var i = 0; i < loaded.rows.length; i++) i}),
              loaded.rows)) {
            lackingStarts++;
          }
          // The meal's stored rows, and which one each row of the form is
          // (by its place among them; -1: a row added here). The rows the
          // user typed into or named, and every row there was when a total
          // was typed: what Save may store as the user's.
          final storedRows = [
            for (final item
                in (meal?.analysis['food_items'] as List?) ?? const [])
              Map<String, dynamic>.from(item as Map),
          ];
          expect(loaded.rows.length, storedRows.length);
          final ids = [for (var i = 0; i < storedRows.length; i++) i];
          // The places of the form's rows that came with the meal: items,
          // blank or not.
          Set<int> came() => {
                for (var j = 0; j < ids.length; j++)
                  if (ids[j] >= 0) j
              };
          final userRows = <int>{};
          void touch(String key) {
            if (key.startsWith('editor')) {
              userRows.addAll(ids);
            } else {
              final i = int.parse(key.substring(key.indexOf(RegExp(r'\d'))));
              userRows.add(ids[i]);
            }
          }

          /// After a Save that went through, with the form's rows [rows]
          /// right before it: every stored row that is none of [userRows]
          /// (another's edit or Add item or Remove may have given it a
          /// share of totals the items lacked: the editor's write, design
          /// P5) is stored with every key it had but its four numbers, its
          /// mark as it was and no new one (design R5).
          void checkUntouched(
              Map<String, dynamic> a, List<RowTexts> rows, String why) {
            final saved = a['food_items'] as List? ?? const [];
            final kept = [
              for (var j = 0; j < rows.length; j++)
                if (!rows[j].isBlank) ids[j],
            ];
            expect(saved.length, kept.length, reason: '$why: the rows saved');
            for (var s = 0; s < kept.length; s++) {
              final id = kept[s];
              if (id < 0 || userRows.contains(id)) continue;
              final was = storedRows[id];
              final now = saved[s] as Map;
              for (final key in {...was.keys, ...now.keys}) {
                if (numberKeys.contains(key)) continue;
                expect(now[key], was[key],
                    reason: '$why: item $s (stored $id), "$key", untouched');
              }
            }
          }

          // Which of the meal's numbers the user touched (0 kcal, 1
          // protein, 2 carbs, 3 fat): typed into one (a total or an
          // item's), typed a macro (the calories move), typed calories
          // under half of what they were (the grams scale; a tenth of a
          // gram may round away), or removed an item.
          final touched = <int>{};
          // The number field whose edit is under way, and the most it read
          // since that edit began (an edit goes on while the field keeps
          // the focus, and when it gets it back without having lost it).
          String? focusKey;
          num focusWas = 0;

          /// The focus goes from the number field [focusKey] to another
          /// field that is not a number, or to none: its edit is over only
          /// if the field still had the focus to lose. One a refused Save
          /// drew anew without it (the errors go in above the totals)
          /// could not say the focus left, and its edit goes on when the
          /// focus comes back (design P4), from the baseline it had.
          void focusLeaves() {
            final key = focusKey;
            if (key != null &&
                _key(key).evaluate().isNotEmpty &&
                _hasFocus(tester, key)) {
              focusKey = null;
            }
          }
          // A total holds what was typed, not yet the items' sum, until
          // its edit is over.
          var typingTotal = false;
          var saved = false;
          var lastTotal = -1;

          /// [typed] typed into the number field [key] of field [f].
          Future<void> typeInto(String key, int f, List<String> typed) async {
            await tester.showKeyboard(_key(key));
            await tester.pump();
            var was = valueOf(_text(tester, key), f) ?? 0;
            if (key == 'editorCalories') {
              // Over items, the items scale from their own sum.
              num sum = 0;
              for (var i = 0; i < _rowCount(tester); i++) {
                sum += valueOf(_text(tester, 'itemCal$i'), 0) ?? 0;
              }
              was = max(was, sum);
            }
            if (focusKey == key) was = max(was, focusWas);
            focusKey = key;
            focusWas = was;
            await _type(tester, key, typed);
            touch(key);
            touched.add(f);
            if (f != 0) {
              touched.add(0);
            } else {
              final v = valueOf(typed.last, 0);
              if (v != null && was > 0 && v < was / 2) {
                touched.addAll(const [1, 2, 3]);
              }
            }
          }

          final steps = 3 + random.nextInt(6);
          for (var step = 0; step < steps && !saved; step++) {
            final rows = _rowCount(tester);
            final what = random.nextInt(20);
            var did = 'nothing';
            if (what < 6) {
              final f = lastTotal >= 0 && random.nextBool()
                  ? lastTotal
                  : random.nextInt(4);
              lastTotal = f;
              final typed = keystrokes();
              did = '$typed typed in ${totalKeys[f]}';
              await typeInto(totalKeys[f], f, typed);
              typingTotal = true;
            } else if (what < 11 && rows > 0) {
              final i = random.nextInt(rows);
              await openItemRow(tester, i);
              final f = random.nextInt(4);
              final typed = keystrokes();
              did = '$typed typed in ${rowKeys[f]}$i';
              await typeInto('${rowKeys[f]}$i', f, typed);
              typingTotal = false;
            } else if (what == 11 && rows > 0) {
              final blank = [
                for (var j = 0; j < rows; j++)
                  if (_text(tester, 'itemName$j').trim().isEmpty) j
              ];
              final i = blank.isNotEmpty && random.nextBool()
                  ? blank[random.nextInt(blank.length)]
                  : random.nextInt(rows);
              final name = names[random.nextInt(names.length)];
              did = 'row $i named "$name"';
              focusLeaves();
              await tester.enterText(_key('itemName$i'), name);
              await tester.pump();
              userRows.add(ids[i]);
              typingTotal = false;
            } else if (what == 12 && rows < 4) {
              did = 'Add item';
              final before = await _formTexts(tester, totals: true);
              final dirty = _unsaved(tester);
              await tester.tap(_key('addItemRow'));
              await tester.pump();
              ids.add(-1);
              final blank = _text(tester, 'itemName$rows').trim().isEmpty &&
                  (await _row(tester, rows)).every((n) => n.trim().isEmpty);
              if (random.nextBool()) {
                did = 'Add item, named';
                focusLeaves();
                await tester.enterText(_key('itemName$rows'), 'Food $step');
                await tester.pump();
                typingTotal = false;
              } else if (blank && random.nextBool()) {
                // A blank row is no item: added and removed again, and the
                // form is as it was, wherever the keyboard is.
                did = 'Add item, then the blank row removed';
                await tapRemoveItem(tester, rows);
                await tester.pump();
                ids.removeLast();
                final where = 'seed $seed, run $run, step $step ($did)';
                expect(tester.takeException(), isNull, reason: where);
                expect(await _formTexts(tester, totals: true), before,
                    reason: where);
                expect(_unsaved(tester), dirty, reason: where);
              }
            } else if (what == 13 && rows > 0) {
              final i = random.nextInt(rows);
              did = 'Remove row $i';
              // What the items left hold once the totals they lack are
              // shared (the rule alone says): a total none of them holds
              // goes with the row.
              final form = await formOf(tester);
              final shared = shareLackingTotals(
                  totals: (
                    calories: form.totals[0],
                    protein: form.totals[1],
                    carbs: form.totals[2],
                    fat: form.totals[3],
                  ),
                  rows: form.rows,
                  loaded: came());
              for (var f = 0; f < 4; f++) {
                num left = 0;
                for (var j = 0; j < shared.length; j++) {
                  if (j == i) continue;
                  left += valueOf(shared[j][LinkField.values[f]], f) ?? 0;
                }
                if (left == 0) touched.add(f);
              }
              await tapRemoveItem(tester, i);
              await tester.pump();
              ids.removeAt(i);
            } else if (what == 14 && rows > 0) {
              final i = random.nextInt(rows);
              did = 'row $i opened or closed';
              if (itemRowIsOpen(tester, i)) {
                await closeItemRow(tester, i);
              } else {
                await openItemRow(tester, i);
              }
            } else if (what == 15) {
              // The focus moves, and nothing is typed.
              final roll = random.nextInt(4);
              var key = totalKeys[random.nextInt(4)];
              if (roll == 0) {
                key = 'editorDescription';
              } else if (roll == 1 && rows > 0) {
                key = 'itemCal${random.nextInt(rows)}';
              }
              did = '$key focused';
              if (key == 'editorDescription') {
                focusLeaves();
                typingTotal = false;
              } else if (key != focusKey) {
                // Another number field: its own edit begins.
                focusKey = null;
                typingTotal = false;
              }
              await tester.showKeyboard(_key(key));
              await tester.pump();
            } else if (what == 16) {
              // Save refused for the description; the focus stays.
              did = 'Save refused (description)';
              final desc = _field(tester, 'editorDescription').controller!;
              final was = desc.text;
              final writes = dao.fieldUpdates.length + dao.saved.length;
              desc.text = 'x' * 301;
              await tester.pump();
              await _save(tester);
              expect(_key('editorErrors'), findsOneWidget, reason: did);
              expect(dao.fieldUpdates.length + dao.saved.length, writes,
                  reason: did);
              desc.text = was;
              await tester.pump();
            } else if (what >= 17) {
              // Save, wherever the keyboard is: refused while a number
              // is one the form refuses.
              did = 'Save';
              final writes = dao.fieldUpdates.length + dao.saved.length;
              final now = await formOf(tester);
              await _save(tester);
              saved = dao.fieldUpdates.length + dao.saved.length > writes;
              if (saved) {
                saves++;
                final why = 'seed $seed, run $run, step $step';
                meal = checkSave(dao, meal, had, touched,
                    changed: changedFrom(now, loaded, came: came()), why: why);
                checkUntouched(meal.analysis, now.rows, why);
              }
            }
            final where = 'seed $seed, run $run, step $step ($did)';
            expect(tester.takeException(), isNull, reason: where);
            if (saved) break;
            // Twice in three the focus leaves the field; otherwise the
            // keyboard stays up over whatever comes next.
            if (random.nextInt(3) > 0) {
              focusLeaves();
              await _leaveField(tester);
              expect(tester.takeException(), isNull, reason: where);
              typingTotal = false;
            }
            if (!typingTotal &&
                changedFrom(await formOf(tester), loaded, came: came())) {
              await _expectTotalsShowSums(tester, where);
            }

            // Now and then, there and back in one field: whatever is typed
            // into it, its old text typed again restores the whole form.
            if (random.nextInt(4) > 0) continue;
            focusLeaves();
            await _leaveField(tester);
            typingTotal = false;
            final count = _rowCount(tester);
            final inRow = count > 0 && random.nextBool();
            var key = totalKeys[random.nextInt(4)];
            if (inRow) {
              final i = random.nextInt(count);
              await openItemRow(tester, i);
              key = '${rowKeys[random.nextInt(4)]}$i';
            }
            await tester.showKeyboard(_key(key));
            await tester.pump();
            final before = await _formTexts(tester, totals: true);
            final old = _text(tester, key);
            final typed = keystrokes();
            await _type(tester, key, [...typed, old]);
            touch(key);
            expect(tester.takeException(), isNull, reason: where);
            expect(await _formTexts(tester, totals: true), before,
                reason: '$where, then $typed and "$old" again typed in $key');
            // That field had the focus: its edit, the one under way now, is
            // over.
            await _leaveField(tester);
            focusKey = null;
          }
          if (saved) continue;

          // The run ends in a Save, wherever the keyboard is. Refused for
          // a number the form refuses, the user types over it and saves.
          final why = 'seed $seed, run $run, end';
          var now = await formOf(tester);
          var writes = dao.fieldUpdates.length + dao.saved.length;
          await _save(tester);
          if (dao.fieldUpdates.length + dao.saved.length == writes) {
            expect(_key('editorErrors'), findsOneWidget, reason: why);
            final fix = [
              for (var f = 0; f < 4; f++) (totalKeys[f], f),
              for (var i = 0; i < _rowCount(tester); i++)
                for (var f = 0; f < 4; f++) ('${rowKeys[f]}$i', f),
            ];
            for (final (key, f) in fix) {
              if (key.startsWith('item')) {
                await openItemRow(tester, int.parse(key.substring(
                    key.indexOf(RegExp(r'\d')))));
              }
              final t = _text(tester, key);
              if (t.trim().isNotEmpty && valueOf(t, f) == null) {
                await typeInto(key, f, ['1']);
              }
            }
            now = await formOf(tester);
            writes = dao.fieldUpdates.length + dao.saved.length;
            await _save(tester);
          }
          expect(tester.takeException(), isNull, reason: why);
          expect(dao.fieldUpdates.length + dao.saved.length, writes + 1,
              reason: '$why: the Save went through');
          saves++;
          meal = checkSave(dao, meal, had, touched,
              changed: changedFrom(now, loaded, came: came()), why: why);
          checkUntouched(meal.analysis, now.rows, why);
        }
        printOnFailure('sequences $sequences, saves $saves, '
            'lacking at the start $lackingStarts');
        expect(saves, sequences);
      });
    }
  });
}
