/// Leftover deduction — the PURE half (user feature 2026-08-04).
///
/// The model only estimates FRACTIONS (what share of each item remains);
/// every number that lands in the database is computed here, clamped and
/// deterministic — a hallucinated 250% leftover cannot invent calories,
/// and applying a second leftover photo re-bases on the ORIGINAL totals
/// so repeated corrections never compound.
library;

import 'dart:convert';

import 'coerce.dart';
import 'meal_correction.dart' show keepUserNotes, kUserNotesKey;
import 'shared_generated.dart';
import 'usual_foods_logic.dart'
    show
        kFoodNumberKeys,
        kMealTotalKeys,
        kUsualMinKcal,
        marksOwnNumbers,
        moveTotals,
        roundTenth,
        usualMarkValid;

/// The compact original-analysis JSON embedded in the prompt: whitelisted
/// fields only (never the raw stored blob — it is untrusted and may be
/// huge), capped to the shared wire bound.
String compactOriginalAnalysis(Map<String, dynamic> analysis) {
  final base = leftoverBase(analysis);
  final items = safeFoodItems(base);
  final compact = <String, dynamic>{
    'meal_description': '${base['meal_description'] ?? 'Meal'}',
    'total_calories': safeNumber(base['total_calories']),
    'total_protein_g': safeNumber(base['total_protein_g']),
    'total_carbs_g': safeNumber(base['total_carbs_g']),
    'total_fat_g': safeNumber(base['total_fat_g']),
    'food_items': [
      for (final it in items)
        {
          'name': '${it['name'] ?? '?'}',
          'estimated_calories': safeNumber(it['estimated_calories']),
        },
    ],
  };
  var out = jsonEncode(compact);
  if (out.length > SharedConstants.apiLeftoverMaxChars) {
    // Oversized almost always means absurd item names; drop items first,
    // then hard-truncate the description — the model still gets totals.
    compact['food_items'] = const [];
    out = jsonEncode(compact);
    if (out.length > SharedConstants.apiLeftoverMaxChars) {
      compact['meal_description'] = ('${compact['meal_description']}')
          .substring(0, 200);
      out = jsonEncode(compact);
    }
  }
  return out;
}

/// The totals a (re-)application derives from: the FIRST application
/// stashes the pre-deduction analysis under `leftover.original`; later
/// applications read it back so fractions always mean "of the original
/// meal", never "of the already-deducted remainder".
Map<String, dynamic> leftoverBase(Map<String, dynamic> analysis) {
  final leftover = analysis['leftover'];
  if (leftover is Map && leftover['original'] is Map) {
    // The user's own share holds food by food ([wholeMealOf]): an edit
    // since is in the whole meal too.
    if (leftover.containsKey(kEatenShareKey)) {
      return wholeMealOf(analysis)?.meal ?? analysis;
    }
    // STALENESS GUARD: the snapshot only speaks for the meal while its
    // numbers are still the ones that application stored. A manual edit
    // afterwards (meal editor, chat correction) is the user's newer truth
    // — re-basing on the old snapshot would silently discard it
    // (pressure-test find). No stamp (a pre-guard row) or numbers that no
    // longer match: the CURRENT analysis, as for any edit.
    if (!_asApplied(analysis, leftover)) return analysis;
    return _withLabelsOf(
        (leftover['original'] as Map).cast<String, dynamic>(), analysis);
  }
  return analysis;
}

/// The four numbers of a row, in the order the `applied_rows` stamp keeps
/// them.
const List<String> _rowNumberKeys = [
  'estimated_calories',
  'protein_g',
  'carbs_g',
  'fat_g',
];

/// A row's four numbers as the meal editor reads them, missing or
/// unreadable as 0 (the editor's Save writes 0 for a blank field).
List<double> _rowStamp(Map<String, dynamic> row) =>
    [for (final k in _rowNumberKeys) rowNumber(row[k]) ?? 0];

/// Whether [analysis] still holds the numbers the application that wrote
/// [leftover] stored: its total (`applied_total`), and, for a block that
/// stamped them, every row's four numbers (`applied_rows`) and the meal's
/// macros (`applied_macros`). Only the total was compared before h1212
/// r2leftovers-5, so an Edit meal Save that kept it (calories moved
/// between rows, a macro fixed) was undone by the next leftover photo. A
/// block without the row stamp (written before) or with one that cannot be
/// read keeps that total-only rule. Labels are not numbers: a rename is
/// carried over instead ([_withLabelsOf]).
bool _asApplied(Map<String, dynamic> analysis, Map leftover) {
  final stamped = leftover['applied_total'];
  if (stamped == null ||
      safeNumber(stamped) != safeNumber(analysis['total_calories'])) {
    return false;
  }
  final rows = leftover['applied_rows'];
  final macros = leftover['applied_macros'];
  if (rows is! List ||
      macros is! Map ||
      rows.any((r) => r is! List || r.length != _rowNumberKeys.length)) {
    return true;
  }
  bool same(Object? a, Object? b) =>
      ((rowNumber(a) ?? 0) - (rowNumber(b) ?? 0)).abs() <= 1e-6;
  final now = safeFoodItems(analysis);
  if (now.length != rows.length) return false;
  for (var i = 0; i < rows.length; i++) {
    final stamp = rows[i] as List;
    for (var k = 0; k < _rowNumberKeys.length; k++) {
      if (!same(now[i][_rowNumberKeys[k]], stamp[k])) return false;
    }
  }
  for (final key in _totalToItemMacro.keys) {
    if (!same(analysis[key], macros[key])) return false;
  }
  return true;
}

/// [original] with the labels the user may have changed since the cut:
/// the meal's description, and each row's name and usual-foods mark
/// (`user`, with the AI's name a rename keeps), row by row. Called only
/// while the rows' numbers are the ones the cut stored ([_asApplied]), so
/// they are the same rows in the same order (Edit meal appends or removes
/// rows, never reorders them). The prompt, the next cut and its snapshot
/// then name the food as the user does, with the original's numbers.
Map<String, dynamic> _withLabelsOf(
    Map<String, dynamic> original, Map<String, dynamic> current) {
  final out = Map<String, dynamic>.from(original);
  if (current.containsKey('meal_description')) {
    out['meal_description'] = current['meal_description'];
  }
  final then = safeFoodItems(original), now = safeFoodItems(current);
  if (then.isNotEmpty && then.length == now.length) {
    out['food_items'] = [
      for (var i = 0; i < then.length; i++)
        {
          for (final e in then[i].entries)
            if (e.key != 'user') e.key: e.value,
          if (now[i].containsKey('name')) 'name': now[i]['name'],
          if (now[i].containsKey('user')) 'user': now[i]['user'],
        },
    ];
  }
  return out;
}

