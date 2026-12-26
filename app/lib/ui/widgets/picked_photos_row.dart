/// Today's row for the photos picked in Recent photos
/// (picked_photo_queue.dart), under the totals.
///
/// That screen says "You can go back" while they are analyzed, which takes a
/// good part of a minute for each. Today had nothing to show for them then:
/// it read "No meals logged yet today", and the photo was picked again. The
/// photos the app finds by itself and the meals described in words have rows
/// here too (photo_scan_row.dart, described_meals_rows.dart).
///
/// A spinner, "Analyzing your photos: 2 of 3" and where the result comes; a
/// tap opens Recent photos, which shows them in their line. What a photo came
/// to is said in the app's snackbar, and the row goes with the last one. A
/// photo of the system picker is in no line, and nothing shows it: its row is
/// no button, as a tap would only open the picker again.
///
/// When the line has ended early (no connection, a refused key) and its screen
/// was left, the row says how many photos are not analyzed yet and why, with
/// Retry and an x ([PickedPhotoQueue.waitsOnToday]). They were dropped then,
/// and a meal was missing from the day without a word.
///
/// Screen readers: its name does not count, as with the photo scan's row. A
/// live region is read out again when its name changes, and that would be
/// once for every photo.
library;

import 'dart:async' show Timer;

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';

import '../ai_consent.dart' show ensureAiConsent;
import '../ai_setup.dart' show AiFix, aiFixFor, aiSetUpSince;
import '../l10n.dart';
import '../large_text.dart' show isLargeText;
import '../lighter_model.dart';
import '../outcome_text.dart';
import '../picked_photo_queue.dart';
import '../theme/tokens.dart';
import '../unit_text.dart' show noBreakSpace;
import 'grouped.dart' show GroupedCard, kGroupInset;
import 'meal_parts.dart' show scaledGlyph;
import 'small_spinner.dart';
import 'usual_offer_card.dart'
    show kUsualUndoSnackDuration, showUsualSnack, usualUndoPersists;

class PickedPhotosRow extends StatefulWidget {
  const PickedPhotosRow(
      {super.key, required this.line, this.onShow, this.onFix});

  final PickedPhotoQueue line;

  /// Opens Recent photos, for the photos of the line; null: the row is no
  /// button.
  final VoidCallback? onShow;

  /// Opens the page of this fix, and completes when the user is back; null:
  /// the way there is that of Recent photos.
  final Future<void> Function(AiFix fix)? onFix;

  @override
  State<PickedPhotosRow> createState() => _PickedPhotosRowState();
}

class _PickedPhotosRowState extends State<PickedPhotosRow> {
  PickedPhotoQueue get line => widget.line;

  /// While it runs, Retry or the x was just tapped and something else stands
  /// there: the second tap of a double tap is not meant for that. The row
  /// keeps its height for as long, so it is not for a meal under it either.
  Timer? _tapped;
  double _height = 0;

  void _onTapped() {
    _tapped?.cancel();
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
        listenable: line,
        builder: (context, _) {
          final row = line.checking || line.checkingOutside
              ? _row(context)
              : line.waitsOnToday
                  ? _WaitingRow(
                      line: line,
                      onShow: widget.onShow,
                      onFix: widget.onFix,
                      onTapped: _onTapped)
                  : const SizedBox(width: double.infinity);
          final child = IgnorePointer(
            ignoring: _tapped != null,
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(minHeight: _tapped == null ? 0 : _height),
              child: row,
            ),
          );
          // As the other rows here open and close: the meals under it slide
          // instead of jumping. (An AnimatedSize of zero duration asserts in
          // its layout.)
          final duration = AppMotion.of(context, AppMotion.standard);
          if (duration == Duration.zero) return child;
          return AnimatedSize(
            duration: duration,
            curve: AppMotion.curve,
            alignment: Alignment.topCenter,
            child: child,
          );
        },
      );

  Widget _row(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = context.colors;
    final inLine = line.checking;
    final onShow = inLine ? widget.onShow : null;
    final current = inLine ? line.current : 1;
    final total = inLine ? line.total : 1;
    final text = l.todayPickedChecking(current, total);
    // "2 of 3" stays on one line.
    final count = l.todayScanCheckingValue(current, total);
    // As in [_WaitingRowState._card].
    final large = isLargeText(context);
    const spinner = SizedBox.square(
      dimension: 22,
      child: Center(
        child: SmallSpinner(key: Key('pickedPhotosSpinner'), size: 20),
      ),
    );
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
            TextSpan(
                text: text.replaceFirst(
                    count, count.replaceAll(' ', noBreakSpace)),
                semanticsLabel: text),
            key: const Key('pickedPhotosRowText'),
            style:
                theme.textTheme.bodyMedium?.copyWith(color: colors.label)),
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.s2),
          child: Text(l.todayPickedNote,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: colors.secondaryLabel)),
        ),
      ],
    );
    final chevron = onShow == null
        ? null
        : Icon(Icons.chevron_right_rounded,
            size: scaledGlyph(context, 20), color: colors.tertiaryLabel);
    return GroupedCard(
      key: const Key('pickedPhotosRow'),
      margin: const EdgeInsets.fromLTRB(kGroupInset, 8, kGroupInset, 0),
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      onTap: onShow,
      child: Semantics(
        liveRegion: true,
        label: l.todayPickedChecking(1, 1),
        value: total == 1 ? null : l.todayScanCheckingValue(current, total),
        hint: l.todayPickedNote,
        excludeSemantics: true,
        child: large
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [spinner, const Spacer(), ?chevron]),
                  const SizedBox(height: AppSpace.s8),
                  words,
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  spinner,
                  const SizedBox(width: AppSpace.s12),
                  Expanded(child: words),
                  if (chevron != null) ...[
                    const SizedBox(width: AppSpace.s4),
                    chevron,
                  ],
                ],
              ),
      ),
    );
  }
}

