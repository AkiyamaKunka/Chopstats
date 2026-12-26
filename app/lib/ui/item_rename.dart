/// A food of Edit meal given another name: whose numbers its row still
/// shows, what Estimate again sends for it, and what the answer changes.
///
/// A name typed changes no number (item_portion.dart), so a row that now
/// reads "Roast duck" still holds the 230 kcal of the grilled chicken it
/// was. The screen says so under the row ([oldFoodOf]) and offers to ask the
/// AI. That is one note, "Grilled chicken breast was actually Roast duck",
/// sent the way a note typed in Edit meal is (core/meal_correction.dart);
/// [RenamedFood] is what it is about.
library;

import '../core/coerce.dart' show cleanShortText, nfkcLite;
import '../core/meal_correction.dart';
import '../core/name_portion.dart';
import '../core/restaurant_assist_logic.dart' show assistMeasureRe;
import '../core/usual_foods_logic.dart' show usualNameTokens;
import 'item_portion.dart' show portionTimes;
import 'meal_edit_logic.dart' show MealDraft, MealItemDraft;
import 'meal_link_logic.dart' show RowTexts;

/// The food whose numbers [item]'s row still holds while it reads [now]:
/// its name, at the portion those numbers are for. Null when there is
/// nothing to say: a number is the user's ([MealItemDraft.scaleOf]), there
/// is none, or the name is no other food's.
String? oldFoodOf(MealItemDraft item, RowTexts now) {
  final was = item.cameAs;
  if (was == null || was == now.name) return null;
  final by = item.scaleOf((now.calories, now.protein, now.carbs, now.fat));
  if (by == null ||
      '${now.calories}${now.protein}${now.carbs}${now.fat}'.trim().isEmpty ||
      _words(was).isEmpty ||
      _words(now.name).isEmpty ||
      sameFood(was, now.name)) {
    return null;
  }
  return rewriteNamePortion(was, readNamePortion(was).value * by);
}

/// Whether [item], added by hand, reads [now] as a food with a name and no
/// number: it would be stored as 0 kcal.
bool noNumbersYet(MealItemDraft item, RowTexts now) =>
    item.cameAs == null &&
    now.name.trim().isNotEmpty &&
    '${now.calories}${now.protein}${now.carbs}${now.fat}'.trim().isEmpty;

/// [old] as the row and the note call it: without its portion, unless one of
/// [names] is called the same then. "Bubble tea (500 ml, full sugar)" stays
/// whole beside "Bubble tea (500 ml, no sugar)".
String shortFoodName(String old, Iterable<String> names) =>
    names.any((name) => _sameName(name, old))
        ? old
        : splitNamePortion(old).food;

/// Whether [now] still names the food [was] names: one name ([_sameName]),
/// and what [now] says in the bracket of its amount ("(500 ml, no sugar)")
/// is what [was] said there. Left out, it says nothing against [was].
bool sameFood(String was, String now) {
  final more = _besideAmount(now);
  return _sameName(was, now) &&
      (more.isEmpty || _sameWords(_besideAmount(was), more));
}

/// Whether [a] and [b] are the same words in the same order, once the
/// portion, case, spaces and punctuation are put aside: as written, or with
/// what a comma or a bracket sets apart in front ("Chicken breast, grilled"
/// is grilled chicken breast). The order counts, and so do small words:
/// chocolate milk is no milk chocolate, rice milk no rice with milk.
bool _sameName(String a, String b) =>
    _sameWords(_words(a), _words(b)) ||
    _sameWords(_words(a, front: true), _words(b, front: true));

/// Whether [a] and [b] are one name but for a typo, plurals and accents.
bool _sameWords(List<String> a, List<String> b) =>
    a.join() == b.join() ||
    _typoApart(a, b) ||
    a.map(_plain).join(' ') == b.map(_plain).join(' ');

