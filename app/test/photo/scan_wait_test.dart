// The automatic scan's rest while the AI service cannot answer
// (services/photo/scan_wait.dart), on a clock the test sets: when a round
// ends, how long the next one waits, what ends the wait, and that no photo
// is held longer than the rule says or left out for good.
import 'dart:math';

import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/services/photo/scan_wait.dart';
import 'package:flutter_test/flutter_test.dart';

final _noon = DateTime(2026, 5, 4, 12);
DateTime _at(int minutes) => _noon.add(Duration(minutes: minutes));

ScanWait _refuse(ScanWait wait, String id, DateTime now,
        {int revision = 1, Duration? named}) =>
    wait.refused(id, AnalysisErrorKind.network, now,
        revision: revision, named: named);

/// Three photos refused at [now]: one round, over.
ScanWait _round(ScanWait wait, DateTime now) => ['a', 'b', 'c']
    .fold(wait, (wait, id) => _refuse(wait, id, now));

/// Two photos refused at [now] by a service that names how long to wait:
/// one round, over.
ScanWait _namedRound(ScanWait wait, DateTime now, Duration named) =>
    _refuse(_refuse(wait, 'a', now, named: named), 'b', now, named: named);

/// The round of a look at [now] over [waiting] (oldest first), as the
/// watcher and the photo pipeline run it: the ids asked about, in order.
/// Those [answers] says yes for leave the list. [named]: how long the
/// service asks to wait as it refuses the others.
(ScanWait, List<String>) _scan(ScanWait wait, List<String> waiting,
    bool Function(String id) answers, DateTime now,
    {Duration? Function()? named}) {
  final asked = <String>[];
  wait = wait.forVisit(now);
  for (final id in [...waiting]) {
    if (wait.holds(now)) break;
    if (wait.passesOver(id, now)) continue;
    asked.add(id);
    if (answers(id)) {
      waiting.remove(id);
      wait = wait.answered(now);
    } else {
      wait = _refuse(wait, id, now, named: named?.call());
    }
  }
  return (wait, asked);
}

/// How many of ten waiting photos are logged in a visit of [stay] whose
/// first [lost] have no connection. As measured on the real analyzers: a
/// photo is tried at once, after 5 and after 15 seconds, and an answer
/// takes 8. [ruled] false: every photo is asked about and nobody looks
/// again, as without this rule.
int _loggedInVisit(Duration lost, Duration stay, {bool ruled = true}) {
  final waiting = [for (var i = 0; i < 10; i++) 'p$i'];
  final back = _noon.add(lost), leaves = _noon.add(stay);
  var wait = ScanWait.none;
  var now = _noon;
  while (now.isBefore(leaves)) {
    wait = wait.forVisit(now);
    for (final id in [...waiting]) {
      if (!now.isBefore(leaves)) break;
      if (ruled && wait.holds(now)) break;
      if (ruled && wait.passesOver(id, now)) continue;
      final tries = [0, 5, 15].map((s) => now.add(Duration(seconds: s)));
      final reached = tries.where((at) => !at.isBefore(back)).firstOrNull;
      if (reached == null) {
        now = now.add(const Duration(seconds: 15));
        wait = _refuse(wait, id, now);
        continue;
      }
      now = reached.add(const Duration(seconds: 8));
      if (now.isAfter(leaves)) break;
      waiting.remove(id);
      wait = wait.answered(now);
    }
    final next = ruled ? wait.nextAt : null;
    if (next == null || !next.isAfter(now)) break;
    now = next; // the open app's own look
  }
  return 10 - waiting.length;
}

