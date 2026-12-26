/// OpenAI + Anthropic vision backends behind the same [AnalyzerService]
/// seam as Gemini, plus the per-call delegating switch.
///
/// Design: these mirror GeminiAnalyzer's spec-pinned behavioral contract
/// (normalize → prompt(+dietary) → bounded retries on transient classes;
/// validateKey = 1-token real generation where quota-class responses count
/// as ACCEPTED because they prove the key authenticated), and both read
/// the model's reply through model_reply.dart (parseAiJson → coerceIsFood,
/// the text-intent and leftover shapes). The shared prompts from shared/
/// are provider-agnostic text, so server↔app parity is unaffected — the
/// golden vectors guard everything downstream of the model reply.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:http/http.dart' as http;

import '../../core/ai_consent.dart' show aiConsentRoute;
import '../../core/contracts.dart';
import '../../core/leftover_logic.dart' show formatRecentMealsBlock;
import '../../core/mainland_edition.dart' show mainlandEdition, mainlandRefuses;
import '../../core/outcome_kind.dart'
    show AnalysisErrorKind, classifyAnalysisError;
import '../../core/prompts.dart';
import '../../core/server_transport.dart'
    show
        kConnectCliMissingMessage,
        kConnectCodeRejectedMessage,
        kConnectExpiredMessage,
        kConnectKeyRejectedMessage,
        kConnectUnreachableMessage,
        kServerKeyCheckedLead,
        kServerKeyOtherHostMessage,
        kServerKeyUnsendableMessage,
        kServerNeedsHttpsMessage,
        serverAddressRefused,
        serverAddressUnusable,
        serverKeyForOtherHost,
        serverKeySendable,
        serverSetupGap;
import '../server_http_client.dart'
    show
        HttpsOnlyServerClient,
        ServerCertificateException,
        ServerHandshakeException;
import '../assist/clients/http_failure.dart'
    show
        isBillingExhausted,
        isContentDeclined,
        isJsonObjectBody,
        isKeyRejected,
        isModelClosed,
        isModelMissingCode,
        isOutputLimitReached,
        isRateLimit,
        isRegionBlocked,
        isRequestTimeout,
        isServiceDown,
        isServiceNotOpen,
        providerSentence;
import '../assist/clients/lookup_client.dart';
import '../assist/clients/lookup_clients.dart';
import '../assist/clients/lookup_contract_adapter.dart' show LookupRequest;
import '../assist/clients/lookup_cost.dart' show LookupBudget;
import '../assist/clients/server_lookup_client.dart';
import '../connect_limit.dart';
import '../http_reply.dart';
import '../settings/app_settings.dart';
import 'api_key_chars.dart';
import 'consent_watch.dart';
import 'gemini_analyzer.dart' show createAnalyzer;
import 'model_reply.dart';
import 'platform_decode.dart';

part 'openai_style_analyzers.dart';
part 'server_analyzer.dart';

/// Transient failure classes shared by both providers: HTTP 429 (rate or
/// spend limits), 5xx/overloaded, a request that timed out there
/// ([isRequestTimeout]), client deadline, transport errors.
bool _isTransientStatus(int status) =>
    status == 429 ||
    isRequestTimeout(status) ||
    status == 529 ||
    (status >= 500 && status < 600);

/// Pure-Dart decode in an isolate, then the platform codec for what Dart
/// cannot read (HEIC — i.e. every iPhone camera photo).
Future<Uint8List?> _computeNormalize(Uint8List bytes) =>
    normalizeAnyForAnalysis(bytes);

