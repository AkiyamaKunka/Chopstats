/// Near-copies (2026-11-30, the owner's request: "if multiple photos look
/// exactly the same, then we only record 1").
///
/// The owner took two photos of one meal from the same spot seconds apart.
/// Two engines sent them 3 s apart (the open app and a background run can
/// both be scanning), both were analyzed, and the meal was logged twice.
/// Nothing caught it: the ledger knows a photo by the md5 of its original
/// bytes, so two shots are two photos, and the own server's answer memo
/// (#119) knows a request only by its exact bytes.
///
/// The rule, for an AUTOMATIC photo the ledger holds no verdict for (the
/// pipeline asks just before it would send one, ui/photo_pipeline.dart):
/// the photos taken within [nearCopyWindow] of it that the rule already
/// knows (a row in near_copy_photos: an engine was about to send one, or
/// recorded it as a near-copy; the row is written before the pipeline's
/// last checks, which can still leave the photo unsent, and stays) are
/// compared with it, one library thumbnail with another, and with the
/// thumbnail kept with the meal one stands for
/// (services/photo/near_print.dart). The same library photo, edited since,
/// looks like it. A near-copy stands for the photo it copies: it has a
/// verdict, waits or holds nothing as that photo does; a near-copy of
/// this very photo holds nothing at all (bug hunt 2026-12-12: the first
/// shot, let go after a deliberate try failed, became a near-copy of
/// itself through its own near-copy, and was never sent). Among those
/// that look like it:
///
///  * one with a verdict (a meal, not food, leftovers deducted, a meal the
///    user deleted, or a near-copy of one of those) makes this photo its
///    near-copy: not sent, not logged, its ledger row 'skipped' so no scan
///    checks it again, and the first photo it copies remembered, whose
///    meal Edit meal shows it under ("+1 similar photo, not counted");
///  * one still waiting for its answer (being analyzed by any engine, or
///    let go for a retry and first tried less than [nearCopyWaitLimit]
///    ago) holds this photo back: released, not marked, so a later scan
///    decides it once that one has an answer. A wait never becomes a
///    verdict: past the limit the other photo no longer holds it, however
///    often it is tried again. So does one still waiting
///    whose pictures could not be compared: unknown is not "different";
///  * a failure kept as failed holds nothing: this photo gets its own
///    chance.
///
/// Every engine shares the database, and the decision is written in one
/// transaction with this photo's own row, so two engines that meet two
/// near-copies at once send one of them (see [decideNearCopy] for a
/// neighbour that turned up after the thumbnails were compared).
///
/// A deliberate photo (picked in the app, shared, Log as a separate meal)
/// is never held back or skipped: the user chose it. One with a library id
/// (picked from the app's grid, Photo Coverage, Log as a separate meal)
/// still gets its row, so an automatic near-copy of it finds it. A shared
/// one, or one chosen in Android's system picker, has no library id and
/// gets no row: an automatic near-copy of it is sent as before the rule.
library;

import 'contracts.dart' show IngestionStatus;

/// How far apart two photos may have been taken and still be near-copies.
/// Two shots of one plate come seconds apart; the leftovers of a meal come
/// after it is eaten, tens of minutes later.
const Duration nearCopyWindow = Duration(minutes: 3);

/// How long a photo whose analysis has not answered yet holds back its
/// near-copies (released, retried later). As long as the ledger's own
/// in-flight age (data/meals_logic.dart appProcessingStaleAge): the
/// longest legitimate analysis is about 15 minutes. Past it, a photo that
/// was let go and never offered again (deleted from the library, say), or
/// that is offered again and again and never answered, no longer keeps its
/// near-copy from being sent.
const Duration nearCopyWaitLimit = Duration(minutes: 30);

/// At most this many of a photo's neighbours are compared with it, the
/// nearest in time first: each comparison reads a thumbnail.
const int nearCopyCompareLimit = 8;

/// How long a row of near_copy_photos is kept, by when its photo was
/// taken: as long as a photo can still be dated by its capture time
/// (spec §8 CAPTURED_AT_MAX_AGE_DAYS), which outlasts every scan's
/// look-back window (30 days at most).
const Duration nearCopyKeep = Duration(days: 45);

/// Where a neighbour stands for the rule.
enum NearCopyState {
  /// It has a verdict: a near-copy of it is not sent.
  decided,

  /// Its answer is still to come: a near-copy of it waits.
  pending,

