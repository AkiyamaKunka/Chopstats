/// Putting a number or a food right in Edit meal: a number is selected as
/// its field gets the focus, Remove and the numbers that follow a portion
/// are clear of Save while the portion is typed, a removed food comes back
/// with Undo, ×½ to ×2 write a portion in one tap, and a food added with no
/// numbers says that it counts as 0 and can be asked about.
library;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart' show withEatenShare;
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';
import 'quick_check_fixtures.dart';

final _en = lookupAppLocalizations(const Locale('en'));
const _day = '2026-12-21';
DateTime _clock() => DateTime(2026, 12, 21, 18, 30);

Finder _key(String key) => find.byKey(Key(key));

String _text(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

/// The totals and every row of the form.
List<String> _form(WidgetTester tester, {int rows = 2}) => [
      for (final key in [
        'editorCalories',
        'editorProtein',
        'editorCarbs',
        'editorFat',
        for (var i = 0; i < rows; i++) ...['itemName$i', 'itemCal$i'],
      ])
        _text(tester, key),
    ];

Future<(FakeDao, FakeExecutor)> _open(
  WidgetTester tester, {
  Meal? meal,
  bool newMeal = false,
  int? openItem,
  Size size = const Size(390, 2600),
  Locale locale = const Locale('en'),
  double scale = 1,
}) async {
  final dao = FakeDao();
  if (!newMeal) dao.seed(meal ?? checkMeal(date: _day));
  final ai = FakeExecutor();
  tester.view.viewInsets = FakeViewPadding.zero;
  await pumpApp(
      tester,
      MealEditorScreen(
          dao: dao,
          meal: newMeal ? null : dao.byId(7),
          now: _clock,
          openItem: openItem,
          noteCorrector: ai,
          settings: FakeSettings(apiKey: 'k')),
      size: size,
      locale: locale,
      scale: scale,
      padding: const EdgeInsets.only(top: 20));
  await tester.pumpAndSettle();
  return (dao, ai);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

/// Past the moment in which a button that just came up takes no tap, and
/// the one a name rests before its row says anything.
Future<void> _wait(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 750));
  await tester.pump(const Duration(milliseconds: 550));
}