/// Common skeleton: subclasses supply the endpoint request and reply-text
/// extraction; everything else (normalize, retries, coercion, validate
/// semantics) is identical across providers.
abstract class _HttpVisionAnalyzer
    implements AnalyzerService, TextIntentExplainer, LeftoverExplainer {
  _HttpVisionAnalyzer(
    this.settings, {
    http.Client? client,
    Future<void> Function(Duration)? sleep,
    Future<Uint8List?> Function(Uint8List)? normalizer,
  })  : client = client ?? connectLimitedClient(),
        _sleep = sleep ?? ((d) => Future<void>.delayed(d)),
        _normalize = normalizer ?? _computeNormalize;

  final AppSettings settings;
  final http.Client client;
  final Future<void> Function(Duration) _sleep;
  final Future<Uint8List?> Function(Uint8List) _normalize;

  static const int maxAttempts = 3; // parity with spec §3.3
  static const Duration httpDeadline = Duration(seconds: 90); // spec §3.2

  /// Per-provider wall clock. Direct model APIs keep the §3.2 90 s; a
  /// provider fronting slower work (a CLI run on the user's server) must
  /// allow more, or the client gives up while the server is still working
  /// and the retry only meets its own busy lock.
  Duration get deadline => httpDeadline;

  /// Whether a photo is sent again in the same call after [deadline] passed
  /// with no answer. Not to a direct model API: what took longer than
  /// [deadline] once does so again, and each try uploads the whole photo
  /// and may be billed. The photo is kept, and a later scan sends it once
  /// more. ServerAnalyzer overrides this: the server finishes the run and
  /// gives its answer to the next try.
  bool get resendsAfterDeadline => false;
  static const int maxOriginalFallbackBytes = 5 * 1024 * 1024; // spec §3.1

  /// The most tokens one answer may take, the model's thinking included:
  /// Claude, GPT and most models on OpenRouter think first, inside this
  /// cap. A meal of many foods needs about 160 tokens a food; the rest is
  /// for the thinking. Tokens that are not written are not billed. The
  /// restaurant lookup allows as many (clients/lookup_cost.dart). Not more:
  /// the whole answer has [httpDeadline] to arrive, and 6,000 tokens already
  /// need a model that writes about 67 a second. A slower one that thinks
  /// for that long ends at the deadline, before this cap, and the photo is
  /// not sent again in that scan ([resendsAfterDeadline]).
  static const int maxAnswerTokens = 6000;

  /// Provider hooks.
  String? get apiKey;
  String get model;
  String get providerLabel;

  /// Where the user copies this provider's key ([apiKeySites]): [_post]
  /// sends nothing with a key no request header can carry and names this
  /// site in its line ([apiKeyUnsendableMessage]). Null: no such check
  /// here. ServerAnalyzer's upload key is checked on its own path
  /// (core/server_transport.dart).
  String? get keySite => null;

  /// Verbatim message for an HTTP 404, or null for the generic bucket.
  /// The compat providers override this: a 404 there almost always means
  /// a wrong / retired / not-yet-activated MODEL id, not a bad key — and
  /// the generic message left users regenerating a key that worked.
  String? get notFoundMessage => null;

  /// Verbatim message for an HTTP 503, built from the response [body];
  /// null for the generic transient bucket. ServerAnalyzer overrides this:
  /// its 503 carries a `reason` (busy CLI vs "no key (GLM_PLAN_KEY)") that
  /// the generic 'network or service issue' message hid — a refused
  /// backend looked identical to a hiccup and cost an hour of debugging
  /// on 2026-07-31.
  String? unavailableMessage(String body) => null;

  /// The server's own verdict on a 503: true = busy (retry helps), false =
  /// the run already answered (terminal), null = it did not say (an old
  /// server, or a configuration refusal). Overridden by ServerAnalyzer.
  bool? unavailableRetry(String body) => null;

  /// A 400 the provider EXPLAINS (`{"error": code}` from the user's own
  /// server): a terminal message carrying the code, or null for the
  /// generic path. Vendor 400s stay generic — their bodies are prose.
  String? rejectedMessage(String body) => null;

  /// A 413 the provider EXPLAINS (the user's own server's
  /// `{"error": "profile_too_large"}`): a terminal message naming what to
  /// change, or null for the generic path.
  String? tooLargeMessage(String body) => null;

  /// Whether this provider appends the reply-language directive to the
  /// prompt itself. ServerAnalyzer does not: it sends `lang` and the
  /// server appends the same directive (no doubled sentence).
  bool get appendsReplyLanguage => true;

  /// [prompt] with the reply-language directive when the app is Chinese
  /// (photo and text-intent prompts only — never the leftover prompt).
  String _withReplyLanguage(String prompt) => appendsReplyLanguage
      ? withReplyLanguage(prompt, chinese: settings.repliesInChinese)
      : prompt;

  /// [recentMeals]: the photo's same-day meal compacts, for a provider
  /// that ships them as DATA (ServerAnalyzer); the others carry them in
  /// [prompt] already and ignore it. A parameter, not a field: the
  /// diagnostics test photo calls analyzePhoto on the same instance outside
  /// the pipeline's FIFO, and a shared field let it wipe the compacts of
  /// the photo in flight between its retries (run 7, B18).
  http.Request buildRequest(String key,
      {required String prompt,
      Uint8List? jpegBytes,
      required int maxTokens,
      List<Map<String, dynamic>> recentMeals = const []});
  String extractText(Map<String, dynamic> body);

  /// [extractText] for the reply to [req] — the hook a provider overrides
  /// when the reply must be checked against what that request carried.
  String extractTextFor(http.BaseRequest req, Map<String, dynamic> body) =>
      extractText(body);

  /// One POST. Returns the reply text; throws [_ProviderException] with a
  /// transient/permanent classification otherwise. [extract] false skips
  /// text extraction entirely (validateKey: an HTTP 200 proves the key
  /// regardless of reply shape — a 1-token reply may contain no text
  /// block at all, same rule as Gemini's MAX_TOKENS case). The body must
  /// still be JSON: a non-JSON 200 did not come from the provider.
  Future<String> _post(
      {required String prompt,
      Uint8List? jpegBytes,
      String? apiKeyOverride,
      int maxTokens = maxAnswerTokens,
      bool extract = true,
      List<Map<String, dynamic>> recentMeals = const []}) async {
    final key = (apiKeyOverride ?? apiKey ?? '').trim();
    if (key.isEmpty) {
      // User state, not a photo defect: the photo stays eligible
      // (retryable) but re-attempting in place is pointless.
      throw _ProviderException(
          'No $providerLabel API key — add one in Settings.',
          transient: true,
          retryInPlace: false,
          verbatimMessage: true);
    }
    // A key no header can carry (api_key_chars.dart): dart:io refused it
    // before anything was sent, quoting the key in its FormatException, and
    // the catch below took that for a dropped connection (three tries, 15 s
    // of waits). Nothing is built with it; the same verdict as a key the
    // provider rejects, with no retry, in a line that never holds the key.
    final site = keySite;
    if (site != null && !apiKeySendable(key)) {
      throw _ProviderException(apiKeyUnsendableMessage(providerLabel, site),
          transient: false,
          auth: true,
          verbatimMessage: true,
          keyUnsendable: true);
    }
    final req = buildRequest(key,
        prompt: prompt,
        jpegBytes: jpegBytes,
        maxTokens: maxTokens,
        recentMeals: recentMeals);
    // The BODY read must sit inside the same timeout and the same catch as
    // the send: a connection dropped after headers throws a raw
    // ClientException that every caller's `on _ProviderException` clause
    // would leak (breaking the "AnalyzerService never throws" contract),
    // and a stalled body — routine on flaky mainland networks and GLM's
    // free tier — would hang FOREVER, freezing the serialized photo
    // pipeline behind it. One deadline covers headers + body.
    final http.Response resp;
    try {
      resp = await (resendsAfterDeadline
          ? client.send(req).then(readReply).timeout(deadline)
          : sendWithin(client, req, deadline));
    } on TimeoutException {
      throw _ProviderException('client deadline hit',
          transient: true, retryInPlace: resendsAfterDeadline);
    } on ServerHandshakeException catch (e) {
      // The own server's certificate failed verification (settings-5), or
      // what answers at its address is not https at all (an http port): it
      // fails the same way 5 s later, so no retry in place (three
      // handshakes and 15 s of sleeps per photo, every scan). Kept for a
      // later scan, as the fix is at the server or its address.
      throw _ProviderException(e.message,
          transient: true, retryInPlace: false, verbatimMessage: true);
    } catch (e) {
      // The error's type only: a transport error's text can quote a header
      // value, the key among them.
      throw _ProviderException('connection error: ${e.runtimeType}',
          transient: true);
    }
    if (resp.statusCode != 200) {
      // Not for a key check (extract: false), which asks for next to no
      // answer: there it says that the key and the model work.
      if (extract && _capUsedUp(resp.statusCode, resp.body)) {
        throw _answerCutOff;
      }
      _throwHttpFailure(resp.statusCode, resp.body,
          retryAfter: retryAfterOf(resp));
    }
    // A 200 whose body is not JSON never came from the provider — every
    // vendor answers JSON, and so does the owner's server. It is the same
    // interception as a 3xx ([_throwHttpFailure]: a portal's login page, a
    // proxy's error page), classified the same way. Decoded even for
    // extract:false, or validateKey / probeKey would take a portal page
    // as proof of a key. 'unexpected response shape' stays PERMANENT, but
    // only for JSON that lacks the expected keys and reports no failure
    // ([_ErrorInReply]): that is app/server version drift, and a retry
    // would re-spend a model call (a full CLI run, for the server) for
    // the same answer.
    final Object? decoded;
    try {
      decoded = jsonDecode(resp.body);
    } on FormatException {
      throw const _ProviderException(
          'non-JSON reply (captive portal or proxy page)',
          transient: true,
          retryInPlace: false);
    }
    if (!extract) {
      // A key check: any answer proves the key, but a failure said inside
      // the 200 is one all the same, and a bare `null` or a list is no
      // service's answer.
      if (decoded is! Map) {
        throw const _ProviderException('not a reply of the service',
            transient: true, retryInPlace: false);
      }
      if (decoded['error'] case final Map error) {
        final said = _ErrorInReply.of(error);
        _throwHttpFailure(said.status, jsonEncode({'error': error}));
      }
      return '';
    }
    try {
      return extractTextFor(req, decoded as Map<String, dynamic>);
    } on _ProviderException {
      rethrow; // extractText may classify precisely — keep its message
    } on _ErrorInReply catch (e) {
      // Not the reply's shape: the provider took the request, then failed
      // (an upstream rate limit, overload or 5xx), and said so in the 200.
      final body = jsonEncode({'error': e.error});
      if (_capUsedUp(e.status, body)) throw _answerCutOff;
      _throwHttpFailure(e.status, body);
    } on _EmptyAnswer {
      throw const _ProviderException('the answer is empty',
          transient: false, emptyAnswer: true);
    } on _NoWholeAnswer catch (e) {
      if (!e.declined) throw _answerCutOff;
      throw _ProviderException(
          '$providerLabel declined to analyze this '
          '${jpegBytes == null ? 'text' : 'photo'}.',
          transient: false,
          verbatimMessage: true);
    } catch (_) {
      throw const _ProviderException('unexpected response shape',
          transient: false);
    }
  }

  /// A failed answer — HTTP [status] with [body] — classified: kept for a
  /// later scan, retried in place, or failed for good. A failure reported
  /// INSIDE a 200 ([_ErrorInReply]) comes here too, with the status it
  /// names, so it gets that status's verdict.
  Never _throwHttpFailure(int status, String body, {Duration? retryAfter}) {
    // Exhausted-billing signatures ([isBillingExhausted]), checked
    // BEFORE the auth classification because the providers disagree on
    // the status code: Ark/Doubao's 403 AccountOverdueError is NOT auth
    // (treating it as "key rejected" burned the photo non-retryably and
    // told the user to fix a key that works, review 2026-07-29), and
    // DashScope's and Anthropic's 400s are NOT client bugs. All mean "the
    // key authenticated but the account needs money": transient (the
    // photo stays eligible; a recharge fixes it) and quota-classed
    // (validateKey accepts — the key itself is proven).
    if (isBillingExhausted(status, body, providerLabel: providerLabel)) {
      throw _ProviderException(
          'Provider balance or credits exhausted — check your '
          '$providerLabel billing.',
          transient: true,
          quotaClass: true,
          billing: true,
          verbatimMessage: true);
    }
    // A region refusal, checked BEFORE the auth branch for the same
    // reason as billing: OpenAI answers a Hong Kong VPN exit with a 403
    // whose error code is `unsupported_country_region_territory`, and
    // "key rejected" sent the user — every ten minutes — to fix a key
    // that works; so did Claude's. Retryable (a different VPN node fixes
    // it) but never in place. Test This Provider shows the line as it is,
    // so the mainland edition's has no advice on a VPN.
    if (isRegionBlocked(body, providerLabel: providerLabel)) {
      throw _ProviderException(
          '$providerLabel is not available from your current network '
          'region${mainlandEdition ? '' : ' (check the VPN)'}.',
          transient: true,
          retryInPlace: false,
          regionBlocked: true,
          verbatimMessage: true);
    }
    // The key works and the model exists, but the account has not activated
    // it, or keeps it from this key: every photo is refused until that is
    // settled in the provider's console. Before the next rule, whose codes
    // one of these shares, and before a rejected key and a 404's "no such
    // model", whose statuses they come with.
    if (isServiceNotOpen(status, body, providerLabel: providerLabel)) {
      throw _ProviderException(
          '$providerLabel does not let this account use the model yet: '
          "activate it in the provider's console.",
          transient: false,
          accountBlocked: true,
          verbatimMessage: true);
    }
    // A model the key cannot use, answered with a rejected key's status.
    // Another key does not help, another model does.
    if (isModelClosed(status, body, providerLabel: providerLabel)) {
      throw _ProviderException(
          notFoundMessage ?? '$providerLabel model not found.',
          transient: false,
          verbatimMessage: true,
          modelError: true);
    }
    // Every provider — and the owner's server ({"error":"Unauthorized"})
    // — answers its 401/403 as JSON. An HTML or text 401/403 is a web
    // filter or captive portal answering in its place (the server is
    // plain HTTP): the key was never judged, so it is the same
    // interception as the 3xx below — never 'key rejected', which parks
    // the automatic scan for a day (review 2026-10-12).
    // The same for a page in the place of a direct service's 404, which
    // read as "no such model" and gave the photo up.
    if ((status == 401 || status == 403) && !isJsonObjectBody(body) ||
        status == 404 && keySite != null && body.trimLeft().startsWith('<')) {
      throw _ProviderException(
          'HTTP $status non-JSON reply (captive portal or proxy page)',
          transient: true,
          retryInPlace: false);
    }
    // This one photo was declined, sometimes with a rejected key's status;
    // the next may be answered.
    if (isContentDeclined(status, body)) {
      throw _ProviderException('$providerLabel declined to analyze this photo.',
          transient: false, verbatimMessage: true);
    }
    if (isKeyRejected(status, body)) {
      throw const _ProviderException('key rejected',
          transient: false, auth: true);
    }
    final notFound = notFoundMessage;
    if (status == 404 && notFound != null) {
      throw _ProviderException(notFound,
          transient: false, verbatimMessage: true, modelError: true);
    }
    if (status == 503) {
      final custom = unavailableMessage(body);
      if (custom != null) {
        // Three cases, deliberately distinct:
        //   true  → the CLI was BUSY: retry in place, photo survives.
        //   false → the run HAPPENED and produced nothing usable:
        //           TERMINAL, or the watcher re-spends a full CLI run on
        //           this photo every single scan.
        //   null  → no verdict (old server, or a config refusal like a
        //           missing plan key): keep the photo, but do NOT spin —
        //           seconds cannot add a plan key.
        final verdict = unavailableRetry(body);
        throw _ProviderException(custom,
            transient: verdict != false,
            retryInPlace: verdict == true,
            serverBusy: verdict == true,
            retryAfter: retryAfter,
            verbatimMessage: true);
      }
    }
    if (status == 400) {
      final custom = rejectedMessage(body);
      if (custom != null) {
        // Terminal: the REQUEST is wrong (an app/server version drift,
        // typically), so retrying reproduces it. The bare 'HTTP 400'
        // this used to throw left the owner's 2026-09-29 failure with
        // no code on either end.
        throw _ProviderException(custom,
            transient: false, verbatimMessage: true);
      }
      // A wrong / retired model id answered as a 400, not a 404
      // ([isModelMissingCode]) — the vendor's prose never reaches the
      // message.
      if (isModelMissingCode(body, providerLabel: providerLabel)) {
        throw _ProviderException(
            notFound ??
                '$providerLabel model not found — check the model name '
                    'in Settings.',
            transient: false,
            verbatimMessage: true,
            modelError: true);
      }
    }
    if (status == 413) {
      final custom = tooLargeMessage(body);
      if (custom != null) {
        // Terminal as the bare 'HTTP 413' was — the same request is refused
        // again — but the line now says what to shorten (r171 C22).
        throw _ProviderException(custom,
            transient: false, verbatimMessage: true);
      }
    }
    // Nor does one answer with another 2xx, as a 204 with nothing in it.
    if (status > 200 && status < 400) {
      // No provider redirects a POST: a 3xx is a captive portal (hotel /
      // airport / campus Wi-Fi before sign-in) or a proxy answering
      // INSTEAD of the provider. The owner's server is plain HTTP on
      // port 80 — exactly what portals intercept — and the permanent
      // 'HTTP 302' this used to throw tombstoned every backlog photo
      // scanned before the Wi-Fi login, which the automatic scan never
      // reclaims (loop find 2026-10-10). Transient, so the photo stays
      // eligible; NOT retryInPlace — a login page does not change in
      // 15 s, and the sleeps would eat the iOS background-refresh budget
      // on the first photo. dart:io follows only a POST 303 (as a GET),
      // whose HTML 200 is the non-JSON case in _post.
      throw _ProviderException(
          'HTTP $status redirect (captive portal or proxy)',
          transient: true,
          retryInPlace: false);
    }
    final rateLimited = isRateLimit(status, body);
    throw _ProviderException('HTTP $status',
        transient: rateLimited || _isTransientStatus(status),
        quotaClass: rateLimited,
        retryAfter: retryAfter,
        // Every analyzer the app builds explains its 404 via
        // notFoundMessage above: a direct provider's names the model, and
        // ServerAnalyzer's the address (7e7864be). A bare 404 reaches here
        // only from a compat provider built without a notFoundHint, where
        // probeKey, the only reader of this flag, still reads it as the
        // model, never as a rejected key.
        modelError: status == 404,
        reply: (status: status, body: body));
  }

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    final sw = Stopwatch()..start();
    final consent = ConsentWatch(settings);
    final recent = recentMeals ?? const <Map<String, dynamic>>[];
    if (settings.isQuotaPaused) {
      return AnalysisOutcome(
          error: 'Analysis paused (quota) — retrying later.',
          retryable: true,
          wall: sw.elapsed);
    }
    Uint8List? sendBytes = await _normalize(originalBytes);
    if (sendBytes == null) {
      // Spec §3.1 step 6, NARROWED 2026-09-30: an unprocessed original may
      // go out only if it IS a small JPEG — the upload is labelled
      // image/jpeg. Raw HEIC sent this way came back "not food" for every
      // iPhone camera photo; failing visibly beats a confident wrong answer.
      sendBytes = unprocessedFallback(originalBytes,
          maxBytes: maxOriginalFallbackBytes);
      if (sendBytes == null) {
        return undecodablePhotoOutcome(originalBytes, sw);
      }
    }
    // Reply language LAST, after the profile and the recent-meals block —
    // the server's order (telegram_bot.py analyze_photo).
    final prompt = _withReplyLanguage(
        withDietaryProfile(foodDetectionPrompt, settings.dietaryProfile) +
            formatRecentMealsBlock(recent));
    if (!await consent.stillGiven()) {
      return AnalysisOutcome(
          error: sendNotAllowedMessage, retryable: true, wall: sw.elapsed);
    }
    var emptyOnce = false;
    for (var attempt = 1;; attempt++) {
      String text;
      try {
        text = await _post(
            prompt: prompt, jpegBytes: sendBytes, recentMeals: recent);
      } on _ProviderException catch (e) {
        // An empty answer gets one more try: the next one most often has the
        // meal. In JSON mode DeepSeek puts spaces in the place of an answer
        // that is no JSON, and says to ask again
        // (api-docs.deepseek.com/guides/json_mode). Empty again it is final,
        // as each one can be billed, and reads as any answer that cannot be
        // used. Not sent again without the consent: the photo is kept.
        if (e.emptyAnswer) {
          if (emptyOnce || attempt >= maxAttempts) {
            return photoOutcomeFromReply('', sw);
          }
          emptyOnce = true;
          await _sleep(const Duration(seconds: 1));
          if (await consent.stillGiven()) continue;
          return AnalysisOutcome(
              error: sendNotAllowedMessage, retryable: true, wall: sw.elapsed);
        }
        if (attempt < maxAttempts &&
            e.transient &&
            e.retryInPlace &&
            !e.quotaClass) {
          await _sleep(Duration(seconds: 5 * attempt));
          if (await consent.stillGiven()) continue;
        }
        return AnalysisOutcome(
            error: e.userMessage,
            retryable: e.transient,
            retryAfter: e.retryAfter,
            wall: sw.elapsed);
      }
      return photoOutcomeFromReply(text, sw);
    }
  }

  /// Waits for a text request that met the server's busy verdict: 5, 10,
  /// 15, 20, 25 and 30 s (~105 s), enough for one 20-60 s photo run plus
  /// the gap before the pipeline uploads the next photo.
  static const int textBusyAttempts = 7;

  @override
  Future<Map<String, dynamic>?> textIntent(String prompt) async =>
      (await textIntentOutcome(prompt)).json;

  /// [textIntent] plus the failure's [_ProviderException.userMessage], so
  /// the chat can name a rejected key or model instead of "retry".
  @override
  Future<TextIntentOutcome> textIntentOutcome(String prompt,
      {bool Function()? stillWanted}) async {
    String text;
    final consent = ConsentWatch(settings);
    final sent = _withReplyLanguage(prompt);
    for (var attempt = 1;; attempt++) {
      try {
        text = await _post(prompt: sent);
        break;
      } on _ProviderException catch (e) {
        // Only the server's explicit busy verdict waits: the server answers
        // /api/text_intent with an instant 503 {retry: true} while a photo
        // holds its CLI lock, which the auto-scan does every time the app
        // opens — and a single attempt turned the owner's corrections into
        // "联系 AI 失败". Every other failure stays single-attempt (spec §4
        // step 4: the text handler surfaces errors directly).
        if (e.serverBusy && attempt < textBusyAttempts) {
          await _sleep(Duration(seconds: 5 * attempt));
          if (stillWanted?.call() != false && await consent.stillGiven()) {
            continue;
          }
        }
        // It answered, with nothing in it: no word about the connection.
        if (e.emptyAnswer) return textIntentOutcomeFromReply('');
        return TextIntentOutcome(null, error: e.userMessage);
      }
    }
    return textIntentOutcomeFromReply(text);
  }

  @override
  Future<Map<String, dynamic>?> leftoverIntent(
          Uint8List originalBytes, String originalCompact) async =>
      (await leftoverOutcome(originalBytes, originalCompact)).json;

  /// [leftoverIntent] plus the failure's [_ProviderException.userMessage],
  /// with the tries [analyzePhoto] gives a busy service, for as long as
  /// [stillWanted] says so.
  @override
  Future<LeftoverOutcome> leftoverOutcome(
      Uint8List originalBytes, String originalCompact,
      {bool Function()? stillWanted}) async {
    final consent = ConsentWatch(settings);
    // Direct-API path: the leftover prompt is composed HERE from the
    // shared template — the server provider overrides this and ships the
    // compact analysis instead (its prompt is composed server-side).
    final sendBytes = await _normalize(originalBytes) ??
        unprocessedFallback(originalBytes, maxBytes: maxOriginalFallbackBytes);
    if (sendBytes == null) {
      return LeftoverOutcome(null,
          error: undecodablePhotoOutcome(originalBytes, Stopwatch()).error);
    }
    final prompt = sharedLeftoverPrompt(originalAnalysis: originalCompact);
    // Left, or stopped in Settings, while the photo was decoded.
    if (stillWanted?.call() == false || !await consent.stillGiven()) {
      return const LeftoverOutcome(null);
    }
    var emptyOnce = false;
    for (var attempt = 1;; attempt++) {
      try {
        final text = await _post(prompt: prompt, jpegBytes: sendBytes);
        return LeftoverOutcome(leftoverFromReply(text));
      } on _ProviderException catch (e) {
        // One more try for an empty answer, as for a photo of a meal.
        if (e.emptyAnswer && !emptyOnce) {
          emptyOnce = true;
          await _sleep(const Duration(seconds: 1));
          if (stillWanted?.call() != false && await consent.stillGiven()) {
            continue;
          }
        }
        if (attempt < maxAttempts &&
            e.transient &&
            e.retryInPlace &&
            !e.quotaClass &&
            // Not after this app's own deadline: the user waits on the
            // screen, and has done so for a minute and a half.
            e.message != 'client deadline hit') {
          await _sleep(Duration(seconds: 5 * attempt));
          if (stillWanted?.call() != false && await consent.stillGiven()) {
            continue;
          }
        }
        // An answer without any text is an answer that cannot be used.
        if (e.message == 'unexpected response shape' || e.emptyAnswer) {
          return const LeftoverOutcome(null);
        }
        return LeftoverOutcome(null, error: e.userMessage);
      }
    }
  }

  /// The output limit of a key check. Not 1: OpenAI's thinking models refuse
  /// a limit they cannot write anything in ([isOutputLimitReached]).
  static const int _keyCheckMaxTokens = 16;

  @override
  Future<String?> validateKey(String apiKey) async {
    try {
      // extract:false — HTTP 200 alone proves the key; so short a reply may
      // legitimately carry no text block (Gemini MAX_TOKENS parity).
      await _post(
          prompt: 'ping',
          apiKeyOverride: apiKey,
          maxTokens: _keyCheckMaxTokens,
          extract: false);
      return null;
    } on _ProviderException catch (e) {
      // Same rule as Gemini: a REAL HTTP quota-class response proves the
      // key authenticated → accepted. Auth/permanent → error message.
      if (e.quotaClass || e.outputLimitReached) return null;
      return e.userMessage;
    }
  }

  @override
  Future<KeyProbe> probeKey(String apiKey) async {
    try {
      await _post(
          prompt: 'ping',
          apiKeyOverride: apiKey,
          maxTokens: _keyCheckMaxTokens,
          extract: false);
      return const KeyProbe(KeyProbeResult.ok);
    } on _ProviderException catch (e) {
      if (e.outputLimitReached) return const KeyProbe(KeyProbeResult.ok);
      // Refused on the phone, never sent: the line says why and where to
      // copy the key again, so it is kept, unlike a provider's refusal.
      if (e.keyUnsendable) {
        return KeyProbe(KeyProbeResult.rejected, message: e.userMessage);
      }
      // The distinction validateKey CANNOT make: both of these accept the
      // key, but only one is a "wait it out" situation.
      if (e.billing) {
        return KeyProbe(KeyProbeResult.outOfCredit, message: e.userMessage);
      }
      // The key was never judged: a different VPN node is the fix.
      if (e.regionBlocked) {
        return KeyProbe(KeyProbeResult.regionBlocked, message: e.userMessage);
      }
      if (e.accountBlocked) {
        return KeyProbe(KeyProbeResult.accountBlocked, message: e.userMessage);
      }
      // A transient transport failure (timeout, dropped connection) is NOT
      // a rejected key — reporting "The key was not accepted" for a flaky
      // network sends the user to regenerate a fine key. Only a genuine
      // auth refusal rejects; everything transient is "try again".
      if (e.quotaClass || (e.transient && !e.auth)) {
        return KeyProbe(KeyProbeResult.rateLimited,
            message: e.userMessage,
            serviceDown: isServiceDown(e.reply?.status));
      }
      // A wrong / retired model id is not a rejected key either: the
      // "re-copy the key" fix sent users to regenerate a key that worked.
      if (e.modelError) {
        return KeyProbe(KeyProbeResult.modelNotFound, message: e.userMessage);
      }
      // A genuine auth refusal carries no message: the diagnostics page
      // shows the message as its raw-evidence line, and the generic English
      // 'The provider rejected the API key' only restated the localized
      // summary under it (loop find 2026-10-08).
      if (e.auth) return const KeyProbe(KeyProbeResult.rejected);
      final reply = e.reply?.body ?? '';
      if (_namesTheKey.hasMatch(reply)) {
        return KeyProbe(KeyProbeResult.rejected, message: e.userMessage);
      }
      // Any other refusal says nothing about the key: "re-copy the key" sent
      // the user of a good one to make another. The page shows what the
      // provider answered.
      return KeyProbe(KeyProbeResult.unclear,
          message: [
            e.userMessage,
            ?providerSentence(reply, key: apiKey.trim()),
          ].join(' — '));
    }
  }

  /// An error text that is about the key ("Invalid API key", `api_key`).
  static final _namesTheKey = RegExp('api[ _-]?key', caseSensitive: false);
}

