/// What several photos picked together came to, in one line: under the photos
/// on Recent photos (widgets/picked_photos_bar.dart), and in the message for a
/// user who has left that page.
library;

import 'l10n.dart';
import 'photo_pipeline.dart' show PhotoOutcomeKind;
import 'picked_photo_queue.dart';

/// "2 meals logged · 1 without food": the last answer alone said "No food
/// detected in this photo" of three photos, two of them meals.
String pickedTally(AppLocalizations l, PickedPhotoQueue line) => [
      if (line.cameTo(PhotoOutcomeKind.saved) > 0) _meals(l, line),
      for (final (count, text) in [
        (line.cameTo(PhotoOutcomeKind.leftoverApplied), l.pickedPhotosLeftovers),
        (
          line.cameTo(PhotoOutcomeKind.alreadyTracked) +
              line.cameTo(PhotoOutcomeKind.duplicate),
          l.pickedPhotosAlready
        ),
        (line.cameTo(PhotoOutcomeKind.skipped), l.pickedPhotosNoFood),
        (line.cameTo(PhotoOutcomeKind.inFlight), l.pickedPhotosInFlight),
        (line.cameTo(PhotoOutcomeKind.failed), l.pickedPhotosFailed),
      ])
        if (count > 0) text(count),
    ].join(' · ');

/// The meals, and how many of them Today does not show.
String _meals(AppLocalizations l, PickedPhotoQueue line) {
  final count = line.cameTo(PhotoOutcomeKind.saved);
  final earlier = line.savedEarlier;
  if (earlier == 0) return l.pickedPhotosMeals(count);
  return earlier == count
      ? l.pickedPhotosMealsEarlier(count)
      : l.pickedPhotosMealsSomeEarlier(count, earlier);
}

/// The message about a line whose user has left.
String pickedLineSaid(AppLocalizations l, PickedPhotoQueue line) => l
    .pickedPhotosSaid(l.todayScanDone(line.checked), pickedTally(l, line));
