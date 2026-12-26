/// Search meals (History): which logged meals hold every word typed, and
/// which of a meal's names say so. Pure; the names are read by
/// [MealsDao.mealNames].
///
/// A name comes from a model, a person or an import, in any language, so it
/// is not compared as it is written ([_folded]): lower case, accents off,
/// full-width letters and digits as plain ones, "&" as "and", no apostrophes,
/// and one space for whatever else stands between two words. A Chinese
/// character is a word of its own, so 牛肉 is found inside 红烧牛肉面. The items
/// of a list are on a line each, so 鸡蛋 is not found in 炸鸡、蛋挞. An English
/// plural and its singular find each other ([_Word]). Letters inside another
/// word find it too, as a word half typed must; [MealQuery.names] tells the
/// two apart.
library;

import 'chain_match.dart' show chainTokens;
import 'coerce.dart' show parseClock;

/// One food meal as Search lists it and looks through it. Its names are made
/// comparable once, here: a letter typed then only compares.
final class MealName {
  MealName({
    required this.id,
    required this.date,
    required this.time,
    required this.title,
    this.otherNames = const [],
    this.kcal,
  })  : _comparable = _lines([title, ...otherNames]),
        _minute = switch (parseClock(time)) {
          final clock? => clock.hour * 60 + clock.minute,
          null => -1,
        };

  final int id;

  /// As stored: an import can leave text here that is no date, or no time.
  final String date;
  final String time;

  /// The meal's own name, '' when it has none.
  final String title;

  /// What else it is found by: the names of its foods, then its restaurant
  /// chain's (English and Chinese) while that chain's published numbers are
  /// in use, then the restaurant and the brands its photo named.
  final List<String> otherNames;

  /// Its calories as they are stored: a number, or the text a model or an
  /// import left there. Null when there is nothing.
  final Object? kcal;

  /// Every name as it is compared, each on a line of its own, so that no word
  /// is found across two.
  final String _comparable;

  /// The minute of its day it was eaten in, below zero when [time] tells
  /// none.
  final int _minute;

  /// Sorts meals newest first: by day, then by the clock. One without a clock
  /// is its day's last, and of two at one minute the one added later leads.
  static int newestFirst(MealName a, MealName b) {
    final byDay = b.date.compareTo(a.date);
    if (byDay != 0) return byDay;
    final byClock = b._minute.compareTo(a._minute);
    return byClock != 0 ? byClock : b.id.compareTo(a.id);
  }
}

/// What is typed in the search field, as the words a meal must have.
final class MealQuery {
  factory MealQuery(String typed) {
    final all = [
      for (final word in typed.split(_between))
        if (_says.hasMatch(word)) _folded(word),
    ];
    // "Chicken with rice" is called "Chicken rice" as well.
    final telling = [
      for (final word in all)
        if (word != 'and' && word != 'with') word,
    ];
    final words = telling.isEmpty ? all : telling;
    return MealQuery._(
      [for (final word in words) _Word(word)],
      words.length > 1 && words.every(_Word.isLatin)
          ? _Word(words.join())
          : null,
    );
  }
  MealQuery._(this._words, this._asOne);

  final List<_Word> _words;

  /// What is typed as one word: "hot dog" is "Hotdog" too.
  final _Word? _asOne;

  /// Spaces, and what stands between the items of a list.
  static final RegExp _between = RegExp('[\\s$_listMarks]+');

  /// Nothing is asked for: every meal matches.
  bool get isEmpty => _words.isEmpty;

  /// Whether each word is in one of the names of [meal], alone or as a part
  /// of a longer word.
  bool matches(MealName meal) =>
      _words.every((word) => word.isIn(meal._comparable));

  /// Whether each word is one in [meal]'s names, not only letters of another:
  /// "egg" in "Fried eggs", not in "Eggplant". While a word is being typed
  /// there may be no such meal.
  bool names(MealName meal) =>
      _words.every((word) => word.isNamedIn(meal._comparable)) ||
      (_asOne?.isNamedIn(meal._comparable) ?? false);

