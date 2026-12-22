// Refusals that come with a rejected key's status, or with the words of an
// empty balance, and mean something else: the account, the Google project,
// or this one photo. Read as a bad key, each sent the user to make new keys
// that could not help and stopped the automatic scan for a day.
//
// Every body is a provider's own: from the documentation page named beside
// it, or, where it says so, from a topic of Google's developer forum
// (discuss.ai.google.dev). Each goes through that provider's real analyzer.
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart';
import 'package:calorie_tracker/services/analyzer/provider_analyzers.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'server_analyzer_test.dart' show MemoryKeyStore;

String _gemini403(String message, {String details = ''}) =>
    '{"error": {"code": 403, "message": "$message", '
    '"status": "PERMISSION_DENIED"$details}}';

/// aistudio.google.com/docs/troubleshooting names the code and not where in
/// the reply it stands: here as the reason of an ErrorInfo.
final _verification = _gemini403('The caller does not have permission',
    details: ', "details": [{"@type": '
        '"type.googleapis.com/google.rpc.ErrorInfo", "reason": '
        '"FREE_TIER_VERIFICATION_REQUIRED", "domain": "googleapis.com"}]');

/// openrouter.ai/docs/api_reference/errors-and-debugging, quoted whole.
const _openRouterBudget =
    '{"error":{"code":403,"message":"Budget limit exceeded (weekly limit). '
    'Contact your org admin. \$52.00 of \$50.00 used; resets '
    '2026-10-12T00:00:00.000Z.","metadata":{"limit_source":'
    '"openrouter_guardrail_budget","remedy_hint":"Wait for the budget window '
    'to reset (see metadata.resets_at), or ask your org admin to raise the '
    'guardrail budget.","scope":"workspace_default_member","limit_usd":50,'
    '"spend_usd":52,"resets_at":"2026-10-12T00:00:00.000Z"}}}';
const _openRouterGuardrail =
    '{"error":{"code":403,"message":"Request blocked: prompt injection '
    'patterns detected","metadata":{"patterns":["ignore all previous '
    'instructions"]}}}';

/// The same page: the fields its moderation and its two typed codes fill.
const _openRouterFlagged =
    '{"error":{"code":403,"message":"Your chosen model requires moderation '
    'and your input was flagged","metadata":{"reasons":["violence"],'
    '"flagged_input":"photo","provider_name":"OpenAI","model_slug":'
    '"openai/gpt-4o"}}}';
String _openRouterTyped(String type) =>
    '{"error":{"code":403,"message":"The request was declined","metadata":'
    '{"error_type":"$type","provider_name":"Google AI Studio"}}}';

String _compatError(String code, String message) =>
    '{"error":{"code":"$code","message":"$message"}}';

/// The kind, whether the photo is kept for a later scan, and what Test AI
/// provider makes of the key.
typedef _Verdict = (AnalysisErrorKind, bool, KeyProbeResult);

const _Verdict _keyRejected =
    (AnalysisErrorKind.rejectedKey, false, KeyProbeResult.rejected);
const _Verdict _billing =
    (AnalysisErrorKind.billing, true, KeyProbeResult.outOfCredit);
const _Verdict _rateLimit =
    (AnalysisErrorKind.rateLimited, true, KeyProbeResult.rateLimited);
const _Verdict _account =
    (AnalysisErrorKind.accountBlocked, false, KeyProbeResult.accountBlocked);