double _clamp01(num v) => v.toDouble().clamp(0.0, 1.0);

const List<String> _itemMacroKeys = ['protein_g', 'carbs_g', 'fat_g'];
const Map<String, String> _totalToItemMacro = {
  'total_protein_g': 'protein_g',
  'total_carbs_g': 'carbs_g',
  'total_fat_g': 'fat_g',
};

/// Key in the `leftover` block: this application scaled the rows'
/// protein / carbs / fat with their calories. Absent on a block 1.5.0
/// wrote, whose rows kept the whole plate's macros.
const String kLeftoverItemMacrosScaled = 'item_macros_scaled';

/// A row number as the meal editor reads it: a finite number, or a
/// numeric string (model output is stored raw); null otherwise.
double? rowNumber(dynamic v) {
  var n = safeNumberOr(v, null);
  if (n == null && v is String) n = safeNumberOr(num.tryParse(v.trim()), null);
  return n?.toDouble();
}

/// [exact] as whole numbers that add up to [total] (by default the sum of
/// [exact], rounded; a caller's total is within a half of that sum): each
/// rounded down, then one more to those with the largest remainders, the
/// earlier one first when equal, as Edit meal's linked numbers share a
/// typed total (ui/meal_link_logic.dart). Binary noise is read a hair
/// wide: 16.999999999999996 is 17, and remainders that agree to a
/// millionth are equal.
List<int> largestRemainder(List<double> exact, {int? total}) {
  const hair = 1e-9;
  final floors = [for (final x in exact) (x + hair).floor()];
  var extra = (total ?? exact.fold<double>(0, (a, x) => a + x).round()) -
      floors.fold<int>(0, (a, f) => a + f);
  final remainders = [
    for (var i = 0; i < exact.length; i++)
      ((exact[i] - floors[i]) * 1e6).round()
  ];
  final order = [for (var i = 0; i < exact.length; i++) i]..sort((a, b) {
      final byRemainder = remainders[b].compareTo(remainders[a]);
      return byRemainder != 0 ? byRemainder : a.compareTo(b);
    });
  final out = List<int>.of(floors);
  for (final i in order) {
    if (extra <= 0) break;
    out[i]++;
    extra--;
  }
  return out;
}

/// Whether two amounts are the same up to binary noise (rows of 3.3 g add
/// up to 9.899999999999999 g, not 9.9).
bool _sameAmount(double a, double b) => (a - b).abs() <= 1e-6;

/// The fraction of [item] the editor should show as eaten when it loads a
/// meal: `1 - leftover_left_fraction` for a row of a leftover block 1.5.0
/// wrote (its macros are the whole plate's), else null (nothing to scale).
double? legacyLeftoverMacroScale(
    Map<String, dynamic> analysis, Map<String, dynamic> item) {
  final block = analysis['leftover'];
  if (block is! Map || block[kLeftoverItemMacrosScaled] == true) return null;
  final left = safeNumberOr(item[kLeftFractionKey], null);
  if (left == null) return null;
  return 1 - _clamp01(left);
}

/// One item's surviving fraction from the model reply, by exact-then-
/// case-insensitive name match; falls back to the overall fraction.
double _leftFractionFor(
    String name, List<Map<String, dynamic>> modelItems, double overall) {
  // safeNumberOr (not safeNumber): an UNCOERCIBLE fraction must fall back
  // to the meal-level estimate — reading it as 0 silently declared the
  // item fully eaten and inflated the day (pressure-test find).
  double? pick(Map<String, dynamic> m) {
    final v = safeNumberOr(m['left_fraction'], null);
    return v == null ? null : _clamp01(v);
  }

  for (final m in modelItems) {
    if ('${m['name']}' == name) return pick(m) ?? overall;
  }
  final lower = name.toLowerCase();
  for (final m in modelItems) {
    if ('${m['name']}'.toLowerCase() == lower) return pick(m) ?? overall;
  }
  return overall;
}

class LeftoverResult {
  const LeftoverResult({
    required this.adjusted,
    required this.eatenFraction,
    required this.changeKcal,
    required this.sameMeal,
    required this.confidence,
    this.note,
  });

  final Map<String, dynamic> adjusted;

  /// Share of the ORIGINAL calories now counted as eaten, 0..1.
  final double eatenFraction;

  /// The meal as passed in less the new total: what THIS photo changes,
  /// as the user saw the meal. Positive for a cut. On a meal already cut
  /// (re-based on its original, [leftoverBase]) it can be negative, when
  /// more was eaten since and the meal goes up, or 0 (h1212 r2reports-1:
  /// "−150 kcal" was said of a meal that went from 665 up to 815). The
  /// only change the result reports: the cut measured from the original
  /// it had beside this one was read by nothing, and the next reader to
  /// show it would have said that "−150" again.
  final int changeKcal;
  final bool sameMeal;
  final double confidence;
  final String? note;
}