class _ProviderException implements Exception {
  const _ProviderException(this.message,
      {required this.transient,
      this.auth = false,
      this.quotaClass = false,
      this.billing = false,
      this.retryInPlace = true,
      this.verbatimMessage = false,
      this.modelError = false,
      this.regionBlocked = false,
      this.accountBlocked = false,
      this.serverBusy = false,
      this.retryAfter,
      this.keyUnsendable = false,
      this.emptyAnswer = false,
      this.reply});
  final String message;
  final bool transient;

  /// How long the service asked to wait ([retryAfterOf]).
  final Duration? retryAfter;
  final bool auth;
  final bool quotaClass;

  /// The key has a character no request header can carry
  /// (api_key_chars.dart): nothing was sent. Only probeKey reads it, to
  /// keep the line that says so.
  final bool keyUnsendable;

  /// See [_EmptyAnswer].
  final bool emptyAnswer;

  /// The provider answered, but about the MODEL id (not found, retired,
  /// not activated) — never about the key. Permanent like any other
  /// non-transient failure; only probeKey reads it, to keep diagnostics
  /// from calling a model problem a rejected key.
  final bool modelError;

  /// The provider does not serve the network's region (OpenAI's
  /// `unsupported_country_region_territory`): the key was never judged.
  final bool regionBlocked;

