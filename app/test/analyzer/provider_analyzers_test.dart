// OpenAI + Anthropic backends and the per-call provider delegation.
// Mirrors gemini_analyzer_test's harness style: MockClient, injected
// settings via SharedPreferences mock + in-memory keystore, no platform
// channels, no live calls.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/silent_client.dart';
import '../ui/fakes.dart' show FakeDao;

class MemKeys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

Future<AppSettings> settingsWith({
  String provider = 'openai',
  String? openaiKey = 'sk-oa',
  String? anthropicKey = 'sk-an',
  String? geminiKey,
  String? qwenKey,
  String? doubaoKey,
  String? glmKey,
}) async {
  SharedPreferences.setMockInitialValues({'settings.provider': provider});
  final prefs = await SharedPreferences.getInstance();
  final keys = MemKeys();
  if (openaiKey != null) keys.data['openai_api_key'] = openaiKey;
  if (anthropicKey != null) keys.data['anthropic_api_key'] = anthropicKey;
  if (geminiKey != null) keys.data['gemini_api_key'] = geminiKey;
  if (qwenKey != null) keys.data['qwen_api_key'] = qwenKey;
  if (doubaoKey != null) keys.data['doubao_api_key'] = doubaoKey;
  if (glmKey != null) keys.data['glm_api_key'] = glmKey;
  return AppSettings.load(prefs: prefs, keyStore: keys);
}

http.Response _openaiOk(String text) => http.Response(
    jsonEncode({
      'choices': [
        {
          'message': {'role': 'assistant', 'content': text}
        }
      ]
    }),
    200);

http.Response _anthropicOk(String text) => http.Response(
    jsonEncode({
      'content': [
        {'type': 'text', 'text': text}
      ]
    }),
    200);

/// [OpenAiAnalyzer] with a deadline a test can wait out.
class _ShortDeadlineOpenAi extends OpenAiAnalyzer {
  _ShortDeadlineOpenAi(super.settings,
      {super.client, super.sleep, super.normalizer});

  @override
  Duration get deadline => const Duration(milliseconds: 50);
}

