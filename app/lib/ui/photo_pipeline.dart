/// Photo intake → ledger → analyzer → meal glue (spec §2.3 reservation
/// contract, §3.5 persist sanitization, §6 intake rules).
///
/// Per-photo errors are contained (mark `failed`, keep the stream alive) —
/// spec §6 ledger rules: every reservation must end saved/skipped/failed.
library;

import 'dart:async';

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../core/coerce.dart';
import '../core/contracts.dart';
import '../core/near_copy.dart';
import '../core/outcome_kind.dart';
import '../core/leftover_logic.dart';
import '../core/restaurant_assist_logic.dart' show dropAssistClaims;
import '../data/db.dart' show isStorageFull;
import '../services/analysis_keep_alive.dart' show AnalysisKeepAlive;
import '../services/analyzer/consent_watch.dart' show sendNotAllowedMessage;
import '../services/analyzer/platform_decode.dart';
import '../services/photo/background_time.dart';
import '../services/photo/capture_dating.dart'
    show glassesCapturedAt, glassesRedatedShutter;
import '../services/photo/filename_dates.dart'
    show captureWallClock, exifCapturedAt, exifWallAndOffset,
        validateCapturedAt;
import '../services/photo/food_prefilter.dart'
    show FoodCheck, FoodVerdict, foodVerdict;
import '../services/photo/glasses.dart'
    show captureAnalysis, isGlassesPreview, shutterKey;
import '../services/photo/glasses_check.dart'
    show GlassesCheckEntry, GlassesCheckOutcome;
import '../services/photo/near_print.dart' show NearLooks, NearOther;
import '../services/photo/photo_hash.dart' show originalBytesMd5;
import '../services/photo/same_photo.dart';
import '../services/photo/scan_status.dart'
    show PhotoScanStatus, ScanVerdict;
import 'format.dart';

Future<String> _computeMd5(Uint8List bytes) =>
    compute(originalBytesMd5, bytes);

enum PhotoOutcomeKind {
  saved,
  skipped,
  failed,
  duplicate,
  alreadyTracked,

  /// Another run holds a FRESH 'processing' reservation for this photo:
  /// it is being analyzed right now, or was until iOS expired that run's
  /// background grant (2026-10-07). Always [PhotoOutcome.retryable], so the
  /// frontier halts in front of it, the watcher forgets it was seen, and
  /// the add flow says "still analyzing" rather than "already logged".
  inFlight,

  /// The photo was the REMAINS of an earlier meal (2026-08-05): no new
  /// row — the original meal's totals shrank and the photo's hash is
  /// tombstoned so no scan re-offers it.
  leftoverApplied,

  /// Not one photo's verdict: a share's files that gave no photo
  /// ([PhotoOutcome.refused], share_intake.dart), said in one line after
  /// that share's photos ([PhotoPipeline.bindStream]). Nothing was read
  /// into the ledger or sent for them.
  refusedFiles,
}

class PhotoOutcome {
  final PhotoOutcomeKind kind;
  final Map<String, dynamic>? analysis; // present when kind == saved

  /// True when the photo stays ELIGIBLE: a transient failure whose
  /// reservation was released, or a reservation that was never ours
  /// ([PhotoOutcomeKind.inFlight]) — a later scan re-offers it. Consumers
  /// use this to hold watermarks/seen-sets open instead of marking coverage.
  final bool retryable;
  final String message; // user-facing summary (English, parity-pinned)

  /// Why a [PhotoOutcomeKind.failed] happened, classified for localization;
  /// [AnalysisErrorKind.none] for every other kind.
  final AnalysisErrorKind errorKind;

  /// The variable part the UI needs to re-say [message] in another
  /// language: the meal summary for saved/leftover, the raw error for
  /// failed. Null means "nothing beyond the kind" — the UI then falls back
  /// to [message] verbatim.
  final String? detail;

  /// [PhotoOutcomeKind.saved] / [PhotoOutcomeKind.leftoverApplied]: the
  /// parts of [detail], so the UI says it in the app language (zh 千卡, not
  /// 'kcal'). [kcal] is the saved meal's total, or the cut meal's NEW
  /// total; [deductedKcal] is what the leftover photo changed, as the
  /// meal stood: positive for a cut, negative when a later photo of a
  /// meal already cut put calories back, 0 when it changed nothing
  /// (LeftoverResult.changeKcal). Null when an outcome was built without
  /// them — the UI then shows [detail].
  final String? mealName;
  final String? kcal;
  final int? deductedKcal;

  /// [PhotoOutcomeKind.leftoverApplied]: the meal that was cut, its day,
  /// and its analysis as it stood just BEFORE this deduction — what the
  /// add flow's "not leftovers" undo writes back (revertedLeftover), or,
  /// when that was this same photo's own earlier cut, that cut's snapshot.
  /// [analysis] is then the deducted analysis this run stored.
  /// [PhotoOutcomeKind.saved]: the new meal and the day it was logged for
  /// (the add flow says that day when an old photo went to today); no
  /// [previousAnalysis].
  final int? mealId;
  final String? mealDate;
  final Map<String, dynamic>? previousAnalysis;

  /// A shared photo's verdict (IntakePhoto.shareDelivery). Set by
  /// [PhotoPipeline.bindStream] on the share-sheet announcement of a
  /// TRANSIENT failure, so the snackbar can ask for a re-share instead of
  /// claiming the photo was kept (outcomeSnackbar), and by process() on a
  /// shared photo's save and leftover deduction, whose snackbar offers
  /// View on Android (meal_reveal.dart revealForShared), and on its failure
  /// for good, whose snackbar does not send the user to Photo Coverage: it
  /// may not list a shared photo.
  final bool shared;

  /// [shared]'s twin for a photo PICKED in the add flow (pickedOutcomeToSay):
  /// once that screen is closed, the snackbar asks the user to pick it again.
  /// After a failure for good neither the snackbar nor the screen's dialog
  /// sends the user to Photo Coverage: the add flow offers photos older than
  /// the days that page looks back, and Android's system picker gives no
  /// library photo at all.
  final bool picked;

  /// Why the automatic intake skipped or held a photo back without asking
  /// the model, machine-readable ([duplicateCaptureReason],
  /// [glassesPreviewReason]); null for every other verdict. Never shown:
  /// those guards act on automatic photos only, whose skips and releases
  /// nobody announces. [otherFileReason] is the one for the add flow: it
  /// adds a button to its dialog.
  final String? reason;

  /// [PhotoOutcomeKind.refusedFiles]: the files and why each gave no
  /// photo, which the UI words (outcome_text.dart refusedFilesLine).
  final RefusedShareFiles? refused;

  /// How many photos picked after this one were not sent because of it
  /// (picked_photo_queue.dart), for the snackbar of a user who has left.
  final int unsent;

  /// [picked]: the photo, and those behind it, wait on Today with a Retry
  /// (PickedPhotoQueue.waitsOnToday), so nothing has to be picked again.
  final bool waits;
  const PhotoOutcome(this.kind, this.message,
      {this.analysis,
      this.retryable = false,
      this.errorKind = AnalysisErrorKind.none,
      this.detail,
      this.mealName,
      this.kcal,
      this.deductedKcal,
      this.mealId,
      this.mealDate,
      this.previousAnalysis,
      this.shared = false,
      this.picked = false,
      this.reason,
      this.refused,
      this.unsent = 0,
      this.waits = false});
}

/// What is said for a share's files that gave no photo
/// ([IntakePhoto.refusedNote]): [PhotoOutcomeKind.refusedFiles], with
/// plain English for [PhotoOutcome.message]; the snackbar says it in the
/// app language with the main reason (outcome_text.dart).
PhotoOutcome refusedFilesOutcome(RefusedShareFiles refused) => PhotoOutcome(
    PhotoOutcomeKind.refusedFiles,
    refused.count == 1
        ? 'One shared file was skipped.'
        : '${refused.count} shared files were skipped.',
    refused: refused,
    shared: true);

/// [PhotoOutcome.reason] of an automatic glasses photo skipped because
/// another file of the same shutter press is already a meal (design G2b).
const String duplicateCaptureReason = 'duplicate_capture';

/// [PhotoOutcome.reason] of an automatic glasses preview copy held back
/// for its full-size version (design G2b, deferred_assets.dart).
const String glassesPreviewReason = 'glasses_preview';

/// [PhotoOutcome.reason] of an automatic glasses photo the on-device food
/// check (design G3, food_prefilter.dart) found no food in.
const String notFoodLocalReason = 'not_food_local';

/// [PhotoOutcome.reason] of an automatic glasses photo the food check could
/// not run on in the background: released for the foreground.
const String foodCheckDeferredReason = 'food_check_deferred';

/// [PhotoOutcome.reason] of an automatic glasses photo while the user has
/// Meta glasses photos switched off (design G3, settings.watch_glasses).
const String glassesExcludedReason = 'glasses_off';

/// [PhotoOutcome.reason] of an automatic glasses photo its scan had no
/// slot left for (design G3, GlassesQuota): released for the next scan.
const String glassesCappedReason = 'glasses_capped';

/// [PhotoOutcome.reason] of a leftover verdict whose meal changed (twice)
/// or was deleted before the deduction could be written (design R6a):
/// released, nothing deducted; a later scan or a retry asks again.
const String leftoverConflictReason = 'leftover_conflict';

/// [PhotoOutcome.reason] of a photo let go, unsent, because the AI
/// recipient a send would reach was not allowed when its turn came
/// ([AiSendGate]): released, nothing hashed or uploaded.
const String notAllowedReason = 'not_allowed';

/// [PhotoOutcome.reason] of the picked photos that waited when the app was
/// closed (picked_photo_queue.dart): not sent since.
const String notSentYetReason = 'not_sent_yet';

/// [PhotoOutcome.reason] of an automatic photo let go, untouched, while
/// iCloud Backup holds the intake ([PhotoPipeline.intakeHeld]): released,
/// and offered again by the catch-up once the hold ends.
const String backupHoldReason = 'backup_hold';

/// [PhotoOutcome.reason] of an automatic photo that looks like one taken
/// within minutes of it that already has a verdict (core/near_copy.dart):
/// not sent, tombstoned 'skipped' as that photo's near-copy.
const String nearCopyReason = 'near_copy';

/// [PhotoOutcome.reason] of an automatic photo that looks like one taken
/// within minutes of it whose answer is still to come (core/near_copy.dart):
/// released unsent, decided by a later scan once that one has an answer.
const String nearCopyWaitReason = 'near_copy_wait';

/// [PhotoOutcome.reason] of an automatic photo whose run lost its row to a
/// verdict reached elsewhere meanwhile: a deduction in Leftovers, a meal
/// logged by hand, another run's answer. Quiet and retryable like any run
/// that lost its row ([PhotoOutcomeKind.inFlight]: the next scan finds the
/// photo settled), but nothing is left to wait for.
const String settledElsewhereReason = 'settled_elsewhere';

/// [PhotoOutcome.reason] of a photo that is "already logged" by the meal of
/// another file: a copy of the photo that was shared (same_photo.dart), or
/// the photo as it was before an edit in Photos. This file has no meal of
/// its own, so the add flow offers to log it as one.
const String otherFileReason = 'other_file';

/// [PhotoOutcome.reason] of a photo whose intake threw on this phone: the
/// meal's write, the reservation or the duplicate check (a full disk, a
/// locked database), or any other unexpected throw the outer catch
/// contains. Its message carries the exception for the logs only: the
/// exception's text (sqflite's names the statement and the meal's values)
/// is never shown; outcome_text.dart says a fixed sentence instead.
const String intakeFailedReason = 'intake_failed';

/// [intakeFailedReason] when the phone's storage is full, which the
/// sentence then says too.
const String intakeStorageFullReason = 'intake_storage_full';

/// The Glasses check card's outcome (glasses_check.dart) for [o], or null
/// for a verdict that is not this photo's own: already logged, being
/// analyzed by another run, a deliberate duplicate of minutes ago.
String? glassesCheckOutcome(PhotoOutcome o) => switch (o.kind) {
      PhotoOutcomeKind.saved ||
      PhotoOutcomeKind.leftoverApplied =>
        GlassesCheckOutcome.logged,
      PhotoOutcomeKind.skipped => switch (o.reason) {
          notFoodLocalReason => GlassesCheckOutcome.notFood,
          duplicateCaptureReason ||
          nearCopyReason =>
            GlassesCheckOutcome.duplicate,
          glassesExcludedReason => GlassesCheckOutcome.excluded,
          _ => GlassesCheckOutcome.notFoodAi,
        },
      PhotoOutcomeKind.failed => switch (o.reason) {
          glassesPreviewReason => GlassesCheckOutcome.previewWait,
          foodCheckDeferredReason => GlassesCheckOutcome.appWait,
          glassesCappedReason => GlassesCheckOutcome.queued,
          _ => o.retryable
              ? GlassesCheckOutcome.retry
              : GlassesCheckOutcome.failed,
        },
      PhotoOutcomeKind.duplicate ||
      PhotoOutcomeKind.alreadyTracked ||
      PhotoOutcomeKind.inFlight ||
      PhotoOutcomeKind.refusedFiles =>
        null,
    };

