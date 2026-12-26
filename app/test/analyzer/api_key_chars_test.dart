// A pasted API key with a character no request header can carry (a
// zero-width or no-break space from a web page, an accented letter, an
// emoji, a tab or a line break inside it; hunt h3-keysafe). dart:io refused
// such a header before anything was sent, with a FormatException quoting
// the key; the analyzers took it for a dropped connection and retried
// three times with 15 s of waits. Every provider whose key the user pastes
// now fails at once: nothing sent, nothing waited for, no retry, and a
// fixed line that never repeats the key. A good key is sent as before, and
// the stored key is never changed. A transport error's text, which can
// quote the key, is not kept: a dropped connection stays a network failure
// whatever the key holds.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/api_key_chars.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart'
    show kApiKeyChoices;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/source_code.dart';
import '../ui/fakes.dart' show FakeAnalyzer, FakeSettings;

class _MemKeys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// package:http's IOClient as far as a header goes: dart:io refuses a
/// value with a character outside printable ASCII (a tab aside) before
/// anything is sent, with a FormatException that quotes the whole value
/// (sdk/lib/_http/http_headers.dart, _validateValue). IOClient passes the
/// FormatException on as it is. A request it lets through gets [reply].
class _IoLikeClient extends http.BaseClient {
  _IoLikeClient(this.reply);
  final http.Response Function(http.BaseRequest) reply;
  int attempts = 0;
  final List<http.BaseRequest> sent = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    attempts++;
    request.headers.forEach((name, value) {
      for (var i = 0; i < value.length; i++) {
        final c = value.codeUnitAt(i);
        if (!((c > 31 && c < 128) || c == 9)) {
          throw FormatException(
            'Invalid HTTP header field value: ${json.encode(value)}',
            value,
            i,
          );
        }
      }
    });
    sent.add(request);
    final r = reply(request);
    return http.StreamedResponse(
      Stream.value(utf8.encode(r.body)),
      r.statusCode,
      request: request,
    );
  }
}

const _foodJson =
    '{"is_food": true, "meal_description": "Noodles", "total_calories": 500,'
    ' "food_items": [{"name": "Noodles", "estimated_calories": 500}]}';

http.Response _chatOk(http.BaseRequest _) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {'role': 'assistant', 'content': _foodJson},
      },
    ],
  }),
  200,
);

http.Response _anthropicOk(http.BaseRequest _) => http.Response(
  jsonEncode({
    'content': [
      {'type': 'text', 'text': _foodJson},
    ],
  }),
  200,
);

http.Response _geminiOk(http.BaseRequest _) => http.Response(
  jsonEncode({
    'candidates': [
      {
        'content': {
          'parts': [
            {'text': _foodJson},
          ],
        },
      },
    ],
  }),
  200,
);

/// What Google answers a key it cannot use.
http.Response _geminiBadKey(http.BaseRequest _) => http.Response(
  jsonEncode({
    'error': {
      'code': 400,
      'message': 'API key not valid. Please pass a valid API key.',
      'status': 'INVALID_ARGUMENT',
      'details': [
        {'reason': 'API_KEY_INVALID'},
      ],
    },
  }),
  400,
);

const _badKey = 'sk-test-​abc';

/// Each way a copied key picks up a character no header can carry. The
/// tab and the space are ones dart:io would send, but no provider's key
/// has them: they went out, to be refused as a rejected key.
const _badKeys = <String, String>{
  'zero-width space': 'sk-test-​abc',
  'no-break space inside': 'sk-test- abc',
  'accented letter': 'sk-tést-abc',
  'emoji': 'sk-test-\u{1F600}abc',
  'tab inside': 'sk-test-\tabc',
  'line break inside': 'sk-test-\nabc',
  'space inside': 'sk-test- abc',
  'zero-width space at the end (trim keeps it)': 'sk-test-abc​',
};

Future<AppSettings> _settings(
  String provider,
  Map<String, String> keys, {
  _MemKeys? store,
}) async {
  SharedPreferences.setMockInitialValues({'settings.provider': provider});
  final prefs = await SharedPreferences.getInstance();
  return AppSettings.load(
    prefs: prefs,
    keyStore: (store ?? _MemKeys())..data.addAll(keys),
  );
}