  /// The key works, but its account may not use the model until something is
  /// done in the provider's console. Only probeKey reads it.
  final bool accountBlocked;

  /// The key authenticated but the ACCOUNT cannot pay. A subset of
  /// [quotaClass] (both accept the key) with a completely different
  /// remedy: recharge, not wait.
  final bool billing;

  /// False for conditions that cannot change within this call (missing
  /// key): still retryable at the OUTCOME level, but in-place sleeps are
  /// pointless.
  final bool retryInPlace;

  /// The user's own server said its analyzer is BUSY (503 with a reason
  /// and retry:true) — another run holds the CLI lock, so waiting helps.
  /// Narrower than [retryInPlace] (which is also true for connection
  /// errors and deadlines): only textIntent reads it, to wait out a photo
  /// run instead of failing the user's chat request at once.
  final bool serverBusy;

  /// True when [message] is already user-facing (skip the generic bucket).
  final bool verbatimMessage;

  /// The provider's answer when no rule knew it. Only the key check reads it:
  /// a body can quote the request, so [userMessage] never carries it.
  final ({int status, String body})? reply;

  /// See [isOutputLimitReached]: the key works and the model ran.
  bool get outputLimitReached =>
      reply != null && isOutputLimitReached(reply!.status, reply!.body);

  String get userMessage {
    if (verbatimMessage) return message;
    if (auth) return 'The provider rejected the API key. Check Settings.';
    if (quotaClass) {
      return 'Provider rate/spend limit hit — will retry later.';
    }
    if (transient) {
      return 'Error contacting the provider (network or service issue).';
    }
    return 'Provider request failed: $message';
  }
}

