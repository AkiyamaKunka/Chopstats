/// The rows of the meals described in words that are no meals yet
/// (described_meals.dart), under the totals of Today and of a day in
/// History.
///
///  * On its way to the AI: a spinner, the words, "Estimating…", and an x.
///  * Not estimated: the words and the reason, with Retry, Edit text and an
///    x. It stays until the user does something about it.
///  * Logged: "Meal logged: Beef noodle soup — ~650 kcal" in the place of the
///    words, for [DescribedMeals.loggedFor]; a tap goes to the meal. Its card
///    is in the list by then, and the row goes.
///
/// The x takes a description out at once, with Undo in a snackbar.
///
/// Screen readers: the line that changes is a live region, so that it is
/// said when it does. The words are not part of it.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OrdinalSortKey;

import '../ai_consent.dart' show ensureAiConsent;
import '../described_meals.dart';
import '../in_view.dart';
import '../l10n.dart';
import '../screens/add_flow.dart' show editDescription;
import '../screens/day_detail_screen.dart' show dayTitle;
import '../../core/coerce.dart' show otherDay;
import '../theme/tokens.dart';
import '../unit_text.dart';
import 'grouped.dart' show GroupedCard, kGroupInset;
import 'reply_note.dart';
import 'small_spinner.dart';
import 'usual_offer_card.dart'
    show kUsualUndoSnackDuration, showUsualSnack, usualUndoPersists;

class DescribedMealsRows extends StatelessWidget {
  const DescribedMealsRows({
    super.key,
    required this.line,
    required this.onShow,
    this.day,
    this.margin = const EdgeInsets.fromLTRB(kGroupInset, 8, kGroupInset, 0),
    this.now,
  });

  final DescribedMeals line;

  /// Goes to the meal of a row that says it was logged.
  final void Function(DescribedMeal entry) onShow;

  /// The rows of this day only ('YYYY-MM-DD'), on its own page. Null shows
  /// every one, and names the day of those for another day than today.
  final String? day;

  /// Around each row's cell.
  final EdgeInsets margin;

  /// The clock that says which day is today; null is the device's.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: line,
        builder: (context, _) {
          final rows = Column(
            children: [
              for (final entry in line.entries)
                if (day == null || entry.day == day)
                  _DescribedRow(
                    key: ObjectKey(entry),
                    line: line,
                    entry: entry,
                    onShow: onShow,
                    namesDay: day == null,
                    margin: margin,
                    now: now ?? DateTime.now,
                  ),
            ],
          );
          // As Today's row for the photo scan opens and closes: the meals
          // under it slide instead of jumping. (An AnimatedSize of zero
          // duration asserts in its layout.)
          final duration = AppMotion.of(context, AppMotion.standard);
          if (duration == Duration.zero) return rows;
          return AnimatedSize(
            duration: duration,
            curve: AppMotion.curve,
            alignment: Alignment.topCenter,
            child: rows,
          );
        },
      );
}

class _DescribedRow extends StatefulWidget {
  const _DescribedRow({
    super.key,
    required this.line,
    required this.entry,
    required this.onShow,
    required this.namesDay,
    required this.margin,
    required this.now,
  });

  final DescribedMeals line;
  final DescribedMeal entry;
  final void Function(DescribedMeal entry) onShow;
  final bool namesDay;
  final EdgeInsets margin;
  final DateTime Function() now;

  @override
  State<_DescribedRow> createState() => _DescribedRowState();
}

class _DescribedRowState extends State<_DescribedRow> {
  /// On the sign the row starts with: with it in view, so is what the row
  /// says, whatever the text size.
  final GlobalKey _lead = GlobalKey();
  bool _askingConsent = false;

  @override
  void initState() {
    super.initState();
    widget.line.enter(widget.entry, _inView);
  }

  @override
  void dispose() {
    widget.line.leave(widget.entry, _inView);
    super.dispose();
  }

  bool _inView() {
    if (!mounted) return false;
    final lead = _lead.currentContext;
    return lead != null &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        // Off for the tabs behind the one that is open (app.dart).
        TickerMode.valuesOf(context).enabled &&
        wholeInView(lead);
  }

