/// Usual foods — the PURE half (design: usual-foods spec §3-§5).
///
/// Two features are worked out here from the user's own meal log, on the
/// phone, with no model call and nothing sent:
///   * Part 2, "your usual numbers": the numbers the user set for a food
///     (a self-validating `user` mark on the item) are offered on a later
///     photo of the same food, behind a tap.
///   * Part 3, "My usual foods": meals logged on two or more days are
///     listed, and one tap logs one again with its numbers.
///
/// Nothing here does I/O or reads a clock: every rule takes `now`. The
/// service (services/usual/usual_foods.dart) reads the meals, memoizes
/// the index and writes through the DAO's compare-and-set.
///
/// The mark (spec §3.1), on a food item:
///   `user: {set: true, at: <UTC ISO ms>, n: [kcal, p, c, f], qty, ai_name?}`
/// It counts only while the item's four numbers still equal `n`
/// ([usualMarkValid]), so any writer that changes the numbers under a kept
/// mark (a restaurant lookup, a leftover deduction, an older build's edit)
/// voids it without knowing about it. A `by` in it says that the numbers
/// are the AI's, for an amount the user gave ([kMarkByPortion]): Quick check,
/// which works out new ones for that amount, moves such a mark along.
library;

import 'dart:convert';
import 'dart:math' show max, min;

import 'package:crypto/crypto.dart' show sha256;

import 'chain_match.dart' show chainTokens;
import 'coerce.dart';
import 'contracts.dart';
import 'name_portion.dart'
    show
        NamePortion,
        PortionKind,
        readNamePortion,
        readNamePortions,
        rewriteNamePortion,
        splitNamePortion;
import 'restaurant_assist_logic.dart'
    show assistMeasureRe, assistSingular, assistStampValid, AssistStatus;
import 'restaurant_lookup_contract.dart'
    show chainNameOnly, composeLookupItem, kLookupMerchantMax;

// ─── Name keys (spec §3.2) ─────────────────────────────────────────────

/// Dropped from a name key: English function words and the CJK
/// connectors 的 配 与 及. 和, 加 and 带 stay (和牛, 加州卷, 带鱼);
/// numbers, size words and "side" stay too.
const Set<String> _stopTokens = {
  'a',
  'an',
  'the',
  'and',
  'with',
  'of',
  'on',
  'in',
  '的',
  '配',
  '与',
  '及',
};

/// Names that say nothing about the food: a key equal to one of these
/// sets is no key.
const List<String> _genericNames = [
  'food',
  'meal',
  'snack',
  'dish',
  'item',
  'drink',
  'unknown',
  '食物',
  '餐',
  '菜',
  '零食',
  '小吃',
  '饮料',
  '饮品',
  '东西',
];

bool _isCjkToken(String t) {
  if (t.isEmpty) return false;
  final r = t.runes.first;
  return _hanOrKana(r) || (r >= 0xAC00 && r <= 0xD7AF);
}

/// A Chinese or Japanese character (an ideograph or kana): a list of
/// names holding one joins them with "、". Hangul is not one (a Korean
/// list takes ", ").
bool _hanOrKana(int r) =>
    (r >= 0x3040 && r <= 0x30FF) ||
    (r >= 0x3400 && r <= 0x4DBF) ||
    (r >= 0x4E00 && r <= 0x9FFF) ||
    (r >= 0xF900 && r <= 0xFAFF) ||
    (r >= 0x20000 && r <= 0x2FA1F);

int _latinLetters(String t) {
  var n = 0;
  for (final r in t.codeUnits) {
    if (r >= 0x61 && r <= 0x7A) n++;
  }
  return n;
}

/// The name's key tokens BEFORE the generic and too-short checks: the
/// string folded ([nfkcLite]), every bracketed part holding a digit
/// ([assistMeasureRe]) cut, tokenized like a chain name ([chainTokens]),
/// stop tokens dropped and Latin tokens singularized ([_keySingular]).
/// Empty for a non-string. The loose "logged it already?" test reads
/// these.
Set<String> usualNameTokens(Object? name) =>
    _nameTokens(name, _keySingular);

Set<String> _nameTokens(Object? name, String Function(String) singular) {
  if (name is! String) return const {};
  final cut = nfkcLite(name).replaceAll(assistMeasureRe, ' ');
  return {
    for (final t in chainTokens(cut))
      if (!_stopTokens.contains(t)) _isCjkToken(t) ? t : singular(t),
  };
}

/// A Latin token's singular for a name key: [assistSingular] (the
/// restaurant matcher's, which stays as it is), then the plurals it
/// leaves apart folded together: a 4-letter "-ies" is "-ie" (pies → pie),
/// a final "-ie" reads "-y" as its "-ies" does (cookie and cookies →
/// cooky), and an "-oe" of 5 or more letters loses its "e" (potatoes →
/// potato). Pie, shoe, roe and aloe keep their keys (r2usual-4).
String _keySingular(String t) {
  if (t.length == 4 && t.endsWith('ies')) return t.substring(0, 3);
  final s = assistSingular(t);
  if (s.length > 3 && s.endsWith('ie')) {
    return '${s.substring(0, s.length - 2)}y';
  }
  if (s.length > 4 && s.endsWith('oe')) return s.substring(0, s.length - 1);
  return s;
}

final List<Set<String>> _genericSets = [
  for (final g in _genericNames) usualNameTokens(g),
];

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

/// The key two names of the same food share (spec §3.2, D29): the sorted
/// set of [usualNameTokens], joined by one space. Matching is set
/// equality only, never a subset: "Oatmeal (~300 g)" and "Blueberry
/// oatmeal (~250 g)" are different foods, "Oatmeal with blueberries" and
/// "Blueberry oatmeal" the same one.
///
/// Null — the name names nothing usable — when no token is left; when no
/// Latin token has 3 or more letters and there is no CJK token ("Pb",
/// "2"); or when the set equals a generic name's ("Snack", 零食).
String? usualNameKey(Object? name) {
  if (name is! String) return null;
  // Pure and deterministic, and a 90-day index asks for the same few
  // dozen names hundreds of times: remembered, within a small bound.
  if (_keyCache.containsKey(name)) return _keyCache[name];
  if (_keyCache.length >= _keyCacheMax) _keyCache.clear();
  return _keyCache[name] = _nameKey(name);
}

const int _keyCacheMax = 4096;
final Map<String, String?> _keyCache = {};

String? _nameKey(String name) => _keyOf(usualNameTokens(name));

/// The key 1.9.0 gave [name], before -ie and -o plurals folded (plain
/// [assistSingular]): the hide and decline ids stored since then hash it,
/// so they are read under it too (r2usual-4). Remembered like
/// [usualNameKey].
String? _legacyNameKey(Object? name) {
  if (name is! String) return null;
  if (_legacyKeyCache.containsKey(name)) return _legacyKeyCache[name];
  if (_legacyKeyCache.length >= _keyCacheMax) _legacyKeyCache.clear();
  return _legacyKeyCache[name] = _keyOf(_nameTokens(name, assistSingular));
}

final Map<String, String?> _legacyKeyCache = {};

String? _keyOf(Set<String> tokens) {
  if (tokens.isEmpty) return null;
  final anyCjk = tokens.any(_isCjkToken);
  if (!anyCjk && !tokens.any((t) => _latinLetters(t) >= 3)) return null;
  for (final g in _genericSets) {
    if (_sameSet(tokens, g)) return null;
  }
  return (tokens.toList()..sort()).join(' ');
}

/// [name] for a chip, a card line or a title: the bracketed weights and
/// counts cut ([assistMeasureRe]), cleaned and collapsed like any short
/// text, at most 40 characters. Shown, never compared, so it keeps the
/// width it was written in (豆浆（无糖）, ，), as the meal card shows it
/// (r2usual-5). "" for a non-string; the cleaned name itself when cutting
/// would leave nothing.
String usualDisplayName(Object? name) {
  if (name is! String) return '';
  final cut = cleanShortText(_cutMeasures(name), 40, keepWidth: true);
  return cut.isNotEmpty ? cut : cleanShortText(name, 40, keepWidth: true);
}

/// [s] with each [assistMeasureRe] match replaced by a space: the matches
/// are found on [nfkcLite] of [s] (the pattern reads ASCII brackets and
/// digits, so （约２００克） is one) and cut from [s] as written. Every
/// bracket folds to exactly one code unit, so a match starts and ends on
/// a character of [s].
String _cutMeasures(String s) {
  final folded = nfkcLite(s);
  if (!assistMeasureRe.hasMatch(folded)) return s;
  // Where each code unit of the folded text came from in [s].
  final from = <int>[];
  var i = 0;
  for (final r in s.runes) {
    for (var k = nfkcLite(String.fromCharCode(r)).length; k > 0; k--) {
      from.add(i);
    }
    i += r > 0xFFFF ? 2 : 1;
  }
  from.add(i);
  final out = StringBuffer();
  var kept = 0;
  for (final m in assistMeasureRe.allMatches(folded)) {
    out
      ..write(s.substring(kept, from[m.start]))
      ..write(' ');
    kept = from[m.end];
  }
  return (out..write(s.substring(kept))).toString();
}

// ─── Portions (spec §3.2, D30a) ────────────────────────────────────────

enum UsualPortionKind { mass, volume, count }

/// A portion written in a name: a weight (in g), a volume (in ml) or a
/// count.
final class UsualPortion {
  const UsualPortion(this.kind, this.value);
  final UsualPortionKind kind;
  final double value;

  @override
  bool operator ==(Object other) =>
      other is UsualPortion && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);

  @override
  String toString() => 'UsualPortion(${kind.name}, $value)';
}

/// Units, longest spelling first so "fl oz" is not read as "oz", "kg" as
/// "g" or "ml" as "l". Latin units must not run on into a word ("300
/// grapes" is no weight).
final RegExp _portionRe = RegExp(
  r'(?<![0-9.])([0-9]+(?:\.[0-9]+)?)\s*'
  r'(?:(千克|公斤|毫升|克|升|个|片|块|只|颗|根|串)'
  r'|(fl\.?\s*oz|kilograms?|kgs?|grams?|g|ounces?|oz|'
  r'millilit(?:er|re)s?|ml|lit(?:er|re)s?|l|'
  r'pieces?|pcs|pc|slices?)(?![a-z]))',
);

