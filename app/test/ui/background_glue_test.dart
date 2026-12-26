// Background-glue wiring (spec §6.4 integrator layer): headless drain
// semantics, watermark handling, guard rails, periodic-job registration,
// and the app-shell resume catch-up. This wiring was MISSING entirely at
// first device use — the watcher only worked while the app was foreground —
// so these tests pin every seam of the fix.
import 'dart:async';
import 'dart:convert' show jsonEncode, utf8;
import 'dart:io' show Directory;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:calorie_tracker/core/app_channel.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/core/outcome_kind.dart' show AnalysisErrorKind;
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart'
    show GeminiAnalyzer;
import 'package:calorie_tracker/services/analyzer/normalize.dart'
    show kAnalysisJpegQuality, kAnalysisLongSidePx, normalizeForAnalysis;
import 'package:calorie_tracker/services/analyzer/platform_decode.dart'
    show decodeForUpload, imageIOChannel, isHeadlessEngine;
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart'
    show OpenAiCompatAnalyzer, ServerAnalyzer;
import 'package:calorie_tracker/services/photo/app_open.dart';
import 'package:calorie_tracker/services/photo/background.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/background_schedule.dart';
import 'package:calorie_tracker/services/photo/deferred_assets.dart';
import 'package:calorie_tracker/services/photo/food_prefilter.dart';
import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/services/photo/photo_changes.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/run_traffic.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/services/report/notifications.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/services/store/storefront.dart'
    show storefrontChannelName;
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/coach_strings.dart'
    show localizationsFor, notificationChannelFor;
import 'package:calorie_tracker/ui/outcome_text.dart'
    show autoScanPausedNotice;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/play_channel.dart'
    show watchRetiredNoticeOwed;
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart'
    show
        BackoffPolicy,
        Constraints,
        ExistingPeriodicWorkPolicy,
        NetworkType,
        WorkmanagerPlatform;

import '../support/held_timers.dart';
import '../support/photo_scan_rig.dart' show ScriptedAnalyzer;
import 'fakes.dart';

/// Intake whose backfillScan delivers a scripted batch — mimics the real
/// LibraryPhotoIntake (sink-awaited delivery when attached; stream else).
class EmittingIntake implements PhotoIntake {
  final _controller = StreamController<IntakePhoto>.broadcast();
  List<IntakePhoto> batch = const [];
  List<DateTime?> safeFrontiers = const []; // parallel to batch; pads null
  final List<DateTime?> sinceArgs = [];
  final List<bool> newestDayFirstArgs = [];
  final List<RecentFirst?> recentFirstArgs = [];
  int scans = 0;
  bool throwAfterEmit = false; // scan-abort simulation (library query died)
  DateTime? frontier; // returned from a completed scan
  Future<bool> Function(IntakePhoto, DateTime?)? _sink;

  @override
  Stream<IntakePhoto> get photos => _controller.stream;

  @override
  void attachSink(
          Future<bool> Function(IntakePhoto photo, DateTime? safeFrontier)?
              sink) =>
      _sink = sink;

  /// Photos the scan left unread because shouldContinue said stop.
  int unread = 0;

  /// Like the real intake's passOver (deferred_assets.dart): such a photo
  /// is counted covered without being read or offered.
  bool Function(String assetId)? passOver;

  /// What was asked of the intake, in order: 'scan', 'late'.
  final List<String> calls = [];

  @override
  Future<DateTime?> backfillScan(
      {int lookbackDays = 0,
      DateTime? since,
      bool Function()? shouldContinue,
      Future<void> Function(DateTime safeFrontier)? onCovered,
      bool newestDayFirst = false,
      RecentFirst? recentFirst}) async {
    calls.add('scan');
    scans++;
    sinceArgs.add(since);
    newestDayFirstArgs.add(newestDayFirst);
    recentFirstArgs.add(recentFirst);
    for (var i = 0; i < batch.length; i++) {
      if (passOver?.call(batch[i].assetId) ?? false) continue;
      // Asked before the (here notional) byte read, like the real intake.
      if (shouldContinue != null && !shouldContinue()) {
        unread++;
        continue;
      }
      final sink = _sink;
      final safe = i < safeFrontiers.length ? safeFrontiers[i] : null;
      if (sink != null) {
        // Backpressured, like the real intake.
        final terminal = await sink(batch[i], safe);
        if (terminal && safe != null) await onCovered?.call(safe);
      } else {
        _controller.add(batch[i]);
      }
    }
    if (throwAfterEmit) throw StateError('library query died mid-scan');
    return frontier;
  }

  /// The late-import pass (design G1b), like the real intake's: each
  /// photo through the sink with no safeFrontier, the budget asked first.
  List<IntakePhoto> lateBatch = const [];
  int lateUnread = 0;

  /// Late photos the sink released: they stay in the cursor's carry.
  final List<String> lateReleased = [];

  @override
  Future<void> lateImportScan({bool Function()? shouldContinue}) async {
    calls.add('late');
    for (final p in lateBatch) {
      if (shouldContinue != null && !shouldContinue()) {
        lateUnread++;
        continue;
      }
      final sink = _sink;
      if (sink == null) {
        _controller.add(p);
      } else if (!await sink(p, null)) {
        lateReleased.add(p.assetId);
      }
    }
  }

  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

class MemoryKeyStore implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

class RecordingScheduler implements BackgroundScheduler {
  final List<String> calls = [];
  Duration? frequency;
  Map<String, dynamic>? inputData;
  ExistingPeriodicWorkPolicy? policy;

  @override
  Future<void> initialize(Function dispatcher) async => calls.add('init');

  @override
  Future<void> registerPeriodic(String uniqueName, String taskName,
      {required Duration frequency,
      Map<String, dynamic>? inputData,
      ExistingPeriodicWorkPolicy? existingWorkPolicy}) async {
    calls.add('register:$uniqueName:$taskName');
    this.frequency = frequency;
    this.inputData = inputData;
    policy = existingWorkPolicy;
  }

  @override
  Future<void> cancelByUniqueName(String uniqueName) async =>
      calls.add('cancel:$uniqueName');
}

/// Registering fails, behind the cancel that iOS's sync makes first.
class _FailingScheduler extends RecordingScheduler {
  @override
  Future<void> registerPeriodic(String uniqueName, String taskName,
          {required Duration frequency,
          Map<String, dynamic>? inputData,
          ExistingPeriodicWorkPolicy? existingWorkPolicy}) async =>
      throw PlatformException(code: 'x');
}

/// Tells of its cancel, as it takes the request iOS holds away.
class _CancellingScheduler extends RecordingScheduler {
  _CancellingScheduler(this.onCancel);

  final void Function() onCancel;

  @override
  Future<void> cancelByUniqueName(String uniqueName) async {
    await super.cancelByUniqueName(uniqueName);
    onCancel();
  }
}

/// The workmanager plugin's platform side: what the real
/// [WorkmanagerScheduler] hands it, constraints included.
class _RecordingWorkmanager extends WorkmanagerPlatform {
  final List<String> calls = [];
  Constraints? constraints;
  ExistingPeriodicWorkPolicy? policy;

  @override
  Future<void> initialize(Function callbackDispatcher,
          {bool isInDebugMode = false}) async =>
      calls.add('init');

  @override
  Future<void> cancelByUniqueName(String uniqueName) async =>
      calls.add('cancel:$uniqueName');

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
  }) async {
    calls.add('register:$uniqueName:$taskName');
    this.constraints = constraints;
    policy = existingWorkPolicy;
  }
}

IntakePhoto photo(int n) => IntakePhoto(
    Uint8List.fromList([n, n, n]), 'asset$n', 'IMG_$n.jpg');

/// Intake that spends [before] (reading and hashing the photos ahead of
/// it, iCloud downloads included) and only then offers [photo].
class _LateIntake implements PhotoIntake {
  _LateIntake(this.photo, {required this.before});
  final IntakePhoto photo;
  final Duration before;
  Future<bool> Function(IntakePhoto, DateTime?)? _sink;

  @override
  Stream<IntakePhoto> get photos => const Stream.empty();

  @override
  void attachSink(
          Future<bool> Function(IntakePhoto photo, DateTime? safeFrontier)?
              sink) =>
      _sink = sink;

  @override
  Future<DateTime?> backfillScan(
      {int lookbackDays = 0,
      DateTime? since,
      bool Function()? shouldContinue,
      Future<void> Function(DateTime safeFrontier)? onCovered,
      bool newestDayFirst = false,
      RecentFirst? recentFirst}) async {
    await Future<void>.delayed(before);
    await _sink?.call(photo, null);
    return null;
  }

  @override
  Future<void> lateImportScan({bool Function()? shouldContinue}) async {}

  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

/// A FakeDao that notes WHEN a reservation was released.
class _ReleaseClockDao extends FakeDao {
  _ReleaseClockDao(this.clock);
  final DateTime Function() clock;
  DateTime? releasedAt;

  @override
  Future<void> releasePhotoHash(String imageHash, {String? ownerStamp}) {
    releasedAt = clock();
    return super.releasePhotoHash(imageHash, ownerStamp: ownerStamp);
  }
}

/// A FakeDao whose reservation and release can each be held back: a
/// database the open app is holding.
class _SlowDao extends FakeDao {
  /// While set, a reservation waits here before it is taken.
  Completer<void>? reserveGate;

  /// While set, a release waits here before it is done.
  Completer<void>? releaseGate;

  /// How many reservations and releases were asked for.
  int reserves = 0, releases = 0;

  @override
  Future<PhotoReservationResult> reservePhotoHash(String imageHash,
      {required String source,
      bool reclaimDeliberate = false,
      bool separateMeal = false,
      String assetId = '',
      DateTime? capturedAt}) async {
    reserves++;
    await reserveGate?.future;
    return super.reservePhotoHash(imageHash,
        source: source,
        reclaimDeliberate: reclaimDeliberate,
        separateMeal: separateMeal,
        assetId: assetId,
        capturedAt: capturedAt);
  }

  @override
  Future<void> releasePhotoHash(String imageHash, {String? ownerStamp}) async {
    releases++;
    await releaseGate?.future;
    return super.releasePhotoHash(imageHash, ownerStamp: ownerStamp);
  }
}

/// An [EmittingIntake] whose scan, once its batch is delivered (every
/// photo's verdict reported: [delivered]), waits for [end] before it
/// returns: a run that has not reached its own end yet.
class _OpenEndedIntake extends EmittingIntake {
  final Completer<void> delivered = Completer<void>();
  final Completer<void> end = Completer<void>();

  @override
  Future<DateTime?> backfillScan(
      {int lookbackDays = 0,
      DateTime? since,
      bool Function()? shouldContinue,
      Future<void> Function(DateTime safeFrontier)? onCovered,
      bool newestDayFirst = false,
      RecentFirst? recentFirst}) async {
    final frontier = await super.backfillScan(
        lookbackDays: lookbackDays,
        since: since,
        shouldContinue: shouldContinue,
        onCovered: onCovered,
        newestDayFirst: newestDayFirst,
        recentFirst: recentFirst);
    delivered.complete();
    await end.future;
    return frontier;
  }
}

/// A pipeline that answers each photo with the next scripted outcome —
/// for outcome kinds a FakeAnalyzer cannot reach on its own.
class _ScriptedPipeline extends PhotoPipeline {
  _ScriptedPipeline(this.outcomes)
      : super(dao: FakeDao(), analyzer: FakeAnalyzer());
  final List<PhotoOutcome> outcomes;
  var _next = 0;

  @override
  Future<PhotoOutcome> process(IntakePhoto photo) async =>
      outcomes[_next++];
}

/// FakeDao that fires a callback on each saveMeal — used to observe the
/// watermark state at the moment each photo lands.
class _CheckpointSpyDao extends FakeDao {
  _CheckpointSpyDao(this.onSave);
  final void Function() onSave;
  @override
  Future<int> saveMeal(Meal meal,
      {IngestionStatus? markStatus, String? ownerStamp}) {
    onSave();
    return super
        .saveMeal(meal, markStatus: markStatus, ownerStamp: ownerStamp);
  }
}

Future<AppSettings> settingsWith(
    {String? key,
    bool watcher = true,
    int lookback = 2,
    DateTime? quotaPauseUntil}) async {
  SharedPreferences.setMockInitialValues({
    'settings.watcher_enabled': watcher,
    'settings.lookback_days': lookback,
    if (quotaPauseUntil != null)
      'settings.quota_pause_until': quotaPauseUntil.toIso8601String(),
  });
  final prefs = await SharedPreferences.getInstance();
  final keys = MemoryKeyStore();
  if (key != null) keys.data['gemini_api_key'] = key;
  return AppSettings.load(prefs: prefs, keyStore: keys);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('drainBackfill', () {
    test('waits for every emitted photo to finish processing', () async {
      final intake = EmittingIntake()..batch = [photo(1), photo(2), photo(3)];
      final dao = FakeDao();
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': true, 'food_items': []},
            isFood: true,
            wall: Duration.zero);
      final drain = await drainBackfill(
          intake, PhotoPipeline(dao: dao, analyzer: analyzer));
      expect(drain.scanCompleted, isTrue);
      expect(drain.outcomes, hasLength(3));
      expect(drain.outcomes.map((o) => o.kind),
          everyElement(PhotoOutcomeKind.saved));
      expect(dao.meals, hasLength(3)); // effects landed BEFORE drain returned
    });

    test('a scan abort still processes emitted photos, flags incomplete',
        () async {
      final intake = EmittingIntake()
        ..batch = [photo(1)]
        ..throwAfterEmit = true;
      final dao = FakeDao();
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': true, 'food_items': []},
            isFood: true,
            wall: Duration.zero);
      final drain = await drainBackfill(
          intake, PhotoPipeline(dao: dao, analyzer: analyzer));
      expect(drain.scanCompleted, isFalse);
      expect(drain.outcomes, hasLength(1)); // emitted photo NOT abandoned
      expect(dao.meals, hasLength(1));
    });

    test('past the deadline photos are RELEASED, not processed (iOS ~30 s)',
        () async {
      // The iOS refresh grant is ~30 s; a photo offered after the budget
      // must come back next run, not be burned as failed — and the
      // outcomes list must not claim it.
      final intake = EmittingIntake()..batch = [photo(1), photo(2), photo(3)];
      final dao = FakeDao();
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': true, 'food_items': []},
            isFood: true,
            wall: Duration.zero);
      var now = DateTime(2026, 9, 30, 12, 0, 0);
      final deadline = DateTime(2026, 9, 30, 12, 0, 15);
      final drain = await drainBackfill(
          intake, PhotoPipeline(dao: dao, analyzer: analyzer),
          deadline: deadline,
          clock: () => now,
          onOutcome: (_, _, _) async {
            now = now.add(const Duration(seconds: 10)); // each photo: 10 s
          });
      expect(drain.outcomes, hasLength(2), reason: '0 s and 10 s fit');
      expect(drain.cutShort, isTrue);
      expect(dao.meals, hasLength(2));
      // No deadline: everything is processed (Android path unchanged).
      final again = await drainBackfill(
          EmittingIntake()..batch = [photo(4)],
          PhotoPipeline(dao: dao, analyzer: analyzer));
      expect(again.cutShort, isFalse);
    });

