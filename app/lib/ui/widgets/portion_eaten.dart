// What was eaten of a food where its numbers are for a part of the amount in
// its name: on the sheet after a photo, on a meal card and in the picture of
// the day, one wording for all ([portionWithEaten], [nameWithEaten]), and
// what an open item row of Edit meal says under its Portion field while its
// numbers are for a part of that amount: a leftovers photo, or the user in
// Quick check, took off what was not eaten (core/leftover_logic.dart). The
// name keeps the amount that was served, and "140 g" beside half of its
// calories would read as a wrong estimate.
import 'package:flutter/material.dart';

import '../../core/coerce.dart' show safeFoodItems;
import '../../core/leftover_logic.dart' show EatenPart, eatenPartOf;
import '../../core/name_portion.dart' show splitNamePortion;
import '../format.dart' show displayItemCalories, displayTotalCalories;
import '../l10n.dart';
import '../theme/tokens.dart' show AppThemeContext;
import '../unit_text.dart';
import 'meal_check_panel.dart' show mealShareSpoken, mealShareText;

export '../../core/leftover_logic.dart' show EatenPart;

/// A text as it is drawn and as a screen reader says it.
typedef ShownSpoken = ({String shown, String spoken});

/// "½" when the user said it, read aloud as "half", and "~50%" when a
/// leftovers photo did, which is an estimate.
ShownSpoken _shareWords(AppLocalizations l, EatenPart part) {
  if (!part.byPhoto) {
    return (
      shown: mealShareText(l, part.share),
      spoken: mealShareSpoken(l, part.share),
    );
  }
  final about = '~${(part.share * 100).round()}%';
  return (shown: about, spoken: about);
}

/// [portion], the amount of [food] its name states, with the part of it that
/// was eaten where the numbers are only that part's: "~280 g, ate ½".
/// [food] is one of [meal]'s.
ShownSpoken portionWithEaten(AppLocalizations l, Map<String, dynamic> meal,
    Map<String, dynamic> food, String portion) {
  final part = eatenPartOf(meal, food);
  if (part == null) return (shown: portion, spoken: portion);
  final share = _shareWords(l, part);
  return (
    shown: l.foodPortionAte(portion, share.shown),
    spoken: l.foodPortionAte(portion, share.spoken),
  );
}

/// The name of [food], one of [meal]'s, with the part of it that was eaten
/// where its numbers are only that part's: "Stir-fried pork (~280 g, ate
/// ½)", and "Side salad (ate ½)" for a name that states no amount.
ShownSpoken nameWithEaten(
    AppLocalizations l, Map<String, dynamic> meal, Map<String, dynamic> food) {
  final name = '${food['name'] ?? '?'}';
  final part = eatenPartOf(meal, food);
  if (part == null) return (shown: name, spoken: name);
  final share = _shareWords(l, part);
  final split = splitNamePortion(name);
  String said(String share) => split.portion.isEmpty
      ? l.foodNameAte(name, share)
      : l.foodNamePortionAte(split.food, split.portion, share);
  return (shown: said(share.shown), spoken: said(share.spoken));
}

/// The line of [food], one of [meal]'s, on a meal card and in the picture of
/// the day (§5.4): "• Steamed rice (~180 g): ~230 kcal", and what was eaten of
/// it where that is a part. A template, so zh gets its full-width colon.
Text mealFoodLine(
    AppLocalizations l, Map<String, dynamic> meal, Map<String, dynamic> food,
    {TextStyle? style}) {
  final name = nameWithEaten(l, meal, food);
  final kcal = l.kcalAmount(displayItemCalories(food['estimated_calories']));
  final spoken = '• ${l.mealItemLine(name.spoken, kcal)}';
  final shown = '• ${l.mealItemLine(name.shown, kcal)}';
  return unitText(l, shown,
      semanticsLabel: shown == spoken ? null : spoken, style: style);
}

/// The lines of all foods of [meal], under [title], on its card and on the
/// page of its day.
///
/// The only food of a meal does not repeat what stands over it: not its
/// calories when they are the meal's ("Latte, whole milk"), and nothing at
/// all when its name is the meal's too.
List<Text> mealFoodLines(
    AppLocalizations l, Map<String, dynamic> meal, String title,
    {TextStyle? style}) {
  final foods = safeFoodItems(meal); // spec §3.5: never iterate the raw field
  final only = foods.length == 1 ? foods.single : null;
  if (only != null &&
      eatenPartOf(meal, only) == null &&
      displayItemCalories(only['estimated_calories']) ==
          displayTotalCalories(meal)) {
    final name = '${only['name'] ?? '?'}';
    return name.trim().toLowerCase() == title.trim().toLowerCase()
        ? const []
        : [unitText(l, '• $name', style: style)];
  }
  return [for (final food in foods) mealFoodLine(l, meal, food, style: style)];
}

class PortionEaten extends StatelessWidget {
  const PortionEaten({
    super.key,
    required this.eaten,
    required this.numbers,
    required this.padding,
  });

  /// The part the row's numbers are for as they are now. Null says nothing
  /// and takes no room: they are the whole amount's, or the user's.
  final EatenPart? Function() eaten;

  /// Tells when one of the row's numbers changed.
  final Listenable numbers;

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: numbers,
        builder: (context, _) {
          final part = eaten();
          if (part == null) return const SizedBox.shrink();
          final (:shown, :spoken) = _words(context.l10n, part);
          return Padding(
            padding: padding,
            // A stop of its own, after Portion, where it is drawn: without
            // it a screen reader said "Ate half" first, on a frame around
            // the whole row.
            child: Semantics(
              container: true,
              child: Text(
                shown,
                semanticsLabel: spoken,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: context.colors.secondaryLabel),
              ),
            ),
          );
        },
      );

  /// "Leftovers deducted. Ate ~50%" when a photo said so, and "Ate ½" when
  /// the user did.
  static ShownSpoken _words(AppLocalizations l, EatenPart part) {
    final share = _shareWords(l, part);
    if (!part.byPhoto) {
      return (
        shown: l.mealCardAte(share.shown),
        spoken: l.mealCardAte(share.spoken),
      );
    }
    final gap = l.localeName.startsWith('zh') ? '' : ' ';
    final said = '${l.leftoverApplied}$gap${l.mealCardAte(share.shown)}';
    return (shown: said, spoken: said);
  }
}