const Map<String, (UsualPortionKind, double)> _cjkUnits = {
  '千克': (UsualPortionKind.mass, 1000),
  '公斤': (UsualPortionKind.mass, 1000),
  '克': (UsualPortionKind.mass, 1),
  '毫升': (UsualPortionKind.volume, 1),
  '升': (UsualPortionKind.volume, 1000),
  '个': (UsualPortionKind.count, 1),
  '片': (UsualPortionKind.count, 1),
  '块': (UsualPortionKind.count, 1),
  '只': (UsualPortionKind.count, 1),
  '颗': (UsualPortionKind.count, 1),
  '根': (UsualPortionKind.count, 1),
  '串': (UsualPortionKind.count, 1),
};

(UsualPortionKind, double) _latinUnit(String u) {
  if (u.startsWith('fl')) return (UsualPortionKind.volume, 29.57);
  if (u.startsWith('k')) return (UsualPortionKind.mass, 1000);
  if (u.startsWith('g')) return (UsualPortionKind.mass, 1);
  if (u.startsWith('o')) return (UsualPortionKind.mass, 28.35);
  if (u.startsWith('m')) return (UsualPortionKind.volume, 1);
  if (u.startsWith('l')) return (UsualPortionKind.volume, 1000);
  return (UsualPortionKind.count, 1); // piece(s), pc(s), slice(s)
}

/// The first portion written in [name] ("Oatmeal (~250 g)" → 250 g,
/// "饺子（约6个）" → 6, "Latte 12 fl oz" → 354.84 ml), or null. A
/// leading ~, 约 or "about" is allowed; a zero amount is no portion.
UsualPortion? usualPortion(Object? name) {
  if (name is! String) return null;
  final m = _portionRe.firstMatch(nfkcLite(name).toLowerCase());
  if (m == null) return null;
  final amount = double.tryParse(m.group(1)!);
  if (amount == null || !amount.isFinite || amount <= 0) return null;
  final (kind, factor) = m.group(2) != null
      ? _cjkUnits[m.group(2)!]!
      : _latinUnit(m.group(3)!);
  return UsualPortion(kind, amount * factor);
}

/// Portions more than 30% apart.
const double kUsualPortionTolerance = 1.3;

/// Two portions are compatible unless both exist, are of the same kind
/// and the larger is more than [kUsualPortionTolerance] times the
/// smaller: 300 g vs 250 g is the same bowl, 500 g vs 250 g is not; a
/// weight vs a count, or a side with no portion, says nothing.
bool usualPortionsCompatible(UsualPortion? a, UsualPortion? b) {
  if (a == null || b == null || a.kind != b.kind) return true;
  final hi = a.value > b.value ? a.value : b.value;
  final lo = a.value > b.value ? b.value : a.value;
  return hi / lo <= kUsualPortionTolerance;
}

/// Whether the amount in [name] is the user's own: another than the one in
/// [aiName], the name the AI gave the food (null: the user changed none), or
/// the same again for the same food, as after two edits, or a Use where the
/// AI guessed the user's amount. "0.5 cup" is the same as "1/2 cup".
bool _ownAmount(String name, String? aiName) {
  if (aiName == null) return false;
  final own = readNamePortion(name);
  if (own.implied) return false;
  final ai = readNamePortion(aiName);
  if (_inUnitOf(ai, own) != ai.value) return true;
  String food(String s) => splitNamePortion(cleanShortText(s, 80)).food;
  return food(name) == food(aiName);
}

/// The amount [p] in the unit of [like]: 200 for "(~200 g)" beside a
/// "(~140 g)", 7.05 beside a "(5 oz)". Null when one is not the other's
/// kind: a weight and "2 slices", slices and cups.
double? _inUnitOf(NamePortion like, NamePortion p) {
  if (p.kind != like.kind) return null;
  String unit(NamePortion n) => assistSingular(nfkcLite(n.unit).toLowerCase());
  if (unit(p) == unit(like)) return p.value;
  final from = _unitSize(p), to = _unitSize(like);
  if (from == null || to == null) return null;
  return from == to
      ? p.value
      : double.parse((p.value * from / to).toStringAsPrecision(3));
}

/// [p]'s unit in grams or millilitres; null for one that is neither, or is
/// not in the tables above.
double? _unitSize(NamePortion p) {
  if (p.kind == PortionKind.count) return null;
  final unit = nfkcLite(p.unit).toLowerCase();
  final (kind, size) = _cjkUnits[unit] ?? _latinUnit(unit);
  return kind.name == p.kind.name ? size : null;
}

// ─── Marks (spec §3.1, D23, D27) ───────────────────────────────────────

/// A mark's `at`: UTC ISO 8601 with milliseconds.
String usualStamp(DateTime now) => DateTime.fromMillisecondsSinceEpoch(
      now.millisecondsSinceEpoch,
      isUtc: true,
    ).toIso8601String();

bool _finiteNum(Object? v) => v is num && v.isFinite;

/// Calories and the three macros (g), in that order.
typedef UsualNumbers = ({num kcal, num p, num c, num f});

/// The item's four numbers as sums, marks, records and offers read them,
/// and as Use checks them (safeNumber): a numeric string ("350") reads 0.
/// The totals Use writes, Edit meal and a re-log read such a string as
/// its number ([_storedNum]).
UsualNumbers usualItemNumbers(Object? item) {
  final m = item is Map ? item : const {};
  return (
    kcal: safeNumber(m['estimated_calories']),
    p: safeNumber(m['protein_g']),
    c: safeNumber(m['carbs_g']),
    f: safeNumber(m['fat_g']),
  );
}

/// A mark's `by`: the user gave the food another amount in Edit meal's
/// Portion field, which scaled the AI's numbers, and typed none of them. They
/// are the user's to be offered next time, and still the AI's for Quick
/// check, which can ask about the oil and the sugar in them.
const String kMarkByPortion = 'portion';

/// In a mark by [kMarkByPortion]: the food's four numbers as the AI gave
/// them, for the amount in the mark's `ai_name`. Only Edit meal's Portion
/// field reads them, to give them back exactly.
const String kMarkAiNumbers = 'ai_n';

/// Whether [food]'s mark is for numbers of the user's own (typed, or their
/// usual ones), not for the AI's at another amount ([kMarkByPortion]).
bool marksOwnNumbers(Map food) {
  final user = food['user'];
  return user is Map && user['set'] == true && user['by'] != kMarkByPortion;
}

/// True while [item]'s `user` mark vouches for the numbers the item holds
/// now: `set` is true, `at` parses and is no later than [now] + 1 day,
/// `n` is four finite numbers, and the item's kcal is within 0.5 and each
/// macro within 0.05 of them. Any other writer that changed the numbers
/// since made the mark void. [now] null asks only whether the numbers are
/// the ones the user set, whatever the clock said then.
bool usualMarkValid(Object? item, DateTime? now) {
  if (item is! Map) return false;
  final user = item['user'];
  if (user is! Map || user['set'] != true) return false;
  final atRaw = user['at'];
  final at = atRaw is String ? DateTime.tryParse(atRaw) : null;
  if (at == null ||
      (now != null && at.isAfter(now.add(const Duration(days: 1))))) {
    return false;
  }
  final n = user['n'];
  if (n is! List || n.length != 4 || !n.every(_finiteNum)) return false;
  final cur = usualItemNumbers(item);
  if (((n[0] as num) - cur.kcal).abs() > 0.5) return false;
  final macros = [cur.p, cur.c, cur.f];
  for (var i = 0; i < 3; i++) {
    if (((n[i + 1] as num) - macros[i]).abs() > 0.05) return false;
  }
  return true;
}

/// The item's count: the mark's `qty` when it is a number in (0, 20]
/// (the editor's rows drop `qty`, so the mark keeps it), else the item's
/// own `qty` ([coerceQty]).
num usualItemQty(Object? item) {
  final m = item is Map ? item : const {};
  final user = m['user'];
  if (user is Map) {
    final q = user['qty'];
    if (q is num && q.isFinite && q > 0 && q <= kQtyMax) return q;
  }
  return coerceQty(m['qty']);
}

/// Sources whose marks are the user's on this build: hand-typed meals,
/// described meals (what the AI marked is taken off before one is logged)
/// and meals logged again.
const Set<String> _trustedSources = {
  MealSource.appManual,
  MealSource.appManualPhoto,
  MealSource.manualText,
  MealSource.appRepeat,
};

/// Marks are read only on meals the user curated (spec §3.1, P9): a
/// corrected meal, or a source whose numbers came from the user. A valid
/// mark on an uncorrected photo meal is a model's claim, not the user's.
bool usualMarksTrusted(Meal m) =>
    m.corrected || _trustedSources.contains(m.source);

// ─── Constants (spec §3.3, Appendix B) ─────────────────────────────────

/// The learning window and the My usual foods window, in calendar days,
/// today included.
const int kUsualWindowDays = 90;
const double kUsualRatioMin = 0.4;
const double kUsualRatioMax = 2.5;
const num kUsualMinDiffKcal = 20;
const double kUsualMinDiffShare = 0.10;
const num kUsualMinMacroDiffG = 5;
const num kUsualMinKcal = 10;

/// A record with at least this many kcal and all three macros 0 is
/// kcal-only (P8): blank macros are not the user's 0 g.
const num kUsualKcalOnlyMin = 50;

/// The same rename on this many meals confirms an alias (D24).
const int kUsualAliasMinMeals = 2;

/// Declines on this many different meals mute a food (D21).
const int kUsualMuteDeclines = 2;

/// How long a decline counts.
const int kUsualDeclineDays = 90;

/// The first day of the [kUsualWindowDays] window ending on [now]'s day,
/// as YYYY-MM-DD. Calendar arithmetic, never a Duration: a 23:30 clock
/// the week after DST ended is a day off by Duration(days: 89).
String usualWindowStart(DateTime now, {int days = kUsualWindowDays}) =>
    isoDate(DateTime(now.year, now.month, now.day - (days - 1)));

// ─── Choices snapshot (spec §3.6, §4.7, §5) ────────────────────────────

/// What the choices store keeps instead of a food name: the first 16 hex
/// characters of SHA-256 over a name key or a meal key.
String usualHideId(String key) =>
    sha256.convert(utf8.encode(key)).toString().substring(0, 16);

/// One "Keep AI estimate" on one offered food of one meal.
final class UsualDecline {
  const UsualDecline(
      {required this.mealId, required this.hideId, required this.at});
  final int mealId;
  final String hideId;
  final DateTime at;
}

