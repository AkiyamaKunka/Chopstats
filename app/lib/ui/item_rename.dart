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
import '../core/restaurant_assist_logic.dart'
    show assistMeasureRe, assistSingular;
import '../core/usual_foods_logic.dart' show usualNameKey;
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

/// Whether [a] and [b] name one food: the same letters once the portion,
/// case, spaces and punctuation are put aside, a typo apart, or one food to
/// the usual foods ([usualNameKey]: "Potato" and "Potatoes").
bool sameFood(String a, String b) {
  final x = _words(a), y = _words(b);
  if (x.join() == y.join() || _typoApart(x, y)) return true;
  final key = usualNameKey(splitNamePortion(a).food);
  return key != null && key == usualNameKey(splitNamePortion(b).food);
}

/// The words of the food [name] names, in lower case; none when it is blank
/// or only a portion.
List<String> _words(String name) => [
      for (final word in nfkcLite(splitNamePortion(name).food)
          .replaceAll(assistMeasureRe, ' ')
          .toLowerCase()
          .split(_betweenWords))
        if (word.isNotEmpty) word
    ];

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

/// A food of the form that shows another food's numbers, for the note that
/// asks the AI for its own.
class RenamedFood {
  RenamedFood._(this._form, this._at, this._old)
      : _typed = _form.items[_at].name.trim();

  /// The food in row [at] of [form]; null when it shows no other food's
  /// numbers ([oldFoodOf]).
  static RenamedFood? of(MealDraft form, int at) {
    if (at < 0 || at >= form.items.length) return null;
    final item = form.items[at];
    final old = oldFoodOf(item, (
      name: item.name,
      calories: item.calories,
      protein: item.protein,
      carbs: item.carbs,
      fat: item.fat,
    ));
    return old == null ? null : RenamedFood._(form, at, old);
  }

  final MealDraft _form;
  final int _at;

  /// The name its numbers are for ([oldFoodOf]), and the one typed over it.
  final String _old;
  final String _typed;

  /// The note's two names. The old one goes without its portion, which the
  /// request states, unless another food of the meal is called the same.
  String get before {
    final twice = [
      for (var i = 0; i < _form.items.length; i++)
        if (i != _at) _form.items[i].name
    ].any((name) => sameFood(name, _old));
    return _inNote(twice ? _old : splitNamePortion(_old).food);
  }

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
  /// numbers for this food.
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
    final food = [
      for (final i in ids) ?p.changed[i],
      if (p.removed.any(ids.contains) && p.added.length == 1) p.added.single,
    ].firstOrNull;
    if (food == null) return null;
    final given = readNamePortion(food.name);
    final typed = readNamePortion(_typed);
    // An answer that names no food has the old name, which says nothing of
    // the amount its numbers are for: the note's, as it was asked.
    final by = food.name != sent[id].name &&
            !given.implied &&
            !typed.implied &&
            _unit(given) == _unit(typed)
        ? typed.value / given.value
        : 1;
    num grams(num v) => (v * by * 10).round() / 10;
    return MealCorrectionProposal(
      description: p.description,
      changed: {
        id: MealCorrectionItem(
          name: typed.implied ? _withPortionOf(food.name) : _typed,
          calories: (food.calories * by).round(),
          protein: grams(food.protein),
          carbs: grams(food.carbs),
          fat: grams(food.fat),
        ),
      },
      reason: p.reason,
    );
  }

  static String _unit(NamePortion p) => assistSingular(p.unit.toLowerCase());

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
