/// Edit meal's Portion field: what the form holds while the amount of one
/// food is typed.
///
/// The amount of a food lives in its name ("Grilled chicken (~140 g)",
/// core/name_portion.dart). 200 typed over that 140 writes "(~200 g)" and
/// scales the row's four numbers by 200 / 140 ([scaleGroup]); the totals
/// follow the items, as after any item edit. One way only: a number typed
/// changes no portion, and a name typed changes no number.
///
/// As for every linked number (meal_link_logic.dart), a keystroke is worked
/// out from what the form held before the first one, never from the
/// keystroke before: "2", "20", "200" scale once, and the old amount typed
/// back gives every text back as it was.
///
/// The name says which amount a row's numbers are for, except while they are
/// a published size's: 410 kcal is 10 pieces' under "(~8 pieces)", so 10
/// typed there leaves it.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;

import '../core/name_portion.dart';
import '../core/restaurant_assist_logic.dart' show assistSingular;
import '../core/usual_foods_logic.dart' show UsualPortionKind, usualPortion;
import 'meal_edit_logic.dart'
    show
        ItemNumbers,
        MealItemDraft,
        maxMacroGrams,
        maxMealCalories,
        maxPortion,
        parseNumberField,
        portionInGrams;
import 'meal_link_logic.dart';

/// An item's row as the form holds it: its texts, what the empty-field rule
/// remembers of its numbers, and the editor's share in it ([MealItemDraft
/// .shared]).
typedef FormRow = ({
  MealItemDraft item,
  RowTexts texts,
  LinkFlags flags,
  ItemNumbers? shared,
});

/// The meal's numbers as the form holds them: the totals, with what the
/// empty-field rule remembers of them, and every row in screen order.
typedef FormNumbers = ({
  GroupTexts totals,
  LinkFlags flags,
  List<FormRow> rows,
});

/// What the Portion field of a food named [name] shows until it is typed
/// into. Nothing with no name: there is no food yet, and nowhere to write
/// an amount.
String portionText(String name) =>
    name.trim().isEmpty ? '' : readNamePortion(name).text;

/// How many times the amount [from] states the one [to] states is: 2 for
/// "(~70 g)" and "(~140 g)". Grams and ounces are converted, millilitres and
/// litres too, and a count in Chinese is one of pieces. Null when either
/// states none, or the two cannot be compared ("2 slices", "60 g").
double? portionTimes(String from, String to) {
  final a = readNamePortion(from), b = readNamePortion(to);
  if (a.implied || b.implied) return null;
  if (_unit(a) == _unit(b)) return b.value / a.value;
  final x = usualPortion('${a.value} ${a.unit}');
  final y = usualPortion('${b.value} ${b.unit}');
  if (x == null || y == null || x.kind != y.kind) return null;
  if (x.kind == UsualPortionKind.count &&
      _latinUnit.hasMatch(a.unit) == _latinUnit.hasMatch(b.unit)) {
    return null;
  }
  return y.value / x.value;
}

/// Whether two amounts are counted in one unit: "2 slices" and "1 slice".
bool sameUnit(NamePortion a, NamePortion b) => _unit(a) == _unit(b);

String _unit(NamePortion p) {
  final unit = assistSingular(p.unit.toLowerCase());
  return unit == 'pc' ? 'piece' : unit;
}

final RegExp _latinUnit = RegExp('^[a-z]', caseSensitive: false);

/// The amount the four [numbers] of [item] are for, in what its [name]
/// counts: a published size's while the row holds that size's numbers, the
/// name's own otherwise. A size more than five times off is a misread one.
double amountOfNumbers(MealItemDraft item, String name, ItemNumbers numbers) {
  final said = readNamePortion(name).value;
  if (numbers != item.startNumbers) return said;
  for (final size in item.publishedSize) {
    // "1 large (150 g)" states two.
    for (final part in size.split(_sizeBracket)) {
      final times = portionTimes(name, '($part)');
      if (times != null && times >= 0.2 && times <= 5) return said * times;
    }
  }
  return said;
}

