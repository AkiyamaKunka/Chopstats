// The mainland edition asks one AI host, dashscope.aliyuncs.com
// (core/mainland_edition.dart). Whatever the user had chosen before,
// whatever asks and whenever the edition comes on, no request leaves for
// another AI service or for the user's own server: photos, leftovers, text,
// key checks, restaurant lookups, Test This Provider and Garmin's numbers.
import 'dart:async';
import 'dart:convert';

import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_contract_adapter.dart';
import 'package:calorie_tracker/services/garmin_client.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'server_analyzer_test.dart' show MemoryKeyStore;

/// Where each service answers.
const _hostOf = {
  AiProvider.gemini: 'generativelanguage.googleapis.com',
  AiProvider.openai: 'api.openai.com',
  AiProvider.anthropic: 'api.anthropic.com',
  AiProvider.server: 'server.test',
  AiProvider.qwen: 'dashscope.aliyuncs.com',
  AiProvider.doubao: 'ark.cn-beijing.volces.com',
  AiProvider.glm: 'open.bigmodel.cn',
  AiProvider.deepseek: 'api.deepseek.com',
  AiProvider.xai: 'api.x.ai',
  AiProvider.openrouter: 'openrouter.ai',
};

/// The services with a restaurant lookup.
const _withLookup = {
  AiProvider.anthropic,
  AiProvider.openrouter,
  AiProvider.server,
};

/// What a working service answers to [r], each API in its own form.
http.Response _answer(http.Request r) {
  const text = '{"is_food": false, "ok": true}';
  final Object body = switch (r.url.host) {
    'server.test' => {
        'ok': true,
        'result': {'ok': true},
        'analysis': {'is_food': false},
      },
    'generativelanguage.googleapis.com' => {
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
      },
    'api.anthropic.com' => {
        'content': [
          {'type': 'text', 'text': text}
        ],
        'stop_reason': 'end_turn',
      },
    _ => {
        'choices': [
          {
            'message': {'content': text},
            'finish_reason': 'stop',
          }
        ]
      },
  };
  return http.Response(jsonEncode(body), 200,
      headers: {'content-type': 'application/json'});
}

/// [chosen] in use, and every service set up: its key (the own server's
/// address as well) and the user's consent.
Future<AppSettings> _allSetUp(AiProvider chosen,
    {Set<AiProvider>? allowed}) async {
  SharedPreferences.setMockInitialValues({});
  final settings = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: MemoryKeyStore());
  final store = createSettingsStore(settings);
  await settings.setServerBaseUrl('https://server.test');
  for (final p in AiProvider.values) {
    await store.update(provider: p.name, apiKey: '${p.name}-key');
    if (allowed == null || allowed.contains(p)) {
      await settings.setAiConsent(settings.activeAiConsentRoute, granted: true);
    }
  }
  await settings.setProvider(chosen);
  return settings;
}

final _photo = defaultDiagnosticImage();

final _dish = LookupRequest.compose({
  'items': [
    {'name': 'Chicken burrito bowl', 'qty': 1, 'unit': 'bowl', 'brand': 'Chipotle'}
  ],
  'chains': ['chipotle'],
});

/// Everything that asks the service in use something.
Map<String, Future<Object?> Function()> _analyzerCalls(
    AppSettings settings, http.Client client) {
  final analyzer = MultiProviderAnalyzer(settings, client: client);
  return {
    'photo': () => analyzer.analyzePhoto(_photo),
    'photo with the meals of its day': () =>
        analyzer.analyzePhoto(_photo, recentMeals: [
          {'meal_id': 1, 'meal_description': 'Rice', 'total_calories': 200}
        ]),
    'text': () => analyzer.textIntent('what did I eat'),
    'text with reason': () => analyzer.textIntentOutcome('what did I eat'),
    'leftovers': () => analyzer.leftoverIntent(_photo, '{}'),
    'leftovers with reason': () => analyzer.leftoverOutcome(_photo, '{}'),
    'key check': () => analyzer.validateKey(settings.activeApiKey!),
    'key probe': () => analyzer.probeKey(settings.activeApiKey!),
    'lookup': () {
      final support = analyzer.lookupSupport();
      return analyzer.submit(_dish,
          expectedRecipient: support.recipient,
          expectedRecipientStamp: support.recipientStamp);
    },
    'lookup job': () => analyzer.poll('job_abcdefgh01'),
  };
}

/// And everything else that makes requests: Test This Provider, and what
/// goes to the user's own server whichever service is in use.
Map<String, Future<Object?> Function()> _otherCalls(
    AppSettings settings, http.Client client) {
  final server = ServerAnalyzer(settings, client: client);
  return {
    'Test This Provider': () => ProviderDiagnostics(
          settings: createSettingsStore(settings),
          analyzer: MultiProviderAnalyzer(settings, client: client),
          l10n: AppLocalizationsEn(),
          client: client,
        ).run().toList(),
    'Garmin': () =>
        makeGarminDailyFetch(settings, client: client)('2026-10-20'),
    'Connect Claude': server.startClaudeAuth,
    'its code': () => server.completeClaudeAuth('code'),
    'its state': server.serverLoginState,
    'what the server has': server.serverFeatures,
  };
}

