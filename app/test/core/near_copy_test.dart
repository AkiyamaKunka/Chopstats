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
      expect(decideNearCopy(const [], const {}), nearCopySend);
    });

    test('one with a verdict that looks like it: its near-copy, standing for '
        'its meal', () {
      final d = decideNearCopy(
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
      final d = decideNearCopy(
          [n('copy', NearCopyState.decided, mealId: 7, copyOf: 'orig')],
          const {'copy': true});
      expect(d.action, NearCopyAction.copy);
      expect(d.of, 'orig');
      expect(d.mealId, 7);
    });

    test('one that does not look like it: sent, whatever it stands for', () {
      expect(
          decideNearCopy([
            n('a', NearCopyState.decided, mealId: 7),
            n('b', NearCopyState.pending),
          ], const {'a': false, 'b': false}),
          nearCopySend);
    });

    test('one still waiting for its answer: waits for it', () {
      final d = decideNearCopy(
          [n('a', NearCopyState.pending)], const {'a': true});
      expect(d.action, NearCopyAction.wait);
      expect(d.of, 'a');
    });

    test('a verdict wins over a wait: a near-copy now', () {
      final d = decideNearCopy([
        n('pending', NearCopyState.pending, seconds: 2),
        n('meal', NearCopyState.decided, mealId: 3, seconds: 50),
      ], const {'pending': true, 'meal': true});
      expect(d.action, NearCopyAction.copy);
      expect(d.of, 'meal');
    });

    test('between two verdicts: the one that stands for a meal, then the '
        'nearest in time', () {
      final d = decideNearCopy([
        n('notfood', NearCopyState.decided, seconds: 1),
        n('meal', NearCopyState.decided, mealId: 9, seconds: 90),
        n('meal2', NearCopyState.decided, mealId: 10, seconds: 100),
      ], const {'notfood': true, 'meal': true, 'meal2': true});
      expect(d.of, 'meal');
      expect(d.mealId, 9);
    });

    test('a neighbour no comparison saw (another engine claimed it since) '
        'makes it wait: unknown is not "different"', () {
      final d = decideNearCopy([n('late', NearCopyState.pending)], const {});
      expect(d.action, NearCopyAction.wait);
      final decided = decideNearCopy(
          [n('late', NearCopyState.decided, mealId: 1)], const {});
      expect(decided.action, NearCopyAction.wait);
    });

    test('a free neighbour counts for nothing, compared or not', () {
      expect(decideNearCopy([n('f', NearCopyState.free)], const {}),
          nearCopySend);
      expect(
          decideNearCopy([n('f', NearCopyState.free)], const {'f': true}),
          nearCopySend);
    });
  });
}
