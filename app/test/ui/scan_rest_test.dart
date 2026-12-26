// The automatic scan while the AI service cannot answer
// (services/photo/scan_wait.dart), through the real watcher, the real photo
// pipeline, the real settings and the background run, on a clock the test
// sets: how many photos are sent, that the others wait unread and are taken
// in the same order later, what Today says, and what ends the wait.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart'
    show ServerAnalyzer;
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/scan_wait.dart'
    show LookAgainTimer;
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/di.dart'
    show connectClaudeThenLook, createSettingsStore;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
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
        latch: autoScanLatchFor(s),
        resting: () => s.autoScanRestKind,
        held: () => s.autoScanHeldKind);
    rig.library.assets = [
      for (var n = 1; n <= count; n++) rig.photo('p$n', n, yesterdayAt(8, n)),
    ];
    for (var n = 1; n <= count; n++) {
      rig.analyzer.script[n] = (_) => answer(n);
    }
    return rig;
  }

  test('open app: ten photos wait, three are sent, Today says how many wait '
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

    expect(await look(), [1, 2, 3]);
    expect(rig.reads, ['p1', 'p2', 'p3'],
        reason: 'the others are not even read');
    expect(rig.row.last, 'waiting 10 network');
    expect(rig.dao.ledger, isEmpty, reason: 'none marked, none lost');
    expect(s.autoScanRestUntil, now.add(const Duration(minutes: 1)));
    expect(s.canAnalyze, isTrue, reason: 'only the automatic scan rests');

    // A photo that reaches the library meanwhile starts a scan: nothing is
    // sent, all wait.
    now = now.add(const Duration(seconds: 50));
    expect(await look(), isEmpty);
    expect(rig.row.last, 'waiting 10 network');

    // The app's own looks: 1, 5, 10 and 20 minutes apart, three photos each.
    // The third try goes on to the next photo after two rounds.
    now = now.add(const Duration(seconds: 10));
    expect(await look(), [1, 2, 3]);
    expect(s.autoScanRestUntil, now.add(const Duration(minutes: 5)));
    now = now.add(const Duration(minutes: 5));
    expect(await look(), [1, 2, 4]);
    expect(s.autoScanRestUntil, now.add(const Duration(minutes: 10)));
    now = now.add(const Duration(minutes: 10));
    expect(await look(), [1, 2, 4]);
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

  // The user opens the app where there is no signal, walks on, and looks
  // again a minute later.
  test('a return to the app and a launch look at once, whatever was refused '
      'before; only a time the service named is waited for', () async {
    final s = await onServer();
    var works = false;
    Duration? named;
    final rig = app(
        s,
        5,
        (n) => works
            ? foodReply('Meal $n', 100.0 + n)
            : _notNow(named: named));
    Future<List<int>> back(AppSettings s) async {
      rig.analyzer.sent.clear();
      await createSettingsStore(s).reloadAutoScanBlock(); // the resume
      if (s.canAutoAnalyze) {
        await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
      }
      return [...rig.analyzer.sent];
    }

    // Many visits in a row without a connection: each one asks.
    for (var visit = 0; visit < 6; visit++) {
      expect(await back(s), hasLength(inInclusiveRange(2, 3)));
      now = now.add(const Duration(seconds: 20));
    }

    // Retry, and the service names a time: a return and a launch wait for it.
    await s.endScanWait();
    named = const Duration(minutes: 25);
    expect(await back(s), [1, 2]);
    final until = now.add(const Duration(minutes: 25));
    now = until.subtract(const Duration(seconds: 1));
    expect(await back(s), isEmpty);
    expect(s.autoScanRestUntil, until);
    expect(createSettingsStore(s).autoScanRestKind, AnalysisErrorKind.network);
    final relaunched = await engine();
    await relaunched.startScanVisit();
    expect(relaunched.canAutoAnalyze, isFalse);
    expect(relaunched.autoScanRefused, containsAll(['p1', 'p2']));

    // It is over, and the connection is back: all go out, in order.
    works = true;
    now = until;
    await relaunched.startScanVisit();
    expect(relaunched.canAutoAnalyze, isTrue);
    expect(await back(s), [1, 2, 3, 4, 5]);
    expect(rig.dao.meals, hasLength(5));
  });

  // Leftovers checked before their meal are logged as a meal of their own,
  // and the day's total is wrong.
  test('one photo is refused again after an outage: a plate behind it is '
      'still checked before its leftovers', () async {
    final s = await onServer();
    var works = false;
    final rig = app(s, 3, (_) => _notNow());
    rig.analyzer.script[2] =
        (_) => works ? foodReply('Plate', 800) : _notNow();
    rig.analyzer.script[3] = (recent) => !works
        ? _notNow()
        : recent.isEmpty
            ? foodReply('Plate, half eaten', 400)
            : leftoverReply();
    Future<void> look() =>
        rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
    await look();
    works = true; // but the first photo takes too long every time
    for (var i = 0; i < 3; i++) {
      now = now.add(const Duration(minutes: 1));
      await s.startScanVisit();
      await look();
    }
    expect(rig.dao.meals, hasLength(1));
    expect(rig.dao.meals.single.analysis['total_calories'], 400);
    expect(rig.dao.ledger, hasLength(2), reason: 'the first one still waits');
  });

  test('two photos that can never be answered: each visit logs what is new',
      () async {
    final s = await onServer();
    final rig = app(
        s, 6, (n) => n <= 2 ? _notNow() : foodReply('Meal $n', 100.0 + n));
    final all = rig.library.assets;
    for (var n = 3; n <= 6; n++) {
      rig.library.assets = all.sublist(0, n);
      rig.analyzer.sent.clear();
      await s.startScanVisit();
      await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
      expect(rig.analyzer.sent, [1, 2, n]);
      expect(rig.dao.meals, hasLength(n - 2));
      now = now.add(const Duration(minutes: 1));
    }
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
    expect(rig.analyzer.sent, [1, 2, 3, 9]);
    expect(s.autoScanRestUntil, until);

    works = true;
    now = now.add(const Duration(seconds: 30));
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

  // The live scan reads a photo within a second or two of the shutter, too
  // soon for its md5 to be remembered (PhotoHashMemory), so the next start
  // of the app cannot tell by it that the photo was checked.
  test('a start without a connection: the photos checked the day before are '
      'not counted as waiting', () async {
    final s = await onServer();
    final rig = app(s, 8, (_) => _notNow());
    for (var n = 1; n <= 6; n++) {
      rig.dao.ledger['hash-$n'] =
          n.isEven ? IngestionStatus.skipped : IngestionStatus.failed;
      rig.dao.nearRows['hash-$n'] = (
        assetId: 'p$n',
        takenAt: twoDaysAgoAt(8, n),
        claimedAt: twoDaysAgoAt(8, n),
        copyOf: null,
      );
    }
    // The scan takes the newest day first, the one of the two new photos.
    rig.library.assets = [
      for (var n = 1; n <= 6; n++) rig.photo('p$n', n, twoDaysAgoAt(8, n)),
      for (var n = 7; n <= 8; n++) rig.photo('p$n', n, yesterdayAt(8, n)),
    ];
    // Named, so that two refusals end the look.
    for (final n in const [7, 8]) {
      rig.analyzer.script[n] =
          (_) => _notNow(named: const Duration(minutes: 5));
    }
    await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
    expect(rig.analyzer.sent, [7, 8]);
    expect(rig.row.last, 'waiting 2 network');
  });

  // A pause: nothing is sent until it is over, so Retry could do nothing,
  // and the network is not why.
  group('a pause stops the scan while photos wait', () {
    Future<AppSettings> onGemini() async {
      final s = await engine();
      await s.setGeminiApiKey('k');
      return s;
    }

    /// The analyzer's own: it sets the pause, then answers (Gemini).
    AnalysisOutcome dailyLimit(AppSettings s) {
      s.setQuotaPauseUntil(DateTime.now().add(const Duration(hours: 6)));
      return AnalysisOutcome(
          error: 'Gemini daily free-tier quota exhausted — analysis paused '
              'until 2:05 AM.',
          retryable: true,
          wall: Duration.zero);
    }

    test('the daily limit after a busy answer: Today counts every photo that '
        'waits, says why, and offers no Retry until the limit is over',
        () async {
      final s = await onGemini();
      var works = false;
      final rig = app(
          s,
          6,
          (n) => works
              ? foodReply('Meal $n', 100.0 + n)
              : n == 1
                  ? _notNow()
                  : dailyLimit(s));
      await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
      expect(rig.analyzer.sent, [1, 2]);
      expect(s.isQuotaPaused, isTrue);
      expect(rig.row.last, 'waiting 6 quotaPaused');
      expect(rig.status.canRetry, isFalse);

      // The limit is over, or another key is set: Retry can work again, and
      // the row hears of it with nothing else moving.
      await s.setQuotaPauseUntil(null);
      rig.row.clear();
      await rig.status.recheckWaiting();
      expect(rig.row, hasLength(1));
      expect(rig.status.canRetry, isTrue);
      expect(rig.status.waitingCount, 6);

      works = true;
      await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
      expect(rig.dao.meals, hasLength(6));
      expect(rig.row.last, 'idle');
    });

    test('the daily limit of a photo added by hand, while the scan rests: '
        'the limit is the reason, not the network', () async {
      final s = await onGemini();
      final rig = app(s, 6, (_) => _notNow());
      await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
      expect(rig.row.last, 'waiting 6 network');
      expect(rig.status.canRetry, isTrue, reason: 'Retry ends a rest');
      rig.analyzer.script[9] = (_) => dailyLimit(s);
      await rig.pipeline.process(IntakePhoto(
          Uint8List.fromList([9, 0, 0]), 'picked', 'IMG_9.jpg',
          deliberate: true));
      await rig.status.recheckWaiting();
      expect(rig.row.last, 'waiting 6 quotaPaused');
      expect(rig.status.canRetry, isFalse);
    });

    for (final kind in const [
      AnalysisErrorKind.rejectedKey,
      AnalysisErrorKind.billing,
    ]) {
      test('${kind.name}, found by a background run while the photos wait '
          'here', () async {
        final s = await onServer();
        final rig = app(s, 6, (_) => _notNow());
        await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
        expect(rig.row.last, 'waiting 6 network');
        final run = await engine();
        await run.blockAutomaticAnalysis(kind.name);
        // The return to the app.
        await createSettingsStore(s).reloadAutoScanBlock();
        await rig.status.recheckWaiting();
        expect(rig.row.last, 'waiting 6 ${kind.name}');
        expect(rig.status.canRetry, isFalse);
        // Another key lifts it.
        await s.setServerApiKey('k2');
        await rig.status.recheckWaiting();
        expect(rig.row.last, 'waiting 6 network');
        expect(rig.status.canRetry, isTrue);
      });
    }

    test('the scan sends nothing for exactly as long as something holds it '
        'or it rests', () async {
      final s = await onServer();
      Future<void> check(AnalysisErrorKind? held) async {
        expect(s.autoScanHeldKind, held);
        expect(s.canAutoAnalyze, held == null);
      }

      await check(null);
      await s.setServerBaseUrl('http://example.com');
      await check(AnalysisErrorKind.none);
      await s.setServerBaseUrl('https://10.0.0.5');
      await s.setServerApiKey('');
      await check(AnalysisErrorKind.none);
      await s.setServerApiKey('k');
      await check(null);
      await s.blockAutomaticAnalysis('serverNotReady');
      await check(AnalysisErrorKind.serverNotReady);
    });
  });

  // Nothing but this look starts a scan after an edit: without it, whoever
  // fixes the key waits longer than whoever changes nothing.
  testWidgets('an edit of the AI settings: the look that was planned comes a '
      'minute after the last edit', (tester) async {
    final s = await onServer();
    final rig = app(s, 4, (_) => _notNow());
    final started = tester.binding.clock.now();
    final opened = now;
    s.scanWaitClock =
        () => opened.add(tester.binding.clock.now().difference(started));
    var looks = 0;
    final timer = LookAgainTimer(
        at: () => s.autoScanLookAt,
        clock: s.scanWaitClock,
        look: () async => looks++);
    s.addListener(timer.sync);
    await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
    expect(s.canAutoAnalyze, isFalse);

    await tester.pump(const Duration(seconds: 20));
    for (final typed in ['n', 'ne', 'new']) {
      await s.setServerApiKey(typed);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(s.canAutoAnalyze, isTrue, reason: 'the next photo may be sent');
    await tester.pump(const Duration(seconds: 58));
    expect(looks, 0, reason: 'the key may still be typed');
    await tester.pump(const Duration(seconds: 1));
    expect(looks, 1);
    // Nothing is planned any more: another edit starts nothing.
    await s.startScanVisit();
    await s.setServerApiKey('newer');
    await tester.pump(const Duration(hours: 1));
    expect(looks, 1);
  });

  // Today says that the change resumes logging now, and its row goes with the
  // pause: without this look the photos stayed unlogged until the app was
  // left and opened again.
  group('a pause the user ends in the open app', () {
    late AppSettings s;
    late int looks;

    Future<void> openApp(WidgetTester tester) async {
      s = await engine();
      await s.setGeminiApiKey('old');
      final started = tester.binding.clock.now();
      final opened = now;
      s.scanWaitClock =
          () => opened.add(tester.binding.clock.now().difference(started));
      looks = 0;
      final timer = LookAgainTimer(
          at: () => s.autoScanLookAt,
          clock: s.scanWaitClock,
          look: () async {
            await s.startScanVisit();
            looks++;
          });
      s.addListener(timer.sync);
    }

    final pauses = <String, Future<void> Function()>{
      for (final kind in ['rejectedKey', 'billing', 'badModel'])
        kind: () => s.blockAutomaticAnalysis(kind),
      'the daily limit': () => s.setQuotaPauseUntil(
          DateTime.now().add(const Duration(hours: 5)),
          forProvider: AiProvider.gemini),
    };
    for (final MapEntry(key: what, value: pause) in pauses.entries) {
      testWidgets('$what: the photos are looked for a minute after the last '
          'edit, and once', (tester) async {
        await openApp(tester);
        await pause();
        expect(s.canAutoAnalyze, isFalse);
        await tester.pump(const Duration(hours: 1));
        expect(looks, 0);
        for (final typed in ['n', 'ne', 'new']) {
          await s.setGeminiApiKey(typed);
          await tester.pump(const Duration(seconds: 1));
        }
        expect(s.canAutoAnalyze, isTrue);
        await tester.pump(const Duration(seconds: 58));
        expect(looks, 0, reason: 'the key may still be typed');
        await tester.pump(const Duration(seconds: 1));
        expect(looks, 1);
        await tester.pump(const Duration(hours: 1));
        expect(looks, 1);
      });

      testWidgets('$what: at once when the new key passed its check',
          (tester) async {
        await openApp(tester);
        await pause();
        await s.setGeminiApiKey('new');
        await s.credentialsProven(reachedGeneration: true);
        await tester.pump(const Duration(milliseconds: 1));
        expect(looks, 1);
        await tester.pump(const Duration(hours: 1));
        expect(looks, 1);
      });
    }

    testWidgets('a passing test alone, and a photo the user adds, lift it '
        'and start the look at once', (tester) async {
      await openApp(tester);
      for (final end in <Future<void> Function()>[
        () => s.credentialsProven(reachedGeneration: true),
        () => autoScanLatchFor(s).clear(),
      ]) {
        looks = 0;
        await s.blockAutomaticAnalysis('billing');
        await end();
        await tester.pump(const Duration(milliseconds: 1));
        expect(looks, 1);
        // Nothing paused: the next one starts nothing.
        await end();
        await tester.pump(const Duration(hours: 1));
        expect(looks, 1);
      }
    });

    testWidgets('a dietary profile the own server refused: a minute after it '
        'was shortened', (tester) async {
      await openApp(tester);
      await s.setProvider(AiProvider.server);
      await s.setServerBaseUrl('https://10.0.0.5');
      await s.setServerApiKey('k');
      await s.blockAutomaticAnalysis('profileTooLong');
      await s.setDietaryProfile('short');
      await tester.pump(const Duration(seconds: 59));
      expect(looks, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(looks, 1);
    });
  });

  // Why the photos were refused goes with the old sign-in: the new one can be
  // another account's, with a plan of its own.
  for (final (what, refusal) in [
    ('the old sign-in had expired', _notNow()),
    ('its usage window is closed', _notNow(named: const Duration(minutes: 10))),
    (
      'its plan lacks the model',
      const AnalysisOutcome(
          error: 'The server cannot use the selected model: it requires usage '
              'credits.',
          wall: Duration.zero)
    ),
  ]) {
    test('Connect Claude: the photos that waited are looked for as soon as the '
        'server has the new sign-in ($what); a refused code starts nothing',
        () async {
      final s = await onServer();
      var signedIn = false;
      final rig = app(
          s, 4, (n) => signedIn ? foodReply('Meal $n', 100.0 + n) : refusal);
      Future<void> look() =>
          rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
      await look();
      final server = ServerAnalyzer(s, client: MockClient((req) async {
        expect(req.url.path, '/api/claude_auth/complete');
        signedIn = (jsonDecode(req.body) as Map)['code'] == 'good#state';
        return signedIn
            ? http.Response('{"ok": true}', 200)
            : http.Response(
                '{"error": "complete_failed", "reason": "no"}', 502);
      }));
      // As AppServices.init hands it to the pages (production_wiring_test);
      // the look is Retry's.
      final connect = connectClaudeThenLook(server.completeClaudeAuth,
          settings: s, look: () async {
        await s.endScanWait();
        await look();
      });

      rig.analyzer.sent.clear();
      expect(await connect('bad#state'), isNotNull);
      await pumpEventQueue();
      expect(rig.analyzer.sent, isEmpty);
      expect(s.canAutoAnalyze, isFalse);

      expect(await connect('good#state'), isNull);
      await pumpEventQueue();
      expect(rig.analyzer.sent, [1, 2, 3, 4]);
      expect(rig.dao.meals, hasLength(4));
      expect(rig.row.last, 'idle');
      expect((await engine()).canAutoAnalyze, isTrue,
          reason: 'a background run may look too');
    });
  }

  test('a refusal under a key that was replaced meanwhile counts for nothing',
      () async {
    final s = await onServer();
    final rig = app(s, 5, (_) => _notNow());
    rig.analyzer.onSend = (_) => s.setServerApiKey('another');
    await rig.catchUp(shouldContinue: () => s.canAutoAnalyze);
    expect(rig.analyzer.sent, [1, 2, 3, 4, 5]);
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

    test('three photos a run while the service cannot answer, and no other '
        'one is read; the record says why they were left; all are taken in '
        'order later', () async {
      await onServer();
      answer = (_) => _notNow();
      final (first, record) = await run();
      expect(first, [1, 2, 3]);
      expect(library.reads, ['p1', 'p2', 'p3']);
      expect(record.stopReason, BackgroundStop.paused);
      expect(record.left, {BackgroundLeft.unreachable: 6});
      expect(library.dao.ledger, isEmpty);

      now = now.add(backgroundScanFrequency);
      expect((await run()).$1, [1, 2, 3]);
      now = now.add(backgroundScanFrequency);
      expect((await run()).$1, [1, 2, 4]);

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
        expect(sent.length, inInclusiveRange(1, 3), reason: 'run $i');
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
      library.reads.clear();
      now = now.add(const Duration(minutes: 29));
      expect((await run()).$1, isEmpty);
      expect(library.reads, isEmpty);
      await createSettingsStore(open).reloadAutoScanBlock();
      expect(open.canAutoAnalyze, isFalse);
      now = now.add(const Duration(minutes: 1));
      expect((await run()).$1, hasLength(2));
    });
  });
}
