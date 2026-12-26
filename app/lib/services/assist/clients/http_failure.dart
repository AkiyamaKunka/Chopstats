/// HTTP failure classification for the lookup clients, in the same order
/// as `_HttpVisionAnalyzer._throwHttpFailure` in
/// services/analyzer/provider_analyzers.dart, and the reply rules both of
/// them read: what a status and body say about billing, the region, the
/// key and the model is written once, below, so a new vendor signature is
/// added in one place. Each ladder keeps its own order, outcomes and
/// messages; test/assist/clients/http_failure_test.dart pins both (the
/// group 'parity with the photo analyzers (probeKey)' runs one status/body
/// matrix through both, and 'every rule of both ladders' each one's whole
/// answer).
library;

import 'dart:convert';

import 'lookup_client.dart';

/// The key authenticated but the account cannot pay. The providers
/// disagree on the status code: OpenAI 429 insufficient_quota, Zhipu GLM
/// 429 code "1113" (余额不足, not a rate limit), Ark/Doubao 403
/// AccountOverdueError (not an auth failure), 402 Payment Required
/// (DeepSeek "Insufficient Balance", OpenRouter's out-of-credits answer;
/// one of OpenRouter's is a short wait, [isRateLimit]), DashScope 400
/// Arrearage and Anthropic 400 "credit balance is too low" (not client
/// bugs).
///
/// A Claude spending limit too, which no wait shorter than the date in its
/// message gets past: the limit the customer set, for the organization or
/// for one workspace, is a 400 ("You have reached your specified … API usage
/// limits"), and the one of the customer's usage tier a 429 with the error
/// code `enforced_spend_limit_reached`.
///
/// And four 403s that name the account, not the key: OpenRouter's for a
/// spending limit of the key or the workspace (`error.metadata.limit_source`),
/// Qwen's for a free quota used up (`AllocationQuota.FreeTierOnly`) and for
/// an unpaid bill (Arrearage's sentence under `access_denied`), and Ark's
/// `OperationDenied.ServiceOverdue`.
///
/// And 429s that no wait gets past. Ark's two last until something is changed
/// in its console (docs.volcengine.com/docs/ark/error-codes): the free tokens
/// of a model are used up, whose code `QuotaExceeded` it also sends for a full
/// queue, so the sentence is matched; or the limit set for a model is reached
/// (`SetLimitExceeded`, 安心体验模式). OpenAI's `billing_not_active`, for an
/// account that is not active, is from what people posted
/// (github.com/BerriAI/litellm issue 2743).
///
/// xAI says "no credits" with a 403 or a 429, and in its sentence only
/// ([_xaiNoCredits]).
///
/// [providerLabel] tells Qwen from OpenAI, whose words for an empty balance
/// (429 `insufficient_quota`) Qwen sends for its limits per second and per
/// minute: Alibaba's error page has them as throttling, and only "Free
/// allocated quota exceeded" under that status as a quota used up.
bool isBillingExhausted(int status, String body, {String? providerLabel}) =>
    (status == 429 &&
        (body.contains('"1113"') ||
            body.contains('enforced_spend_limit_reached') ||
            body.contains('exhausted its free trial quota') ||
            body.contains('"SetLimitExceeded"') ||
            body.contains('"billing_not_active"') ||
            (body.contains('insufficient_quota') &&
                (providerLabel != 'Qwen' ||
                    body.contains('Free allocated quota exceeded'))))) ||
    (status == 403 &&
        (body.contains('AccountOverdue') ||
            body.contains('OperationDenied.ServiceOverdue') ||
            body.contains('AllocationQuota.FreeTierOnly') ||
            body.contains('make sure your account is in good standing') ||
            _errorMetadata(body).containsKey('limit_source'))) ||
    (status == 402 && !isRateLimit(status, body)) ||
    (providerLabel == 'xAI' &&
        (status == 403 || status == 429) &&
        _xaiNoCredits.hasMatch(body)) ||
    (status == 400 &&
        (body.contains('Arrearage') ||
            body.contains('credit balance is too low') ||
            (body.contains('You have reached your specified') &&
                body.contains('API usage limits'))));

/// "Your newly created team doesn't have any credits or licenses yet." and
/// "Your team … has either used all available credits or reached its monthly
/// spending limit.": from what people posted, not from xAI's pages
/// (github.com/continuedev/continue issues 12670 and 10373,
/// github.com/plow-pbc/plow-hermes-agent issue 60).
final _xaiNoCredits =
    RegExp("doesn't have any credits|used all available credits");