    test('past the deadline the intake is told to stop BEFORE reading, and '
        'every photo it left counts as released', () async {
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2), photo(3), photo(4)];
      final dao = FakeDao();
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': true, 'food_items': []},
            isFood: true,
            wall: Duration.zero);
      var now = DateTime(2026, 9, 30, 12, 0, 0);
      final drain = await drainBackfill(
          intake, PhotoPipeline(dao: dao, analyzer: analyzer),
          deadline: DateTime(2026, 9, 30, 12, 0, 15),
          clock: () => now,
          onOutcome: (_, _, _) async {
            now = now.add(const Duration(seconds: 10));
          });
      expect(drain.outcomes, hasLength(2));
      expect(intake.unread, 2, reason: 'photos 3 and 4 were never read');
      expect(drain.cutShort, isTrue);
      expect(drain.deadlineReleases, 2);
    });

    // Review, 2026-10-19: the offer budget let a second photo start with
    // 7 s left before the run's deadline — mostly analyzed on the server,
    // then cut off unsaved.
    group('finishBy: a photo that cannot finish is not started', () {
      final t0 = DateTime(2026, 10, 19, 12, 0, 0);
      final deadline = t0.add(const Duration(seconds: 15));
      final finishBy = t0.add(const Duration(seconds: 22));

      /// Each photo's processing moves the clock by the next of [takes].
      Future<(BackfillDrain, EmittingIntake, FakeDao)> drain(
          List<Duration> takes,
          {DateTime? start}) async {
        var now = start ?? t0;
        var i = 0;
        final intake = EmittingIntake()
          ..batch = [for (var n = 1; n <= takes.length; n++) photo(n)];
        final dao = FakeDao();
        final analyzer = FakeAnalyzer()
          ..nextPhotoOutcome = const AnalysisOutcome(
              analysis: {'is_food': true, 'food_items': []},
              isFood: true,
              wall: Duration.zero)
          ..onAnalyze = () async => now = now.add(takes[i++]);
        final d = await drainBackfill(
            intake, PhotoPipeline(dao: dao, analyzer: analyzer),
            deadline: deadline, finishBy: finishBy, clock: () => now);
        return (d, intake, dao);
      }

      test('after a 10 s photo, one with 8 s left is not read, though the '
          'offer budget is still open', () async {
        final (d, intake, dao) = await drain(
            [const Duration(seconds: 10), const Duration(seconds: 1)],
            start: t0.add(const Duration(seconds: 4)));
        expect(dao.meals, hasLength(1));
        expect(intake.unread, 1, reason: 'at 14 s: 8 s left < 10 s');
        expect((d.cutShort, d.deadlineReleases), (true, 1));
      });

      test('after a 13 s retry (busy server), nothing more starts',
          () async {
        final (d, intake, _) = await drain(
            [const Duration(seconds: 13), const Duration(seconds: 1)],
            start: t0.add(const Duration(seconds: 1)));
        expect(d.outcomes, hasLength(1));
        expect(intake.unread, 1, reason: 'at 14 s: 8 s left < 13 s');
      });

      test('fast photos keep going until the offer budget ends', () async {
        final (d, _, dao) = await drain(
            List.filled(8, const Duration(seconds: 3)),
            start: t0.add(const Duration(seconds: 2)));
        // Offered at 2, 5, 8, 11, 14 s; at 17 s the budget has ended.
        expect(dao.meals, hasLength(5));
        expect(d.deadlineReleases, 3);
      });

      test('the first photo has no pace to go by: the offer budget alone '
          'admits it', () async {
        final (d, _, dao) = await drain([const Duration(seconds: 20)],
            start: t0.add(const Duration(seconds: 14)));
        expect(dao.meals, hasLength(1));
        expect(d.cutShort, isFalse);
      });

      test('no finishBy (Android): the offer budget alone, as before',
          () async {
        var now = t0.add(const Duration(seconds: 5));
        final dao = FakeDao();
        final d = await drainBackfill(
            EmittingIntake()..batch = [photo(1), photo(2)],
            PhotoPipeline(
                dao: dao,
                analyzer: FakeAnalyzer()
                  ..nextPhotoOutcome = const AnalysisOutcome(
                      analysis: {'is_food': true, 'food_items': []},
                      isFood: true,
                      wall: Duration.zero)
                  ..onAnalyze =
                      () async => now = now.add(const Duration(seconds: 9))),
            deadline: deadline,
            clock: () => now);
        expect(dao.meals, hasLength(2), reason: 'offered at 5 s and 14 s');
        expect(d.cutShort, isFalse);
      });
    });

    test('unsubscribes its listener afterwards', () async {
      final intake = EmittingIntake()..batch = [photo(1)];
      final dao = FakeDao();
      final analyzer = FakeAnalyzer();
      await drainBackfill(intake, PhotoPipeline(dao: dao, analyzer: analyzer));
      final before = dao.ledger.length;
      await intake.backfillScan(); // nobody listening now
      await pumpEventQueue();
      expect(dao.ledger.length, before);
    });
  });

  // 2026-10-18: one entry per background run, rewritten at every step
  // (background_runs.dart) — the record the frozen-watermark days lacked.
  group('the background-run record', () {
    late SharedPreferences prefs;
    final t0 = DateTime.utc(2026, 10, 18, 3, 0);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    Future<BackgroundRunRecorder> begun() async {
      final r = BackgroundRunRecorder(prefs, platform: 'ios', clock: () => t0);
      await r.begin();
      return r;
    }

    BackgroundRunRecord stored() =>
        decodeBackgroundRuns(prefs.getString(backgroundRunsPrefsKey)).single;

    AnalyzerService food() => FakeAnalyzer()
      ..nextPhotoOutcome = const AnalysisOutcome(
          analysis: {'is_food': true, 'food_items': []},
          isFood: true,
          wall: Duration.zero);

    // Android 16's job quotas can stop a run early, and workmanager's
    // onStopped gives Dart no signal: the next run says what happened.
    test('a run that starts after one that never finished labels that one '
        'stopped by the system', () async {
      final killed =
          BackgroundRunRecorder(prefs, platform: 'android', clock: () => t0);
      await killed.begin();
      await killed.stage(BackgroundRunStage.scan);
      await killed.offered(); // stopped here, mid-photo
      final next = BackgroundRunRecorder(prefs,
          platform: 'android',
          clock: () => t0.add(const Duration(minutes: 30)));
      await next.begin();
      final runs =
          decodeBackgroundRuns(prefs.getString(backgroundRunsPrefsKey));
      expect(runs, hasLength(2));
      final before = runs[1];
      expect(before.stopReason, BackgroundStop.stoppedBySystem);
      expect(before.finished, isFalse, reason: 'its end is unknown');
      expect((before.stage, before.offered, before.analyzed),
          (BackgroundRunStage.photo, 1, 0),
          reason: 'the step it was on stays');
      expect(runs.first.stopReason, isNull, reason: 'the new run is running');
      // A run that did finish keeps its own reason.
      await next.finish(BackgroundStop.done);
      await BackgroundRunRecorder(prefs, platform: 'android', clock: () => t0)
          .begin();
      expect(
          decodeBackgroundRuns(prefs.getString(backgroundRunsPrefsKey))[1]
              .stopReason,
          BackgroundStop.done);
    });

    test('a full run: every count, the watermark it reached, "done"',
        () async {
      final settings = await settingsWith(key: 'k');
      final frontier = DateTime.utc(2026, 10, 18, 2, 40);
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2)]
        ..safeFrontiers = [DateTime.utc(2026, 10, 18, 2, 30), frontier]
        ..frontier = frontier;
      final recorder = await begun();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: food()),
        showMealCard: (_, _, {payload}) async {},
        clock: () => t0,
        recorder: recorder,
        photoAccess: () async => true,
      );
      final r = stored();
      expect(r.finished, isTrue);
      expect(r.stopReason, BackgroundStop.done);
      expect((r.offered, r.analyzed, r.saved, r.released), (2, 2, 2, 0));
      expect(r.watermarkAfter, frontier);
    });

    test('killed mid-analysis (iOS expired the grant): the entry already '
        'says "processing a photo", 1 read, 0 processed', () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1)];
      final never = Completer<void>();
      final analyzer = FakeAnalyzer()..onAnalyze = () => never.future;
      final recorder = await begun();
      unawaited(headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(
            dao: FakeDao(),
            analyzer: analyzer,
            hasher: (b) async => md5.convert(b).toString()),
        showMealCard: (_, _, {payload}) async {},
        clock: () => t0,
        recorder: recorder,
      ));
      for (var i = 0; i < 50 && recorder.current!.offered == 0; i++) {
        await pumpEventQueue();
      }
      // The process dies here; only what reached the store survives.
      final r = stored();
      expect(r.finished, isFalse);
      expect(r.stage, BackgroundRunStage.photo);
      expect((r.offered, r.analyzed), (1, 0));
    });

    test('the time budget: the photo it never started counts as left for '
        'later, and the reason is "budget"', () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1), photo(2)];
      var now = t0;
      final recorder = await begun();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: food()),
        showMealCard: (_, _, {payload}) async =>
            now = now.add(const Duration(seconds: 20)),
        clock: () => now,
        budget: const Duration(seconds: 15),
        recorder: recorder,
      );
      final r = stored();
      expect(r.stopReason, BackgroundStop.budget);
      expect((r.offered, r.analyzed, r.saved, r.released), (1, 1, 1, 1));
      expect(r.left, {BackgroundLeft.notOffered: 1});
    });

    test('a deferred photo (retryable) counts as left for later', () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1)];
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            error: 'rate limit', retryable: true, wall: Duration.zero);
      final recorder = await begun();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: analyzer),
        showMealCard: (_, _, {payload}) async {},
        clock: () => t0,
        recorder: recorder,
      );
      expect((stored().analyzed, stored().released), (1, 1));
    });

    // 2026-11-28: the entry said how many photos were left for later and
    // never why, so the phone could not answer "why was nothing logged".
    test('each photo left for later is recorded with its reason', () async {
      final settings = await settingsWith(key: 'k');
      final recorder = await begun();
      PhotoOutcome kept(String message, AnalysisErrorKind kind) =>
          PhotoOutcome(PhotoOutcomeKind.failed, message,
              retryable: true, errorKind: kind);
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: EmittingIntake()
          ..batch = [for (var n = 1; n <= 7; n++) photo(n)],
        pipeline: () async => _ScriptedPipeline([
          kept('busy', AnalysisErrorKind.serverBusy),
          kept('over the limit', AnalysisErrorKind.rateLimited),
          kept('no connection', AnalysisErrorKind.network),
          // Left for the app (a decode this engine cannot do), and held
          // by another run: neither is the AI service's doing.
          kept('decode failed', AnalysisErrorKind.badPhoto),
          const PhotoOutcome(PhotoOutcomeKind.inFlight, 'held',
              retryable: true),
          // Verdicts: not left at all.
          const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food'),
          const PhotoOutcome(PhotoOutcomeKind.failed, 'bad reply',
              errorKind: AnalysisErrorKind.badResponse),
        ]),
        showMealCard: (_, _, {payload}) async {},
        clock: () => t0,
        recorder: recorder,
      );
      final r = stored();
      expect(r.left, {
        BackgroundLeft.busy: 2,
        BackgroundLeft.unreachable: 1,
        BackgroundLeft.other: 2,
      });
      expect((r.analyzed, r.released), (7, 5));
    });

    // The same, from what a real analyzer says: the own server's "busy"
    // (after its in-place tries) and a server that cannot be reached.
    test('a busy server and an unreachable one are told apart from what the '
        'analyzer answers', () async {
      final settings =
          await AppSettings.load(prefs: prefs, keyStore: MemoryKeyStore());
      await settings.setProvider(AiProvider.server);
      await settings.setServerBaseUrl('https://10.0.0.5');
      await settings.setServerApiKey('k');
      await settings.setWatcherEnabled(true);
      var requests = 0;
      final server = MockClient((_) async {
        // The first photo's three tries meet a busy server; the second
        // photo's meet none at all.
        if (requests++ < 3) {
          return http.Response(
              jsonEncode({'reason': 'Claude CLI busy', 'retry': true}), 503);
        }
        throw http.ClientException('Connection refused');
      });
      final recorder = await begun();
      final dao = FakeDao();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: EmittingIntake()..batch = [photo(1), photo(2)],
        pipeline: () async => PhotoPipeline(
            dao: dao,
            analyzer: ServerAnalyzer(settings,
                client: server,
                normalizer: (b) async => b,
                sleep: (_) async {}),
            hasher: (b) async => md5.convert(b).toString()),
        showMealCard: (_, _, {payload}) async {},
        clock: () => t0,
        recorder: recorder,
      );
      final r = stored();
      expect(r.left,
          {BackgroundLeft.busy: 1, BackgroundLeft.unreachable: 1});
      expect((r.offered, r.analyzed, r.saved, r.released), (2, 2, 0, 2));
      expect(dao.ledger, isEmpty, reason: 'both released for the next run');
    });

    test('the guards name themselves: watcher off, no key, paused',
        () async {
      Future<String?> stopFor(AppSettings settings) async {
        final recorder = await begun();
        await headlessBackfillWith(
          settings: settings,
          prefs: prefs,
          intake: EmittingIntake()..batch = [photo(1)],
          pipeline: () async => fail('no pipeline past a guard'),
          showMealCard: (_, _, {payload}) async {},
          clock: () => t0,
          recorder: recorder,
        );
        return recorder.current!.stopReason;
      }

      expect(await stopFor(await settingsWith(key: 'k', watcher: false)),
          BackgroundStop.watcherOff);
      expect(await stopFor(await settingsWith(key: null)),
          BackgroundStop.noKey);
      expect(
          await stopFor(await settingsWith(
              key: 'k',
              quotaPauseUntil: DateTime.now().add(const Duration(hours: 3)))),
          BackgroundStop.paused);
    });

    test('nothing listed + no photo access → "no_permission"; with access '
        'it is just a quiet "done"', () async {
      Future<String?> stopFor(bool? access) async {
        final settings = await settingsWith(key: 'k');
        final recorder = await begun();
        await headlessBackfillWith(
          settings: settings,
          prefs: prefs,
          intake: EmittingIntake(),
          pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: food()),
          showMealCard: (_, _, {payload}) async {},
          clock: () => t0,
          recorder: recorder,
          photoAccess: () async => access,
        );
        return recorder.current!.stopReason;
      }

      expect(await stopFor(false), BackgroundStop.noPermission);
      expect(await stopFor(true), BackgroundStop.done);
      expect(await stopFor(null), BackgroundStop.done,
          reason: 'unknown access is not a verdict');
    });

    test('a scan that died is recorded by its error class', () async {
      final settings = await settingsWith(key: 'k');
      final recorder = await begun();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: EmittingIntake()..throwAfterEmit = true,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: food()),
        showMealCard: (_, _, {payload}) async {},
        clock: () => t0,
        recorder: recorder,
        photoAccess: () async => true,
      );
      expect(stored().stopReason, 'error:StateError');
    });

    // 2026-10-19: iOS kills a run still going ~30 s after launch; the
    // BGTask then never completes and the photo stays reserved.
    group('the whole-run deadline (finishWithinGrant)', () {
      test('a photo stuck in flight still ends the run: success, recorded '
          'as budget, and the entry stays final', () async {
        final settings = await settingsWith(key: 'k');
        final never = Completer<void>();
        final analyzer = FakeAnalyzer()..onAnalyze = () => never.future;
        final recorder = await begun();
        final dao = FakeDao();
        final pipeline = PhotoPipeline(
            dao: dao,
            analyzer: analyzer,
            hasher: (b) async => md5.convert(b).toString());
        final stuck = headlessBackfillWith(
          settings: settings,
          prefs: prefs,
          intake: EmittingIntake()..batch = [photo(1), photo(2)],
          pipeline: () async => pipeline,
          showMealCard: (_, _, {payload}) async {},
          clock: () => t0,
          recorder: recorder,
        );
        final ok = await finishWithinGrant(stuck,
            left: const Duration(milliseconds: 40),
            recorder: recorder,
            abandon: () async {
              await pipeline.abandon();
            });
        expect(ok, isTrue, reason: 'the reply is what completes the BGTask');
        // The reply destroys the engine: the photo in flight would never
        // finish, so its reservation is released BEFORE the reply — no
        // 'processing' row to refuse the next run and the app for 30 min.
        expect(dao.ledger.values, isNot(contains(IngestionStatus.processing)));
        var r = stored();
        expect(r.finished, isTrue);
        expect(r.stopReason, BackgroundStop.budget);
        expect((r.offered, r.analyzed), (1, 0));
        // The abandoned run reporting late cannot reopen the entry.
        await recorder.processed(saved: true, released: false);
        await recorder.checkpoint(t0);
        r = stored();
        expect((r.stage, r.analyzed, r.saved),
            (BackgroundRunStage.done, 0, 0));
      });

      test('a stuck abandon cannot hold the reply past its limit', () async {
        final recorder = await begun();
        final ok = await finishWithinGrant(Completer<bool>().future,
            left: Duration.zero,
            recorder: recorder,
            abandon: () => Completer<void>().future,
            abandonLimit: const Duration(milliseconds: 20));
        expect(ok, isTrue);
        expect(stored().stopReason, BackgroundStop.budget);
      });

      group('RunInFlight: the photo the deadline cuts off', () {
        final deadline = t0.add(iosRunDeadline);

        /// One run cut off by the deadline with the photo still in its
        /// analyzer and nothing sent for it yet (a FakeAnalyzer makes no
        /// request: to the run it is a photo still being prepared), the
        /// photo offered [offeredAfter] into the run.
        Future<void> cutOff(FakeDao dao,
            {Duration offeredAfter = const Duration(seconds: 5)}) async {
          final pipeline = PhotoPipeline(
              dao: dao,
              analyzer: FakeAnalyzer()
                ..onAnalyze = () => Completer<void>().future,
              hasher: (b) async => md5.convert(b).toString());
          final run = RunInFlight(
              deadline: deadline, clock: () => t0.add(offeredAfter))
            ..pipeline = pipeline
            ..deferred = await DeferredAssets.load(prefs);
          run.offered();
          unawaited(pipeline.process(photo(1)));
          while (!dao.ledger.values.contains(IngestionStatus.processing)) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
          await run.abandon();
          expect(dao.ledger.values,
              isNot(contains(IngestionStatus.processing)),
              reason: 'released, so the next run can take it');
        }

        test('with the full window and nothing sent, three cuts pass it '
            'over (this engine cannot get it ready in any run); two do not',
            () async {
          final dao = FakeDao();
          await cutOff(dao);
          await cutOff(dao);
          expect((await DeferredAssets.load(prefs)).passOver('asset1'),
              isFalse);
          await cutOff(dao);
          expect((await DeferredAssets.load(prefs)).passOver('asset1'),
              isTrue,
              reason: 'the app logs it; newer photos stop waiting behind it');
          final e = decodeDeferredAssets(
                  prefs.getString(deferredAssetsPrefsKey))
              .single;
          expect((e.count, e.cuts), (0, 3));
          // Nothing built yet (the deadline hit during the settings load):
          // nothing to release, nothing noted.
          await RunInFlight(deadline: deadline).abandon();
        });

        test('offered late (less than slowPhotoWindow left), the cut is '
            'never counted against it', () async {
          final dao = FakeDao();
          final late = iosRunDeadline -
              slowPhotoWindow +
              const Duration(milliseconds: 1);
          for (var run = 0; run < 4; run++) {
            await cutOff(dao, offeredAfter: late);
          }
          expect(prefs.getString(deferredAssetsPrefsKey), isNull);
          // Exactly the window counts.
          await cutOff(dao, offeredAfter: iosRunDeadline - slowPhotoWindow);
          expect(
              decodeDeferredAssets(prefs.getString(deferredAssetsPrefsKey))
                  .single
                  .cuts,
              1);
        });

        // Review 2026-11-19 (R9): Android's run has 9 minutes and stops
        // offering at 7, so every photo had more than iOS's 15 s left and
        // every cut counted: a photo offered late, as a hung server
        // answered nothing, was passed over after three such runs and got
        // no background log or meal card until the app opened. Since
        // 2026-11-28 a cut with a request out counts on neither platform
        // (the tests after this group); these keep Android's own window
        // for the cuts that still can, with nothing sent.
        group('Android', () {
          /// One Android run cut off at its deadline, the photo offered
          /// [offeredAfter] into the run, as runHeadlessBackfill builds it.
          Future<void> androidCut(FakeDao dao, Duration offeredAfter) async {
            final pipeline = PhotoPipeline(
                dao: dao,
                analyzer: FakeAnalyzer()
                  ..onAnalyze = () => Completer<void>().future,
                hasher: (b) async => md5.convert(b).toString());
            final run = RunInFlight(
                deadline: t0.add(androidRunDeadline),
                window: androidSlowPhotoWindow,
                clock: () => t0.add(offeredAfter))
              ..pipeline = pipeline
              ..deferred = await DeferredAssets.load(prefs);
            run.offered();
            unawaited(pipeline.process(photo(1)));
            while (!dao.ledger.values.contains(IngestionStatus.processing)) {
              await Future<void>.delayed(const Duration(milliseconds: 1));
            }
            await run.endAtDeadline();
            expect(dao.ledger.values,
                isNot(contains(IngestionStatus.processing)));
          }

          test('a photo offered late (6:50 in) is never counted against',
              () async {
            final dao = FakeDao();
            for (var run = 0; run < 4; run++) {
              await androidCut(
                  dao, const Duration(minutes: 6, seconds: 50));
            }
            expect(prefs.getString(deferredAssetsPrefsKey), isNull,
                reason: '2:10 is not one full attempt of the slowest '
                    'analyzer');
            expect((await DeferredAssets.load(prefs)).passOver('asset1'),
                isFalse);
          });

          test('a photo still being prepared after Android\'s full window '
              'counts: three pass it over, as on iOS', () async {
            final dao = FakeDao();
            for (var run = 0; run < 3; run++) {
              await androidCut(dao, const Duration(seconds: 5));
            }
            expect((await DeferredAssets.load(prefs)).passOver('asset1'),
                isTrue);
          });
        });

        // P1: the server (or a VPN, or the network) hangs through two
        // runs. The photo used to be passed over for good in the third,
        // healthy run: the watermark moved past it and it got no
        // background log or meal card. (With a FakeAnalyzer nothing is
        // sent, so these two cuts are of the kind that still counts; the
        // real hung server is the group after P2.)
        test('P1: after two hung runs, a healthy third run logs the photo',
            () async {
          final settings = await settingsWith(key: 'k');
          final dao = FakeDao();
          Future<void> runOnce(FakeAnalyzer analyzer, {Duration? cutAfter})
              async {
            final inFlight = RunInFlight(deadline: deadline, clock: () => t0);
            final deferred = inFlight.deferred = await DeferredAssets.load(prefs);
            final run = headlessBackfillWith(
              settings: settings,
              prefs: prefs,
              intake: EmittingIntake()
                ..batch = [photo(1)]
                ..passOver = deferred.passOver,
              pipeline: () async => inFlight.pipeline = PhotoPipeline(
                  dao: dao,
                  analyzer: analyzer,
                  hasher: (b) async => md5.convert(b).toString()),
              showMealCard: (_, _, {payload}) async {},
              clock: () => t0,
              budget: iosBackgroundBudget,
              startedAt: t0,
              finishBy: deadline,
              photoOffered: inFlight.offered,
              deferred: deferred,
              recorder: await begun(),
            );
            if (cutAfter == null) {
              await run;
            } else {
              await finishWithinGrant(run,
                  left: cutAfter,
                  recorder: BackgroundRunRecorder(prefs, platform: 'ios'),
                  abandon: inFlight.abandon);
            }
          }

          for (var hung = 0; hung < 2; hung++) {
            await runOnce(
                FakeAnalyzer()..onAnalyze = () => Completer<void>().future,
                cutAfter: const Duration(milliseconds: 40));
            expect(dao.ledger.values,
                isNot(contains(IngestionStatus.processing)));
          }
          expect(dao.meals, isEmpty);
          await runOnce(FakeAnalyzer()
            ..nextPhotoOutcome = const AnalysisOutcome(
                analysis: {'is_food': true, 'food_items': []},
                isFood: true,
                wall: Duration.zero));
          expect(dao.meals, hasLength(1),
              reason: 'offered again, not passed over');
          expect(prefs.getString(deferredAssetsPrefsKey), isNull,
              reason: 'its verdict forgets the cuts');
        });

        // P2: an older photo eats the start of the run (a busy server's
        // in-place retries), so the next one is offered late and cut off,
        // run after run, though it was never slow.
        test('P2: a photo offered after a slow one is never passed over',
            () async {
          final settings = await settingsWith(key: 'k');
          final dao = FakeDao();
          for (var run = 0; run < 4; run++) {
            var now = t0.add(const Duration(seconds: 4));
            var calls = 0;
            final analyzer = FakeAnalyzer();
            analyzer.onAnalyze = () async {
              if (calls++ == 0) {
                // The older photo: 6 s, then a retryable failure.
                now = now.add(const Duration(seconds: 6));
                analyzer.nextPhotoOutcome = const AnalysisOutcome(
                    error: 'busy', retryable: true, wall: Duration.zero);
                return;
              }
              await Completer<void>().future; // the newer one hangs
            };
            final inFlight = RunInFlight(deadline: deadline, clock: () => now);
            final deferred = inFlight.deferred = await DeferredAssets.load(prefs);
            final scan = headlessBackfillWith(
              settings: settings,
              prefs: prefs,
              intake: EmittingIntake()
                ..batch = [photo(1), photo(2)]
                ..passOver = deferred.passOver,
              pipeline: () async => inFlight.pipeline = PhotoPipeline(
                  dao: dao,
                  analyzer: analyzer,
                  hasher: (b) async => md5.convert(b).toString()),
              showMealCard: (_, _, {payload}) async {},
              clock: () => now,
              budget: iosBackgroundBudget,
              startedAt: t0,
              finishBy: deadline,
              photoOffered: inFlight.offered,
              deferred: deferred,
            );
            await finishWithinGrant(scan,
                left: const Duration(milliseconds: 40),
                recorder: await begun(),
                abandon: inFlight.abandon);
            expect(calls, 2, reason: 'run $run: the newer photo was started');
          }
          expect(prefs.getString(deferredAssetsPrefsKey), isNull,
              reason: 'offered 10 s in: 12 s left is not the full window');
          expect(dao.ledger.values,
              isNot(contains(IngestionStatus.processing)));
        });

        // 2026-11-28. The comment here said a photo cut off while the
        // server or the network hung "costs nothing more than the retry";
        // the code counted every cut with the full window, whatever the
        // run had been waiting for, and three of them passed the photo
        // over until the app was opened. The run now goes by what its
        // analyzer sent for the photo (run_traffic.dart): a real analyzer
        // here, sending through the run's own client as production does.
        group('what the run was waiting for decides whether a cut counts',
            () {
          Future<AppSettings> ownServer() async {
            final s = await AppSettings.load(
                prefs: prefs, keyStore: MemoryKeyStore());
            await s.setProvider(AiProvider.server);
            await s.setServerBaseUrl('https://10.0.0.5');
            await s.setServerApiKey('k');
            await s.setWatcherEnabled(true);
            return s;
          }

          http.Response busy() => http.Response(
              jsonEncode({'reason': 'Claude CLI busy', 'retry': true}), 503);

          /// One iOS run cut off at its deadline with photo(1) in flight,
          /// offered 5 s in (the full window). [server] answers the
          /// analyzer's requests; [decode] and [wait] are its decode and
          /// its wait before another try (each never ends when null is
          /// not given). The cut comes once [reached] says the photo is
          /// where the test wants it.
          Future<CutOffAt> cut(
            FakeDao dao, {
            required http.Client server,
            required bool Function() reached,
            Future<Uint8List?> Function(Uint8List)? decode,
            Future<void> Function(Duration)? wait,
            BackgroundRunRecorder? recorder,
          }) async {
            final run = RunInFlight(
                deadline: deadline,
                clock: () => t0.add(const Duration(seconds: 5)),
                client: server)
              ..deferred = await DeferredAssets.load(prefs)
              ..recorder = recorder;
            final pipeline = run.pipeline = PhotoPipeline(
                dao: dao,
                analyzer: ServerAnalyzer(await ownServer(),
                    client: run.traffic,
                    normalizer: decode ?? (b) async => b,
                    sleep: wait ?? (_) => Completer<void>().future),
                hasher: (b) async => md5.convert(b).toString());
            run.offered();
            unawaited(pipeline.process(photo(1)));
            for (var i = 0; i < 500 && !reached(); i++) {
              await Future<void>.delayed(const Duration(milliseconds: 1));
            }
            expect(reached(), isTrue, reason: 'the photo never got there');
            expect(dao.ledger.values, contains(IngestionStatus.processing));
            final at = run.traffic.cutOffAt;
            await run.abandon();
            expect(dao.ledger.values,
                isNot(contains(IngestionStatus.processing)),
                reason: 'released, so the next run can take it');
            return at;
          }

          Future<bool> passedOver() async =>
              (await DeferredAssets.load(prefs)).passOver('asset1');

          test('its request was out and unanswered (a hung network, a busy '
              'server that holds it, a slow answer): never counted',
              () async {
            final dao = FakeDao();
            for (var run = 0; run < 4; run++) {
              var asked = false;
              expect(
                  await cut(dao,
                      server: MockClient((_) {
                        asked = true;
                        return Completer<http.Response>().future;
                      }),
                      reached: () => asked),
                  CutOffAt.waiting);
            }
            expect(prefs.getString(deferredAssetsPrefsKey), isNull);
            expect(await passedOver(), isFalse);
          });

          test('the server said it was busy, and the analyzer was waiting '
              'to try again: never counted', () async {
            final dao = FakeDao();
            for (var run = 0; run < 4; run++) {
              var waiting = false;
              expect(
                  await cut(dao,
                      server: MockClient((_) async => busy()),
                      wait: (_) {
                        waiting = true;
                        return Completer<void>().future;
                      },
                      reached: () => waiting),
                  CutOffAt.busy);
            }
            expect(prefs.getString(deferredAssetsPrefsKey), isNull);
            expect(await passedOver(), isFalse);
          });

          test('the server could not be reached: never counted', () async {
            final dao = FakeDao();
            for (var run = 0; run < 4; run++) {
              var waiting = false;
              expect(
                  await cut(dao,
                      server: MockClient((_) async =>
                          throw http.ClientException('Connection refused')),
                      wait: (_) {
                        waiting = true;
                        return Completer<void>().future;
                      },
                      reached: () => waiting),
                  CutOffAt.unreachable);
            }
            expect(prefs.getString(deferredAssetsPrefsKey), isNull);
            expect(await passedOver(), isFalse);
          });

          // The protection that stays: one photo this engine cannot get
          // ready (the Oct 14 to 18 decode that never finished) must not
          // eat every run and hold the watermark until the app opens.
          test('still being decoded, nothing sent: counted, and three pass '
              'it over', () async {
            final dao = FakeDao();
            Future<void> stuckDecode() async {
              var decoding = false;
              expect(
                  await cut(dao,
                      server: MockClient(
                          (_) async => fail('nothing may be sent')),
                      decode: (_) {
                        decoding = true;
                        return Completer<Uint8List?>().future;
                      },
                      reached: () => decoding),
                  CutOffAt.preparing);
            }

            await stuckDecode();
            await stuckDecode();
            expect(await passedOver(), isFalse);
            await stuckDecode();
            expect(await passedOver(), isTrue);
            expect(
                decodeDeferredAssets(prefs.getString(deferredAssetsPrefsKey))
                    .single
                    .cuts,
                3);
          });

          // The run's record: why the photo the deadline cut off was
          // left. It used to show only as "1 read, 0 processed".
          test('the run\'s entry says what the cut photo was waiting for, '
              'and counts it as left for later', () async {
            Future<BackgroundRunRecord> entryAfter(
                Future<CutOffAt> Function(BackgroundRunRecorder r)
                    cutOnce) async {
              SharedPreferences.setMockInitialValues({});
              prefs = await SharedPreferences.getInstance();
              final recorder = await begun();
              await recorder.offered();
              await cutOnce(recorder);
              // As finishWithinGrant does right after the release.
              await recorder.finish(BackgroundStop.budget);
              return stored();
            }

            Future<void> forever(Duration _) => Completer<void>().future;

            var asked = false;
            var e = await entryAfter((r) => cut(FakeDao(),
                server: MockClient((_) {
                  asked = true;
                  return Completer<http.Response>().future;
                }),
                reached: () => asked,
                recorder: r));
            expect(e.left, {BackgroundLeft.deadline: 1});
            expect((e.offered, e.analyzed, e.released, e.stopReason),
                (1, 0, 1, BackgroundStop.budget));

            var waiting = false;
            e = await entryAfter((r) => cut(FakeDao(),
                server: MockClient((_) async => busy()),
                wait: (d) {
                  waiting = true;
                  return forever(d);
                },
                reached: () => waiting,
                recorder: r));
            expect(e.left, {BackgroundLeft.busy: 1});

            waiting = false;
            e = await entryAfter((r) => cut(FakeDao(),
                server: MockClient((_) async =>
                    throw http.ClientException('Connection refused')),
                wait: (d) {
                  waiting = true;
                  return forever(d);
                },
                reached: () => waiting,
                recorder: r));
            expect(e.left, {BackgroundLeft.unreachable: 1});

            var decoding = false;
            e = await entryAfter((r) => cut(FakeDao(),
                server: MockClient((_) async => fail('nothing may be sent')),
                decode: (_) {
                  decoding = true;
                  return Completer<Uint8List?>().future;
                },
                reached: () => decoding,
                recorder: r));
            expect(e.left, {BackgroundLeft.preparing: 1});
            expect(e.released, 1);
          });

          test('no photo held when the deadline comes (the scan was still '
              'listing, or the run past its last photo): nothing is said',
              () async {
            final recorder = await begun();
            final run = RunInFlight(deadline: deadline)..recorder = recorder;
            await run.abandon(); // no pipeline yet
            run.pipeline = PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer());
            await run.abandon(); // a pipeline holding nothing
            await recorder.finish(BackgroundStop.budget);
            expect(stored().left, isEmpty);
            expect(stored().released, 0);
          });

          // Review, 2026-11-28. The cut counts the photo the deadline cut
          // off, and that photo's own verdict can still come: while it
          // is being released (milliseconds on iOS), or on Android during
          // the summary's re-arm after it. Counted too, one photo showed
          // as two left for later: released 2, {deadline: 1, other: 1}.
          group('the photo the deadline cut off is counted once, and only '
              'when it was left', () {
            http.Response answer() => http.Response(
                jsonEncode({
                  'ok': true,
                  'analysis': {
                    'is_food': true,
                    'meal_description': 'Noodles',
                    'food_items': [],
                  },
                }),
                200);

            /// One run with photo(1) handed to its pipeline (offered at
            /// the run start: the full window), as runHeadlessBackfill
            /// builds it. [server] answers the analyzer; [intake]'s scan
            /// stays open until its `end` is completed.
            Future<
                ({
                  RunInFlight inFlight,
                  Future<bool> run,
                  _OpenEndedIntake intake,
                  BackgroundRunRecorder recorder,
                })> started(
              FakeDao dao, {
              required http.Client server,
              Future<String> Function(Uint8List)? hasher,
              Future<Uint8List?> Function(Uint8List)? thumbnailer,
              bool android = false,
              Future<void> Function()? rearm,
            }) async {
              final settings = await ownServer();
              final recorder = await begun();
              final inFlight = RunInFlight(
                  deadline: android ? t0.add(androidRunDeadline) : deadline,
                  window: android ? androidSlowPhotoWindow : slowPhotoWindow,
                  clock: () => t0,
                  client: server)
                ..deferred = await DeferredAssets.load(prefs)
                ..recorder = recorder
                ..rearm = rearm;
              final intake = _OpenEndedIntake()..batch = [photo(1)];
              final run = headlessBackfillWith(
                settings: settings,
                prefs: prefs,
                intake: intake,
                pipeline: () async => inFlight.pipeline = PhotoPipeline(
                    dao: dao,
                    analyzer: ServerAnalyzer(settings,
                        client: inFlight.traffic, normalizer: (b) async => b),
                    hasher: hasher ?? (b) async => md5.convert(b).toString(),
                    thumbnailer: thumbnailer ?? (_) async => null),
                showMealCard: (_, _, {payload}) async {},
                clock: () => t0,
                photoOffered: inFlight.offered,
                deferred: inFlight.deferred,
                recorder: recorder,
              );
              return (
                inFlight: inFlight,
                run: run,
                intake: intake,
                recorder: recorder,
              );
            }

            Future<void> until(bool Function() reached, String what) async {
              for (var i = 0; i < 500 && !reached(); i++) {
                await Future<void>.delayed(const Duration(milliseconds: 1));
              }
              expect(reached(), isTrue, reason: 'never got to: $what');
            }

            test('its answer lands while it is being released: one photo '
                'left, with what the run was waiting for', () async {
              final dao = _SlowDao()..releaseGate = Completer<void>();
              final reply = Completer<http.Response>();
              var sent = false;
              final s = await started(dao, server: MockClient((_) {
                sent = true;
                return reply.future;
              }));
              await until(() => sent, 'the request');
              // The deadline; the release is slow (a busy database).
              final ended = finishWithinGrant(s.run,
                  left: Duration.zero,
                  recorder: s.recorder,
                  abandon: s.inFlight.abandon);
              await until(() => dao.releases == 1, 'the release');
              // The answer lands, and the abandoned run reports its photo.
              reply.complete(answer());
              await s.intake.delivered.future;
              // Then the release ends, and the deadline's reply goes.
              dao.releaseGate!.complete();
              expect(await ended, isTrue);
              s.intake.end.complete();
              await s.run;
              final r = stored();
              expect((r.offered, r.analyzed, r.saved, r.released),
                  (1, 0, 0, 1));
              expect(r.left, {BackgroundLeft.deadline: 1});
              expect(r.stopReason, BackgroundStop.budget);
              expect(dao.meals, isEmpty, reason: 'a late answer is dropped');
              expect(dao.ledger.values,
                  isNot(contains(IngestionStatus.processing)));
            });

            // Why the cut is counted BEFORE the release: the abandoned
            // run, hearing its photo's verdict, can run on to its own end
            // and close the entry while the release is still waiting.
            test('the abandoned run ends before the release does: the cut is '
                'in its entry all the same', () async {
              final dao = _SlowDao()..releaseGate = Completer<void>();
              final reply = Completer<http.Response>();
              var sent = false;
              final s = await started(dao, server: MockClient((_) {
                sent = true;
                return reply.future;
              }));
              await until(() => sent, 'the request');
              final ended = finishWithinGrant(s.run,
                  left: Duration.zero,
                  recorder: s.recorder,
                  abandon: s.inFlight.abandon);
              await until(() => dao.releases == 1, 'the release');
              reply.complete(answer());
              s.intake.end.complete();
              expect(await s.run, isTrue);
              expect(stored().finished, isTrue,
                  reason: 'the run closed its own entry');
              dao.releaseGate!.complete();
              expect(await ended, isTrue);
              final r = stored();
              expect((r.offered, r.analyzed, r.saved, r.released),
                  (1, 0, 0, 1));
              expect(r.left, {BackgroundLeft.deadline: 1});
              // The deadline cut the run, so it ends as budget ("Used its
              // time"), as when the release is quick. Closed by the run
              // itself, it said done ("Finished.") over a photo left
              // because the time ran out (review, 2026-11-28, second
              // round).
              expect(r.stopReason, BackgroundStop.budget);
            });

            test('Android: its answer lands during the summary\'s re-arm, '
                'after the cut: still one photo', () async {
              final dao = _SlowDao();
              final reply = Completer<http.Response>();
              final rearming = Completer<void>(), rearmed = Completer<void>();
              var sent = false;
              final s = await started(dao,
                  android: true,
                  rearm: () {
                    rearming.complete();
                    return rearmed.future;
                  },
                  server: MockClient((_) {
                    sent = true;
                    return reply.future;
                  }));
              await until(() => sent, 'the request');
              final ended = finishWithinGrant(s.run,
                  left: Duration.zero,
                  recorder: s.recorder,
                  abandon: s.inFlight.endAtDeadline,
                  abandonLimit: androidDeadlineWrapUp);
              await rearming.future; // released; the re-arm is running
              expect(s.recorder.current!.left, {BackgroundLeft.deadline: 1});
              reply.complete(answer());
              await s.intake.delivered.future;
              rearmed.complete();
              expect(await ended, isTrue);
              s.intake.end.complete();
              await s.run;
              final r = stored();
              expect((r.offered, r.analyzed, r.saved, r.released),
                  (1, 0, 0, 1));
              expect(r.left, {BackgroundLeft.deadline: 1});
              expect(r.stopReason, BackgroundStop.budget);
            });

            // Review, 2026-11-28: a photo cut off before its reservation
            // holds nothing to release, so nothing was said of it at all
            // ("1 read, 0 processed, 0 left for later"). It was left like
            // any other. No cut counts against it, as before: only a photo
            // that held its reservation can be passed over for cuts.
            test('cut off while it was still being hashed: left, as not '
                'sent yet, and nothing counts against it', () async {
              final dao = _SlowDao();
              var hashing = false;
              final s = await started(dao,
                  server:
                      MockClient((_) async => fail('nothing may be sent')),
                  hasher: (_) {
                    hashing = true;
                    return Completer<String>().future;
                  });
              await until(() => hashing, 'the hash');
              await s.inFlight.abandon();
              // As finishWithinGrant does right after.
              await s.recorder.finish(BackgroundStop.budget);
              final r = stored();
              expect((r.offered, r.analyzed, r.released), (1, 0, 1));
              expect(r.left, {BackgroundLeft.preparing: 1});
              expect(dao.reserves, 0);
              expect(prefs.getString(deferredAssetsPrefsKey), isNull,
                  reason: 'the full window, and still no cut against it');
            });

            test('cut off while the database had not answered its '
                'reservation: the same, and the reservation that comes '
                'later is given back without a second count', () async {
              final dao = _SlowDao()..reserveGate = Completer<void>();
              final s = await started(dao,
                  server:
                      MockClient((_) async => fail('nothing may be sent')));
              await until(() => dao.reserves == 1, 'the reservation');
              await s.inFlight.abandon();
              expect(s.recorder.current!.left, {BackgroundLeft.preparing: 1});
              // The database answers after all.
              dao.reserveGate!.complete();
              await s.intake.delivered.future;
              expect(dao.releases, 1, reason: 'the pipeline gave it back');
              expect(dao.ledger.values,
                  isNot(contains(IngestionStatus.processing)));
              final r = s.recorder.current!;
              expect((r.offered, r.analyzed, r.released), (1, 0, 1));
              expect(r.left, {BackgroundLeft.preparing: 1});
              expect(prefs.getString(deferredAssetsPrefsKey), isNull);
            });

            // The answer that comes after the cut can also say the photo
            // was done with already: a not-food photo of the hour the run
            // starts behind, read again (only a meal names its photo), whose
            // reservation the database answers "already logged". Counted
            // on top of the cut, it read as left for later and processed.
            test('cut off while the database had not answered its '
                'reservation, which then says "already logged": counted '
                'once, as processed, not left', () async {
              final dao = _SlowDao()..reserveGate = Completer<void>();
              dao.ledger[md5.convert(photo(1).bytes).toString()] =
                  IngestionStatus.skipped;
              final s = await started(dao,
                  server:
                      MockClient((_) async => fail('nothing may be sent')));
              await until(() => dao.reserves == 1, 'the reservation');
              await s.inFlight.abandon();
              expect(s.recorder.current!.left, {BackgroundLeft.preparing: 1},
                  reason: 'all the run can tell at the deadline');
              dao.reserveGate!.complete();
              await s.intake.delivered.future;
              final r = s.recorder.current!;
              expect((r.offered, r.analyzed, r.saved, r.released),
                  (1, 1, 0, 0));
              expect(r.left, isEmpty);
              expect(dao.releases, 0, reason: 'it never held a reservation');
              expect(prefs.getString(deferredAssetsPrefsKey), isNull);
              s.intake.end.complete();
              await s.run;
            });

            // What "nothing held" must NOT be read as. A meal is committed
            // before process() returns: its thumbnail comes after (up to
            // 8 s in the iOS run). A deadline in that time finds nothing
            // held either, and that photo was not left.
            test('a photo whose meal is already saved when the deadline '
                'comes (its thumbnail still on its way) was not left: '
                'nothing is said, and its own verdict counts', () async {
              final dao = _SlowDao();
              final thumb = Completer<Uint8List?>();
              final s = await started(dao,
                  server: MockClient((_) async => answer()),
                  thumbnailer: (_) => thumb.future);
              await until(() => dao.meals.isNotEmpty, 'the save');
              await s.inFlight.abandon();
              var r = stored();
              expect((r.offered, r.analyzed, r.released), (1, 0, 0));
              expect(r.left, isEmpty);
              expect(prefs.getString(deferredAssetsPrefsKey), isNull);
              // Android's engine lives on through the re-arm, so the
              // verdict can still come: counted as what it is.
              thumb.complete(null);
              s.intake.end.complete();
              await s.run;
              r = stored();
              expect((r.offered, r.analyzed, r.saved, r.released),
                  (1, 1, 1, 0));
              expect(r.left, isEmpty);
            });

            // The same photo on Android, through the deadline itself. The
            // run, its verdict counted during the summary's re-arm, reaches
            // its own end and closes the entry. Nothing the deadline cut
            // off was left, yet the entry read "Used its time; the rest
            // waits for the next scan." over "1 logged, 0 left for later"
            // (review, 2026-11-28, third round).
            test('Android: that meal\'s verdict lands during the re-arm and '
                'the run ends on its own: one logged, nothing left, and '
                'the run finished', () async {
              final dao = _SlowDao();
              final thumb = Completer<Uint8List?>();
              final rearming = Completer<void>(), rearmed = Completer<void>();
              final s = await started(dao,
                  android: true,
                  rearm: () {
                    rearming.complete();
                    return rearmed.future;
                  },
                  server: MockClient((_) async => answer()),
                  thumbnailer: (_) => thumb.future);
              await until(() => dao.meals.isNotEmpty, 'the save');
              final ended = finishWithinGrant(s.run,
                  left: Duration.zero,
                  recorder: s.recorder,
                  abandon: s.inFlight.endAtDeadline,
                  abandonLimit: androidDeadlineWrapUp);
              await rearming.future; // released; the re-arm is running
              expect(s.recorder.current!.left, isEmpty,
                  reason: 'nothing held, something sent: not cut off');
              thumb.complete(null);
              s.intake.end.complete();
              await s.run;
              expect(stored().finished, isTrue,
                  reason: 'the run closed its own entry during the re-arm');
              rearmed.complete();
              expect(await ended, isTrue);
              final r = stored();
              expect((r.offered, r.analyzed, r.saved, r.released),
                  (1, 1, 1, 0));
              expect(r.left, isEmpty);
              expect(r.stopReason, BackgroundStop.done);
            });
          });

          // The night of 2026-11-27, as it would have gone on: three runs
          // in a row meet a server busy with another photo. The fourth
          // used to pass the photo over, and it then waited for the app.
          test('three runs that met a busy server, then one that finds it '
              'free: that one logs the photo', () async {
            final settings = await ownServer();
            final dao = FakeDao();
            var serverBusy = true;
            Future<RunInFlight> runOnce({bool cutWhenRefused = false}) async {
              final inFlight = RunInFlight(
                  deadline: deadline,
                  clock: () => t0,
                  client: MockClient((_) async => serverBusy
                      ? busy()
                      : http.Response(
                          jsonEncode({
                            'ok': true,
                            'analysis': {
                              'is_food': true,
                              'meal_description': 'Noodles',
                            },
                          }),
                          200)));
              final deferred =
                  inFlight.deferred = await DeferredAssets.load(prefs);
              final run = headlessBackfillWith(
                settings: settings,
                prefs: prefs,
                intake: EmittingIntake()
                  ..batch = [photo(1)]
                  ..passOver = deferred.passOver,
                pipeline: () async => inFlight.pipeline = PhotoPipeline(
                    dao: dao,
                    analyzer: ServerAnalyzer(settings,
                        client: inFlight.traffic,
                        normalizer: (b) async => b,
                        // The wait before the next try outlasts the run.
                        sleep: (_) => Completer<void>().future),
                    hasher: (b) async => md5.convert(b).toString()),
                showMealCard: (_, _, {payload}) async {},
                clock: () => t0,
                budget: iosBackgroundBudget,
                startedAt: t0,
                finishBy: deadline,
                photoOffered: inFlight.offered,
                deferred: deferred,
                recorder: await begun(),
              );
              if (!cutWhenRefused) {
                await run;
              } else {
                // The deadline comes once the refusal is in (not after a
                // fixed wait, which a loaded machine can outlast or miss).
                for (var i = 0;
                    i < 5000 && inFlight.traffic.cutOffAt != CutOffAt.busy;
                    i++) {
                  await Future<void>.delayed(const Duration(milliseconds: 1));
                }
                await finishWithinGrant(run,
                    left: Duration.zero,
                    recorder: BackgroundRunRecorder(prefs, platform: 'ios'),
                    abandon: inFlight.abandon);
              }
              return inFlight;
            }

            for (var night = 0; night < 3; night++) {
              final cut = await runOnce(cutWhenRefused: true);
              expect((cut.traffic.sent, cut.traffic.cutOffAt),
                  (1, CutOffAt.busy),
                  reason: 'the photo was sent, refused, and waiting to be '
                      'sent again when the deadline came');
              expect(dao.ledger.values,
                  isNot(contains(IngestionStatus.processing)));
            }
            expect(dao.meals, isEmpty);
            expect(prefs.getString(deferredAssetsPrefsKey), isNull,
                reason: 'a busy server is not the photo\'s doing');
            serverBusy = false;
            await runOnce();
            expect(dao.meals, hasLength(1),
                reason: 'offered again, not passed over');
          });
        });
      });

      test('runHeadlessBackfill on iOS ends at the deadline even when the '
          'settings load never returns', () async {
        addTearDown(() => isHeadlessEngine = false);
        // Dart entry at t0; every later reading is 40 ms short of the
        // deadline, so the wrapper has 40 ms of real time left.
        var calls = 0;
        DateTime clock() => calls++ == 0
            ? t0
            : t0.add(iosRunDeadline - const Duration(milliseconds: 40));
        final ok = await runHeadlessBackfill(
          isIOS: true,
          loadPrefs: () async => prefs,
          clock: clock,
          loadSettings: () => Completer<AppSettings>().future,
        ).timeout(const Duration(seconds: 5));
        expect(ok, isTrue, reason: 'the reply completes the BGTask');
        final run =
            decodeBackgroundRuns(prefs.getString(backgroundRunsPrefsKey))
                .first;
        expect(run.stopReason, BackgroundStop.budget);
      });

      // Review 171 (Play push): WorkManager stops a worker after 10
      // minutes and its onStopped tells Dart nothing — the engine is
      // destroyed with the photo in flight still 'processing'. Android's
      // run now ends itself first, through the same wrapper as iOS's.
      test('runHeadlessBackfill on Android ends at its own deadline, 9 '
          'minutes from the run start, recorded as budget', () async {
        addTearDown(() => isHeadlessEngine = false);
        final held = <HeldTimer>[];
        late Future<bool> android;
        holdingTimers(held).run(() {
          android = runHeadlessBackfill(
            isIOS: false,
            loadPrefs: () async => prefs,
            clock: () => t0,
            loadSettings: () => Completer<AppSettings>().future,
          );
        });
        var ended = false;
        unawaited(android.then((_) => ended = true));
        await pumpEventQueue();
        final deadline =
            held.where((t) => t.isActive && t.wait == androidRunDeadline);
        expect(deadline, hasLength(1),
            reason: 'armed for ${held.map((t) => t.wait).toList()}');
        expect(ended, isFalse, reason: 'nothing ends it before then');
        deadline.single.fire();
        expect(await android, isTrue, reason: 'success: no retry storm');
        final run =
            decodeBackgroundRuns(prefs.getString(backgroundRunsPrefsKey))
                .first;
        expect(run.platform, 'android');
        expect(run.stopReason, BackgroundStop.budget);
      });

      test('a run that ends first is the answer, and the deadline never '
          'fires', () async {
        final recorder = await begun();
        final ok = await finishWithinGrant(Future.value(false),
            left: const Duration(milliseconds: 20), recorder: recorder);
        expect(ok, isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(stored().finished, isFalse);
      });

      test('a run that throws first throws (handleBackgroundTask contains '
          'it)', () async {
        final recorder = await begun();
        await expectLater(
            finishWithinGrant(Future<bool>.error(StateError('db')),
                left: const Duration(seconds: 25), recorder: recorder),
            throwsStateError);
      });

      test('the deadline is 22 s from the run start: room for the unmeasured '
          'launch and the teardown inside the ~30 s grant, after the 15 s '
          'offer budget', () {
        expect(iosRunDeadline, const Duration(seconds: 22));
        expect(iosRunDeadline - iosBackgroundBudget,
            greaterThanOrEqualTo(const Duration(seconds: 7)));
      });

      test('Android: 9 minutes, under WorkManager\'s 10-minute stop, after '
          'a 7-minute offer budget', () {
        expect(androidRunDeadline, const Duration(minutes: 9));
        expect(androidBackgroundBudget, const Duration(minutes: 7));
        expect(androidRunDeadline, lessThan(const Duration(minutes: 10)));
      });

      // Review 2026-11-19 (R9): a cut counts only for a photo that had one
      // full attempt of the slowest analyzer, the user's own server's.
      test('Android: a cut counts for a photo offered in the first 4 '
          'minutes, one full own-server attempt before the deadline',
          () async {
        expect(androidSlowPhotoWindow,
            ServerAnalyzer(await settingsWith(key: 'k')).deadline);
        expect(androidRunDeadline - androidSlowPhotoWindow,
            const Duration(minutes: 4));
      });

      test('Android: past the offer budget, and at the run\'s pace past the '
          'deadline, no photo is started; the rest waits', () async {
        final settings = await settingsWith(key: 'k');
        var now = t0;
        final analyzer = food() as FakeAnalyzer;
        analyzer.onAnalyze = () async {
          now = now.add(const Duration(minutes: 5)); // a slow server
        };
        final dao = FakeDao();
        final recorder =
            BackgroundRunRecorder(prefs, platform: 'android', clock: () => now);
        await recorder.begin();
        final ok = await headlessBackfillWith(
          settings: settings,
          prefs: prefs,
          intake: EmittingIntake()..batch = [photo(1), photo(2), photo(3)],
          pipeline: () async => PhotoPipeline(
              dao: dao,
              analyzer: analyzer,
              hasher: (b) async => md5.convert(b).toString()),
          showMealCard: (_, _, {payload}) async {},
          clock: () => now,
          budget: androidBackgroundBudget,
          startedAt: t0,
          finishBy: t0.add(androidRunDeadline),
          recorder: recorder,
        );
        expect(ok, isTrue);
        // Photo 2 is offered at 5 min, inside the 7-minute budget, but at
        // 5 minutes a photo it would end at 10, past the 9-minute deadline.
        expect(dao.meals, hasLength(1));
        final r = stored();
        expect(r.stopReason, BackgroundStop.budget);
        expect((r.offered, r.analyzed, r.released), (1, 1, 2));
      });

      group('the run start (backgroundRunStart)', () {
        final entry = DateTime.utc(2026, 10, 19, 3, 0, 10);
        test("the native stamp when it is this run's", () {
          expect(
              backgroundRunStart('2026-10-19T03:00:08.500Z', entry),
              DateTime.utc(2026, 10, 19, 3, 0, 8, 500));
        });
        test('the Dart entry without one, or with one that is not this '
            "run's", () {
          for (final stamp in [
            null,
            '',
            'garbage',
            '2026-10-19T03:00:10.001Z', // after the entry
            '2026-10-19T02:59:39.999Z', // 30.001 s: past the grant
            '2026-10-19T02:59:39.000Z', // 31 s
            '2026-10-19T02:30:00.000Z', // an earlier run's
          ]) {
            expect(backgroundRunStart(stamp, entry), entry, reason: '$stamp');
          }
        });
        // Review, 2026-10-19: a stamp 20-30 s old is this run's after a
        // slow boot. Falling back to the Dart entry gave that run a fresh
        // window that iOS's grant had already spent, and it was killed
        // mid-photo.
        test('a slow boot, up to the grant (30 s), still counts from the '
            'stamp', () {
          expect(nativeLaunchMaxLead, const Duration(seconds: 30));
          for (final lead in [20, 25, 30]) {
            final stamp = entry.subtract(Duration(seconds: lead));
            expect(backgroundRunStart(stamp.toIso8601String(), entry), stamp,
                reason: '$lead s');
          }
          expect(backgroundRunStart(entry.toIso8601String(), entry), entry);
        });
      });

      test('runHeadlessBackfill counts the deadline from the native launch '
          'stamp, and records the boot', () async {
        addTearDown(() => isHeadlessEngine = false);
        // The engine was created 2 s before Dart's first line.
        await prefs.setString(backgroundNativeLaunchPrefsKey,
            t0.subtract(const Duration(seconds: 2)).toIso8601String());
        var calls = 0;
        // 40 ms short of the deadline as counted from the STAMP; from the
        // Dart entry 2.04 s would remain.
        DateTime clock() => calls++ == 0
            ? t0
            : t0.add(iosRunDeadline -
                const Duration(seconds: 2, milliseconds: 40));
        final watch = Stopwatch()..start();
        final ok = await runHeadlessBackfill(
          isIOS: true,
          loadPrefs: () async => prefs,
          clock: clock,
          loadSettings: () => Completer<AppSettings>().future,
        ).timeout(const Duration(seconds: 5));
        expect(ok, isTrue);
        expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
        final run =
            decodeBackgroundRuns(prefs.getString(backgroundRunsPrefsKey))
                .first;
        expect(run.stopReason, BackgroundStop.budget);
        expect(run.bootMs, 2000);
      });
    });
  });

  // 2026-10-19: every successful foreground sweep left the background
  // watermark days behind, and the next background run re-read everything
  // the app had just logged before reaching a new photo.
  group('the foreground catch-up moves the background watermark', () {
    final t1 = DateTime.utc(2026, 10, 18, 10);
    final t2 = DateTime.utc(2026, 10, 18, 11);
    final t3 = DateTime.utc(2026, 10, 18, 12);
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    DateTime? storedMark() =>
        readStoredInstant(prefs.getString(backgroundWatermarkPrefsKey))
            ?.toUtc();

    test('advanceBackgroundWatermark re-reads the store: a stale cache never '
        'moves it back over the other engine\'s progress', () async {
      final app = prefs; // this engine's cache
      SharedPreferences.resetStatic(); // the background engine: its own
      final background = await SharedPreferences.getInstance();
      await background.setString(
          backgroundWatermarkPrefsKey, t2.toIso8601String());
      expect(await advanceBackgroundWatermark(app, t1, cap: t3, now: t3),
          isNull);
      expect(app.getString(backgroundWatermarkPrefsKey), t2.toIso8601String(),
          reason: 'still the later mark');
      expect(await advanceBackgroundWatermark(app, t3, cap: t3, now: t3), t3);
      await background.reload();
      expect(background.getString(backgroundWatermarkPrefsKey),
          t3.toIso8601String(),
          reason: 'forward, and written as a UTC instant');
    });

    test('never past the cap (the scan start)', () async {
      expect(await advanceBackgroundWatermark(prefs, t3, cap: t2, now: t3), t2);
      expect(storedMark(), t2);
    });

    test('checkpoints each covered photo as it terminates, then the final '
        'frontier — never past the scan start', () async {
      final seenMidScan = <DateTime?>[];
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2)]
        ..safeFrontiers = [t1, t2]
        ..frontier = t3;
      intake.attachSink((p, _) async {
        seenMidScan.add(storedMark());
        return true;
      });
      final scanStart = t3.subtract(const Duration(minutes: 1));
      final frontier = await foregroundCatchUp(intake,
          clock: () => scanStart, loadPrefs: () async => prefs);
      expect(frontier, t3);
      expect(intake.newestDayFirstArgs, [true],
          reason: 'a quick open logs today\'s meal first');
      expect(seenMidScan, [null, t1],
          reason: 'photo 1\'s checkpoint landed before photo 2 started');
      expect(storedMark(), scanStart, reason: 'capped at the scan start');
    });

    test('a covered photo at or before the mark the store already holds '
        'costs no store round-trip', () async {
      final background = DateTime.utc(2026, 10, 18, 11, 30);
      await prefs.setString(
          backgroundWatermarkPrefsKey, background.toIso8601String());
      var loads = 0;
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2), photo(3), photo(4)]
        // A week of already-logged photos older than the background
        // run's own watermark, then one newer.
        ..safeFrontiers = [t1, t1.add(const Duration(minutes: 5)), t2, t3]
        ..frontier = t3;
      intake.attachSink((_, _) async => true);
      await foregroundCatchUp(intake,
          clock: () => t3.add(const Duration(minutes: 1)),
          loadPrefs: () async {
            loads++;
            return prefs;
          });
      expect(loads, 2,
          reason: 'the first read learns 11:30; t1+5 min and t2 are at or '
              'before it; t3 moves it; the final frontier t3 is known');
      expect(storedMark(), t3);
    });

    // 2026-10-19: once the user leaves (iOS), only the photo in flight may
    // spend the background time; the scan reads nothing more.
    test('the stuck hint clears once the catch-up moved the watermark past '
        'the hung runs (backgroundScanStuckNow reads both fresh)', () async {
      final wm = t1;
      // Three runs hung on a photo, written by the background engine.
      SharedPreferences.resetStatic();
      final background = await SharedPreferences.getInstance();
      await background.setString(backgroundWatermarkPrefsKey,
          wm.toIso8601String());
      for (var i = 0; i < 3; i++) {
        final r = BackgroundRunRecorder(background,
            platform: 'ios', clock: () => t2.add(Duration(minutes: i)));
        await r.begin(watermarkBefore: wm);
        await r.offered();
      }
      SharedPreferences.resetStatic();
      final app = await SharedPreferences.getInstance();
      expect(
          await backgroundScanStuckNow(
              clock: () => t3, loadPrefs: () async => app),
          isTrue);
      // The app opens and its catch-up logs everything up to t2.
      final intake = EmittingIntake()
        ..batch = [photo(1)]
        ..safeFrontiers = [t2]
        ..frontier = t2;
      intake.attachSink((_, _) async => true);
      await foregroundCatchUp(intake,
          clock: () => t3, loadPrefs: () async => app);
      expect(
          await backgroundScanStuckNow(
              clock: () => t3, loadPrefs: () async => app),
          isFalse,
          reason: 'the hint would tell the user to open the app they are in');
      expect(
          await backgroundScanStuckNow(
              loadPrefs: () async => throw StateError('no store')),
          isFalse);
    });

    test('shouldContinue reaches the intake: past it nothing more is read',
        () async {
      var open = true;
      final intake = EmittingIntake()..batch = [photo(1), photo(2), photo(3)];
      final processed = <String>[];
      intake.attachSink((p, _) async {
        processed.add(p.assetId);
        open = false; // the user leaves during the first photo
        return true;
      });
      await foregroundCatchUp(intake,
          loadPrefs: () async => prefs, shouldContinue: () => open);
      expect(processed, ['asset1']);
      expect(intake.unread, 2);
    });

    test('a released photo is not checkpointed, and a scan that throws '
        '(truncated window) writes no final frontier', () async {
      final intake = EmittingIntake()
        ..batch = [photo(1)]
        ..safeFrontiers = [t1]
        ..frontier = t3
        ..throwAfterEmit = true;
      intake.attachSink((p, _) async => false); // released
      await expectLater(
          foregroundCatchUp(intake,
              clock: () => t3, loadPrefs: () async => prefs),
          throwsStateError);
      expect(storedMark(), isNull);
    });

    test('a preferences failure never stops the scan', () async {
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2)]
        ..safeFrontiers = [t1, t2]
        ..frontier = t2;
      final delivered = <String>[];
      intake.attachSink((p, _) async {
        delivered.add(p.assetId);
        return true;
      });
      final frontier = await foregroundCatchUp(intake,
          clock: () => t3,
          loadPrefs: () async => throw StateError('no store'));
      expect(delivered, ['asset1', 'asset2']);
      expect(frontier, t2);
    });
  });

  // Hunt r4prefs-1 (2026-12-13): every mark is a covered photo's date
  // capped at its writer's scan start, so with a right clock none is ever
  // later than now. Stamped while the clock read a month ahead (set by
  // hand, or wrong after a reboot), the mark was believed once the clock
  // was right again: the Android run listed only photos taken after it,
  // which is none, and the forward-only checkpoints never moved it back.
  group('a watermark stamped while the clock read ahead', () {
    final now = DateTime.utc(2026, 12, 13, 18);
    final ahead = now.add(const Duration(days: 30));
    // Lunch, shot 10 minutes ago with the clock right again.
    final lunch = now.subtract(const Duration(minutes: 10));
    late SharedPreferences prefs;

    Future<AppSettings> storeHolding(DateTime mark) async {
      final settings = await settingsWith(key: 'k');
      prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          backgroundWatermarkPrefsKey, mark.toUtc().toIso8601String());
      return settings;
    }

    DateTime? storedMark() =>
        readStoredInstant(prefs.getString(backgroundWatermarkPrefsKey))
            ?.toUtc();

    Future<EmittingIntake> backgroundRun(AppSettings settings,
        {Duration? recentFirstWindow,
        DateTime Function()? clock,
        void Function()? photoOffered}) async {
      final intake = EmittingIntake()
        ..batch = [photo(1)]
        ..safeFrontiers = [lunch]
        ..frontier = lunch;
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async =>
            PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer()),
        showMealCard: (_, _, {payload}) async {},
        clock: clock ?? () => now,
        photoOffered: photoOffered,
        recentFirstWindow: recentFirstWindow,
      );
      return intake;
    }

    test('the Android run lists its whole window and leaves the mark of the '
        'photo it covered', () async {
      final intake = await backgroundRun(await storeHolding(ahead));
      expect(intake.sinceArgs.single, isNull,
          reason: 'a scan from a month ahead lists none of today\'s photos');
      expect(storedMark(), lunch,
          reason: 'the covered photo\'s mark replaces the one ahead');
    });

    test('the iOS run: its recent pass is not told every photo before the '
        'mark was checked', () async {
      final intake = await backgroundRun(await storeHolding(ahead),
          recentFirstWindow: iosRecentFirstWindow);
      expect(intake.sinceArgs.single, isNull);
      final recent = intake.recentFirstArgs.single!;
      expect(recent.since, now.subtract(iosRecentFirstWindow));
      expect(recent.checkedThrough, isNull);
      expect(storedMark(), lunch);
    });

    test('a mark within the slack of the clock (an NTP nudge) is still used, '
        'less the overlap', () async {
      for (final nudged in [
        now.add(const Duration(minutes: 1)),
        now.add(watermarkClockSlack),
      ]) {
        final intake = await backgroundRun(await storeHolding(nudged),
            recentFirstWindow: iosRecentFirstWindow);
        expect(intake.sinceArgs.single?.toUtc(),
            nudged.subtract(backgroundScanOverlap));
        expect(intake.recentFirstArgs.single!.checkedThrough?.toUtc(), nudged);
        expect(storedMark(), nudged,
            reason: 'forward only: the photo 10 minutes ago moves nothing');
      }
      final past = now.add(watermarkClockSlack + const Duration(seconds: 1));
      final intake = await backgroundRun(await storeHolding(past));
      expect(intake.sinceArgs.single, isNull,
          reason: 'one second past the slack is not believed');
    });

    test('advanceBackgroundWatermark and the app\'s catch-up replace it with '
        'the covered photo\'s mark, never past the scan start', () async {
      await storeHolding(ahead);
      expect(
          await advanceBackgroundWatermark(prefs, lunch, cap: now, now: now),
          lunch);
      expect(storedMark(), lunch);

      await prefs.setString(
          backgroundWatermarkPrefsKey, ahead.toUtc().toIso8601String());
      final seenMidScan = <DateTime?>[];
      // The second photo is dated 5 minutes after the catch-up's start.
      final later = now.add(const Duration(minutes: 5));
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2)]
        ..safeFrontiers = [lunch, later]
        ..frontier = later;
      intake.attachSink((_, _) async {
        seenMidScan.add(storedMark());
        return true;
      });
      await foregroundCatchUp(intake,
          clock: () => now, loadPrefs: () async => prefs);
      expect(seenMidScan, [ahead, lunch],
          reason: 'photo 1\'s checkpoint replaced the mark ahead');
      expect(storedMark(), now, reason: 'capped at the scan start');
    });

    // Compared with the clock, not with this scan's start: an Android run
    // takes minutes, and the app's catch-up, started after it, may store
    // its own start meanwhile. That mark is right and must stay.
    test('a mark the other engine stored after this scan started is not moved '
        'back', () async {
      final otherStart = now.add(const Duration(minutes: 5));
      final sixMinutesIn = now.add(const Duration(minutes: 6));
      await storeHolding(otherStart);
      expect(
          await advanceBackgroundWatermark(prefs, lunch,
              cap: now, now: sixMinutesIn),
          isNull);
      expect(storedMark(), otherStart);

      // The same through the app's catch-up and the background run, each
      // started at [now], the other engine writing while a photo is in.
      await prefs.remove(backgroundWatermarkPrefsKey);
      var t = now;
      final intake = EmittingIntake()
        ..batch = [photo(1)]
        ..safeFrontiers = [lunch]
        ..frontier = lunch;
      intake.attachSink((_, _) async {
        t = sixMinutesIn;
        await prefs.setString(backgroundWatermarkPrefsKey,
            otherStart.toUtc().toIso8601String());
        return true;
      });
      await foregroundCatchUp(intake,
          clock: () => t, loadPrefs: () async => prefs);
      expect(storedMark(), otherStart, reason: 'the app\'s catch-up');

      final settings = await storeHolding(lunch);
      t = now;
      await backgroundRun(settings, clock: () => t, photoOffered: () {
        t = sixMinutesIn;
        unawaited(prefs.setString(backgroundWatermarkPrefsKey,
            otherStart.toUtc().toIso8601String()));
      });
      expect(storedMark(), otherStart, reason: 'the background run');
    });

    test('Today\'s "Checking photos" row does not count the photos before it '
        'as checked', () async {
      await storeHolding(ahead);
      expect(cachedBackgroundWatermark(prefs, clock: () => now), isNull);
      final nudged = now.add(watermarkClockSlack);
      await prefs.setString(
          backgroundWatermarkPrefsKey, nudged.toUtc().toIso8601String());
      expect(
          cachedBackgroundWatermark(prefs, clock: () => now)?.toUtc(), nudged);
    });
  });

  group('headlessBackfillWith', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('scans, notifies saved meals, and advances to the FRONTIER',
        () async {
      final settings = await settingsWith(key: 'k');
      final frontierMark = DateTime(2026, 7, 23, 11, 30);
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2)]
        ..frontier = frontierMark;
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': true, 'food_items': []},
            isFood: true,
            wall: Duration.zero);
      final cards = <String>[];
      final scanStart = DateTime(2026, 7, 23, 12, 0);
      final ok = await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: analyzer),
        showMealCard: (title, body, {payload}) async => cards.add(body),
        clock: () => scanStart,
      );
      expect(ok, isTrue);
      expect(intake.scans, 1);
      expect(intake.sinceArgs.single, isNull); // first run: full window
      expect(cards, hasLength(2));
      // FRONTIER, never scanStart: outcomes can't see photos whose byte
      // read failed, so only the intake's frontier is coverage-honest.
      expect(prefs.getString(backgroundWatermarkPrefsKey),
          frontierMark.toUtc().toIso8601String());
    });

    test('a budget turns into a deadline from the scan start', () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1), photo(2)];
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': true, 'food_items': []},
            isFood: true,
            wall: Duration.zero);
      var now = DateTime(2026, 9, 30, 12, 0, 0);
      final cards = <String>[];
      final ok = await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: analyzer),
        showMealCard: (title, body, {payload}) async {
          cards.add(body);
          now = now.add(const Duration(seconds: 20)); // one card blows it
        },
        clock: () => now,
        budget: const Duration(seconds: 15),
      );
      expect(ok, isTrue, reason: 'cut short is still success — no retry storm');
      expect(cards, hasLength(1));
    });

    test('the budget counts from the run\'s entry (startedAt), so the '
        'settings load and the database open spend it too', () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1)];
      final entry = DateTime(2026, 9, 30, 12, 0, 0);
      // The keychain and settings took 10 s; opening the database 6 more.
      var now = entry.add(const Duration(seconds: 10));
      final dao = FakeDao();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async {
          now = now.add(const Duration(seconds: 6));
          return PhotoPipeline(
              dao: dao,
              analyzer: FakeAnalyzer()
                ..nextPhotoOutcome = const AnalysisOutcome(
                    analysis: {'is_food': true, 'food_items': []},
                    isFood: true,
                    wall: Duration.zero));
        },
        showMealCard: (_, _, {payload}) async {},
        clock: () => now,
        budget: const Duration(seconds: 15),
        startedAt: entry,
      );
      expect(intake.unread, 1, reason: '16 s in: nothing may be read');
      expect(dao.meals, isEmpty);
    });

    // 2026-10-19: one photo the background engine cannot decode froze its
    // watermark until the app next opened.
    test('a photo this engine keeps deferring is passed over by later runs; '
        'a verdict forgets it', () async {
      final settings = await settingsWith(key: 'k');
      final undecodable = FakeAnalyzer()
        ..nextPhotoOutcome =
            const AnalysisOutcome(error: 'decode failed', wall: Duration.zero);
      Future<void> runWith(AnalyzerService analyzer) async =>
          headlessBackfillWith(
            settings: settings,
            prefs: prefs,
            intake: EmittingIntake()..batch = [photo(1)],
            pipeline: () async => PhotoPipeline(
                dao: FakeDao(), analyzer: analyzer, deferUndecodable: true),
            showMealCard: (_, _, {payload}) async {},
            deferred: await DeferredAssets.load(prefs),
          );
      await runWith(undecodable);
      expect((await DeferredAssets.load(prefs)).passOver('asset1'), isFalse);
      await runWith(undecodable);
      expect((await DeferredAssets.load(prefs)).passOver('asset1'), isTrue,
          reason: 'deferred twice: the next run counts it covered');
      expect(
          decodeDeferredAssets(prefs.getString(deferredAssetsPrefsKey))
              .single
              .count,
          2);
      // A run that settles it (any verdict) forgets it.
      await runWith(FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': false}, isFood: false, wall: Duration.zero));
      expect(prefs.getString(deferredAssetsPrefsKey), isNull);
    });

    // Design G3: the food check that cannot run in the background defers
    // its glasses photo the same way; a photo the scan's glasses allowance
    // turned away is no deferral (the next run simply offers it), and a
    // switched-off one is a verdict that moves the watermark.
    test('glasses photos: a food-check deferral counts, the allowance and '
        'the switch do not', () async {
      final settings = await settingsWith(key: 'k');
      const glasses = CaptureMeta(device: CaptureDevice.metaGlasses);
      IntakePhoto shot(int n, {GlassesQuota? quota}) => IntakePhoto(
          Uint8List.fromList([n, n, n]), 'asset$n', 'IMG_$n.jpg',
          capture: glasses, glassesQuota: quota);
      Future<void> runWith(List<IntakePhoto> batch,
              {FoodCheck check = const FoodCheck(FoodCheckStatus.ok,
                  score: 0.9),
              bool include = true}) async =>
          headlessBackfillWith(
            settings: settings,
            prefs: prefs,
            intake: EmittingIntake()..batch = batch,
            pipeline: () async => PhotoPipeline(
                dao: FakeDao(),
                analyzer: FakeAnalyzer()
                  ..nextPhotoOutcome = const AnalysisOutcome(
                      analysis: {'is_food': true, 'food_items': []},
                      isFood: true,
                      wall: Duration.zero),
                includeGlasses: () => include,
                foodCheck: (_) async => check,
                deferUndecodable: true),
            showMealCard: (_, _, {payload}) async {},
            deferred: await DeferredAssets.load(prefs),
          );
      await runWith([shot(1)],
          check: const FoodCheck(FoodCheckStatus.deferredGpu));
      expect(
          decodeDeferredAssets(prefs.getString(deferredAssetsPrefsKey))
              .single
              .id,
          'asset1');
      await prefs.remove(deferredAssetsPrefsKey);
      final full = GlassesQuota(limit: 0);
      await runWith([shot(2, quota: full)]);
      expect(full.turnedAway('asset2'), isTrue);
      expect(prefs.getString(deferredAssetsPrefsKey), isNull);
      await runWith([shot(3)], include: false);
      expect(prefs.getString(deferredAssetsPrefsKey), isNull);
    });

    test('other retryable outcomes (rate limit) are not deferrals', () async {
      final settings = await settingsWith(key: 'k');
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: EmittingIntake()..batch = [photo(1)],
        pipeline: () async => PhotoPipeline(
            dao: FakeDao(),
            analyzer: FakeAnalyzer()
              ..nextPhotoOutcome = const AnalysisOutcome(
                  error: 'rate limit', retryable: true, wall: Duration.zero),
            deferUndecodable: true),
        showMealCard: (_, _, {payload}) async {},
        deferred: await DeferredAssets.load(prefs),
      );
      expect(prefs.getString(deferredAssetsPrefsKey), isNull);
    });

    test('passes the persisted watermark minus the overlap', () async {
      final settings = await settingsWith(key: 'k');
      final mark = DateTime(2026, 7, 23, 11, 0);
      // Zone-less, as builds before the UTC fix wrote it: still local.
      await prefs.setString(
          backgroundWatermarkPrefsKey, mark.toIso8601String());
      final intake = EmittingIntake();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer()),
        showMealCard: (_, _, {payload}) async {},
      );
      expect(intake.sinceArgs.single, mark.subtract(backgroundScanOverlap));
      expect(intake.newestDayFirstArgs.single, isFalse,
          reason: 'the background drain stays oldest-first from its mark');
    });

    test('the watermark is stored as a UTC instant and read back as the '
        'same instant', () async {
      // A zone-less local string re-parsed in a new zone after a flight:
      // Shanghai → Chicago moved it 13 h into the future and the scan
      // skipped the airport and in-flight meals (2026-10-08).
      final settings = await settingsWith(key: 'k');
      final frontierMark = DateTime(2026, 10, 20, 11, 30);
      final first = EmittingIntake()
        ..batch = [photo(1)]
        ..frontier = frontierMark;
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': true, 'food_items': []},
            isFood: true,
            wall: Duration.zero);
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: first,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: analyzer),
        showMealCard: (_, _, {payload}) async {},
        clock: () => DateTime(2026, 10, 20, 12, 0),
      );
      final stored = prefs.getString(backgroundWatermarkPrefsKey)!;
      expect(stored, endsWith('Z'), reason: 'an instant, not a wall time');
      expect(DateTime.parse(stored).isAtSameMomentAs(frontierMark), isTrue);

      final second = EmittingIntake();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: second,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: analyzer),
        showMealCard: (_, _, {payload}) async {},
        clock: () => DateTime(2026, 10, 20, 13, 0),
      );
      // Same instant AND local, so the intake's date maths is unchanged.
      expect(second.sinceArgs.single,
          frontierMark.subtract(backgroundScanOverlap));
      expect(second.sinceArgs.single!.isUtc, isFalse);
    });

    test('readStoredInstant gives back the stored instant, in local time',
        () {
      final at = DateTime.utc(2026, 10, 20, 3, 30);
      final read = readStoredInstant(at.toIso8601String())!;
      expect(read.isAtSameMomentAs(at), isTrue);
      expect(read.isUtc, isFalse, reason: 'Settings formats .hour directly');
      expect(readStoredInstant(null), isNull);
      expect(readStoredInstant('garbage'), isNull);
    });

    test('does nothing when the watcher toggle is off', () async {
      final settings = await settingsWith(key: 'k', watcher: false);
      final intake = EmittingIntake();
      final launched = DateTime(2026, 9, 30, 14, 2);
      final ok = await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer()),
        showMealCard: (_, _, {payload}) async {},
        clock: () => launched,
      );
      expect(ok, isTrue); // success — never a WorkManager retry storm
      expect(intake.scans, 0);
      expect(prefs.getString(backgroundWatermarkPrefsKey), isNull);
      // "The OS ran us" is recorded BEFORE any guard — Settings shows it.
      expect(prefs.getString(backgroundLastRunPrefsKey),
          launched.toUtc().toIso8601String());
    });

    test('keeps the launch stamp the production runner already wrote',
        () async {
      final settings = await settingsWith(key: 'k', watcher: false);
      final launched = DateTime.utc(2026, 10, 9, 6, 0);
      await recordBackgroundLaunch(prefs, () => launched);
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: EmittingIntake(),
        pipeline: () async =>
            PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer()),
        showMealCard: (_, _, {payload}) async {},
        clock: () => launched.add(const Duration(milliseconds: 40)),
        launchRecorded: true,
      );
      // One launch, one stamp — not a second, later one.
      expect(prefs.getString(backgroundLastRunPrefsKey),
          launched.toIso8601String());
    });

    test(
        'runHeadlessBackfill stamps the launch BEFORE loading settings, and '
        'a failed load (locked iPhone keychain) still ends as success',
        () async {
      final launched = DateTime.utc(2026, 10, 9, 3, 15);
      String? stampSeenByLoad;
      isHeadlessEngine = false;
      addTearDown(() => isHeadlessEngine = false);
      bool? headlessBeforePrefs;
      final ok = await runHeadlessBackfill(
        isIOS: true,
        loadPrefs: () async {
          headlessBeforePrefs = isHeadlessEngine;
          return prefs;
        },
        clock: () => launched,
        loadSettings: () async {
          stampSeenByLoad = prefs.getString(backgroundLastRunPrefsKey);
          throw PlatformException(code: '-25308'); // InteractionNotAllowed
        },
      );
      expect(ok, isTrue, reason: 'no WorkManager retry storm');
      // The decode guard is up before anything else runs: on iOS a dart:ui
      // decode in this engine never finishes (2026-10-18).
      expect(headlessBeforePrefs, isTrue);
      expect(stampSeenByLoad, launched.toIso8601String());
      // And the run says so on the diagnostics page: it got as far as the
      // launch, and the settings load ended it (by class, no message).
      final run = decodeBackgroundRuns(
              prefs.getString(backgroundRunsPrefsKey))
          .single;
      expect(run.platform, 'ios');
      expect(run.start, launched);
      expect(run.stage, BackgroundRunStage.done);
      expect(run.stopReason, 'error:PlatformException');
      // The 后台扫描 row shows iOS ran the task, keys readable or not.
      expect(prefs.getString(backgroundLastRunPrefsKey),
          launched.toIso8601String());
      expect(prefs.getString(backgroundWatermarkPrefsKey), isNull);
    });

    // Android starts an overdue run as soon as the app is opened, on a
    // phone too that starts none while it is closed. Such a run used to
    // move the time Settings judges the phone by, so someone who opens the
    // app every day never learnt that the phone holds the scan back.
    test('Android: a run that begins while the app is open leaves the time of '
        'the last run; the first run ever, one with the app out of view, '
        'and any run on the iPhone set it', () async {
      isHeadlessEngine = false;
      addTearDown(() => isHeadlessEngine = false);
      void app(AppLifecycleState state) => TestWidgetsFlutterBinding.instance
          .handleAppLifecycleStateChanged(state);
      addTearDown(() => app(AppLifecycleState.resumed));
      var now = DateTime.utc(2026, 12, 18, 19, 2);
      Future<String?> run({bool ios = false}) async {
        await runHeadlessBackfill(
            isIOS: ios,
            loadPrefs: () async => prefs,
            clock: () => now,
            loadSettings: () async => throw StateError('not this test\'s'));
        return prefs.getString(backgroundLastRunPrefsKey);
      }

      watchAppOpen();
      expect(await run(), now.toIso8601String(),
          reason: 'a day is counted from the first run');
      final first = now;
      now = now.add(const Duration(days: 3));
      expect(await run(), first.toIso8601String());
      app(AppLifecycleState.inactive); // a dialog over it, say
      expect(await run(), first.toIso8601String());
      app(AppLifecycleState.hidden);
      app(AppLifecycleState.paused);
      expect(await run(), now.toIso8601String());
      final inBackground = now;
      app(AppLifecycleState.hidden);
      app(AppLifecycleState.inactive);
      app(AppLifecycleState.resumed);
      now = now.add(const Duration(hours: 1));
      expect(await run(), inBackground.toIso8601String());
      expect(await run(ios: true), now.toIso8601String());
    });

    // The Google Play build installed over a GitHub install with Watch
    // Camera Roll on: WorkManager keeps the old periodic job across the
    // update, and may run it before the app is first opened. That run
    // scans nothing (no photo permission either): it turns the setting off
    // as the first launch would, owes the app's one notice, and cancels its
    // own job.
    test('the Play build: the old job turns Watch Camera Roll off, owes the '
        'notice, cancels itself, and scans nothing', () async {
      debugAppChannelOverride = AppChannel.play;
      final scheduler = RecordingScheduler();
      debugSchedulerOverride = scheduler;
      debugIsAndroidOverride = true;
      addTearDown(() {
        debugAppChannelOverride = null;
        debugSchedulerOverride = null;
        debugIsAndroidOverride = null;
        isHeadlessEngine = false;
      });
      final settings = await settingsWith(key: 'k', watcher: true);
      // The store the settings were loaded from: one view of it.
      final store = await SharedPreferences.getInstance();
      final ok = await runHeadlessBackfill(
        isIOS: false,
        loadPrefs: () async => store,
        clock: () => DateTime.utc(2026, 11, 19, 3),
        loadSettings: () async => settings,
      );
      expect(ok, isTrue, reason: 'success: no retry storm');
      expect(settings.watcherEnabled, isFalse);
      expect(store.getBool('settings.watcher_enabled'), isFalse);
      expect(watchRetiredNoticeOwed(store), isTrue);
      expect(scheduler.calls, ['cancel:$photoBackfillUniqueName']);
      final run =
          decodeBackgroundRuns(store.getString(backgroundRunsPrefsKey)).single;
      expect(run.stopReason, BackgroundStop.watcherOff);
      expect(run.offered, 0);
      expect(store.getString(backgroundWatermarkPrefsKey), isNull);
    });

    // The mainland edition (core/mainland_edition.dart), once released. The
    // stop reason names the service the scan went by: Gemini has a key and
    // no consent here, Qwen has no key.
    test('iPhone: the scan goes by the App Store\'s country as it is now, or '
        'by what the app stored last, and writes neither', () async {
      const channel = MethodChannel(storefrontChannelName);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      debugMainlandEditionReleasedOverride = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() {
        debugMainlandEditionReleasedOverride = null;
        debugDefaultTargetPlatformOverride = null;
        mainlandStoreAnswer = null;
        isHeadlessEngine = false;
        messenger.setMockMethodCallHandler(channel, null);
      });
      const gemini = BackgroundStop.noConsent, qwen = BackgroundStop.noKey;
      for (final (country, known, scanned) in [
        ('CHN', null, qwen),
        ('CHN', false, qwen),
        ('USA', true, gemini),
        ('', true, qwen),
        ('', null, gemini),
      ]) {
        mainlandStoreAnswer = null; // an engine of its own for each run
        messenger.setMockMethodCallHandler(channel, (_) async => country);
        SharedPreferences.setMockInitialValues({
          'settings.watcher_enabled': true,
          'settings.ai_consent_routes': <String>[],
          'settings.mainland_store': ?known,
        });
        final store = await SharedPreferences.getInstance();
        await runHeadlessBackfill(
          isIOS: true,
          loadPrefs: () async => store,
          loadSettings: () => AppSettings.load(
              prefs: store,
              keyStore: MemoryKeyStore()..data['gemini_api_key'] = 'k',
              readOnlyKeys: true),
        );
        final run =
            decodeBackgroundRuns(store.getString(backgroundRunsPrefsKey))
                .single;
        expect(run.stopReason, scanned, reason: '$country, $known');
        expect(store.getBool('settings.mainland_store'), known);
      }
    });

    test('does nothing without an API key (photos must not burn to failed)',
        () async {
      final settings = await settingsWith(key: null);
      final intake = EmittingIntake();
      final ok = await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer()),
        showMealCard: (_, _, {payload}) async {},
      );
      expect(ok, isTrue);
      expect(intake.scans, 0);
    });

    test('does nothing while the quota-pause latch is armed', () async {
      final settings = await settingsWith(
          key: 'k',
          quotaPauseUntil: DateTime.now().add(const Duration(hours: 3)));
      final intake = EmittingIntake();
      final ok = await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer()),
        showMealCard: (_, _, {payload}) async {},
      );
      expect(ok, isTrue);
      expect(intake.scans, 0);
      expect(prefs.getString(backgroundWatermarkPrefsKey), isNull);
    });

    // 2026-11-28: an iOS run (stopWithoutConsent, as _runAfterLaunch
    // passes there) reads no photo while sharing with the AI service the
    // settings name is stopped; it used to read and hash each one only for
    // the send gate to refuse it.
    test('sharing with the AI service stopped: an iOS run reads no photo at '
        'all; Android\'s reads and its send gate refuses each', () async {
      final settings = await settingsWith(key: 'k');
      await settings.setAiConsent(settings.activeAiConsentRoute,
          granted: false);
      final intake = EmittingIntake()..batch = [photo(1), photo(2)];
      final analyzer = ScriptedAnalyzer();
      final recorder = BackgroundRunRecorder(prefs, platform: 'ios');
      await recorder.begin();
      final ok = await headlessBackfillWith(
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
        stopWithoutConsent: true,
        recentFirstWindow: iosRecentFirstWindow,
      );
      expect(ok, isTrue);
      expect((intake.scans, analyzer.sent.length, recorder.current?.stopReason),
          (0, 0, BackgroundStop.noConsent));
      expect(prefs.getString(backgroundWatermarkPrefsKey), isNull);
      // Android's run (no stopWithoutConsent) is as it was: the scan reads,
      // the send gate refuses each photo, nothing is sent.
      final android = EmittingIntake()..batch = [photo(1)];
      final androidAnalyzer = ScriptedAnalyzer();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: android,
        pipeline: () async => PhotoPipeline(
            dao: FakeDao(),
            analyzer: androidAnalyzer,
            hasher: (b) async => 'hash-${b.first}',
            thumbnailer: (_) async => null,
            sendGate: aiSendGateFor(settings)),
        showMealCard: (_, _, {payload}) async {},
      );
      expect((android.scans, androidAnalyzer.sent.length), (1, 0));
    });

    test('retryable outcomes hold the final watermark at the frontier',
        () async {
      final settings = await settingsWith(key: 'k');
      final frontierMark = DateTime(2026, 7, 24, 3, 0);
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2)]
        ..frontier = frontierMark; // intake: coverage stops here
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            error: 'rate limit', retryable: true, wall: Duration.zero);
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: analyzer),
        showMealCard: (_, _, {payload}) async {},
        clock: () => DateTime(2026, 7, 24, 5, 0),
      );
      // NOT scanStart: released photos must stay ahead of the watermark.
      expect(prefs.getString(backgroundWatermarkPrefsKey),
          frontierMark.toUtc().toIso8601String());
    });

    // A run whose network is gone (lost after the job started, or one that
    // resolves no host) costs the photos nothing and shows nothing
    // (2026-12-12). Each send fails at once (what IOClient throws when no
    // network can resolve the host), the analyzer's own in-place retries
    // are the only waits, and every new photo is released for the next
    // run: no card, no pause, no 'failed' row, no watermark past it, and
    // success for WorkManager (a failure would add its retry backoff).
    // With the network back, the next run logs them. Gemini, and a China
    // provider (Qwen's analyzer).
    for (final provider in [AiProvider.gemini, AiProvider.qwen]) {
      test('${provider.name}: a run whose network is gone fails each send '
          'at once, shows nothing and keeps the photos for the next run',
          () async {
        final settings = await settingsWith(key: 'k');
        if (provider == AiProvider.qwen) {
          await settings.setProvider(AiProvider.qwen);
          await settings.setQwenApiKey('k');
        }
        var online = false;
        var sends = 0;
        final client = MockClient((request) async {
          sends++;
          if (!online) {
            throw http.ClientException(
                "Failed host lookup: '${request.url.host}' (OS Error: No "
                'address associated with hostname, errno = 7)',
                request.url);
          }
          final meal = jsonEncode({
            'is_food': true,
            'total_calories': 420,
            'meal_description': 'Fried rice',
          });
          return http.Response(
              jsonEncode(provider == AiProvider.gemini
                  ? {
                      'candidates': [
                        {
                          'content': {
                            'parts': [
                              {'text': meal}
                            ]
                          }
                        }
                      ]
                    }
                  : {
                      'choices': [
                        {
                          'message': {'content': meal}
                        }
                      ]
                    }),
              200);
        });
        final pauses = <Duration>[];
        Future<void> pause(Duration d) async => pauses.add(d);
        Future<Uint8List?> asIs(Uint8List b) async => b;
        final AnalyzerService analyzer = provider == AiProvider.gemini
            ? GeminiAnalyzer(settings,
                client: client, sleep: pause, normalizer: asIs)
            : OpenAiCompatAnalyzer(settings,
                endpoint: Uri.parse('https://dashscope.aliyuncs.com/'
                    'compatible-mode/v1/chat/completions'),
                label: 'Qwen',
                keyOf: (s) => s.qwenApiKey,
                modelOf: (s) => s.qwenModel,
                client: client,
                sleep: pause,
                normalizer: asIs);
        final dao = FakeDao();
        final cards = <String>[];
        Future<bool> run() => headlessBackfillWith(
              settings: settings,
              prefs: prefs,
              intake: EmittingIntake()
                ..batch = [photo(1), photo(2)]
                ..safeFrontiers = [
                  DateTime(2026, 12, 12, 11, 0),
                  DateTime(2026, 12, 12, 11, 30),
                ],
              pipeline: () async => PhotoPipeline(
                  dao: dao,
                  analyzer: analyzer,
                  latch: autoScanLatchFor(settings),
                  hasher: (b) async => md5.convert(b).toString()),
              showMealCard: (title, _, {payload}) async => cards.add(title),
              clock: () => DateTime(2026, 12, 12, 12, 0),
            );

        expect(await run(), isTrue,
            reason: 'success for WorkManager: no retry backoff');
        expect(sends, 2 * 3, reason: 'each photo: its three tries, no more');
        expect(pauses.fold(Duration.zero, (a, b) => a + b),
            lessThanOrEqualTo(const Duration(seconds: 2 * 15)),
            reason: 'the in-place retries are the only waits: $pauses');
        expect(cards, isEmpty, reason: 'no meal card, no pause notice');
        expect(dao.ledger, isEmpty, reason: 'released, never failed');
        expect(settings.isAnalysisBlocked, isFalse);
        expect(prefs.getString(backgroundWatermarkPrefsKey), isNull,
            reason: 'the watermark stays in front of both photos');

        // The network back: the next run logs both.
        online = true;
        expect(await run(), isTrue);
        expect(dao.meals, hasLength(2));
        expect(cards, hasLength(2));
        expect(prefs.getString(backgroundWatermarkPrefsKey),
            DateTime(2026, 12, 12, 11, 30).toUtc().toIso8601String());
      });
    }

    test('a rejected key burns nothing and holds the watermark: the photos '
        'are scanned again next run', () async {
      // The analyzer calls a 401 non-retryable; the automatic scan used to
      // mark every photo 'failed' and checkpoint past them, so fixing the
      // key brought none of them back (2026-10-12).
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2)]
        ..safeFrontiers = [
          DateTime(2026, 7, 24, 1, 0),
          DateTime(2026, 7, 24, 2, 0),
        ]; // frontier null: the real intake halts at the released photo 1
      final dao = FakeDao();
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            error: 'The provider rejected the API key. Check Settings.',
            wall: Duration.zero);
      Future<void> run() => headlessBackfillWith(
            settings: settings,
            prefs: prefs,
            intake: intake,
            pipeline: () async => PhotoPipeline(dao: dao, analyzer: analyzer),
            showMealCard: (_, _, {payload}) async {},
            clock: () => DateTime(2026, 7, 24, 5, 0),
          );
      await run();
      expect(prefs.getString(backgroundWatermarkPrefsKey), isNull);
      expect(dao.ledger, isEmpty);

      // Key fixed: the next run analyzes and saves both.
      analyzer.nextPhotoOutcome = const AnalysisOutcome(
          analysis: {'is_food': true, 'food_items': []},
          isFood: true,
          wall: Duration.zero);
      await run();
      expect(dao.meals, hasLength(2));
      expect(prefs.getString(backgroundWatermarkPrefsKey),
          DateTime(2026, 7, 24, 2, 0).toUtc().toIso8601String());
    });

    test('a rejected key LATCHES the scan: the rest of the run makes no '
        'analyzer call, the next run reads no bytes, a key edit lifts it',
        () async {
      // Every 30 minutes the job re-uploaded the whole window against a
      // key that refuses every photo (~20 MB a run, review 2026-10-12).
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1), photo(2), photo(3)];
      final dao = FakeDao();
      var calls = 0;
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            error: 'The provider rejected the API key. Check Settings.',
            wall: Duration.zero)
        ..onAnalyze = () async => calls++;
      Future<void> run() => headlessBackfillWith(
            settings: settings,
            prefs: prefs,
            intake: intake,
            // Production wiring (runHeadlessBackfill): the settings latch.
            pipeline: () async => PhotoPipeline(
                dao: dao,
                analyzer: analyzer,
                latch: autoScanLatchFor(settings)),
            showMealCard: (_, _, {payload}) async {},
            clock: () => DateTime(2026, 7, 24, 5, 0),
          );
      await run();
      expect(calls, 1, reason: 'photos 2 and 3 never uploaded');
      expect(settings.analysisBlockedKind, 'rejectedKey');
      expect(dao.ledger, isEmpty);
      expect(intake.scans, 1);

      await run();
      expect(intake.scans, 1, reason: 'guarded out before reading bytes');
      expect(calls, 1);

      // The user fixes the key: the next run analyzes every photo.
      await settings.setGeminiApiKey('k2');
      analyzer.nextPhotoOutcome = const AnalysisOutcome(
          analysis: {'is_food': true, 'food_items': []},
          isFood: true,
          wall: Duration.zero);
      await run();
      expect(intake.scans, 2);
      expect(dao.meals, hasLength(3));
    });

    test('a run that ARMS the pause posts one notice saying so; the runs '
        'it guards out post nothing more', () async {
      // The background has no snackbar: the scan used to just stop, for up
      // to a day, with only a Settings footer to say why (review
      // 2026-10-12).
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1), photo(2), photo(3)];
      final cards = <(String, String)>[];
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            error: 'The provider rejected the API key. Check Settings.',
            wall: Duration.zero);
      Future<void> run() => headlessBackfillWith(
            settings: settings,
            prefs: prefs,
            intake: intake,
            pipeline: () async => PhotoPipeline(
                dao: FakeDao(),
                analyzer: analyzer,
                latch: autoScanLatchFor(settings)),
            showMealCard: (t, b, {payload}) async => cards.add((t, b)),
            clock: () => DateTime(2026, 7, 24, 5, 0),
          );
      await run();
      expect(cards, hasLength(1));
      final l = localizationsFor(settings.appLanguage);
      expect(cards.single.$1, l.autoScanPausedTitle);
      expect(
          cards.single.$2,
          autoScanPausedNotice(l,
              kind: 'rejectedKey',
              provider: settings.provider.name,
              serverBackend: settings.serverBackend));
      await run();
      await run();
      expect(cards, hasLength(1), reason: 'one notice per arm');

      // A run that releases photos WITHOUT arming (a network failure)
      // says nothing.
      await settings.setGeminiApiKey('k2');
      analyzer.nextPhotoOutcome = const AnalysisOutcome(
          error: 'Error contacting the provider (network or service issue).',
          retryable: true,
          wall: Duration.zero);
      await run();
      expect(cards, hasLength(1));
      expect(settings.isAnalysisBlocked, isFalse);
    });

    test('no pause notice when the foreground edited the key during the run',
        () async {
      // The arm landed, then the user saved a new key in the app (another
      // isolate, its own preferences cache): the pause is gone on disk, and
      // "photos will not be logged automatically" would be stale.
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1)];
      final cards = <(String, String)>[];
      final real = autoScanLatchFor(settings);
      final latch = AutoScanLatch(
        blockedKind: real.blockedKind,
        revision: real.revision,
        block: (kind, revision) async {
          await real.block(kind, revision);
          SharedPreferences.resetStatic(); // the foreground isolate
          final fg = await AppSettings.load(
              prefs: await SharedPreferences.getInstance(),
              keyStore: MemoryKeyStore());
          await fg.setGeminiApiKey('k2');
        },
        clear: real.clear,
      );
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            error: 'The provider rejected the API key. Check Settings.',
            wall: Duration.zero);
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(
            dao: FakeDao(), analyzer: analyzer, latch: latch),
        showMealCard: (t, b, {payload}) async => cards.add((t, b)),
        clock: () => DateTime(2026, 7, 24, 5, 0),
      );
      expect(cards, isEmpty);
      expect(settings.isAnalysisBlocked, isFalse);
    });

    // h4 r4scan-3: a pause the open app armed while the run went on (the
    // overlap is expected on Android) was said there, in its snackbar; the
    // run's card said it again, and its record read 'paused' for a run
    // that had handled every photo before the pause. Review of r4scan-3:
    // an Android app engine in the background analyzes too, and its
    // snackbar waits for the user's return (and dies with the process):
    // a pause it arms there still gets the run's card.
    group('a pause the open app armed during the run', () {
      const network = AnalysisOutcome(
          error: 'Error contacting the provider (network or service issue).',
          retryable: true,
          wall: Duration.zero);

      Future<
          ({
            List<(String, String)> cards,
            String? stop,
            int calls,
            String title
          })> runWith(List<IntakePhoto> batch, {required bool onScreen}) async {
        final settings = await settingsWith(key: 'k');
        final store = await SharedPreferences.getInstance();
        // The open app's engine: its own AppSettings over the same store,
        // and its own latch, as di.dart builds it.
        final app = await AppSettings.load(
            prefs: store,
            keyStore: MemoryKeyStore()..data['gemini_api_key'] = 'k');
        final appLatch = autoScanLatchFor(app, onScreen: () => onScreen);
        final cards = <(String, String)>[];
        var calls = 0;
        final analyzer = FakeAnalyzer()
          ..nextPhotoOutcome = network
          // Meanwhile the app's own scan got 'key rejected', armed the
          // pause and gave its notice (PhotoPipeline._settleFailedAnalysis).
          ..onAnalyze = () async {
            calls++;
            await appLatch.block(
                AnalysisErrorKind.rejectedKey, appLatch.revision());
            await appLatch.said!();
          };
        final recorder = BackgroundRunRecorder(store, platform: 'android');
        await recorder.begin();
        await headlessBackfillWith(
          settings: settings,
          prefs: store,
          intake: EmittingIntake()..batch = batch,
          pipeline: () async => PhotoPipeline(
              dao: FakeDao(),
              analyzer: analyzer,
              latch: autoScanLatchFor(settings, rereadProfile: true)),
          showMealCard: (t, b, {payload}) async => cards.add((t, b)),
          recorder: recorder,
          clock: () => DateTime(2026, 7, 24, 5, 0),
        );
        expect(app.analysisBlockedKind, 'rejectedKey');
        expect(settings.analysisBlockedKind, 'rejectedKey',
            reason: 'the run reads it from disk at its end');
        return (
          cards: cards,
          stop: recorder.current?.stopReason,
          calls: calls,
          title: localizationsFor(settings.appLanguage).autoScanPausedTitle
        );
      }

      test('said on screen: no card, and a run that handled every photo is '
          'recorded done', () async {
        final r = await runWith([photo(1)], onScreen: true);
        expect(r.cards, isEmpty, reason: 'the app said it on screen');
        expect(r.stop, BackgroundStop.done);
      });

      test('said on screen: no card either when it held back a photo of the '
          'run, which is then recorded paused', () async {
        final r = await runWith([photo(1), photo(2)], onScreen: true);
        expect(r.calls, 1, reason: 'photo 2 was let go for the pause');
        expect(r.cards, isEmpty);
        expect(r.stop, BackgroundStop.paused);
      });

      test('armed with the app in the background: the run posts the one '
          'card, and records it was paused', () async {
        for (final batch in [
          [photo(1)],
          [photo(1), photo(2)],
        ]) {
          SharedPreferences.setMockInitialValues({});
          final r = await runWith(batch, onScreen: false);
          expect(r.cards, hasLength(1),
              reason: 'its snackbar waits for the return (${batch.length})');
          expect(r.cards.single.$1, r.title);
          expect(r.stop, BackgroundStop.paused);
        }
      });
    });

    test('does nothing while a blocked region latched the scan', () async {
      final settings = await settingsWith(key: 'k');
      await settings.blockAutomaticAnalysis('regionBlocked');
      final intake = EmittingIntake()..batch = [photo(1)];
      final ok = await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async =>
            PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer()),
        showMealCard: (_, _, {payload}) async {},
      );
      expect(ok, isTrue);
      expect(intake.scans, 0);
      expect(prefs.getString(backgroundWatermarkPrefsKey), isNull);
    });

    test('a photo another run is still analyzing holds the watermark in '
        'front of it', () async {
      // iOS expired the PREVIOUS run's grant mid-analysis: its 'processing'
      // row for photo 2 is still in the ledger (the launch sweep has not
      // run). This run must not checkpoint past photo 2 — the old
      // alreadyTracked reading did exactly that, and the photo was never
      // offered again (2026-10-07).
      final settings = await settingsWith(key: 'k');
      final afterPhoto1 = DateTime(2026, 7, 24, 1, 0);
      final afterPhoto2 = DateTime(2026, 7, 24, 2, 0);
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2)]
        ..safeFrontiers = [afterPhoto1, afterPhoto2]
        ..frontier = afterPhoto1; // the real intake halts where photo 2 is released
      final dao = FakeDao();
      final hash2 = md5.convert(photo(2).bytes).toString();
      dao.ledger[hash2] = IngestionStatus.processing;
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': true, 'food_items': []},
            isFood: true,
            wall: Duration.zero);
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: dao, analyzer: analyzer),
        showMealCard: (_, _, {payload}) async {},
        clock: () => DateTime(2026, 7, 24, 5, 0),
      );
      // Photo 1 landed and checkpointed; photo 2's per-photo checkpoint
      // must NOT have advanced the watermark to afterPhoto2.
      expect(prefs.getString(backgroundWatermarkPrefsKey),
          afterPhoto1.toUtc().toIso8601String());
      expect(dao.meals, hasLength(1));
      expect(dao.ledger[hash2], IngestionStatus.processing,
          reason: 'the other run\'s reservation is left for it, or the '
              'launch sweep, to finish');
    });

    test('per-photo checkpoints persist the intake safeFrontier as they go',
        () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()
        ..batch = [photo(1), photo(2)]
        ..safeFrontiers = [
          DateTime(2026, 7, 24, 1, 0),
          DateTime(2026, 7, 24, 2, 0),
        ];
      final seenMarks = <String?>[];
      final analyzer = FakeAnalyzer()
        ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': true, 'food_items': []},
            isFood: true,
            wall: Duration.zero);
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(
            dao: _CheckpointSpyDao(
                () => seenMarks.add(
                    prefs.getString(backgroundWatermarkPrefsKey))),
            analyzer: analyzer),
        showMealCard: (_, _, {payload}) async {},
        clock: () => DateTime(2026, 7, 24, 5, 0),
      );
      // The SECOND photo's save observed the FIRST photo's checkpoint —
      // proof a WorkManager hard-stop mid-batch keeps prior progress.
      expect(seenMarks.length, 2);
      expect(seenMarks[1],
          DateTime(2026, 7, 24, 1, 0).toUtc().toIso8601String());
    });

    test('an aborted scan does NOT advance the watermark', () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..throwAfterEmit = true;
      final ok = await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer()),
        showMealCard: (_, _, {payload}) async {},
      );
      expect(ok, isTrue); // still WorkManager success — no retry storm
      expect(prefs.getString(backgroundWatermarkPrefsKey), isNull);
    });

    test('failed analyses produce no meal card', () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1)];
      final cards = <String>[];
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: FakeAnalyzer()),
        showMealCard: (_, body, {payload}) async => cards.add(body),
      );
      expect(cards, isEmpty);
    });

    for (final (lang, title, body) in const [
      // The card's summary is in the app language too (zh 千卡), and does
      // not repeat the title (Play push, UX screenshot 06).
      ('zh', '🍽️ 已扣除剩菜', 'Noodles —— 减 300 千卡，现约 300 千卡'),
      ('en', '🍽️ Leftovers deducted', 'Noodles — −300 kcal, now ~300 kcal'),
    ]) {
      test('[$lang] a leftover deduction posts ONE card; not-food and '
          'failures still post none', () async {
        // A second photo of the same plate cuts a logged meal's calories
        // unattended — it used to happen with no card at all.
        final settings = await settingsWith(key: 'k');
        await settings.setAppLanguage(lang);
        final intake = EmittingIntake()
          ..batch = [photo(1), photo(2), photo(3)];
        final cards = <(String, String)>[];
        await headlessBackfillWith(
          settings: settings,
          prefs: prefs,
          intake: intake,
          pipeline: () async => _ScriptedPipeline([
            const PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
                'Leftovers deducted: Noodles — −300 kcal, now ~300 kcal',
                detail: 'Noodles — −300 kcal, now ~300 kcal',
                mealName: 'Noodles',
                kcal: '300',
                deductedKcal: 300,
                mealId: 7,
                mealDate: '2026-10-12',
                previousAnalysis: {'is_food': true}),
            const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food'),
            const PhotoOutcome(PhotoOutcomeKind.failed, 'bad photo',
                errorKind: AnalysisErrorKind.badPhoto),
          ]),
          showMealCard: (title, body, {payload}) async =>
              cards.add((title, body)),
        );
        expect(cards, [(title, body)]);
      });
    }

    // h1212 r2reports-1 review: a later photo of a meal already cut that
    // put calories back, or changed nothing, posted "Leftovers deducted"
    // over a "+150 kcal" body.
    for (final (lang, cut, updated, up, same) in const [
      (
        'en',
        '🍽️ Leftovers deducted',
        '🍽️ Leftovers updated',
        'Tray — +150 kcal, now ~815 kcal',
        'Tray — no change, still ~665 kcal',
      ),
      (
        'zh',
        '🍽️ 已扣除剩菜',
        '🍽️ 剩菜扣除已更新',
        'Tray —— 加 150 千卡，现约 815 千卡',
        'Tray —— 没有变化，仍约 665 千卡',
      ),
    ]) {
      test('[$lang] a leftover update is titled as an update, a cut as a '
          'deduction', () async {
        final settings = await settingsWith(key: 'k');
        await settings.setAppLanguage(lang);
        final intake = EmittingIntake()
          ..batch = [photo(1), photo(2), photo(3)];
        final cards = <(String, String)>[];
        await headlessBackfillWith(
          settings: settings,
          prefs: prefs,
          intake: intake,
          pipeline: () async => _ScriptedPipeline([
            const PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
                'Leftovers updated: Tray — +150 kcal, now ~815 kcal',
                detail: 'Tray — +150 kcal, now ~815 kcal',
                mealName: 'Tray',
                kcal: '815',
                deductedKcal: -150,
                mealId: 7,
                mealDate: '2026-10-12',
                previousAnalysis: {'is_food': true}),
            const PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
                'Leftovers updated: Tray — no change, still ~665 kcal',
                detail: 'Tray — no change, still ~665 kcal',
                mealName: 'Tray',
                kcal: '665',
                deductedKcal: 0,
                mealId: 7,
                mealDate: '2026-10-12',
                previousAnalysis: {'is_food': true}),
            const PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
                'Leftovers deducted: Tray — −300 kcal, now ~665 kcal',
                detail: 'Tray — −300 kcal, now ~665 kcal',
                mealName: 'Tray',
                kcal: '665',
                deductedKcal: 300,
                mealId: 7,
                mealDate: '2026-10-12',
                previousAnalysis: {'is_food': true}),
          ]),
          showMealCard: (title, body, {payload}) async =>
              cards.add((title, body)),
        );
        expect(cards.map((c) => c.$1), [updated, updated, cut]);
        expect(cards[0].$2, up);
        expect(cards[1].$2, same);
      });
    }

    // View-after-share lane: a tap on a Logged meals card goes to its meal
    // on both phones (ui/meal_reveal.dart), which the card names.
    test('each meal card names its meal, a leftover card the meal it cut',
        () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1), photo(2), photo(3)];
      final payloads = <String?>[];
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => _ScriptedPipeline([
          const PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: Toast',
              detail: 'Toast — ~200 kcal',
              mealName: 'Toast',
              kcal: '200',
              mealId: 41,
              mealDate: '2026-10-12'),
          const PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
              'Leftovers deducted: Noodles — −300 kcal, now ~300 kcal',
              detail: 'Noodles — −300 kcal, now ~300 kcal',
              mealName: 'Noodles',
              kcal: '300',
              deductedKcal: 300,
              mealId: 7,
              mealDate: '2026-10-12',
              previousAnalysis: {'is_food': true}),
          const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food'),
        ]),
        showMealCard: (_, _, {payload}) async => payloads.add(payload),
      );
      expect(payloads, ['meal:41', 'meal:7']);
    });

    test('the paused notice names no meal', () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..batch = [photo(1)];
      final cards = <(String, String?)>[];
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(
            dao: FakeDao(),
            analyzer: FakeAnalyzer()
              ..nextPhotoOutcome = const AnalysisOutcome(
                  error: 'The provider rejected the API key. Check Settings.',
                  wall: Duration.zero),
            latch: autoScanLatchFor(settings)),
        showMealCard: (t, _, {payload}) async => cards.add((t, payload)),
        clock: () => DateTime(2026, 7, 24, 5, 0),
      );
      final l = localizationsFor(settings.appLanguage);
      expect(cards, [(l.autoScanPausedTitle, null)]);
    });
  });

  // Every card said 'Meal logged automatically' in its bold line, and none
  // which photo it was about: last night's dinner, logged at 8:00, read
  // like a meal eaten just now.
  group('the meal card (mealCardText)', () {
    const pasta = PhotoOutcome(
        PhotoOutcomeKind.saved, 'Meal logged: Pasta — ~650 kcal',
        analysis: {'is_food': true, 'meal_description': 'Pasta'},
        detail: 'Pasta — ~650 kcal',
        mealName: 'Pasta',
        kcal: '650');
    final now = DateTime(2026, 12, 25, 23, 5);

    test('the calories in the title, the meal and when its photo was taken '
        'under it', () {
      expect(
          mealCardText(localizationsFor('en'), pasta,
              taken: DateTime(2026, 12, 25, 12, 41), now: now),
          (title: '🍽️ Logged ~650 kcal', body: 'Pasta\nPhoto taken: 12:41 PM'));
      expect(
          mealCardText(localizationsFor('zh'), pasta,
              taken: DateTime(2026, 12, 25, 12, 41), now: now),
          (title: '🍽️ 已记录约 650 千卡', body: 'Pasta\n拍摄时间：12:41'));
    });

    test('a photo of another day: with the date, true whenever it is read',
        () {
      for (final (lang, line) in [
        ('en', 'Photo taken: Dec 24 7:12 PM'),
        ('zh', '拍摄时间：12月24日 19:12'),
      ]) {
        expect(
            mealCardText(localizationsFor(lang), pasta,
                    taken: DateTime(2026, 12, 24, 19, 12), now: now)
                .body,
            endsWith(line));
      }
    });

    test('no capture time: no line about it; no calories: the old title', () {
      final l = localizationsFor('en');
      expect(
          mealCardText(
              l,
              const PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: x',
                  mealName: 'Soup', kcal: '?'),
              now: now),
          (title: l.mealCardAutoTitle, body: 'Soup'));
      expect(mealCardText(l, pasta, now: now).body, 'Pasta');
      expect(
          mealCardText(
              l,
              const PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: x',
                  detail: 'Soup'),
              now: now),
          (title: l.mealCardAutoTitle, body: 'Soup'));
    });

    test('a leftover card keeps its title and says which photo too', () {
      expect(
          mealCardText(
              localizationsFor('en'),
              const PhotoOutcome(PhotoOutcomeKind.leftoverApplied, 'x',
                  mealName: 'Noodles', kcal: '300', deductedKcal: 300),
              taken: DateTime(2026, 12, 25, 13, 5),
              now: now),
          (
            title: '🍽️ Leftovers deducted',
            body: 'Noodles — −300 kcal, now ~300 kcal\nPhoto taken: 1:05 PM'
          ));
    });

    // iOS has one switch for all of the app's notifications, so without
    // this one the daily summary went with them.
    test('Meal alerts off: no card for a meal or leftovers, but the '
        'notice that logging stopped comes', () async {
      final settings = await settingsWith(key: 'k');
      await settings.setMealCards(false);
      final cards = <String>[];
      Future<void> run(PhotoPipeline Function() pipeline, int n) async =>
          headlessBackfillWith(
            settings: settings,
            prefs: await SharedPreferences.getInstance(),
            intake: EmittingIntake()..batch = [for (var i = 1; i <= n; i++) photo(i)],
            pipeline: () async => pipeline(),
            showMealCard: (t, _, {payload}) async => cards.add(t),
            clock: () => now,
          );
      await run(
          () => _ScriptedPipeline([
                pasta,
                const PhotoOutcome(PhotoOutcomeKind.leftoverApplied, 'x',
                    mealName: 'Noodles', kcal: '300', deductedKcal: 300),
              ]),
          2);
      expect(cards, isEmpty);
      await run(
          () => PhotoPipeline(
              dao: FakeDao(),
              analyzer: FakeAnalyzer()
                ..nextPhotoOutcome = const AnalysisOutcome(
                    error: 'The provider rejected the API key. Check Settings.',
                    wall: Duration.zero),
              latch: autoScanLatchFor(settings)),
          1);
      expect(cards, ['Automatic logging is paused']);
    });

    test('a photo the scan logs carries its own time to the card', () async {
      final cards = <(String, String)>[];
      final settings = await settingsWith(key: 'k');
      await headlessBackfillWith(
        settings: settings,
        prefs: await SharedPreferences.getInstance(),
        intake: EmittingIntake()
          ..batch = [
            IntakePhoto(Uint8List.fromList([1]), 'a1', 'IMG_1.jpg',
                capturedAt: DateTime(2026, 12, 25, 12, 41))
          ],
        pipeline: () async => _ScriptedPipeline([pasta]),
        showMealCard: (t, b, {payload}) async => cards.add((t, b)),
        clock: () => now,
      );
      expect(cards,
          [('🍽️ Logged ~650 kcal', 'Pasta\nPhoto taken: 12:41 PM')]);
    });
  });

  // Cut on a lock screen before it said what to do.
  test('the notice that logging stopped is short, for every reason', () {
    for (final (lang, longest) in [('en', 141), ('zh', 61)]) {
      final l = localizationsFor(lang);
      expect(l.autoScanPausedTitle.length, lessThan(30));
      for (final kind in [
        'rejectedKey', 'unsendableKey', 'regionBlocked', 'billing', //
        'accountBlocked', 'profileTooLong', 'badModel', 'modelRefused',
        'serverNotReady',
      ]) {
        for (final provider in ['gemini', 'server']) {
          final body = autoScanPausedNotice(l,
              kind: kind, provider: provider, serverBackend: 'claude')!;
          expect(body.length, lessThanOrEqualTo(longest), reason: body);
          expect(
              body, contains(lang == 'zh' ? '照片都会保留' : 'photos are kept'));
          expect(body, isNot(contains('你的你')));
          expect(body, isNot(contains('你的 你')));
        }
      }
      expect(
          autoScanPausedNotice(l,
              kind: 'quota', provider: 'gemini', serverBackend: 'claude'),
          isNull);
    }
  });

  // The Play push (UX screenshot 06): 'Meal logged: Pasta — ~650 kcal'
  // under the title 'Meal logged automatically' said it twice.
  group('the meal card\'s body (mealCardBody)', () {
    for (final lang in const ['en', 'zh']) {
      final l = localizationsFor(lang);
      test('[$lang] a saved meal: its name and calories, nothing repeated',
          () {
        const o = PhotoOutcome(
            PhotoOutcomeKind.saved, 'Meal logged: Pasta — ~650 kcal',
            analysis: {'is_food': true, 'meal_description': 'Pasta'},
            detail: 'Pasta — ~650 kcal',
            mealName: 'Pasta',
            kcal: '650');
        final body = mealCardBody(l, o);
        expect(body, l.outcomeSavedSummary('Pasta', '650'));
        expect(body, isNot(contains(l.outcomeSavedMsg('').trim())));
        expect(l.mealCardAutoTitle, isNot(contains(body)));
      });

      test('[$lang] a meal with no description is named like everywhere '
          'else', () {
        const o = PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: Meal',
            analysis: {'is_food': true},
            mealName: 'Meal',
            kcal: '400');
        expect(mealCardBody(l, o), l.outcomeSavedSummary(l.nlUnnamedMeal, '400'));
      });
    }

    // h1212 notif-5: the card said '−1200 kcal, now ~1,300 kcal' beside
    // the snackbar's '−1,200' (the L3 rule, format.dart).
    test('a leftover cut over a thousand kcal has its separator', () {
      const o = PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
          'Leftovers deducted: Party platter — −1,200 kcal, now ~1,300 kcal',
          detail: 'Party platter — −1,200 kcal, now ~1,300 kcal',
          mealName: 'Party platter',
          kcal: '1,300',
          deductedKcal: 1200);
      expect(mealCardBody(localizationsFor('en'), o), o.detail);
      expect(mealCardBody(localizationsFor('zh'), o),
          'Party platter —— 减 1,200 千卡，现约 1,300 千卡');
    });

    // h1212 r2reports-1: a second leftover photo of a meal already cut can
    // put calories back or change nothing: no '−' then.
    for (final (lang, up, same, cut) in const [
      (
        'en',
        'Tray — +1,150 kcal, now ~1,815 kcal',
        'Tray — no change, still ~483 kcal',
        'Tray — −300 kcal, now ~665 kcal',
      ),
      (
        'zh',
        'Tray —— 加 1,150 千卡，现约 1,815 千卡',
        'Tray —— 没有变化，仍约 483 千卡',
        'Tray —— 减 300 千卡，现约 665 千卡',
      ),
    ]) {
      test('[$lang] leftovers that put calories back or changed nothing',
          () {
        final l = localizationsFor(lang);
        expect(
            mealCardBody(
                l,
                const PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
                    'Leftovers updated: Tray — +1,150 kcal, now ~1,815 kcal',
                    mealName: 'Tray', kcal: '1,815', deductedKcal: -1150)),
            up);
        expect(
            mealCardBody(
                l,
                const PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
                    'Leftovers updated: Tray — no change, still ~483 kcal',
                    mealName: 'Tray', kcal: '483', deductedKcal: 0)),
            same);
        expect(
            mealCardBody(
                l,
                const PhotoOutcome(PhotoOutcomeKind.leftoverApplied,
                    'Leftovers deducted: Tray — −300 kcal, now ~665 kcal',
                    mealName: 'Tray', kcal: '665', deductedKcal: 300)),
            cut);
      });
    }

    test('without a name or calories: the summary, then the snackbar line',
        () {
      final l = localizationsFor('en');
      expect(
          mealCardBody(
              l,
              const PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: x',
                  detail: 'Soup')),
          'Soup');
      expect(
          mealCardBody(
              l, const PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: x')),
          isNotEmpty);
    });
  });

  // 2026-10-19 (review): the budget admits a photo until 15 s after the
  // scan starts, a second or two into iOS's ~30 s grant. A stalled ImageIO
  // reply held for the app engine's 15 s deadline came back at ~30 s, after
  // iOS had killed the run, and left the photo 'processing'.
  group('the iOS grant and a stalled native decode', () {
    testWidgets('a HEIC offered at the end of the budget, whose ImageIO reply '
        'never comes, is released inside an assumed 30 s grant',
        (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
          imageIOChannel, (_) => Completer<Object?>().future);
      addTearDown(
          () => messenger.setMockMethodCallHandler(imageIOChannel, null));
      isHeadlessEngine = true; // what runHeadlessBackfill sets first
      addTearDown(() => isHeadlessEngine = false);

      // Fake time (testWidgets): the binding's clock moves with pump().
      DateTime now() => tester.binding.clock.now();
      // Engine boot and the settings load spend ~2 s of the grant before
      // the scan, and its budget, start.
      final grantEnds = now().add(const Duration(seconds: 28));
      final settings = await settingsWith(key: 'k');
      final prefs = await SharedPreferences.getInstance();
      final dao = _ReleaseClockDao(now);
      // ftyp/heic: not anything the pure-Dart decoder or the unprocessed
      // fallback will take.
      final heic = IntakePhoto(
          Uint8List.fromList(
              [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63]),
          'asset9',
          'IMG_9.HEIC');
      var finished = false;
      unawaited(headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: _LateIntake(heic,
            before: iosBackgroundBudget - const Duration(milliseconds: 100)),
        pipeline: () async => PhotoPipeline(
            dao: dao,
            analyzer: GeminiAnalyzer(settings,
                client: MockClient((_) async {
                  fail('nothing decodable, so nothing may be sent');
                }),
                sleep: (_) async {},
                // Production's chain (platform defaults: headless from the
                // flag above, the real channel). Only the pure-Dart step
                // is stubbed with what it answers for HEIC, null: it runs
                // in an isolate, which fake time cannot drive.
                normalizer: (b) => decodeForUpload(b,
                    pureDart: normalizeForAnalysis,
                    longSidePx: kAnalysisLongSidePx,
                    jpegQuality: kAnalysisJpegQuality,
                    isolate: (_, _) async => null,
                    ios: true)),
            hasher: (b) async => md5.convert(b).toString(),
            deferUndecodable: true),
        showMealCard: (_, _, {payload}) async {},
        clock: now,
        budget: iosBackgroundBudget,
      ).then((_) => finished = true));
      final giveUp = grantEnds.add(const Duration(seconds: 30));
      while (!finished && now().isBefore(giveUp)) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(finished, isTrue);
      expect(dao.releasedAt, isNotNull, reason: 'deferred, so released');
      expect(dao.releasedAt!.isBefore(grantEnds), isTrue,
          reason: 'released at ${dao.releasedAt}, the grant ends at '
              '$grantEnds: past it iOS has killed the run and the row '
              'stays processing');
      expect(dao.ledger, isEmpty,
          reason: 'neither processing nor failed: the next run re-offers it');
    });
  });

  group('syncBackgroundScan', () {
    late RecordingScheduler scheduler;

    setUp(() {
      scheduler = RecordingScheduler();
      debugSchedulerOverride = scheduler;
      debugIsAndroidOverride = true;
    });

    tearDown(() {
      debugSchedulerOverride = null;
      debugIsAndroidOverride = null;
    });

    test('enabled → update-registers the periodic job with settings values, '
        'never cancelling a run in progress', () async {
      final settings = await settingsWith(key: 'k', lookback: 5);
      await syncBackgroundScan(settings);
      // Review 171, C7: the cancel that came first stopped a running
      // worker (and its engine, mid-upload) at every app start.
      expect(scheduler.calls, [
        'init',
        'register:$photoBackfillUniqueName:$photoBackfillTaskName',
      ]);
      expect(scheduler.policy, ExistingPeriodicWorkPolicy.update);
      expect(scheduler.frequency, backgroundScanFrequency);
      expect(scheduler.inputData, {'lookbackDays': 5});
    });

    // What the real WorkmanagerScheduler hands WorkManager (2026-12-12).
    // CONNECTED keeps JobScheduler's hold on a network the app may not
    // use: Data Saver or Background data off on mobile data, an always-on
    // VPN that is down, none at all. NetworkType.notRequired would drop it
    // (r2native-1 tried it, for the phones whose validation probe fails on
    // every network: CONNECTED also asks for a VALIDATED network, see
    // background.dart): every period would then fail each new photo's
    // sends and pause through their retries, and a usable network would
    // wait a period more. Which way to go there is the owner's call.
    test('Android: the job WorkManager is handed waits for a network the '
        'app may use', () async {
      debugSchedulerOverride = null; // the real WorkmanagerScheduler
      debugAppChannelOverride = AppChannel.github;
      addTearDown(() => debugAppChannelOverride = null);
      final before = WorkmanagerPlatform.instance;
      final plugin = _RecordingWorkmanager();
      WorkmanagerPlatform.instance = plugin;
      addTearDown(() => WorkmanagerPlatform.instance = before);
      final settings = await settingsWith(key: 'k', lookback: 5);
      await syncBackgroundScan(settings);
      expect(plugin.calls, [
        'init',
        'register:$photoBackfillUniqueName:$photoBackfillTaskName',
      ]);
      // UPDATE: an installed job takes a new spec at the next start.
      expect(plugin.policy, ExistingPeriodicWorkPolicy.update);
      final constraints = plugin.constraints;
      expect(constraints?.networkType, NetworkType.connected,
          reason: 'notRequired drops JobScheduler\'s blocked-network hold');
      // Nothing else was asked for: battery, charging, idle and storage
      // stay as they were (the plugin leaves an unset one off).
      expect(
          (
            constraints?.requiresBatteryNotLow,
            constraints?.requiresCharging,
            constraints?.requiresDeviceIdle,
            constraints?.requiresStorageNotLow,
          ),
          (null, null, null, null));
    });

    // Review 171, C8. Until the Play push the job also carried Android's
    // daily summary, so it stayed registered with the watcher off (the
    // 2026-08-16 regression: cancelling it silently killed the summary).
    // The summary is an OS alarm now (os_summary.dart) and needs no job,
    // so a job with nothing to scan no longer boots an engine every 30
    // minutes to write a launch stamp and stop.
    test('Android, watcher off → the job is cancelled, and the summary '
        'does not need it', () async {
      final settings = await settingsWith(key: 'k', watcher: false);
      expect(settings.summaryEnabled, isTrue);
      await syncBackgroundScan(settings);
      expect(scheduler.calls, ['cancel:$photoBackfillUniqueName']);
    });

    test('Android, watcher switched on and off → registered, then '
        'cancelled', () async {
      final settings = await settingsWith(key: 'k', watcher: true);
      await syncBackgroundScan(settings);
      await settings.setWatcherEnabled(false);
      await syncBackgroundScan(settings);
      expect(scheduler.calls, [
        'init',
        'register:$photoBackfillUniqueName:$photoBackfillTaskName',
        'cancel:$photoBackfillUniqueName',
      ]);
    });

    // Settings says when no scan has started for a day. After a week with
    // the watcher off, its next switch-on must not find last week's time.
    test('Android, watcher off → the time of the last run is forgotten; on, '
        'it stays', () async {
      final settings = await settingsWith(key: 'k', watcher: true);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          backgroundLastRunPrefsKey, DateTime.utc(2026, 12, 12).toString());
      await syncBackgroundScan(settings);
      expect(await lastBackgroundRun(), isNotNull);
      await settings.setWatcherEnabled(false);
      await syncBackgroundScan(settings);
      expect(await lastBackgroundRun(), isNull);
    });

    // The Google Play build has no Watch Camera Roll (core/app_channel.dart):
    // the job a GitHub install registered is cancelled, and none is ever
    // registered, whatever the stored setting says.
    test('the Play build, watcher setting on → cancelled, never registered',
        () async {
      debugAppChannelOverride = AppChannel.play;
      addTearDown(() => debugAppChannelOverride = null);
      final settings = await settingsWith(key: 'k', watcher: true);
      await syncBackgroundScan(settings);
      expect(scheduler.calls, ['cancel:$photoBackfillUniqueName']);
    });

    test('iOS, watcher off → the job STAYS registered: its background '
        'refresh also carries iCloud Backup', () async {
      debugIsAndroidOverride = false;
      debugIsIOSOverride = true;
      addTearDown(() => debugIsIOSOverride = null);
      final settings = await settingsWith(key: 'k', watcher: false);
      await syncBackgroundScan(settings);
      expect(scheduler.calls, [
        'init',
        'cancel:$photoBackfillUniqueName',
        'register:$photoBackfillUniqueName:$photoBackfillTaskName',
      ]);
      expect(scheduler.frequency, backgroundScanFrequency);
    });

    // 2026-11-28: iOS's request for the next scan is kept alive through a
    // channel of its own (background_schedule.dart), asked right behind
    // this submit and at every return to the app and every leave.
    group('the request iOS holds for the next scan', () {
      const channel = MethodChannel(backgroundScheduleChannelName);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      late List<MethodCall> asked;

      /// iOS's side of the channel: it holds [held] requests and answers a
      /// submit with [refusal] (null: taken).
      void ios({int held = 0, Map<String, Object?>? refusal}) {
        asked = [];
        messenger.setMockMethodCallHandler(channel, (call) async {
          asked.add(call);
          return call.method == 'pending' ? held : refusal;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }

      // Android's whole background path is the WorkManager calls pinned
      // above. Nothing here may add to it: not a channel call, not a
      // scheduler call, not a stored value.
      test('Android: the WorkManager calls and nothing else, at a launch, '
          'a setting change, a return to the app or a leave', () async {
        ios();
        final settings = await settingsWith(key: 'k', lookback: 5);
        final prefs = await SharedPreferences.getInstance();
        final before = prefs.getKeys();
        await syncBackgroundScan(settings);
        // What the shell's hook would do, were it handed one on Android.
        expect(await keepBackgroundScanScheduled(settings), isNull);
        expect(await lastBackgroundSchedule(), isNull);
        expect(scheduler.calls, [
          'init',
          'register:$photoBackfillUniqueName:$photoBackfillTaskName',
        ]);
        expect(scheduler.policy, ExistingPeriodicWorkPolicy.update);
        expect(scheduler.frequency, backgroundScanFrequency);
        expect(scheduler.inputData, {'lookbackDays': 5});
        await settings.setWatcherEnabled(false);
        await syncBackgroundScan(settings);
        expect(await keepBackgroundScanScheduled(settings), isNull);
        expect(scheduler.calls.last, 'cancel:$photoBackfillUniqueName');
        expect(scheduler.calls, hasLength(3));
        expect(asked, isEmpty, reason: 'the iOS channel is never called');
        expect(prefs.getKeys().difference(before), isEmpty,
            reason: 'nothing stored: ${prefs.getKeys().difference(before)}');
        expect(prefs.getString(backgroundSchedulePrefsKey), isNull);
      });

      group('iOS', () {
        setUp(() {
          debugIsAndroidOverride = false;
          debugIsIOSOverride = true;
        });
        tearDown(() => debugIsIOSOverride = null);

        test('workmanager\'s submit was refused (it only logs that): one '
            'more is made, and its refusal is recorded', () async {
          ios(refusal: {'domain': 'BGTaskSchedulerErrorDomain', 'code': 1});
          final settings = await settingsWith(key: 'k');
          await syncBackgroundScan(settings);
          expect(scheduler.calls, [
            'init',
            'cancel:$photoBackfillUniqueName',
            'register:$photoBackfillUniqueName:$photoBackfillTaskName',
          ]);
          expect([for (final c in asked) c.method], ['pending', 'submit']);
          final now = await lastBackgroundSchedule();
          expect((now?.scheduled, now?.refusal),
              (false, BackgroundRefusal.unavailable));
        });

        // The plugin drops the old request before it makes the new one: a
        // failure in between left iOS with none, and no run came until the
        // app was opened again.
        test('a call of workmanager\'s fails: the request is made all the '
            'same, and the caller still hears of the failure', () async {
          ios();
          debugSchedulerOverride = scheduler = _FailingScheduler();
          final settings = await settingsWith(key: 'k');
          await expectLater(syncBackgroundScan(settings),
              throwsA(isA<PlatformException>()));
          expect(scheduler.calls, ['init', 'cancel:$photoBackfillUniqueName']);
          expect([for (final c in asked) c.method], ['pending', 'submit']);
          expect((await lastBackgroundSchedule())?.scheduled, isTrue);
        });

        // The start of the app makes its request with the app on screen,
        // whose own check, made as the app comes to the front, can be on
        // its way. That one counted the request workmanager then replaced:
        // handed its answer, "scheduled" was recorded with iOS holding
        // none, and none was made.
        test('a check on its way counted the request workmanager has '
            'cancelled, and iOS refused the new one: iOS is asked again, '
            'and holds a request in the end', () async {
          ios();
          var held = 1;
          final counted = Completer<void>();
          messenger.setMockMethodCallHandler(channel, (call) async {
            asked.add(call);
            if (call.method == 'submit') {
              held = 1;
              return null; // taken
            }
            final count = held;
            if (asked.length == 1) await counted.future;
            return count;
          });
          debugSchedulerOverride =
              scheduler = _CancellingScheduler(() => held = 0);
          final settings = await settingsWith(key: 'k');
          final shell = keepBackgroundScanScheduled(settings);
          await pumpEventQueue();
          final sync = syncBackgroundScan(settings);
          await pumpEventQueue();
          expect(scheduler.calls, [
            'init',
            'cancel:$photoBackfillUniqueName',
            'register:$photoBackfillUniqueName:$photoBackfillTaskName',
          ]);
          counted.complete();
          await Future.wait([shell, sync]);
          expect([for (final c in asked) c.method],
              ['pending', 'pending', 'submit']);
          expect(held, 1);
          final now = await lastBackgroundSchedule();
          expect((now?.scheduled, now?.submitted), (true, true));
        });

        test('workmanager\'s submit was taken: iOS holds it, nothing more is '
            'submitted, and "scheduled" is recorded', () async {
          ios(held: 1);
          final settings = await settingsWith(key: 'k', watcher: false);
          await syncBackgroundScan(settings);
          expect([for (final c in asked) c.method], ['pending']);
          expect((await lastBackgroundSchedule())?.scheduled, isTrue);
          // The shell's hook, at each return to the app and each leave:
          // wanted on iOS whatever the Watch Camera Roll switch says, as
          // the launch's own submit is.
          final again = await keepBackgroundScanScheduled(settings);
          expect((again?.scheduled, again?.submitted), (true, false));
          expect([for (final c in asked) c.method], ['pending', 'pending']);
        });

        test('the request was lost since: the next return to the app makes '
            'it again', () async {
          ios(held: 0);
          final settings = await settingsWith(key: 'k');
          final now = await keepBackgroundScanScheduled(settings);
          expect([for (final c in asked) c.method], ['pending', 'submit']);
          expect((now?.scheduled, now?.submitted), (true, true));
          expect(scheduler.calls, isEmpty,
              reason: 'never through workmanager: its cancel-then-register '
                  'would replace a request iOS holds');
        });
      });
    });
  });

  // Review (finding 3): the run loads its settings at its start and arms
  // the summary at its end, up to 9 minutes later; a summary switched off
  // or moved in the open app meanwhile was armed back as it was.
  group('the run re-arms the summary with the settings as they are now', () {
    Future<(AppSettings, SharedPreferences)> loaded(
        Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues(values);
      final prefs = await SharedPreferences.getInstance();
      return (
        await AppSettings.load(prefs: prefs, keyStore: MemoryKeyStore()),
        prefs
      );
    }

    final at = DateTime(2026, 11, 13, 19, 0); // a Friday
    late List<(int, String, DateTime)> armed;
    late List<int> cancelled;
    late ReportNotifier notifier;

    setUp(() {
      armed = [];
      cancelled = [];
      notifier = ReportNotifier(
        presenter: (_, _, _) async {},
        scheduler: (id, title, _, when, _) async => armed.add((id, title, when)),
        canceller: (id) async => cancelled.add(id),
        pendingIds: () async => const [],
        pendingRequests: () async => const [],
      );
    });

    Future<void> rearm(AppSettings s, SharedPreferences prefs,
            {bool ios = false}) =>
        rearmSummaryAfterRun(
            prefs: prefs,
            settings: s,
            notifier: notifier,
            openDao: () async => FakeDao()..seed(_thursday),
            ios: ios,
            now: () => at);

    test('switched off in the app mid-run: withdrawn, nothing armed',
        () async {
      final (s, prefs) = await loaded({'settings.summary_enabled': true});
      SharedPreferences.setMockInitialValues(
          {'settings.summary_enabled': false}); // the open app's write
      await rearm(s, prefs);
      expect(armed, isEmpty);
      expect(cancelled, ReportNotifier.dailySetIds);
      expect(s.summaryEnabled, isTrue, reason: 'the run\'s copy is stale');
    });

    test('moved, with a new goal and language: armed as they are now',
        () async {
      final (s, prefs) = await loaded({'settings.report_time': '21:30'});
      SharedPreferences.setMockInitialValues({
        'settings.report_time': '20:00',
        'settings.app_language': 'zh',
        'settings.calorie_goal': 1800,
      });
      await rearm(s, prefs);
      expect(armed.first.$3, DateTime(2026, 11, 13, 20, 0));
      expect(armed.first.$2, '周五：没有记录');
      expect(armed, hasLength(3), reason: 'the third day without a meal is last');
    });

    test('iOS too', () async {
      final (s, prefs) = await loaded({'settings.report_time': '21:30'});
      SharedPreferences.setMockInitialValues({'settings.report_time': '22:15'});
      await rearm(s, prefs, ios: true);
      expect(armed.first.$3, DateTime(2026, 11, 13, 22, 15));
    });

    test('a store that cannot be read: the run\'s own copy', () async {
      final (s, _) = await loaded({'settings.report_time': '21:30'});
      await rearm(s, _ThrowingPrefs());
      expect(armed.first.$3, DateTime(2026, 11, 13, 21, 30));
    });

    // Review of PR 78: finding no upload key, the app engine's load records
    // the host the address names for one it may not have read (SEC-1). The
    // re-read has no key store at all and loads as the background engine,
    // so it never writes that record.
    test('the re-read writes no preference', () async {
      SharedPreferences.setMockInitialValues({
        'settings.provider': 'server',
        'settings.server_base_url': 'https://a.example',
        'settings.report_time': '21:30',
      });
      final prefs = await SharedPreferences.getInstance();
      final run = await AppSettings.load(
          prefs: prefs, keyStore: MemoryKeyStore(), readOnlyKeys: true);
      final before = {for (final k in prefs.getKeys()) k: prefs.get(k)};
      final now = await summarySettingsNow(prefs, run);
      expect(now.serverBaseUrl, 'https://a.example');
      expect(now.serverApiKey, isNull);
      expect({for (final k in prefs.getKeys()) k: prefs.get(k)}, before);
    });
  });

  // Review of PR 79 (F2): a language picked for the app in Android 13+'s
  // settings reached only the app engine, at its next launch. The
  // background engine kept the explicit setting it last read: its meal
  // cards, the pause notice, the channel names and the model's meal names
  // (saved to the log) came out in the language just turned off there.
  // Android puts the app's language first in the engine's locales; the run
  // takes it, and writes nothing.
  group("Android 13 and later: the run takes a language picked in Android's "
      'settings since the app last ran', () {
    const zhCN = Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hans', countryCode: 'CN');
    final dispatcher = TestWidgetsFlutterBinding.instance.platformDispatcher;
    tearDown(dispatcher.clearLocalesTestValue);

    Future<(AppSettings, SharedPreferences)> loaded(
        Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues(values);
      final prefs = await SharedPreferences.getInstance();
      final keys = MemoryKeyStore()..data['gemini_api_key'] = 'k';
      return (await AppSettings.load(prefs: prefs, keyStore: keys), prefs);
    }

    test('its cards, channels and meal names are in it; nothing is written',
        () async {
      final (s, prefs) = await loaded({
        'settings.watcher_enabled': true,
        'settings.app_language': 'en',
        'app_language.android_agreed': 'en@1@2@3',
      });
      // 中文 picked for the app in Android's settings, the app not opened.
      dispatcher.localesTestValue = const [zhCN, Locale('en', 'US')];
      expect(takeAndroidLanguageForRun(s, prefs, android: true), 'en@1@2@3');
      expect(s.appLanguage, 'zh');
      expect(s.repliesInChinese, isTrue, reason: "the model's meal names");
      expect(notificationChannelFor(s.appLanguage).name,
          localizationsFor('zh').notificationChannelName);
      expect(prefs.getString('settings.app_language'), 'en',
          reason: "only the app engine's sync writes it");
      expect(prefs.getString('app_language.android_agreed'), 'en@1@2@3');

      final titles = <String>[];
      await headlessBackfillWith(
        settings: s,
        prefs: prefs,
        intake: EmittingIntake()..batch = [photo(1)],
        pipeline: () async => PhotoPipeline(
            dao: FakeDao(),
            analyzer: FakeAnalyzer()
              ..nextPhotoOutcome = const AnalysisOutcome(
                  analysis: {'is_food': true, 'food_items': []},
                  isFood: true,
                  wall: Duration.zero)),
        showMealCard: (title, _, {payload}) async => titles.add(title),
        clock: () => DateTime(2026, 11, 21, 12),
      );
      expect(titles, [localizationsFor('zh').mealCardAutoTitle]);
    });

    test('iOS, no agreement, or a pick in the app since: the stored language',
        () async {
      dispatcher.localesTestValue = const [zhCN];
      final (ios, iosPrefs) = await loaded({
        'settings.app_language': 'en',
        'app_language.android_agreed': 'en@1@2@3',
      });
      expect(takeAndroidLanguageForRun(ios, iosPrefs, android: false), isNull);
      expect(ios.appLanguage, 'en');

      // Android 12 and lower, or this version never ran in the app.
      final (none, nonePrefs) = await loaded({'settings.app_language': 'en'});
      expect(takeAndroidLanguageForRun(none, nonePrefs, android: true), isNull);
      expect(none.appLanguage, 'en');

      // English picked in the app after the agreement on 中文.
      final (app, appPrefs) = await loaded({
        'settings.app_language': 'en',
        'app_language.android_agreed': 'zh@1@2@3',
      });
      takeAndroidLanguageForRun(app, appPrefs, android: true);
      expect(app.appLanguage, 'en');
    });

    test("the summary it re-arms is in it, unless the app has agreed with "
        'Android since the run began', () async {
      final at = DateTime(2026, 11, 13, 19, 0); // a Friday
      final armed = <String>[];
      final notifier = ReportNotifier(
        presenter: (_, _, _) async {},
        scheduler: (id, title, _, when, _) async => armed.add(title),
        canceller: (_) async {},
        pendingIds: () async => const [],
        pendingRequests: () async => const [],
      );
      final values = <String, Object>{
        'settings.app_language': 'en',
        'app_language.android_agreed': 'en@1@2@3',
      };
      final (s, prefs) = await loaded(values);
      dispatcher.localesTestValue = const [zhCN];
      final agreedAtStart = takeAndroidLanguageForRun(s, prefs, android: true);
      Future<void> rearm() => rearmSummaryAfterRun(
          prefs: prefs,
          settings: s,
          notifier: notifier,
          openDao: () async => FakeDao()..seed(_thursday),
          ios: false,
          now: () => at,
          languageAgreedAtStart: agreedAtStart);
      await rearm();
      expect(armed.first, '周五：没有记录');

      // The app opened during the run and agreed with Android again: the
      // stored language is the newer word (this engine's locales are as
      // they were when it started).
      armed.clear();
      SharedPreferences.setMockInitialValues(
          {...values, 'app_language.android_agreed': 'en@1@2@4'});
      await rearm();
      expect(armed.first, 'Fri: no meals logged');
    });
  });

  // The scan asks about each photo it remembers (LibraryPhotoIntake
  // .ledgerStatus), through the run's one database handle.
  test('RunInFlight.ledgerStatus: what the run\'s own ledger says, and '
      'nothing before the pipeline exists', () async {
    final run = RunInFlight();
    expect(await run.ledgerStatus('chat'), isNull);
    run.pipeline = PhotoPipeline(
        dao: FakeDao()..ledger['chat'] = IngestionStatus.skipped,
        analyzer: FakeAnalyzer(),
        hasher: (_) async => 'chat');
    expect(await run.ledgerStatus('chat'), IngestionStatus.skipped);
    expect(await run.ledgerStatus('new'), isNull);
  });

  // Review (finding 10): a run cut at Android's 9-minute deadline used to
  // skip the re-arm, which sits at the run's end.
  group('RunInFlight.endAtDeadline (Android)', () {
    test('releases the photo in flight, then re-arms the summary', () async {
      final order = <String>[];
      final run = RunInFlight(deadline: DateTime(2026, 11, 13, 21, 9))
        ..rearm = () async => order.add('rearm');
      await run.endAtDeadline();
      expect(order, ['rearm'], reason: 'no pipeline yet: nothing to release');
    });

    test('a re-arm not set yet (the settings never loaded): nothing',
        () async {
      await expectLater(RunInFlight().endAtDeadline(), completes);
    });

    test('a failing re-arm is not a throw: the reply still goes', () async {
      final run = RunInFlight()..rearm = () async => throw StateError('db');
      await expectLater(run.endAtDeadline(), completes);
    });
  });

  group('HomeShell daily-card re-arm', () {
    // The OS-scheduled summary (both phones) carries content computed at
    // ARM time, so the shell must re-arm on every moment content can
    // change: lifecycle transitions and meal saves. Both pinned here.
    UiServices services(Future<void> Function() rearm) => UiServices(
          dao: FakeDao(),
          analyzer: FakeAnalyzer(),
          executor: FakeExecutor(),
          settings: FakeSettings(watcherEnabled: false),
          picker: FakePicker(),
          requestPhotoPermission: () async => true,
          refreshDailyNotification: rearm,
        );

    testWidgets('every lifecycle transition re-arms (pause included)',
        (tester) async {
      var calls = 0;
      await tester.pumpWidget(MaterialApp(
          home: HomeShell(services: services(() async => calls++))));
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.paused,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
      }
      expect(calls, 3);
    });

    testWidgets('a meal landing re-arms too', (tester) async {
      var calls = 0;
      await tester.pumpWidget(MaterialApp(
          home: HomeShell(services: services(() async => calls++))));
      signalMealsChanged();
      await tester.pump();
      expect(calls, 1);
    });

    // The chat (修改或删除某餐), describe, manual and leftover paths write
    // meals straight through the DAO — not the photo pipeline that fires
    // the signal — so the add flow's return used to reload Today only: a
    // meal deleted at 23:40 with the app left open was still in the 23:55
    // card (loop find 2026-10-07).
    testWidgets('closing a Meals-sheet screen (chat fix) re-arms',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var calls = 0;
      await tester.pumpWidget(MaterialApp(
          home: HomeShell(services: services(() async => calls++))));
      await tester.pumpAndSettle();
      final before = calls;
      await tester.tap(find.byKey(const Key('addMealFab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addFixMeal')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fixMealField')), findsOneWidget);
      expect(calls, before, reason: 'nothing changed yet');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(calls, before + 1);
    });

    testWidgets('closing the editor opened from a Today meal re-arms',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final now = DateTime.now();
      final dao = FakeDao()
        ..seed(Meal(
          id: 1,
          date: now.toIso8601String().substring(0, 10),
          time: '12:30 PM',
          timestamp: now.toIso8601String(),
          source: 'manual_text',
          analysis: const {
            'is_food': true,
            'meal_description': 'Noodles',
            'total_calories': 500,
          },
        ));
      var calls = 0;
      await tester.pumpWidget(MaterialApp(
          home: HomeShell(
              services: UiServices(
        dao: dao,
        analyzer: FakeAnalyzer(),
        executor: FakeExecutor(),
        settings: FakeSettings(watcherEnabled: false),
        picker: FakePicker(),
        requestPhotoPermission: () async => true,
        refreshDailyNotification: () async => calls++,
      ))));
      await tester.pumpAndSettle();
      final before = calls;
      await tester.tap(find.byKey(const ValueKey('meal1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('saveMealButton')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(calls, before + 1);
    });

    testWidgets('no hook (a host with no OS scheduler) is untouched',
        (tester) async {
      final intake = FakeIntake();
      await tester.pumpWidget(MaterialApp(
          home: HomeShell(
              services: UiServices(
        dao: FakeDao(),
        analyzer: FakeAnalyzer(),
        executor: FakeExecutor(),
        settings: FakeSettings(watcherEnabled: false),
        picker: FakePicker(),
        requestPhotoPermission: () async => true,
        photoIntake: intake,
      ))));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      signalMealsChanged();
      await tester.pump();
      // Nothing to assert on beyond "no throw": the hook is null there.
      expect(intake.backfillScans, 0);
    });
  });

  group('HomeShell resume catch-up', () {
    UiServices services(FakeIntake intake, {required bool watcher}) =>
        UiServices(
          dao: FakeDao(),
          analyzer: FakeAnalyzer(),
          executor: FakeExecutor(),
          settings: FakeSettings(watcherEnabled: watcher),
          picker: FakePicker(),
          requestPhotoPermission: () async => true,
          photoIntake: intake,
        );

    testWidgets('resumed + watcher on → backfillScan', (tester) async {
      final intake = FakeIntake();
      await tester.pumpWidget(
          MaterialApp(home: HomeShell(services: services(intake, watcher: true))));
      final before = intake.backfillScans;
      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(intake.backfillScans, before + 1);
      // Through foregroundCatchUp: today's photos first, and the coverage
      // moves the background watermark (a bare backfillScan did neither).
      expect(intake.newestDayFirstArgs.last, isTrue);
      expect(intake.checkpointed.last, isTrue);
      // Flush the delayed post-scan UI refresh so no timer is left pending.
      await tester.pump(const Duration(seconds: 16));
    });

    testWidgets('watcher off → no scan on resume', (tester) async {
      final intake = FakeIntake();
      await tester.pumpWidget(MaterialApp(
          home: HomeShell(services: services(intake, watcher: false))));
      final before = intake.backfillScans;
      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(intake.backfillScans, before);
    });

    // The Google Play build has no Watch Camera Roll (core/app_channel.dart):
    // no resume catch-up, even with the setting a GitHub install left on.
    testWidgets('the Play build: no scan on resume, whatever the setting',
        (tester) async {
      debugAppChannelOverride = AppChannel.play;
      addTearDown(() => debugAppChannelOverride = null);
      final intake = FakeIntake();
      await tester.pumpWidget(
          MaterialApp(home: HomeShell(services: services(intake, watcher: true))));
      final before = intake.backfillScans;
      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(intake.backfillScans, before);
      expect(intake.started, isFalse);
    });

    testWidgets('paused/inactive states never scan', (tester) async {
      final intake = FakeIntake();
      await tester.pumpWidget(
          MaterialApp(home: HomeShell(services: services(intake, watcher: true))));
      final before = intake.backfillScans;
      // Legal lifecycle order: inactive → hidden → paused.
      tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(intake.backfillScans, before);
    });
  });

  // 2026-11-28: a run starts an hour behind its watermark, so each one read
  // and hashed the photos it had logged last time again before it reached
  // a new one, out of the 15 s in which an iOS run may start a photo. On
  // iOS the scan now counts a photo a meal names covered without a read
  // (LibraryPhotoIntake.scanSkipsLogged), as the late-import pass does.
  group('the run does not read a photo a meal already names (iOS)', () {
    final breakfastAt = DateTime(2026, 11, 27, 8, 30);
    final lunchAt = DateTime(2026, 11, 27, 12, 0);
    final now = DateTime(2026, 11, 27, 12, 20);

    /// One run over a library that holds the breakfast the last run logged
    /// (the watermark sits on it) and a lunch photo taken since.
    Future<
        ({
          List<String> reads,
          List<String> hashed,
          FakeDao dao,
          BackgroundRunRecord record,
          DateTime? watermark,
        })> run({required bool skips}) async {
      final settings = await settingsWith(key: 'k');
      final p = await SharedPreferences.getInstance();
      await p.setString(backgroundWatermarkPrefsKey,
          breakfastAt.toUtc().toIso8601String());
      final library = _Library()
        ..assets.add(_Asset('breakfast', breakfastAt))
        ..assets.add(_Asset('lunch', lunchAt));
      final breakfastHash = md5.convert(utf8.encode('breakfast')).toString();
      final dao = FakeDao()
        ..seed(Meal(
            id: 1,
            date: '2026-11-27',
            time: '08:30 AM',
            timestamp: breakfastAt.toIso8601String(),
            source: MealSource.appWatch,
            imageHash: breakfastHash,
            fileId: 'breakfast',
            analysis: const {'is_food': true, 'total_calories': 320}));
      dao.ledger[breakfastHash] = IngestionStatus.saved;
      final hashed = <String>[];
      final recorder =
          BackgroundRunRecorder(p, platform: 'ios', clock: () => now);
      await recorder.begin();
      await headlessBackfillWith(
        settings: settings,
        prefs: p,
        // As _runAfterLaunch builds it (production_wiring_test pins the
        // arguments).
        intake: LibraryPhotoIntake(
            lookbackDays: () => settings.lookbackDays,
            library: library,
            clock: () => now,
            onBackfillListed: recorder.listed,
            loggedAssetIds: dao.loggedAssetIds,
            scanSkipsLogged: skips,
            onScanSkippedLogged: recorder.alreadyLogged),
        pipeline: () async => PhotoPipeline(
            dao: dao,
            analyzer: FakeAnalyzer()
              ..nextPhotoOutcome = const AnalysisOutcome(
                  analysis: {'is_food': true, 'food_items': []},
                  isFood: true,
                  wall: Duration.zero),
            hasher: (b) async {
              hashed.add(utf8.decode(b));
              return md5.convert(b).toString();
            }),
        showMealCard: (_, _, {payload}) async {},
        clock: () => now,
        recorder: recorder,
      );
      return (
        reads: library.reads,
        hashed: hashed,
        dao: dao,
        record: recorder.current!,
        watermark:
            readStoredInstant(p.getString(backgroundWatermarkPrefsKey)),
      );
    }

    test('breakfast, logged by the last run, is neither read nor hashed; '
        'lunch is logged, and the record says where the other photo went',
        () async {
      final r = await run(skips: true);
      expect(r.reads, ['lunch']);
      expect(r.hashed, ['lunch']);
      expect([for (final m in r.dao.meals) m.fileId], ['breakfast', 'lunch']);
      expect(r.watermark, lunchAt);
      final rec = r.record;
      expect(rec.stopReason, BackgroundStop.done);
      expect(
          (rec.enumerated, rec.offered, rec.analyzed, rec.saved, rec.released),
          (2, 1, 1, 1, 0));
      expect(rec.alreadyLogged, 1);
    });

    // 2026-11-27 as the phone would have shown it (review, 2026-11-28):
    // the run lists breakfast (logged by the last run) and lunch (new),
    // sends lunch, and its deadline comes before the server answers. The
    // record heard of breakfast only at the scan's end, which such a run
    // never reaches: "2 listed, 1 read", and no word of the other photo.
    test('a run cut off on the new photo has still said which photo it did '
        'not read, and why the new one was left', () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      final settings =
          await AppSettings.load(prefs: p, keyStore: MemoryKeyStore());
      await settings.setProvider(AiProvider.server);
      await settings.setServerBaseUrl('https://10.0.0.5');
      await settings.setServerApiKey('k');
      await settings.setWatcherEnabled(true);
      await p.setString(backgroundWatermarkPrefsKey,
          breakfastAt.toUtc().toIso8601String());
      final library = _Library()
        ..assets.add(_Asset('breakfast', breakfastAt))
        ..assets.add(_Asset('lunch', lunchAt));
      final breakfastHash = md5.convert(utf8.encode('breakfast')).toString();
      final dao = FakeDao()
        ..seed(Meal(
            id: 1,
            date: '2026-11-27',
            time: '08:30 AM',
            timestamp: breakfastAt.toIso8601String(),
            source: MealSource.appWatch,
            imageHash: breakfastHash,
            fileId: 'breakfast',
            analysis: const {'is_food': true, 'total_calories': 320}));
      dao.ledger[breakfastHash] = IngestionStatus.saved;
      final recorder =
          BackgroundRunRecorder(p, platform: 'ios', clock: () => now);
      await recorder.begin();
      var sent = false;
      final inFlight = RunInFlight(
          deadline: now.add(iosRunDeadline),
          clock: () => now,
          // The server never answers in time.
          client: MockClient((_) {
            sent = true;
            return Completer<http.Response>().future;
          }))
        ..recorder = recorder;
      final run = headlessBackfillWith(
        settings: settings,
        prefs: p,
        intake: LibraryPhotoIntake(
            lookbackDays: () => settings.lookbackDays,
            library: library,
            clock: () => now,
            onBackfillListed: recorder.listed,
            loggedAssetIds: dao.loggedAssetIds,
            scanSkipsLogged: true,
            onScanSkippedLogged: recorder.alreadyLogged),
        pipeline: () async => inFlight.pipeline = PhotoPipeline(
            dao: dao,
            analyzer: ServerAnalyzer(settings,
                client: inFlight.traffic, normalizer: (b) async => b),
            hasher: (b) async => md5.convert(b).toString()),
        showMealCard: (_, _, {payload}) async {},
        clock: () => now,
        photoOffered: inFlight.offered,
        recorder: recorder,
      );
      for (var i = 0; i < 500 && !sent; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(sent, isTrue, reason: 'lunch was never sent');
      expect(
          await finishWithinGrant(run,
              left: Duration.zero,
              recorder: recorder,
              abandon: inFlight.abandon),
          isTrue);
      final rec =
          decodeBackgroundRuns(p.getString(backgroundRunsPrefsKey)).single;
      expect(rec.stopReason, BackgroundStop.budget);
      expect(library.reads, ['lunch']);
      expect(
          (rec.enumerated, rec.offered, rec.analyzed, rec.saved, rec.released),
          (2, 1, 0, 0, 1));
      expect(rec.alreadyLogged, 1, reason: 'breakfast: said as it was skipped');
      expect(rec.left, {BackgroundLeft.deadline: 1});
    });

    // Android's run, and every run before this change: the same meals, the
    // same ledger and the same watermark, reached by reading both photos.
    test('a run that reads every photo ends in the same state', () async {
      final skipped = await run(skips: true);
      final read = await run(skips: false);
      expect(read.reads, ['breakfast', 'lunch']);
      expect(read.hashed, ['breakfast', 'lunch']);
      expect(read.watermark, skipped.watermark);
      expect([for (final m in read.dao.meals) m.fileId],
          [for (final m in skipped.dao.meals) m.fileId]);
      expect(read.dao.ledger, skipped.dao.ledger);
      expect(read.record.alreadyLogged, 0);
      expect((read.record.offered, read.record.analyzed, read.record.saved),
          (2, 2, 1));
    });
  });

  // Design G1b, 2026-10-23: photos other apps imported late, which no
  // createDate scan lists, go through the same pipeline after the scan.
  group('late imports', () {
    late SharedPreferences prefs;
    final noon = DateTime(2026, 10, 23, 12);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    AnalyzerService food() => FakeAnalyzer()
      ..nextPhotoOutcome = const AnalysisOutcome(
          analysis: {'is_food': true, 'food_items': []},
          isFood: true,
          wall: Duration.zero);

    test('the background run takes them after its scan, through its sink, '
        'announced like any meal — and they move no watermark', () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()..lateBatch = [photo(9)];
      final dao = FakeDao();
      final cards = <String>[];
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: dao, analyzer: food()),
        showMealCard: (_, body, {payload}) async => cards.add(body),
        clock: () => noon,
      );
      expect(intake.calls, ['scan', 'late']);
      expect(dao.meals.single.fileId, 'asset9');
      expect(cards, hasLength(1));
      expect(prefs.getString(backgroundWatermarkPrefsKey), isNull,
          reason: 'the scan covered nothing, and a late photo checkpoints '
              'nothing');
    });

    test('the watermark a run leaves is the same with or without them',
        () async {
      // The frontier sits two hours BEFORE the clock in every zone. A fixed
      // 10:00Z was in the clock's future wherever local noon comes earlier
      // than that (east of UTC+2: Moscow, India, China, Japan, Sydney), and
      // the run clamped its watermark to the clock instead of leaving t1.
      final t1 = noon.subtract(const Duration(hours: 2)).toUtc();
      Future<String?> runWith(List<IntakePhoto> late) async {
        final settings = await settingsWith(key: 'k');
        final p = await SharedPreferences.getInstance();
        final intake = EmittingIntake()
          ..batch = [photo(1)]
          ..safeFrontiers = [t1]
          ..frontier = t1
          ..lateBatch = late;
        final marks = <String?>[];
        await headlessBackfillWith(
          settings: settings,
          prefs: p,
          intake: intake,
          pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: food()),
          showMealCard: (_, _, {payload}) async =>
              marks.add(p.getString(backgroundWatermarkPrefsKey)),
          clock: () => noon,
        );
        if (late.isNotEmpty) {
          // Each card comes before its photo's checkpoint: the late photos
          // find the scan's mark, and leave it as they found it.
          expect(marks.skip(1).toSet(), {t1.toIso8601String()},
              reason: 'the late photos checkpointed nothing of their own');
        }
        return p.getString(backgroundWatermarkPrefsKey);
      }

      final without = await runWith(const []);
      final withLate = await runWith([photo(8), photo(9)]);
      expect(without, t1.toIso8601String());
      expect(withLate, without);
    });

    test('only with budget left: a scan that spent it leaves them for the '
        'next run, without counting them turned away', () async {
      final settings = await settingsWith(key: 'k');
      var now = noon;
      final intake = EmittingIntake()
        ..batch = [photo(1)]
        ..lateBatch = [photo(9)];
      final dao = FakeDao();
      final recorder = BackgroundRunRecorder(prefs, platform: 'ios',
          clock: () => now);
      await recorder.begin();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: dao, analyzer: food()),
        showMealCard: (_, _, {payload}) async {
          now = now.add(const Duration(seconds: 16));
        },
        clock: () => now,
        budget: const Duration(seconds: 15),
        recorder: recorder,
        launchRecorded: true,
      );
      expect(intake.calls, ['scan'], reason: 'the pass never started');
      expect(dao.meals.map((m) => m.fileId), ['asset1']);
      expect(recorder.current!.stopReason, BackgroundStop.done);
    });

    test('the late pass spends the same budget: past it, its photos wait '
        'unread', () async {
      final settings = await settingsWith(key: 'k');
      var now = noon;
      final intake = EmittingIntake()..lateBatch = [photo(8), photo(9)];
      final dao = FakeDao();
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: dao, analyzer: food()),
        showMealCard: (_, _, {payload}) async {
          now = now.add(const Duration(seconds: 16));
        },
        clock: () => now,
        budget: const Duration(seconds: 15),
      );
      expect(dao.meals.map((m) => m.fileId), ['asset8']);
      expect(intake.lateUnread, 1);
    });

    test('a scan that failed takes no late pass', () async {
      final settings = await settingsWith(key: 'k');
      final intake = EmittingIntake()
        ..throwAfterEmit = true
        ..lateBatch = [photo(9)];
      await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: intake,
        pipeline: () async => PhotoPipeline(dao: FakeDao(), analyzer: food()),
        showMealCard: (_, _, {payload}) async {},
        clock: () => noon,
      );
      expect(intake.calls, ['scan']);
    });

    test('with the real intake: a late photo the pipeline releases stays in '
        'the cursor\'s carry, and a later run logs it', () async {
      final settings = await settingsWith(key: 'k', lookback: 7);
      final p = await SharedPreferences.getInstance();
      // The background watermark is recent: the scan lists only the last
      // hour or so, and the glasses photo was taken yesterday evening.
      await p.setString(backgroundWatermarkPrefsKey,
          noon.subtract(const Duration(minutes: 10)).toUtc().toIso8601String());
      final root = Directory.systemTemp.createTempSync('glue_late_import');
      addTearDown(() => root.deleteSync(recursive: true));
      final library = _Library();
      final history = FakePhotoChangeSource();
      final dao = FakeDao();
      LateImportCursor cursor() => LateImportCursor(
          source: history,
          store: LocalNoBackupStore(
              root: () async => root, createMissingDirectory: true),
          clock: () => noon);
      LibraryPhotoIntake intake() => LibraryPhotoIntake(
          lookbackDays: () => settings.lookbackDays,
          library: library,
          clock: () => noon,
          lateImports: cursor(),
          loggedAssetIds: dao.loggedAssetIds);
      await intake().lateImportScan(); // an earlier run started the cursor
      library.assets.add(
          _Asset('glasses', DateTime(2026, 10, 22, 19, 5)));
      var reported = false;
      history.onInsertedImagesSince = (token, _, _, _) {
        final first = !reported;
        reported = true;
        return InsertedImages(PhotoChangeStatus.ok,
            token: first ? history.nextToken() : token,
            deviceTag: history.deviceTag,
            ids: [
              if (first)
                InsertedImage('glasses',
                    created: DateTime(2026, 10, 22, 19, 5)),
            ]);
      };
      Future<void> run(PhotoOutcome outcome) => headlessBackfillWith(
            settings: settings,
            prefs: p,
            intake: intake(),
            pipeline: () async => _ScriptedPipeline([outcome]),
            showMealCard: (_, _, {payload}) async {},
            clock: () => noon,
          );
      await run(const PhotoOutcome(PhotoOutcomeKind.failed, 'network',
          retryable: true));
      List<String> carry(LateImportCursorState? s) =>
          [for (final e in s!.carry) e.id];
      expect(carry(await cursor().read()), ['glasses']);
      await run(const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'));
      expect(carry(await cursor().read()), isEmpty);
      expect(library.reads, ['glasses', 'glasses']);
    });

    test('a new photo the scan defers is not offered again by the late pass: '
        'one try, and one deferral, per run', () async {
      final settings = await settingsWith(key: 'k', lookback: 7);
      final p = await SharedPreferences.getInstance();
      await p.setString(backgroundWatermarkPrefsKey,
          noon.subtract(const Duration(minutes: 10)).toUtc().toIso8601String());
      final root = Directory.systemTemp.createTempSync('glue_late_defer');
      addTearDown(() => root.deleteSync(recursive: true));
      final library = _Library();
      final history = FakePhotoChangeSource();
      LibraryPhotoIntake intake(DeferredAssets deferred) => LibraryPhotoIntake(
          lookbackDays: () => settings.lookbackDays,
          library: library,
          clock: () => noon,
          passOver: deferred.passOver,
          lateImports: LateImportCursor(
              source: history,
              store: LocalNoBackupStore(
                  root: () async => root, createMissingDirectory: true),
              clock: () => noon),
          loggedAssetIds: FakeDao().loggedAssetIds);
      await intake(await DeferredAssets.load(p)).lateImportScan();
      // A HEIC taken a minute ago: in the scan's window AND in the history.
      final taken = noon.subtract(const Duration(minutes: 1));
      library.assets.add(_Asset('heic', taken));
      history.onInsertedImagesSince = (token, _, _, _) =>
          InsertedImages(PhotoChangeStatus.ok,
              token: history.nextToken(),
              deviceTag: history.deviceTag,
              ids: [InsertedImage('heic', created: taken)]);
      const undecodable = PhotoOutcome(PhotoOutcomeKind.failed, 'bad photo',
          retryable: true, errorKind: AnalysisErrorKind.badPhoto);
      final deferred = await DeferredAssets.load(p);
      await headlessBackfillWith(
        settings: settings,
        prefs: p,
        intake: intake(deferred),
        pipeline: () async => _ScriptedPipeline([undecodable, undecodable]),
        showMealCard: (_, _, {payload}) async {},
        clock: () => noon,
        deferred: deferred,
      );
      expect(library.reads, ['heic'], reason: 'the scan tried it; the pass '
          'left it to the next run');
      expect(decodeDeferredAssets(p.getString(deferredAssetsPrefsKey))
          .map((e) => (e.id, e.count)), [('heic', 1)],
          reason: 'two deferrals in one run would pass it over after one');
    });

    test('the app\'s catch-up takes them after the window, and not once the '
        'user has left', () async {
      final t1 = noon.subtract(const Duration(hours: 2)).toUtc();
      final intake = EmittingIntake()
        ..batch = [photo(1)]
        ..safeFrontiers = [t1]
        ..lateBatch = [photo(9)];
      final delivered = <String>[];
      intake.attachSink((p, safe) async {
        delivered.add('${p.assetId}:${safe == null ? 'none' : 'frontier'}');
        return true;
      });
      await foregroundCatchUp(intake,
          clock: () => noon, loadPrefs: () async => prefs);
      expect(intake.calls, ['scan', 'late']);
      expect(delivered, ['asset1:frontier', 'asset9:none']);

      var open = true;
      final left = EmittingIntake()
        ..batch = [photo(1)]
        ..lateBatch = [photo(9)];
      left.attachSink((p, _) async {
        open = false; // the user leaves during the first photo
        return true;
      });
      await foregroundCatchUp(left,
          clock: () => noon,
          loadPrefs: () async => prefs,
          shouldContinue: () => open);
      expect(left.calls, ['scan'], reason: 'nothing more once they left');
    });

    test('a truncated window still gets its late pass, and still throws',
        () async {
      final intake = EmittingIntake()
        ..throwAfterEmit = true
        ..lateBatch = [photo(9)];
      final delivered = <String>[];
      intake.attachSink((p, _) async {
        delivered.add(p.assetId);
        return true;
      });
      await expectLater(
          foregroundCatchUp(intake,
              clock: () => noon, loadPrefs: () async => prefs),
          throwsStateError);
      expect(intake.calls, ['scan', 'late']);
      expect(delivered, ['asset9']);
    });
  });
}

