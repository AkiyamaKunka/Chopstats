part of 'executor.dart';

const double _lbToKg = 0.45359237; // nutrition.py _LB_TO_KG

// nutrition.py:416-427. The (?<![\w.]) lookbehind stops the number from
// starting mid-token ("1e72" cannot have its exponent read as 72 kg); the
// (?![a-z]) lookahead stops the unit matching mid-token ("kilometers" cannot
// be read as kilograms; the regex is case-insensitive so A-Z is covered too).
// The number may have a decimal comma ("72,5 kg"), so that parseWeightKg
// sees it and never reads it, and (?<!\d,) stops the digits after a comma
// being read on their own: "72,50 kg" was 50 kg (r171 C20).
final RegExp _weightUnitRe = RegExp(
  r'(?<![\w.])(?<!\d,)(\d+(?:[.,]\d+)?)\s*(kgs?|kilograms?|kilos?|lbs?|pounds?)(?![a-z])',
  caseSensitive: false,
);
// Bare number guarded by an explicit weigh(ed/s/t) keyword, read as kg.
// The (?<![a-z]) boundary keeps the 'weight' inside 'overweight'/
// 'underweight' from matching — without it "overweight, ate 200 calories"
// logged a 200 kg weigh-in (pressure-test find, 2026-08-03; nutrition.py
// carries the same guard). The number is the whole run of digits, commas
// and full stops, so parseWeightKg reads it all or nothing: "I weigh 72,5
// kg" saved the 72 of 72,5, never the model's 72.5 (r171 C20). A comma or
// full stop that ends a clause ("weighed 72, ate …") still ends it.
final RegExp _weightKeywordRe = RegExp(
  r'(?<![a-z])weigh(?:ed|s|t)?\D{0,12}?(?<![\w.])(\d+(?:[.,]\d+)*)',
  caseSensitive: false,
);

const Set<String> _handlerIntents = {
  'correction',
  'delete',
  'new_meal',
  'log_weight',
  'log_activity',
};

/// Python truthiness (spec §3.5 isFoodTruthy): false, 0, 0.0, '', [], {},
/// null → false; everything else → true. Consumers use raw truthiness on
/// is_food/reason, never `== true` (telegram_bot.py:842).
bool isTruthy(dynamic v) {
  if (v == null || v == false) return false;
  if (v is num) return v != 0;
  if (v is String) return v.isNotEmpty;
  if (v is Iterable) return v.isNotEmpty;
  if (v is Map) return v.isNotEmpty;
  return true;
}

/// Python `a or b`: [v] when truthy, else [fallback] (label/card formatting
/// uses `analysis.get(...) or 0` semantics — spec §4.5, §5.4).
dynamic _orElse(dynamic v, dynamic fallback) => isTruthy(v) ? v : fallback;

/// _coerce_meal_index (spec §4.3, telegram_bot.py:3953-3971): bool → null;
/// int → itself; float → int only when integral; string → trimmed int parse;
/// anything else null. A hallucinated index is "no match", never a crash.
int? coerceMealIndex(dynamic value) {
  if (value is bool) return null;
  if (value is int) return value;
  if (value is double) {
    if (!value.isFinite || value != value.truncateToDouble()) return null;
    return value.toInt();
  }
  if (value is String) return int.tryParse(value.trim());
  return null;
}

/// _normalize_nl_actions (spec §4.1, telegram_bot.py:4184-4237): coerce any
/// parsed model response — single object, {"intent":"multi","actions":[...]},
/// or the bare JSON ARRAY that crash-looped production on 2026-07-16 — into
/// an ordered list of action maps, [max] at most. Unusable input yields [],
/// never a throw.
List<Map> normalizeActions(dynamic result, {int max = nlMaxActions}) {
  List<dynamic> items;
  if (result is Map) {
    final actions = result['actions'];
    // Only honor "actions" when the wrapper is the designed multi shape or
    // has no recognized single intent of its own — a real single intent
    // carrying a hallucinated decomposition list must win. The `is String`
    // check is the unhashable-intent guard: a list/dict-valued intent reads
    // as "not recognized", it must not throw (spec §4.1 rule 1).
    final intent = result['intent'];
    final recognized = intent is String && _handlerIntents.contains(intent);
    final useActions = actions is List &&
        actions.isNotEmpty &&
        (intent == 'multi' || !recognized);
    items = useActions ? actions : <dynamic>[result];
  } else if (result is List) {
    items = result; // the bare-array production shape (spec §4.1 rule 2)
  } else {
    return const [];
  }

  // Rule 3: drop non-map items. Rule 4: cap at NL_MAX_ACTIONS, keep first 5.
  var usable = items.whereType<Map>().toList();
  if (usable.length > max) usable = usable.sublist(0, max);

  // Rule 5: duplicate-delete merging — there is ONE pending delete-
  // confirmation slot, so all list-typed meal_indices concatenate into the
  // FIRST delete action and the rest are dropped (telegram_bot.py:4224-4236).
  final deletes = usable.where((a) => a['intent'] == 'delete').toList();
  if (deletes.length > 1) {
    final merged = <dynamic>[];
    for (final a in deletes) {
      final indices = a['meal_indices'];
      if (indices is List) {
        merged.addAll(indices);
      } else if (indices is num && indices is! bool) {
        // Honor a bare integer, same as the single-delete path — dropping
        // it deleted FEWER meals than asked (pressure-test find,
        // 2026-08-03; telegram_bot.py fixed identically).
        merged.add(indices);
      }
    }
    deletes.first['meal_indices'] = merged;
    usable = usable
        .where((a) => a['intent'] != 'delete' || identical(a, deletes.first))
        .toList();
  }
  return usable;
}

