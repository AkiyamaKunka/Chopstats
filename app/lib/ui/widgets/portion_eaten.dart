// What an open item row of Edit meal says under its Portion field while its
// numbers are for a part of that amount: a leftovers photo, or the user in
// Quick check, took off what was not eaten (core/leftover_logic.dart). The
// name keeps the amount that was served, and "140 g" beside half of its
// calories would read as a wrong estimate.
import 'package:flutter/material.dart';

import '../../core/leftover_logic.dart' show EatenPart;
import '../l10n.dart';
import '../theme/tokens.dart' show AppThemeContext;
import 'meal_check_panel.dart' show mealShareSpoken, mealShareText;

export '../../core/leftover_logic.dart' show EatenPart;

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
          final (shown, spoken) = _words(context.l10n, part);
          return Padding(
            padding: padding,
            child: Text(
              shown,
              semanticsLabel: spoken,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: context.colors.secondaryLabel),
            ),
          );
        },
      );

  /// "Leftovers deducted. Ate ~50%" when a photo said so, which is an
  /// estimate, and "Ate ½" when the user did; as drawn and as read aloud.
  static (String, String) _words(AppLocalizations l, EatenPart part) {
    final share = part.share;
    if (!part.byPhoto) {
      return (
        l.mealCardAte(mealShareText(l, share)),
        l.mealCardAte(mealShareSpoken(l, share)),
      );
    }
    final gap = l.localeName.startsWith('zh') ? '' : ' ';
    final said = '${l.leftoverApplied}$gap'
        '${l.mealCardAte('~${(share * 100).round()}%')}';
    return (said, said);
  }
}
