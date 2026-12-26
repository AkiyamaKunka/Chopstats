/// Meals carrying a restaurant-assist block (design R7b's screens), built
/// through the real decision and write rules (core/restaurant_assist_logic
/// .dart), so a screen test sees exactly the blocks the assist writes.
library;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart' show applyLeftover;
import 'package:calorie_tracker/core/restaurant_assist_logic.dart';
import 'package:calorie_tracker/core/restaurant_lookup_contract.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart'
    show LookupRecipient, LookupSupport;
import 'package:calorie_tracker/services/assist/meal_assist.dart'
    show
        AssistActionResult,
        AssistActionStatus,
        AssistRun,
        AssistSkip,
        AssistUserAction;
import 'package:calorie_tracker/ui/restaurant_assist_controls.dart';

import 'fake_meals_dao.dart';

const String assistMcdUrl =
    'https://www.mcdonalds.com/us/en-us/product/big-mac.html';

/// When the fixtures' lookups were decided (the meals are logged on this
/// day).
final DateTime assistFixtureNow = DateTime(2026, 10, 24, 13, 0);

/// A Big Mac in its printed McDonald's box, 540 kcal by the photo model.
Map<String, dynamic> bigMacAnalysis({
  String brand = "McDonald's",
  String context = 'restaurant',
  String portion = 'whole',
}) => {
  'is_food': true,
  'food_items': [
    {
      'name': 'Big Mac',
      'estimated_calories': 540,
      'protein_g': 24,
      'carbs_g': 44,
      'fat_g': 30,
      'brand': brand,
      'qty': 1,
      'unit': 'sandwich',
    },
  ],
  'total_calories': 540,
  'total_protein_g': 24,
  'total_carbs_g': 44,
  'total_fat_g': 30,
  'meal_description': 'A Big Mac in its box',
  'estimate_confidence': 'low',
  'restaurant_context': context,
  'portion_state': portion,
  'order_merchant': '',
};

/// McDonald's published Big Mac: 590 kcal, 25 g protein, 46 g carbs, 34 g
/// fat.
Map<String, dynamic> bigMacFound({
  String? url = assistMcdUrl,
  String type = 'official_site',
  String notes = '',
}) => {
  'status': 'found',
  'chain_key': 'mcdonalds',
  'restaurant_name': "McDonald's",
  'matches': [
    {
      'item_index': 0,
      'menu_item': 'Big Mac',
      'match_type': 'exact_item',
      'is_drink': false,
      'components': <Object>[],
      'options': [
        {
          'label': 'Regular',
          'serving': '1 sandwich',
          'unit': 'sandwich',
          'calories': 590,
          'calories_range': null,
          'protein_g': 25,
          'carbs_g': 46,
          'fat_g': 34,
        },
      ],
    },
  ],
  'source_url': url,
  'source_title': 'Big Mac: Calories & Nutrition',
  'source_type': type,
  'source_year': 2026,
  'match_confidence': 0.9,
  'notes': notes,
};

/// decideAssist for [analysis] and [result] as the assist would call it.
/// [verbatim] false is the owner's server (search summaries): a one-tap
/// suggestion at most.
///
/// [atSpot] plays the location path: the place step named McDonald's at
/// the photo's spot — a chain the user confirmed there ([confirmed]:
/// location_confirmed, which can apply) or a first visit (location: a
/// suggestion at most).
AssistDecision decideFixture(
  Map<String, dynamic> analysis,
  Map<String, dynamic> result, {
  bool verbatim = true,
  String provider = 'anthropic',
  bool atSpot = false,
  bool confirmed = false,
}) {
  final request = LookupRequest.compose({
    'items': analysis['food_items'],
    'order_merchant': analysis['order_merchant'],
    if (atSpot) 'chains': ['mcdonalds'],
  });
  final url = result['source_url'] is String
      ? result['source_url'] as String
      : assistMcdUrl;
  return decideAssist(
    Meal(
      id: 1,
      date: '2026-10-24',
      time: '12:30 PM',
      timestamp: '2026-10-24T12:30:00.000',
      source: MealSource.appWatch,
      analysis: analysis,
    ),
    AssistLookup(
      result: result,
      provider: provider,
      citedUrls: [url],
      evidence: [
        AssistEvidence(
          url: url,
          text: 'Big Mac 590 Cal. 25 g protein, 46 g carbs, 34 g fat.',
          verbatim: verbatim,
        ),
      ],
    ),
    AssistContext(
      now: assistFixtureNow,
      trigger: AssistTrigger.autoLowConfidence,
      country: 'US',
      requestChainKeys: request.chainKeys,
      requestItems: request.body['items'] as List<Object?>,
      locationChainKeys: atSpot ? const ['mcdonalds'] : const [],
      placeChainKey: atSpot ? 'mcdonalds' : null,
      confirmedChainKeys: confirmed ? const {'mcdonalds'} : const {},
      placeVerified: atSpot,
    ),
  );
}

