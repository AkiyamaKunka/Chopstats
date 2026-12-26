/// The portion a food's name states: 140 g in "Grilled chicken (~140 g)",
/// 2 slices in "Toast (2 slices)", 200 克 in "米饭（约200克）". Every meal's
/// portions live in the names (the AI is told to write them there), so Edit
/// meal's Portion field shows what [readNamePortion] finds and writes the
/// one typed there back with [rewriteNamePortion]. A name with no amount is
/// one serving, so every food has a portion to change.
///
/// Pure, never throws, and reads a name in one pass however long or broken
/// it is.
library;

import 'dart:math' show max;

import 'coerce.dart' show nfkcLite;

/// What an amount measures. In the order a name is read: "(1 large, ~50 g)"
/// is 50 g.
enum PortionKind { mass, volume, count }

/// The amount of a food ([readNamePortion]).
final class NamePortion {
  const NamePortion(this.value, this.kind, this.unit,
      {required this.text, this.implied = false});

  /// 140 for "(~140 g)", 0.5 for "(1/2 cup)".
  final double value;
  final PortionKind kind;

  /// What is counted, as the name writes it: "g", "克", "slices", "个鸡蛋";
  /// "" for "(10)".
  final String unit;

  /// [value] as a field shows it: "140", "1200" for "(1,200 g)", "0.33"
  /// for "(1/3 cup)".
  final String text;

  /// The name states no amount: this is one serving.
  final bool implied;

  @override
  String toString() => 'NamePortion($text $unit, ${kind.name}'
      '${implied ? ', implied' : ''})';
}

/// The portion [name] states.
///
/// It is read from the last bracket that holds an amount: "(~220 g)" in
/// "Burger (~220 g) (no bun)". With none, from a weight or a volume at the
/// very end: "Coke 330ml", "米饭200克". Of several amounts in one bracket a
/// weight is shown before a volume, and a volume before a count.
///
/// A number is no amount as part of a word (7up, B12, Omega-3, #5), as a
/// percent, an energy, a length, a temperature, a time or a price, as how
/// sweet, how done or how hot the food is (5分糖, 7分熟, 3级辣), as a ratio
/// or a size grade (80/20, 21/25), as a range ("100-150 g" says no one
/// amount), before a nutrient ("20 g protein"), as what one of those is
/// counted for ("60 kcal/100 g"), and as 0.
NamePortion readNamePortion(String name) {
  final read = _read(name);
  if (read == null) {
    return NamePortion(1, PortionKind.count,
        _han.hasMatch(name) ? _servingZh : _serving,
        text: '1', implied: true);
  }
  final a = read.shown;
  return NamePortion(a.value, a.kind, a.unit, text: a.text);
}

/// The amounts of [name] that move with its portion, in the order they
/// stand: 1 large and 50 g for "(1 large, ~50 g)". None for a name that
/// states no amount.
List<NamePortion> readNamePortions(String name) => [
      for (final a in _read(name)?.moving ?? const <_Amount>[])
        NamePortion(a.value, a.kind, a.unit, text: a.text),
    ];

