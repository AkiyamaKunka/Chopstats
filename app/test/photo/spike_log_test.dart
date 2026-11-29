// SPIKE BUILD ONLY (2026-11-29): the spike log's entries as the native side
// writes them (ios/Runner/MealtimeSpike.swift) and the diagnostics page
// lists them (lib/services/photo/spike_log.dart), the run records' lock
// state and photo read (background_runs.dart), and the refresh run's
// native lock stamp (background_glue.dart lockedFromNativeStamp).
import 'dart:convert';

import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/spike_log.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tap = DateTime.utc(2026, 11, 29, 19, 30, 5);
  String iso(int seconds) =>
      tap.add(Duration(milliseconds: seconds)).toIso8601String();

  Map<String, Object?> entry() => {
        'tap': tap.toIso8601String(),
        'card': 'reminder',
        'state': 'background',
        'process_ms': 812,
        'app_engine': false,
        'locked': true,
        'bg_task': true,
        'run': 'answered',
        'stop': 'done',
        'meals': 1,
        'waiting': 0,
        'posted': iso(14200),
        'completed': iso(14300),
        'ended': iso(31000),
        'expired': iso(30900),
        'line': 'Lunch logged: 650 kcal',
        'steps': [
          {'event': 'dart_start', 'at': iso(1200)},
          {'event': 'photo_read', 'result': 'ok@143'},
          {
            'event': 'photo_start',
            'at': iso(2500),
            'taken': DateTime.utc(2026, 11, 29, 18, 10).toIso8601String(),
          },
          {
            'event': 'photo_end',
            'at': iso(13600),
            'verdict': 'saved',
            'left': false,
            'ms': 11100,
          },
          {
            'event': 'run_end',
            'at': iso(13900),
            'stop': 'done',
            'meals': 1,
            'waiting': 0,
          },
        ],
      };

  test('an entry reads back with every field, its steps in order', () {
    final list = decodeSpikeLog(jsonEncode([entry(), 'junk', 3]));
    expect(list, hasLength(1));
    final e = list.single;
    expect(e.tap, tap);
    expect(e.card, 'reminder');
    expect(e.locked, isTrue);
    expect(e.processAgeMs, 812);
    expect(e.appEngine, isFalse);
    expect(e.backgroundTask, isTrue);
    expect(e.run, 'answered');
    expect(e.meals, 1);
    expect(e.expired, tap.add(const Duration(milliseconds: 30900)));
    expect(e.steps.map((s) => s.event),
        ['dart_start', 'photo_read', 'photo_start', 'photo_end', 'run_end']);
    expect(e.steps[3].data['ms'], 11100);
  });

  test('the page\'s lines: times after the tap, kinds and counts only', () {
    final lines = spikeEntryLines(decodeSpikeLog(jsonEncode([entry()])).single);
    final text = lines.join('\n');
    expect(lines.first, contains('reminder · background · launched for the tap (812 ms before)'));
    // Protected data off proves a lock; on does not (iOS review,
    // 2026-11-29: it stays on for about 10 s after a lock, and always
    // without a passcode).
    expect(lines[1], 'locked (protected data off) · no UI engine · bg task granted');
    expect(text, contains('Dart started '));
    expect(text, contains('(+1.2 s)'));
    expect(text, contains('newest photo read: ok, 143 ms'));
    expect(text, contains('photo end '));
    expect(text, contains('· saved · 11.1 s'));
    expect(text, contains('run end '));
    expect(text, contains('runner: answered · done · meals 1 · waiting 0'));
    expect(text, contains('EXPIRED '));
    expect(text, contains('(+30.9 s)'));
    expect(text, isNot(contains('held')));
    expect(lines.last, '“Lunch logged: 650 kcal”');
    final open = spikeEntryLines(decodeSpikeLog(jsonEncode([
      {...entry(), 'locked': false, 'held': true, 'expired': null},
    ])).single);
    expect(open[1], startsWith('protected data on · '));
    expect(open.join('\n'),
        contains('(+31.0 s) (held to see when iOS ends it)'));
    expect(open.join('\n'), contains('no expiration · task ended '));
    expect(SpikeEntry(entry()).held, isFalse);
  });

  test('nothing stored, a broken store or another shape: no entries', () async {
    expect(decodeSpikeLog(null), isEmpty);
    expect(decodeSpikeLog('{'), isEmpty);
    expect(decodeSpikeLog('{"a":1}'), isEmpty);
    SharedPreferences.setMockInitialValues(
        {spikeLogPrefsKey: jsonEncode([entry()])});
    expect(await readSpikeLog(), hasLength(1));
  });

  test('a sink that throws never takes the run down', () {
    spikeSend((_, _) => throw StateError('x'), 'dart_start', const {});
    spikeSend(null, 'dart_start', const {});
  });

  test('a run record keeps the lock state and the photo read; an older '
      'record without them reads as unknown', () {
    final r = BackgroundRunRecord(
        start: tap,
        platform: 'ios',
        trigger: BackgroundTrigger.reminder,
        lockedAtStart: true,
        photoRead: 'error:PlatformException:13@2001');
    final json = r.toJson();
    expect(json['locked'], true);
    expect(json['read'], 'error:PlatformException:13@2001');
    expect(json['trigger'], 'reminder');
    final back = BackgroundRunRecord.fromJson(jsonDecode(jsonEncode(json)))!;
    expect(back.lockedAtStart, isTrue);
    expect(back.photoRead, 'error:PlatformException:13@2001');
    expect(back.copyWith(stage: BackgroundRunStage.done).lockedAtStart, isTrue);
    final old = BackgroundRunRecord.fromJson(
        {'start': tap.toIso8601String(), 'platform': 'ios'})!;
    expect(old.lockedAtStart, isNull);
    expect(old.photoRead, isNull);
    expect(old.toJson().containsKey('locked'), isFalse);
    expect(photoReadLabel('ok@143'), 'ok, 143 ms');
    expect(photoReadLabel('weird'), 'weird');
  });

  test('a refresh run takes the native lock stamp only when it carries its '
      'own launch stamp', () {
    const stamp = '2026-11-29T19:30:05.120Z';
    expect(lockedFromNativeStamp('$stamp|1', stamp), isTrue);
    expect(lockedFromNativeStamp('$stamp|0', stamp), isFalse);
    expect(lockedFromNativeStamp('2026-11-29T18:00:00.000Z|1', stamp), isNull);
    expect(lockedFromNativeStamp('$stamp|x', stamp), isNull);
    expect(lockedFromNativeStamp(null, stamp), isNull);
    expect(lockedFromNativeStamp('$stamp|1', null), isNull);
  });
}
