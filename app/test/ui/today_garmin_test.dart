// Today's Garmin energy-balance line (2026-08-02, spec §9): the active
// burn arrives via the user's OWN server and is strictly cosmetic — it
// must never block, error, or mislead the screen.
import 'dart:async';
import 'dart:convert';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/services/garmin_client.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/l10n.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import 'fakes.dart';

/// A food meal dated TODAY (computed — a pinned date is a time bomb).
Meal _todayMeal(num kcal) => Meal(
      id: 1,
      date: isoDate(DateTime.now()),
      time: '12:00 PM',
      timestamp: '${isoDate(DateTime.now())}T12:00:00',
      source: 'app_photo',
      imageHash: '',
      analysis: {
        'is_food': true,
        'total_calories': kcal,
        'total_protein_g': 20,
        'total_carbs_g': 50,
        'total_fat_g': 10,
        'meal_description': 'Lunch',
      },
    );

GarminDailyFetch _burn(double kcal) => (date) async => GarminDaily(
    activeCalories: kcal, steps: 8000, distanceM: 6200, activityCount: 1);

void main() {
  Future<void> pump(WidgetTester tester,
      {GarminDailyFetch? garmin, num? eatenKcal, Locale? locale}) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final dao = FakeDao();
    if (eatenKcal != null) dao.put(_todayMeal(eatenKcal));
    await tester.pumpWidget(MaterialApp(
        locale: locale,
        // Bare MaterialApp = the suite's English fallback; a zh pump
        // installs the real delegates like day_report_test does.
        localizationsDelegates:
            locale == null ? null : AppLocalizations.localizationsDelegates,
        supportedLocales: locale == null
            ? const [Locale('en', 'US')]
            : AppLocalizations.supportedLocales,
        home: Scaffold(
            body: TodayScreen(
                key: UniqueKey(),
                dao: dao,
                garminDaily: garmin))));
    await tester.pumpAndSettle();
  }

  /// What the line reads (zh draws it through a span:
  /// lib/ui/unit_text.dart).
  String burnLine(WidgetTester tester) {
    final line = tester.widget<Text>(find.byKey(const Key('garminBurnLine')));
    return line.data ?? line.textSpan!.toPlainText();
  }

  testWidgets('a burn > 0 on a fed day draws the line with the net math',
      (tester) async {
    await pump(tester, garmin: _burn(512), eatenKcal: 1200);
    final line = burnLine(tester);
    expect(line, contains('512'));
    expect(line, contains('Garmin'));
    expect(line, contains('net'),
        reason: 'intake minus burn is the point of the line');
    expect(line, contains('688'), reason: '1,200 eaten − 512 burned');
  });

  testWidgets('a burn above the intake states the burn ALONE — a negative '
      '"net intake" is a countdown in disguise (testing loop 2026-10-07)',
      (tester) async {
    // Empty day: the old line read "net ~-897 kcal".
    await pump(tester, garmin: _burn(897));
    var line = burnLine(tester);
    expect(line, contains('897'));
    expect(line, contains('Garmin'));
    expect(line, isNot(contains('net')));
    expect(line, isNot(contains('-')));
    expect(line, isNot(contains('−')));
    expect(find.byKey(const Key('garminIdleLine')), findsNothing,
        reason: 'there WAS activity — the idle line would be a lie');

    // Light day: 300 eaten, 897 burned — still no negative figure.
    await pump(tester, garmin: _burn(897), eatenKcal: 300);
    line = burnLine(tester);
    expect(line, contains('897'));
    expect(line, isNot(contains('net')));
    expect(line, isNot(contains('-')));
    expect(line, isNot(contains('597')),
        reason: 'the magnitude of a negative net is not an intake either');

    // Break-even is dropped with the negatives: no "net ~0 kcal" noise.
    await pump(tester, garmin: _burn(500), eatenKcal: 500);
    expect(burnLine(tester), isNot(contains('net')));

    // One kcal over break-even is a real (tiny) net intake again.
    await pump(tester, garmin: _burn(500), eatenKcal: 501);
    expect(burnLine(tester), contains('net ~1 kcal'));
  });

  testWidgets('zh: 净摄入 is never negative either', (tester) async {
    await pump(tester,
        garmin: _burn(897), eatenKcal: 300, locale: const Locale('zh'));
    final line = burnLine(tester);
    expect(line, contains('活动消耗：~897 千卡（Garmin）'));
    expect(line, isNot(contains('净摄入')));
    expect(line, isNot(contains('-')));

    await pump(tester,
        garmin: _burn(512), eatenKcal: 1200, locale: const Locale('zh'));
    expect(burnLine(tester), contains('净摄入 ~688 千卡'));
  });

  testWidgets('no fetch, no line', (tester) async {
    await pump(tester);
    expect(find.byKey(const Key('garminBurnLine')), findsNothing);
  });

  testWidgets('an unavailable day (null) draws nothing', (tester) async {
    await pump(tester, garmin: (date) async => null);
    expect(find.byKey(const Key('garminBurnLine')), findsNothing);
    expect(find.byKey(const Key('garminIdleLine')), findsNothing,
        reason: 'not connected must never claim to be connected');
  });

  testWidgets('a zero-burn day says CONNECTED instead of drawing a '
      '"~0 kcal" line — silence read as "Garmin is broken" (user report '
      '2026-08-06)', (tester) async {
    await pump(tester,
        garmin: (date) async => const GarminDaily(
            activeCalories: 0, steps: 0, distanceM: 0, activityCount: 0));
    expect(find.byKey(const Key('garminBurnLine')), findsNothing,
        reason: 'no fake arithmetic on a zero day');
    expect(find.byKey(const Key('garminIdleLine')), findsOneWidget,
        reason: 'but the connection itself must be visible');
  });

  // It drew nothing, or a day without activity, for as long as it lasted.
  testWidgets('a sign-in Garmin refused is said, and not as a day without '
      'activity', (tester) async {
    for (final (locale, words) in [
      (null, 'sign in again on your server'),
      (const Locale('zh'), 'Garmin 登录已失效'),
    ]) {
      await pump(tester,
          locale: locale,
          eatenKcal: 1200,
          garmin: (date) async => parseGarminDailyBody(
              200, '{"available": false, "reason": "sign_in"}'));
      expect(
          tester.widget<Text>(find.byKey(const Key('garminSignInLine'))).data,
          contains(words));
      expect(find.byKey(const Key('garminIdleLine')), findsNothing);
      expect(find.byKey(const Key('garminBurnLine')), findsNothing);
    }
  });

  test('every other answer without numbers stays "no line"', () {
    for (final body in [
      '{"available": false, "reason": "no_data"}',
      '{"available": false, "reason": "not_configured"}',
      '{"available": false}',
      '{"reason": "sign_in"}',
      '<html>sign_in</html>',
    ]) {
      expect(parseGarminDailyBody(200, body), isNull, reason: body);
    }
    expect(
        parseGarminDailyBody(
            503, '{"available": false, "reason": "sign_in"}'),
        isNull);
  });

  testWidgets('a fetch that throws leaves the screen intact', (tester) async {
    await pump(tester,
        garmin: (date) async => throw Exception('server down'));
    expect(find.byKey(const Key('todayEmpty')), findsOneWidget);
    expect(find.byKey(const Key('garminBurnLine')), findsNothing);
  });

  // A request cut off when the app was left can fail after the one sent on
  // return has answered, and an answer can land after Stop Sharing.
  testWidgets('what comes of an earlier reload changes nothing: the line is '
      'the last one\'s', (tester) async {
    final asked = <Completer<GarminDaily?>>[];
    await pump(tester, garmin: (_) {
      asked.add(Completer<GarminDaily?>());
      return asked.last.future;
    });
    Future<void> reload() =>
        tester.state<TodayScreenState>(find.byType(TodayScreen)).reload();
    Future<void> reply(int to, GarminDaily? daily) async {
      asked[to].complete(daily);
      await tester.pumpAndSettle();
    }

    final burned = await _burn(512)('');
    await reload();
    await reply(1, burned);
    expect(burnLine(tester), contains('512'));
    await reply(0, null);
    expect(burnLine(tester), contains('512'));

    await reload();
    await reload();
    await reply(3, null);
    expect(find.byKey(const Key('garminBurnLine')), findsNothing);
    await reply(2, burned);
    expect(find.byKey(const Key('garminBurnLine')), findsNothing);
  });

  // Settings › Stop Sharing with your own server withdraws its consent and
  // says nothing more is sent there — and every Today reload still POSTed
  // the date with the upload key to the server (review 171, C13). The fetch
  // asks the server only while the server, on its current plan, is a
  // recipient the user allows.
  group('the fetch from your own server', () {
    late List<http.Request> requests;
    late AppSettings s;
    http.Client server() => MockClient((req) async {
          requests.add(req);
          return http.Response(
              jsonEncode({
                'available': true,
                'active_calories': 512,
                'steps': 8000,
                'distance_m': 6200,
                'activity_count': 1,
              }),
              200);
        });

    Future<AppSettings> allowedServer() async {
      SharedPreferences.setMockInitialValues({});
      final app = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: MemoryKeyStore());
      await app.setProvider(AiProvider.server);
      await app.setServerBaseUrl('https://10.0.0.7');
      await app.setServerApiKey('upload-key');
      await app.setAiConsent('server:claude', granted: true);
      return app;
    }

    setUp(() async {
      requests = [];
      s = await allowedServer();
    });

    test('asks for the day while the server is allowed', () async {
      final daily =
          await makeGarminDailyFetch(s, client: server())('2026-11-13');
      expect(daily?.activeCalories, 512);
      final req = requests.single;
      expect(req.url.toString(), 'https://10.0.0.7/api/garmin_daily');
      expect(req.headers['X-API-Key'], 'upload-key');
      expect(jsonDecode(req.body), {'date': '2026-11-13'});
    });

    // Owner decision 2026-11-13: a plain http:// address gets nothing
    // while the https switch is on (the request carries the upload key).
    test('asks nothing of a plain http:// address (https switch on)',
        () async {
      debugRequireHttpsServerOverride = true;
      addTearDown(() => debugRequireHttpsServerOverride = null);
      for (final url in ['http://10.0.0.7', 'HTTP://h.example:5000', 'h.example']) {
        await s.setServerBaseUrl(url);
        expect(await makeGarminDailyFetch(s, client: server())('2026-11-13'),
            isNull,
            reason: url);
      }
      expect(requests, isEmpty);
    });

    // Review of the settings lane (P6): an address no request can be built
    // on (serverAddressUnusable: a query or a fragment swallows the
    // /api/garmin_daily appended to it, or it does not parse), saved by an
    // older app. The address field refuses it now and ServerAnalyzer sends
    // nothing there, but the fetch asked the server's root, with the date
    // and the upload key.
    test('asks nothing of an address no request can be built on', () async {
      for (final url in [
        'https://10.0.0.7/?',
        'https://10.0.0.7/?x=1',
        'https://10.0.0.7#top',
        'https://10.0.0.7:5OOO',
      ]) {
        expect(serverAddressUnusable(url), isTrue, reason: url);
        await s.setServerBaseUrl(url);
        expect(await makeGarminDailyFetch(s, client: server())('2026-11-13'),
            isNull,
            reason: url);
      }
      expect(requests, isEmpty);
      // A path is left alone (a path-prefixed proxy), as for the analyzer.
      await s.setServerBaseUrl('https://10.0.0.7/chop');
      expect(await makeGarminDailyFetch(s, client: server())('2026-11-13'),
          isNotNull);
      expect(requests.single.url.toString(),
          'https://10.0.0.7/chop/api/garmin_daily');
    });

    test('asks a plain http:// address with the https switch off', () async {
      debugRequireHttpsServerOverride = false;
      addTearDown(() => debugRequireHttpsServerOverride = null);
      await s.setServerBaseUrl('http://10.0.0.7');
      expect(await makeGarminDailyFetch(s, client: server())('2026-11-13'),
          isNotNull);
      expect(requests.single.url.toString(),
          'http://10.0.0.7/api/garmin_daily');
    });

    test('asks nothing once sharing with the server is stopped', () async {
      final fetch = makeGarminDailyFetch(s, client: server());
      // What Settings › Stop Sharing does: the current route is withdrawn.
      await s.setAiConsent(s.activeAiConsentRoute, granted: false);
      expect(await fetch('2026-11-13'), isNull);
      // Nor after a switch to another provider.
      await s.setProvider(AiProvider.gemini);
      expect(await fetch('2026-11-13'), isNull);
      expect(requests, isEmpty);
    });

    test('nor while the plan it would serve is not allowed', () async {
      // Switched to GLM with Watch Camera Roll off: nothing asked yet.
      await s.setServerBackend('glm');
      expect(await makeGarminDailyFetch(s, client: server())('2026-11-13'),
          isNull);
      expect(requests, isEmpty);
    });

    test('another provider in use with the server still allowed: asked as '
        'before (PRIVACY.md: while the address is set)', () async {
      await s.setProvider(AiProvider.gemini);
      expect(await makeGarminDailyFetch(s, client: server())('2026-11-13'),
          isNotNull);
      expect(requests, hasLength(1));
    });

    testWidgets('Today: a reload after Stop Sharing sends nothing and drops '
        'the line', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      late AppSettings app;
      await tester.runAsync(() async => app = await allowedServer());
      await tester.pumpWidget(MaterialApp(
          supportedLocales: const [Locale('en', 'US')],
          home: Scaffold(
              body: TodayScreen(
                  dao: FakeDao(),
                  garminDaily: makeGarminDailyFetch(app, client: server())))));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('garminBurnLine')), findsOneWidget);
      expect(requests, hasLength(1));

      await tester.runAsync(
          () => app.setAiConsent(app.activeAiConsentRoute, granted: false));
      await tester.state<TodayScreenState>(find.byType(TodayScreen)).reload();
      await tester.pumpAndSettle();
      expect(requests, hasLength(1), reason: 'no date, no upload key');
      expect(find.byKey(const Key('garminBurnLine')), findsNothing);
    });

    // Today asks at every reload: a meal opened and closed, a tab, a meal
    // saved, a return to the app. The server repeats its answer for ten
    // minutes, so nearly every one of those requests woke the network for
    // numbers the app had just shown.
    group('and remembers the answer:', () {
      const day = '2026-11-13';
      late DateTime at;
      late FutureOr<http.Response> Function() reply;
      late GarminDailyFetch fetch;

      http.Response burned(num kcal) => http.Response(
          jsonEncode({
            'available': true,
            'active_calories': kcal,
            'steps': 8000,
            'distance_m': 6200,
            'activity_count': 1,
          }),
          200);

      GarminDailyFetch newFetch() => makeGarminDailyFetch(s,
          clock: () => at,
          client: MockClient((req) async {
            requests.add(req);
            return reply();
          }));

      Future<double?> kcal([String date = day]) async =>
          (await fetch(date))?.activeCalories;

      setUp(() {
        at = DateTime(2026, 11, 13, 12);
        reply = () => burned(512);
        fetch = newFetch();
      });

      test('for ten minutes nothing more is sent, then it asks again',
          () async {
        expect(await kcal(), 512);
        reply = () => burned(640);
        for (final passed in const [
          Duration.zero,
          Duration(minutes: 1),
          Duration(minutes: 8, seconds: 59),
        ]) {
          at = at.add(passed);
          expect(await kcal(), 512);
        }
        expect(requests, hasLength(1));

        at = at.add(const Duration(seconds: 1));
        expect(await kcal(), 640);
        expect(requests, hasLength(2));
      });

      test('a server that has no numbers for the day is asked as rarely',
          () async {
        for (final reason in ['not_configured', 'no_data']) {
          requests.clear();
          fetch = newFetch();
          reply = () => http.Response(
              jsonEncode({'available': false, 'reason': reason}), 200);
          expect(await kcal(), isNull);
          at = at.add(const Duration(minutes: 9, seconds: 59));
          expect(await kcal(), isNull);
          expect(requests, hasLength(1), reason: reason);
          at = at.add(const Duration(seconds: 1));
          reply = () => burned(512);
          expect(await kcal(), 512, reason: reason);
        }
      });

      test('a request that failed is tried again after a minute', () async {
        final failures = <String, http.Response Function()>{
          'no connection': () => throw http.ClientException('offline'),
          'a server error': () => http.Response('oops', 500),
          'a wrong key': () => http.Response('{"error":"Unauthorized"}', 401),
          'a proxy that says so in JSON': () =>
              http.Response('{"available":false}', 503),
          'a Wi-Fi sign-in page': () => http.Response('<html></html>', 200),
          'another JSON answer': () => http.Response('{"ok":true}', 200),
          'a list': () => http.Response('[]', 200),
        };
        for (final MapEntry(key: what, value: failure) in failures.entries) {
          requests.clear();
          fetch = newFetch();
          reply = failure;
          expect(await kcal(), isNull, reason: what);
          reply = () => burned(512);
          at = at.add(const Duration(seconds: 59));
          expect(await kcal(), isNull, reason: what);
          expect(requests, hasLength(1), reason: what);
          at = at.add(const Duration(seconds: 1));
          expect(await kcal(), 512, reason: what);
          expect(requests, hasLength(2), reason: what);
        }
      });

      test('a call while the first one waits gets its answer', () async {
        final server = Completer<http.Response>();
        reply = () => server.future;
        final first = kcal();
        await pumpEventQueue();
        at = at.add(const Duration(seconds: 7));
        final second = kcal();
        await pumpEventQueue();
        server.complete(burned(512));
        expect(await first, 512);
        expect(await second, 512);
        expect(requests, hasLength(1));

        // And its failure, when that is what comes of it.
        fetch = newFetch();
        final offline = Completer<http.Response>();
        reply = () => offline.future;
        final both = [kcal(), kcal()];
        await pumpEventQueue();
        offline.completeError(http.ClientException('offline'));
        expect(await Future.wait(both), [null, null]);
        expect(requests, hasLength(2));
      });

      // A first answer can take longer than the 8 seconds it is waited for:
      // the server signs in to Garmin for it. It finishes all the same, and
      // has the answer ready from then on.
      testWidgets('a server too slow for the first request is asked again at '
          'the next reload', (tester) async {
        reply = () => Completer<http.Response>().future;
        final slow = kcal();
        // A timer counts whole milliseconds and can fire one early.
        at = at.add(const Duration(milliseconds: 7999));
        await tester.pump(const Duration(seconds: 8));
        expect(await slow, isNull);

        at = at.add(const Duration(seconds: 1));
        reply = () => burned(512);
        expect(await kcal(), 512);
        expect(requests, hasLength(2));
      });

      // The phone stopped the app a moment after Today had asked, and the
      // connection is gone by the time the user is back. The app hears of
      // that before Today reloads, or after.
      for (final reloadFirst in [true, false]) {
        test('one cut off when the app was left is sent again on return '
            '(${reloadFirst ? 'still out' : 'failed'} by then)', () async {
          final cutOff = Completer<http.Response>();
          void cut() => cutOff
              .completeError(http.ClientException('Connection closed'));
          reply = () => cutOff.future;
          final before = kcal();
          await pumpEventQueue();
          at = at.add(const Duration(seconds: 30));
          if (!reloadFirst) cut();
          await pumpEventQueue();
          reply = () => burned(512);
          final back = kcal();
          await pumpEventQueue();
          if (reloadFirst) cut();
          expect(await back, 512);
          expect(await before, isNull);
          expect(requests, hasLength(2));

          // Its failure does not take the answer's place.
          at = at.add(const Duration(minutes: 9));
          expect(await kcal(), 512);
          expect(requests, hasLength(2));
        });
      }

      test('another day is asked for at once', () async {
        expect(await kcal(), 512);
        reply = () => burned(3);
        expect(await kcal('2026-11-14'), 3);
        expect([for (final r in requests) jsonDecode(r.body)['date']],
            [day, '2026-11-14']);
      });

      test('and so is everything after the clock was set back', () async {
        expect(await kcal(), 512);
        reply = () => burned(640);
        at = at.subtract(const Duration(minutes: 1));
        expect(await kcal(), 640);
      });

      test('where nothing may be asked, nothing is shown and nothing is '
          'kept', () async {
        addTearDown(() => debugMainlandEditionOverride = null);
        for (final (why, refuse, allow) in [
          (
            'Stop Sharing',
            () => s.setAiConsent('server:claude', granted: false),
            () => s.setAiConsent('server:claude', granted: true),
          ),
          (
            'a plan not allowed',
            () => s.setServerBackend('glm'),
            () => s.setServerBackend('claude'),
          ),
          (
            'no address',
            () => s.setServerBaseUrl(''),
            () => s.setServerBaseUrl('https://10.0.0.7'),
          ),
          (
            'an address no request can be built on',
            () => s.setServerBaseUrl('https://10.0.0.7/?'),
            () => s.setServerBaseUrl('https://10.0.0.7'),
          ),
          (
            'no key',
            () => s.setServerApiKey(''),
            () => s.setServerApiKey('upload-key'),
          ),
          (
            'the mainland edition, which has no own server',
            () async => debugMainlandEditionOverride = true,
            () async => debugMainlandEditionOverride = null,
          ),
        ]) {
          reply = () => burned(512);
          expect(await kcal(), 512, reason: why);
          requests.clear();
          await refuse();
          expect(await kcal(), isNull, reason: why);
          expect(requests, isEmpty, reason: why);
          await allow();
          reply = () => burned(640);
          expect(await kcal(), 640, reason: why);
          fetch = newFetch();
        }
      });

      test('another server is asked at once, and only with its own key',
          () async {
        expect(await kcal(), 512);
        reply = () => burned(200);
        await s.setServerBaseUrl('https://10.0.0.8');
        expect(await kcal(), isNull,
            reason: 'the key was saved for the first server');
        expect(requests, hasLength(1));
        // Settings › Your own server › Use this key.
        await s.bindServerKeyToAddress();
        expect(await kcal(), 200);
        expect(requests.last.url.host, '10.0.0.8');
        expect(requests, hasLength(2));
      });

      test('and so is another one at the same host, which has the same key',
          () async {
        expect(await kcal(), 512);
        reply = () => burned(200);
        await s.setServerBaseUrl('https://10.0.0.7:8443');
        expect(await kcal(), 200);
        expect(requests.last.url.port, 8443);
      });

      test('nor are the first server\'s numbers shown while its key is '
          'another\'s', () async {
        expect(await kcal(), 512);
        await s.setServerBaseUrl('https://10.0.0.8');
        await s.bindServerKeyToAddress();
        await s.setServerBaseUrl('https://10.0.0.7');
        expect(await kcal(), isNull);
        expect(requests, hasLength(1));
      });

      test('a corrected key is tried at once', () async {
        reply = () => http.Response('{"error":"Unauthorized"}', 401);
        expect(await kcal(), isNull);
        reply = () => burned(512);
        await s.setServerApiKey('the right key');
        expect(await kcal(), 512);
        expect(requests.last.headers['X-API-Key'], 'the right key');
      });

      testWidgets('Today: reloads keep the line and send nothing more',
          (tester) async {
        tester.view.physicalSize = const Size(800, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
            supportedLocales: const [Locale('en', 'US')],
            home: Scaffold(
                body: TodayScreen(dao: FakeDao(), garminDaily: fetch))));
        await tester.pumpAndSettle();
        for (var i = 0; i < 5; i++) {
          await tester
              .state<TodayScreenState>(find.byType(TodayScreen))
              .reload();
          await tester.pump();
          expect(burnLine(tester), contains('512'));
        }
        expect(requests, hasLength(1));
      });
    });
  });

  group('parseGarminDailyBody', () {
    test('maps a full reply', () {
      final d = parseGarminDailyBody(200,
          '{"available":true,"active_calories":512.5,"steps":8000,'
          '"distance_m":6200,"activity_count":2}')!;
      expect(d.activeCalories, 512.5);
      expect(d.steps, 8000);
      expect(d.activityCount, 2);
    });

    test('anything not 200+available is null, never a throw', () {
      expect(parseGarminDailyBody(200, '{"available":false}'), isNull);
      expect(parseGarminDailyBody(401, '{"error":"Unauthorized"}'), isNull);
      expect(parseGarminDailyBody(200, 'not json at all'), isNull);
      expect(parseGarminDailyBody(200, '[]'), isNull);
      expect(
          parseGarminDailyBody(
              200, '{"available":true,"active_calories":"junk"}'),
          isNotNull,
          reason: 'junk numerics coerce to 0, the line simply stays hidden');
    });
  });
}