/// [name] with its portion at [to]: "(~140 g)" at 200 is "(~200 g)".
///
/// Every amount of the bracket moves along ("(1 large, ~50 g)" at 25 is
/// "(0.5 large, ~25 g)"), but not the size of one of several ("(2 slices,
/// ~15 g each)" at 4 is "(4 slices, ~15 g each)"). [each] gives them all,
/// where they are known ([readNamePortions]): 2 and 100 for a "(1 large,
/// ~55 g)", which would be "(1.82 large, ~100 g)". A name with no amount
/// gets one: "Fries (large)" at 0.5 is "Fries (large) (0.5 serving)", in
/// the name's own language, as it is stored with the meal and read back.
/// Always in digits: usual foods knows a food by its name without the
/// brackets that hold a digit (usualNameKey), so a "½" would make it
/// another food.
///
/// The portion the name already states comes back as the name itself, in
/// its own writing ("1,200 g", "1/2 cup"). So does a [to] that is no
/// amount, and a blank name.
String rewriteNamePortion(String name, num to, {List<num>? each}) {
  if (!to.isFinite || to < leastPortion || to >= _most) return name;
  final typed = _digits(to, 4);
  final read = _read(name);
  if (read == null) {
    if (typed == '1' || name.trim().isEmpty) return name;
    return _han.hasMatch(name)
        ? '${name.trimRight()}（$typed$_servingZh）'
        : '${name.trimRight()} ($typed $_serving${to > 1 ? 's' : ''})';
  }
  final shown = read.shown;
  if (to == shown.value || typed == shown.text) return name;
  final known = each?.length == read.moving.length ? each : null;
  final out = StringBuffer();
  var kept = 0;
  for (final (i, a) in read.moving.indexed) {
    final text = identical(a, shown)
        ? typed
        : known != null
            ? _digits(max(known[i], leastPortion), 4)
            : _along(a.value * (to / shown.value), a.unit);
    out
      ..write(name.substring(kept, a.start))
      ..write(text)
      ..write(a.kind == PortionKind.count
          ? _counted(a.words, a.value, num.parse(text))
          : a.words);
    kept = a.end;
  }
  return (out..write(name.substring(kept))).toString();
}

/// [name] as a list shows it, the food on one line and its portion on the
/// next: "Grilled chicken" and "~140 g" for "Grilled chicken (~140 g)".
///
/// The portion is the bracket the amount stands in, whole and as it is
/// written ("1 large, ~50 g"), or the amount at the end of a name without
/// one ("330ml"). Together the two say all the name says, but for a comma
/// between them. The name stays whole, with no portion, when it states no
/// amount, when a bare number is all there is ("Dumplings (10)": a "10"
/// alone says nothing), and when nothing would be left of the food.
({String food, String portion}) splitNamePortion(String name) {
  final whole = (food: name, portion: '');
  final read = _read(name);
  if (read == null) return whole;
  final text = _folded(name);
  final amount = read.shown;
  var food = '', portion = '';
  for (final (start, end) in _brackets(text)) {
    if (amount.start < start || amount.start >= end) continue;
    if (num.tryParse(text.substring(start, end).trim()) != null) return whole;
    portion = name.substring(start, end);
    food = name.substring(0, start - 1).trimRight() + name.substring(end + 1);
  }
  if (portion.isEmpty) {
    // "~", "约" and a bracket cut short belong to the amount after them.
    var start = amount.start;
    while (start > 0 && _beforeAmount.contains(text[start - 1])) {
      start--;
    }
    if (start > 0 && text.startsWith('大约', start - 1)) start--;
    portion = name.substring(start).replaceFirst(_opened, '');
    while (start > 0 && _afterFood.contains(text[start - 1])) {
      start--;
    }
    food = name.substring(0, start);
  }
  food = food.trim();
  return food.isEmpty ? whole : (food: food, portion: portion.trim());
}

/// What may stand between a food and the amount at the end of its name:
/// right before the amount, and right after the food.
const String _beforeAmount = ' ~≈约([【';
const String _afterFood = ' ,;:、';
final RegExp _opened = RegExp(r'^[\s(\[【（]+');

/// One serving, for a name that states no amount. Stored with the meal, so
/// in the name's language and not the app's.
const String _serving = 'serving';
const String _servingZh = '份';

final RegExp _han = RegExp('[\u3400-\u9fff\uf900-\ufaff]');

/// An amount under this is none, and one of [_most] or more is not written:
/// neither would be read back.
const double leastPortion = 0.01;
const double _most = 10000000;

/// One amount of a name.
class _Amount {
  _Amount(this.start, this.after, this.end, this.value, this.text, this.kind,
      this.words)
      : unit = words.replaceFirst(_joiner, '').trim();

  /// Where it stands in the name: its number, up to [after], and its words,
  /// up to [end].
  final int start;
  final int after;
  final int end;
  final double value;
  final String text;
  final PortionKind kind;

  /// What the name writes right after the number: " g", " slices", "个鸡蛋".
  /// Not the half after them, which [value] holds: "碗" of "1碗半".
  final String words;