  /// Neither: a failure kept as failed, or a wait that ran out.
  free,
}

/// One photo the rule knows (a near_copy_photos row), with the ledger's
/// row for the same photo: for a near-copy, the ledger's row for the photo
/// it copies, which it stands for.
class NearCopyNeighbour {
  const NearCopyNeighbour({
    required this.imageHash,
    required this.assetId,
    required this.takenAt,
    required this.claimedAt,
    required this.state,
    this.copyOf,
    this.mealId,
  });

  final String imageHash;
  final String assetId;
  final DateTime takenAt;

  /// When an engine first claimed it (was about to send it, or recorded it
  /// a near-copy); the user picking it again starts over.
  final DateTime claimedAt;

  /// Where it stands; a near-copy, where the photo it copies stands.
  final NearCopyState state;

  /// The first photo it is a near-copy of (never itself a near-copy); null
  /// when it is no near-copy (any more: its ledger row no longer says
  /// 'skipped').
  final String? copyOf;

  /// The meal it stands for, as the ledger says now: its own (a photo
  /// logged as a meal) or, for a near-copy, its original's. Null: none
  /// (not food, leftovers, deleted).
  final int? mealId;
}

/// [state] of a near_copy_photos row from the ledger's row for the same
/// photo: its [ledger] status (null: no ledger row — let go for a retry,
/// or never reserved), the [ledgerSeenAt] stamp of a 'processing' row, and
/// [claimedAt]. A 'processing' row older than [processingStaleAge] (data/
/// meals_logic.dart appProcessingStaleAge) is somebody's abandoned run and
/// reads as let go. abs(): the ledger's stamps are zone-less wall clocks,
/// and a moved clock must not keep a photo waiting for ever.
NearCopyState nearCopyStateOf(
    {required IngestionStatus? ledger,
    required DateTime? ledgerSeenAt,
    required DateTime claimedAt,
    required DateTime now,
    required Duration processingStaleAge}) {
  switch (ledger) {
    case IngestionStatus.saved ||
          IngestionStatus.skipped ||
          IngestionStatus.deleted:
      return NearCopyState.decided;
    case IngestionStatus.failed:
      return NearCopyState.free;
    case IngestionStatus.processing:
      if (ledgerSeenAt != null &&
          now.difference(ledgerSeenAt).abs() <= processingStaleAge) {
        return NearCopyState.pending;
      }
    case null:
      break;
  }
  return now.difference(claimedAt).abs() <= nearCopyWaitLimit
      ? NearCopyState.pending
      : NearCopyState.free;
}

/// What the rule does with a photo.
enum NearCopyAction {
  /// No neighbour that looks like it holds it back: it is sent.
  send,

  /// A neighbour that looks like it has a verdict: not sent, recorded as
  /// its near-copy.
  copy,

  /// A neighbour that looks like it is still waiting for its answer (or
  /// could not be compared yet): let go, decided by a later scan.
  wait,
}

/// The rule's answer: [of] is the photo it is a near-copy of (the first
/// one: a near-copy of a near-copy copies that one's original), or the
/// neighbour it waits for; [mealId] the meal a near-copy stands for now
/// (not kept: read again from [of]'s ledger row whenever it is needed).
typedef NearCopyDecision = ({NearCopyAction action, String? of, int? mealId});

const NearCopyDecision nearCopySend =
    (action: NearCopyAction.send, of: null, mealId: null);

/// The decision for the photo [imageHash], from its [neighbours] (as read
/// in the deciding transaction, nearest in time first) and [looksNear]:
/// for each neighbour the pipeline compared, whether it looks like the
/// photo.
///
/// A near-copy of the photo itself counts for nothing, compared or not:
/// whatever it stands for comes from this photo. The photo is never its
/// own near-copy, nor waits for itself.
///
/// A neighbour that is decided or pending but missing from [looksNear]
/// turned up (or stopped being free) after the comparison: another engine
/// claimed a photo in between. Unknown is not "different", so the photo
/// waits and the next scan compares it. This is what makes two engines
/// that read the same empty window at once send only one of two
/// near-copies: the second transaction finds the first one's row.
///
/// A decided neighbour that looks like it wins over a pending one: the
/// photo is a near-copy now. Between two such, the one that stands for a
/// meal, then the one nearest in time.
NearCopyDecision decideNearCopy(String imageHash,
    List<NearCopyNeighbour> neighbours, Map<String, bool> looksNear) {
  NearCopyNeighbour? original;
  String? waitFor;
  for (final n in neighbours) {
    if (n.state == NearCopyState.free || n.copyOf == imageHash) continue;
    final near = looksNear[n.imageHash];
    if (near == null) {
      waitFor ??= n.imageHash;
      continue;
    }
    if (!near) continue;
    if (n.state == NearCopyState.pending) {
      waitFor ??= n.imageHash;
    } else if (original == null ||
        (original.mealId == null && n.mealId != null)) {
      original = n;
    }
  }
  if (original != null) {
    return (
      action: NearCopyAction.copy,
      of: original.copyOf ?? original.imageHash,
      mealId: original.mealId
    );
  }
  if (waitFor != null) {
    return (action: NearCopyAction.wait, of: waitFor, mealId: null);
  }
  return nearCopySend;
}

