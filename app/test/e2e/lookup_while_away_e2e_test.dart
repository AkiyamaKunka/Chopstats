// A restaurant lookup the user does not sit through, end to end.
//
// The owner's setup: their own server on Claude Plan, where a lookup is a
// job of 25 to 135 s. The open editor asks about it every 3 s; once the
// editor is closed, the assist's own sweep collects the answer. Few people
// watch all that time, so the answer has to come
//   1. to the editor left open, after a look at Control Center or the
//      notification shade and after a visit to another app;
//   2. to the page of a past day, whenever the editor was left.
//
// The app's real parts (harness.dart). Only the server's job is a stub: it
// is done 40 s after it was submitted.
import 'package:calorie_tracker/core/restaurant_assist_logic.dart'
    show AssistStatus;
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  useInProcessSqlite();

  final mealRow = find.text('A Big Mac in its box');
  final lookingUp = find.byKey(const Key('assistLookingUp'));
  final usePublished = find.byKey(const Key('assistUsePublished'));

  /// Yesterday's Big Mac, opened from its day's page, and its lookup just
  /// asked for: [story] goes on from there, with the meal's id.
  Future<void> lookUp(WidgetTester tester,
      Future<void> Function(Phone phone, int id) story) async {
    final phone = await Phone.boot(DateTime(2026, 10, 12, 12, 30));
    addTearDown(phone.shutDown);
    phone.assist.start();
    try {
      final id = await phone.photo(bigMacAnalysis());
      // Lookups are agreed to after the meal was logged: none runs by
      // itself.
      phone.now = DateTime(2026, 10, 13, 12, 30);
      await phone.turnLookupsOn('auto');
      const running = LookupOutcome(
        kind: LookupOutcomeKind.pending,
        provider: LookupRecipient.claudePlan,
        jobId: 'job_00000001',
      );
      DateTime? done;
      phone.lookups
        ..onSubmit = (_) async {
          done = phone.now.add(const Duration(seconds: 40));
          return running;
        }
        ..onPoll = (_) async =>
            phone.now.isBefore(done!) ? running : planAnswer(bigMacFound());
      await pumpApp(tester, phone,
          home: DayDetailScreen(
            dao: phone.dao,
            date: '2026-10-12',
            now: phone.clock,
            mealInUse: phone.mealInUse,
            restaurantAssist: phone.controls,
            settings: phone.store,
          ));
      await tester.tap(mealRow);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('assistLookUp')));
      await tester.pump();
      expect(lookingUp, findsOneWidget);
      expect(phone.lookups.submits, hasLength(1));
      await story(phone, id);
      expect(phone.lookups.submits, hasLength(1), reason: 'one lookup');
    } finally {
      // Its timers would outlive the test.
      phone.assist.dispose();
    }
  }

  /// Time passes, a second at a time, for the story's clock and the app's
  /// timers alike. Nothing settles meanwhile: 'Looking up…' spins.
  Future<void> pass(WidgetTester tester, Phone phone, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      phone.now = phone.now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
  }

  group('the open editor still gets the answer after', () {
    for (final (what, leaves, returns) in const [
      (
        'a look at Control Center or the notification shade',
        [AppLifecycleState.inactive],
        [AppLifecycleState.resumed],
      ),
      (
        'a visit to another app',
        [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ],
        [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ],
      ),
    ]) {
      testWidgets(
          what,
          (tester) => lookUp(tester, (phone, _) async {
                await pass(tester, phone, 14);
                leaves.forEach(tester.binding.handleAppLifecycleStateChanged);
                await pass(tester, phone, 5);
                returns.forEach(tester.binding.handleAppLifecycleStateChanged);
                await pass(tester, phone, 1);
                expect(lookingUp, findsOneWidget, reason: 'the wait goes on');
                // Done at 40 s, and asked for every 3 s.
                await pass(tester, phone, 23);
                expect(lookingUp, findsNothing);
                expect(usePublished, findsOneWidget);
              }));
    }
  });

  // The assist's own timer goes off 10 s after an ask. While the editor
  // holds the meal its sweep passes the meal over, and the timer is set
  // again only by the editor's next ask: at 11 and 23 s none is set.
  group('the editor left for the day\'s page after', () {
    for (final seconds in const [5, 11, 23]) {
      testWidgets(
          '$seconds s: the answer is collected there',
          (tester) => lookUp(tester, (phone, id) async {
                await pass(tester, phone, seconds);
                await goBack(tester);
                expect(find.byType(MealEditorScreen), findsNothing);
                await pass(tester, phone, 60 - seconds);
                expect(((await phone.analysis(id))['assist'] as Map?)?['status'],
                    AssistStatus.suggested);
                // The meal opened again from that page shows it.
                await tester.tap(mealRow);
                await tester.pumpAndSettle();
                expect(usePublished, findsOneWidget);
              }));
    }
  });
}
