/// Quick check: what a photo cannot show, corrected with one tap. The user
/// says how much of the meal they ate, how much oil and sauce went in, how
/// sweet the drink was, and the numbers are worked out here. No AI is
/// asked and nothing leaves the phone.
///
/// The photo prompt asks the model for two numbers on each food: the grams
/// of fat and of sugar that cooking or serving added to it (core/coerce.dart
/// kAddedFatKey, kAddedSugarKey), already inside the food's own numbers.
/// They are only ever scaled here, never shown as a finding.
///
/// Every choice is worked out from the whole meal as the AI counted it,
/// never from the choice before it, so choices do not add up and the first
/// one brings the stored values back exactly. Two blocks keep that meal:
///   * `check`, for the oil and the sugar: the numbers as they were
///     (`base`) and as they were written (`applied`);
///   * `leftover`, for the share (core/leftover_logic.dart withEatenShare),
///     around it: the oil is changed on the whole meal, then the share is
///     taken.
/// The meal can be edited after an answer, so a block speaks food by food:
/// for each one that still has the numbers it wrote. A newer number (typed,
/// a chain's, the user's usual one) stays as it is, whatever is answered
/// next, and the answer stays in use for the other foods. So a second tap
/// never changes a number twice. Another amount of a food, given in Edit
/// meal's Portion field, is no newer number: the food is asked about at its
/// new amount, and the blocks move along ([withPortions]). What usual foods
/// learns from that amount moves along with every answer ([_markAlong]).
///
/// A block comes back from an import as well, so everything in it is
/// checked. With one that does not add up its question is not asked: the
/// numbers may be changed ones already.
library;

import 'dart:math' as math;

import 'coerce.dart';
import 'contracts.dart' show Meal, MealSource;
import 'leftover_logic.dart';
import 'restaurant_assist_logic.dart' show AssistStatus, assistStampValid;
import 'usual_foods_logic.dart'
    show
        kFoodNumberKeys,
        kMarkByPortion,
        kMealTotalKeys,
        marksOwnNumbers,
        roundTenth,
        usualMarkValid,
        usualStamp;

/// How much of the meal was eaten. 1: all of it.
const List<double> kMealCheckShares = [0.25, 1 / 3, 0.5, 0.75, 1];

/// How much of the oil the AI counted went in. 1: as it counted.
const List<double> kMealCheckOils = [0, 0.5, 1, 1.5];

/// How much of the sugar the AI counted went in, as a drink is ordered. 1:
/// as it counted, the shop's full sugar.
const List<double> kMealCheckSugars = [0, 0.3, 0.5, 0.7, 1];

/// The three questions, in the order they are asked.
enum MealCheckRow { share, oil, sugar }

/// The oil, or the sugar, in a meal.
final class MealCheckAmount {
  const MealCheckAmount(
      {required this.grams,
      required this.kcal,
      required this.mostGrams,
      required this.mostKcal,
      this.choice});

  /// What the meal's numbers hold of it now: for the choice and the share
  /// in use.
  final double grams;
  final double kcal;

  /// The same for the largest choice and the whole meal: no answer gives
  /// more.
  final double mostGrams;
  final double mostKcal;

  /// The choice in use ([kMealCheckOils], [kMealCheckSugars]); null while
  /// the AI's own amount stands, which is 1.
  final double? choice;
}

/// What can be asked about a meal, and the answers in use.
final class MealCheck {
  const MealCheck({
    this.canShare = false,
    this.share,
    this.oil,
    this.sugar,
    this.kcal = 0,
    this.forSeveral = false,
  });

  /// Nothing to ask.
  static const MealCheck none = MealCheck();

  /// Whether the user can say how much of the meal they ate.
  final bool canShare;

  /// The share in use: one of [kMealCheckShares], or null for another one.
  final double? share;

  /// Null when it is not asked about.
  final MealCheckAmount? oil;
  final MealCheckAmount? sugar;

  /// The meal's calories as they stand.
  final num kcal;

