// Edit meal's Portion field, on the real editor: an open item row shows how
// much of the food its numbers are for, as the name says it ("(~140 g)"),
// and another amount typed there goes into the name and scales the row's
// kcal, protein, carbs and fat. The amount is the biggest error of a photo
// estimate, and it was only text inside the name.
//
// The rules themselves are pinned without widgets in item_portion_test.dart
// and name_portion_test.dart. Here: that the form drives them, how the
// field lives with the linked numbers, what Save stores, and how it looks
// and reads.
import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/widgets/discard_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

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

const _chicken = 'Grilled chicken breast (~140 g)';
const _rice = 'Steamed rice (~180 g)';

Meal _meal(List<num> totals, List<Map<String, dynamic>> items) => Meal(
      id: 1,
      date: '2026-12-04',
      time: '10:04 AM',
      timestamp: '2026-12-04T10:04:00.000',
      source: MealSource.appPhoto,
      imageHash: 'h1',
      analysis: {
        'is_food': true,
        'meal_description': 'Lunch',
        'total_calories': totals[0],
        'total_protein_g': totals[1],
        'total_carbs_g': totals[2],
        'total_fat_g': totals[3],
        'food_items': items,
      },
    );

/// Two foods under stored totals that are not their sums (459 kcal, 46.3 g,
/// 51 g, 5.5 g): what typing the old amount back must give back.
Meal _lunch() => _meal([
      480,
      46,
      51,
      6
    ], [
      _item(_chicken, 225, 42.3, 0, 5),
      _item(_rice, 234, 4, 51, 0.5),
    ]);