/// Apply a model leftover estimate to a meal's analysis. Returns null when
/// the reply carries no usable fraction (the flow shows an error rather
/// than guessing). Never throws on hostile shapes.
LeftoverResult? applyLeftover(
    Map<String, dynamic> current, Map<String, dynamic> modelOut,
    {required String leftoverPhotoMd5, required String appliedAtIso}) {
  final base = leftoverBase(current);
  final baseTotal = safeNumber(base['total_calories']).toDouble();

  final rawOverall = modelOut['leftover_fraction'];
  // The reply schema uses 'items' (not the analysis's 'food_items').
  final rawItems = modelOut['items'];
  final modelItems = rawItems is List
      ? rawItems
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList()
      : const <Map<String, dynamic>>[];
  double? overall = rawOverall is num && !(rawOverall is double && !rawOverall.isFinite)
      ? _clamp01(rawOverall)
      : null;
  // USABILITY gate: at least one coercible fraction must exist somewhere.
  // Items whose fractions are all junk ('1.0'-as-string, bools) used to
  // slip past the emptiness check and return a 'successful' zero
  // deduction — a guess dressed as an answer (pressure-test find).
  final anyItemFraction = modelItems
      .any((m) => safeNumberOr(m['left_fraction'], null) != null);
  if (overall == null && !anyItemFraction) return null;

  final baseItems = safeFoodItems(base);
  // Per-item eaten calories; items unknown to the model fall back to the
  // overall fraction (or, with no overall, are treated as eaten — the
  // model was told invisible items count as eaten).
  final fallback = overall ?? 0.0;
  final adjustedItems = <Map<String, dynamic>>[];
  double eatenSum = 0, baseSum = 0;
  // Per macro: the rows' sum before and after, and whether every row
  // carries that macro (only then do the rows speak for the meal's total).
  final macroBase = {for (final k in _itemMacroKeys) k: 0.0};
  final macroEaten = {for (final k in _itemMacroKeys) k: 0.0};
  final macroOnEveryRow = {for (final k in _itemMacroKeys) k: true};
  // Each row's exact eaten calories, and per macro the exact eaten grams
  // of the rows that carry it (by row index): written after the loop, so
  // the rows add up to the meal's new total (h1213 r4math-3).
  final eatenKcal = <double>[];
  final eatenGrams = {for (final k in _itemMacroKeys) k: <int, double>{}};
  // Whether no row is below 0 (model output is stored raw): only then do
  // the rows' sums stay within the meal as it was.
  var rowsNonNegative = true;
  final macroNonNegative = {for (final k in _itemMacroKeys) k: true};
  for (final it in baseItems) {
    final name = '${it['name'] ?? '?'}';
    // Read as the row's macros below are (and as Edit meal reads it): model
    // output is stored raw, and a row quoting "500" was written back as
    // 0 kcal (h1212 r2leftovers-6). This write only; how a string TOTAL
    // reads is the open P1, safeNumber's pinned '500' -> 0 unchanged.
    final cal = rowNumber(it['estimated_calories']) ?? 0;
    final left = _leftFractionFor(name, modelItems, fallback);
    final eaten = cal * (1 - left);
    baseSum += cal;
    eatenSum += eaten;
    eatenKcal.add(eaten);
    if (cal < 0) rowsNonNegative = false;
    final row = <String, dynamic>{
      ...it,
      // The row's share of the new total, set below.
      'estimated_calories': 0,
      kLeftFractionKey: double.parse(left.toStringAsFixed(2)),
    };
    // The row's protein / carbs / fat are the eaten part too. Left whole,
    // the meal editor (whose totals are the rows' sums as soon as any row
    // number changes) put the uneaten part's macros back on the meal.
    // Only a macro the row has is scaled; a row never gains one.
    for (final k in _itemMacroKeys) {
      final v = rowNumber(it[k]);
      if (v == null) {
        macroOnEveryRow[k] = false;
        continue;
      }
      final scaled = v * (1 - left);
      macroBase[k] = macroBase[k]! + v;
      macroEaten[k] = macroEaten[k]! + scaled;
      if (v < 0) macroNonNegative[k] = false;
      eatenGrams[k]![adjustedItems.length] = scaled;
    }
    // The oil and the sugar inside those numbers are the eaten part too:
    // Quick check moves a row by them (core/meal_check_logic.dart).
    for (final k in const [kAddedFatKey, kAddedSugarKey]) {
      final grams = safeNumberOr(it[k], null);
      if (grams == null) continue;
      row[k] = double.parse((grams * (1 - left)).toStringAsFixed(1));
    }
    adjustedItems.add(row);
  }

  // Meal-level eaten fraction: from item math when items carry calories,
  // else from the overall fraction directly.
  final double eatenFraction;
  if (baseSum > 0) {
    eatenFraction = (eatenSum / baseSum).clamp(0.0, 1.0);
  } else if (overall != null) {
    eatenFraction = (1 - overall).clamp(0.0, 1.0);
  } else {
    return null;
  }

  final newTotal = (baseTotal * eatenFraction).round();
  // A meal macro scales by that macro's own eaten share when every row
  // carries it (rice left, chicken eaten: the carbs follow the rice), so
  // the total agrees with the scaled rows; else by the calories' share.
  num scaledMacro(String key) {
    final itemKey = _totalToItemMacro[key]!;
    final rowsBase = macroBase[itemKey]!;
    final share = baseItems.isNotEmpty &&
            macroOnEveryRow[itemKey]! &&
            rowsBase > 0
        ? (macroEaten[itemKey]! / rowsBase).clamp(0.0, 1.0)
        : eatenFraction;
    final v = safeNumber(base[key]).toDouble() * share;
    return double.parse(v.toStringAsFixed(1));
  }

  final macros = {
    for (final key in _totalToItemMacro.keys) key: scaledMacro(key),
  };

  // The rows share by largest remainder, kcal whole and grams to 0.1 g, as
  // Edit meal's linked numbers share a typed total (spec: Linked numbers
  // in Edit meal). A meal whose total was its rows' sum keeps it so: its
  // rows share the new total exactly. Each row rounded on its own made
  // 33/33/34 kcal with half left 17/17/17 under a 50 kcal total, and the
  // first row edit in Edit meal then moved the meal by the hidden
  // difference (h1213 r4math-3). Rows under a total stored apart from
  // them share their own rounded sum.
  final kcalShares = largestRemainder(eatenKcal,
      total: baseItems.isNotEmpty &&
              rowsNonNegative &&
              _sameAmount(baseTotal, baseSum)
          ? newTotal
          : null);
  for (var i = 0; i < adjustedItems.length; i++) {
    adjustedItems[i]['estimated_calories'] = kcalShares[i];
  }
  for (final MapEntry(key: totalKey, value: itemKey)
      in _totalToItemMacro.entries) {
    final rows = eatenGrams[itemKey]!;
    final madeTotal = baseItems.isNotEmpty &&
        macroOnEveryRow[itemKey]! &&
        macroNonNegative[itemKey]! &&
        _sameAmount(safeNumber(base[totalKey]).toDouble(), macroBase[itemKey]!);
    final tenths = largestRemainder([for (final g in rows.values) g * 10],
        total: madeTotal ? (macros[totalKey]! * 10).round() : null);
    var j = 0;
    for (final i in rows.keys) {
      adjustedItems[i][itemKey] = tenths[j++] / 10;
    }
  }
  final adjusted = <String, dynamic>{
    ...current,
    'total_calories': newTotal,
    ...macros,
    if (adjustedItems.isNotEmpty) 'food_items': adjustedItems,
    'leftover': {
      'applied_at': appliedAtIso,
      // What THIS application stored; leftoverBase compares against it to
      // notice a later manual edit: the total, every row's four numbers
      // and the meal's macros (h1212 r2leftovers-5).
      'applied_total': newTotal,
      'applied_rows': [for (final row in adjustedItems) _rowStamp(row)],
      'applied_macros': Map<String, dynamic>.from(macros),
      'leftover_photo_md5': leftoverPhotoMd5,
      ..._earlierPhotos(current, leftoverPhotoMd5),
      'eaten_fraction': double.parse(eatenFraction.toStringAsFixed(2)),
      // The rows' protein / carbs / fat are the eaten part. Meals written
      // before this (1.5.0) kept them whole; the editor scales those rows
      // by their leftover_left_fraction when it loads them.
      kLeftoverItemMacrosScaled: true,
      'note': modelOut['note'] is String ? modelOut['note'] : null,
      // The pre-deduction snapshot future applications re-base on. Taken
      // from the CURRENT base (not `current`) so a re-application keeps
      // the true original, and stripped of any nested leftover block. And
      // of the meal's notes (core/meal_correction.dart): they stay on the
      // meal itself (`...current`), and nothing reads them here, so a copy
      // would only outlive the user removing them in Edit meal — in the
      // row, its exports and its backups.
      'original': {
        for (final e in base.entries)
          if (e.key != 'leftover' && e.key != kUserNotesKey) e.key: e.value,
      },
    },
  };

  final conf = modelOut['confidence'];
  return LeftoverResult(
    adjusted: adjusted,
    eatenFraction: eatenFraction,
    changeKcal: safeNumber(current['total_calories']).round() - newTotal,
    sameMeal: isFoodTruthyBool(modelOut['same_meal']),
    confidence:
        conf is num && conf.toDouble().isFinite ? _clamp01(conf) : 0.5,
    note: modelOut['note'] is String ? modelOut['note'] as String : null,
  );
}

