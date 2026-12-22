// Leftovers blamed the photo for everything: no network, a wrong key, an
// empty balance and a busy service all read "Couldn't estimate the leftovers
// from that photo". Every analyzer now gives the line the same photo added
// as a meal fails with, and asks a busy service again as often.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/outcome_text.dart' show leftoverFailureText;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gemini_analyzer_test.dart' show dailyQuotaBody, geminiOk;
import 'server_analyzer_test.dart' show MemoryKeyStore, serverSettings;

final _photo = Uint8List.fromList(List.filled(64, 7));

http.Response _error(int status, String code, [String message = 'x']) =>
    http.Response(
        jsonEncode({
          'error': {'code': code, 'message': message}
        }),
        status);

/// The own server's 503.
http.Response _refusal(String reason, Object? retry) => http.Response(
    jsonEncode(
        {'error': 'claude_unavailable', 'reason': reason, 'retry': ?retry}),
    503);

/// The analyzer of [provider] with a key, each wait added to [waits].
Future<AnalyzerService> _analyzer(AiProvider provider, http.Client client,
    {List<Duration>? waits,
    Future<Uint8List?> Function(Uint8List)? normalizer}) async {
  Future<void> sleep(Duration d) async => waits?.add(d);
  final decode = normalizer ?? (b) async => b;
  if (provider == AiProvider.server) {
    return ServerAnalyzer(await serverSettings(allowed: true),
        client: client, sleep: sleep, normalizer: decode);
  }
  SharedPreferences.setMockInitialValues({});
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: MemoryKeyStore());
  await s.setProvider(provider);
  OpenAiCompatAnalyzer compat(OpenAiCompatAnalyzer built) =>
      OpenAiCompatAnalyzer(s,
          endpoint: built.endpoint,
          label: built.label,
          keyOf: built.keyOf,
          modelOf: built.modelOf,
          notFoundHint: built.notFoundHint,
          client: client,
          sleep: sleep,
          normalizer: decode);
  switch (provider) {
    case AiProvider.gemini:
      await s.setGeminiApiKey('k');
      return GeminiAnalyzer(s,
          client: client, sleep: sleep, normalizer: decode);
    case AiProvider.openai:
      await s.setOpenaiApiKey('k');
      return OpenAiAnalyzer(s,
          client: client, sleep: sleep, normalizer: decode);
    case AiProvider.anthropic:
      await s.setAnthropicApiKey('k');
      return AnthropicAnalyzer(s,
          client: client, sleep: sleep, normalizer: decode);
    case AiProvider.qwen:
      await s.setQwenApiKey('k');
      return compat(createQwenAnalyzer(s));
    case AiProvider.deepseek:
      await s.setDeepseekApiKey('k');
      return compat(createDeepseekAnalyzer(s));
    default:
      throw UnimplementedError(provider.name);
  }
}

