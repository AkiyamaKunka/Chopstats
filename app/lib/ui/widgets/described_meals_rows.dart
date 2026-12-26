/// The rows of the meals described in words that are no meals yet
/// (described_meals.dart), under the totals of Today and of a day in
/// History.
///
///  * On its way to the AI: a spinner, the words, "Estimating…", and an x.
///  * Not estimated: the words and the reason, with Retry, Edit text and an
///    x. It stays until the user does something about it. While the daily
///    limit of a Gemini model holds it, the lighter model stands in the
///    place of Retry (lighter_model.dart): Retry could send nothing. After a
///    refusal of the key, the model or the account, Fix (it opens AI Provider)
///    stands before Retry; where only other words help, Edit text does.
///  * Logged: "Meal logged: Beef noodle soup — ~650 kcal" in the place of the
///    words, for [DescribedMeals.loggedFor]; a tap goes to the meal. Its card
///    is in the list by then, and the row goes.
///
/// The x takes a description out at once, with Undo in a snackbar.
///
/// Screen readers: the line that changes is a live region, so that it is
/// said when it does. When a message says it ([DescribedMeal.saidElsewhere]),
/// the row does once the user goes to it. The words are not part of it.
library;

import 'dart:async' show FutureOr, Timer, unawaited;
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OrdinalSortKey;

import '../ai_consent.dart' show ensureAiConsent;
import '../described_meals.dart';
import '../in_view.dart';
import '../l10n.dart';
import '../large_text.dart' show isLargeText;
import '../lighter_model.dart';
import '../screens/add_flow.dart' show editDescription;
import '../screens/day_detail_screen.dart' show dayTitle;
import '../../core/coerce.dart' show otherDay;
import '../../core/contracts.dart' show DescribeHelp;
import '../theme/tokens.dart';
import '../unit_text.dart';
import 'grouped.dart' show GroupedCard, kGroupInset;
import 'reply_note.dart';
import 'small_spinner.dart';
import 'usual_offer_card.dart'
    show kUsualUndoSnackDuration, showUsualSnack, usualUndoPersists;

class DescribedMealsRows extends StatefulWidget {
  const DescribedMealsRows({
    super.key,
    required this.line,
    required this.onShow,
    this.day,
    this.onUseLighter,
    this.onOpenAiProvider,
    this.margin = const EdgeInsets.fromLTRB(kGroupInset, 8, kGroupInset, 0),
    this.now,
  });

  final DescribedMeals line;

  /// Goes to the meal of a row that says it was logged.
  final void Function(DescribedMeal entry) onShow;

  /// The rows of this day only ('YYYY-MM-DD'), on its own page. Null shows
  /// every one, and names the day of those for another day than today.
  final String? day;

  /// Puts the lighter model in use. Null: [useLighterModel] alone.
  final Future<void> Function(String model)? onUseLighter;

  /// Opens AI Provider, and completes when the user is back. Null shows no
  /// button for it.
  final FutureOr<void> Function()? onOpenAiProvider;

  /// Around each row's cell.
  final EdgeInsets margin;

  /// The clock that says which day is today; null is the device's.
  final DateTime Function()? now;

  @override
  State<DescribedMealsRows> createState() => _DescribedMealsRowsState();
}

class _DescribedMealsRowsState extends State<DescribedMealsRows> {
  /// While it runs, a row has just gone, or closed over its reason, for a
  /// tap, and something else would stand under the finger: the second tap of
  /// a double tap is not meant for the next row. Nor for a meal under the
  /// rows: they keep the height they had.
  Timer? _tapped;
  double _height = 0;

  void _onTapped() {
    _tapped?.cancel();
    // As it is on the screen: the line has changed, and the rows not yet.
    final box = context.findRenderObject();
    setState(() {
      _height = box is RenderBox && box.hasSize ? box.size.height : 0;
      _tapped = Timer(kDoubleTapTimeout, () => setState(() => _tapped = null));
    });
  }

  @override
  void dispose() {
    _tapped?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.line,
        builder: (context, _) {
          final day = widget.day;
          final rows = IgnorePointer(
            ignoring: _tapped != null,
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(minHeight: _tapped == null ? 0 : _height),
              child: Column(
                children: [
                  for (final entry in widget.line.entries)
                    if (day == null || entry.day == day)
                      _DescribedRow(
                        key: ObjectKey(entry),
                        line: widget.line,
                        entry: entry,
                        onShow: widget.onShow,
                        onTapped: _onTapped,
                        namesDay: day == null,
                        onUseLighter: widget.onUseLighter,
                        onOpenAiProvider: widget.onOpenAiProvider,
                        margin: widget.margin,
                        now: widget.now ?? DateTime.now,
                      ),
                ],
              ),
            ),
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
    required this.onTapped,
    required this.namesDay,
    required this.onUseLighter,
    required this.onOpenAiProvider,
    required this.margin,
    required this.now,
  });

