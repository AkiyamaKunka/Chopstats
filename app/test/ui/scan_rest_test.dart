// The automatic scan while the AI service cannot answer
// (services/photo/scan_wait.dart), through the real watcher, the real photo
// pipeline, the real settings and the background run, on a clock the test
// sets: how many photos are sent, that the others wait unread and are taken
// in the same order later, what Today says, and what ends the wait.
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/photo_scan_rig.dart';

class _MemKeys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// The service's answer to a request it cannot serve now; [named]: how long
/// it asks to wait.
AnalysisOutcome _notNow({Duration? named}) => AnalysisOutcome(
    error: 'Error contacting the provider (network or service issue).',
    retryable: true,
    retryAfter: named,
    wall: Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final keys = _MemKeys();
  late DateTime now;

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'settings.watcher_enabled': true,
      'settings.lookback_days': 3,
    });
    now = DateTime(2026, 5, 4, 12);
  });

  /// One engine's settings: the app's, or a background run's own copy.
  Future<AppSettings> engine() async {
    final s = await AppSettings.load(
        prefs: await SharedPreferences.getInstance(), keyStore: keys);
    return s..scanWaitClock = () => now;
  }

  Future<AppSettings> onServer() async {
    final s = await engine();
    await s.setProvider(AiProvider.server);
    await s.setServerBaseUrl('https://10.0.0.5');
    await s.setServerApiKey('k');
    return s;
  }

  /// The app's engine over [count] photos nobody has checked yet; photo n is
  /// answered as [answer] says.
  PhotoScanRig app(AppSettings s, int count,
      AnalysisOutcome Function(int photo) answer) {
    final rig = PhotoScanRig(
        latch: autoScanLatchFor(s), resting: () => s.autoScanRestKind);
    rig.library.assets = [
      for (var n = 1; n <= count; n++) rig.photo('p$n', n, yesterdayAt(8, n)),
    ];
    for (var n = 1; n <= count; n++) {
      rig.analyzer.script[n] = (_) => answer(n);
    }
    return rig;
  }

  test('open app: ten photos wait, two are sent, Today says how many wait '
      'and why; they are taken in order once the service answers', () async {
    final s = await onServer();
    var works = false;
    final rig = app(
        s, 10, (n) => works ? foodReply('Meal $n', 100.0 + n) : _notNow());
    Future<List<int>> look() async {
      rig.analyzer.sent.clear();
      rig.reads.clear();
      await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
      return [...rig.analyzer.sent];
    }

    expect(await look(), [1, 2]);
    expect(rig.reads, ['p1', 'p2'], reason: 'the others are not even read');
    expect(rig.row.last, 'waiting 10 network');
    expect(rig.dao.ledger, isEmpty, reason: 'none marked, none lost');
    expect(s.autoScanRestUntil, now.add(const Duration(minutes: 5)));
    expect(s.canAnalyze, isTrue, reason: 'only the automatic scan rests');

    // A photo taken meanwhile starts a scan: nothing is sent, all wait.
    now = now.add(const Duration(minutes: 4));
    expect(await look(), isEmpty);
    expect(rig.row.last, 'waiting 10 network');

    // The next rounds: 5, 10 and 20 minutes apart, two photos each.
    now = now.add(const Duration(minutes: 1));
    expect(await look(), [1, 3]);
    expect(s.autoScanRestUntil, now.add(const Duration(minutes: 10)));
    now = now.add(const Duration(minutes: 10));
    expect(await look(), [1, 4]);
    expect(s.autoScanRestUntil, now.add(const Duration(minutes: 20)));

    works = true;
    now = now.add(const Duration(minutes: 20));
    expect(await look(), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    expect(rig.dao.meals.map((m) => m.analysis['meal_description']),
        [for (var n = 1; n <= 10; n++) 'Meal $n']);
    expect(rig.row.last, 'idle');
    expect(s.autoScanRests, isFalse);
    expect(s.autoScanLookAt, isNull);
  });

  test('a return to the app looks again 5 minutes after the last refusal; '
      'a time the service named is waited for', () async {
    final s = await onServer();
    final store = createSettingsStore(s);
    Duration? named;
    final rig = app(s, 6, (_) => _notNow(named: named));
    for (var round = 0; round < 3; round++) {
      await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
      now = s.autoScanRestUntil!;
    }
    await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
    final last = now;
    expect(s.autoScanRestUntil, last.add(const Duration(minutes: 30)));
    now = last.add(const Duration(minutes: 3));
    await store.reloadAutoScanBlock(); // back in the app
    expect(s.canAutoAnalyze, isFalse);
    expect(store.autoScanRestUntil, last.add(const Duration(minutes: 5)));
    expect(store.autoScanRestKind, AnalysisErrorKind.network);
    now = last.add(const Duration(minutes: 5));
    expect(s.canAutoAnalyze, isTrue);

    named = const Duration(minutes: 25);
    await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
    final asked = now;
    now = asked.add(const Duration(minutes: 24));
    await store.reloadAutoScanBlock();
    expect(s.canAutoAnalyze, isFalse);
    now = asked.add(const Duration(minutes: 30));
    await store.reloadAutoScanBlock();
    expect(s.canAutoAnalyze, isTrue);
  });

  test('a photo added by hand is sent during the wait, and its answer brings '
      'the app\'s next look at once', () async {
    final s = await onServer();
    var works = false;
    final rig =
        app(s, 4, (n) => works ? foodReply('Meal $n', 200) : _notNow());
    await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
    IntakePhoto picked() => IntakePhoto(
        Uint8List.fromList([9, 0, 0]), 'picked', 'IMG_9.jpg',
        deliberate: true);
    rig.analyzer.script[9] =
        (_) => works ? foodReply('Picked', 300) : _notNow();

    // Refused too: it says so itself, and lengthens no wait.
    final until = s.autoScanRestUntil;
    expect((await rig.pipeline.process(picked())).retryable, isTrue);
    expect(rig.analyzer.sent, [1, 2, 9]);
    expect(s.autoScanRestUntil, until);

    works = true;
    now = now.add(const Duration(minutes: 1));
    expect((await rig.pipeline.process(picked())).kind,
        PhotoOutcomeKind.saved);
    expect(s.canAutoAnalyze, isTrue);
    expect(s.autoScanLookAt, now);
  });

  test('Retry, switching Watch Camera Roll on, another key and a passing '
      'photo test end the wait', () async {
    final s = await onServer();
    final store = createSettingsStore(s);
    final rig = app(s, 3, (_) => _notNow());
    for (final (what, end) in <(String, Future<void> Function())>[
      ('Retry', s.endScanWait),
      ('the switch', store.endAutoScanRest),
      ('another key', () => s.setServerApiKey('k2')),
      ('the photo test', () => s.credentialsProven(reachedGeneration: true)),
    ]) {
      await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
      expect(s.canAutoAnalyze, isFalse, reason: what);
      // The free key check says nothing about photos.
      await s.credentialsProven(reachedGeneration: false);
      expect(s.canAutoAnalyze, isFalse, reason: what);
      await end();
      expect(s.canAutoAnalyze, isTrue, reason: what);
      expect((await engine()).canAutoAnalyze, isTrue, reason: what);
    }
  });

  test('a refusal under a key that was replaced meanwhile counts for nothing',
      () async {
    final s = await onServer();
    final rig = app(s, 3, (_) => _notNow());
    rig.analyzer.onSend = (_) => s.setServerApiKey('another');
    await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
    expect(rig.analyzer.sent, [1, 2, 3]);
    expect(s.canAutoAnalyze, isTrue);
  });

  group('background runs', () {
    late PhotoScanRig library;
    late AnalysisOutcome Function(int photo) answer;

    /// One run, as the system starts it: its own settings and its own
    /// intake over the same library and ledger.
    Future<(List<int>, BackgroundRunRecord)> run(
        {String platform = 'android'}) async {
      final prefs = await SharedPreferences.getInstance();
      final s = await engine();
      final recorder = BackgroundRunRecorder(prefs, platform: platform);
      await recorder.begin();
      final analyzer = ScriptedAnalyzer();
      for (var n = 1; n <= 9; n++) {
        analyzer.script[n] = (_) => answer(n);
      }
      await headlessBackfillWith(
        settings: s,
        prefs: prefs,
        intake: LibraryPhotoIntake(
            lookbackDays: () => 3, library: library.library),
        pipeline: () async => PhotoPipeline(
            dao: library.dao,
            analyzer: analyzer,
            hasher: (bytes) async => 'hash-${bytes.first}',
            thumbnailer: (_) async => null,
            latch: autoScanLatchFor(s, rereadProfile: true)),
        showMealCard: (_, _, {payload}) async {},
        recorder: recorder,
      );
      return (analyzer.sent, recorder.current!);
    }

    setUp(() {
      library = PhotoScanRig();
      library.library.assets = [
        for (var n = 1; n <= 6; n++)
          library.photo('p$n', n, yesterdayAt(8, n)),
      ];
    });

    test('two photos a run while the service cannot answer; the record says '
        'why the others were left; all are taken in order later', () async {
      await onServer();
      answer = (_) => _notNow();
      final (first, record) = await run();
      expect(first, [1, 2]);
      expect(record.stopReason, BackgroundStop.paused);
      expect(record.left, {BackgroundLeft.unreachable: 6});
      expect(library.dao.ledger, isEmpty);

      now = now.add(backgroundScanFrequency);
      expect((await run()).$1, [1, 3]);

      answer = (n) => foodReply('Meal $n', 100.0 + n);
      now = now.add(backgroundScanFrequency);
      expect((await run()).$1, [1, 2, 3, 4, 5, 6]);
      expect(library.dao.meals.map((m) => m.analysis['meal_description']),
          [for (var n = 1; n <= 6; n++) 'Meal $n']);
    });

    test('a wait nobody named never costs a run its chance: the open app was '
        'refused a minute ago, the run logs the photos', () async {
      final open = await onServer();
      answer = (_) => _notNow();
      for (var i = 0; i < 4; i++) {
        final (sent, _) = await run(platform: 'ios');
        expect(sent.length, inInclusiveRange(1, 2), reason: 'run $i');
        now = now.add(const Duration(minutes: 1));
      }
      await open.reloadAnalysisBlock();
      expect(open.canAutoAnalyze, isFalse, reason: 'the open app waits');
      answer = (n) => foodReply('Meal $n', 100.0 + n);
      expect((await run(platform: 'ios')).$1, [1, 2, 3, 4, 5, 6]);
      await open.reloadAnalysisBlock();
      expect(open.canAutoAnalyze, isTrue);
    });

    test('a time the service named is waited for, 30 minutes at most, and the '
        'open app knows of it', () async {
      final open = await onServer();
      answer = (_) => _notNow(named: const Duration(hours: 4));
      expect((await run()).$1, [1, 2]);
      now = now.add(const Duration(minutes: 29));
      expect((await run()).$1, isEmpty);
      await createSettingsStore(open).reloadAutoScanBlock();
      expect(open.canAutoAnalyze, isFalse);
      now = now.add(const Duration(minutes: 1));
      expect((await run()).$1, hasLength(2));
    });
  });
}
