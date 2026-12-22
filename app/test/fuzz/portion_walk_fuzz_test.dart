// Fuzz: a food's calories stay with its amount, whatever is tapped (Edit
// meal's Portion field, Use my numbers and its undo, Log again, Quick
// check).
//
// The AI of these walks counts every food right for its amount and guesses
// the amount wrong; some foods it names by the piece, or with no amount.
// Over weeks of lunches, amounts are typed, offers used and undone, meals
// logged again and Quick check answered, in any order. After every step the
// meal, with its answers taken back, holds each food at that food's own
// calories per gram, times the amount in its name. So does every food the app
// has learned, with an answer the user gave about it; an amount given to a
// food always teaches; and the oil and the sugar are asked about as long as
// the numbers are the AI's.
import 'dart:convert';
import 'dart:math';

import 'package:calorie_tracker/core/coerce.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart';
import 'package:calorie_tracker/core/name_portion.dart';
import 'package:calorie_tracker/core/usual_foods_logic.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/edit_meal_form.dart';
import 'fuzz_support.dart';

/// What a food is in truth: a gram's kcal, protein, carbs and fat, and how
/// much of it is added oil and added sugar.
typedef _Food = ({
  String name,
  (String, String) bracket,
  List<double> n,
  double oil,
  double sugar,
});

const _grams = (' (~', ' g)'), _milliliters = (' (~', ' ml)');

/// How the user had a food made: the share of its oil and of its sugar.
typedef _Made = (double, double);

/// The last three have so little oil or sugar that Quick check counts it at
/// one amount and not at another (under 2 g of oil, under 3 g of sugar).
const List<_Food> _foods = [
  (
    name: 'Fried rice',
    bracket: _grams,
    n: [1.8, .05, .22, .08],
    oil: .05,
    sugar: 0,
  ),
  (
    name: 'Milk tea',
    bracket: _milliliters,
    n: [.75, .01, .13, .02],
    oil: 0,
    sugar: .08,
  ),
  (
    name: 'Grilled chicken breast',
    bracket: _grams,
    n: [1.6, .3, 0, .04],
    oil: .01,
    sugar: 0,
  ),
  (
    name: 'Toast',
    bracket: _grams,
    n: [2.6, .09, .49, .03],
    oil: .004,
    sugar: .015,
  ),
  (
    name: '番茄炒蛋',
    bracket: ('（约', '克）'),
    n: [1.1, .06, .05, .07],
    oil: .04,
    sugar: .02,
  ),
];

enum _Do { photo, amount, use, undo, eaten, oil, sugar, again }

/// One step: what is done, and three numbers that pick to what and how.
typedef _Step = ({_Do what, int a, int b, int c});

/// What the walks came by, so that they do not pass for want of steps.
class _Seen {
  int amounts = 0, amountsUnderAnswers = 0;
  int uses = 0, usesUnweighed = 0, undos = 0, answers = 0, agains = 0;
  int learned = 0, learnedWithAnswers = 0;
}

class _Walk {
  _Walk(this.seen);

  final _Seen seen;
  final List<Meal> log = [];
  final Map<int, UsualUndo> _undo = {};
  DateTime now = DateTime(2026, 3, 1, 12, 40);

  /// The answers given about each food so far.
  final Map<String, Set<_Made>> _made = {
    for (final food in _foods) food.name: {(1, 1)},
  };

  /// The meals that say for how much some numbers are that were used for a
  /// food with no weight in its name. They are left alone from then on: the
  /// app reads the amount there (UsualRecord.amountFrom).
  final Set<int> _amountsOf = {};

  void take(_Step s) {
    switch (s.what) {
      case _Do.photo:
        _photo(s);
      case _Do.amount:
        _amount(s);
      case _Do.use:
        _use();
      case _Do.undo:
        _takeBack();
      case _Do.eaten:
        _answer(s, share: kMealCheckShares[s.b % kMealCheckShares.length]);
      case _Do.oil:
        _answer(s, oil: kMealCheckOils[s.b % kMealCheckOils.length]);
      case _Do.sugar:
        _answer(s, sugar: kMealCheckSugars[s.b % kMealCheckSugars.length]);
      case _Do.again:
        _again(s);
    }
    for (final r in buildUsualIndex(log, now: now).records.values) {
      seen.learned++;
      final name = r.amountFrom?.name ?? r.name;
      expect(_read(name).$2, isNotNull, reason: 'learned for some $name');
      final made = _expectTrue(
        name,
        [r.numbers.kcal, r.numbers.p, r.numbers.c, r.numbers.f],
        'learned',
        _made[_read(name).$1.name]!,
      );
      if (made != (1.0, 1.0)) seen.learnedWithAnswers++;
    }
  }

