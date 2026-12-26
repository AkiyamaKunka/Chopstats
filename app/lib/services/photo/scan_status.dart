/// What the app's own automatic photo scan is doing right now, for
/// Today's status row (ui/widgets/photo_scan_row.dart).
///
/// Today lists saved meals, and a photo meal exists only once its analysis
/// has answered. After a day without the app, Today therefore read "0 kcal"
/// while the catch-up worked through the backlog one photo at a time, and
/// nothing said so: on 2026-11-27 a noon meal was logged at 23:05, after a
/// 40-second visit that ended on that 0. A photo that could not be sent
/// (the server unreachable, or busy three times) was let go until the next
/// scan just as silently.
///
/// Two sides feed this, in the app engine only (the background run has no
/// screen and gets none):
///
///  * the watcher (watcher.dart) opens a [PhotoScan] around each of its
///    scans, with the photos it is about to read that look unchecked, and
///    says [PhotoScanStatus.passed] for each one it is done with;
///  * the photo pipeline (ui/photo_pipeline.dart, wired in ui/di.dart)
///    says [PhotoScanStatus.checking] when an automatic photo turned out
///    to have no verdict yet and is about to be sent, and
///    [PhotoScanStatus.finished] with how its turn ended.
///
/// A photo let go waiting can get its verdict where neither side sees it:
/// from the background run that held it when this engine's scan met it, or
/// from the user. [PhotoScanStatus.recheckWaiting] looks such photos up in
/// the ledger, on the meals-changed signal, at each of the shell's looks
/// for the background run's meals (ui/di.dart otherEngineLookFor: each
/// return to the app, and every few seconds while Today is on screen) and
/// as each scan begins (h1212 race-3).
///
/// The count is honest rather than exact. Which photos have no verdict is
/// only known for sure as the scan gets to each one and looks it up in the
/// ledger, so the watcher's list is an estimate
/// (LibraryPhotoIntake.checkedThrough) and the row waits for the pipeline
/// to find the first one: a scan that only walks photos already logged
/// shows nothing, as before. A photo the estimate missed joins the count
/// when its analysis starts, and one it counted for nothing leaves it when
/// the scan has passed it.
library;

import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../../core/contracts.dart' show IngestionStatus;
import '../../core/outcome_kind.dart' show AnalysisErrorKind;
import 'catch_up_reach.dart' show UncheckedPhotos;

/// How one automatic photo's turn ended, as the row counts it.
enum ScanVerdict {
  /// It has a verdict now: a meal, not food, leftovers deducted, or a
  /// failure kept as failed (which the pipeline announces itself).
  checked,

  /// Let go without one because it could not be sent or was not answered
  /// this time, or because another run holds it: a later scan offers it
  /// again, and the row says it is not checked yet.
  waiting,

  /// Nothing to count: logged before, or held back for a reason that is
  /// not a failure of the send (the app in the background, an iCloud
  /// restore offer, a glasses preview waiting for its full-size copy). A
  /// photo that met a pause every photo shares waits while that pause
  /// holds ([PhotoScanStatus.held]).
  none,
}

/// What the row shows.
enum PhotoScanPhase {
  /// Nothing.
  idle,

  /// A scan is checking photos that had no verdict:
  /// [PhotoScanStatus.current] of [PhotoScanStatus.total].
  checking,

  /// No scan is checking, and [PhotoScanStatus.waitingCount] photos were
  /// let go unchecked.
  waiting,
}

/// An intake whose scans report to a [PhotoScanStatus]
/// (LibraryPhotoIntake). The app's catch-up reads it to hold one round
/// over its two parts (ui/background_glue.dart foregroundCatchUp).
abstract interface class ReportsPhotoScans {
  /// Null: nothing is reported (the background run, tests).
  PhotoScanStatus? get scanStatus;
}

/// One scan's hold on a [PhotoScanStatus]; [end] it when the scan is over.
class PhotoScan {
  PhotoScan._(this._status, {required this._untilEnd});

  final PhotoScanStatus _status;
  final bool _untilEnd;
  bool _ended = false;

  /// A second call does nothing.
  void end() {
    if (_ended) return;
    _ended = true;
    _status._end(heldRow: _untilEnd);
  }
}

/// A photo let go unchecked: why ([AnalysisErrorKind.none]: no reason to
/// give), and the hash its turn read (null: none), which is how its ledger
/// row is found. One per let-go: a lookup begun for one is not taken for
/// the next ([PhotoScanStatus.recheckWaiting]).
class _Waiting {
  _Waiting(this.kind, this.hash);

