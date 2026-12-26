/// What a day's list says when Edit meal gave one of its meals another date:
/// the meal is gone from the list, which looks the same as a deleted one,
/// and a date picked by accident would go unnoticed.
library;

import 'package:flutter/material.dart';

import '../core/contracts.dart';
import 'l10n.dart';
import 'screens/day_detail_screen.dart' show dayTitle;
import 'unit_text.dart';
import 'widgets/usual_offer_card.dart'
    show kUsualUndoSnackDuration, showUsualSnack, usualUndoPersists;

/// Says on which day [opened] is now, once its editor has closed, with a
/// View that goes there ([onShowMeal]; null: no button). Nothing when it
/// still has the day it was opened with, or was deleted.
Future<void> tellIfMoved(
  BuildContext context,
  MealsDao dao,
  Meal opened, {
  required DateTime now,
  void Function(int mealId)? onShowMeal,
}) async {
  final Meal? meal;
  try {
    meal = (await dao.mealSnapshot(opened.id))?.meal;
  } catch (_) {
    return; // the list says that the log cannot be read
  }
  if (!context.mounted || meal == null || meal.date == opened.date) return;
  final l = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  showUsualSnack(
      messenger,
      SnackBar(
        key: const Key('mealMovedSnack'),
        duration: kUsualUndoSnackDuration,
        persist: usualUndoPersists(messenger),
        content: unitText(l, l.mealMovedToDay(dayTitle(context, meal.date, now))),
        action: onShowMeal == null
            ? null
            : SnackBarAction(
                label: l.mealViewAction, onPressed: () => onShowMeal(opened.id)),
      ));
}