/// The user message's content parts for an OpenAI-style chat-completions
/// call: the prompt text, then the photo as a base64 JPEG data URL.
List<Map<String, Object?>> _chatContent(String prompt, Uint8List? jpegBytes) =>
    <Map<String, Object?>>[
      {'type': 'text', 'text': prompt},
      if (jpegBytes != null)
        {
          'type': 'image_url',
          'image_url': {
            'url': 'data:image/jpeg;base64,${base64Encode(jpegBytes)}'
          }
        },
    ];

/// The reply text of an OpenAI-style chat-completions response
/// (`choices[0].message.content`).
///
/// OpenRouter answers 200 as soon as the upstream provider accepts the
/// request, so a failure after that arrives INSIDE the 200: an `error`
/// object and no choices, or a choice with an `error` object or
/// finish_reason "error" (openrouter.ai/docs/api-reference/errors). Each
/// throws [_ErrorInReply]. Read as the reply's shape, one upstream hiccup
/// was a permanent 'unexpected response shape' and the automatic photo
/// was burned for good (review 171, C21).
///
/// An answer cut off or declined throws [_NoWholeAnswer]: finish_reason
/// "length", or "content_filter" (GLM: "sensitive") or a `refusal` in the
/// message.
String _chatReplyText(Map<String, dynamic> body) {
  final error = body['error'];
  if (error is Map) throw _ErrorInReply.of(error);
  final choice = (body['choices'] as List).first as Map;
  final choiceError = choice['error'];
  if (choiceError is Map) throw _ErrorInReply.of(choiceError);
  if (choice['finish_reason'] == 'error') throw _ErrorInReply.of(const {});
  final message = choice['message'];
  final text = message['content'];
  final refusal = message['refusal'];
  _requireWholeAnswer(text, choice['finish_reason'],
      declined: refusal is String && refusal.trim().isNotEmpty);
  return _requireText(text);
}