const _foodJson =
    '{"is_food": true, "meal_description": "Noodles", "total_calories": 500,'
    ' "food_items": [{"name": "Noodles", "estimated_calories": 500}]}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final photo = Uint8List.fromList(List.filled(64, 7));

  group('OpenAiAnalyzer', () {
    test('vision request shape: bearer auth, data-URI image, json mode',
        () async {
      final s = await settingsWith();
      final requests = <http.Request>[];
      final a = OpenAiAnalyzer(s,
          client: MockClient((r) async {
            requests.add(r);
            return _openaiOk(_foodJson);
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.isFood, isTrue);
      expect(out.analysis!['total_calories'], 500);
      final req = requests.single;
      expect(req.url.toString(),
          'https://api.openai.com/v1/chat/completions');
      expect(req.headers['Authorization'], 'Bearer sk-oa');
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['model'], AppSettings.defaultOpenaiModel);
      expect(body['response_format'], {'type': 'json_object'});
      // max_tokens is REJECTED (400) by o-series/gpt-5 models; the newer
      // name is accepted across all current chat-completions models.
      expect(body.containsKey('max_tokens'), isFalse);
      expect(body['max_completion_tokens'], isA<int>());
      final content = ((body['messages'] as List).first
          as Map<String, dynamic>)['content'] as List;
      expect(
          (content[1] as Map)['image_url']['url'],
          startsWith('data:image/jpeg;base64,'));
    });

    test('429 exhausts retryless and reports RETRYABLE (release-not-burn)',
        () async {
      final s = await settingsWith();
      final a = OpenAiAnalyzer(s,
          client: MockClient((r) async => http.Response('{"error":{}}', 429)),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.analysis, isNull);
      expect(out.retryable, isTrue);
    });

    test('a service that names its time (Retry-After, in seconds) is taken '
        'at its word; other forms say nothing', () async {
      final s = await settingsWith();
      for (final (status, header, named) in const [
        (429, '900', Duration(minutes: 15)),
        (529, ' 20 ', Duration(seconds: 20)),
        (503, null, null),
        (503, '0', null),
        (429, '-5', null),
        (429, 'Fri, 31 Dec 1999 23:59:59 GMT', null),
      ]) {
        final a = OpenAiAnalyzer(s,
            client: MockClient((r) async => http.Response(
                '{"error":{}}', status,
                headers: {'retry-after': ?header})),
            sleep: (_) async {},
            normalizer: (b) async => b);
        final out = await a.analyzePhoto(photo);
        expect(out.retryable, isTrue);
        expect(out.retryAfter, named, reason: '$status $header');
      }
    });

    group('a Hong Kong VPN exit (403 unsupported_country_region_territory)',
        () {
      // OpenAI's documented region refusal. Mapped to 'key rejected', it
      // told the user every ten minutes to fix a key that works.
      const regionBody = '{"error": {"code": '
          '"unsupported_country_region_territory", "message": "Country, '
          'region, or territory not supported", "param": null, "type": '
          '"request_forbidden"}}';

      test('is a retryable region block, one call, no sleeps, and the zh '
          'line names OpenAI and the VPN', () async {
        final s = await settingsWith();
        var calls = 0;
        final sleeps = <Duration>[];
        final a = OpenAiAnalyzer(s,
            client: MockClient((r) async {
              calls++;
              return http.Response(regionBody, 403);
            }),
            sleep: (d) async => sleeps.add(d),
            normalizer: (b) async => b);
        final out = await a.analyzePhoto(photo);
        expect(out.retryable, isTrue);
        expect(calls, 1);
        expect(sleeps, isEmpty);
        expect(classifyAnalysisError(out.error),
            AnalysisErrorKind.regionBlocked);
        final zh = AppLocalizationsZh();
        final line = outcomeBody(
            zh,
            PhotoOutcome(PhotoOutcomeKind.failed, out.error!,
                retryable: true,
                errorKind: classifyAnalysisError(out.error)));
        expect(line, startsWith('OpenAI 在当前网络地区不可用'));
        expect(line, contains('VPN'));
        expect(line, isNot(contains('Key')));
      });

      test('probeKey / validateKey say region, never a rejected key',
          () async {
        final s = await settingsWith();
        OpenAiAnalyzer make() => OpenAiAnalyzer(s,
            client: MockClient((r) async => http.Response(regionBody, 403)),
            sleep: (_) async {},
            normalizer: (b) async => b);
        final probe = await make().probeKey('sk-oa');
        expect(probe.result, KeyProbeResult.regionBlocked);
        final msg = await make().validateKey('sk-oa');
        expect(classifyAnalysisError(msg), AnalysisErrorKind.regionBlocked);
      });

      test('a plain 403 is still a rejected key', () async {
        final s = await settingsWith();
        final probe = await OpenAiAnalyzer(s,
                client: MockClient((r) async => http.Response(
                    '{"error": {"code": "invalid_api_key"}}', 403)),
                sleep: (_) async {},
                normalizer: (b) async => b)
            .probeKey('sk-oa');
        expect(probe.result, KeyProbeResult.rejected);
      });
    });

    // The default model thinks before it answers. With room for one token
    // OpenAI is reported to refuse such a model's request: the body is the
    // one posted in github.com/nesszer/Win-CodexBar issue 524, where 16
    // tokens were enough. Test AI provider then called a good key "not
    // accepted".
    group('the key check of a thinking model', () {
      http.Response thinking(http.Request r) =>
          ((jsonDecode(r.body) as Map)['max_completion_tokens'] as int) < 16
              ? http.Response(
                  '{ "error": { "message": "Could not finish the message '
                  'because max_tokens or model output limit was reached. '
                  'Please try again with higher max_tokens.", "type": '
                  '"invalid_request_error", "param": null, "code": null } }',
                  400)
              : _openaiOk('pong');

      test('leaves it room to answer', () async {
        final limits = <int>[];
        final a = OpenAiAnalyzer(await settingsWith(),
            client: MockClient((r) async {
          limits.add(
              (jsonDecode(r.body) as Map)['max_completion_tokens'] as int);
          return thinking(r);
        }));
        expect((await a.probeKey('sk-oa')).result, KeyProbeResult.ok);
        expect(await a.validateKey('sk-oa'), isNull);
        // (That refusal counts as an accepted key too, so the results alone
        // do not show the room.)
        expect(limits, [greaterThanOrEqualTo(16), greaterThanOrEqualTo(16)]);
      });

      test('a refusal that is not about the key says what OpenAI answered, '
          'without the key', () async {
        final a = OpenAiAnalyzer(await settingsWith(),
            client: MockClient((r) async => http.Response(
                '{"error": {"message": "Unsupported value for sk-oa", '
                '"type": "invalid_request_error"}}',
                400)));
        final probe = await a.probeKey('sk-oa');
        expect(probe.result, KeyProbeResult.unclear);
        expect(probe.message, 'Provider request failed: HTTP 400 — '
            'Unsupported value for …');
      });
    });

    test('429 insufficient_quota surfaces a billing message, stays retryable',
        () async {
      final s = await settingsWith();
      final a = OpenAiAnalyzer(s,
          client: MockClient((r) async => http.Response(
              '{"error":{"type":"insufficient_quota","message":"..."}}', 429)),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.retryable, isTrue); // photo stays eligible
      expect(out.error, contains('billing'));
    });

    test('missing key: retryable outcome, NO in-place retry sleeps, clear '
        'message', () async {
      final s = await settingsWith(openaiKey: null);
      final sleeps = <Duration>[];
      var calls = 0;
      final a = OpenAiAnalyzer(s,
          client: MockClient((r) async {
            calls++;
            return _openaiOk(_foodJson);
          }),
          sleep: (d) async => sleeps.add(d),
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(calls, 0);
      expect(sleeps, isEmpty); // the condition can't change mid-call
      expect(out.retryable, isTrue);
      expect(out.error, contains('Settings'));
    });

    test('401 is permanent (auth), never retried', () async {
      final s = await settingsWith();
      var calls = 0;
      final a = OpenAiAnalyzer(s,
          client: MockClient((r) async {
            calls++;
            return http.Response('{"error":{}}', 401);
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.retryable, isFalse);
      expect(calls, 1);
    });

    test('5xx retries then reports retryable', () async {
      final s = await settingsWith();
      var calls = 0;
      final a = OpenAiAnalyzer(s,
          client: MockClient((r) async {
            calls++;
            return http.Response('overloaded', 503);
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(calls, 3); // maxAttempts parity with the Gemini path
      expect(out.retryable, isTrue);
    });

    test('no answer within the deadline: the photo is sent once, its request '
        'is closed, and the photo stays for a later scan', () async {
      final s = await settingsWith();
      final client = SilentClient();
      final sleeps = <Duration>[];
      final a = _ShortDeadlineOpenAi(s,
          client: client,
          sleep: (d) async => sleeps.add(d),
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      await pumpEventQueue();
      expect(client.sent, 1);
      expect(client.closed, 1);
      expect(sleeps, isEmpty);
      expect(out.retryable, isTrue);
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.network);
    });

    test('validateKey: 200 accepted, 429 accepted (auth proven), 401 error',
        () async {
      final s = await settingsWith();
      Future<String?> validateWith(int status, String body) async {
        final a = OpenAiAnalyzer(s,
            client: MockClient((r) async => http.Response(body, status)),
            sleep: (_) async {},
            normalizer: (b) async => b);
        return a.validateKey('candidate');
      }

      expect(
          await OpenAiAnalyzer(s,
                  client: MockClient((r) async => _openaiOk('pong')),
                  sleep: (_) async {},
                  normalizer: (b) async => b)
              .validateKey('candidate'),
          isNull);
      expect(await validateWith(429, '{"error":{}}'), isNull);
      expect(await validateWith(401, '{"error":{}}'), isNotNull);
    });
  });

  group('AnthropicAnalyzer', () {
    test('vision request shape: x-api-key, version header, base64 block',
        () async {
      final s = await settingsWith(provider: 'anthropic');
      final requests = <http.Request>[];
      final a = AnthropicAnalyzer(s,
          client: MockClient((r) async {
            requests.add(r);
            return _anthropicOk(_foodJson);
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.isFood, isTrue);
      final req = requests.single;
      expect(req.url.toString(), 'https://api.anthropic.com/v1/messages');
      expect(req.headers['x-api-key'], 'sk-an');
      expect(req.headers['anthropic-version'], '2023-06-01');
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['model'], AppSettings.defaultAnthropicModel);
      final content = ((body['messages'] as List).first
          as Map<String, dynamic>)['content'] as List;
      expect((content.first as Map)['type'], 'image');
      expect((content.first as Map)['source']['media_type'], 'image/jpeg');
    });

    test('thinking-first content blocks: the TEXT block is extracted',
        () async {
      final s = await settingsWith(provider: 'anthropic');
      final a = AnthropicAnalyzer(s,
          client: MockClient((r) async => http.Response(
              jsonEncode({
                'content': [
                  {'type': 'thinking', 'thinking': ''},
                  {'type': 'text', 'text': _foodJson},
                ]
              }),
              200)),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      // Default model claude-sonnet-5 emits thinking blocks routinely —
      // content.first would classify a SUCCESSFUL reply as permanent
      // failure.
      expect(out.isFood, isTrue);
      expect(out.analysis!['total_calories'], 500);
    });

    test('validateKey accepts an HTTP 200 with NO text block (1-token reply)',
        () async {
      final s = await settingsWith(provider: 'anthropic');
      final a = AnthropicAnalyzer(s,
          client: MockClient((r) async => http.Response(
              jsonEncode({
                'content': [
                  {'type': 'thinking', 'thinking': 'x'}
                ]
              }),
              200)),
          sleep: (_) async {},
          normalizer: (b) async => b);
      expect(await a.validateKey('k'), isNull); // Gemini MAX_TOKENS parity
    });

    test('fenced JSON reply is parsed (no JSON mode on this API)', () async {
      final s = await settingsWith(provider: 'anthropic');
      final a = AnthropicAnalyzer(s,
          client: MockClient(
              (r) async => _anthropicOk('```json\n$_foodJson\n```')),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.isFood, isTrue);
      expect(out.analysis!['total_calories'], 500);
    });

    test('missing key reports retryable without any HTTP call', () async {
      final s = await settingsWith(provider: 'anthropic', anthropicKey: null);
      var calls = 0;
      final a = AnthropicAnalyzer(s,
          client: MockClient((r) async {
            calls++;
            return _anthropicOk(_foodJson);
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(calls, 0);
      expect(out.retryable, isTrue); // user state, photo stays eligible
    });
  });

  /// Rebuilds a FACTORY-created analyzer with test seams (mock client, no
  /// isolate normalizer) while keeping every piece of factory config —
  /// endpoint, label, key/model slots, json-mode flag, extraBody, 404
  /// hint. Tests must go through this, not hand-rolled configs: a
  /// cross-wired factory (Doubao's keyOf pointing at the GLM slot) passed
  /// the whole suite when the test supplied its own lambdas.
  OpenAiCompatAnalyzer fromConfig(
          OpenAiCompatAnalyzer cfg, AppSettings s, http.Client client) =>
      OpenAiCompatAnalyzer(s,
          endpoint: cfg.endpoint,
          label: cfg.label,
          keyOf: cfg.keyOf,
          modelOf: cfg.modelOf,
          supportsJsonMode: cfg.supportsJsonMode,
          extraBody: cfg.extraBody,
          notFoundHint: cfg.notFoundHint,
          client: client,
          sleep: (_) async {},
          normalizer: (b) async => b);

  // A model that stops before its answer is whole says why in the HTTP 200:
  // the replies below are the ones each provider documents. All of them are
  // billed, so each is one request and fails for good, in a line of its own.
  group('an answer cut off or declined', () {
    const cutOff = "The AI's answer was too long and was cut off.";
    final halfJson = _foodJson.substring(0, _foodJson.length - 30);
    const thinking = {'type': 'thinking', 'thinking': 'Two bowls, one cup'};

    Future<AnalyzerService> analyzerOf(
        String provider, http.Client client) async {
      final s = await settingsWith(
          provider: provider, qwenKey: 'k', doubaoKey: 'k', glmKey: 'k');
      await s.setDeepseekApiKey('k');
      await s.setXaiApiKey('k');
      await s.setOpenrouterApiKey('k');
      Future<void> sleep(Duration _) async {}
      Future<Uint8List?> same(Uint8List b) async => b;
      return switch (provider) {
        'openai' => OpenAiAnalyzer(s,
            client: client, sleep: sleep, normalizer: same),
        'anthropic' => AnthropicAnalyzer(s,
            client: client, sleep: sleep, normalizer: same),
        'qwen' => fromConfig(createQwenAnalyzer(s), s, client),
        'doubao' => fromConfig(createDoubaoAnalyzer(s), s, client),
        'glm' => fromConfig(createGlmAnalyzer(s), s, client),
        'deepseek' => fromConfig(createDeepseekAnalyzer(s), s, client),
        'xai' => fromConfig(createXaiAnalyzer(s), s, client),
        _ => fromConfig(createOpenRouterAnalyzer(s), s, client),
      };
    }

    Map<String, Object?> claude(String stop, List<Object?> content) =>
        {'content': content, 'stop_reason': stop};
    Map<String, Object?> text(String t) => {'type': 'text', 'text': t};
    Map<String, Object?> chat(String finish, Object? content,
            {String? refusal}) =>
        {
          'choices': [
            {
              'finish_reason': finish,
              'message': {
                'role': 'assistant',
                'content': content,
                'refusal': refusal,
              },
            }
          ]
        };

    test('says so, after one request, for photos, text and leftovers',
        () async {
      for (final (provider, reply, declinedBy) in [
        ('anthropic', claude('max_tokens', [thinking, text(halfJson)]), null),
        ('anthropic', claude('max_tokens', [thinking]), null),
        ('anthropic', claude('refusal', []), 'Anthropic'),
        ('anthropic', claude('refusal', [text(halfJson)]), 'Anthropic'),
        ('openai', chat('length', halfJson), null),
        ('openai', chat('length', ''), null),
        ('openai', chat('content_filter', null), 'OpenAI'),
        ('openai', chat('stop', null, refusal: 'I cannot help.'), 'OpenAI'),
        ('openrouter', chat('length', ''), null),
        ('openrouter', chat('content_filter', null, refusal: 'I cannot help.'),
            'OpenRouter'),
        ('deepseek', chat('length', halfJson), null),
        ('deepseek', chat('content_filter', ''), 'DeepSeek'),
        ('doubao', chat('content_filter', ''), 'Doubao'),
        ('glm', chat('sensitive', ''), 'GLM'),
        ('qwen', chat('length', halfJson), null),
        ('xai', chat('length', null), null),
      ]) {
        var calls = 0;
        final a = await analyzerOf(provider, MockClient((r) async {
          calls++;
          return http.Response(jsonEncode(reply), 200);
        }));
        final why = '$provider ${jsonEncode(reply)}';
        final out = await a.analyzePhoto(photo);
        expect(
            out.error,
            declinedBy == null
                ? cutOff
                : '$declinedBy declined to analyze this photo.',
            reason: why);
        expect((out.analysis, out.retryable, calls), (null, false, 1),
            reason: why);

        final said = await askTextIntent(a, 'two bowls of rice');
        expect(
            said.error,
            declinedBy == null
                ? cutOff
                : '$declinedBy declined to analyze this text.',
            reason: why);
        expect((said.json, calls), (null, 2), reason: why);

        expect(await a.leftoverIntent(photo, '{}'), isNull, reason: why);
        expect(calls, 3, reason: why);
      }
    });

    test('a refusal because the model used up the cap reads the same',
        () async {
      const openRouter = '{"error": {"code": 400, "message": "Provider '
          'returned error", "metadata": {"error_type": '
          '"max_tokens_exceeded"}}}';
      for (final (provider, status, body) in [
        ('openai', 400,
            '{"error": {"message": "Could not finish the message because '
            'max_tokens or model output limit was reached. Please try again '
            'with higher max_tokens.", "type": "invalid_request_error", '
            '"param": null, "code": null}}'),
        ('openrouter', 400, openRouter),
        // After the model started, OpenRouter reports inside a 200.
        ('openrouter', 200, openRouter),
      ]) {
        var calls = 0;
        final a = await analyzerOf(provider, MockClient((r) async {
          calls++;
          return http.Response(body, status);
        }));
        final why = '$provider $status';
        final out = await a.analyzePhoto(photo);
        expect((out.error, out.retryable, calls), (cutOff, false, 1),
            reason: why);
        final said = await askTextIntent(a, 'two bowls of rice');
        expect((said.error, calls), (cutOff, 2), reason: why);
        // A key check asks for next to no answer: nothing was cut off there.
        expect(await a.validateKey('k'), isNot(cutOff), reason: why);
      }
    });

    test('an empty answer about a photo is asked for again, at once',
        () async {
      for (final blank in ['', '   \n    ']) {
        for (final (blanks, calls) in [(1, 2), (2, 3), (9, 3)]) {
          var sent = 0;
          final a = await analyzerOf('deepseek', MockClient((r) async {
            sent++;
            return http.Response(
                jsonEncode(chat('stop', sent <= blanks ? blank : _foodJson)),
                200);
          }));
          final out = await a.analyzePhoto(photo);
          expect(sent, calls, reason: '$blanks empty');
          expect(out.analysis?['total_calories'], blanks < 3 ? 500 : null,
              reason: '$blanks empty');
          expect(out.error, blanks < 3 ? isNull : isNotNull);

          sent = 0;
          await a.leftoverIntent(photo, '{}');
          expect(sent, calls, reason: 'leftovers, $blanks empty');
        }
      }
    });

    test('nor is an empty answer asked for again once the consent is taken '
        'back', () async {
      var sent = 0;
      late final AppSettings s;
      s = await settingsWith(provider: 'openai');
      await s.setAiConsent('openai', granted: true);
      final a = OpenAiAnalyzer(s, client: MockClient((r) async {
        sent++;
        await s.setAiConsent('openai', granted: false);
        return _openaiOk('  ');
      }), sleep: (_) async {}, normalizer: (b) async => b);
      await a.analyzePhoto(photo);
      expect(sent, 1);
    });

    test('a readable answer is used, whatever ended it', () async {
      for (final (provider, reply) in [
        ('anthropic',
            claude('max_tokens', [text('$_foodJson\n\nThe broth is')])),
        ('openai', chat('length', '$_foodJson\n\nThe broth is')),
        ('glm', chat('sensitive', _foodJson)),
      ]) {
        final a = await analyzerOf(provider,
            MockClient((r) async => http.Response(jsonEncode(reply), 200)));
        final out = await a.analyzePhoto(photo);
        expect(out.error, isNull, reason: provider);
        expect(out.analysis!['total_calories'], 500, reason: provider);
      }
    });

    test('an answer has room for 6,000 tokens, thinking included', () async {
      for (final provider in [
        'openai', 'anthropic', 'openrouter', 'deepseek', //
        'qwen', 'doubao', 'glm', 'xai',
      ]) {
        final caps = <Object?>[];
        final a = await analyzerOf(provider, MockClient((r) async {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          caps.add(body['max_tokens'] ?? body['max_completion_tokens']);
          return provider == 'anthropic'
              ? _anthropicOk(_foodJson)
              : _openaiOk(_foodJson);
        }));
        await a.analyzePhoto(photo);
        await a.textIntent('two bowls of rice');
        await a.leftoverIntent(photo, '{}');
        expect(caps, [6000, 6000, 6000], reason: provider);
      }
    });
  });

  group('OpenAiCompatAnalyzer (mainland-China providers)', () {
    test('Qwen request shape: DashScope compat endpoint, bearer, data-URI, '
        'classic max_tokens', () async {
      final s = await settingsWith(provider: 'qwen', qwenKey: 'sk-qw');
      final requests = <http.Request>[];
      final direct = fromConfig(
          createQwenAnalyzer(s),
          s,
          MockClient((r) async {
            requests.add(r);
            return _openaiOk(_foodJson);
          }));
      final out = await direct.analyzePhoto(photo);
      expect(out.isFood, isTrue);
      final req = requests.single;
      expect(
          req.url.toString(),
          'https://dashscope.aliyuncs.com/compatible-mode/v1'
          '/chat/completions');
      expect(req.headers['Authorization'], 'Bearer sk-qw');
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['model'], 'qwen3.8-flash');
      expect(body['response_format'], {'type': 'json_object'});
      // The compat layers accept the CLASSIC field; several reject the
      // newer max_completion_tokens with 400 — the opposite of OpenAI.
      expect(body['max_tokens'], isA<int>());
      expect(body.containsKey('max_completion_tokens'), isFalse);
      // The model thinks unless told not to. Qwen's switch is a top-level
      // enable_thinking; `thinking` is Doubao's and GLM's.
      expect(body['enable_thinking'], isFalse);
      expect(body.containsKey('thinking'), isFalse);
      final content = ((body['messages'] as List).first
          as Map<String, dynamic>)['content'] as List;
      expect((content[1] as Map)['image_url']['url'],
          startsWith('data:image/jpeg;base64,'));
    });

    test('Qwen: the switch goes only to a model that has it', () async {
      for (final (model, sent) in const [
        ('qwen3.8-flash', true),
        ('qwen3.7-plus', true),
        ('qwen3.7-plus-2026-05-26', true),
        ('qwen3.5-flash', true),
        ('qwen4-max', true),
        // These always think, and refuse the field with a 400.
        ('qwen3.7-max-preview', false),
        ('qwen3.7-max-2026-05-17', false),
        ('qwen3.8-2.4t-a95b', false),
        ('qwen3-vl-8b-thinking', false),
        ('glm-5.3', false),
        // Does not think by default, and a name of the user's own.
        ('qwen3-vl-plus', false),
        ('my-own-deployment', false),
      ]) {
        final s = await settingsWith(provider: 'qwen', qwenKey: 'sk-qw');
        await s.setQwenModel(model);
        final bodies = <Map<String, dynamic>>[];
        final direct = fromConfig(
            createQwenAnalyzer(s),
            s,
            MockClient((r) async {
              bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
              return _openaiOk(_foodJson);
            }));
        await direct.analyzePhoto(photo);
        await direct.textIntent('what did I eat');
        await direct.probeKey('sk-qw');
        expect(bodies, hasLength(3));
        for (final body in bodies) {
          expect(body['model'], model);
          expect(body.containsKey('enable_thinking'), sent, reason: model);
          if (sent) expect(body['enable_thinking'], isFalse, reason: model);
        }
      }
    });

    test('GLM: thinking is off, and at its least with a model that always '
        'thinks', () async {
      for (final (model, alwaysThinks) in const [
        ('glm-4.6v-flash', false),
        ('glm-4.6v', false),
        ('glm-5v-turbo', false),
        ('glm-5.2', false),
        // These refuse a request that turns it off.
        ('glm-5.3', true),
        ('glm-5.3-flash', true),
        ('glm-5.3-flashx', true),
        ('glm-5.4', true),
        ('my-own-deployment', false),
      ]) {
        final s = await settingsWith(provider: 'glm', glmKey: 'zk');
        await s.setGlmModel(model);
        final bodies = <Map<String, dynamic>>[];
        final direct = fromConfig(
            createGlmAnalyzer(s),
            s,
            MockClient((r) async {
              bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
              return _openaiOk(_foodJson);
            }));
        await direct.analyzePhoto(photo);
        await direct.textIntent('what did I eat');
        await direct.probeKey('zk');
        expect(bodies, hasLength(3));
        for (final body in bodies) {
          expect(body['model'], model);
          expect(body['thinking'], alwaysThinks ? null : {'type': 'disabled'},
              reason: model);
          expect(body['reasoning_effort'], alwaysThinks ? 'low' : null,
              reason: model);
        }
      }
    });

    test('each FACTORY reads its own key and model slot — cross-wiring '
        'fails here', () async {
      // All three keys and models configured DIFFERENTLY, then each
      // factory-config analyzer must put its own pair on the wire. The
      // old version of this test supplied its own keyOf/modelOf lambdas,
      // so a factory reading the wrong slot passed the entire suite
      // (empirically shown by the 2026-07-29 review).
      final s = await settingsWith(
          provider: 'qwen', qwenKey: 'k-qw', doubaoKey: 'k-db', glmKey: 'k-gl');
      await s.setQwenModel('m-qw');
      await s.setDoubaoModel('m-db');
      await s.setGlmModel('m-gl');
      final wire = <String, List<String?>>{};
      Future<void> run(OpenAiCompatAnalyzer cfg) async {
        await fromConfig(cfg, s, MockClient((r) async {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          wire[cfg.label] = [
            r.url.host,
            r.headers['Authorization'],
            body['model'] as String,
          ];
          return _openaiOk(_foodJson);
        })).analyzePhoto(photo);
      }

      await run(createQwenAnalyzer(s));
      await run(createDoubaoAnalyzer(s));
      await run(createGlmAnalyzer(s));
      expect(wire['Qwen'], ['dashscope.aliyuncs.com', 'Bearer k-qw', 'm-qw']);
      expect(wire['Doubao'],
          ['ark.cn-beijing.volces.com', 'Bearer k-db', 'm-db']);
      expect(wire['GLM'], ['open.bigmodel.cn', 'Bearer k-gl', 'm-gl']);
    });

    test('Doubao-config vision request: json mode AND thinking disabled '
        'together on the wire', () async {
      final s = await settingsWith(provider: 'doubao', doubaoKey: 'sk-db');
      final requests = <http.Request>[];
      final out = await fromConfig(
          createDoubaoAnalyzer(s),
          s,
          MockClient((r) async {
            requests.add(r);
            return _openaiOk(_foodJson);
          })).analyzePhoto(photo);
      expect(out.isFood, isTrue);
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      // Doubao is the unique combination: supportsJsonMode true PLUS
      // extraBody — a refactor entangling the two flags shipped green
      // before this test existed.
      expect(body['response_format'], {'type': 'json_object'});
      expect(body['thinking'], {'type': 'disabled'});
      expect(body['model'], 'doubao-seed-2-0-mini-260428');
      expect(body['max_tokens'], isA<int>(),
          reason: 'extras must never clobber the computed core fields');
    });

    test('a user-typed *thinking* model id suppresses thinking:disabled',
        () async {
      // Forced-thinking IDs (doubao-seed-*-thinking-*) reject disabled
      // with a hard 400 — the constant extraBody must yield to the model.
      final s = await settingsWith(provider: 'doubao', doubaoKey: 'sk-db');
      await s.setDoubaoModel('doubao-seed-1-6-thinking-250715');
      final requests = <http.Request>[];
      await fromConfig(createDoubaoAnalyzer(s), s, MockClient((r) async {
        requests.add(r);
        return _openaiOk(_foodJson);
      })).analyzePhoto(photo);
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body.containsKey('thinking'), isFalse);
    });

    test('textIntent (no image) sends NO response_format and no image part',
        () async {
      final s = await settingsWith(provider: 'qwen', qwenKey: 'sk-qw');
      final requests = <http.Request>[];
      await fromConfig(createQwenAnalyzer(s), s, MockClient((r) async {
        requests.add(r);
        return _openaiOk('{"actions": []}');
      })).textIntent('log a latte');
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      // json_object on a TEXT call would 400 the moment an intent prompt
      // lacks the literal word "json" — the guard is jpegBytes != null.
      expect(body.containsKey('response_format'), isFalse);
      final content = ((body['messages'] as List).single
          as Map<String, dynamic>)['content'] as List;
      expect(content, hasLength(1));
      expect((content.single as Map)['type'], 'text');
    });

    test('factory config: GLM has NO json mode; all three switch thinking '
        'off; endpoints and labels pinned', () async {
      final s = await settingsWith(provider: 'qwen');
      final qwen = createQwenAnalyzer(s);
      final doubao = createDoubaoAnalyzer(s);
      final glm = createGlmAnalyzer(s);
      expect(
          qwen.endpoint.toString(),
          'https://dashscope.aliyuncs.com/compatible-mode/v1'
          '/chat/completions');
      expect(doubao.endpoint.toString(),
          'https://ark.cn-beijing.volces.com/api/v3/chat/completions');
      expect(glm.endpoint.toString(),
          'https://open.bigmodel.cn/api/paas/v4/chat/completions');
      expect([qwen.label, doubao.label, glm.label], ['Qwen', 'Doubao', 'GLM']);
      // Zhipu's API reference marks response_format TEXT-models-only —
      // a vision request carrying it is the drift this test exists for.
      expect(glm.supportsJsonMode, isFalse);
      expect(qwen.supportsJsonMode, isTrue);
      expect(doubao.supportsJsonMode, isTrue);
      // Doubao/GLM vision models THINK by default; a fixed-schema
      // extraction pays reasoning tokens for nothing.
      const off = {
        'thinking': {'type': 'disabled'}
      };
      expect(doubao.extraBody, off);
      expect(glm.extraBody, off);
      // Qwen's models do as well; its switch has another name.
      expect(qwen.extraBody, {'enable_thinking': false});
    });

    test('GLM-config vision request: no response_format, thinking disabled',
        () async {
      final s = await settingsWith(provider: 'glm', glmKey: 'zk');
      final requests = <http.Request>[];
      final a = fromConfig(
          createGlmAnalyzer(s),
          s,
          MockClient((r) async {
            requests.add(r);
            return _openaiOk('```json\n$_foodJson\n```');
          }));
      final out = await a.analyzePhoto(photo);
      expect(out.isFood, isTrue, reason: 'fenced JSON still parses');
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body.containsKey('response_format'), isFalse);
      expect(body['thinking'], {'type': 'disabled'});
      expect(body['model'], 'glm-4.6v-flash');
    });

    test('supportsJsonMode:false omits response_format entirely', () async {
      final s = await settingsWith(provider: 'qwen', qwenKey: 'sk-qw');
      final requests = <http.Request>[];
      final a = OpenAiCompatAnalyzer(s,
          endpoint: Uri.parse('https://example.invalid/v1/chat/completions'),
          label: 'X',
          keyOf: (x) => x.qwenApiKey,
          modelOf: (x) => x.qwenModel,
          supportsJsonMode: false,
          client: MockClient((r) async {
            requests.add(r);
            return _openaiOk('```json\n$_foodJson\n```');
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.isFood, isTrue, reason: 'fenced JSON still parses');
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body.containsKey('response_format'), isFalse);
    });

    test('429 is retryable and quota-classed; validateKey accepts it; the '
        'DAILY latch stays un-armed', () async {
      final s = await settingsWith(provider: 'qwen', qwenKey: 'sk-qw');
      var calls = 0;
      final a = OpenAiCompatAnalyzer(s,
          endpoint: Uri.parse('https://example.invalid/v1/chat/completions'),
          label: 'X',
          keyOf: (x) => x.qwenApiKey,
          modelOf: (x) => x.qwenModel,
          client: MockClient((r) async {
            calls++;
            return http.Response('{"error":{}}', 429);
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.retryable, isTrue);
      expect(calls, 1, reason: 'quota-class never retries in place');
      // Design invariant: the China trio's limits are RPM/TPM
      // (minute-scale) — like OpenAI they must NOT arm the daily
      // quota-pause latch; only Gemini's daily free-tier cap does. A
      // "consistency" refactor arming it here would dead-air ALL
      // analysis for hours after one rate blip.
      expect(s.quotaPauseUntil, isNull);
      expect(s.isQuotaPaused, isFalse);
      expect(await a.validateKey('candidate'), isNull,
          reason: 'a quota-class reply proves the key authenticated');
    });

    test('billing-dead signatures: GLM 429 code 1113, Doubao 403 '
        'AccountOverdue, Qwen 400 Arrearage — all retryable billing '
        'messages, keys stay accepted', () async {
      final s = await settingsWith(
          provider: 'glm', glmKey: 'zk', doubaoKey: 'dk', qwenKey: 'qk');
      Future<void> check(OpenAiCompatAnalyzer cfg, int status, String body,
          {required String label}) async {
        // charset=utf-8 like the real APIs — http.Response's latin1
        // default cannot encode the Chinese error messages.
        final a = fromConfig(
            cfg,
            s,
            MockClient((r) async => http.Response(body, status, headers: {
                  'content-type': 'application/json; charset=utf-8'
                })));
        final out = await a.analyzePhoto(photo);
        expect(out.retryable, isTrue,
            reason: '$label: a recharge fixes it — the photo must stay '
                'eligible, not burn to failed');
        expect(out.error, contains('billing'), reason: label);
        expect(out.error, contains(cfg.label), reason: label);
        expect(await a.validateKey('k'), isNull,
            reason: '$label: the key AUTHENTICATED — rejecting it sends '
                'the user to regenerate a working key');
      }

      // Zhipu: insufficient balance is HTTP 429 code 1113 — NOT a rate
      // limit; the generic "will retry later" message looped forever.
      await check(createGlmAnalyzer(s), 429,
          '{"error":{"code":"1113","message":"余额不足或无可用资源包，请充值"}}',
          label: 'GLM 1113');
      // Ark: an overdue account is HTTP 403 — NOT auth; the old mapping
      // said "key rejected" and burned the photo non-retryably.
      await check(
          createDoubaoAnalyzer(s),
          403,
          '{"error":{"code":"AccountOverdueError","message":"overdue '
              'balance"}}',
          label: 'Doubao 403');
      // DashScope: arrears is HTTP 400 code Arrearage — NOT a client bug.
      await check(createQwenAnalyzer(s), 400,
          '{"error":{"code":"Arrearage","message":"Access denied"}}',
          label: 'Qwen Arrearage');
    });

    test('a PLAIN 403 (no billing signature) is still an auth rejection',
        () async {
      final s = await settingsWith(provider: 'doubao', doubaoKey: 'dk');
      final a = fromConfig(createDoubaoAnalyzer(s), s,
          MockClient((r) async => http.Response('{"error":{}}', 403)));
      final out = await a.analyzePhoto(photo);
      expect(out.retryable, isFalse);
      expect(out.error, contains('rejected'));
    });

    test('404 explains the MODEL, not the key (Doubao activation rule)',
        () async {
      final s = await settingsWith(provider: 'doubao', doubaoKey: 'dk');
      final a = fromConfig(createDoubaoAnalyzer(s), s,
          MockClient((r) async => http.Response('{"error":{}}', 404)));
      final out = await a.analyzePhoto(photo);
      // The generic 'Provider request failed: HTTP 404' rendered under
      // the KEY field — users regenerated working keys over a model id.
      expect(out.error, contains('model'));
      expect(out.error, contains('开通'));
      expect(await a.validateKey('k'), contains('model'),
          reason: 'validate must point at the model too');
    });

    test('missing key names the provider in the Settings message', () async {
      final s = await settingsWith(provider: 'qwen');
      var calls = 0;
      final a = OpenAiCompatAnalyzer(s,
          endpoint: Uri.parse('https://example.invalid/v1/chat/completions'),
          label: 'Qwen',
          keyOf: (x) => x.qwenApiKey,
          modelOf: (x) => x.qwenModel,
          client: MockClient((r) async {
            calls++;
            return _openaiOk(_foodJson);
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(calls, 0);
      expect(out.retryable, isTrue);
      expect(out.error, contains('Qwen'));
    });
  });

  group('retired model id (direct OpenAI / Anthropic 404)', () {
    // Both post to ONE fixed endpoint, so a 404 is the MODEL: a typed id
    // persists across upgrades and the vendors retire ids (gpt-4o-mini,
    // claude-3-5-sonnet-*). Without a notFoundMessage the generic
    // 'Provider request failed: HTTP 404' classified as unknown — the zh
    // watcher snackbar / add-flow dialog showed that raw English line with
    // no pointer at Settings, and 修改某餐 said "try again" forever (loop
    // find 2026-10-10). The ledger 'failed' tombstone itself is by design
    // (matrix: retrying a nonexistent model loops forever).
    final zh = AppLocalizationsZh();

    Future<void> check(AnalyzerService a, {required String id}) async {
      final out = await a.analyzePhoto(photo);
      expect(out.analysis, isNull, reason: id);
      expect(out.retryable, isFalse,
          reason: '$id: retrying a nonexistent model loops forever');
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.badModel,
          reason: '$id: ${out.error}');
      expect(out.error, contains(id),
          reason: '$id: the English line (EN UI, diagnostics evidence) '
              'names the configured id');
      expect(out.error, isNot(contains('HTTP 404')), reason: id);
      // What the foreground watcher snackbar and the add-flow dialog show
      // in Chinese, built the way photo_pipeline builds a permanent failure.
      final o = PhotoOutcome(PhotoOutcomeKind.failed, out.error!,
          errorKind: classifyAnalysisError(out.error), detail: out.error);
      for (final line in [outcomeSnackbar(zh, o), outcomeBody(zh, o)]) {
        expect(line, contains('模型'), reason: '$id: $line');
        expect(line, contains('设置'), reason: '$id: $line');
        expect(RegExp(r'[a-z]{4,}').hasMatch(line), isFalse,
            reason: '$id: no English leaking into the Chinese UI: $line');
      }
      expect(await a.validateKey('k'), contains('model'),
          reason: '$id: validate must point at the model, not the key');
      expect((await a.probeKey('k')).result, KeyProbeResult.modelNotFound,
          reason: id);
    }

    test('OpenAI model_not_found', () async {
      final s = await settingsWith();
      await s.setOpenaiModel('gpt-4o-mini');
      final a = OpenAiAnalyzer(s,
          client: MockClient((r) async => http.Response(
              '{"error": {"message": "The model `gpt-4o-mini` does not '
              'exist or you do not have access to it.", "type": '
              '"invalid_request_error", "param": null, "code": '
              '"model_not_found"}}',
              404)),
          sleep: (_) async {},
          normalizer: (b) async => b);
      await check(a, id: 'gpt-4o-mini');
    });

    test('Anthropic not_found_error', () async {
      final s = await settingsWith(provider: 'anthropic');
      await s.setAnthropicModel('claude-3-opus-20240229');
      final a = AnthropicAnalyzer(s,
          client: MockClient((r) async => http.Response(
              '{"type": "error", "error": {"type": "not_found_error", '
              '"message": "model: claude-3-opus-20240229"}}',
              404)),
          sleep: (_) async {},
          normalizer: (b) async => b);
      await check(a, id: 'claude-3-opus-20240229');
    });
  });

  group('reply-shape permanence (the other half of the captive-portal rule)',
      () {
    // A 200 that is NOT JSON is an interception (portal / proxy page) and
    // transient — see the feedback matrix. A 200 that IS JSON but lacks
    // the expected keys is the vendor's own answer and must stay
    // PERMANENT: the model answered, a retry re-spends for the same
    // shape, and the watcher would do so on every scan.
    test('Anthropic: a reply with no text block (thinking only) is '
        'permanent', () async {
      final s = await settingsWith(provider: 'anthropic');
      var calls = 0;
      final a = AnthropicAnalyzer(s,
          client: MockClient((r) async {
            calls++;
            return http.Response(
                jsonEncode({
                  'content': [
                    {'type': 'thinking', 'thinking': '...'}
                  ]
                }),
                200,
                headers: {'content-type': 'application/json'});
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.analysis, isNull);
      expect(out.retryable, isFalse);
      expect(out.error, contains('unexpected response shape'));
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.badResponse,
          reason: "said in the app's language");
      expect(calls, 1);
    });

    test('OpenAI: a reply with no choices is permanent', () async {
      final s = await settingsWith();
      var calls = 0;
      final a = OpenAiAnalyzer(s,
          client: MockClient((r) async {
            calls++;
            return http.Response('{"choices": []}', 200,
                headers: {'content-type': 'application/json'});
          }),
          sleep: (_) async {},
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.analysis, isNull);
      expect(out.retryable, isFalse);
      expect(out.error, contains('unexpected response shape'));
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.badResponse,
          reason: "said in the app's language");
      expect(calls, 1);
    });

    // DeepSeek's JSON mode may answer blanks with finish_reason stop, and
    // OpenRouter a message without content; both advise asking again.
    group('a message with nothing in it', () {
      Map<String, Object?> chat(Object? content) => {
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'role': 'assistant', 'content': content},
              }
            ],
          };
      Map<String, Object?> claude(String text) => {
            'content': [
              {'type': 'text', 'text': text}
            ],
            'stop_reason': 'end_turn',
          };
      final cases = {
        'OpenAI, no content': (
          'openai',
          OpenAiAnalyzer.new,
          chat(null),
          chat(_foodJson)
        ),
        'OpenAI, blanks': (
          'openai',
          OpenAiAnalyzer.new,
          chat(' \n '),
          chat(_foodJson)
        ),
        'Claude, a blank text block': (
          'anthropic',
          AnthropicAnalyzer.new,
          claude(''),
          claude(_foodJson)
        ),
      };
      for (final MapEntry(key: name, value: (provider, make, empty, whole))
          in cases.entries) {
        Future<(dynamic, List<int>)> answering(List<Object> bodies) async {
          final calls = <int>[];
          final a = make(await settingsWith(provider: provider),
              client: MockClient((_) async {
                calls.add(calls.length);
                return http.Response(
                    jsonEncode(bodies[calls.length - 1]), 200,
                    headers: {
                      'content-type': 'application/json; charset=utf-8'
                    });
              }),
              sleep: (_) async {},
              normalizer: (b) async => b);
          return (a, calls);
        }

        test('$name: one more try, and its meal counts', () async {
          final (a, calls) = await answering([empty, whole]);
          final AnalysisOutcome out = await a.analyzePhoto(photo);
          expect(out.error, isNull);
          expect(out.isFood, isTrue);
          expect(calls, hasLength(2));
        });

        test('$name, twice: final, an answer that cannot be used', () async {
          final (a, calls) = await answering([empty, empty]);
          final AnalysisOutcome out = await a.analyzePhoto(photo);
          expect(out.analysis, isNull);
          expect(out.retryable, isFalse, reason: 'each try can be billed');
          expect(classifyAnalysisError(out.error),
              AnalysisErrorKind.badResponse);
          expect(calls, hasLength(2));
        });

        test('$name, to words: an answer that is not one', () async {
          final (a, calls) = await answering([empty]);
          final TextIntentOutcome out = await a.textIntentOutcome('noodles');
          expect(out.notJson, isTrue);
          expect(out.error, isNull);
          expect(calls, hasLength(1));
        });
      }
    });

    test('a non-JSON 200 is transient for a direct provider too, and '
        'validateKey no longer accepts it as proof of a key', () async {
      final s = await settingsWith();
      var calls = 0;
      final a = OpenAiAnalyzer(s,
          client: MockClient((r) async {
            calls++;
            return http.Response('<html>Sign in to Wi-Fi</html>', 200,
                headers: {'content-type': 'text/html'});
          }),
          sleep: (_) async => fail('no in-place sleep on a portal page'),
          normalizer: (b) async => b);
      final out = await a.analyzePhoto(photo);
      expect(out.retryable, isTrue);
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.network);
      expect(calls, 1);
      expect(await a.validateKey('candidate'), isNotNull,
          reason: 'extract:false skips the SHAPE check, not the JSON check');
    });
  });

  group('a failure reported INSIDE an HTTP 200 (OpenRouter) is classified '
      'by its code, like that HTTP status', () {
    // OpenRouter answers 200 as soon as the upstream provider accepts the
    // request, so a failure after that (the upstream rate-limited,
    // overloaded or erroring) arrives INSIDE the 200: an error object and
    // no choices, or a choice with an error object or finish_reason "error"
    // (openrouter.ai/docs/api-reference/errors). Read as the reply's shape,
    // one upstream hiccup was a permanent 'unexpected response shape' and
    // the automatic photo was burned for good (review 171, C21). The
    // OpenRouter lookup client already read both shapes this way.
    Future<(OpenAiCompatAnalyzer, List<Duration>)> openRouter(
        http.Client client) async {
      final s = await settingsWith(provider: 'openrouter');
      await s.setOpenrouterApiKey('or-key');
      final cfg = createOpenRouterAnalyzer(s);
      final sleeps = <Duration>[];
      return (
        OpenAiCompatAnalyzer(s,
            endpoint: cfg.endpoint,
            label: cfg.label,
            keyOf: cfg.keyOf,
            modelOf: cfg.modelOf,
            supportsJsonMode: cfg.supportsJsonMode,
            extraBody: cfg.extraBody,
            extraHeaders: cfg.extraHeaders,
            notFoundHint: cfg.notFoundHint,
            client: client,
            sleep: (d) async => sleeps.add(d),
            normalizer: (b) async => b),
        sleeps,
      );
    }

    http.Response inside200(Map<String, Object?> body) => http.Response(
        jsonEncode(body), 200,
        headers: {'content-type': 'application/json'});

    const upstream502 = {
      'error': {
        'code': 502,
        'message': 'Provider returned error',
        'metadata': {'provider_name': 'Google'}
      }
    };

    // (what OpenRouter sent, the kind the user is told, retryable, HTTP
    // calls: 3 = retried in place, as for that status)
    final cases =
        <String, (Map<String, Object?>, AnalysisErrorKind, bool, int)>{
      'an upstream 502, no choices':
          (upstream502, AnalysisErrorKind.network, true, 3),
      'an upstream 429, no choices': (
        {
          'error': {'code': 429, 'message': 'Rate limit exceeded'}
        },
        AnalysisErrorKind.rateLimited,
        true,
        1
      ),
      'a choice with an error object and no content': (
        {
          'choices': [
            {
              'finish_reason': 'error',
              'message': {'role': 'assistant', 'content': null},
              'error': {'code': 502, 'message': 'Upstream error'}
            }
          ]
        },
        AnalysisErrorKind.network,
        true,
        3
      ),
      'a choice cut off by finish_reason error mid-answer': (
        {
          'choices': [
            {
              'finish_reason': 'error',
              'message': {'role': 'assistant', 'content': '{"is_food": tr'}
            }
          ]
        },
        AnalysisErrorKind.network,
        true,
        3
      ),
      'an error object with no code (upstream trouble)': (
        {
          'error': {'message': 'Internal Server Error'}
        },
        AnalysisErrorKind.network,
        true,
        3
      ),
      'out of credits (402)': (
        {
          'error': {'code': 402, 'message': 'Insufficient credits'}
        },
        AnalysisErrorKind.billing,
        true,
        1
      ),
      'a rejected key (401)': (
        {
          'error': {'code': 401, 'message': 'User not found.'}
        },
        AnalysisErrorKind.rejectedKey,
        false,
        1
      ),
    };

    for (final MapEntry(key: name, value: expected) in cases.entries) {
      test(name, () async {
        final (body, kind, retryable, calls) = expected;
        var sent = 0;
        final (a, sleeps) = await openRouter(MockClient((_) async {
          sent++;
          return inside200(body);
        }));
        final out = await a.analyzePhoto(photo);
        expect(out.analysis, isNull);
        expect(classifyAnalysisError(out.error), kind, reason: out.error);
        expect(out.retryable, retryable, reason: out.error);
        expect(sent, calls, reason: out.error);
        expect(sleeps, hasLength(calls - 1), reason: out.error);
        expect(a.settings.isQuotaPaused, isFalse);
      });
    }

    test('the chat gets the same verdict, not a shape error', () async {
      final (a, _) = await openRouter(
          MockClient((_) async => inside200(upstream502)));
      final out = await a.textIntentOutcome('two bowls, not one');
      expect(out.json, isNull);
      expect(classifyAnalysisError(out.error), AnalysisErrorKind.network,
          reason: out.error);
    });

    test('pipeline: an automatic photo is released, then saved once the '
        'upstream is healthy again', () async {
      var healthy = false;
      final (a, _) = await openRouter(MockClient((_) async =>
          healthy ? _openaiOk(_foodJson) : inside200(upstream502)));
      final dao = FakeDao();
      final pipeline = PhotoPipeline(dao: dao, analyzer: a);
      final first =
          await pipeline.process(IntakePhoto(photo, 'a1', 'IMG_1.jpg'));
      expect(first.kind, PhotoOutcomeKind.failed);
      expect(first.retryable, isTrue, reason: first.message);
      expect(dao.ledger.values, isNot(contains(IngestionStatus.failed)),
          reason: 'the automatic scan never reclaims a failed row');
      healthy = true;
      final second =
          await pipeline.process(IntakePhoto(photo, 'a1', 'IMG_1.jpg'));
      expect(second.kind, PhotoOutcomeKind.saved, reason: second.message);
      expect(dao.meals, hasLength(1));
    });
  });

  group('MultiProviderAnalyzer delegation', () {
    test('routes by settings.provider PER CALL — switch needs no rewiring',
        () async {
      final s = await settingsWith(
          provider: 'openai',
          geminiKey: 'g-key',
          qwenKey: 'q',
          doubaoKey: 'd',
          glmKey: 'z');
      final hosts = <String>[];
      final client = MockClient((r) async {
        hosts.add(r.url.host);
        if (r.url.host.contains('openai')) return _openaiOk(_foodJson);
        if (r.url.host.contains('anthropic')) return _anthropicOk(_foodJson);
        if (r.url.host.contains('googleapis')) {
          return http.Response(
              jsonEncode({
                'candidates': [
                  {
                    'content': {
                      'parts': [
                        {'text': _foodJson}
                      ]
                    }
                  }
                ]
              }),
              200);
        }
        return _openaiOk(_foodJson); // the compat providers
      });
      final multi = MultiProviderAnalyzer(s, client: client);

      await multi.textIntent('ping1');
      await s.setProvider(AiProvider.anthropic);
      await multi.textIntent('ping2');
      await s.setProvider(AiProvider.gemini);
      await multi.textIntent('ping3');
      await s.setProvider(AiProvider.qwen);
      await multi.textIntent('ping4');
      await s.setProvider(AiProvider.doubao);
      await multi.textIntent('ping5');
      await s.setProvider(AiProvider.glm);
      await multi.textIntent('ping6');

      expect(hosts, [
        'api.openai.com',
        'api.anthropic.com',
        'generativelanguage.googleapis.com',
        'dashscope.aliyuncs.com',
        'ark.cn-beijing.volces.com',
        'open.bigmodel.cn',
      ]);
    });
  });

  group('provider settings', () {
    test('per-provider keys/models persist and activeApiKey follows provider',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final keys = MemKeys();
      final s = await AppSettings.load(prefs: prefs, keyStore: keys);
      await s.setGeminiApiKey('g');
      await s.setOpenaiApiKey('o');
      await s.setAnthropicApiKey('a');
      await s.setOpenaiModel('gpt-x');

      expect(s.activeApiKey, 'g'); // default provider gemini
      await s.setProvider(AiProvider.openai);
      expect(s.activeApiKey, 'o');
      expect(s.activeModel, 'gpt-x');

      final again = await AppSettings.load(prefs: prefs, keyStore: keys);
      expect(again.provider, AiProvider.openai);
      expect(again.openaiApiKey, 'o');
      expect(again.anthropicApiKey, 'a');
      expect(again.openaiModel, 'gpt-x');
    });

    test('the China-provider trio persists keys/models like the others',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final keys = MemKeys();
      final s = await AppSettings.load(prefs: prefs, keyStore: keys);
      await s.setQwenApiKey('qk');
      await s.setDoubaoApiKey('dk');
      await s.setGlmApiKey('zk');
      await s.setQwenModel('qwen3.7-plus');

      await s.setProvider(AiProvider.qwen);
      expect(s.activeApiKey, 'qk');
      expect(s.activeModel, 'qwen3.7-plus');
      await s.setProvider(AiProvider.doubao);
      expect(s.activeApiKey, 'dk');
      expect(s.activeModel, AppSettings.defaultDoubaoModel);
      await s.setProvider(AiProvider.glm);
      expect(s.activeApiKey, 'zk');
      expect(s.activeModel, AppSettings.defaultGlmModel);

      // Keys live in SECURE storage, never shared_preferences.
      expect(keys.data['qwen_api_key'], 'qk');
      expect(prefs.getString('settings.qwen_model'), 'qwen3.7-plus');
      expect(prefs.getKeys().where((k) => k.contains('key')), isEmpty);

      final again = await AppSettings.load(prefs: prefs, keyStore: keys);
      expect(again.qwenApiKey, 'qk');
      expect(again.doubaoApiKey, 'dk');
      expect(again.glmApiKey, 'zk');
      expect(again.qwenModel, 'qwen3.7-plus');
    });

    test('a latch armed FOR gemini never pauses another provider', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = await AppSettings.load(prefs: prefs, keyStore: MemKeys());
      await s.setProvider(AiProvider.openai);
      // An in-flight Gemini call arming its latch AFTER the user switched:
      await s.setQuotaPauseUntil(DateTime.now().add(const Duration(hours: 6)),
          forProvider: AiProvider.gemini);
      expect(s.isQuotaPaused, isFalse); // OpenAI unaffected
      await s.setProvider(AiProvider.gemini);
      expect(s.isQuotaPaused, isFalse,
          reason: 'setProvider(change) clears the latch entirely');
    });

    test('switching provider clears the quota-pause latch', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s =
          await AppSettings.load(prefs: prefs, keyStore: MemKeys());
      await s.setQuotaPauseUntil(
          DateTime.now().add(const Duration(hours: 6)));
      await s.setProvider(AiProvider.openai);
      expect(s.quotaPauseUntil, isNull);
    });
  });
}
