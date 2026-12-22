// Photos that had to wait longer than the look-back window (2 days by
// default): the key was refused, the balance was empty, there was no
// network, or the app was not opened. The next catch-up that can work
// starts at the newest photo that was checked instead of at the window's
// start (services/photo/catch_up_reach.dart), and what it must not send
// unasked stays unsent.
//
// One phone over several days: the real settings, intake, pipeline,
// catch-up and background run over a fake library, ledger and AI service.
import 'dart:async' show unawaited;
import 'dart:io' show Directory;
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/services/photo/catch_up_reach.dart';
import 'package:calorie_tracker/services/photo/near_print.dart';
import 'package:calorie_tracker/services/photo/photo_hash_memory.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/scan_status.dart';
import 'package:calorie_tracker/services/photo/watcher.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/background_glue.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/services.dart' show SettingsStore;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo/watcher_test.dart' show FakePhotoLibrary;
import '../support/dated_asset.dart';
import '../support/photo_scan_rig.dart'
    show foodReply, notFoodReply, shownOf, unreachableReply;
import 'fakes.dart' show FakeAnalyzer, FakeDao;

/// Monday, December 14th, 2026 is day 14; every time below is local.
DateTime dec(int day, int hour, [int minute = 0]) =>
    DateTime(2026, 12, day, hour, minute);

const AnalysisOutcome refusedKey = AnalysisOutcome(
    error: 'The provider rejected the API key. Check Settings.',
    wall: Duration.zero);

const AnalysisOutcome emptyBalance = AnalysisOutcome(
    error: 'The provider reports your credits exhausted.',
    wall: Duration.zero);

/// The daily limit's answer; the analyzer arms the pause with it.
const AnalysisOutcome dailyLimit = AnalysisOutcome(
    error: 'Analysis paused (quota) — retrying later.',
    retryable: true,
    wall: Duration.zero);

class _Keys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// As the phone's library answers: the photos taken so far, newest first.
class _Library extends FakePhotoLibrary {
  _Library(this.clock);
  final DateTime Function() clock;

  /// The next listing fails.
  bool failsOnce = false;

  /// There are more photos than a listing shows, all newer than these.
  bool full = false;

  /// The photos the app may read without [fullAccess].
  Set<String> selected = {};

  /// The user allows every photo when the phone asks.
  bool allowedWhenAsked = false;

  @override
  Future<bool> requestPermission() async {
    if (allowedWhenAsked) fullAccess = true;
    return fullAccess || selected.isNotEmpty;
  }

  @override
  Future<List<LibraryAsset>> imagesCreatedAfter(DateTime cutoff,
      {int limit = 500}) async {
    queriedCutoffs.add(cutoff);
    if (failsOnce) {
      failsOnce = false;
      throw StateError('the library gave no answer');
    }
    if (full) return LibraryListing(const [], listed: limit);
    final now = clock();
    final there = [
      for (final a in assets)
        if (!a.createDateTime.isBefore(cutoff) &&
            !a.createDateTime.isAfter(now) &&
            (fullAccess || selected.contains(a.id)))
          a,
    ]..sort((a, b) => b.createDateTime.compareTo(a.createDateTime));
    return there.take(limit).toList();
  }
}

/// A photo whose original takes a while to read.
class _Photo extends DatedAsset {
  _Photo(super.id, super.name, super.createDateTime, super.bytes,
      this.whileRead);
  final Future<void> Function(String id) whileRead;

  @override
  Future<Uint8List?> originBytes() async {
    await whileRead(id);
    return super.originBytes();
  }
}

/// Two photos of [twins] look alike; no others do.
class _Looks implements NearLooks {
  _Looks(this.twins);
  final Set<String> twins;

  @override
  Future<List<bool?>> compare(String assetId, List<NearOther> others) async =>
      [
        for (final o in others)
          twins.contains(assetId) && twins.contains(o.assetId),
      ];
}

/// The AI service: [answer] by photo, and what it was sent, in order.
class _Ai extends FakeAnalyzer {
  _Ai(this.nameOf);
  final String Function(int number) nameOf;
  AnalysisOutcome Function(String id) answer = (id) => foodReply(id, 420);

  /// Passes with each photo sent (the background run's clock).
  void Function()? onSent;

  /// What happens while the photo is with the AI service.
  Future<void> Function(String id)? whileSending;
  final List<String> sent = [];
  int _open = 0;

  /// Two photos were with the AI at once.
  bool overlapped = false;

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    if (++_open > 1) overlapped = true;
    final id = nameOf(originalBytes.first);
    sent.add(id);
    await Future<void>.delayed(Duration.zero);
    await whileSending?.call(id);
    onSent?.call();
    _open--;
    return answer(id);
  }

  /// What was sent since the last call.
  List<String> takeSent() {
    final out = List.of(sent);
    sent.clear();
    return out;
  }
}

class _Phone {
  _Phone._(this.settings, this.prefs, this._files) {
    settings.scanWaitClock = () => now;
  }

  /// A phone whose user has set up the AI service, and has not touched
  /// Watch Camera Roll.
  static Future<_Phone> setUp({Map<String, Object> stored = const {}}) async {
    SharedPreferences.setMockInitialValues(stored);
    final prefs = await SharedPreferences.getInstance();
    final keys = _Keys()..data['gemini_api_key'] = 'a-key';
    final settings = await AppSettings.load(prefs: prefs, keyStore: keys);
    await settings.setAiConsent('gemini', granted: true);
    final files = Directory.systemTemp.createTempSync('catch_up_reach_test');
    addTearDown(() => files.deleteSync(recursive: true));
    return _Phone._(settings, prefs, files);
  }

  static Future<_Phone> withWatcherOn({int lookback = 2}) => setUp(stored: {
        'settings.watcher_enabled': true,
        'settings.lookback_days': lookback,
      });

  final AppSettings settings;
  final SharedPreferences prefs;
  final Directory _files;

