// The near-copy rule's own decisions (core/near_copy.dart), without a
// database: where a neighbour stands, and what a photo does about the
// neighbours that look like it.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/near_copy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 30, 12, 30);
  const stale = Duration(minutes: 30);

  NearCopyState stateOf(IngestionStatus? ledger,
          {DateTime? seen, Duration claimedAgo = Duration.zero}) =>
      nearCopyStateOf(
          ledger: ledger,
          ledgerSeenAt: seen,
          claimedAt: now.subtract(claimedAgo),
          now: now,
          processingStaleAge: stale);

  group('where a neighbour stands, from the ledger row beside it', () {
    test('a meal, not food (or leftovers, or a near-copy) and a meal the '
        'user deleted are verdicts', () {
      for (final s in [
        IngestionStatus.saved,
        IngestionStatus.skipped,
        IngestionStatus.deleted,
      ]) {
        expect(stateOf(s, claimedAgo: const Duration(days: 3)),
            NearCopyState.decided,
            reason: '$s');
      }
    });

    test('a failure kept as failed holds nothing: the near-copy gets its '
        'own chance', () {
      expect(stateOf(IngestionStatus.failed), NearCopyState.free);
    });

    test('a photo being analyzed now is waiting for its answer', () {
      expect(
          stateOf(IngestionStatus.processing,
              seen: now.subtract(const Duration(minutes: 29))),
          NearCopyState.pending);
    });

    test('an abandoned analysis reads as let go: it holds its near-copies '
        'only while its claim is recent', () {
      final old = now.subtract(const Duration(minutes: 31));
      expect(
          stateOf(IngestionStatus.processing,
              seen: old, claimedAgo: const Duration(minutes: 10)),
          NearCopyState.pending);
      expect(
          stateOf(IngestionStatus.processing,
              seen: old, claimedAgo: const Duration(minutes: 31)),
          NearCopyState.free);
    });

    test('let go for a retry (no ledger row): waiting for 30 minutes from '
        'its claim, then never again', () {
      expect(stateOf(null, claimedAgo: const Duration(minutes: 30)),
          NearCopyState.pending);
      expect(stateOf(null, claimedAgo: const Duration(minutes: 31)),
          NearCopyState.free);
    });

    test('a clock moved backwards does not keep a near-copy waiting for '
        'ever', () {
      // A claim stamped hours "ahead" of now (an eastbound flight, a clock
      // set back): the age is read either way round.
      expect(stateOf(null, claimedAgo: const Duration(hours: -5)),
          NearCopyState.free);
      expect(
          stateOf(IngestionStatus.processing,
              seen: now.add(const Duration(hours: 5)),
              claimedAgo: const Duration(hours: -5)),
          NearCopyState.free);
    });
  });

  group('what a photo does about the neighbours that look like it', () {
    NearCopyNeighbour n(String hash, NearCopyState state,
            {int? mealId, int seconds = 10, String? copyOf}) =>
        NearCopyNeighbour(
            imageHash: hash,
            assetId: 'asset-$hash',
            takenAt: now.subtract(Duration(seconds: seconds)),
            claimedAt: now,
            state: state,
            copyOf: copyOf,
            mealId: mealId);

    test('none: sent', () {
      expect(decideNearCopy('x', const [], const {}), nearCopySend);
    });

    test('one with a verdict that looks like it: its near-copy, standing for '
        'its meal', () {
      final d = decideNearCopy('x',
          [n('a', NearCopyState.decided, mealId: 7)], const {'a': true});
      expect(d.action, NearCopyAction.copy);
      expect(d.of, 'a');
      expect(d.mealId, 7);
    });

    test('a near-copy of a near-copy copies the first photo, and stands for '
        'its meal', () {
      // Review, 2026-11-30: the meal is read from the first photo's ledger
      // row whenever it is needed, so a near-copy names that photo, never
      // another near-copy: there is no chain to follow.
      final d = decideNearCopy('x',
          [n('copy', NearCopyState.decided, mealId: 7, copyOf: 'orig')],
          const {'copy': true});
      expect(d.action, NearCopyAction.copy);
      expect(d.of, 'orig');
      expect(d.mealId, 7);
    });

    test('one that does not look like it: sent, whatever it stands for', () {
      expect(
          decideNearCopy('x', [
            n('a', NearCopyState.decided, mealId: 7),
            n('b', NearCopyState.pending),
          ], const {'a': false, 'b': false}),
          nearCopySend);
    });

    test('one still waiting for its answer: waits for it', () {
      final d = decideNearCopy('x',
          [n('a', NearCopyState.pending)], const {'a': true});
      expect(d.action, NearCopyAction.wait);
      expect(d.of, 'a');
    });

    test('a verdict wins over a wait: a near-copy now', () {
      final d = decideNearCopy('x', [
        n('pending', NearCopyState.pending, seconds: 2),
        n('meal', NearCopyState.decided, mealId: 3, seconds: 50),
      ], const {'pending': true, 'meal': true});
      expect(d.action, NearCopyAction.copy);
      expect(d.of, 'meal');
    });

    test('between two verdicts: the one that stands for a meal, then the '
        'nearest in time', () {
      final d = decideNearCopy('x', [
        n('notfood', NearCopyState.decided, seconds: 1),
        n('meal', NearCopyState.decided, mealId: 9, seconds: 90),
        n('meal2', NearCopyState.decided, mealId: 10, seconds: 100),
      ], const {'notfood': true, 'meal': true, 'meal2': true});
      expect(d.of, 'meal');
      expect(d.mealId, 9);
    });

    test('a neighbour no comparison saw (another engine claimed it since) '
        'makes it wait: unknown is not "different"', () {
      final d =
          decideNearCopy('x', [n('late', NearCopyState.pending)], const {});
      expect(d.action, NearCopyAction.wait);
      final decided = decideNearCopy('x',
          [n('late', NearCopyState.decided, mealId: 1)], const {});
      expect(decided.action, NearCopyAction.wait);
    });

    test('a near-copy of the photo itself counts for nothing, compared or '
        'not: a photo is never its own near-copy, nor waits for itself', () {
      // Bug hunt, 2026-12-12 (photo-1): the first shot, let go after a
      // deliberate try failed, was offered again; its own near-copy looked
      // like it, and it became a near-copy of ITSELF: never sent.
      for (final state in [NearCopyState.decided, NearCopyState.pending]) {
        final self = n('n1', state, mealId: 7, copyOf: 'x');
        expect(decideNearCopy('x', [self], const {'n1': true}), nearCopySend,
            reason: '$state, alike');
        expect(decideNearCopy('x', [self], const {}), nearCopySend,
            reason: '$state, not compared');
        // Another photo that looks like it still decides.
        final d = decideNearCopy('x', [
          self,
          n('meal', NearCopyState.decided, mealId: 4, seconds: 40),
          n('wait', NearCopyState.pending, seconds: 50),
        ], const {
          'n1': true,
          'meal': true,
          'wait': true
        });
        expect(d.action, NearCopyAction.copy, reason: '$state');
        expect(d.of, 'meal');
        expect(d.mealId, 4);
        final w = decideNearCopy('x', [
          self,
          n('wait', NearCopyState.pending, seconds: 50),
        ], const {
          'n1': true,
          'wait': true
        });
        expect(w.action, NearCopyAction.wait, reason: '$state');
        expect(w.of, 'wait');
      }
      // A near-copy of another photo is no near-copy of this one.
      final other = decideNearCopy(
          'x',
          [n('n2', NearCopyState.decided, mealId: 7, copyOf: 'y')],
          const {'n2': true});
      expect(other.action, NearCopyAction.copy);
      expect(other.of, 'y');
    });

    test('a free neighbour counts for nothing, compared or not', () {
      expect(decideNearCopy('x', [n('f', NearCopyState.free)], const {}),
          nearCopySend);
      expect(
          decideNearCopy('x', [n('f', NearCopyState.free)], const {'f': true}),
          nearCopySend);
    });
  });
}
