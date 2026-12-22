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

/// Two photos refused at [now]: one round, over.
ScanWait _round(ScanWait wait, DateTime now, {Duration? named}) =>
    _refuse(_refuse(wait, 'a', now, named: named), 'b', now, named: named);

/// One round over [waiting] (oldest first) at [now], as the watcher and the
/// photo pipeline run it: the ids asked about, in order. Those [answers]
/// says yes for leave the list.
(ScanWait, List<String>) _scan(ScanWait wait, List<String> waiting,
    bool Function(String id) answers, DateTime now) {
  final asked = <String>[];
  for (final id in [...waiting]) {
    if (wait.holds(now)) break;
    if (wait.passesOver(id, now)) continue;
    asked.add(id);
    if (answers(id)) {
      waiting.remove(id);
      wait = wait.answered(now);
    } else {
      wait = _refuse(wait, id, now);
    }
  }
  return (wait, asked);
}

void main() {
  test('two photos refused in a row end the round; the next waits 5, 10, 20, '
      'then 30 minutes', () {
    var wait = ScanWait.none;
    var now = _noon;
    for (final minutes in [5, 10, 20, 30, 30, 30]) {
      wait = _refuse(wait, 'a', now);
      expect(wait.holds(now), isFalse, reason: 'one photo ends no round');
      wait = _refuse(wait, 'b', now);
      expect(wait.holds(now), isTrue);
      expect(wait.kind, AnalysisErrorKind.network);
      final end = now.add(Duration(minutes: minutes));
      expect(wait.nextAt, end);
      expect(wait.holds(end.subtract(const Duration(seconds: 1))), isTrue);
      expect(wait.holds(end), isFalse);
      now = end;
    }
  });

  test('a visit is held 5 minutes after the last refusal, whatever the step; '
      'a background run not at all', () {
    var wait = ScanWait.none;
    var now = _noon;
    for (var round = 0; round < 6; round++) {
      wait = _round(wait, now);
      final early = wait.forVisit(now.add(const Duration(minutes: 2)));
      expect(early.nextAt, now.add(const Duration(minutes: 5)));
      expect(early.holds(now.add(const Duration(minutes: 4))), isTrue);
      final visit = now.add(const Duration(minutes: 5));
      expect(wait.forVisit(visit).holds(visit), isFalse);
      expect(wait.forVisit(visit).nextAt, isNull,
          reason: 'the visit looks by itself');
      expect(wait.forVisit(now, background: true).holds(now), isFalse,
          reason: 'it may be the last run for hours');
      now = now.add(const Duration(minutes: 30));
    }
    // The waits still grow after a visit that was refused again.
    wait = _round(_round(ScanWait.none, _noon).forVisit(_at(6)), _at(6));
    expect(wait.nextAt, _at(16));
  });

  test('a time the service names is waited for, by visits and runs too, '
      'never under 1 or over 30 minutes', () {
    for (final (named, minutes) in const [
      (Duration(seconds: 5), 1),
      (Duration(minutes: 12), 12),
      (Duration(hours: 3), 30),
    ]) {
      final wait = _round(ScanWait.none, _noon, named: named);
      expect(wait.nextAt, _at(minutes));
      expect(wait.forVisit(_noon).nextAt, _at(minutes));
      final run = wait.forVisit(_noon, background: true);
      expect(run.nextAt, _at(minutes));
      expect(run.holds(_at(minutes).subtract(const Duration(seconds: 1))),
          isTrue);
      expect(wait.forVisit(_at(minutes), background: true).nextAt, isNull);
    }
    // The service keeps naming a short time and refusing: the steps grow.
    var wait = _round(ScanWait.none, _noon, named: const Duration(seconds: 5));
    wait = _round(wait, _at(1), named: const Duration(seconds: 5));
    expect(wait.nextAt, _at(11));
    expect(wait.forVisit(_at(1)).nextAt, _at(6));
    expect(wait.forVisit(_at(1), background: true).nextAt, _at(2));
  });

  test('an answer or other AI settings end it, and the next wait is 5 minutes '
      'again', () {
    var wait = _round(_round(ScanWait.none, _noon), _at(5));
    expect(wait.nextAt, _at(15));
    // A photo the user added was answered while the scan rests: the open
    // app looks for the waiting ones at once.
    final answered = wait.answered(_at(6));
    expect(answered.holds(_at(6)), isFalse);
    expect(answered.nextAt, _at(6));
    expect(_round(answered, _at(6)).nextAt, _at(11));
    // The first photo of the next round answered: nothing left to do.
    expect(identical(wait.answered(_at(15)), ScanWait.none), isTrue);
    wait = _refuse(wait, 'a', _at(16), revision: 2);
    wait = _refuse(wait, 'b', _at(16), revision: 2);
    expect(wait.nextAt, _at(21));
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
    expect(_refuse(wait, 'b', _at(197)).nextAt, _at(202));
  });

  test('hours later the waits start at 5 minutes again', () {
    final wait = _round(_round(_round(ScanWait.none, _noon), _at(5)), _at(15));
    expect(wait.nextAt, _at(35));
    expect(_round(wait, _at(15 + 121)).nextAt, _at(15 + 121 + 5));
  });

  test('the service is back: every photo is asked about in the order they '
      'were taken', () {
    final waiting = [for (var i = 1; i <= 8; i++) 'photo$i'];
    final all = [...waiting];
    var wait = ScanWait.none;
    var now = _noon;
    for (var round = 0; round < 5; round++) {
      final (next, asked) = _scan(wait, waiting, (_) => false, now);
      expect(asked, hasLength(2));
      expect(asked.first, 'photo1');
      wait = next;
      now = next.nextAt!;
    }
    final (after, asked) = _scan(wait, waiting, (_) => true, now);
    expect(asked, all);
    expect(waiting, isEmpty);
    expect(identical(after, ScanWait.none), isTrue);
  });

  test('photos the service never answers for hold up none of the others', () {
    final random = Random(7);
    for (var run = 0; run < 300; run++) {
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
      for (var round = 0; round < outage + 2 * count; round++) {
        final (next, _) = _scan(wait, waiting,
            (id) => round >= outage && !bad.contains(id), now);
        wait = next;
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

  test('two photos that can never be answered delay the next one by one wait '
      'of 5 minutes', () {
    final waiting = ['bad1', 'bad2', 'good1', 'good2'];
    bool answers(String id) => id.startsWith('good');
    var (wait, asked) = _scan(ScanWait.none, waiting, answers, _noon);
    expect(asked, ['bad1', 'bad2']);
    expect(wait.nextAt, _at(5));
    (wait, asked) = _scan(wait, waiting, answers, _at(5));
    expect(asked, ['bad1', 'good1', 'good2']);
    // The one passed over gets its turn at the app's next look.
    expect(wait.nextAt, _at(10));
    (wait, asked) = _scan(wait, waiting, answers, _at(10));
    expect(asked, ['bad1', 'bad2']);
  });

  test('whatever is refused, answered or named, no hold lasts over 30 '
      'minutes; without a named time a visit waits 5 at most and a background '
      'run not at all', () {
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
            final visit = now.add(const Duration(minutes: 5));
            expect(wait.forVisit(visit).holds(visit), isFalse);
            expect(wait.forVisit(now, background: true).holds(now), isFalse);
          }
        }
        wait = ScanWait.decode(wait.encode());
      }
    }
  });

  test('a clock set back does not stretch a wait, and a record nobody can '
      'read is no wait', () {
    final wait = _round(ScanWait.none, _noon);
    final back = _noon.subtract(const Duration(days: 30));
    expect(wait.holds(back), isFalse);
    expect(wait.forVisit(back).nextAt, isNull);
    expect(_round(wait, back).nextAt, back.add(const Duration(minutes: 5)));
    for (final text in ['', '{', '[]', '{"revision":1}', '{"over":true}']) {
      expect(identical(ScanWait.decode(text), ScanWait.none), isTrue,
          reason: text);
    }
    expect(ScanWait.none.encode(), isNull);
    final read = ScanWait.decode(wait.encode());
    expect(read.encode(), wait.encode());
    expect(read.nextAt, wait.nextAt);
  });

  testWidgets('the open app looks again when the wait is over, and once',
      (tester) async {
    DateTime? at;
    var looks = 0;
    final timer = LookAgainTimer(
        at: () => at,
        clock: () => _noon.add(tester.binding.clock
            .now()
            .difference(DateTime.utc(2015))),
        look: () async => looks++);
    DateTime inMinutes(int n) =>
        timer.clock().add(Duration(minutes: n));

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
    at = inMinutes(5); // a new visit shortens it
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
}
