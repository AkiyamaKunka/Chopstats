/// The day a described meal goes on, once its words name one: "Yesterday, Dec
/// 24, 7:00 PM", chosen, and beside it the day the page would log it on.
///
/// Both stay on the page, so that a tap can always be taken back. A screen
/// reader is told the day in use when the choice appears and when it changes.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../l10n.dart';
import '../theme/tokens.dart';
import '../unit_text.dart';

class MealDayChoice extends StatelessWidget {
  const MealDayChoice({
    super.key,
    required this.days,
    required this.selected,
    required this.said,
    required this.onSelected,
    this.several = false,
  });

  /// The days ('YYYY-MM-DD') in their order, each as it is shown; or two times
  /// of one day, under names of the page's own.
  final List<({String day, String label})> days;

  /// The one the meal goes on.
  final String selected;

  /// What a screen reader says of [selected], in place of the line over the
  /// choices.
  final String said;

  final ValueChanged<String> onSelected;

  /// The words describe more than one meal, each with a time of its own.
  final bool several;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          key: const Key('mealDaySaid'),
          container: true,
          liveRegion: true,
          label: said,
          excludeSemantics: true,
          child: Text(
            several
                ? context.l10n.describeDayLabelMeals
                : context.l10n.describeDayLabel,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: colors.secondaryLabel),
          ),
        ),
        const SizedBox(height: AppSpace.s4),
        Wrap(
          spacing: AppSpace.s8,
          runSpacing: AppSpace.s8,
          children: [for (final day in days) _choice(context, day)],
        ),
      ],
    );
  }

  Widget _choice(BuildContext context, ({String day, String label}) choice) {
    final colors = context.colors;
    final on = choice.day == selected;
    final ink = on ? colors.onAccentSoft : colors.label;
    // Not told apart by colour alone: the one in use has a tick.
    return Semantics(
      key: Key('mealDay_${choice.day}'),
      container: true,
      button: true,
      selected: on,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: on ? colors.accentSoft : colors.cell,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.m),
          side: BorderSide(color: on ? colors.accent : colors.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (on) return;
            HapticFeedback.selectionClick();
            onSelected(choice.day);
          },
          child: ConstrainedBox(
            constraints:
                BoxConstraints(minHeight: AppSpace.tapHeightOf(context)),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.s12, vertical: AppSpace.s8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (on) ...[
                    ExcludeSemantics(
                        child: Icon(Icons.check, size: 18, color: ink)),
                    const SizedBox(width: AppSpace.s4),
                  ],
                  Flexible(
                    child: unitText(
                      context.l10n,
                      choice.label,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: ink,
                          fontWeight: on ? FontWeight.w600 : null),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
