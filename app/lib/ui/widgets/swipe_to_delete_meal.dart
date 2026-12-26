/// A swipe to the left on a meal's card deletes the meal, after the question
/// that Edit meal's own Delete asks: Today's cards and a day page's rows, as
/// the days on Body do.
library;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import '../../core/contracts.dart';
import '../format.dart' show displayTotalCalories, mealDescription;
import '../l10n.dart';
import '../meal_in_use.dart';
import '../meal_thumbs.dart';
import '../refresh_signal.dart';
import '../theme/app_theme.dart';
import '../unit_text.dart';
import '../write_failure_text.dart';
import 'grouped.dart' show GroupedCard, kCellRadius;

class SwipeToDeleteMeal extends StatelessWidget {
  const SwipeToDeleteMeal({
    super.key,
    required this.dao,
    required this.meal,
    required this.margin,
    required this.onDeleted,
    required this.builder,
    this.thumbs,
    this.inUse,
  });

  final MealsDao dao;
  final Meal meal;

  /// The card's own margin: the red stands behind its cell.
  final EdgeInsets margin;

  /// Reads the list again. The card is gone from it then.
  final Future<void> Function() onDeleted;
  final MealThumbResolver? thumbs;

  /// Held while the question is open, as the editor holds the meal it shows:
  /// no restaurant answer is written to it meanwhile.
  final MealInUseRegistry? inUse;

  /// The card. It takes the actions it is given ([GroupedCard.actions]):
  /// Delete by name, for VoiceOver and TalkBack, which use a swipe for
  /// themselves.
  final Widget Function(Map<CustomSemanticsAction, VoidCallback> actions)
      builder;

  @override
  Widget build(BuildContext context) => Dismissible(
        key: ValueKey('swipeMeal${meal.id}'),
        direction: DismissDirection.endToStart,
        background: Padding(
          padding: margin,
          child: DecoratedBox(
            key: const Key('mealDeleteBackground'),
            decoration: BoxDecoration(
                color: context.colors.dangerFill,
                borderRadius: BorderRadius.circular(kCellRadius)),
            child: const Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Padding(
                padding: EdgeInsetsDirectional.only(end: AppSpace.s20),
                child: Icon(Icons.delete_rounded, color: Color(0xFFFFFFFF)),
              ),
            ),
          ),
        ),
        // Never "dismissed" for the widget: a deleted meal leaves with the
        // list that is read again, and any other card goes back.
        confirmDismiss: (_) async {
          await _delete(context);
          return false;
        },
        child: builder({
          CustomSemanticsAction(label: context.l10n.delete): () =>
              _delete(context),
        }),
      );

  Future<void> _delete(BuildContext context) async {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final hold = inUse?.acquire(meal.id);
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(l.editorDeleteTitle),
          // The card has slid away under the question: it names the meal.
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(mealDescription(meal.analysis, fallback: l.nlUnnamedMeal),
                  style: TextStyle(
                      color: ctx.colors.label, fontWeight: FontWeight.w600)),
              // Which one, of two with the same name. The day is the page's.
              unitText(
                  l,
                  '${context.clock(meal.time)} · '
                  '~${l.kcalAmount(displayTotalCalories(meal.analysis))}',
                  key: const Key('deleteMealWhich')),
              const SizedBox(height: AppSpace.s8),
              Text(l.editorDeleteBody),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(l.cancel)),
            FilledButton(
                key: const Key('confirmDeleteMeal'),
                style: AppButtonStyles.destructive(ctx),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(l.delete)),
          ],
        ),
      );
      if (ok != true) return;
      await dao.deleteMeal(meal.id);
    } catch (e) {
      debugPrint('Meal card: delete failed (${e.runtimeType})');
      messenger.showSnackBar(SnackBar(
          content: Text(writeFailedText(l, e, l.editorDeleteFailed))));
      return;
    } finally {
      hold?.release();
    }
    thumbs?.evict(meal.id);
    signalMealsChanged();
    await onDeleted();
  }
}
