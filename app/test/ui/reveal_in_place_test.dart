/// A meal's card the user can already see whole stays where it is when the
/// app goes to it: Today scrolls only for one that lies, all or in part,
/// under its title bar or its + Log button, or off the screen. The ring and
/// the words for a screen reader come either way.
library;

import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/widgets/meal_card.dart';
import 'package:calorie_tracker/ui/widgets/reveal_highlight.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// Today with [meals] meals of one food each, on an iPhone's screen, or one
/// as wide and [height] tall.
Future<MealReveals> _today(WidgetTester tester, int meals,
    {double textScale = 1, double height = 844}) async {
  tester.view.physicalSize = Size(390, height);
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
  tester.view.viewPadding = tester.view.padding;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final dao = FakeDao();
  for (var id = 1; id <= meals; id++) {
    dao.seed(foodMeal(
        id: id,
        date: isoDate(DateTime.now()),
        time: '12:00 AM',
        description: 'Meal $id',
        items: [foodItem('Rice $id', 200)]));
  }
  final reveals = MealReveals();
  await tester.pumpWidget(CalorieTrackerApp(
      services: makeServices(dao: dao, mealReveals: reveals)));
  await tester.pumpAndSettle();
  return reveals;
}

/// Two cards and the totals, all above the Log button.
const double _tall = 1060;

Finder _card(int id) => find.byKey(ValueKey('meal$id'));

/// The part of the card one sees: its cell, without the space around it.
Rect _cell(WidgetTester tester, int id) =>
    MealCard.margin.deflateRect(tester.getRect(_card(id)));

double _barBottom(WidgetTester tester) => tester
    .getRect(find
        .ancestor(
            of: find.byKey(const Key('shareDayButton')),
            matching: find.byType(AppBar))
        .first)
    .bottom;

double _logTop(WidgetTester tester) =>
    tester.getRect(find.byKey(const Key('addMealFab'))).top;

ScrollPosition _position(WidgetTester tester, int id) =>
    Scrollable.of(tester.element(_card(id))).position;

/// Scrolls Today so that [by] more points of it lie above the screen.
Future<void> _scrollBy(WidgetTester tester, int id, double by) async {
  final at = _position(tester, id);
  final to = at.pixels + by;
  expect(to, inInclusiveRange(at.minScrollExtent, at.maxScrollExtent),
      reason: 'a place the list can be scrolled to');
  at.jumpTo(to);
  await tester.pumpAndSettle();
}

/// Long enough to scroll to the card, short of the ring's own time.
Future<void> _frames(WidgetTester tester, [int ms = 800]) async {
  for (var t = 0; t < ms; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

bool _lit(WidgetTester tester, int id) => tester
    .state<RevealHighlightState>(find.ancestor(
        of: _card(id), matching: find.byType(RevealHighlight)))
    .lit;

/// The card of meal [id] is ringed, and named for a screen reader.
void _expectShown(WidgetTester tester, int id) {
  expect(_lit(tester, id), isTrue, reason: 'ringed');
  expect(tester.getSemantics(find.byKey(const Key('revealAnnouncement'))).label,
      'Meal $id — ~200 kcal');
}

void main() {
  testWidgets('in full view on an unscrolled Today: nothing moves, and the '
      'large title stays', (tester) async {
    final handle = tester.ensureSemantics();
    final reveals = await _today(tester, 2, height: _tall);
    final before = _cell(tester, 2);
    expect(before.bottom, lessThan(_logTop(tester)));

    reveals.request(const MealReveal(2));
    await _frames(tester);
    expect(_cell(tester, 2), before);
    expect(_position(tester, 2).pixels, 0);
    _expectShown(tester, 2);
    await tester.pumpAndSettle();
    handle.dispose();
  });

  // The Log button grows with its label. At 3x a card is taller than what a
  // phone leaves free, so that one is tried on a taller screen.
  for (final (scale, height) in [(1.0, 844.0), (3.0, 1600.0)]) {
    group('on a scrolled Today, text at ${scale}x', () {
      // The fifth of 14 cards: it can lie anywhere on the screen.
      const id = 5;

      testWidgets('just clear of the Log button, or of the title bar: it '
          'stays', (tester) async {
        final handle = tester.ensureSemantics();
        final reveals =
            await _today(tester, 14, textScale: scale, height: height);
        reveals.request(const MealReveal(id));
        await tester.pumpAndSettle();
        for (final edge in ['Log button', 'title bar']) {
          await _scrollBy(
              tester,
              id,
              edge == 'Log button'
                  ? _cell(tester, id).bottom - _logTop(tester) + 1
                  : _cell(tester, id).top - _barBottom(tester) - 1);
          final before = _position(tester, id).pixels;
          reveals.request(const MealReveal(id));
          await _frames(tester);
          expect(_position(tester, id).pixels, before, reason: edge);
          _expectShown(tester, id);
          await tester.pumpAndSettle();
        }
        handle.dispose();
      });

      testWidgets('partly under either: it is brought out, in full view',
          (tester) async {
        final handle = tester.ensureSemantics();
        final reveals =
            await _today(tester, 14, textScale: scale, height: height);
        reveals.request(const MealReveal(id));
        await tester.pumpAndSettle();
        for (final edge in ['Log button', 'title bar']) {
          await _scrollBy(
              tester,
              id,
              edge == 'Log button'
                  ? _cell(tester, id).bottom - _logTop(tester) - 4
                  : _cell(tester, id).top - _barBottom(tester) + 4);
          final before = _position(tester, id).pixels;
          reveals.request(const MealReveal(id));
          await _frames(tester);
          expect(_position(tester, id).pixels, isNot(before), reason: edge);
          expect(_cell(tester, id).top, greaterThan(_barBottom(tester)));
          expect(_cell(tester, id).bottom, lessThan(_logTop(tester)));
          _expectShown(tester, id);
          await tester.pumpAndSettle();
        }
        handle.dispose();
      });
    });
  }

  // The page a meal is typed on goes with its keyboard, which takes a
  // moment to slide away. Until it has, Today is shorter than it will be.
  testWidgets('a keyboard still closing does not count: the card stays where '
      'it will be seen', (tester) async {
    final handle = tester.ensureSemantics();
    final reveals = await _today(tester, 2, height: _tall);
    final before = _cell(tester, 2);
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    await tester.pump();
    expect(before.bottom, greaterThan(_tall - 336 - 50),
        reason: 'not in full view over a keyboard');

    reveals.request(const MealReveal(2));
    await _frames(tester, 100);
    tester.view.viewInsets = const FakeViewPadding(bottom: 150);
    await _frames(tester, 100);
    tester.view.viewInsets = FakeViewPadding.zero;
    await _frames(tester, 400);
    expect(_position(tester, 2).pixels, 0);
    expect(_cell(tester, 2), before);
    _expectShown(tester, 2);
    await tester.pumpAndSettle();
    handle.dispose();
  });

  testWidgets('a keyboard that stays holds the card up for a second at most',
      (tester) async {
    final reveals = await _today(tester, 2, height: _tall);
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    await tester.pump();
    reveals.request(const MealReveal(2));
    await _frames(tester, 1500);
    expect(_position(tester, 2).pixels, greaterThan(0));
    expect(_cell(tester, 2).bottom, lessThan(_tall - 336));
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
  });
}