/// The photos of a line that ended early and was left: how many, why, and
/// Retry; Fix or Set up AI first where only the AI's settings can put it right.
/// Under the daily limit a tap opens Recent photos, whose bar has the way on.
class _WaitingRow extends StatefulWidget {
  const _WaitingRow(
      {required this.line,
      required this.onShow,
      required this.onFix,
      required this.onTapped});

  final PickedPhotoQueue line;
  final VoidCallback? onShow;
  final Future<void> Function(AiFix fix)? onFix;

  /// Retry or the x was tapped, and the row is about to change.
  final VoidCallback onTapped;

  @override
  State<_WaitingRow> createState() => _WaitingRowState();
}

class _WaitingRowState extends State<_WaitingRow> {
  bool _asking = false;

  /// The consent first, as before every send: the AI service may be another
  /// one than the user allowed when they picked the photos.
  Future<void> _retry() async {
    if (_asking) return;
    _asking = true;
    final line = widget.line;
    final allowed = await ensureAiConsent(context, line.settings);
    _asking = false;
    if (!allowed || !line.waitsOnToday) return;
    if (mounted) widget.onTapped();
    line.retry();
  }

  /// The key, the model or the AI service is put right there, and the photos go
  /// on. Back without a change, nothing is sent: it would be refused the same.
  Future<void> _fix(AiFix fix) async {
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
    await widget.onFix!(fix);
    if (mounted && widget.line.waitsOnToday && now() != before) await _retry();
  }

  void _remove() {
    final line = widget.line;
    final count = line.unanswered;
    widget.onTapped();
    final putBack = line.takeAway();
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    showUsualSnack(
        messenger,
        SnackBar(
          key: const Key('pickedRemovedSnack'),
          // Under the words: beside them, it left room for "logg" of "logged".
          actionOverflowThreshold: isLargeText(context) ? 0 : null,
          duration: kUsualUndoSnackDuration,
          persist: putBack != null && usualUndoPersists(messenger),
          content: Text(l.todayPickedRemoved(count)),
          action: putBack == null
              ? null
              : SnackBarAction(label: l.assistUndo, onPressed: putBack),
        ));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: widget.line.settings.changes,
      builder: (context, _) => _card(context));

  Widget _card(BuildContext context) {
    final line = widget.line;
    final outcome = line.whyNow;
    if (outcome == null) return const SizedBox(width: double.infinity);
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = context.colors;
    final settings = line.settings;
    final setUpSince = aiSetUpSince(settings, outcome);
    final lighter = lighterModelForPicked(settings, outcome);
    final fix = setUpSince || lighter != null || widget.onFix == null
        ? null
        : aiFixFor(outcome);
    // A key can have been put right in Settings: Retry stands beside Fix.
    final canRetry = lighter == null &&
        settings.canAnalyze &&
        (setUpSince || fix != null || aiFixFor(outcome) == null);
    final onShow = widget.onShow;
    final why = lighter != null
        ? lighterModelPickedText(l, settings, lighter)
        : setUpSince
            ? l.pickedNotSentYet
            : pickedWaitingText(l, outcome,
                pausedUntil: settings.quotaPauseUntil);
    // At accessibility text sizes the words have the whole width, under the
    // sign and the x: between them, a line had no room for "analyzed".
    final large = isLargeText(context);
    final sign = ExcludeSemantics(
      child: SizedBox.square(
        dimension: 22,
        child: Icon(Icons.warning_amber_rounded,
            size: 22, color: colors.warning),
      ),
    );
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.todayPickedWaiting(line.unanswered),
            key: const Key('pickedWaitingText'),
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: colors.label)),
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.s2),
          child: Text(why,
              key: const Key('pickedWaitingWhy'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: colors.secondaryLabel)),
        ),
        if (canRetry || fix != null || onShow != null) ...[
          const SizedBox(height: AppSpace.s12),
          Wrap(
            spacing: AppSpace.s8,
            runSpacing: AppSpace.s8,
            children: [
              if (fix != null)
                FilledButton.tonal(
                  key: const Key('pickedWaitingFix'),
                  onPressed: () => _fix(fix),
                  child: Text(fix == AiFix.setUp
                      ? l.setUpAi
                      : l.fixAction),
                ),
              if (canRetry && fix != null)
                TextButton(
                  key: const Key('pickedWaitingRetry'),
                  onPressed: _retry,
                  child: Text(l.retry),
                )
              else if (canRetry)
                FilledButton.tonal(
                  key: const Key('pickedWaitingRetry'),
                  onPressed: _retry,
                  child: Text(l.retry),
                )
              else if (fix == null)
                FilledButton.tonal(
                  key: const Key('pickedWaitingShow'),
                  onPressed: onShow,
                  child: Text(l.addPhotosTitle),
                ),
            ],
          ),
        ],
      ],
    );
    final remove = IconButton(
      key: const Key('pickedWaitingRemove'),
      tooltip: l.todayPickedRemove(line.unanswered),
      icon: const Icon(Icons.close),
      onPressed: _remove,
    );
    return GroupedCard(
      key: const Key('pickedWaitingRow'),
      margin: const EdgeInsets.fromLTRB(kGroupInset, 8, kGroupInset, 0),
      // The x is as large as a finger needs: its own space stands in for the
      // cell's padding on its sides.
      padding: const EdgeInsets.fromLTRB(AppSpace.cardPadding, 4, 4, 4),
      onTap: onShow,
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
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        sign,
                        const SizedBox(width: AppSpace.s12),
                        Expanded(child: words),
                      ],
                    ),
                  ),
                ),
                remove,
              ],
            ),
    );
  }
}