  /// The photo shows food for several people, or a buffet plate.
  final bool forSeveral;

  bool get offered => canShare || oil != null || sugar != null;
}

/// What can be asked about [analysis]. Never throws, whatever is stored.
MealCheck readMealCheck(Map analysis, {required DateTime now}) =>
    _open(analysis, now)?.check(safeNumber(analysis['total_calories'])) ??
    MealCheck.none;

/// [analysis] with the choices given, and the ones in use for the rest;
/// null (write nothing) when that changes nothing, when a choice is not
/// one the app offers, or when its row is not offered for this meal.
Map<String, dynamic>? withMealCheck(Map analysis,
    {double? share, double? oil, double? sugar, required DateTime now}) {
  if (!_isChoice(share, kMealCheckShares) ||
      !_isChoice(oil, _oil.choices) ||
      !_isChoice(sugar, _sugar.choices)) {
    return null;
  }
  final plate = _open(analysis, now);
  if (plate == null) return null;
  final offered = plate.check(0);
  if ((share != null && !offered.canShare) ||
      (oil != null && offered.oil == null) ||
      (sugar != null && offered.sugar == null)) {
    return null;
  }
  final newShare = share ?? plate.share;
  final newOil = oil ?? plate.oil, newSugar = sugar ?? plate.sugar;
  final sameAmounts = newOil == plate.oil && newSugar == plate.sugar;
  if (sameAmounts && newShare == plate.share) return null;
  return withEatenShare(
    sameAmounts
        ? plate.whole
        : _withAmounts(plate.counted, plate.foods, newOil, newSugar, now),
    newShare,
    atIso: usualStamp(now),
    photoMd5: leftoverPhotoOf(analysis),
  );
}

/// The question with the most calories in one step of its answer, of those
/// nobody answered yet: half of the oil, half of the sugar, or half of a
/// meal for several people. Null when there is none.
({MealCheckRow row, double kcal})? mealCheckAtStake(MealCheck check) {
  ({MealCheckRow row, double kcal})? most;
  void ask(MealCheckRow row, double kcal) {
    if (kcal > (most?.kcal ?? 0)) most = (row: row, kcal: kcal);
  }

  if (check.canShare && check.share == 1 && check.forSeveral) {
    ask(MealCheckRow.share, check.kcal / 2);
  }
  for (final (row, amount) in [
    (MealCheckRow.oil, check.oil),
    (MealCheckRow.sugar, check.sugar),
  ]) {
    if (amount != null && amount.choice == null) ask(row, amount.kcal / 2);
  }
  return most;
}

/// The calories of [mealCheckAtStake], 0 when there is nothing to ask.
double mealCheckStake(MealCheck check) => mealCheckAtStake(check)?.kcal ?? 0;

/// Whether the AI read [meal]'s numbers from a photo, which is what the
/// questions are about: a meal typed or described, or typed to a photo,
/// already says what went into it.
bool mealCheckFromPhoto(Meal meal) =>
    meal.imageHash.isNotEmpty && meal.source != MealSource.appManualPhoto;

/// With fewer calories at stake, Today asks nothing.
const num kMealCheckChipKcal = 45;

/// The one question worth a chip on Today: of its [meals], the photo meal
/// with the most at stake, unless the user corrected it or is [done] with
/// it. The grams are what its numbers hold of the oil or the sugar, 0 when
/// the question is how much was eaten. Null when no meal has
/// [kMealCheckChipKcal] at stake.
({int mealId, MealCheckRow row, double grams})? mealCheckForToday(
    Iterable<Meal> meals,
    {required Set<int> done,
    required DateTime now}) {
  ({int mealId, MealCheckRow row, double grams})? best;
  num most = 0;
  for (final meal in meals) {
    if (meal.corrected || done.contains(meal.id) || !mealCheckFromPhoto(meal)) {
      continue;
    }
    final check = readMealCheck(meal.analysis, now: now);
    final stake = mealCheckAtStake(check);
    if (stake == null ||
        stake.kcal < kMealCheckChipKcal ||
        stake.kcal <= most) {
      continue;
    }
    most = stake.kcal;
    best = (
      mealId: meal.id,
      row: stake.row,
      grams: switch (stake.row) {
        MealCheckRow.share => 0,
        MealCheckRow.oil => check.oil!.grams,
        MealCheckRow.sugar => check.sugar!.grams,
      },
    );
  }
  return best;
}