/// [text], unless there is nothing in it: then [_EmptyAnswer].
String _requireText(Object? text) {
  if (text == null || text is String && text.trim().isEmpty) {
    throw const _EmptyAnswer();
  }
  return text as String;
}

/// Throws [_NoWholeAnswer] when the provider's [stop] reason says that it
/// cut the answer off or declined to give one ([declined]: it said so in
/// another field) and [text], what there is of it, is not JSON the app can
/// read. A readable answer is used whatever the reason: a model can also
/// be cut in the words it adds after the JSON.
void _requireWholeAnswer(Object? text, Object? stop, {bool declined = false}) {
  final refused = declined ||
      // Claude; OpenAI, OpenRouter, DeepSeek and Doubao; GLM.
      const {'refusal', 'content_filter', 'sensitive'}.contains(stop);
  final cut = // Claude; every chat-completions provider; Claude and GLM.
      const {'max_tokens', 'length', 'model_context_window_exceeded'}
          .contains(stop);
  if ((refused || cut) && !replyIsReadable(text)) {
    throw _NoWholeAnswer(declined: refused);
  }
}

/// A 400 for a request whose model used up the cap before its answer was
/// there: OpenRouter's `max_tokens_exceeded`
/// (openrouter.ai/docs/api_reference/errors-and-debugging), and OpenAI's
/// "Could not finish the message because max_tokens or model output limit
/// was reached.", a sentence people posted; OpenAI's pages do not have it.
bool _capUsedUp(int status, String body) =>
    status == 400 &&
    (body.contains('"max_tokens_exceeded"') ||
        body.contains('max_tokens or model output limit was reached'));