/// An immutable snapshot of the user's choices (services/usual/
/// usual_choices.dart stores them), for the pure rules below.
final class UsualChoicesView {
  const UsualChoicesView({this.hidden = const {}, this.declined = const []});

  static const UsualChoicesView empty = UsualChoicesView();

  /// [usualHideId]s of the meal keys hidden from My usual foods.
  final Set<String> hidden;

  /// Newest first.
  final List<UsualDecline> declined;

  bool isHidden(String hideId) => hidden.contains(hideId);

  bool _live(UsualDecline d, DateTime now) => !d.at
      .isBefore(now.subtract(const Duration(days: kUsualDeclineDays)));

  /// The user kept the AI estimate on meal [mealId].
  bool mealDeclined(int mealId, {required DateTime now}) =>
      declined.any((d) => d.mealId == mealId && _live(d, now));

  /// The food [key] is muted (D21): declined on [kUsualMuteDeclines]
  /// different meals, every one later than [since] (its record's `at`), so
  /// new numbers lift the mute. Declines older than [kUsualDeclineDays]
  /// days are ignored. Declines stored under one of [also] (the keys 1.9.0
  /// gave the same food, r2usual-4) count with [key]'s.
  bool muted(String key,
      {required DateTime since,
      required DateTime now,
      Iterable<String?> also = const []}) {
    final ids = {
      usualHideId(key),
      for (final k in also)
        if (k != null) usualHideId(k),
    };
    final meals = {
      for (final d in declined)
        if (ids.contains(d.hideId) && d.at.isAfter(since) && _live(d, now))
          d.mealId,
    };
    return meals.length >= kUsualMuteDeclines;
  }
}

// ─── Records and the index (spec §3.2) ─────────────────────────────────

/// Numbers the user set for a food: one learned item.
final class UsualRecord {
  const UsualRecord({
    required this.key,
    required this.name,
    required this.aiName,
    required this.mealId,
    required this.itemIndex,
    required this.date,
    required this.time,
    required this.at,
    required this.atRaw,
    required this.numbers,
    required this.kcalOnly,
    required this.portion,
    required this.legacyKey,
    this.amountFrom,
  });

  /// [usualNameKey] of the item's current name.
  final String key;

  /// The key 1.9.0 gave the item's name, before -ie and -o plurals folded
  /// ([_legacyNameKey]): declines stored then hash it (r2usual-4).
  final String? legacyKey;

  /// The item's name, cleaned (at most 80 characters), in the width it
  /// was written: the card's "From your …" line shows it.
  final String name;

  /// The AI's name before the user renamed the row (`user.ai_name`).
  final String? aiName;
  final int mealId;

  /// Position in safeFoodItems of that meal.
  final int itemIndex;
  final String date;
  final String time;

  /// When the numbers were set: the mark's `at`, or the hand-typed meal's
  /// timestamp.
  final DateTime at;

  /// [at] as it was stored, copied unchanged by a re-log.
  final String atRaw;
  final UsualNumbers numbers;
  final bool kcalOnly;

  /// The AI's portion guess ([usualPortion] of [aiName], else [name]):
  /// compared AI name to AI name.
  final UsualPortion? portion;

  /// The record that says for how much of the food the user gave [numbers],
  /// where [name] does not: Use and Log again also write them for a food the
  /// AI names by the piece or without an amount, and 321 kcal for 200 g are
  /// for 200 g there as well. Null where [name] says it, or nobody did.
  final UsualRecord? amountFrom;

  UsualRecord _withAmountOf(UsualRecord from) => UsualRecord(
        key: key,
        name: name,
        aiName: aiName,
        mealId: mealId,
        itemIndex: itemIndex,
        date: date,
        time: time,
        at: at,
        atRaw: atRaw,
        numbers: numbers,
        kcalOnly: kcalOnly,
        portion: portion,
        legacyKey: legacyKey,
        amountFrom: from,
      );

  /// Whether [numbers] can be for a food the AI calls [name]: it takes the
  /// portion for about the one it took the user's for
  /// ([usualPortionsCompatible]), also where the user gave the amount.
  bool _fits(Object? name) {
    final there = usualPortion(name);
    return usualPortionsCompatible(there, portion) &&
        usualPortionsCompatible(there, amountFrom?.portion);
  }
}

/// [UsualIndex.recordFor]'s answer.
typedef UsualRecordHit = ({UsualRecord record, bool viaAlias});

/// Everything the two features learn from the last [kUsualWindowDays]
/// days of meals, built by [buildUsualIndex].
final class UsualIndex {
  UsualIndex._({
    required this.today,
    required this.records,
    required this.aliases,
    required this._legacyAliases,
    required this.groups,
  });

  /// The local day it was built for (YYYY-MM-DD).
  final String today;

  /// The latest record per name key.
  final Map<String, UsualRecord> records;

  /// Confirmed aliases: the AI's name key → the user's name key (D24).
  final Map<String, String> aliases;

  /// The aliases 1.9.0 confirms on the same meals, under the keys it gave
  /// the names ([_legacyNameKey]): its Hide stored a row's key read
  /// through them (r2usual-4).
  final Map<String, String> _legacyAliases;

  /// Part 3's meal groups, by meal key ([usualMealKey]).
  final Map<String, UsualGroup> groups;

  /// The record for name [key] that comes from a meal other than
  /// [excludeMealId]: the direct record or the record its confirmed alias
  /// points to (`viaAlias`), the newer of the two when both exist (the
  /// latest record wins: one Use through the alias leaves a direct copy,
  /// and it must not hide the numbers the user sets later), else null.
  /// Numbers learned only from the meal being offered are never offered
  /// back to it.
  UsualRecordHit? recordFor(String key, {required int excludeMealId}) {
    final d = records[key];
    final direct = d != null && d.mealId != excludeMealId ? d : null;
    final target = aliases[key];
    final t = target == null ? null : records[target];
    final viaAlias = t != null && t.mealId != excludeMealId ? t : null;
    if (viaAlias != null &&
        (direct == null || _isLatestOver(viaAlias, direct))) {
      return (record: viaAlias, viaAlias: true);
    }
    if (direct == null) return null;
    return (record: direct, viaAlias: false);
  }
}

/// Clock minutes of a stored hh:mm AM/PM time ([parseClock]), or null.
int? _clockMinutes(String raw) {
  final t = parseClock(raw);
  return t == null ? null : t.hour * 60 + t.minute;
}

/// Orders two (date, time, id) positions in the log, oldest first.
int _logOrder(String dateA, String timeA, int idA, String dateB,
    String timeB, int idB) {
  final d = dateA.compareTo(dateB);
  if (d != 0) return d;
  final t = (_clockMinutes(timeA) ?? -1).compareTo(_clockMinutes(timeB) ?? -1);
  if (t != 0) return t;
  return idA.compareTo(idB);
}

bool _isLatestOver(UsualRecord a, UsualRecord b) {
  final at = a.at.compareTo(b.at);
  if (at != 0) return at > 0;
  final log = _logOrder(a.date, a.time, a.mealId, b.date, b.time, b.mealId);
  if (log != 0) return log > 0;
  return a.itemIndex > b.itemIndex;
}

bool _foodMeal(Meal m) => isFoodTruthy(m.analysis['is_food']);

bool _hasLeftover(Map analysis) => analysis['leftover'] is Map;

String? _nonEmptyString(Object? v, int max) {
  if (v is! String) return null;
  final c = cleanShortText(v, max);
  return c.isEmpty ? null : c;
}

/// The learned record an item of meal [m] gives, or null (spec §3.1
/// "What counts as yours"): (a) a valid mark on a trusted meal, or (b) an
/// unmarked item of a hand-typed meal never corrected since (a fix by
/// chat keeps the source and drops every mark, and its model re-estimated
/// every item) whose timestamp is no more than a day ahead of [now];
/// never published, never from a meal with a leftover block
/// (the caller checks), qty exactly 1, and at least [kUsualMinKcal]
/// kcal. (b) is what meals typed before 1.6.0 have: rows typed since get
/// a mark when added, and the editor's save (which sets `corrected`)
/// writes the mark on (b) rows it leaves unchanged, at the meal's own
/// timestamp (meal_edit_logic.dart MealItemDraft.toStoredMap).
UsualRecord? _recordOf(Meal m, Map<String, dynamic> item, int index,
    DateTime now) {
  if (item['published'] == true) return null;
  final key = usualNameKey(item['name']);
  if (key == null) return null;
  final name = cleanShortText(item['name'], 80, keepWidth: true);
  final user = item['user'];
  UsualNumbers numbers;
  DateTime at;
  String atRaw;
  String? aiName;
  num qty;
  if (usualMarkValid(item, now) && usualMarksTrusted(m)) {
    user as Map;
    final n = user['n'] as List;
    numbers = (
      kcal: n[0] as num,
      p: n[1] as num,
      c: n[2] as num,
      f: n[3] as num,
    );
    atRaw = user['at'] as String;
    at = DateTime.parse(atRaw);
    aiName = _nonEmptyString(user['ai_name'], 80);
    qty = usualItemQty(item);
  } else if ((m.source == MealSource.appManual ||
          m.source == MealSource.appManualPhoto) &&
      !m.corrected &&
      user is! Map) {
    final parsed = DateTime.tryParse(m.timestamp);
    // A timestamp more than a day ahead (a clock set ahead when the meal
    // was typed) teaches nothing yet, as a mark's `at` that far ahead is
    // void ([usualMarkValid]): it would outrank every number the user set
    // since, and a re-log would copy it into a mark that is void.
    if (parsed == null ||
        parsed.isAfter(now.add(const Duration(days: 1)))) {
      return null;
    }
    numbers = usualItemNumbers(item);
    at = parsed;
    atRaw = m.timestamp;
    qty = coerceQty(item['qty']);
  } else {
    return null;
  }
  if (qty != 1) return null;
  // Under the offer minimum (a row left blank reads 0): no number of the
  // user's, and it must not shadow their real record or be re-logged.
  if (numbers.kcal < kUsualMinKcal) return null;
  final kcalOnly = numbers.kcal >= kUsualKcalOnlyMin &&
      numbers.p == 0 &&
      numbers.c == 0 &&
      numbers.f == 0;
  return UsualRecord(
    key: key,
    name: name,
    aiName: aiName,
    mealId: m.id,
    itemIndex: index,
    date: m.date,
    time: m.time,
    at: at,
    atRaw: atRaw,
    numbers: numbers,
    kcalOnly: kcalOnly,
    portion: usualPortion(aiName ?? name),
    legacyKey: _legacyNameKey(item['name']),
  );
}