bool _isChoice(double? v, List<double> choices) =>
    v == null || choices.contains(v);

// ─── The two amounts ─────────────────────────────────────────────────

/// One of the two amounts the prompt asks for: which numbers it moves, and
/// from where to where it is believed.
final class _Added {
  const _Added({
    required this.key,
    required this.macro,
    required this.kcalPerGram,
    required this.least,
    required this.most,
    required this.askFrom,
    required this.choices,
  });

  final String key;

  /// The macro it is part of, as a place in [kFoodNumberKeys].
  final int macro;
  final int kcalPerGram;

  /// Grams in one food: less is not counted, more is not believed.
  final num least;
  final num most;

  /// Grams in the meal from which it is asked about: with less, one tap
  /// moves under about 35 kcal.
  final num askFrom;
  final List<double> choices;
}

const _oil = _Added(
  key: kAddedFatKey,
  macro: 3,
  kcalPerGram: 9,
  least: 2,
  most: 80,
  askFrom: 8,
  choices: kMealCheckOils,
);

const _sugar = _Added(
  key: kAddedSugarKey,
  macro: 2,
  kcalPerGram: 4,
  least: 3,
  most: 150,
  askFrom: 10,
  choices: kMealCheckSugars,
);

/// Grams of oil and of sugar.
typedef _Grams = ({double oil, double sugar});

double _kcalOf(_Grams g) =>
    g.oil * _oil.kcalPerGram + g.sugar * _sugar.kcalPerGram;

double _sum(Map<int, _Grams> foods, double Function(_Grams) of) =>
    foods.values.fold(0, (a, g) => a + of(g));

/// Whether [g] fits inside [n], calories and macros in the order of
/// [kFoodNumberKeys] and [kMealTotalKeys] (null: not known). A gram and
/// 15 % are left for the model's own rounding.
bool _fits(_Grams g, List<double?> n) {
  final kcal = n[0], carbs = n[_sugar.macro], fat = n[_oil.macro];
  return (kcal == null || _kcalOf(g) <= kcal * 1.15) &&
      (carbs == null || g.sugar <= carbs + 1) &&
      (fat == null || g.oil <= fat + 1);
}

/// The oil and the sugar in each food of [meal], by its place in
/// [safeFoodItems]: of the foods whose numbers are the AI's own, and only
/// where the reply does not contradict itself. Empty when the meal's
/// numbers do not agree with each other. [answered], for a meal with an
/// answer in use: see [_grams].
Map<int, _Grams> _count(Map<String, dynamic> meal, DateTime now,
    [bool? Function(int i, _Added added)? answered]) {
  final foods = safeFoodItems(meal);
  // Read as the foods are below: a quoted "350" is 350.
  final mismatch = mealCalorieMismatch({
    'total_calories': rowNumber(meal['total_calories']),
    'food_items': [
      for (final food in foods)
        {'estimated_calories': rowNumber(food['estimated_calories'])},
    ],
  });
  if (mismatch != null) return const {};
  final out = <int, _Grams>{};
  var oil = 0.0, sugar = 0.0;
  for (final (i, food) in foods.indexed) {
    if (!_aiNumbers(food, now)) continue;
    final numbers = _foodNumbers(food);
    final o = _grams(food, _oil, answered?.call(i, _oil));
    final s = _grams(food, _sugar, answered?.call(i, _sugar));
    if (numbers == null || o == null || s == null || o + s == 0) continue;
    final g = (oil: o, sugar: s);
    if (!_fits(g, numbers)) continue;
    out[i] = g;
    oil += o;
    sugar += s;
  }
  final totals = [for (final k in kMealTotalKeys) rowNumber(meal[k])];
  return _fits((oil: oil, sugar: sugar), totals) ? out : const {};
}

