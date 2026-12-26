/// The photos picked on Recent photos (ui/screens/add_flow.dart), checked one
/// after another.
///
/// The app has one such line (ui/di.dart). It goes on when the screen is
/// closed, and a screen opened again finds it as it stands. A photo goes
/// through the app's one pipeline once the photo before it has its answer,
/// and its original is read only then: one original is in memory at a time.
///
/// The AI consent is the screen's question, asked before it adds a photo or
/// retries (ui/ai_consent.dart ensureAiConsent); the pipeline reads the
/// answer again at each photo's turn (photo_pipeline.dart AiSendGate).
///
/// Which photos are in line is kept on the phone, outside its backups, so that
/// a line the phone closed the app over goes on at the next start
/// ([PickedPhotoQueue.resume]).
library;

import 'dart:async' show Completer, Timer, scheduleMicrotask, unawaited;

import 'package:flutter/foundation.dart'
    show ChangeNotifier, VoidCallback, listEquals;

import '../core/coerce.dart' show isoDate;
import '../core/contracts.dart' show IntakePhoto;
import '../core/outcome_kind.dart' show AnalysisErrorKind;
import '../core/photo_marks.dart' show PhotoMark, PhotoMarkKind;
import '../services/analysis_keep_alive.dart';
import '../services/local_store.dart' show LocalNoBackupStore, pruneByTtl;
import '../services/photo/filename_dates.dart'
    show datedForPage, exifCapturedAt, validateCapturedAt;
import 'meal_reveal.dart' show MealReveal, revealForMeal;
import 'photo_pipeline.dart';
import 'services.dart' show ChosenPhoto, RecentAsset, SettingsStore;

/// What one picked photo came to.
class PickedPhotoAnswer {
  const PickedPhotoAnswer(this.asset, this.outcome, {this.photo});

  final RecentAsset asset;
  final PhotoOutcome outcome;

  /// The photo as it was handed in. Null when it was not even read, because
  /// nothing could be sent ([PickedPhotoQueue.settings]).
  final IntakePhoto? photo;
}

/// Where a photo of the line is.
enum PickedPhotoState {
  /// It has its turn.
  checking,

  /// It has its turn, but its original has not arrived yet, which takes long
  /// for one that is still in iCloud. Nothing of it has been sent, so it can
  /// be taken out of the line like one that waits.
  arriving,

  /// Its turn is still to come.
  waiting,

  /// The line ended at it ([PickedPhotoQueue.stopped]).
  stopped,
}

class _Picked {
  _Picked(this.asset,
      {required this.apart,
      required this.day,
      required this.onUnreadable,
      required this.since,
      this.sends = 0,
      this.resumed = false});

  final RecentAsset asset;
  final bool apart;
  final String? day;
  final VoidCallback onUnreadable;

  /// When it was picked, how many times it had its turn, and whether it comes
  /// from a line the app was closed over.
  final DateTime since;
  int sends;
  final bool resumed;

  /// The photo of its last turn, kept while the line stands still: Retry
  /// hands in the very same one and reads nothing again.
  IntakePhoto? photo;
}

/// What a line that was left standing still comes back with at the next start:
/// why it ended is not kept.
const PhotoOutcome notSentYetOutcome = PhotoOutcome(
    PhotoOutcomeKind.failed, 'not sent yet',
    retryable: true, reason: notSentYetReason);

/// Deletes the copies of [photos] once nothing needs them: at once those that
/// are not in [line], the others as they leave it. For a screen that closes;
/// before that, its user can ask for any of them again.
void deleteWhenDone(PickedPhotoQueue line, Iterable<ChosenPhoto> photos) {
  final kept = [...photos];
  late final VoidCallback look;
  look = () {
    kept.removeWhere((photo) {
      if (line.stateOf(photo.id) != null) return false;
      unawaited(photo.delete());
      return true;
    });
    if (kept.isEmpty) line.removeListener(look);
  };
  line.addListener(look);
  look();
}

class PickedPhotoQueue extends ChangeNotifier {
  PickedPhotoQueue({
    required this.loadOriginal,
    required this.process,
    required this.settings,
    this.announce,
    this.announceLine,
    this.sayUnreadable,
    this.keepAlive,
    this.store,
    this._clock = DateTime.now,
  });

  /// Where the line is kept; null: nowhere (tests).
  final LocalNoBackupStore? store;
  final DateTime Function() _clock;