  final DescribedMeals line;
  final DescribedMeal entry;
  final void Function(DescribedMeal entry) onShow;

  /// Retry or the x was tapped, and the rows are about to be shorter.
  final VoidCallback onTapped;
  final bool namesDay;
  final Future<void> Function(String model)? onUseLighter;
  final FutureOr<void> Function()? onOpenAiProvider;
  final EdgeInsets margin;
  final DateTime Function() now;

  @override
  State<_DescribedRow> createState() => _DescribedRowState();
}

class _DescribedRowState extends State<_DescribedRow> {
  /// On the line that says what became of it: what the row is there for.
  final GlobalKey _status = GlobalKey();
  bool _askingConsent = false;
  Timer? _looking;

  @override
  void initState() {
    super.initState();
    widget.line.enter(widget.entry, _inView);
    widget.line.looks.addListener(_look);
    _look();
  }

  @override
  void dispose() {
    _looking?.cancel();
    widget.line.looks.removeListener(_look);
    widget.line.leave(widget.entry, _inView);
    super.dispose();
  }

  /// On the page the user sees: not one under another page or a dialog, nor
  /// a tab behind the one that is open (app.dart).
  bool get _pageInFront =>
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      TickerMode.valuesOf(context).enabled;

  /// Of a line in large text, or a reason longer than the page, its first
  /// lines: what one meal came to can take most of a small phone.
  bool _inView() {
    if (!mounted) return false;
    final status = _status.currentContext;
    if (status == null || !_pageInFront) return false;
    final rest = longerThanView(status) || isLargeText(context)
        ? math.max(
            0.0,
            (status.findRenderObject()! as RenderBox).size.height -
                MediaQuery.textScalerOf(context).scale(40))
        : 0.0;
    return wholeInView(status, inset: EdgeInsets.only(bottom: rest));
  }

  /// The user has just put this one in line, or asks to see it. The page is
  /// at its top by now, which in large text can end above the row.
  void _look() {
    if (!identical(widget.line.looked, widget.entry)) return;
    _looking?.cancel();
    // Once the rows have opened: the end of a page without meals, where the
    // row stands, moves down with them.
    _looking = Timer(AppMotion.standard * 1.5, () async {
      if (!_pageInFront) return;
      await _bringIntoView();
      // Not before: a screen reader may not say what is out of view.
      if (mounted) widget.line.sawLooked(widget.entry);
    });
  }

  /// Moves the page to the line that says what becomes of it, when that is
  /// not in view.
  Future<void> _bringIntoView() async {
    final status = _status.currentContext;
    if (status == null || _inView()) return;
    await Scrollable.ensureVisible(status,
        alignment: longerThanView(status) ? 0 : 0.5,
        duration: AppMotion.of(context, AppMotion.standard),
        curve: AppMotion.curve);
  }