/// What the pipeline hands the deciding transaction for a photo.
class NearCopyClaim {
  const NearCopyClaim({
    required this.imageHash,
    required this.assetId,
    required this.takenAt,
    this.ownerStamp,
    this.looksNear = const {},
    this.deliberate = false,
  });

  final String imageHash;
  final String assetId;
  final DateTime takenAt;

  /// The photo's reservation stamp (PhotoReservationResult.stamp): the
  /// transaction writes nothing for a photo whose reservation is lost.
  final String? ownerStamp;

  /// For each neighbour compared, whether it looks like the photo.
  final Map<String, bool> looksNear;

  /// The user chose it: never held back or skipped, only given its row.
  final bool deliberate;
}

/// A photo recorded as a near-copy of a meal's photo, for Edit meal.
class NearCopyPhoto {
  const NearCopyPhoto(
      {required this.imageHash, required this.assetId, required this.takenAt});
  final String imageHash;
  final String assetId;
  final DateTime takenAt;
}

/// The store the rule reads and writes (data/meals_dao_impl.dart; the
/// in-memory fake in tests). Its own interface beside [MealsDao]: the
/// pipeline and Edit meal reach it only where it is wired.
abstract interface class NearCopyStore {
  /// The photos the rule knows that were taken within [nearCopyWindow] of
  /// [takenAt], other than [imageHash], nearest in time first, each where
  /// it stands (a near-copy where the photo it copies does). Read-only.
  Future<List<NearCopyNeighbour>> nearCopyNeighbours(
      String imageHash, DateTime takenAt);

  /// The rule's decision for [claim], in one transaction: the reservation
  /// checked (ReservationLost when it no longer holds), the neighbours read
  /// again and [decideNearCopy] asked. [NearCopyAction.send]: the photo's
  /// row written (claimed now, but an automatic photo that was let go
  /// before keeps the time of its first claim). [NearCopyAction.copy]: its
  /// row written as
  /// a near-copy of [NearCopyDecision.of] and its ledger row 'skipped'.
  /// [NearCopyAction.wait]: nothing written (the caller releases the
  /// reservation). A deliberate claim is always [NearCopyAction.send].
  /// Rows of photos taken more than [nearCopyKeep] ago are deleted on the
  /// way (and at each launch: MealsDao.reclaimStaleProcessing).
  Future<NearCopyDecision> claimNearCopy(NearCopyClaim claim);

  /// The library photos recorded as near-copies of the photo meal [mealId]
  /// was logged from that still are (their ledger row says 'skipped'),
  /// oldest first, one per library photo: a near-copy edited in Photos
  /// since has two rows. None of a library photo logged as a separate meal
  /// since, under either md5.
  Future<List<NearCopyPhoto>> nearCopiesOfMeal(int mealId);

  /// The md5 of the photo that [imageHash] is a recorded near-copy of,
  /// while it still is one (its ledger row says 'skipped'); null when it
  /// is no near-copy. Photo Coverage counts a near-copy as that photo is
  /// counted (a meal, leftovers, deleted, not food), so Analyze again is
  /// never offered for the second shot of a logged meal or of leftovers
  /// already deducted. Read-only.
  Future<String?> nearCopyOriginalOf(String imageHash);

  /// Those of the library ids [assetIds] whose photo has a verdict, as far
  /// as the rule's rows tell: they name the library photo, which the ledger
  /// does not. For Today's count of unchecked photos only, never to decide
  /// what is sent: the photo can have been edited since, or its id be
  /// another photo's by now. Read-only.
  Future<Set<String>> settledAssetIds(List<String> assetIds);
}