/// Whether [food]'s numbers are the AI's, also for an amount the user gave:
/// not typed by the user, and not a chain's.
bool _aiNumbers(Map<String, dynamic> food, DateTime now) =>
    food['published'] != true &&
    !(marksOwnNumbers(food) && usualMarkValid(food, now));

/// [food]'s four numbers, a missing one as 0; null when one of them is
/// negative or no number.
List<double>? _foodNumbers(Map<String, dynamic> food) {
  final out = <double>[];
  for (final k in kFoodNumberKeys) {
    final n = food[k] == null ? 0.0 : rowNumber(food[k]);
    if (n == null || n < 0) return null;
    out.add(n);
  }
  return out;
}

/// The grams of [added] in [food]: 0 for none or too few to count, null
/// for what cannot be believed. Those an answer in use was about, or was
/// not, stay so ([answered]) at every amount of the food.
double? _grams(Map<String, dynamic> food, _Added added, bool? answered) {
  final raw = food[added.key];
  if (raw == null || answered == false) return 0;
  final g = safeNumberOr(raw, null)?.toDouble();
  if (g == null || g < 0 || g > added.most) return null;
  return answered == true || g >= added.least ? g : 0;
}

// ─── The meal behind the choices ─────────────────────────────────────

/// A meal with its choices taken apart.
final class _Plate {
  const _Plate({
    required this.whole,
    required this.share,
    required this.counted,
    required this.foods,
    this.oil = 1,
    this.sugar = 1,
  });

  /// The whole meal, with its oil and sugar as chosen.
  final Map<String, dynamic> whole;
  final double share;

  /// The whole meal as the AI counted it, with what was changed since, and
  /// the foods in it that the choices are about.
  final Map<String, dynamic> counted;
  final Map<int, _Grams> foods;

  /// The choices in use; 1 when there is none.
  final double oil;
  final double sugar;

  MealCheck check(num kcal) {
    MealCheckAmount? amount(
        _Added added, double Function(_Grams) of, double choice) {
      final sum = _sum(foods, of);
      // A row that was answered stays, so its first answer stays in reach.
      if (roundTenth(sum) < added.askFrom && choice == 1) return null;
      final grams = sum * choice * share, most = sum * added.choices.last;
      return MealCheckAmount(
          grams: grams,
          kcal: grams * added.kcalPerGram,
          mostGrams: most,
          mostKcal: most * added.kcalPerGram,
          choice: choice == 1 ? null : choice);
    }

    return MealCheck(
      canShare: safeNumber(counted['total_calories']) > 0,
      share: kMealCheckShares.contains(share) ? share : null,
      oil: amount(_oil, (g) => g.oil, oil),
      sugar: amount(_sugar, (g) => g.sugar, sugar),
      kcal: kcal,
      forSeveral: switch (mealContextFields(counted).portionState) {
        PortionState.shared || PortionState.buffet => true,
        _ => false,
      },
    );
  }
}

/// [analysis] taken apart; null when nothing can be asked about it: no
/// food, or a meal no share can be said of ([wholeMealOf]). What was eaten
/// of one that a leftovers photo cut is already known.
_Plate? _open(Map analysis, DateTime now) {
  final meal = _copy(analysis);
  if (!isFoodTruthy(meal['is_food'])) return null;
  final part = wholeMealOf(meal);
  if (part == null) return null;
  final whole = _uncut(meal, part.meal), share = part.share;
  // Not while a chain's published numbers stand in the meal: "Use AI
  // estimate" takes those back only as long as the total is the one they
  // made. An answer from before them waits in its block.
  final assist = whole['assist'];
  final chain = assist is Map &&
      assist['status'] == AssistStatus.applied &&
      assistStampValid(whole);
  if (whole[kMealCheckKey] == null || chain) {
    return _Plate(
        whole: whole,
        share: share,
        counted: whole,
        foods: chain ? const {} : _count(whole, now));
  }
  final answered = _fromBlock(whole, now);
  if (answered == null) {
    return _Plate(whole: whole, share: share, counted: whole, foods: const {});
  }
  final (:oil, :sugar, :counted, :foods) = answered;
  return _Plate(
      whole: whole,
      share: share,
      counted: counted,
      foods: foods,
      oil: oil,
      sugar: sugar);
}