  /// [words] as shown beside the number.
  String unit;

  /// The size of one of several: the 15 g of "2 slices, ~15 g each".
  bool size = false;

  static final RegExp _joiner = RegExp(r'^\s*-');
}

/// The amounts of [name] that move together and the one shown; null when it
/// states none.
({List<_Amount> moving, _Amount shown})? _read(String name) {
  final text = _folded(name);
  final brackets = _brackets(text);
  for (final (start, end) in brackets.reversed) {
    final found = _amountsIn(name, text, start, end);
    if (found.isEmpty) continue;
    // The size of one is the amount only where the bracket holds nothing
    // else: "（250毫升/盒）".
    var moving = [
      for (final a in found)
        if (!a.size) a
    ];
    if (moving.isEmpty) {
      moving = [
        for (final a in found)
          if (a.kind == PortionKind.count) a
      ];
    }
    if (moving.isEmpty) moving = found;
    for (final kind in PortionKind.values) {
      for (final a in moving) {
        if (a.kind == kind) return (moving: moving, shown: a);
      }
    }
  }
  final after = brackets.isEmpty ? 0 : brackets.last.$2 + 1;
  final last = _amountsIn(name, text, after, text.length).lastOrNull;
  if (last == null ||
      last.kind == PortionKind.count ||
      text.substring(last.end).trim().isNotEmpty) {
    return null;
  }
  return (moving: [last], shown: last);
}

/// [name] with the full-width characters as the half-width ones the
/// patterns below read ("（约２００克）" is "(约200克)"), one code unit for
/// one: a place in it is that place in [name].
String _folded(String name) {
  final out = StringBuffer();
  for (final unit in name.codeUnits) {
    final folded = unit < 0x80 ? '' : nfkcLite(String.fromCharCode(unit));
    out.writeCharCode(folded.length == 1 ? folded.codeUnitAt(0) : unit);
  }
  return out.toString();
}

/// The insides of the bracket pairs of [text] in order, a pair inside
/// another as part of it. A bracket with no partner is plain text.
List<(int, int)> _brackets(String text) {
  const partner = {'(': ')', '[': ']', '【': '】'};
  final open = <(int, String)>[];
  final pairs = <(int, int)>[];
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    final close = partner[c];
    if (close != null) {
      open.add((i + 1, close));
    } else if (open.isNotEmpty && open.last.$2 == c) {
      final start = open.removeLast().$1;
      while (pairs.isNotEmpty && pairs.last.$1 > start) {
        pairs.removeLast();
      }
      pairs.add((start, i));
    }
  }
  return pairs;
}

