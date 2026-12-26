// A photo is decoded before it is sent, and a busy service is asked again
// after waits that add up to a minute or two. Stop Sharing in Settings says
// that nothing more is sent, and Back on Leftovers ends the estimate for the
// user: neither may be followed by another upload.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/services/analyzer/consent_watch.dart'
    show sendNotAllowedMessage;
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/analyzer/platform_decode.dart'
    show isHeadlessEngine;
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'server_analyzer_test.dart' show MemoryKeyStore;

final _photo = Uint8List.fromList(List.filled(64, 7));

/// What each service answers while it is busy.
http.Response _busy(AiProvider provider) => switch (provider) {
      AiProvider.server => http.Response(
          jsonEncode({
            'error': 'claude_unavailable',
            'reason': 'busy with another photo',
            'retry': true,
          }),
          503),
      AiProvider.gemini => http.Response(
          '{"error":{"code":503,"message":"The model is overloaded.",'
          '"status":"UNAVAILABLE"}}',
          503),
      _ => http.Response('{"error":{"message":"Overloaded"}}', 503),
    };

Future<AppSettings> _settings(AiProvider provider) async {
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: MemoryKeyStore());
  await s.setProvider(provider);
  switch (provider) {
    case AiProvider.gemini:
      await s.setGeminiApiKey('k');
    case AiProvider.server:
      await s.setServerBaseUrl('https://srv.example');
      await s.setServerApiKey('k');
    default:
      await s.setOpenaiApiKey('k');
  }
  await s.setAiConsent(s.activeAiConsentRoute, granted: true);
  return s;
}

/// The analyzer of the provider chosen in [s]. [onWait] runs during each
/// wait between two tries.
AnalyzerService _analyzer(AppSettings s, http.Client client,
    {Future<void> Function()? onWait,
    Future<Uint8List?> Function(Uint8List)? normalizer}) {
  Future<void> sleep(Duration _) async => onWait?.call();
  final decode = normalizer ?? (b) async => b;
  return switch (s.provider) {
    AiProvider.gemini =>
      GeminiAnalyzer(s, client: client, sleep: sleep, normalizer: decode),
    AiProvider.server =>
      ServerAnalyzer(s, client: client, sleep: sleep, normalizer: decode),
    _ => OpenAiAnalyzer(s, client: client, sleep: sleep, normalizer: decode),
  };
}

const _providers = [AiProvider.gemini, AiProvider.openai, AiProvider.server];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Runs [call] against a busy [provider]: its error line and the number
  /// of requests.
  Future<(String?, int)> ask(AiProvider provider,
      Future<String?> Function(AnalyzerService a) call,
      {Future<void> Function(AppSettings s)? onWait}) async {
    final s = await _settings(provider);
    var sent = 0;
    final analyzer = _analyzer(s, MockClient((_) async {
      sent++;
      return _busy(provider);
    }), onWait: () async => onWait?.call(s));
    return (await call(analyzer), sent);
  }

  Future<void> stopSharing(AppSettings s) =>
      s.setAiConsent(s.activeAiConsentRoute, granted: false);

  Future<String?> meal(AnalyzerService a) async {
    final out = await a.analyzePhoto(_photo);
    expect(out.retryable, isTrue, reason: 'the photo is kept');
    return out.error;
  }

  Future<String?> leftover(AnalyzerService a) async =>
      (await askLeftover(a, _photo, '{}')).error;

  Future<String?> chat(AnalyzerService a) async =>
      (await askTextIntent(a, 'two eggs')).error;

  for (final provider in _providers) {
    for (final (name, call) in [
      ('a meal photo', meal),
      ('a leftover photo', leftover),
      // (Only the own server's busy verdict makes a message wait.)
      if (provider == AiProvider.server) ('a message', chat),
    ]) {
      test('${provider.name}, $name: Stop Sharing during the wait, and '
          'nothing is sent again', () async {
        final (kept, tries) = await ask(provider, call);
        expect(tries, greaterThan(1), reason: 'premise: it is sent again');

        final (stopped, sent) =
            await ask(provider, call, onWait: stopSharing);
        expect(sent, 1);
        expect(stopped, kept, reason: 'the failure that led to the wait');
      });
    }

    test('${provider.name}: Stop Sharing while the photo is decoded: it is '
        'not sent at all, and a meal photo is kept', () async {
      for (final (name, call) in [('meal', meal), ('leftover', leftover)]) {
        final s = await _settings(provider);
        var sent = 0;
        final analyzer = _analyzer(s, MockClient((_) async {
          sent++;
          return _busy(provider);
        }), normalizer: (b) async {
          await stopSharing(s);
          return b;
        });
        expect(await call(analyzer),
            name == 'meal' ? sendNotAllowedMessage : isNull);
        expect(sent, 0, reason: name);
      }
    });

    test('${provider.name}: a leftover photo is not sent again for a screen '
        'the user has left', () async {
      var left = false;
      final (error, sent) = await ask(
          provider,
          (a) async => (await askLeftover(a, _photo, '{}',
                  stillWanted: () => !left))
              .error,
          onWait: (_) async => left = true);
      expect(sent, 1);
      expect(classifyAnalysisError(error), isNot(AnalysisErrorKind.unknown));
    });

    test('${provider.name}: a leftover photo left while it is decoded is not '
        'sent at all', () async {
      final s = await _settings(provider);
      var left = false;
      var sent = 0;
      final analyzer = _analyzer(s, MockClient((_) async {
        sent++;
        return _busy(provider);
      }), normalizer: (b) async {
        left = true;
        return b;
      });
      final out = await askLeftover(analyzer, _photo, '{}',
          stillWanted: () => !left);
      expect(out.json, isNull);
      expect(sent, 0);
    });
  }

  // A described meal waits in the list while the own server is busy; the x
  // of its row takes it out.
  test('server: words nobody waits for any more are not sent again',
      () async {
    var left = false;
    final (error, sent) = await ask(
        AiProvider.server,
        (a) async =>
            (await askTextIntent(a, 'two eggs', stillWanted: () => !left))
                .error,
        onWait: (_) async => left = true);
    expect(sent, 1);
    expect(classifyAnalysisError(error), isNot(AnalysisErrorKind.unknown));
  });

  test('a photo Gemini asks for once more: not after Stop Sharing, and it is '
      'kept, not failed', () async {
    final s = await _settings(AiProvider.gemini);
    var sent = 0;
    final analyzer = _analyzer(
        s,
        MockClient((_) async {
          sent++;
          return http.Response(
              '{"error":{"code":400,"message":"Unable to process input '
              'image. Please retry or report","status":"INVALID_ARGUMENT"}}',
              400);
        }),
        onWait: () => stopSharing(s));
    final out = await analyzer.analyzePhoto(_photo);
    expect(sent, 1);
    expect(out.retryable, isTrue);
  });

  test('the background engine: Stop Sharing in the open app beside it is read '
      'after the wait', () async {
    isHeadlessEngine = true;
    addTearDown(() => isHeadlessEngine = false);
    final background = await _settings(AiProvider.gemini);
    var sent = 0;
    final analyzer = _analyzer(background, MockClient((_) async {
      sent++;
      return _busy(AiProvider.gemini);
    }), onWait: () async {
      // The open app's own engine: another copy of the same settings.
      final app = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: MemoryKeyStore());
      await stopSharing(app);
      expect(background.hasAiConsent('gemini'), isTrue,
          reason: 'premise: the background copy does not know yet');
    });
    await analyzer.analyzePhoto(_photo);
    expect(sent, 1);
  });
}
