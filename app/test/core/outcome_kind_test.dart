// The classifier runs over OUR OWN analyzer prose (parity-pinned), so each
// exact line the analyzers emit is pinned to its kind here — a reworded
// message that silently fell to `unknown` would show English again.
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/core/server_transport.dart'
    show serverCertificateMessage, serverNotHttpsMessage;
import 'package:flutter_test/flutter_test.dart';

void main() {
  const cases = <String, AnalysisErrorKind>{
    'No Qwen API key — add one in Settings.': AnalysisErrorKind.noApiKey,
    'No Gemini API key — add one in Settings.': AnalysisErrorKind.noApiKey,
    'No server address or upload key is set — add them in Settings.':
        AnalysisErrorKind.noServerKey,
    'Gemini rejected the API key. Check the key in Settings.':
        AnalysisErrorKind.rejectedKey,
    'The provider rejected the API key. Check Settings.':
        AnalysisErrorKind.rejectedKey,
    // apiKeyUnsendableMessage (services/analyzer/api_key_chars.dart): the
    // app refused the key, nothing was sent.
    'The app rejected the API key before sending it to OpenAI: it has a '
            'character no request can carry (an invisible space or a letter '
            'picked up by a copy, perhaps). Copy the key again from '
            'platform.openai.com/api-keys into Settings.':
        AnalysisErrorKind.unsendableKey,
    'Gemini is not available from your current network region (check the '
            'VPN).':
        AnalysisErrorKind.regionBlocked,
    'Gemini declined to analyze this photo.': AnalysisErrorKind.contentBlocked,
    'OpenRouter declined to analyze this photo.':
        AnalysisErrorKind.contentBlocked,
    // The key works, its Google project, its Volcengine account or its
    // Alibaba Cloud workspace may not use the service or the model yet.
    'Gemini does not let this project use the API: verify it or turn on '
            'billing in Google AI Studio. A new key in the same project does '
            'not help.':
        AnalysisErrorKind.accountBlocked,
    'Doubao does not let this account use the model yet: activate it in the '
            "provider's console.":
        AnalysisErrorKind.accountBlocked,
    'Qwen does not let this account use the model yet: activate it in the '
            "provider's console.":
        AnalysisErrorKind.accountBlocked,
    'Gemini rate limit hit — please try again shortly.':
        AnalysisErrorKind.rateLimited,
    'Provider rate/spend limit hit — will retry later.':
        AnalysisErrorKind.rateLimited,
    'Gemini daily quota exhausted — analysis paused.':
        AnalysisErrorKind.quotaPaused,
    'Analysis paused (quota) — retrying later.': AnalysisErrorKind.quotaPaused,
    'Provider balance or credits exhausted — check your Qwen billing.':
        AnalysisErrorKind.billing,
    'Error contacting Gemini (network or service issue). Please try again.':
        AnalysisErrorKind.network,
    'Error contacting the provider (network or service issue).':
        AnalysisErrorKind.network,
    'Gemini model error — check the model name in Settings.':
        AnalysisErrorKind.badModel,
    'OpenAI model "gpt-4o-mini" not found (unknown or retired) — check the '
            'model name in Settings.':
        AnalysisErrorKind.badModel,
    'Anthropic model "claude-3-opus-20240229" not found (unknown or '
            'retired) — check the model name in Settings.':
        AnalysisErrorKind.badModel,
    // Every OpenAI-compatible notFoundHint, verbatim (provider_analyzers):
    // Doubao and OpenRouter name neither "model name" nor "model error".
    'Qwen model not found — check the model name in Settings (for example '
            'qwen3.8-flash).':
        AnalysisErrorKind.badModel,
    'Doubao model not found — Ark needs the EXACT versioned ID from its '
            'model list, and the model must be activated (开通管理) in the '
            'Volcengine console.':
        AnalysisErrorKind.badModel,
    'GLM model not found — check the model name in Settings (glm-4.6v '
            'family; older glm-4v IDs are retired).':
        AnalysisErrorKind.badModel,
    'DeepSeek model not found — check the model name in Settings. Only '
            'deepseek-flash accepts photos; deepseek-v4-pro is text-only.':
        AnalysisErrorKind.badModel,
    'xAI model not found — check the model name in Settings (for example '
            'grok-4.7).':
        AnalysisErrorKind.badModel,
    'OpenRouter model not found — use the full slug from '
            'openrouter.ai/models (vendor/model, for example '
            'google/gemini-3.8-flash) and pick one that accepts images.':
        AnalysisErrorKind.badModel,
    'GLM model not found — check the model name in Settings.':
        AnalysisErrorKind.badModel,
    // An answer cut off or declined: every provider but Gemini, whose own
    // line is above.
    "The AI's answer was too long and was cut off.":
        AnalysisErrorKind.answerCutOff,
    'Anthropic declined to analyze this photo.':
        AnalysisErrorKind.contentBlocked,
    'DeepSeek declined to analyze this text.':
        AnalysisErrorKind.contentBlocked,
    "Couldn't understand the AI response.": AnalysisErrorKind.badResponse,
    'The AI returned an unusable analysis.': AnalysisErrorKind.badResponse,
    'Could not process this photo (decode failed and it is not a JPEG).':
        AnalysisErrorKind.badPhoto,
    'The server cannot analyze right now: analysis failed.':
        AnalysisErrorKind.serverError,
    'The server rejected this request (bad_model).':
        AnalysisErrorKind.serverRejected,
    // ServerAnalyzer.tooLargeMessage: the own server's 413
    // profile_too_large (r171 C22). It names "your server", which none of
    // the server kinds above may take for theirs.
    'Your dietary profile is too long for your server: shorten it in '
            'Settings › Dietary Profile, then retry the photo.':
        AnalysisErrorKind.profileTooLong,
    // ServerAnalyzer's line for the own server's terminal plan refusal
    // (503, "retry": false, credits — r4contract-1).
    'The server cannot use the selected model, so it cannot analyze right '
            'now: Fable 5 requires usage credits..':
        AnalysisErrorKind.modelRefused,
    // ServerAnalyzer's line for a server that cannot run its AI at all.
    'The server cannot run its AI, so it cannot analyze right now: no key '
            '(GLM_PLAN_KEY).':
        AnalysisErrorKind.serverNotReady,
    'Provider request failed: something odd': AnalysisErrorKind.unknown,
  };

  test('every analyzer line lands on its kind', () {
    cases.forEach((line, kind) {
      expect(classifyAnalysisError(line), kind, reason: line);
    });
  });

  test('which lines say that the provider does not have the model', () {
    cases.forEach((line, kind) {
      expect(
          isModelMissing(line),
          kind == AnalysisErrorKind.badModel && !line.startsWith('Gemini'),
          reason: line);
    });
    expect(isModelMissing(null), isFalse);
  });

  // The own server's failed handshakes (services/server_http_client.dart),
  // as the analyzer passes them on: the line, then the system's reason.
  // Kept like any request that did not get through, so Today counts the
  // photo as waiting; outcome_text words each on its own
  // (errServerCertificate, errServerNotHttps). Never the key, the address
  // or a busy server, whatever the host is called.
  test('a failed handshake with the own server is network, for any host',
      () {
    for (final host in [
      '203.0.113.7',
      'my.server.example',
      'busy.example',
      'quota-paused.example',
      '[2001:db8::1]',
    ]) {
      expect(
          classifyAnalysisError('${serverCertificateMessage(host)} '
              '(CERTIFICATE_VERIFY_FAILED: certificate has '
              'expired(handshake.cc:393))'),
          AnalysisErrorKind.network,
          reason: host);
      expect(
          classifyAnalysisError('${serverNotHttpsMessage(host)} '
              '(WRONG_VERSION_NUMBER(tls_record.cc:127))'),
          AnalysisErrorKind.network,
          reason: host);
    }
  });

  test('empty / null is none, not unknown', () {
    expect(classifyAnalysisError(null), AnalysisErrorKind.none);
    expect(classifyAnalysisError('   '), AnalysisErrorKind.none);
  });

  test('the Gemini pause line is a PAUSE even though it mentions the tier',
      () {
    expect(
        classifyAnalysisError(
            'Gemini daily free-tier quota exhausted — analysis paused until '
            '2026-09-29T00:00:00 (~8h 3m left). Photos are kept as failed '
            'and can be retried later.'),
        AnalysisErrorKind.quotaPaused);
  });
}