/// The amounts in [text] (the folded [name]) from [from] to [to], in order.
List<_Amount> _amountsIn(String name, String text, int from, int to) {
  final found = <_Amount>[];
  // The amount before this place, with no comma between; whether "each"
  // stands in this part, and a "×" right before the next number; and where
  // the number stands that an energy or a price is counted for.
  _Amount? before;
  var each = false;
  var times = false;
  var base = -1;
  for (var i = from; i < to;) {
    final number = _number.matchAsPrefix(text, i) as RegExpMatch?;
    if (number == null) {
      if (_partEnd.matchAsPrefix(text, i) != null) {
        before = null;
        each = times = false;
      } else if (_each.matchAsPrefix(text, i) != null) {
        each = true;
        before?.size = true;
      } else if (_times.matchAsPrefix(text, i) != null) {
        times = before != null;
      } else if (before != null &&
          i - before.end <= 2 &&
          _perOne.matchAsPrefix(text, i) != null) {
        before.size = true;
      }
      i++;
      continue;
    }
    final end = number.end;
    final measure =
        _volume.matchAsPrefix(text, end) ?? _mass.matchAsPrefix(text, end);
    final range = _range.matchAsPrefix(text, measure?.end ?? end) ??
        _andPart.matchAsPrefix(text, end);
    if (range != null) {
      i = range.end;
      continue;
    }
    i = measure?.end ?? end;
    final label = _notFood.matchAsPrefix(text, end) as RegExpMatch?;
    final nutrient =
        measure == null ? null : _nutrient.matchAsPrefix(text, measure.end);
    final counted =
        nutrient ?? (label?.namedGroup('per') == null ? null : label);
    if (counted != null) {
      base = _slash.matchAsPrefix(text, counted.end)?.end ?? base;
    }
    var value = _valueOf(number);
    if (value == null ||
        !value.isFinite ||
        value < leastPortion ||
        number.start == base ||
        label != null ||
        nutrient != null ||
        (measure == null &&
            _word.matchAsPrefix(text, end) != null &&
            _countWord.matchAsPrefix(text, end) == null)) {
      continue;
    }
    var last = measure == null ? text.indexOf(_wordsEnd, end) : measure.end;
    if (last < 0 || last > to) last = to;
    var words = name.substring(end, last);
    final half = _andHalf.matchAsPrefix(text, end) as RegExpMatch?;
    if (half != null) {
      if (value != value.roundToDouble()) continue;
      value += 0.5;
      words = name.substring(end, end + half.group(1)!.length);
      last = half.end;
    }
    final amount = _Amount(
        number.start,
        end,
        last,
        value,
        _digits(value, _isFraction(number) ? 2 : 4),
        measure == null
            ? PortionKind.count
            : identical(measure.pattern, _volume)
                ? PortionKind.volume
                : PortionKind.mass,
        words)
      ..size = each;
    // "2 × 100 g", "100 g × 2": the count moves, the weight is one's size.
    if (times && before != null) {
      if (before.kind != PortionKind.count &&
          amount.kind == PortionKind.count) {
        before.size = true;
      } else {
        amount.size = true;
        before.unit = name.substring(before.after, amount.end).trim();
      }
    }
    times = false;
    before = amount;
    found.add(amount);
  }
  return found;
}

/// What a matched [_number] is worth. Null for two numbers that only look
/// like a fraction: a ratio (80/20 beef) or a size grade (21/25 shrimp).
double? _valueOf(RegExpMatch m) {
  if (!_isFraction(m)) {
    final plain = m.namedGroup('plain')!;
    final value = double.parse(_thousands.hasMatch(plain)
        ? plain.replaceAll(',', '')
        : plain.replaceFirst(',', '.'));
    return m.namedGroup('half') == null ? value : value + 0.5;
  }
  final whole = m.namedGroup('whole') ?? m.namedGroup('units');
  final vulgar = _vulgar[m.namedGroup('vulgar')];
  if (vulgar != null) return int.parse(whole ?? '0') + vulgar;
  final top = int.parse(m.namedGroup('top')!);
  final bottom = int.parse(m.namedGroup('bottom')!);
  if (whole == null && (top >= bottom || bottom > _leastPart)) return null;
  return int.parse(whole ?? '0') + top / bottom;
}

/// Whether [m] writes its number with a fraction, shown to two decimals.
bool _isFraction(RegExpMatch m) => m.namedGroup('plain') == null;

/// The smallest part a food is cut into: "1/16 of a cake".
const int _leastPart = 16;

/// [v] in digits, to [places] decimals at most.
String _digits(num v, int places) {
  final s = v.toStringAsFixed(places);
  return s.contains('.') ? s.replaceFirst(_endZeros, '') : s;
}

/// An amount written along with the one typed: grams and millilitres whole
/// from 10 up and to 0.1 below, anything else to 0.01, and never 0.
String _along(double v, String unit) {
  if (!_smallUnit.hasMatch(unit)) return _digits(max(v, 0.01), 2);
  return v < 10 ? _digits(max(v, 0.1), 1) : _digits(v, 0);
}

/// [words] after a count that went from [was] to [now], its English noun
/// made singular or plural when the count crossed 1.
String _counted(String words, num was, num now) {
  if ((was > 1) == (now > 1)) return words;
  return words.replaceFirstMapped(_noun, (m) {
    final noun = m.group(1)!;
    if (now <= 1) return noun;
    return noun + (noun.endsWith('ss') ? 'es' : 's');
  });
}

// ── The patterns, read on the folded name. Those tried at every place of it
// repeat up to a bound only, so each place costs the same. ──

