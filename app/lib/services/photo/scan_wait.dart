/// The automatic photo scan's rest while the AI service cannot answer.
///
/// A photo that ends in "not now" (the service is busy, over its limit,
/// failing or out of reach) is let go unchecked and offered again later.
/// When the service cannot answer one photo it will hardly answer the next,
/// and each costs its own upload, up to three times. So three of them in a
/// row end the round, or two when the service named a time to come back for
/// both (its Retry-After header, a minute or more). The others are left
/// unread, and the open app looks again after 1 minute, then 5, 10, 20 and
/// at most 30 while nothing is answered, but not before the time the
/// service named.
///
/// Nothing is lost or marked failed: a photo left unread has no ledger row,
/// and the next round offers the photos in the same order.
///
/// How long it can hold a photo back: [ScanWait.longest], and only while
/// the app stays open, which looks again by itself ([LookAgainTimer]).
/// Opening the app, a return to it and a background run always start a
/// round, whatever was refused before: the connection may be back, and the
/// next visit or run can be hours away ([ScanWait.forVisit]). Only a time
/// the service named holds them too: until then it refuses every photo.
///
/// What ends a wait early: an answer about any photo, an edit of the AI
/// service's settings, a new Claude sign-in of the own server, Retry on
/// Today, and switching Watch Camera Roll on. Photos the user adds never
/// ask for it.
///
/// Photos the service can never answer for must not hold up the ones behind
/// them. The last try of a round goes to the oldest photo that was not
/// refused in two rounds already ([ScanWait.passesOver]), the tries before
/// it to the oldest ones; once it is answered the scan goes on in order. So
/// a photo loses its turn only while the service seems to be down.
///
/// One record in the preferences (AppSettings), read by the app and by the
/// background run.
library;

import 'dart:async' show Timer, unawaited;
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:math' show min;

import 'package:flutter/foundation.dart' show immutable;

import '../../core/outcome_kind.dart' show AnalysisErrorKind;

@immutable
class ScanWait {
  const ScanWait._(
      {this.revision = 0,
      this.kind = AnalysisErrorKind.none,
      this.over = false,
      this.rounds = 0,
      this.row = const <String>[],
      this.tries = const <String, int>{},
      this.refusedAt,
      this.nextAt,
      this.namedUntil,
      this.asked = false});

  /// Nothing noted: every photo is asked about.
  static const none = ScanWait._();

  /// The user asked for the photos to be looked at now, under the AI
  /// settings [revision]: no wait, and the first photo is one of the
  /// user's own for the own server ([asked]).
  const ScanWait.askedFor({required this.revision})
      : kind = AnalysisErrorKind.none,
        over = false,
        rounds = 0,
        row = const <String>[],
        tries = const <String, int>{},
        refusedAt = null,
        nextAt = null,
        namedUntil = null,
        asked = true;

  /// Nothing refused: the open app looks for photos at [at], under the AI
  /// settings [revision].
  const ScanWait.lookAt(DateTime at, {required this.revision})
      : kind = AnalysisErrorKind.none,
        over = false,
        rounds = 0,
        row = const <String>[],
        tries = const <String, int>{},
        refusedAt = null,
        nextAt = at,
        namedUntil = null,
        asked = false;

  static const firstStep = Duration(minutes: 1);
  static const longest = Duration(minutes: 30);
  static const _steps = [
    firstStep,
    Duration(minutes: 5),
    Duration(minutes: 10),
    Duration(minutes: 20),
    longest,
  ];

  /// So many photos refused in a row end a round.
  static const _inARow = 3;

  /// A photo refused in so many rounds leaves the last try to another one.
  static const _turns = 2;

  /// After this long without a refusal the waits start at [firstStep]
  /// again.
  static const _forgetAfter = Duration(hours: 2);

  /// Longer than the photos of one round are apart.
  static const _sameRound = Duration(minutes: 2);

  static const _maxTries = 100;

  /// The AI settings (AppSettings.credentialRevision) it was noted under.
  final int revision;

  /// Why the last photo could not be answered.
  final AnalysisErrorKind kind;

  /// The service refused enough photos: the round is over ([holds]).
  final bool over;

  /// How many rounds met two refusals in a row since the last answer.
  final int rounds;

  /// The photos refused in a row so far in this round.
  final List<String> row;

  /// In how many rounds each photo was refused since the last answer.
  final Map<String, int> tries;

  /// When the last photo was refused.
  final DateTime? refusedAt;