  /// The document: `{photos: [{id, taken, picked, apart?, day?, sends,
  /// left?}]}`. [left]: the user has seen why the line ended.
  static const document = 'picked_photos';
  static const documentVersion = 1;

  /// How long a photo that waits is still checked at a start: a day, as a
  /// shared one is (ShareIntake.strandedMaxAge). Logged later, it would come
  /// as a surprise.
  static const keptFor = Duration(days: 1);

  /// A photo that had its turn this often without an answer is not kept any
  /// more: the app was closed each time, perhaps by the photo itself.
  static const maxSends = 3;

  final Future<IntakePhoto?> Function(RecentAsset asset) loadOriginal;

  /// The app's one pipeline (UiServices.processPhoto).
  final Future<PhotoOutcome> Function(IntakePhoto photo) process;

  /// Read before each photo: whether anything can be sent at all.
  final SettingsStore settings;

  /// Says an answer that no screen has taken (UiServices.announceOutcome).
  final void Function(PhotoOutcome outcome)? announce;

  /// Says what several photos came to that no screen has taken, once the
  /// line is over or has ended: one message each came for minutes, and hid
  /// that some meals had gone to another day. Null: each is said by itself.
  final void Function(PickedPhotoQueue line)? announceLine;

  /// Says that a photo from before the app was closed cannot be read, once the
  /// user has tapped Retry for it. At a start it goes without a word: it was
  /// deleted, most likely.
  final VoidCallback? sayUnreadable;

  /// How long the read of an original goes on before its photo can be taken
  /// out of the line ([PickedPhotoState.arriving]). An original that is on
  /// the phone is read sooner, and the second tap of a double tap does not
  /// take out what the first one picked.
  static const slowRead = Duration(seconds: 2);

  /// How long the line waits for an original. A download from iCloud that has
  /// stalled may never end, and the photos behind it wait as well: after this
  /// the line goes on without that photo, as when it cannot be read. It is
  /// enough for a photo of several MB on a slow connection.
  static const longestRead = Duration(minutes: 2);

  /// How long [retry] shows that the photo is checked, at least, before the
  /// line ends at it again. With no connection the try is over at once, and
  /// a Retry that changed nothing on the screen looked like a dead button.
  static const shortestRetry = Duration(milliseconds: 600);

  /// Android: a run is one request kept alive from its first photo to its
  /// last, as Photo Coverage's is (coverage_screen.dart). Between two photos,
  /// while the next original is read, nothing else would be in flight.
  final AnalysisKeepAlive? keepAlive;

  /// The photos without an answer, in the order they were picked.
  final List<_Picked> _line = [];
  bool _running = false;
  int _checked = 0;
  final Map<PhotoOutcomeKind, int> _came = {};

  /// The dates of the meals logged, and the answers no screen has taken that
  /// are still to be said ([_sayUnsaid]).
  final List<String?> _dates = [];
  final List<PhotoOutcome> _unsaid = [];

  /// No screen is there to show an answer.
  bool _away = true;
  PhotoOutcome? _last;
  MealReveal? _lastMeal;
  PickedPhotoAnswer? _stopped;
  bool Function(PickedPhotoAnswer answer)? _screen;

  /// Set while the original of the first photo in line is read; completing it
  /// ends the wait ([remove]). [_slow]: it takes longer than [slowRead].
  Completer<IntakePhoto?>? _reading;
  bool _slow = false;

  /// A photo has its turn: number [current] of [total].
  bool get checking => _line.isNotEmpty && _stopped == null;
  int get current => _checked + 1;
  int get total => _checked + _line.length;

  int _outside = 0;

  /// A photo that is not in the line is analyzed ([outside]).
  bool get checkingOutside => _outside > 0;

  /// Runs the analysis of a photo that does not go through the line: one of
  /// the system picker, which the grid cannot show. Today has a row for it
  /// all the same, once its screen was left.
  Future<T> outside<T>(Future<T> Function() run) async {
    _outside++;
    notifyListeners();
    try {
      return await run();
    } finally {
      _outside--;
      notifyListeners();
    }
  }

  /// How many photos of this line have an answer, the last answer among
  /// them, and the last meal that was logged or changed.
  int get checked => _checked;
  PhotoOutcome? get last => _last;

  /// How many of the [checked] photos came to [kind].
  int cameTo(PhotoOutcomeKind kind) => _came[kind] ?? 0;
  MealReveal? get lastMeal => _lastMeal;