void main() {
  final photo = Uint8List.fromList(List.filled(64, 7));

  final cases = <(String, AiProvider, int, String, _Verdict)>[
    // The project a Gemini key belongs to. The sentence of the first is from
    // the forum (topics 213863, 198308), the second also in Google's page.
    (
      'a project without the free tier',
      AiProvider.gemini,
      403,
      _gemini403('The Gemini API free tier is not available for this project. '
          'To use the Gemini API, please set up billing to upgrade to the '
          'paid tier.'),
      _account
    ),
    (
      'a project denied access',
      AiProvider.gemini,
      403,
      _gemini403('Your project has been denied access. Please contact '
          'support.'),
      _account
    ),
    ('a project to verify', AiProvider.gemini, 403, _verification, _account),
    // The key itself, with the same status.
    (
      'a leaked key',
      AiProvider.gemini,
      403,
      _gemini403('Your API key was reported as leaked. Please use another API '
          'key.'),
      _keyRejected
    ),
    (
      'a 403 no rule knows',
      AiProvider.gemini,
      403,
      _gemini403('The caller does not have permission'),
      _keyRejected
    ),
    // OpenRouter.
    ('a spending limit', AiProvider.openrouter, 403, _openRouterBudget,
        _billing),
    ('a 403 no rule knows', AiProvider.openrouter, 403, _openRouterGuardrail,
        _keyRejected),
    // help.aliyun.com/zh/model-studio/error-code
    (
      'the free quota used up',
      AiProvider.qwen,
      403,
      _compatError('AllocationQuota.FreeTierOnly',
          'The free tier of the model has been exhausted. If you wish to '
          'continue access the model on a paid basis, please disable the '
          r'\"use free tier only\" mode in the management console.'),
      _billing
    ),
    (
      'its limit per second or per minute',
      AiProvider.qwen,
      429,
      _compatError('insufficient_quota',
          'You exceeded your current quota, please check your plan and '
          'billing details.'),
      _rateLimit
    ),
    (
      'the same limit in its other words',
      AiProvider.qwen,
      429,
      _compatError('insufficient_quota',
          'Allocated quota exceeded, please increase your quota limit.'),
      _rateLimit
    ),
    (
      'a free quota that ran out, under that code',
      AiProvider.qwen,
      429,
      _compatError('insufficient_quota', 'Free allocated quota exceeded.'),
      _billing
    ),
    // docs.volcengine.com/docs/ark/error-codes
    (
      'a model that is not activated',
      AiProvider.doubao,
      403,
      _compatError('OperationDenied.ServiceNotOpen',
          'Operation is denied because the model service is unavailable, '
          'please go to the Volcano Ark console activation management page to '
          'activate the corresponding model service, or submit a work order '
          'to contact us.'),
      _account
    ),
    (
      'an overdue bill',
      AiProvider.doubao,
      403,
      _compatError('OperationDenied.ServiceOverdue',
          'Operation is denied because your account balance is overdue, '
          'please go to the Volc Trading Center to recharge in order to '
          'continue using the service.'),
      _billing
    ),
    (
      'a 403 no rule knows',
      AiProvider.doubao,
      403,
      _compatError('AccessDenied',
          'The request failed because you do not have access to the requested '
          'resource.'),
      _keyRejected
    ),
  ];

  for (final (name, provider, status, body, (kind, kept, probe)) in cases) {
    test('${provider.name}, $name: ${kind.name}', () async {
      var calls = 0;
      final analyzer = await _analyzer(provider, () {
        calls++;
        return http.Response(body, status);
      });
      final out = await analyzer.analyzePhoto(photo);
      expect(classifyAnalysisError(out.error), kind, reason: '${out.error}');
      expect(out.retryable, kept);
      expect(calls, 1, reason: 'no retry in place gets past any of them');

      final chat =
          await (analyzer as TextIntentExplainer).textIntentOutcome('hi');
      expect(classifyAnalysisError(chat.error), kind);

      expect((await analyzer.probeKey('k')).result, probe);
    });
  }

  for (final (name, body) in [
    ('its moderation', _openRouterFlagged),
    ('a content filter', _openRouterTyped('content_policy_violation')),
    ('the model behind it', _openRouterTyped('refusal')),
  ]) {
    test('OpenRouter: a photo that $name declined is about that photo',
        () async {
      final analyzer = await _analyzer(
          AiProvider.openrouter, () => http.Response(body, 403));
      final out = await analyzer.analyzePhoto(photo);
      expect(out.error, 'OpenRouter declined to analyze this photo.');
      expect(classifyAnalysisError(out.error),
          AnalysisErrorKind.contentBlocked);
      expect(out.retryable, isFalse, reason: 'it is declined again');
    });
  }
}

Future<AnalyzerService> _analyzer(
    AiProvider provider, http.Response Function() reply) async {
  SharedPreferences.setMockInitialValues({});
  final s = await AppSettings.load(
      prefs: await SharedPreferences.getInstance(),
      keyStore: MemoryKeyStore());
  await s.setProvider(provider);
  final client = MockClient((_) async => reply());
  OpenAiCompatAnalyzer compat(OpenAiCompatAnalyzer built) =>
      OpenAiCompatAnalyzer(s,
          endpoint: built.endpoint,
          label: built.label,
          keyOf: built.keyOf,
          modelOf: built.modelOf,
          notFoundHint: built.notFoundHint,
          client: client,
          sleep: (_) async {},
          normalizer: (b) async => b);
  switch (provider) {
    case AiProvider.gemini:
      await s.setGeminiApiKey('k');
      return GeminiAnalyzer(s,
          client: client, sleep: (_) async {}, normalizer: (b) async => b);
    case AiProvider.openrouter:
      await s.setOpenrouterApiKey('k');
      return compat(createOpenRouterAnalyzer(s));
    case AiProvider.qwen:
      await s.setQwenApiKey('k');
      return compat(createQwenAnalyzer(s));
    case AiProvider.doubao:
      await s.setDoubaoApiKey('k');
      return compat(createDoubaoAnalyzer(s));
    default:
      throw UnimplementedError(provider.name);
  }
}
