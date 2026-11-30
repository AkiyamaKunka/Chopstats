/// Edit meal's "+1 similar photo, not counted" (the near-copy rule,
/// core/near_copy.dart, 2026-11-30): the photos recorded as near-copies of
/// the meal's photo, and Log as a separate meal, which sends one of them
/// as a photo the user picked.
///
/// A near-copy was never sent. When it was not one in fact (a second
/// helping on the same plate, photographed from the same spot), Log as a
/// separate meal is the way back: the photo goes through the pipeline as a
/// deliberate pick, which reclaims its 'skipped' row (spec §2.3), is never
/// held back by the rule, and asks for the AI consent first like every
/// other photo the user adds. It goes as a meal of its own
/// (IntakePhoto.separateMeal): no meal of the day rides along for the
/// leftover check, its own original least of all.
library;

import 'package:flutter/widgets.dart' show BuildContext;

import '../core/contracts.dart';
import '../core/near_copy.dart';
import '../services/photo/filename_dates.dart' show validateCapturedAt;
import '../services/photo/glasses.dart' show captureMetaFor;
import '../services/photo/photo_library.dart';
import 'photo_pipeline.dart';

class SimilarPhotos {
  SimilarPhotos(
      {required this.store,
      required this.library,
      required this.process,
      required this.canAnalyze,
      required this.ensureConsent,
      this.announce,
      DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  /// Where the near-copies are recorded (the app's DAO).
  final NearCopyStore store;

  /// Where a near-copy's original is read from.
  final PhotoLibrary library;

  /// The pipeline's FIFO entry (PhotoPipeline.enqueue): a photo logged
  /// from here queues behind the scan in flight, never beside it.
  final Future<PhotoOutcome> Function(IntakePhoto photo) process;

  /// Whether an analysis can succeed now (a key, no quota pause): Photo
  /// Coverage's check before it sends anything.
  final bool Function() canAnalyze;

  /// The AI consent for the recipient a send would reach (ui/ai_consent.dart
  /// ensureAiConsent): asked before a photo is sent, as for every pick.
  final Future<bool> Function(BuildContext context) ensureConsent;

  /// The app's snackbar for a verdict process() leaves to its caller.
  final void Function(PhotoOutcome outcome)? announce;
  final DateTime Function() _clock;

  /// The near-copies of meal [mealId], oldest first; none when the store
  /// cannot say. One the library says is gone (deleted in Photos since) is
  /// left out: there is nothing to log, and Log as a separate meal could
  /// only say it cannot be read. When the library cannot say, it stays.
  Future<List<NearCopyPhoto>> of(int mealId) async {
    List<NearCopyPhoto> found;
    try {
      found = await store.nearCopiesOfMeal(mealId);
    } catch (_) {
      return const [];
    }
    if (found.isEmpty) return found;
    try {
      final there =
          await library.imagesByIds([for (final p in found) p.assetId]);
      return [
        for (final p in found)
          if (!there.containsKey(p.assetId) || there[p.assetId] != null) p,
      ];
    } catch (_) {
      return found;
    }
  }

  /// [photo]'s original from the library, as a photo the user picked:
  /// dated by when it was taken (checked again, as any capture time is),
  /// with how it was taken read from its bytes. Null when the photo is no
  /// longer there, cannot be read or is over the 25 MB cap.
  Future<IntakePhoto?> load(NearCopyPhoto photo) async {
    try {
      final bytes = await library.originBytesByAssetId(photo.assetId);
      if (bytes == null || bytes.isEmpty || bytes.length > maxPhotoBytes) {
        return null;
      }
      return IntakePhoto(bytes, photo.assetId, '',
          capturedAt: validateCapturedAt(photo.takenAt, now: _clock()),
          deliberate: true,
          separateMeal: true,
          capture: captureMetaFor(bytes, '', createDate: photo.takenAt));
    } catch (_) {
      return null;
    }
  }
}