  /// How many of the meals logged went to another day than today: a photo's
  /// meal goes to the day it was taken.
  int get savedEarlier {
    final today = isoDate(_clock());
    return _dates.where((date) => date != null && date != today).length;
  }

  /// The photo the line ended at, and why. The photos behind it are still in
  /// line: [retry] goes on. Null while it goes on, or when it is over.
  PickedPhotoAnswer? get stopped => _stopped;

  /// Why the photos are not sent, as things are now. Since the line ended at
  /// [stopped] the key can be gone, or the day's limit reached or over.
  PhotoOutcome? get whyNow {
    final ended = _stopped?.outcome;
    if (ended == null) return null;
    if (settings.canAnalyze) {
      return ended.errorKind == AnalysisErrorKind.quotaPaused
          ? notSentYetOutcome
          : ended;
    }
    final now = _notSendable();
    return now.errorKind == ended.errorKind ? ended : now;
  }

  /// The line stands still, and its screen has closed over it: Today has a row
  /// for its photos then, until they are sent again ([retry], or another
  /// photo is picked) or taken away ([takeAway]).
  bool get waitsOnToday => _stopped != null && _left;
  bool _left = false;

  /// The user has seen why it ended, before the screen closed: it waits for
  /// their Retry then, also at the next start. (They may have logged the meal
  /// in words by now.)
  bool _seen = false;

  /// How many photos of the line are without an answer.
  int get unanswered => _line.length;

  /// Null for a photo that is not in the line.
  PickedPhotoState? stateOf(String assetId) {
    final at = _placeInLine(assetId);
    if (at < 0) return null;
    if (_stopped == null && at == 0) {
      return _slow ? PickedPhotoState.arriving : PickedPhotoState.checking;
    }
    return _stopped?.asset.id == assetId
        ? PickedPhotoState.stopped
        : PickedPhotoState.waiting;
  }

  /// The number of a photo that is in the line, counted as [current] is.
  int placeOf(String assetId) => _checked + _placeInLine(assetId) + 1;

  int _placeInLine(String assetId) =>
      _line.indexWhere((p) => p.asset.id == assetId);

  /// Puts [asset] at the end of the line, and starts or restarts it.
  /// [apart]: as a meal of its own (IntakePhoto.separateMeal). [day]: the
  /// History page it was picked on, which can date it ([datedForPage]).
  /// [onUnreadable] is called at its turn when its original cannot be read;
  /// it is out of the line then.
  ///
  /// A line that had ended goes on without the photo it ended at: that one
  /// had its turn, and only [retry] gives it another. One that was not even
  /// read is still the first, and so is one that waits on Today
  /// ([waitsOnToday]): the row there would be gone without a word.
  void add(RecentAsset asset,
      {bool apart = false, String? day, required VoidCallback onUnreadable}) {
    if (_placeInLine(asset.id) >= 0) return;
    final ended = _stopped;
    if (ended == null) {
      if (_line.isEmpty) _forget(); // the last one was over
    } else if (ended.photo != null && !_left) {
      _line.removeWhere((p) => p.asset.id == ended.asset.id);
    }
    _line.add(_Picked(asset,
        apart: apart, day: day, onUnreadable: onUnreadable, since: _clock()));
    _goOn(again: false);
  }

  /// Takes a photo out of the line: one that is waiting, the one the line
  /// ended at, or one whose original takes long to arrive. Any other that has
  /// its turn stays.
  void remove(String assetId) {
    final state = stateOf(assetId);
    if (state == PickedPhotoState.checking) return;
    _line.removeWhere((p) => p.asset.id == assetId);
    if (_line.isEmpty) _stopped = null;
    if (_stopped == null) _left = _seen = false;
    if (state == PickedPhotoState.arriving) {
      _slow = false;
      _reading?.complete(); // the line goes on without it
    }
    notifyListeners();
  }

  /// Goes on after [stopped], with the photo that is first in line.
  void retry() => _goOn(again: true);

  void _goOn({required bool again}) {
    _stopped = null;
    _left = _seen = false;
    notifyListeners();
    if (_running || _line.isEmpty) return;
    _running = true;
    final keepAlive = this.keepAlive;
    Future<void> run() => _run(again: again);
    unawaited(keepAlive == null ? run() : keepAlive.guard(run));
  }

  /// Forgets a line that does not go on: the photos left in it, its count
  /// and its last answer.
  void clear() {
    if (checking) return;
    _line.clear();
    _forget();
    notifyListeners();
  }

