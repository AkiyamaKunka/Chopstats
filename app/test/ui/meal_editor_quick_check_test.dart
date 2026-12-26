/// Quick check on Edit meal: the card stands under the foods of a stored
/// photo meal, one tap stores the answer at once, and the form then
/// shows the meal as it is stored. What the card itself does is
/// meal_check_panel_test.dart's.
library;

import 'dart:async';

import 'package:calorie_tracker/core/coerce.dart' show safeFoodItems;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/usual/usual_foods.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/editor_rows.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';
import 'quick_check_fixtures.dart';

final _en = lookupAppLocalizations(const Locale('en'));
const _day = '2026-12-21';
DateTime _clock() => DateTime(2026, 12, 21, 18, 30);

Finder _key(String key) => find.byKey(Key(key));
final _card = _key('mealCheckPanel');
Finder _answer(String text) =>
    find.descendant(of: _card, matching: find.text(text));

/// The insets of an iPhone with a Dynamic Island.
const _insets = EdgeInsets.only(top: 47, bottom: 34);

/// Edit meal over 'home' on [meal], or on meal 7 as [dao] holds it.
Future<void> _open(
  WidgetTester tester,
  FakeDao dao, {
  Meal? meal,
  UsualFoods? usual,
  // Tall: the card is on screen with everything above it.
  Size size = const Size(390, 1400),
  Locale locale = const Locale('en'),
  double scale = 1,
}) async {
  await pumpApp(tester, const Scaffold(body: Center(child: Text('home'))),
      size: size, padding: _insets, locale: locale, scale: scale);
  unawaited(Navigator.of(tester.element(find.text('home')))
      .push(MaterialPageRoute<bool>(
          builder: (_) => MealEditorScreen(
              dao: dao,
              meal: meal ?? dao.byId(7),
              now: _clock,
              usual: usual,
              mealsChanged: mealsChangedSignal))));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String answer) async {
  await tester.tap(_answer(answer));
  await tester.pumpAndSettle();
}

/// Android's back gesture or button.
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

String _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

/// The answers in use of the meal as stored.
({double? share, double? oil, double? sugar}) _stored(FakeDao dao) {
  final check = readMealCheck(dao.byId(7).analysis, now: _clock());
  return (
    share: check.share,
    oil: check.oil?.choice,
    sugar: check.sugar?.choice,
  );
}

/// Every write waits for the completer returned.
Completer<void> _hold(FakeDao dao) {
  final gate = Completer<void>();
  dao.beforeCompareAndSet = (_) => gate.future;
  return gate;
}

/// While [held] is set, a read of a meal waits for it.
class _SlowReadDao extends FakeDao {
  Completer<void>? held;

  @override
  Future<MealSnapshot?> mealSnapshot(int mealId) async {
    await held?.future;
    return super.mealSnapshot(mealId);
  }
}

/// The meal, and a day before it the user's own numbers for its rice: Edit
/// meal offers them.
FakeDao _withUsualRice() => FakeDao()
  ..seed(foodMeal(
      id: 2,
      date: '2026-12-19',
      source: MealSource.appManual,
      items: [foodItem('Steamed rice (~200 g)', 300, p: 6, c: 66)]))
  ..seed(checkMeal(date: _day));

/// The meal is only its rice now, as some other writer left it.
Future<void> _changeElsewhere(FakeDao dao) {
  dao.beforeCompareAndSet = null;
  return dao.updateMealAnalysis(
      7, checkMeal(date: _day, items: [riceItem]).analysis);
}

