/// The automatic photo scan's rest while the AI service cannot answer.
///
/// A photo that ends in "not now" (the service is busy, over its limit,
/// failing or out of reach) is let go unchecked and offered again later.
/// When the service cannot answer one photo it will hardly answer the next,
/// and each costs its own upload, up to three times. So two of them in a
/// row end the round: the others are left unread, and the next round waits
/// 5 minutes, then 10, 20 and at most 30 while nothing is answered, or
/// until the time the service named itself (its Retry-After header).
///
/// Nothing is lost or marked failed: a photo left unread has no ledger row,
/// and the next round offers the photos in the same order.
///
/// What ends a wait early: an answer about any photo, an edit of the AI
/// service's settings, Retry on Today, and switching Watch Camera Roll on.
/// Photos the user adds never ask for it.
///
/// How long it can hold a photo back: [ScanWait.longest] with the app open,
/// which looks again by itself when the wait is over ([LookAgainTimer]).
/// Opening the app shortens a wait nobody named to [ScanWait.firstStep]
/// after the last refusal, and a background run is not held by one at all,
/// as it may be the last run for hours ([ScanWait.forVisit]). A wait the
/// service named holds both: until then it refuses every photo.
///
/// Two photos the service can never answer for must not hold up the ones
/// behind them. A round asks about the oldest photo first; when that one is
/// refused again, the ones refused in earlier rounds leave the round's
/// second try to a photo not asked about yet ([ScanWait.passesOver]).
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
      this.first,
      this.asked = const <String>[],
      this.refusedAt,
      this.nextAt,
      this.namedUntil});

  /// Nothing noted: every photo is asked about.
  static const none = ScanWait._();

  static const firstStep = Duration(minutes: 5);
  static const longest = Duration(minutes: 30);
  static const _steps = [
    firstStep,
    Duration(minutes: 10),
    Duration(minutes: 20),
    longest,
  ];

  /// A shorter time named by the service counts as this one.
  static const shortest = Duration(minutes: 1);

  /// After this long without a refusal the waits start at [firstStep]
  /// again.
  static const _forgetAfter = Duration(hours: 2);

  /// Longer than the photos of one round are apart.
  static const _sameRound = Duration(minutes: 2);

  static const _maxAsked = 100;

  /// The AI settings (AppSettings.credentialRevision) it was noted under.
  final int revision;

  /// Why the last photo could not be answered.
  final AnalysisErrorKind kind;

  /// Two photos in a row were refused: the round is over ([holds]).
  final bool over;

  /// How many rounds ended that way since the last answer.
  final int rounds;

  /// The one photo refused so far in this round.
  final String? first;

  /// The photos refused in the rounds before, since the last answer.
  final List<String> asked;

  /// When the last photo was refused.
  final DateTime? refusedAt;

  /// When the open app looks again by itself; null: at its next occasion.
  final DateTime? nextAt;

  /// Until when the service asked to be left alone, within [shortest] and
  /// [longest]; null: it did not say.
  final DateTime? namedUntil;

  /// Whether automatic photos are left unread at [now]. Never for a time
  /// further ahead than [longest]: the clock was set back since.
  bool holds(DateTime now) {
    final end = nextAt;
    return over &&
        end != null &&
        now.isBefore(end) &&
        !end.isAfter(now.add(longest));
  }

  /// Whether the photo [id] leaves its turn at [now] to one not asked about
  /// yet.
  bool passesOver(String id, DateTime now) {
    final last = refusedAt;
    return first != null &&
        first != id &&
        asked.contains(id) &&
        last != null &&
        now.difference(last).abs() < _sameRound;
  }

  /// The photo [id] ended in "not now" at [now], sent under the AI settings
  /// [revision]. [named]: how long the service asked to wait, if it did.
  ScanWait refused(String id, AnalysisErrorKind kind, DateTime now,
      {required int revision, Duration? named}) {
    final was = this.revision == revision ? this : none;
    final last = was.refusedAt;
    final forgotten = last == null ||
        now.isBefore(last) ||
        now.difference(last) > _forgetAfter;
    final before = forgotten ? null : was.first;
    // Two photos, not one that every scan meets again.
    final second = before != null && before != id;
    // Met again with nobody else to ask in between: those it was passed
    // over for get their turn now.
    final asked = second
        ? _newest([...was.asked, before, id])
        : before == id
            ? const <String>[]
            : was.asked;
    final ended = (forgotten ? 0 : was.rounds) + (second ? 1 : 0);
    if (!second && asked.isEmpty) {
      // One photo let go, as ever: the next scan offers it again.
      return ScanWait._(
          revision: revision,
          kind: kind,
          rounds: ended,
          first: id,
          refusedAt: now);
    }
    final step = _steps[min(second ? ended : ended + 1, _steps.length) - 1];
    final asks = named == null
        ? Duration.zero
        : named < shortest
            ? shortest
            : named > longest
                ? longest
                : named;
    final wait = asks > step || (asks > Duration.zero && ended <= 1)
        ? asks
        : step;
    return ScanWait._(
        revision: revision,
        kind: kind,
        over: second,
        rounds: ended,
        first: second ? null : id,
        asked: asked,
        refusedAt: now,
        nextAt: now.add(wait),
        namedUntil: named == null ? null : now.add(asks));
  }

  /// The service answered about a photo at [now]: no wait any more. The
  /// photos let go before are looked for again: at once when the scan was
  /// resting (it was a photo of the user's own), in [firstStep] when this
  /// round passed some over.
  ScanWait answered(DateTime now) {
    ScanWait lookAt(DateTime at) => ScanWait._(revision: revision, nextAt: at);
    if (holds(now)) return lookAt(now);
    if (first != null && asked.isNotEmpty) return lookAt(now.add(firstStep));
    // That look is still to come: this is the next photo of the same round.
    if (!over && (nextAt?.isAfter(now) ?? false)) return this;
    return none;
  }

  /// The app was opened, or a [background] run starts, at [now]. A time the
  /// service named holds both. Without one the app is held for [firstStep]
  /// after the last refusal at most, and the run not at all. What is due by
  /// now is this visit's own look.
  ScanWait forVisit(DateTime now, {bool background = false}) {
    final end = nextAt;
    if (end == null) return this;
    var until = namedUntil ?? now;
    final soon = refusedAt?.add(firstStep);
    if (!background && soon != null && soon.isAfter(until)) until = soon;
    if (until.isAfter(end)) until = end;
    final due = !until.isAfter(now) || until.isAfter(now.add(longest));
    return ScanWait._(
        revision: revision,
        kind: kind,
        over: over && !due,
        rounds: rounds,
        first: first,
        asked: asked,
        refusedAt: refusedAt,
        nextAt: due ? null : until,
        namedUntil: due ? null : namedUntil);
  }

  static List<String> _newest(List<String> ids) {
    final once = {
      for (final id in ids)
        if (id.isNotEmpty) id,
    }.toList();
    return once.length <= _maxAsked
        ? once
        : once.sublist(once.length - _maxAsked);
  }

  /// For the preferences; null for [none].
  String? encode() => this == none
      ? null
      : jsonEncode({
          'revision': revision,
          'kind': kind.name,
          'over': over,
          'rounds': rounds,
          'first': ?first,
          'asked': asked,
          'refusedAt': ?refusedAt?.toUtc().toIso8601String(),
          'nextAt': ?nextAt?.toUtc().toIso8601String(),
          'namedUntil': ?namedUntil?.toUtc().toIso8601String(),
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
          first: map['first'] as String?,
          asked: [for (final id in map['asked'] as List) id as String],
          refusedAt: at('refusedAt'),
          nextAt: at('nextAt'),
          namedUntil: at('namedUntil'));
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
    if (next == null) return;
    var left = next.difference(clock());
    if (left.isNegative) left = Duration.zero;
    if (left > ScanWait.longest) left = ScanWait.longest;
    _timer = Timer(
        left, () => unawaited(look().then((_) {}, onError: (Object _) {})));
  }
}