  /// Puts a photo that was analyzed outside the line ([outside]) and could not
  /// be sent among those that wait on Today. Those that are being checked go
  /// first, and it goes along. For a screen that closes, or has closed.
  void keepWaiting(PickedPhotoAnswer answer) {
    final alone = _line.isEmpty;
    if (alone) _forget();
    _line.add(_Picked(answer.asset,
        apart: answer.photo?.separateMeal ?? false,
        day: null,
        onUnreadable: () {},
        since: _clock())
      ..photo = answer.photo);
    if (alone) {
      _stopped = answer;
      _left = _seen = true;
    }
    // As in [leave].
    scheduleMicrotask(notifyListeners);
  }

  /// Takes the photos that wait on Today out of the line, and gives back what
  /// puts them in again. Null while they do not wait there, and nothing to
  /// put back for a copy of Android's system picker: it is deleted at once.
  VoidCallback? takeAway() {
    final ended = _stopped;
    if (ended == null || !_left) return null;
    final photos = [
      for (final p in _line)
        if (p.asset is! ChosenPhoto) p
    ];
    final seen = _seen;
    clear();
    if (photos.isEmpty || ended.asset is ChosenPhoto) return null;
    return () {
      final waits = _line.isEmpty;
      if (waits) _forget();
      _line.addAll([
        for (final p in photos)
          if (_placeInLine(p.asset.id) < 0) p
      ]);
      if (waits) {
        _stopped = ended;
        _left = true;
        _seen = seen;
      }
      notifyListeners();
    };
  }

  /// Takes the photos that wait on Today and are in the log by now out of the
  /// line: the automatic scan has logged them meanwhile. [marks]:
  /// PhotoMarkStore.photoMarks.
  Future<void> dropLogged(
      Future<Map<String, PhotoMark>> Function(Map<String, DateTime> takenAtById)
          marks) async {
    if (!waitsOnToday) return;
    final Map<String, PhotoMark> known;
    try {
      known = await marks({
        for (final p in _line)
          if (!p.apart && p.asset is! ChosenPhoto) p.asset.id: p.asset.createdAt
      });
    } catch (_) {
      return; // the next change of the log looks again
    }
    if (!waitsOnToday) return;
    for (final MapEntry(key: id, value: mark) in known.entries) {
      if (mark.kind == PhotoMarkKind.logged && mark.mealId != null) remove(id);
    }
  }

  /// Puts the photos of a line the phone closed the app over back in line.
  /// For the start of the app; later calls do nothing.
  Future<void> resume() => _resumed ??= _resume();
  Future<void>? _resumed;

  Future<void> _resume() async {
    final store = this.store;
    if (store == null) return;
    final kept = (await store.read(document, version: documentVersion))['photos'];
    if (kept is! List) return;
    final photos = [
      for (final p in kept)
        if (p is Map) p.cast<String, Object?>()
    ];
    _written = const [('', 0, false)]; // whatever the line is now is written
    final before = _line.length;
    var seen = false;
    if (before == 0) _forget();
    for (final p in pruneByTtl(photos, 'picked', keptFor, now: _clock())) {
      final id = p['id'], sends = p['sends'], day = p['day'];
      final taken = DateTime.tryParse('${p['taken']}');
      if (id is! String || id.isEmpty || taken == null) continue;
      if (_placeInLine(id) >= 0) continue; // picked again already
      if (sends is int && sends >= maxSends) continue;
      // Behind a photo picked meanwhile: the first in line has its turn.
      _line.add(_Picked(RecentAsset(id, '', taken.toLocal()),
          apart: p['apart'] == true,
          day: day is String && DateTime.tryParse(day) != null ? day : null,
          onUnreadable: () {}, // deleted since, most likely
          since: DateTime.parse('${p['picked']}'),
          sends: sends is int ? sends : 0,
          resumed: true));
      seen = seen || p['left'] == true;
    }
    if (seen && before == 0 && _line.isNotEmpty) {
      // The user saw it end and has not tried again: nothing is sent before
      // they do.
      _stopped = PickedPhotoAnswer(_line.first.asset, notSentYetOutcome);
      _left = _seen = true;
      notifyListeners();
    } else if (_stopped == null) {
      _goOn(again: false);
    } else {
      notifyListeners();
    }
  }

  /// What was written last, by photo and turns, and [_seen].
  List<(String, int, bool)> _written = const [];
  Future<void> _writing = Future<void>.value();