/// parse_weight_kg (spec §4.7, nutrition.py:433-460): explicit kg/lb units
/// (lb × 0.45359237) or a bare number guarded by a weigh-keyword; rounded to
/// 1 decimal; only accepted within [30, 300] kg.
///
/// A decimal comma is never read, yet it is weighed: the number this would
/// read if its commas were full stops decides. When that one has a decimal
/// comma ("72,5 kg"), nothing is read and the weight is the model's — not
/// a later number in its place ("Weighed 72,5 this morning, weighed 73
/// yesterday" saved 73 kg; C20 review). A comma number out of range with a
/// full stop ("1,5kg of chicken") is passed over like "1.5kg".
///
/// Two different weights in one sentence (an old one, a goal, the amount
/// lost: "went from 90kg to 75kg", "目标60kg，现在68kg") read as null too,
/// and the model's weight_kg decides: the first one typed was saved as
/// today's (hunt r2nlchat-2). A keyword's number that is a unit's own
/// number ("weighed in at 159 lbs") is that one weight, read with its unit;
/// out of range ("the suitcase weighs 45 lbs"), it is no weight at all.
///
/// [bareInPounds] reads a keyword's bare number as pounds: the English UI
/// with imperial units, where 'weighed 165 this morning' was saved as
/// 165 kg (hunt r4input2-1). The bounds are checked after converting. The
/// default (kg) is nutrition.py's and the shared vectors'.
double? parseWeightKg(dynamic input, {bool bareInPounds = false}) {
  final typed = _typedWeights(input, bareInPounds);
  if (typed == null) return null;
  final weights = {...typed.kilos, ...typed.pounds.map(_round1)};
  return weights.length == 1 ? weights.single : null;
}

/// What is stored for [kg], the weight [parseWeightKg] or the model read in
/// [input]: when it was typed in pounds, those pounds exactly, as the Body
/// tab's own form stores them (rounded to 0.1 kg, 165 lb would come back as
/// 164.9); otherwise [kg] itself. The model may round a pound weight's kg
/// either way, so the pounds meant are the nearest within 0.1 kg. App only:
/// nutrition.py stores the rounded kg.
///
/// A [kg] typed in kilograms is stored as typed: pounds beside it are a
/// loose conversion of it ("72.5 kg (160 lb)") or another weight ("goal is
/// 160 lb"). Only where Body shows pounds ([bareInPounds]) are pounds that
/// round to it stored, as the same weight ("180 lbs (81.6 kg)").
double storedWeightKg(dynamic input, double kg, {bool bareInPounds = false}) {
  final typed = _typedWeights(input, bareInPounds);
  final typedInKg = typed?.kilos.contains(kg) ?? false;
  var stored = kg;
  var off = 0.1;
  for (final lb in typed?.pounds ?? const <double>[]) {
    if (typedInKg && !(bareInPounds && _round1(lb) == kg)) continue;
    final d = (lb - kg).abs();
    if (d > off) continue;
    off = d;
    stored = lb;
  }
  // 66.1 lb rounds to 30.0 kg, so it is read; stored, it stays in range.
  return stored.clamp(minWeightKg, maxWeightKg).toDouble();
}