// ─── The foods a block wrote ─────────────────────────────────────────
// Two of the app's own blocks change the foods of a meal and keep the way
// back: the user's share, below, and the oil and the sugar (core/
// meal_check_logic.dart). The meal can be edited after either, so what a
// block says holds food by food: one that still is as the block wrote it
// can go back, a newer one stays as it is.

/// The foods of [meal] beside the [rows] a block wrote: each row a food's
/// four numbers, under the name it has in [names]. `places` says for each
/// food which row it is: the one with its numbers and its name, or with its
/// numbers alone, since a food can be renamed. It is null for a food that is
/// newer than the block: added since, its numbers changed, or, where
/// [newer] says so, set again to the very numbers of the row. `untouched`:
/// no food is newer, and the meal's four [totals] are the ones written.
({List<int?> places, bool untouched}) writtenFoods(Map<String, dynamic> meal,
    {required List rows,
    required List names,
    required List totals,
    required bool Function(Map<String, dynamic> food, int row) newer}) {
  bool same(Object? stamp, List<double> now) =>
      stamp is List &&
      stamp.length == now.length &&
      now.indexed.every(
          (e) => ((rowNumber(stamp[e.$1]) ?? 0) - e.$2).abs() <= 1e-6);
  String text(Object? v) => v is String ? v.trim() : '';

  final foods = safeFoodItems(meal);
  final places = List<int?>.filled(foods.length, null);
  final free = {for (var j = 0; j < rows.length; j++) j};
  for (final byName in const [true, false]) {
    for (final (i, food) in foods.indexed) {
      final numbers = _rowStamp(food);
      if (places[i] != null) continue;
      // Nothing but its name tells a food of no calories from another.
      if (!byName && numbers.every((n) => n == 0)) continue;
      final user = food['user'];
      final called = {
        text(food['name']),
        if (user is Map) text(user['ai_name']),
      };
      for (final j in free) {
        if (!same(rows[j], numbers) ||
            (byName && !called.contains(text(names[j]))) ||
            newer(food, j)) {
          continue;
        }
        places[i] = j;
        free.remove(j);
        break;
      }
    }
  }
  return (
    places: places,
    untouched: !places.contains(null) &&
        same(totals, [for (final k in kMealTotalKeys) rowNumber(meal[k]) ?? 0]),
  );
}

/// [moveTotals], and a total that does not move stays as it is stored.
void shiftTotals(
    Map<String, dynamic> out, Map<String, dynamic> from, List<num> delta) {
  moveTotals(out, from, delta);
  for (final (k, key) in kMealTotalKeys.indexed) {
    if (delta[k] == 0 && from.containsKey(key)) out[key] = from[key];
  }
}

// ─── "I ate half" (Quick check, core/meal_check_logic.dart) ──────────
// The user says the share; no photo and no model are asked. The numbers are
// the ones a leftovers photo that shows the rest would give ([applyLeftover]),
// always worked out from the whole meal, which the block keeps. Usual foods
// never learns from such a meal and Log again never copies it.
//
// A food that is edited or added while a share is in use says what was
// eaten of it, so no share is taken of it from then on: it is "eaten whole",
// 0 left ([kLeftFractionKey]), also once the rest of the meal is whole again.

/// Key in the `leftover` block: the share of the meal the user said they
/// ate. A block without it is a leftovers photo's.
const String kEatenShareKey = 'user_share';