/// How an AUTOMATIC photo's turn ended, as Today's "Checking photos" row
/// counts it (services/photo/scan_status.dart).
///
/// Waiting: let go because the analysis could not be had this time — the
/// server or the provider unreachable, busy or rate-limiting through every
/// retry ([couldNotBeHad]) — or because another run holds the photo. The
/// scan used to drop these without a word until the next one (2026-11-27).
/// The row words the reason itself (outcome_text.dart retryReason), never
/// [PhotoOutcome.message].
///
/// Checked: every verdict the photo was looked at for. "Not food" is one,
/// and is no error. A failure kept as failed is one too; process()
/// announces it itself.
///
/// None: a photo logged before, and every hold that is no failure of the
/// send. Those with a [PhotoOutcome.reason] of their own or no classified
/// error (the app in the background, an iCloud restore offer, a glasses
/// preview or allowance, the AI consent, a leftover conflict, a photo this
/// engine could not decode with its GPU off). And the pauses and settings
/// every photo shares (the daily quota, a rejected key, a blocked region,
/// an empty balance, a dietary profile too long for the own server, a
/// missing key or server address): no catch-up runs while one holds, so a
/// Retry could do nothing. The row counts the photo that met such a pause
/// with those the scan then left unread, and says what Settings says
/// (PhotoScanStatus.held). And a photo whose run
/// lost its row to a verdict reached elsewhere ([settledElsewhereReason]):
/// Leftovers deducted it, say, while the scan was analyzing it.
ScanVerdict scanVerdictOf(PhotoOutcome o) => switch (o.kind) {
      PhotoOutcomeKind.saved ||
      PhotoOutcomeKind.leftoverApplied =>
        ScanVerdict.checked,
      PhotoOutcomeKind.skipped => o.reason == glassesExcludedReason
          ? ScanVerdict.none
          : ScanVerdict.checked,
      PhotoOutcomeKind.inFlight => o.reason == settledElsewhereReason
          ? ScanVerdict.none
          : ScanVerdict.waiting,
      PhotoOutcomeKind.failed when !o.retryable => ScanVerdict.checked,
      PhotoOutcomeKind.failed =>
        o.reason == null && couldNotBeHad(o.errorKind)
            ? ScanVerdict.waiting
            : ScanVerdict.none,
      PhotoOutcomeKind.duplicate ||
      PhotoOutcomeKind.alreadyTracked ||
      PhotoOutcomeKind.refusedFiles =>
        ScanVerdict.none,
    };

/// The released failures that mean "not this time": the request did not
/// get through or was not answered, and the same photo may well go through
/// on the next try. What Today's row counts as waiting, and offers Retry
/// for ([scanVerdictOf]).
bool couldNotBeHad(AnalysisErrorKind kind) =>
    kind == AnalysisErrorKind.network ||
    kind == AnalysisErrorKind.serverBusy ||
    kind == AnalysisErrorKind.serverError ||
    kind == AnalysisErrorKind.serverSignIn ||
    kind == AnalysisErrorKind.serverPlanEnded ||
    kind == AnalysisErrorKind.serverPlanLimit ||
    kind == AnalysisErrorKind.serverModelLimit ||
    kind == AnalysisErrorKind.rateLimited;

/// What Today's "Checking photos" row hears of each photo's turn
/// ([PhotoPipeline.scanReports]); [scanStatusReports] is the app engine's.
class PhotoTurnReports {
  const PhotoTurnReports({required this.sending, required this.ended});

  /// The photo is about to be sent: the ledger held no verdict for it, its
  /// reservation is this run's, and every gate before the send let it
  /// through. Never called for a photo let go or answered before that
  /// point (logged before, held back, the latch, a verdict reached on the
  /// phone). Synchronous, so nothing awaits between the consent check and
  /// the send.
  final void Function(IntakePhoto photo) sending;

  /// The photo's turn ended with [outcome]: every photo process() was
  /// handed, sent or not. [hash]: the photo's ledger hash when the turn
  /// read one (null when it ended before that), so a photo let go waiting,
  /// say for another run that holds it, can be looked up again.
  final void Function(IntakePhoto photo, PhotoOutcome outcome,
      {String? hash}) ended;
}

/// The app engine's reports to [status] (services/photo/scan_status.dart).
/// The row counts the AUTOMATIC photos: the scans', which is what it is
/// about. A deliberate add (picked in the add flow, logged from Photo
/// Coverage) is not counted, but once it has a verdict a photo of the same
/// library asset that was waiting waits no longer. A photo let go waiting
/// keeps its hash, by which the row finds a verdict another run gives it
/// later (PhotoScanStatus.recheckWaiting).
PhotoTurnReports scanStatusReports(PhotoScanStatus status) => PhotoTurnReports(
      sending: (photo) {
        if (!photo.deliberate) status.checking(photo.assetId);
      },
      ended: (photo, outcome, {hash}) {
        if (!photo.deliberate) {
          status.finished(photo.assetId, scanVerdictOf(outcome),
              kind: outcome.errorKind, hash: hash);
        } else if (!outcome.retryable) {
          status.settled(photo.assetId);
        }
      },
    );

/// What to announce for a verdict NOBODY is awaiting — a shared photo
/// (bindStream), or one Edit meal logs as a separate meal — or null when
/// process() already announced it itself (saves, leftover deductions,
/// permanent failures). One filter for every caller, so the kinds cannot
/// drift apart. A transient failure comes back flagged [shared] / [picked]
/// so the snackbar asks for the photo again: it was released, and nothing
/// will re-offer it. A photo picked in the add flow: [pickedOutcomeToSay].
PhotoOutcome? unannouncedOutcome(PhotoOutcome o,
        {bool shared = false, bool picked = false}) =>
    switch (o.kind) {
      PhotoOutcomeKind.skipped ||
      PhotoOutcomeKind.duplicate ||
      PhotoOutcomeKind.alreadyTracked ||
      PhotoOutcomeKind.inFlight ||
      PhotoOutcomeKind.refusedFiles =>
        o,
      PhotoOutcomeKind.failed when o.retryable =>
        _failedAs(o, shared: shared, picked: picked),
      PhotoOutcomeKind.saved ||
      PhotoOutcomeKind.leftoverApplied ||
      PhotoOutcomeKind.failed =>
        null,
    };

/// The failure [o], flagged [shared] or [picked], with [PhotoOutcome.unsent].
PhotoOutcome _failedAs(PhotoOutcome o,
        {bool shared = false,
        bool picked = false,
        int unsent = 0,
        bool waits = false}) =>
    PhotoOutcome(o.kind, o.message,
        retryable: o.retryable,
        errorKind: o.errorKind,
        detail: o.detail,
        reason: o.reason,
        shared: shared,
        picked: picked,
        unsent: unsent,
        waits: waits);

/// The verdict [o] as the add flow words it for a photo it handed in itself
/// ([IntakePhoto.callerAnnounces]): in its dialog, or on the snackbar when
/// its screen was closed before the verdict came back. Every kind, since
/// process() said none of them. A failure, a transient one or one for good,
/// is flagged [PhotoOutcome.picked]. [unsent] photos picked after it were not
/// sent because of it ([PhotoOutcome.unsent]); [waits]: [PhotoOutcome.waits].
PhotoOutcome pickedOutcomeToSay(PhotoOutcome o,
        {int unsent = 0, bool waits = false}) =>
    o.kind == PhotoOutcomeKind.failed
        ? _failedAs(o, picked: true, unsent: unsent, waits: waits)
        : o;

/// Whether [o] ends a run of several photos (Photo Coverage's Log and Retry,
/// the photos picked on Recent photos).
///
/// A retryable failure (rate limit, network, quota, missing key) means the
/// NEXT photo cannot succeed either, and it would lose its own row in the
/// ledger for the try. A rejected key is permanent for a deliberate photo,
/// yet refuses the next ones just the same, and so does every other refusal
/// that is not about the photo ([PhotoPipeline._refusesEveryPhoto]), a model
/// the provider does not have among them: stop there too rather than upload
/// them all for the same verdict. A phone whose storage is full ends it as
/// well: the next photo would be sent for a meal that cannot be saved.
bool endsPhotoRun(PhotoOutcome o) =>
    o.kind == PhotoOutcomeKind.failed &&
    (o.retryable ||
        isModelMissing(o.message) ||
        o.reason == intakeStorageFullReason ||
        PhotoPipeline._refusesEveryPhoto(o.errorKind));

/// A photo picked on Recent photos through [process], the app's pipeline.
///
/// One sent as a meal of its own ([IntakePhoto.separateMeal]) and let go by a
/// try that failed: its ledger row says 'failed', so that the grid does too.
/// With no row, the scan of the library would send it with the day's meals,
/// and the wrong leftover verdict the user did not accept would cut the meal
/// again with nobody there to undo it. Retry, another pick and Log manually
/// still take it.
Future<PhotoOutcome> processPicked(IntakePhoto photo,
    {required Future<PhotoOutcome> Function(IntakePhoto photo) process,
    required MealsDao dao,
    required Future<String> Function(Uint8List original) hashPhoto}) async {
  final outcome = await process(photo);
  if (photo.separateMeal && outcome.retryable) {
    try {
      final hash = await hashPhoto(photo.bytes);
      if (await dao.photoStatus(hash) == null) {
        await dao.markPhotoHash(hash, IngestionStatus.failed);
      }
    } catch (_) {}
  }
  return outcome;
}

/// The persisted automatic-analysis latch (AppSettings.isAnalysisBlocked),
/// as the pipeline sees it. A rejected key or a blocked region refuses
/// EVERY automatic photo the same way; once one came back like that, the
/// rest of the scan — and every scan after it until the latch lifts — is
/// released without an analyzer call instead of re-uploading the whole
/// lookback window (2026-10-12). Built by [autoScanLatchFor] in production.
class AutoScanLatch {
  const AutoScanLatch(
      {required this.blockedKind,
      required this.revision,
      required this.block,
      required this.clear,
      this.refresh,
      this.said,
      this.notNow,
      this.passesOver,
      this.changedSince});

  /// Whether credentials newer than the [revision] given were saved, read
  /// after [refresh]: the background run's, whose settings are the ones
  /// it loaded. Once the open app saved another key, model, plan or
  /// provider during the run, the run's uploads used the old setup and
  /// every arm of their refusal was dropped as stale, so each photo got
  /// the permanent verdict (review of r4contract-1). Its photos are now
  /// let go unsent, and the next run loads the new setup. Null (the app's
  /// own engine, whose edits move [revision] itself; tests): never.
  final bool Function(int revision)? changedSince;

  /// Re-read the latch from disk before an automatic photo is checked: the
  /// other engine (the background run is another isolate with its own
  /// preferences cache) may have armed it since this one loaded. Without
  /// it a photo event delivered to the open app after a background run
  /// paused the scan was uploaded again on the rejected key (API 35
  /// emulator, 2026-10-12). Null (tests) trusts [blockedKind] as is.
  final Future<void> Function()? refresh;

  /// The armed latch's kind ([AnalysisErrorKind.badModel],
  /// [AnalysisErrorKind.rejectedKey],
  /// [AnalysisErrorKind.unsendableKey], [AnalysisErrorKind.regionBlocked],
  /// [AnalysisErrorKind.billing], [AnalysisErrorKind.accountBlocked], or
  /// [AnalysisErrorKind.profileTooLong] or
  /// [AnalysisErrorKind.modelRefused] once the store knows it), or why
  /// the scan rests after [notNow] (services/photo/scan_wait.dart); null
  /// while automatic analysis may run. Read right after [block] to learn
  /// whether the arm held.
  final AnalysisErrorKind? Function() blockedKind;

  /// The credentials revision, read BEFORE an analysis and handed back to
  /// [block]: a refusal of the key the user has since replaced is dropped.
  final int Function() revision;
  final Future<void> Function(AnalysisErrorKind kind, int revision) block;

  /// Lift the latch (an analysis succeeded).
  final Future<void> Function() clear;

  /// The pipeline has just given its notice of the pause that now holds:
  /// recorded when the user could see it (the open app on screen), so the
  /// background run's card does not say that pause again (h4 r4scan-3).
  /// Null (the background run's own latch, tests): nothing is recorded.
  final Future<void> Function()? said;

  /// The AI service could not answer about an automatic photo
  /// ([couldNotBeHad]), sent with the credentials revision given; the time
  /// is how long it asked to wait, when it did. After a few in a row the
  /// scan rests: [blockedKind] says why, and the others stay unread.
  final Future<void> Function(String assetId, AnalysisErrorKind kind,
      int revision, Duration? retryAfter)? notNow;

  /// Why an automatic photo leaves its turn to one the service was asked
  /// about less often; null: it takes its turn.
  final AnalysisErrorKind? Function(String assetId)? passesOver;
}

/// The AI consent (App Store 5.1.2(i)) as the pipeline reads it AT THE
/// SEND. The UI asks before a photo is ADMITTED — the add flow, a shared
/// photo's gate, the Watch Camera Roll switch, a provider change while it
/// is on (ui/ai_consent.dart) — but an admitted photo can wait its turn in
/// the FIFO behind another one, and the analyzer picks its provider per
/// call. Without this second read, a photo queued when Settings › Stop
/// Sharing was confirmed was still uploaded once the photo in flight ended
/// ("Stopped — nothing more is sent to …"), and one queued across a
/// provider switch went to a recipient nobody had allowed (2026-11-10).
/// It only ever holds a photo back; every gate before it stands as it was.
/// Built by `aiSendGateFor` (background_glue.dart) in production.
class AiSendGate {
  const AiSendGate({required this.allowed, this.refresh});

  /// Whether a photo may go to the recipient a send would reach right now:
  /// it is allowed, or no key is set (nothing can leave then, and the
  /// analyzer answers with its own 'no key' line). Read with no await
  /// between it and the analyzer call. A throw counts as not allowed.
  final bool Function() allowed;

  /// Re-read the consent from disk before [allowed] is asked at the send:
  /// the background run is another isolate with its own preferences cache,
  /// and the open app may have withdrawn the consent since it loaded. Null
  /// (the app's own engine, tests): [allowed] is trusted as is.
  final Future<void> Function()? refresh;
}

/// The near-copy rule's collaborators (core/near_copy.dart), wired where
/// the photo library may be read (di.dart, background_glue.dart). Null on
/// the pipeline (tests, the add flow's fallback instance, the Play build):
/// every photo goes on as before.
class NearCopyGuard {
  const NearCopyGuard(
      {required this.store, required this.looks, required this.enabled});

  /// The rows and the deciding transaction (the app's DAO).
  final NearCopyStore store;

  /// Whether two library photos look like near-copies.
  final NearLooks looks;

  /// Settings › Photos › Skip near-copy photos, read for each photo.
  /// Off (or a throw): the rule does nothing at all, not even the rows.
  final bool Function() enabled;
}

class PhotoPipeline {
  final MealsDao dao;
  final AnalyzerService analyzer;