/// A limit that a short wait gets past: a 429, and OpenRouter's 402 for a
/// balance that is there but lent to the requests still running or being
/// settled (`openrouter_in_flight_budget`;
/// openrouter.ai/docs/api_reference/limits).
bool isRateLimit(int status, String body) =>
    status == 429 ||
    (status == 402 &&
        _errorMetadata(body)['limit_source'] == 'openrouter_in_flight_budget');

/// The request timed out at the provider: "Your request timed out" at
/// OpenRouter (openrouter.ai/docs/api_reference/errors-and-debugging), a slow
/// upload at DeepSeek, whose page says to try again
/// (api-docs.deepseek.com/quick_start/error_codes). It says nothing about the
/// photo, so it is trouble that passes, as a 504 is.
bool isRequestTimeout(int status) => status == 408;

/// The service was reached and failed itself, or has too much to do. Not a
/// 511, with which a Wi-Fi asks for its sign-in.
bool isServiceDown(int? status) =>
    status != null && status >= 500 && status < 600 && status != 511;

/// `error.metadata`, where OpenRouter says what a refusal is about; empty for
/// a reply that has none.
Map<String, dynamic> _errorMetadata(String body) {
  try {
    if (jsonDecode(body)
        case {'error': {'metadata': final Map<String, dynamic> metadata}}) {
      return metadata;
    }
  } on FormatException {
    // Not a provider's reply.
  }
  return const {};
}

/// One request was declined for its content, not the key. The next photo may
/// well be answered.
///
/// OpenRouter answers 403, a rejected key's status, when a content filter or
/// the model behind it declines (`error_type`), or its own moderation does
/// (`flagged_input`): openrouter.ai/docs/api_reference/errors-and-debugging.
///
/// The providers in mainland China check what is sent and what is answered,
/// and refuse with a 400: Qwen's `data_inspection_failed`
/// (help.aliyun.com/zh/model-studio/error-code), Ark's codes that end in
/// `SensitiveContentDetected` or `RiskDetection`, some with the kind of
/// content after a dot (docs.volcengine.com/docs/82379/1299023), and GLM's
/// "1301" (docs.bigmodel.cn/cn/faq/api-code).
bool isContentDeclined(int status, String body) {
  if (status == 400) return _declinedContent.hasMatch(body);
  if (status != 403) return false;
  final metadata = _errorMetadata(body);
  return metadata.containsKey('flagged_input') ||
      metadata['error_type'] == 'content_policy_violation' ||
      metadata['error_type'] == 'refusal';
}

final _declinedContent = RegExp('data_inspection_failed|DataInspectionFailed|'
    r'SensitiveContentDetected|(Input|Output)(Text|Image)RiskDetection|"1301"');

/// The provider has the model and accepted the key, but the key may not use
/// the model until something is done in the provider's console. Matched on
/// each provider's documented words only.
///
/// Doubao: the account has not activated the model (开通管理), a 403
/// `OperationDenied.ServiceNotOpen` or a 404 `ModelNotOpen`.
///
/// Qwen, each a 403: Model Studio itself is not activated
/// (`AccessDenied.Unpurchased`), the workspace of the key has no permission
/// for the model (`Model.AccessDenied`, `Workspace.AccessDenied`), or the key
/// is limited to other models ("Access denied by API-Key restrictions.").
/// The last comes with the code of a model that is gone ([isModelClosed]),
/// so this is asked first.
bool isServiceNotOpen(int status, String body,
        {required String providerLabel}) =>
    switch (providerLabel) {
      'Doubao' => (status == 403 &&
              body.contains('OperationDenied.ServiceNotOpen')) ||
          (status == 404 && body.contains('"ModelNotOpen"')),
      'Qwen' => status == 403 &&
          const [
            '"AccessDenied.Unpurchased"',
            '"Model.AccessDenied"',
            '"Workspace.AccessDenied"',
            'API-Key restrictions',
          ].any(body.contains),
      _ => false,
    };