  /// Writes the line where it has changed. A photo of Android's system picker
  /// is not in it: its copy goes with the app.
  Future<void> _keep() {
    final store = this.store;
    if (store == null) return _writing;
    return _writing = _writing.then((_) async {
      await resume(); // or the kept line would be written over
      final line = [
        for (final p in _line)
          if (p.asset is! ChosenPhoto) p
      ];
      final seen = _seen;
      final now = [for (final p in line) (p.asset.id, p.sends, seen)];
      if (listEquals(now, _written)) return;
      _written = now;
      if (line.isEmpty) {
        await store.delete(document);
        return;
      }
      await store.write(document, {
        'photos': [
          for (final p in line)
            {
              'id': p.asset.id,
              'taken': p.asset.createdAt.toUtc().toIso8601String(),
              'picked': p.since.toUtc().toIso8601String(),
              if (p.apart) 'apart': true,
              'day': ?p.day,
              'sends': p.sends,
              if (seen) 'left': true,
            }
        ],
      }, version: documentVersion);
    }).catchError((Object _) {}); // it goes on without
  }

  @override
  void notifyListeners() {
    super.notifyListeners();
    unawaited(_keep());
  }

  void _forget() {
    _checked = 0;
    _came.clear();
    _dates.clear();
    _unsaid.clear();
    _last = null;
    _lastMeal = null;
    _stopped = null;
    _left = _seen = false;
  }

  /// [screen] takes the answers from now on. It returns false when its user
  /// has left: the answer is then said in the app's snackbar ([announce]).
  void enter(bool Function(PickedPhotoAnswer answer) screen) {
    _screen = screen;
    _away = false;
  }

  /// [screen] is closed. A line that is going on does so, and one that ended
  /// early waits on Today ([waitsOnToday]); one that is over was on the screen
  /// for its user, and is dropped with it.
  void leave(bool Function(PickedPhotoAnswer answer) screen) {
    if (_screen != screen) return; // another one has come since
    _screen = null;
    _away = true;
    if (checking) return;
    if (_stopped != null) {
      _left = _seen = true;
    } else {
      _line.clear();
      _forget();
    }
    // In a moment: the screen says so while it is being taken down, and
    // Today under it, which shows the line too, cannot be built again then.
    scheduleMicrotask(notifyListeners);
  }

  Future<void> _run({required bool again}) async {
    final shown = Completer<void>();
    final showing = again ? Timer(shortestRetry, shown.complete) : null;
    // The first photo goes to the pipeline whatever the settings say: when
    // nothing can be sent, its answer names what is missing.
    var first = true;
    try {
      while (checking) {
        final picked = _line.first;
        final answer = first || settings.canAnalyze
            ? await _turnOf(picked)
            : PickedPhotoAnswer(picked.asset, _notSendable());
        // Taken out while its original was on the way.
        if (!_line.contains(picked)) continue;
        if (first && (showing?.isActive ?? false)) {
          if (answer != null && endsPhotoRun(answer.outcome)) {
            await shown.future;
          } else {
            showing!.cancel();
          }
        }
        first = false;
        if (answer == null) {
          _line.remove(picked);
          again && picked.resumed
              ? sayUnreadable?.call()
              : picked.onUnreadable();
        } else if (endsPhotoRun(answer.outcome)) {
          _stopped = answer;
          // The app is still there after it, so it does not count as a turn
          // the app was closed over: three starts without a connection would
          // give the photo up. The service's own error can be about the photo.
          if (answer.photo != null && // it had its turn
              answer.outcome.errorKind != AnalysisErrorKind.serverError) {
            picked.sends--;
          }
          // With no screen there the line stands still all the same, for Retry
          // on Today or on Recent photos, or the next start.
          _left = true;
          if (_tell(answer, unsent: _line.length - 1)) _left = false;
        } else {
          _line.remove(picked);
          _checked++;
          _came.update(answer.outcome.kind, (n) => n + 1, ifAbsent: () => 1);
          if (answer.outcome.kind == PhotoOutcomeKind.saved) {
            _dates.add(answer.outcome.mealDate);
          }
          _last = answer.outcome;
          _lastMeal = revealForMeal(answer.outcome) ?? _lastMeal;
          // Logged before the app was closed, and said then. "Duplicate" is
          // the same for a meal of the last minutes.
          if (!picked.resumed ||
              answer.outcome.kind != PhotoOutcomeKind.alreadyTracked &&
                  answer.outcome.kind != PhotoOutcomeKind.duplicate) {
            _tell(answer);
          }
        }
        notifyListeners();
      }
      // A screen that is there shows what the whole line came to.
      if (_away) _sayUnsaid();
    } finally {
      // Together with the last look at the line: a photo added after it
      // starts a run of its own.
      _running = false;
      showing?.cancel();
    }
    if (_screen == null && _stopped == null) clear();
    notifyListeners();
  }