/// A Latin [word] without accents and in the singular, as the usual foods
/// compare it ([usualNameTokens]): "crème" is "creme", "tacos" is "taco".
String _plain(String word) {
  if (!_latinWord.hasMatch(word)) return word;
  final read = usualNameTokens(word);
  return read.isEmpty ? word : read.join(' ');
}

/// The words of the food [name] names, without its portion; none when it is
/// blank or only a portion. With [front], see [_sameName].
List<String> _words(String name, {bool front = false}) {
  final food = nfkcLite(splitNamePortion(name).food)
      .replaceAll(assistMeasureRe, ' ');
  return [
    for (final part in front ? food.split(_apart).reversed : [food])
      ..._wordsIn(part)
  ];
}

/// What [name] says of the food in a bracket with a number, beside the
/// amounts: "no sugar" in "(500 ml, no sugar)", "0% fat" in "(0% fat)".
List<String> _besideAmount(String name) => [
      for (final bracket in assistMeasureRe.allMatches(nfkcLite(name)))
        for (final part in bracket[0]!.split(_betweenParts))
          if (!_digit.hasMatch(part) || part.contains('%')) ..._wordsIn(part)
    ];

/// The words of [text], in lower case.
Iterable<String> _wordsIn(String text) =>
    text.toLowerCase().split(_betweenWords).where((word) => word.isNotEmpty);

final RegExp _digit = RegExp(r'\d');
final RegExp _apart = RegExp('[,(]');
final RegExp _betweenParts = RegExp('[,;、]');
final RegExp _betweenWords = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
final RegExp _latinWord = RegExp(r'^\p{Script=Latin}+$', unicode: true);

/// Whether the names of words [a] and [b] are one slip of the finger apart:
/// in one Latin word of five letters or more, a letter is wrong, missing or
/// too many, or two neighbours are swapped. In a shorter word the letter
/// makes another food (oat milk, goat milk), as one Chinese character does.
bool _typoApart(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  final off = [
    for (var i = 0; i < a.length; i++)
      if (a[i] != b[i]) i
  ];
  if (off.length != 1) return false;
  final x = a[off.single], y = b[off.single];
  final (short, long) = x.length <= y.length ? (x, y) : (y, x);
  if (long.length < 5 ||
      !_latinWord.hasMatch(short) ||
      !_latinWord.hasMatch(long)) {
    return false;
  }
  var at = 0;
  while (at < short.length && short[at] == long[at]) {
    at++;
  }
  final rest = long.substring(at + 1);
  if (short.length < long.length) return short.substring(at) == rest;
  return short.substring(at + 1) == rest ||
      short.substring(at) == rest[0] + long[at] + rest.substring(1);
}

/// A food of the form that shows another food's numbers, or was added by
/// hand and has none, for the note that asks the AI for its own.
class RenamedFood {
  RenamedFood._(this._form, this._at, this._old, {this.added = false})
      : _typed = _eaten(_form.items[_at]);

  /// The food in row [at] of [form]; null when it shows no other food's
  /// numbers ([oldFoodOf]) and is none added without any ([noNumbersYet]).
  static RenamedFood? of(MealDraft form, int at) {
    if (at < 0 || at >= form.items.length) return null;
    final item = form.items[at];
    final now = (
      name: item.name,
      calories: item.calories,
      protein: item.protein,
      carbs: item.carbs,
      fat: item.fat,
    );
    if (noNumbersYet(item, now)) {
      return RenamedFood._(form, at, item.name, added: true);
    }
    final old = oldFoodOf(item, now);
    return old == null ? null : RenamedFood._(form, at, old);
  }

  /// Added by hand with no numbers: the note says that, and names it
  /// ([after]).
  final bool added;

  final MealDraft _form;
  final int _at;

  /// The name its numbers are for ([oldFoodOf]), and the one typed over it,
  /// at the amount that was eaten ([MealItemDraft.eatenName]). One that
  /// states no amount is the old food's.
  final String _old;
  final String _typed;