/// The answer reached the cap before it was whole. Never retried: the same
/// request most likely ends the same way, and every try is billed.
const _answerCutOff = _ProviderException(
    "The AI's answer was too long and was cut off.",
    transient: false,
    verbatimMessage: true);

/// A 200 without a usable answer, for a reason the provider names: the
/// answer reached the token cap ([_HttpVisionAnalyzer.maxAnswerTokens]),
/// or the model [declined] to give one.
class _NoWholeAnswer implements Exception {
  const _NoWholeAnswer({required this.declined});
  final bool declined;
}

/// A 200 whose message holds no text, or only blanks, and gives no reason.
/// Not a reply without the message itself ('unexpected response shape'):
/// that one is of another version of the service.
class _EmptyAnswer implements Exception {
  const _EmptyAnswer();
}

/// A failure the provider reported inside an HTTP 200, with the HTTP
/// status its error object names. _post classifies it as that status, as
/// the OpenRouter lookup client does (classifyHttpFailureFromErrorObject).
class _ErrorInReply implements Exception {
  const _ErrorInReply(this.status, this.error);

  /// [error]'s `code` is the upstream's HTTP status; one that names none
  /// (or names 200) is upstream trouble: 502.
  factory _ErrorInReply.of(Map error) {
    final code = error['code'];
    final status = code is int ? code : int.tryParse('$code') ?? 502;
    return _ErrorInReply(status == 200 ? 502 : status, error);
  }

  final int status;
  final Map error;
}

/// The mainland edition's last lock (core/mainland_edition.dart): no request
/// goes to a service it does not offer, whoever makes it, and none to its
/// own before the user has allowed that one.
///
/// Every request asks: the App Store's answer can put another service in
/// use at any moment, after the question about sharing was answered or
/// between two tries of one call.
class _MainlandLock extends http.BaseClient {
  _MainlandLock(this._settings, http.Client? client)
      : _client = client ?? connectLimitedClient();

  final AppSettings _settings;
  final http.Client _client;

  bool _refuses(Uri url) =>
      mainlandRefuses(url) ||
      (mainlandEdition &&
          !_settings.hasAiConsent(_settings.activeAiConsentRoute));

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _refuses(request.url)
          ? Future.error(http.ClientException(
              'Not sent: not allowed in this edition', request.url))
          : _client.send(request);
}

