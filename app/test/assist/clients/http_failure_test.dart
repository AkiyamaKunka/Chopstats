// HTTP failure classification: the lookup clients must read a provider's
// answer exactly as the photo analyzers do. The parity group runs ONE
// status/body matrix through classifyHttpFailure and through the real
// analyzers' probeKey (whose result is a pure function of the analyzers'
// private classification), so a rule changed on one side alone fails here.
// The 'every rule of both ladders' group pins each one's whole answer
// (code, message, retries) for every status/body rule they read.
import 'dart:convert';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/assist/clients/http_failure.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Keys implements SecureKeyStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

String _err(String type, String message, {String? code}) => jsonEncode({
      'error': {
        'type': type,
        'message': message,
        'code': ?code,
      }
    });

/// Claude's replies at a spending limit, as its page on rate limits has
/// them (platform.claude.com/docs/en/api/rate-limits): the limit the
/// customer set, for the organization or for one workspace, and the one of
/// the customer's usage tier, quoted whole.
String _claudeOwnLimit(String limit) => jsonEncode({
      'type': 'error',
      'error': {
        'type': 'invalid_request_error',
        'message': 'You have reached your specified $limit. You will regain '
            'access on 2026-10-01 at 00:00 UTC.',
      },
    });
const String _claudeTierLimit =
    '{"type":"error","error":{"type":"rate_limit_error","message":"You have '
    'reached your API usage limits: your organization has crossed its monthly '
    'API usage threshold, set based on your organization\'s API tier. You will '
    'regain access on 2026-09-01 at 00:00 UTC.","details":{"error_code":'
    '"enforced_spend_limit_reached"}},"request_id":'
    '"req_018EeWyXxfu5pfWkrYcMdjWG"}';

/// (status, body, expected code, expected transient)
/// OpenRouter's `error.metadata`, where it says what a 403 is about
/// (openrouter.ai/docs/api_reference/errors-and-debugging).
String _openRouter(int code, Map<String, Object?> metadata) => jsonEncode({
      'error': {'code': code, 'message': 'x', 'metadata': metadata}
    });
final String _keyLimit = _openRouter(
    403, {'limit_source': 'openrouter_key_limit', 'limit_usd': 50});

/// openrouter.ai/docs/api_reference/limits, its example without the
/// `remedy_hint`.
const String _inFlight =
    '{"error":{"code":402,"message":"This request would exceed your available '
    'credits given your current in-flight requests. Retry after in-flight '
    'requests settle, or add credits.","metadata":{"reason":'
    '"in_flight_budget_exhausted","limit_source":'
    '"openrouter_in_flight_budget"}}}';

final List<(int, String, LookupFailureCode, bool)> matrix = [
  (401, _err('authentication_error', 'invalid x-api-key'),
      LookupFailureCode.auth, false),
  (403, _err('permission_error', 'no access'), LookupFailureCode.auth, false),
  (401, '<html>Sign in to Wi-Fi</html>', LookupFailureCode.captivePortal,
      true),
  (400, _err('invalid_request_error', 'Incorrect API key provided'),
      LookupFailureCode.auth, false),
  (402, _err('payment_required', 'Insufficient credits'),
      LookupFailureCode.billing, true),
  (429, _err('insufficient_quota', 'quota', code: 'insufficient_quota'),
      LookupFailureCode.billing, true),
  (400,
      _err('invalid_request_error',
          'Your credit balance is too low to access the Anthropic API.'),
      LookupFailureCode.billing, true),
  (400, _claudeOwnLimit('API usage limits'), LookupFailureCode.billing, true),
  (429, _claudeTierLimit, LookupFailureCode.billing, true),
  (403, _keyLimit, LookupFailureCode.billing, true),
  (403, _err('forbidden', 'Country not supported',
          code: 'unsupported_country_region_territory'),
      LookupFailureCode.regionBlocked, true),
  (404, _err('not_found_error', 'model: claude-haiku-9'),
      LookupFailureCode.modelNotFound, false),
  (429, _err('rate_limit_error', 'slow down'), LookupFailureCode.rateLimited,
      true),
  (408, _err('timeout', 'Your request timed out'), LookupFailureCode.server,
      true),
  (500, _err('api_error', 'internal'), LookupFailureCode.server, true),
  (529, _err('overloaded_error', 'Overloaded'), LookupFailureCode.server,
      true),
  (503, 'upstream connect error', LookupFailureCode.server, true),
  (302, '', LookupFailureCode.captivePortal, true),
  (400, _err('invalid_request_error', 'max_tokens: must be positive'),
      LookupFailureCode.badRequest, false),
  (422, _err('unprocessable', 'nope'), LookupFailureCode.badRequest, false),
];

