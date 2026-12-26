// What an answer says about the key, and what it does not: a failure told
// inside a 200, a page in the place of the service's answer, a service that
// is down. And a refused key is remembered, so that the key page can name it.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'server_analyzer_test.dart' show MemoryKeyStore;

const _key = 'EXAMPLEKEY0123456789abcdefghijkl';
const _otherKey = 'EXAMPLEKEY9876543210abcdefghijkl';

Future<void> _saveKey(AppSettings s, AiProvider p, String key) => switch (p) {
      AiProvider.gemini => s.setGeminiApiKey(key),
      AiProvider.openai => s.setOpenaiApiKey(key),
      AiProvider.anthropic => s.setAnthropicApiKey(key),
      AiProvider.qwen => s.setQwenApiKey(key),
      AiProvider.doubao => s.setDoubaoApiKey(key),
      AiProvider.glm => s.setGlmApiKey(key),
      AiProvider.deepseek => s.setDeepseekApiKey(key),
      AiProvider.xai => s.setXaiApiKey(key),
      AiProvider.openrouter => s.setOpenrouterApiKey(key),
      AiProvider.server => throw ArgumentError(p),
    };

Future<AppSettings> _settings(AiProvider p) async {
  SharedPreferences.setMockInitialValues({});
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: MemoryKeyStore());
  await s.setProvider(p);
  await _saveKey(s, p, _key);
  return s;
}

final _direct = [
  for (final p in AiProvider.values)
    if (p != AiProvider.server) p,
];

http.Client _answers(http.Response Function() answer) =>
    MockClient((_) async => answer());

http.Response _json(Object? body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: const {'content-type': 'application/json'});

/// A refused key, as the service says it.
http.Response _refusal(AiProvider p) => _json({
      'error': {
        'code': 401,
        'status': 'UNAUTHENTICATED',
        'message': 'no such key',
      }
    }, 401);

final _photo =
    Uint8List.fromList(img.encodeJpg(img.Image(width: 16, height: 16)));

