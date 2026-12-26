/// Logging a usual food again with one tap: what a row of My usual foods
/// does, on whichever screen shows it. Zero AI calls, nothing sent, so no
/// AI consent is asked, as for Enter manually.
library;

import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../core/contracts.dart';
import '../services/usual/usual_foods.dart';
import 'format.dart' show formatKcal;
import 'l10n.dart';
import 'large_text.dart';
import 'theme/app_dialog.dart';
import 'theme/tokens.dart';
import 'unit_text.dart';
import 'widgets/usual_offer_card.dart'
    show kUsualUndoSnackDuration, showUsualSnack, usualUndoPersists;
import 'write_failure_text.dart';

/// Logs [meal] again, now or on another [day], with the numbers it had, and
/// gives the id of the meal it logged. Null when it logged nothing: the user
/// did not want it again, the save failed, or another log was still running.
///
/// A similar meal of the last 3 h (say the watcher saved a photo of it), or
/// of that other day, asks "Log it again?" first; that check reads the meals
/// fresh. The message that it is logged has Undo, and [onUndone] runs once
/// Undo took the meal back. A failed save is said in a message too, or
/// handed to [onFailed] where a message would be out of sight.
///
/// [dayName] is [day] in the app's words, or null while that is now. It is
/// asked anew for each thing said: a page can stay open past midnight.
///
/// [context] belongs to the row's screen, which keeps its rows waiting
/// until this returns: a double tap logs once.
Future<int?> logUsualFood(
  BuildContext context,
  UsualFoods usual,
  UsualMeal meal, {
  String? day,
  String? Function()? dayName,
  VoidCallback? onUndone,
  ValueChanged<String>? onFailed,
}) async {
  final l = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  Meal? recent;
  try {
    recent = await usual.loggedRecently(meal, day: day);
  } catch (_) {
    recent = null; // unsure: a failed read never blocks the log
  }
  if (!context.mounted) return null;
  // Backed out during the read (popped, and still mounted for its exit
  // transition): "Log it again?" would open over the screen below, and its
  // Log again would find this screen gone and log nothing. Not asked, so
  // not logged, as Cancel and as on a disposed screen. A tap with no
  // similar meal still logs, with Undo.
  if (recent != null) {
    final left = !(ModalRoute.of(context)?.isActive ?? true);
    if (left ||
        await _confirmAgain(context, recent, dayName?.call()) != true) {
      return null;
    }
  }
  if (!context.mounted) return null;
  final named = dayName?.call();
  final undoBelow = isLargeText(context);
  final UsualLogResult? done;
  try {
    done = await usual.logAgain(meal, day: day);
  } catch (e) {
    final said = writeFailedText(l, e, l.usualLogFailed);
    if (onFailed != null) {
      onFailed(said);
    } else {
      showUsualSnack(messenger,
          SnackBar(key: const Key('usualLogFailed'), content: Text(said)));
    }
    return null;
  }
  if (done == null) return null; // another log was still running
  final said = named == null
      ? l.usualLoggedSnack(done.title, '~${formatKcal(done.kcal)}')
      : l.outcomeSavedOnDayMsg(
          named,
          '${done.title} · '
          '~${l.kcalAmount(formatKcal(done.kcal))}');
  final undo = SnackBarAction(
    label: l.assistUndo,
    onPressed: () async {
      var undone = false;
      try {
        undone = await usual.undoLog(done!);
      } catch (_) {}
      if (undone) {
        onUndone?.call();
      } else {
        showUsualSnack(
            messenger,
            SnackBar(
                key: const Key('usualUndoStale'),
                content: Text(l.usualUndoStale)));
      }
    },
  );
  showUsualSnack(messenger, SnackBar(
    key: const Key('usualLoggedSnack'),
    duration: kUsualUndoSnackDuration,
    persist: usualUndoPersists(messenger),
    content: undoBelow
        ? _UndoBelow(
            words: (lines) => unitText(l, said,
                maxLines: lines, overflow: TextOverflow.ellipsis),
            undo: undo)
        : unitText(l, said),
    action: undoBelow ? null : undo,
  ));
  return done.mealId;
}

/// "Log it again?" over [recent], a similar meal of the last 3 h, or of the
/// other [day] a tap logs on. That day stands above it then: the clock alone
/// reads as today's.
Future<bool?> _confirmAgain(BuildContext context, Meal recent, String? day) =>
    showDialog<bool>(
      context: context,
      builder: (ctx) => appAlertDialog(
        key: const Key('usualAgainDialog'),
        title: Text(ctx.l10n.usualAgainTitle),
        content: Text([
          ?day,
          ctx.l10n.usualAgainBody(
              usualMealTitle(recent.analysis), ctx.clock(recent.time)),
        ].join('\n')),
        actions: [
          TextButton(
              key: const Key('usualAgainCancel'),
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(ctx.l10n.cancel)),
          FilledButton(
              key: const Key('usualAgainConfirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(ctx.l10n.usualAgainConfirm)),
        ],
      ),
    );

/// The message on a logged meal at large text, where a line beside Undo
/// holds a few letters: [undo] stands below the words.
///
/// A message taller than the screen loses its end, and Undo is there. So the
/// words get the lines there is room for on the page the message is on, above
/// the + of a day, or above the + Log button and the tab bar of Today. The
/// message goes along when the user goes back, and is laid out anew there. A
/// longer food name ends in '…'; a screen reader still says all of it.
class _UndoBelow extends StatelessWidget {
  const _UndoBelow({required this.words, required this.undo});

  /// The words, in at most this many lines.
  final Widget Function(int maxLines) words;
  final Widget undo;

  /// What else takes height there: the margin of the button, the message's
  /// margin and its padding.
  static const double _rest = kFloatingActionButtonMargin + 12 + 2 * 14;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style;
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize!) *
        style.height!;
    // Null while the message moves along to another page.
    final page = Scaffold.maybeOf(context);
    final button = page?.widget.bottomNavigationBar == null
        ? 56 // the round + of a day
        : AppSpace.fabHeightOf(context) + AppSpace.tabBarHeight;
    return ConstrainedBox(
      constraints: BoxConstraints(
          maxHeight: max(
              0,
              MediaQuery.sizeOf(context).height -
                  // The page's inset: over a tab bar the message's own is 0.
                  MediaQuery.viewPaddingOf(page?.context ?? context).bottom -
                  button -
                  _rest)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: LayoutBuilder(
                builder: (context, box) =>
                    words(max(1, box.maxHeight ~/ line))),
          ),
          Align(alignment: AlignmentDirectional.centerEnd, child: undo),
        ],
      ),
    );
  }
}
