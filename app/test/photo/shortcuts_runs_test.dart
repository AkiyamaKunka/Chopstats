// What Settings knows about the Check new photos action (2026-11-28,
// lib/services/photo/shortcuts_runs.dart): whether the phone has it, and
// the newest run Shortcuts started, from the action's own note or from the
// run records, which keep only the last 20 runs of either kind.
import 'dart:convert';

import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/shortcuts_runs.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

BackgroundRunRecord record(DateTime start,
        {String trigger = BackgroundTrigger.shortcuts,
        DateTime? end,
        int saved = 0}) =>
    BackgroundRunRecord(
        start: start.toUtc(),
        end: end?.toUtc(),
        platform: 'ios',
        saved: saved,
        stopReason: end == null ? null : BackgroundStop.done,
        trigger: trigger);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime.utc(2026, 11, 28, 18, 7);

  group('the action note', () {
    test('keeps what the line is built from, and reads back', () {
      final note = ShortcutsRunNote(
          at: t0,
          meals: 2,
          leftovers: 1,
          waiting: 3,
          listed: 7,
          checkedNoMeal: 1,
          stop: BackgroundStop.budget,
          onScreen: true);
      final back = ShortcutsRunNote.fromJson(
          jsonDecode(jsonEncode(note.toJson())))!;
      expect(back.at, t0);
      expect([
        back.meals,
        back.leftovers,
        back.waiting,
        back.listed,
        back.checkedNoMeal
      ], [2, 1, 3, 7, 1]);
      expect(back.stop, BackgroundStop.budget);
      expect(back.onScreen, isTrue);
      expect(back.overlapped, isFalse);
    });

    test('counts, a time and a stop only: no other key is written', () {
      final json = ShortcutsRunNote(at: t0, overlapped: true).toJson();
      expect(json.keys, {'at', 'overlapped'});
      expect(json['at'], '2026-11-28T18:07:00.000Z');
    });

    test('a damaged or timeless note reads as none, never as zeros', () {
      for (final stored in [
        null,
        '',
        '{',
        '[]',
        '{"meals": 2}',
        '{"at": "yesterday"}',
      ]) {
        expect(decodeShortcutsRunNote(stored), isNull, reason: stored);
      }
      // Wrong types read as nothing for that field, not as a value.
      final odd = decodeShortcutsRunNote(
          '{"at": "2026-11-28T18:07:00Z", "meals": "2", "stop": 7}')!;
      expect(odd.meals, 0);
      expect(odd.stop, isNull);
    });
  });

  group('the newest run from Shortcuts', () {
    test('none known: no note and no record Shortcuts started', () {
      final status = shortcutsStatusFrom(runs: [
        record(t0, trigger: BackgroundTrigger.refresh, end: t0),
      ]);
      expect(status.lastAt, isNull);
      expect(status.quietAt(t0), isFalse);
    });

    test("the note wins over its own run's record, a few seconds later", () {
      final note = ShortcutsRunNote(at: t0, meals: 1);
      final status = shortcutsStatusFrom(note: note, runs: [
        record(t0.add(const Duration(seconds: 3)),
            end: t0.add(const Duration(seconds: 20)), saved: 1),
      ]);
      expect(status.note, same(note));
      expect(status.record, isNull);
      expect(status.lastAt, t0);
    });

    test('a later record wins: a run iOS ended before it answered', () {
      final later = t0.add(const Duration(hours: 5));
      final status = shortcutsStatusFrom(
          note: ShortcutsRunNote(at: t0, meals: 1),
          runs: [
            record(later.add(const Duration(minutes: 30)),
                trigger: BackgroundTrigger.refresh,
                end: later.add(const Duration(minutes: 31))),
            record(later),
            record(t0.add(const Duration(seconds: 2)), end: t0),
          ]);
      expect(status.note, isNull);
      expect(status.record!.start, later);
      expect(status.lastAt, later);
    });

    test('a record alone counts: the trial build wrote no note', () {
      final status = shortcutsStatusFrom(runs: [record(t0, end: t0)]);
      expect(status.lastAt, t0);
    });

    test('the note alone counts once the records have moved on', () {
      final status = shortcutsStatusFrom(
          note: ShortcutsRunNote(at: t0),
          runs: [
            for (var i = 0; i < backgroundRunsKept; i++)
              record(t0.add(Duration(hours: i + 1)),
                  trigger: BackgroundTrigger.refresh)
          ]);
      expect(status.lastAt, t0);
    });

    test('quiet only after more than three days', () {
      final status = ShortcutsStatus(note: ShortcutsRunNote(at: t0));
      expect(status.quietAt(t0.add(const Duration(days: 3))), isFalse);
      expect(status.quietAt(t0.add(const Duration(days: 3, minutes: 1))),
          isTrue);
    });

    test('read fresh from the preferences both engines share', () async {
      SharedPreferences.setMockInitialValues({
        shortcutsLastRunPrefsKey:
            jsonEncode(ShortcutsRunNote(at: t0, meals: 2).toJson()),
        backgroundRunsPrefsKey: jsonEncode([
          record(t0.subtract(const Duration(days: 1)), end: t0).toJson()
        ]),
      });
      final status = await readShortcutsStatus();
      expect(status.note!.meals, 2);
      expect(status.lastAt, t0);
      // Nothing stored, or a store that cannot be read: none.
      SharedPreferences.setMockInitialValues({});
      expect((await readShortcutsStatus()).lastAt, isNull);
      expect(
          (await readShortcutsStatus(prefs: () async => throw StateError('x')))
              .lastAt,
          isNull);
    });
  });

  group('whether the phone has the action', () {
    const channel = MethodChannel(checkPhotosChannelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('the plugin\'s answer, and the iOS 27 steps from 27 on', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'status');
        return {'available': true, 'iosMajor': 27};
      });
      final action = await checkPhotosActionStatus();
      expect(action!.available, isTrue);
      expect(action.iosMajor, 27);
      expect(action.automationsInShortcuts, isTrue);
      expect(
          const CheckPhotosAction(available: true, iosMajor: 26)
              .automationsInShortcuts,
          isFalse);
    });

    test('no plugin, an error or another shape: it cannot say', () async {
      expect(await checkPhotosActionStatus(), isNull);
      for (final reply in <Object? Function()>[
        () => throw PlatformException(code: 'x'),
        () => {'available': 'yes', 'iosMajor': 26},
        () => {'available': true},
        () => null,
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => reply());
        expect(await checkPhotosActionStatus(), isNull);
      }
    });
  });
}
