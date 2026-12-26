// A reply of an AI service or of the own server is read up to a limit that
// counts unpacked bytes: 400 KB of gzip can unpack to 400 MB, and all of it
// was held in memory before anything looked at it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart';
import 'package:calorie_tracker/services/assist/clients/responses_lookup_client.dart';
import 'package:calorie_tracker/services/assist/clients/server_lookup_client.dart';
import 'package:calorie_tracker/services/garmin_client.dart';
import 'package:calorie_tracker/services/http_reply.dart';
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../analyzer/gemini_analyzer_test.dart'
    show foodJson, freshSettings, geminiOk;
import '../analyzer/provider_analyzers_test.dart' show settingsWith;
import '../analyzer/server_analyzer_test.dart' show serverSettings;
import '../assist/clients/support.dart'
    show ScriptedClient, bigMacRequest, fixtureText, mcdDomains;
import '../support/source_code.dart';
import '../ui/fakes.dart' show FakeAnalyzer, FakeSettings;

/// A client whose every answer is [body], as good as it is but with more
/// spaces behind it than a reply may have. [asked] counts the requests.
http.Client _tooLarge(String body, {int status = 200, List<Uri>? asked}) =>
    MockClient((req) async {
      asked?.add(req.url);
      return http.Response(body + ' ' * kMaxReplyBytes, status);
    });