  final AnalysisErrorKind kind;
  final String? hash;
}

class PhotoScanStatus extends ChangeNotifier {
  /// [ledgerStatus]: the status of the ledger row of a photo hash (null:
  /// no row), read by [recheckWaiting]. Null: nothing is looked up.
  ///
  /// [resting]: why the scan rests now, while it does (scan_wait.dart: the
  /// AI service could not answer). The photos it leaves unread wait like
  /// the ones that were refused.
  ///
  /// [held]: why no photo is sent until something changes, while that is so
  /// (AppSettings.autoScanHeldKind: the daily limit, a refused key, an
  /// empty balance). The photos wait as in a rest, but for this reason,
  /// whatever they were let go for, and a Retry could do nothing
  /// ([canRetry]).
  ///
  /// [settledIds]: those of some library ids whose photo is known to have a
  /// verdict (NearCopyStore.settledAssetIds). The scan leaves them out of
  /// the photos it says look unchecked.
  ///
  /// [watching]: whether Watch Camera Roll is on. While it is, a [held] scan
  /// is worth a word even when no photo is known to wait ([paused]): a pause
  /// met before the app was opened keeps the scan from looking at all. Null:
  /// never.
  PhotoScanStatus(
      {this.ledgerStatus,
      this.resting,
      this.held,
      this.settledIds,
      this.watching});

  final Future<IngestionStatus?> Function(String hash)? ledgerStatus;
  final AnalysisErrorKind? Function()? resting;
  final AnalysisErrorKind? Function()? held;
  final Future<Set<String>> Function(List<String> assetIds)? settledIds;
  final bool Function()? watching;

  /// Scans running now. They nest: the catch-up holds one around the
  /// window scan and the late-import pass, and a scan the live watcher
  /// starts for a new photo runs beside it.
  int _scans = 0;

  /// Of them, those begun with untilEnd.
  int _holdingRow = 0;

  /// About to be read and, as far as the scan could tell, unchecked.
  final Set<String> _expected = <String>{};

  /// Being analyzed now.
  String? _checking;

  /// Finished since this round began: a verdict, or let go waiting. A
  /// round runs from the first scan's start to the last one's end.
  final Set<String> _done = <String>{};

  /// This round met a photo that had no verdict: the row may show.
  bool _found = false;

  /// Let go unchecked, oldest first. Kept across rounds until a scan of the
  /// whole window takes them up again, or a verdict settles them: one this
  /// engine's pipeline reaches, or one reached elsewhere ([settled],
  /// [recheckWaiting]).
  final Map<String, _Waiting> _waiting = <String, _Waiting>{};

  /// Since [reset], until the next scan begins: the photo still in flight
  /// then is not this row's to report any more. The watcher begins none
  /// for a scan the switch-off itself has ended (LibraryPhotoIntake.stop).
  bool _switchedOff = false;

  bool get _busy =>
      _checking != null ||
      (_scans > 0 &&
          (_expected.isNotEmpty || (_holdingRow > 0 && _done.isNotEmpty)));

  PhotoScanPhase get phase {
    if (_found && _busy) return PhotoScanPhase.checking;
    if (_waiting.isNotEmpty) return PhotoScanPhase.waiting;
    return PhotoScanPhase.idle;
  }

  /// While [PhotoScanPhase.checking]: how many photos this round checks,
  /// as far as is known, and which of them is being checked (from 1; the
  /// last one while a scan that holds the row has none left on its list).
  int get total =>
      _done.length + (_checking != null ? 1 : 0) + _expected.length;
  int get current => math.max(1, math.min(_done.length + 1, total));

  /// How many photos the round (the one running, or the last one) has
  /// given a verdict; those let go waiting are not among them.
  int get checkedCount =>
      _done.where((id) => !_waiting.containsKey(id)).length;

  /// The photos let go unchecked that no scan has taken up again.
  int get waitingCount => _waiting.length;

  /// Whether a scan could send them now.
  bool get canRetry => held?.call() == null;

  /// The photos from before the look-back window that no scan sends by
  /// itself (catch_up_reach.dart); null: none. The app's catch-up sets it
  /// (ui/background_glue.dart). The row says it while it has nothing else
  /// to say.
  UncheckedPhotos? get unchecked => _unchecked;
  UncheckedPhotos? _unchecked;
  set unchecked(UncheckedPhotos? value) => _update(() => _unchecked = value);