  /// Notification-style surface (snackbar) for verdicts nobody awaits:
  /// process() announces saves, leftover deductions and PERMANENT failures
  /// of every photo but those whose caller shows the verdict itself
  /// ([IntakePhoto.callerAnnounces]: the add flow), plus, throttled, a
  /// rejected key or blocked region on the automatic scan; [bindStream]
  /// (the share sheet) adds the rest (unannouncedOutcome). Handed
  /// the OUTCOME, not a sentence: the caller words it in the app language
  /// (di.dart via outcomeSnackbar). Passing [PhotoOutcome.message] here put
  /// English snackbars ("Meal logged: …") in front of the Chinese UI every
  /// time the automatic scan saved a photo with the app open (2026-10-08).
  final void Function(PhotoOutcome outcome)? notify;

  /// Hears of a meal an AUTOMATIC photo was logged as, in place of [notify]:
  /// the app's own engine says the meals of one scan together, once it is
  /// over (scan_saves.dart). Null (the background run, tests): [notify].
  final void Function(PhotoOutcome saved)? notifyScanned;

  /// Called after a meal row lands, so open screens can re-query. Separate
  /// from [notify] on purpose: notify also fires for failures, and only a
  /// SAVE changes what the lists should show.
  final void Function()? onMealSaved;

  /// iOS, the app's own engine only (di.dart): the last thing in a photo's
  /// [backgroundTime] when the user has left the app meanwhile and the photo
  /// changed a meal. The daily summary iOS holds is written again with it.
  /// The shell does so at every meal saved, but nothing waits for that: iOS
  /// stops the app once the photo's time is handed back, and the evening's
  /// summary then left out the dinner shared just before. Awaited, at most
  /// [afterSaveLimit]; a throw changes nothing. Null everywhere else.
  final Future<void> Function()? afterSave;

  /// Null (tests, the add flow's fallback instance) = no latch: every
  /// automatic photo reaches the analyzer.
  final AutoScanLatch? latch;

  /// Whether a photo taken before 04:00 may also offer the previous day's
  /// meals to the leftover check (B14): true only once the current
  /// recipient was allowed under the consent text that says so
  /// (AppSettings.previousDayLeftoverContext, read per photo). Null (tests,
  /// the add flow's fallback instance) or false: that day's meals only.
  final bool Function()? previousDayContext;

  /// The AI consent, read again when a photo's turn comes and once more at
  /// the send ([AiSendGate]). Null (tests, the add flow's fallback
  /// instance, which asks right before it runs): every photo may be sent.
  final AiSendGate? sendGate;

  /// True in the iOS background engine (runHeadlessBackfill): a photo the
  /// analyzer could not turn into upload bytes is DEFERRED — released,
  /// retryable — instead of burned to 'failed'. That engine lacks a decoder
  /// the app has (its GPU is off, so platform_decode.dart never asks dart:ui
  /// there), and the app's own run that re-offers the photo can still read
  /// it; burning it lost the photo for good (watch intake never reclaims a
  /// failure). The cost is a watermark that waits in front of that photo
  /// until the app next opens, when the launch catch-up settles it either
  /// way. Android's background run has every decoder, so its verdicts stay
  /// as they were (false).
  final bool deferUndecodable;

  /// iOS, the app's own engine only (di.dart): each photo runs inside one
  /// background task, so leaving the app mid-analysis lets that photo's
  /// upload and save finish instead of freezing with it (2026-10-19). Null
  /// everywhere else — the headless run has the OS grant, Android does not
  /// suspend this way, tests opt in.
  final BackgroundTime? backgroundTime;

  /// Android, the app's own engine only (di.dart): each DELIBERATE photo
  /// (shared, picked, logged or retried from Photo Coverage) keeps the
  /// process running (and online, where its job is expedited) from the
  /// moment it is queued until its turn has ended (owner decision 9):
  /// Android freezes an app the user left for another one about 10 s
  /// later, and its reply then waited in the frozen process until the user
  /// came back. Queued time counts, with an allowance of its own: the photo
  /// ahead of it (often an automatic one, which is not kept itself) must
  /// finish for its turn to come. Its turn is a second request, so the
  /// photo's own analysis gets the full cap (3 minutes) from its start,
  /// however long it waited ([_chain]). Automatic photos are not kept: the
  /// next scan or the background job offers again any they could not
  /// finish. Null everywhere else (iOS has [backgroundTime], the headless
  /// run its own time, tests opt in).
  final AnalysisKeepAlive? keepAlive;

  /// iOS, the app's own engine only (di.dart: appEngineBackgrounded):
  /// whether the app is in the background right now. Then an AUTOMATIC
  /// photo is not started at all — released before it is hashed, reserved
  /// or given a task, so only the photo already in flight spends the time
  /// iOS gives; the next open or background run offers the rest
  /// (2026-10-19). And an undecodable verdict reached there is deferred,
  /// not burned: dart:ui cannot decode with the GPU off, and the same photo
  /// decodes in the foreground. Deliberate photos (picked, shared) always
  /// run. Null everywhere else.
  final bool Function()? backgrounded;

  /// Every verdict, after process() reached it (any intake). The app engine
  /// uses it to forget a photo the background run kept deferring once the
  /// app settled it (deferred_assets.dart). A throw is contained.
  final void Function(IntakePhoto photo, PhotoOutcome outcome)? onOutcome;

  /// Hears each photo's turn for Today's "Checking photos" row: as it is
  /// about to be sent, and how its turn ended ([PhotoTurnReports]). The
  /// app's own engine only ([scanStatusReports]); null everywhere else. A
  /// throw is contained.
  final PhotoTurnReports? scanReports;

  /// Asked for an AUTOMATIC Meta glasses photo below 2 MP (design G2b,
  /// glasses.dart isGlassesPreview) that the ledger holds no verdict for:
  /// true holds it back — released, retryable, no ledger row, nothing
  /// sent — so its full-size version can arrive first. Production:
  /// deferred_assets.dart holdGlassesPreview (once, for 10 minutes). Null
  /// (tests, the add flow's fallback instance): never held. A throw counts
  /// as false.
  final Future<bool> Function(String assetId)? previewHold;

  /// Whether AUTOMATIC Meta glasses photos are logged at all (design G3,
  /// AppSettings.watchGlasses). False: such a photo is let go before it is
  /// hashed — no ledger row, no model — with a terminal verdict, so the
  /// late-import carry drops it and the frontier passes it. Null (tests,
  /// the add flow's fallback instance), or a throw: included.
  final bool Function()? includeGlasses;

  /// The on-device food check for an AUTOMATIC Meta glasses photo (design
  /// G3, food_prefilter.dart): iOS only (di.dart, background_glue.dart:
  /// foodScoreViaImageIO). Null: never checked — camera photos and
  /// deliberate adds never are either.
  final Future<FoodCheck> Function(Uint8List bytes)? foodCheck;

  /// Hears each Meta glasses photo's verdict for the Glasses check card
  /// (glasses_check.dart recordGlassesCheck). Awaited, at most
  /// [glassesCheckLimit]; a throw changes nothing. Null: not recorded.
  final Future<void> Function(GlassesCheckEntry entry)? glassesCheckLog;

  /// iCloud Backup, the app's own engine on iPhone (di.dart:
  /// BackupCoordinator.holdsPhotosNow): whether a restore offer, a restore
  /// or the look for a backup to offer holds the automatic intake right
  /// now. A photo logged then would be kept over the backup's own, maybe
  /// corrected, meal for the same photo (a restore merges photo meals by
  /// their photo). An AUTOMATIC photo is therefore released before it is
  /// hashed, reserved or given a task — retryable, so the watcher keeps it
  /// unseen and the frontier halts — and the catch-up after the hold
  /// offers it again. Deliberate photos (picked, shared) always run. Null
  /// everywhere else; a throwing probe holds nothing.
  final bool Function()? intakeHeld;

  /// The near-copy rule (core/near_copy.dart): an AUTOMATIC photo that
  /// looks like one taken within minutes of it is held back or recorded as
  /// its near-copy instead of being sent, and every photo from the library
  /// that is sent gets its row. Null: no such rule (see [NearCopyGuard]).
  final NearCopyGuard? nearCopies;

  /// The food check that ran on the photo in flight, for its record.
  FoodCheck? _foodChecked;

  /// The ledger hash of the photo [process] has now, once it was hashed
  /// (its verdict was reached by looking at it); null before. Read and
  /// reset by [process].
  String? _hashed;

  final List<StreamSubscription<IntakePhoto>> _subs = [];

  /// The 'processing' reservation the photo in flight holds right now, and
  /// that photo's asset id — what [abandon] gives back.
  ({String hash, String stamp, String assetId})? _held;

  /// Photos this pipeline is done with whose ledger row it could not
  /// settle (the phone's storage was full): hash → the ownership stamp the
  /// row still has. The row goes on saying "being analyzed" until it is
  /// stale (appProcessingStaleAge); [_settleLate] puts it right.
  final Map<String, String> _unsettled = {};

  /// Set by [abandon]: nothing more is uploaded, settled or saved.
  bool _abandoned = false;

  /// Whether this pipeline's own arm began an automatic-scan pause since
  /// it was built (the latch held no pause of that kind before it): the
  /// background run then records it was paused, like [heldByPause]
  /// (ui/background_glue.dart headlessBackfillWith, h4 r4scan-3).
  bool get armedPause => _armedPause;
  bool _armedPause = false;

  /// Whether the latch held back an automatic photo of this pipeline
  /// (released before it was hashed) since it was built: the background
  /// run then records it was paused, whichever engine armed the pause.
  bool get heldByPause => _heldByPause;
  bool _heldByPause = false;

  // FIFO tail: bound-stream photos process ONE at a time. A backfill batch
  // fired concurrently self-inflicts Gemini RPM 429s (free tier) and piles
  // write contention onto the ledger; the server processed sequentially too.
  // process() never throws (contract), so the chain cannot break.
  Future<void> _tail = Future.value();

  /// Photos chained onto [_tail] whose turn has not ended yet, and
  /// process() calls running (a direct call bypasses the tail) — what
  /// [isIdle] reads.
  int _queued = 0;
  int _running = 0;

  /// No photo is queued or in flight and no reservation is held (design
  /// R6b): the restaurant assist starts a lookup only then, so a lookup
  /// never competes with a photo for the analyzer, the network or the
  /// iOS background time.
  bool get isIdle => _queued == 0 && _running == 0 && _held == null;

  /// Chains [photo] onto the global FIFO tail, counted for [isIdle] until
  /// its turn ends. A deliberate photo is kept alive ([keepAlive]) from
  /// here to the end of its turn, whatever its verdict, as two requests:
  /// the outer one covers the wait as well (the photo ahead must finish for
  /// this one's turn to come), the inner one the turn alone. Each request's
  /// cap counts from its own begin, so the turn gets the full cap however
  /// long the wait was; one id held across the turn would have spent it on
  /// the photo ahead. Nested, not one ended and the next begun: the job
  /// never sees nothing live between them. [_tail] is read here,
  /// synchronously, either way (guard runs its body before its first
  /// await), so the FIFO order stays the callers'.
  Future<PhotoOutcome> _chain(IntakePhoto photo) {
    _queued++;
    final keep = photo.deliberate ? keepAlive : null;
    final slot = keep == null
        ? _tail.then((_) => _turnOf(photo))
        : keep.guard(
            () => _tail.then((_) => keep.guard(() => process(photo))));
    slot.whenComplete(() => _queued--).ignore();
    return slot;
  }

  /// How often a deliberate photo is sent at most, when leaving the app cut
  /// its request off ([_turnOf]).
  static const maxSends = 3;

  /// [process]. On iPhone ([backgrounded]) a DELIBERATE photo whose request
  /// failed while the user was in another app is sent again once the app is in
  /// front: iOS stops an app about 30 s after the user has left it, so on the
  /// return the request is past its deadline or its connection is gone.
  /// Nothing was wrong with the photo, and nothing would offer it again: a
  /// shared photo's copy goes with its verdict, and the line of picked photos
  /// ends at it. Its place in the queue is kept meanwhile. So is a photo that
  /// could not be decoded because the app was away: a retryable badPhoto. A
  /// failure with the app in front all the time is the answer, as before.
  Future<PhotoOutcome> _turnOf(IntakePhoto photo) async {
    if (!photo.deliberate || backgrounded == null) return process(photo);
    for (var sends = 1;; sends++) {
      var away = _inBackground();
      final states = AppLifecycleListener(onHide: () => away = true);
      final PhotoOutcome outcome;
      try {
        outcome = await process(photo);
      } finally {
        states.dispose();
      }
      if (!away ||
          sends == maxSends ||
          _abandoned ||
          outcome.kind != PhotoOutcomeKind.failed ||
          !outcome.retryable ||
          !(couldNotBeHad(outcome.errorKind) ||
              outcome.errorKind == AnalysisErrorKind.badPhoto)) {
        return outcome;
      }
      if (_inBackground()) await _inFront();
    }
  }

  /// Completes once the app is in front again.
  static Future<void> _inFront() async {
    final back = Completer<void>();
    final states = AppLifecycleListener(onResume: () {
      if (!back.isCompleted) back.complete();
    });
    await back.future;
    states.dispose();
  }

  PhotoPipeline(
      {required this.dao,
      required this.analyzer,
      this.notify,
      this.notifyScanned,
      this.onMealSaved,
      this.afterSave,
      this.latch,
      this.previousDayContext,
      this.sendGate,
      this.deferUndecodable = false,
      this.backgroundTime,
      this.keepAlive,
      this.backgrounded,
      this.onOutcome,
      this.scanReports,
      this.previewHold,
      this.includeGlasses,
      this.foodCheck,
      this.glassesCheckLog,
      this.intakeHeld,
      this.nearCopies,
      Future<String> Function(Uint8List bytes)? hasher,
      Future<Uint8List?> Function(Uint8List original)? thumbnailer,
      DateTime Function()? clock})
      : _hash = hasher ?? _computeMd5,
        _thumb = thumbnailer ?? makeMealThumbAny,
        _clock = clock ?? DateTime.now;

  /// Injectable so tests stay synchronous; production hashes on a worker.
  final Future<String> Function(Uint8List bytes) _hash;