/// [body] without the waits between two tries of one call (5, 10, … 30
/// seconds); its deadlines, a minute and a half and more, stay.
Future<T> _hurried<T>(Future<T> Function() body) => runZoned(body,
    zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, wait, run) => parent.createTimer(
            zone, wait <= const Duration(seconds: 30) ? Duration.zero : wait,
            run)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => debugMainlandEditionOverride = null);

  for (final chosen in AiProvider.values) {
    test('${chosen.name} chosen: in the edition only Qwen is asked, and '
        'elsewhere it is', () async {
      final settings = await _allSetUp(chosen);
      final asked = <String>{};
      final client = MockClient((r) async {
        asked.add(r.url.host);
        return _answer(r);
      });
      Future<Map<String, Set<String>>> hosts() async {
        final out = <String, Set<String>>{};
        for (final MapEntry(key: what, value: call) in {
          ..._analyzerCalls(settings, client),
          ..._otherCalls(settings, client),
        }.entries) {
          asked.clear();
          await call();
          out[what] = {...asked};
        }
        return out;
      }

      const own = {
        'Garmin',
        'Connect Claude',
        'its code',
        'its state',
        'what the server has',
      };
      final elsewhere = await hosts();
      for (final MapEntry(key: what, value: seen) in elsewhere.entries) {
        final looksUp = _withLookup.contains(chosen);
        expect(
            seen,
            switch (what) {
              _ when own.contains(what) => {'server.test'},
              'lookup' => looksUp ? {_hostOf[chosen]} : <String>{},
              // Only the own server has jobs to ask about.
              'lookup job' =>
                chosen == AiProvider.server ? {'server.test'} : <String>{},
              _ => {_hostOf[chosen]},
            },
            reason: what);
      }

      debugMainlandEditionOverride = true;
      final edition = await hosts();
      for (final MapEntry(key: what, value: seen) in edition.entries) {
        expect(
            seen,
            own.contains(what) || what.startsWith('lookup')
                ? <String>{}
                : {'dashscope.aliyuncs.com'},
            reason: what);
      }
    });
  }

  test('nor is Qwen asked before the user allowed it', () async {
    final settings =
        await _allSetUp(AiProvider.gemini, allowed: {AiProvider.gemini});
    final asked = <Uri>[];
    final client = MockClient((r) async {
      asked.add(r.url);
      return _answer(r);
    });
    debugMainlandEditionOverride = true;
    expect(settings.activeApiKey, 'qwen-key');
    await _hurried(() async {
      for (final call in _analyzerCalls(settings, client).values) {
        await call();
      }
    });
    expect(asked, isEmpty);
    await settings.setAiConsent('qwen', granted: true);
    await _analyzerCalls(settings, client)['photo']!();
    expect(asked.single.host, 'dashscope.aliyuncs.com');
  });

  // A call goes on with the service it started with. The edition coming on
  // meanwhile stops it: at its first request, or between two tries.
  group('a call under way when the edition comes on', () {
    for (final chosen
        in AiProvider.values.where((p) => p != AiProvider.qwen)) {
      test('${chosen.name}: sends nothing more', () async {
        final settings = await _allSetUp(chosen);
        final asked = <String>[];
        void Function()? answered;
        final client = MockClient((r) async {
          asked.add(r.url.host);
          answered?.call();
          return http.Response('{"reason": "Busy.", "retry": true}', 503);
        });
        for (final what in [
          'photo',
          'leftovers with reason',
          // Only the own server's text waits for its turn.
          if (chosen == AiProvider.server) 'text with reason',
        ]) {
          debugMainlandEditionOverride = null;
          answered = null;
          asked.clear();
          await _hurried(_analyzerCalls(settings, client)[what]!);
          expect(asked.length, greaterThan(1),
              reason: '$what: a busy service is asked again');

          asked.clear();
          answered = () => debugMainlandEditionOverride = true;
          await _hurried(_analyzerCalls(settings, client)[what]!);
          expect(asked, [_hostOf[chosen]], reason: '$what: between two tries');

          debugMainlandEditionOverride = null;
          asked.clear();
          await _hurried(() {
            final call = _analyzerCalls(settings, client)[what]!();
            debugMainlandEditionOverride = true;
            return call;
          });
          if (!what.startsWith('text')) {
            expect(asked, isEmpty, reason: '$what: being prepared');
          }
        }
      });
    }

    test('a photo is kept for a later scan', () async {
      final settings = await _allSetUp(AiProvider.gemini);
      final client = MockClient((r) async => fail('sent to ${r.url.host}'));
      final outcome = await _hurried(() {
        final photo =
            MultiProviderAnalyzer(settings, client: client).analyzePhoto(_photo);
        debugMainlandEditionOverride = true;
        return photo;
      });
      expect((outcome.analysis, outcome.retryable), (null, true));
    });
  });
}
