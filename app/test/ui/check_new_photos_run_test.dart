// The background run the Check new photos action starts (2026-11-28):
// what it returns to its caller, the trigger in its entry, its limits as
// parameters, the rule that a second run does nothing, and that every
// state the action names reads and sends nothing and has its own line.
// The action's own line building is in intent_scan_test.dart.
import 'dart:async';
import 'dart:convert';

import 'package:calorie_tracker/core/ai_consent.dart' show aiConsentRoute;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/platform_decode.dart'
    show isHeadlessEngine;
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/intent_scan.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary;
import '../support/photo_scan_rig.dart'
    show ScriptedAnalyzer, foodReply, leftoverReply, serverBusyReply;
import 'background_glue_test.dart' show EmittingIntake, MemoryKeyStore, photo;
import 'fakes.dart' show FakeDao;

final DateTime t0 = DateTime.utc(2026, 11, 20, 18, 15);

Future<(AppSettings, SharedPreferences)> settingsFor(
    {bool watcher = true,
    String? key = 'k',
    Map<String, Object> extra = const {}}) async {
  SharedPreferences.setMockInitialValues({
    'settings.watcher_enabled': watcher,
    'settings.lookback_days': 2,
    ...extra,
  });
  final prefs = await SharedPreferences.getInstance();
  final keys = MemoryKeyStore();
  if (key != null) keys.data['gemini_api_key'] = key;
  return (await AppSettings.load(prefs: prefs, keyStore: keys), prefs);
}