  /// The next day, and its photo: one to three foods, each amount guessed.
  void _photo(_Step s) {
    now = DateTime(now.year, now.month, now.day + 1, 12, 40);
    final items = [
      for (var i = 0; i <= s.a % 3; i++)
        _counted(
          _foods[(s.b + i) % _foods.length],
          const [150, 180, 200, 250, 300, 350, 400][(s.c + 3 * i) % 7],
          const [null, null, null, null, ' (2 pieces)', ''][(s.c ~/ 7 + i) % 6],
        ),
    ];
    _add({
      'is_food': true,
      'meal_description': 'Lunch',
      for (final (total, key) in const [
        ('total_calories', 'estimated_calories'),
        ('total_protein_g', 'protein_g'),
        ('total_carbs_g', 'carbs_g'),
        ('total_fat_g', 'fat_g'),
      ])
        total: roundTenth(
          items.fold<num>(0, (sum, item) => sum + (item[key] as num)),
        ),
      'food_items': items,
    }, MealSource.appPhoto);
  }

  /// [grams] of [food], as the AI writes it: by weight, or as [unweighed]
  /// says.
  Map<String, dynamic> _counted(_Food food, int grams, String? unweighed) => {
    'name':
        food.name +
        (unweighed ?? '${food.bracket.$1}$grams${food.bracket.$2}'),
    'added_fat_g': roundTenth(food.oil * grams),
    'added_sugar_g': roundTenth(food.sugar * grams),
    'estimated_calories': (food.n[0] * grams).round(),
    'protein_g': roundTenth(food.n[1] * grams),
    'carbs_g': roundTenth(food.n[2] * grams),
    'fat_g': roundTenth(food.n[3] * grams),
    'brand': '',
    'qty': 1,
    'unit': '',
  };

  void _amount(_Step s) {
    final meal = _meal(s.a);
    if (meal == null) return;
    final form = EditMealForm(meal);
    final at = s.b % form.draft.items.length;
    if (_read(form.draft.items[at].name).$2 == null) return;
    form.portion(
      at,
      const ['120', '150', '240', '330', '450.5', '600'][s.c % 6],
    );
    seen.amounts++;
    if (_answered(meal)) seen.amountsUnderAnswers++;
    _write(meal, form.save(now), corrected: true);
  }

  void _use() {
    final meal = log.lastOrNull;
    if (meal == null) return;
    final index = buildUsualIndex(log, now: now);
    final offer = usualOfferFor(
      meal,
      index,
      now: now,
      lookupTakesIt: false,
      choices: UsualChoicesView.empty,
    );
    if (offer == null) return;
    final after = applyUsualOffer(meal.analysis, offer, now: now)!;
    seen.uses++;
    if (_copied(after, index)) seen.usesUnweighed++;
    _undo[meal.id] = UsualUndo(
      before: meal.analysis,
      after: after,
      indices: [for (final item in offer.items) item.index],
    );
    _write(meal, after, corrected: true);
  }

  /// Whether [analysis] has numbers of [index]'s for a food with no weight in
  /// its name; the meals that say it are left alone from now on.
  bool _copied(Map<String, dynamic> analysis, UsualIndex index) {
    var any = false;
    for (final food in safeFoodItems(analysis)) {
      final name = food['name'] as String;
      final r = index.records[usualNameKey(name)];
      if (r == null || !marksOwnNumbers(food) || _read(name).$2 != null) {
        continue;
      }
      _amountsOf.add((r.amountFrom ?? r).mealId);
      any = true;
    }
    return any;
  }