/// [meal] made whole: the numbers, the foods and the `check` block of
/// [kept], the whole meal behind its share, and all else as the meal has it
/// now (its notes, what the user said about its restaurant since).
Map<String, dynamic> _uncut(
    Map<String, dynamic> meal, Map<String, dynamic> kept) {
  final out = {...meal}..remove('leftover');
  for (final k in const [...kMealTotalKeys, 'food_items', kMealCheckKey]) {
    if (kept.containsKey(k)) {
      out[k] = kept[k];
    } else {
      out.remove(k);
    }
  }
  // A chain's numbers in the whole meal go with the block that says whose
  // they are, whatever a lookup recorded on the part.
  final assist = kept['assist'];
  if (assist is Map && assist['status'] == AssistStatus.applied) {
    out['assist'] = assist;
  }
  return out;
}

// ─── The block ───────────────────────────────────────────────────────

const int _blockVersion = 1;

const List<String> _addedKeys = [kAddedFatKey, kAddedSugarKey];

/// The keys of a food the block keeps: its numbers and the two amounts.
const List<String> _foodKeys = [...kFoodNumberKeys, ..._addedKeys];

/// [counted] with its oil and sugar as chosen, and the block that keeps the
/// way back. As the AI counted it (1 and 1) is [counted] itself.
Map<String, dynamic> _withAmounts(Map<String, dynamic> counted,
    Map<int, _Grams> foods, double oil, double sugar, DateTime now) {
  if (oil == 1 && sugar == 1) return counted;
  final out = _moved(counted, foods, oil, sugar);
  final before = safeFoodItems(counted), after = safeFoodItems(out);
  out[kMealCheckKey] = {
    'v': _blockVersion,
    if (oil != 1) 'oil': oil,
    if (sugar != 1) 'sugar': sugar,
    'at': usualStamp(now),
    'base': {
      // Null for a food that did not move.
      'rows': [
        for (var i = 0; i < before.length; i++)
          _moves(foods[i], oil, sugar) ? _pick(before[i], _foodKeys) : null,
      ],
      'totals': _pick(counted, kMealTotalKeys),
    },
    'applied': {
      'rows': [for (final food in after) _stamp(food, kFoodNumberKeys)],
      'names': [for (final food in after) food['name']],
      'totals': _pick(out, kMealTotalKeys),
    },
  };
  return out;
}

/// Whether an answer moved [added] in a food: its numbers were [start], and
/// are [written] since.
bool _movedIn(Object? start, Object? written, _Added added) =>
    start is Map &&
    written is List &&
    written.length > added.macro &&
    rowNumber(start[kFoodNumberKeys[added.macro]]) !=
        rowNumber(written[added.macro]);

bool _moves(_Grams? g, double oil, double sugar) =>
    g != null && (g.oil * (oil - 1) != 0 || g.sugar * (sugar - 1) != 0);