void main() {
  // What goes wrong, the answer (null: none, there is no connection), and
  // the kind the app words.
  final failures = <(AiProvider, String, http.Response?, AnalysisErrorKind)>[
    (
      AiProvider.openai,
      'a wrong key',
      _error(401, 'invalid_api_key'),
      AnalysisErrorKind.rejectedKey
    ),
    (
      AiProvider.openai,
      'no credit',
      _error(429, 'insufficient_quota'),
      AnalysisErrorKind.billing
    ),
    (
      AiProvider.openai,
      'a rate limit',
      _error(429, 'rate_limit_exceeded'),
      AnalysisErrorKind.rateLimited
    ),
    (AiProvider.openai, 'no network', null, AnalysisErrorKind.network),
    (
      AiProvider.openai,
      "a Wi-Fi's sign-in page",
      http.Response('<html>Sign in</html>', 200),
      AnalysisErrorKind.network
    ),
    (
      AiProvider.deepseek,
      'no balance',
      _error(402, 'invalid_request_error', 'Insufficient Balance'),
      AnalysisErrorKind.billing
    ),
    (
      AiProvider.anthropic,
      'an overload',
      http.Response(
          '{"type":"error","error":{"type":"overloaded_error",'
          '"message":"Overloaded"}}',
          529),
      AnalysisErrorKind.network
    ),
    (
      AiProvider.qwen,
      'an unknown model',
      _error(404, 'model_not_found'),
      AnalysisErrorKind.badModel
    ),
    (AiProvider.gemini, 'no network', null, AnalysisErrorKind.network),
    (
      AiProvider.gemini,
      'an overload',
      http.Response(
          '{"error":{"code":503,"message":"The model is overloaded.",'
          '"status":"UNAVAILABLE"}}',
          503),
      AnalysisErrorKind.network
    ),
    (
      AiProvider.gemini,
      'a photo it asks for once more',
      http.Response(
          '{"error":{"code":400,"message":"Unable to process input image. '
          'Please retry or report","status":"INVALID_ARGUMENT"}}',
          400),
      AnalysisErrorKind.badPhoto
    ),
    (
      AiProvider.gemini,
      'the daily limit',
      http.Response(dailyQuotaBody, 429),
      AnalysisErrorKind.quotaPaused
    ),
    (AiProvider.server, 'no network', null, AnalysisErrorKind.network),
    (
      AiProvider.server,
      "a Wi-Fi's sign-in page",
      http.Response('<html>Sign in</html>', 200),
      AnalysisErrorKind.network
    ),
    (
      AiProvider.server,
      'its own trouble',
      http.Response('Internal Server Error', 500),
      AnalysisErrorKind.network
    ),
    (
      AiProvider.server,
      'a wrong upload key',
      http.Response('{"error":"Unauthorized"}', 401),
      AnalysisErrorKind.rejectedKey
    ),
    (
      AiProvider.server,
      'a closed usage window',
      _refusal('You have hit your usage limit.', 'later'),
      AnalysisErrorKind.serverError
    ),
    (
      AiProvider.server,
      'a model its plan refuses',
      _refusal('Fable 5 requires usage credits', false),
      AnalysisErrorKind.modelRefused
    ),
    (
      AiProvider.server,
      'a request it does not know',
      http.Response('{"error":"bad_model"}', 400),
      AnalysisErrorKind.serverRejected
    ),
    (
      AiProvider.server,
      'another web server at its address',
      http.Response('<html>Not Found</html>', 404),
      AnalysisErrorKind.noServerKey
    ),
    (
      AiProvider.server,
      'an answer another plan paid for',
      http.Response(
          jsonEncode({
            'ok': true,
            'analysis': {'is_food': true},
            'leftover': {'same_meal': true},
            'analyzed_by': 'glm',
          }),
          200),
      AnalysisErrorKind.unknown
    ),
  ];

  for (final (provider, name, answer, kind) in failures) {
    test('${provider.name}, $name: the line of a meal photo', () async {
      Future<(T, int)> ask<T>(
          Future<T> Function(AnalyzerService a) call) async {
        var sent = 0;
        final analyzer = await _analyzer(provider, MockClient((_) async {
          sent++;
          return answer ?? (throw http.ClientException('no route'));
        }));
        return (await call(analyzer), sent);
      }

      final (meal, mealSent) = await ask((a) => a.analyzePhoto(_photo));
      final (left, leftSent) =
          await ask((a) => askLeftover(a, _photo, '{}'));
      expect(left.json, isNull);
      expect(classifyAnalysisError(left.error), kind, reason: left.error);
      if (kind != AnalysisErrorKind.quotaPaused) {
        // (Its line has the minutes left.)
        expect(left.error, meal.error);
      }
      if (provider != AiProvider.server) {
        // The own server's estimate waits only on its busy verdict.
        expect(leftSent, mealSent);
      }
    });
  }

  const estimate = '{"same_meal": true, "leftover_fraction": 0.5}';
  for (final (provider, body) in [
    (
      AiProvider.openai,
      jsonEncode({
        'choices': [
          {
            'message': {'content': estimate}
          }
        ]
      })
    ),
    (AiProvider.gemini, geminiOk(estimate)),
  ]) {
    test('${provider.name}: busy once, then the estimate', () async {
      final waits = <Duration>[];
      var sent = 0;
      final analyzer = await _analyzer(
          provider,
          MockClient((_) async => ++sent == 1
              ? http.Response('{"error":{"status":"UNAVAILABLE"}}', 503)
              : http.Response(body, 200)),
          waits: waits);
      final left = await askLeftover(analyzer, _photo, '{}');
      expect(left.json, {'same_meal': true, 'leftover_fraction': 0.5});
      expect(left.error, isNull);
      expect(sent, 2);
      expect(waits, [const Duration(seconds: 5)]);
    });
  }

  test('no answer in time: not sent again, the user waits on the screen',
      () async {
    for (final provider in [
      AiProvider.openai,
      AiProvider.gemini,
      AiProvider.server,
    ]) {
      var sent = 0;
      final analyzer = await _analyzer(provider, MockClient((_) async {
        sent++;
        throw TimeoutException('90 s');
      }));
      final left = await askLeftover(analyzer, _photo, '{}');
      expect(classifyAnalysisError(left.error), AnalysisErrorKind.network,
          reason: provider.name);
      expect(sent, 1, reason: provider.name);
    }
  });

  test("an answer without an estimate gives no reason: it is the photo's",
      () async {
    for (final (provider, body) in [
      (
        AiProvider.openai,
        '{"choices":[{"message":{"content":"I see an empty plate."}}]}'
      ),
      (AiProvider.openai, '{"choices":[{"message":{"content":null}}]}'),
      (AiProvider.gemini, geminiOk('I see an empty plate.')),
      (AiProvider.gemini, '{"candidates":[{"finishReason":"OTHER"}]}'),
    ]) {
      final analyzer = await _analyzer(
          provider, MockClient((_) async => http.Response(body, 200)));
      final left = await askLeftover(analyzer, _photo, '{}');
      expect(left.json, isNull, reason: provider.name);
      expect(left.error, isNull, reason: provider.name);
    }
  });

  // telegram_bot.py answers a run without a usable estimate with a 503. "Pick
  // it again later" had the user pay for the same run once more.
  test("the own server's run without an estimate: sent once, and the line is "
      "the photo's, as with any other service", () async {
    var sent = 0;
    final analyzer = await _analyzer(AiProvider.server, MockClient((_) async {
      sent++;
      return _refusal(
          'the estimation ran but produced no usable result', false);
    }));
    final left = await askLeftover(analyzer, _photo, '{}');
    expect(left.json, isNull);
    expect(sent, 1);
    for (final l in <AppLocalizations>[
      AppLocalizationsEn(),
      AppLocalizationsZh(),
    ]) {
      expect(leftoverFailureText(l, left.error), l.leftoverFailed);
    }
  });

  test('a photo that cannot be decoded: nothing is sent', () async {
    for (final provider in [
      AiProvider.openai,
      AiProvider.gemini,
      AiProvider.server,
    ]) {
      final analyzer = await _analyzer(
          provider, MockClient((_) async => fail('no request expected')),
          normalizer: (_) async => null);
      final left = await askLeftover(analyzer, _photo, '{}');
      expect(classifyAnalysisError(left.error), AnalysisErrorKind.badPhoto,
          reason: provider.name);
    }
  });

  test('the own server, when nothing can be sent to it: why, before the '
      'photo is decoded', () async {
    final elsewhere = await serverSettings(allowed: true);
    await elsewhere.setServerBaseUrl('https://b.example');
    for (final (settings, line) in [
      (await serverSettings(url: null), contains('No server address')),
      (await serverSettings(key: null), contains('No server address')),
      (await serverSettings(url: 'http://10.0.0.5'),
          equals(kServerNeedsHttpsMessage)),
      (await serverSettings(url: 'https://10.0.0.5:5OOO'),
          contains('not a valid web address')),
      (elsewhere, equals(kServerKeyOtherHostMessage)),
      (await serverSettings(key: 'k\u200b1'),
          equals(kServerKeyUnsendableMessage)),
    ]) {
      final analyzer = ServerAnalyzer(settings,
          client: MockClient((_) async => fail('no request expected')),
          normalizer: (_) async => fail('no decode expected'));
      final left = await askLeftover(analyzer, _photo, '{}');
      expect(left.error, line);
      expect(classifyAnalysisError(left.error),
          AnalysisErrorKind.noServerKey);
    }
  });
}
