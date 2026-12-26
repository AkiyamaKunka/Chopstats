// Edit meal's item rows (owner 2026-12-04): an item is one line, its name,
// its kcal and a button, and opens to show its portion, its protein, carbs
// and fat, and Remove. Every item showed four number boxes before, the
// totals over again. A loaded row starts closed and a row Add item made
// starts open; a row opens by itself when one of its hidden numbers stops a
// save; and a row stays as the user left it while it is in the form. (The
// Portion field has its own file: meal_editor_portion_test.dart.)
//
// Nothing here pins what typing a number does to the other numbers.
import 'dart:async';
import 'dart:math' show max;

import 'package:calorie_tracker/core/contracts.dart';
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

/// The owner's sample meal: 482 kcal over two foods.
Meal _bowl({
  String chicken = 'Grilled chicken (~150 g)',
  String rice = 'Steamed rice (~180 g)',
}) =>
    Meal(
      id: 1,
      date: '2026-12-04',
      time: '10:04 AM',
      timestamp: '2026-12-04T10:04:00.000',
      source: MealSource.appPhoto,
      imageHash: 'h1',
      analysis: {
        'is_food': true,
        'meal_description': 'Chicken rice bowl with broccoli',
        'total_calories': 482,
        'total_protein_g': 50,
        'total_carbs_g': 51,
        'total_fat_g': 5,
        'food_items': [
          _item(chicken, 248, 46, 0, 5),
          _item(rice, 234, 4, 51, 0),
        ],
      },
    );

Finder _key(String k) => find.byKey(Key(k));

String _text(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

Rect _rect(WidgetTester tester, String key) => tester.getRect(_key(key));

/// The editor on [meal] (the sample meal), or on a new meal.
Future<FakeDao> _open(
  WidgetTester tester, {
  Meal? meal,
  bool newMeal = false,
  Locale locale = const Locale('en'),
  // Tall: every row is built and on screen, clear of the Save button.
  Size size = const Size(390, 2400),
  double scale = 1.0,
  Listenable? mealsChanged,
  FakeExecutor? noteCorrector,
}) async {
  final dao = FakeDao();
  if (!newMeal) dao.seed(meal ?? _bowl());
  await pumpApp(
    tester,
    MealEditorScreen(
      dao: dao,
      meal: newMeal ? null : dao.meals.first,
      now: _clock,
      mealsChanged: mealsChanged,
      settings: noteCorrector == null ? null : FakeSettings(apiKey: 'k'),
      noteCorrector: noteCorrector,
    ),
    size: size,
    locale: locale,
    scale: scale,
  );
  return dao;
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(_key(key));
  await tester.pump();
}

/// No label, number or unit inside [field] is cut to an ellipsis.
void _expectUncut(WidgetTester tester, String field) {
  final paragraphs = tester.renderObjectList<RenderParagraph>(
      find.descendant(of: _key(field), matching: find.byType(RichText)));
  expect(paragraphs, isNotEmpty, reason: field);
  for (final p in paragraphs) {
    expect(p.didExceedMaxLines, isFalse,
        reason: '$field: "${p.text.toPlainText()}" is cut');
  }
}

/// The key of the control that has the focus: a field or a button of the
/// form.
String? _focused() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context is! Element) return null;
  String? found;
  bool look(Element e) {
    final key = e.widget.key;
    if (key is! ValueKey<String>) return true;
    found = key.value;
    return false;
  }

  if (look(context)) context.visitAncestorElements(look);
  return found;
}

/// The keys the focus visits from [first], one "next" at a time, [count]
/// stops in all.
Future<List<String?>> _focusWalk(
    WidgetTester tester, String first, int count) async {
  await tester.showKeyboard(_key(first));
  await tester.pump();
  final seen = [_focused()];
  while (seen.length < count) {
    FocusManager.instance.primaryFocus!.nextFocus();
    await tester.pump();
    seen.add(_focused());
  }
  return seen;
}