List<BackgroundRunRecord> runsIn(SharedPreferences prefs) =>
    decodeBackgroundRuns(prefs.getString(backgroundRunsPrefsKey));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    isHeadlessEngine = false;
    debugRequireHttpsServerOverride = null;
  });

  group('a guard state reads and sends nothing, and has its own line', () {
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();

    /// One iOS run (stopWithoutConsent, as _runAfterLaunch passes on iOS)
    /// over a 2-photo window; what it read and sent, and how it ended.
    Future<({int scans, int sent, String? stop, BackgroundRunSummary s})> run(
        AppSettings settings, SharedPreferences prefs,
        {Future<bool?> Function()? access, List<IntakePhoto>? batch}) async {
      final intake = EmittingIntake()..batch = batch ?? [photo(1), photo(2)];
      final analyzer = ScriptedAnalyzer();
      final recorder = BackgroundRunRecorder(prefs,
          platform: 'ios', trigger: BackgroundTrigger.shortcuts);
      await recorder.begin();
      final tally = RunTally();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(
            dao: FakeDao(),
            analyzer: analyzer,
            hasher: (b) async => 'hash-${b.first}',
            thumbnailer: (_) async => null),
        showMealCard: (_, _, {payload}) async {},
        launchRecorded: true,
        recorder: recorder,
        photoAccess: access,
        stopWithoutConsent: true,
        recentFirstWindow: iosRecentFirstWindow,
        tally: tally,
      );
      final summary = tally.summary(
          ok: true,
          record: recorder.current,
          trigger: BackgroundTrigger.shortcuts);
      return (
        scans: intake.scans,
        sent: analyzer.sent.length,
        stop: recorder.current?.stopReason,
        s: summary,
      );
    }

    test('Watch Camera Roll off', () async {
      final (s, prefs) = await settingsFor(watcher: false);
      final r = await run(s, prefs);
      expect((r.scans, r.sent, r.stop), (0, 0, BackgroundStop.watcherOff));
      expect(checkNewPhotosLine(en, r.s),
          'Watch Camera Roll is off in Chopstats, so no photo was checked.');
      expect(checkNewPhotosLine(zh, r.s), '筷拍的「监控相册」已关闭，没有检查照片。');
    });

    test('no AI service chosen, or no key', () async {
      final (s, prefs) = await settingsFor(key: null);
      final r = await run(s, prefs);
      expect((r.scans, r.sent, r.stop), (0, 0, BackgroundStop.noKey));
      expect(checkNewPhotosLine(en, r.s),
          'No AI service is set up in Chopstats, so no photo was checked.');
      expect(checkNewPhotosLine(zh, r.s), '筷拍还没有设置 AI 服务，没有检查照片。');
    });

    test('an own-server address that is not https://', () async {
      debugRequireHttpsServerOverride = true;
      final (s, prefs) = await settingsFor(key: null);
      await s.setProvider(AiProvider.server);
      await s.setServerBaseUrl('http://10.0.0.5');
      await s.setServerApiKey('upload-key');
      await s.setAiConsent(aiConsentRoute('server', 'claude'), granted: true);
      final r = await run(s, prefs);
      expect((r.scans, r.sent, r.stop), (0, 0, BackgroundStop.needsHttps));
      expect(checkNewPhotosLine(en, r.s),
          'Your server address in Chopstats does not start with https://, so '
          'no photo was checked.');
      expect(checkNewPhotosLine(zh, r.s),
          '筷拍里你的服务器地址不是以 https:// 开头的，没有检查照片。');
    });

    test('automatic analysis paused', () async {
      final (s, prefs) = await settingsFor(extra: {
        'settings.quota_pause_until':
            DateTime.now().add(const Duration(hours: 3)).toIso8601String(),
      });
      final r = await run(s, prefs);
      expect((r.scans, r.sent, r.stop), (0, 0, BackgroundStop.paused));
      expect(checkNewPhotosLine(en, r.s),
          'Automatic analysis is paused in Chopstats, so no photo was '
          'checked. Open Chopstats to see why.');
    });

    test('sharing with the AI service stopped: no photo is even read (it '
        'used to read each one for the send to refuse it)', () async {
      final (s, prefs) = await settingsFor();
      await s.setAiConsent(s.activeAiConsentRoute, granted: false);
      final r = await run(s, prefs);
      expect((r.scans, r.sent, r.stop), (0, 0, BackgroundStop.noConsent));
      expect(checkNewPhotosLine(en, r.s),
          'Sharing with your AI service is stopped in Chopstats, so no photo '
          'was checked.');
      expect(checkNewPhotosLine(zh, r.s), '筷拍已停止向你的 AI 服务发送内容，没有检查照片。');
      // Android's run (no stopWithoutConsent) is as it was: the scan reads,
      // the send gate refuses each photo, nothing is sent.
      final android = EmittingIntake()..batch = [photo(1)];
      final analyzer = ScriptedAnalyzer();
      await headlessBackfillWith(
        settings: s,
        prefs: prefs,
        intake: android,
        pipeline: () async => PhotoPipeline(
            dao: FakeDao(),
            analyzer: analyzer,
            hasher: (b) async => 'hash-${b.first}',
            thumbnailer: (_) async => null,
            sendGate: aiSendGateFor(s)),
        showMealCard: (_, _, {payload}) async {},
      );
      expect((android.scans, analyzer.sent.length), (1, 0));
    });

    test('no photo access', () async {
      final (s, prefs) = await settingsFor();
      final r = await run(s, prefs, batch: const [], access: () async => false);
      expect((r.sent, r.stop), (0, BackgroundStop.noPermission));
      expect(checkNewPhotosLine(en, r.s),
          'Chopstats may not read your photos, so no photo was checked. Allow '
          'access in iPhone Settings.');
    });
  });

  group('the summary', () {
    /// A run over the real watcher and pipeline: [assets] listed, the
    /// analyzer answering by first byte.
    Future<(BackgroundRunSummary, BackgroundRunRecorder)> scan(
        List<FakeAsset> assets, ScriptedAnalyzer analyzer,
        {FakeDao? dao}) async {
      final (settings, prefs) = await settingsFor();
      final library = FakePhotoLibrary()..assets = assets;
      final recorder = BackgroundRunRecorder(prefs,
          platform: 'ios', clock: () => t0, trigger: BackgroundTrigger.shortcuts);
      await recorder.begin();
      final tally = RunTally();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: LibraryPhotoIntake(
            lookbackDays: () => 2,
            library: library,
            clock: () => t0,
            onBackfillListed: recorder.listed),
        pipeline: () async => PhotoPipeline(
            dao: dao ?? FakeDao(),
            analyzer: analyzer,
            hasher: (b) async => 'hash-${b.first}',
            thumbnailer: (_) async => null),
        showMealCard: (_, _, {payload}) async {},
        clock: () => t0,
        launchRecorded: true,
        recorder: recorder,
        tally: tally,
      );
      return (
        tally.summary(
            ok: true,
            record: recorder.current,
            trigger: BackgroundTrigger.shortcuts),
        recorder
      );
    }

    FakeAsset asset(String id, int n, int minutesBefore) => FakeAsset(
        id,
        'IMG_$id.HEIC',
        t0.toLocal().subtract(Duration(minutes: minutesBefore)),
        Uint8List.fromList([n, 0, 0]));

    test('new meals are counted apart from leftover deductions, and photos '
        'left are counted', () async {
      final analyzer = ScriptedAnalyzer();
      analyzer.script[1] = (_) => foodReply('Curry', 800);
      analyzer.script[2] = (_) => leftoverReply();
      analyzer.script[3] = (_) => serverBusyReply;
      final (s, recorder) = await scan([
        asset('meal', 1, 50),
        asset('leftovers', 2, 40),
        asset('busy', 3, 30),
        asset('not-food', 4, 20),
      ], analyzer);
      expect(recorder.current!.saved, 2,
          reason: 'the entry counts both, as it always has');
      expect((s.meals, s.leftovers, s.waiting, s.checkedNoMeal, s.listed),
          (1, 1, 1, 1, 4));
      expect(
          checkNewPhotosLine(AppLocalizationsEn(), s),
          'Logged 1 meal. Deducted leftovers from 1 meal. 1 more photo is not '
          'checked yet.');
      expect(checkNewPhotosLine(AppLocalizationsZh(), s),
          '已记录 1 餐。已从 1 餐中扣除剩菜。还有 1 张照片没有检查。');
    });

    test('a photo the scan let go unread (its original could not be read) '
        'is waiting, never "no new photos"', () async {
      final analyzer = ScriptedAnalyzer();
      final unreadable = FakeAsset(
          'locked', 'IMG_locked.HEIC', t0.toLocal(), null);
      final (s, _) = await scan([unreadable], analyzer);
      expect((s.listed, s.waiting, s.meals), (1, 1, 0));
      expect(checkNewPhotosLine(AppLocalizationsEn(), s),
          'No meal logged. 1 photo is not checked yet.');
    });

    test('only photos checked before make "no new photos"', () async {
      final dao = FakeDao()..ledger['hash-1'] = IngestionStatus.skipped;
      final (s, _) = await scan([asset('seen', 1, 10)], ScriptedAnalyzer(),
          dao: dao);
      expect((s.listed, s.waiting, s.checkedNoMeal), (1, 0, 0));
      expect(checkNewPhotosLine(AppLocalizationsEn(), s),
          'No new photos to check.');
      final (fresh, _) =
          await scan([asset('new', 5, 10)], ScriptedAnalyzer());
      expect(checkNewPhotosLine(AppLocalizationsEn(), fresh),
          'Checked 1 new photo. No meal was logged.');
    });
  });

  group('runBackgroundScan', () {
    test('records its trigger; a refresh run writes none, exactly as '
        'before', () async {
      for (final trigger in [
        BackgroundTrigger.shortcuts,
        BackgroundTrigger.refresh,
      ]) {
        final (settings, prefs) = await settingsFor(watcher: false);
        final s = await runBackgroundScan(
            isIOS: true,
            trigger: trigger,
            loadPrefs: () async => prefs,
            loadSettings: () async => settings,
            clock: () => t0);
        expect((s.ok, s.stop, s.trigger, s.overlapped),
            (true, BackgroundStop.watcherOff, trigger, false));
        final raw = jsonDecode(prefs.getString(backgroundRunsPrefsKey)!)
            as List<Object?>;
        final entry = raw.first as Map<String, Object?>;
        if (trigger == BackgroundTrigger.refresh) {
          expect(entry.containsKey('trigger'), isFalse);
        } else {
          expect(entry['trigger'], 'shortcuts');
        }
        expect(runsIn(prefs).first.trigger, trigger);
      }
    });

    test('a refresh run while another goes does nothing and writes nothing '
        'of the other\'s', () async {
      final (settings, prefs) = await settingsFor(watcher: false);
      final other = t0.subtract(const Duration(seconds: 6));
      // The other run's stamp and its open entry, as it wrote them.
      await prefs.setString(
          backgroundLastRunPrefsKey, other.toIso8601String());
      final recorder =
          BackgroundRunRecorder(prefs, platform: 'ios', clock: () => other);
      await recorder.begin();
      final before = prefs.getString(backgroundRunsPrefsKey);
      final s = await runBackgroundScan(
          isIOS: true,
          loadPrefs: () async => prefs,
          loadSettings: () async => settings,
          clock: () => t0);
      expect((s.ok, s.overlapped, s.stop), (true, true, null));
      expect(prefs.getString(backgroundRunsPrefsKey), before);
      expect(prefs.getString(backgroundLastRunPrefsKey), other.toIso8601String());
      // That run finished: the next one runs.
      await recorder.finish(BackgroundStop.done);
      final next = await runBackgroundScan(
          isIOS: true,
          loadPrefs: () async => prefs,
          loadSettings: () async => settings,
          clock: () => t0);
      expect(next.overlapped, isFalse);
      // Android has no such rule (WorkManager never overlaps its job).
      await prefs.setString(backgroundLastRunPrefsKey, t0.toIso8601String());
      final android = await runBackgroundScan(
          isIOS: false,
          loadPrefs: () async => prefs,
          loadSettings: () async => settings,
          clock: () => t0.add(const Duration(seconds: 1)));
      expect(android.overlapped, isFalse);
    });

    // Review, 2026-11-28: the refresh run that skipped wrote nothing at
    // all, so the action's runner counted its engine as running for 30 s;
    // an action that came meanwhile waited 12 s and said another check was
    // running when none was. It now leaves one key of its own for the
    // runner (HeadlessScanRunner.refreshGoing reads it), and nothing else.
    test('a refresh run that skips leaves only its own note that it is over',
        () async {
      final (settings, prefs) = await settingsFor(watcher: false);
      // The action's engine is running: its flag, its stamp, its entry.
      final action = t0.subtract(const Duration(seconds: 5));
      await prefs.setString(intentRunPrefsKey, action.toIso8601String());
      await prefs.setString(
          backgroundLastRunPrefsKey, action.toIso8601String());
      await BackgroundRunRecorder(prefs,
              platform: 'ios',
              clock: () => action,
              trigger: BackgroundTrigger.shortcuts)
          .begin();
      Map<String, Object?> store() =>
          {for (final k in prefs.getKeys()) k: prefs.get(k)};
      final before = store();
      final s = await runBackgroundScan(
          isIOS: true,
          loadPrefs: () async => prefs,
          loadSettings: () async => settings,
          clock: () => t0);
      expect(s.overlapped, isTrue);
      expect(store(), {
        ...before,
        refreshSkippedPrefsKey: t0.toUtc().toIso8601String(),
      });
      expect(refreshSkippedPrefsKey, 'background.refresh_skipped_iso');
    });

    // Review, 2026-11-28: an action run whose engine the runner destroyed
    // (the user stopped it, or its backstop) leaves its entry open and its
    // stamp fresh. Taken for a run still going, the next action said
    // another check was running for up to 25 s. The runner already starts
    // one action run at a time and waits for a refresh engine, so the
    // action's runs do not ask.
    test("the action's runs are not stopped by an entry left open, or by "
        'their own engine flag', () async {
      final (settings, prefs) = await settingsFor(watcher: false);
      final cut = t0.subtract(const Duration(seconds: 8));
      await prefs.setString(intentRunPrefsKey, t0.toIso8601String());
      await prefs.setString(backgroundLastRunPrefsKey, cut.toIso8601String());
      await BackgroundRunRecorder(prefs,
              platform: 'ios',
              clock: () => cut,
              trigger: BackgroundTrigger.shortcuts)
          .begin();
      final s = await runBackgroundScan(
          isIOS: true,
          trigger: BackgroundTrigger.shortcuts,
          loadPrefs: () async => prefs,
          loadSettings: () async => settings,
          clock: () => t0);
      expect((s.overlapped, s.stop), (false, BackgroundStop.watcherOff));
      expect(checkNewPhotosLine(AppLocalizationsEn(), s),
          'Watch Camera Roll is off in Chopstats, so no photo was checked.');
      expect(prefs.getString(refreshSkippedPrefsKey), isNull);
      // A refresh run in the same state skips.
      final refresh = await runBackgroundScan(
          isIOS: true,
          loadPrefs: () async => prefs,
          loadSettings: () async => settings,
          clock: () => t0.add(const Duration(seconds: 1)));
      expect(refresh.overlapped, isTrue);
    });

    test('its limits are parameters: a run ends at the deadline it is given',
        () async {
      final (_, prefs) = await settingsFor();
      var calls = 0;
      DateTime clock() => calls++ == 0
          ? t0
          : t0.add(const Duration(seconds: 3, milliseconds: 960));
      final s = await runBackgroundScan(
        isIOS: true,
        trigger: BackgroundTrigger.shortcuts,
        runDeadline: const Duration(seconds: 4),
        loadPrefs: () async => prefs,
        clock: clock,
        loadSettings: () => Completer<AppSettings>().future,
      ).timeout(const Duration(seconds: 5));
      expect((s.ok, s.stop), (true, BackgroundStop.budget));
      expect(checkNewPhotosLine(AppLocalizationsEn(), s),
          'The check ran out of time. Open Chopstats to check new photos.');
    });

    test('a run that throws: the summary carries it, and workmanager\'s '
        'dispatcher still gets the throw', () async {
      final (_, prefs) = await settingsFor();
      final s = await runBackgroundScan(
          isIOS: true,
          loadPrefs: () async => prefs,
          clock: () => t0,
          // Throws past its own catch: the load's caller records it.
          loadSettings: () async => throw StateError('locked'));
      expect(s.ok, isTrue);
      expect(s.stop, 'error:StateError');
      final failing = await runBackgroundScan(
          isIOS: true,
          loadPrefs: () async => throw const FileSystemExceptionStub(),
          clock: () => t0);
      expect(failing.error, isA<FileSystemExceptionStub>());
      await expectLater(
          runHeadlessBackfill(
              isIOS: true,
              loadPrefs: () async => throw const FileSystemExceptionStub(),
              clock: () => t0),
          throwsA(isA<FileSystemExceptionStub>()));
      expect(checkNewPhotosLine(AppLocalizationsEn(), failing),
          'The check stopped on an error. See Recent background scans in '
          'Chopstats.');
    });
  });

  group('otherBackgroundRunGoing', () {
    Future<SharedPreferences> store(Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues(values);
      return SharedPreferences.getInstance();
    }

    String entries(List<BackgroundRunRecord> runs) =>
        jsonEncode([for (final r in runs) r.toJson()]);

    test('a stamp under 25 s old with that run\'s entry open, or not '
        'written yet: going; finished, older, or in the future: not', () async {
      final launched = t0.subtract(const Duration(seconds: 10));
      final open = BackgroundRunRecord(
          start: launched.add(const Duration(milliseconds: 5)), platform: 'ios');
      final finished = BackgroundRunRecord(
          start: launched.add(const Duration(milliseconds: 5)),
          end: launched.add(const Duration(seconds: 4)),
          platform: 'ios',
          stopReason: BackgroundStop.done);
      final earlier = BackgroundRunRecord(
          start: launched.subtract(const Duration(minutes: 30)),
          end: launched.subtract(const Duration(minutes: 29)),
          platform: 'ios',
          stopReason: BackgroundStop.done);
      Future<bool> going(DateTime? stamp, BackgroundRunRecord? newest) async {
        final prefs = await store({
          if (stamp != null) backgroundLastRunPrefsKey: stamp.toIso8601String(),
          if (newest != null) backgroundRunsPrefsKey: entries([newest]),
        });
        return otherBackgroundRunGoing(prefs, now: t0);
      }

      expect(await going(launched, open), isTrue);
      expect(await going(launched, earlier), isTrue, reason: 'not written yet');
      expect(await going(launched, null), isTrue);
      expect(await going(launched, finished), isFalse);
      expect(
          await going(t0.subtract(backgroundRunOverlapWindow), open), isFalse);
      expect(await going(t0.add(const Duration(seconds: 3)), open), isFalse);
      expect(await going(null, open), isFalse);
      expect(backgroundRunOverlapWindow, const Duration(seconds: 25));
    });

    test('the action\'s own engine flag stops a refresh run, and goes stale '
        'after 30 s', () async {
      Future<bool> going(DateTime flag) async {
        final prefs =
            await store({intentRunPrefsKey: flag.toIso8601String()});
        return otherBackgroundRunGoing(prefs, now: t0);
      }

      expect(await going(t0.subtract(const Duration(seconds: 2))), isTrue);
      expect(await going(t0.subtract(intentRunFlagMaxAge)), isFalse);
    });
  });

  test('the action\'s entry point is wired to a run started by Shortcuts, '
      'and answers on its channel whatever happens', () async {
    const channel = MethodChannel('test/intentscan');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'onScreen' ? false : null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final (_, prefs) = await settingsFor(extra: {'settings.app_language': 'zh'});
    final reply = await answerIntentScan(channel,
        nativeLaunch: t0.toIso8601String(),
        loadPrefs: () async => prefs,
        scan: ({nativeLaunch, stopOffering}) async {
          expect(nativeLaunch, t0.toIso8601String());
          expect(stopOffering!(), isFalse);
          throw StateError('engine');
        });
    expect(reply['line'], '这次检查因错误停止了，详见筷拍的「最近的后台扫描」。');
    expect(reply['stop'], 'error:StateError');
    expect(calls.map((c) => c.method), ['onScreen', 'done']);
    expect(calls.last.arguments, reply);
  });
}

/// A throw from the store itself.
class FileSystemExceptionStub implements Exception {
  const FileSystemExceptionStub();
}