  void _takeBack() {
    final meal = _undo.isEmpty
        ? null
        : log.firstWhere((m) => m.id == _undo.keys.last);
    if (meal == null || _amountsOf.contains(meal.id)) return;
    final undo = _undo.remove(meal.id)!;
    final back = revertUsualOffer(meal.analysis, undo);
    if (back == null) {
      expect(
        jsonEncode(meal.analysis),
        isNot(jsonEncode(undo.after)),
        reason: 'nothing changed since Use',
      );
      return;
    }
    seen.undos++;
    if (jsonEncode(meal.analysis) == jsonEncode(undo.after)) {
      expect(back, undo.before, reason: 'everything is back');
    }
    _write(meal, back);
  }

  void _answer(_Step s, {double? share, double? oil, double? sugar}) {
    final meal = _meal(s.a);
    if (meal == null) return;
    final next = withMealCheck(
      meal.analysis,
      share: share,
      oil: oil,
      sugar: sugar,
      now: now,
    );
    if (next == null) return;
    seen.answers++;
    final c = readMealCheck(next, now: now);
    final has = (c.oil?.choice ?? 1.0, c.sugar?.choice ?? 1.0);
    for (final food in safeFoodItems(next)) {
      _made[_read(food['name'] as String).$1.name]!
          .addAll([has, (has.$1, 1), (1, has.$2)]);
    }
    _write(meal, next, corrected: true);
  }

  /// One of My usual foods logged again. Not one with an answer in use: its
  /// copy is what was eaten that day, with no way back.
  void _again(_Step s) {
    final index = buildUsualIndex(log, now: now);
    final list = usualMealList(
      index,
      now: now,
      choices: UsualChoicesView.empty,
    );
    final rows = [
      for (final row in [...list.around, ...list.more])
        if (!_answered(row.template)) row,
    ];
    if (rows.isEmpty) return;
    seen.agains++;
    final again = usualLogAnalysis(rows[s.a % rows.length], index, now: now);
    _copied(again, index);
    _add(again, MealSource.appRepeat);
  }

  /// One of the last three meals; null for one to be left alone.
  Meal? _meal(int at) {
    final meal = log.isEmpty ? null : log[max(0, log.length - 1 - at % 3)];
    return _amountsOf.contains(meal?.id) ? null : meal;
  }

  void _add(Map<String, dynamic> analysis, String source) {
    log.add(
      Meal(
        id: log.length + 1,
        date: isoDate(now),
        time: '12:30 PM',
        timestamp: '${isoDate(now)}T12:30:00.000',
        source: source,
        corrected: false,
        analysis: _stored(analysis),
      ),
    );
    _expectMeal(log.last);
  }

  void _write(Meal meal, Map<String, dynamic> analysis, {bool? corrected}) {
    log[meal.id - 1] = Meal(
      id: meal.id,
      date: meal.date,
      time: meal.time,
      timestamp: meal.timestamp,
      source: meal.source,
      corrected: corrected ?? meal.corrected,
      analysis: _stored(analysis),
    );
    _expectMeal(log[meal.id - 1]);
  }

  static Map<String, dynamic> _stored(Map<String, dynamic> m) =>
      jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

  bool _answered(Meal meal) {
    final c = readMealCheck(meal.analysis, now: now);
    return (c.share ?? 1) != 1 ||
        (c.oil?.choice ?? 1) != 1 ||
        (c.sugar?.choice ?? 1) != 1;
  }

