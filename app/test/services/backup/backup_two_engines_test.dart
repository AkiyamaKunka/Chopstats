// iCloud Backup with two engines of one install (r2backup-2): the app's
// and the background refresh's (workmanager starts a Flutter engine of its
// own for each run, background_glue.dart runHeadless). Each builds its own
// BackupCoordinator, so neither waits for the other's lock, and each
// isolate keeps its own SharedPreferences cache over the same
// NSUserDefaults ([_EnginePrefs]). Both use the app's temporary folder.
//
// A write the other engine landed is this install's own (its id, at a seq
// this install handed out): the app never calls it "changed outside
// Chopstats", and never offers to take its own backup over.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:calorie_tracker/services/backup/backup_prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/fake_cloud_transport.dart';

/// One engine's SharedPreferences: its own cache over the store both
/// engines share ([store], NSUserDefaults). Writes go to both; [reload]
/// reads the store again, as shared_preferences does.
class _EnginePrefs implements SharedPreferences {
  _EnginePrefs(this.store) : _cache = Map.of(store);
  final Map<String, Object> store;
  Map<String, Object> _cache;

  @override
  Future<void> reload() async => _cache = Map.of(store);
  @override
  Object? get(String key) => _cache[key];
  @override
  bool containsKey(String key) => _cache.containsKey(key);
  @override
  Set<String> getKeys() => _cache.keys.toSet();
  @override
  String? getString(String key) => _cache[key] as String?;
  @override
  int? getInt(String key) => _cache[key] as int?;
  @override
  bool? getBool(String key) => _cache[key] as bool?;
  @override
  double? getDouble(String key) => _cache[key] as double?;
  @override
  List<String>? getStringList(String key) =>
      (_cache[key] as List?)?.cast<String>().toList();

  Future<bool> _put(String k, Object v) async {
    _cache[k] = v;
    store[k] = v;
    return true;
  }