  /// What the Settings screen writes to.
  SettingsStore get store => createSettingsStore(settings,
      scanStatus: status,
      recountOlderPhotos: () => recountForToday(intake, status, prefs),
      clock: () => now);
  late final FakeDao dao = FakeDao()..nearClock = () => now;
  late final _Library library = _Library(() => now);
  late final _Ai ai = _Ai((n) => _names[n - 1]);
  final List<String> _names = [];
  DateTime now = dec(14, 11);

  /// The session that is open: its intake, Today's row, and all it showed.
  late LibraryPhotoIntake intake;
  PhotoScanStatus status = PhotoScanStatus();
  List<String> row = [];

  /// Photos that show the same plate.
  final Set<String> twins = {};

  /// What happens while a photo's original is being read.
  Future<void> Function(String id)? whileReading;

  /// A photo taken at [at].
  void take(String id, DateTime at) {
    _names.add(id);
    library.assets.add(_Photo(
        id,
        'IMG_$id.HEIC',
        at,
        Uint8List.fromList([_names.length, 0, 0]),
        (id) async => await whileReading?.call(id)));
  }

  /// [count] photos from [first] on, ten minutes apart: their ids.
  List<String> takeMany(int count, DateTime first) {
    final ids = [
      for (var i = 0; i < count; i++) '${first.day}-${first.hour}h-$i',
    ];
    for (final (i, id) in ids.indexed) {
      take(id, first.add(Duration(minutes: 10 * i)));
    }
    return ids;
  }

  /// As long as an md5, which is what the phone remembers of a photo.
  static String _hash(int number) => '$number'.padLeft(32, '0');
  String hashOf(String id) => _hash(_names.indexOf(id) + 1);

  Future<IngestionStatus?> _verdict(String hash) async =>
      (await dao.photoStatus(hash))?.status;

  /// The intake of a new session, or of the background run [run], whose
  /// look-ups know nothing before its pipeline is there.
  LibraryPhotoIntake _intake(
          {PhotoScanStatus? status,
          RunInFlight? run,
          bool scanSkipsLogged = false}) =>
      LibraryPhotoIntake(
          lookbackDays: () => settings.lookbackDays,
          library: library,
          clock: () => now,
          // Android's background run cannot tell (photo_library.dart
          // fullPhotoLibraryAccess).
          fullAccess: () async =>
              run == null || scanSkipsLogged ? library.fullAccess : null,
          loggedAssetIds: run?.loggedAssetIds ?? dao.loggedAssetIds,
          scanSkipsLogged: scanSkipsLogged,
          photoHashes: PhotoHashMemory(
              store: LocalNoBackupStore(
                  root: () async => _files, createMissingDirectory: true),
              clock: () => now),
          ledgerStatus: run?.ledgerStatus ?? _verdict,
          // However slow the machine is.
          loggedTimeout: const Duration(minutes: 1),
          scanStatus: status,
          checkedThrough: status == null
              ? null
              : () => cachedBackgroundWatermark(prefs, clock: () => now));

  PhotoPipeline _pipeline({PhotoTurnReports? reports}) => PhotoPipeline(
      dao: dao,
      analyzer: ai,
      hasher: (bytes) async => _hash(bytes.first),
      thumbnailer: (_) async => null,
      latch: autoScanLatchFor(settings),
      sendGate: aiSendGateFor(settings),
      nearCopies: NearCopyGuard(
          store: dao,
          looks: _Looks(twins),
          enabled: () => settings.skipNearCopies),
      scanReports: reports,
      clock: () => now);

  /// The app started at [at]: a new session, and its catch-up under the
  /// launch's conditions (ui/di.dart). The user leaves it again once
  /// [leaveAfter] photos were sent.
  Future<void> open(DateTime at, {int? leaveAfter}) async {
    now = at;
    await settings.startScanVisit();
    status = PhotoScanStatus(
        ledgerStatus: _verdict, resting: () => settings.autoScanRestKind);
    final shown = row = [];
    final session = status;
    session.addListener(() => shown.add(shownOf(session)));
    intake = _intake(status: status);
    _pipeline(reports: scanStatusReports(status)).bind(intake);
    if (!settings.watcherEnabled) return;
    await intake.start();
    if (!settings.canAutoAnalyze) return;
    await foregroundCatchUp(intake,
        clock: () => now,
        loadPrefs: () async => prefs,
        shouldContinue: () =>
            settings.canAutoAnalyze &&
            (leaveAfter == null || ai.sent.length < leaveAfter));
  }

  /// The user logs the photo [id] from Photo Coverage, and the app hears
  /// that a meal was saved (ui/di.dart).
  Future<void> logFromCoverage(String id) async {
    final photo = library.assets.singleWhere((a) => a.id == id);
    await _pipeline().process(IntakePhoto(photo.bytes!, id, photo.name,
        capturedAt: photo.createDateTime, deliberate: true));
    await recountForToday(intake, status, prefs);
  }

  /// A background run at [at]: Android's, or the [iPhone]'s with its few
  /// seconds. Each answer of the AI service takes [perPhoto].
  Future<void> runInBackground(DateTime at,
      {bool iPhone = false, Duration perPhoto = Duration.zero}) async {
    now = at;
    ai.onSent = () => now = now.add(perPhoto);
    final run = RunInFlight(clock: () => now);
    await headlessBackfillWith(
        settings: settings,
        prefs: prefs,
        intake: _intake(run: run, scanSkipsLogged: iPhone),
        pipeline: () async => run.pipeline = _pipeline(),
        showMealCard: (_, _, {payload}) async {},
        clock: () => now,
        budget: iPhone ? iosBackgroundBudget : androidBackgroundBudget,
        recentFirstWindow: iPhone ? iosRecentFirstWindow : null,
        stopWithoutConsent: iPhone);
    ai.onSent = null;
  }

