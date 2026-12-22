/// A tap on the line of one food, on a card of Today, opens Edit meal at
/// that food: its row open and on the screen, no keyboard over it, also when
/// the card of the user's usual numbers comes in above it. A tap anywhere
/// else on the card opens Edit meal at the top, and to a screen reader the
/// card is one button.
library;

import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/usual/usual_foods.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_theme_harness.dart';
import '../support/editor_rows.dart';
import 'fakes.dart';

const _foods = [
  'Rice (~200 g)',
  'Kung pao chicken (~180 g)',
  'Corn (1 cup)',
  'Tofu (~90 g)',
  'Spinach (~60 g)',
  'Milk tea (~500 ml)',
  'Orange (1)',
  'Peanuts (~20 g)',
];

/// The meal of [items] on Today.
Meal _lunch(List<Object?> items) => foodMeal(
    id: 1,
    date: isoDate(DateTime.now()),
    time: '12:00 AM',
    description: 'Lunch',
    items: items.whereType<Map<String, dynamic>>().toList())
  ..analysis['food_items'] = items;

/// A screen on which Quick check, "Your usual numbers" and the first foods of
/// Edit meal are all laid out at once.
const _tall = Size(440, 1250);

/// Today with one meal of [items], out of [dao].
Future<void> _today(WidgetTester tester, List<Object?> items,
    {FakeDao? dao,
    UsualFoods? usual,
    Size size = const Size(390, 844),
    double scale = 1}) async {
  await pumpApp(
      tester,
      Scaffold(
          body: TodayScreen(
              dao: (dao ?? FakeDao())..seed(_lunch(items)), usual: usual)),
      size: size,
      scale: scale,
      padding: const EdgeInsets.only(top: 47, bottom: 34));
}

List<Object?> _items(int count, {num kcal = 100}) =>
    [for (final food in _foods.take(count)) foodItem(food, kcal)];

/// A log in which the user typed the first [count] of [_foods] in two days
/// ago, with numbers of their own.
FakeDao _typed(int count) {
  final now = DateTime.now();
  return FakeDao()
    ..seed(foodMeal(
        id: 2,
        date: isoDate(DateTime(now.year, now.month, now.day - 2)),
        source: MealSource.appManual,
        items: [
          for (final food in _foods.take(count))
            foodItem(food, 160, p: 16, c: 80, f: 10),
        ]));
}

/// The user's usual numbers, whose offer reaches Edit meal once [arrives]
/// completes.
class _Usual extends UsualFoods {
  _Usual(FakeDao dao, SharedPreferences prefs)
      : super(
          dao: dao,
          choices: UsualChoices(prefs),
          mealsChanged: ValueNotifier<int>(0),
          onMealsChanged: () {},
          lookupTakesIt: (_) => false,
        );

  final Completer<void> arrives = Completer<void>();

  @override
  Future<UsualOffer?> offerFor(Meal meal) async {
    await arrives.future;
    return super.offerFor(meal);
  }
}

/// The usual numbers out of [dao]. [held]: Edit meal waits for their offer
/// until the test lets it arrive.
Future<_Usual> _usual(FakeDao dao, {bool held = false}) async {
  SharedPreferences.setMockInitialValues({});
  final usual = _Usual(dao, await SharedPreferences.getInstance());
  if (!held) usual.arrives.complete();
  return usual;
}

Finder _line(String food) => find.textContaining('• $food');

Finder _key(String k) => find.byKey(Key(k));