/// [counted] with the oil in its [foods] times [oil] and the sugar times
/// [sugar]. A food's calories and its fat or carbs move by the grams that
/// come or go, never below 0; the totals by what the foods moved. A number
/// that does not move stays as it is stored.
Map<String, dynamic> _moved(Map<String, dynamic> counted,
    Map<int, _Grams> foods, double oil, double sugar) {
  final out = {...counted};
  final delta = <num>[0, 0, 0, 0];
  out['food_items'] = _mapFoods(counted['food_items'], (i, food) {
    final g = foods[i];
    if (!_moves(g, oil, sugar)) return null;
    final grams = (oil: g!.oil * (oil - 1), sugar: g.sugar * (sugar - 1));
    final row = _copy(food);
    void move(int k, double by) {
      final was = rowNumber(row[kFoodNumberKeys[k]]) ?? 0;
      final v = math.max(0.0, was + by);
      final num to = k == 0 ? v.round() : roundTenth(v);
      row[kFoodNumberKeys[k]] = to;
      delta[k] += to - was;
    }

    move(0, _kcalOf(grams));
    if (grams.oil != 0) {
      move(_oil.macro, grams.oil);
      row[_oil.key] = roundTenth(g.oil * oil);
    }
    if (grams.sugar != 0) {
      move(_sugar.macro, grams.sugar);
      row[_sugar.key] = roundTenth(g.sugar * sugar);
    }
    return _markAlong(row, food);
  });
  shiftTotals(out, counted, delta);
  return out;
}

/// [food], whose numbers an answer moved from those of [was]. A mark for an
/// amount the user gave ([kMarkByPortion]) is for the new ones from then on:
/// 250 g with half of the oil is what usual foods learns, and the next photo
/// is offered. One that was not for [was]'s numbers stays void.
Map<String, dynamic> _markAlong(Map<String, dynamic> food, Map was) {
  final mark = food['user'];
  if (mark is Map &&
      mark['by'] == kMarkByPortion &&
      usualMarkValid(was, null)) {
    food['user'] = {
      ..._copy(mark),
      'n': [for (final k in kFoodNumberKeys) food[k]],
    };
  }
  return food;
}

/// The choices [whole]'s block stands for, with the meal they started from
/// and its foods. A food that is newer than the block is in that meal as it
/// is, but for its two amounts: they were part of the numbers it had. A
/// choice none of whose food is left is 1. Null for a block that does not
/// add up.
({
  double oil,
  double sugar,
  Map<String, dynamic> counted,
  Map<int, _Grams> foods
})? _fromBlock(Map<String, dynamic> whole, DateTime now) {
  final block = whole[kMealCheckKey];
  if (block is! Map || block['v'] != _blockVersion) return null;
  double? choice(String key, _Added added) {
    if (block[key] == null) return 1;
    final v = safeNumberOr(block[key], null)?.toDouble();
    return added.choices.contains(v) ? v : null;
  }

  var oil = choice('oil', _oil), sugar = choice('sugar', _sugar);
  if (oil == null || sugar == null || (oil == 1 && sugar == 1)) return null;
  final base = block['base'], applied = block['applied'];
  if (base is! Map || applied is! Map) return null;
  final starts = base['rows'], startTotals = base['totals'];
  final written = applied['rows'], names = applied['names'];
  final writtenTotals = applied['totals'];
  if (starts is! List ||
      startTotals is! Map ||
      written is! List ||
      names is! List ||
      writtenTotals is! Map ||
      starts.length != written.length ||
      names.length != written.length) {
    return null;
  }
  final (:places, :untouched) = writtenFoods(whole,
      rows: written,
      names: names,
      totals: _stamp(writtenTotals, kMealTotalKeys),
      newer: (food, row) => starts[row] is Map && !_aiNumbers(food, now));

  // Back to the start: the numbers alone, whatever else the block holds.
  final delta = <num>[0, 0, 0, 0];
  var counted = {...whole}..remove(kMealCheckKey);
  counted['food_items'] = _mapFoods(whole['food_items'], (i, food) {
    final place = places[i];
    if (place == null) return _putBack(food, _addedKeys, const {});
    final start = starts[place];
    if (start is! Map) return null;
    final back = _putBack(food, _foodKeys, start);
    final was = _stamp(back, kFoodNumberKeys);
    for (final (k, n) in _stamp(food, kFoodNumberKeys).indexed) {
      delta[k] += was[k] - n;
    }
    return _markAlong(back, food);
  });
  if (untouched) {
    counted = _putBack(counted, kMealTotalKeys, startTotals);
  } else {
    shiftTotals(counted, whole, delta);
  }

  // And it is one: the same choices on it give the numbers the meal has.
  final asked = {if (oil != 1) _oil, if (sugar != 1) _sugar};
  final foods = _count(counted, now, (i, added) {
    final place = places[i];
    if (place == null || !asked.contains(added)) return null;
    return _movedIn(starts[place], written[place], added);
  });
  if (_sum(foods, (g) => g.oil) == 0) oil = 1;
  if (_sum(foods, (g) => g.sugar) == 0) sugar = 1;
  final again = _moved(counted, foods, oil, sugar);
  final held = safeFoodItems(whole);
  // Totals that moved with the foods are off by what each food may be.
  if (!_near(again, whole, kMealTotalKeys, untouched ? 1 : held.length)) {
    return null;
  }
  for (final (i, food) in safeFoodItems(again).indexed) {
    if (!_near(food, held[i], kFoodNumberKeys)) return null;
  }
  return (oil: oil, sugar: sugar, counted: counted, foods: foods);
}