/// What the keyboard sends for [text] typed over the selection.
Future<void> _type(WidgetTester tester, String key, String text) async {
  final now = tester.widget<TextField>(_key(key)).controller!.value;
  tester.testTextInput
      .updateEditingValue(now.replaced(now.selection, text));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadIphoneFonts);

  group('a number is selected as its field gets the focus', () {
    testWidgets('what is typed takes its place, and the kcal follows',
        (tester) async {
      await _open(tester);
      await _tap(tester, 'itemToggle1');
      await _tap(tester, 'itemPortion1');
      await _type(tester, 'itemPortion1', '120');
      expect(_text(tester, 'itemPortion1'), '120');
      expect(_text(tester, 'itemName1'), 'Steamed rice (~120 g)');
      expect(_text(tester, 'itemCal1'), '153');

      await _tap(tester, 'itemCal0');
      await _type(tester, 'itemCal0', '400');
      expect(_text(tester, 'itemCal0'), '400');
      await _tap(tester, 'editorProtein');
      await _type(tester, 'editorProtein', '20');
      expect(_text(tester, 'editorProtein'), '20');
    });

    testWidgets('a tap in a field that has it puts the cursor there',
        (tester) async {
      await _open(tester);
      await _tap(tester, 'editorCalories');
      await tester.pump(const Duration(seconds: 1));
      await _tap(tester, 'editorCalories');
      final now =
          tester.widget<TextField>(_key('editorCalories')).controller!;
      expect(now.selection.isCollapsed, isTrue);
      expect(now.text, '700');
    });

    testWidgets('a name and the description keep the cursor', (tester) async {
      await _open(tester);
      for (final key in ['editorDescription', 'itemName0']) {
        await _tap(tester, key);
        expect(
            tester
                .widget<TextField>(_key(key))
                .controller!
                .selection
                .isCollapsed,
            isTrue,
            reason: key);
      }
    });
  });

  for (final (size, keyboard) in [
    (const Size(390, 844), 336.0),
    (const Size(375, 667), 260.0),
  ]) {
    testWidgets(
        'with the keyboard up on a portion at ${size.width.round()} pt, the '
        'row is in view and nothing of it is under Save', (tester) async {
      await _open(tester, size: size, openItem: 1);
      tester.view.viewInsets = FakeViewPadding(
          bottom: keyboard * tester.view.devicePixelRatio);
      addTearDown(() => tester.view.viewInsets = FakeViewPadding.zero);
      await tester.pumpAndSettle();
      final save = tester.getRect(_key('saveMealButton'));
      for (final key in [
        'itemCal1',
        'itemPortion1',
        'itemPortionTimes1',
        'itemFat1',
        'removeItem1',
      ]) {
        final rect = tester.getRect(_key(key));
        expect(rect.overlaps(save), isFalse, reason: key);
        expect(rect.top, greaterThanOrEqualTo(20 + kToolbarHeight),
            reason: key);
        expect(rect.bottom, lessThanOrEqualTo(size.height - keyboard),
            reason: key);
      }
    }, skip: !haveIphoneFonts);
  }

  group('Remove', () {
    testWidgets('leaves the food with Undo where it stood; Undo puts every '
        'number back, and nothing is left to save', (tester) async {
      final (dao, _) = await _open(tester);
      final before = _form(tester);
      await _tap(tester, 'itemToggle0');
      final stood = tester.getRect(_key('itemName0'));
      await _tap(tester, 'removeItem0');
      expect(find.text('Removed Stir-fried pork'), findsOneWidget);
      expect(tester.getRect(_key('itemRemoved')).top,
          closeTo(stood.top, 12));
      expect(_text(tester, 'editorCalories'), '230');
      await _wait(tester);
      await _tap(tester, 'itemRemovedUndo');
      expect(_key('itemRemoved'), findsNothing);
      expect(_form(tester), before);
      expect(_key('removeItem0'), findsOneWidget, reason: 'open, as it was');
      expect(_key('mealCheckEditFirst'), findsNothing,
          reason: 'the form is the stored meal again');
      await _tap(tester, 'saveMealButton');
      expect(dao.byId(7).analysis['food_items'],
          checkMeal(date: _day).analysis['food_items']);
    });

    testWidgets('the second tap of two does not undo it', (tester) async {
      await _open(tester);
      await _tap(tester, 'itemToggle1');
      await _tap(tester, 'removeItem1');
      await tester.tap(_key('itemRemovedUndo'), warnIfMissed: false);
      await tester.pump();
      expect(_key('itemRemoved'), findsOneWidget);
      await _wait(tester);
    });

    testWidgets('of the only food, undone: the meal has its numbers again',
        (tester) async {
      await _open(tester,
          meal: checkMeal(date: _day, items: [riceItem]));
      final before = _form(tester, rows: 1);
      await _tap(tester, 'itemToggle0');
      await _tap(tester, 'removeItem0');
      expect(_text(tester, 'editorCalories'), '0');
      await _wait(tester);
      await _tap(tester, 'itemRemovedUndo');
      expect(_form(tester, rows: 1), before);
    });

    testWidgets('totals the foods lack are whole again after Undo',
        (tester) async {
      final meal = checkMeal(date: _day);
      final analysis = {
        ...meal.analysis,
        'food_items': [
          for (final food in meal.analysis['food_items'] as List)
            {...food as Map, 'protein_g': 0, 'carbs_g': 0, 'fat_g': 0},
        ],
      };
      await _open(tester,
          meal: Meal(
              id: 7,
              date: meal.date,
              time: meal.time,
              timestamp: meal.timestamp,
              source: meal.source,
              imageHash: meal.imageHash,
              analysis: analysis));
      List<String> all() => [
            ..._form(tester),
            for (var i = 0; i < 2; i++) ...[
              _text(tester, 'itemPro$i'),
              _text(tester, 'itemFat$i'),
            ],
          ];
      await _tap(tester, 'itemToggle0');
      await _tap(tester, 'itemToggle1');
      final before = all();
      await _tap(tester, 'removeItem1');
      expect(_text(tester, 'itemPro0'), isNot('0'), reason: 'its share');
      await _wait(tester);
      await _tap(tester, 'itemRemovedUndo');
      expect(all(), before);
    });

    testWidgets('undone after something else was typed: that stays, and the '
        'totals count both', (tester) async {
      await _open(tester);
      await _tap(tester, 'itemToggle0');
      await _tap(tester, 'removeItem0');
      await tester.enterText(_key('itemCal0'), '100');
      await _wait(tester);
      await _tap(tester, 'itemRemovedUndo');
      expect(_text(tester, 'itemName0'), startsWith('Stir-fried pork'));
      expect(_text(tester, 'itemCal0'), '470');
      expect(_text(tester, 'itemCal1'), '100');
      expect(_text(tester, 'editorCalories'), '570');
    });

    testWidgets('undone after only the description was typed: a total the '
        'foods do not add up to is back too', (tester) async {
      final meal = checkMeal(date: _day);
      await _open(tester,
          meal: Meal(
              id: 7,
              date: meal.date,
              time: meal.time,
              timestamp: meal.timestamp,
              source: meal.source,
              imageHash: meal.imageHash,
              analysis: {...meal.analysis, 'total_calories': 1000}));
      final before = _form(tester);
      await _tap(tester, 'itemToggle1');
      await _tap(tester, 'removeItem1');
      await tester.enterText(_key('editorDescription'), 'Dinner');
      await _wait(tester);
      await _tap(tester, 'itemRemovedUndo');
      expect(_form(tester), before);
      expect(_text(tester, 'editorCalories'), '1000');
      expect(_text(tester, 'editorDescription'), 'Dinner');
    });

    testWidgets('undone in the middle of a number of another food: its grams '
        'are those of the number typed, not of its first digit',
        (tester) async {
      await _open(tester);
      final before = _form(tester);
      await _tap(tester, 'itemToggle0');
      await _tap(tester, 'itemToggle1');
      await _tap(tester, 'itemCal0');
      await _type(tester, 'itemCal0', '4');
      await _tap(tester, 'removeItem1');
      await _wait(tester);
      await _tap(tester, 'itemRemovedUndo');
      await tester.enterText(_key('itemCal0'), '470');
      await tester.pump();
      expect(_text(tester, 'itemPro0'), '26');
      expect(_text(tester, 'itemFat0'), '36');
      expect(_form(tester), before);
    });

    testWidgets('each food removed takes the place of the last; an empty row '
        'says nothing', (tester) async {
      await _open(tester);
      await _tap(tester, 'addItemRow');
      await _tap(tester, 'removeItem2');
      expect(_key('itemRemoved'), findsNothing);
      await _tap(tester, 'itemToggle0');
      await _tap(tester, 'removeItem0');
      await _tap(tester, 'itemToggle0');
      await _tap(tester, 'removeItem0');
      expect(find.text('Removed Steamed rice'), findsOneWidget);
      expect(_key('itemRemoved'), findsOneWidget);
      await _wait(tester);
      await _tap(tester, 'itemRemovedUndo');
      expect(_text(tester, 'itemCal0'), '230');
      expect(_text(tester, 'editorCalories'), '230');
    });
  });

  group('a multiple of the amount as logged', () {
    Future<void> times(WidgetTester tester, String by) async {
      await tester.tap(find.descendant(
          of: _key('itemPortionTimes1'), matching: find.text(by)));
      await tester.pumpAndSettle();
    }

    Set<double> selected(WidgetTester tester) => tester
        .widget<SegmentedButton<double>>(find.descendant(
            of: _key('itemPortionTimes1'),
            matching: find.byType(SegmentedButton<double>)))
        .selected;

    testWidgets('writes the portion, the food\'s numbers and the total '
        'follow; it never compounds, and ×1 is the way back', (tester) async {
      await _open(tester);
      final before = _form(tester);
      await _tap(tester, 'itemToggle1');
      expect(selected(tester), {1.0});
      await times(tester, '×½');
      expect(_text(tester, 'itemPortion1'), '90');
      expect(_text(tester, 'itemName1'), 'Steamed rice (~90 g)');
      expect(_text(tester, 'itemCal1'), '115');
      expect(_text(tester, 'editorCalories'), '585');
      expect(selected(tester), {0.5});
      await times(tester, '×1½');
      expect(_text(tester, 'itemPortion1'), '270');
      expect(_text(tester, 'itemCal1'), '345');
      await times(tester, '×1');
      expect(_form(tester), before);
      await tester.enterText(_key('itemPortion1'), '100');
      await tester.pump();
      expect(selected(tester), isEmpty);
    });

    for (final (name, tap, then) in [
      ('Pizza (2 slices)', '×½', 'Pizza (1 slice)'),
      ('Cooked rice (1 cup)', '×2', 'Cooked rice (2 cups)'),
    ]) {
      testWidgets('$name $tap stays there, and ×1 is the way back',
          (tester) async {
        await _open(tester,
            meal: checkMeal(
                date: _day, items: [porkItem, checkedItem(name, 560)]));
        final before = _form(tester);
        await _tap(tester, 'itemToggle1');
        await times(tester, tap);
        expect(_text(tester, 'itemName1'), then);
        expect(selected(tester), {tap == '×2' ? 2.0 : 0.5});
        await times(tester, '×1');
        expect(_form(tester), before);
      });
    }

    testWidgets('never writes an amount the field does not take',
        (tester) async {
      final (dao, _) = await _open(tester,
          meal: checkMeal(
              date: _day,
              items: [porkItem, checkedItem('Butter (~7.5 g)', 54)]));
      await _tap(tester, 'itemToggle1');
      await times(tester, '×¾');
      expect(_text(tester, 'itemPortion1'), '5.63');
      expect(_text(tester, 'itemName1'), 'Butter (~5.63 g)');
      expect(_text(tester, 'itemCal1'), '41');
      await _tap(tester, 'saveMealButton');
      expect(_key('editorErrors'), findsNothing);
      expect((dao.byId(7).analysis['food_items'] as List)[1]['name'],
          'Butter (~5.63 g)');
    });

    testWidgets('is still the one in use once saved: on the page that stays '
        'open, and when the meal is opened again', (tester) async {
      final (dao, _) = await _open(tester);
      await _tap(tester, 'itemToggle1');
      await times(tester, '×½');
      await _tap(tester, 'mealCheckSaveFirst');
      expect(_text(tester, 'itemPortion1'), '90');
      expect(selected(tester), {0.5});

      final saved = dao.byId(7);
      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: saved);
      await _tap(tester, 'itemToggle1');
      expect(selected(tester), {0.5});
      await times(tester, '×1');
      expect(_text(tester, 'itemName1'), 'Steamed rice (~180 g)');
      expect(_text(tester, 'itemCal1'), '230');
      expect(_text(tester, 'editorCalories'), '700');
    });

    testWidgets('of a food given another name, once saved, is one of the '
        'amount it was saved with', (tester) async {
      final (dao, _) = await _open(tester);
      await _tap(tester, 'itemToggle1');
      await times(tester, '×½');
      await tester.enterText(_key('itemName1'), 'Pasta (~90 g)');
      await _wait(tester);
      await _tap(tester, 'saveMealButton');
      final saved = dao.byId(7);
      await tester.pumpWidget(const SizedBox());
      await _open(tester, meal: saved);
      await _tap(tester, 'itemToggle1');
      expect(selected(tester), {1.0});
    });

    testWidgets('tells a screen reader the calories it gives', (tester) async {
      await _open(tester);
      await _tap(tester, 'itemToggle1');
      tester.takeAnnouncements();
      await times(tester, '×½');
      expect([for (final a in tester.takeAnnouncements()) a.message],
          ['115 kcal']);
    });

    for (final size in [const Size(375, 667), const Size(320, 568)]) {
      testWidgets('is there at the largest text too, on more lines '
          '(${size.width.round()} pt)', (tester) async {
        await _open(tester, size: size, scale: 53 / 17, openItem: 1);
        for (final (by, kcal) in [
          ('×½', '115'),
          ('×¾', '173'),
          ('×1½', '345'),
          ('×2', '460'),
          ('×1', '230'),
        ]) {
          final button = find.descendant(
              of: _key('itemPortionTimes1'), matching: find.text(by));
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          expect(button.hitTestable(), findsOneWidget, reason: by);
          await times(tester, by);
          expect(_text(tester, 'itemCal1'), kcal, reason: by);
        }
        expect(tester.takeException(), isNull);
      }, skip: !haveIphoneFonts);
    }

    testWidgets('is not there for a food that states no amount, one added by '
        'hand, and one of which a part was eaten', (tester) async {
      await _open(tester,
          meal: checkMeal(
              date: _day,
              items: [porkItem, checkedItem('Steamed rice', 230)]));
      await _tap(tester, 'itemToggle1');
      expect(find.text('×½'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      final whole = checkMeal(date: _day);
      await _open(tester,
          meal: Meal(
              id: 7,
              date: whole.date,
              time: whole.time,
              timestamp: whole.timestamp,
              source: whole.source,
              imageHash: whole.imageHash,
              corrected: true,
              analysis: withEatenShare(whole.analysis, 0.5,
                  atIso: '2026-12-21T18:00:00')));
      await _tap(tester, 'itemToggle1');
      expect(_key('itemPortion1'), findsOneWidget);
      expect(find.text('×½'), findsNothing);
    });

    testWidgets('is spoken as what it is', (tester) async {
      final handle = tester.ensureSemantics();
      await _open(tester);
      await _tap(tester, 'itemToggle1');
      expect(find.bySemanticsLabel('Portion, half'), findsOneWidget);
      expect(find.bySemanticsLabel('Portion, as logged'), findsOneWidget);
      handle.dispose();
    });
  });

  testWidgets('a new meal shows no total until it has a number',
      (tester) async {
    await _open(tester, newMeal: true);
    expect(_key('editorTotalLine'), findsNothing);
    expect(find.text(_en.macroNoBreakdown), findsNothing);
    await tester.enterText(_key('editorCalories'), '300');
    await tester.pumpAndSettle();
    expect(_key('editorTotalLine'), findsOneWidget);
    await tester.enterText(_key('editorCalories'), '');
    await tester.enterText(_key('editorProtein'), '20');
    await tester.pumpAndSettle();
    expect(_key('editorTotalLine'), findsOneWidget);
  });

  group('a food added with no numbers', () {
    Future<void> add(WidgetTester tester, String name) async {
      await _tap(tester, 'addItemRow');
      await tester.enterText(_key('itemName2'), name);
      await _wait(tester);
    }

    testWidgets('says that it counts as 0, until a number is typed',
        (tester) async {
      await _open(tester);
      await _tap(tester, 'addItemRow');
      expect(find.text(_en.editorNoNumbers), findsNothing);
      await tester.enterText(_key('itemName2'), 'Fried egg');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(_en.editorNoNumbers), findsNothing,
          reason: 'the name is still being typed');
      await _wait(tester);
      expect(_key('itemNoNumbers2'), findsOneWidget);
      await tester.enterText(_key('itemCal2'), '90');
      await tester.pump();
      expect(_key('itemNoNumbers2'), findsNothing);
      expect(_key('itemEstimate2'), findsNothing);
    });

    testWidgets('or a food under another name keeps Save now away: stored '
        'from there, the row would say nothing more', (tester) async {
      final (dao, _) = await _open(tester);
      await add(tester, 'Fried egg');
      expect(_key('mealCheckEditFirst'), findsOneWidget);
      expect(_key('mealCheckSaveFirst'), findsNothing);
      await tester.enterText(_key('itemCal2'), '90');
      await tester.pumpAndSettle();
      expect(_key('mealCheckSaveFirst'), findsOneWidget);

      await tester.enterText(_key('itemName1'), 'Pasta (~180 g)');
      await _wait(tester);
      expect(_key('mealCheckSaveFirst'), findsNothing);
      expect(_key('itemOldNumbers1'), findsOneWidget);
      await _tap(tester, 'saveMealButton');
      expect(dao.byId(7).analysis['total_calories'], 790,
          reason: 'Save is there as ever');
    });

    testWidgets('Correct with AI fills that food and no other, with Undo',
        (tester) async {
      final (dao, ai) = await _open(tester);
      ai.nextNoteOutcome = const MealNoteOutcome(
          reply: MealCorrected(MealCorrectionProposal(changed: {
        0: MealCorrectionItem(
            name: 'Stir-fried pork (~280 g)',
            calories: 999,
            protein: 1,
            carbs: 1,
            fat: 1),
        2: MealCorrectionItem(
            name: 'Fried egg (~50 g)',
            calories: 90,
            protein: 6,
            carbs: 0.5,
            fat: 7),
      })));
      await add(tester, 'Fried egg');
      await _tap(tester, 'itemEstimate2');
      final (sent, note) = ai.correctedNotes.single;
      expect(note, _en.editorAddedNote('Fried egg'));
      expect([for (final i in sent.items) i.name], contains('Fried egg'));
      expect(_text(tester, 'itemName2'), 'Fried egg (~50 g)');
      expect(_text(tester, 'itemCal2'), '90');
      expect(_text(tester, 'itemCal0'), '470', reason: 'not asked about');
      expect(_text(tester, 'editorCalories'), '790');
      expect(dao.fieldUpdates, isEmpty, reason: 'nothing saved yet');
      await _tap(tester, 'mealNoteUndo');
      expect(_text(tester, 'itemCal2'), '');
      expect(_text(tester, 'editorCalories'), '700');
    });

    testWidgets('an answer that gives it back as a new food fills its row',
        (tester) async {
      final (_, ai) = await _open(tester);
      ai.nextNoteOutcome = const MealNoteOutcome(
          reply: MealCorrected(MealCorrectionProposal(added: [
        MealCorrectionItem(
            name: 'Fried egg (1 large)',
            calories: 90,
            protein: 6,
            carbs: 0.5,
            fat: 7),
      ])));
      await add(tester, 'Fried egg');
      await _tap(tester, 'itemEstimate2');
      expect(_text(tester, 'itemCal2'), '90');
      expect(_key('itemName3'), findsNothing);
      expect(_text(tester, 'editorCalories'), '790');
    });

    testWidgets('on a new meal, which no note can be about, it only says so',
        (tester) async {
      await _open(tester, newMeal: true);
      await _tap(tester, 'addItemRow');
      await tester.enterText(_key('itemName0'), 'Fried egg');
      await _wait(tester);
      expect(_key('itemNoNumbers0'), findsOneWidget);
      expect(_key('itemEstimate0'), findsNothing);
    });
  });
}