void main() {
  group('readReply', () {
    http.StreamedResponse reply(Stream<List<int>> body, {int status = 200}) =>
        http.StreamedResponse(
          body,
          status,
          headers: {'content-type': 'application/json'},
          reasonPhrase: 'said',
        );

    test('a reply up to the limit is read whole', () async {
      final chunk = Uint8List(kMaxReplyBytes ~/ 4)..fillRange(0, 10, 65);
      final r = await readReply(
        reply(Stream.fromIterable(List.filled(4, chunk))),
      );
      expect(r.bodyBytes.length, kMaxReplyBytes);
      expect(r.bodyBytes.take(11), [...List.filled(10, 65), 0]);
      expect(r.statusCode, 200);
      expect(r.headers['content-type'], 'application/json');
      expect(r.reasonPhrase, 'said');
      expect((await readReply(reply(const Stream.empty()))).bodyBytes, isEmpty);
    });

    test('past the limit the connection is dropped, and the reply has its '
        'status and no answer in it', () async {
      final chunk = Uint8List(1024 * 1024);
      var sent = 0;
      Stream<List<int>> body() async* {
        while (sent < 4 * kMaxReplyBytes) {
          sent += chunk.length;
          yield chunk;
        }
      }

      final r = await readReply(reply(body(), status: 503));
      expect(r.statusCode, 503);
      expect(jsonDecode(r.body), isNull);
      expect(sent, kMaxReplyBytes + chunk.length);
    });

    test('a gzip reply is counted unpacked', () async {
      // The widget test below has every real request answered with a 400.
      final faked = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = faked);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        final size = int.parse(req.uri.queryParameters['size']!);
        final packed = gzip.encode(Uint8List(size));
        expect(packed.length, lessThan(20 * 1024));
        req.response
          ..headers.set('content-encoding', 'gzip')
          ..contentLength = packed.length
          ..add(packed);
        // The reader hangs up on the large one.
        unawaited(req.response.close().then((_) {}, onError: (_) {}));
      });
      final client = http.Client();
      addTearDown(client.close);
      Future<http.Response> ask(int size) => client
          .send(
            http.Request(
              'GET',
              Uri.parse('http://127.0.0.1:${server.port}/?size=$size'),
            ),
          )
          .then(readReply);
      expect((await ask(kMaxReplyBytes)).bodyBytes.length, kMaxReplyBytes);
      final large = await ask(2 * kMaxReplyBytes);
      expect(large.statusCode, 200);
      expect(jsonDecode(large.body), isNull);
    });

    test(
      'a connection that breaks, or a body that stalls, fails as before',
      () {
        expect(
          readReply(reply(Stream.error(http.ClientException('dropped')))),
          throwsA(isA<http.ClientException>()),
        );
        final stalled = StreamController<List<int>>()..add([1, 2, 3]);
        addTearDown(stalled.close);
        expect(
          readReply(
            reply(stalled.stream),
          ).timeout(const Duration(milliseconds: 20)),
          throwsA(isA<TimeoutException>()),
        );
      },
    );
  });

  group('a reply over the limit is one of the wrong shape', () {
    final photo = Uint8List.fromList(List.filled(64, 7));
    Future<Uint8List?> asIs(Uint8List b) async => b;
    Future<void> noWait(Duration _) async {}

    String chat(String text) => jsonEncode({
      'choices': [
        {
          'message': {'role': 'assistant', 'content': text},
        },
      ],
    });

    test('a photo: no numbers, and it is not sent again', () async {
      final openai = await settingsWith();
      final gemini = await freshSettings();
      final server = await serverSettings(allowed: true);
      for (final (name, make)
          in <(String, AnalyzerService Function(http.Client))>[
            (
              'OpenAI',
              (c) => OpenAiAnalyzer(
                openai,
                client: c,
                normalizer: asIs,
                sleep: noWait,
              ),
            ),
            (
              'Gemini',
              (c) => GeminiAnalyzer(
                gemini,
                client: c,
                normalizer: asIs,
                sleep: noWait,
              ),
            ),
            (
              'own server',
              (c) => ServerAnalyzer(
                server,
                client: c,
                normalizer: asIs,
                sleep: noWait,
              ),
            ),
          ]) {
        final body = switch (name) {
          'OpenAI' => chat(foodJson),
          'Gemini' => geminiOk(foodJson),
          _ => '{"ok": true, "analyzed_by": "claude", "analysis": $foodJson}',
        };
        final good = make(MockClient((_) async => http.Response(body, 200)));
        expect((await good.analyzePhoto(photo)).isFood, isTrue, reason: name);
        final asked = <Uri>[];
        final out = await make(
          _tooLarge(body, asked: asked),
        ).analyzePhoto(photo);
        expect(out.analysis, isNull, reason: name);
        expect(out.error, isNotNull, reason: name);
        expect(out.retryable, isFalse, reason: name);
        expect(asked, hasLength(1), reason: name);
        // Its status still counts: a service in trouble is asked again.
        asked.clear();
        final busy = await make(
          _tooLarge(body, status: 502, asked: asked),
        ).analyzePhoto(photo);
        expect(busy.retryable, isTrue, reason: name);
        expect(asked.length, greaterThan(1), reason: name);
      }
    });

    test("the own server's other answers", () async {
      final s = await serverSettings(allowed: true);
      ServerAnalyzer at(Object body) => ServerAnalyzer(
        s,
        client: _tooLarge(jsonEncode(body)),
        normalizer: asIs,
        sleep: noWait,
      );
      final leftover = at({
        'ok': true,
        'analyzed_by': 'claude',
        'leftover': {'same_meal': true},
      });
      expect(await leftover.leftoverIntent(photo, '{}'), isNull);
      final start = at({'ok': true, 'url': 'https://claude.ai/oauth/x'});
      expect(await start.startClaudeAuth(), (
        url: null,
        error: 'Server answered HTTP 200.',
      ));
      final check = at({
        'ok': true,
        'claude_login': 'token',
        'features': {'restaurant_lookup': true},
      });
      expect(await check.serverLoginState(), isNull);
      expect(await check.serverFeatures(), isNull);
    });

    test('Garmin: no line on Today', () async {
      final s = await serverSettings(allowed: true);
      const body = '{"available": true, "active_calories": 512}';
      final good = MockClient((_) async => http.Response(body, 200));
      expect(
        await makeGarminDailyFetch(s, client: good)('2026-11-13'),
        isNotNull,
      );
      expect(
        await makeGarminDailyFetch(s, client: _tooLarge(body))('2026-11-13'),
        isNull,
      );
    });

    test('a restaurant lookup, from a provider and from the server', () async {
      final found = fixtureText('openai_found.json');
      OpenAiLookupClient openai(http.Client c) =>
          OpenAiLookupClient(apiKey: () => 'test-key', client: c);
      final good = ScriptedClient([(_) => http.Response(found, 200)]);
      expect(
        (await openai(
          good.client,
        ).submit(bigMacRequest, chainDomains: mcdDomains)).kind,
        LookupOutcomeKind.done,
      );
      // The search was paid: it is counted, and not made again.
      final out = await openai(_tooLarge(found)).submit(bigMacRequest);
      expect(out.failure?.code, LookupFailureCode.malformedReply);
      expect(out.failure?.transient, isFalse);
      expect(out.cost.usd, greaterThan(0));

      final s = await serverSettings(allowed: true);
      const job = '{"state": "queued", "job_id": "job_abcdefgh01"}';
      Future<LookupOutcome> ask(http.Client c) {
        final server = ServerLookupClient(s, client: c);
        return server.submit(
          bigMacRequest,
          expectedRecipientStamp: server.lookupSupport().recipientStamp,
        );
      }

      expect(
        (await ask(MockClient((_) async => http.Response(job, 202)))).kind,
        LookupOutcomeKind.pending,
      );
      final queued = await ask(_tooLarge(job, status: 202));
      expect(queued.failure?.code, LookupFailureCode.malformedReply);
      expect(queued.failure?.transient, isFalse);
    });
  });

  // No widget here: testWidgets has the clock that can be turned forward.
  testWidgets('a body that stalls ends every call at its time limit', (
    tester,
  ) async {
    final client = MockClient.streaming(
      (_, _) async =>
          http.StreamedResponse(StreamController<List<int>>().stream, 200),
    );
    final photo = Uint8List.fromList(List.filled(64, 7));
    final openai = OpenAiAnalyzer(
      await settingsWith(),
      client: client,
      normalizer: (b) async => b,
      sleep: (_) async {},
    );
    final gemini = GeminiAnalyzer(
      await freshSettings(),
      client: client,
      normalizer: (b) async => b,
      sleep: (_) async {},
    );
    final s = await serverSettings(allowed: true);
    final server = ServerAnalyzer(
      s,
      client: client,
      normalizer: (b) async => b,
      sleep: (_) async {},
    );
    final serverLookup = ServerLookupClient(s, client: client);
    final running = <String, Future<Object?>>{
      'photo, OpenAI': openai.analyzePhoto(photo),
      'photo, Gemini': gemini.analyzePhoto(photo),
      'photo, own server': server.analyzePhoto(photo),
      'leftover photo': server.leftoverIntent(photo, '{}'),
      'Connect Claude, start': server.startClaudeAuth(),
      'Connect Claude, code': server.completeClaudeAuth('code'),
      'sign-in state': server.serverLoginState(),
      'features': server.serverFeatures(),
      'upload key': server.validateKey('upload-key'),
      'Garmin': makeGarminDailyFetch(s, client: client)('2026-11-13'),
      'lookup, OpenAI': OpenAiLookupClient(
        apiKey: () => 'test-key',
        client: client,
      ).submit(bigMacRequest),
      'lookup, own server': serverLookup.submit(
        bigMacRequest,
        expectedRecipientStamp: serverLookup.lookupSupport().recipientStamp,
      ),
      'connection test': ProviderDiagnostics(
        settings: FakeSettings(),
        analyzer: FakeAnalyzer(),
        l10n: AppLocalizationsEn(),
        client: client,
        testImage: () => photo,
      ).run().toList(),
    };
    final waiting = {...running.keys};
    running.forEach((name, call) => call.then((_) => waiting.remove(name)));
    await tester.pump(const Duration(seconds: 1));
    expect(waiting, running.keys.toSet());
    await tester.pump(const Duration(hours: 1));
    expect(waiting, isEmpty);
  });

  // A new call that reads its reply another way would have no limit.
  test('nothing else in lib reads the reply of a request', () {
    final other = RegExp(
      r'Response\.fromStream|\.bytesToString\(|\.toBytes\(|\bHttpClient\(|'
      r'(?:[cC]lient|\bc|\bhttp)\s*'
      r'\.(?:get|post|put|patch|delete|head|read|readBytes)\(|'
      r'\)\s*\.(?:get|post)\(',
    );
    final root = appRoot().path;
    final found = [
      for (final f in Directory('$root/lib').listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart'))
          for (final m in other.allMatches(codeOf(f.readAsStringSync())))
            '${f.path.substring(root.length + 1)}: '
                '${m[0]!.replaceAll(RegExp(r'\s'), '')}',
    ];
    expect(
        found,
        unorderedEquals([
          // Makes the client with the limit on connecting; reads nothing.
          'lib/services/connect_limit.dart: HttpClient(',
          'lib/services/http_reply.dart: .toBytes(',
        ]));
  });
}