  /// The user picks another AI service in Settings, allows it and enters
  /// its key (ui/screens/settings/api_key_page.dart).
  Future<void> changeService() async {
    await store.setAiConsent('openai', granted: true);
    await store.update(provider: 'openai');
    await store.update(apiKey: 'another-key');
  }

  /// The day each meal was logged on, by the photo it came from.
  Map<String, String> get mealDays =>
      {for (final m in dao.meals) m.fileId: m.date};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// The meals of a user who photographs every one of them, from Monday
  /// (day 14) to Wednesday's breakfast.
  void mondayToWednesday(_Phone phone) {
    phone
      ..take('mon-breakfast', dec(14, 8))
      ..take('mon-lunch', dec(14, 12, 30))
      ..take('mon-dinner', dec(14, 19))
      ..take('tue-lunch', dec(15, 12, 30))
      ..take('tue-dinner', dec(15, 19))
      ..take('wed-breakfast', dec(16, 8));
  }

  group('a break longer than the look-back window', () {
    for (final (name, refusal) in [
      ('a refused key', refusedKey),
      ('an empty balance', emptyBalance),
    ]) {
      test('$name from Monday noon to Wednesday: Monday\'s lunch and dinner '
          'are logged too, on Monday', () async {
        final phone = await _Phone.withWatcherOn();
        mondayToWednesday(phone);
        await phone.open(dec(14, 11));
        expect(phone.ai.takeSent(), ['mon-breakfast']);

        phone.ai.answer = (_) => refusal;
        await phone.open(dec(14, 13));
        expect(phone.ai.takeSent(), ['mon-lunch'], reason: 'refused');
        expect(phone.settings.canAutoAnalyze, isFalse);
        await phone.open(dec(15, 20));
        expect(phone.ai.takeSent(), isEmpty, reason: 'paused');

        phone.ai.answer = (id) => foodReply(id, 420);
        await phone.settings.setGeminiApiKey('a-new-key');
        await phone.open(dec(16, 12));
        expect(phone.ai.takeSent(), [
          'wed-breakfast', // the newest day first, as at every opening
          'mon-lunch',
          'mon-dinner',
          'tue-lunch',
          'tue-dinner',
        ]);
        expect(phone.mealDays, {
          'mon-breakfast': '2026-12-14',
          'mon-lunch': '2026-12-14',
          'mon-dinner': '2026-12-14',
          'tue-lunch': '2026-12-15',
          'tue-dinner': '2026-12-15',
          'wed-breakfast': '2026-12-16',
        });
        expect(phone.row, contains('checking 1/5'),
            reason: 'Today says how many it checks');
        expect(phone.ai.overlapped, isFalse, reason: 'one photo at a time');

        await phone.open(dec(16, 18));
        expect(phone.ai.takeSent(), isEmpty, reason: 'each photo once');
      });
    }

    test('the app not opened from Monday to Wednesday: the same', () async {
      final phone = await _Phone.withWatcherOn();
      mondayToWednesday(phone);
      await phone.open(dec(14, 11));
      phone.ai.takeSent();
      await phone.open(dec(16, 12));
      expect(phone.ai.takeSent(), containsAll(['mon-lunch', 'mon-dinner']));
      expect(phone.dao.meals, hasLength(6));
    });

    test('no network from Monday to Friday, the app opened every day: every '
        'photo is logged once there is one', () async {
      final phone = await _Phone.withWatcherOn();
      phone.take('mon-breakfast', dec(14, 8));
      await phone.open(dec(14, 11));
      phone.ai.takeSent();
      phone.ai.answer = (_) => unreachableReply;
      for (var day = 14; day <= 18; day++) {
        phone.take('lunch-$day', dec(day, 12, 30));
        await phone.open(dec(day, 20));
      }
      expect(phone.dao.meals, hasLength(1));
      phone.ai
        ..takeSent()
        ..answer = (id) => foodReply(id, 420);
      await phone.open(dec(19, 9));
      expect(phone.ai.takeSent(),
          ['lunch-18', 'lunch-14', 'lunch-15', 'lunch-16', 'lunch-17']);
    });

    test('the library gives no answer to the count: the photos are logged '
        'all the same', () async {
      final phone = await _Phone.withWatcherOn();
      mondayToWednesday(phone);
      await phone.open(dec(14, 11));
      phone.ai.takeSent();
      phone.library.failsOnce = true;
      await phone.open(dec(16, 12));
      expect(phone.ai.takeSent(), containsAll(['mon-lunch', 'mon-dinner']));
    });

    test('a clock that was ahead once does not end it for good', () async {
      final phone = await _Phone.withWatcherOn();
      await phone.prefs.setString(
          catchUpFromPrefsKey, dec(400, 0).toUtc().toIso8601String());
      mondayToWednesday(phone);
      await phone.open(dec(14, 11));
      phone.ai.takeSent();
      await phone.open(dec(16, 12));
      expect(phone.ai.takeSent(), containsAll(['mon-lunch', 'mon-dinner']));
    });
  });