  void _expectMeal(Meal meal) {
    final c = readMealCheck(meal.analysis, now: now);
    expect(c.canShare, isTrue);

    // The same answers once more: the same meal.
    final again = withMealCheck(
      meal.analysis,
      share: c.share,
      oil: c.oil?.choice,
      sugar: c.sugar?.choice,
      now: now,
    );
    if (again != null) {
      for (final (i, food) in safeFoodItems(again).indexed) {
        expect(
          food['estimated_calories'],
          closeTo(
            safeFoodItems(meal.analysis)[i]['estimated_calories'] as num,
            1,
          ),
          reason: 'answered as it is',
        );
      }
    }

    final whole =
        withMealCheck(
          meal.analysis,
          share: 1,
          oil: c.oil == null ? null : 1,
          sugar: c.sugar == null ? null : 1,
          now: now,
        ) ??
        meal.analysis;
    // An amount given to a food teaches, whatever was answered: here, and
    // once all of the meal was eaten.
    for (final food in [
      ...safeFoodItems(whole),
      if (!meal.analysis.containsKey('leftover')) ...safeFoodItems(meal.analysis),
    ]) {
      final mark = food['user'];
      if (mark is! Map || mark['by'] != kMarkByPortion) continue;
      expect(usualMarkValid(food, now), isTrue, reason: '${food['name']}');
    }
    var kcal = 0.0, oil = 0.0, sugar = 0.0;
    for (final food in safeFoodItems(whole)) {
      final name = food['name'] as String;
      final (is_, grams) = _read(name);
      _expectTrue(
        name,
        [for (final k in kFoodNumberKeys) food[k] as num],
        'as counted',
        marksOwnNumbers(food) ? _made[is_.name]! : {(1, 1)},
      );
      kcal += food['estimated_calories'] as num;
      if (marksOwnNumbers(food) || !food.containsKey(kAddedFatKey)) continue;
      if (grams != null) {
        expect(food[kAddedFatKey], closeTo(is_.oil * grams, .5), reason: name);
        expect(
          food[kAddedSugarKey],
          closeTo(is_.sugar * grams, .5),
          reason: name,
        );
      }
      // A little in one food is not counted (meal_check_logic.dart).
      final (has, sweet) = (
        food[kAddedFatKey] as num,
        food[kAddedSugarKey] as num,
      );
      if (has > 2.5) oil += has;
      if (sweet > 3.5) sugar += sweet;
    }
    // A quarter of a meal is rounded, and so is four times that.
    expect(whole['total_calories'], closeTo(kcal, 6));
    if (oil > 8.5) expect(c.oil, isNotNull, reason: 'the oil is asked about');
    if (sugar > 10.5) {
      expect(c.sugar, isNotNull, reason: 'the sugar is asked about');
    }
  }

  /// The food [name] is, and how much of it; null where that is no weight.
  (_Food, double?) _read(String name) {
    final amount = readNamePortion(name);
    return (
      _foods.firstWhere((food) => name.startsWith(food.name)),
      amount.kind == PortionKind.count ? null : amount.value,
    );
  }

  /// [n] are the food's own numbers for the amount in [name], made in one of
  /// the ways [made]: which one.
  _Made _expectTrue(String name, List<num> n, String when, Set<_Made> made) {
    final (food, grams) = _read(name);
    if (grams == null) return (1, 1);
    List<double> truth(_Made made) {
      final oil = food.oil * (made.$1 - 1), sugar = food.sugar * (made.$2 - 1);
      return [
        for (final (k, more) in [oil * 9 + sugar * 4, 0, sugar, oil].indexed)
          (food.n[k] + more) * grams,
      ];
    }

    // Every save rounds to whole kcal and to 0.1 g.
    bool near(_Made made) => truth(made).indexed.every(
      (e) => (n[e.$1] - e.$2).abs() <= .03 * e.$2 + 1,
    );
    final is_ = made.where(near).firstOrNull;
    expect(is_, isNotNull, reason: '$when: $name has $n, not ${truth((1, 1))}');
    return is_!;
  }
}

void main() {
  test('calories per gram never drift', () {
    final seen = _Seen();
    forAll<List<_Step>>(
      seed: 4100,
      cases: 300,
      gen: (r) => [
        for (var i = 0; i < 60; i++)
          (
            what: r.pick(const [
              _Do.photo, _Do.photo, _Do.photo, _Do.amount, _Do.amount, //
              _Do.amount, _Do.use, _Do.use, _Do.use, _Do.undo, _Do.eaten,
              _Do.oil, _Do.sugar, _Do.again,
            ]),
            a: r.nextInt(12),
            b: r.nextInt(60),
            c: r.nextInt(42),
          ),
      ],
      shrink: shrinkList,
      show: (steps) => steps.join('\n'),
      check: (steps) => steps.forEach(_Walk(seen).take),
    );
    expect(seen.amounts, greaterThan(2000));
    expect(seen.amountsUnderAnswers, greaterThan(300));
    expect(seen.uses, greaterThan(200));
    expect(seen.usesUnweighed, greaterThan(50));
    expect(seen.undos, greaterThan(80));
    expect(seen.answers, greaterThan(1000));
    expect(seen.agains, greaterThan(300));
    expect(seen.learned, greaterThan(10000));
    expect(seen.learnedWithAnswers, greaterThan(1000));
  });
}