/// McDonald's published numbers applied (a direct Anthropic key).
Map<String, dynamic> appliedBigMac({String notes = ''}) {
  final a = bigMacAnalysis();
  final d = decideFixture(a, bigMacFound(notes: notes));
  assert(d.outcome == AssistOutcome.apply);
  return applyAssist(a, d)!;
}

/// McDonald's published numbers applied on location alone: an unbranded
/// Big Mac at a spot where the user confirmed McDonald's
/// (location_confirmed) — 'Correct' can teach that spot.
Map<String, dynamic> appliedBigMacAtSpot() {
  final a = bigMacAnalysis(brand: '');
  final d = decideFixture(a, bigMacFound(), atSpot: true, confirmed: true);
  assert(d.outcome == AssistOutcome.apply);
  assert(d.evidence == AssistEvidenceKind.locationConfirmed);
  return applyAssist(a, d)!;
}

/// A first visit: an unbranded Big Mac where the place step named
/// McDonald's (evidence location) — a suggestion.
Map<String, dynamic> suggestedBigMacAtSpot() {
  final a = bigMacAnalysis(brand: '');
  final d = decideFixture(a, bigMacFound(), atSpot: true);
  assert(d.outcome == AssistOutcome.suggest);
  assert(d.evidence == AssistEvidenceKind.location);
  return recordAssistDecision(a, d)!;
}

/// A shared plate (portion_state shared): the published number is one
/// whole serving, so a suggestion with reason portion_not_whole.
Map<String, dynamic> suggestedSharedBigMac() {
  final a = bigMacAnalysis(portion: 'shared');
  final d = decideFixture(a, bigMacFound());
  assert(d.outcome == AssistOutcome.suggest);
  assert(d.reason == AssistReason.portionNotWhole);
  return recordAssistDecision(a, d)!;
}

/// McDonald's fries as published, in three sizes, for the item at [index].
Map<String, dynamic> friesMatch({int index = 0}) {
  Map<String, Object?> size(String label, int kcal, num p, num c, num f) => {
    'label': label,
    'serving': '1 $label fries',
    'unit': 'serving',
    'calories': kcal,
    'calories_range': null,
    'protein_g': p,
    'carbs_g': c,
    'fat_g': f,
  };
  return {
    'item_index': index,
    'menu_item': 'World Famous Fries',
    'match_type': 'exact_item',
    'is_drink': false,
    'components': <Object>[],
    'options': [
      size('Small', 230, 3, 29, 11),
      size('Medium', 320, 5, 43, 15),
      size('Large', 480, 7, 65, 23),
    ],
  };
}

/// A suggestion for McDonald's fries published in three sizes, every size
/// listed. As it is, nothing tells which size it was (reason
/// size_ambiguous).
Map<String, dynamic> suggestedFriesSizes({
  String name = 'French Fries',
  int kcal = 320,
  num qty = 1,
  String unit = 'serving',
}) {
  final a = {
    ...bigMacAnalysis(),
    'food_items': [
      {
        'name': name,
        'estimated_calories': kcal,
        'protein_g': 4,
        'carbs_g': 42,
        'fat_g': 15,
        'brand': "McDonald's",
        'qty': qty,
        'unit': unit,
      },
    ],
    'total_calories': kcal,
    'total_protein_g': 4,
    'total_carbs_g': 42,
    'total_fat_g': 15,
  };
  final d = decideFixture(a, {
    ...bigMacFound(),
    'matches': [friesMatch()],
  });
  assert(d.outcome == AssistOutcome.suggest);
  return recordAssistDecision(a, d)!;
}