/// What the photo analyzers make of one reply: analyzePhoto's error, its
/// retryable flag and the HTTP calls it made (3 = retried in place),
/// probeKey's result and message, and validateKey's answer (null = the key
/// is accepted).
typedef _Photo = ({
  String error,
  bool retryable,
  int calls,
  KeyProbeResult probe,
  String? probeMessage,
  String? validate,
});

/// What a lookup client makes of it: classifyHttpFailure.
typedef _Lookup = ({LookupFailureCode code, bool transient, String message});

const String _billingMsg =
    'Provider balance or credits exhausted — check your Vendor billing.';
const String _regionMsg =
    'Vendor is not available from your current network region (check the '
    'VPN).';
const String _netMsg =
    'Error contacting the provider (network or service issue).';
const String _authMsg = 'The provider rejected the API key. Check Settings.';
const String _rateMsg = 'Provider rate/spend limit hit — will retry later.';
const String _hint = 'Vendor model not found — check the hint.';

const _Photo _billingP = (
  error: _billingMsg,
  retryable: true,
  calls: 1,
  probe: KeyProbeResult.outOfCredit,
  probeMessage: _billingMsg,
  validate: null,
);
const _Photo _regionP = (
  error: _regionMsg,
  retryable: true,
  calls: 1,
  probe: KeyProbeResult.regionBlocked,
  probeMessage: _regionMsg,
  validate: _regionMsg,
);

/// A portal or proxy answering (a non-JSON 401/403, a 3xx).
const _Photo _portalP = (
  error: _netMsg,
  retryable: true,
  calls: 1,
  probe: KeyProbeResult.rateLimited,
  probeMessage: _netMsg,
  validate: _netMsg,
);
const _Photo _authP = (
  error: _authMsg,
  retryable: false,
  calls: 1,
  probe: KeyProbeResult.rejected,
  probeMessage: null,
  validate: _authMsg,
);
const _Photo _rateP = (
  error: _rateMsg,
  retryable: true,
  calls: 1,
  probe: KeyProbeResult.rateLimited,
  probeMessage: _rateMsg,
  validate: null,
);
const _Photo _serverP = (
  error: _netMsg,
  retryable: true,
  calls: 3,
  probe: KeyProbeResult.rateLimited,
  probeMessage: _netMsg,
  validate: _netMsg,
);

/// This one request was declined for its content.
const String _declinedMsg = 'Vendor declined to analyze this photo.';
const _Photo _declinedP = (
  error: _declinedMsg,
  retryable: false,
  calls: 1,
  probe: KeyProbeResult.unclear,
  probeMessage: _declinedMsg,
  validate: _declinedMsg,
);

/// A refusal no rule knows. The key check, which it does not answer, says
/// what the provider [said].
_Photo _failedP(int status, [String? said]) => (
  error: 'Provider request failed: HTTP $status',
  retryable: false,
  calls: 1,
  probe: KeyProbeResult.unclear,
  probeMessage: 'Provider request failed: HTTP $status'
      '${said == null ? '' : ' — $said'}',
  validate: 'Provider request failed: HTTP $status',
);