class _Asset implements LibraryAsset {
  _Asset(this.id, this.createDateTime);
  @override
  final String id;
  @override
  final DateTime createDateTime;
  void Function()? onRead;
  @override
  Future<String> fileName() async => '$id.HEIC';
  @override
  Future<Uint8List?> originBytes() async {
    onRead?.call();
    return Uint8List.fromList(utf8.encode(id));
  }
}

/// A photo library for the real intake: what the scans list, and what the
/// late-import pass looks up by id.
class _Library implements PhotoLibrary {
  final List<_Asset> assets = [];
  final List<String> reads = [];

  @override
  Future<bool> hasFullAccess() async => true;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId,
          {int size = 160}) async =>
      null;
  @override
  Future<Uint8List?> originBytesByAssetId(String assetId) async => null;
  @override
  Future<List<LibraryAsset>> imagesCreatedAfter(DateTime cutoff,
          {int limit = 500}) async =>
      [
        for (final a in assets)
          if (!a.createDateTime.isBefore(cutoff)) _reading(a),
      ];
  @override
  Future<List<LibraryAsset>> recentImages(int limit) async => const [];
  @override
  Future<Map<String, LibraryAsset?>> imagesByIds(List<String> ids) async => {
        for (final id in ids)
          id: assets.where((a) => a.id == id).map(_reading).firstOrNull,
      };
  @override
  Future<void> startChangeNotify(void Function() onChange) async {}
  @override
  Future<void> stopChangeNotify() async {}

  _Asset _reading(_Asset a) => a..onRead = () => reads.add(a.id);
}

/// SharedPreferences whose reload fails, as an unreadable store would.
class _ThrowingPrefs extends Fake implements SharedPreferences {
  @override
  Future<void> reload() async => throw StateError('store unreadable');
}

/// Thursday's lunch, for the summaries armed on Friday the 13th: with no
/// meal in the days before, none is armed.
final _thursday = Meal(
  id: 1,
  date: '2026-11-12',
  time: '12:00 PM',
  timestamp: '2026-11-12T12:00:00',
  source: 'app_photo',
  imageHash: '',
  analysis: const {'is_food': true, 'total_calories': 500},
);
