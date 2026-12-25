/// Which meals have calories and nutrition from the AI: the mainland edition
/// (mainland_edition.dart) has to say so where it shows or exports them.
library;

import 'coerce.dart' show safeFoodItems, safeNumber;
import 'contracts.dart' show Meal, MealSource;
import 'usual_foods_logic.dart' show marksOwnNumbers, usualMarkValid;

/// Whether [meal] has numbers from the AI. Where the stored meal cannot tell,
/// it has: a meal logged again (its foods do not say whose numbers they
/// were), an imported one of an unknown source, and a meal typed by hand as
/// totals only and changed since.
bool hasAiNumbers(Meal meal) {
  final typed = meal.source == MealSource.appManual ||
      meal.source == MealSource.appManualPhoto;
  if (!typed) return true;
  // A typed meal changed later is marked corrected, by the user in Edit meal
  // and by the AI alike (a note, a fix in words, a leftovers photo). The
  // user's change marks each food's numbers as theirs; the AI's does not.
  if (!meal.corrected) return false;
  final foods = safeFoodItems(meal.analysis);
  return foods.isEmpty ||
      !foods.every((food) =>
          safeNumber(food['estimated_calories']) == 0 || // left blank
          (marksOwnNumbers(food) && usualMarkValid(food, null)));
}