// ─── Another amount of a food ────────────────────────────────────────

/// [meal], saved from Edit meal where foods were given another amount and no
/// number of them was typed: [portions] has each by its place, with what it
/// `was` and how many times that it is now (`by`). The answers in use move
/// along, so that the meal is the one it would be had the amounts come
/// first: every answer still stands, and the next one is worked out from the
/// new amounts. 1: a food that only got its share of protein, carbs and fat
/// that stood in the meal's totals alone, which an answer covers as before.
///
/// A food that is newer than an answer has no part in it, before and after.
Map<String, dynamic> withPortions(Map<String, dynamic> meal,
    Map<int, ({Map<String, dynamic> was, double by})> portions,
    {required DateTime now}) {
  if (meal['leftover'] is! Map && meal[kMealCheckKey] is! Map) return meal;
  var out = meal;
  for (final MapEntry(key: at, value: (:was, :by)) in portions.entries) {
    final next = _withPortion(out, at, was, by, now);
    if (next != null && (_reads(next, now) || !_reads(out, now))) out = next;
  }
  return out;
}

/// [withPortions] for the food at [at]; null when no answer is about it.
Map<String, dynamic>? _withPortion(Map<String, dynamic> meal, int at,
    Map<String, dynamic> was, double by, DateTime now) {
  final foods = [for (final food in safeFoodItems(meal)) _copy(food)];
  final food = foods[at];
  // One mark, on the food here and on the whole one behind it.
  final mark = food['user'] is Map ? _copy(food['user'] as Map) : null;
  if (mark != null) food['user'] = mark;

  // From the food on the meal to the whole one, and from there to the one
  // the AI counted.
  final cut = meal['leftover'];
  final isCut = cut is Map && cut[kEatenShareKey] != 1;
  final share = isCut ? shareAtPortion(cut, was, food, by) : null;
  if (isCut && share == null) return null;
  final original = share?.block['original'] as Map?;
  final check = (original ?? meal)[kMealCheckKey];
  final amounts = check is Map
      ? _amountsAtPortion(check, share?.was ?? was, share?.now ?? food, by, now)
      : null;
  if (share == null && amounts == null) return null;

  // The mark is for all of the food: on the meal it counts again once the
  // share is taken back. With no other amount, the user said nothing new.
  if (share != null && by != 1 && mark?['set'] == true) {
    mark!['n'] = [for (final k in kFoodNumberKeys) share.now[k]];
  }
  return {
    ...meal,
    'food_items': foods,
    if (share == null)
      kMealCheckKey: amounts
    else
      'leftover': {
        ...share.block,
        if (amounts != null)
          'original': {..._copy(original!), kMealCheckKey: amounts},
      },
  };
}