final _photo = Uint8List.fromList(List.filled(64, 7));
Future<Uint8List?> _asIs(Uint8List b) async => b;

/// The line a key no request can carry gets, checked for what it must
/// and must not say.
void _expectUnsendableLine(String? message, String provider, String key) {
  expect(
    message,
    apiKeyUnsendableMessage(provider, apiKeySites[_ids[provider]]!),
  );
  expect(isApiKeyUnsendableMessage(message), isTrue);
  expect(message, isNot(contains(key)));
  expect(message, isNot(contains('sk-test')));
  // Not a key the provider rejected: the photo screens, the chat and the
  // automatic scan's pause say what is wrong with it
  // (test/ui/unsendable_key_pause_test.dart).
  expect(classifyAnalysisError(message), AnalysisErrorKind.unsendableKey);
}

const _ids = {
  'Gemini': 'gemini',
  'OpenAI': 'openai',
  'Anthropic': 'anthropic',
  'Qwen': 'qwen',
  'Doubao': 'doubao',
  'GLM': 'glm',
  'DeepSeek': 'deepseek',
  'xAI': 'xai',
  'OpenRouter': 'openrouter',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('apiKeySendable', () {
    test('takes visible ASCII and refuses every character a copy picks up', () {
      expect(apiKeySendable('sk-proj-AbC_123-xyz'), isTrue);
      expect(apiKeySendable('AIza-test_key-123'), isTrue);
      expect(apiKeySendable(r'!"#$%&()*+,./:;<=>?@[\]^_`{|}~'), isTrue);
      for (final MapEntry(:key, :value) in _badKeys.entries) {
        expect(apiKeySendable(value), isFalse, reason: key);
      }
      expect(apiKeySendable('sk-test-\u007fabc'), isFalse, reason: 'DEL');
      expect(apiKeySendable('sk-test-\rabc'), isFalse, reason: 'CR');
    });

    test('every service has one page where its key is made, at the site the '
        'app names', () {
      expect(apiKeyPages.keys.toList(),
          unorderedEquals([for (final (id, _, _) in kApiKeyChoices) id]));
      expect(apiKeySites.keys.toSet(), apiKeyPages.keys.toSet());
      expect(apiKeyPages.values.toSet(), hasLength(apiKeyPages.length));
      for (final MapEntry(key: id, value: page) in apiKeyPages.entries) {
        final uri = Uri.parse(page);
        expect(uri.scheme, 'https', reason: id);
        expect(uri.userInfo, isEmpty, reason: id);
        expect(uri.hasPort, isFalse, reason: id);
        expect(uri.hasQuery, isFalse, reason: id);
        expect(page, startsWith('https://${apiKeySites[id]!}'), reason: id);
      }
    });

    test('no key page is one where people pay', () {
      final pay = RegExp(
          'bill|pay|pric|plan|credit|top-?up|charge|recharge|balance|'
          'subscri|upgrade|checkout|purchase|buy|cart|order|wallet|cost|'
          'expense|finance|quota|usage',
          caseSensitive: false);
      for (final MapEntry(key: id, value: page) in apiKeyPages.entries) {
        expect(page, isNot(contains(pay)), reason: id);
        expect(page.toLowerCase(), matches(RegExp('api-?_?key|/keys')),
            reason: '$id: the page of the keys themselves');
      }
    });
  });

  group('OpenAI: a key no header can carry', () {
    test('a photo fails at once: nothing sent, no retry, no wait', () async {
      final store = _MemKeys();
      final s = await _settings('openai', {
        'openai_api_key': _badKey,
      }, store: store);
      final client = _IoLikeClient(_chatOk);
      final sleeps = <Duration>[];
      final a = OpenAiAnalyzer(
        s,
        client: client,
        sleep: (d) async => sleeps.add(d),
        normalizer: _asIs,
      );
      final out = await a.analyzePhoto(_photo);
      expect(client.attempts, 0);
      expect(sleeps, isEmpty);
      expect(out.analysis, isNull);
      // Like a key the provider rejects: the same for every photo until
      // the key is copied again.
      expect(out.retryable, isFalse);
      _expectUnsendableLine(out.error, 'OpenAI', _badKey);
      // The stored key is not changed.
      expect(s.openaiApiKey, _badKey);
      expect(store.data, {'openai_api_key': _badKey});
    });

    test('every bad character fails the same way', () async {
      for (final MapEntry(:key, :value) in _badKeys.entries) {
        final s = await _settings('openai', {'openai_api_key': value});
        final client = _IoLikeClient(_chatOk);
        final sleeps = <Duration>[];
        final out = await OpenAiAnalyzer(
          s,
          client: client,
          sleep: (d) async => sleeps.add(d),
          normalizer: _asIs,
        ).analyzePhoto(_photo);
        expect(client.attempts, 0, reason: key);
        expect(sleeps, isEmpty, reason: key);
        expect(isApiKeyUnsendableMessage(out.error), isTrue, reason: key);
        expect(out.error, isNot(contains(value)), reason: key);
      }
    });

    test('the chat, the key check and Test AI provider say the same', () async {
      final s = await _settings('openai', {'openai_api_key': _badKey});
      final client = _IoLikeClient(_chatOk);
      final a = OpenAiAnalyzer(s, client: client, sleep: (_) async {});
      final text = await a.textIntentOutcome('hi');
      expect(text.json, isNull);
      _expectUnsendableLine(text.error, 'OpenAI', _badKey);
      _expectUnsendableLine(await a.validateKey(_badKey), 'OpenAI', _badKey);
      final probe = await a.probeKey(_badKey);
      expect(probe.result, KeyProbeResult.rejected);
      _expectUnsendableLine(probe.message, 'OpenAI', _badKey);
      expect(await a.leftoverIntent(_photo, '{}'), isNull);
      expect(client.attempts, 0);
    });

    test('a good key is sent as before', () async {
      // Whitespace around a key is trimmed for the send, as it always was.
      final s = await _settings('openai', {
        'openai_api_key': ' sk-test-abc123\n',
      });
      final client = _IoLikeClient(_chatOk);
      final out = await OpenAiAnalyzer(
        s,
        client: client,
        sleep: (_) async {},
        normalizer: _asIs,
      ).analyzePhoto(_photo);
      expect(out.error, isNull);
      expect(
        client.sent.single.headers['Authorization'],
        'Bearer sk-test-abc123',
      );
    });
  });

  group('Anthropic: a key no header can carry', () {
    test('fails at once on every path, never repeating the key', () async {
      final s = await _settings('anthropic', {'anthropic_api_key': _badKey});
      final client = _IoLikeClient(_anthropicOk);
      final sleeps = <Duration>[];
      final a = AnthropicAnalyzer(
        s,
        client: client,
        sleep: (d) async => sleeps.add(d),
        normalizer: _asIs,
      );
      final out = await a.analyzePhoto(_photo);
      expect(out.retryable, isFalse);
      _expectUnsendableLine(out.error, 'Anthropic', _badKey);
      _expectUnsendableLine(
        (await a.textIntentOutcome('hi')).error,
        'Anthropic',
        _badKey,
      );
      final probe = await a.probeKey(_badKey);
      expect(probe.result, KeyProbeResult.rejected);
      _expectUnsendableLine(probe.message, 'Anthropic', _badKey);
      expect(client.attempts, 0);
      expect(sleeps, isEmpty);
    });

    test('a good key is sent as before', () async {
      final s = await _settings('anthropic', {
        'anthropic_api_key': 'sk-test-ant-123',
      });
      final client = _IoLikeClient(_anthropicOk);
      final out = await AnthropicAnalyzer(
        s,
        client: client,
        sleep: (_) async {},
        normalizer: _asIs,
      ).analyzePhoto(_photo);
      expect(out.error, isNull);
      expect(client.sent.single.headers['x-api-key'], 'sk-test-ant-123');
    });
  });

  group('OpenAI-compatible providers: a key no header can carry', () {
    test('a photo fails at once: nothing sent, no retry, no wait', () async {
      final s = await _settings('qwen', {'qwen_api_key': _badKey});
      final client = _IoLikeClient(_chatOk);
      final sleeps = <Duration>[];
      final a = OpenAiCompatAnalyzer(
        s,
        endpoint: Uri.parse('https://compat.invalid/v1/chat/completions'),
        label: 'Qwen',
        keyOf: (s) => s.qwenApiKey,
        modelOf: (s) => s.qwenModel,
        keySite: apiKeySites['qwen']!,
        client: client,
        sleep: (d) async => sleeps.add(d),
        normalizer: _asIs,
      );
      final out = await a.analyzePhoto(_photo);
      expect(client.attempts, 0);
      expect(sleeps, isEmpty);
      expect(out.retryable, isFalse);
      _expectUnsendableLine(out.error, 'Qwen', _badKey);
    });

    test('each provider names where its key is copied from', () async {
      final makers =
          <
            String,
            OpenAiCompatAnalyzer Function(AppSettings, {http.Client? client})
          >{
            'qwen': createQwenAnalyzer,
            'doubao': createDoubaoAnalyzer,
            'glm': createGlmAnalyzer,
            'deepseek': createDeepseekAnalyzer,
            'xai': createXaiAnalyzer,
            'openrouter': createOpenRouterAnalyzer,
          };
      for (final MapEntry(key: id, value: make) in makers.entries) {
        final s = await _settings(id, {'${id}_api_key': _badKey});
        final client = _IoLikeClient(_chatOk);
        final a = make(s, client: client);
        final label = _ids.entries.firstWhere((e) => e.value == id).key;
        _expectUnsendableLine(
          (await a.textIntentOutcome('hi')).error,
          label,
          _badKey,
        );
        final probe = await a.probeKey(_badKey);
        expect(probe.result, KeyProbeResult.rejected, reason: id);
        _expectUnsendableLine(probe.message, label, _badKey);
        expect(client.attempts, 0, reason: id);
      }
    });

    test('a good key is sent as before', () async {
      final s = await _settings('openrouter', {
        'openrouter_api_key': 'sk-test-or-v1-abc',
      });
      final client = _IoLikeClient(_chatOk);
      final text = await createOpenRouterAnalyzer(
        s,
        client: client,
      ).textIntentOutcome('hi');
      expect(text.error, isNull);
      expect(
        client.sent.single.headers['Authorization'],
        'Bearer sk-test-or-v1-abc',
      );
    });
  });

  group('Gemini: a key no request can carry', () {
    test('fails at once on every path, never repeating the key', () async {
      final store = _MemKeys();
      final s = await _settings('gemini', {
        'gemini_api_key': _badKey,
      }, store: store);
      // Its key goes in the address, percent-encoded: it was SENT, and
      // came back as a key Google rejected.
      final client = _IoLikeClient(_geminiBadKey);
      final sleeps = <Duration>[];
      final a = GeminiAnalyzer(
        s,
        client: client,
        sleep: (d) async => sleeps.add(d),
        normalizer: _asIs,
      );
      final out = await a.analyzePhoto(_photo);
      expect(out.retryable, isFalse);
      _expectUnsendableLine(out.error, 'Gemini', _badKey);
      _expectUnsendableLine(
        (await a.textIntentOutcome('hi')).error,
        'Gemini',
        _badKey,
      );
      _expectUnsendableLine(await a.validateKey(_badKey), 'Gemini', _badKey);
      final probe = await a.probeKey(_badKey);
      expect(probe.result, KeyProbeResult.rejected);
      _expectUnsendableLine(probe.message, 'Gemini', _badKey);
      expect(await a.leftoverIntent(_photo, '{}'), isNull);
      expect(client.attempts, 0);
      expect(sleeps, isEmpty);
      expect(s.geminiApiKey, _badKey);
      expect(store.data, {'gemini_api_key': _badKey});
    });

    test('a good key is sent as before', () async {
      final s = await _settings('gemini', {'gemini_api_key': 'AIza-test_123'});
      final client = _IoLikeClient(_geminiOk);
      final out = await GeminiAnalyzer(
        s,
        client: client,
        sleep: (_) async {},
        normalizer: _asIs,
      ).analyzePhoto(_photo);
      expect(out.error, isNull);
      expect(client.sent.single.url.queryParameters['key'], 'AIza-test_123');
    });
  });

  group('a dropped connection, whatever the key holds', () {
    // Gemini's key is in the address, and a transport error's text quotes
    // the address (ClientException's "uri="). Read as the error, the KEY's
    // characters chose the verdict: "429" or "quota" in a key made a
    // dropped connection a rate limit, "api_key" a rejected key (the
    // automatic scan's latch). Only the error's type is kept.
    const networkLine =
        'Error contacting Gemini (network or service issue). '
        'Please try again.';
    const keys = {
      'rate-limit digits': 'AIza-test-429-x',
      'a quota word': 'AIza-test-quota-x',
      'a rejected-key word': 'AIza-test-api_key-x',
    };

    test('Gemini says network on every path', () async {
      for (final MapEntry(key: why, value: key) in keys.entries) {
        final s = await _settings('gemini', {'gemini_api_key': key});
        final urls = <Uri>[];
        final a = GeminiAnalyzer(
          s,
          client: MockClient((req) async {
            urls.add(req.url);
            throw http.ClientException('Connection reset by peer', req.url);
          }),
          sleep: (_) async {},
          normalizer: _asIs,
        );
        final out = await a.analyzePhoto(_photo);
        expect(out.error, networkLine, reason: why);
        expect(
          classifyAnalysisError(out.error),
          AnalysisErrorKind.network,
          reason: why,
        );
        expect(out.retryable, isTrue, reason: why);
        expect(
          (await a.textIntentOutcome('hi')).error,
          networkLine,
          reason: why,
        );
        expect(await a.validateKey(key), networkLine, reason: why);
        final probe = await a.probeKey(key);
        expect(probe.result, KeyProbeResult.rateLimited, reason: why);
        expect(probe.message, networkLine, reason: why);
        // The address the error quoted held the key.
        expect(urls.first.queryParameters['key'], key, reason: why);
      }
    });

    test('no analyzer keeps a caught transport error\'s text', () {
      // The header providers never show their catch-all's text, so the
      // code is read: an untyped catch keeps the error's type, never the
      // error (`$e`, `${e}`, `e.toString()`), whose text can quote the
      // address or a header, and so the key.
      for (final path in [
        'lib/services/analyzer/gemini_analyzer.dart',
        'lib/services/analyzer/provider_analyzers.dart',
      ]) {
        final code = codeOf(appSource(path));
        var named = 0;
        for (final m in RegExp(
          r'\}\s*catch\s*\(\s*(\w+)\s*(?:,\s*\w+\s*)?\)',
        ).allMatches(code)) {
          final e = m.group(1)!;
          if (e == '_') continue;
          named++;
          final body = braceBlock(code, m.end);
          expect(
            body,
            isNot(
              matches(
                RegExp(
                  '\\\$$e(?![A-Za-z0-9_])|'
                  '\\\$\\{\\s*$e\\s*\\}|'
                  '\\b$e\\.toString\\(',
                ),
              ),
            ),
            reason: '$path: ${squeezed(body)}',
          );
        }
        expect(named, greaterThan(0), reason: '$path: no catch-all found');
      }
    });
  });

  group('the whole app analyzer', () {
    test('the active provider fails at once with its own line', () async {
      final s = await _settings('deepseek', {'deepseek_api_key': _badKey});
      final client = _IoLikeClient(_chatOk);
      final out = await MultiProviderAnalyzer(
        s,
        client: client,
      ).textIntentOutcome('hi');
      _expectUnsendableLine(out.error, 'DeepSeek', _badKey);
      expect(client.attempts, 0);
    });

    test(
      'no provider shows or logs a key, refused or lost in transport',
      () async {
        final logged = <String>[];
        final saved = debugPrint;
        debugPrint = (String? m, {int? wrapWidth}) => logged.add('$m');
        addTearDown(() => debugPrint = saved);
        for (final id in apiKeySites.keys) {
          // Refused on the phone.
          final s = await _settings(id, {'${id}_api_key': _badKey});
          final client = _IoLikeClient(_chatOk);
          final a = MultiProviderAnalyzer(s, client: client);
          final seen = [
            (await a.textIntentOutcome('hi')).error,
            (await a.probeKey(_badKey)).message,
            await a.validateKey(_badKey),
          ];
          expect(client.attempts, 0, reason: id);
          for (final line in seen) {
            expect(isApiKeyUnsendableMessage(line), isTrue, reason: id);
            expect(line, isNot(contains('sk-test')), reason: id);
          }
          // A sendable key, and a transport error whose text quotes it.
          const good = 'sk-test-quoted-123';
          final s2 = await _settings(id, {'${id}_api_key': good});
          final lost = MultiProviderAnalyzer(
            s2,
            client: MockClient(
              (req) async => throw http.ClientException(
                'Connection closed: $good ${req.headers}',
                req.url,
              ),
            ),
          );
          final lines = [
            (await lost.textIntentOutcome('hi')).error,
            (await lost.probeKey(good)).message,
            await lost.validateKey(good),
          ];
          for (final line in lines) {
            expect(line ?? '', isNot(contains(good)), reason: id);
          }
        }
        expect(logged.where((m) => m.contains('sk-test')), isEmpty);
      },
    );
  });

  group('Test AI provider', () {
    Future<List<DiagResult>> run(String provider, AppLocalizations l) {
      final settings = FakeSettings(apiKey: _badKey)..provider = provider;
      settings.apiKey = _badKey;
      final client = _IoLikeClient((_) => http.Response('ok', 404));
      return ProviderDiagnostics(
        settings: settings,
        analyzer: FakeAnalyzer(),
        l10n: l,
        client: client,
        testImage: () => _photo,
      ).run().toList();
    }

    test(
      'stops at Configuration and names where to copy the key (en)',
      () async {
        final en = AppLocalizationsEn();
        final results = await run('openai', en);
        expect(results, hasLength(1));
        final r = results.single;
        expect(r.stage, en.diagStageConfiguration);
        expect(r.status, DiagStatus.fail);
        expect(r.summary, en.diagKeyUnsendable);
        expect(
          r.summary,
          "The saved key has a character that can't be sent "
          '(an invisible space or a letter picked up by a copy, perhaps), so '
          'nothing was sent with it.',
        );
        expect(
          r.fix,
          'Copy the key again from platform.openai.com/api-keys, paste it in '
          'Settings, then re-run.',
        );
        for (final line in [r.summary, r.detail, r.fix]) {
          expect(line ?? '', isNot(contains('sk-test')));
        }
      },
    );

    test('says the same in Chinese', () async {
      final zh = AppLocalizationsZh();
      final r = (await run('glm', zh)).single;
      expect(
        r.summary,
        '保存的 Key 含有无法发送的字符（可能是复制时带上的不可见空格'
        '或字母），所以没有用它发送任何内容。',
      );
      expect(r.fix, '从 bigmodel.cn 重新复制 Key，粘贴到设置里，然后重新测试。');
      expect(r.detail, isNull);
    });

    test('a good key still goes on to the endpoint check', () async {
      final en = AppLocalizationsEn();
      final settings = FakeSettings(apiKey: 'sk-test-abc')..provider = 'openai';
      settings.apiKey = 'sk-test-abc';
      final results = await ProviderDiagnostics(
        settings: settings,
        analyzer: FakeAnalyzer()
          ..nextTextIntent = {'ok': true}
          ..nextPhotoOutcome = const AnalysisOutcome(
            analysis: {'is_food': false, 'reason': 'a test disc'},
            isFood: false,
            wall: Duration.zero,
          ),
        l10n: en,
        client: _IoLikeClient((_) => http.Response('ok', 404)),
        testImage: () => _photo,
      ).run().take(2).toList();
      expect(results.first.status, DiagStatus.pass);
      expect(results[1].stage, en.diagStageEndpoint);
    });
  });
}