/// A Panera sandwich "cut in half", 540 kcal by the photo model, published
/// as Half 340 and Whole 680.
Map<String, dynamic> suggestedCutSandwich() {
  const url = 'https://www.panerabread.com/nutrition';
  final a = {
    ...bigMacAnalysis(),
    'food_items': [
      {
        'name': 'Turkey sandwich, cut in half',
        'estimated_calories': 540,
        'protein_g': 30,
        'carbs_g': 55,
        'fat_g': 22,
        'brand': 'Panera Bread',
        'qty': 1,
        'unit': 'sandwich',
      },
    ],
    'total_calories': 540,
    'total_protein_g': 30,
    'total_carbs_g': 55,
    'total_fat_g': 22,
    'meal_description': 'A turkey sandwich',
  };
  Map<String, Object?> size(String label, int kcal, num p, num c, num f) => {
    'label': label,
    'serving': '1 $label sandwich',
    'unit': 'sandwich',
    'calories': kcal,
    'calories_range': null,
    'protein_g': p,
    'carbs_g': c,
    'fat_g': f,
  };
  final d = decideFixture(
    a,
    {
      ...bigMacFound(url: url),
      'chain_key': 'panera',
      'restaurant_name': 'Panera Bread',
      'matches': [
        {
          'item_index': 0,
          'menu_item': 'Roasted Turkey Sandwich',
          'match_type': 'exact_item',
          'is_drink': false,
          'components': <Object>[],
          'options': [
            size('Half', 340, 20, 34, 14),
            size('Whole', 680, 40, 68, 28),
          ],
        },
      ],
    },
    verbatim: false,
    provider: 'claude_plan',
  );
  assert(d.outcome == AssistOutcome.suggest);
  return recordAssistDecision(a, d)!;
}

/// A one-tap suggestion (the owner's server: no verbatim page text).
Map<String, dynamic> suggestedBigMac() {
  final a = bigMacAnalysis();
  final d = decideFixture(
    a,
    bigMacFound(),
    verbatim: false,
    provider: 'claude_plan',
  );
  assert(d.outcome == AssistOutcome.suggest);
  return recordAssistDecision(a, d)!;
}

/// The owner's server answering the Big Mac (540 kcal by the photo model)
/// with [kcal] far from it: at 1,300 a suggestion to check, at 1,600
/// nothing to offer.
Map<String, dynamic> farBigMac(int kcal) {
  final a = bigMacAnalysis();
  final match = (bigMacFound()['matches'] as List).single as Map;
  final option = (match['options'] as List).single as Map;
  final d = decideFixture(
    a,
    {
      ...bigMacFound(),
      'matches': [
        {
          ...match,
          'options': [
            {...option, 'calories': kcal},
          ],
        },
      ],
    },
    verbatim: false,
    provider: 'claude_plan',
  );
  return recordAssistDecision(a, d)!;
}

/// The owner's server answering the Big Mac from [url], a page that shows
/// [year].
Map<String, dynamic> bigMacFrom(String url, {int year = 2026}) {
  final a = bigMacAnalysis();
  final d = decideFixture(
    a,
    {...bigMacFound(), 'source_url': url, 'source_year': year},
    verbatim: false,
    provider: 'claude_plan',
  );
  assert(d.outcome == AssistOutcome.suggest);
  return recordAssistDecision(a, d)!;
}

