/// Quick check on Edit meal: the card stands above the description of a
/// stored photo meal, one tap stores the answer at once, and the form then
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
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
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
  Size size = const Size(390, 844),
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
    testWidgets('stands between the usual-numbers card and the description',
        (tester) async {
      final dao = _withUsualRice();
      await _open(tester, dao, usual: await makeUsualFoods(dao, clock: _clock));
      final card = tester.getRect(_card);
      expect(card.top - tester.getRect(_key('usualOfferCard')).bottom, 16);
      expect(tester.getRect(_key('editorDescription')).top - card.bottom,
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
      testWidgets('fits a 320 pt phone at the largest text size, clear of the '
          'description\'s label (${locale.languageCode})', (tester) async {
        final dao = FakeDao()
          ..seed(checkMeal(date: _day, items: [porkItem, riceItem, teaItem]));
        await _open(tester, dao,
            size: const Size(320, 4000), locale: locale, scale: 53 / 17);
        expect(tester.takeException(), isNull);
        final card = tester.getRect(_card);
        expect(card.left, greaterThanOrEqualTo(0));
        expect(card.right, lessThanOrEqualTo(320));
        final label = tester
            .renderObjectList<RenderParagraph>(find.descendant(
                of: _key('editorDescription'),
                matching: find.text(lookupAppLocalizations(locale)
                    .editorDescriptionLabel)))
            .first;
        expect(
            MatrixUtils.transformRect(label.getTransformTo(null),
                    Offset.zero & label.size)
                .top,
            greaterThanOrEqualTo(card.bottom));
      }, skip: !haveIphoneFonts);
    }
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
      await _open(tester, dao, usual: await makeUsualFoods(dao, clock: _clock));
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
}