final RegExp _sizeBracket = RegExp('[()（）]');

/// The largest amount the Portion field of [item] takes with [name] and
/// [numbers] in the row: with more, a number of it would be over what a food
/// can have ([maxMealCalories], [maxMacroGrams]). 350 typed as grams over
/// one serving of 330 kcal is more than 60 of them, so Save says so, where
/// the food was stored with 20,000 kcal.
num largestPortion(MealItemDraft item, String name, ItemNumbers numbers) {
  final amount = amountOfNumbers(item, name, numbers);
  final (calories, protein, carbs, fat) = numbers;
  var times = double.infinity;
  for (final (text, max) in [
    (calories, maxMealCalories),
    (protein, maxMacroGrams),
    (carbs, maxMacroGrams),
    (fat, maxMacroGrams),
  ]) {
    final has = parseNumberField(text,
            label: '', max: max, calories: max == maxMealCalories)
        .value;
    if (has != null && has > 0) times = math.min(times, max / has);
  }
  final most = amount * times;
  if (most >= maxPortion) return maxPortion;
  return most >= 10 ? most.floor() : (most * 100).floor() / 100;
}

/// The amount of one food being typed. The screen asks for it at every
/// keystroke ([PortionEdit.of]), shows what [typed] answers, and hands back
/// what the form then holds ([left]).
class PortionEdit {
  PortionEdit._(this._form, this._at, this._start);

  /// The edit a keystroke in the Portion field of row [at] belongs to, with
  /// [form] as it is before that keystroke and [last] the field's last
  /// edit, if it had one.
  ///
  /// While the form holds what [last] left, that edit goes on, wherever the
  /// focus was meanwhile: a portion mistyped as 1 g and put right later has
  /// the numbers it had, not those of 1 g times 140. Once something else
  /// changed, a new edit begins from what the form holds. Its row still
  /// starts where [last] did, but only while it reads what [last] left in
  /// it: a number the user typed since is what the next amount scales.
  factory PortionEdit.of(FormNumbers form, int at, {PortionEdit? last}) {
    final left = last?.left;
    if (last == null || left == null || left.rows[last._at] != form.rows[at]) {
      return PortionEdit._(form, at, form.rows[at]);
    }
    if (left.totals == form.totals &&
        left.flags == form.flags &&
        listEquals(left.rows, form.rows)) {
      return last;
    }
    // Its share of the totals the items lacked stays with it: the other
    // rows hold the rest.
    final scaled = form.rows[at].texts.numbers != last._start.texts.numbers;
    return PortionEdit._(
        form, at, scaled ? last._shared[last._at] : last._start);
  }

  final FormNumbers _form;
  final int _at;

  /// The row at the amount its name then stated.
  final FormRow _start;

  /// What the form holds after the last keystroke.
  FormNumbers? left;