/// OpenAI's 400 for an output limit its thinking models cannot write
/// anything in, as posted in github.com/nesszer/Win-CodexBar issue 524.
const String _outputLimit =
    '{ "error": { "message": "Could not finish the message because max_tokens '
    'or model output limit was reached. Please try again with higher '
    'max_tokens.", "type": "invalid_request_error", "param": null, "code": '
    'null } }';

_Photo _modelP(String message) => (
  error: message,
  retryable: false,
  calls: 1,
  probe: KeyProbeResult.modelNotFound,
  probeMessage: message,
  validate: message,
);

const _Lookup _billingL = (
  code: LookupFailureCode.billing,
  transient: true,
  message: _billingMsg,
);
const _Lookup _regionL = (
  code: LookupFailureCode.regionBlocked,
  transient: true,
  message: _regionMsg,
);
const _Lookup _authL = (
  code: LookupFailureCode.auth,
  transient: false,
  message: 'key rejected',
);
const _Lookup _modelL = (
  code: LookupFailureCode.modelNotFound,
  transient: false,
  message: 'Vendor model not found (unknown or retired).',
);
const _Lookup _declinedL = (
  code: LookupFailureCode.refused,
  transient: false,
  message: 'content filter',
);
const _Lookup _rateL = (
  code: LookupFailureCode.rateLimited,
  transient: true,
  message: 'HTTP 429',
);

_Lookup _nonJsonL(int status) => (
  code: LookupFailureCode.captivePortal,
  transient: true,
  message: 'HTTP $status non-JSON reply (captive portal or proxy page)',
);
_Lookup _redirectL(int status) => (
  code: LookupFailureCode.captivePortal,
  transient: true,
  message: 'HTTP $status redirect (captive portal or proxy)',
);
_Lookup _serverL(int status) => (
  code: LookupFailureCode.server,
  transient: true,
  message: 'HTTP $status',
);
_Lookup _badRequestL(int status) => (
  code: LookupFailureCode.badRequest,
  transient: false,
  message: 'HTTP $status',
);

String _code(String code) => jsonEncode({
      'error': {'code': code, 'message': 'x'}
    });