/// The weights typed in [input] that are in range as [parseWeightKg] reads
/// them: those in kilograms, rounded as it reads them ([kilos]), and those
/// in pounds as exact kg ([pounds]). Null when a number there is the
/// model's to read.
({Set<double> kilos, List<double> pounds})? _typedWeights(
    dynamic input, bool bareInPounds) {
  if (input is! String) return null;
  // Chinese-IME normalization: fullwidth digits (７２．５) become ASCII
  // before the regexes run — Python's float() understood them natively,
  // and the phone is where a Chinese keyboard actually types now
  // (nutrition.py normalizes identically for exact parity).
  final text = input.replaceAllMapped(
      RegExp('[０-９．]'),
      (m) => m.group(0)! == '．'
          ? '.'
          : String.fromCharCode(m.group(0)!.codeUnitAt(0) - 0xff10 + 0x30));
  final kilos = <double>{};
  final pounds = <double>[];
  // Takes [value] when it is in range as read.
  bool take(double value, {required bool inPounds}) {
    final exact = inPounds ? value * _lbToKg : value;
    final kg = _round1(exact);
    if (kg < minWeightKg || kg > maxWeightKg) return false;
    if (inPounds) {
      pounds.add(exact);
    } else {
      kilos.add(kg);
    }
    return true;
  }

  // Where each unit number starts, in range or not, so a number written
  // with a unit is never read again as bare kg ('weighs 45 lbs' is not
  // 45 kg): the unit regex's number opens its match (its look-behinds take
  // no text).
  final unitNumbers = <int>{};
  for (final m in _weightUnitRe.allMatches(text)) {
    unitNumbers.add(m.start);
    final number = m.group(1)!;
    final value = double.tryParse(number.replaceFirst(',', '.'));
    if (value == null) continue;
    final unit = m.group(2)!.toLowerCase();
    final read = take(value,
        inPounds: unit.startsWith('lb') || unit.startsWith('pound'));
    if (read && number.contains(',')) return null;
  }
  for (final m in _weightKeywordRe.allMatches(text)) {
    // The keyword regex's number closes its match.
    final number = m.group(1)!;
    if (unitNumbers.contains(m.end - number.length)) continue;
    // Only a plain number parses: '72,5' and '72.5.3' are the model's.
    final value = double.tryParse(number);
    if (value == null) return null;
    take(value, inPounds: bareInPounds);
  }
  return (kilos: kilos, pounds: pounds);
}

/// Single-meal result card, meal-local portion of format_food_result
/// (spec §5.4, telegram_bot.py:2875-2919) rendered as plain text. The
/// running daily-totals block is the reports module's concern; the UI
/// appends it separately. Every label comes from [l]: the card sits under
/// the localized "added a meal" header, and the item lines, totals and
/// the item-sum warning were the English part of a Chinese reply.
String formatFoodResult(Map<String, dynamic> analysis, AppLocalizations l) {
  if (!isTruthy(analysis['is_food'])) return l.nlNoFoodDetected;
  // 'P: 25g | C: 40g | F: 10g' (zh '蛋白 25g | 碳水 40g | 脂肪 10g'); the
  // totals line puts an emoji before each.
  String macros(Object p, Object c, Object f,
          {List<String> marks = const ['', '', '']}) =>
      [
        '${marks[0]}${l.nlMacroAmount(l.macroProteinShort, '$p')}',
        '${marks[1]}${l.nlMacroAmount(l.macroCarbsShort, '$c')}',
        '${marks[2]}${l.nlMacroAmount(l.macroFatShort, '$f')}',
      ].join(' | ');
  // A blank name, the stored placeholder 'Meal' or a value that is not
  // text is no name, as in the delete and correction lines and on the
  // meal's card.
  final name = DefaultNlExecutor._namedDesc(analysis['meal_description']) ??
      l.nlUnnamedMeal;
  final lines = <String>['🍽️ $name\n'];
  for (final item in safeFoodItems(analysis)) {
    dynamic cals =
        item.containsKey('estimated_calories') ? item['estimated_calories'] : '?';
    // safe_number for numerics (JSON Infinity/NaN must never render as
    // 'Infinity kcal'; Python bools are ints there, so bool → 0); a
    // non-numeric string still displays raw (spec §3.5 display fallback).
    if (cals is bool) {
      cals = 0;
    } else if (cals is num) {
      cals = safeNumber(cals);
    }
    lines.add(l.nlResultItem('${item['name'] ?? '?'}', l.kcalAmount('$cals')));
    final itemMacros = macros(safeNumber(item['protein_g']),
        safeNumber(item['carbs_g']), safeNumber(item['fat_g']));
    lines.add('    $itemMacros');
  }
  final total = _orElse(analysis['total_calories'], '?'); // raw `or "?"`
  lines.add('\n${l.nlThisMeal(l.kcalAmount('$total'))}');
  lines.add(macros(
      _orElse(analysis['total_protein_g'], 0),
      _orElse(analysis['total_carbs_g'], 0),
      _orElse(analysis['total_fat_g'], 0),
      marks: const ['🥩 ', '🍞 ', '🧈 ']));
  final itemSum = mealCalorieMismatch(analysis);
  if (itemSum != null) {
    lines.add(l.nlItemSumMismatch(
        l.kcalAmount('$itemSum'), l.kcalAmount('$total')));
  }
  return lines.join('\n');
}

