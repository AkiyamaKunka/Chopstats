/// One logged-meal card (spec §5.4 content: description, item lines,
/// ~kcal / P/C/F, corrected marker, time). All analysis reads are coerced —
/// hostile stored shapes must render, not crash (spec §3.5).
///
/// The restaurant assist's chip (design R7b) shows only while its stamps
/// hold: '{brand} numbers used for {n} items' for applied published
/// numbers, '{brand} publishes {kcal} kcal — tap to review' for a
/// suggestion; {brand} is the chain's name from the app's own table. A dot
/// beside it marks an automatic change the user has not opened yet.
///
/// In the same slot, only when the assist shows no chip: Today's "your
/// usual numbers" chip (widgets/usual_chip.dart), and when there is none
/// either, Quick check's (widgets/meal_check_chip.dart), both handed in
/// ready-made.
library;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/coerce.dart';
import '../../core/contracts.dart';
import 'dart:typed_data';

import '../assist_view.dart';
import '../format.dart';
import '../l10n.dart';
import '../theme/tokens.dart' show AppColors;
import '../unit_text.dart';
import 'grouped.dart' show GroupedCard;
import 'meal_thumb.dart';
import 'meal_parts.dart';

class MealCard extends StatelessWidget {
  final Meal meal;
  final bool showItems;

  /// Optional drill-in (Today taps through to the editor). Null keeps the
  /// card inert, which is what the report/notification-style usages want.
  final VoidCallback? onTap;

  /// A tap on the line of one food, in place of [onTap]: that food's place
  /// among the meal's foods, from 0. The card stays one button to a screen
  /// reader and to the Tab key, whose tap is [onTap]. Null: the lines are
  /// part of the card.
  final void Function(int food)? onFoodTap;

  /// Resolved photo thumbnail; null skips the leading image entirely
  /// (tests / contexts without a resolver).
  final Future<Uint8List?>? thumb;

  /// An automatic restaurant lookup changed this meal and it was not
  /// opened since (design R7b): a dot beside the assist chip.
  final bool assistUnseen;

  /// Today's usual-numbers chip for this meal (usual foods §3.4), shown in
  /// the assist chip's slot only when the assist has none: one chip per
  /// card, and the assist's always wins.
  final Widget? usualChip;

  /// Quick check's chip for this meal, in the same slot when neither of the
  /// two is there.
  final Widget? checkChip;

  /// [GroupedCard.actions].
  final Map<CustomSemanticsAction, VoidCallback>? actions;
  const MealCard(
      {super.key,
      required this.meal,
      this.showItems = true,
      this.onTap,
      this.onFoodTap,
      this.thumb,
      this.assistUnseen = false,
      this.usualChip,
      this.checkChip,
      this.actions});

  /// Around the card's cell (a reveal's ring follows the cell inside it:
  /// widgets/reveal_highlight.dart).
  static const EdgeInsets margin = EdgeInsets.fromLTRB(16, 8, 16, 0);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final a = meal.analysis;
    final title = mealDescription(a, fallback: context.l10n.nlUnnamedMeal);
    final lines = mealFoodLines(context.l10n, a, title);
    final assistChip = AssistView.of(a).chipText(context.l10n);
    return GroupedCard(
      actions: actions,
      margin: margin,
      onTap: onTap,
      child: Padding(
          padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MealHeader(
              // Photo meals only: for text/manual meals the old
              // placeholder block read as a failed image load (panel,
              // cycle 1) — the title owns the width instead.
              leading: thumb != null && meal.imageHash.isNotEmpty
                  ? MealThumbView(thumb: thumb, isPhotoMeal: true)
                  : null,
              title: title,
              titleKey: const Key('mealCardTitle'),
              total: mealTotalText(context.l10n, a),
              time: context.clock(meal.time),
              timeKey: const Key('mealCardTime'),
              maxTitleLines: 2,
              marker: meal.corrected
                  ? const CorrectedMark(
                      iconKey: Key('correctedBadge'), tooltip: true)
                  : null,
              chips: (withTotal) =>
                  MealNumberChips(a, showTotal: withTotal, showEaten: true),
              showChevron: onTap != null,
            ),
            if (assistChip != null) ...[
              const SizedBox(height: 6),
              AssistChip(text: assistChip, unseen: assistUnseen),
            ] else if (usualChip != null) ...[
              const SizedBox(height: 6),
              usualChip!,
            ] else if (checkChip != null) ...[
              // The room for a finger around it is its gap. Larger words can
              // take a second line, and that fills the room.
              if (MediaQuery.textScalerOf(context).scale(1) > 1)
                const SizedBox(height: 6),
              checkChip!,
            ],
            if (showItems && lines.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final (i, line) in lines.indexed)
                _FoodLine(
                  onTap: onFoodTap == null ? null : () => onFoodTap!(i),
                  child: unitText(
                    context.l10n,
                    '• $line',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ],
          ),
        ),
    );
  }
}

/// What the lines of a meal's foods say (§5.4): the name, stringified and '?'
/// when missing, and the calories, in a template, so that zh gets its
/// full-width colon (L7).
///
/// The only food of a meal does not repeat what stands over it: not its
/// calories when they are the meal's ('Latte, whole milk'), and nothing at
/// all when its name is the meal's too.
List<String> mealFoodLines(
    AppLocalizations l, Map<String, dynamic> analysis, String title) {
  // spec §3.5: never iterate the raw field
  final items = safeFoodItems(analysis);
  String name(Map<String, dynamic> item) => '${item['name'] ?? '?'}';
  String kcal(Map<String, dynamic> item) =>
      displayItemCalories(item['estimated_calories']);
  if (items.length != 1 || kcal(items.single) != displayTotalCalories(analysis)) {
    return [
      for (final item in items)
        l.mealItemLine(name(item), l.kcalAmount(kcal(item))),
    ];
  }
  final only = name(items.single);
  return only.trim().toLowerCase() == title.trim().toLowerCase()
      ? const []
      : [only];
}

/// The line of one food, as wide as the card's text and with no gap to the
/// next, so that a finger on the line finds it.
class _FoodLine extends StatelessWidget {
  const _FoodLine({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final line = Padding(padding: const EdgeInsets.only(top: 2), child: child);
    final tap = onTap;
    if (tap == null) return line;
    return InkWell(
      excludeFromSemantics: true,
      canRequestFocus: false,
      highlightColor: AppColors.of(context).highlight,
      onTap: () {
        HapticFeedback.selectionClick();
        tap();
      },
      child: SizedBox(width: double.infinity, child: line),
    );
  }
}