  /// The app may not read every photo of the library, while Watch Camera
  /// Roll is on: photos taken now are never logged. Set from what the phone
  /// says when the watcher starts and at each return to the app; [reset]
  /// clears it.
  bool get blind => _blind && _watching;
  bool _blind = false;
  set blind(bool value) => _update(() => _blind = value);

  /// Watch Camera Roll is on and something holds every photo ([held]).
  bool get paused => _watching && !canRetry;

  bool get _watching => watching?.call() ?? false;

  /// Why they wait: what holds them all now ([held]), else why the newest
  /// of them that has a reason was let go; null when there is none to give.
  AnalysisErrorKind? get waitingKind {
    final holding = held?.call();
    if (holding != null) {
      return holding == AnalysisErrorKind.none ? null : holding;
    }
    AnalysisErrorKind? newest;
    for (final waiting in _waiting.values) {
      if (waiting.kind != AnalysisErrorKind.none) newest = waiting.kind;
    }
    return newest;
  }

  /// What the row shows now: records and enum values compare by value.
  Object get _shown => switch (phase) {
        PhotoScanPhase.idle => (
            PhotoScanPhase.idle,
            unchecked,
            blind,
            paused ? held?.call() : null
          ),
        PhotoScanPhase.checking => (PhotoScanPhase.checking, current, total),
        PhotoScanPhase.waiting =>
          (PhotoScanPhase.waiting, waitingCount, waitingKind, canRetry),
      };

  /// What the listeners were told last. A pause begins and ends outside of
  /// this object ([held]).
  Object _told = (PhotoScanPhase.idle, null, false, null);

  /// Runs [change], then tells the listeners if what the row shows moved.
  void _update(void Function() change) {
    change();
    refresh();
  }

  /// Tells the listeners if what the row shows moved since they were told:
  /// the settings changed, say.
  void refresh() {
    final shown = _shown;
    if (shown == _told) return;
    _told = shown;
    notifyListeners();
  }

  /// A scan starts. [expected]: the ids of the photos it is about to read
  /// that look unchecked (never one this session already gave a verdict,
  /// nor one a meal names).
  ///
  /// [wholeWindow]: the scan lists the whole lookback window, so every
  /// photo still waiting is either among [expected] or no longer there to
  /// check (deleted, logged since, out of the window). The listed ones are
  /// taken up again, and the row goes straight from "not checked yet" to
  /// "checking"; the others are forgotten.
  ///
  /// [untilEnd]: once this round has checked a photo, the row stays, on
  /// its last count, until this scan ends, even while nothing is left on
  /// any list. The app's catch-up holds one such scan around its two parts
  /// (ui/background_glue.dart foregroundCatchUp): after the last photo it
  /// expected, the window scan still walks the older photos, and the
  /// late-import pass first reads the library's change history before it
  /// can list anything. Without it the row went away after that last
  /// photo and came back for each photo found later.
  ///
  /// The photos still waiting are looked up again ([recheckWaiting]): a
  /// verdict reached elsewhere since is found as the next scan begins,
  /// even one that changed no meal (not food).
  PhotoScan begin(
      {Iterable<String> expected = const <String>[],
      bool wholeWindow = false,
      bool untilEnd = false}) {
    _update(() {
      _switchedOff = false;
      if (_scans == 0) {
        _done.clear();
        _expected.clear();
        _found = false;
      }
      _scans++;
      final listed = <String>{
        for (final id in expected)
          if (id.isNotEmpty) id,
      };
      if (wholeWindow) {
        for (final id in _waiting.keys) {
          if (!listed.contains(id)) continue;
          _done.remove(id);
          _found = true;
        }
        _waiting.clear();
      }
      for (final id in listed) {
        if (id == _checking || _done.contains(id)) continue;
        _expected.add(id);
      }
      if (untilEnd) _holdingRow++;
    });
    unawaited(recheckWaiting());
    return PhotoScan._(this, untilEnd: untilEnd);
  }

  void _end({required bool heldRow}) {
    _update(() {
      if (heldRow && _holdingRow > 0) _holdingRow--;
      if (_scans > 0) _scans--;
      // What no scan reached stays unchecked, and the next scan lists it
      // again: nothing is promised for it here.
      if (_scans == 0) _expected.clear();
    });
  }