/// meals_list prompt lines in the server format (spec §1.2,
/// telegram_bot.py:4265-4281) plus the stored meal clock (spec §9): photo
/// meals are backdated and editor moves keep their timestamp, so "this
/// morning's" / "breakfast" can only be resolved from the Time field. The
/// raw stored hh:mm AM/PM goes in, never displayClock — the prompt must not
/// depend on the UI locale. Stored analyses are untrusted: safeFoodItems
/// plus stringification mean one poison row cannot break prompt building.
String buildMealsList(List<Meal> meals) {
  if (meals.isEmpty) return 'No meals logged recently.';
  final lines = <String>[];
  for (var i = 0; i < meals.length; i++) {
    final a = meals[i].analysis;
    final desc = a['meal_description'] ?? 'Unknown';
    final cal = a['total_calories'] ?? 0;
    final items =
        safeFoodItems(a).map((it) => '${it['name'] ?? '?'}').join(', ');
    lines.add(
        '[$i] Date: ${meals[i].date} | Time: ${meals[i].time} | '
        'Meal: $desc (~$cal kcal) — Items: $items');
  }
  return lines.join('\n');
}

/// The quota-pause refusal (spec §3.3/§4, telegram_bot.py:951-966 wording,
/// 4253-4261 framing) as plain text, in the UI language. The English
/// wording is the server's.
///
/// When the pause lifts reads as the add flow's and Settings' pause say it
/// ([dayTimeLabel]: 'Tomorrow 7:00 AM', or 'Tomorrow 07:00' on a 24-hour
/// phone; always 24-hour in Chinese, 明天 07:00). It was a raw local
/// 'yyyy-MM-dd HH:mm', 24-hour in English too (C18, #65). The day is named
/// because a pause can run past midnight. [now] and [use24h] are
/// dayTimeLabel's (tests).
String quotaPauseMessage(DateTime until, AppLocalizations l,
    {DateTime? now, bool? use24h}) {
  final at = now ?? DateTime.now();
  final remainingSeconds = math.max(0, until.difference(at).inSeconds);
  final String remaining;
  if (remainingSeconds < 60) {
    remaining = l.nlPauseRemaining('seconds', '', '', '$remainingSeconds');
  } else if (remainingSeconds < 3600) {
    remaining =
        l.nlPauseRemaining('minutes', '', '${remainingSeconds ~/ 60}', '');
  } else {
    remaining = l.nlPauseRemaining(
        'hours',
        '${remainingSeconds ~/ 3600}',
        ((remainingSeconds % 3600) ~/ 60).toString().padLeft(2, '0'),
        '');
  }
  return l.nlQuotaPaused(
      dayTimeLabel(l, until.toLocal(), now: at, use24h: use24h), remaining);
}

const List<String> _weekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// Python round(x, 1) equivalent for weight display/storage.
/// Python's `round(x, 1)`, not Dart's `.round()`.
///
/// The server stores weights with `round(kg, 1)`, which is round-half-to-
/// EVEN on the exact binary value; Dart's `.round()` is half-away-from-zero.
/// Measured divergence before this fix, for the same sentence typed into
/// Telegram vs the app: 72.25kg → 72.2 vs 72.3, 72.35kg → 72.3 vs 72.4, and
/// 29.95kg → rejected (29.9 is below the 30 kg floor) vs accepted as 30.0.
/// One body-weight log, two different numbers, depending on which client the
/// user happened to use. Pinned by shared/vectors/weight.json.
double _round1(num v) {
  final d = v.toDouble();
  // A TRUE tie exists only when the double is an exact multiple of 0.25
  // (i.e. .25/.5/.75 are binary-exact); then Python rounds half to EVEN.
  // Everything else — .05/.15/.35/.95 and friends — is stored slightly off
  // the tie, and Python simply rounds the exact value. Multiplying by 10
  // first would MANUFACTURE ties: 72.35 is stored as 72.34999…, but
  // 72.34999… * 10 rounds to exactly 723.5, which is how the naive version
  // answered 72.4 where the server says 72.3.
  final quarters = d * 4;
  final scaled = d * 10;
  if (quarters == quarters.truncateToDouble() &&
      scaled == scaled.truncateToDouble() + 0.5) {
    final floor = scaled.floorToDouble();
    return (floor % 2 == 0 ? floor : floor + 1) / 10;
  }
  // Correct rounding of the exact binary value, matching Python's decimal
  // rounding for every non-tie case.
  return double.parse(d.toStringAsFixed(1));
}

num _clamp(num v, num lo, num hi) => v < lo ? lo : (v > hi ? hi : v);

/// Python %g: shortest repr — integral doubles drop the ".0".
String _g(num v) {
  if (v is double && v.isFinite && v == v.truncateToDouble()) {
    return v.toInt().toString();
  }
  return v.toString();
}

/// Python f"{n:,}" thousands separators.
String _comma(int n) {
  final s = n.abs().toString();
  final buf = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}
