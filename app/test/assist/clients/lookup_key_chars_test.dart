// A pasted key with a character no request header can carry, on the
// restaurant lookups (hunt h4-keys2; the photo analyzers' twin is
// test/analyzer/api_key_chars_test.dart). dart:io refused such a header
// before anything left the phone, with a FormatException that quotes the
// key, and every lookup client read that as a dropped connection: a
// transient "network" failure, counted and charged at its worst case
// against the day's lookup budget, and asked again at the next sweep.
// Every lookup client now refuses such a key at once: nothing sent,
// nothing counted or charged, the non-transient code of a rejected key,
// and a line that never quotes the key. A good key is sent as before.
import 'dart:convert';

import 'package:calorie_tracker/core/server_transport.dart'
    show kServerKeyUnsendableMessage;
import 'package:calorie_tracker/services/analyzer/api_key_chars.dart';
import 'package:calorie_tracker/services/assist/clients/anthropic_lookup_client.dart';
import 'package:calorie_tracker/services/assist/clients/http_lookup_client.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_clients.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_cost.dart';
import 'package:calorie_tracker/services/assist/clients/openrouter_lookup_client.dart';
import 'package:calorie_tracker/services/assist/clients/responses_lookup_client.dart';
import 'package:calorie_tracker/services/assist/clients/server_lookup_client.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

/// package:http's IOClient as far as a header goes: dart:io refuses a
/// value with a character outside printable ASCII (a tab aside) before
/// anything is sent, with a FormatException that quotes the whole value
/// (sdk/lib/_http/http_headers.dart, _validateValue). A request it lets
/// through gets [reply].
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

/// Counts what the day's ledger was asked to count and charge.
class _Budget implements LookupBudget {
  final List<double> starts = [];
  final List<LookupCost> spends = [];
  @override
  bool tryStartLookup(double worstCaseUsd) {
    starts.add(worstCaseUsd);
    return true;
  }

  @override
  void recordSpend(LookupCost cost) => spends.add(cost);
}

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

typedef _Direct = ({
  HttpLookupClient Function(
          String Function() key, http.Client client, LookupBudget b)
      make,
  String header,
  String Function(String key) value,
  String fixture,
  String site,
});

final Map<String, _Direct> _direct = {
  'Anthropic': (
    make: (k, c, b) =>
        AnthropicLookupClient(apiKey: k, client: c, budget: b),
    header: 'x-api-key',
    value: (k) => k,
    fixture: 'anthropic_found.json',
    site: 'console.anthropic.com',
  ),
  'OpenRouter': (
    make: (k, c, b) => OpenRouterLookupClient(
        apiKey: k,
        modelOf: () => '~google/gemini-flash-latest',
        client: c,
        budget: b),
    header: 'authorization',
    value: (k) => 'Bearer $k',
    fixture: 'openrouter_found.json',
    site: 'openrouter.ai/keys',
  ),
  'OpenAI': (
    make: (k, c, b) =>
        OpenAiLookupClient(apiKey: k, client: c, budget: b),
    header: 'authorization',
    value: (k) => 'Bearer $k',
    fixture: 'openai_found.json',
    site: 'platform.openai.com/api-keys',
  ),
  'xAI': (
    make: (k, c, b) => XaiLookupClient(
        apiKey: k,
        modelOf: () => 'grok-4.7',
        client: c,
        budget: b,
        policy: const LookupCostPolicy(maxUsdPerLookup: 0.20)),
    header: 'authorization',
    value: (k) => 'Bearer $k',
    fixture: 'xai_found.json',
    site: 'console.x.ai',
  ),
};

class _Keys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

Future<AppSettings> _serverSettings(String key) async {
  SharedPreferences.setMockInitialValues({});
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(), keyStore: _Keys());
  await s.setProvider(AiProvider.server);
  await s.setServerBaseUrl('https://bitewise.example.net');
  await s.setServerApiKey(key);
  await s.setServerBackend('claude');
  return s;
}

http.Response _queued(http.BaseRequest _) => http.Response(
    jsonEncode({'state': 'queued', 'job_id': 'job_abcdefgh01'}), 202,
    headers: {'content-type': 'application/json; charset=utf-8'});