  /// When the open app looks again by itself; null: at its next occasion.
  final DateTime? nextAt;

  /// Until when the service asked to be left alone as it refused the last
  /// photo, [longest] at most; null: it did not, or for less than
  /// [firstStep].
  final DateTime? namedUntil;

  /// The user asked for this look: its first photo makes a real try at the
  /// own server too, which answers the scan's other photos out of what it
  /// remembers of a closed usage window.
  final bool asked;

  /// Whether automatic photos are left unread at [now]. Never for a time
  /// further ahead than [longest]: the clock was set back since.
  bool holds(DateTime now) {
    final end = nextAt;
    return over && end != null && _ahead(end, now);
  }

  static bool _ahead(DateTime at, DateTime now) =>
      at.isAfter(now) && !at.isAfter(now.add(longest));

  /// Whether the next photo is the last try of a round that [refused] so
  /// many photos: the third, or the second when the service named a time.
  static bool _lastTry(int refused, DateTime? namedUntil) =>
      refused == _inARow - 1 || (refused == 1 && namedUntil != null);

  /// Whether the photo [id] leaves its turn at [now], the last try of a
  /// round, to one that was refused in fewer rounds.
  bool passesOver(String id, DateTime now) {
    final last = refusedAt;
    return _lastTry(row.length, namedUntil) &&
        !row.contains(id) &&
        (tries[id] ?? 0) >= _turns &&
        last != null &&
        now.difference(last).abs() < _sameRound;
  }

  /// The photo [id] ended in "not now" at [now], sent under the AI settings
  /// [revision]. [named]: how long the service asked to wait, if it did.
  ScanWait refused(String id, AnalysisErrorKind kind, DateTime now,
      {required int revision, Duration? named}) {
    final last = refusedAt;
    final counts = this.revision == revision &&
        last != null &&
        !now.isBefore(last) &&
        now.difference(last) <= _forgetAfter;
    // A photo met again begins a new round.
    final was = !counts
        ? none
        : row.contains(id)
            ? _nextRound()
            : this;
    final inARow = [...was.row, id];
    final tries = _newest({
      for (final e in was.tries.entries)
        if (e.key != id) e.key: e.value,
      id: (was.tries[id] ?? 0) + 1,
    });
    final rounds = was.rounds + (inARow.length == 2 ? 1 : 0);
    // A shorter time than the first step ("busy, 5 seconds") holds nothing.
    final asks = named == null || named < firstStep
        ? null
        : named > longest
            ? longest
            : named;
    final until = asks == null ? null : now.add(asks);
    // Another photo is still to be looked for at that time.
    final planned = this.revision == revision ? nextAt : null;
    if (rounds == 0) {
      // One photo let go, as ever: the next scan offers it again.
      return ScanWait._(
          revision: revision,
          kind: kind,
          row: inARow,
          tries: tries,
          refusedAt: now,
          nextAt: planned != null && _ahead(planned, now) ? planned : null,
          namedUntil: until);
    }
    final over = inARow.length == _inARow ||
        (inARow.length == 2 && until != null && was.namedUntil != null);
    // Every photo left may be one that is passed over: then nobody takes
    // this round's last try, and the next round, where they get their turn
    // again, comes soon.
    final passed = tries.entries
        .any((e) => e.value >= _turns && !inARow.contains(e.key));
    final step = !over && _lastTry(inARow.length, until) && passed
        ? firstStep
        : _steps[
            min(inARow.length == 1 ? rounds + 1 : rounds, _steps.length) - 1];
    return ScanWait._(
        revision: revision,
        kind: kind,
        over: over,
        rounds: rounds,
        row: over ? const <String>[] : inARow,
        tries: tries,
        refusedAt: now,
        nextAt: now.add(asks != null && asks > step ? asks : step),
        namedUntil: until);
  }

  /// This record as a new round begins. When nobody took the last try of
  /// the round before, the photos it passed over get their turn again.
  ScanWait _nextRound() => ScanWait._(
      revision: revision,
      kind: kind,
      rounds: rounds,
      tries: _lastTry(row.length, namedUntil) ? const <String, int>{} : tries,
      refusedAt: refusedAt,
      nextAt: nextAt);