  group('how far, and how many', () {
    test('30 days at most, today included', () async {
      final phone = await _Phone.withWatcherOn();
      phone
        ..take('checked', dec(14, 8))
        ..take('day-14', dec(14, 12, 30))
        ..take('end-of-day-15', dec(15, 23, 50))
        ..take('start-of-day-16', dec(16, 0, 10))
        ..take('day-45', dec(45, 8)); // January 14th
      await phone.open(dec(14, 11));
      phone.ai.takeSent();
      await phone.open(dec(45, 12));
      expect(phone.ai.takeSent(), ['day-45', 'start-of-day-16']);
      expect(phone.status.unchecked, isNull);
    });

    test('20 photos wait, those of the window included: all are sent',
        () async {
      final phone = await _Phone.withWatcherOn();
      phone.take('checked', dec(14, 8));
      await phone.open(dec(14, 11));
      phone.ai.takeSent();
      phone.takeMany(18, dec(14, 12));
      phone
        ..take('wed-lunch', dec(16, 12))
        ..take('thu-breakfast', dec(17, 8));
      await phone.open(dec(17, 12));
      expect(phone.ai.takeSent(), hasLength(20));
      expect(phone.status.unchecked, isNull);
    });

    test('more than 20: only the window\'s are sent, and Today says how many '
        'older ones may not be checked, until the user has looked', () async {
      final phone = await _Phone.withWatcherOn();
      phone.take('checked', dec(14, 8));
      await phone.open(dec(14, 11));
      phone.ai.takeSent();
      phone.takeMany(19, dec(14, 12));
      phone
        ..take('wed-lunch', dec(16, 12))
        ..take('thu-breakfast', dec(17, 8));
      final waiting = (count: 19, from: dec(14, 8), before: dec(16, 0));
      await phone.open(dec(17, 12));
      expect(phone.ai.takeSent(), ['thu-breakfast', 'wed-lunch']);
      expect(phone.status.unchecked, waiting);

      await phone.open(dec(18, 12));
      expect(phone.ai.takeSent(), isEmpty, reason: 'not on another day either');
      expect(phone.status.unchecked, waiting, reason: 'not seen yet');

      await forgetUncheckedPhotos(phone.prefs);
      await phone.open(dec(18, 18));
      expect(phone.ai.takeSent(), isEmpty);
      expect(phone.status.unchecked, isNull);
    });

    test('a second long break before the user has looked: one line for both',
        () async {
      final phone = await _Phone.withWatcherOn();
      phone.take('checked', dec(1, 8));
      await phone.open(dec(1, 11));
      phone.takeMany(21, dec(1, 12));
      await phone.open(dec(5, 12));
      expect(phone.status.unchecked,
          (count: 21, from: dec(1, 8), before: dec(4, 0)));
      phone.takeMany(22, dec(6, 12));
      phone.ai.takeSent();
      await phone.open(dec(10, 12));
      expect(phone.ai.takeSent(), isEmpty);
      expect(phone.status.unchecked,
          (count: 43, from: dec(1, 8), before: dec(9, 0)));
      // By then no scan and no Photo Coverage looks that far back.
      await phone.open(dec(39, 12));
      expect(phone.status.unchecked, isNull);
    });

    test('photos checked since do not count: the one that failed is tried '
        'again by itself', () async {
      final phone = await _Phone.withWatcherOn();
      phone
        ..take('checked', dec(14, 8))
        ..take('mon-lunch', dec(14, 12, 30))
        ..takeMany(30, dec(15, 9));
      await phone.open(dec(14, 11));
      phone.ai
        ..takeSent()
        ..answer =
            (id) => id == 'mon-lunch' ? unreachableReply : notFoodReply;
      await phone.open(dec(15, 20));
      expect(phone.ai.takeSent(), hasLength(31));
      await phone.open(dec(16, 12));
      expect(phone.ai.takeSent(), ['mon-lunch']);
      expect(phone.status.unchecked, isNull);
    });

    test('a photo that fails each time while others are answered is tried '
        'for as many days as a new one, then Today says so', () async {
      final phone = await _Phone.withWatcherOn();
      mondayToWednesday(phone);
      phone
        ..take('thu-breakfast', dec(17, 8))
        ..take('fri-breakfast', dec(18, 8));
      await phone.open(dec(14, 11));
      phone.ai
        ..takeSent()
        ..answer = (id) =>
            id == 'mon-lunch' ? unreachableReply : foodReply(id, 420);
      await phone.open(dec(16, 12));
      expect(phone.ai.takeSent(), hasLength(5));
      await phone.open(dec(17, 12));
      expect(phone.ai.takeSent(), ['thu-breakfast', 'mon-lunch']);
      await phone.open(dec(18, 12));
      expect(phone.ai.takeSent(), ['fri-breakfast']);
      expect(phone.status.unchecked,
          (count: 1, from: dec(14, 8), before: dec(17, 0)));
    });
  });

  group('what Today says of older photos stays true', () {
    /// Monday's breakfast is checked; 12 photos of Monday and 9 of Tuesday
    /// wait. Opened on Thursday, when the window starts on Wednesday.
    Future<(_Phone, List<String>)> twentyOneWait() async {
      final phone = await _Phone.withWatcherOn();
      phone.take('checked', dec(14, 8));
      await phone.open(dec(14, 11));
      final waiting = [
        ...phone.takeMany(12, dec(14, 12)),
        ...phone.takeMany(9, dec(15, 12)),
      ];
      phone.ai.takeSent();
      await phone.open(dec(17, 12));
      expect(phone.ai.takeSent(), isEmpty);
      expect(phone.status.unchecked,
          (count: 21, from: dec(14, 8), before: dec(16, 0)));
      return (phone, waiting);
    }

    test('a longer look-back window checks them: nothing is left to say',
        () async {
      final (phone, waiting) = await twentyOneWait();
      await phone.store.update(lookbackDays: 7);
      expect(phone.status.unchecked, isNull, reason: 'at once');
      await phone.open(dec(17, 18));
      expect(phone.ai.takeSent(), [...waiting.skip(12), ...waiting.take(12)]);
      expect(phone.status.unchecked, isNull);
    });

    test('a longer window that reaches some of them: the others are left',
        () async {
      final (phone, waiting) = await twentyOneWait();
      await phone.store.update(lookbackDays: 3);
      final left = (count: 12, from: dec(14, 8), before: dec(15, 0));
      expect(phone.status.unchecked, left, reason: 'at once');
      await phone.open(dec(17, 18));
      expect(phone.ai.takeSent(), waiting.skip(12));
      expect(phone.status.unchecked, left);
    });

    test('logged from Photo Coverage, they are counted off at once',
        () async {
      final (phone, waiting) = await twentyOneWait();
      await phone.logFromCoverage(waiting.first);
      expect(phone.status.unchecked,
          (count: 20, from: dec(14, 8), before: dec(16, 0)));
      for (final id in waiting.skip(1)) {
        await phone.logFromCoverage(id);
      }
      expect(phone.status.unchecked, isNull);
      await phone.open(dec(17, 18));
      expect(phone.status.unchecked, isNull);
    });

    test('photos deleted since do not count at the next opening', () async {
      final (phone, waiting) = await twentyOneWait();
      phone.library.assets.removeWhere((a) => waiting.take(5).contains(a.id));
      await phone.open(dec(17, 18));
      expect(phone.status.unchecked,
          (count: 16, from: dec(14, 8), before: dec(16, 0)));
    });

    test('a shorter window: the line goes with the setting', () async {
      final (phone, _) = await twentyOneWait();
      await phone.store.update(lookbackDays: 1);
      expect(phone.status.unchecked, isNull);
    });

    test('a library that does not answer, or shows only newer photos, '
        'changes nothing', () async {
      final (phone, _) = await twentyOneWait();
      phone.library.failsOnce = true;
      await phone.open(dec(17, 18));
      expect(phone.status.unchecked,
          (count: 21, from: dec(14, 8), before: dec(16, 0)));

      phone.library.full = true;
      await recountForToday(phone.intake, phone.status, phone.prefs);
      expect(phone.status.unchecked,
          (count: 21, from: dec(14, 8), before: dec(16, 0)));
    });
  });