/// Builds the index from [meals] (spec §3.2): the food meals dated in the
/// last [kUsualWindowDays] calendar days, today included. Pass 1 learns
/// the records (the latest per key wins: by `at`, then the meal's date
/// and time, then id), the amounts the user gave with their numbers
/// ([UsualRecord.amountFrom]) and the confirmed aliases (renames counted on
/// meals other than re-logs); pass 2 groups the meals for My usual
/// foods.
UsualIndex buildUsualIndex(List<Meal> meals, {required DateTime now}) {
  final today = isoDate(now);
  final start = usualWindowStart(now);
  final window = [
    for (final m in meals)
      if (m.date.compareTo(start) >= 0 &&
          m.date.compareTo(today) <= 0 &&
          _foodMeal(m))
        m,
  ];
  final records = <String, UsualRecord>{};
  // The latest record with an amount of the user's, by food and numbers.
  final amounts = <(String?, UsualNumbers), UsualRecord>{};
  final renames = <String, Map<String, Set<int>>>{};
  // The same renames under the keys 1.9.0 gave the names: its aliases,
  // which its Hide read a row's key through (r2usual-4).
  final legacyRenames = <String, Map<String, Set<int>>>{};
  for (final m in window) {
    if (_hasLeftover(m.analysis)) continue;
    final items = safeFoodItems(m.analysis);
    for (var i = 0; i < items.length; i++) {
      final r = _recordOf(m, items[i], i, now);
      if (r == null) continue;
      final held = records[r.key];
      if (held == null || _isLatestOver(r, held)) records[r.key] = r;
      if (_ownAmount(r.name, r.aiName)) {
        final same = amounts[(r.key, r.numbers)];
        if (same == null || _isLatestOver(r, same)) {
          amounts[(r.key, r.numbers)] = r;
        }
      }
      // A re-log copies the rename it was logged from; it is not a second
      // rename, so it never helps confirm an alias (P4).
      if (r.aiName == null || m.source == MealSource.appRepeat) continue;
      _countRename(renames, usualNameKey(r.aiName), r.key, r.mealId);
      _countRename(
          legacyRenames, _legacyNameKey(r.aiName), r.legacyKey, r.mealId);
    }
  }
  final aliases = _confirmedAliases(renames);
  for (final r in records.values.toList()) {
    if (_ownAmount(r.name, r.aiName)) continue;
    final from = amounts[(r.key, r.numbers)] ??
        amounts[(aliases[r.key], r.numbers)];
    if (from != null) records[r.key] = r._withAmountOf(from);
  }
  return UsualIndex._(
    today: today,
    records: records,
    aliases: aliases,
    legacyAliases: _confirmedAliases(legacyRenames),
    groups: _groupMeals(window, aliases),
  );
}

/// One rename of the AI's name key [from] to the user's [to] on meal
/// [mealId]; none when either has no key or they are one key.
void _countRename(Map<String, Map<String, Set<int>>> renames, String? from,
    String? to, int mealId) {
  if (from == null || to == null || from == to) return;
  renames.putIfAbsent(from, () => {}).putIfAbsent(to, () => {}).add(mealId);
}

/// The confirmed aliases of [renames] (D24): an AI name key renamed to
/// one user key on [kUsualAliasMinMeals] or more meals, and to no other
/// key that often.
Map<String, String> _confirmedAliases(
    Map<String, Map<String, Set<int>>> renames) {
  final aliases = <String, String>{};
  for (final e in renames.entries) {
    final confirmed = [
      for (final t in e.value.entries)
        if (t.value.length >= kUsualAliasMinMeals) t.key,
    ];
    if (confirmed.length == 1) aliases[e.key] = confirmed.single;
  }
  return aliases;
}

// ─── Meal keys and groups (spec §3.2 pass 2, §4.2) ─────────────────────

/// Most items a template may have (the editor's cap).
const int kUsualMaxItems = 40;

/// [item]'s key in My usual foods ([usualCanonicalKey]); [keyOf] gives
/// the name keys ([_legacyNameKey] for the keys 1.9.0 gave).
String? _canonicalKey(Object? item, Map<String, String> aliases,
    [String? Function(Object?) keyOf = usualNameKey]) {
  final m = item is Map ? item : const {};
  final k = keyOf(m['name']);
  if (k == null) return null;
  final user = m['user'];
  // A row the user renamed: its name is the user's own, never an alias. One
  // whose amount alone changed still has the AI's name.
  if (user is Map &&
      user['ai_name'] is String &&
      (user['ai_name'] as String).trim().isNotEmpty &&
      keyOf(user['ai_name']) != k) {
    return k;
  }
  return aliases[k] ?? k;
}

/// The key one item counts under in My usual foods: its name key, read
/// through a confirmed alias unless the user renamed the row (its name is
/// then the user's).
String? usualCanonicalKey(Object? item, UsualIndex index) =>
    _canonicalKey(item, index.aliases);

/// [usualMealKey] with [aliases]; [keyOf] gives the name keys
/// ([_legacyNameKey]: the meal key 1.9.0 gave, which a row hidden then
/// is hidden under, r2usual-4).
String? _mealKey(Map<String, dynamic> analysis, Map<String, String> aliases,
    [String? Function(Object?) keyOf = usualNameKey]) {
  final items = safeFoodItems(analysis);
  if (items.isEmpty) {
    final d = keyOf(analysis['meal_description']);
    return d == null ? null : 'd:$d';
  }
  final keys = <String>[];
  for (final it in items) {
    final k = _canonicalKey(it, aliases, keyOf);
    if (k == null) return null;
    keys.add(k);
  }
  keys.sort();
  return keys.join(' + ');
}

/// The meal's key in My usual foods (spec §4.2): the sorted multiset of
/// its items' [usualCanonicalKey]s, joined by " + "; with no items, "d:"
/// and the description's name key. Null — never listed — when any item
/// (or the description) has no key.
String? usualMealKey(Map<String, dynamic> analysis, UsualIndex index) =>
    _mealKey(analysis, index.aliases);

/// Every food meal in the window with one meal key.
final class UsualGroup {
  const UsualGroup(
      {required this.key, required this.meals, required this.template});
  final String key;

  /// Most recent first.
  final List<Meal> meals;

  /// The most recent meal with no leftover block and at most
  /// [kUsualMaxItems] items: what a re-log copies. Null when there is
  /// none (a deducted meal still counts toward the days).
  final Meal? template;

  String get hideId => usualHideId(key);
}

/// Newest first: date, then clock, then id.
int _newestFirst(Meal a, Meal b) =>
    _logOrder(b.date, b.time, b.id, a.date, a.time, a.id);

Map<String, UsualGroup> _groupMeals(
    List<Meal> window, Map<String, String> aliases) {
  final byKey = <String, List<Meal>>{};
  for (final m in window) {
    final k = _mealKey(m.analysis, aliases);
    if (k != null) byKey.putIfAbsent(k, () => []).add(m);
  }
  return {
    for (final e in byKey.entries)
      e.key: () {
        final meals = e.value..sort(_newestFirst);
        Meal? template;
        for (final m in meals) {
          if (!_hasLeftover(m.analysis) &&
              safeFoodItems(m.analysis).length <= kUsualMaxItems) {
            template = m;
            break;
          }
        }
        return UsualGroup(key: e.key, meals: meals, template: template);
      }(),
  };
}

// ─── Offers (spec §3.3) ────────────────────────────────────────────────

/// One food of a meal the user's numbers are offered for.
final class UsualOfferItem {
  const UsualOfferItem({
    required this.index,
    required this.name,
    required this.key,
    required this.learnedName,
    required this.viaAlias,
    required this.ai,
    required this.mine,
    required this.kcalOnly,
    required this.mineAt,
    required this.fromMealId,
    required this.fromDate,
    this.nameAtMine,
  });

  /// Position in safeFoodItems(meal.analysis).
  final int index;

  /// This item's name for display ([usualDisplayName]).
  final String name;

  /// This item's name key.
  final String key;

  /// The learned food's name for display: the chip and the card name it.
  final String learnedName;
  final bool viaAlias;

  /// The item's numbers now.
  final UsualNumbers ai;

  /// What Use writes: the user's numbers (for a kcal-only record, the
  /// user's kcal and the AI's macros).
  final UsualNumbers mine;
  final bool kcalOnly;
  final DateTime mineAt;
  final int fromMealId;
  final String fromDate;

  /// The item's name with the amount [mine] is for, which Use writes: "Rice
  /// (~260 g)" for the AI's "Rice (~180 g)". Null when the user gave the
  /// food no amount of their own, or one the name cannot take.
  final String? nameAtMine;

  /// Offered for a macro difference alone: [mine]'s kcal is within the
  /// offer's kcal threshold of [ai]'s (the same rule the offer gate uses),
  /// so a line that names only kcal would read "350 → 350". Never true for
  /// a kcal-only record (macros are ignored there).
  bool get macroOnly => !usualKcalDiffWorthIt(ai.kcal, mine.kcal);
}

/// Whether [mine] kcal differs from the AI's [ai] kcal by enough to offer
/// (spec §3.3 item gate 9): by at least max([kUsualMinDiffKcal],
/// [kUsualMinDiffShare] of the AI's).
bool usualKcalDiffWorthIt(num ai, num mine) =>
    (mine - ai).abs() >= _max(kUsualMinDiffKcal, kUsualMinDiffShare * ai);

/// The user's numbers offered for one meal ([usualOfferFor]). Never stored.
final class UsualOffer {
  const UsualOffer({
    required this.mealId,
    required this.items,
    required this.beforeKcal,
    required num afterKcal,
  }) : afterKcal = afterKcal < 0 ? 0 : afterKcal;
  final int mealId;
  final List<UsualOfferItem> items;

  /// total_calories now; for a meal whose reply left it out (or wrote no
  /// number there), its items' kcal sum, a quoted "90" read as 90.
  final num beforeKcal;

  /// The total Use writes: [beforeKcal] plus every item's kcal delta,
  /// whole, and never below 0, whoever builds the offer (r171 C41).
  final num afterKcal;
}

/// [analysis]'s total for one of the four numbers ([totalKey], with the
/// item key [itemKey] it sums), as Use moves it: the stored total, or for
/// a total the reply left out (or that is no number) its items' sum, each
/// read as stored ([_storedNum]: a quoted "90" is 90, as Edit meal reads
/// it). Moved from 0, a Use wrote −250 kcal on a meal whose one item read
/// 450 (r171 C41).
num _totalOf(Map analysis, String totalKey, String itemKey) {
  final total = safeNumberOr(analysis[totalKey], null);
  if (total != null) return total;
  num sum = 0;
  for (final item in safeFoodItems(analysis)) {
    sum += _storedNum(item[itemKey]);
  }
  return sum;
}

