// The page behind Test This Provider says how many AI requests a run uses.
// This counts them with the app's own analyzers over a fake network where
// every service answers: the key check, the text and the photo with an API
// key; the text and the photo with the own server, whose key check asks no
// AI.
import 'dart:convert';

import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryKeyStore implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// What a working service answers to [r]: each API in its own form.
http.Response _answer(http.Request r) {
  const text = '{"is_food": false, "ok": true}';
  final Object body;
  if (r.url.host == 'server.test') {
    body = {
      'ok': true,
      'status': 'ok',
      'result': {'ok': true},
      'analysis': {'is_food': false},
    };
  } else if (r.url.host.contains('googleapis')) {
    body = {
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': text}
            ]
          },
          'finishReason': 'STOP',
        }
      ]
    };
  } else if (r.url.host.contains('anthropic')) {
    body = {
      'content': [
        {'type': 'text', 'text': text}
      ],
      'stop_reason': 'end_turn',
    };
  } else {
    body = {
      'choices': [
        {
          'message': {'content': text},
          'finish_reason': 'stop',
        }
      ]
    };
  }
  return http.Response(jsonEncode(body), 200,
      headers: {'content-type': 'application/json'});
}

void main() {
  for (final provider in AiProvider.values) {
    final own = provider == AiProvider.server;
    test('${provider.name}: ${own ? 2 : 3} AI requests', () async {
      SharedPreferences.setMockInitialValues(const {});
      final settings = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: _MemoryKeyStore());
      await settings.setProvider(provider);
      if (own) await settings.setServerBaseUrl('https://server.test');
      final store = createSettingsStore(settings);
      await store.update(apiKey: 'test-key');

      // A GET is the check that the address answers; /api/auth_check is the
      // own server's word on its upload key.
      final asked = <String>[];
      final client = MockClient((r) async {
        if (r.method == 'POST' && r.url.path != '/api/auth_check') {
          asked.add(r.url.path);
        }
        return _answer(r);
      });
      final rows = await ProviderDiagnostics(
        settings: store,
        analyzer: MultiProviderAnalyzer(settings, client: client),
        l10n: AppLocalizationsEn(),
        client: client,
      ).run().toList();

      expect({for (final r in rows) r.stage: r.status}.values.toSet(),
          {DiagStatus.pass},
          reason: 'every check ran and passed');
      expect(asked, hasLength(own ? 2 : 3), reason: '$asked');
    });
  }

  test('the page says so', () {
    expect(AppLocalizationsEn().diagIntro,
        endsWith('uses up to three small AI requests.'));
    expect(AppLocalizationsZh().diagIntro, endsWith('最多会用掉三次很小的 AI 请求。'));
  });
}