/// [block], the oil and the sugar in use, once a food had another amount: it
/// was [was] and is [food], [by] times that. Null for a food that is newer
/// than the block.
Map<String, dynamic>? _amountsAtPortion(Map block, Map<String, dynamic> was,
    Map<String, dynamic> food, double by, DateTime now) {
  final base = block['base'], applied = block['applied'];
  if (base is! Map || applied is! Map) return null;
  final starts = base['rows'], rows = applied['rows'];
  final names = applied['names'];
  if (starts is! List ||
      rows is! List ||
      names is! List ||
      starts.length != rows.length ||
      names.length != rows.length) {
    return null;
  }
  final j = writtenFoods({
    'food_items': [was],
  },
          rows: rows,
          names: names,
          totals: const [],
          newer: (food, j) => starts[j] is Map && !_aiNumbers(food, now))
      .places
      .single;
  if (j == null) return null;

  // The food as the AI counted it; null for one that no answer moved.
  Map<String, dynamic>? start;
  final before = starts[j];
  if (before is Map) {
    double grams(_Added added, String key) => _movedIn(before, rows[j], added)
        ? (safeNumberOr(amountAtPortion(before[added.key], by), null) ?? 0) *
            ((safeNumberOr(block[key], null) ?? 1) - 1)
        : 0;
    final moved = (oil: grams(_oil, 'oil'), sugar: grams(_sugar, 'sugar'));
    final change = [_kcalOf(moved), 0.0, 0.0, 0.0]
      ..[_oil.macro] = moved.oil
      ..[_sugar.macro] = moved.sugar;
    start = foodAtPortion(before, food, by,
        answer: (k, v) => math.max(0, v + change[k]),
        undo: (k, v) => v - change[k]);
  }
  return {
    ..._copy(block),
    'base': {
      ..._copy(base),
      'rows': [...starts]..[j] = start == null ? null : _pick(start, _foodKeys),
    },
    'applied': {
      ..._copy(applied),
      'rows': [...rows]..[j] = _stamp(food, kFoodNumberKeys),
      'names': [...names]..[j] = food['name'],
    },
  };
}

/// Whether the answers of [meal] can be taken back.
bool _reads(Map<String, dynamic> meal, DateTime now) {
  final part = wholeMealOf(meal);
  if (part == null) return false;
  final whole = _uncut(meal, part.meal);
  return whole[kMealCheckKey] == null || _fromBlock(whole, now) != null;
}

// ─── Small things ────────────────────────────────────────────────────

Map<String, dynamic> _copy(Map m) => {
      for (final e in m.entries) '${e.key}': e.value,
    };

/// [raw], the food list as stored, with each food replaced by what
/// [change] makes of it, or kept where that is null. Entries that are no
/// foods stay where they are; the place counts foods only, as
/// [safeFoodItems] does.
Object? _mapFoods(Object? raw, Map<String, dynamic>? Function(int, Map) change) {
  if (raw is! List) return raw;
  var i = 0;
  return [for (final e in raw) e is Map ? change(i++, e) ?? e : e];
}

/// The [keys] [m] has, as stored.
Map<String, dynamic> _pick(Map m, List<String> keys) => {
      for (final k in keys)
        if (m.containsKey(k)) k: m[k],
    };

/// [m] with [keys] exactly as [from] has them: also gone where it has none.
Map<String, dynamic> _putBack(Map m, List<String> keys, Map from) => {
      for (final e in m.entries)
        if (!keys.contains(e.key)) '${e.key}': e.value,
      ..._pick(from, keys),
    };

/// The numbers under [keys] as Edit meal reads them, so its Save of an
/// unchanged meal changes none of them.
List<double> _stamp(Map m, List<String> keys) =>
    [for (final k in keys) rowNumber(m[k]) ?? 0];

/// Whether two maps have the same numbers under [keys], but for rounding.
bool _near(Map a, Map b, List<String> keys, [num within = 1]) {
  final x = _stamp(a, keys), y = _stamp(b, keys);
  return x.indexed.every((e) => (e.$2 - y[e.$1]).abs() <= within);
}