  /// The AI may be another one than the user allowed when they described the
  /// meal: asked again, as before every send (App Store 5.1.2(i)).
  Future<void> _retry() async {
    if (_askingConsent) return;
    _askingConsent = true;
    final allowed = await ensureAiConsent(context, widget.line.settings);
    _askingConsent = false;
    if (allowed) widget.line.retry(widget.entry);
  }

  void _remove() {
    final line = widget.line, entry = widget.entry;
    if (!line.remove(entry)) return;
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    showUsualSnack(
        messenger,
        SnackBar(
          key: const Key('describedRemovedSnack'),
          duration: kUsualUndoSnackDuration,
          persist: usualUndoPersists(messenger),
          content: Text(l.describedRemoved),
          action: SnackBarAction(
              label: l.assistUndo, onPressed: () => line.putBack(entry)),
        ));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final entry = widget.entry;
    final colors = context.colors;
    final theme = Theme.of(context);
    final main = theme.textTheme.bodyMedium?.copyWith(color: colors.label);
    final small =
        theme.textTheme.bodySmall?.copyWith(color: colors.secondaryLabel);
    final now = widget.now();
    final logged = entry.state == DescribedState.logged;
    final failed = entry.state == DescribedState.failed;
    final day = widget.namesDay && !logged ? otherDay(entry.day, now) : null;

    final line = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: SizedBox(
            key: _lead,
            width: 22,
            height: 22,
            child: Center(
              child: switch (entry.state) {
                DescribedState.estimating => const SmallSpinner(size: 20),
                DescribedState.failed => Icon(Icons.warning_amber_rounded,
                    size: 22, color: colors.warning),
                DescribedState.logged => Icon(Icons.check_circle_rounded,
                    size: 22, color: colors.success),
              },
            ),
          ),
        ),
        const SizedBox(width: AppSpace.s12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!logged)
                Text(entry.text,
                    key: const Key('describedWords'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: main),
              // One node through every state (its key), so that a change is
              // said. A logged row is one button, and this is its name.
              Semantics(
                key: const Key('describedStatus'),
                container: !logged,
                liveRegion: true,
                child: Padding(
                  padding: EdgeInsets.only(top: logged ? 0 : 2),
                  child: unitText(
                    l,
                    switch (entry.state) {
                      DescribedState.estimating => l.describeEstimating,
                      DescribedState.failed => ReplyNote.withoutGlyph(
                          entry.reasonIn(l) ?? l.describedFailed),
                      DescribedState.logged =>
                        describedLoggedLine(l, entry, now: now),
                    },
                    style: logged ? main : small,
                  ),
                ),
              ),
              if (day != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(l.describeOnDay(dayTitle(context, day, now)),
                      key: const Key('describedDay'), style: small),
                ),
              if (failed) ...[
                const SizedBox(height: AppSpace.s12),
                Wrap(
                  spacing: AppSpace.s8,
                  runSpacing: AppSpace.s8,
                  children: [
                    FilledButton.tonal(
                      key: const Key('describedRetry'),
                      onPressed: _retry,
                      child: Text(l.retry),
                    ),
                    TextButton(
                      key: const Key('describedEdit'),
                      onPressed: () => editDescription(
                          context, widget.line, entry,
                          now: widget.now),
                      child: Text(l.describedEdit),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );

    if (logged) {
      return GroupedCard(
        key: const Key('describedRow'),
        margin: widget.margin,
        padding: const EdgeInsets.all(AppSpace.cardPadding),
        onTap: () => widget.onShow(entry),
        child: line,
      );
    }
    return GroupedCard(
      key: const Key('describedRow'),
      margin: widget.margin,
      // The x is as large as a finger needs: its own space stands in for the
      // cell's padding on its sides.
      padding: const EdgeInsets.fromLTRB(AppSpace.cardPadding, 4, 4, 4),
      // A screen reader comes to the x last, though it stands at the top.
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                sortKey: const OrdinalSortKey(0),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      vertical: AppSpace.cardPadding - 4),
                  child: line,
                ),
              ),
            ),
            Semantics(
              sortKey: const OrdinalSortKey(1),
              child: IconButton(
                key: const Key('describedRemove'),
                tooltip: l.describedRemove,
                icon: const Icon(Icons.close),
                onPressed: _remove,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