/// A Chipotle bowl published as the sum of its parts (740 kcal, 800 by the
/// photo model), its sour cream also listed as a food of its own (110).
Map<String, dynamic> bowlWithCreamTwice() {
  const url = 'https://www.chipotle.com/nutrition-calculator';
  Map<String, Object?> food(
    String name,
    num kcal,
    num p,
    num c,
    num f, {
    String brand = '',
  }) => {
    'name': name,
    'estimated_calories': kcal,
    'protein_g': p,
    'carbs_g': c,
    'fat_g': f,
    'brand': brand,
    'qty': 1,
    'unit': 'serving',
  };
  Map<String, Object?> part(String name, int kcal, num p, num c, num f) => {
    'name': name,
    'calories': kcal,
    'protein_g': p,
    'carbs_g': c,
    'fat_g': f,
  };
  final a = {
    ...bigMacAnalysis(),
    'food_items': [
      food('Chicken burrito bowl', 800, 50, 70, 30, brand: 'Chipotle'),
      food('Sour cream', 110, 2, 2, 9),
    ],
    'total_calories': 910,
    'total_protein_g': 52,
    'total_carbs_g': 72,
    'total_fat_g': 39,
    'meal_description': 'A burrito bowl',
  };
  final d = decideFixture(
    a,
    {
      ...bigMacFound(url: url),
      'chain_key': 'chipotle',
      'restaurant_name': 'Chipotle',
      'matches': [
        {
          'item_index': 0,
          'menu_item': 'Burrito Bowl',
          'match_type': 'components_sum',
          'is_drink': false,
          'components': [
            part('Chicken', 180, 32, 0, 7),
            part('White Rice', 210, 4, 40, 4),
            part('Black Beans', 130, 8, 22, 2),
            part('Cheese', 110, 6, 1, 8),
            part('Sour Cream', 110, 2, 2, 9),
          ],
          'options': [
            {
              'label': '',
              'serving': '1 bowl',
              'unit': 'serving',
              'calories': 740,
              'calories_range': null,
              'protein_g': 52,
              'carbs_g': 65,
              'fat_g': 30,
            },
          ],
        },
      ],
    },
    verbatim: false,
    provider: 'claude_plan',
  );
  assert(d.outcome == AssistOutcome.suggest);
  assert(d.reason == AssistReason.componentsOverlap);
  return recordAssistDecision(a, d)!;
}

/// A lookup that found no published nutrition: names no restaurant.
Map<String, dynamic> contextOnlyBigMac() {
  final a = bigMacAnalysis();
  final d = decideFixture(a, {
    ...bigMacFound(),
    'status': 'not_published',
    'matches': <Object>[],
  });
  return recordAssistDecision(a, d)!;
}

/// [analysis] after the user changed the first item's calories.
Map<String, dynamic> editedFirstItem(Map<String, dynamic> analysis, num kcal) {
  final items = [
    for (final e in analysis['food_items'] as List)
      Map<String, dynamic>.from(e as Map),
  ];
  items[0]['estimated_calories'] = kcal;
  return Map<String, dynamic>.from(analysis)..['food_items'] = items;
}

/// A photo meal (camera roll) holding [analysis].
Meal assistMeal(Map<String, dynamic> analysis, {int id = 1}) => Meal(
  id: id,
  date: '2026-10-24',
  time: '12:30 PM',
  timestamp: '2026-10-24T12:30:00.000',
  source: MealSource.appWatch,
  imageHash: 'h$id',
  fileId: 'asset-$id',
  analysis: analysis,
);

/// The restaurant assist as the screens see it (RestaurantAssistControls),
/// over a fake DAO: the editor's answers write through the real pure rules
/// and the DAO's compare-and-set, as MealAssist.act does; lookups are
/// scripted. It records every call.
class FakeAssist {
  FakeAssist(this.dao);

  final BaseFakeDao dao;
  LookupSupport support = const LookupSupport(
    supported: true,
    recipient: LookupRecipient.anthropic,
    locationAllowed: true,
  );
  bool canLearn = true;
  Set<int> unseenIds = {};

  final List<
    ({int id, AssistUserAction action, String expectedRaw, Map<int, int> sizes})
  >
  acts = [];
  final List<({int id, bool useLocation, String? chainKey, bool fresh})>
  lookups = [];
  final List<int> seen = [];