/// The provider does not serve the network's region: the key was never
/// judged. OpenAI has a documented code for it
/// (`unsupported_country_region_territory`, at any status). Anthropic answers
/// before its API is reached, with a 403 of another shape than the API's own
/// errors: type `forbidden`, "Request not allowed". That is from what people
/// posted (github.com/langgenius/dify issue 5445), and Claude Code words the
/// 403 as "usually an unsupported region, or a VPN, proxy or hosting network"
/// (github.com/anthropics/claude-code issue 108761).
bool isRegionBlocked(String body, {required String providerLabel}) =>
    body.contains('unsupported_country_region_territory') ||
    (providerLabel == 'Anthropic' &&
        body.contains('"forbidden"') &&
        body.contains('"Request not allowed"'));

/// [body] decodes as a JSON object, as every provider's (and the owner's
/// server's) error reply does.
bool isJsonObjectBody(String body) {
  try {
    return jsonDecode(body) is Map;
  } on FormatException {
    return false;
  }
}

/// OpenAI refuses an output limit too small for its thinking model to write
/// anything in: "Could not finish the message because max_tokens or model
/// output limit was reached." The key was accepted and the model ran. The
/// sentence is from what people posted, not from OpenAI's pages: gpt-6-luna
/// refuses a limit of 1 or 2 and takes 4, 8 and 16 (github.com/xiaolai/vmark
/// issue 1829), and another model refused 16 now and then
/// (github.com/jonasyr/Platee.Johann issue 84).
bool isOutputLimitReached(int status, String body) =>
    status == 400 &&
    body.contains('max_tokens or model output limit was reached');

/// The sentence of a provider's error reply (`error.message`, or an `error`
/// that is the sentence itself), at most 200 characters of it and without
/// [key], should it quote the key; null for a reply without a sentence.
String? providerSentence(String body, {String key = ''}) {
  try {
    var said = switch (jsonDecode(body)) {
      {'error': {'message': final String message}} => message,
      {'error': final String message} => message,
      _ => '',
    }
        .trim();
    if (said.isEmpty) return null;
    if (key.isNotEmpty) said = said.replaceAll(key, '…');
    final runes = said.runes.toList();
    return runes.length <= 200
        ? said
        : '${String.fromCharCodes(runes.take(199))}…';
  } on FormatException {
    return null;
  }
}

/// The provider rejected the key: a 401 or 403, or xAI's HTTP 400
/// "Incorrect API key provided".
bool isKeyRejected(int status, String body) =>
    status == 401 ||
    status == 403 ||
    (status == 400 && body.contains('Incorrect API key'));

/// A wrong or retired model id that is answered as a 400, not a 404: Zhipu
/// GLM's documented code "1211" (模型不存在), and two that have no code of
/// their own, only a sentence. OpenRouter's "x is not a valid model ID" and
/// DeepSeek's "Model Not Exist" are from what people posted
/// (github.com/BerriAI/litellm issue 24795, github.com/AstrBotDevs/AstrBot
/// issue 7286).
bool isModelMissingCode(String body, {required String providerLabel}) =>
    body.contains('"1211"') ||
    switch (providerLabel) {
      'OpenRouter' => body.contains('is not a valid model ID'),
      'DeepSeek' => body.contains('Model Not Exist'),
      _ => false,
    };

/// A 403 for a model the key cannot use. The key itself was accepted: a
/// wrong one is a 401 at both providers.
///
/// Qwen, because Alibaba switched the model off, or opens it on request or
/// with another plan only (help.aliyun.com/zh/model-studio/error-code).
/// Matched on the documented codes only. Two other refusals come with the
/// same codes and other words, an unpaid bill ([isBillingExhausted]) and a
/// key limited to other models ([isServiceNotOpen]); ask those first.
///
/// OpenAI, because the project of the key is limited to other models:
/// "Project … does not have access to model …", with the code of its 404 for
/// a model it does not have (github.com/scotty2hottyy/cozy_sidekick issue 40).
///
/// Read by the photo analyzers alone: there is no restaurant lookup through
/// Qwen, and the one through OpenAI is switched off
/// (ProviderLookupRouter.enableResponsesProviders).
bool isModelClosed(int status, String body, {required String providerLabel}) =>
    status == 403 &&
    switch (providerLabel) {
      'Qwen' => const [
          '"access_denied"',
          '"AccessDenied"',
          '"Endpoint.AccessDenied"',
        ].any(body.contains),
      'OpenAI' => body.contains('"model_not_found"'),
      _ => false,
    };