const Map<String, double> _vulgar = {
  '½': 1 / 2, '¼': 1 / 4, '¾': 3 / 4, '⅓': 1 / 3, '⅔': 2 / 3, //
  '⅛': 1 / 8, '⅜': 3 / 8, '⅝': 5 / 8, '⅞': 7 / 8,
};

/// The characters a number is written with, but its separators.
const String _numerals = '0-9½¼¾⅓⅔⅛⅜⅝⅞';
const String _digit = '[$_numerals]';

/// 140, 1,200, 13.7, 12,5, 1/2, 1 1/2, 1 and 1/2, ½, 1½, 1 and a half; not
/// touching a letter, a digit or a sign that makes a name, a price, a ratio
/// or a negative number of it (B12, #5, $5, 1:1, Omega-3), nor next to
/// another number ("1 200"). Only the x of "x2" may stand before it, and a
/// comma or a slash that no digit stands before: "，200克" in Chinese, which
/// writes no space there, and "4 oz/113 g".
final RegExp _number = RegExp(
  '(?<!$_digit(?: {1,2}|[:,/])?|' r'[a-wyz.#$€£¥￥第\-−‐‑]|[a-z]x)'
  r'(?:(?:(?<whole>\d{1,3})(?: {1,2}(?:and|&))? {1,2})?'
  r'(?<top>\d{1,2})/(?<bottom>\d{1,2})'
  r'|(?:(?<units>\d{1,3})(?: ?| {1,2}(?:and|&) {1,2}))?'
  r'(?<vulgar>[½¼¾⅓⅔⅛⅜⅝⅞])'
  r'|(?<plain>[1-9]\d{0,2}(?:,\d{3}){1,2}(?:\.\d{1,4})?'
  r'|\d{1,7}(?:[.,]\d{1,4})?)'
  r'(?<half> {1,2}and(?: {1,2}a)? {1,2}half(?![a-z\-]))?)'
  '(?! {0,2}$_digit|/$_digit|' r'[.,]\d)',
  caseSensitive: false,
);
final RegExp _thousands = RegExp(r'^\d+(?:,\d{3})+(?:\.|$)');
final RegExp _endZeros = RegExp(r'\.?0+$');

/// The rest of a range after its first number: "-150", " to 3", "到150".
final RegExp _range = RegExp(
  r'\s{0,2}(?:[-‐‑–—−~〜至到]|to(?![a-z]))\s{0,2}'
  '$_digit(?:$_digit|[.,/]){0,9}',
  caseSensitive: false,
);

/// A part after a number that [_number] took without it: the second half of
/// "½ and ½". Such a sum is no one amount either: at 3 it would say 3½.
final RegExp _andPart = RegExp(
  r' {1,2}(?:and|&) {1,2}(?:[½¼¾⅓⅔⅛⅜⅝⅞]|\d{1,2}/\d{1,2}'
  r'|(?:a {1,2})?half(?![a-z\-]))',
  caseSensitive: false,
);

/// After a number, what makes it no amount of food. An energy or a price
/// (`per`) can be counted for an amount: "60 kcal/100 g".
final RegExp _notFood = RegExp(
  r'\s{0,2}-?\s{0,2}(?:(?<per>千卡|大卡|卡|千焦|元'
  r'|(?:k?cals?|calories?|kj)(?![a-z]))'
  r'|%|["”″°℃℉]|厘米|毫米|英?寸|度|号'
  r'|分[糖甜熟辣钟]|成熟|级辣|小时|个月|[天周年种]'
  r'|(?:percent|inch(?:es)?|in|cm|mm|min(?:ute)?s?|hours?|hrs?|days?'
  r'|weeks?|months?|years?|kinds?|types?)(?![a-z]))'
  '|:$_digit',
  caseSensitive: false,
);
final RegExp _slash = RegExp(r'\s{0,2}/\s{0,2}');

/// What Chinese counts food by.
const String _counters = '个只片块碗杯盒包袋根条支枚颗粒串张瓶罐听盘勺匙份'
    '卷段节瓣壶笼把';