/// [meal] with [share] of it (0 to 1) eaten, worked out from the whole meal
/// ([wholeMealOf]) and never from the share before. All of it (1) is a whole
/// [meal] itself. [photoMd5]: the leftovers photo that has its place on the
/// meal ([applyFoundLeftover]) and keeps it, also when all of it was eaten.
Map<String, dynamic> withEatenShare(Map<String, dynamic> meal, double share,
    {required String atIso, String photoMd5 = ''}) {
  if (share >= 1 && photoMd5.isEmpty) return meal;
  final whole = leftoverBase(meal);
  final part = {...meal, ..._shareOf(whole, share)};
  return {
    ...part,
    'leftover': {
      'applied_at': atIso,
      'applied_total': rowNumber(part['total_calories']) ?? 0,
      'applied_rows': [for (final food in safeFoodItems(part)) _rowStamp(food)],
      'applied_macros': {
        for (final k in _totalToItemMacro.keys) k: rowNumber(part[k]) ?? 0,
      },
      'leftover_photo_md5': photoMd5,
      ..._earlierPhotos(meal, photoMd5),
      'eaten_fraction': share,
      kEatenShareKey: share,
      kLeftoverItemMacrosScaled: true,
      'note': null,
      'original': {
        for (final e in whole.entries)
          if (e.key != 'leftover' && e.key != kUserNotesKey) e.key: e.value,
      },
    },
  };
}

/// The totals and the foods of [share] of [whole].
Map<String, dynamic> _shareOf(Map<String, dynamic> whole, double share) {
  final foods = safeFoodItems(whole);
  final apart = _eatenWhole(foods);
  final own = <num>[0, 0, 0, 0];
  for (final i in apart) {
    for (final (k, n) in _rowStamp(foods[i]).indexed) {
      own[k] += n;
    }
  }
  var rest = whole;
  if (apart.isNotEmpty) {
    rest = {
      ...whole,
      'food_items': [
        for (final (i, food) in foods.indexed)
          if (!apart.contains(i)) food,
      ],
    };
    shiftTotals(rest, whole, [for (final n in own) -n]);
  }
  final cut = share >= 1
      ? rest
      : applyLeftover(rest, {'leftover_fraction': 1 - share},
                  leftoverPhotoMd5: '', appliedAtIso: '')
              ?.adjusted ??
          rest;
  final out = {
    for (final k in const [...kMealTotalKeys, 'food_items'])
      if (cut.containsKey(k)) k: cut[k],
  };
  if (apart.isNotEmpty) {
    shiftTotals(out, cut, own);
    final parts = safeFoodItems(cut);
    var next = 0;
    out['food_items'] = [
      for (final (i, food) in foods.indexed)
        apart.contains(i) ? food : parts[next++],
    ];
  }
  return out;
}

/// The places of the [foods] that are eaten whole, whatever share is said of
/// the rest. None when that would leave nothing to take a share of.
Set<int> _eatenWhole(List<Map<String, dynamic>> foods) {
  final apart = {
    for (final (i, food) in foods.indexed)
      if (safeNumberOr(food[kLeftFractionKey], null) == 0) i,
  };
  return foods.indexed.every((e) => apart.contains(e.$1) || _isEmpty(e.$2))
      ? const {}
      : apart;
}

/// A food without a number.
bool _isEmpty(Map<String, dynamic> food) =>
    _rowStamp(food).every((n) => n == 0);

/// The whole meal behind the share the user gave ([withEatenShare]), and
/// that share: each food the share was taken of as it was, and every newer
/// one as it is, eaten whole. A meal without a block is whole itself, 1.
/// Null where no share can be said: a leftovers photo cut the meal, or
/// nothing is left of what the user's share was taken of. The block comes
/// back from an import as well, so one that does not add up is such a case.
({Map<String, dynamic> meal, double share})? wholeMealOf(
    Map<String, dynamic> analysis) {
  final block = analysis['leftover'];
  if (block is! Map) return (meal: analysis, share: 1);
  final share = safeNumberOr(block[kEatenShareKey], null)?.toDouble();
  if (share == null || share <= 0 || share > 1) return null;
  // All of it, said of a meal a leftovers photo has its place on.
  if (share == 1) return (meal: {...analysis}..remove('leftover'), share: 1);
  final original = block['original'], rows = block['applied_rows'];
  final macros = block['applied_macros'];
  if (original is! Map || rows is! List || macros is! Map) return null;
  final before = safeFoodItems(original);
  if (before.length != rows.length) return null;
  final apart = _eatenWhole(before);
  final cut = {
    for (final (j, food) in before.indexed)
      if (!apart.contains(j) && !_isEmpty(food)) j,
  };
  final (:places, :untouched) = writtenFoods(analysis,
      rows: rows,
      names: [for (final food in before) food['name']],
      totals: [
        block['applied_total'],
        for (final k in _totalToItemMacro.keys) macros[k],
      ],
      newer: (food, j) => cut.contains(j) && usualMarkValid(food, null));
  if (!untouched && !places.any(cut.contains)) return null;

  final delta = <num>[0, 0, 0, 0];
  final foods = <Map<String, dynamic>>[];
  for (final (i, food) in safeFoodItems(analysis).indexed) {
    final j = places[i];
    if (j == null) {
      // The oil and the sugar were those of the numbers it had.
      foods.add({...food, kLeftFractionKey: 0}
        ..remove(kAddedFatKey)
        ..remove(kAddedSugarKey));
      continue;
    }
    final was = _rowStamp(before[j]), now = _rowStamp(food);
    for (var k = 0; k < delta.length; k++) {
      // A number that is not this share of the one it came from.
      if ((was[k] * (cut.contains(j) ? share : 1) - now[k]).abs() > 1) {
        return null;
      }
      delta[k] += was[k] - now[k];
    }
    foods.add(_calledAs(before[j], food));
  }
  final whole = {
    for (final e in original.entries)
      if (e.key != 'leftover') '${e.key}': e.value,
    if (analysis.containsKey('meal_description'))
      'meal_description': analysis['meal_description'],
    if (foods.isNotEmpty) 'food_items': foods,
  };
  if (untouched) {
    final again = _shareOf(whole, share);
    for (final k in kMealTotalKeys) {
      if (((rowNumber(again[k]) ?? 0) - (rowNumber(analysis[k]) ?? 0)).abs() >
          1) {
        return null;
      }
    }
  } else {
    for (final k in kMealTotalKeys) {
      analysis.containsKey(k) ? whole[k] = analysis[k] : whole.remove(k);
    }
    shiftTotals(whole, analysis, delta);
  }
  return (meal: whole, share: share);
}

