// Hunt r2assist-1: 'Use published numbers' was offered on suggestions
// accepting writes nothing for, and the tap did nothing and said nothing:
//
//   A. the lookup publishes the Big Mac as a calorie RANGE only;
//   B. a plain suggestion, then a Leftovers deduction that ate the Big Mac
//      whole and halved the fries: the Big Mac's numbers are as stamped,
//      but published whole-serving numbers would wipe the deduction;
//   C. a Big Mac Meal (a combo) published as a range, as US menu boards
//      publish combos: the editor even asked first, with no new total.
//
// Now a range keeps its Today chip (it shows what was published) and the
// editor's card says why there is nothing to use, with no button; after a
// Leftovers deduction there is no chip, the card says why, with no Use
// button and no Look up (a lookup there can only answer has_leftover), and
// Wrong restaurant and Not from a restaurant still answer the suggestion.
// A plain suggestion still takes one tap.
//
// End to end (harness.dart): the real MealAssist with its local state, the
// real SQLite DAO, RestaurantAssistControls (act: MealAssist.act), the
// real Today screen and meal editor. Only the lookup's network call is a
// stub, answering as the owner's server would (Claude Plan: a suggestion
// at most).
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/restaurant_assist_logic.dart';
import 'package:calorie_tracker/services/assist/meal_assist.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart' show signalMealsChanged;
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/assist_fixtures.dart' show friesMatch;
import 'harness.dart';

const String _title = 'A Big Mac in its box';

const String _rangeWhy =
    'Published as a range, not one number, so there is nothing to use as '
    'is. You can type the calories yourself.';

const String _leftoverWhy =
    'Leftovers were deducted from this meal — the published number is one '
    "whole serving, so it can't be used here.";

/// McDonald's Big Mac as a published range only (no single value).
Map<String, dynamic> _rangeFound() {
  final found = bigMacFound();
  final match = Map<String, dynamic>.from(
    (found['matches'] as List).first as Map,
  );
  match['options'] = [
    {
      'label': 'Regular',
      'serving': '1 sandwich',
      'unit': 'sandwich',
      'calories': null,
      'calories_range': [540, 620],
      'protein_g': 25,
      'carbs_g': 46,
      'fat_g': 34,
    },
  ];
  return {
    ...found,
    'matches': [match],
  };
}

/// A Big Mac Meal (a combo), 1,100 kcal by the photo model.
Map<String, dynamic> _bigMacMeal() {
  final a = bigMacAnalysis();
  final item =
      Map<String, dynamic>.from((a['food_items'] as List).single as Map)
        ..['name'] = 'Big Mac Meal'
        ..['estimated_calories'] = 1100
        ..['protein_g'] = 30
        ..['carbs_g'] = 140
        ..['fat_g'] = 45
        ..['unit'] = 'meal';
  return {
    ...a,
    'food_items': [item],
    'total_calories': 1100,
    'total_protein_g': 30,
    'total_carbs_g': 140,
    'total_fat_g': 45,
  };
}

/// McDonald's Big Mac Meal as US menu boards publish combos: a range.
Map<String, dynamic> _comboRangeFound() => {
  ...bigMacFound(),
  'matches': [
    {
      'item_index': 0,
      'menu_item': 'Big Mac Meal',
      'match_type': 'exact_item',
      'is_drink': false,
      'components': <Object>[],
      'options': [
        {
          'label': 'Medium',
          'serving': '1 meal',
          'unit': 'meal',
          'calories': null,
          'calories_range': [880, 1350],
          'protein_g': null,
          'carbs_g': null,
          'fat_g': null,
        },
      ],
    },
  ],
};

/// A Big Mac in its printed box and unbranded fries.
Map<String, dynamic> _bigMacAndFries() {
  final a = bigMacAnalysis();
  return {
    ...a,
    'food_items': [
      ...(a['food_items'] as List),
      {
        'name': 'French Fries',
        'estimated_calories': 320,
        'protein_g': 4,
        'carbs_g': 42,
        'fat_g': 15,
        'qty': 1,
        'unit': 'serving',
      },
    ],
    'total_calories': 860,
    'total_protein_g': 28,
    'total_carbs_g': 86,
    'total_fat_g': 45,
  };
}

