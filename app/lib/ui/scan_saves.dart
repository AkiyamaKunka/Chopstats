/// What the automatic photo scan (Watch Camera Roll) logged, said once.
///
/// A catch-up after a day without the app said "Meal logged: …" for every
/// photo, one message after another for up to a minute. Today shows each of
/// those meals as it comes and counts the photos in a row of its own, and a
/// message that needs the user (a meal that could not be logged) waited
/// behind all of them. The meals of one scan are said together now, when it
/// is over.
library;

import '../core/coerce.dart' show safeNumber;
import '../l10n/app_localizations.dart';
import '../services/photo/scan_status.dart';
import 'format.dart' show formatKcal, isoDate;
import 'outcome_text.dart' show outcomeSavedLine, savedOnDay;
import 'photo_pipeline.dart' show PhotoOutcome;

/// Collects the meals automatic photos are logged as ([add]:
/// PhotoPipeline.notifyScanned) while [status] is checking photos, and says
/// them in one line through [say] once it no longer is: the scan has ended,
/// was paused, was switched off, or the app was left. A meal saved while no
/// scan is checking is said at once.
class ScanSaves {
  ScanSaves(
      {required this.status,
      required this.l10n,
      required this.say,
      this.clock = DateTime.now}) {
    status.addListener(_sayWhenOver);
  }

  final PhotoScanStatus status;
  final AppLocalizations Function() l10n;
  final void Function(String line) say;
  final DateTime Function() clock;

  final List<PhotoOutcome> _saved = [];

  void add(PhotoOutcome saved) {
    _saved.add(saved);
    _sayWhenOver();
  }

  void _sayWhenOver() {
    if (_saved.isEmpty || status.phase == PhotoScanPhase.checking) return;
    final saved = [..._saved];
    _saved.clear();
    say(scanSavesLine(l10n(), saved, now: clock()));
  }
}

/// The line for the meals [saved] by one scan: a single one by its name, as
/// any photo's, and several by their number. A photo's meal goes to the day
/// the photo was taken, so those of one day come with their calories (and
/// the day, when it is not [now]'s), and of several days the line says how
/// many are not on Today.
String scanSavesLine(AppLocalizations l, List<PhotoOutcome> saved,
    {required DateTime now}) {
  final count = saved.length;
  if (count == 1) return outcomeSavedLine(l, saved.single, now: now);
  final today = isoDate(now);
  final days = {for (final o in saved) o.mealDate ?? today};
  if (days.length > 1) {
    final earlier = saved.where((o) => (o.mealDate ?? today) != today).length;
    return earlier == count
        ? l.scanLoggedEarlier(count)
        : l.scanLoggedSomeEarlier(count, earlier);
  }
  final kcal = formatKcal(saved.fold<num>(
      0, (sum, o) => sum + safeNumber(o.analysis?['total_calories'])));
  final other = savedOnDay(l, days.single, now: now);
  return other == null
      ? l.describedLoggedMany(count, kcal)
      : l.describedLoggedManyOnDay(count, other, kcal);
}