  /// The AI may be another one than the user allowed when they described the
  /// meal: asked again, as before every send (App Store 5.1.2(i)).
  ///
  /// [lighter]: the model to send it with, put in use first. With it, or
  /// once AI Provider was [changed], the others that waited for the same go
  /// on too.
  Future<void> _retry({String? lighter, bool changed = false}) async {
    if (_askingConsent) return;
    _askingConsent = true;
    final settings = widget.line.settings;
    final allowed = await ensureAiConsent(context, settings);
    if (allowed && lighter != null && mounted) {
      final use = widget.onUseLighter;
      await (use == null
          ? useLighterModel(context, settings, lighter)
          : use(lighter));
    }
    _askingConsent = false;
    if (!allowed) return;
    if (lighter != null || changed) {
      widget.line.retryHeld();
    } else {
      widget.line.retry(widget.entry);
    }
    if (!mounted) return;
    widget.onTapped();
    // The button stood under the reason, which is gone in the next frame: in
    // large text the row can end above what one sees.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_bringIntoView());
    });
  }

  /// The key, the model or the AI service is put right there. Back without a
  /// change, nothing is sent: it would be refused the same.
  Future<void> _openAiProvider() async {
    final settings = widget.line.settings;
    Object now() => (
          settings.provider,
          settings.apiKey,
          settings.model,
          settings.serverBaseUrl,
          settings.serverBackend,
          settings.serverModel,
        );
    final before = now();
    await widget.onOpenAiProvider!();
    if (mounted &&
        widget.entry.state == DescribedState.failed &&
        now() != before) {
      await _retry(changed: true);
    }
  }

  void _remove() {
    final line = widget.line, entry = widget.entry;
    if (!line.remove(entry)) return;
    widget.onTapped();
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    showUsualSnack(
        messenger,
        SnackBar(
          key: const Key('describedRemovedSnack'),
          // As in picked_photos_row.dart.
          actionOverflowThreshold: isLargeText(context) ? 0 : null,
          duration: kUsualUndoSnackDuration,
          persist: usualUndoPersists(messenger),
          content: Text(l.describedRemoved),
          action: SnackBarAction(
              label: l.assistUndo, onPressed: () => line.putBack(entry)),
        ));
  }

  static Widget _button(
          {required Key key,
          required bool filled,
          required VoidCallback onPressed,
          required String label}) =>
      filled
          ? FilledButton.tonal(
              key: key, onPressed: onPressed, child: Text(label))
          : TextButton(key: key, onPressed: onPressed, child: Text(label));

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
    final lighter = failed ? widget.line.lighterFor(entry) : null;
    final edit = _button(
        key: const Key('describedEdit'),
        filled: entry.help == DescribeHelp.words,
        onPressed: () =>
            editDescription(context, widget.line, entry, now: widget.now),
        label: l.describedEdit);
    final fix = entry.help == DescribeHelp.settings &&
        widget.onOpenAiProvider != null;

    // At accessibility text sizes the words have the whole width, under the
    // sign and the x: between them, a line had no room for "Yesterday".
    final large = isLargeText(context);
    final sign = ExcludeSemantics(
      child: SizedBox(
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
    );
    final line = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!large) ...[sign, const SizedBox(width: AppSpace.s12)],
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!logged)
                Text(entry.text,
                    key: const Key('describedWords'),
                    maxLines: large ? 4 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: main),
              // One node through every state (its key), so that a change is
              // said; another one when it is said later than it changed,
              // which TalkBack does for a new node only. A logged row is one
              // button, and this is its name.
              KeyedSubtree(
                key: ValueKey(entry.saidElsewhere),
                child: Semantics(
                  key: const Key('describedStatus'),
                  container: !logged,
                  liveRegion: !entry.saidElsewhere,
                  child: Padding(
                    key: _status,
                    padding: EdgeInsets.only(top: logged ? 0 : 2),
                    child: unitText(
                      l,
                      switch (entry.state) {
                        DescribedState.estimating => l.describeEstimating,
                        DescribedState.failed => ReplyNote.withoutGlyph(
                            widget.line.reasonOf(entry, l, now: now) ??
                                l.describedFailed),
                        DescribedState.logged =>
                          describedLoggedLine(l, entry, now: now),
                      },
                      style: logged ? main : small,
                    ),
                  ),
                ),
              ),
              if (day != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: unitText(
                      l,
                      failed
                          ? l.describedForDay(dayTitle(context, day, now))
                          : l.describeOnDay(dayTitle(context, day, now)),
                      key: const Key('describedDay'),
                      style: small),
                ),
              if (failed) ...[
                const SizedBox(height: AppSpace.s12),
                Wrap(
                  spacing: AppSpace.s8,
                  runSpacing: AppSpace.s8,
                  children: [
                    if (fix)
                      FilledButton.tonal(
                        // Short: "AI Provider" is cut at the largest text.
                        key: const Key('describedFix'),
                        onPressed: _openAiProvider,
                        child: Text(l.fixAction),
                      ),
                    if (entry.help == DescribeHelp.words) edit,
                    if (lighter == null)
                      _button(
                          key: const Key('describedRetry'),
                          filled: !fix && entry.help != DescribeHelp.words,
                          onPressed: _retry,
                          label: l.retry)
                    else
                      FilledButton.tonal(
                        key: const Key('describedUseLighter'),
                        onPressed: () => _retry(lighter: lighter),
                        child: Text(l.lighterModelUse),
                      ),
                    if (entry.help != DescribeHelp.words) edit,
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
        child: large
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [sign, const SizedBox(height: AppSpace.s8), line],
              )
            : line,
      );
    }
    // A screen reader comes to the x last, though it stands at the top.
    final words = Semantics(
      container: true,
      explicitChildNodes: true,
      sortKey: const OrdinalSortKey(0),
      child: line,
    );
    final remove = Semantics(
      sortKey: const OrdinalSortKey(1),
      child: IconButton(
        key: const Key('describedRemove'),
        tooltip: l.describedRemove,
        icon: const Icon(Icons.close),
        onPressed: _remove,
      ),
    );
    return GroupedCard(
      key: const Key('describedRow'),
      margin: widget.margin,
      // The x is as large as a finger needs: its own space stands in for the
      // cell's padding on its sides.
      padding: const EdgeInsets.fromLTRB(AppSpace.cardPadding, 4, 4, 4),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: large
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [sign, const Spacer(), remove]),
                  Padding(
                    // The x's side of the card has 4 pt of its padding.
                    padding: const EdgeInsets.only(
                        right: AppSpace.cardPadding - 4,
                        bottom: AppSpace.cardPadding - 4),
                    child: words,
                  ),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: AppSpace.cardPadding - 4),
                      child: words,
                    ),
                  ),
                  remove,
                ],
              ),
      ),
    );
  }
}