  /// Whether each word can be read in one of [names]: what a row shows of a
  /// meal's.
  bool isIn(Iterable<String> names) {
    final lines = _lines(names);
    return _words.every((word) => word.isIn(lines));
  }

  /// Why [meal] matches, where its title does not say it: the other names
  /// that hold the words the title lacks, each word by the first that does.
  /// Of a title that is cut, [shown] is the part that can be seen.
  List<String> why(MealName meal, {String? shown}) {
    final title = _folded(shown ?? meal.title);
    final lacking = _words.where((word) => !word.isIn(title)).toList();
    final names = <String>[];
    for (final name in meal.otherNames) {
      if (lacking.isEmpty) break;
      final folded = _folded(name);
      final before = lacking.length;
      lacking.removeWhere((word) => word.isIn(folded));
      if (lacking.length < before) names.add(name);
    }
    return names;
  }
}

/// One word typed, as it is compared. People type "eggs" and the meal is
/// called "Fried egg", or "strawberry" and it is "Strawberries": an English
/// word is found in its other number too, there only where a word ends with
/// it, so "eggs" does not find "Eggplant", nor "peas" "Peanut butter". A short
/// one is a whole word there: "nuts" finds no donut, "apples" no pineapple;
/// those of [_joined] end longer names of the same food, so "cakes" finds a
/// cheesecake. A space more or less is no other word: "hotdog", "Hot dog".
final class _Word {
  _Word(this._text) : _named = isLatin(_text) ? _nameOf(_text) : null;

  final String _text;

  /// Finds the word as the name of a food, in either number. Null where a
  /// part of a word cannot be told from a word (Chinese, an emoji).
  final RegExp? _named;

  bool isIn(String names) => names.contains(_text) || isNamedIn(names);

  /// Whether a word of [names] is this one, and does not only have its
  /// letters: "egg" is in "Eggplant" and in "Veggie burger".
  bool isNamedIn(String names) =>
      _named?.hasMatch(names) ?? names.contains(_text);

  static final RegExp _latin = RegExp(r'^[a-z0-9]+$');
  static bool isLatin(String word) => _latin.hasMatch(word);

  /// Four letters or more: a plural in one s ("swiss" is none), and a
  /// singular whose plural changes its end ("cherry", not "turkey").
  static final RegExp _plural = RegExp(r'^[a-z]{2,}[a-rt-z]s$');
  static final RegExp _endsInY = RegExp(r'^[a-z]{2,}[b-df-hj-np-tv-z]y$');

  /// The longest name that is found only as a word of its own, unless it is
  /// one of [_joined].
  static const int _short = 5;

  /// Short names that end longer ones of the same food: cheesecake,
  /// watermelon, chickpea. Not "nut" (donut), "apple" (pineapple), "oat"
  /// (goat), "ham" (graham) or "rice" (licorice).
  static const Set<String> _joined = {
    'ball', 'bean', 'berry', 'bread', 'cake', 'chop', 'corn', 'cream', //
    'dog', 'fish', 'fruit', 'loaf', 'melon', 'milk', 'pea', 'pie', 'roll',
    'sauce', 'shake', 'steak', 'stick',
  };

  static RegExp _nameOf(String word) {
    String less(int letters) => word.substring(0, word.length - letters);
    final names = [
      word,
      if (_plural.hasMatch(word)) ...[
        less(1),
        if (word.length > 4 && word.endsWith('es')) less(2),
        // "berries" finds a strawberry. Not "fries": it would find every stir-fry.
        if (word.length > 5 && word.endsWith('ies')) '${less(3)}y',
        if (word.length > 5 && word.endsWith('ves')) '${less(3)}f',
      ],
      // A leaf, a loaf, half: not beef.
      if (word.length > 3 && (word.endsWith('af') || word.endsWith('lf')))
        '${less(1)}ves',
      if (_endsInY.hasMatch(word)) '${less(1)}ies',
    ];
    // In one word or, from where a word begins, in two.
    String find(String name) =>
        name.length <= _short && !_joined.contains(name)
            ? _begins + name.split('').join(' ?')
            : '$name|$_begins${name.split('').join(' ?')}';
    // Every form begins with the word's first letter. Asked for it first, a
    // place where none can begin costs little: this runs for each meal of
    // the log at each letter typed.
    return RegExp('(?=${word[0]})'
        '(?:${names.map(find).join('|')})(?:e?s)?(?![a-z0-9])');
  }