/// (status, body, the lookup answer, the photo answer without a 404 hint,
/// and with one when that differs)
final List<(int, String, _Lookup, _Photo, _Photo?)> _ladderRows = [
  // Exhausted billing: each signature, at its own status only.
  (402, '{}', _billingL, _billingP, null),
  (402, '<html>Payment Required</html>', _billingL, _billingP, null),
  (429, _code('insufficient_quota'), _billingL, _billingP, null),
  (429, _code('1113'), _billingL, _billingP, null),
  (403, _code('AccountOverdueError'), _billingL, _billingP, null),
  // Before the non-JSON 401/403 rule.
  (403, 'AccountOverdue', _billingL, _billingP, null),
  (400, _code('Arrearage'), _billingL, _billingP, null),
  (400, _err('invalid_request_error', 'Your credit balance is too low.'),
      _billingL, _billingP, null),
  (400, _claudeOwnLimit('API usage limits'), _billingL, _billingP, null),
  (400, _claudeOwnLimit('workspace API usage limits'), _billingL, _billingP,
      null),
  (429, _claudeTierLimit, _billingL, _billingP, null),
  (429, _code('billing_not_active'), _billingL, _billingP, null),
  (403, _code('billing_not_active'), _authL, _authP, null),
  (429, _code('SetLimitExceeded'), _billingL, _billingP, null),
  (403, _code('SetLimitExceeded'), _authL, _authP, null),
  (429, _err('x', 'has exhausted its free trial quota for the [x] model.'),
      _billingL, _billingP, null),
  // The code beside that sentence also stands for a full queue.
  (429, _code('QuotaExceeded'), _rateL, _rateP, null),
  (429, _claudeOwnLimit('API usage limits'), _rateL, _rateP, null),
  (400, _code('enforced_spend_limit_reached'), _badRequestL(400),
      _failedP(400, 'x'), null),
  (403, _keyLimit, _billingL, _billingP, null),
  (403, _code('AllocationQuota.FreeTierOnly'), _billingL, _billingP, null),
  (403, _code('OperationDenied.ServiceOverdue'), _billingL, _billingP, null),
  (403,
      _err('access_denied',
          'Access denied, please make sure your account is in good standing.'),
      _billingL, _billingP, null),
  (429, _openRouter(429, {'limit_source': 'openrouter_key_limit'}), _rateL,
      _rateP, null),
  (402, _openRouter(402, {'limit_source': 'openrouter_credits'}), _billingL,
      _billingP, null),
  // A balance lent to the requests still running: a short wait.
  (402, _inFlight,
      (
        code: LookupFailureCode.rateLimited,
        transient: true,
        message: 'HTTP 402',
      ),
      _rateP, null),
  (403, _openRouter(403, {'limit_source': 'openrouter_in_flight_budget'}),
      _billingL, _billingP, null),
  (400, _code('AllocationQuota.FreeTierOnly'), _badRequestL(400),
      _failedP(400, 'x'), null),
  (401, _code('insufficient_quota'), _authL, _authP, null),
  (403, _code('1113'), _authL, _authP, null),
  (400, _code('1113'), _badRequestL(400), _failedP(400, 'x'), null),
  (429, _code('Arrearage'), _rateL, _rateP, null),
  (429, _code('AccountOverdueError'), _rateL, _rateP, null),
  (500, _err('api_error', 'credit balance is too low'), _serverL(500),
      _serverP, null),
  // A region refusal: at any status, after billing, before the rest.
  (403, _code('unsupported_country_region_territory'), _regionL, _regionP,
      null),
  (400, _code('unsupported_country_region_territory'), _regionL, _regionP,
      null),
  (401, 'unsupported_country_region_territory', _regionL, _regionP, null),
  (404, _code('unsupported_country_region_territory'), _regionL, _regionP,
      null),
  (302, 'unsupported_country_region_territory', _regionL, _regionP, null),
  (500, _code('unsupported_country_region_territory'), _regionL, _regionP,
      null),
  (429, '{"code": "insufficient_quota unsupported_country_region_territory"}',
      _billingL, _billingP, null),
  // A 401/403 that is not a JSON object: a portal or proxy answering.
  (401, '<html>Sign in to Wi-Fi</html>', _nonJsonL(401), _portalP, null),
  (403, '<html>403 Forbidden</html>', _nonJsonL(403), _portalP, null),
  (401, '', _nonJsonL(401), _portalP, null),
  (401, '[]', _nonJsonL(401), _portalP, null),
  (403, '"Unauthorized"', _nonJsonL(403), _portalP, null),
  // One request declined for its content, with a rejected key's status.
  (403, _openRouter(403, {'error_type': 'content_policy_violation'}),
      _declinedL, _declinedP, null),
  (403, _openRouter(403, {'error_type': 'refusal'}), _declinedL, _declinedP,
      null),
  (403, _openRouter(403, {'flagged_input': 'x'}), _declinedL, _declinedP,
      null),
  (400, _openRouter(400, {'error_type': 'refusal'}), _badRequestL(400),
      _failedP(400, 'x'), null),
  // The providers in mainland China decline with a 400 and a code of their
  // own: Qwen's in both its forms, Ark's, GLM's.
  for (final code in [
    'data_inspection_failed',
    'DataInspectionFailed',
    'SensitiveContentDetected',
    'SensitiveContentDetected.SevereViolation',
    'InputTextSensitiveContentDetected',
    'OutputTextSensitiveContentDetected',
    'InputTextRiskDetection',
    'InputImageRiskDetection',
    'OutputTextRiskDetection',
    '1301',
  ])
    (400, _code(code), _declinedL, _declinedP, null),
  // Ark's check of the content that failed itself declined nothing.
  (400, _code('ContentSecurityDetectionError'), _badRequestL(400),
      _failedP(400, 'x'), null),
  // The key rejected.
  (403, _openRouter(403, {'patterns': <String>[]}), _authL, _authP, null),
  (401, '{"error": "Unauthorized"}', _authL, _authP, null),
  (403, _code('forbidden'), _authL, _authP, null),
  (400, '{"error": "Incorrect API key provided: xa***zz."}', _authL, _authP,
      null),
  (400, 'Incorrect API key provided', _authL, _authP, null),
  (400, '{"error": "Incorrect API key", "code": "1211"}', _authL, _authP,
      null),
  // The model.
  (404, _code('model_not_found'), _modelL,
      _modelP('Provider request failed: HTTP 404'), _modelP(_hint)),
  (404, 'Incorrect API key', _modelL,
      _modelP('Provider request failed: HTTP 404'), _modelP(_hint)),
  (400, _code('1211'), _modelL,
      _modelP('Vendor model not found — check the model name in Settings.'),
      _modelP(_hint)),
  (429, _code('1211'), _rateL, _rateP, null),
  // Inside a 400: web search disabled (lookups only) before "1211".
  (400, '{"error": "Web search is not enabled", "code": "1211"}',
      (
        code: LookupFailureCode.searchDisabled,
        transient: false,
        message: 'Web search is disabled for this Vendor organization.',
      ),
      _modelP('Vendor model not found — check the model name in Settings.'),
      _modelP(_hint)),
  (400, _err('invalid_request_error', 'Web search is not enabled.'),
      (
        code: LookupFailureCode.searchDisabled,
        transient: false,
        message: 'Web search is disabled for this Vendor organization.',
      ),
      _failedP(400, 'Web search is not enabled.'), null),
  // A redirect: a portal or proxy.
  for (final s in [300, 301, 302, 307, 399])
    (s, '', _redirectL(s), _portalP, null),
  // Rate limits and the provider's own trouble.
  (429, _err('rate_limit_error', 'slow down'), _rateL, _rateP, null),
  for (final s in [408, 500, 502, 503, 529, 599])
    (s, 'upstream error', _serverL(s), _serverP, null),
  // Everything else is a bad request.
  (400, _err('invalid_request_error', 'max_tokens: must be positive'),
      _badRequestL(400), _failedP(400, 'max_tokens: must be positive'), null),
  // The model ran and had no room to answer: a photo says so, and the key
  // works.
  (400, _outputLimit, _badRequestL(400),
      (
        error: "The AI's answer was too long and was cut off.",
        retryable: false,
        calls: 1,
        probe: KeyProbeResult.ok,
        probeMessage: null,
        validate: null,
      ),
      null),
  // A refusal no rule knows that names the key is about the key.
  (400, _err('invalid_request_error', 'Invalid api_key format'),
      _badRequestL(400),
      (
        error: 'Provider request failed: HTTP 400',
        retryable: false,
        calls: 1,
        probe: KeyProbeResult.rejected,
        probeMessage: 'Provider request failed: HTTP 400',
        validate: 'Provider request failed: HTTP 400',
      ),
      null),
  for (final s in [418, 422, 600])
    (s, '{}', _badRequestL(s), _failedP(s), null),
  // No service answers with another 2xx than 200, but a Wi-Fi sign-in does,
  // with a 204: the photo is kept.
  for (final s in [201, 204]) (s, '{}', _badRequestL(s), _portalP, null),
];