void main() {
  test('three photos refused in a row end the round; the open app looks again '
      'after 1, 5, 10, 20, then 30 minutes', () {
    var wait = ScanWait.none;
    var now = _noon;
    for (final minutes in [1, 5, 10, 20, 30, 30, 30]) {
      for (final id in ['a', 'b']) {
        wait = _refuse(wait, id, now);
        expect(wait.holds(now), isFalse, reason: 'after $id');
      }
      wait = _refuse(wait, 'c', now);
      expect(wait.holds(now), isTrue);
      expect(wait.kind, AnalysisErrorKind.network);
      final end = now.add(Duration(minutes: minutes));
      expect(wait.nextAt, end);
      expect(wait.holds(end.subtract(const Duration(seconds: 1))), isTrue);
      expect(wait.holds(end), isFalse);
      now = end;
    }
  });

  test('opening the app, a return to it and a background run are never held '
      'by a wait the service did not name', () {
    final waiting = ['p1', 'p2', 'p3', 'p4', 'p5'];
    var wait = ScanWait.none;
    // Refused for three hours, a visit every minute or so: each asks.
    for (var minute = 0; minute < 180; minute += 1) {
      final now = _at(minute);
      expect(wait.forVisit(now).nextAt, isNull,
          reason: 'the visit looks by itself');
      final (next, asked) = _scan(wait, waiting, (_) => false, now);
      expect(asked.length, inInclusiveRange(2, 3), reason: 'minute $minute');
      expect(asked.first, 'p1');
      wait = next;
    }
    // The connection is back a second later: all go out, in order.
    final back = _at(179).add(const Duration(seconds: 1));
    final (after, asked) = _scan(wait, waiting, (_) => true, back);
    expect(asked, ['p1', 'p2', 'p3', 'p4', 'p5']);
    expect(identical(after, ScanWait.none), isTrue);
  });

  test('a connection that is gone as the app is opened and comes back during '
      'the visit: at least as many photos are logged as without the rule', () {
    for (final (lost, stay, logged) in const [
      (Duration(seconds: 30), Duration(minutes: 2), 9),
      (Duration(seconds: 45), Duration(minutes: 2), 8),
      (Duration(minutes: 1), Duration(minutes: 4), 10),
      (Duration(minutes: 2), Duration(minutes: 4), 10),
    ]) {
      expect(_loggedInVisit(lost, stay), logged, reason: '$lost of $stay');
      expect(logged,
          greaterThanOrEqualTo(_loggedInVisit(lost, stay, ruled: false)));
    }
  });

  test('a time the service names ends the round at the second photo, and '
      'visits and runs wait for it, never over 30 minutes', () {
    for (final (named, minutes) in const [
      (Duration(minutes: 1), 1),
      (Duration(minutes: 12), 12),
      (Duration(hours: 3), 30),
    ]) {
      final wait = _namedRound(ScanWait.none, _noon, named);
      expect(wait.nextAt, _at(minutes));
      final visit = wait.forVisit(_noon);
      expect(visit.nextAt, _at(minutes));
      expect(visit.holds(_at(minutes).subtract(const Duration(seconds: 1))),
          isTrue);
      expect(wait.forVisit(_at(minutes)).nextAt, isNull);
    }
    // The service keeps naming a short time and refusing: the open app's
    // looks get rarer, and a visit still waits for that time only.
    const short = Duration(minutes: 1);
    var wait = _namedRound(ScanWait.none, _noon, short);
    wait = _namedRound(wait, _at(1), short);
    expect(wait.nextAt, _at(6));
    expect(wait.forVisit(_at(1)).nextAt, _at(2));
  });

  // The own server's "busy, 5 seconds": another phone's photo is with it.
  test('a time under a minute ends no round at the second photo and holds no '
      'visit', () {
    const busy = Duration(seconds: 5);
    var wait = _namedRound(ScanWait.none, _noon, busy);
    expect(wait.holds(_noon), isFalse);
    wait = _refuse(wait, 'c', _noon, named: busy);
    expect(wait.holds(_noon), isTrue);
    expect(wait.nextAt, _at(1));
    expect(wait.forVisit(_noon).holds(_noon), isFalse);
  });

  test('an answer or other AI settings end it, and the next wait is 1 minute '
      'again', () {
    var wait = _round(_round(ScanWait.none, _noon), _at(1));
    expect(wait.nextAt, _at(6));
    // A photo the user added was answered while the scan rests: the open
    // app looks for the waiting ones at once.
    final answered = wait.answered(_at(2));
    expect(answered.holds(_at(2)), isFalse);
    expect(answered.nextAt, _at(2));
    expect(_round(answered, _at(2)).nextAt, _at(3));
    // The first photo of the next round answered: nothing left to do.
    expect(identical(wait.answered(_at(6)), ScanWait.none), isTrue);
    for (final id in ['a', 'b', 'c']) {
      wait = _refuse(wait, id, _at(7), revision: 2);
    }
    expect(wait.nextAt, _at(8));
  });

  test('other AI settings: a look that was planned comes a minute after the '
      'last edit', () {
    final wait = _round(_round(ScanWait.none, _noon), _at(1));
    final typed = wait.edited(_at(2), revision: 2);
    expect(typed.holds(_at(2)), isFalse);
    expect(typed.nextAt, _at(3));
    final more = typed.edited(_at(2).add(const Duration(seconds: 30)),
        revision: 3);
    expect(more.nextAt, _at(3).add(const Duration(seconds: 30)));
    // One photo refused under the new settings: the look stays.
    final late = _at(3);
    expect(_refuse(more, 'a', late, revision: 3).nextAt, more.nextAt);
    // Nothing was planned: an edit starts nothing.
    expect(identical(ScanWait.none.edited(_at(2), revision: 2), ScanWait.none),
        isTrue);
  });

  test('one photo alone never begins a wait, however often a scan meets it',
      () {
    var wait = ScanWait.none;
    for (var minute = 0; minute < 200; minute += 7) {
      wait = _refuse(wait, 'a', _at(minute));
      expect(wait.holds(_at(minute)), isFalse);
      expect(wait.nextAt, isNull);
    }
    // And its many tries do not lengthen the first real wait.
    wait = _refuse(_refuse(wait, 'b', _at(197)), 'c', _at(197));
    expect(wait.nextAt, _at(198));
  });

  test('two photos alone: nothing else to hold, and the looks get rarer', () {
    var wait = ScanWait.none;
    var now = _noon;
    for (final minutes in [1, 5, 10, 20, 30, 30]) {
      final (next, asked) = _scan(wait, ['a', 'b'], (_) => false, now);
      expect(asked, ['a', 'b']);
      expect(next.holds(now), isFalse);
      expect(next.nextAt, now.add(Duration(minutes: minutes)));
      wait = next;
      now = next.nextAt!;
    }
  });

  test('hours later the waits start at 1 minute again', () {
    final wait = _round(_round(_round(ScanWait.none, _noon), _at(1)), _at(6));
    expect(wait.nextAt, _at(16));
    expect(_round(wait, _at(6 + 121)).nextAt, _at(6 + 121 + 1));
  });

  test('the service is back: every photo is asked about in the order they '
      'were taken, however long it was out', () {
    for (var outage = 1; outage < 25; outage++) {
      final waiting = [for (var i = 1; i <= 8; i++) 'photo$i'];
      final all = [...waiting];
      var wait = ScanWait.none;
      var now = _noon;
      for (var round = 0; round < outage; round++) {
        final (next, asked) = _scan(wait, waiting, (_) => false, now);
        expect(asked.take(2), ['photo1', 'photo2']);
        wait = next;
        now = next.nextAt!;
      }
      final (after, asked) = _scan(wait, waiting, (_) => true, now);
      expect(asked, all, reason: 'after $outage rounds');
      expect(identical(after, ScanWait.none), isTrue);
    }
  });

  // A plate and its leftovers: the leftovers must not be checked first.
  test('the first photos are refused again after an outage: the ones behind '
      'them still go in their order', () {
    for (final slow in const [
      ['slow1'],
      ['slow1', 'slow2'],
    ]) {
      final waiting = [...slow, 'plate', 'leftovers', 'dessert'];
      final all = [...waiting];
      var (wait, asked) = _scan(ScanWait.none, waiting, (_) => false, _noon);
      expect(asked, all.take(3));
      (wait, asked) =
          _scan(wait, waiting, (id) => !id.startsWith('slow'), _at(1));
      expect(asked, all);
      expect(waiting, slow);
    }
  });

  test('two photos that can never be answered hold up no other one: each '
      'visit logs what is new', () {
    for (final apart in const [Duration(hours: 1), Duration(hours: 3)]) {
      final waiting = ['bad1', 'bad2'];
      var wait = ScanWait.none;
      for (var visit = 0; visit < 6; visit++) {
        final now = _noon.add(apart * visit);
        waiting.addAll(['lunch$visit', 'tea$visit']);
        final (next, asked) =
            _scan(wait, waiting, (id) => !id.startsWith('bad'), now);
        expect(asked, ['bad1', 'bad2', 'lunch$visit', 'tea$visit']);
        // The refused ones are looked for once more while the app is open.
        expect(next.nextAt, now.add(const Duration(minutes: 1)));
        wait = next;
      }
    }
  });

  test('photos the service never answers for hold up none of the others, '
      'whether it names a time or not', () {
    final random = Random(7);
    for (var run = 0; run < 600; run++) {
      // Of three refusals, so many come with a time to wait.
      final names = run % 4;
      Duration? named() => random.nextInt(3) < names
          ? Duration(minutes: 1 + random.nextInt(40))
          : null;
      final count = 2 + random.nextInt(9);
      final all = [for (var i = 0; i < count; i++) 'p$i'];
      final bad = {
        for (final id in all)
          if (random.nextInt(3) > 0) id,
      };
      // Some rounds of a service that answers nobody come first.
      final outage = random.nextInt(4);
      final waiting = [...all];
      var wait = ScanWait.none;
      var now = _noon;
      for (var round = 0; round < outage + count * count; round++) {
        final (next, _) = _scan(wait, waiting,
            (id) => round >= outage && !bad.contains(id), now,
            named: named);
        wait = ScanWait.decode(next.encode());
        // The open app's own look, or a visit an hour later.
        final at = wait.nextAt;
        now = at != null && at.isAfter(now)
            ? at
            : now.add(const Duration(hours: 1));
      }
      expect(waiting, [for (final id in all) if (bad.contains(id)) id],
          reason: 'run $run: ${all.length} photos, never answered: $bad');
    }
  });

  test('whatever is refused, answered or named, no hold lasts over 30 '
      'minutes, and without a named time no visit is held', () {
    final random = Random(11);
    for (var run = 0; run < 200; run++) {
      var wait = ScanWait.none;
      var now = _noon;
      for (var step = 0; step < 40; step++) {
        now = now.add(Duration(seconds: random.nextInt(2400)));
        final named = random.nextInt(4) == 0
            ? Duration(seconds: random.nextInt(20000))
            : null;
        if (wait.holds(now) || random.nextInt(8) == 0) {
          if (random.nextInt(5) == 0) wait = wait.answered(now);
        } else {
          wait = _refuse(wait, 'p${random.nextInt(6)}', now, named: named);
          expect(wait.holds(now.add(const Duration(minutes: 30))), isFalse);
          if (named == null) {
            expect(wait.forVisit(now).holds(now), isFalse);
          }
        }
        wait = ScanWait.decode(wait.encode());
      }
    }
  });

  test('the user asks: no wait, and what follows starts afresh', () {
    const asked = ScanWait.askedFor(revision: 1);
    expect(asked.asked, isTrue);
    expect(asked.holds(_noon), isFalse);
    expect(ScanWait.decode(asked.encode()).asked, isTrue);
    expect(_refuse(asked, 'a', _noon).asked, isFalse);
    expect(identical(asked.answered(_noon), ScanWait.none), isTrue);
    expect(identical(asked.forVisit(_noon), ScanWait.none), isTrue);
  });

  test('a clock set back does not stretch a wait, and a record nobody can '
      'read is no wait', () {
    final wait = _round(ScanWait.none, _noon);
    final back = _noon.subtract(const Duration(days: 30));
    expect(wait.holds(back), isFalse);
    expect(wait.forVisit(back).nextAt, isNull);
    expect(_round(wait, back).nextAt, back.add(const Duration(minutes: 1)));
    for (final text in ['', '{', '[]', '{"revision":1}', '{"over":true}']) {
      expect(identical(ScanWait.decode(text), ScanWait.none), isTrue,
          reason: text);
    }
    expect(ScanWait.none.encode(), isNull);
    final read = ScanWait.decode(wait.encode());
    expect(read.encode(), wait.encode());
    expect(read.nextAt, wait.nextAt);
  });

  group('the open app\'s timer', () {
    late DateTime? at;
    late int looks;

    /// How far the phone's clock is behind the time that really passed.
    late Duration behind;
    late LookAgainTimer timer;

    void start(WidgetTester tester) {
      at = null;
      looks = 0;
      behind = Duration.zero;
      timer = LookAgainTimer(
          at: () => at,
          clock: () => _noon
              .add(tester.binding.clock.now().difference(DateTime.utc(2015)))
              .subtract(behind),
          look: () async => looks++);
    }

    DateTime inMinutes(int n) => timer.clock().add(Duration(minutes: n));

    testWidgets('looks again when the wait is over, and once', (tester) async {
      start(tester);
      timer.sync();
      await tester.pump(const Duration(hours: 1));
      expect(looks, 0, reason: 'nothing waits');

      at = inMinutes(10);
      timer.sync();
      timer.sync();
      await tester.pump(const Duration(minutes: 9));
      expect(looks, 0);
      await tester.pump(const Duration(minutes: 1));
      expect(looks, 1);
      timer.sync();
      await tester.pump(const Duration(hours: 1));
      expect(looks, 1, reason: 'the same wait again is no new one');

      at = inMinutes(30);
      timer.sync();
      at = inMinutes(5); // the service named a shorter time
      timer.sync();
      await tester.pump(const Duration(minutes: 5));
      expect(looks, 2);

      at = inMinutes(5);
      timer.sync();
      at = null; // Retry: the look is the user's
      timer.sync();
      await tester.pump(const Duration(hours: 1));
      expect(looks, 2);

      at = inMinutes(0); // answered meanwhile: at once
      timer.sync();
      await tester.pump(Duration.zero);
      expect(looks, 3);
    });

    testWidgets('a clock set back a little meanwhile only delays the look',
        (tester) async {
      start(tester);
      at = inMinutes(5);
      timer.sync();
      behind = const Duration(seconds: 1);
      await tester.pump(const Duration(minutes: 5));
      expect(looks, 0, reason: 'the scan still rests by this clock');
      await tester.pump(const Duration(seconds: 1));
      expect(looks, 1);
      // Set back by a day: the wait is over ([ScanWait.holds]).
      at = inMinutes(5);
      timer.sync();
      behind = const Duration(days: 1);
      await tester.pump(const Duration(minutes: 5));
      expect(looks, 2);
      await tester.pump(const Duration(hours: 3));
      expect(looks, 2);
    });
  });
}