void main() {
  useInProcessSqlite();

  /// The owner logs [photo] with lookups on ('Always'); the lookup answers
  /// [answer] and the assist records a suggestion. [between] runs before
  /// Today is checked. Then [check] gets the meal's id on Today.
  Future<void> story(
    WidgetTester tester, {
    required Map<String, dynamic> photo,
    required Map<String, dynamic> answer,
    required String reason,
    Future<void> Function(Phone phone, int id)? between,
    required Future<void> Function(Phone phone, int id) check,
  }) async {
    final phone = await Phone.boot(DateTime(2026, 10, 12, 12, 30));
    addTearDown(phone.shutDown);
    phone.assist.start();
    try {
      await phone.turnLookupsOn('always');
      phone.lookups.onSubmit = (_) async => planAnswer(answer);
      await pumpApp(tester, phone);

      final id = await phone.photo(photo);
      await tester.pumpAndSettle();
      // The assist's settle delay passes, and its sweep runs.
      await phone.wait(tester, kAssistSettleDelay);
      expect(phone.lookups.submits, hasLength(1));
      final block = (await phone.analysis(id))['assist'] as Map;
      expect(block['status'], AssistStatus.suggested);
      expect(block['reason'], reason);

      if (between != null) await between(phone, id);
      await check(phone, id);
    } finally {
      phone.assist.dispose();
    }
  }

  Finder card(int id) => find.byKey(ValueKey('meal$id'));
  Finder chip(int id) => find.descendant(
    of: card(id),
    matching: find.byKey(const Key('assistChip')),
  );

  Future<void> openEditor(WidgetTester tester, int id) async {
    await tester.tap(
      find.descendant(of: card(id), matching: find.text(_title)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MealEditorScreen), findsOneWidget);
    expect(find.byKey(const Key('assistSourceCard')), findsOneWidget);
  }

  /// The card offers nothing to tap that would do nothing, and the engine
  /// agrees there is nothing to accept.
  Future<void> nothingToAccept(Phone phone, int id) async {
    expect(find.byKey(const Key('assistUsePublished')), findsNothing);
    expect(find.byKey(const Key('assistAcceptConfirm')), findsNothing);
    final before = await phone.raw(id);
    expect(assistSuggestionUsable(await phone.analysis(id)), isFalse);
    final r = await phone.assist.act(
      id,
      AssistUserAction.acceptSuggestion,
      expectedRaw: before,
    );
    expect(r.status, AssistActionStatus.nothing);
    expect(await phone.raw(id), before);
  }

  testWidgets('A: a range alone keeps its chip, and the card says why there '
      'is nothing to use, with no button', (tester) async {
    await story(
      tester,
      photo: bigMacAnalysis(),
      answer: _rangeFound(),
      reason: AssistReason.range,
      check: (phone, id) async {
        expect(
          find.descendant(
            of: chip(id),
            matching: find.text(
              "McDonald's publishes 540–620 kcal — tap to review",
            ),
          ),
          findsOneWidget,
        );
        await openEditor(tester, id);
        expect(find.text(_rangeWhy), findsOneWidget);
        expect(find.byKey(const Key('assistWrongRestaurant')), findsOneWidget);
        await nothingToAccept(phone, id);
        expect((await phone.analysis(id))['total_calories'], 540);
      },
    );
  });

  testWidgets('C: a combo published as a range: no button, so no question '
      'without a total; the card says why', (tester) async {
    await story(
      tester,
      photo: _bigMacMeal(),
      answer: _comboRangeFound(),
      reason: AssistReason.combo,
      check: (phone, id) async {
        expect(
          find.descendant(
            of: chip(id),
            matching: find.text(
              "McDonald's publishes 880–1,350 kcal — tap to review",
            ),
          ),
          findsOneWidget,
        );
        await openEditor(tester, id);
        expect(find.text(_rangeWhy), findsOneWidget);
        await nothingToAccept(phone, id);
        expect((await phone.analysis(id))['total_calories'], 1100);
      },
    );
  });

  testWidgets('B: a Leftovers deduction after the suggestion: no chip, and '
      'the card says why, with no Use and no Look up', (tester) async {
    await story(
      tester,
      photo: _bigMacAndFries(),
      answer: bigMacFound(),
      reason: AssistReason.notGrounded,
      between: (phone, id) async {
        // Leftovers: the Big Mac eaten, half the fries left. Written as
        // LeftoverScreen._writeDeduction writes it: re-based on the stored
        // meal, compare-and-set.
        final snap = (await phone.dao.mealSnapshot(id))!;
        final lo = applyLeftover(
          snap.meal.analysis,
          {
            'items': [
              {'name': 'Big Mac', 'left_fraction': 0},
              {'name': 'French Fries', 'left_fraction': 0.5},
            ],
            'same_meal': true,
            'confidence': 0.9,
          },
          leftoverPhotoMd5: '0123456789abcdef0123456789abcdef',
          appliedAtIso: phone.now.toIso8601String(),
        )!;
        expect(
          await phone.dao.updateMealAnalysisIfUnchanged(
            id,
            expectedRaw: snap.rawAnalysis,
            analysis: lo.adjusted,
          ),
          isTrue,
        );
        signalMealsChanged();
        await tester.pumpAndSettle();
        final a = await phone.analysis(id);
        expect(a['total_calories'], 700);
        expect(a['leftover'], isA<Map>());
        // The Big Mac is as the suggestion stamped it.
        expect(assistStampValid(a), isTrue);
      },
      check: (phone, id) async {
        expect(card(id), findsOneWidget);
        expect(chip(id), findsNothing);
        await openEditor(tester, id);
        expect(find.text(_leftoverWhy), findsOneWidget);
        expect(find.byKey(const Key('assistStale')), findsNothing);
        // No lookup to spend: on this meal it can only answer has_leftover,
        // written over the suggestion (review of r2assist-1).
        expect(find.byKey(const Key('assistLookUp')), findsNothing);
        expect(find.byKey(const Key('assistWrongRestaurant')), findsOneWidget);
        expect(find.byKey(const Key('assistNotRestaurant')), findsOneWidget);
        await nothingToAccept(phone, id);
        expect((await phone.analysis(id))['total_calories'], 700);
        expect(phone.lookups.submits, hasLength(1));
      },
    );
  });

  testWidgets('an unclear size: the one chosen in the confirmation is what '
      'is stored, and Use AI estimate takes it back', (tester) async {
    final fries = {
      ...bigMacAnalysis(),
      'food_items': [
        {
          'name': 'French Fries',
          'estimated_calories': 320,
          'protein_g': 4,
          'carbs_g': 42,
          'fat_g': 15,
          'brand': "McDonald's",
          'qty': 1,
          'unit': 'serving',
        },
      ],
      'total_calories': 320,
      'total_protein_g': 4,
      'total_carbs_g': 42,
      'total_fat_g': 15,
    };
    await story(
      tester,
      photo: fries,
      answer: {
        ...bigMacFound(),
        'matches': [friesMatch()],
      },
      reason: AssistReason.sizeAmbiguous,
      check: (phone, id) async {
        Future<void> tap(String key) async {
          await tester.ensureVisible(find.byKey(Key(key)));
          await tester.tap(find.byKey(Key(key)));
          await tester.pumpAndSettle();
        }

        await openEditor(tester, id);
        await dismissSnackBar(tester);
        await tap('assistUsePublished');
        await tap('assistSize0-2');
        await tap('assistAcceptConfirmOk');
        final a = await phone.analysis(id);
        expect(a['total_calories'], 480);
        final block = a['assist'] as Map;
        expect(block['status'], AssistStatus.applied);
        expect(
          ((block['matches'] as List).single as Map)['option_label'],
          'Large',
        );

        await tap('assistUseEstimate');
        final back = await phone.analysis(id);
        expect(back['total_calories'], 320);
        expect(((back['food_items'] as List).single as Map)['carbs_g'], 42);
      },
    );
  });

  testWidgets('a plain suggestion still takes one tap', (tester) async {
    await story(
      tester,
      photo: bigMacAnalysis(),
      answer: bigMacFound(),
      reason: AssistReason.notGrounded,
      check: (phone, id) async {
        expect(
          find.descendant(
            of: chip(id),
            matching: find.text(
              "McDonald's publishes 590 kcal — tap to review",
            ),
          ),
          findsOneWidget,
        );
        await openEditor(tester, id);
        await dismissSnackBar(tester);
        await tester.tap(find.byKey(const Key('assistUsePublished')));
        await tester.pumpAndSettle();
        final a = await phone.analysis(id);
        expect((a['assist'] as Map)['status'], AssistStatus.applied);
        expect(a['total_calories'], 590);
        expect(find.byKey(const Key('assistAcceptNothingSnack')), findsNothing);
        expect(find.byKey(const Key('assistUseEstimate')), findsOneWidget);
      },
    );
  });
}
