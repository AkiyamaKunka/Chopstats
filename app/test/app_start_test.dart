// The app's start, run for real (AppServices.init and main() themselves)
// over stand-ins for the phone: its preferences, key store, photo library
// and background scheduler.
//
// The first frame used to wait for Photos' permission question and for the
// background scheduler, and either one refusing a call showed the startup
// error in place of the app. They now follow the first frame
// (AppServices.startWatching), in the order they had. What must never be
// lost on the way: every start still asks for the next background scan,
// also one that draws no frame (iOS launching the app in the background)
// and one in which Photos never answers.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/core/app_channel.dart';
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/core/meal_country.dart' show utcOffsetInUs;
import 'package:calorie_tracker/main.dart' as app;
import 'package:calorie_tracker/services/local_store.dart'
    show localStoreDirName;
import 'package:calorie_tracker/services/photo/background.dart';
import 'package:calorie_tracker/services/photo/background_schedule.dart';
import 'package:calorie_tracker/services/photo/photo_hash_memory.dart'
    show photoHashesDocument;
import 'package:calorie_tracker/services/settings/app_language_sync.dart'
    show PhoneSettings;
import 'package:calorie_tracker/services/settings/app_settings.dart'
    show AiProvider;
import 'package:calorie_tracker/services/store/storefront.dart'
    show storefrontChannelName;
import 'package:calorie_tracker/ui/app.dart' show HomeShell, StartupErrorApp;
import 'package:calorie_tracker/ui/di.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show AppLifecycleState, SizedBox;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    show IOSFlutterLocalNotificationsPlugin;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workmanager/workmanager.dart';

/// What a refused platform call says; none of it may reach the log.
const _secret = 'refused-with-a-text-that-is-not-ours';

/// The phone: every call the start makes to it, in order.
class _Phone implements BackgroundScheduler, BackgroundRequests {
  final List<String> calls = [];

  /// Photos' answer to the permission question (photo_manager: 3 is full
  /// access).
  Future<Object?> Function() permission = () async => 3;

  /// Runs inside the scheduler call named [call]: may wait, or throw.
  Future<void> Function(String call) scheduler = (_) async {};

  /// How many requests for a background scan iOS holds.
  int held = 0;

  Future<Object?> photos(MethodCall call) async {
    calls.add('photos ${call.method}');
    switch (call.method) {
      case 'requestPermissionExtend':
        return permission();
      case 'getAssetPathList':
        return {'data': <Object?>[]};
    }
    return null;
  }

  Future<void> _scheduler(String call) {
    calls.add('scheduler $call');
    return scheduler(call);
  }

  @override
  Future<void> initialize(Function dispatcher) => _scheduler('initialize');

  @override
  Future<void> registerPeriodic(String uniqueName, String taskName,
      {required Duration frequency,
      Map<String, dynamic>? inputData,
      ExistingPeriodicWorkPolicy? existingWorkPolicy}) async {
    await _scheduler('register');
    held = 1;
  }

  @override
  Future<void> cancelByUniqueName(String uniqueName) async {
    await _scheduler('cancel');
    held = 0;
  }

  @override
  Future<int?> pending() async {
    calls.add('ios pending');
    return held;
  }

  @override
  Future<({String? refusal})?> submit() async {
    calls.add('ios submit');
    held = 1;
    return (refusal: null);
  }

  /// [calls] without the library's listings and the question before them,
  /// which the catch-up makes in its own time.
  List<String> get steps => [
        for (final c in calls)
          if (!c.startsWith('photos getAsset') &&
              c != 'photos getAlbum' &&
              c != 'photos getPermissionState')
            c,
      ];

  Future<void> until(bool Function() seen,
      {Duration limit = const Duration(seconds: 20)}) async {
    final waited = Stopwatch()..start();
    while (!seen()) {
      if (waited.elapsed > limit) fail('not within $limit; calls: $calls');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channels = [
    'plugins.it_nomads.com/flutter_secure_storage',
    'plugins.flutter.io/path_provider',
    'com.fluttercandies/photo_manager',
    'receive_sharing_intent/messages',
    'receive_sharing_intent/events-media',
    'com.llfbandit.app_links/messages',
    'com.llfbandit.app_links/events',
  ];
  late Directory dir;
  late _Phone phone;
  late bool Function(Object, StackTrace)? savedOnError;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('chopstats_app_start');
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(dir.path);
  });