/// The failure a key no header can carry must be: the code of a rejected
/// key, not transient, with a line that never quotes it.
void _expectRefused(LookupOutcome o, String key, String line) {
  expect(o.kind, LookupOutcomeKind.failed, reason: '${o.failure}');
  expect(o.failure!.code, LookupFailureCode.auth);
  expect(o.failure!.transient, isFalse);
  expect(o.failure!.message, line);
  expect(o.failure!.message, isNot(contains(key)));
  expect(o.failure!.message, isNot(contains('sk-test')));
  expect('${o.failure}', isNot(contains('sk-test')));
  expect(o.cost.httpCalls, 0);
  expect(o.cost.usd, 0);
  expect(o.raw, isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final MapEntry(key: provider, value: d) in _direct.entries) {
    group(provider, () {
      for (final MapEntry(key: what, value: key) in _badKeys.entries) {
        test('a key with a $what: nothing sent, counted or charged; '
            'a rejected key', () async {
          final io = _IoLikeClient((_) => fixture200(d.fixture));
          final budget = _Budget();
          final o = await d
              .make(() => key, io, budget)
              .submit(bigMacRequest, chainDomains: mcdDomains);
          expect(io.attempts, 0, reason: 'nothing leaves the phone');
          expect(budget.starts, isEmpty, reason: 'not counted against the day');
          expect(budget.spends, isEmpty, reason: 'nothing charged');
          _expectRefused(o, key, apiKeyUnsendableMessage(provider, d.site));
          expect(isApiKeyUnsendableMessage(o.failure!.message), isTrue);
        });
      }

      test('a good key is sent unchanged (trimmed, as before)', () async {
        final io = _IoLikeClient((_) => fixture200(d.fixture));
        final budget = _Budget();
        final o = await d
            .make(() => '  sk-test-AbC_123-xyz\n', io, budget)
            .submit(bigMacRequest, chainDomains: mcdDomains);
        expect(o.kind, LookupOutcomeKind.done, reason: '${o.failure}');
        expect(io.attempts, 1);
        expect(io.sent.single.headers[d.header] ??
            io.sent.single.headers[d.header.toLowerCase()],
            d.value('sk-test-AbC_123-xyz'));
        expect(budget.starts, hasLength(1));
      });

      test('a key read at the next lookup is checked again', () async {
        var key = 'sk-test-​abc';
        final io = _IoLikeClient((_) => fixture200(d.fixture));
        final budget = _Budget();
        final c = d.make(() => key, io, budget);
        final first = await c.submit(bigMacRequest);
        expect(first.failure?.code, LookupFailureCode.auth);
        key = 'sk-test-abc';
        final second = await c.submit(bigMacRequest);
        expect(second.kind, LookupOutcomeKind.done, reason: '${second.failure}');
        expect(io.attempts, 1);
      });
    });
  }

  test('from Settings through the router: a saved key with a zero-width '
      'space sends nothing and costs nothing', () async {
    SharedPreferences.setMockInitialValues(
        {'settings.provider': AiProvider.anthropic.name});
    final settings = await AppSettings.load(
        prefs: await SharedPreferences.getInstance(),
        keyStore: _Keys()..data['anthropic_api_key'] = 'sk-test-\u200Babc');
    expect(settings.anthropicApiKey, 'sk-test-\u200Babc',
        reason: 'the stored key is not changed');
    final io = _IoLikeClient((_) => fixture200('anthropic_found.json'));
    final budget = _Budget();
    final o = await ProviderLookupRouter(settings, client: io, budget: budget)
        .submit(bigMacRequest, expectedRecipient: LookupRecipient.anthropic);
    expect(io.attempts, 0);
    expect(budget.starts, isEmpty);
    expect(budget.spends, isEmpty);
    _expectRefused(o, 'sk-test-\u200Babc',
        apiKeyUnsendableMessage('Anthropic', 'console.anthropic.com'));
  });

  group('the own server (Claude Plan)', () {
    // dart:io's own rule (serverKeySendable), as ServerAnalyzer's: a space
    // or a tab goes out, to be judged by the server.
    const serverBad = {
      'zero-width space': 'upload-​key',
      'no-break space inside': 'upload- key',
      'accented letter': 'uplöad-key',
      'emoji': 'upload-\u{1F600}key',
      'line break inside': 'upload-\nkey',
    };
    for (final MapEntry(key: what, value: key) in serverBad.entries) {
      test('an upload key with a $what: nothing sent or counted', () async {
        final io = _IoLikeClient(_queued);
        final budget = _Budget();
        final c = ServerLookupClient(await _serverSettings(key),
            client: io, budget: budget);
        final stamp = c.lookupSupport().recipientStamp;
        final o = await c.submit(bigMacRequest,
            chainDomains: mcdDomains,
            expectedRecipient: LookupRecipient.claudePlan,
            expectedRecipientStamp: stamp);
        expect(io.attempts, 0, reason: 'nothing leaves the phone');
        expect(budget.starts, isEmpty, reason: 'not counted against the day');
        _expectRefused(o, 'upload-', kServerKeyUnsendableMessage);
        expect(o.failure!.message, isNot(contains(key)));

        final p = await c.poll('job_abcdefgh01');
        expect(io.attempts, 0, reason: 'a poll sends nothing either');
        _expectRefused(p, 'upload-', kServerKeyUnsendableMessage);
      });
    }

    test('a good upload key is sent unchanged', () async {
      final io = _IoLikeClient(_queued);
      final budget = _Budget();
      final c = ServerLookupClient(await _serverSettings('upload-key 1\t2'),
          client: io, budget: budget);
      final o = await c.submit(bigMacRequest,
          chainDomains: mcdDomains,
          expectedRecipient: LookupRecipient.claudePlan,
          expectedRecipientStamp: c.lookupSupport().recipientStamp);
      expect(o.kind, LookupOutcomeKind.pending, reason: '${o.failure}');
      expect(io.sent.single.headers['X-API-Key'] ??
          io.sent.single.headers['x-api-key'], 'upload-key 1\t2');
      expect(budget.starts, hasLength(1));
    });
  });
}