  @override
  Future<bool> setString(String key, String value) => _put(key, value);
  @override
  Future<bool> setInt(String key, int value) => _put(key, value);
  @override
  Future<bool> setBool(String key, bool value) => _put(key, value);
  @override
  Future<bool> setDouble(String key, double value) => _put(key, value);
  @override
  Future<bool> setStringList(String key, List<String> value) =>
      _put(key, List<String>.of(value));
  @override
  Future<bool> remove(String key) async {
    _cache.remove(key);
    store.remove(key);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Uint8List _jpeg(int tag) => Uint8List.fromList([
      0xFF, 0xD8, 0xFF, 0xDB, 0x00, 0x04, tag, tag, 0xFF, 0xC0, 0x00, 0x04, //
      1, 1, 0xFF, 0xDA, 0x00, 0x04, 0, 0, 1, 2, 3, 0xFF, 0xD9,
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tmp;
  late Database db;
  late SqfliteMealsDao dao;
  late FakeCloudTransport cloud;
  late Map<String, Object> store; // NSUserDefaults
  late DateTime now;
  late BackupCoordinator app;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ct_backup_two_engines');
    db = await openAppDatabase(path: '${tmp.path}/me.db');
    now = DateTime.utc(2026, 12, 12, 9);
    dao = SqfliteMealsDao(db, clock: () => now);
    store = {};
    cloud = FakeCloudTransport();
    app = BackupCoordinator(
      dao: dao,
      transport: cloud,
      prefs: _EnginePrefs(store),
      tempDir: () async => tmp, // getTemporaryDirectory, both engines
      clock: () => now,
      gatherWait: Duration.zero,
    );
  });
  tearDown(() async {
    await app.stop();
    await db.close();
    await tmp.delete(recursive: true);
  });

  var n = 0;
  Future<int> seed(String date, {String hash = ''}) => dao.saveMeal(
      Meal(
        id: 0,
        date: date,
        time: '12:00 PM',
        timestamp: '${date}T12:00:00.${(n++).toString().padLeft(3, '0')}',
        source: hash.isEmpty ? MealSource.manualText : MealSource.appWatch,
        imageHash: hash,
        analysis: {
          'is_food': true,
          'total_calories': 300,
          'meal_description': 'meal $n'
        },
      ),
      markStatus: hash.isEmpty ? null : IngestionStatus.saved);

  /// The notice answered Keep On, and G4's 24 h passed.
  void ready() {
    store[BackupPrefs.kNoticeSeen] = true;
    store[BackupPrefs.kEnabled] = true;
    store[BackupPrefs.kFirstEmptyAt] =
        now.subtract(const Duration(days: 2)).toIso8601String();
  }

  /// background_glue.dart's run: the headless engine, with its own cache.
  Future<void> headlessRun() => BackupCoordinator.runHeadless(
        dao: dao,
        prefs: _EnginePrefs(store),
        left: const Duration(seconds: 25),
        tempDir: () async => tmp,
        transport: cloud,
        clock: () => now,
      );

  /// The app's first backup (seq 1, one meal), then one more meal logged.
  Future<void> backedUpOnce() async {
    await seed('2026-12-11');
    ready();
    expect(await app.runForTest(), BackupState.uploading);
    expect(cloud.headerOf(kRecordsFileName)!.seq, 1);
    await seed('2026-12-12');
  }

  /// Room for a return to the app to finish its checks.
  Future<void> settle() async {
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// Every status the app's engine sets from now on: what Settings › Your
  /// Data would show, if it is open meanwhile.
  List<BackupStatus> shownFromNow() {
    final shown = <BackupStatus>[];
    app.status.addListener(() => shown.add(app.status.value));
    return shown;
  }

  /// Settings never said "changed outside Chopstats", nor offered Back Up
  /// From This iPhone… for this install's own backup.
  void neverChangedElsewhere(List<BackupStatus> shown) {
    expect([for (final s in shown) s.state],
        isNot(contains(BackupState.changedElsewhere)));
    expect([for (final s in shown) s.canTakeOver], isNot(contains(true)));
  }

  test('the background refresh lands its write while the app\'s run is '
      'between taking its seq and writing: the app says the backup is done, '
      'never changed outside Chopstats, not even while it reads the file '
      'again, and a return to the app agrees', () async {
    await backedUpOnce();
    final shown = shownFromNow();
    var fired = false;
    cloud.onWrite = (path) async {
      if (path != kRecordsFileName || fired) return;
      fired = true;
      await headlessRun();
    };
    final state = await app.runForTest();
    cloud.onWrite = null;
    expect(fired, isTrue);
    expect(state, anyOf(BackupState.ok, BackupState.uploading));
    neverChangedElsewhere(shown);
    final h = cloud.headerOf(kRecordsFileName)!;
    expect(h.installId, store[BackupPrefs.kInstallId]);
    expect(h.meals, 2);
    expect(store[BackupPrefs.kLastSeq], h.seq);
    app.onLifecycle(false);
    app.onLifecycle(true);
    await settle();
    expect(app.status.value.state, isNot(BackupState.changedElsewhere));
    expect(app.status.value.canTakeOver, isFalse);
    neverChangedElsewhere(shown);
  });

  test('the background refresh lands its write after the app\'s run read '
      'the preferences and before it read the file: never changed outside '
      'Chopstats either', () async {
    await backedUpOnce();
    final shown = shownFromNow();
    final gate = Completer<void>();
    final entered = Completer<void>();
    cloud.statusGate = gate;
    cloud.statusEntered = entered;
    final appRun = app.runForTest(); // reloads, then waits in status()
    await entered.future;
    cloud.statusGate = null; // the headless engine's status() goes on
    cloud.statusEntered = null;
    await headlessRun();
    expect(cloud.headerOf(kRecordsFileName)!.meals, 2);
    gate.complete();
    final state = await appRun;
    expect(state, isNot(BackupState.changedElsewhere));
    expect(app.status.value.canTakeOver, isFalse);
    neverChangedElsewhere(shown);
  });

  test('both engines write the same month: neither deletes the other\'s '
      'temporary file, and the app\'s run does not end as failed', () async {
    final first = await seed('2026-12-11', hash: 'h1');
    await dao.saveMealThumb(first, _jpeg(1));
    ready();
    expect(await app.runForTest(), BackupState.uploading);
    expect(cloud.files.containsKey(picturesPath('2026-12')), isTrue);
    final second = await seed('2026-12-12', hash: 'h2');
    await dao.saveMealThumb(second, _jpeg(2));
    var fired = false;
    cloud.onWrite = (path) async {
      if (!path.startsWith(kPicturesFolder) || fired) return;
      fired = true;
      await headlessRun();
    };
    final state = await app.runForTest();
    cloud.onWrite = null;
    expect(fired, isTrue);
    expect(state, isNot(BackupState.failed));
    expect(state, isNot(BackupState.changedElsewhere));
    expect(store[BackupPrefs.kLastError] ?? '', '');
    expect(cloud.headerOf(kRecordsFileName)!.meals, 2);
    expect(cloud.headerOf(picturesPath('2026-12'))!.thumbs, 2);
  });

  test('control: the two runs one after the other', () async {
    await backedUpOnce();
    await headlessRun();
    expect(cloud.headerOf(kRecordsFileName)!.meals, 2);
    final state = await app.runForTest();
    expect(state, anyOf(BackupState.ok, BackupState.uploading));
  });

  group('another iCloud account, first seen by the background refresh '
      '(r2backup-3)', () {
    const other = 'fedcba9876543210fedcba9876543210';
    const third = 'abcdefabcdefabcdefabcdefabcdefab';

    /// Another iPhone's records file at [path] in the folder of the
    /// account signed in to now.
    void otherPhonesBackup(String path, String installId) => cloud.put(
        path,
        '{"format":"calorie_tracker_export","version":2,'
        '"exported_at":"2026-11-01T08:00:00.000Z",'
        '"backup":{"kind":"records","install_id":"$installId","seq":5,'
        '"platform":"ios","app_version":"1.9.0","meals":40,"thumbs":0,'
        '"thumbs_skipped":0,"first_date":null,"last_date":null,'
        '"months":{}},"tables":{"meals":[]}}');

    /// The launch: the old account's folder has this iPhone's backup and
    /// another iPhone's, whose offer was answered Not Now (the Restore
    /// row lists it). Then the app leaves, the user signs in to another
    /// Apple ID with [newFolder] in its iCloud Drive, and the background
    /// refresh is the first to ask iCloud (Swift reports the change once).
    Future<void> accountChangedWhileAway(
        void Function() newFolder) async {
      await seed('2026-12-11');
      ready();
      otherPhonesBackup('Chopstats Backup 2.json', other);
      store[BackupPrefs.kOffersAnswered] = [other];
      await app.launchCheckForTest();
      expect(app.prompt.value, isNull, reason: 'nothing to ask');
      expect(cloud.headerOf(kRecordsFileName)!.meals, 1);
      expect(app.status.value.restorable, hasLength(1));
      app.onLifecycle(false);
      cloud.files.clear();
      newFolder();
      cloud.accountChangedOnce = true;
      await headlessRun();
      expect(cloud.accountChangedOnce, isFalse, reason: 'the refresh saw it');
      expect(store[BackupPrefs.kNoticeSeen], isNull,
          reason: 'the old account\'s answer is forgotten');
    }

    test('the next return forgets the old account\'s backups and asks the '
        'notice again', () async {
      await accountChangedWhileAway(() {});
      final calls = cloud.calls.length;
      app.onLifecycle(true);
      expect(await app.holdsCatchUp(), isFalse, reason: 'no offer');
      expect(app.prompt.value, isA<NoticePrompt>(),
          reason: 'the photo catch-up of the return waited for the look');
      expect(app.status.value.state, BackupState.needsNotice);
      expect(app.status.value.restorable, isEmpty,
          reason: 'the old account\'s backup is not in this one');
      expect(cloud.calls.sublist(calls),
          ['stopWatching', 'startWatching', 'status'],
          reason: 'the query started for the old account starts again, '
              'then the look asks iCloud');
    });

    test('the next return offers the new account\'s backup, and its photo '
        'catch-up waits for the offer', () async {
      await accountChangedWhileAway(
          () => otherPhonesBackup(kRecordsFileName, third));
      app.onLifecycle(true);
      expect(await app.holdsCatchUp(), isTrue);
      final offer = app.prompt.value;
      expect(offer, isA<RestoreOfferPrompt>());
      expect((offer as RestoreOfferPrompt).candidate.header.installId, third);
      expect([
        for (final c in app.status.value.restorable) c.header.installId
      ], [third]);
    });

    // Review of r2backup-3: the return looked at the new account only when
    // the launch's look had decided and no question was open.
    test('the launch\'s look had not decided (the folder not gathered in '
        'time): the next return forgets the old account too, starts the '
        'query again and asks the notice', () async {
      await seed('2026-12-11');
      ready();
      cloud.gathered = false;
      await app.start();
      expect(await app.holdsCatchUp(), isFalse);
      expect(app.prompt.value, isNull, reason: 'the look ended undecided');
      app.onLifecycle(false);
      cloud.gathered = true;
      cloud.files.clear();
      cloud.accountChangedOnce = true;
      await headlessRun();
      expect(cloud.accountChangedOnce, isFalse, reason: 'the refresh saw it');
      expect(store[BackupPrefs.kNoticeSeen], isNull);
      final calls = cloud.calls.length;
      app.onLifecycle(true);
      expect(await app.holdsCatchUp(), isFalse);
      expect(app.prompt.value, isA<NoticePrompt>());
      expect(app.status.value.state, BackupState.needsNotice);
      expect(cloud.calls.sublist(calls),
          ['stopWatching', 'startWatching', 'status'],
          reason: 'the query started for the old account starts again');
    });

    test('a restore offer still open when the app left: the return forgets '
        'the old account and starts the query again at once, and the look '
        'at the new account comes at the next return, once the offer is '
        'gone', () async {
      await seed('2026-12-11');
      ready();
      otherPhonesBackup('Chopstats Backup 2.json', other);
      await app.launchCheckForTest();
      expect(app.prompt.value, isA<RestoreOfferPrompt>());
      app.onLifecycle(false);
      cloud.files.clear();
      cloud.accountChangedOnce = true;
      await headlessRun();
      expect(store[BackupPrefs.kNoticeSeen], isNull);
      var calls = cloud.calls.length;
      app.onLifecycle(true);
      expect(await app.holdsCatchUp(), isTrue, reason: 'the offer is open');
      await settle();
      expect(cloud.calls.sublist(calls), ['stopWatching', 'startWatching'],
          reason: 'not left for a look that waits for the offer');
      expect(app.status.value.state, BackupState.needsNotice);
      expect(app.status.value.restorable, isEmpty);
      await app.dismissOffer();
      calls = cloud.calls.length;
      app.onLifecycle(false);
      app.onLifecycle(true);
      expect(await app.holdsCatchUp(), isFalse);
      expect(app.prompt.value, isA<NoticePrompt>());
      expect(cloud.calls.sublist(calls), ['status'],
          reason: 'the look, its query already started again');
    });

    // Review of r2backup-3: a background refresh still running when the app
    // came to the front sees the new account after the return's check. The
    // notice answered here before the next return wrote over the only sign
    // of it.
    group('seen by a background refresh while the app is in front', () {
      /// The launch's look decided and backed up; then, with the app in
      /// front, the user is in another account whose folder has a third
      /// iPhone's backup, and the background refresh asks iCloud first.
      Future<void> changedInFront({bool openOffer = false}) async {
        await seed('2026-12-11');
        ready();
        if (openOffer) otherPhonesBackup('Chopstats Backup 2.json', other);
        await app.launchCheckForTest();
        if (!openOffer) {
          expect(app.prompt.value, isNull);
          expect(cloud.headerOf(kRecordsFileName)!.meals, 1);
        }
        cloud.files.clear();
        otherPhonesBackup(kRecordsFileName, third);
        cloud.accountChangedOnce = true;
        await headlessRun();
        expect(store[BackupPrefs.kNoticeSeen], isNull);
      }

      /// The next return looks at the new account's folder: the third
      /// iPhone's backup is offered, and nothing was written over it.
      Future<void> nextReturnOffersIt() async {
        expect(cloud.headerOf(kRecordsFileName)!.installId, third);
        app.onLifecycle(false);
        app.onLifecycle(true);
        expect(await app.holdsCatchUp(), isTrue);
        final offer = app.prompt.value;
        expect(offer, isA<RestoreOfferPrompt>());
        expect((offer as RestoreOfferPrompt).candidate.header.installId, third);
      }

      test('Back Up Now finds the answer gone and starts the query again; '
          'the notice answered Keep On, the next return still looks at the '
          'new account', () async {
        await changedInFront();
        final calls = cloud.calls.length;
        expect(await app.backUpNow(), BackupState.needsNotice);
        expect(cloud.calls.sublist(calls),
            ['stopWatching', 'startWatching', 'status']);
        expect(app.status.value.restorable, isEmpty);
        // data_section.dart: the notice, Keep On, then Back Up Now again.
        await app.answerNotice(keepOn: true);
        await settle();
        expect(await app.backUpNow(), BackupState.never,
            reason: 'no first backup over an unanswered one (G4)');
        expect(app.openOffer?.header.installId, third);
        await nextReturnOffersIt();
      });

      test('the switch turned off and on again: turning it on finds the '
          'answer gone first', () async {
        await changedInFront();
        final calls = cloud.calls.length;
        await app.turnOff(deleteFiles: false);
        await app.setEnabled(true);
        await settle();
        expect(cloud.calls.sublist(calls),
            ['stopWatching', 'startWatching', 'status']);
        await nextReturnOffersIt();
      });

      test('seen while the launch\'s look still gathers the folder, and the '
          'switch turned off meanwhile: the look deciding does not hide it',
          () async {
        await app.stop();
        app = BackupCoordinator(
          dao: dao,
          transport: cloud,
          prefs: _EnginePrefs(store),
          tempDir: () async => tmp,
          clock: () => now,
          gatherWait: const Duration(minutes: 1),
          gatherPoll: const Duration(milliseconds: 1),
        );
        await seed('2026-12-11');
        ready();
        cloud.gathered = false;
        await app.start(); // the launch's look starts its query, and gathers
        for (var i = 0; i < 400 && !cloud.watching; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(cloud.watching, isTrue, reason: 'the look is gathering');
        otherPhonesBackup(kRecordsFileName, third);
        cloud.accountChangedOnce = true;
        await headlessRun();
        expect(store[BackupPrefs.kNoticeSeen], isNull);
        final calls = cloud.calls.length;
        await app.turnOff(deleteFiles: false); // reads the preferences again
        cloud.gathered = true;
        // The look decides (nothing to ask with the switch off), then the
        // launch's run goes.
        expect(await app.holdsCatchUp(), isFalse);
        await settle();
        expect(cloud.calls.sublist(calls),
            containsAllInOrder(['stopWatching', 'startWatching']));
        await app.setEnabled(true);
        await settle();
        await nextReturnOffersIt();
      });

      test('an open restore offer answered Not Now, then the notice it '
          'brings answered Keep On: answering finds the answer gone first',
          () async {
        await changedInFront(openOffer: true);
        final old = app.prompt.value as RestoreOfferPrompt;
        expect(old.candidate.header.installId, other);
        final calls = cloud.calls.length;
        await app.declineOffer(old.candidate);
        expect(app.prompt.value, isA<NoticePrompt>());
        await app.answerNotice(keepOn: true);
        await settle();
        expect(cloud.calls.sublist(calls),
            ['stopWatching', 'startWatching', 'status']);
        await nextReturnOffersIt();
      });
    });

    test('a background refresh that saw no other account: the next return '
        'looks at nothing again', () async {
      await seed('2026-12-11');
      ready();
      await app.launchCheckForTest();
      expect(app.prompt.value, isNull);
      app.onLifecycle(false);
      await headlessRun();
      final statusCalls = cloud.statusCalls;
      final calls = cloud.calls.length;
      app.onLifecycle(true);
      expect(await app.holdsCatchUp(), isFalse);
      await settle();
      expect(cloud.statusCalls, statusCalls, reason: 'no look, no run');
      expect(cloud.calls.sublist(calls), isEmpty);
      expect(app.prompt.value, isNull);
    });
  });
}