  /// Overrides an answer's result (default: [defaultAct]).
  Future<AssistActionResult> Function(int id, AssistUserAction action)? onAct;

  /// Scripts a lookup (default: nothing to ask about).
  Future<AssistRun> Function(int id, bool useLocation, String? chainKey)?
  onLookup;

  RestaurantLookupsDiagnostics diagnostics = const RestaurantLookupsDiagnostics(
    today: 0,
    cap: 20,
  );

  RestaurantAssistControls controls() => RestaurantAssistControls(
    lookupSupport: () => support,
    clearLearnedPlaces: () async => true,
    lookupNow:
        (
          id, {
          bool useLocation = false,
          String? chainKey,
          bool fresh = false,
        }) async {
          lookups.add((
            id: id,
            useLocation: useLocation,
            chainKey: chainKey,
            fresh: fresh,
          ));
          final f = onLookup;
          return f == null
              ? const AssistRun(AssistSkip.noBrand)
              : f(id, useLocation, chainKey);
        },
    act:
        (
          id,
          action, {
          required String expectedRaw,
          Map<int, int> sizes = const {},
        }) async {
          acts.add((
            id: id,
            action: action,
            expectedRaw: expectedRaw,
            sizes: sizes,
          ));
          final f = onAct;
          return f != null
              ? f(id, action)
              : defaultAct(id, action, expectedRaw, sizes);
        },
    canLearnPlace: (_) => canLearn,
    unseen: () async => unseenIds,
    markSeen: (id) async {
      seen.add(id);
      unseenIds = {...unseenIds}..remove(id);
      return true;
    },
    lookupsDiagnostics: () async => diagnostics,
  );

  Future<AssistActionResult> defaultAct(
    int id,
    AssistUserAction action,
    String expectedRaw, [
    Map<int, int> sizes = const {},
  ]) async {
    final snap = await dao.mealSnapshot(id);
    if (snap == null || snap.rawAnalysis != expectedRaw) {
      return const AssistActionResult(AssistActionStatus.changed);
    }
    final a = snap.meal.analysis;
    final next = switch (action) {
      AssistUserAction.useEstimate => revertAssist(a),
      AssistUserAction.acceptSuggestion => acceptAssistSuggestion(
        a,
        now: assistFixtureNow,
        sizes: sizes,
      ),
      AssistUserAction.changeSize => changeAssistSize(
        a,
        now: assistFixtureNow,
        sizes: sizes,
      ),
      AssistUserAction.wrongRestaurant =>
        revertAssist(a, reason: AssistReason.userWrongRestaurant) ??
            declineAssistSuggestion(
              a,
              reason: AssistReason.userWrongRestaurant,
            ),
      AssistUserAction.notFromRestaurant =>
        revertAssist(a, reason: AssistReason.userNotRestaurant) ??
            declineAssistSuggestion(a, reason: AssistReason.userNotRestaurant),
      AssistUserAction.correct => null,
    };
    if (next == null && action != AssistUserAction.correct) {
      return const AssistActionResult(AssistActionStatus.nothing);
    }
    if (next != null &&
        !await dao.updateMealAnalysisIfUnchanged(
          id,
          expectedRaw: expectedRaw,
          analysis: next,
        )) {
      return const AssistActionResult(AssistActionStatus.changed);
    }
    final takesAway =
        next != null &&
        action != AssistUserAction.acceptSuggestion &&
        action != AssistUserAction.changeSize;
    final written = takesAway
        ? (await dao.mealSnapshot(id))!.rawAnalysis
        : null;
    return AssistActionResult(
      AssistActionStatus.done,
      placeLearned: canLearn && action != AssistUserAction.useEstimate,
      undo: written == null
          ? null
          : () => dao.updateMealAnalysisIfUnchanged(
              id,
              expectedRaw: written,
              analysis: a,
            ),
    );
  }
}

// ─── Suggestions accepting cannot write (hunt r2assist-1) ──────────────