/// [start], a food as it was before a share was taken, under the name it has
/// [now]. What each says of the user's own numbers and of its older name
/// comes along: a rename in between drops the mark of a number typed before
/// the share.
Map<String, dynamic> _calledAs(
    Map<String, dynamic> start, Map<String, dynamic> now) {
  final then = start['user'], since = now['user'];
  return {
    ...start,
    if (now.containsKey('name')) 'name': now['name'],
    if (then is Map || since is Map)
      'user': {
        if (then is Map) ...then,
        if (since is Map) ...since,
      },
  };
}

/// [block], a share of the meal, once the user gave a food of it another
/// amount: the food was [was] and is [now], [by] times that. The whole meal
/// then has [by] times the food too, so that every share is one of the new
/// amount: `was` and `now` are the food there. Null for a food the share is
/// not of ([wholeMealOf]): its numbers say what was eaten of it.
({
  Map<String, dynamic> block,
  Map<String, dynamic> was,
  Map<String, dynamic> now
})? shareAtPortion(Map block, Map<String, dynamic> was,
    Map<String, dynamic> now, double by) {
  final share = safeNumberOr(block[kEatenShareKey], null)?.toDouble();
  final original = block['original'], rows = block['applied_rows'];
  if (share == null ||
      share <= 0 ||
      share >= 1 ||
      original is! Map ||
      rows is! List) {
    return null;
  }
  final before = safeFoodItems(original);
  if (before.length != rows.length) return null;
  final apart = _eatenWhole(before);
  final j = writtenFoods({
    'food_items': [was],
  },
          rows: rows,
          names: [for (final food in before) food['name']],
          totals: const [],
          newer: (food, j) => !apart.contains(j) && usualMarkValid(food, null))
      .places
      .single;
  if (j == null) return null;
  final part = apart.contains(j) ? 1 : share;
  final left = before[j][kLeftFractionKey];
  final whole = foodAtPortion(before[j], now, by,
      answer: (_, v) => v * part, undo: (_, v) => v / part)
    ..remove(kLeftFractionKey)
    ..addAll({kLeftFractionKey: ?left});
  return (
    block: {
      for (final e in block.entries) '${e.key}': e.value,
      'applied_rows': [...rows]..[j] = _rowStamp(now),
      'original': {
        for (final e in original.entries) '${e.key}': e.value,
        'food_items': [...before]..[j] = whole,
      },
    },
    was: before[j],
    now: whole,
  );
}

/// [start], what a food was before an answer, for [by] times its amount: the
/// food the answer now makes [now] of. Its numbers are [by] times what they
/// were, or, where that would part the two, worked back from [now]'s:
/// [answer] says what the answer makes of the number at a place of
/// [kFoodNumberKeys], and [undo] the way back. Its added oil and sugar are
/// [start]'s: a food that got a new name has none of its own since.
Map<String, dynamic> foodAtPortion(
    Map start, Map<String, dynamic> now, double by,
    {required num Function(int k, num v) answer,
    required num Function(int k, num v) undo}) {
  num number(int k, String key) {
    num tidy(num v) => k == 0 ? v.round() : roundTenth(v);
    final many = tidy((rowNumber(start[key]) ?? 0) * by);
    final has = rowNumber(now[key]) ?? 0;
    return (answer(k, many) - has).abs() <= 0.5 ? many : tidy(undo(k, has));
  }

  return {
    ...now,
    for (final (k, key) in kFoodNumberKeys.indexed) key: number(k, key),
    for (final key in const [kAddedFatKey, kAddedSugarKey])
      if (start.containsKey(key)) key: amountAtPortion(start[key], by),
  };
}

/// The grams of oil or of sugar in a food ([kAddedFatKey]), for [by] times
/// its amount; what is no number stays what it is.
Object? amountAtPortion(Object? grams, double by) {
  final g = safeNumberOr(grams, null);
  return g == null ? grams : roundTenth(g * by);
}

/// The share of the meal the user said they ate ([withEatenShare]), also of
/// a meal edited since; 1 for a whole meal. Null where none can be said
/// ([wholeMealOf]).
double? eatenShareOf(Map<String, dynamic> analysis) =>
    wholeMealOf(analysis)?.share;

/// The part of a food its numbers are for, and whether a leftovers photo
/// said so or the user.
typedef EatenPart = ({double share, bool byPhoto});

/// The part of [food] that was eaten, where what was left was taken off
/// [meal]: 0.6 with 40% of it left on the plate. The food's name keeps the
/// amount that was served. Null where its numbers are the whole amount's:
/// nothing was taken off the meal, or nothing of this food.
EatenPart? eatenPartOf(Map<String, dynamic> meal, Map<String, dynamic> food) {
  final block = meal['leftover'];
  final left = safeNumberOr(food[kLeftFractionKey], null);
  if (block is! Map || left == null || left <= 0) return null;
  // All of it eaten after all, on a meal a leftovers photo has its place on.
  if (safeNumberOr(block[kEatenShareKey], null) == 1) return null;
  return (
    share: 1 - _clamp01(left),
    byPhoto: !block.containsKey(kEatenShareKey),
  );
}

/// Whether [analysis] counts less than the whole meal: a leftovers photo cut
/// it, or the user ate a part of it. A block that says all of it was eaten
/// is there only for the photo it names, and the meal is whole.
bool eatenInPart(Map analysis) {
  final block = analysis['leftover'];
  return block is Map && safeNumberOr(block[kEatenShareKey], null) != 1;
}

/// Whether that part is the user's own share ("I ate ½"), also with a
/// leftovers photo named on its block: with all of it, the meal is whole
/// again.
bool cutByEatenShare(Map analysis) =>
    eatenInPart(analysis) &&
    (analysis['leftover'] as Map).containsKey(kEatenShareKey);

/// The name of the leftovers photo on [analysis]'s block; '' for none.
String leftoverPhotoOf(Map analysis) {
  final block = analysis['leftover'];
  final md5 = block is Map ? block['leftover_photo_md5'] : null;
  return md5 is String ? md5 : '';
}