/// Taps the line of [food], scrolled to first: at a large text size the
/// list has not even built the card yet.
Future<void> _tapLine(WidgetTester tester, String food) async {
  await tester.scrollUntilVisible(_line(food), 200,
      scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(_line(food));
  await tester.pumpAndSettle();
  expect(find.byType(MealEditorScreen), findsOneWidget);
}

/// Which foods' rows are open in Edit meal, of those built.
List<int> _open(WidgetTester tester) => [
      for (var i = 0; i < _foods.length; i++)
        if (itemRowIsOpen(tester, i)) i,
    ];

double _barBottom(WidgetTester tester) => tester
    .getRect(find.descendant(
        of: find.byType(MealEditorScreen), matching: find.byType(AppBar)))
    .bottom;

double _saveTop(WidgetTester tester) =>
    tester.getRect(_key('saveMealButton')).top;

/// Where Edit meal's form stands.
ScrollPosition _form(WidgetTester tester) => tester
    .state<ScrollableState>(find
        .descendant(
            of: find.byType(MealEditorScreen),
            matching: find.byType(Scrollable))
        .first)
    .position;

/// The open row of [food] is on the screen, all of it: from its name down to
/// Remove.
void _expectRowInView(WidgetTester tester, int food) {
  expect(tester.getRect(_key('itemName$food')).top,
      greaterThan(_barBottom(tester)));
  expect(tester.getRect(_key('removeItem$food')).bottom,
      lessThan(_saveTop(tester)));
}

/// Nothing is being typed in: no field has the focus, no keyboard is up.
void _expectNoKeyboard(WidgetTester tester) {
  final focus = FocusManager.instance.primaryFocus?.context;
  expect(focus?.findAncestorWidgetOfExactType<EditableText>(), isNull);
  expect(tester.testTextInput.isVisible, isFalse);
}

void main() {
  for (final (food, count) in [(1, 3), (5, 8)]) {
    testWidgets('food ${food + 1} of $count: its row alone is open, all of it '
        'on the screen, and no keyboard', (tester) async {
      await _today(tester, _items(count));
      await _tapLine(tester, _foods[food]);
      expect(_open(tester), [food]);
      _expectRowInView(tester, food);
      _expectNoKeyboard(tester);
      // Back asks nothing: opening a row changes nothing.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
    });
  }

  testWidgets('a row that is on the screen as the page opens stays where it '
      'is', (tester) async {
    await _today(tester, _items(3), size: _tall);
    await _tapLine(tester, _foods[0]);
    expect(_open(tester), [0]);
    _expectRowInView(tester, 0);
    expect(_form(tester).pixels, 0);
  });

  // "Your usual numbers" comes in above the rows after the page's first
  // frame, or later while they are still worked out. With numbers for one
  // food its card pushes the row under Save; with numbers for eight, so far
  // down that the list lets go of it.
  for (final (food, count, mine, held) in [
    (0, 3, 1, false),
    (1, 8, 8, true),
  ]) {
    testWidgets('food ${food + 1} of $count, the user having numbers of their '
        'own for $mine: its row is on the screen under their card',
        (tester) async {
      final dao = _typed(mine);
      final usual = await _usual(dao, held: held);
      await _today(tester, _items(count), dao: dao, usual: usual);
      expect(_key('usualChip'), findsOneWidget);
      await _tapLine(tester, _foods[food]);
      if (held) {
        _expectRowInView(tester, food);
        usual.arrives.complete();
        await tester.pumpAndSettle();
      }
      expect(_open(tester), [food]);
      _expectRowInView(tester, food);
      _expectNoKeyboard(tester);
      _form(tester).jumpTo(0);
      await tester.pumpAndSettle();
      expect(_key('usualOfferCard'), findsOneWidget);
    });
  }

  // On the tall screen the card pushes the row down where it is seen. On the
  // usual one it comes in above what is laid out, and the form can scroll.
  for (final (what, size, act)
      in <(String, Size, Future<void> Function(WidgetTester))>[
    (
      'scrolled',
      const Size(390, 844),
      (tester) async {
        final before = _form(tester).pixels;
        await tester.dragFrom(const Offset(8, 400), const Offset(0, 80));
        expect(_form(tester).pixels, lessThan(before));
      }
    ),
    ('gone into a field', _tall, (tester) => tester.tap(_key('itemPortion1'))),
    ('closed the row', _tall, (tester) => tester.tap(_key('itemToggle1'))),
  ]) {
    testWidgets('the card comes in once the user has $what: the page stays '
        'where they have it', (tester) async {
      final dao = _typed(1);
      final usual = await _usual(dao, held: true);
      await _today(tester, _items(3), dao: dao, usual: usual, size: size);
      await _tapLine(tester, _foods[1]);
      await act(tester);
      await tester.pumpAndSettle();
      final there = _form(tester).pixels;
      usual.arrives.complete();
      await tester.pumpAndSettle();
      expect(_form(tester).pixels, there);
      _form(tester).jumpTo(0);
      await tester.pumpAndSettle();
      expect(_key('usualOfferCard'), findsOneWidget);
    });
  }

  testWidgets('the meal has changed since Today showed it: the newer one, '
      'every row closed, and the page does not run to its end',
      (tester) async {
    final dao = _typed(1);
    await _today(tester, _items(3), dao: dao, usual: await _usual(dao));
    dao.meals.removeWhere((m) => m.id == 1);
    dao.seed(_lunch(_items(3, kcal: 110)));
    await _tapLine(tester, _foods[1]);
    expect(_open(tester), isEmpty);
    expect(tester.widget<TextField>(_key('itemCal1')).controller!.text, '110');
    expect(_form(tester).pixels, lessThan(_form(tester).maxScrollExtent));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a row taller than the screen, at the largest text on a small '
      'phone: shown from its name on', (tester) async {
    await _today(tester, _items(8), size: const Size(375, 667), scale: 53 / 17);
    await _tapLine(tester, _foods[5]);
    expect(_open(tester), [5]);
    expect(tester.getRect(_key('itemName5')).top - _barBottom(tester),
        inInclusiveRange(0, 100));
    expect(tester.getRect(_key('removeItem5')).bottom,
        greaterThan(_saveTop(tester)),
        reason: 'the row is taller than the screen');
    _expectNoKeyboard(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('right of a short name, and between two lines: still a food',
      (tester) async {
    await _today(tester, _items(3));
    final line = tester.getRect(_line(_foods[0]));
    await tester.tapAt(Offset(line.left + 300, line.center.dy));
    await tester.pumpAndSettle();
    expect(_open(tester), [0]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final next = tester.getRect(_line(_foods[1]));
    expect(next.top, greaterThan(line.bottom));
    await tester
        .tapAt(Offset(line.left + 20, (line.bottom + next.top) / 2));
    await tester.pumpAndSettle();
    expect(_open(tester), [1]);
  });

  testWidgets('the title, the numbers, or the space under the last food: at '
      'the top, every row closed', (tester) async {
    await _today(tester, _items(3));
    final last = tester.getRect(_line(_foods[2]));
    for (final at in [
      tester.getCenter(_key('mealCardTitle')),
      tester.getCenter(find.textContaining('~300')),
      Offset(last.left + 20, last.bottom + 6),
    ]) {
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsOneWidget);
      expect(_open(tester), isEmpty);
      expect(tester.getRect(_key('editorDescription')).top,
          greaterThan(_barBottom(tester)));
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a food stored in a broken shape is counted as the editor '
      'counts it', (tester) async {
    await _today(tester, [
      foodItem('Rice', 100),
      'not a food',
      {'estimated_calories': 90},
      foodItem('Milk tea', 210),
    ]);
    await _tapLine(tester, 'Milk tea');
    final open = _open(tester).single;
    expect(tester.widget<TextField>(_key('itemName$open')).controller!.text,
        'Milk tea');
  });

  testWidgets('to a screen reader the card is one button, and it opens at the '
      'top', (tester) async {
    final handle = tester.ensureSemantics();
    await _today(tester, _items(3));
    final buttons = <SemanticsNode>[];
    void visit(SemanticsNode node) {
      if (node.getSemanticsData().hasAction(SemanticsAction.tap)) {
        buttons.add(node);
      }
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(tester.getSemantics(find.byKey(const ValueKey('meal1'))));
    expect(buttons, hasLength(1));
    final label = buttons.single.getSemanticsData().label;
    expect(label, contains('Lunch'));
    for (final food in _foods.take(3)) {
      expect(label, contains(food));
    }
    buttons.single.owner!
        .performAction(buttons.single.id, SemanticsAction.tap);
    await tester.pumpAndSettle();
    expect(find.byType(MealEditorScreen), findsOneWidget);
    expect(_open(tester), isEmpty);
    handle.dispose();
  });
}