  static String _eaten(MealItemDraft item) {
    final name = item.name.trim();
    return readNamePortion(name).implied ? name : item.eatenName(name);
  }

  /// The note's two names. The old one goes without its portion, which the
  /// request states, unless another food of the meal, or this one by its new
  /// name, is called the same.
  String get before => _inNote(shortFoodName(_form.items[_at].eatenName(_old),
      [for (final i in _form.items) i.name]));

  String get after => _inNote(_typed);

  static String _inNote(String name) =>
      cleanShortText(name, kMealNoteNameMax, keepWidth: true);

  /// What the note is sent with: the meal as the form shows it, and this
  /// food under its old name, whose numbers it holds.
  MealCorrectionInput input({List<String> earlierNotes = const []}) {
    final sent = _form.copy();
    sent.items[_at].name = _old;
    return sent.correctionInput(earlierNotes: earlierNotes);
  }

  /// What [p], the answer, changes: this food's numbers, and the meal's
  /// description if it gives one. No other food: the note is about this one,
  /// and the others may hold numbers the user typed. Null when [p] has no
  /// numbers for this food, or leaves one of the four out: that one would
  /// still be the old food's.
  ///
  /// The name stays as the user typed it, with the portion the numbers are
  /// for when it states none. When it states another one, the numbers are
  /// scaled to it.
  MealCorrectionProposal? answer(MealCorrectionProposal p) {
    final sent = input().items;
    final id = _form.items.take(_at).where((i) => !i.isBlank).length;
    // The note cannot tell a food from one of the very same name.
    final ids = [
      id,
      for (var i = 0; i < sent.length; i++)
        if (i != id && sent[i].name == sent[id].name) i
    ];
    final changed = [for (final i in ids) ?p.changed[i]].firstOrNull;
    final given = [
      ?changed,
      // A food with no numbers yet may also come back as a new one.
      if (changed != null || added || p.removed.any(ids.contains)) ...p.added,
    ];
    if (given.isEmpty || given.any((food) => food.partial)) return null;
    // "Burger with fries" can come back as a burger and fries: then the
    // numbers are their sum, for the amount the note asked about. Beside the
    // food itself, anything else is not what the user named.
    final food = given.length == 1
        ? given.single
        : given.where((food) => _sameName(food.name, _typed)).firstOrNull;
    final numbers = food?.numbers ??
        [
          for (var k = 0; k < 4; k++)
            given.fold<num>(0, (sum, food) => sum + food.numbers[k])
        ];
    // An answer that names no food has the old name, which says nothing of
    // the amount its numbers are for: the note's, as it was asked.
    final by =
        food == null || food.name == sent[id].name ? 1 : _timesOf(food.name);
    num grams(num v) => (v * by * 10).round() / 10;
    return MealCorrectionProposal(
      description: p.description,
      changed: {
        id: MealCorrectionItem(
          name: food != null && readNamePortion(_typed).implied
              ? _withPortionOf(food.name)
              : _typed,
          calories: (numbers[0] * by).round(),
          protein: grams(numbers[1]),
          carbs: grams(numbers[2]),
          fat: grams(numbers[3]),
        ),
      },
      reason: p.reason,
    );
  }

  /// How many times the portion [answered] states the one typed is: 1 when
  /// either states none, or the two cannot be compared ("2 slices", "60 g").
  double _timesOf(String answered) => portionTimes(answered, _typed) ?? 1;

  /// The name typed, with the portion [answered] states in brackets.
  String _withPortionOf(String answered) {
    final read = readNamePortion(answered);
    if (read.implied) return _typed;
    var portion = splitNamePortion(answered).portion;
    if (portion.isEmpty) portion = read.text;
    return _han.hasMatch(_typed)
        ? '$_typed（$portion）'
        : '$_typed ($portion)';
  }

  static final RegExp _han = RegExp(r'\p{Script=Han}', unicode: true);
}