  /// What the form should hold with [text] in the field: every row, and the
  /// totals; null for totals that follow the items.
  ///
  /// The amount the row started with leaves it as it started, and so does
  /// a text that is none: blank, 0, or one the form does not take
  /// ([largestPortion]).
  ({List<FormRow> rows, GroupTexts? totals}) typed(String text) {
    final was = _start.texts.name;
    final to = parseNumberField(text,
            label: '',
            max: largestPortion(_start.item, was, _numbersOf(_start.texts)),
            calories: portionInGrams(was))
        .value;
    final name = to == null ? was : rewriteNamePortion(was, to);
    var rows = _rows;
    // The name says whether it is another amount: "20.0" over "(~20 g)" and
    // 0 are not.
    if (to != null && name != was) {
      if (_logged case final first?) {
        // From the food as the AI gave it, not from the rounded numbers of
        // the amount saved since.
        final again = readNamePortion(first.name);
        final (calories, protein, carbs, fat) = first.numbers;
        final given = (
          calories: calories,
          protein: protein,
          carbs: carbs,
          fat: fat,
        );
        rows = List.of(_shared);
        rows[_at] = _row(
            rows[_at],
            to == again.value && _writtenAs(first.name, again.text)
                ? first.name
                : name,
            to == again.value
                ? given
                : scaleGroup(given, from: again.value, to: to),
            null);
        return (rows: rows, totals: null);
      }
      final base = _shared[_at].texts.numbers;
      final now = scaleGroup(base, from: _amount, to: to);
      if (now == base) {
        // Nothing to scale (water, a row with no numbers): only the name.
        rows[_at] = _row(_start, name, _start.texts.numbers, _start.shared);
      } else {
        rows = List.of(_shared);
        rows[_at] = _row(rows[_at], name, now, null);
      }
    }
    List<GroupTexts> numbers(List<FormRow> of) =>
        [for (final row in of) row.texts.numbers];
    final moved = !listEquals(numbers(rows), numbers(_form.rows));
    return (rows: rows, totals: moved ? null : _form.totals);
  }

  /// Whether [name] has its amount as the field shows it, so the AI's own
  /// name is what was typed. A "0.5" for its "1/2" is the user's writing.
  static bool _writtenAs(String name, String amount) =>
      RegExp('(?<![\\d.,/])${RegExp.escape(amount)}(?![.,/]?\\d)')
          .hasMatch(name);

  /// [MealItemDraft.logged], while the row started as the meal was loaded.
  ({String name, ItemNumbers numbers})? get _logged {
    final item = _start.item;
    return _start.texts.name == item.cameAs &&
            _numbersOf(_start.texts) == item.startNumbers
        ? item.logged
        : null;
  }

  /// The amount the numbers the row started with are for.
  late final double _amount =
      amountOfNumbers(_start.item, _start.texts.name, _numbersOf(_start.texts));

  static ItemNumbers _numbersOf(RowTexts t) =>
      (t.calories, t.protein, t.carbs, t.fat);

  /// The form's rows, this one as it started.
  List<FormRow> get _rows => List.of(_form.rows)..[_at] = _start;

  /// [_rows] with the totals the items lack shared between them: the totals
  /// are about to be the items' sums, and would lose them ([shareLacking]).
  late final List<FormRow> _shared = () {
    final rows = _rows;
    final out = shareLacking(
      totals: _form.totals,
      flags: _form.flags,
      rows: [for (final r in rows) r.texts],
      rowFlags: [for (final r in rows) r.flags],
      loaded: {
        for (var i = 0; i < rows.length; i++)
          if (!rows[i].item.fromAddItem) i
      },
    );
    return [
      for (var i = 0; i < rows.length; i++)
        (
          item: rows[i].item,
          texts: out.rows[i],
          flags: out.rowFlags[i],
          shared: _shareIn(rows[i], out.rows[i].numbers),
        ),
    ];
  }();

  /// [MealItemDraft.shared] for [row] once a share made its numbers [now]:
  /// the share is the editor's number, unless the row held the user's.
  static ItemNumbers? _shareIn(FormRow row, GroupTexts now) {
    ItemNumbers of(GroupTexts t) => (t.calories, t.protein, t.carbs, t.fat);
    final before = of(row.texts.numbers);
    final after = of(now);
    if (after == before) return row.shared;
    final made = row.item.startNumbers;
    final editors = before == made || before == row.shared;
    return editors && after != made ? after : null;
  }

  static FormRow _row(
          FormRow row, String name, GroupTexts now, ItemNumbers? shared) =>
      (
        item: row.item,
        texts: (
          name: name,
          calories: now.calories,
          protein: now.protein,
          carbs: now.carbs,
          fat: now.fat,
        ),
        flags: row.flags,
        shared: shared,
      );
}
