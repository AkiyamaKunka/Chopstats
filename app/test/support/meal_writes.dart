/// Changes a test makes to a stored meal by itself: an edit it needs in
/// place, or the other writer that gets in between a screen's read of a
/// meal and its save.
///
/// The app never writes like this. Each of its writes lands only while the
/// meal still holds the text it read
/// (MealsDao.updateMealAnalysisIfUnchanged, updateMealFieldsIfUnchanged).
/// These two read the meal and write at once through those same methods, so
/// they land whatever the meal holds, and throw when they do not: a test
/// that changed nothing would prove nothing.
library;

import 'package:calorie_tracker/core/contracts.dart';

extension MealWrites on MealsDao {
  /// Rewrites meal [mealId]'s analysis and marks it corrected.
  Future<void> updateMealAnalysis(
      int mealId, Map<String, dynamic> analysis) async {
    _landed(
        mealId,
        await updateMealAnalysisIfUnchanged(mealId,
            expectedRaw: await _storedText(mealId), analysis: analysis));
  }

  /// The same, and can move the meal to another [date] or [time].
  Future<void> updateMealFields(int mealId,
      {Map<String, dynamic>? analysis, String? date, String? time}) async {
    _landed(
        mealId,
        await updateMealFieldsIfUnchanged(mealId,
            expectedRaw: await _storedText(mealId),
            analysis: analysis,
            date: date,
            time: time));
  }

  Future<String> _storedText(int mealId) async =>
      (await mealSnapshot(mealId) ?? (throw StateError('no meal $mealId')))
          .rawAnalysis;

  void _landed(int mealId, bool written) {
    if (!written) throw StateError('meal $mealId changed under the test');
  }
}