  /// A scan is done with [id] without a verdict of its own: read before,
  /// left unread (the app went to the background, or the scan rests or is
  /// paused), unreadable, too big. While it rests ([resting]) or is paused
  /// ([held]) the photo waits with those that were sent and refused; the
  /// estimate alone, after a launch say, brings no row up here either.
  void passed(String id) {
    if (!_expected.contains(id)) return;
    final kind = held?.call() ?? resting?.call();
    if (kind != null && (_found || _waiting.isNotEmpty)) {
      finished(id, ScanVerdict.waiting, kind: kind);
      return;
    }
    _update(() => _expected.remove(id));
  }

  /// The pipeline is about to send [id]: it had no verdict.
  void checking(String id) {
    if (id.isEmpty || _switchedOff) return;
    _update(() {
      _found = true;
      _checking = id;
      _expected.remove(id);
      _waiting.remove(id);
      _done.remove(id);
    });
  }

  /// [id]'s turn ended with [verdict]. [kind]: why a
  /// [ScanVerdict.waiting] photo was let go ([AnalysisErrorKind.none] or
  /// null: no reason to give). [hash]: the photo's ledger hash, when its
  /// turn read one, for [recheckWaiting].
  ///
  /// A photo let go for the very reason that holds every photo now ([held])
  /// is the one that met the pause: it waits like the ones left unread.
  void finished(String id, ScanVerdict verdict,
      {AnalysisErrorKind? kind, String? hash}) {
    if (id.isEmpty || _switchedOff) return;
    if (verdict == ScanVerdict.none &&
        kind != null &&
        kind != AnalysisErrorKind.none &&
        kind == held?.call()) {
      verdict = ScanVerdict.waiting;
    }
    _update(() {
      _expected.remove(id);
      if (_checking == id) _checking = null;
      _waiting.remove(id);
      switch (verdict) {
        case ScanVerdict.checked:
          _found = true;
          _done.add(id);
        case ScanVerdict.waiting:
          _found = true;
          _done.add(id);
          _waiting[id] = _Waiting(kind ?? AnalysisErrorKind.none,
              hash == null || hash.isEmpty ? null : hash);
        case ScanVerdict.none:
          break;
      }
    });
  }

  /// [id] got its verdict some other way (the user picked the photo in the
  /// add flow or logged it from Photo Coverage, or the ledger says another
  /// run gave it one: [recheckWaiting]): no scan has it left to check, and
  /// it waits no longer.
  void settled(String id) {
    if (!_expected.contains(id) && !_waiting.containsKey(id)) return;
    _update(() {
      _expected.remove(id);
      _waiting.remove(id);
    });
  }

  /// Looks each waiting photo up in the ledger ([ledgerStatus]) by the hash
  /// its turn read, and settles ([settled]) those whose row holds a verdict
  /// now: a meal, not food or leftovers deducted ('skipped'), a failure
  /// kept, a meal deleted since. Another run reached it, such as the
  /// background run that held the photo when this engine's scan met it
  /// (h1212 race-3), or the user did. The meals would not tell: a leftover
  /// cut changes the meal it cut, and 'not food' changes none.
  ///
  /// A row another run still holds, a released one, a photo whose hash is
  /// not known and a lookup that fails all keep it waiting, and so does a
  /// photo taken up again meanwhile: its own turn says how it ends. Never
  /// throws.
  ///
  /// A pause that has begun or ended by itself since ([held]) is told here
  /// too.
  Future<void> recheckWaiting() async {
    refresh();
    final lookup = ledgerStatus;
    if (lookup == null) return;
    final known = [
      for (final MapEntry(key: id, value: waiting) in _waiting.entries)
        if (waiting.hash case final hash?) (id, hash, waiting),
    ];
    for (final (id, hash, waiting) in known) {
      try {
        final verdict = switch (await lookup(hash)) {
          IngestionStatus.saved ||
          IngestionStatus.skipped ||
          IngestionStatus.failed ||
          IngestionStatus.deleted =>
            true,
          IngestionStatus.processing || null => false,
        };
        if (verdict && identical(_waiting[id], waiting)) settled(id);
      } catch (_) {
        // Not known: it waits, as it did before the lookup.
      }
    }
  }

  /// Forgets everything shown (Watch Camera Roll was switched off). Scans
  /// still running end as they would have, and the photo in flight, if
  /// any, ends unreported.
  void reset() {
    _update(() {
      _switchedOff = true;
      _expected.clear();
      _done.clear();
      _waiting.clear();
      _unchecked = null;
      _blind = false;
      _checking = null;
      _found = false;
    });
  }
}
