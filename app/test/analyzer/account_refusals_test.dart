// Refusals that come with the status of a rejected key or of a missing
// model, or with the words of an empty balance, and mean something else: the
// account, the Google project, or this one photo. Read as a bad key or a
// wrong model name, each sent the user to change what was right and stopped
// the automatic scan for a day. And the other way round: an empty account or
// a wrong model name that comes with the status of a rate limit or of a
// faulty request, which no wait gets past.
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
const _Verdict _modelMissing =
    (AnalysisErrorKind.badModel, false, KeyProbeResult.modelNotFound);
const _Verdict _declined =
    (AnalysisErrorKind.contentBlocked, false, KeyProbeResult.unclear);
const _Verdict _region =
    (AnalysisErrorKind.regionBlocked, true, KeyProbeResult.regionBlocked);

/// xAI's shape. The sentences are from what people posted:
/// github.com/continuedev/continue issue 12670 (the 403 of a new team) and
/// issue 10373 (the 429), and github.com/plow-pbc/plow-hermes-agent issue 60
/// (the same sentence as a 403).
String _xaiError(String code, String sentence) =>
    '{"code":"$code","error":"$sentence"}';
const _xaiUsedUp =
    'Your team 00000000-0000-0000-0000-000000000000 has either used all '
    'available credits or reached its monthly spending limit. To continue '
    'making API requests, please purchase more credits or raise your '
    'spending limit.';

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
    // The code access_denied has a reason in its message only. The page sends
    // one about a debt to Arrearage, whose sentence this is.
    (
      'an unpaid bill',
      AiProvider.qwen,
      403,
      _compatError('access_denied',
          'Access denied, please make sure your account is in good standing.'),
      _billing
    ),
    (
      'a key limited to other models',
      AiProvider.qwen,
      403,
      _compatError('access_denied', 'Access denied by API-Key restrictions.'),
      _account
    ),
    (
      'a workspace without permission for the model',
      AiProvider.qwen,
      403,
      _compatError('Model.AccessDenied', 'Model access denied.'),
      _account
    ),
    (
      'a workspace without permission',
      AiProvider.qwen,
      403,
      _compatError('Workspace.AccessDenied', 'Workspace access denied.'),
      _account
    ),
    (
      'an account that has not activated the service',
      AiProvider.qwen,
      403,
      _compatError('AccessDenied.Unpurchased',
          'Access to model denied. Please make sure you are eligible for '
          'using the model.'),
      _account
    ),
    (
      'a model it switched off',
      AiProvider.qwen,
      403,
      _compatError('access_denied', 'Access denied.'),
      _modelMissing
    ),
    (
      'content it declined',
      AiProvider.qwen,
      400,
      _compatError('data_inspection_failed',
          'Input data may contain inappropriate content.'),
      _declined
    ),
    // docs.bigmodel.cn/cn/faq/api-code
    (
      'content it declined',
      AiProvider.glm,
      400,
      _compatError('1301', '系统检测到输入或生成内容可能包含不安全或敏感内容，'
          '请您避免输入易产生敏感内容的提示语，感谢您的配合'),
      _declined
    ),
    // docs.volcengine.com/docs/82379/1299023
    (
      'a model the account has not activated, as a 404',
      AiProvider.doubao,
      404,
      _compatError('ModelNotOpen',
          'Your account 2100000000 has not activated the model '
          'doubao-seed-2-0-lite-260215.'),
      _account
    ),
    (
      'a model it does not have',
      AiProvider.doubao,
      404,
      _compatError('InvalidEndpointOrModel.NotFound',
          'The model or endpoint doubao-seed-x does not exist or you do not '
          'have access to it.'),
      _modelMissing
    ),
    (
      'content it declined',
      AiProvider.doubao,
      400,
      _compatError('InputImageSensitiveContentDetected',
          'The request failed because the input image may contain sensitive '
          'information.'),
      _declined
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
    (
      'the free tokens of the model used up',
      AiProvider.doubao,
      429,
      _compatError('QuotaExceeded',
          'Your account [2100000000] has exhausted its free trial quota for '
          'the [doubao-seed-2-0-lite] model.'),
      _billing
    ),
    (
      'the limit set for the model reached',
      AiProvider.doubao,
      429,
      _compatError('SetLimitExceeded',
          'Your account [2100000000] has reached the set usage limit for the '
          '[doubao-seed-2-0-lite] model, and the model service has been '
          'paused. To continue using this model, please visit the Model '
          r'Activation page to adjust or close the \"Safe Experience Mode\".'),
      _billing
    ),
    // The code of the used-up free tokens, for a full queue.
    (
      'too many tasks in its queue',
      AiProvider.doubao,
      429,
      _compatError('QuotaExceeded', 'The request has exceeded the quota.'),
      _rateLimit
    ),
    // xAI. No credit comes with a rejected key's status, or a rate limit's.
    (
      'a new team without credits',
      AiProvider.xai,
      403,
      _xaiError(
          'The caller does not have permission to execute the specified '
          'operation',
          "Your newly created team doesn't have any credits or licenses yet. "
          'You can purchase those on https://console.x.ai/team/0.'),
      _billing
    ),
    (
      'the credits used up',
      AiProvider.xai,
      429,
      _xaiError('Some resource has been exhausted', _xaiUsedUp),
      _billing
    ),
    (
      'the credits used up, as a 403',
      AiProvider.xai,
      403,
      _xaiError('permission-denied', _xaiUsedUp),
      _billing
    ),
    (
      'a rate limit',
      AiProvider.xai,
      429,
      _xaiError('Some resource has been exhausted',
          'Too many requests: rate limit reached.'),
      _rateLimit
    ),
    (
      'a 403 no rule knows',
      AiProvider.xai,
      403,
      _xaiError('permission-denied', 'Access denied.'),
      _keyRejected
    ),
    // OpenAI, as posted: github.com/BerriAI/litellm issue 2743, and
    // github.com/scotty2hottyy/cozy_sidekick issue 40.
    (
      'an account that is not active',
      AiProvider.openai,
      429,
      '{"error":{"message":"Your account is not active, please check your '
          'billing details on our website.","type":"billing_not_active",'
          '"param":null,"code":"billing_not_active"}}',
      _billing
    ),
    (
      'a project that may not use the model',
      AiProvider.openai,
      403,
      '{"error":{"message":"Project `proj_0` does not have access to model '
          '`gpt-6-luna`","type":"invalid_request_error","param":null,'
          '"code":"model_not_found"}}',
      _modelMissing
    ),
    (
      'a 403 no rule knows',
      AiProvider.openai,
      403,
      '{"error":{"message":"You have insufficient permissions for this '
          'operation.","type":"invalid_request_error","param":null,'
          '"code":"insufficient_permissions"}}',
      _keyRejected
    ),
    // Claude, on a network that Anthropic does not serve: the body as posted
    // in github.com/langgenius/dify issue 5445, the reason as Claude Code
    // words that 403 (github.com/anthropics/claude-code issue 108761).
    (
      'a network it does not serve',
      AiProvider.anthropic,
      403,
      '{"error":{"type":"forbidden","message":"Request not allowed"}}',
      _region
    ),
    // platform.claude.com/docs/en/api/errors
    (
      'a key without the permission',
      AiProvider.anthropic,
      403,
      '{"type":"error","error":{"type":"permission_error","message":"Your API '
          'key does not have permission to use the specified resource."}}',
      _keyRejected
    ),
    // A wrong or retired model name as a 400: github.com/BerriAI/litellm
    // issue 24795, github.com/AstrBotDevs/AstrBot issue 7286.
    (
      'a model it does not have',
      AiProvider.openrouter,
      400,
      '{"error":{"message":"gemini-2.5-flash is not a valid model ID",'
          '"code":400},"user_id":"user_0"}',
      _modelMissing
    ),
    (
      'a model it does not have',
      AiProvider.deepseek,
      400,
      '{"error":{"message":"Model Not Exist","type":"invalid_request_error",'
          '"param":null,"code":"invalid_request_error"}}',
      _modelMissing
    ),
  ];

  for (final (name, provider, status, body, (kind, kept, probe)) in cases) {
    test('${provider.name}, $name: ${kind.name}', () async {
      var calls = 0;
      final analyzer = await _analyzer(provider, () {
        calls++;
        return http.Response(body, status,
            headers: {'content-type': 'application/json; charset=utf-8'});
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
    case AiProvider.openai:
      await s.setOpenaiApiKey('k');
      return OpenAiAnalyzer(s,
          client: client, sleep: (_) async {}, normalizer: (b) async => b);
    case AiProvider.anthropic:
      await s.setAnthropicApiKey('k');
      return AnthropicAnalyzer(s,
          client: client, sleep: (_) async {}, normalizer: (b) async => b);
    case AiProvider.deepseek:
      await s.setDeepseekApiKey('k');
      return compat(createDeepseekAnalyzer(s));
    case AiProvider.xai:
      await s.setXaiApiKey('k');
      return compat(createXaiAnalyzer(s));
    case AiProvider.openrouter:
      await s.setOpenrouterApiKey('k');
      return compat(createOpenRouterAnalyzer(s));
    case AiProvider.qwen:
      await s.setQwenApiKey('k');
      return compat(createQwenAnalyzer(s));
    case AiProvider.doubao:
      await s.setDoubaoApiKey('k');
      return compat(createDoubaoAnalyzer(s));
    case AiProvider.glm:
      await s.setGlmApiKey('k');
      return compat(createGlmAnalyzer(s));
    default:
      throw UnimplementedError(provider.name);
  }
}