  setUp(() {
    phone = _Phone();
    savedOnError = PlatformDispatcher.instance.onError;
    // Watch Camera Roll on, and a key: a catch-up runs at the start.
    SharedPreferences.setMockInitialValues({
      'settings.watcher_enabled': true,
    });
    final answers = <String, Future<Object?> Function(MethodCall)>{
      channels[0]: (c) async => c.method == 'read' &&
              (c.arguments as Map)['key'] == 'gemini_api_key'
          ? 'a-key'
          : null,
      channels[1]: (c) async => dir.path,
      channels[2]: phone.photos,
    };
    for (final channel in channels) {
      messenger.setMockMethodCallHandler(
          MethodChannel(channel), answers[channel] ?? (c) async => null);
    }
    debugSchedulerOverride = phone;
    debugBackgroundRequestsOverride = phone;
    debugIsIOSOverride = true;
    debugIsAndroidOverride = false;
  });

  tearDown(() {
    AppServices.debugForget();
    PlatformDispatcher.instance.onError = savedOnError;
    debugSchedulerOverride = null;
    debugBackgroundRequestsOverride = null;
    debugIsIOSOverride = null;
    debugIsAndroidOverride = null;
    for (final channel in channels) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), null);
    }
  });

  tearDownAll(() async {
    // The app's database stays open for the process; its folder can go.
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// The app's services, as main.dart gets them before it calls runApp.
  Future<AppServices> start() =>
      AppServices.init().timeout(const Duration(seconds: 20));

  test('the services are ready before Photos or the background scheduler '
      'is asked anything', () async {
    // Neither ever answers.
    phone.permission = () => Completer<Object?>().future;
    phone.scheduler = (_) => Completer<void>().future;
    final services = await start();
    expect(services.settings.watcherEnabled, isTrue);
    expect(phone.calls, isEmpty);
  });

  // app_settings_test has the rule; this is the start handing it the phone's
  // own region and clock. The clock is the one of the machine the test runs
  // on: kilograms at UTC, as in CI, pounds in Chicago.
  test('a first launch on a phone in English (United States) starts in '
      'pounds only on US time', () async {
    SharedPreferences.setMockInitialValues({});
    PhoneSettings.locales = const ['en-US', 'zh-Hans-CN'];
    addTearDown(PhoneSettings.reset);
    final services = await start();
    expect(services.settings.units,
        utcOffsetInUs(DateTime.now().timeZoneOffset) ? 'imperial' : 'metric');
  });

  group('startWatching', () {
    late List<String> logged;
    late DebugPrintCallback savedPrint;
    setUp(() {
      logged = [];
      savedPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) =>
          logged.add(message ?? '');
    });
    tearDown(() => debugPrint = savedPrint);

    test('iPhone: Photos, then the job, then the request iOS holds, in the '
        'order they always had', () async {
      final services = await start();
      await services.startWatching();
      expect(phone.steps, [
        'photos requestPermissionExtend',
        'photos notify',
        'scheduler initialize',
        'scheduler cancel',
        'scheduler register',
        'ios pending',
      ]);
      expect(phone.held, 1);
      // The launch's catch-up looks through the library, behind the start
      // of the live watcher.
      await phone.until(
          () => phone.calls.contains('photos getAssetPathList'));
      expect(phone.calls.indexOf('photos getAssetPathList'),
          greaterThan(phone.calls.indexOf('photos notify')));
    });

    test('Android: Photos, then the job', () async {
      debugIsIOSOverride = false;
      debugIsAndroidOverride = true;
      final services = await start();
      await services.startWatching();
      expect(phone.steps, [
        'photos requestPermissionExtend',
        'photos notify',
        'scheduler initialize',
        'scheduler register',
      ]);
      expect(services.ui.backgroundSchedule, isNull,
          reason: 'WorkManager has no such answer to show');
    });

    test('with Watch Camera Roll off, Photos is never asked and iOS still '
        'gets its request', () async {
      SharedPreferences.setMockInitialValues({});
      final services = await start();
      await services.startWatching();
      expect(phone.calls, [
        'scheduler initialize',
        'scheduler cancel',
        'scheduler register',
        'ios pending',
      ]);
    });

    // docs/PRIVACY.md: up to 31 days. The scans and Photo Coverage take an
    // older photo out of the file only as they write one they read, and
    // with the switch off none may ever do so again. The Play build never
    // scans, and can be installed over one that did.
    for (final build in AppChannel.values) {
      test('the ${build.name} build, Watch Camera Roll off: what the phone '
          'remembers of photos taken more than 31 days ago goes at the '
          'start, and at each return to the app', () async {
        debugAppChannelOverride = build;
        addTearDown(() => debugAppChannelOverride = null);
        SharedPreferences.setMockInitialValues({});
        final file =
            File('${dir.path}/$localStoreDirName/$photoHashesDocument.json');
        List<Object> takenDaysAgo(int days) {
          final second = DateTime.now()
                  .subtract(Duration(days: days))
                  .millisecondsSinceEpoch ~/
              1000;
          return [second, second, '0' * 32];
        }

        void write() => file
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(jsonEncode({
            'v': 1,
            'photos': {'old': takenDaysAgo(32), 'recent': takenDaysAgo(30)},
          }));
        Iterable<Object?> remembered() =>
            ((jsonDecode(file.readAsStringSync()) as Map)['photos'] as Map)
                .keys;
        Future<void> oldIsGone() => phone.until(
            () => !remembered().contains('old'),
            limit: const Duration(seconds: 5));

        write();
        final services = await start();
        await services.startWatching();
        await oldIsGone();
        expect(remembered(), ['recent']);

        // An iPhone can hold an app that was left for weeks.
        write();
        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          TestWidgetsFlutterBinding.instance
              .handleAppLifecycleStateChanged(state);
        }
        await oldIsGone();
        expect(remembered(), ['recent']);
      });
    }

    test('runs once per start', () async {
      final services = await start();
      await Future.wait([services.startWatching(), services.startWatching()]);
      await services.startWatching();
      expect(phone.calls.where((c) => c == 'photos requestPermissionExtend'),
          hasLength(1));
      expect(phone.calls.where((c) => c == 'scheduler register'),
          hasLength(1));
    });

    test('Photos refusing the call: the job is still seen to, and only the '
        'error\'s type is logged', () async {
      phone.permission = () async =>
          throw PlatformException(code: 'x', message: _secret);
      final services = await start();
      await services.startWatching();
      expect(phone.steps, [
        'photos requestPermissionExtend',
        'scheduler initialize',
        'scheduler cancel',
        'scheduler register',
        'ios pending',
      ]);
      expect(logged.join('\n'), contains('PlatformException'));
      expect(logged.join('\n'), isNot(contains(_secret)));
    });

    // The plugin cancels the old request before it registers the new one:
    // refused in between, iOS held none, and no run came until the app was
    // opened again.
    test('the scheduler refusing a call: the start goes on, and iOS still '
        'gets its request', () async {
      phone.held = 1;
      phone.scheduler = (call) async {
        if (call == 'register') {
          throw PlatformException(code: 'x', message: _secret);
        }
      };
      final services = await start();
      await services.startWatching();
      expect(phone.steps.skip(4), [
        'scheduler register',
        'ios pending',
        'ios submit',
      ]);
      expect(phone.held, 1);
      expect(logged.join('\n'), contains('PlatformException'));
      expect(logged.join('\n'), isNot(contains(_secret)));
    });

    test('Photos not answering: the request for the next background scan is '
        'made all the same, and the watcher starts once Photos answers',
        () async {
      final answer = Completer<Object?>();
      phone.permission = () => answer.future;
      final services = await start();
      unawaited(services.startWatching());
      await phone.until(() => phone.held == 1);
      expect(phone.steps, isNot(contains('photos notify')));

      answer.complete(3);
      await phone.until(
          () => phone.calls.contains('photos getAssetPathList'));
      expect(phone.steps, contains('photos notify'));
    });

    // The app is on screen while Photos' question waits, so the user can
    // reach the switch meanwhile.
    test('Watch Camera Roll switched off while Photos\' question waits: no '
        'watcher and no catch-up follow the answer', () async {
      final answer = Completer<Object?>();
      phone.permission = () => answer.future;
      final services = await start();
      final done = services.startWatching();
      await phone.until(() => phone.calls.isNotEmpty);
      // As Settings' switch does it.
      await services.ui.photoIntake!.stop();
      await services.ui.settings.update(watcherEnabled: false);

      answer.complete(3);
      await done;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(phone.calls, isNot(contains('photos notify')));
      expect(phone.calls, isNot(contains('photos getAssetPathList')));
    });

    // Settings is built with the first frame, so it asks before the job
    // has: until then the stored answer is the last visit's.
    test('iPhone: Settings hears what iOS said at this start, not at the '
        'last visit', () async {
      final atLastVisit = BackgroundSchedule(
          at: DateTime.utc(2026),
          scheduled: false,
          refusal: BackgroundRefusal.unavailable,
          submitted: true);
      SharedPreferences.setMockInitialValues({
        'settings.watcher_enabled': true,
        backgroundSchedulePrefsKey: jsonEncode(atLastVisit.toJson()),
      });
      final services = await start();
      final heard = services.ui.backgroundSchedule!();
      await pumpEventQueue();
      unawaited(services.startWatching());
      expect((await heard)?.scheduled, isTrue);
    });

    test('Android: the switch turned off while the job is being registered '
        'cancels it in the end', () async {
      debugIsIOSOverride = false;
      debugIsAndroidOverride = true;
      final slow = Completer<void>();
      phone.scheduler =
          (call) => call == 'initialize' ? slow.future : Future.value();
      final services = await start();
      final done = services.startWatching();
      await phone.until(() => phone.calls.contains('scheduler initialize'));
      await services.ui.photoIntake!.stop();
      await services.ui.settings.update(watcherEnabled: false);
      slow.complete();
      await done;
      expect(phone.steps.last, 'scheduler cancel');
      expect(phone.held, 0);
    });
  });

  // The mainland edition (core/mainland_edition.dart). storefront_test and
  // mainland_service_test have the rules; this is the app going by them.
  group("the App Store's country", () {
    const channel = MethodChannel(storefrontChannelName);
    const known = 'settings.mainland_store';
    late int asked;
    late Future<Object?> Function() answer;

    setUp(() {
      debugMainlandEditionReleasedOverride = true;
      asked = 0;
      messenger.setMockMethodCallHandler(channel, (call) {
        asked++;
        return answer();
      });
    });

    tearDown(() {
      debugMainlandEditionReleasedOverride = null;
      debugDefaultTargetPlatformOverride = null;
      mainlandStoreAnswer = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    Future<bool?> stored() async =>
        (await SharedPreferences.getInstance()).getBool(known);

    test('a first start waits for it: the first screen shows the AI '
        'services', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      answer = () =>
          Future.delayed(const Duration(milliseconds: 50), () => 'CHN');
      final services = await start();
      expect(services.settings.provider, AiProvider.qwen);
      expect((asked, await stored()), (1, true));
      // The shell is handed the first dialog, and that Gemini is set up.
      final dialog = services.ui.mainlandNotice!;
      expect((dialog.pending(), dialog.setUpKept!()), (true, true));
    });

    // iOS asks for the permission when the app sets its notifications up,
    // which a start does before the first frame.
    test('iOS asks for the notification permission after the first dialog',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      const channel = MethodChannel('dexterous.com/flutter/local_notifications');
      IOSFlutterLocalNotificationsPlugin.registerWith();
      var questions = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'initialize') questions++;
        return call.method == 'initialize' ? true : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      for (final (country, over)
          in <(String, Future<void> Function(AppServices)?)>[
        ('CHN', (app) => app.ui.mainlandNotice!.shown()),
        // The App Store is another country's before the dialog was closed.
        ('CHN', (app) => app.settings.setMainlandStore(false)),
        // No such dialog.
        ('USA', null),
      ]) {
        SharedPreferences.setMockInitialValues({});
        mainlandStoreAnswer = null;
        questions = 0;
        answer = () async => country;
        final services = await start();
        await pumpEventQueue();
        if (over != null) {
          expect(questions, 0, reason: 'the first dialog is owed');
          await over(services);
          await pumpEventQueue();
        }
        expect(questions, 1, reason: country);
        AppServices.debugForget();
      }
    });

    test('a later one goes by the answer it knows, and not on a wait',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      SharedPreferences.setMockInitialValues({known: true});
      final reply = Completer<Object?>();
      answer = () => reply.future;
      final services = await start();
      expect(asked, 1);
      expect(services.settings.provider, AiProvider.qwen);
      // The App Store is another country's by now.
      reply.complete('USA');
      await pumpEventQueue();
      expect(services.settings.provider, AiProvider.gemini);
      expect(await stored(), isFalse);
    });

    test('not asked on Android, nor before the release', () async {
      for (final (released, platform) in [
        (true, TargetPlatform.android),
        (false, TargetPlatform.iOS),
      ]) {
        debugMainlandEditionReleasedOverride = released;
        debugDefaultTargetPlatformOverride = platform;
        answer = () async => 'CHN';
        final services = await start();
        expect(services.ui.askAppStore, isNull);
        expect(services.settings.provider, AiProvider.gemini);
        expect((asked, await stored()), (0, null));
        AppServices.debugForget();
      }
    });

    testWidgets('asked again at each return to the app', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        answer = () async => 'USA';
        await tester.runAsync(
            () => app.main().timeout(const Duration(seconds: 20)));
        await tester.pump();
        expect(find.byType(HomeShell), findsOneWidget);
        expect((asked, mainlandEdition), (1, false));
        for (final (country, edition) in [('CHN', true), ('USA', false)]) {
          asked = 0;
          answer = () async => country;
          await tester.runAsync(() async {
            for (final state in const [
              AppLifecycleState.inactive,
              AppLifecycleState.hidden,
              AppLifecycleState.paused,
              AppLifecycleState.hidden,
              AppLifecycleState.inactive,
            ]) {
              tester.binding.handleAppLifecycleStateChanged(state);
            }
            await pumpEventQueue();
            expect(asked, 0);
            tester.binding.handleAppLifecycleStateChanged(
                AppLifecycleState.resumed);
            await pumpEventQueue();
          });
          expect((asked, mainlandEdition), (1, edition), reason: country);
        }
        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('main()', () {
    /// Runs the app's own entry point, then draws a frame.
    Future<void> launch(WidgetTester tester) async {
      await tester.runAsync(
          () => app.main().timeout(const Duration(seconds: 20)));
      await tester.pump();
    }

    testWidgets('the app is on screen while Photos\' question waits',
        (tester) async {
      phone.permission = () => Completer<Object?>().future;
      await launch(tester);
      expect(find.byType(HomeShell), findsOneWidget);
      expect(phone.calls, contains('photos requestPermissionExtend'));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a scheduler that refuses every call shows the app, not the '
        'startup error', (tester) async {
      phone.scheduler = (_) async => throw PlatformException(code: 'x');
      await launch(tester);
      await tester.runAsync(
          () => phone.until(() => phone.calls.contains('ios submit')));
      await tester.pump();
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.byType(StartupErrorApp), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    // When iOS launches the app in the background it may draw no frame.
    testWidgets('the background scan is asked for without waiting for a '
        'frame', (tester) async {
      var drawn = false;
      await tester.runAsync(() async {
        await app.main().timeout(const Duration(seconds: 20));
        tester.binding.addPostFrameCallback((_) => drawn = true);
        await phone.until(() => phone.held == 1);
      });
      expect(drawn, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