  group('never sent by itself', () {
    test('photos from a time when Watch Camera Roll was off', () async {
      final phone = await _Phone.withWatcherOn();
      phone.take('mon-breakfast', dec(14, 8));
      await phone.open(dec(14, 11));
      phone.ai.takeSent();
      for (var day = 14; day <= 21; day++) {
        phone.take('lunch-$day', dec(day, 12, 30));
      }
      await phone.store.update(watcherEnabled: false);
      await phone.open(dec(16, 20));
      expect(phone.ai.takeSent(), isEmpty);

      // On again on Friday, when the photos of the last 2 days are what
      // the question names, and the key is refused until Monday.
      phone
        ..now = dec(18, 9)
        ..ai.answer = (_) => refusedKey;
      await phone.store.update(watcherEnabled: true);
      await phone.open(dec(18, 13));
      phone.ai
        ..takeSent()
        ..answer = (id) => foodReply(id, 420);
      await phone.settings.setGeminiApiKey('a-new-key');
      await phone.open(dec(21, 20));
      expect(phone.ai.takeSent(),
          ['lunch-21', 'lunch-17', 'lunch-18', 'lunch-19', 'lunch-20']);
      expect(phone.status.unchecked, isNull,
          reason: 'nor does Today speak of them');
    });

    for (final (name, stop, agree) in <(
      String,
      Future<void> Function(_Phone),
      Future<void> Function(_Phone),
    )>[
      (
        'an AI service the user agrees to only now',
        (phone) async => phone.ai.answer = (_) => refusedKey,
        (phone) async {
          await phone.settings.setProvider(AiProvider.openai);
          await phone.settings.setOpenaiApiKey('another-key');
          await phone.store.setAiConsent('openai', granted: true);
        },
      ),
      (
        'the same one, when sharing was stopped in between',
        (phone) => phone.store.setAiConsent('gemini', granted: false),
        (phone) => phone.store.setAiConsent('gemini', granted: true),
      ),
    ]) {
      test('photos from before the window go to no service without a word: '
          '$name', () async {
        final phone = await _Phone.withWatcherOn();
        mondayToWednesday(phone);
        await phone.open(dec(14, 11));
        phone.now = dec(14, 12);
        await stop(phone);
        await phone.open(dec(14, 13));
        await phone.open(dec(15, 20));
        phone
          ..now = dec(16, 11)
          ..ai.takeSent()
          ..ai.answer = (id) => foodReply(id, 420);
        await agree(phone);
        await phone.open(dec(16, 12));
        expect(
            phone.ai.takeSent(), ['wed-breakfast', 'tue-lunch', 'tue-dinner'],
            reason: 'the 2 days the question names');
        expect(phone.status.unchecked,
            (count: 2, from: dec(14, 8), before: dec(15, 0)));
      });
    }

    for (final (name, left, during) in <(
      String,
      List<String>,
      void Function(_Phone, String, Future<void> Function()),
    )>[
      (
        'while one is with the old service, which answers',
        ['mon-lunch', 'mon-dinner'],
        (phone, id, change) => phone.ai.whileSending = (sending) async {
              if (sending == id) await change();
            },
      ),
      (
        'while one is being read',
        ['mon-lunch', 'mon-snack', 'mon-dinner'],
        (phone, id, change) => phone.whileReading = (reading) async {
              if (reading == id) await change();
            },
      ),
    ]) {
      test('nor when the user agrees to another service during the scan, '
          '$name: the scan goes on with the window\'s photos', () async {
        final phone = await _Phone.withWatcherOn();
        phone
          ..take('mon-breakfast', dec(14, 8))
          ..take('mon-lunch', dec(14, 12, 30))
          ..take('mon-snack', dec(14, 16))
          ..take('mon-dinner', dec(14, 19))
          ..take('tue-lunch', dec(15, 12, 30))
          ..take('wed-breakfast', dec(16, 8));
        await phone.open(dec(14, 11));
        final before = <String>[];
        phone.ai
          ..takeSent()
          ..answer = (id) =>
              id == 'mon-lunch' ? unreachableReply : foodReply(id, 420);
        during(phone, 'mon-snack', () async {
          before.addAll(phone.ai.takeSent());
          await phone.changeService();
        });
        await phone.open(dec(16, 12));
        expect(before, containsAllInOrder(['wed-breakfast', 'mon-lunch']));
        expect(phone.ai.takeSent(), ['tue-lunch'],
            reason: 'the new service gets the window\'s photos only');
        expect([
          for (final id in ['mon-lunch', 'mon-snack', 'mon-dinner'])
            if (phone.dao.ledger[phone.hashOf(id)] == null) id,
        ], left);
        expect(phone.status.unchecked,
            (count: left.length, from: dec(14, 8), before: dec(15, 0)),
            reason: 'Today says so when the scan is over');

        await phone.open(dec(16, 18));
        expect(phone.ai.takeSent(), isEmpty);
      });
    }

    for (final days in [2, 7]) {
      test('nor the photos of the days the user takes off the look-back '
          'window ($days) during the scan', () async {
        final phone = await _Phone.withWatcherOn(lookback: days);
        phone
          ..take('mon-breakfast', dec(14, 8))
          ..take('mon-lunch', dec(14, 12, 30))
          ..take('mon-dinner', dec(14, 19))
          ..take('tue-lunch', dec(15, 12, 30))
          ..take('wed-breakfast', dec(16, 8));
        await phone.open(dec(14, 11));
        phone.ai
          ..takeSent()
          ..whileSending = (id) async {
            if (id == 'mon-lunch') await phone.store.update(lookbackDays: 1);
          };
        await phone.open(dec(16, 12));
        expect(phone.ai.takeSent(), ['wed-breakfast', 'mon-lunch']);
        expect(phone.status.unchecked, isNull);
        await phone.open(dec(16, 18));
        expect(phone.ai.takeSent(), isEmpty);
      });
    }

    for (final (selected, iPhone) in [
      (<String>{}, false),
      ({'lunch-2'}, false),
      (<String>{}, true),
    ]) {
      test(
          'photos the app was not allowed to see '
          '(${selected.isEmpty ? 'no access' : 'selected photos only'}, '
          '${iPhone ? "seen by the iPhone's background run" : 'Android'})',
          () async {
        final phone = await _Phone.withWatcherOn();
        phone.take('checked', dec(1, 8));
        for (var day = 2; day <= 12; day++) {
          phone.take('lunch-$day', dec(day, 12, 30));
        }
        await phone.open(dec(1, 11));
        phone.ai.takeSent();
        phone.library
          ..fullAccess = false
          ..selected = selected;
        if (!iPhone) await phone.open(dec(2, 20));
        for (final day in [2, 5, 8]) {
          await phone.runInBackground(dec(day, 21), iPhone: iPhone);
        }
        expect(phone.ai.takeSent(), selected);

        phone.library.fullAccess = true;
        await phone.runInBackground(dec(12, 19), iPhone: iPhone);
        await phone.open(dec(12, 20));
        expect(phone.ai.takeSent(), unorderedEquals(['lunch-11', 'lunch-12']),
            reason: 'as when Watch Camera Roll is switched on again');
        expect(phone.status.unchecked, isNull);
      });
    }

    test('nor those of the days before the user allows them again, when the '
        'app is opened and the phone asks', () async {
      final phone = await _Phone.withWatcherOn();
      phone.take('checked', dec(1, 8));
      for (var day = 2; day <= 12; day++) {
        phone.take('lunch-$day', dec(day, 12, 30));
      }
      await phone.open(dec(1, 11));
      phone.ai.takeSent();
      phone.library.fullAccess = false;
      for (final day in [2, 5, 8]) {
        await phone.runInBackground(dec(day, 21)); // Android's cannot tell
      }
      phone.library.allowedWhenAsked = true;
      await phone.open(dec(12, 20));
      expect(phone.ai.takeSent(), ['lunch-12', 'lunch-11']);
      expect(phone.status.unchecked, isNull);
    });

    test('nor when the library could not say how many wait', () async {
      final phone = await _Phone.withWatcherOn();
      mondayToWednesday(phone);
      await phone.open(dec(14, 11));
      phone.ai.takeSent();
      phone.now = dec(16, 11);
      await phone.store.setAiConsent('gemini', granted: false);
      await phone.store.setAiConsent('gemini', granted: true);
      phone.library.failsOnce = true;
      await phone.open(dec(16, 12));
      expect(
          phone.ai.takeSent(), ['wed-breakfast', 'tue-lunch', 'tue-dinner']);
    });

    test('photos from before a look-back window the user made shorter',
        () async {
      final phone = await _Phone.withWatcherOn(lookback: 7);
      phone.take('checked', dec(10, 8));
      await phone.open(dec(10, 11));
      phone.ai.takeSent();
      for (var day = 11; day <= 21; day++) {
        phone.take('lunch-$day', dec(day, 12, 30));
      }
      phone.now = dec(20, 19);
      await phone.store.update(lookbackDays: 3);
      await phone.open(dec(20, 20));
      expect(phone.ai.takeSent(), ['lunch-20', 'lunch-18', 'lunch-19']);
      await phone.open(dec(21, 20));
      expect(phone.ai.takeSent(), ['lunch-21']);
      expect(phone.status.unchecked, isNull);
    });
  });

