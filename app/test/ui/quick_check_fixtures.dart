/// Photo meals the Quick check has something to ask about: foods with the
/// oil and the sugar the AI counted (core/meal_check_logic.dart).
library;

import 'package:calorie_tracker/core/coerce.dart'
    show kAddedFatKey, kAddedSugarKey;
import 'package:calorie_tracker/core/contracts.dart';

import 'fakes.dart';

/// [foodItem] with [oil] and [sugar] grams counted into it.
Map<String, dynamic> checkedItem(String name, num kcal,
        {num p = 10, num c = 50, num f = 6, num oil = 0, num sugar = 0}) =>
    {
      ...foodItem(name, kcal, p: p, c: c, f: f),
      kAddedFatKey: oil,
      kAddedSugarKey: sugar,
    };

/// 470 kcal, 216 of them its 24 g of oil: at Light it has 108 kcal less.
final Map<String, dynamic> porkItem = checkedItem(
    'Stir-fried pork (~280 g)', 470,
    p: 26, c: 12, f: 36, oil: 24);

final Map<String, dynamic> riceItem =
    checkedItem('Steamed rice (~180 g)', 230, p: 4, c: 50, f: 0.5);

/// 360 kcal, 160 of them its 40 g of sugar.
final Map<String, dynamic> teaItem =
    checkedItem('Milk tea (~500 mL)', 360, p: 5, c: 62, f: 9, sugar: 40);

/// Pork and rice, 700 kcal, or [items]; [shared] when the photo showed a
/// table for several. From a photo while its [source] is one, or with
/// [imageHash].
Meal checkMeal({
  int id = 7,
  required String date,
  String time = '12:42 PM',
  String description = 'Pork and rice',
  List<Map<String, dynamic>>? items,
  bool shared = false,
  bool corrected = false,
  String source = MealSource.appPhoto,
  String? imageHash,
}) {
  final meal = foodMeal(
      id: id,
      date: date,
      time: time,
      description: description,
      source: source,
      items: items ?? [porkItem, riceItem]);
  return Meal(
      id: id,
      date: date,
      time: time,
      timestamp: meal.timestamp,
      source: source,
      imageHash: imageHash ?? meal.imageHash,
      corrected: corrected,
      analysis: {
        ...meal.analysis,
        if (shared) 'portion_state': 'shared',
      });
}