  /// The history thumbnail (platform_decode's chain); injectable so tests
  /// can make it hang or throw.
  final Future<Uint8List?> Function(Uint8List original) _thumb;

  /// The rule that one photo in two files is one meal (same_photo.dart).
  late final _samePhoto = SamePhotoMeals(
      dao,
      (original) => deferUndecodable
          ? orNullAfter(_thumb(original), thumbnailTimeout)
          : _thumb(original));

  /// How long a saved meal may wait for its thumbnail in the iOS background
  /// run (the one [deferUndecodable] marks). The meal is already committed,
  /// but process() has not returned: its notification card and the
  /// watermark checkpoint come only after it, and the OS grant is ~30 s. A
  /// thumb that is not ready by then is skipped (the meal shows without
  /// one), never waited on.
  ///
  /// Every other run awaits the thumb to the end: platform_decode bounds each
  /// of its steps, and stops the pure-Dart one at its own deadline. Leaving
  /// that step earlier (a 50 MP JPEG on a slow Android phone) would keep its
  /// full decode running in the isolate while the next photo's starts — the
  /// memory the serialized pipeline exists to save.
  static const thumbnailTimeout = Duration(seconds: 8);

  /// How long the pipeline waits on [foodCheck] (the native check gives up
  /// at 1.5 s and its Dart side at 3 s): past it the photo goes on
  /// unchecked.
  static const foodCheckLimit = Duration(seconds: 4);

  /// How long [afterSave] may hold a photo's background time: iOS gives the
  /// app about 30 s in all, and a photo queued behind this one needs its own.
  static const afterSaveLimit = Duration(seconds: 3);

  /// How long a glasses photo's record ([glassesCheckLog]) may hold its
  /// verdict: a small local file write, but the background run's grant is
  /// short.
  static const glassesCheckLimit = Duration(seconds: 2);

  /// Injectable for the rejected-key notice throttle below.
  final DateTime Function() _clock;

  /// When the automatic scan last told the user their key was rejected or
  /// their region blocked: a backlog of 40 photos against a revoked key is
  /// ONE problem, not 40 stacked snackbars. Said once per pause the latch
  /// arms (a key re-entered and rejected again within the interval is a
  /// new pause, h4 r4scan-2), and once per [rejectedKeyNoticeInterval]
  /// where no latch holds the kind (tests, a refused arm).
  DateTime? _lastRejectedKeyNotice;
  static const rejectedKeyNoticeInterval = Duration(minutes: 10);

  /// The refusals that say nothing about the PHOTO: every automatic photo
  /// would come back the same way until the user's setup changes. An empty
  /// balance too (402 / insufficient_quota / Arrearage …): released
  /// silently, it re-uploaded the whole lookback window on every catch-up
  /// and never said why logging stopped (run 7, B6). And a dietary profile
  /// too long for the own server (413 profile_too_large, r171 C22): each
  /// automatic photo was uploaded, burned to 'failed' and announced, one
  /// by one, until the profile was shortened. And a model the own
  /// server's plan refuses for good (it needs usage credits, r4contract-1):
  /// the same, and a closed-app run burned the backlog in silence. And a
  /// key with a character no request can carry, which the app itself
  /// refuses: nothing is sent for any photo until the key is changed. And an
  /// account or project the provider does not let use the API or the model:
  /// all are refused until that is settled in its console. And an own server
  /// that cannot run its AI at all, until it is fixed there.
  static bool _refusesEveryPhoto(AnalysisErrorKind k) =>
      k == AnalysisErrorKind.rejectedKey ||
      k == AnalysisErrorKind.unsendableKey ||
      k == AnalysisErrorKind.regionBlocked ||
      k == AnalysisErrorKind.billing ||
      k == AnalysisErrorKind.accountBlocked ||
      k == AnalysisErrorKind.profileTooLong ||
      k == AnalysisErrorKind.modelRefused ||
      k == AnalysisErrorKind.serverNotReady;

  /// Wire the watcher intake with BACKPRESSURE: the intake awaits each
  /// photo's turn through the same global FIFO the share stream uses, so
  /// byte reads never run ahead of processing (one photo's bytes resident
  /// at a time). Returns non-retryable to the intake so released photos
  /// are re-offered by later scans.
  void bind(PhotoIntake intake) {
    intake.attachSink((p, _) {
      final slot = _chain(p);
      _tail = slot.then((_) {});
      return slot.then((o) => !o.retryable);
    });
  }

  /// FIFO-honest single-photo entry: chains onto the same global tail the
  /// watcher sink and share stream use, so callers (coverage Log/Retry)
  /// QUEUE BEHIND — never race — an in-flight scan. Calling process()
  /// directly would run a second analyzer call concurrently (free-tier RPM
  /// 429s) and hold two originals in memory.
  Future<PhotoOutcome> enqueue(IntakePhoto photo) {
    final slot = _chain(photo);
    _tail = slot.then((_) {});
    return slot;
  }

  /// Also used for the share-sheet intake stream (deliberate adds, spec §6).
  ///
  /// Nobody awaits a shared photo's verdict, so the kinds process() leaves
  /// to its caller — not food, duplicate, already logged, still analyzing,
  /// a transient failure — are announced HERE. The add flow awaits
  /// enqueue() and shows each of
  /// them as a dialog; a share that ended the same way showed nothing at
  /// all, indistinguishable from a share that silently failed, and invited
  /// a re-share that re-analyzed the photo just as silently (2026-10-10).
  /// process() announces a shared photo's save, leftover deduction or
  /// permanent failure itself, so none of those is said twice, and the
  /// watcher's bind() stays quiet about them.
  ///
  /// BACKPRESSURE (review 171, C2): the subscription is paused from each
  /// photo's arrival until its turn has ended, so the share intake reads
  /// the next copy only then — one original resident, as bind() keeps the
  /// watcher's. Without it every shared original sat chained on the tail
  /// at once (a 40-photo share: about 160 MB).
  ///
  /// KEPT UNTIL SETTLED (Q1, Q9): each photo is settled
  /// (IntakePhoto.onSettled) once process() has returned — its verdict
  /// written, or it was let go — and the share intake deletes its copy
  /// only then. An engine stopped mid-analysis leaves the copy, and the
  /// next start offers the photo again.
  ///
  /// REFUSED FILES: the share intake's note on a share's files that gave
  /// no photo ([IntakePhoto.refusedNote]) is said on the same tail, so
  /// after the verdicts of the photos ahead of it ([refusedFilesOutcome]).
  /// It is no photo: never hashed, reserved, kept alive or sent.
  void bindStream(Stream<IntakePhoto> photos) {
    late final StreamSubscription<IntakePhoto> sub;
    sub = photos.listen((p) {
      final refused = p.refused;
      if (refused != null) {
        final say = refusedFilesOutcome(refused);
        // Shielded as below: a throwing snackbar must not stall the tail.
        _tail = _tail.then((_) {
          try {
            notify?.call(say);
          } catch (_) {}
        });
        return;
      }
      sub.pause();
      final slot = _chain(p);
      slot.whenComplete(() {
        _settle(p);
        sub.resume();
      }).ignore();
      _tail = slot.then((o) {
        // A transient failure was released, and the share copy goes with
        // this verdict: nothing will ever re-offer it, so silence read as
        // "it worked" — it comes back flagged [PhotoOutcome.shared] and the
        // snackbar asks for a re-share (outcomeSnackbar words it).
        final say = unannouncedOutcome(o, shared: true);
        if (say == null) return;
        // Shielded like process()'s own notify calls: this runs ON the
        // shared tail, and a throwing snackbar would reject it and stall
        // every later photo (watcher, share, coverage Log/Retry) until an
        // app restart.
        try {
          notify?.call(say);
        } catch (_) {}
      });
    }, onError: (Object _) {});
    _subs.add(sub);
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
  }

  /// [IntakePhoto.onSettled], contained: a throw never stalls the stream
  /// or turns a written verdict into a failure.
  static void _settle(IntakePhoto photo) {
    try {
      photo.onSettled?.call();
    } catch (_) {}
  }

  /// Ends this pipeline's work for good (2026-10-19): the iOS background
  /// run's deadline (finishWithinGrant) replies to workmanager, which
  /// destroys the engine right after — so a photo still in flight would
  /// never finish, and its 'processing' row would answer every later run
  /// (and the open app) "still analyzing" for appProcessingStaleAge,
  /// holding the background watermark in front of it.
  ///
  /// Releases the reservation the photo in flight holds, with its
  /// ownership stamp (a row another run took is left alone), waiting at
  /// most [limit]; from then on process() uploads, settles and saves
  /// nothing — a late reply is dropped, the photo stays eligible. Returns
  /// the released photo's asset id, or null when none was held. Never
  /// throws.
  Future<String?> abandon(
      {Duration limit = const Duration(seconds: 1)}) async {
    _abandoned = true;
    final held = _held;
    _held = null;
    if (held == null) return null;
    try {
      await dao
          .releasePhotoHash(held.hash, ownerStamp: held.stamp)
          .timeout(limit);
    } catch (_) {
      // Lost to another run already, or the store is busy: nothing more
      // this run can do before its engine goes.
    }
    return held.assetId;
  }