  test('a longer look-back window sends the photos of all its days', () async {
    final phone = await _Phone.withWatcherOn();
    for (var day = 12; day <= 18; day++) {
      phone.take('lunch-$day', dec(day, 12, 30));
    }
    await phone.open(dec(18, 20));
    expect(phone.ai.takeSent(), ['lunch-18', 'lunch-17']);
    await phone.store.update(lookbackDays: 5);
    await phone.open(dec(18, 21));
    expect(phone.ai.takeSent(), ['lunch-14', 'lunch-15', 'lunch-16']);
  });

  test('photos allowed on the first day, the key entered on the fifth: those '
      'taken since are logged', () async {
    final phone = await _Phone.setUp();
    phone.library
      ..fullAccess = false
      ..allowedWhenAsked = true;
    await phone.settings.setGeminiApiKey('');
    phone.now = dec(14, 11);
    await phone.store.update(watcherEnabled: true);
    for (var day = 12; day <= 18; day++) {
      phone.take('lunch-$day', dec(day, 12, 30));
    }
    await phone.open(dec(14, 11));
    expect(phone.library.fullAccess, isTrue, reason: 'asked, and allowed');
    await phone.settings.setGeminiApiKey('a-key');
    await phone.open(dec(18, 20));
    expect(phone.ai.takeSent(), [
      'lunch-18',
      for (var day = 13; day <= 17; day++) 'lunch-$day',
    ]);
  });