/// The meal gates of [usualOfferFor] (spec §3.3, 1-11): cheap, no index.
bool usualOfferCandidate(Meal meal,
    {required DateTime now,
    required bool lookupTakesIt,
    required UsualChoicesView choices}) {
  final a = meal.analysis;
  if (meal.source != MealSource.appPhoto &&
      meal.source != MealSource.appWatch) {
    return false;
  }
  if (meal.date != isoDate(now)) return false;
  if (meal.corrected) return false;
  if (!isFoodTruthy(a['is_food'])) return false;
  if (_hasLeftover(a)) return false;
  final ctx = mealContextFields(a);
  if (ctx.portionState != null && ctx.portionState != PortionState.whole) {
    return false;
  }
  if (ctx.estimateConfidence == EstimateConfidence.high) return false;
  if (lookupTakesIt) return false;
  final block = a['assist'];
  if (block is Map &&
      (block['status'] == AssistStatus.applied ||
          block['status'] == AssistStatus.suggested) &&
      assistStampValid(a)) {
    return false;
  }
  if (chainNameOnly(a['order_merchant'], kLookupMerchantMax).isNotEmpty) {
    return false;
  }
  if (choices.mealDeclined(meal.id, now: now)) return false;
  return true;
}

num _max(num a, num b) => a > b ? a : b;

/// The user's numbers to offer on [meal], or null (spec §3.3). Pure: the
/// meal gates ([usualOfferCandidate]), then per item: a key with a record
/// from another meal, not muted, no chain brand, not published, qty 1,
/// compatible portions, both kcal ≥ [kUsualMinKcal], the ratio within
/// [kUsualRatioMin]-[kUsualRatioMax], and a difference worth a tap.
UsualOffer? usualOfferFor(Meal meal, UsualIndex index,
    {required DateTime now,
    required bool lookupTakesIt,
    required UsualChoicesView choices}) {
  if (!usualOfferCandidate(meal,
      now: now, lookupTakesIt: lookupTakesIt, choices: choices)) {
    return null;
  }
  final items = safeFoodItems(meal.analysis);
  final offered = <UsualOfferItem>[];
  num dk = 0;
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final key = usualNameKey(item['name']);
    if (key == null) continue;
    final hit = index.recordFor(key, excludeMealId: meal.id);
    if (hit == null) continue;
    final r = hit.record;
    // Declines stored before -ie and -o plurals folded hash the key 1.9.0
    // gave the name: they still mute (r2usual-4). Through an alias the two
    // keys stay two foods, as before.
    final was = _legacyNameKey(item['name']);
    if (choices.muted(r.key,
        since: r.at,
        now: now,
        also: [r.legacyKey, if (!hit.viaAlias) was])) {
      continue;
    }
    if (hit.viaAlias &&
        choices.muted(key, since: r.at, now: now, also: [was])) {
      continue;
    }
    if ((composeLookupItem(item)['brand'] as String).isNotEmpty) continue;
    if (item['published'] == true) continue;
    if (usualItemQty(item) != 1) continue;
    if (!r._fits(item['name'])) continue;
    final ai = usualItemNumbers(item);
    final mine = r.kcalOnly
        ? (kcal: r.numbers.kcal, p: ai.p, c: ai.c, f: ai.f)
        : r.numbers;
    if (ai.kcal < kUsualMinKcal || mine.kcal < kUsualMinKcal) continue;
    final ratio = mine.kcal / ai.kcal;
    if (ratio < kUsualRatioMin || ratio > kUsualRatioMax) continue;
    final kcalDiff = usualKcalDiffWorthIt(ai.kcal, mine.kcal);
    final macroDiff = !r.kcalOnly &&
        ((mine.p - ai.p).abs() >= kUsualMinMacroDiffG ||
            (mine.c - ai.c).abs() >= kUsualMinMacroDiffG ||
            (mine.f - ai.f).abs() >= kUsualMinMacroDiffG);
    if (!kcalDiff && !macroDiff) continue;
    offered.add(UsualOfferItem(
      index: i,
      name: usualDisplayName(item['name']),
      key: key,
      learnedName: usualDisplayName(r.name),
      viaAlias: hit.viaAlias,
      ai: ai,
      mine: mine,
      kcalOnly: r.kcalOnly,
      mineAt: r.at,
      fromMealId: r.mealId,
      fromDate: r.date,
      nameAtMine: _atAmountOf(r, item['name'], null, ai),
    ));
    dk += mine.kcal - ai.kcal;
  }
  if (offered.isEmpty) return null;
  final before =
      _totalOf(meal.analysis, 'total_calories', 'estimated_calories');
  return UsualOffer(
    mealId: meal.id,
    items: offered,
    beforeKcal: before,
    afterKcal: (before + dk).round(),
  );
}

/// [name], a food's name, with the amount the user's numbers of [r] are for;
/// null when they are for no amount of the user's, or for one of another
/// kind than the name's.
///
/// The user's own numbers go with the user's own amount: 321 kcal for 200 g
/// under a "(~140 g)" would make the next amount typed there scale numbers
/// that are not for 140 g. So the amount moves along where the user gave
/// one, to the food they taught ([UsualRecord.amountFrom] where its name
/// does not say it) or to this one ([aiName]: its name before). With calories
/// typed for the AI's own amount, every name keeps its own.
///
/// [here]: the food's numbers. Those of a kcal-only record are the user's
/// calories beside the AI's protein, carbs and fat, and so for no one
/// amount, unless these are all 0.
String? _atAmountOf(
    UsualRecord r, Object? name, String? aiName, UsualNumbers here) {
  final from = r.amountFrom ?? r;
  if (name is! String ||
      (r.kcalOnly && (here.p != 0 || here.c != 0 || here.f != 0)) ||
      !(_ownAmount(from.name, from.aiName) || _ownAmount(name, aiName))) {
    return null;
  }
  final to = _inUnitOf(readNamePortion(name), readNamePortion(from.name));
  if (to == null) return null;
  // Two eggs of 100 g are two, whatever this photo's one weighs.
  final each = readNamePortions(name), theirs = readNamePortions(from.name);
  return rewriteNamePortion(name, to,
      each: each.length != theirs.length
          ? null
          : [for (final (i, p) in each.indexed) ?_inUnitOf(p, theirs[i])]);
}

// ─── Use and its undo (spec §3.5) ──────────────────────────────────────

/// [v] to 0.1, a whole value as an int: the meal card prints a stored
/// total as it is, and "12.0g" next to "9g" reads as a different kind of
/// number.
num roundTenth(num v) {
  final r = (v * 10).round() / 10;
  return r == r.roundToDouble() ? r.round() : r;
}

/// The raw positions of the maps in [raw]: safeFoodItems index → index.
List<int> _mapPositions(List raw) => [
      for (var i = 0; i < raw.length; i++)
        if (raw[i] is Map) i,
    ];

Map<String, dynamic> _copyMap(Map m) => {
      for (final e in m.entries) '${e.key}': e.value,
    };

/// A meal's four totals, and the number of a food each one sums, in one
/// order.
const List<String> kMealTotalKeys = [
  'total_calories',
  'total_protein_g',
  'total_carbs_g',
  'total_fat_g',
];

const List<String> kFoodNumberKeys = [
  'estimated_calories',
  'protein_g',
  'carbs_g',
  'fat_g',
];

/// [out]'s totals moved by the four deltas, kcal whole, macros to 0.1 g,
/// never below 0 (r171 C41); [from] is the meal before the move. A total
/// that is missing (or no number) moves from its items' sum in [from]
/// ([_totalOf]), so it ends as the items' sum after the move; one with no
/// delta stays as it is.
void moveTotals(
    Map<String, dynamic> out, Map<String, dynamic> from, List<num> delta) {
  for (var i = 0; i < 4; i++) {
    final total = safeNumberOr(out[kMealTotalKeys[i]], null);
    if (total == null && delta[i].abs() < 1e-9) continue;
    var v = _totalOf(from, kMealTotalKeys[i], kFoodNumberKeys[i]) + delta[i];
    if (v < 0) v = 0;
    out[kMealTotalKeys[i]] = i == 0 ? v.round() : roundTenth(v);
  }
}

/// [analysis] with [offer] used (spec §3.5): every offered item's numbers
/// become `mine` and gain `user {set, at: now, n: the written numbers,
/// qty: 1}`, keeping an existing `ai_name`; for a kcal-only record only
/// kcal changes and no `set` is written (the AI's macros are not the
/// user's): `user` is then `{qty: 1, ai_name}`, or none without an old
/// name. The totals move by what the items' numbers moved, each read as
/// stored ([_storedNum]: the reply's totals count a quoted "12" as 12,
/// so writing 12 over it moves nothing); a missing total moves from its
/// items' sum, and none goes below 0 ([moveTotals]). Where the user's
/// numbers are for an amount they gave, it is written into the item's name
/// ([UsualOfferItem.nameAtMine]) and the AI's name is kept as `ai_name`, so
/// that the next offer still compares the AI's amounts. The rest of the
/// name, the description and every other key stay, but for the item's added
/// oil and sugar (kAddedFatKey, kAddedSugarKey): they are part of the AI's
/// numbers, and Quick check would move the user's by them. Null — write
/// nothing — on a meal with a leftover block, or unless every offered item
/// still holds the AI numbers shown.
Map<String, dynamic>? applyUsualOffer(
    Map<String, dynamic> analysis, UsualOffer offer,
    {required DateTime now}) {
  if (_hasLeftover(analysis) || offer.items.isEmpty) return null;
  final raw = analysis['food_items'];
  if (raw is! List) return null;
  final positions = _mapPositions(raw);
  final items = [for (final e in raw) e is Map ? _copyMap(e) : e];
  final seen = <int>{};
  final delta = <num>[0, 0, 0, 0];
  for (final it in offer.items) {
    if (it.index < 0 || it.index >= positions.length || !seen.add(it.index)) {
      return null;
    }
    final item = items[positions[it.index]] as Map<String, dynamic>;
    final cur = usualItemNumbers(item);
    if (cur != it.ai) return null;
    final was = _storedItemNumbers(item);
    final written = it.kcalOnly
        ? (kcal: it.mine.kcal, p: cur.p, c: cur.c, f: cur.f)
        : it.mine;
    item['estimated_calories'] = written.kcal;
    item
      ..remove(kAddedFatKey)
      ..remove(kAddedSugarKey);
    if (!it.kcalOnly) {
      item['protein_g'] = written.p;
      item['carbs_g'] = written.c;
      item['fat_g'] = written.f;
    }
    final aiName = _aiNameOf(item) ??
        (it.nameAtMine == null ? null : cleanShortText(item['name'], 80));
    if (it.nameAtMine != null) item['name'] = it.nameAtMine;
    if (it.kcalOnly) {
      // Mixed numbers (the user's kcal, the AI's macros): no `set` mark
      // vouches for them, as for the kcal-only re-log. Only the parts that
      // vouch for no number stay.
      if (aiName != null) {
        item['user'] = {'qty': 1, 'ai_name': aiName};
      } else {
        item.remove('user');
      }
    } else {
      item['user'] = {
        'set': true,
        'at': usualStamp(now),
        'n': [written.kcal, written.p, written.c, written.f],
        'qty': 1,
        'ai_name': ?aiName,
      };
    }
    final moved = _storedItemNumbers(item);
    delta[0] += moved.kcal - was.kcal;
    delta[1] += moved.p - was.p;
    delta[2] += moved.c - was.c;
    delta[3] += moved.f - was.f;
  }
  final out = _copyMap(analysis)..['food_items'] = items;
  moveTotals(out, analysis, delta);
  return out;
}