  static const String _begins = '(?<![a-z0-9])';
}

/// What stands between the items of an English or a Chinese list, or of one
/// with an item on each line.
const String _listMarks = ',，、;；\n';

/// A letter, a digit or an emoji; not ®, ™ and ©, which are symbols to Unicode
/// as an emoji is. A word without any, a "-" or "&" typed on its own, is no
/// word.
final RegExp _says = RegExp(r'(?![®™℠©])[\p{L}\p{N}\p{So}]', unicode: true);

/// [names] as they are compared, each on a line of its own.
String _lines(Iterable<String> names) => names.map(_folded).join('\n');

/// [text] as it is compared (see the library doc).
String _folded(String text) {
  final out = StringBuffer();
  var gap = false;
  for (final rune in text.runes) {
    final (:folded, :apart) = _folds[rune] ??= _foldOf(rune);
    if (apart) gap = true;
    if (folded.isEmpty) continue;
    if (gap && out.isNotEmpty) out.write(' ');
    out.write(folded);
    gap = apart;
  }
  return out.toString();
}

/// What becomes of each character met so far: three years of names are half a
/// million characters, but few different ones.
final Map<int, ({String folded, bool apart})> _folds = {};

/// What becomes of one character: the text it is compared as ('' when it is
/// dropped), and whether it stands apart from its neighbours, as a word of its
/// own or, without any text, as the space between two.
///
/// The rules are [chainTokens]'s, asked for the character between two letters.
/// Its accents are the Latin-1 ones, as the server's; the others come off
/// first ([_plainLetters]). A letter it has no rule for (Cyrillic, Thai) and
/// an emoji are kept, and not taken for a space.
({String folded, bool apart}) _foldOf(int rune) {
  final lower = String.fromCharCode(rune).toLowerCase();
  if (_listMarks.contains(lower)) return (folded: '\n', apart: true);
  if (_accent.hasMatch(lower)) return (folded: '', apart: false);
  final char = _plainLetters[lower] ?? lower;
  final around = chainTokens('a${char}a').join(' ');
  final fold = around.substring(1, around.length - 1);
  if (fold == ' ' && _says.hasMatch(char)) return (folded: char, apart: false);
  return (folded: fold.trim(), apart: fold.startsWith(' '));
}

/// An accent, or another mark, stored as a character of its own after its
/// letter.
final RegExp _accent = RegExp(r'\p{M}', unicode: true);

/// The accented letters [chainTokens] would drop, by the letter they are
/// typed as: those of Vietnamese (phở), pinyin (niúròu miàn) and romaji
/// (gyūdon), and of Polish, Turkish, Czech, Romanian and other names.
const Map<String, String> _accentedLetters = {
  'a': 'āăąǎạảấầẩẫậắằẳẵặ',
  'c': 'ćĉċč',
  'd': 'ďđḍ',
  'e': 'ēĕėęěẹẻẽếềểễệ',
  'g': 'ĝğġģ',
  'h': 'ĥħḥ',
  'i': 'ĩīĭįıǐỉị',
  'j': 'ĵ',
  'k': 'ķ',
  'l': 'ĺļľŀł',
  'n': 'ńņňŋṇ',
  'o': 'ōŏőơǒọỏốồổỗộớờởỡợ',
  'r': 'ŕŗřṛ',
  's': 'śŝşšșṣ',
  't': 'ţťŧțṭ',
  'u': 'ũūŭůűųưǔǖǘǚǜụủứừửữự',
  'w': 'ŵẁẃẅ',
  'y': 'ŷỳỵỷỹ',
  'z': 'źżžẓ',
};

final Map<String, String> _plainLetters = {
  for (final MapEntry(key: plain, value: letters) in _accentedLetters.entries)
    for (final letter in letters.split('')) letter: plain,
};