/// Whether a leftovers PHOTO cut [analysis]: its block names the photo, also
/// once the meal was edited since, and holds no share of the user's.
bool cutByLeftoversPhoto(Map analysis) =>
    leftoverPhotoOf(analysis).isNotEmpty &&
    !(analysis['leftover'] as Map).containsKey(kEatenShareKey);

/// Drops, in place, the user's share from a meal whose numbers they have all
/// typed since: it says nothing of them any more, and usual foods learns
/// from no meal that has one. The meal is whole as it stands. Not while a
/// number is left that they did not type (one too small to be learned does
/// not count), which may be a part already; nor where the block names a
/// leftovers photo.
void dropSpentShare(Map<String, dynamic> analysis) {
  final block = analysis['leftover'];
  if (block is! Map ||
      !block.containsKey(kEatenShareKey) ||
      leftoverPhotoOf(analysis).isNotEmpty ||
      wholeMealOf(analysis) != null) {
    return;
  }
  final foods = safeFoodItems(analysis);
  // Another amount of a food is still the same part of it, not a number typed.
  if (foods.any((food) =>
      (rowNumber(food['estimated_calories']) ?? 0) >= kUsualMinKcal &&
      eatenPartOf(analysis, food) != null)) {
    return;
  }
  if (!foods.every((food) =>
      (rowNumber(food['estimated_calories']) ?? 0) < kUsualMinKcal ||
      (marksOwnNumbers(food) && usualMarkValid(food, null)))) {
    return;
  }
  analysis.remove('leftover');
  if (foods.isNotEmpty) {
    analysis['food_items'] = [
      for (final food in foods) {...food}..remove(kLeftFractionKey),
    ];
  }
}

/// [applyLeftover] for a photo the app found by itself. A meal the user gave
/// their share of keeps its numbers: they said what they ate, and what is
/// left on a shared table says nothing of that. The photo gets its place on
/// the block all the same, where Photo Coverage and deleting the meal look
/// for it, and [revertedLeftover] takes only that back.
LeftoverResult? applyFoundLeftover(
    Map<String, dynamic> current, Map<String, dynamic> modelOut,
    {required String leftoverPhotoMd5, required String appliedAtIso}) {
  final cut = applyLeftover(current, modelOut,
      leftoverPhotoMd5: leftoverPhotoMd5, appliedAtIso: appliedAtIso);
  final block = current['leftover'];
  if (cut == null || block is! Map || !block.containsKey(kEatenShareKey)) {
    return cut;
  }
  return LeftoverResult(
    adjusted: {
      ...current,
      'leftover': {
        ...block,
        'applied_at': appliedAtIso,
        'leftover_photo_md5': leftoverPhotoMd5,
        ..._earlierPhotos(current, leftoverPhotoMd5),
      },
    },
    eatenFraction: _clamp01(safeNumber(block[kEatenShareKey])),
    changeKcal: 0,
    sameMeal: cut.sameMeal,
    confidence: cut.confidence,
    note: cut.note,
  );
}

/// Key in the `leftover` block: the photos that cut the meal before the one
/// the block names (`leftover_photo_md5`). Each cut is worked out from the
/// whole meal, so only the last one's numbers are kept, but what an earlier
/// photo shows is this meal's leftovers all the same.
const String kEarlierLeftoverPhotosKey = 'earlier_photo_md5s';

/// Every leftovers photo the block of a stored [analysis] names, normalized;
/// none for any other shape, since stored analyses are untrusted. Such a
/// photo is not a meal of its own and not a photo without food, and it goes
/// with its meal when that is deleted.
Set<String> allLeftoverPhotosOf(Map<String, dynamic> analysis) {
  final block = analysis['leftover'];
  if (block is! Map) return const {};
  final earlier = block[kEarlierLeftoverPhotosKey];
  return {
    for (final md5 in [
      if (earlier is List) ...earlier,
      block['leftover_photo_md5'],
    ])
      if (md5 is String && normalizeImageHash(md5).isNotEmpty)
        normalizeImageHash(md5),
  };
}

/// [kEarlierLeftoverPhotosKey] for the block that [photoMd5] gets on [meal];
/// nothing when no other photo cut it.
Map<String, dynamic> _earlierPhotos(
    Map<String, dynamic> meal, String photoMd5) {
  final photo = normalizeImageHash(photoMd5);
  final earlier = [
    for (final md5 in allLeftoverPhotosOf(meal))
      if (md5 != photo) md5,
  ];
  return {if (earlier.isNotEmpty) kEarlierLeftoverPhotosKey: earlier};
}

/// UNDO of one AUTOMATIC deduction (2026-10-09): the analysis to write
/// back when the user says the photo was not leftovers after all. [applied]
/// is what that application stored and [before] is the meal as it stood
/// just before it, so an EARLIER, correct deduction survives the undo
/// (`leftover.original` would wipe that one too).
///
/// Returns null, and nothing may be written, unless [current] still shows
/// exactly that application: the same photo md5 and applied_at stamp, and
/// the numbers it stored (its total, and its rows and macros where it
/// stamped them). That is the [leftoverBase] staleness rule — a chat or
/// editor fix made after the deduction is the user's newer truth and must
/// never be overwritten by the undo.
///
/// The meal's notes (`user_notes`, core/meal_correction.dart) are taken
/// from [current], never from [before]: an Edit meal save after the
/// deduction may have kept or removed some, and the undo is about the
/// deduction only.
///
/// A share the user gave stands: the photo changed no number of such a meal
/// ([applyFoundLeftover]), so only its place on the block is taken back,
/// whatever was edited since.
///
/// A REPEAT of this same photo (the scan cut the meal, then the user
/// picked the photo; or a pick closed with OK, then picked again) found
/// [before] already cut by the photo itself. Its cut is undone too: the
/// undo goes back to that cut's snapshot, the meal before the photo,
/// while that cut's numbers are as it stored them ([leftoverBase], whose
/// labels the user renamed since come along; a cut the user edited since
/// is their newer truth and comes back as they left it). Restoring
/// [before] as found left the meal cut by the photo the user had just
/// said is not leftovers (h1212 r2leftovers-1). One step is enough: a
/// snapshot never holds a leftover block. The limit: a cut by a
/// different photo that this photo's first cut REPLACED (both re-base on
/// the same snapshot) is no longer in the row, so the meal before any
/// leftovers comes back.
Map<String, dynamic>? revertedLeftover(Map<String, dynamic> current,
    {required Map<String, dynamic> applied,
    required Map<String, dynamic> before}) {
  final now = current['leftover'];
  final ours = applied['leftover'];
  if (now is! Map || ours is! Map) return null;
  final md5 = ours['leftover_photo_md5'];
  if (md5 is! String || md5.isEmpty || now['leftover_photo_md5'] != md5) {
    return null;
  }
  if (now['applied_at'] != ours['applied_at']) return null;
  final prior = before['leftover'];
  final repeat = prior is Map && prior['leftover_photo_md5'] == md5;
  if (now.containsKey(kEatenShareKey)) {
    return {
      ...current,
      'leftover': {
        if (prior is Map) ...prior,
        if (repeat) 'leftover_photo_md5': '',
      },
    };
  }
  if (!_asApplied(current, now)) return null;
  return keepUserNotes(
      Map<String, dynamic>.from(repeat ? leftoverBase(before) : before),
      current);
}