  /// The service answered about a photo at [now]: no wait any more. The
  /// photos let go before are looked for again: at once when the scan was
  /// resting (it was a photo of the user's own), in [firstStep] when this
  /// round let some go.
  ScanWait answered(DateTime now) {
    ScanWait lookAt(DateTime at) => ScanWait.lookAt(at, revision: revision);
    if (holds(now)) return lookAt(now);
    if (row.isNotEmpty && nextAt != null) return lookAt(now.add(firstStep));
    // That look is still to come: this is the next photo of the same round.
    if (!over && (nextAt?.isAfter(now) ?? false)) return this;
    return none;
  }

  /// The app was opened, the user came back to it, or a background run
  /// starts, at [now]: a new round. Only a time the service named holds it,
  /// and what else was planned is this visit's own look.
  ScanWait forVisit(DateTime now) {
    if (row.isEmpty && nextAt == null && !asked) return this;
    final until = namedUntil;
    final held = over && until != null && _ahead(until, now);
    final next = _nextRound();
    if (!held && rounds == 0 && next.tries.isEmpty) return none;
    return ScanWait._(
        revision: revision,
        kind: kind,
        over: held,
        rounds: rounds,
        tries: next.tries,
        refusedAt: refusedAt,
        nextAt: held ? until : null,
        namedUntil: held ? until : null);
  }

  /// The AI settings were edited at [now] and are [revision] from here on:
  /// what was refused under the old ones says nothing about them. A look
  /// that was planned is made [firstStep] after the last edit; not at once,
  /// as a key is saved while it is typed. The same when the edit lifted a
  /// pause ([liftedPause]): the photos that came meanwhile are waiting.
  ScanWait edited(DateTime now,
          {required int revision, bool liftedPause = false}) =>
      nextAt == null && !liftedPause
          ? none
          : ScanWait.lookAt(now.add(firstStep), revision: revision);

  /// The [_maxTries] photos refused last.
  static Map<String, int> _newest(Map<String, int> tries) =>
      tries.length <= _maxTries
          ? tries
          : Map.fromEntries(tries.entries.skip(tries.length - _maxTries));

  /// For the preferences; null for [none].
  String? encode() => this == none
      ? null
      : jsonEncode({
          'revision': revision,
          'kind': kind.name,
          'over': over,
          'rounds': rounds,
          'row': row,
          'tries': tries,
          'refusedAt': ?refusedAt?.toUtc().toIso8601String(),
          'nextAt': ?nextAt?.toUtc().toIso8601String(),
          'namedUntil': ?namedUntil?.toUtc().toIso8601String(),
          if (asked) 'asked': true,
        });

  /// [none] for anything [encode] did not write.
  static ScanWait decode(String? stored) {
    if (stored == null) return none;
    try {
      final map = jsonDecode(stored) as Map<String, dynamic>;
      DateTime? at(String key) =>
          DateTime.tryParse(map[key] as String? ?? '')?.toLocal();
      return ScanWait._(
          revision: map['revision'] as int,
          kind: AnalysisErrorKind.values.byName(map['kind'] as String),
          over: map['over'] as bool,
          rounds: map['rounds'] as int,
          row: [for (final id in map['row'] as List) id as String],
          tries: {
            for (final MapEntry(:key, :value) in (map['tries'] as Map).entries)
              key as String: value as int,
          },
          refusedAt: at('refusedAt'),
          nextAt: at('nextAt'),
          namedUntil: at('namedUntil'),
          asked: map['asked'] == true);
    } catch (_) {
      return none;
    }
  }
}

/// Starts the open app's next look for photos when a [ScanWait] says so.
class LookAgainTimer {
  LookAgainTimer(
      {required this.at, required this.look, this.clock = DateTime.now});

  /// [ScanWait.nextAt] as it stands.
  final DateTime? Function() at;

  /// The app's catch-up; it asks for itself whether it may run.
  final Future<void> Function() look;
  final DateTime Function() clock;

  DateTime? _armedFor;
  Timer? _timer;

  /// Called whenever [at] may have moved.
  void sync() {
    final next = at();
    if (next == _armedFor) return;
    _timer?.cancel();
    _armedFor = next;
    if (next != null) _arm(next);
  }

  void _arm(DateTime next) {
    var left = next.difference(clock());
    if (left.isNegative) left = Duration.zero;
    if (left > ScanWait.longest) left = ScanWait.longest;
    _timer = Timer(left, () {
      // The phone's clock was set back a little meanwhile: the scan would
      // find that it still rests, and nothing would start another look.
      if (ScanWait._ahead(next, clock())) {
        _arm(next);
        return;
      }
      unawaited(look().then((_) {}, onError: (Object _) {}));
    });
  }
}