KeyProbeResult _expectedProbe(LookupFailureCode code, bool transient) =>
    switch (code) {
      LookupFailureCode.billing => KeyProbeResult.outOfCredit,
      LookupFailureCode.regionBlocked => KeyProbeResult.regionBlocked,
      LookupFailureCode.modelNotFound => KeyProbeResult.modelNotFound,
      LookupFailureCode.auth => KeyProbeResult.rejected,
      _ when transient => KeyProbeResult.rateLimited,
      _ => KeyProbeResult.unclear,
    };

/// A row's test name: its status and its whole body. A body cut short gave
/// three 400 rows one name, and an empty body left a name that starts its
/// neighbours' names, so neither a failure nor `--plain-name` could single
/// out the row.
String _rowName(int status, String body) =>
    '$status ${body.isEmpty ? '(empty body)' : body}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('classifyHttpFailure', () {
    for (final (status, body, code, transient) in matrix) {
      test(_rowName(status, body), () {
        final f = classifyHttpFailure(status, body, providerLabel: 'Anthropic');
        expect(f.code, code);
        expect(f.transient, transient);
      });
    }

    test('web search disabled by an org admin is its own permanent code', () {
      final f = classifyHttpFailure(
          400,
          _err('invalid_request_error',
              'Web search is not enabled for this organization.'),
          providerLabel: 'Anthropic');
      expect(f.code, LookupFailureCode.searchDisabled);
      expect(f.transient, isFalse);
    });

    test("a provider's sentence: bounded, and absent without one", () {
      expect(providerSentence(_err('x', ' Bad request. ')), 'Bad request.');
      expect(providerSentence('{"code":"x","error":"No such parameter"}'),
          'No such parameter');
      for (final none in ['', '<html>', '[]', '{}', '{"error":{}}', _err('x', ' ')]) {
        expect(providerSentence(none), isNull, reason: none);
      }
      final long = providerSentence(_err('x', '啊' * 500))!;
      expect(long.runes, hasLength(200));
      expect(long, endsWith('…'));
      // The key goes before the cut, which could leave half of it.
      final quoted = _err('x', '${'a' * 190} test-key-0123456789');
      expect(providerSentence(quoted, key: 'test-key-0123456789'),
          '${'a' * 190} …');
    });

    test("Qwen's insufficient_quota is a limit per second or per minute",
        () {
      // help.aliyun.com/zh/model-studio/error-code: OpenAI's words for an
      // empty balance, listed as throttling.
      LookupFailureCode of(String message) => classifyHttpFailure(
              429,
              _err('insufficient_quota', message, code: 'insufficient_quota'),
              providerLabel: 'Qwen')
          .code;
      expect(of('You exceeded your current quota, please check your plan and '
          'billing details.'), LookupFailureCode.rateLimited);
      expect(of('Allocated quota exceeded, please increase your quota limit.'),
          LookupFailureCode.rateLimited);
      expect(of('Free allocated quota exceeded.'), LookupFailureCode.billing);
    });

    test('what OpenRouter and Claude say in words of their own', () {
      LookupFailureCode of(int status, String body, String providerLabel) =>
          classifyHttpFailure(status, body, providerLabel: providerLabel).code;
      const noModel = '{"error":{"message":"x/y is not a valid model ID",'
          '"code":400}}';
      expect(of(400, noModel, 'OpenRouter'), LookupFailureCode.modelNotFound);
      expect(of(400, noModel, 'Anthropic'), LookupFailureCode.badRequest);
      const noNetwork =
          '{"error":{"type":"forbidden","message":"Request not allowed"}}';
      expect(of(403, noNetwork, 'Anthropic'), LookupFailureCode.regionBlocked);
      expect(of(403, noNetwork, 'OpenRouter'), LookupFailureCode.auth);
    });

    test('messages never echo the body (it can quote the request)', () {
      for (final (status, body, _, _) in matrix) {
        final f = classifyHttpFailure(status, body, providerLabel: 'X');
        if (body.length > 12) {
          expect(f.message.contains(body), isFalse, reason: '$status');
        }
      }
    });

    test('an error object inside a 200 is classified by its code', () {
      expect(
          classifyHttpFailureFromErrorObject(
                  402, {'code': 402, 'message': 'credits'})
              .code,
          LookupFailureCode.billing);
      expect(
          classifyHttpFailureFromErrorObject(
                  502, {'code': 502, 'message': 'Provider returned error'})
              .code,
          LookupFailureCode.server);
    });

    test('outcome kinds', () {
      LookupOutcomeKind k(LookupFailureCode c) =>
          outcomeKindFor(LookupFailure(c, transient: true));
      expect(k(LookupFailureCode.rateLimited), LookupOutcomeKind.rateLimited);
      expect(k(LookupFailureCode.dailyCap), LookupOutcomeKind.rateLimited);
      expect(k(LookupFailureCode.network), LookupOutcomeKind.offline);
      expect(k(LookupFailureCode.captivePortal), LookupOutcomeKind.offline);
      expect(k(LookupFailureCode.timeout), LookupOutcomeKind.failed);
      expect(k(LookupFailureCode.auth), LookupOutcomeKind.failed);
      expect(k(LookupFailureCode.costCap), LookupOutcomeKind.failed);
    });
  });

  // Every status/body rule either ladder reads, with each one's whole
  // answer: the lookup's code, transience and message, and the photo's
  // error, retryability, HTTP calls, key probe and key check.
  group('every rule of both ladders', () {
    final photo = Uint8List.fromList(List.filled(64, 7));
    Future<List<(String, AnalyzerService)>> analyzers(http.Client c) async {
      SharedPreferences.setMockInitialValues({});
      final s = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: _Keys());
      OpenAiCompatAnalyzer vendor({String? hint}) => OpenAiCompatAnalyzer(s,
          endpoint: Uri.parse('https://api.vendor.example/v1/chat'),
          label: 'Vendor',
          keyOf: (_) => 'test-key',
          modelOf: (_) => 'vision-1',
          notFoundHint: hint,
          client: c,
          sleep: (_) async {},
          normalizer: (b) async => b);
      return [('no 404 hint', vendor()), ('a 404 hint', vendor(hint: _hint))];
    }

    for (final (status, body, lookup, plain, hinted) in _ladderRows) {
      test(_rowName(status, body), () async {
        final f = classifyHttpFailure(status, body, providerLabel: 'Vendor');
        expect((code: f.code, transient: f.transient, message: f.message),
            lookup,
            reason: 'classifyHttpFailure');
        var calls = 0;
        final client = MockClient((_) async {
          calls++;
          return http.Response(body, status);
        });
        for (final (name, analyzer) in await analyzers(client)) {
          calls = 0;
          final out = await analyzer.analyzePhoto(photo);
          final photoCalls = calls;
          final probe = await analyzer.probeKey('test-key');
          final validate = await analyzer.validateKey('test-key');
          expect(
              (
                error: out.error,
                retryable: out.retryable,
                calls: photoCalls,
                probe: probe.result,
                probeMessage: probe.message,
                validate: validate,
              ),
              name == 'a 404 hint' ? hinted ?? plain : plain,
              reason: name);
        }
      });
    }
  });

  // A failing row's test name must say which row broke, and `--plain-name`
  // with that name must run that row alone.
  test("each row's test name picks out that row alone", () {
    final clashes = [
      for (final names in [
        [for (final (status, body, _, _) in matrix) _rowName(status, body)],
        [
          for (final (status, body, _, _, _) in _ladderRows)
            _rowName(status, body)
        ],
      ])
        for (final name in names)
          if (names.where((other) => other.contains(name)).length > 1) name,
    ];
    expect(clashes, isEmpty,
        reason: "each is another row's name too, or inside another's");
  });

  group('parity with the photo analyzers (probeKey)', () {
    Future<AppSettings> settings() async {
      SharedPreferences.setMockInitialValues({});
      return AppSettings.load(
          prefs: await SharedPreferences.getInstance(), keyStore: _Keys());
    }

    for (final (status, body, code, transient) in matrix) {
      test('$status → ${code.name}', () async {
        final s = await settings();
        final client = MockClient((_) async => http.Response(body, status));
        for (final analyzer in <AnalyzerService>[
          OpenAiAnalyzer(s, client: client),
          AnthropicAnalyzer(s, client: client),
          createOpenRouterAnalyzer(s, client: client),
        ]) {
          final probe = await analyzer.probeKey('test-key');
          expect(probe.result, _expectedProbe(code, transient),
              reason: '${analyzer.runtimeType} on $status');
        }
      });
    }
  });
}