/// Two foods with calories only, under totals that hold the meal's protein,
/// carbs and fat.
Meal _plain() => _meal([
      400,
      30,
      40,
      8
    ], [
      {'name': 'Chicken (~100 g)', 'estimated_calories': 300},
      {'name': 'Rice (~100 g)', 'estimated_calories': 100},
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

/// Open row [i]'s four numbers: kcal, protein, carbs, fat.
List<String> _row(WidgetTester tester, int i) => [
      for (final k in ['itemCal', 'itemPro', 'itemCarb', 'itemFat'])
        _text(tester, '$k$i'),
    ];

/// The unit drawn in row [i]'s Portion field; null for none.
String? _unit(WidgetTester tester, int i) {
  final unit = find.descendant(
      of: _key('itemPortion$i'), matching: _key('itemPortionUnit$i'));
  return unit.evaluate().isEmpty ? null : tester.widget<Text>(unit).data;
}

/// What a screen reader is told of the field [key].
SemanticsData _spoken(WidgetTester tester, String key) => tester
    .getSemantics(
        find.descendant(of: _key(key), matching: find.byType(EditableText)))
    .getSemanticsData();

/// One edit of the field [key]: the focus arrives, then each of
/// [keystrokes] replaces its text, as typing does.
Future<void> _type(
    WidgetTester tester, String key, List<String> keystrokes) async {
  for (final text in keystrokes) {
    await tester.enterText(_key(key), text);
    await tester.pump();
  }
}

/// The focus leaves the form's fields.
Future<void> _leaveField(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
}

Future<void> _press(WidgetTester tester, String key) async {
  await tester.tap(_key(key));
  await tester.pump();
}

/// Whether Back would ask about unsaved changes.
bool _unsaved(WidgetTester tester) => tester
    .widget<DiscardChangesGuard>(find.byType(DiscardChangesGuard))
    .dirty;

Future<void> _save(WidgetTester tester) async {
  await tester.tap(_key('saveMealButton'));
  await tester.pumpAndSettle();
}

/// The one item list a save wrote.
List<Map<String, dynamic>> _savedItems(FakeDao dao) => [
      for (final item in dao.fieldUpdates.single.$2!['food_items'] as List)
        Map<String, dynamic>.from(item as Map),
    ];

/// The editor on [meal] (null: a new meal), with row 0 open.
Future<FakeDao> _open(
  WidgetTester tester, {
  Meal? meal,
  bool newMeal = false,
  Locale locale = const Locale('en'),
  // Tall: every row is built and on screen, clear of the Save button.
  Size size = const Size(390, 2400),
  double scale = 1.0,
  FakeExecutor? noteCorrector,
  bool openRow = true,
  int? openItem,
}) async {
  final dao = FakeDao();
  if (!newMeal) dao.seed(meal ?? _lunch());
  await pumpApp(
    tester,
    MealEditorScreen(
      dao: dao,
      meal: newMeal ? null : dao.meals.first,
      now: _clock,
      settings: noteCorrector == null ? null : FakeSettings(apiKey: 'k'),
      noteCorrector: noteCorrector,
      openItem: openItem,
    ),
    size: size,
    locale: locale,
    scale: scale,
  );
  if (openRow && !newMeal) await openItemRow(tester, 0);
  return dao;
}

void main() {
  setUpAll(loadIphoneFonts);

  group('what the field shows', () {
    for (final (locale, name, label, amount, unit) in [
      (const Locale('en'), _chicken, 'Portion', '140', 'g'),
      (const Locale('zh'), '香煎鸡胸肉（约140克）', '份量', '140', '克'),
    ]) {
      testWidgets(
          '${locale.languageCode}: an open row shows the amount its name '
          'states, with the unit the name writes; a closed row does not',
          (tester) async {
        await _open(tester,
            meal: _meal([225, 42, 0, 5], [_item(name, 225, 42, 0, 5)]),
            locale: locale,
            openRow: false);
        expect(find.byKey(const Key('itemPortion0'), skipOffstage: false),
            findsNothing);
        await openItemRow(tester, 0);
        expect(_text(tester, 'itemPortion0'), amount);
        expect(_unit(tester, 0), unit);
        expect(
            find.descendant(
                of: _key('itemPortion0'), matching: find.text(label)),
            findsOneWidget);
        // Opened and looked at: nothing changed.
        expect(_text(tester, 'itemName0'), name);
        expect(_unsaved(tester), isFalse);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the unit is the name\'s own word; a bare count has none; a '
        'name with no amount is one serving', (tester) async {
      final names = [
        ('Toast (2 slices)', '2', 'slices'),
        ('Dumplings (10)', '10', null),
        ('Fried egg (1 large, ~50 g)', '50', 'g'),
        ('Fries (large)', '1', 'serving'),
        ('白米饭（一碗）', '1', '份'),
      ];
      await _open(tester,
          meal: _meal([500, 0, 0, 0],
              [for (final (name, _, _) in names) _item(name, 100, 0, 0, 0)]));
      for (final (i, (name, amount, unit)) in names.indexed) {
        await openItemRow(tester, i);
        expect(_text(tester, 'itemPortion$i'), amount, reason: name);
        expect(_unit(tester, i), unit, reason: name);
      }
    });

    testWidgets('a name typed is read again, and changes no number',
        (tester) async {
      await _open(tester);
      final numbers = _row(tester, 0);
      await _type(tester, 'itemName0', ['Chicken (300 g', 'Chicken (300 g)']);
      expect(_text(tester, 'itemPortion0'), '300');
      await _type(tester, 'itemName0', ['Chicken (2 pieces)']);
      expect(_text(tester, 'itemPortion0'), '2');
      expect(_unit(tester, 0), 'pieces');
      expect(_row(tester, 0), numbers);
      expect(_totals(tester), ['480', '46', '51', '6']);
    });

    testWidgets('a row with no name yet has no amount: the field waits for '
        'the name', (tester) async {
      await _open(tester, newMeal: true);
      await _press(tester, 'addItemRow');
      expect(_text(tester, 'itemPortion0'), '');
      expect(_unit(tester, 0), isNull);
      expect(_field(tester, 'itemPortion0').enabled, isFalse);
      await _type(tester, 'itemName0', ['Rice (1 bowl)']);
      expect(_field(tester, 'itemPortion0').enabled, isNot(isFalse));
      expect(_text(tester, 'itemPortion0'), '1');
      expect(_unit(tester, 0), 'bowl');
      await _type(tester, 'itemCal0', ['200']);
      await _type(tester, 'itemPortion0', ['1.5']);
      expect(_text(tester, 'itemName0'), 'Rice (1.5 bowls)');
      expect(_text(tester, 'itemCal0'), '300');
      expect(_totals(tester)[0], '300');
      await _type(tester, 'itemName0', ['']);
      expect(_text(tester, 'itemPortion0'), '');
    });
  });

  group('another amount typed', () {
    testWidgets('changes the name, the row\'s four numbers and the totals; '
        'the old one typed back gives the meal as it was', (tester) async {
      await _open(tester);
      await openItemRow(tester, 1);
      final rice = _row(tester, 1);
      await _type(tester, 'itemPortion0', ['2', '20', '200']);
      expect(_text(tester, 'itemName0'), 'Grilled chicken breast (~200 g)');
      expect(_row(tester, 0), ['321', '60.4', '0', '7.1']);
      expect(_totals(tester), ['555', '64.4', '51', '7.6']);
      expect(_text(tester, 'itemPortion0'), '200');
      expect(_unsaved(tester), isTrue);
      // The other food is not touched.
      expect(_text(tester, 'itemName1'), _rice);
      expect(_row(tester, 1), rice);
      expect(_text(tester, 'itemPortion1'), '180');

      await _type(tester, 'itemPortion0', ['20', '2', '', '1', '14', '140']);
      expect(_text(tester, 'itemName0'), _chicken);
      expect(_row(tester, 0), ['225', '42.3', '0', '5']);
      expect(_row(tester, 1), rice);
      // The stored totals, not the items' sums.
      expect(_totals(tester), ['480', '46', '51', '6']);
      expect(_unsaved(tester), isFalse, reason: 'Back would ask');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the old one typed back later, the focus elsewhere '
        'meanwhile, still gives the meal as it was', (tester) async {
      await _open(tester);
      await _type(tester, 'itemPortion0', ['1']);
      expect(_row(tester, 0), ['2', '0.3', '0', '0']);
      await _leaveField(tester);
      await tester.showKeyboard(_key('editorDescription'));
      await tester.pump();
      await _type(tester, 'itemPortion0', ['140']);
      expect(_text(tester, 'itemName0'), _chicken);
      expect(_row(tester, 0), ['225', '42.3', '0', '5']);
      expect(_totals(tester), ['480', '46', '51', '6']);
      expect(_unsaved(tester), isFalse);
    });

    testWidgets('blank: the meal as it was, and the field shows its amount '
        'again once left', (tester) async {
      await _open(tester);
      await _type(tester, 'itemPortion0', ['200', '']);
      expect(_text(tester, 'itemName0'), _chicken);
      expect(_row(tester, 0), ['225', '42.3', '0', '5']);
      expect(_unsaved(tester), isFalse);
      // Not while it is being typed.
      expect(_text(tester, 'itemPortion0'), '');
      await _leaveField(tester);
      expect(_text(tester, 'itemPortion0'), '140');
      // The same when its row is closed under the finger.
      await _type(tester, 'itemPortion0', ['']);
      await closeItemRow(tester, 0);
      await openItemRow(tester, 0);
      expect(_text(tester, 'itemPortion0'), '140');
    });

    testWidgets('a name with no amount gets one, and loses it again',
        (tester) async {
      await _open(tester,
          meal: _meal(
              [300, 4, 40, 15], [_item('Fries (large)', 300, 4, 40, 15)]));
      await _type(tester, 'itemPortion0', ['0', '0.', '0.5']);
      expect(_text(tester, 'itemName0'), 'Fries (large) (0.5 serving)');
      expect(_row(tester, 0), ['150', '2', '20', '7.5']);
      await _leaveField(tester);
      expect(_text(tester, 'itemPortion0'), '0.5');
      expect(_unit(tester, 0), 'serving');
      await _type(tester, 'itemPortion0', ['1']);
      expect(_text(tester, 'itemName0'), 'Fries (large)');
      expect(_unsaved(tester), isFalse);
    });

    testWidgets('zh: the amount right after a Chinese comma, which takes no '
        'space', (tester) async {
      final dao = await _open(tester,
          locale: const Locale('zh'),
          meal: _meal([
            190,
            10,
            18,
            8
          ], [
            _item('拿铁（大杯，480毫升）', 190, 10, 18, 8),
          ]));
      expect(_text(tester, 'itemPortion0'), '480');
      expect(_unit(tester, 0), '毫升');
      await _type(tester, 'itemPortion0', ['2', '24', '240']);
      expect(_text(tester, 'itemName0'), '拿铁（大杯，240毫升）');
      expect(_totals(tester), ['95', '5', '9', '4']);
      await _save(tester);
      expect(dao.fieldUpdates.single.$2!['total_calories'], 95);
      expect(_savedItems(dao).single['name'], '拿铁（大杯，240毫升）');
    });

    testWidgets('a text that is no amount: the meal as it was; the text '
        'stays, and Save names it', (tester) async {
      final dao = await _open(tester);
      for (final (typed, said) in [
        ('5..5', 'Item 1 portion must be a number.'),
        ('1.200', 'Item 1 portion must be a number.'),
        ('-2', 'Item 1 portion cannot be negative.'),
        // What the food would have of it is over 2,000 g of protein.
        ('99999', 'Item 1 portion looks too large (max 6619).'),
        ('9500', 'Item 1 portion looks too large (max 6619).'),
        // The food kept all its calories under a 0, and nothing said so.
        (
          '0',
          "Item 1 portion cannot be 0. If you didn't eat it, remove the item."
        ),
      ]) {
        await _type(tester, 'itemPortion0', ['200', typed]);
        expect(_text(tester, 'itemName0'), _chicken);
        expect(_row(tester, 0), ['225', '42.3', '0', '5']);
        await _leaveField(tester);
        expect(_text(tester, 'itemPortion0'), typed);
        // Named though its row is closed: Save opens it.
        await closeItemRow(tester, 0);
        await _save(tester);
        expect(dao.fieldUpdates, isEmpty);
        expect(
            find.descendant(
                of: _key('editorErrors'), matching: find.text(said)),
            findsOneWidget);
        expect(itemRowIsOpen(tester, 0), isTrue);
        expect(_text(tester, 'itemPortion0'), typed);
        await tester.pump(const Duration(seconds: 5)); // the snackbar goes
        await tester.pumpAndSettle();
      }
      await _type(tester, 'itemPortion0', ['70']);
      await _save(tester);
      expect(_savedItems(dao)[0]['name'], 'Grilled chicken breast (~70 g)');
    });

    testWidgets('an amount over the field\'s bound that the name already '
        'states never stops a save', (tester) async {
      final dao = await _open(tester,
          meal: _meal(
              [100, 0, 25, 0], [_item('Cola (12000 ml)', 100, 0, 25, 0)]));
      expect(_text(tester, 'itemPortion0'), '12000');
      await _type(tester, 'editorDescription', ['Party']);
      await _save(tester);
      expect(_savedItems(dao)[0]['name'], 'Cola (12000 ml)');
    });
  });

  group('with the linked numbers', () {
    testWidgets('it scales what the row shows, a number typed before '
        'included', (tester) async {
      await _open(tester);
      await _type(tester, 'itemCal0', ['300']);
      expect(_row(tester, 0), ['300', '56.4', '0', '6.7']);
      await _type(tester, 'itemPortion0', ['70']);
      expect(_row(tester, 0), ['150', '28.2', '0', '3.4']);
      // And back: the user's number, not the AI's.
      await _type(tester, 'itemPortion0', ['140']);
      expect(_row(tester, 0), ['300', '56.4', '0', '6.7']);
    });

    testWidgets('a number typed after it never moves the portion, and is '
        'what the next amount scales', (tester) async {
      await _open(tester);
      await _type(tester, 'itemPortion0', ['70']);
      expect(_row(tester, 0), ['113', '21.2', '0', '2.5']);
      await _type(tester, 'itemCal0', ['226']);
      expect(_row(tester, 0), ['226', '42.4', '0', '5']);
      await _type(tester, 'itemFat0', ['6']); // 1 g of fat: 9 kcal
      expect(_row(tester, 0), ['235', '42.4', '0', '6']);
      expect(_text(tester, 'itemPortion0'), '70');
      expect(_text(tester, 'itemName0'), 'Grilled chicken breast (~70 g)');
      await _type(tester, 'itemPortion0', ['140']);
      expect(_row(tester, 0), ['470', '84.8', '0', '12']);
    });

    testWidgets('totals the items lack are kept: shared first, then scaled '
        'with the food', (tester) async {
      await _open(tester, meal: _plain());
      await openItemRow(tester, 1);
      await _type(tester, 'itemPortion0', ['200']);
      expect(_row(tester, 0), ['600', '45', '60', '12']);
      expect(_row(tester, 1), ['100', '7.5', '10', '2']);
      expect(_totals(tester), ['700', '52.5', '70', '14']);
      await _type(tester, 'itemPortion0', ['100']);
      expect(_row(tester, 0), ['300', '', '', '']);
      expect(_row(tester, 1), ['100', '', '', '']);
      expect(_totals(tester), ['400', '30', '40', '8']);
      expect(_unsaved(tester), isFalse);
      // The other food's share is a number of the meal's, linked as any is:
      // 10 g of protein more is 40 kcal more.
      await _type(tester, 'itemPortion0', ['200']);
      await _type(tester, 'itemPro1', ['17.5']);
      expect(_row(tester, 1), ['140', '17.5', '10', '2']);
    });

    testWidgets('a total typed after it scales the new numbers',
        (tester) async {
      await _open(tester);
      await openItemRow(tester, 1);
      await _type(tester, 'itemPortion0', ['280']);
      expect(_totals(tester)[0], '684');
      await _type(tester, 'editorCalories', ['342']);
      expect(_text(tester, 'itemCal0'), '225');
      expect(_text(tester, 'itemCal1'), '117');
      // A total changes how much energy, not how much food.
      expect(_text(tester, 'itemPortion0'), '280');
      expect(_text(tester, 'itemPortion1'), '180');
    });

    testWidgets('a total half typed when its field left the page is over '
        'before the portion changes the meal', (tester) async {
      final dao = await _open(tester);
      await openItemRow(tester, 1);
      await _type(tester, 'editorCalories', ['918']); // twice the items' 459
      expect(_text(tester, 'itemCal1'), '468');
      // A refused Save puts its errors above the totals: the field with the
      // focus is drawn anew and cannot say that the focus left.
      final desc = _field(tester, 'editorDescription').controller!;
      desc.text = 'x' * 301;
      await tester.pump();
      await _save(tester);
      expect(dao.fieldUpdates, isEmpty);
      desc.text = 'Lunch';
      await tester.pump();
      await _type(tester, 'itemPortion1', ['90']);
      expect(_text(tester, 'itemCal1'), '234');
      expect(_totals(tester)[0], '684');
      // Typed again, the total starts from the meal as it is now.
      await _type(tester, 'editorCalories', ['342']);
      expect(_text(tester, 'itemCal0'), '225');
      expect(_text(tester, 'itemCal1'), '117');
    });
  });

  group('while the field has the focus', () {
    testWidgets('a row added or removed: the amount goes on from where the '
        'row started', (tester) async {
      await _open(tester,
          meal: _meal([
            550,
            0,
            0,
            0
          ], [
            _item('Apple (1 medium)', 95, 0, 25, 0),
            _item(_chicken, 225, 42.3, 0, 5),
            _item(_rice, 230, 4, 51, 0.5),
          ]));
      await openItemRow(tester, 1);
      await _type(tester, 'itemPortion1', ['1']);
      await _press(tester, 'addItemRow');
      expect(_field(tester, 'itemPortion1').focusNode!.hasFocus, isTrue);
      await _type(tester, 'itemPortion1', ['14']);
      expect(_text(tester, 'itemName1'), 'Grilled chicken breast (~14 g)');
      expect(_text(tester, 'itemCal1'), '23');
      // The row above goes: the chicken is row 0 now, still typed into.
      await tapRemoveItem(tester, 0);
      await tester.pump();
      expect(_text(tester, 'itemPortion0'), '14');
      await _type(tester, 'itemPortion0', ['140']);
      expect(_text(tester, 'itemName0'), _chicken);
      expect(_row(tester, 0), ['225', '42.3', '0', '5']);
      expect(_totals(tester), ['455', '46.3', '51', '5.5']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('its own row removed: the meal goes on without it',
        (tester) async {
      final dao = await _open(tester);
      await _type(tester, 'itemPortion0', ['']);
      await tapRemoveItem(tester, 0);
      await tester.pumpAndSettle();
      expect(_text(tester, 'itemName0'), _rice);
      expect(_totals(tester)[0], '234');
      await openItemRow(tester, 0);
      await _type(tester, 'itemPortion0', ['90']);
      expect(_totals(tester)[0], '117');
      await _save(tester);
      expect(_savedItems(dao).single['name'], 'Steamed rice (~90 g)');
      expect(tester.takeException(), isNull);
    });

    testWidgets('while a note is answered it is read-only; the answer shows '
        'its own amounts', (tester) async {
      final answer = Completer<void>();
      final corrector = FakeExecutor()
        ..onCorrect = (() => answer.future)
        ..nextNoteOutcome = const MealNoteOutcome(
            reply: MealCorrected(MealCorrectionProposal(changed: {
          0: MealCorrectionItem(
              name: 'Grilled chicken breast (~100 g)',
              calories: 160,
              protein: 30,
              carbs: 0,
              fat: 3.5),
        }, reason: 'Less chicken.')));
      await _open(tester, noteCorrector: corrector);
      await _type(tester, 'itemPortion0', ['280']);
      await tester.enterText(_key('mealNoteField'), 'it was 100 g');
      await tester.pump();
      await tester.ensureVisible(_key('mealNoteSend'));
      await _press(tester, 'mealNoteSend');
      await tester.pump(const Duration(milliseconds: 100));
      // The note went with the new amount.
      expect(corrector.correctedNotes.single.$1.items[0].name,
          'Grilled chicken breast (~280 g)');
      expect(corrector.correctedNotes.single.$1.items[0].calories, 450);
      expect(_field(tester, 'itemPortion0').readOnly, isTrue);
      answer.complete();
      await tester.pumpAndSettle();
      await openItemRow(tester, 0);
      expect(_text(tester, 'itemPortion0'), '100');
      expect(_field(tester, 'itemPortion0').readOnly, isFalse);
      // Undo is for what the note left: another amount hides it, the
      // answer's own shows it again.
      expect(_key('mealNoteUndo'), findsOneWidget);
      await _type(tester, 'itemPortion0', ['200']);
      expect(_row(tester, 0), ['320', '60', '0', '7']);
      expect(_key('mealNoteUndo'), findsNothing);
      await _type(tester, 'itemPortion0', ['100']);
      expect(_key('mealNoteUndo'), findsOneWidget);
      await _press(tester, 'mealNoteUndo');
      await openItemRow(tester, 0);
      expect(_text(tester, 'itemPortion0'), '280');
      expect(_text(tester, 'itemCal0'), '450');
    });
  });

  group('what Save stores', () {
    testWidgets('the new name and numbers as the user\'s own, with the name '
        'the AI gave it', (tester) async {
      final dao = await _open(tester,
          meal: _meal([
            459,
            46.3,
            51,
            5.5
          ], [
            {..._item(_chicken, 225, 42.3, 0, 5), 'published': true, 'qty': 1},
            _item(_rice, 234, 4, 51, 0.5),
          ]));
      await _type(tester, 'itemPortion0', ['200']);
      // Closed again: saved all the same.
      await closeItemRow(tester, 0);
      await _save(tester);
      final [chicken, rice] = _savedItems(dao);
      expect(chicken, {
        ..._item('Grilled chicken breast (~200 g)', 321, 60.4, 0, 7.1),
        'user': {
          'set': true,
          'at': _clock().toUtc().toIso8601String(),
          'n': [321, 60.4, 0, 7.1],
          'qty': 1,
          'ai_name': _chicken,
        },
      });
      expect(rice, _item(_rice, 234, 4, 51, 0.5), reason: 'as stored');
      expect(dao.fieldUpdates.single.$2!['total_calories'], 555);
    });

    testWidgets('a food that only took its share of the totals is not marked '
        'as the user\'s', (tester) async {
      final dao = await _open(tester, meal: _plain());
      await _type(tester, 'itemPortion0', ['200']);
      await _save(tester);
      final [chicken, rice] = _savedItems(dao);
      expect(chicken['user'], isNotNull);
      expect(rice, _item('Rice (~100 g)', 100, 7.5, 10, 2));
    });

    // What Quick check asks about (core/meal_check_logic.dart).
    for (final (what, keys, kcal, oil)
        in <(String, List<(String, String)>, num, num?)>[
      (
        'as many times less for less of the food',
        [('itemPortion0', '250')],
        443,
        12.9
      ),
      (
        'for the amount in all, typed in two goes, with a new name between',
        [
          ('itemPortion0', '250'),
          ('itemName0', 'Egg fried rice (~250 g)'),
          ('itemPortion0', '700'),
        ],
        1240,
        36
      ),
      (
        'gone once a number is typed',
        [('itemPortion0', '250'), ('itemCal0', '500')],
        500,
        null
      ),
      (
        'gone also with the number typed first',
        [('itemCal0', '500'), ('itemPortion0', '700')],
        1000,
        null
      ),
    ]) {
      testWidgets('the oil in the AI\'s numbers: $what', (tester) async {
        final dao = await _open(tester,
            meal: _meal([
              620,
              18,
              78,
              26
            ], [
              {
                ..._item('Fried rice (~350 g)', 620, 18, 78, 26),
                'added_fat_g': 18,
                'added_sugar_g': 0,
              }
            ]));
        for (final (key, text) in keys) {
          await _type(tester, key,
              [for (var n = 1; n <= text.length; n++) text.substring(0, n)]);
          await _leaveField(tester);
        }
        await _save(tester);
        final rice = _savedItems(dao).single;
        expect(rice['estimated_calories'], kcal);
        expect(rice['added_fat_g'], oil);
        final user = rice['user'] as Map;
        expect(user['by'], oil == null ? isNull : 'portion');
        expect(user['n'], [
          for (final k in ['estimated_calories', 'protein_g', 'carbs_g', 'fat_g'])
            rice[k],
        ]);
      });
    }

    testWidgets('typed there and back: every row as it was stored',
        (tester) async {
      final stored = {
        ..._item(_chicken, 225, 42.3, 0, 5),
        'brand': 'Costco',
        'published': true,
      };
      final dao = await _open(tester,
          meal: _meal([225, 42.3, 0, 5], [stored]));
      await _type(tester, 'itemPortion0', ['200', '140']);
      await _type(tester, 'editorDescription', ['Dinner']);
      await _save(tester);
      expect(_savedItems(dao).single, stored);
    });

    testWidgets('water: no number to scale, only its name changes',
        (tester) async {
      final dao = await _open(tester,
          meal: _meal([
            250,
            4,
            51,
            1
          ], [
            _item('Water (250 ml)', 0, 0, 0, 0),
            _item(_rice, 234, 4, 51, 0.5),
          ]));
      await _type(tester, 'itemPortion0', ['500']);
      expect(_text(tester, 'itemName0'), 'Water (500 ml)');
      // The stored totals stay, though they are not the items' sums.
      expect(_totals(tester), ['250', '4', '51', '1']);
      await _save(tester);
      expect(_savedItems(dao)[0]['name'], 'Water (500 ml)');
      expect(_savedItems(dao)[0]['estimated_calories'], 0);
      expect(dao.fieldUpdates.single.$2!['total_calories'], 250);
    });
  });

  // A leftovers photo, or the user's own share in Quick check, takes what was
  // left off a food's numbers. Its name keeps the amount that was served.
  group('a food that was not eaten up', () {
    Meal after(Map<String, dynamic> analysis) => Meal(
          id: 1,
          date: '2026-12-04',
          time: '10:04 AM',
          timestamp: '2026-12-04T10:04:00.000',
          source: MealSource.appPhoto,
          imageHash: 'h1',
          analysis: analysis,
        );

    Map<String, dynamic> lunch() => _meal([
          459,
          46.3,
          51,
          5.5
        ], [
          _item(_chicken, 225, 42.3, 0, 5),
          _item(_rice, 234, 4, 51, 0.5),
        ]).analysis;

    /// Half of the chicken still on the plate, and no rice.
    Meal photoCut() => after(applyLeftover(
          lunch(),
          {
            'items': [
              {'name': _chicken, 'left_fraction': 0.5},
              {'name': _rice, 'left_fraction': 0},
            ],
          },
          leftoverPhotoMd5: 'left',
          appliedAtIso: '2026-12-04T11:00:00.000Z',
        )!
            .adjusted);

    testWidgets('after a leftovers photo a line says how much of the amount '
        'was eaten, and says it again once saved', (tester) async {
      final line = find.text('Leftovers deducted. Ate ~50%');
      final dao = await _open(tester, meal: photoCut());
      expect(_text(tester, 'itemPortion0'), '140');
      expect(_row(tester, 0), ['113', '21.1', '0', '2.5']);
      expect(line, findsOneWidget);
      await openItemRow(tester, 1);
      expect(find.textContaining('Ate'), findsOneWidget,
          reason: 'the rice was eaten up');

      // Another amount served, half of it eaten.
      await _type(tester, 'itemPortion0', ['280']);
      expect(_text(tester, 'itemCal0'), '226');
      expect(line, findsOneWidget);
      // A number the user types is what they ate, whatever was left.
      await _type(tester, 'itemCal0', ['300']);
      expect(line, findsNothing);
      await _type(tester, 'itemCal0', ['226']);
      expect(line, findsOneWidget);

      await _save(tester);
      final saved = dao.fieldUpdates.single.$2!;
      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: after(saved));
      expect(_text(tester, 'itemPortion0'), '280');
      expect(line, findsOneWidget);
    });

    testWidgets('the share the user gave, as drawn and as read aloud',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester,
          meal: after(withEatenShare(lunch(), 0.5,
              atIso: '2026-12-04T11:00:00.000Z')));
      expect(find.text('Ate ½'), findsOneWidget);
      expect(find.bySemanticsLabel('Ate half'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the share the user gave of a meal of one food stays with '
        'another amount of it, once saved too', (tester) async {
      final line = find.text('Ate ½');
      final dao = await _open(tester,
          meal: after(withEatenShare(
              _meal([
                226,
                42.4,
                0,
                5
              ], [
                _item(_chicken, 226, 42.4, 0, 5),
              ]).analysis,
              0.5,
              atIso: '2026-12-04T11:00:00.000Z')));
      expect(_text(tester, 'itemCal0'), '113');
      await _type(tester, 'itemPortion0', ['280']);
      expect(_text(tester, 'itemCal0'), '226');
      expect(line, findsOneWidget);
      await _save(tester);
      final saved = dao.fieldUpdates.single.$2!;
      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: after(saved));
      expect(_text(tester, 'itemPortion0'), '280');
      expect(line, findsOneWidget);
    });

    testWidgets('a meal eaten whole says nothing, and leaves no gap',
        (tester) async {
      await _open(tester);
      expect(find.textContaining('Ate'), findsNothing);
      expect(tester.getSize(_key('itemEaten0')).height, 0);
    });

    for (final scale in [1.0, 3.1]) {
      testWidgets('zh, ${scale}x on a narrow phone: the whole line is drawn',
          (tester) async {
        await _open(tester,
            meal: photoCut(),
            locale: const Locale('zh'),
            scale: scale,
            size: const Size(320, 6000));
        final line = find.text('已扣除剩菜。吃了 ~50%');
        expect(line, findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(tester.getRect(line).right, lessThan(320));
        expect(tester.getRect(line).top,
            greaterThanOrEqualTo(tester.getRect(_key('itemPortion0')).bottom));
      });
    }
  });

  // From the sheet that shows a new meal's result, a tap on a food opens the
  // editor right where its amount is changed.
  group('opened for one food', () {
    Meal buffet() => _meal([900, 9, 90, 45], [
          for (var i = 0; i < 9; i++)
            _item('Dish ${i + 1} (~100 g)', 100, 1, 10, 5),
        ]);

    for (final (size, scale) in [
      (const Size(390, 844), 1.0),
      (const Size(375, 667), 53 / 17),
    ]) {
      testWidgets(
          'on ${size.width.round()} x ${size.height.round()} at '
          '${scale.toStringAsFixed(2)}x: its row is open, its Portion has '
          'the focus and stands clear of Save, the keyboard up too',
          (tester) async {
        await _open(tester,
            meal: buffet(),
            size: size,
            scale: scale,
            openRow: false,
            openItem: 7);
        void expectReady() {
          expect(_field(tester, 'itemPortion7').focusNode!.hasFocus, isTrue);
          final field = tester.getRect(_key('itemPortion7'));
          expect(field.top,
              greaterThan(tester.getRect(find.byType(AppBar)).bottom));
          expect(field.bottom,
              lessThan(tester.getRect(_key('saveMealButton')).top));
        }

        expectReady();
        expect(itemRowIsOpen(tester, 7), isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        expect(_unsaved(tester), isFalse);

        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        expectReady();
        await _type(tester, 'itemPortion7', ['150']);
        expect(_text(tester, 'itemName7'), 'Dish 8 (~150 g)');
        expect(_text(tester, 'itemCal7'), '150');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the other rows stay closed; a place the meal has no food in '
        'opens none', (tester) async {
      await _open(tester, openRow: false, openItem: 1);
      expect(itemRowIsOpen(tester, 0), isFalse);
      expect(itemRowIsOpen(tester, 1), isTrue);
      for (final nowhere in [2, -1]) {
        await tester.pumpWidget(const SizedBox());
        await _open(tester, openRow: false, openItem: nowhere);
        expect(itemRowIsOpen(tester, 0), isFalse);
        expect(itemRowIsOpen(tester, 1), isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('how it looks and reads', () {
    testWidgets('a screen reader hears the food, the amount and the unit',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      var data = _spoken(tester, 'itemPortion0');
      expect(data.label, 'Portion for $_chicken, g');
      expect(data.value, '140');
      await _type(tester, 'itemPortion0', ['200']);
      data = _spoken(tester, 'itemPortion0');
      expect(data.label, 'Portion for Grilled chicken breast (~200 g), g');
      expect(data.value, '200');
      semantics.dispose();
    });

    testWidgets('zh: its name for a screen reader starts with the label it '
        'shows', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester,
          locale: const Locale('zh'),
          meal: _meal(
              [234, 4, 51, 0.5], [_item('白米饭（约180克）', 234, 4, 51, 0.5)]));
      expect(
          _spoken(tester, 'itemPortion0').label, '份量，「白米饭（约180克）」，克');
      semantics.dispose();
    });

    for (final scale in [1.0, 1.3, 1.5]) {
      testWidgets('at ${scale}x it stands above protein, carbs and fat and '
          'ends where kcal ends', (tester) async {
        await _open(tester, scale: scale);
        final portion = tester.getRect(_key('itemPortion0'));
        final kcal = tester.getRect(_key('itemCal0'));
        final fat = tester.getRect(_key('itemFat0'));
        expect(portion.top, greaterThan(kcal.bottom));
        expect(portion.bottom, lessThan(fat.top));
        expect(portion.left, tester.getRect(_key('itemPro0')).left);
        expect(portion.right, moreOrLessEquals(kcal.right, epsilon: 0.5));
        expect(portion.right, moreOrLessEquals(fat.right, epsilon: 0.5));
        expect(portion.height, moreOrLessEquals(fat.height, epsilon: 0.5));
      });
    }

    for (final locale in const [Locale('en'), Locale('zh')]) {
      for (final (scale, width) in [(1.0, 375.0), (3.1, 375.0), (3.1, 320.0)]) {
        testWidgets(
            '${locale.languageCode}, ${scale}x on $width pt: nothing '
            'overflows; a long unit is cut, the amount and the label never',
            (tester) async {
          final zh = locale.languageCode == 'zh';
          await _open(tester,
              locale: locale,
              scale: scale,
              size: Size(width, 6000),
              meal: _meal([
                900,
                0,
                0,
                0
              ], [
                _item(
                    zh
                        ? '无骨去皮鸡腿肉（12.5块带骨去皮的大鸡腿）'
                        : 'Chicken (12.5 boneless skinless thighs)',
                    900,
                    80,
                    0,
                    40),
              ]));
          expect(tester.takeException(), isNull);
          final field = tester.getRect(_key('itemPortion0'));
          final unit = tester.getRect(_key('itemPortionUnit0'));
          expect(unit.right, lessThan(field.right));
          final amount = tester.renderObject<RenderEditable>(find.descendant(
              of: _key('itemPortion0'),
              matching: find.byWidgetPredicate(
                  (w) => w.runtimeType.toString() == '_Editable')));
          expect(amount.maxScrollExtent, 0, reason: 'the amount is cut');
          final label = tester.renderObject<RenderParagraph>(find.descendant(
              of: find.descendant(
                  of: _key('itemPortion0'),
                  matching: find.text(zh ? '份量' : 'Portion')),
              matching: find.byType(RichText)));
          expect(label.didExceedMaxLines, isFalse);
          // The test font's letters are all as wide as they are high: at
          // 3.1x "12.5" alone is wider than the field.
        }, skip: scale > 1 && !haveIphoneFonts);
      }
    }
  });
}