/// Per-call delegation on [AppSettings.provider]: switching providers in
/// Settings takes effect on the NEXT request — no DI rewiring, no restart.
///
/// Also the restaurant lookup seam (design R5a): [LookupClient] calls go to
/// the active provider's lookup client through one [ProviderLookupRouter]
/// (the owner's server through [ServerLookupClient]; providers without a
/// lookup answer unsupported with zero HTTP calls), and [analyzerBusy]
/// counts the foreground analyzer calls a lookup must wait for.
class MultiProviderAnalyzer
    implements
        AnalyzerService,
        TextIntentExplainer,
        LeftoverExplainer,
        LookupClient {
  /// Every service sends through [client], or one of its own when null,
  /// behind a [_MainlandLock].
  MultiProviderAnalyzer(AppSettings settings,
      {http.Client? client, LookupBudget? lookupBudget})
      : this._(settings, () => _MainlandLock(settings, client), lookupBudget);

  MultiProviderAnalyzer._(
      this._settings, http.Client Function() client, this.lookupBudget)
      : _client = client(),
        _gemini = createAnalyzer(_settings, client: client()),
        _openai = OpenAiAnalyzer(_settings, client: client()),
        _anthropic = AnthropicAnalyzer(_settings, client: client()),
        _server = ServerAnalyzer(_settings, client: client()),
        _qwen = createQwenAnalyzer(_settings, client: client()),
        _doubao = createDoubaoAnalyzer(_settings, client: client()),
        _glm = createGlmAnalyzer(_settings, client: client()),
        _deepseek = createDeepseekAnalyzer(_settings, client: client()),
        _xai = createXaiAnalyzer(_settings, client: client()),
        _openrouter = createOpenRouterAnalyzer(_settings, client: client());

  final AppSettings _settings;

  /// The lookups' ([_lookups]).
  final http.Client _client;

  /// The app's daily lookup ledger (design: 20 a day), shared by every
  /// provider's lookup client; null = no daily limit here.
  final LookupBudget? lookupBudget;
  final AnalyzerService _gemini;
  final OpenAiAnalyzer _openai;
  final AnthropicAnalyzer _anthropic;
  final ServerAnalyzer _server;
  final OpenAiCompatAnalyzer _qwen;
  final OpenAiCompatAnalyzer _doubao;
  final OpenAiCompatAnalyzer _glm;
  final OpenAiCompatAnalyzer _deepseek;
  final OpenAiCompatAnalyzer _xai;
  final OpenAiCompatAnalyzer _openrouter;

  /// Asks the service in use through [ask], and notes what its answer says
  /// about the key that went along ([AppSettings.activeKeyRefused]).
  /// [refused]: true or false when it judged the key, else null.
  Future<T> _judging<T>(
      Future<T> Function() ask, bool? Function(T answer) refused,
      {String? key}) async {
    final asked = _settings.provider;
    final sent = key ?? _settings.activeApiKey ?? '';
    final answer = await ask();
    if (refused(answer) case final no?) {
      try {
        await _settings.noteKeyJudged(asked, sent, refused: no);
      } catch (_) {
        // Only a note: the answer itself is what counts.
      }
    }
    return answer;
  }

  static bool? _refusedIn(String? error, {required bool answered}) =>
      classifyAnalysisError(error) == AnalysisErrorKind.rejectedKey
          ? true
          : answered
              ? false
              : null;

  AnalyzerService get _active => switch (_settings.provider) {
        AiProvider.gemini => _gemini,
        AiProvider.openai => _openai,
        AiProvider.anthropic => _anthropic,
        AiProvider.server => _server,
        AiProvider.qwen => _qwen,
        AiProvider.doubao => _doubao,
        AiProvider.glm => _glm,
        AiProvider.deepseek => _deepseek,
        AiProvider.xai => _xai,
        AiProvider.openrouter => _openrouter,
      };

  /// Phone-side credential check BEFORE any transport. Without it a
  /// key-less Gemini call still went out and came back as "rejected the
  /// API key" — the wrong remedy for a user who simply has not set one up
  /// (and, for a subscription user, the wrong provider name entirely) —
  /// seen on a fresh simulator 2026-09-28. Retryable: user state, not a
  /// photo defect, so automated intake keeps the photo eligible.
  AnalysisOutcome? _missingCredential() {
    if ((_settings.activeApiKey ?? '').trim().isNotEmpty) return null;
    final msg = _settings.provider == AiProvider.server
        ? ServerAnalyzer._notSetUpMessage
        : 'No ${_settings.providerDisplayName} API key — add one in '
            'Settings.';
    return AnalysisOutcome(error: msg, retryable: true, wall: Duration.zero);
  }

  final ValueNotifier<int> _busy = ValueNotifier<int>(0);

  /// Analyzer calls in flight on this instance: photos, leftover photos and
  /// text intents (the chat, fix and describe-a-meal paths all ask
  /// through textIntent / textIntentOutcome). Design D7: the restaurant
  /// assist starts a lookup only while this is 0, so a lookup never
  /// competes with the user's own request. Raised before the call and
  /// lowered in `finally`: a failure or a throw cannot leave it up. Key
  /// checks (validateKey, probeKey) are not counted.
  ValueListenable<int> get analyzerBusy => _busy;

  Future<T> _counted<T>(Future<T> Function() call) async {
    _busy.value++;
    try {
      return await call();
    } finally {
      _busy.value--;
    }
  }

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    final missing = _missingCredential();
    if (missing != null) return missing;
    return _counted(() => _judging(
        () => _active.analyzePhoto(originalBytes, recentMeals: recentMeals),
        (out) => _refusedIn(out.error, answered: out.analysis != null)));
  }

  @override
  Future<Map<String, dynamic>?> textIntent(String prompt) =>
      _counted(() => _active.textIntent(prompt));

  /// Forwarded, or the executor would only ever see the reason-less
  /// fallback and keep telling a rejected key to "retry".
  @override
  Future<TextIntentOutcome> textIntentOutcome(String prompt,
          {bool Function()? stillWanted}) =>
      _counted(() => _judging(
          () => askTextIntent(_active, prompt, stillWanted: stillWanted),
          (out) => _refusedIn(out.error, answered: out.json != null)));

  @override
  Future<Map<String, dynamic>?> leftoverIntent(
          Uint8List originalBytes, String originalCompact) =>
      _counted(() => _active.leftoverIntent(originalBytes, originalCompact));

  /// Forwarded, as [textIntentOutcome].
  @override
  Future<LeftoverOutcome> leftoverOutcome(
          Uint8List originalBytes, String originalCompact,
          {bool Function()? stillWanted}) =>
      _counted(() => askLeftover(_active, originalBytes, originalCompact,
          stillWanted: stillWanted));

  @override
  Future<String?> validateKey(String apiKey) => _active.validateKey(apiKey);

  @override
  Future<KeyProbe> probeKey(String apiKey) => _judging(
      () => _active.probeKey(apiKey),
      (probe) => switch (probe.result) {
            KeyProbeResult.ok => false,
            KeyProbeResult.rejected
                when !isApiKeyUnsendableMessage(probe.message) =>
              true,
            _ => null,
          },
      key: apiKey);

  /// Built on first use: the background engine's instance never looks up.
  late final ProviderLookupRouter _lookups = ProviderLookupRouter(_settings,
      client: _client,
      budget: lookupBudget,
      serverClient:
          ServerLookupClient(_settings, client: _client, budget: lookupBudget));

  @override
  LookupSupport lookupSupport() => _lookups.lookupSupport();

  @override
  Future<LookupOutcome> submit(LookupRequest request,
          {List<String> chainDomains = const [],
          LookupCancelToken? cancel,
          LookupRecipient? expectedRecipient,
          String? expectedRecipientStamp}) =>
      _lookups.submit(request,
          chainDomains: chainDomains,
          cancel: cancel,
          expectedRecipient: expectedRecipient,
          expectedRecipientStamp: expectedRecipientStamp);

  @override
  Future<LookupOutcome> poll(String jobId) => _lookups.poll(jobId);
}

/// Integration seam for di.dart — replaces the direct Gemini factory.
AnalyzerService createMultiProviderAnalyzer(AppSettings settings,
        {http.Client? client}) =>
    MultiProviderAnalyzer(settings, client: client);