/// After a whole number, what it counts and a half more of it: "碗" and "半"
/// in "1碗半". Not a 半 that belongs to another word: "1杯半糖" is one cup,
/// half as sweet, and "1碗的一半" half a bowl.
final RegExp _andHalf = RegExp(
  '(\\s{0,2}[大中小公人汤茶]?[$_counters斤两升])半'
  '(?=\\s{0,2}(?:\$|[$_stops]))',
);

final RegExp _volume = RegExp(
  r'\s{0,2}-?(?:毫升|升|(?:fl\.?\s{0,2}oz|fluid\s{1,2}ounces?'
  r'|millilit(?:er|re)s?|ml|lit(?:er|re)s?|l)(?![a-z]))',
  caseSensitive: false,
);
final RegExp _mass = RegExp(
  r'\s{0,2}-?(?:千克|公斤|克|斤|两'
  r'|(?:kilograms?|kgs?|grams?|gr|g|ounces?|oz|pounds?|lbs?)(?![a-z]))',
  caseSensitive: false,
);
final RegExp _smallUnit =
    RegExp(r'^(?:g|gr|grams?|克|ml|毫升)$', caseSensitive: false);

/// After a weight, what makes it the weight of a nutrient in the food:
/// "20 g protein" (but not "20 g protein powder").
final RegExp _nutrient = RegExp(
  r'\s{0,2}(?:of\s)?(?:protein|carbs?|fat|sugars?|fib(?:er|re)'
  r'|蛋白质?|碳水|脂肪|膳食纤维)\s{0,2}(?=[,;/)\]】]|$)',
  caseSensitive: false,
);

/// A word touching a number: only one that is counted leaves it an amount
/// (6pcs, 2x, 6-piece; not 7up or 5-spice).
final RegExp _word = RegExp('-?[a-z]', caseSensitive: false);
final RegExp _countWord = RegExp(
  r'-?(?:x|ct|pcs?|pieces?|slices?|cups?|tbsps?|tsps?|eggs?|servings?)'
  r'(?![a-z])',
  caseSensitive: false,
);

/// Where what is counted ends: "slices" in "2 slices, ~60 g".
const String _stops = r',;:、。()\[\]【】/+&~≈=·约每共和加';
final RegExp _wordsEnd = RegExp(
  '$_digit|[$_stops]'
  r'|\s{1,2}(?:and|or|plus|about|approx|with|for|each|apiece|per)(?![a-z])',
  caseSensitive: false,
);

/// Where a part of a bracket ends.
final RegExp _partEnd = RegExp(r'[,;:、。()\[\]【】+&]');

/// What makes the amount before or after it the size of one: 每, "each",
/// "per slice".
final RegExp _each = RegExp(
  r'每|(?<![a-z])(?:each|apiece|per)(?![a-z])',
  caseSensitive: false,
);

/// Right after an amount, what makes it the size of one: "/盒", "/slice".
/// Any other slash stands between two ways to say the amount ("1碗/约200克")
/// or between two foods ("~220 g turkey/cheese").
final RegExp _perOne = RegExp(
  '/\\s{0,2}(?:[$_counters人]'
  r'|(?:slice|piece|pc|serving|cup|glass|bowl|can|bottle|pack|packet'
  r'|package|box|bag|bar|scoop|stick|egg|unit|person|tbsp|tsp)'
  r's?(?![a-z]))',
  caseSensitive: false,
);
final RegExp _times = RegExp(
  r'[×✕*]|(?<![a-z])x(?=\s{0,2}' '$_digit)',
  caseSensitive: false,
);

/// The nouns whose plural the count changes, up to where their "s" stands: a
/// measure right after the number ("2 slices of bread"), or the last word
/// counted ("1 large egg", but not "1 egg roll").
final RegExp _noun = RegExp(
  r'^(\s*(?:slice|piece|pc|cup|glass|bowl|can|bottle|scoop|serving'
  r'|(?:[a-z]{1,20} ){0,2}(?:slice|piece|egg|bar|wing|nugget)'
  r'(?=s?\s*$)))(?:e?s)?(?![a-z])',
  caseSensitive: false,
);