void main() {
  setUpAll(loadIphoneFonts);

  group('the card', () {
    testWidgets('stands under the foods, as wide as the usual-numbers card '
        'and the fields',
        (tester) async {
      final dao = _withUsualRice();
      await _open(tester, dao, usual: await makeUsualFoods(dao, clock: _clock));
      final card = tester.getRect(_card);
      expect(card.top - tester.getRect(_key('addItemRow')).bottom, 8);
      expect(
          tester.getRect(_key('editorDescription')).top -
              tester.getRect(_key('usualOfferCard')).bottom,
          greaterThanOrEqualTo(8));
      // As wide as the other card and the fields.
      expect(card.left, tester.getRect(_key('usualOfferCard')).left);
      expect(card.width, tester.getRect(_key('usualOfferCard')).width);
    });

    for (final (what, meal) in [
      (
        'described in words',
        checkMeal(date: _day, source: MealSource.manualText)
      ),
      ('typed by hand', checkMeal(date: _day, source: MealSource.appManual)),
      (
        'of a photo whose numbers the user typed',
        checkMeal(date: _day, source: MealSource.appManualPhoto, imageHash: 'h7')
      ),
      ('with nothing to ask', checkMeal(date: _day, items: [foodItem('Tea', 0)])),
    ]) {
      testWidgets('is not on a meal $what', (tester) async {
        await _open(tester, FakeDao()..seed(meal));
        expect(_card, findsNothing);
      });
    }

    testWidgets('is not on a new meal, nor on the preview of one',
        (tester) async {
      await pumpApp(
          tester,
          MealEditorScreen(
              dao: FakeDao(),
              now: _clock,
              initialAnalysis: checkMeal(date: _day).analysis));
      expect(_card, findsNothing);
    });

    for (final locale in [const Locale('en'), const Locale('zh')]) {
      testWidgets('fits a 320 pt phone at the largest text size '
          '(${locale.languageCode})', (tester) async {
        final dao = FakeDao()
          ..seed(checkMeal(date: _day, items: [porkItem, riceItem, teaItem]));
        await _open(tester, dao,
            size: const Size(320, 4000), locale: locale, scale: 53 / 17);
        expect(tester.takeException(), isNull);
        final card = tester.getRect(_card);
        expect(card.left, greaterThanOrEqualTo(0));
        expect(card.right, lessThanOrEqualTo(320));
        expect(card.top,
            greaterThanOrEqualTo(tester.getRect(_key('addItemRow')).bottom));
      }, skip: !haveIphoneFonts);
    }
  });

  testWidgets('the page opens with the foods on screen', (tester) async {
    await _open(tester, FakeDao()..seed(checkMeal(date: _day)),
        size: const Size(390, 844));
    final save = tester.getRect(_key('saveMealButton')).top;
    for (final key in ['itemName0', 'itemName1', 'addItemRow']) {
      expect(tester.getRect(_key(key)).bottom, lessThan(save), reason: key);
    }
  }, skip: !haveIphoneFonts);

  testWidgets('an answer leaves an open food open: the card does not move '
      'from under the finger', (tester) async {
    final dao = FakeDao()..seed(checkMeal(date: _day));
    await _open(tester, dao);
    await tester.tap(_key('itemToggle1'));
    await tester.pumpAndSettle();
    final before = tester.getRect(_answer(_en.mealCheckOilLight));
    await _tap(tester, _en.mealCheckOilLight);
    expect(dao.byId(7).analysis['total_calories'], 592);
    expect(_key('removeItem1'), findsOneWidget);
    expect(_key('removeItem0'), findsNothing);
    expect(tester.getRect(_answer(_en.mealCheckOilLight)), before);
  });

  group('an answer', () {
    testWidgets('is stored at once, and the form shows the meal with it',
        (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      var told = 0;
      void count() => told++;
      mealsChangedSignal.addListener(count);
      addTearDown(() => mealsChangedSignal.removeListener(count));
      await _open(tester, dao, size: const Size(390, 1400));
      expect(_field(tester, 'editorCalories'), '700');
      dao.snapshotReads.clear();

      await _tap(tester, '½');
      expect(dao.byId(7).analysis['total_calories'], 350);
      expect(dao.byId(7).corrected, isTrue);
      expect(told, 1, reason: 'every other screen is told');
      expect(dao.snapshotReads, [7], reason: 'this one reads the meal once');
      expect(_field(tester, 'editorCalories'), '350');
      expect(_field(tester, 'itemCal0'), '235');
      expect(_answer(_en.mealNoteTotalChange('700', '350')), findsOneWidget);

      await _tap(tester, _en.mealCheckOilLight);
      expect(dao.byId(7).analysis['total_calories'], 296);
      expect(_field(tester, 'editorCalories'), '296');

      // Nothing is left to save: Back leaves without a question.
      await _back(tester);
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('is stored though the time was changed elsewhere, and the form '
        'then shows both', (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      await tester.enterText(_key('editorDescription'), 'Pork');
      await dao.updateMealFields(7,
          analysis: dao.byId(7).analysis, date: _day, time: '01:15 PM');
      signalMealsChanged();
      await tester.pumpAndSettle();
      expect(find.text('12:42 PM'), findsOneWidget, reason: 'typed over');
      await tester.enterText(_key('editorDescription'), 'Pork and rice');
      await tester.pumpAndSettle();
      await _tap(tester, '½');
      expect(dao.byId(7).analysis['total_calories'], 350);
      expect(find.text(_en.editorSaveConflict), findsNothing);
      expect(_field(tester, 'editorCalories'), '350');
      expect(find.text('1:15 PM'), findsOneWidget);
    });

    testWidgets('outlives a Save of something else', (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      await _tap(tester, '½');
      await _tap(tester, _en.mealCheckOilLight);
      await tester.enterText(_key('editorDescription'), 'Pork and rice, half');
      await tester.tap(_key('saveMealButton'));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(dao.byId(7).analysis['meal_description'], 'Pork and rice, half');
      expect(dao.byId(7).analysis['total_calories'], 296);
      expect(_stored(dao), (share: 0.5, oil: 0.5, sugar: null));
    });

    testWidgets('tapped while one is being stored goes into the next',
        (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      final gate = _hold(dao);
      await tester.tap(_answer('½'));
      await tester.pump();
      await tester.tap(_answer(_en.mealCheckOilLight));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(_stored(dao), (share: 0.5, oil: 0.5, sugar: null));
      expect(_field(tester, 'editorCalories'), '296');
    });

    testWidgets('takes the usual-numbers card away, an offer for the AI\'s own '
        'numbers, and the card goes on where it was', (tester) async {
      final dao = _withUsualRice();
      // Taller: two cards stand above the answers, high ones in the test font.
      await _open(tester, dao,
          usual: await makeUsualFoods(dao, clock: _clock),
          size: const Size(390, 2000));
      final gate = _hold(dao);
      await tester.tap(_answer('½'));
      await tester.pump();
      await tester.tap(_answer(_en.mealCheckOilLight));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(_key('usualOfferCard'), findsNothing);
      expect(_stored(dao), (share: 0.5, oil: 0.5, sugar: null));
      expect(_answer(_en.mealNoteTotalChange('700', '296')), findsOneWidget);
    });

    testWidgets('of a meal the user has left is still stored, and told',
        (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      final gate = _hold(dao);
      await tester.tap(_answer('½'));
      await tester.pump();
      await _back(tester);
      expect(find.byType(MealEditorScreen), findsNothing);
      final before = mealsChangedSignal.value;
      gate.complete();
      await tester.pumpAndSettle();
      expect(dao.byId(7).analysis['total_calories'], 350);
      expect(mealsChangedSignal.value, before + 1);
      expect(find.text('home'), findsOneWidget);
    });
  });

  group('with something else going on', () {
    testWidgets('unsaved changes: the answers wait and the card says so, and '
        'the form does not move under the typing', (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      final before = tester.getRect(_key('editorDescription'));
      await tester.enterText(_key('editorDescription'), 'Pork');
      await tester.pumpAndSettle();
      expect(find.descendant(of: _card, matching: _key('mealCheckEditFirst')),
          findsOneWidget);
      expect(tester.getRect(_key('editorDescription')), before);
      await _tap(tester, '½');
      expect(dao.updates, isEmpty);

      // Typed back: nothing is unsaved any more.
      await tester.enterText(_key('editorDescription'), 'Pork and rice');
      await tester.pumpAndSettle();
      expect(_key('mealCheckEditFirst'), findsNothing);
      await _tap(tester, '½');
      expect(dao.byId(7).analysis['total_calories'], 350);
    });

    testWidgets('the total of an answer is not shown beside another one typed '
        'since, and comes back when that is undone', (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      await _tap(tester, '½');
      final line = _key('mealCheckLine');
      expect(line.hitTestable(), findsOneWidget);
      final card = tester.getRect(_card).height;
      final total = _field(tester, 'editorCalories');
      await tester.enterText(_key('editorCalories'), '900');
      await tester.pumpAndSettle();
      expect(line.hitTestable(), findsNothing);
      expect(tester.getRect(_card).height, greaterThanOrEqualTo(card));
      await tester.enterText(_key('editorCalories'), total);
      await tester.pumpAndSettle();
      expect(line.hitTestable(), findsOneWidget);
    });

    testWidgets('Save now saves the changes and stays: the answers can be '
        'tapped, and nothing is left to save', (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      expect(_key('mealCheckSaveFirst'), findsNothing);
      await tester.tap(_key('itemToggle1'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('itemPortion1'), '90');
      await tester.pumpAndSettle();
      final told = mealsChangedSignal.value;
      await tester.tap(_key('mealCheckSaveFirst'));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsOneWidget);
      expect(dao.byId(7).analysis['total_calories'], 585);
      expect(mealsChangedSignal.value, greaterThan(told));
      expect(_key('mealCheckEditFirst'), findsNothing);
      expect(_key('mealCheckSaveFirst'), findsNothing);
      expect(_key('removeItem1'), findsOneWidget, reason: 'open, as it was');
      await _tap(tester, '½');
      expect(dao.byId(7).analysis['total_calories'], closeTo(293, 1));
      await _back(tester);
      expect(find.byType(MealEditorScreen), findsNothing);
    });

    testWidgets('Save now with a number that is none: said, nothing written',
        (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      await tester.enterText(_key('itemCal0'), 'x');
      await tester.pumpAndSettle();
      await tester.tap(_key('mealCheckSaveFirst'));
      await tester.pumpAndSettle();
      expect(_key('editorErrors'), findsOneWidget);
      expect(dao.fieldUpdates, isEmpty);
      expect(dao.byId(7).analysis['total_calories'], 700);
    });

    testWidgets('while an answer is being stored nothing can be typed, and no '
        'button changes', (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao, size: const Size(390, 1400));
      await tester.showKeyboard(_key('editorDescription'));
      await tester.pump();
      List<bool> buttons() => [
            for (final b in tester.widgetList<ButtonStyleButton>(find.byWidgetPredicate(
                (w) => w is ButtonStyleButton)))
              b.enabled,
          ];
      final before = buttons();
      final gate = _hold(dao);
      await tester.tap(_answer('½'));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isFalse,
          reason: 'the keyboard goes once, and does not come back');
      for (final key in ['editorDescription', 'editorCalories']) {
        expect(tester.widget<TextField>(_key(key)).readOnly, isTrue,
            reason: key);
      }
      expect(buttons(), before);
      tester.widget<TextButton>(_key('addItemRow')).onPressed!();
      await tester.pump();
      expect(_key('itemName1'), findsOneWidget);
      expect(_key('itemName2'), findsNothing,
          reason: 'a row added now would go again with the reload');
      gate.complete();
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.widget<TextField>(_key('editorCalories')).readOnly, isFalse);
    });

    testWidgets('Save pressed while answers are being stored saves the meal '
        'with them', (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      final gate = _hold(dao);
      await tester.tap(_answer('½'));
      await tester.pump();
      await tester.tap(_answer(_en.mealCheckOilLight));
      await tester.pump();
      await tester.tap(_key('saveMealButton'));
      await tester.pump();
      expect(find.byType(MealEditorScreen), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(_stored(dao), (share: 0.5, oil: 0.5, sugar: null));
      expect(dao.byId(7).analysis['total_calories'], 296);
      expect(dao.compareMisses, 0);
    });

    testWidgets('Use my numbers under way: no answer can be tapped',
        (tester) async {
      final dao = _withUsualRice();
      await _open(tester, dao, usual: await makeUsualFoods(dao, clock: _clock));
      final gate = _hold(dao);
      await tester.tap(_key('usualUseMine'));
      await tester.pump();
      await tester.tap(_answer('½'));
      await tester.pump();
      await tester.pump();
      expect(_answer(_en.editorSaveFailed), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(_stored(dao).share, 1);
      expect(dao.byId(7).analysis['total_calories'], 770);
      // Settled, the meal with the user's rice is asked about.
      dao.beforeCompareAndSet = null;
      await _tap(tester, '½');
      expect(dao.byId(7).analysis['total_calories'], 385);
    });
  });

  testWidgets('answers tapped while the first is being stored are stored '
      'though the user has left by then', (tester) async {
    for (final gone in [true, false]) {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      final gate = _hold(dao);
      await tester.tap(_answer('½'));
      await tester.pump();
      await tester.tap(_answer('Light'));
      await tester.pump();
      await tester.binding.handlePopRoute();
      if (gone) {
        await tester.pumpAndSettle();
      } else {
        // The page is still on its way out as the first write ends.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(find.byType(MealEditorScreen), findsOneWidget);
      }
      gate.complete();
      await tester.pumpAndSettle();
      expect(_stored(dao), (share: 0.5, oil: 0.5, sugar: null),
          reason: 'gone $gone');
      expect(dao.byId(7).analysis['total_calories'], 296);
      expect(find.text('home'), findsOneWidget);
    }
  });

  group('that was not stored', () {
    testWidgets('as newer numbers were read and not drawn yet: they stand',
        (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      await _changeElsewhere(dao);
      signalMealsChanged();
      await tester.idle();
      expect(_field(tester, 'editorCalories'), '230',
          reason: 'read, and in the form');
      // The card is still the one of the older meal.
      await tester.tap(_answer('¾'));
      await tester.pumpAndSettle();
      expect(dao.byId(7).analysis['total_calories'], 230);
      expect(safeFoodItems(dao.byId(7).analysis), hasLength(1));
      expect(dao.compareMisses, 1);
      expect(_answer(_en.editorSaveConflict), findsOneWidget);
    });

    testWidgets('as the meal changed meanwhile: the newer meal shows, and the '
        'card says so', (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      dao.beforeCompareAndSet = (_) => _changeElsewhere(dao);
      await _tap(tester, '½');
      expect(dao.compareMisses, 1);
      expect(dao.byId(7).analysis['total_calories'], 230);
      expect(_field(tester, 'editorCalories'), '230');
      expect(find.text(_en.editorSaveConflict), findsOneWidget);
      expect(_answer(_en.editorSaveConflict), findsOneWidget);

      await _tap(tester, '½');
      expect(dao.byId(7).analysis['total_calories'], 115);
    });

    testWidgets('as the list it was opened from was behind: the newer meal '
        'shows, and stands', (tester) async {
      final dao = _SlowReadDao()..seed(checkMeal(date: _day));
      final behind = dao.byId(7);
      await _changeElsewhere(dao);
      dao.held = Completer();
      await _open(tester, dao, meal: behind);
      expect(_field(tester, 'editorCalories'), '700');
      await tester.tap(_answer('½'));
      await tester.pump();
      dao.held!.complete();
      await tester.pumpAndSettle();
      expect(dao.byId(7).analysis['total_calories'], 230);
      expect(_field(tester, 'editorCalories'), '230');
      expect(_answer(_en.editorSaveConflict), findsOneWidget);
    });

    testWidgets('as the meal is gone: the editor closes and says so',
        (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      dao.beforeCompareAndSet = (id) => dao.deleteMeal(id);
      await _tap(tester, '½');
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
      expect(find.text(_en.editorSaveConflict), findsOneWidget);
    });

    testWidgets('as the write failed: the card says so, the meal stands, and '
        'the next tap works', (tester) async {
      final dao = FakeDao()
        ..seed(checkMeal(date: _day))
        ..throwOnUpdate = true;
      await _open(tester, dao);
      await _tap(tester, '½');
      expect(_answer(_en.editorSaveFailed), findsOneWidget);
      expect(_field(tester, 'editorCalories'), '700');
      expect(tester.widget<TextField>(_key('editorCalories')).readOnly, isFalse);

      dao.throwOnUpdate = false;
      await _tap(tester, '½');
      expect(dao.byId(7).analysis['total_calories'], 350);
    });

    testWidgets('and Save was pressed: the editor stays, so the reason is seen',
        (tester) async {
      final dao = FakeDao()..seed(checkMeal(date: _day));
      await _open(tester, dao);
      final gate = Completer<void>();
      dao.beforeCompareAndSet = (_) async {
        await gate.future;
        await _changeElsewhere(dao);
      };
      await tester.tap(_answer('½'));
      await tester.pump();
      await tester.tap(_key('saveMealButton'));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsOneWidget);
      expect(_answer(_en.editorSaveConflict), findsOneWidget);
      expect(dao.byId(7).analysis['total_calories'], 230);
      expect(_field(tester, 'editorCalories'), '230');
    });
  });

  testWidgets('an answer leaves the foods that are open open, with their new '
      'numbers', (tester) async {
    final dao = FakeDao()..seed(checkMeal(date: _day));
    await _open(tester, dao, size: const Size(390, 2400));
    await openItemRow(tester, 0);
    for (final (answer, kcal) in [('½', '235'), ('Light', '181')]) {
      await _tap(tester, answer);
      expect(_field(tester, 'itemCal0'), kcal);
      expect(itemRowIsOpen(tester, 0), isTrue, reason: answer);
      expect(itemRowIsOpen(tester, 1), isFalse, reason: answer);
    }
    expect(_field(tester, 'itemPortion0'), '280');
  });

  testWidgets('a screen reader finds Totals and Items as headings, a field '
      'with its unit in its name, and "Ate half" after Portion',
      (tester) async {
    final dao = FakeDao()..seed(checkMeal(date: _day));
    await _open(tester, dao, size: const Size(390, 2400));
    await _tap(tester, '½');
    await openItemRow(tester, 0);
    for (final title in ['Totals', 'Items']) {
      expect(tester.getSemantics(find.text(title)),
          isSemantics(label: title, isHeader: true));
    }
    final said = spokenLabels(tester);
    for (final whole in ['kcal', 'g']) {
      expect(said, isNot(contains(whole)), reason: 'a stop on a bare unit');
    }
    int at(String label) {
      final i = said.indexWhere((s) => s.startsWith(label));
      expect(i, isNonNegative, reason: '$label in $said');
      return i;
    }

    at('Calories, kcal');
    at('Protein, grams');
    expect(at('Ate half'), at('Portion for Stir-fried pork (~280 g), g') + 1);
  });
}