/// McDonald's Big Mac as a published calorie RANGE only, no single value
/// (a size spread, a build-your-own item).
Map<String, dynamic> bigMacRangeFound() {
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

/// A one-tap suggestion of [bigMacRangeFound] (reason range): the card
/// shows the range, and there is no single number to use as is.
Map<String, dynamic> suggestedBigMacRange() {
  final a = bigMacAnalysis();
  final d = decideFixture(a, bigMacRangeFound());
  assert(d.outcome == AssistOutcome.suggest);
  assert(d.reason == AssistReason.range);
  return recordAssistDecision(a, d)!;
}

/// A Big Mac Meal (a combo), 1,100 kcal by the photo model, and
/// McDonald's answer for it as US menu boards publish combos: a range,
/// 880–1,350 kcal. A suggestion with reason combo (one that asks first)
/// and no single number to use as is.
Map<String, dynamic> suggestedBigMacMealRange() {
  final photo = bigMacAnalysis();
  final item =
      Map<String, dynamic>.from((photo['food_items'] as List).single as Map)
        ..['name'] = 'Big Mac Meal'
        ..['estimated_calories'] = 1100
        ..['protein_g'] = 30
        ..['carbs_g'] = 140
        ..['fat_g'] = 45
        ..['unit'] = 'meal';
  final a = {
    ...photo,
    'food_items': [item],
    'total_calories': 1100,
    'total_protein_g': 30,
    'total_carbs_g': 140,
    'total_fat_g': 45,
  };
  final d = decideFixture(a, {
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
  });
  assert(d.outcome == AssistOutcome.suggest);
  assert(d.reason == AssistReason.combo);
  return recordAssistDecision(a, d)!;
}

/// A Big Mac in its printed box and unbranded fries, 860 kcal by the
/// photo model.
Map<String, dynamic> bigMacAndFriesAnalysis() {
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

/// [bigMacAndFriesAnalysis] with the owner's server's suggestion for both
/// foods: the Big Mac has one size, the fries three, and no name says which.
/// 860 kcal by the photo model, 910 with the published numbers (590 and the
/// Medium's 320).
Map<String, dynamic> suggestedBigMacAndFries({bool friesFirst = false}) {
  final photo = bigMacAndFriesAnalysis();
  final foods = photo['food_items'] as List;
  final a = {
    ...photo,
    'food_items': friesFirst ? foods.reversed.toList() : foods,
  };
  final bigMac = (bigMacFound()['matches'] as List).single as Map;
  final matches = [
    {...bigMac, 'item_index': friesFirst ? 1 : 0},
    friesMatch(index: friesFirst ? 0 : 1),
  ];
  final d = decideFixture(
    a,
    {
      ...bigMacFound(),
      'matches': friesFirst ? matches.reversed.toList() : matches,
    },
    verbatim: false,
    provider: 'claude_plan',
  );
  assert(d.outcome == AssistOutcome.suggest);
  assert(d.items.length == 2);
  return recordAssistDecision(a, d)!;
}

/// [bigMacAndFriesAnalysis] with a one-tap suggestion for the Big Mac (the
/// owner's server), then a Leftovers deduction: the Big Mac eaten whole,
/// half the fries left. The Big Mac's numbers are as the suggestion
/// stamped them, but published whole-serving numbers would wipe the
/// deduction, so accepting writes nothing.
Map<String, dynamic> suggestedBigMacThenLeftover() {
  final a = bigMacAndFriesAnalysis();
  final d = decideFixture(
    a,
    bigMacFound(),
    verbatim: false,
    provider: 'claude_plan',
  );
  assert(d.outcome == AssistOutcome.suggest);
  final eaten = applyLeftover(
    recordAssistDecision(a, d)!,
    {
      'items': [
        {'name': 'Big Mac', 'left_fraction': 0},
        {'name': 'French Fries', 'left_fraction': 0.5},
      ],
      'same_meal': true,
      'confidence': 0.9,
    },
    leftoverPhotoMd5: '0123456789abcdef0123456789abcdef',
    appliedAtIso: '2026-10-24T13:30:00.000',
  )!.adjusted;
  assert(eaten['leftover'] is Map);
  assert(assistStampValid(eaten));
  return eaten;
}