/// [analysis] without a copy of the meal's notes in its leftover
/// snapshot (`leftover.original`), in place; the block and the snapshot
/// are copied, never edited where the loaded meal shares them.
/// [applyLeftover] keeps no such copy; a snapshot written before it did
/// (a build of the Edit meal note before 2026-11-24, or a meal imported
/// from one) loses it when the editor's Save changes the notes, so a note
/// the user removes is gone from the whole row.
void dropLeftoverSnapshotNotes(Map<String, dynamic> analysis) {
  final block = analysis['leftover'];
  if (block is! Map) return;
  final original = block['original'];
  if (original is! Map || !original.containsKey(kUserNotesKey)) return;
  analysis['leftover'] = Map<String, dynamic>.from(block)
    ..['original'] =
        (Map<String, dynamic>.from(original)..remove(kUserNotesKey));
}

/// Python-truthiness for same_meal, defaulting TRUE when absent — a model
/// that omitted the field but returned fractions is answering the question.
bool isFoodTruthyBool(dynamic v) {
  if (v == null) return true;
  final parsed = parseBoolish(v);
  return parsed ?? true;
}

// ─── Automatic detection (2026-08-05) ────────────────────────────────
// The watcher's own analysis call carries a compact list of the day's
// meals; the model may answer {leftover_of: i, ...} instead of a new
// meal. Everything here is the DETERMINISTIC half of that contract.

/// Auto-apply only above this confidence: below it a wrong match would
/// silently shrink a real meal, while falling through merely logs a new
/// meal the manual flow can still fix.
const double kAutoLeftoverMinConfidence = 0.75;

/// The prompt carries at most this many of TODAY's most recent meals —
/// leftovers come minutes-to-hours after the original, and a shorter
/// list keeps the model's matching sharp.
const int kAutoLeftoverMaxCandidates = 5;

/// The RECENT MEALS block appended to the photo prompt. Indexes are the
/// caller's list positions — the SAME snapshot must be used to resolve
/// the reply (spec §4.2 snapshot rule). Empty list → empty string (the
/// prompt section tells the model to ignore itself in that case).
String formatRecentMealsBlock(List<Map<String, dynamic>> compacts) {
  if (compacts.isEmpty) return '';
  final lines = <String>['', 'RECENT MEALS (today, for the leftover check):'];
  for (var i = 0; i < compacts.length; i++) {
    final c = compacts[i];
    final items = c['food_items'];
    final itemBits = items is List
        ? [
            for (final it in items.whereType<Map>())
              '${it['name'] ?? '?'} (~${safeNumber(it['estimated_calories']).round()} kcal)'
          ]
        : const <String>[];
    lines.add('[$i] ${c['time'] ?? ''} — ${c['meal_description'] ?? 'Meal'} '
        '(~${safeNumber(c['total_calories']).round()} kcal)'
        '${itemBits.isEmpty ? '' : ': ${itemBits.join(', ')}'}');
  }
  return lines.join('\n');
}

/// The compact shape one candidate meal contributes to the block AND to
/// the server payload (whitelisted, like compactOriginalAnalysis).
///
/// Built from [leftoverBase], as compactOriginalAnalysis is: a reply's
/// fractions are applied to those numbers, so the model must be told
/// them. A meal already cut once rode along with its EATEN numbers (its
/// rows hold the eaten part), and fractions judged against those were
/// applied to the original plate: eating more changed nothing, and the
/// same remains photographed again cut the meal once more (h1212
/// r2leftovers-3).
Map<String, dynamic> recentMealCompact(
    {required String time, required Map<String, dynamic> analysis}) {
  final base = leftoverBase(analysis);
  return {
    'time': time,
    'meal_description': '${base['meal_description'] ?? 'Meal'}',
    'total_calories': safeNumber(base['total_calories']),
    'food_items': [
      for (final it in safeFoodItems(base))
        {
          'name': '${it['name'] ?? '?'}',
          'estimated_calories': safeNumber(it['estimated_calories']),
        },
    ],
  };
}

/// Gate an analysis reply's automatic-leftover claim: returns the VALID
/// candidate index, or null when the reply is not a confident, usable
/// leftover verdict (→ caller saves a normal meal). Never throws.
int? autoLeftoverIndex(Map<String, dynamic> analysis,
    {required int candidateCount}) {
  final raw = analysis['leftover_of'];
  // A direct provider's reply is decoded on the phone, where a literal
  // 1e999 reads as Infinity, and toInt() throws on it (and on NaN).
  if (raw is! num || raw is bool || !raw.isFinite) return null;
  final idx = raw.toInt();
  if (idx < 0 || idx >= candidateCount || idx != raw) return null;
  final conf = analysis['confidence'];
  final confidence =
      conf is num && conf.toDouble().isFinite ? conf.toDouble() : 0.0;
  if (confidence < kAutoLeftoverMinConfidence) return null;
  // Usability: applyLeftover needs a fraction or items to work with.
  final frac = analysis['leftover_fraction'];
  final items = analysis['items'];
  final hasFraction = frac is num && !(frac is double && !frac.isFinite);
  final hasItems = items is List && items.whereType<Map>().isNotEmpty;
  if (!hasFraction && !hasItems) return null;
  return idx;
}