  /// [backgrounded], contained: a throwing probe reads as the foreground.
  bool _inBackground() {
    try {
      return backgrounded?.call() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// [intakeHeld], contained: a throwing probe holds nothing.
  bool _intakeIsHeld() {
    try {
      return intakeHeld?.call() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// The clock [photo]'s meal is dated by. validateCapturedAt is NOT
  /// optional: EXIF is attacker- and junk-controlled (a 2015 stock photo, a
  /// camera with a dead clock, a forward-set date), and an unvalidated
  /// value writes a meal into a random month of the user's log.
  /// A capturedAt is re-expressed in the zone the photo was TAKEN in when
  /// the EXIF shutter stamp names that zone and the same instant
  /// (captureWallClock): iOS's createDateTime is an instant shown in the
  /// CURRENT zone, so a photo first scanned after a flight was dated by the
  /// destination's clock. Not re-validated against local now — the instant
  /// already was, and a westbound wall clock can sit "ahead".
  /// First, design G2b: a Meta glasses photo whose creation date is only
  /// the time it was imported is dated by its EXIF shutter clock
  /// (capture_dating.dart glassesCapturedAt, with the evidence the watcher
  /// found). Every other photo is dated exactly as before.
  static DateTime _mealClock(IntakePhoto photo) {
    final now = DateTime.now();
    final redated = glassesCapturedAt(photo.capture, now: now);
    if (redated != null) return redated;
    final captured = photo.capturedAt;
    return (captured == null
            ? null
            : captureWallClock(captured, exifWallAndOffset(photo.bytes))) ??
        validateCapturedAt(exifCapturedAt(photo.bytes), now: now) ??
        now;
  }

  /// How far a meal's clock may run ahead of the photo's and the meal still
  /// ride along to the leftover check: the two are not read off one clock
  /// (a meal typed by hand, another camera's EXIF).
  static const leftoverClockSlack = Duration(minutes: 5);

  /// Whether [m] was eaten no later than [when] (give or take
  /// [leftoverClockSlack]), by the day and clock it was saved with — the
  /// wall clock [when]'s meal would be saved with too. A meal of an
  /// earlier day always was; one whose clock cannot be read keeps its
  /// place, as before.
  static bool _eatenBefore(Meal m, DateTime when) {
    final day = isoDate(when);
    if (m.date != day) return m.date.compareTo(day) < 0;
    final t = parseClock(m.time);
    if (t == null) return true;
    return t.hour * 60 + t.minute <=
        when.hour * 60 + when.minute + leftoverClockSlack.inMinutes;
  }

  /// [photo]'s shutter key when the duplicate-capture guard (design G2b)
  /// looks at it — an AUTOMATIC Meta glasses photo whose EXIF names its
  /// shutter press — else null.
  static String? _guardedShutterKey(IntakePhoto photo) {
    if (photo.deliberate) return null;
    final capture = photo.capture;
    if (capture == null || !capture.isMetaGlasses) return null;
    return shutterKey(capture.exif);
  }

  /// Whether a meal dated within [sameShotWindowDays] of [clock]'s day
  /// already holds [key]. A store that cannot say lets the photo through:
  /// the guard must never cost a photo.
  Future<bool> _sameShotLogged(String key, DateTime clock) async {
    try {
      return (await mealsOfShot(dao, key, clock)).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Whether [photo] is one [previewHold] may hold back: an AUTOMATIC
  /// glasses preview with an asset id to note it by.
  bool _mayHoldPreview(IntakePhoto photo) =>
      previewHold != null &&
      !photo.deliberate &&
      photo.assetId.isNotEmpty &&
      isGlassesPreview(photo.capture);

  /// Whether [previewHold] holds [photo] ([_mayHoldPreview]) back now. A
  /// throwing hold lets it through.
  Future<bool> _holdsPreview(IntakePhoto photo) async {
    try {
      return await previewHold!(photo.assetId);
    } catch (_) {
      return false;
    }
  }

  /// Whether the ledger already holds a verdict for [hash]: a meal, 'not
  /// food', a failure, a deletion — what the automatic reservation answers
  /// "already logged" for. Read-only. A photo never seen, one another run
  /// is analyzing, and a ledger that cannot answer are all not settled.
  Future<bool> _settled(String hash) async {
    try {
      return switch ((await dao.photoStatus(hash))?.status) {
        IngestionStatus.saved ||
        IngestionStatus.skipped ||
        IngestionStatus.failed ||
        IngestionStatus.deleted =>
          true,
        IngestionStatus.processing || null => false,
      };
    } catch (_) {
      return false;
    }
  }

  /// Whether [photo] is an automatic Meta glasses photo the user has
  /// switched off ([includeGlasses]). A throwing switch includes it.
  bool _excludesGlasses(IntakePhoto photo) {
    final include = includeGlasses;
    if (include == null || photo.deliberate) return false;
    if (!(photo.capture?.isMetaGlasses ?? false)) return false;
    try {
      return !include();
    } catch (_) {
      return false;
    }
  }

  /// The on-device food check's verdict for [photo] (design G3), or null
  /// when it does not apply: no [foodCheck], a deliberate add, a photo that
  /// is not from Meta glasses. A check that throws or outlasts
  /// [foodCheckLimit] is unchecked: the photo goes on as before.
  Future<FoodVerdict?> _checkFood(IntakePhoto photo) async {
    final check = foodCheck;
    if (check == null || photo.deliberate) return null;
    if (!(photo.capture?.isMetaGlasses ?? false)) return null;
    FoodCheck result;
    try {
      result = await check(photo.bytes)
          .then<FoodCheck>((r) => r)
          .timeout(foodCheckLimit, onTimeout: () => FoodCheck.error);
    } catch (_) {
      result = FoodCheck.error;
    }
    _foodChecked = result;
    return foodVerdict(result);
  }

  /// Whether [photo], an automatic Meta glasses photo, finds its scan's
  /// [GlassesQuota] used up (taking a slot when one is left).
  static bool _overGlassesQuota(IntakePhoto photo) {
    final quota = photo.glassesQuota;
    if (quota == null || photo.deliberate) return false;
    if (!(photo.capture?.isMetaGlasses ?? false)) return false;
    return !quota.take(photo.assetId);
  }

  /// The near-copy rule's decision for [photo] (core/near_copy.dart), or
  /// null when the rule does not apply: no [nearCopies], the switch off, a
  /// screenshot found by the automatic scans ([IntakePhoto.screenshot]; a
  /// picked or shared one is not marked), or a photo with no library asset
  /// or capture time.
  ///
  /// An automatic photo is compared with each neighbour that holds a
  /// verdict or waits for one (at most [nearCopyCompareLimit], nearest in
  /// time first): its library thumbnail with the neighbour's, and with the
  /// thumbnail the app keeps with the neighbour's meal when it stands for
  /// one, so a first shot deleted or cropped in Photos since still
  /// answers. A neighbour that is the same library photo looks like it:
  /// the photo was edited in Photos (new bytes, a new md5) after its first
  /// version was sent or recorded as a near-copy, and the reservation's
  /// asset rule answers only for a photo that became a meal. A neighbour
  /// none of whose pictures could be compared (gone, unreadable, out of
  /// time, or shaped or framed too differently: NearLooks.compare): one
  /// still waiting for its answer is left out, so the decision waits
  /// (unknown is not "different", core/near_copy.dart decideNearCopy; the
  /// photo is released, a delay only); one with a verdict does not look
  /// like it, and the photo is sent, as before the rule. The deciding
  /// transaction then reads the neighbours again. A deliberate photo is
  /// compared with nothing: it only gets its row.
  ///
  /// A store or a comparison that fails lets the photo through, as before
  /// the rule existed: the rule must never cost a photo. A lost
  /// reservation is not swallowed ([ReservationLost]).
  Future<NearCopyDecision?> _checkNearCopies(IntakePhoto photo,
      {required String hash, required String? stamp}) async {
    final guard = nearCopies;
    if (guard == null || hash.isEmpty) return null;
    try {
      if (!guard.enabled()) return null;
    } catch (_) {
      return null;
    }
    // When it was taken. A Meta glasses photo whose creation date is only
    // the moment the Meta AI app imported it goes by its EXIF shutter, as
    // its meal is dated (capture_dating.dart): a batch imported at once is
    // no batch of shots taken within minutes.
    final takenAt =
        glassesRedatedShutter(photo.capture, now: _clock()) ?? photo.capturedAt;
    if (takenAt == null || photo.assetId.isEmpty || photo.screenshot) {
      return null;
    }
    try {
      final looksNear = <String, bool>{};
      if (!photo.deliberate) {
        final compare = <NearCopyNeighbour>[];
        for (final n
            in await guard.store.nearCopyNeighbours(hash, takenAt)) {
          if (n.state == NearCopyState.free) continue;
          if (n.assetId == photo.assetId) {
            looksNear[n.imageHash] = true; // itself, edited
          } else if (compare.length >= nearCopyCompareLimit ||
              n.assetId.isEmpty) {
            looksNear[n.imageHash] = false;
          } else {
            compare.add(n);
          }
        }
        if (compare.isNotEmpty) {
          final near = await guard.looks.compare(photo.assetId, [
            for (final n in compare)
              NearOther(n.assetId,
                  stored: n.mealId == null
                      ? null
                      : () => dao.mealThumb(n.mealId!)),
          ]);
          for (var i = 0; i < compare.length; i++) {
            final n = compare[i];
            final alike = i < near.length ? near[i] : null;
            if (alike == null && n.state == NearCopyState.pending) continue;
            looksNear[n.imageHash] = alike ?? false;
          }
        }
        if (_abandoned) return null;
      }
      return await guard.store.claimNearCopy(NearCopyClaim(
          imageHash: hash,
          assetId: photo.assetId,
          takenAt: takenAt,
          ownerStamp: stamp,
          looksNear: looksNear,
          deliberate: photo.deliberate));
    } on ReservationLost {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  /// Adds a Meta glasses photo's verdict to the Glasses check record —
  /// unless the run was abandoned: its engine is about to go, and a write
  /// then would only race the teardown. Never throws.
  ///
  /// A verdict reached before the photo was [hashed] is a refusal that says
  /// nothing about the photo itself (Meta glasses photos switched off, the
  /// consent, the latch, the app in the background), and every catch-up
  /// offers the photos of its look-back window again, long-settled ones
  /// included. Such a refusal is recorded as not the photo's own
  /// ([GlassesCheckEntry.ownVerdict]: a verdict row stays), and not at all
  /// for a photo a meal names: its row may have aged out of the record, and
  /// a fresh "excluded" or "will retry" would call a logged meal that and
  /// push real verdicts out of the newest [glassesCheckKept] (2026-11-11).
  /// Asked by the photo's asset id: the photo is still never hashed for it.
  Future<void> _recordGlasses(
      IntakePhoto photo, PhotoOutcome outcome, FoodCheck? check,
      {required bool hashed}) async {
    final log = glassesCheckLog;
    if (log == null || _abandoned) return;
    if (!(photo.capture?.isMetaGlasses ?? false)) return;
    try {
      final code = glassesCheckOutcome(outcome);
      if (code == null) return;
      if (!hashed && await _namedByAMeal(photo)) return;
      if (_abandoned) return;
      await log(GlassesCheckEntry.of(photo,
              outcome: code, check: check, at: _clock(), ownVerdict: hashed))
          .timeout(glassesCheckLimit);
    } catch (_) {}
  }

  /// Whether a meal names [photo]'s asset as its photo
  /// ([MealsDao.loggedAssetIds]). Read-only; a lookup that fails or
  /// outlasts [glassesCheckLimit] says no.
  Future<bool> _namedByAMeal(IntakePhoto photo) async {
    if (photo.assetId.isEmpty) return false;
    try {
      final logged = await dao
          .loggedAssetIds([photo.assetId]).timeout(glassesCheckLimit);
      return logged.contains(photo.assetId);
    } catch (_) {
      return false;
    }
  }

  /// [sendGate]'s answer right now: whether a photo may be sent to the
  /// recipient a send would reach. Synchronous, so the caller can ask with
  /// no await before the analyzer call. A throwing gate holds the photo
  /// back: a consent that cannot be read is not a consent.
  bool _sendAllowed() {
    final gate = sendGate;
    if (gate == null) return true;
    try {
      return gate.allowed();
    } catch (_) {
      return false;
    }
  }

  /// Whether the scan that read [photo] still wants it sent
  /// ([IntakePhoto.mayStillGo]): asked in the same turn as [_sendAllowed],
  /// and a question that throws is a no here too.
  bool _mayStillGo(IntakePhoto photo) {
    try {
      return photo.mayStillGo?.call() ?? true;
    } catch (_) {
      return false;
    }
  }

  /// [AiSendGate.refresh], contained: a store that cannot be re-read
  /// leaves this engine's own copy to decide.
  Future<void> _refreshSendGate() async {
    final refresh = sendGate?.refresh;
    if (refresh == null) return;
    try {
      await refresh();
    } catch (_) {}
  }

  /// The photo's verdict once [abandon] ran: retryable, so the intake
  /// releases it and the frontier halts in front of it. Releases the
  /// reservation itself when [abandon] could not (it was taken after).
  Future<PhotoOutcome> _whenAbandoned() async {
    final held = _held;
    _held = null;
    if (held != null) {
      try {
        await dao.releasePhotoHash(held.hash, ownerStamp: held.stamp);
      } catch (_) {}
    }
    return _outOfTime;
  }

  /// One photo through the full pipeline. Never throws.
  ///
  /// Every intake comes through here (watcher, share sheet, add flow,
  /// coverage), one photo at a time off the FIFO, so [backgroundTime] holds
  /// exactly one task per photo. A lost reservation's second settle
  /// ([_afterLost]) stays inside the same task.
  Future<PhotoOutcome> process(IntakePhoto photo) async {
    // Not a photo: a share's files that gave none (bindStream says it). No
    // bytes to hash, nothing to reserve, ask about or send.
    final refused = photo.refused;
    if (refused != null) return refusedFilesOutcome(refused);
    _running++;
    try {
      _foodChecked = null;
      _hashed = null;
      final time = backgroundTime;
      Future<PhotoOutcome> run() => time == null
          ? _process(photo)
          : time.guard('photo', () async {
              final outcome = await _process(photo);
              await _afterSaveAway(outcome);
              return outcome;
            });
      final outcome = !photo.deliberate && _inBackground()
          ? _waitsForForeground
          : !photo.deliberate && _intakeIsHeld()
              ? _heldForBackup
              : await (photo.deliberate ? run() : forScanPhoto(run));
      // Settled or released by now: no reservation is held past process().
      _held = null;
      final checked = _foodChecked;
      _foodChecked = null;
      final hash = _hashed;
      _hashed = null;
      try {
        onOutcome?.call(photo, outcome);
      } catch (_) {}
      try {
        scanReports?.ended(photo, outcome, hash: hash);
      } catch (_) {}
      await _recordGlasses(photo, outcome, checked, hashed: hash != null);
      return outcome;
    } finally {
      _running--;
    }
  }

  /// [afterSave], once the user has left the app and [outcome] changed a
  /// meal. Contained: the meal is written, whatever becomes of this.
  Future<void> _afterSaveAway(PhotoOutcome outcome) async {
    final after = afterSave;
    if (after == null || !_inBackground()) return;
    if (outcome.kind != PhotoOutcomeKind.saved &&
        outcome.kind != PhotoOutcomeKind.leftoverApplied) {
      return;
    }
    try {
      await after().timeout(afterSaveLimit);
    } catch (_) {}
  }

  /// [held]: a verdict this photo ALREADY got, with the meal snapshot its
  /// leftover indexes resolve against — settled again instead of uploading
  /// the photo a second time (see [_afterLost]).
  Future<PhotoOutcome> _process(IntakePhoto photo,
      {_HeldVerdict? held}) async {
    // Identity = md5 of ORIGINAL bytes, normalized (spec §6.2, §2.2).
    // OFF the UI isolate: md5 over a 12-25 MB original is tens of ms of
    // straight-line work, and an album burst runs this once per photo —
    // visible jank while the user scrolls (the coverage auditor already
    // hashes via compute for exactly this reason).
    //
    // INSIDE the try: compute() spawns an isolate and can fail on a
    // low-RAM device, and process() is contractually non-throwing — a
    // throw here would poison the shared _tail future and silently stop
    // ALL later photos until an app restart.
    // Non-final: the catch block reads it, and a hash failure leaves it
    // empty (nothing was reserved under it, so nothing to mark).
    var hash = '';
    var reserved = false;
    // Our reservation's ownership stamp: every write that settles the photo
    // carries it, and fails (ReservationLost) once the row is not ours.
    String? stamp;
    // The verdict this run holds once the analyzer answered.
    _HeldVerdict? verdict;
    try {
      if (_abandoned) return _outOfTime;
      // Design G3: Meta glasses photos are switched off. An automatic one
      // is not this app's to log — let go before it is hashed: no ledger
      // row, no model, and a terminal verdict (the late-import carry drops
      // it, the frontier passes it). A deliberate add is the user's call.
      if (_excludesGlasses(photo)) return _glassesExcluded;
      // The recipient a send would reach is not allowed NOW ([AiSendGate]):
      // the consent was withdrawn, or the provider changed, while this
      // photo waited its turn. Let go before it is hashed or reserved — a
      // deliberate reservation reclaims a skipped/failed tombstone, and
      // releasing it afterwards would delete that row. Not while a verdict
      // this photo already got is being settled ([held]): nothing is
      // uploaded then.
      if (held == null && !_sendAllowed()) return _notAllowed;
      // The automatic-analysis latch is armed: release the photo before
      // even hashing it — no ledger row, no analyzer call, no upload. It
      // stays eligible (retryable), so the scan after the fix picks it up.
      // Deliberate adds always go through: they are how the fix is tested.
      final gate = photo.deliberate ? null : latch;
      if (gate != null && gate.refresh != null) {
        try {
          await gate.refresh!(); // a prefs read: cheap next to an upload
        } catch (_) {
          // Unreadable store: fall back to this engine's own copy.
        }
      }
      final latched =
          gate?.blockedKind() ?? gate?.passesOver?.call(photo.assetId);
      if (latched != null) {
        _heldByPause = true;
        return PhotoOutcome(PhotoOutcomeKind.failed, _latchedMessage,
            retryable: true, errorKind: latched, detail: _latchedMessage);
      }
      // The background run's settings are older than the ones the open
      // app saved since ([AutoScanLatch.changedSince]): an upload now
      // would use the old key, model, plan or provider. Let go unsent;
      // the next run loads the new setup.
      if (gate != null && _credentialsChangedSince(gate.revision())) {
        return _setupChanged;
      }
      // Design G2b, AUTOMATIC Meta glasses photos only — a deliberate add
      // is the user's call. Another file of the same shutter press (a
      // preview and its full-size copy) already being a meal is decided
      // HERE, before the reservation and without the model; the photo is
      // tombstoned 'skipped' below once its reservation is ours. The meal
      // clock it needs is read now only for such a photo: the EXIF scan
      // behind it is not repeated for the already-logged photos a
      // catch-up re-offers.
      final shotKey = _guardedShutterKey(photo);
      final shotClock = shotKey == null ? null : _mealClock(photo);
      final sameShot =
          shotKey != null && await _sameShotLogged(shotKey, shotClock!);
      hash = normalizeImageHash(await _hash(photo.bytes));
      _hashed = hash;
      try {
        photo.onHashed?.call(hash);
      } catch (_) {}
      // A glasses preview copy (< 2 MP) waits once for its full-size
      // version: released with no ledger row and nothing sent. Only a
      // photo no run has settled waits. A catch-up can offer a photo of
      // the lookback window again, and one the ledger already holds a
      // verdict for goes on to the reservation, which answers "already
      // logged" as for any photo. Asked about its hold first, such a photo
      // was released as retryable — the frontier stopped in front of a
      // photo settled weeks ago — and its Glasses check row was
      // overwritten with "waiting", again every time the hold's note had
      // been forgotten (2026-11-10).
      if (!sameShot &&
          _mayHoldPreview(photo) &&
          !await _settled(hash) &&
          await _holdsPreview(photo)) {
        return _previewHeld;
      }
      // Pre-reservation 5-minute duplicate window — deliberate (user-facing)
      // path only, matching the server's chat-only check (spec §2.3).
      if (photo.deliberate && await dao.isDuplicatePhoto(hash)) {
        return const PhotoOutcome(PhotoOutcomeKind.duplicate,
            'Looks like a duplicate of a photo logged minutes ago.');
      }

      // Reservation: deliberate adds reclaim failed/skipped/deleted rows;
      // automated watch intake is strict (spec §2.3 caller policies).
      if (photo.deliberate) await _settleLate(hash);
      final source =
          photo.deliberate ? MealSource.appPhoto : MealSource.appWatch;
      // Automatic intake also names the photo's asset: an edited copy of a
      // logged photo (new bytes, new hash) is that meal's, not a new one.
      final reservation = await dao.reservePhotoHash(hash,
          source: source,
          reclaimDeliberate: photo.deliberate,
          separateMeal: photo.separateMeal,
          assetId: photo.deliberate ? '' : photo.assetId,
          capturedAt: photo.deliberate ? null : photo.capturedAt);
      switch (reservation.kind) {
        case PhotoReservation.claimed:
          return photo.deliberate &&
                  !photo.separateMeal &&
                  await _isOtherFiles(hash)
              ? _trackedByOtherFile
              : _alreadyTracked;
        case PhotoReservation.inFlight:
          // Not ours and not a verdict: another run is mid-analysis, or
          // iOS killed one mid-analysis and its row has not gone stale yet
          // (appProcessingStaleAge, 30 min). RETRYABLE, and the row is
          // left alone: reporting this as alreadyTracked let the background
          // watermark and the watcher's seen-set march past a photo nobody
          // had analyzed (2026-10-07).
          return _inFlight;
        case PhotoReservation.reserved:
          reserved = true;
          stamp = reservation.stamp;
          if (stamp != null) {
            _held = (hash: hash, stamp: stamp, assetId: photo.assetId);
          }
      }
      if (_abandoned) return await _whenAbandoned();
      if (sameShot) {
        // Settled as a verdict, so no scan offers it again; a deliberate
        // add still reclaims it (spec §2.3).
        await dao.markPhotoHash(hash, IngestionStatus.skipped,
            ownerStamp: stamp);
        _held = null;
        return _duplicateCapture;
      }
      // Design G3: an automatic Meta glasses photo on iOS is shown to the
      // on-device classifier first; nothing leaves the phone for it. Here,
      // with the reservation ours, so only a photo no run has settled pays
      // for the check — never one a catch-up re-offers already logged.
      final food = await _checkFood(photo);
      if (_abandoned) return await _whenAbandoned();
      switch (food) {
        case FoodVerdict.notFood:
          // A verdict like the model's 'not food': tombstoned, so no scan
          // offers it again; a deliberate add still reclaims it.
          await dao.markPhotoHash(hash, IngestionStatus.skipped,
              ownerStamp: stamp);
          _held = null;
          return _notFoodLocal;
        case FoodVerdict.deferred:
          // The classifier needs the GPU and the app is in the background:
          // released for the foreground, like a decode this engine cannot
          // do (the background run counts it with those, deferred_assets).
          await dao.releasePhotoHash(hash, ownerStamp: stamp);
          _held = null;
          return _foodCheckDeferred;
        case FoodVerdict.food || FoodVerdict.unchecked || null:
          break; // on to the model, as before the check existed
      }
      // The near-copy rule (2026-11-30): a photo that looks like one taken
      // within minutes of it is not sent while that one has a verdict or
      // waits for one. Before the glasses allowance below, so a near-copy
      // takes no slot of it.
      final near = await _checkNearCopies(photo, hash: hash, stamp: stamp);
      switch (near?.action) {
        case NearCopyAction.copy:
          // Already settled 'skipped' in the deciding transaction.
          _held = null;
          return _nearCopy;
        case NearCopyAction.wait:
          await dao.releasePhotoHash(hash, ownerStamp: stamp);
          _held = null;
          return _nearCopyWait;
        case NearCopyAction.send || null:
          break;
      }
      if (_abandoned) return await _whenAbandoned();
      // Design G3: this scan's allowance of glasses photos for the model
      // (GlassesQuota). Past it, released untouched for the next scan —
      // the watcher keeps it as if unread.
      if (_overGlassesQuota(photo)) {
        await dao.releasePhotoHash(hash, ownerStamp: stamp);
        _held = null;
        return _glassesCapped;
      }

      // The day this photo belongs to ([_mealClock]).
      final when = shotClock ?? _mealClock(photo);
      // The same photo in another file is a meal already (same_photo.dart:
      // an iPhone's HEIC and the JPEG copy of it that was shared). This
      // file is ledgered as that meal's, as an edited copy is: Photo
      // Coverage counts it as logged, and deleting the meal settles it.
      // After the near-copy check, which has noted the photo by now: a
      // second shot of it is still compared with it.
      final sameAs = await _samePhoto.mealOf(photo, when);
      if (_abandoned) return await _whenAbandoned();
      if (sameAs != null) {
        await dao.markPhotoHash(hash, IngestionStatus.saved,
            mealId: sameAs, ownerStamp: stamp);
        _held = null;
        return _trackedByOtherFile;
      }
      // AUTOMATIC leftover check (2026-08-05): the meals of the day the
      // photo was TAKEN ride along as compacts; the model may answer
      // leftover_of instead of a new meal. The SNAPSHOT is captured here —
      // reply indexes resolve against exactly this list (spec §4.2
      // snapshot rule). The photo's own day, never "today": a backfilled or
      // re-scanned photo from last week used to be matched against today's
      // meals and could deduct from the wrong one (loop find 2026-10-07).
      // Remains shot just after midnight belong to the late dinner before
      // it: a photo taken before 04:00 also sees the previous day's meals
      // (the manual flow offers yesterday too). The cap below keeps the
      // latest five, so a daytime photo's candidates are unchanged. Only
      // under a consent given for that text ([previousDayContext]).
      // Only the meals eaten before the photo ([_eatenBefore]): one
      // analysed late (the launch catch-up in the evening, a glasses
      // import hours later, a pick from the grid) was offered the day's
      // later meals, none of which it can show the remains of, and the cap
      // then dropped the dinner the night before (B14).
      final today = isoDate(when);
      final from = when.hour < 4 && (previousDayContext?.call() ?? false)
          ? isoDate(DateTime(when.year, when.month, when.day - 1))
          : today;
      final read = byMealClock((await dao.mealsBetween(from, today))
              .where((m) => isFoodMeal(m) && _eatenBefore(m, when)))
          .toList();

      final revision = latch?.revision();
      // The consent once more, AT the send ([AiSendGate]): hashing, the
      // reservation and the reads above all awaited, and the background
      // engine re-reads it from disk first. From this check to the
      // analyzer call below nothing awaits, and the analyzer picks its
      // provider in that same turn — so the recipient asked about here is
      // the one the photo goes to. Released like any transient failure.
      if (held == null) await _refreshSendGate();
      if (_abandoned) return await _whenAbandoned(); // no upload
      if (held == null && !_mayStillGo(photo)) {
        await dao.releasePhotoHash(hash, ownerStamp: stamp);
        _held = null;
        return _setupChanged;
      }
      if (held == null && !_sendAllowed()) {
        await dao.releasePhotoHash(hash, ownerStamp: stamp);
        _held = null;
        return _notAllowed;
      }
      // The day before's meals are decided again here, in the same turn as
      // the check above and the call below: the recipient may have changed
      // while the meals were read, and one allowed only under the older
      // consent text gets that day's meals only.
      final candidates = from == today ||
              (previousDayContext?.call() ?? false)
          ? read
          : [for (final m in read) if (m.date == today) m];
      // A held verdict resolves against the snapshot ITS model call saw.
      // A photo the user asked to log as a meal of its own takes none.
      final recent = held?.recent ??
          (photo.separateMeal
              ? const <Meal>[]
              : candidates.length > kAutoLeftoverMaxCandidates
                  ? candidates
                      .sublist(candidates.length - kAutoLeftoverMaxCandidates)
                  : candidates);
      final compacts = [
        for (final m in recent)
          recentMealCompact(time: m.time, analysis: m.analysis),
      ];
      final gpuOffSkips = gpuOffDecodeSkips;
      // No verdict yet, and about to be sent: Today says so. A plain
      // synchronous call: the consent read above still holds at the send.
      if (held == null) {
        try {
          scanReports?.sending(photo);
        } catch (_) {}
      }
      final outcome = held?.outcome ??
          await analyzer.analyzePhoto(photo.bytes, recentMeals: compacts);
      // The run's deadline passed during the analysis: abandon() released
      // the photo, and nothing below may write for it.
      if (_abandoned) return await _whenAbandoned();
      verdict = (outcome: outcome, recent: recent);
      // The stages below are each awaited HERE, inside this try: a bare
      // `return future` would let a ReservationLost or a database error
      // escape the containment at its end, and process() never throws.
      if (outcome.analysis == null) {
        return await _settleFailedAnalysis(photo, outcome,
            hash: hash,
            stamp: stamp,
            revision: revision,
            gpuOffSkips: gpuOffSkips);
      }
      // An answer came back, so the key and the region work: lift the
      // automatic-analysis latch (a deliberate add after the fix included).
      try {
        await latch?.clear();
      } catch (_) {}
      if (!outcome.isFood) {
        // Tombstone so backfill never re-analyzes it (spec §6.4).
        await dao.markPhotoHash(hash, IngestionStatus.skipped,
            ownerStamp: stamp);
        return _notFood;
      }

      final analysis = Map<String, dynamic>.from(outcome.analysis!);

      // AUTOMATIC leftover application (2026-08-05): a confident
      // leftover_of verdict ADJUSTS the original meal in place — no new
      // row, no double-count, photo tombstoned. Unusable verdicts fall
      // through to a normal save (the manual flow remains the repair
      // path); this branch never deletes anything.
      final autoIdx =
          autoLeftoverIndex(analysis, candidateCount: recent.length);
      if (autoIdx != null) {
        final applied = await _applyAutoLeftover(
            photo, recent[autoIdx], analysis,
            hash: hash, stamp: stamp);
        if (applied != null) return applied;
      }
      // A leftover-shaped reply nothing was applied from (unsure, a meal
      // not in the list, fractions applyLeftover cannot use) carries no
      // meal of its own: saving it logged a nameless "~? kcal" meal and
      // ledgered the photo as done. Kept as failed instead, nothing
      // deducted; the Leftovers flow (or a retry) is the repair. A reply
      // that also carries a full meal still saves as one below.
      if (analysis['leftover_of'] != null &&
          displayTotalCalories(analysis) == '?' &&
          safeFoodItems(analysis).isEmpty) {
        await dao.markPhotoHash(hash, IngestionStatus.failed,
            ownerStamp: stamp);
        _held = null;
        _say(photo, _leftoverUnsure);
        return _leftoverUnsure;
      }

      if (analysis.containsKey('food_items')) {
        // Sanitize before persisting — a hostile shape is never stored
        // (spec §3.5).
        analysis['food_items'] = safeFoodItems(analysis);
      }
      fillMissingTotals(analysis);

      // How the photo was taken (design G2a): the intake's reading of its
      // own bytes, never the model's — a reply carrying a 'capture' key is
      // not evidence of a camera. No coordinates, no timestamps. Nor is an
      // assist block or a `published` flag in the reply evidence that a
      // chain published anything (design R6a): only a verified lookup,
      // later, writes those.
      analysis.remove('capture');
      dropAssistClaims(analysis);
      final capture = photo.capture;
      if (capture != null) analysis['capture'] = captureAnalysis(capture);

      return await _saveAnalyzedMeal(photo, analysis,
          hash: hash, stamp: stamp, when: when, source: source);
    } on ReservationLost {
      // Our 'processing' row was reclaimed while this run was suspended
      // (or the user logged the photo by hand): the photo is somebody
      // else's now. Drop the verdict without a word — the owner saves and
      // announces it — unless the user is waiting on this very photo.
      return _afterLost(photo, hash, verdict, retried: held != null);
    } catch (e) {
      // Containment: never rethrow (spec §6). Mark failed ONLY if we hold
      // the reservation — a pre-reservation throw (e.g. the duplicate
      // check or reserve itself, typically transient DB contention) must
      // not burn an untracked hash into 'failed'. It also leaves NO ledger
      // row, so report it RETRYABLE: the frontier then halts and a later
      // scan re-offers the photo instead of the watermark passing over an
      // unrecorded one.
      if (reserved) {
        try {
          await dao.markPhotoHash(hash, IngestionStatus.failed,
              ownerStamp: stamp);
        } on ReservationLost {
          // Another run's photo by now.
        } catch (_) {
          if (stamp != null) _unsettled[hash] = stamp;
        }
      }
      // The type only: a DatabaseException's text names the statement and
      // the meal's values.
      debugPrint('Photo intake failed: ${e.runtimeType}');
      // Said as a fixed sentence (intakeFailedReason), never the
      // exception's text.
      final failed = PhotoOutcome(
          PhotoOutcomeKind.failed, 'Photo intake failed: $e',
          retryable: !reserved, errorKind: AnalysisErrorKind.unknown,
          detail: '$e',
          reason:
              isStorageFull(e) ? intakeStorageFullReason : intakeFailedReason);
      // Burned to failed under our reservation: a permanent failure, which
      // process() announces like every other (unannouncedOutcome leaves
      // those to it). Unsaid, a meal the automatic scan could not
      // write (a full disk after the analysis) failed in silence. Nothing
      // on this path announced before the throw, so it is said once; a
      // released photo is not (a later scan offers it again).
      if (reserved) _say(photo, failed);
      return failed;
    }
  }

  /// Gives [hash]'s ledger row the 'failed' that could not be written when
  /// its run ended ([_unsettled]), so a photo the user picks again is
  /// analyzed again instead of being called "still being analyzed". Throws
  /// while the row still cannot be written, and the user is told why.
  ///
  /// For deliberate photos only: an automatic one is offered again by a
  /// later scan once its row is stale, and 'failed' would end that.
  Future<void> _settleLate(String hash) async {
    final stamp = _unsettled[hash];
    if (stamp == null) return;
    try {
      await dao.markPhotoHash(hash, IngestionStatus.failed, ownerStamp: stamp);
    } on ReservationLost {
      // Another run took it meanwhile: the row is that run's.
    }
    _unsettled.remove(hash);
  }

  /// Whether the key, model, plan or provider was saved since [revision]
  /// was read: in this engine ([AutoScanLatch.revision] moved), or in the
  /// other one ([AutoScanLatch.changedSince]). Never throws: no latch or
  /// no revision (tests, the add flow's own instance) is no change.
  bool _credentialsChangedSince(int? revision) {
    final gate = latch;
    if (gate == null || revision == null) return false;
    try {
      return gate.revision() != revision ||
          (gate.changedSince?.call(revision) ?? false);
    } catch (_) {
      return false;
    }
  }

  /// Arms the latch for [kind] with the credentials [revision] read before
  /// the analysis: whether it now [holds] [kind], and whether this arm
  /// began that pause ([began]: the latch held no [kind] before it; a
  /// pause of another kind, or none, did). Never throws: no latch (tests,
  /// the add flow's own instance) or a refused arm holds nothing.
  Future<({bool holds, bool began})> _armLatch(
      AnalysisErrorKind kind, int? revision) async {
    const nothing = (holds: false, began: false);
    final gate = latch;
    if (gate == null || revision == null) return nothing;
    AnalysisErrorKind? before;
    try {
      before = gate.blockedKind();
    } catch (_) {
      // Unknown: an arm that holds is taken for a new pause.
    }
    try {
      await gate.block(kind, revision);
      final holds = gate.blockedKind() == kind;
      final began = holds && before != kind;
      if (began) _armedPause = true;
      return (holds: holds, began: began);
    } catch (_) {
      return nothing;
    }
  }

  /// The analyzer gave [outcome] and no analysis. A refusal that every
  /// automatic photo would get releases the photo and arms the latch; a
  /// transient failure, or a photo this engine should leave to one with
  /// every decoder, is released; anything else is kept as failed.
  Future<PhotoOutcome> _settleFailedAnalysis(
    IntakePhoto photo,
    AnalysisOutcome outcome, {
    required String hash,
    required String? stamp,
    required int? revision,
    required int gpuOffSkips,
  }) async {
    // The consent went while the analyzer decoded the photo: as at the gate.
    if (outcome.error == sendNotAllowedMessage) {
      await dao.releasePhotoHash(hash, ownerStamp: stamp);
      return _notAllowed;
    }
    final why = outcome.error ?? 'Analysis failed.';
    final errorKind = classifyAnalysisError(outcome.error);
    // A model the provider does not have refuses every automatic photo, as
    // the kinds of [_refusesEveryPhoto] do: each was uploaded, burned to
    // 'failed' and announced, one by one.
    final missingModel = isModelMissing(outcome.error);
    // A profile too long for the own server is let go only once the latch
    // holds it, so the latch is armed first. Let go with nothing to hold
    // the next scan back, each photo would be uploaded again on every
    // catch-up; a latch that cannot hold the kind leaves the photo the
    // permanent verdict below, the one it always got. So is a model the
    // own server's plan refuses for good (r4contract-1), and a missing one.
    final latchFirst = missingModel ||
        errorKind == AnalysisErrorKind.profileTooLong ||
        errorKind == AnalysisErrorKind.modelRefused;
    final firstArm = latchFirst && !photo.deliberate
        ? await _armLatch(errorKind, revision)
        : null;
    // The arm did not hold because the setup was changed while this photo
    // was at the server (another model, plan or provider): the refusal
    // was of the old one. Let go, unannounced, for the new setup to try;
    // the permanent verdict below lost it (review of r4contract-1). A
    // refusal of the new setup arms with its own revision.
    if (firstArm != null &&
        !firstArm.holds &&
        _credentialsChangedSince(revision)) {
      await dao.releasePhotoHash(hash, ownerStamp: stamp);
      return PhotoOutcome(PhotoOutcomeKind.failed, why,
          retryable: true, errorKind: errorKind, detail: why);
    }
    if (!photo.deliberate &&
        (missingModel || _refusesEveryPhoto(errorKind)) &&
        (!latchFirst || firstArm!.holds)) {
      // A rejected key (or a region the provider does not serve) is
      // the USER's state, like a missing key: every photo of the
      // automatic scan would fail the same way. Burning each to
      // 'failed' dropped the whole backlog for good (watch intake never
      // reclaims) and stacked one snackbar per photo. Release instead —
      // fixing the key / VPN brings them all back — arm the latch so
      // the rest of this scan and later scans stop uploading, and say
      // so for each pause this arms (a new key rejected too, or another
      // kind), else once per [rejectedKeyNoticeInterval], since a
      // retryable failure is otherwise never announced. The analyzer
      // still calls the key non-retryable (probeKey/diagnostics read
      // that); deliberate adds keep their own verdict below.
      await dao.releasePhotoHash(hash, ownerStamp: stamp);
      final released = PhotoOutcome(PhotoOutcomeKind.failed, why,
          retryable: true, errorKind: errorKind, detail: why);
      final arm = firstArm ?? await _armLatch(errorKind, revision);
      final now = _clock();
      final last = _lastRejectedKeyNotice;
      if (arm.began ||
          last == null ||
          now.isBefore(last) ||
          now.difference(last) >= rejectedKeyNoticeInterval) {
        _lastRejectedKeyNotice = now;
        var given = false;
        try {
          final sink = notify;
          if (sink != null) {
            sink(released);
            given = true;
          }
        } catch (_) {}
        // Said where the user may see it: the background run leaves that
        // pause to this notice ([AutoScanLatch.said]).
        if (given && arm.holds) {
          try {
            await latch?.said?.call();
          } catch (_) {}
        }
      }
      return released;
    }
    // The analyzer's "could not process this photo (decode failed …)":
    // nothing was sent. In the iOS background engine — or the app's
    // own while it is in the background ([backgrounded]), or when its
    // decode skipped dart:ui because it was then ([gpuOffDecodeSkips];
    // the user may be back already) — that says more about the engine
    // than the photo: defer it to a run that has every decoder
    // ([deferUndecodable]). Everywhere else the permanent verdict below
    // stands.
    final deferred = (deferUndecodable ||
            _inBackground() ||
            gpuOffDecodeSkips != gpuOffSkips) &&
        errorKind == AnalysisErrorKind.badPhoto;
    if (outcome.retryable || deferred) {
      // Transient trouble (rate limit / network / quota pause / no key):
      // RELEASE the reservation so the next scan simply re-offers the
      // photo. Burning it to 'failed' would drop it forever on the
      // automated path (watch intake never reclaims, spec §2.3).
      await dao.releasePhotoHash(hash, ownerStamp: stamp);
      if (!photo.deliberate && revision != null && couldNotBeHad(errorKind)) {
        try {
          await latch?.notNow?.call(
              photo.assetId, errorKind, revision, outcome.retryAfter);
        } catch (_) {
          // Not noted: the next photo is asked about, as ever.
        }
      }
      return PhotoOutcome(PhotoOutcomeKind.failed, why,
          retryable: true, errorKind: errorKind, detail: why);
    }
    // Permanent failure: kept as status failed for deliberate retry
    // (spec §6.5).
    await dao.markPhotoHash(hash, IngestionStatus.failed,
        ownerStamp: stamp);
    final failed = PhotoOutcome(PhotoOutcomeKind.failed, why,
        errorKind: errorKind, detail: why);
    _say(photo, failed);
    return failed;
  }

  /// Says [outcome], [photo]'s verdict, on the snackbar ([notify], or
  /// [notifyScanned] for a meal of the automatic scan), unless whoever
  /// handed the photo in shows it itself ([IntakePhoto.callerAnnounces]). A
  /// shared photo's failure is flagged here ([PhotoOutcome.shared]); its save
  /// and its deduction come flagged.
  /// Contained: what it says is already written, and a throwing snackbar
  /// must not fall into the outer catch, which flipped a committed ledger
  /// row saved→failed and told the user the intake failed (pressure-test
  /// find, 2026-08-03).
  void _say(IntakePhoto photo, PhotoOutcome outcome) {
    if (photo.callerAnnounces) return;
    final say = photo.shareDelivery != null &&
            outcome.kind == PhotoOutcomeKind.failed
        ? _failedAs(outcome, shared: true)
        : outcome;
    final scanned =
        !photo.deliberate && outcome.kind == PhotoOutcomeKind.saved;
    try {
      ((scanned ? notifyScanned : null) ?? notify)?.call(say);
    } catch (_) {}
  }

  /// AUTOMATIC leftover application (2026-08-05): the model's leftover_of
  /// verdict for [candidate] applied in place, under the photo's
  /// reservation. The leftover outcome once it is applied, the released
  /// photo's outcome once the meal kept changing, or null when the verdict
  /// is unusable (the caller saves the reply as a meal instead). [photo]:
  /// whether it was shared (PhotoOutcome.shared), and who says the verdict
  /// ([_say]).
  Future<PhotoOutcome?> _applyAutoLeftover(
    IntakePhoto photo,
    Meal candidate,
    Map<String, dynamic> analysis, {
    required String hash,
    required String? stamp,
  }) async {
    // Design R6a: [recent] is as old as the model call (10–60 s). The
    // deduction is re-based on the meal as stored NOW — same model
    // fractions — and written only while the meal still holds exactly
    // that text (compare-and-set). A meal changed between that read
    // and the write (a restaurant lookup, an edit) gets one more
    // re-based try; a second miss, or a meal deleted meanwhile,
    // releases the photo for the next scan rather than cutting numbers
    // that no longer exist, or logging the leftovers as a meal.
    final appliedAt = DateTime.now().toIso8601String();
    ({Meal meal, LeftoverResult applied})? cut;
    var unusable = false;
    for (var attempt = 0; attempt < 2 && cut == null; attempt++) {
      final snap = await dao.mealSnapshot(candidate.id);
      if (snap == null) break;
      final applied = applyFoundLeftover(snap.meal.analysis, analysis,
          leftoverPhotoMd5: hash, appliedAtIso: appliedAt);
      if (applied == null) {
        unusable = true;
        break;
      }
      // Tombstone and deduction in ONE owner-checked transaction: a run
      // that lost the photo (to another run, or to the user's own
      // 手动记录) must not cut the earlier meal, and a kill or a failed
      // update can no longer tombstone the photo without the deduction.
      if (await dao.applyLeftoverVerdict(
          hash, candidate.id, applied.adjusted,
          ownerStamp: stamp, expectedRaw: snap.rawAnalysis)) {
        cut = (meal: snap.meal, applied: applied);
      }
    }
    if (cut == null && !unusable) {
      await dao.releasePhotoHash(hash, ownerStamp: stamp);
      _held = null;
      return _leftoverConflict;
    }
    if (cut != null) {
      final original = cut.meal;
      final applied = cut.applied;
      // '1,300', as every other total prints (format.dart
      // displayTotalCalories, L3); '−1200 … ~1300' read as another
      // number beside Today's '2,720' (h1212 notif-5).
      final newKcal = formatKcal(
          safeNumber(applied.adjusted['total_calories']).round());
      final name = mealDescription(original.analysis);
      // The change to the meal as the user saw it (outcome_text.dart
      // leftoverSummary says the same in the app language). A second
      // photo of a meal already cut is re-based on its original, so it
      // can put calories back (more eaten since) or change nothing:
      // "−150 kcal" was said of a meal that went from 665 up to 815
      // (h1212 r2reports-1).
      final change = applied.changeKcal;
      final summary = change > 0
          ? '$name — −${formatKcal(change)} kcal, now ~$newKcal kcal'
          : change < 0
              ? '$name — +${formatKcal(-change)} kcal, now ~$newKcal kcal'
              : '$name — no change, still ~$newKcal kcal';
      final leftover = PhotoOutcome(
          PhotoOutcomeKind.leftoverApplied,
          change > 0
              ? 'Leftovers deducted: $summary'
              : 'Leftovers updated: $summary',
          analysis: applied.adjusted,
          detail: summary,
          mealName: name,
          kcal: newKcal,
          deductedKcal: change,
          mealId: original.id,
          mealDate: original.date,
          // The row as THIS application found it, not
          // leftover.original: undoing a wrong second deduction
          // must keep an earlier, correct one. A repeat of this same
          // photo's cut is undone to before that cut
          // (revertedLeftover).
          previousAnalysis: original.analysis,
          shared: photo.shareDelivery != null);
      _say(photo, leftover);
      _tellSaved();
      return leftover;
    }
    return null;
  }

  /// Saves [analysis] as the photo's meal on [when]'s day, settling the
  /// reservation in the same write, then its thumbnail and the
  /// announcements, none of which can un-save it.
  Future<PhotoOutcome> _saveAnalyzedMeal(
    IntakePhoto photo,
    Map<String, dynamic> analysis, {
    required String hash,
    required String? stamp,
    required DateTime when,
    required String source,
  }) async {
    // Backdating: a valid capturedAt (validated by the intake module,
    // spec §6.3) sets date/time; timestamp stays now (spec §2.2).
    // When BOTH §6.3 sources failed (share-sheet photo, no timestamp in
    // the filename), the photo's own EXIF shutter time is the last truth
    // before intake-time dating — same validation window (§9 app-only,
    // 2026-07-31). This is what keeps a 23:50 photo shared after
    // midnight on YESTERDAY's total.
    final id = await dao.saveMeal(
      Meal(
        id: 0, // assigned by the DAO on insert
        date: isoDate(when),
        // 12-hour zero-padded hh:mm AM/PM, server parity (spec §2.2).
        time: formatClock(when),
        timestamp: DateTime.now().toIso8601String(),
        source: source,
        imageHash: hash,
        fileId: photo.assetId,
        analysis: analysis,
      ),
      markStatus: IngestionStatus.saved, // atomic saved mark (spec §2.3)
      ownerStamp: stamp,
    );
    _held = null; // saved: no longer a reservation
    // Written: a shared photo's copy goes now, not after the thumbnail
    // below (seconds for a large photo), so an engine stopped meanwhile
    // leaves no copy for the next start to offer as "already logged".
    _settle(photo);
    // History thumbnail from the ORIGINAL bytes we already hold (spec §9
    // app-only). Best-effort AND awaited: the pipeline is serialized, so
    // finishing the thumb before the next photo keeps memory flat; any
    // failure must never un-save the meal, and in the iOS background run
    // a thumb that never comes must not hold the verdict past
    // [thumbnailTimeout].
    // An abandoned run (its engine about to go) starts no thumbnail.
    if (!_abandoned) {
      try {
        final pending = _thumb(photo.bytes);
        final thumb = await (deferUndecodable
            ? orNullAfter(pending, thumbnailTimeout)
            : pending);
        if (thumb != null) await dao.saveMealThumb(id, thumb);
      } catch (_) {}
    }
    final name = mealDescription(analysis);
    final kcal = displayTotalCalories(analysis);
    final summary = '$name — ~$kcal kcal';
    // No row id in the copy: the chat flow numbers meals by LIST position
    // ("meal 2 was roast duck"), so surfacing the SQLite id taught users
    // a number that is guaranteed to miss.
    final saved = PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: $summary',
        analysis: analysis,
        detail: summary,
        mealName: name,
        kcal: kcal,
        mealId: id,
        mealDate: isoDate(when),
        shared: photo.shareDelivery != null);
    _say(photo, saved);
    _tellSaved();
    return saved;
  }

  /// [onMealSaved], contained as [_say] is: it runs after the commit.
  void _tellSaved() {
    try {
      onMealSaved?.call();
    } catch (_) {}
  }

  /// What a run that lost its reservation says, read from the ledger NOW
  /// (2026-10-12). A blanket "still analyzing" was wrong twice for a photo
  /// the user picked or shared: when the other run had already SAVED it,
  /// 手动记录 then landed on that meal and dropped the typed numbers; when
  /// it had marked the photo not-food, the user's food verdict was lost and
  /// nothing ever logged it. A deliberate run therefore settles the verdict
  /// it holds ONCE more under a fresh deliberate reservation — no second
  /// upload. Automatic runs stay quiet and retryable: if the row was only
  /// released, the next scan re-offers the photo. One whose row already
  /// holds a verdict (Leftovers took the photo for its deduction, h1212
  /// race-1) leaves nothing waiting on Today's row
  /// ([settledElsewhereReason]).
  Future<PhotoOutcome> _afterLost(
      IntakePhoto photo, String hash, _HeldVerdict? verdict,
      {required bool retried}) async {
    final IngestionStatus? status;
    try {
      status = (await dao.photoStatus(hash))?.status;
    } catch (_) {
      return _inFlight;
    }
    if (!photo.deliberate) {
      return status == null || status == IngestionStatus.processing
          ? _inFlight
          : _settledElsewhere;
    }
    if (status == IngestionStatus.saved) return _alreadyTracked;
    if (status == IngestionStatus.processing || verdict == null) {
      return _inFlight;
    }
    final outcome = verdict.outcome;
    if (retried) {
      // Lost twice: report what is there, never a third try.
      if (status != IngestionStatus.failed) {
        return status == IngestionStatus.skipped ? _notFood : _inFlight;
      }
      // A verdict with no error carried an analysis: it is the row another
      // run burned that failed, not this run's analysis. Said as the fixed
      // sentence of a photo this phone could not save (intakeFailedReason),
      // never the bare English 'Analysis failed.' in either language.
      final failed = PhotoOutcome(
          PhotoOutcomeKind.failed, outcome.error ?? 'Analysis failed.',
          errorKind: classifyAnalysisError(outcome.error),
          detail: outcome.error ?? 'Analysis failed.',
          reason: outcome.error == null ? intakeFailedReason : null);
      // A permanent failure, which process() announces like every other
      // (unannouncedOutcome leaves those to it): unsaid, a share was never
      // told. Neither settle got as far as its own notice, so it is said
      // once.
      _say(photo, failed);
      return failed;
    }
    if (outcome.analysis == null && outcome.retryable) {
      // A transient failure settles as a release: nothing to re-write, and
      // reclaiming another run's verdict only to delete it would be worse.
      final why = outcome.error ?? 'Analysis failed.';
      return PhotoOutcome(PhotoOutcomeKind.failed, why,
          retryable: true,
          errorKind: classifyAnalysisError(outcome.error),
          detail: why);
    }
    return _process(photo, held: verdict);
  }

  static const _alreadyTracked = PhotoOutcome(
      PhotoOutcomeKind.alreadyTracked, 'This photo was already logged.');

  /// [_alreadyTracked] by the meal of another file ([otherFileReason]).
  static const _trackedByOtherFile = PhotoOutcome(
      PhotoOutcomeKind.alreadyTracked, 'This photo was already logged.',
      reason: otherFileReason);

  /// Whether the ledger counts the photo [hash] as the meal of another
  /// file. A lookup that fails says no: "already logged", and no more.
  Future<bool> _isOtherFiles(String hash) async {
    try {
      final row = await dao.photoStatus(hash);
      final mealId = row?.mealId;
      if (row?.status != IngestionStatus.saved || mealId == null) return false;
      final meal = (await dao.mealSnapshot(mealId))?.meal;
      return meal?.imageHash != hash;
    } catch (_) {
      return false;
    }
  }

  static const _notFood =
      PhotoOutcome(PhotoOutcomeKind.skipped, 'No food detected in this photo.');

  static const _inFlight = PhotoOutcome(PhotoOutcomeKind.inFlight,
      'This photo is still being analyzed — check back in a moment.',
      retryable: true);

  /// [_inFlight] for an automatic run that lost its row to a verdict
  /// reached elsewhere ([settledElsewhereReason]).
  static const _settledElsewhere = PhotoOutcome(PhotoOutcomeKind.inFlight,
      'This photo is still being analyzed — check back in a moment.',
      retryable: true,
      reason: settledElsewhereReason);

  /// An automatic photo met while the app is in the background
  /// ([backgrounded]): released untouched, offered again by the next open
  /// or background run.
  static const _waitsForForeground = PhotoOutcome(PhotoOutcomeKind.failed,
      'The app is in the background: this photo waits for the next scan.',
      retryable: true,
      errorKind: AnalysisErrorKind.unknown,
      detail: 'in the background');

  /// An automatic photo met while iCloud Backup holds the intake
  /// ([intakeHeld]): released untouched, offered again by the catch-up once
  /// the hold ends.
  static const _heldForBackup = PhotoOutcome(PhotoOutcomeKind.failed,
      'A restore from iCloud is offered or running: this photo waits for it.',
      retryable: true,
      errorKind: AnalysisErrorKind.unknown,
      detail: 'held for iCloud Backup',
      reason: backupHoldReason);

  /// An automatic glasses photo another file of whose shutter press is
  /// already a meal (design G2b): tombstoned, no model call.
  static const _duplicateCapture = PhotoOutcome(PhotoOutcomeKind.skipped,
      'Another copy of this shot is already logged.',
      reason: duplicateCaptureReason);

  /// An automatic Meta glasses photo while the user has them switched off
  /// (design G3): let go without a ledger row or a model call.
  static const _glassesExcluded = PhotoOutcome(PhotoOutcomeKind.skipped,
      'Meta glasses photos are switched off.',
      reason: glassesExcludedReason);

  /// An automatic Meta glasses photo the on-device check found no food in
  /// (design G3): tombstoned, never uploaded.
  static const _notFoodLocal = PhotoOutcome(
      PhotoOutcomeKind.skipped, 'No food detected in this photo.',
      reason: notFoodLocalReason);

  /// An automatic Meta glasses photo the food check could not run on in
  /// the background (design G3): released, offered again by a later scan.
  /// [AnalysisErrorKind.badPhoto], so the background run counts it with
  /// the decodes it cannot do and passes it over after a few runs instead
  /// of halting its watermark (deferred_assets.dart).
  static const _foodCheckDeferred = PhotoOutcome(PhotoOutcomeKind.failed,
      'The on-phone food check needs the app open: this photo waits for it.',
      retryable: true,
      errorKind: AnalysisErrorKind.badPhoto,
      detail: 'food check deferred',
      reason: foodCheckDeferredReason);

  /// An automatic Meta glasses photo its scan had no slot left for (design
  /// G3, GlassesQuota): released untouched; the next scan offers it.
  static const _glassesCapped = PhotoOutcome(PhotoOutcomeKind.failed,
      'This scan has sent its share of glasses photos: this one waits for '
      'the next.',
      retryable: true,
      errorKind: AnalysisErrorKind.unknown,
      detail: 'glasses quota',
      reason: glassesCappedReason);

  /// An automatic glasses preview held back for its full-size version
  /// (design G2b): released untouched, offered again by a later scan. Not
  /// [AnalysisErrorKind.badPhoto], so the background run never counts it
  /// as a photo it cannot decode (deferred_assets.dart).
  static const _previewHeld = PhotoOutcome(PhotoOutcomeKind.failed,
      'A preview copy of a glasses photo: it waits for the full-size one.',
      retryable: true,
      errorKind: AnalysisErrorKind.unknown,
      detail: 'glasses preview',
      reason: glassesPreviewReason);

  /// An automatic leftover verdict whose meal changed twice between the
  /// re-read and the write, or was deleted meanwhile (design R6a):
  /// released, so the next scan asks again against the day as it is then.
  static const _leftoverConflict = PhotoOutcome(PhotoOutcomeKind.failed,
      'The meal these leftovers belong to changed while the photo was '
      'analyzed: nothing was deducted.',
      retryable: true,
      errorKind: AnalysisErrorKind.unknown,
      detail: 'leftover conflict',
      reason: leftoverConflictReason);

  /// An automatic photo of a background run whose settings are older than
  /// the ones the open app saved since ([AutoScanLatch.changedSince]), or
  /// one the user has kept from going by itself while it was read
  /// ([IntakePhoto.mayStillGo]): let go unsent and untouched, retryable,
  /// for the next run.
  static const _setupChanged = PhotoOutcome(PhotoOutcomeKind.failed,
      'Nothing was sent: the AI settings changed during this run. The '
      'next run uses the new ones.',
      retryable: true,
      errorKind: AnalysisErrorKind.unknown,
      detail: 'settings changed');

  /// A photo whose AI recipient was not allowed when its turn came
  /// ([AiSendGate]): let go unsent and untouched, retryable. A shared or
  /// picked one is announced by its caller (unannouncedOutcome,
  /// pickedOutcomeToSay), which asks for it again — and adding it again
  /// asks for the consent first.
  static const _notAllowed = PhotoOutcome(
      PhotoOutcomeKind.failed, sendNotAllowedMessage,
      retryable: true,
      errorKind: AnalysisErrorKind.unknown,
      detail: 'not allowed',
      reason: notAllowedReason);

  /// An automatic photo that looks like one taken within minutes of it
  /// that already has a verdict (core/near_copy.dart): not sent, tombstoned
  /// as its near-copy. Counted as checked on Today's row (scanVerdictOf).
  static const _nearCopy = PhotoOutcome(PhotoOutcomeKind.skipped,
      'This photo looks like one taken minutes before or after it, which '
      'was already checked: it was not sent.',
      reason: nearCopyReason);

  /// An automatic photo that looks like one taken within minutes of it
  /// whose answer is still to come (core/near_copy.dart): released unsent,
  /// RETRYABLE like another run's photo ([PhotoOutcomeKind.inFlight]), so
  /// the frontier halts in front of it and a later scan decides it.
  static const _nearCopyWait = PhotoOutcome(PhotoOutcomeKind.inFlight,
      'A photo that looks like this one is still being checked: this one '
      'waits for its answer.',
      retryable: true,
      reason: nearCopyWaitReason);

  /// [abandon]'s verdict: released, offered again by a later scan.
  static const _outOfTime = PhotoOutcome(PhotoOutcomeKind.failed,
      'The background run ran out of time before this photo was done.',
      retryable: true,
      errorKind: AnalysisErrorKind.unknown,
      detail: 'out of time');

  static const _latchedMessage =
      'Automatic analysis is paused: the AI service refused the last '
      'photo for a reason every photo shares (API key, network region, '
      'account balance or dietary profile).';

  /// A leftover-shaped reply nothing could be applied from: kept as failed
  /// (no scan offers it again; a retry or the Leftovers flow can). English
  /// word for word errLeftoverUnsure.
  static const _leftoverUnsureMessage =
      'This photo looks like the leftovers of an earlier meal, but the AI '
      "wasn't sure which one, so nothing was logged or deducted. Use "
      'Leftovers to deduct them.';
  static const _leftoverUnsure = PhotoOutcome(
      PhotoOutcomeKind.failed, _leftoverUnsureMessage,
      errorKind: AnalysisErrorKind.leftoverUnsure,
      detail: _leftoverUnsureMessage);
}

/// A verdict a run already holds, and the meals its leftover indexes
/// resolve against (spec §4.2 snapshot rule).
typedef _HeldVerdict = ({AnalysisOutcome outcome, List<Meal> recent});