  /// Null when the original cannot be read, and for a photo that was taken
  /// out of the line meanwhile: it is not sent.
  Future<PickedPhotoAnswer?> _turnOf(_Picked picked) async {
    var photo = picked.photo;
    if (photo == null) {
      photo = await _originalOf(picked.asset);
      if (photo == null || !_line.contains(picked)) return null;
      if (picked.apart) photo = photo.asSeparateMeal();
      // Its answer is given here, so the pipeline does not say it as well.
      photo = datedForPage(photo, picked.day).withCallerAnnouncing();
    }
    // Also one that waited behind the photo the line ended at, unread.
    if (picked.resumed || _clock().difference(picked.since) > _soon) {
      photo = _datedAsPicked(photo, picked);
    }
    picked.photo = photo;
    // Counted before it is sent: a photo that ends the app is not sent again
    // at every start.
    picked.sends++;
    if (store != null) await _keep();
    return PickedPhotoAnswer(picked.asset, await process(photo), photo: photo);
  }

  /// A Retry within this time hands in the very same photo.
  static const _soon = Duration(minutes: 5);

  /// One with no usable date is logged for the moment it is handed in: for the
  /// user that was when they picked it, not the start that goes on, nor a Retry
  /// hours later. The camera's own date is the pipeline's to read, and comes
  /// first.
  IntakePhoto _datedAsPicked(IntakePhoto photo, _Picked picked) {
    if (photo.capturedAt != null) return photo;
    final now = DateTime.now();
    final then = validateCapturedAt(picked.since.toLocal(), now: now);
    return then == null ||
            validateCapturedAt(exifCapturedAt(photo.bytes), now: now) != null
        ? photo
        : photo.withCapturedAt(then);
  }

  /// Null when it cannot be read, does not arrive within [longestRead], or
  /// is not wanted any more ([remove]).
  Future<IntakePhoto?> _originalOf(RecentAsset asset) async {
    final unwanted = _reading = Completer<IntakePhoto?>();
    final slow = Timer(slowRead, () {
      _slow = true;
      notifyListeners();
    });
    try {
      final original =
          asset is ChosenPhoto ? asset.read() : loadOriginal(asset);
      return await Future.any([original, unwanted.future])
          .timeout(longestRead);
    } catch (_) {
      return null;
    } finally {
      slow.cancel();
      _slow = false;
      _reading = null;
    }
  }

  /// What the pipeline would answer a photo while nothing can be sent (no
  /// key, or the day's quota used up). It is not asked: it would take the
  /// photo's row in the ledger and let it go again, and an earlier verdict
  /// in that row would be gone.
  PhotoOutcome _notSendable() => PhotoOutcome(PhotoOutcomeKind.failed, '',
      retryable: true,
      errorKind: settings.apiKey.trim().isNotEmpty
          ? AnalysisErrorKind.quotaPaused
          : settings.provider == 'server'
              ? AnalysisErrorKind.noServerKey
              : AnalysisErrorKind.noApiKey);

  /// Gives [answer] to the screen, or says it where the user is now: false
  /// then. [unsent]: how many photos behind it wait with it.
  bool _tell(PickedPhotoAnswer answer, {int unsent = 0}) {
    if (_screen?.call(answer) ?? false) return true;
    _away = true;
    if (announceLine != null && !endsPhotoRun(answer.outcome)) {
      _unsaid.add(answer.outcome); // at the end of the line
      return false;
    }
    _sayUnsaid();
    _say(answer.outcome, unsent: unsent);
    return false;
  }

  void _say(PhotoOutcome outcome, {int unsent = 0}) {
    try {
      announce?.call(pickedOutcomeToSay(outcome,
          unsent: unsent, waits: waitsOnToday));
    } catch (_) {}
  }

  /// A single answer in its own words, several by what the line came to.
  void _sayUnsaid() {
    final unsaid = [..._unsaid];
    _unsaid.clear();
    if (unsaid.length == 1) return _say(unsaid.single);
    if (unsaid.isEmpty) return;
    try {
      announceLine?.call(this);
    } catch (_) {}
  }
}