  group('the first scan of a phone keeps to the window', () {
    test('Watch Camera Roll switched on for the first time', () async {
      final phone = await _Phone.setUp();
      mondayToWednesday(phone);
      phone.now = dec(16, 11);
      await phone.store.update(watcherEnabled: true);
      await phone.open(dec(16, 12));
      expect(
          phone.ai.takeSent(), ['wed-breakfast', 'tue-lunch', 'tue-dinner']);
      expect(phone.status.unchecked, isNull);
    });

    test('a mark left by a version that did not say when it was switched on',
        () async {
      final phone = await _Phone.withWatcherOn();
      await phone.prefs.setString(backgroundWatermarkPrefsKey,
          dec(14, 8).toUtc().toIso8601String());
      mondayToWednesday(phone);
      await phone.open(dec(16, 12));
      expect(
          phone.ai.takeSent(), ['wed-breakfast', 'tue-lunch', 'tue-dinner']);
      expect(phone.status.unchecked, isNull);
    });
  });

  test('the daily limit ends it halfway; the next day goes on from there, one '
      'photo at a time', () async {
    final phone = await _Phone.withWatcherOn();
    mondayToWednesday(phone);
    phone.take('thu-breakfast', dec(17, 8));
    await phone.open(dec(14, 11));
    phone.ai
      ..takeSent()
      ..answer = (id) {
        if (id != 'mon-dinner') return foodReply(id, 420);
        unawaited(phone.settings.setQuotaPauseUntil(
            DateTime.now().add(const Duration(hours: 5))));
        return dailyLimit;
      };
    await phone.open(dec(16, 12));
    expect(phone.ai.takeSent(), ['wed-breakfast', 'mon-lunch', 'mon-dinner'],
        reason: 'nothing more is sent past the limit');

    await phone.settings.setQuotaPauseUntil(null);
    phone.ai.answer = (id) => foodReply(id, 420);
    await phone.open(dec(17, 12));
    expect(phone.ai.takeSent(),
        ['thu-breakfast', 'mon-dinner', 'tue-lunch', 'tue-dinner']);
    expect(phone.dao.meals, hasLength(7));
    expect(phone.ai.overlapped, isFalse);
  });

  test('nothing twice: a deleted meal stays deleted, a photo already checked '
      'is not sent again, and of two shots of one plate one is', () async {
    final phone = await _Phone.withWatcherOn();
    phone
      ..take('mon-breakfast', dec(14, 8))
      ..take('mon-lunch', dec(14, 12, 30))
      ..take('tue-lunch', dec(15, 12, 30))
      ..take('tue-cat', dec(15, 13))
      ..take('wed-lunch', dec(16, 12, 30))
      ..take('wed-lunch-again', dec(16, 12, 31))
      ..twins.addAll(['wed-lunch', 'wed-lunch-again']);
    await phone.open(dec(14, 11));
    // Monday's lunch cannot be checked yet: the mark stays before it.
    phone.ai.answer = (id) => switch (id) {
          'mon-lunch' => unreachableReply,
          'tue-cat' => notFoodReply,
          _ => foodReply(id, 420),
        };
    await phone.open(dec(15, 14));
    expect(phone.ai.takeSent(),
        ['mon-breakfast', 'tue-lunch', 'tue-cat', 'mon-lunch']);
    final lunch =
        phone.dao.meals.singleWhere((m) => m.fileId == 'tue-lunch');
    await phone.dao.deleteMeal(lunch.id);
    phone.dao.ledger[phone.hashOf('tue-lunch')] = IngestionStatus.deleted;

    phone.ai.answer = (id) => foodReply(id, 420);
    await phone.open(dec(18, 12));
    expect(phone.ai.takeSent(), ['wed-lunch', 'mon-lunch']);
    expect(phone.mealDays, {
      'mon-breakfast': '2026-12-14',
      'mon-lunch': '2026-12-14',
      'wed-lunch': '2026-12-16',
    });
  });

