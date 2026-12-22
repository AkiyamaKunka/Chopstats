/// Quick check's chip on Today, on the one meal most worth a question
/// (core/meal_check_logic.dart mealCheckForToday): the oil or the sugar to
/// check, with how much of it the AI counted, or the share of a table for
/// several. A tap opens Quick check on that meal; nothing changes without
/// one. No dot, no notification.
///
/// In the place and the look of the usual-numbers chip (usual_chip.dart),
/// with one thing to do and so no button in it: the whole chip is it.
library;

import 'package:flutter/material.dart';

import '../../core/meal_check_logic.dart' show MealCheckRow;
import '../l10n.dart';
import '../theme/tokens.dart';
import '../unit_text.dart';

class MealCheckChip extends StatelessWidget {
  const MealCheckChip({
    super.key,
    required this.row,
    required this.grams,
    required this.onTap,
  });

  final MealCheckRow row;

  /// What the meal's numbers hold of the oil or the sugar. Not shown for a
  /// share.
  final double grams;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = context.colors;
    final counted = '${grams.round()}';
    final icon = MediaQuery.textScalerOf(context).scale(14).clamp(14.0, 28.0);
    return TextButton.icon(
      key: const Key('mealCheckChip'),
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: colors.secondaryLabel,
        side: BorderSide(color: colors.separator),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.l)),
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.chipH, vertical: 6),
        minimumSize: const Size(0, 32),
      ),
      icon: Icon(Icons.tune, size: icon, color: colors.secondaryLabel),
      label: unitText(
        l,
        switch (row) {
          MealCheckRow.share => l.mealCheckChipShare,
          MealCheckRow.oil => l.mealCheckChipOil(counted),
          MealCheckRow.sugar => l.mealCheckChipSugar(counted),
        },
        style: Theme.of(context)
            .textTheme
            .labelSmall
            ?.copyWith(color: colors.secondaryLabel),
      ),
    );
  }
}