void main() {
  group('a key check', () {
    test('a failure said inside a 200 is one: a refused key is no good key',
        () async {
      for (final p in _direct) {
        if (p == AiProvider.gemini) continue; // Google sends the status.
        final a = MultiProviderAnalyzer(await _settings(p),
            client: _answers(() => _json({
                  'error': {'code': 401, 'message': 'User not found.'}
                })));
        expect((await a.probeKey(_key)).result, KeyProbeResult.rejected,
            reason: p.name);
        expect(await a.validateKey(_key), isNotNull, reason: p.name);
      }
    });

    test('a 200 that is no answer of the service proves no key', () async {
      for (final p in _direct) {
        if (p == AiProvider.gemini) continue;
        for (final body in <Object?>[null, const []]) {
          final a = MultiProviderAnalyzer(await _settings(p),
              client: _answers(() => _json(body)));
          expect((await a.probeKey(_key)).result, KeyProbeResult.rateLimited,
              reason: '${p.name}: $body');
        }
      }
    });

    test('a service that is down is told from a connection that is', () async {
      for (final p in _direct) {
        Future<bool> down(http.Response Function() answer) async {
          final a = MultiProviderAnalyzer(await _settings(p),
              client: _answers(answer));
          final probe = await a.probeKey(_key);
          expect(probe.result, KeyProbeResult.rateLimited, reason: p.name);
          return probe.serviceDown;
        }

        for (final status in const [500, 502, 503, 529]) {
          expect(
              await down(() => _json({
                    'error': {'code': status, 'message': 'overloaded'}
                  }, status)),
              isTrue,
              reason: '${p.name} $status');
        }
        expect(await down(() => throw http.ClientException('no route')),
            isFalse, reason: p.name);
        // A Wi-Fi that asks for its sign-in, and its page.
        expect(await down(() => http.Response('<html>', 511)), isFalse,
            reason: p.name);
        expect(await down(() => http.Response('<html>', 200)), isFalse,
            reason: p.name);
      }
    });
  });

  test('a sign-in page in the place of the answer keeps the photo, and says '
      'nothing about the model', () async {
    for (final p in _direct) {
      for (final answer in [
        http.Response('<html>Sign in</html>', 404),
        // Such pages often begin with empty lines.
        http.Response('\r\n\n<!DOCTYPE html>Sign in', 404),
        http.Response('', 204),
        http.Response('', 302, headers: const {'location': 'http://portal/'}),
      ]) {
        final s = await _settings(p);
        final a = MultiProviderAnalyzer(s, client: _answers(() => answer));
        final out = await a.analyzePhoto(_photo);
        expect(out.retryable, isTrue, reason: '${p.name} ${answer.statusCode}');
        expect(classifyAnalysisError(out.error), AnalysisErrorKind.network,
            reason: '${p.name} ${answer.statusCode}');
        expect((await a.probeKey(_key)).result, KeyProbeResult.rateLimited,
            reason: '${p.name} ${answer.statusCode}');
      }
    }
  });

  test('Claude: an answer without a word gets one more try', () async {
    var calls = 0;
    final a = AnthropicAnalyzer(await _settings(AiProvider.anthropic),
        client: MockClient((_) async {
          calls++;
          return _json({
            'content': calls == 1
                ? const []
                : const [
                    {
                      'type': 'text',
                      'text': '{"is_food": true, "meal_description": "Rice", '
                          '"total_calories": 200, "food_items": []}',
                    }
                  ],
            'stop_reason': 'end_turn',
          });
        }),
        sleep: (_) async {},
        normalizer: (b) async => b);
    final out = await a.analyzePhoto(_photo);
    expect(calls, 2);
    expect(out.analysis?['total_calories'], 200);
  });

  group('a refused key is remembered', () {
    test('after a photo, words and a check, also at the next start',
        () async {
      for (final p in _direct) {
        for (final ask in <Future<void> Function(MultiProviderAnalyzer)>[
          (a) => a.analyzePhoto(_photo),
          (a) => a.textIntentOutcome('two eggs'),
          (a) => a.probeKey(_key),
        ]) {
          final s = await _settings(p);
          expect(s.activeKeyRefused, isFalse);
          await ask(MultiProviderAnalyzer(s, client: _answers(() => _refusal(p))));
          expect(s.activeKeyRefused, isTrue, reason: p.name);

          final prefs = await SharedPreferences.getInstance();
          expect(
              [for (final k in prefs.getKeys()) '${prefs.get(k)}'].join('\n'),
              isNot(contains(_key)));
          final keys = MemoryKeyStore();
          final again = await AppSettings.load(prefs: prefs, keyStore: keys);
          expect(again.activeKeyRefused, isTrue);
        }
      }
    });

    test('until another key is saved, or the service takes it', () async {
      final s = await _settings(AiProvider.deepseek);
      var refuse = true;
      final a = MultiProviderAnalyzer(s,
          client: _answers(() =>
              refuse ? _refusal(AiProvider.deepseek) : _json(const {})));
      await a.probeKey(_key);
      expect(s.activeKeyRefused, isTrue);

      // It is about this service's key alone.
      await s.setProvider(AiProvider.qwen);
      expect(s.activeKeyRefused, isFalse);
      await s.setProvider(AiProvider.deepseek);
      expect(s.activeKeyRefused, isTrue);

      // The same key saved again is the same key; another one is not.
      await s.setDeepseekApiKey(_key);
      expect(s.activeKeyRefused, isTrue);
      await s.setDeepseekApiKey(_otherKey);
      expect(s.activeKeyRefused, isFalse);

      await a.probeKey(_otherKey);
      expect(s.activeKeyRefused, isTrue);
      refuse = false;
      await a.probeKey(_otherKey);
      expect(s.activeKeyRefused, isFalse);
    });

    test('not when the key was replaced while the request ran', () async {
      final s = await _settings(AiProvider.openai);
      final a = MultiProviderAnalyzer(s, client: MockClient((_) async {
        await s.setOpenaiApiKey(_otherKey);
        return _refusal(AiProvider.openai);
      }));
      await a.textIntentOutcome('two eggs');
      expect(s.activeKeyRefused, isFalse);
    });

    test('not by a background run that still has the key before', () async {
      final behind = await _settings(AiProvider.openai);
      final open = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: MemoryKeyStore());
      await open.setOpenaiApiKey(_otherKey);
      await MultiProviderAnalyzer(behind,
              client: _answers(() => _refusal(AiProvider.openai)))
          .textIntentOutcome('two eggs');
      expect(open.activeKeyRefused, isFalse);
    });

    test('and forgotten with the pause of the scan once words are answered',
        () async {
      final s = await _settings(AiProvider.deepseek);
      await s.blockAutomaticAnalysis('rejectedKey');
      expect(s.activeKeyRefused, isTrue);
      final out = await MultiProviderAnalyzer(s,
          client: _answers(() => _json({
                'choices': [
                  {
                    'message': {'content': '{"meals": []}'},
                    'finish_reason': 'stop',
                  }
                ],
              }))).textIntentOutcome('two eggs');
      expect(out.json, isNotNull);
      expect(s.isAnalysisBlocked, isFalse);
      expect(s.activeKeyRefused, isFalse);
    });

    test('no other failure is one', () async {
      for (final status in const [402, 404, 429, 500]) {
        final s = await _settings(AiProvider.openrouter);
        await MultiProviderAnalyzer(s,
                client: _answers(() => _json({
                      'error': {'code': status, 'message': 'no'}
                    }, status)))
            .probeKey(_key);
        expect(s.activeKeyRefused, isFalse, reason: '$status');
      }
    });
  });
}