/// What [revertUsualOffer] needs to undo one Use: the analysis before and
/// the analysis written, and which items changed.
final class UsualUndo {
  const UsualUndo(
      {required this.before, required this.after, required this.indices});
  final Map<String, dynamic> before;
  final Map<String, dynamic> after;

  /// Positions in safeFoodItems.
  final List<int> indices;
}

bool _deepEq(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (!b.containsKey(e.key) || !_deepEq(e.value, b[e.key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEq(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// [current] with one Use undone (spec §3.5 step 6), or null — write
/// nothing — unless every changed item still holds exactly the numbers,
/// the amount and the mark Use wrote. The items get their previous numbers,
/// name, added oil and sugar, and `user` (or none) back; the totals get
/// their previous values back while they still read what Use wrote, else
/// they move back by the delta, read as Use read it ([_storedNum]).
///
/// Null too when the revert would break a restaurant lookup's stamp that
/// holds now (assistStampValid): a lookup applied after the Use stamped
/// the meal totals it wrote, and moving them took away the lookup's own
/// Undo and "Use AI estimate" and left its items published for good,
/// though nobody touched them (RC 1.6.0).
Map<String, dynamic>? revertUsualOffer(
    Map<String, dynamic> current, UsualUndo undo) {
  if (_hasLeftover(current) || undo.indices.isEmpty) return null;
  final raw = current['food_items'];
  if (raw is! List) return null;
  final positions = _mapPositions(raw);
  final beforeItems = safeFoodItems(undo.before);
  final afterItems = safeFoodItems(undo.after);
  final items = [for (final e in raw) e is Map ? _copyMap(e) : e];
  final delta = <num>[0, 0, 0, 0];
  for (final i in undo.indices) {
    if (i < 0 ||
        i >= positions.length ||
        i >= beforeItems.length ||
        i >= afterItems.length) {
      return null;
    }
    final item = items[positions[i]] as Map<String, dynamic>;
    final wrote = afterItems[i];
    final prev = beforeItems[i];
    // A name Use left alone may have been typed over since.
    final renamed = !_deepEq(wrote['name'], prev['name']);
    if (usualItemNumbers(item) != usualItemNumbers(wrote) ||
        !_deepEq(item['user'], wrote['user']) ||
        (renamed && !_deepEq(item['name'], wrote['name']))) {
      return null;
    }
    // Read as Use read them to move the totals ([_storedNum]).
    final a = _storedItemNumbers(wrote);
    final b = _storedItemNumbers(prev);
    delta[0] += b.kcal - a.kcal;
    delta[1] += b.p - a.p;
    delta[2] += b.c - a.c;
    delta[3] += b.f - a.f;
    for (final k in [
      if (renamed) 'name',
      ...kFoodNumberKeys,
      'user',
      kAddedFatKey,
      kAddedSugarKey,
    ]) {
      if (prev.containsKey(k)) {
        item[k] = prev[k];
      } else {
        item.remove(k);
      }
    }
  }
  final out = _copyMap(current)..['food_items'] = items;
  final totalsAsWritten = kMealTotalKeys.every((k) =>
      _deepEq(safeNumberOr(current[k], null), safeNumberOr(undo.after[k], null)));
  if (totalsAsWritten) {
    for (final k in kMealTotalKeys) {
      if (undo.before.containsKey(k)) {
        out[k] = undo.before[k];
      } else {
        out.remove(k);
      }
    }
  } else {
    moveTotals(out, current, delta);
  }
  // A lookup stamped the meal after the Use: the caller says the meal
  // changed since (usualUndoStale) rather than break that stamp.
  if (assistStampValid(current) && !assistStampValid(out)) return null;
  return out;
}

// ─── My usual foods: the list (spec §4.2) ──────────────────────────────

/// A meal is listed once it was logged on this many distinct days.
const int kUsualListMinDays = 2;

/// At most this many rows.
const int kUsualListMax = 20;

/// "Since yesterday" has at most this many rows.
const int kUsualRecentMax = 5;

/// "Around this time": within this many minutes of now's clock...
const int kUsualAroundMinutes = 120;

/// ...on at least this many of the last [kUsualAroundWindowDays] days.
const int kUsualAroundMinDays = 2;
const int kUsualAroundWindowDays = 30;

/// The editor's bounds (meal_edit_logic.dart maxMealCalories /
/// maxMacroGrams): a re-log never writes a number the editor would refuse.
const num kUsualMaxKcal = 20000;
const num kUsualMaxGrams = 2000;

/// A meal's title for a row, a snackbar or a dialog: its description
/// (cleaned, at most 80 characters), else — empty, or the editor's
/// "Meal" placeholder — its items' display names joined by "、" when one
/// holds a Chinese or Japanese character (燕麦粥、豆浆（无糖）), else by
/// ", ".
String usualMealTitle(Map<String, dynamic> analysis) {
  // As written (full-width punctuation kept): the meal card shows the
  // same description and names unfolded.
  final desc =
      cleanShortText(analysis['meal_description'], 80, keepWidth: true);
  if (desc.isNotEmpty && desc != 'Meal') return desc;
  final names = [
    for (final it in safeFoodItems(analysis))
      if (usualDisplayName(it['name']) case final n when n.isNotEmpty) n,
  ];
  if (names.isEmpty) return desc.isEmpty ? 'Meal' : desc;
  final comma = names.any((n) => n.runes.any(_hanOrKana)) ? '、' : ', ';
  return cleanShortText(names.join(comma), 80, keepWidth: true);
}

/// One row of My usual foods.
final class UsualMeal {
  const UsualMeal({
    required this.key,
    required this.title,
    required this.template,
    required this.days90,
    required this.days30,
    required this.aroundDays,
    this.aroundToday = false,
    required this.lastDate,
    required this.lastTime,
    required this.loggedTodayTime,
    required this.numbers,
    this.mergedHideIds = const {},
  });

  /// [usualMealKey].
  final String key;
  String get hideId => usualHideId(key);

  /// The hide ids of the meal keys a confirmed alias merged into this row
  /// (its meals' keys read without aliases, other than [key]): a meal the
  /// user hid before the alias was confirmed stays hidden after it, and
  /// Show again clears these too. With them, the keys 1.9.0 gave its meals
  /// before -ie and -o plurals folded (r2usual-4), read without aliases
  /// and through the aliases 1.9.0 confirms, so a row hidden then stays
  /// hidden.
  final Set<String> mergedHideIds;

  /// What Hide stores and Show again clears: [hideId] and
  /// [mergedHideIds]. A row hidden while an alias merged it then stays
  /// hidden when the alias drops (its renames leave the 90 days, or a
  /// second rename target appears) and its meals regroup under their own
  /// keys.
  Set<String> get hideIds => {hideId, ...mergedHideIds};

  /// Hidden by [choices]: its own hide id, or one of [mergedHideIds].
  bool hiddenIn(UsualChoicesView choices) =>
      choices.isHidden(hideId) || mergedHideIds.any(choices.isHidden);

  final String title;

  /// The meal a log copies (the most recent without a leftover block).
  final Meal template;

  /// Distinct days in the last 90 / 30 days.
  final int days90;
  final int days30;

  /// Distinct days in the last 30 within ±2 h of now's clock.
  final int aroundDays;

  /// Whether today is one of [aroundDays]: logged at this hour already.
  final bool aroundToday;

  /// The most recent day and stored clock (hh:mm AM/PM) it was logged.
  final String lastDate;
  final String lastTime;

  /// The stored clock of today's latest log, or null.
  final String? loggedTodayTime;

  /// The totals a log writes ([usualLogAnalysis]).
  final UsualNumbers numbers;
}

/// My usual foods: "Around this time", "Since yesterday", then "More", and
/// how many listed meals are hidden.
final class UsualList {
  const UsualList(
      {required this.around,
      this.recent = const [],
      required this.more,
      required this.hiddenCount});
  static const UsualList empty =
      UsualList(around: [], more: [], hiddenCount: 0);
  final List<UsualMeal> around;

  /// The meals of yesterday and today that neither other list has, the
  /// newest first: last night's dinner, eaten once, can be logged again.
  final List<UsualMeal> recent;
  final List<UsualMeal> more;
  final int hiddenCount;
  bool get isEmpty => around.isEmpty && recent.isEmpty && more.isEmpty;
}

int _circularMinutes(int a, int b) {
  final d = (a - b).abs() % 1440;
  return d < 1440 - d ? d : 1440 - d;
}

/// More's order: days in 30, then days in 90, then [_recentOrder].
int _moreOrder(UsualMeal a, UsualMeal b) {
  if (a.days30 != b.days30) return b.days30.compareTo(a.days30);
  if (a.days90 != b.days90) return b.days90.compareTo(a.days90);
  return _recentOrder(a, b);
}

/// "Since yesterday"'s order: the most recently eaten first, then by title.
int _recentOrder(UsualMeal a, UsualMeal b) {
  final day = b.lastDate.compareTo(a.lastDate);
  if (day != 0) return day;
  final clock = (_clockMinutes(b.lastTime) ?? -1)
      .compareTo(_clockMinutes(a.lastTime) ?? -1);
  if (clock != 0) return clock;
  return a.title.compareTo(b.title);
}

/// Every group that is listed when not hidden, as rows (unordered): the
/// ones of [kUsualListMinDays] days or more, and the ones eaten on a single
/// day that is yesterday or today.
List<UsualMeal> _listable(UsualIndex index, DateTime now) {
  final today = isoDate(now);
  final yesterday = usualWindowStart(now, days: 2);
  final start90 = usualWindowStart(now);
  final start30 = usualWindowStart(now, days: kUsualAroundWindowDays);
  final clock = now.hour * 60 + now.minute;
  final out = <UsualMeal>[];
  for (final g in index.groups.values) {
    final template = g.template;
    if (template == null) continue;
    final dates = <String>{};
    final dates30 = <String>{};
    final around = <String>{};
    String? todayTime;
    for (final m in g.meals) {
      if (m.date.compareTo(start90) < 0 || m.date.compareTo(today) > 0) {
        continue;
      }
      dates.add(m.date);
      if (m.date == today) todayTime ??= m.time; // newest first
      if (m.date.compareTo(start30) < 0) continue;
      dates30.add(m.date);
      final minutes = _clockMinutes(m.time);
      if (minutes != null &&
          _circularMinutes(minutes, clock) <= kUsualAroundMinutes) {
        around.add(m.date);
      }
    }
    // Newest first, as the group's meals are.
    if (dates.isEmpty ||
        dates.length < kUsualListMinDays &&
            dates.first.compareTo(yesterday) < 0) {
      continue;
    }
    final written = _logAnalysis(template, index, now);
    final legacyAliases = index._legacyAliases;
    final merged = {
      for (final m in g.meals) ...[
        if (index.aliases.isNotEmpty)
          if (_mealKey(m.analysis, const {}) case final k? when k != g.key)
            usualHideId(k),
        // The keys 1.9.0 gave its meals: read through no alias, and
        // through 1.9.0's aliases, as its Hide stored them (r2usual-4).
        if (_mealKey(m.analysis, const {}, _legacyNameKey) case final k?
            when k != g.key)
          usualHideId(k),
        if (legacyAliases.isNotEmpty)
          if (_mealKey(m.analysis, legacyAliases, _legacyNameKey)
              case final k? when k != g.key)
            usualHideId(k),
      ],
    };
    out.add(UsualMeal(
      key: g.key,
      title: usualMealTitle(template.analysis),
      template: template,
      days90: dates.length,
      days30: dates30.length,
      aroundDays: around.length,
      aroundToday: around.contains(today),
      lastDate: g.meals.first.date,
      lastTime: g.meals.first.time,
      loggedTodayTime: todayTime,
      numbers: (
        kcal: written['total_calories'] as num,
        p: written['total_protein_g'] as num,
        c: written['total_carbs_g'] as num,
        f: written['total_fat_g'] as num,
      ),
      mergedHideIds: merged,
    ));
  }
  return out;
}

/// My usual foods (spec §4.2): food meals of any source logged on at
/// least [kUsualListMinDays] distinct days of the last 90, hidden ones
/// ([UsualMeal.hiddenIn]) left out, then at most [kUsualListMax].
/// "Around this time" (within ±2 h of now's clock, circular, on 2 or more
/// of the last 30 days) comes first, by that day count; the rest by days
/// in 30, days in 90, recency and title.
///
/// "Since yesterday" has what was eaten yesterday or today and is in
/// neither list, for want of a second day or of room, the newest first, at
/// most [kUsualRecentMax].
///
/// [aroundNow] false: the list is for another day, of which now's clock and
/// yesterday say nothing, so all of it comes in More's order.
UsualList usualMealList(UsualIndex index,
    {required DateTime now,
    required UsualChoicesView choices,
    bool aroundNow = true}) {
  var hidden = 0;
  final around = <UsualMeal>[];
  final more = <UsualMeal>[];
  final once = <UsualMeal>[];
  for (final m in _listable(index, now)) {
    if (m.hiddenIn(choices)) {
      hidden++;
    } else if (aroundNow && m.aroundDays >= kUsualAroundMinDays) {
      around.add(m);
    } else if (m.days90 >= kUsualListMinDays) {
      more.add(m);
    } else {
      once.add(m);
    }
  }
  around.sort((a, b) => a.aroundDays != b.aroundDays
      ? b.aroundDays.compareTo(a.aroundDays)
      : _moreOrder(a, b));
  more.sort(_moreOrder);
  final keepAround = around.take(kUsualListMax).toList();
  final keepMore = more.take(kUsualListMax - keepAround.length).toList();
  final yesterday = usualWindowStart(now, days: 2);
  final recent = [
    ...once,
    ...around.skip(keepAround.length),
    ...more.skip(keepMore.length),
  ].where((m) => aroundNow && m.lastDate.compareTo(yesterday) >= 0).toList()
    ..sort(_recentOrder);
  return UsualList(
      around: keepAround,
      recent: recent.take(kUsualRecentMax).toList(),
      more: keepMore,
      hiddenCount: hidden);
}

/// The hidden meals that would be listed, by title: what the Hidden foods
/// sheet offers to show again (so its count is exactly what it lists).
List<UsualMeal> usualHiddenMeals(UsualIndex index,
        {required DateTime now, required UsualChoicesView choices}) =>
    [
      for (final m in _listable(index, now))
        if (m.hiddenIn(choices)) m,
    ]..sort((a, b) => a.title.compareTo(b.title));

// ─── Log again: the analysis written (spec §4.4) ───────────────────────

num _clamp(num v, num max) => v < 0 ? 0 : (v > max ? max : v);

String? _aiNameOf(Map item) {
  final user = item['user'];
  final v = user is Map ? user['ai_name'] : null;
  return v is String && v.trim().isNotEmpty ? v : null;
}

/// What a re-log keeps of a `user` map that vouches for no number (one
/// without `set`, a void mark, or a mark on an untrusted meal): its count
/// when not 1 and the AI's old name, as the editor writes a mark without
/// `set`. Null when it says neither. No other key is read: whatever else
/// a model or an import put in `user` stays behind.
Map<String, dynamic>? _noSetMark(Map user) {
  final q = user['qty'];
  final aiName = user['ai_name'];
  final out = <String, dynamic>{
    if (q is num && q != 1) 'qty': q,
    if (aiName is String && aiName.trim().isNotEmpty) 'ai_name': aiName,
  };
  return out.isEmpty ? null : out;
}

/// A valid mark as a re-log copies it: its own five keys and no other
/// (the whitelist of [usualLogAnalysis] reaches inside `user`).
Map<String, dynamic> _ownMark(Map user) {
  final q = user['qty'];
  final aiName = user['ai_name'];
  return {
    'set': true,
    'at': user['at'],
    'n': List<Object?>.of(user['n'] as List),
    if (q is num) 'qty': q,
    if (aiName is String && aiName.trim().isNotEmpty) 'ai_name': aiName,
  };
}

/// A stored number as Edit meal loads it (meal_edit_logic.dart
/// _storedNumber), and as a re-log copies it and Use moves the totals by
/// it: a number, or a string that is wholly one (the analyzers store a
/// model's reply as it came, so "350" is a real stored shape, and the
/// meal card shows it), within safeNumber's bounds; else 0.
num _storedNum(Object? v) {
  var n = safeNumberOr(v, null);
  if (n == null && v is String) n = safeNumberOr(num.tryParse(v.trim()), null);
  return n ?? 0;
}

/// [item]'s four numbers as a re-log copies them and Use moves the totals
/// by them ([_storedNum]).
UsualNumbers _storedItemNumbers(Map item) => (
      kcal: _storedNum(item['estimated_calories']),
      p: _storedNum(item['protein_g']),
      c: _storedNum(item['carbs_g']),
      f: _storedNum(item['fat_g']),
    );

/// An item's four numbers as a re-log writes them: inside the editor's
/// bounds.
Map<String, dynamic> _logNumbers(UsualNumbers n) => {
      'estimated_calories': _clamp(n.kcal, kUsualMaxKcal),
      'protein_g': _clamp(n.p, kUsualMaxGrams),
      'carbs_g': _clamp(n.c, kUsualMaxGrams),
      'fat_g': _clamp(n.f, kUsualMaxGrams),
    };

Map<String, dynamic> _logAnalysis(Meal template, UsualIndex index,
    DateTime now) {
  final a = template.analysis;
  final trusted = usualMarksTrusted(template);
  final items = <Map<String, dynamic>>[];
  for (final item in safeFoodItems(a).take(kUsualMaxItems)) {
    final q = usualItemQty(item);
    final unit = cleanUnit(item['unit']);
    final own = _storedItemNumbers(item);
    // The record as an offer reads it: by the row's own name key, the
    // newer of its direct record and its confirmed alias target's. The
    // canonical key (through the alias) is for grouping only: read here,
    // it hid the numbers the user set on the AI's name since the rename.
    final k = usualNameKey(item['name']);
    final r = k == null ? null : index.recordFor(k, excludeMealId: -1)?.record;
    var ownAiName = _aiNameOf(item);
    Object? name = item['name'];
    UsualNumbers numbers = own;
    Map<String, dynamic>? user;
    if (r != null && q == 1 && r._fits(ownAiName ?? item['name'])) {
      // The user's numbers with the user's amount, as Use writes them.
      final atMine = _atAmountOf(r, name, ownAiName, own);
      if (atMine != null) {
        ownAiName ??= cleanShortText(name, 80);
        name = atMine;
      }
      if (r.kcalOnly) {
        // Mixed numbers (the user's kcal, the template's macros): no
        // `set` mark vouches for them.
        numbers = (kcal: r.numbers.kcal, p: own.p, c: own.c, f: own.f);
        if (ownAiName != null) user = {'qty': 1, 'ai_name': ownAiName};
      } else {
        numbers = r.numbers;
        // The row's own old name; else the record's, when this row bears
        // the record's (renamed) name and its key reads through no alias.
        // A row still named by the AI keeps no ai_name, so its key still
        // reads through the alias and the copy stays in its row: another
        // food's old name would make it a renamed row, in another group.
        // Nor does it get one beside which its amount would pass for the
        // user's: here the AI gave it, and it is not the one of [numbers].
        final aiName = ownAiName ??
            (k == r.key &&
                    _canonicalKey(item, index.aliases) == k &&
                    !_ownAmount('$name', r.aiName)
                ? r.aiName
                : null);
        user = {
          'set': true,
          // The record's moment as an instant (UTC), never the text it
          // was read from: a hand-typed meal's `timestamp` has no zone,
          // and copied into a mark it would be read in whatever zone the
          // phone is in later.
          'at': usualStamp(r.at),
          'n': [
            _clamp(r.numbers.kcal, kUsualMaxKcal),
            _clamp(r.numbers.p, kUsualMaxGrams),
            _clamp(r.numbers.c, kUsualMaxGrams),
            _clamp(r.numbers.f, kUsualMaxGrams),
          ],
          'qty': 1,
          'ai_name': ?aiName,
        };
      }
    } else {
      final mark = item['user'];
      if (mark is Map) {
        // The row's own mark stays a mark only on a trusted meal, only
        // while the index reads the row's numbers as the re-log does (a
        // mark over quoted numbers is void there, and a copy must not
        // bring it back), and only while it vouches for the numbers
        // WRITTEN: the editor's bounds may have moved them, and a mark
        // over other numbers is void.
        user = trusted &&
                usualItemNumbers(item) == own &&
                usualMarkValid({..._logNumbers(own), 'user': mark}, now)
            ? _ownMark(mark)
            : _noSetMark(mark);
      }
    }
    items.add({
      // The name as the template has it: a copy keeps full-width
      // punctuation (（约250克）), it does not fold it to ASCII.
      'name': cleanShortText(name, 300, keepWidth: true),
      ..._logNumbers(numbers),
      if (q != 1) 'qty': q,
      if (unit.isNotEmpty) 'unit': unit,
      'user': ?user,
    });
  }
  final desc = cleanShortText(a['meal_description'], 300, keepWidth: true);
  final out = <String, dynamic>{
    'is_food': true,
    'meal_description': desc.isEmpty ? 'Meal' : desc,
    'food_items': items,
  };
  if (items.isEmpty) {
    out['total_calories'] =
        _clamp(_storedNum(a['total_calories']), kUsualMaxKcal).round();
    out['total_protein_g'] =
        roundTenth(_clamp(_storedNum(a['total_protein_g']), kUsualMaxGrams));
    out['total_carbs_g'] =
        roundTenth(_clamp(_storedNum(a['total_carbs_g']), kUsualMaxGrams));
    out['total_fat_g'] =
        roundTenth(_clamp(_storedNum(a['total_fat_g']), kUsualMaxGrams));
  } else {
    num k = 0, p = 0, c = 0, f = 0;
    for (final it in items) {
      k += it['estimated_calories'] as num;
      p += it['protein_g'] as num;
      c += it['carbs_g'] as num;
      f += it['fat_g'] as num;
    }
    out['total_calories'] = k.round();
    out['total_protein_g'] = roundTenth(p);
    out['total_carbs_g'] = roundTenth(c);
    out['total_fat_g'] = roundTenth(f);
  }
  out['logged_again'] = usualStamp(now);
  return out;
}

/// The analysis "Log again" writes for [m] (spec §4.4), and ONLY these
/// keys: is_food, meal_description, food_items (name, the four numbers,
/// qty when not 1, unit when set, user), the four totals (the item sums)
/// and `logged_again` (now, so two same-minute re-logs stay two meals on
/// import). An item whose name key has a record ([UsualIndex.recordFor]:
/// the newer of its own and its confirmed alias target's, as an offer
/// reads it) takes the user's numbers when its count is 1 and the
/// portions agree, with the amount they are for in its name, as Use writes
/// it ([UsualOfferItem.nameAtMine]); otherwise it keeps the template's,
/// read as Edit meal reads them (a numeric string is its number, never 0),
/// with its own mark only from a trusted meal and only while the mark
/// vouches for the numbers as written (the editor's bounds may move them).
/// A row whose name reads through an alias is given no other food's AI
/// name, so the copy stays in its row. Of a row's `user` map only a mark's
/// own parts are copied (set, at, n, qty, ai_name), whatever else it held.
/// Never a photo hash, a capture, an assist block, a published flag, a
/// leftover block, a brand or any other key.
Map<String, dynamic> usualLogAnalysis(UsualMeal m, UsualIndex index,
        {required DateTime now}) =>
    _logAnalysis(m.template, index, now);

// ─── "Logged it already?" (spec §4.3, P12) ─────────────────────────────

/// Words that say how a food is made or served, or how much of it there is.
/// Two foods that have no more than one of them in common are two foods:
/// "Greek salad" after a Greek yogurt, 红烧牛肉面 after 红烧茄子.
final Set<String> _looseModifiers = {
  for (final word in const [
    'black', 'white', 'green', 'red', 'yellow', 'brown', 'dark', 'light', //
    'iced', 'hot', 'cold', 'warm', 'frozen', 'fresh', 'raw', 'dried', //
    'fried', 'stir', 'deep', 'pan', 'grilled', 'baked', 'roast', 'roasted', //
    'steamed', 'boiled', 'braised', 'smoked', 'mashed', 'toasted', //
    'scrambled', 'poached', 'homemade', 'organic', 'plain', 'mixed', //
    'spicy', 'sweet', 'sour', 'salted', 'unsweetened', 'sugar', 'free', //
    'diet', 'zero', 'low', 'fat', 'nonfat', 'whole', 'half', 'mini', //
    'large', 'small', 'medium', 'big', 'cup', 'bowl', 'glass', 'bottle', //
    'can', 'plate', 'slice', 'piece', 'serving', 'pack', 'side', //
    'greek', 'french', 'chinese', 'japanese', 'korean', 'thai', 'indian', //
    'italian', 'mexican', 'american', 'style',
  ])
    ...usualNameTokens(word),
};

/// The same in Chinese: ways to cook, sweetness and fat, and amounts (一碗,
/// 半份, 大杯).
final RegExp _looseModifiersZh = RegExp('红烧|清炒|爆炒|干煸|水煮|凉拌|清蒸|香煎|油炸|'
    '炭烤|白灼|麻辣|香辣|酸辣|糖醋|蒜蓉|无糖|低糖|少糖|低脂|脱脂|全脂|全麦|'
    '[一二两三四五六七八九十半几][个碗杯份盘片块根只包瓶勺袋颗串]|[大中小][碗杯份盘]');

/// One food by two names, for [usualLooselyShares] only.
const Map<String, String> _looseSameZh = {
  '西红柿': '番茄',
  '鸡蛋': '蛋',
  '马铃薯': '土豆',
};

/// One food of a meal as [usualLooselyShares] reads it: its tokens, and of
/// those what can name the food. [words] are the Latin ones, [pairs] the
/// Chinese characters that stand side by side.
class _LooseFood {
  _LooseFood(String name, Object? kcal)
      : tokens = usualNameTokens(name),
        kcal = max(0, safeNumber(kcal)) {
    for (final t in tokens) {
      if (_isCjkToken(t) || _latinLetters(t) < 3) continue;
      if (!_looseModifiers.contains(t)) words.add(t == 'oatmeal' ? 'oat' : t);
    }
    var cut = nfkcLite(name).replaceAll(assistMeasureRe, ' ');
    for (final MapEntry(:key, :value) in _looseSameZh.entries) {
      cut = cut.replaceAll(key, value);
    }
    String? before;
    for (final rune in cut.replaceAll(_looseModifiersZh, ' ').runes) {
      final c = String.fromCharCode(rune);
      final counts = _isCjkToken(c) && !_stopTokens.contains(c);
      if (counts && before != null) pairs.add('$before$c');
      before = counts ? c : null;
    }
  }

  final Set<String> tokens;
  final num kcal;
  final Set<String> words = {};
  final Set<String> pairs = {};

  bool sharesWith(_LooseFood other) =>
      tokens.containsAll(other.tokens) ||
      other.tokens.containsAll(tokens) ||
      pairs.any(other.pairs.contains) ||
      words.any((x) => other.words.any((y) => _sameWord(x, y)));

  /// Equal, or the longer one ends with the other: a blueberry is a berry.
  /// One that begins with it is another food (ham and hamburger, egg and
  /// eggplant), and three letters at the end say nothing (ice and rice).
  static bool _sameWord(String x, String y) =>
      x == y ||
      min(x.length, y.length) > 3 && (x.endsWith(y) || y.endsWith(x));
}

List<_LooseFood> _looseFoods(Map<String, dynamic> analysis) {
  final items = safeFoodItems(analysis);
  return [
    for (final (name, kcal) in items.isEmpty
        ? [(analysis['meal_description'], analysis['total_calories'])]
        : [for (final it in items) (it['name'], it['estimated_calories'])])
      if (name is String && usualNameTokens(name).isNotEmpty)
        _LooseFood(name, kcal),
  ];
}

/// Whether the foods that are [shared] carry at least half of the calories
/// of [foods], or are half of the foods when no calories are known.
bool _halfShared(List<_LooseFood> foods, List<bool> shared) {
  num all = 0, both = 0;
  for (final (i, food) in foods.indexed) {
    all += food.kcal;
    if (shared[i]) both += food.kcal;
  }
  return all > 0
      ? both * 2 >= all
      : shared.where((s) => s).length * 2 >= foods.length;
}

/// Whether two meals LOOSELY are one, for the "Log it again?" check only: a
/// false yes costs one tap, and too many of them teach the user to tap
/// without reading.
///
/// Two foods are taken for one when a word that names a food is in both (or
/// ends one of the other: berry, blueberry), or two Chinese characters side
/// by side are, or when all tokens of one are the other's. Words such as
/// "iced" or 红烧 name none ([_looseModifiers]). Tokens are
/// [usualNameTokens], so reworded names ("Steel-cut oats with berries",
/// "Blueberry oatmeal") still meet.
///
/// Of meals with several foods, every food of one is in the other, or what
/// they share is at least half of each: a bowl of rice beside two different
/// dishes does not make them one meal.
bool usualLooselyShares(Map<String, dynamic> a, Map<String, dynamic> b) {
  final xs = _looseFoods(a);
  final ys = _looseFoods(b);
  final ofA = [for (final x in xs) ys.any(x.sharesWith)];
  final ofB = [for (final y in ys) xs.any(y.sharesWith)];
  if (!ofA.contains(true)) return false;
  if (!ofA.contains(false) || !ofB.contains(false)) return true;
  return _halfShared(xs, ofA) && _halfShared(ys, ofB);
}
