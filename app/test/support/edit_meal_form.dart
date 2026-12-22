/// Edit meal without its screen: a stored meal's form, amounts typed into
/// its Portion fields, a note's answer, and Save.
///
/// The amounts go through the rules the screen uses, one keystroke at a time
/// (ui/item_portion.dart), and the form keeps of them what the screen keeps
/// (meal_editor_portion_test.dart tests that one).
library;

import 'dart:convert';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/core/name_portion.dart';
import 'package:calorie_tracker/ui/item_portion.dart';
import 'package:calorie_tracker/ui/meal_edit_logic.dart';
import 'package:calorie_tracker/ui/meal_link_logic.dart';
import 'package:flutter_test/flutter_test.dart';

class EditMealForm {
  EditMealForm(Meal meal) : draft = MealDraft.fromMeal(meal);

  MealDraft draft;
  final Map<MealItemDraft, PortionEdit> _edits = {};

  /// The answer to a note filled in: the food at [at] is [food] now.
  void note(int at, MealCorrectionItem food) => draft = draft
      .withCorrection(MealCorrectionProposal(changed: {at: food}), step: 1);

  /// [text] typed into the Portion field of the food at [at].
  void portion(int at, String text) {
    final row = draft.items[at];
    for (var n = 1; n <= text.length; n++) {
      final edit = _edits[row] =
          PortionEdit.of(_numbers, at, last: _edits[row]);
      final was = row.name, by = row.scaleOf(row.numbers);
      final out = edit.typed(text.substring(0, n));
      for (final (i, now) in out.rows.indexed) {
        draft.items[i]
          ..name = now.texts.name
          ..calories = now.texts.calories
          ..protein = now.texts.protein
          ..carbs = now.texts.carbs
          ..fat = now.texts.fat
          ..shared = now.shared;
      }
      row.scaled = by == null
          ? null
          : (
              numbers: row.numbers,
              by: by *
                  readNamePortion(row.name).value /
                  readNamePortion(was).value,
            );
      if (out.totals case final totals?) {
        draft
          ..calories = totals.calories
          ..protein = totals.protein
          ..carbs = totals.carbs
          ..fat = totals.fat;
      } else {
        totalsFollow();
      }
      edit.left = _numbers;
    }
  }

  /// [kcal] typed into the food at [at]; its other numbers stay.
  void calories(int at, num kcal) {
    draft.items[at].calories = '$kcal';
    totalsFollow();
  }

  /// The totals as the foods' sums, as they are once a food's number changed.
  void totalsFollow() {
    final sums = draft.itemTotals();
    draft
      ..calories = '${sums.calories}'
      ..protein = '${sums.protein}'
      ..carbs = '${sums.carbs}'
      ..fat = '${sums.fat}';
  }

  /// The meal as Save writes it and the database gives it back.
  Map<String, dynamic> save(DateTime now) {
    expect(draft.validate(), isEmpty);
    return jsonDecode(jsonEncode(draft.toAnalysis(now: now)))
        as Map<String, dynamic>;
  }

  FormNumbers get _numbers => (
        totals: (
          calories: draft.calories,
          protein: draft.protein,
          carbs: draft.carbs,
          fat: draft.fat,
        ),
        flags: LinkFlags.linked,
        rows: [
          for (final it in draft.items)
            (
              item: it,
              texts: (
                name: it.name,
                calories: it.calories,
                protein: it.protein,
                carbs: it.carbs,
                fat: it.fat,
              ),
              flags: LinkFlags.linked,
              shared: it.shared,
            ),
        ],
      );
}