/// A non-200 answer from [providerLabel], classified.
LookupFailure classifyHttpFailure(int status, String body,
    {required String providerLabel}) {
  // Exhausted billing first: the providers disagree on the status code.
  // The key authenticated; the account cannot pay. Transient: a recharge
  // fixes it.
  if (isBillingExhausted(status, body, providerLabel: providerLabel)) {
    return LookupFailure(LookupFailureCode.billing,
        transient: true,
        message: 'Provider balance or credits exhausted — check your '
            '$providerLabel billing.');
  }
  if (isRegionBlocked(body, providerLabel: providerLabel)) {
    return LookupFailure(LookupFailureCode.regionBlocked,
        transient: true,
        message: '$providerLabel is not available from your current network '
            'region (check the VPN).');
  }
  // A non-JSON 401/403 is a portal or proxy answering for the provider:
  // the key was never judged.
  if ((status == 401 || status == 403) && !isJsonObjectBody(body)) {
    return LookupFailure(LookupFailureCode.captivePortal,
        transient: true,
        message: 'HTTP $status non-JSON reply (captive portal or proxy page)');
  }
  if (isContentDeclined(status, body)) {
    return const LookupFailure(LookupFailureCode.refused,
        transient: false, message: 'content filter');
  }
  if (isKeyRejected(status, body)) {
    return const LookupFailure(LookupFailureCode.auth,
        transient: false, message: 'key rejected');
  }
  // Every direct provider has one fixed endpoint, so a 404 is the MODEL.
  if (status == 404) {
    return LookupFailure(LookupFailureCode.modelNotFound,
        transient: false,
        message: '$providerLabel model not found (unknown or retired).');
  }
  if (status >= 300 && status < 400) {
    return LookupFailure(LookupFailureCode.captivePortal,
        transient: true,
        message: 'HTTP $status redirect (captive portal or proxy)');
  }
  if (isRateLimit(status, body)) {
    return LookupFailure(LookupFailureCode.rateLimited,
        transient: true, message: 'HTTP $status');
  }
  if (isRequestTimeout(status) ||
      status == 529 ||
      (status >= 500 && status < 600)) {
    return LookupFailure(LookupFailureCode.server,
        transient: true, message: 'HTTP $status');
  }
  if (status == 400) {
    // Anthropic answers a request carrying the web search tool with a 400
    // invalid_request_error when an org admin disabled web search in the
    // Console. Permanent until the admin changes it — not a client bug.
    final lower = body.toLowerCase();
    if (lower.contains('web search') && lower.contains('not enabled')) {
      return LookupFailure(LookupFailureCode.searchDisabled,
          transient: false,
          message: 'Web search is disabled for this $providerLabel '
              'organization.');
    }
    if (isModelMissingCode(body, providerLabel: providerLabel)) {
      return LookupFailure(LookupFailureCode.modelNotFound,
          transient: false,
          message: '$providerLabel model not found (unknown or retired).');
    }
  }
  return LookupFailure(LookupFailureCode.badRequest,
      transient: false, message: 'HTTP $status');
}

/// A failure reported INSIDE a 200 reply as `{"error": {"code": <http
/// status>, "message": …}}` (OpenRouter relays upstream failures this way),
/// classified as if it had arrived with that status.
LookupFailure classifyHttpFailureFromErrorObject(int status, Map error,
        {String providerLabel = 'OpenRouter'}) =>
    classifyHttpFailure(status, jsonEncode({'error': error}),
        providerLabel: providerLabel);

/// The outcome kind a failure maps to: rate limits, daily caps and a
/// transient search-level error (Anthropic's `too_many_requests` /
/// `unavailable`: busy for a moment, try later) are
/// [LookupOutcomeKind.rateLimited]; transport trouble (no network, a portal
/// or proxy answering) is [LookupOutcomeKind.offline]; a provider that is
/// no longer the one the user consented to is
/// [LookupOutcomeKind.unsupported]; everything else is
/// [LookupOutcomeKind.failed].
LookupOutcomeKind outcomeKindFor(LookupFailure f) => switch (f.code) {
      LookupFailureCode.rateLimited ||
      LookupFailureCode.dailyCap =>
        LookupOutcomeKind.rateLimited,
      LookupFailureCode.searchError when f.transient =>
        LookupOutcomeKind.rateLimited,
      LookupFailureCode.network ||
      LookupFailureCode.captivePortal =>
        LookupOutcomeKind.offline,
      LookupFailureCode.consentChanged => LookupOutcomeKind.unsupported,
      _ => LookupOutcomeKind.failed,
    };