  group('a background run', () {
    /// Monday's breakfast is checked; from noon on the key is refused.
    Future<_Phone> pausedFromMondayNoon() async {
      final phone = await _Phone.withWatcherOn();
      mondayToWednesday(phone);
      await phone.open(dec(14, 11));
      phone.ai.answer = (_) => refusedKey;
      await phone.open(dec(14, 13));
      phone.ai
        ..takeSent()
        ..answer = (id) => foodReply(id, 420);
      await phone.settings.setGeminiApiKey('a-new-key');
      return phone;
    }

    test('Android: from the mark on, oldest first, and the next run goes on '
        'where the time ran out', () async {
      final phone = await pausedFromMondayNoon();
      const slow = Duration(minutes: 3); // of the run's 7
      await phone.runInBackground(dec(16, 12), perPhoto: slow);
      expect(phone.ai.takeSent(), ['mon-lunch', 'mon-dinner', 'tue-lunch']);
      await phone.runInBackground(dec(16, 12, 30), perPhoto: slow);
      expect(phone.ai.takeSent(), ['tue-dinner', 'wed-breakfast']);
      await phone.runInBackground(dec(16, 13), perPhoto: slow);
      expect(phone.ai.takeSent(), isEmpty);
      expect(phone.dao.meals, hasLength(6));
    });

    test('iPhone: the photo just taken first, then what waits, never more '
        'than its 15 seconds take', () async {
      final phone = await pausedFromMondayNoon();
      phone.take('wed-lunch', dec(16, 11, 55));
      const answer = Duration(seconds: 10);
      final sent = <List<String>>[];
      for (var minute = 0; minute < 60; minute += 15) {
        await phone.runInBackground(dec(16, 12, minute),
            iPhone: true, perPhoto: answer);
        sent.add(phone.ai.takeSent());
      }
      expect(sent, [
        ['wed-breakfast', 'wed-lunch'],
        ['tue-lunch', 'tue-dinner'],
        ['mon-lunch', 'mon-dinner'],
        <String>[],
      ], reason: 'the days of the look-back window before the older ones');
      expect(phone.dao.meals, hasLength(7));
    });

    test('iPhone: today\'s meal does not wait behind a long break\'s photos',
        () async {
      final phone = await _Phone.withWatcherOn();
      phone.take('checked', dec(14, 8));
      await phone.open(dec(14, 11));
      final older = phone.takeMany(15, dec(14, 12));
      phone
        ..take('wed-lunch', dec(16, 12))
        ..ai.takeSent();
      await phone.runInBackground(dec(16, 12, 20),
          iPhone: true, perPhoto: const Duration(seconds: 10));
      expect(phone.ai.takeSent(), ['wed-lunch', older.first]);
    });

    for (final iPhone in [false, true]) {
      final name = iPhone ? 'iPhone' : 'Android';
      test('$name: photos that have a meal or a verdict do not count as '
          'waiting', () async {
        final phone = await _Phone.withWatcherOn();
        phone
          ..take('checked', dec(14, 8))
          ..take('mon-lunch', dec(14, 12, 30));
        final others = phone.takeMany(25, dec(14, 13));
        await phone.open(dec(14, 11));
        phone.ai
          ..takeSent()
          ..answer = (id) => switch (others.indexOf(id)) {
                -1 => unreachableReply,
                final i when i.isEven => notFoodReply,
                _ => foodReply(id, 420),
              };
        await phone.open(dec(14, 20));
        expect(phone.ai.takeSent(), hasLength(26));

        phone.ai.answer = (id) => foodReply(id, 420);
        await phone.runInBackground(dec(16, 0, 30), iPhone: iPhone);
        expect(phone.ai.takeSent(), ['mon-lunch']);
        await phone.open(dec(16, 12));
        expect(phone.status.unchecked, isNull);
      });
    }

    test('it finishes what the app, opened for a moment, began', () async {
      final phone = await pausedFromMondayNoon();
      final waiting = phone.takeMany(14, dec(16, 8, 30));
      // 19 wait, 15 of them taken today: the app begins with these.
      await phone.open(dec(16, 12), leaveAfter: 7);
      expect(phone.ai.takeSent(), hasLength(7));
      waiting.addAll(phone.takeMany(4, dec(16, 13)));
      await phone.runInBackground(dec(16, 14));
      expect(phone.ai.takeSent(), hasLength(16));
      expect(phone.dao.meals, hasLength(6 + waiting.length));
      await phone.open(dec(16, 18));
      expect(phone.status.unchecked, isNull);
    });

    for (final (name, pause) in <(String, Future<void> Function(_Phone))>[
      ('an empty balance', (phone) async {}),
      (
        'the daily limit',
        (phone) => phone.settings.setQuotaPauseUntil(
            DateTime.now().add(const Duration(hours: 5))),
      ),
    ]) {
      test('$name ends it halfway: what it did not come to is still sent '
          'after a second long break', () async {
        final phone = await _Phone.withWatcherOn();
        mondayToWednesday(phone);
        await phone.open(dec(14, 11));
        phone.ai
          ..takeSent()
          ..answer = (id) {
            if (id == 'mon-lunch') return foodReply(id, 420);
            unawaited(pause(phone));
            return name == 'the daily limit' ? dailyLimit : emptyBalance;
          };
        await phone.runInBackground(dec(16, 12));
        expect(phone.ai.takeSent(), containsAll(['mon-lunch', 'mon-dinner']));
        expect(phone.settings.canAutoAnalyze, isFalse);

        await phone.settings.setQuotaPauseUntil(null);
        await phone.settings.clearAnalysisBlock();
        phone
          ..take('sat-lunch', dec(19, 12))
          ..ai.answer = (id) => foodReply(id, 420);
        await phone.open(dec(19, 13));
        expect(phone.ai.takeSent(), [
          'sat-lunch',
          'mon-dinner',
          'tue-lunch',
          'tue-dinner',
          'wed-breakfast',
        ]);
        expect(phone.status.unchecked, isNull);
      });
    }

    test('more than 20 wait: the window\'s only, and the app says so when it '
        'is opened', () async {
      final phone = await _Phone.withWatcherOn();
      phone.take('checked', dec(14, 8));
      await phone.open(dec(14, 11));
      phone.takeMany(21, dec(14, 12));
      phone
        ..take('wed-lunch', dec(16, 12))
        ..ai.takeSent();
      await phone.runInBackground(dec(17, 12));
      expect(phone.ai.takeSent(), ['wed-lunch']);
      await phone.open(dec(17, 18));
      expect(phone.ai.takeSent(), isEmpty);
      expect(phone.status.unchecked,
          (count: 21, from: dec(14, 8), before: dec(16, 0)));
    });

    test('the hour it looks at again before the mark ends where the window '
        'starts', () async {
      final phone = await _Phone.setUp(stored: {'settings.lookback_days': 1});
      phone
        ..take('before-the-switch', dec(14, 23, 50))
        ..take('late-snack', dec(15, 0, 20))
        ..now = dec(15, 0, 10);
      await phone.store.update(watcherEnabled: true);
      await phone.open(dec(15, 0, 30));
      expect(phone.ai.takeSent(), ['late-snack']);
      await phone.runInBackground(dec(15, 1));
      expect(phone.ai.takeSent(), isEmpty);
    });
  });
}