void main() {
  setUpAll(loadIphoneFonts);

  group('an item is one line (L2)', () {
    for (final (locale, unit, item) in [
      (const Locale('en'), 'kcal', 'Item'),
      (const Locale('zh'), '千卡', '食物'),
    ]) {
      testWidgets(
          '${locale.languageCode}: a loaded meal shows each item as its '
          'name, its kcal with the unit, and the button', (tester) async {
        await _open(tester, locale: locale);
        for (final (i, name, kcal) in [
          (0, 'Grilled chicken (~150 g)', '248'),
          (1, 'Steamed rice (~180 g)', '234'),
        ]) {
          expect(_text(tester, 'itemName$i'), name);
          expect(_text(tester, 'itemCal$i'), kcal);
          expect(find.descendant(of: _key('itemName$i'), matching: find.text(item)),
              findsOneWidget);
          expect(find.descendant(of: _key('itemCal$i'), matching: find.text(unit)),
              findsOneWidget,
              reason: 'the kcal field says its unit');
          expect(_key('itemToggle$i'), findsOneWidget);
          // Not on the page at all, off stage either.
          for (final k in [
            'itemPortion',
            'itemPro',
            'itemCarb',
            'itemFat',
            'removeItem',
          ]) {
            expect(find.byKey(Key('$k$i'), skipOffstage: false), findsNothing,
                reason: '$k$i');
          }
          expect(itemRowIsOpen(tester, i), isFalse);
        }
        expect(_key('totalsDerivedHint'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the button opens the row and closes it', (tester) async {
      await _open(tester);
      await _tap(tester, 'itemToggle0');
      expect(_text(tester, 'itemPro0'), '46');
      expect(_text(tester, 'itemCarb0'), '0');
      expect(_text(tester, 'itemFat0'), '5');
      expect(_key('removeItem0'), findsOneWidget);
      // Its name and kcal stay where they were, and the other row closed.
      expect(_text(tester, 'itemName0'), 'Grilled chicken (~150 g)');
      expect(_text(tester, 'itemCal0'), '248');
      expect(itemRowIsOpen(tester, 1), isFalse);

      await _tap(tester, 'itemToggle0');
      for (final k in ['itemPro0', 'itemCarb0', 'itemFat0', 'removeItem0']) {
        expect(_key(k), findsNothing, reason: k);
      }
      expect(_text(tester, 'itemCal0'), '248');
    });

    testWidgets('the short labels of the open row are the ones it had',
        (tester) async {
      await _open(tester);
      await _tap(tester, 'itemToggle0');
      for (final (key, label) in [
        ('itemPro0', 'P g'),
        ('itemCarb0', 'C g'),
        ('itemFat0', 'F g'),
      ]) {
        expect(find.descendant(of: _key(key), matching: find.text(label)),
            findsOneWidget);
      }
    });

    testWidgets('opening and closing a row is no change to the meal',
        (tester) async {
      await _open(tester);
      bool unsaved() => tester
          .widget<DiscardChangesGuard>(find.byType(DiscardChangesGuard))
          .dirty;
      expect(unsaved(), isFalse);
      await _tap(tester, 'itemToggle0');
      await _tap(tester, 'itemToggle1');
      await _tap(tester, 'itemToggle0');
      expect(unsaved(), isFalse, reason: 'Back would ask about nothing');
    });

    testWidgets('closing a row while one of its fields has the focus takes '
        'the keyboard down; the field keeps its number', (tester) async {
      await _open(tester);
      await _tap(tester, 'itemToggle0');
      await tester.showKeyboard(_key('itemCarb0'));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      await _tap(tester, 'itemToggle0');
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(itemRowIsOpen(tester, 0), isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      await _tap(tester, 'itemToggle0');
      expect(_text(tester, 'itemCarb0'), '0');
    });

    testWidgets("a described meal's preview shows its items closed too",
        (tester) async {
      final dao = FakeDao();
      await pumpApp(
        tester,
        MealEditorScreen(
          dao: dao,
          now: _clock,
          initialAnalysis: _bowl().analysis,
          newMealSource: MealSource.manualText,
        ),
        size: const Size(390, 2400),
      );
      expect(_text(tester, 'itemName1'), 'Steamed rice (~180 g)');
      expect(itemRowIsOpen(tester, 0), isFalse);
      expect(itemRowIsOpen(tester, 1), isFalse);
      // Saved as shown, the hidden numbers with it.
      await tester.tap(_key('saveMealButton'));
      await tester.pumpAndSettle();
      final items = dao.saved.single.analysis['food_items'] as List;
      expect([for (final i in items) i['protein_g']], [46, 4]);
      expect([for (final i in items) i['carbs_g']], [0, 51]);
    });

    testWidgets('what a closed row hides is kept, and saved', (tester) async {
      final dao = await _open(tester);
      await _tap(tester, 'itemToggle0');
      await tester.enterText(_key('itemFat0'), '7.5');
      await tester.pump();
      await _tap(tester, 'itemToggle0');
      expect(_key('itemFat0'), findsNothing);
      // Still there when the row opens again.
      await _tap(tester, 'itemToggle0');
      expect(_text(tester, 'itemFat0'), '7.5');
      expect(_text(tester, 'itemPro0'), '46');
      await _tap(tester, 'itemToggle0');

      await tester.tap(_key('saveMealButton'));
      await tester.pumpAndSettle();
      final items = dao.fieldUpdates.single.$2!['food_items'] as List;
      expect(items[0]['name'], 'Grilled chicken (~150 g)');
      expect(items[0]['fat_g'], 7.5, reason: 'typed, then hidden');
      expect(items[0]['protein_g'], 46);
      expect(items[0]['carbs_g'], 0);
      // The row that was never opened: as stored.
      expect(items[1], _item('Steamed rice (~180 g)', 234, 4, 51, 0));
    });

    testWidgets('Add item: the new row starts open, the loaded rows stay '
        'closed', (tester) async {
      await _open(tester);
      await _tap(tester, 'addItemRow');
      expect(itemRowIsOpen(tester, 2), isTrue);
      for (final k in ['itemName2', 'itemCal2', 'itemToggle2', 'removeItem2']) {
        expect(_key(k), findsOneWidget, reason: k);
      }
      expect(_text(tester, 'itemPro2'), '');
      expect(itemRowIsOpen(tester, 0), isFalse);
      expect(itemRowIsOpen(tester, 1), isFalse);
      // And the next one too; the first new row stays as it is.
      await _tap(tester, 'addItemRow');
      expect(itemRowIsOpen(tester, 3), isTrue);
      expect(itemRowIsOpen(tester, 2), isTrue);
    });

    testWidgets('a new meal: the row Add item fills from the totals starts '
        'open, with every number at hand', (tester) async {
      await _open(tester, newMeal: true);
      expect(_key('itemToggle0'), findsNothing);
      await tester.enterText(_key('editorCalories'), '450');
      await tester.enterText(_key('editorProtein'), '50');
      await _tap(tester, 'addItemRow');
      expect(itemRowIsOpen(tester, 0), isTrue);
      expect(_text(tester, 'itemCal0'), '450');
      expect(_text(tester, 'itemPro0'), '50');
    });

    testWidgets('a row stays as the user left it: by the row, not its place',
        (tester) async {
      await _open(tester);
      await _tap(tester, 'itemToggle1');
      // The row above goes: the open row moves up, still open.
      await _tap(tester, 'itemToggle0');
      await _tap(tester, 'removeItem0');
      expect(_text(tester, 'itemName0'), 'Steamed rice (~180 g)');
      expect(itemRowIsOpen(tester, 0), isTrue);
      expect(_text(tester, 'itemCarb0'), '51');
      expect(_key('itemToggle1'), findsNothing);

      // Closed by hand, it stays closed while rows are added after it.
      await _tap(tester, 'itemToggle0');
      await _tap(tester, 'addItemRow');
      expect(itemRowIsOpen(tester, 0), isFalse);
      expect(itemRowIsOpen(tester, 1), isTrue);
      // And typing elsewhere changes neither.
      await tester.enterText(_key('editorDescription'), 'Rice');
      await tester.pump();
      expect(itemRowIsOpen(tester, 0), isFalse);
      expect(itemRowIsOpen(tester, 1), isTrue);
    });

    testWidgets('Remove is only in the open row; it takes the row and the '
        'totals follow', (tester) async {
      final dao = await _open(tester);
      expect(_key('removeItem0'), findsNothing);
      expect(_key('removeItem1'), findsNothing);
      await _tap(tester, 'itemToggle0');
      expect(_key('removeItem0'), findsOneWidget);
      expect(_key('removeItem1'), findsNothing);
      expect(tester.widget<IconButton>(_key('removeItem0')).tooltip,
          'Remove Grilled chicken (~150 g)');

      await _tap(tester, 'removeItem0');
      expect(_text(tester, 'itemName0'), 'Steamed rice (~180 g)');
      expect(_key('itemName1'), findsNothing);
      expect(itemRowIsOpen(tester, 0), isFalse);
      expect(_text(tester, 'editorCalories'), '234');
      expect(_text(tester, 'editorProtein'), '4');
      expect(_text(tester, 'editorCarbs'), '51');
      expect(_text(tester, 'editorFat'), '0');

      await tester.tap(_key('saveMealButton'));
      await tester.pumpAndSettle();
      expect(dao.fieldUpdates.single.$2!['food_items'],
          [_item('Steamed rice (~180 g)', 234, 4, 51, 0)]);
    });

    testWidgets('two taps on Remove inside one frame take one row',
        (tester) async {
      await _open(tester);
      await _tap(tester, 'itemToggle0');
      // No frame between them: the second finds its row gone. It took the
      // row after it when the button named a place in the list.
      await tester.tap(_key('removeItem0'));
      await tester.tap(_key('removeItem0'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_text(tester, 'itemName0'), 'Steamed rice (~180 g)');
      expect(_text(tester, 'editorCalories'), '234');
    });

    group('a save error in a hidden field opens its row', () {
      testWidgets('carbs that are no number', (tester) async {
        final dao = await _open(tester);
        await _tap(tester, 'itemToggle1');
        await tester.enterText(_key('itemCarb1'), 'abc');
        await tester.pump();
        await _tap(tester, 'itemToggle1');
        expect(itemRowIsOpen(tester, 1), isFalse);

        await tester.tap(_key('saveMealButton'));
        await tester.pumpAndSettle();
        expect(_key('editorErrors'), findsOneWidget);
        expect(
            find.descendant(
                of: _key('editorErrors'),
                matching: find.text('Item 2 carbs must be a number.')),
            findsOneWidget);
        expect(itemRowIsOpen(tester, 1), isTrue,
            reason: 'the field the error names is on the page');
        expect(_text(tester, 'itemCarb1'), 'abc');
        expect(itemRowIsOpen(tester, 0), isFalse,
            reason: 'a row with nothing wrong stays closed');
        expect(dao.fieldUpdates, isEmpty);

        // Fixed and closed again, it saves; the row stays closed.
        await tester.enterText(_key('itemCarb1'), '50');
        await tester.pump();
        await _tap(tester, 'itemToggle1');
        await tester.tap(_key('saveMealButton'));
        await tester.pumpAndSettle();
        expect(
            (dao.fieldUpdates.single.$2!['food_items'] as List)[1]['carbs_g'],
            50);
      });

      testWidgets('fat over the limit, protein below zero: both rows open',
          (tester) async {
        final dao = await _open(tester);
        await openItemRow(tester, 0);
        await openItemRow(tester, 1);
        await tester.enterText(_key('itemFat0'), '2001');
        await tester.enterText(_key('itemPro1'), '-1');
        await tester.pump();
        await closeItemRow(tester, 0);
        await closeItemRow(tester, 1);
        await tester.tap(_key('saveMealButton'));
        await tester.pumpAndSettle();
        final card = _key('editorErrors');
        expect(
            find.descendant(
                of: card,
                matching:
                    find.text('Item 1 fat looks too large (max 2000).')),
            findsOneWidget);
        expect(
            find.descendant(
                of: card,
                matching: find.text('Item 2 protein cannot be negative.')),
            findsOneWidget);
        expect(itemRowIsOpen(tester, 0), isTrue);
        expect(itemRowIsOpen(tester, 1), isTrue);
        expect(dao.fieldUpdates, isEmpty);
      });

      testWidgets('an error in the kcal field, which always shows, opens '
          'nothing', (tester) async {
        final dao = await _open(tester);
        await tester.enterText(_key('itemCal0'), 'abc');
        await tester.tap(_key('saveMealButton'));
        await tester.pumpAndSettle();
        expect(
            find.descendant(
                of: _key('editorErrors'),
                matching: find.text('Item 1 calories must be a number.')),
            findsOneWidget);
        expect(itemRowIsOpen(tester, 0), isFalse);
        expect(itemRowIsOpen(tester, 1), isFalse);
        expect(dao.fieldUpdates, isEmpty);
      });

      testWidgets('zh: the same, in Chinese', (tester) async {
        await _open(tester, locale: const Locale('zh'));
        await openItemRow(tester, 0);
        await tester.enterText(_key('itemPro0'), 'abc');
        await tester.pump();
        await closeItemRow(tester, 0);
        await tester.tap(_key('saveMealButton'));
        await tester.pumpAndSettle();
        expect(
            find.descendant(
                of: _key('editorErrors'),
                matching: find.text('第 1 项食物的蛋白质必须是数字。')),
            findsOneWidget);
        expect(itemRowIsOpen(tester, 0), isTrue);
      });

      testWidgets('a note sent over such a form: the row opens, nothing is '
          'sent', (tester) async {
        final executor = FakeExecutor();
        await _open(tester, noteCorrector: executor);
        await openItemRow(tester, 0);
        await tester.enterText(_key('itemPro0'), 'abc');
        await tester.pump();
        await closeItemRow(tester, 0);
        await tester.enterText(_key('mealNoteField'), 'only half the rice');
        await tester.pump();
        await tester.tap(_key('mealNoteSend'));
        await tester.pumpAndSettle();
        expect(_key('editorErrors'), findsOneWidget);
        expect(itemRowIsOpen(tester, 0), isTrue);
        expect(executor.correctedNotes, isEmpty);
      });
    });

    testWidgets('a newer meal shown in the form starts with its rows closed',
        (tester) async {
      final changed = ValueNotifier<int>(0);
      addTearDown(changed.dispose);
      final dao = await _open(tester, mealsChanged: changed);
      await _tap(tester, 'itemToggle0');
      expect(itemRowIsOpen(tester, 0), isTrue);

      // Another writer changes the meal (a lookup, an Undo elsewhere).
      final snap = (await dao.mealSnapshot(1))!;
      final newer = _bowl(chicken: 'Grilled chicken (~200 g)').analysis;
      expect(
          await dao.updateMealAnalysisIfUnchanged(1,
              expectedRaw: snap.rawAnalysis, analysis: newer),
          isTrue);
      changed.value++;
      await tester.pumpAndSettle();
      expect(_text(tester, 'itemName0'), 'Grilled chicken (~200 g)');
      expect(itemRowIsOpen(tester, 0), isFalse);
      expect(itemRowIsOpen(tester, 1), isFalse);
    });

    testWidgets('while the form waits for an answer the button still opens '
        'the row: its fields are read-only and Remove waits', (tester) async {
      final gate = Completer<void>();
      final executor = FakeExecutor()..onCorrect = () => gate.future;
      await _open(tester, noteCorrector: executor);
      await tester.enterText(_key('mealNoteField'), 'only half the rice');
      await tester.pump();
      await tester.tap(_key('mealNoteSend'));
      await tester.pump();
      expect(_key('mealNoteAsking'), findsOneWidget);
      expect(tester.widget<TextField>(_key('itemCal0')).readOnly, isTrue);

      await _tap(tester, 'itemToggle0');
      expect(itemRowIsOpen(tester, 0), isTrue);
      for (final k in ['itemPortion0', 'itemPro0', 'itemCarb0', 'itemFat0']) {
        expect(tester.widget<TextField>(_key(k)).readOnly, isTrue, reason: k);
      }
      expect(tester.widget<IconButton>(_key('removeItem0')).onPressed, isNull);
      await _tap(tester, 'itemToggle0');
      expect(itemRowIsOpen(tester, 0), isFalse);

      gate.complete();
      await tester.pumpAndSettle();
    });
  });

  group('the button of an item row, to a screen reader (L2)', () {
    for (final (locale, show, hide, renamed, second, hideThird, showThird)
        in [
      (
        const Locale('en'),
        'Show protein, carbs and fat for Grilled chicken (~150 g)',
        'Hide protein, carbs and fat for Grilled chicken (~150 g)',
        'Hide protein, carbs and fat for Chicken thigh',
        'Show protein, carbs and fat for item 2',
        'Hide protein, carbs and fat for item 3',
        'Show protein, carbs and fat for item 3',
      ),
      (
        const Locale('zh'),
        '显示「Grilled chicken (~150 g)」的蛋白质、碳水和脂肪',
        '收起「Grilled chicken (~150 g)」的蛋白质、碳水和脂肪',
        '收起「Chicken thigh」的蛋白质、碳水和脂肪',
        '显示第 2 项食物的蛋白质、碳水和脂肪',
        '收起第 3 项食物的蛋白质、碳水和脂肪',
        '显示第 3 项食物的蛋白质、碳水和脂肪',
      ),
    ]) {
      testWidgets(
          '${locale.languageCode}: it says what it does, for which item, '
          'and whether the row is open', (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester, locale: locale);
        final toggle = _key('itemToggle0');
        expect(
            tester.getSemantics(toggle),
            isSemantics(
              tooltip: show,
              isButton: true,
              hasTapAction: true,
              hasEnabledState: true,
              isEnabled: true,
              hasExpandedState: true,
              isExpanded: false,
            ));
        expect(tester.widget<IconButton>(toggle).tooltip, show);

        await _tap(tester, 'itemToggle0');
        expect(
            tester.getSemantics(toggle),
            isSemantics(
              tooltip: hide,
              isButton: true,
              hasTapAction: true,
              hasExpandedState: true,
              isExpanded: true,
            ));

        // It follows the name as it is typed.
        await tester.enterText(_key('itemName0'), 'Chicken thigh');
        await tester.pump();
        expect(tester.getSemantics(toggle), isSemantics(tooltip: renamed));

        // A row with no name yet goes by its place.
        await tester.enterText(_key('itemName1'), '  ');
        await tester.pump();
        expect(
            tester.getSemantics(_key('itemToggle1')),
            isSemantics(
                tooltip: second, hasExpandedState: true, isExpanded: false));

        // The row Add item makes has no name and starts open: its button
        // says that it hides, and for which place. Closed, that it shows.
        await _tap(tester, 'addItemRow');
        final third = _key('itemToggle2');
        expect(
            tester.getSemantics(third),
            isSemantics(
              tooltip: hideThird,
              isButton: true,
              hasTapAction: true,
              hasExpandedState: true,
              isExpanded: true,
            ));
        expect(tester.widget<IconButton>(third).tooltip, hideThird);
        await _tap(tester, 'itemToggle2');
        expect(
            tester.getSemantics(third),
            isSemantics(
                tooltip: showThird, hasExpandedState: true, isExpanded: false));

        // Remove, in the open row, is a button of its own, named by its
        // item too (C33).
        expect(
            tester.getSemantics(_key('removeItem0')),
            isSemantics(
              tooltip: locale.languageCode == 'zh'
                  ? '移除「Chicken thigh」'
                  : 'Remove Chicken thigh',
              isButton: true,
              hasTapAction: true,
            ));
        semantics.dispose();
      });
    }

    // Every row's fields and Remove had the same names: 'kcal', 'P g',
    // 'C g', 'F g' and 'Remove item' in each row (zh 千卡, 蛋白 g … and
    // 移除), so a control reached by touch, or mid-row, did not say which
    // food it changes (C33, C31). Each keeps its visible label first (what
    // Voice Control users say), then which number it is and for which item,
    // following the name as it is typed; with no name yet, the row's place.
    for (final (locale, kcal, pro, carb, fat, remove, renamedFat,
            renamedRemove, nthCarb, nthRemove) in [
      (
        const Locale('en'),
        'kcal, calories for Grilled chicken (~150 g)',
        'P g, protein for Grilled chicken (~150 g)',
        'C g, carbs for Grilled chicken (~150 g)',
        'F g, fat for Grilled chicken (~150 g)',
        'Remove Grilled chicken (~150 g)',
        'F g, fat for Chicken thigh',
        'Remove Chicken thigh',
        'C g, carbs for item 2',
        'Remove item 2',
      ),
      (
        const Locale('zh'),
        '千卡，「Grilled chicken (~150 g)」的热量',
        '蛋白 g，「Grilled chicken (~150 g)」的蛋白质',
        '碳水 g，「Grilled chicken (~150 g)」的碳水',
        '脂肪 g，「Grilled chicken (~150 g)」的脂肪',
        '移除「Grilled chicken (~150 g)」',
        '脂肪 g，「Chicken thigh」的脂肪',
        '移除「Chicken thigh」',
        '碳水 g，第 2 项食物的碳水',
        '移除第 2 项食物',
      ),
    ]) {
      testWidgets(
          '${locale.languageCode}: its fields and Remove say which item they '
          'change (C33)', (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester, locale: locale);
        await _tap(tester, 'itemToggle0');
        await _tap(tester, 'itemToggle1');
        String field(String key) => tester
            .getSemantics(find.descendant(
                of: _key(key), matching: find.byType(EditableText)))
            .getSemanticsData()
            .label;
        expect(field('itemCal0'), kcal);
        expect(field('itemPro0'), pro);
        expect(field('itemCarb0'), carb);
        expect(field('itemFat0'), fat);
        expect(tester.getSemantics(_key('removeItem0')),
            isSemantics(tooltip: remove, isButton: true, hasTapAction: true));
        expect(tester.widget<IconButton>(_key('removeItem0')).tooltip, remove);
        // The other row's say its own item.
        expect(field('itemFat1'), isNot(fat));
        expect(tester.widget<IconButton>(_key('removeItem1')).tooltip,
            isNot(remove));
        // Drawn as before: the short label, the unit.
        expect(
            find.descendant(
                of: _key('itemPro0'),
                matching:
                    find.text(locale.languageCode == 'zh' ? '蛋白 g' : 'P g')),
            findsOneWidget);

        // They follow the name as it is typed.
        await tester.enterText(_key('itemName0'), 'Chicken thigh');
        await tester.pump();
        expect(field('itemFat0'), renamedFat);
        expect(tester.widget<IconButton>(_key('removeItem0')).tooltip,
            renamedRemove);

        // A row with no name yet goes by its place.
        await tester.enterText(_key('itemName1'), '  ');
        await tester.pump();
        expect(field('itemCarb1'), nthCarb);
        expect(tester.widget<IconButton>(_key('removeItem1')).tooltip,
            nthRemove);
        semantics.dispose();
      });
    }

    testWidgets('a screen reader opens and closes the row with it',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      tester.semantics.tap(find.semantics.byPredicate((node) =>
          node.tooltip ==
          'Show protein, carbs and fat for Steamed rice (~180 g)'));
      await tester.pump();
      expect(itemRowIsOpen(tester, 1), isTrue);
      expect(itemRowIsOpen(tester, 0), isFalse);
      semantics.dispose();
    });

    for (final scale in [1.0, 53 / 17]) {
      testWidgets(
          'at ${scale.toStringAsFixed(2)}x the button and Remove are at '
          'least 44 pt each way', (tester) async {
        await _open(tester, scale: scale, size: const Size(375, 6000));
        await _tap(tester, 'itemToggle0');
        for (final k in ['itemToggle0', 'itemToggle1', 'removeItem0']) {
          final size = tester.getSize(_key(k));
          expect(size.width, greaterThanOrEqualTo(44), reason: k);
          expect(size.height, greaterThanOrEqualTo(44), reason: k);
        }
      });
    }

    for (final scale in [1.0, 2.0]) {
      testWidgets(
          'at ${scale.toStringAsFixed(2)}x the focus goes name, kcal, the '
          'button, then the open row\'s fields, then Remove', (tester) async {
        await _open(tester, scale: scale, size: const Size(390, 4000));
        // The first row open, the second closed.
        await _tap(tester, 'itemToggle0');
        expect(await _focusWalk(tester, 'itemName0', 17), [
          'itemName0',
          'itemCal0',
          'itemToggle0',
          'itemPortion0',
          for (var i = 0; i < 5; i++) 'itemPortionTimes0',
          'itemPro0',
          'itemCarb0',
          'itemFat0',
          'removeItem0',
          'itemName1',
          'itemCal1',
          'itemToggle1',
          'addItemRow',
        ]);
      });
    }
  });

  group('the rows fit the page (L2)', () {
    // A name that wraps on a narrow phone, and one that does not.
    for (final (locale, chicken) in [
      (const Locale('en'), 'Caesar salad, croutons, parmesan (~170 g)'),
      (const Locale('zh'), '凯撒沙拉，面包丁，帕玛森芝士（约170克）'),
      (const Locale('en'), 'Egg'),
    ]) {
      for (final width in [375.0, 320.0]) {
        testWidgets(
            '${locale.languageCode} at ${width.round()} pt, "$chicken": '
            'name, kcal and button on one line; open, the portion under '
            'them, and the three under that',
            (tester) async {
          await _open(tester,
              meal: _bowl(chicken: chicken),
              locale: locale,
              size: Size(width, 2400));
          expect(tester.takeException(), isNull);
          Rect r(String k) => _rect(tester, k);
          const edge = 16.0;

          void expectLine(int i) {
            final name = r('itemName$i');
            final kcal = r('itemCal$i');
            final toggle = r('itemToggle$i');
            expect(name.left, edge, reason: 'row $i');
            expect(kcal.top, name.top,
                reason: 'row $i: kcal starts level with the name');
            expect(toggle.top, name.top, reason: 'row $i');
            expect(kcal.left, greaterThan(name.right), reason: 'row $i');
            expect(toggle.left, greaterThanOrEqualTo(kcal.right - 0.01),
                reason: 'row $i');
            expect(toggle.right, moreOrLessEquals(width - edge, epsilon: 0.01),
                reason: 'row $i');
            // Room for a name beside them.
            expect(name.width, greaterThanOrEqualTo(96), reason: 'row $i');
            for (final k in ['itemName$i', 'itemCal$i']) {
              _expectUncut(tester, k);
            }
          }

          expectLine(0);
          expectLine(1);
          // The second row starts under the whole first row.
          expect(r('itemName1').top, greaterThan(r('itemName0').bottom));
          expect(r('itemName1').top, greaterThan(r('itemToggle0').bottom));

          await _tap(tester, 'itemToggle0');
          expect(tester.takeException(), isNull);
          expectLine(0);
          final portion = r('itemPortion0');
          final pro = r('itemPro0');
          final carb = r('itemCarb0');
          final fat = r('itemFat0');
          final remove = r('removeItem0');
          expect(portion.top, greaterThan(r('itemName0').bottom));
          expect(portion.top, greaterThan(r('itemCal0').bottom));
          expect(portion.left, edge);
          expect(portion.right,
              moreOrLessEquals(r('itemCal0').right, epsilon: 0.01));
          expect(pro.top, greaterThan(portion.bottom));
          expect(carb.top, pro.top);
          expect(fat.top, pro.top);
          expect(pro.left, edge);
          expect(carb.left, greaterThan(pro.right));
          expect(fat.left, greaterThan(carb.right));
          expect(carb.width, moreOrLessEquals(pro.width, epsilon: 0.01));
          expect(fat.width, moreOrLessEquals(pro.width, epsilon: 0.01));
          // They end where kcal ends; Remove is under the button.
          expect(fat.right,
              moreOrLessEquals(r('itemCal0').right, epsilon: 0.01));
          expect(remove.left,
              moreOrLessEquals(r('itemToggle0').left, epsilon: 0.01));
          expect(remove.right, moreOrLessEquals(width - edge, epsilon: 0.01));
          expect(remove.center.dy, moreOrLessEquals(fat.center.dy, epsilon: 1));
          for (final k in const [
            'itemPortion0',
            'itemPro0',
            'itemCarb0',
            'itemFat0',
          ]) {
            _expectUncut(tester, k);
          }
          // The next row starts under the open one.
          expect(r('itemName1').top, greaterThan(fat.bottom));
          expect(r('itemName1').top, greaterThan(remove.bottom));
        });
      }
    }

    // '蛋白 g' is wider than a third of the row holds: cut to '蛋白…' in an
    // empty field on a 320 pt phone, and at a larger text size on others.
    for (final locale in const [Locale('en'), Locale('zh')]) {
      for (final width in [375.0, 320.0]) {
        for (final scale in [1.0, 1.35, 1.5]) {
          testWidgets(
              "${locale.languageCode} at ${width.round()} pt, ${scale}x: the "
              "macro fields' labels are whole, in an empty row too",
              (tester) async {
            await _open(tester,
                meal: _bowl(chicken: 'Egg', rice: 'Rice'),
                locale: locale,
                size: Size(width, 3000),
                scale: scale);
            await _tap(tester, 'itemToggle0');
            for (final empty in [false, true]) {
              for (final k in const ['itemPro0', 'itemCarb0', 'itemFat0']) {
                if (empty) {
                  await tester.enterText(_key(k), '');
                  FocusManager.instance.primaryFocus?.unfocus();
                  await tester.pumpAndSettle();
                }
                _expectUncut(tester, k);
                final label = tester.getRect(find.descendant(
                    of: _key(k), matching: find.textContaining(' g')));
                final field = _rect(tester, k);
                expect(label.left, greaterThan(field.left), reason: k);
                expect(label.right, lessThan(field.right), reason: k);
              }
            }
            expect(tester.takeException(), isNull);
          });
        }
      }
    }

    testWidgets('the kcal field shows the largest number whole', (tester) async {
      await _open(tester, size: const Size(375, 2400));
      // With the iPhone's digits a decimal fits too (the test font draws
      // the point as wide as a digit).
      for (final typed in ['20000', if (haveIphoneFonts) '1234.5']) {
        await tester.enterText(_key('itemCal1'), typed);
        await tester.pump();
        final editable = tester
            .state<EditableTextState>(find.descendant(
                of: _key('itemCal1'), matching: find.byType(EditableText)))
            .renderEditable;
        final boxes = editable.getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: typed.length));
        // Not scrolled inside the field: its first digit starts where the
        // text does (a glyph's own side bearing aside), its last ends in it.
        expect(boxes.first.left, greaterThan(-1),
            reason: '"$typed" starts before the field');
        expect(boxes.last.right, lessThanOrEqualTo(editable.size.width),
            reason: '"$typed" runs past the field');
      }
    });

    testWidgets('a closed row is one line high, an open row three, or four '
        'with the multiples of the amount its name states',
        (tester) async {
      await _open(tester, meal: _bowl(chicken: 'Egg', rice: 'Rice'));
      double pitch() =>
          _rect(tester, 'itemName1').top - _rect(tester, 'itemName0').top;
      // A line is as high as its field, or the button beside it.
      final line = max(_rect(tester, 'itemCal0').height,
          _rect(tester, 'itemToggle0').height);
      final closed = pitch();
      expect(closed, moreOrLessEquals(line + 12, epsilon: 0.01));
      await _tap(tester, 'itemToggle0');
      // The portion's line has no button beside it.
      final portion = _rect(tester, 'itemPortion0').height;
      expect(portion, _rect(tester, 'itemCal0').height);
      expect(pitch(),
          moreOrLessEquals(closed + 6 + portion + 6 + line, epsilon: 0.01));
      await _tap(tester, 'itemToggle0');
      expect(pitch(), closed);
      expect(_key('itemPortionTimes0'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: _bowl(chicken: 'Egg (50 g)', rice: 'Rice'));
      await _tap(tester, 'itemToggle0');
      expect(_key('itemPortionTimes0'), findsOneWidget);
      // The test font, a full em per letter, breaks the multiples' line.
      if (haveIphoneFonts) {
        expect(
            pitch(),
            moreOrLessEquals(
                closed + 6 + portion + 8 + 48 + 4 + 6 + line, epsilon: 0.01));
      }
    });

    for (final locale in const [Locale('en'), Locale('zh')]) {
      for (final scale in [2.0, 53 / 17]) {
        testWidgets(
            '${locale.languageCode} at ${scale.toStringAsFixed(2)}x on '
            '375 pt: the name takes a line, kcal and the button sit under '
            "it; open, the four stack as the totals' do", (tester) async {
          await _open(tester,
              locale: locale, scale: scale, size: const Size(375, 6000));
          expect(tester.takeException(), isNull);
          Rect r(String k) => _rect(tester, k);
          const width = 375.0;
          const edge = 16.0;

          void expectStacked(int i) {
            final name = r('itemName$i');
            final kcal = r('itemCal$i');
            final toggle = r('itemToggle$i');
            expect(name.left, edge, reason: 'row $i');
            expect(name.right, moreOrLessEquals(width - edge, epsilon: 0.01),
                reason: 'row $i: the name has the whole line');
            expect(kcal.top, greaterThan(name.bottom), reason: 'row $i');
            expect(kcal.left, edge, reason: 'row $i');
            expect(toggle.left, greaterThanOrEqualTo(kcal.right - 0.01),
                reason: 'row $i');
            expect(toggle.right, moreOrLessEquals(width - edge, epsilon: 0.01),
                reason: 'row $i');
            expect(toggle.center.dy,
                moreOrLessEquals(kcal.center.dy, epsilon: 0.01),
                reason: 'row $i: the button is on the kcal line');
            for (final k in ['itemName$i', 'itemCal$i']) {
              _expectUncut(tester, k);
            }
          }

          expectStacked(0);
          expectStacked(1);
          expect(r('itemName1').top, greaterThan(r('itemCal0').bottom));

          await _tap(tester, 'itemToggle0');
          expect(tester.takeException(), isNull);
          expectStacked(0);
          // One a line, as wide as the totals' protein, carbs and fat.
          final total = r('editorProtein');
          var above = r('itemCal0');
          for (final k in const [
            'itemPortion0',
            'itemPro0',
            'itemCarb0',
            'itemFat0',
          ]) {
            final field = r(k);
            expect(field.top, greaterThan(above.bottom), reason: k);
            expect(field.left, total.left, reason: k);
            expect(field.right, moreOrLessEquals(total.right, epsilon: 0.01),
                reason: k);
            _expectUncut(tester, k);
            above = field;
          }
          final remove = r('removeItem0');
          expect(remove.top, greaterThanOrEqualTo(above.bottom - 0.01));
          expect(remove.right, moreOrLessEquals(width - edge, epsilon: 0.01));
          expect(r('itemName1').top, greaterThan(remove.bottom));
        });
      }
    }
  });
}
