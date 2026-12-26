/// The bar under Recent photos: how far the photos picked there are
/// (ui/picked_photo_queue.dart), and what the last one came to.
///
///  * While they are checked: a spinner, "Analyzing your photos: 2
///    of 3" as on Today, and the last answer under it; before the first one,
///    that the user can go back, and with one photo in the line, that more can
///    be tapped. Not at large text, where the photos need the room.
///  * When the line has ended early: why, and Retry. While the daily limit of
///    a Gemini model holds it, the lighter model stands in the place of Retry
///    (lighter_model.dart): Retry could send nothing. So does the way to the
///    AI's settings, where only they can put it right (ai_setup.dart
///    aiFixFor), until what was missing has been added there.
///  * When all of them have their answer: "3 photos checked.", what they came
///    to ("2 meals logged · 1 without food"; the answer itself of a single
///    photo), and View for the last meal that was logged.
///
/// It stands in the Scaffold's bottomNavigationBar slot, so a snackbar is
/// shown above it.
///
/// Screen readers: its text is a live region, so each answer is read out as
/// it comes. (Today's row for the automatic scan is silent about each photo:
/// nobody is waiting for those.)
library;

import 'package:flutter/material.dart';

import '../ai_setup.dart' show AiFix, aiFixFor, aiSetUpSince;
import '../l10n.dart';
import '../large_text.dart';
import '../lighter_model.dart';
import '../meal_reveal.dart' show MealReveal;
import '../outcome_text.dart';
import '../photo_pipeline.dart' show PhotoOutcome, PhotoOutcomeKind;
import '../picked_photo_queue.dart';
import '../picked_tally.dart';
import '../theme/tokens.dart';
import 'small_spinner.dart';

class PickedPhotosBar extends StatelessWidget {
  const PickedPhotosBar({
    super.key,
    required this.line,
    required this.onRetry,
    required this.onFix,
    required this.onUseLighter,
    required this.onView,
  });

  final PickedPhotoQueue line;

  /// Goes on with the photo the line ended at.
  final VoidCallback onRetry;

  /// Opens the page of this fix, then goes on as [onRetry].
  final void Function(AiFix fix) onFix;

  /// Puts this model in use, then goes on as [onRetry].
  final void Function(String model) onUseLighter;
  final void Function(MealReveal meal) onView;

  /// Whether there is anything to say about [line].
  static bool isNeeded(PickedPhotoQueue line) =>
      line.checking || line.stopped != null || line.checked > 0;

  /// The most of the screen's height it takes, so that photos stay in view
  /// at any text size. Its text scrolls when it needs more.
  static const double mostOfHeight = 0.4;

  /// Again when the settings change too: a key can be there by now.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: line.settings.changes,
      builder: (context, _) => _bar(context));

  Widget _bar(BuildContext context) {
    final l = context.l10n;
    final colors = context.colors;
    final theme = Theme.of(context);
    final stopped = line.stopped;
    final last = line.last;
    final meal = line.lastMeal;

    final Widget lead;
    final String status;
    var detail = last == null ? null : _answer(l, last);
    Widget? button;
    final lighter = stopped == null
        ? null
        : lighterModelForPicked(line.settings, stopped.outcome);
    if (line.checking) {
      lead = const SmallSpinner(key: Key('photoAnalyzing'), size: 20);
      status = l.todayPickedChecking(line.current, line.total);
      if (!isLargeText(context)) {
        detail ??= line.total == 1
            ? l.pickedPhotosMoreNote
            : l.analyzingLeaveNote;
      }
    } else if (stopped != null) {
      lead =
          Icon(Icons.warning_amber_rounded, size: 22, color: colors.warning);
      final setUpSince = aiSetUpSince(line.settings, stopped.outcome);
      final fix = setUpSince ? null : aiFixFor(stopped.outcome);
      status = lighter != null
          ? lighterModelPickedText(l, line.settings, lighter)
          : setUpSince
              ? l.pickedNotSentYet
              : pickedFailureText(l, stopped.outcome,
                  pausedUntil: line.settings.quotaPauseUntil);
      detail = null;
      button = lighter != null
          ? FilledButton.tonal(
              key: const Key('pickedPhotosUseLighter'),
              onPressed: () => onUseLighter(lighter),
              child: Text(l.lighterModelUse),
            )
          : fix != null
              ? FilledButton.tonal(
                  key: const Key('pickedPhotosFix'),
                  onPressed: () => onFix(fix),
                  child: Text(fix == AiFix.setUp ? l.setUpAi : l.fixAction),
                )
              : FilledButton.tonal(
                  key: const Key('pickedPhotosRetry'),
                  onPressed: onRetry,
                  child: Text(l.retry),
                );
    } else {
      lead = Icon(Icons.check_circle_rounded, size: 22, color: colors.success);
      status = l.todayScanDone(line.checked);
      if (line.checked > 1) detail = pickedTally(l, line);
      if (meal != null) {
        button = FilledButton.tonal(
          key: const Key('pickedPhotosView'),
          onPressed: () => onView(meal),
          child: Text(l.mealViewAction),
        );
      }
    }

    final text = Semantics(
      key: const Key('pickedPhotosLine'),
      container: true,
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(status,
              key: Key(line.checking ? 'photoAnalyzingText' : 'pickedPhotosText'),
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.label)),
          if (detail != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.s2),
              child: Text(detail,
                  key: const Key('pickedPhotosLast'),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: colors.secondaryLabel)),
            ),
        ],
      ),
    );
    // Beside the text while it leaves the text room, else under it.
    final under = isLargeText(context) || (lighter != null && !line.checking);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.cell,
        border: Border(
          top: BorderSide(
              color: colors.separator,
              width: 1 / MediaQuery.devicePixelRatioOf(context)),
        ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * mostOfHeight),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.gutter, vertical: AppSpace.s12),
            child: Row(
              crossAxisAlignment: under || detail != null
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                ExcludeSemantics(
                  child: SizedBox.square(
                      dimension: 22, child: Center(child: lead)),
                ),
                const SizedBox(width: AppSpace.s12),
                Expanded(
                  child: under && button != null
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            text,
                            const SizedBox(height: AppSpace.s8),
                            button,
                          ],
                        )
                      : text,
                ),
                if (!under && button != null) ...[
                  const SizedBox(width: AppSpace.s12),
                  button,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// What [answer] came to, in the words of its dialog.
  static String _answer(AppLocalizations l, PhotoOutcome answer) =>
      answer.kind == PhotoOutcomeKind.saved
          ? outcomeSavedLine(l, answer)
          : outcomeBody(l, answer);
}
