/// Gemini-backed [AnalyzerService] (spec §3): REST generateContent with the
/// user's own key, JSON response mode, retry/backoff classification, and the
/// persisted daily-quota pause latch.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../../core/contracts.dart';
import '../../core/leftover_logic.dart' show formatRecentMealsBlock;
import '../../core/prompts.dart';
import '../../core/shared_generated.dart';
import '../assist/clients/http_failure.dart' 
    show isServiceDown, providerSentence;
import '../connect_limit.dart';
import '../http_reply.dart';
import '../settings/app_settings.dart';
import 'api_key_chars.dart';
import 'consent_watch.dart';
import 'model_reply.dart';
import 'platform_decode.dart';

/// Frozen integration seam.
AnalyzerService createAnalyzer(AppSettings settings, {http.Client? client}) =>
    GeminiAnalyzer(settings, client: client);

/// Internal transport/API failure carrying the raw error text that the
/// classifier (port of `_classify_gemini_error`) matches against.
class GeminiException implements Exception {
  const GeminiException(this.message);
  final String message;
  @override
  String toString() => 'GeminiException: $message';
}

/// Error classes, port of `_classify_gemini_error` (spec §3.3).
enum GeminiErrorClass {
  dailyQuotaExhausted,
  quotaRateLimit,

  /// The prepaid balance is used up, or a monthly spending cap is reached
  /// ([isGeminiBillingStop]). The key works and the account cannot pay: the
  /// verdict an empty balance gets at the other providers, so the photo is
  /// kept and the automatic scan pauses.
  billing,
  auth,

  /// 403 PERMISSION_DENIED for the key's project, not for the key
  /// ([isGeminiProjectBlocked]): Google wants the project verified, does not
  /// offer it the free tier or denied it access, or the Gemini API is not
  /// turned on for it. Another key in the same project is refused the same
  /// way.
  projectBlocked,

  /// 400 FAILED_PRECONDITION "User location is not supported for the API
  /// use." — Gemini does not serve the caller's region (Hong Kong, the
  /// usual exit of a mainland user's VPN). The key and the photo are fine;
  /// a different VPN node is the fix, so the photo stays eligible.
  regionBlocked,
  networkService,
  modelError,

  /// 400 INVALID_ARGUMENT "Unable to process input image. Please retry …"
  /// or "Provided image is not valid.": Gemini could not read the PHOTO.
  /// The model name is fine, so "check the model name" was the wrong fix
  /// (review 171, C28).
  imageRejected,

  /// An HTTP 200 whose answer Gemini withheld (finishReason SAFETY /
  /// RECITATION / PROHIBITED_CONTENT / BLOCKLIST / SPII, or a prompt
  /// blockReason). The same photo is refused again, so it is permanent.
  contentBlocked,
  unknown,
}

/// Marker [GeminiAnalyzer] puts in front of a withheld answer's reason.
const String _blockedMarker = 'CONTENT_BLOCKED';

/// Whether Google refused because its free tier does not have the model at
/// all: the free tier's quota, with a limit of 0. Users post it in its
/// developer forum for the pro model (discuss.ai.google.dev, topics 199806
/// and 110445). Nothing was used up, so tomorrow brings nothing either;
/// another model or a paid project is the way on. The bot's twin is
/// `_is_gemini_model_not_free`.
bool isGeminiModelNotFree(String errorText) {
  final up = errorText.toUpperCase();
  return (up.contains('FREE_TIER') || up.contains('FREETIER')) &&
      RegExp(r'\bLIMIT: 0\b').hasMatch(up);
}

/// An HTTP 200 whose body is not JSON: a web filter's or a Wi-Fi sign-in
/// page, not Google's answer. As with the other providers, the photo is kept,
/// nothing is tried again in place, and the page proves no key.
const String _notGoogle = 'NOT JSON: a 200 in the place of the answer';

/// Port of `_is_daily_free_tier_quota_error` (spec §3.3): the free-tier
/// per-day quota strings, matched on the upper-cased error text.
bool isDailyFreeTierQuotaError(String errorText) {
  final up = errorText.toUpperCase();
  if (isGeminiModelNotFree(up)) return false;
  if (up.contains('GENERATEREQUESTSPERDAYPERPROJECTPERMODEL-FREETIER')) {
    return true;
  }
  return up.contains('GENERATE_CONTENT_FREE_TIER_REQUESTS') &&
      (up.contains('PERDAY') || up.contains('PER DAY') || up.contains('LIMIT: 20'));
}

/// Whether Gemini refused because the account cannot pay: an HTTP 402 (a
/// prepaid balance at 0, as Google's billing and error pages have it), or
/// one of two sentences that also come with a 429 RESOURCE_EXHAUSTED, the
/// status of a short rate limit. Google's pages do not quote them, only the
/// replies people post in its developer forum do, so nothing wider is
/// matched: the 10-minute spending rate limit is a 429 too, and passes by
/// itself. The bot's twin is `_is_gemini_billing_stop`;
/// shared/vectors/gemini_errors.json holds the replies for both.
bool isGeminiBillingStop(String errorText) {
  final up = errorText.toUpperCase();
  return RegExp(r'^HTTP 402\b').hasMatch(up) ||
      up.contains('PREPAYMENT CREDITS ARE DEPLETED') ||
      up.contains('EXCEEDED ITS MONTHLY SPENDING CAP');
}

/// Whether Gemini refused the key's project ([GeminiErrorClass.projectBlocked]):
/// the code and the sentence Google's troubleshooting page has for it, a
/// sentence users post in its developer forum (discuss.ai.google.dev, topics
/// 213863 and 198308), and the reason of a project the Gemini API is not
/// turned on for (topic 47831; google/api/error_reason.proto defines it for
/// every Google API). Nothing wider: a leaked or a restricted key is a
/// PERMISSION_DENIED too, and "free tier is not available in your country" is
/// the region. The bot's twin is `_is_gemini_project_blocked`.
bool isGeminiProjectBlocked(String errorText) {
  final up = errorText.toUpperCase();
  return up.contains('SERVICE_DISABLED') ||
      up.contains('FREE_TIER_VERIFICATION_REQUIRED') ||
      up.contains('PROJECT HAS BEEN DENIED ACCESS') ||
      up.contains('FREE TIER IS NOT AVAILABLE FOR THIS PROJECT');
}

/// Spec §3.3 classification order: billing, a model the free tier does not
/// have and the daily quota first (their texts also contain
/// RESOURCE_EXHAUSTED/QUOTA/429) and a refused project (PERMISSION_DENIED,
/// as a bad key), then rate limit, auth, network, model, unknown.
GeminiErrorClass classifyGeminiError(String errorText) {
  // A key refused on the phone ([GeminiAnalyzer._post]): the verdict of a
  // key Google rejects, though nothing was sent.
  if (isApiKeyUnsendableMessage(errorText)) return GeminiErrorClass.auth;
  if (errorText == _notGoogle) return GeminiErrorClass.networkService;
  final up = errorText.toUpperCase();
  if (up.startsWith(_blockedMarker)) return GeminiErrorClass.contentBlocked;
  if (isGeminiBillingStop(up)) return GeminiErrorClass.billing;
  if (isGeminiProjectBlocked(up)) return GeminiErrorClass.projectBlocked;
  if (isGeminiModelNotFree(up)) return GeminiErrorClass.modelError;
  if (isDailyFreeTierQuotaError(up)) return GeminiErrorClass.dailyQuotaExhausted;
  if (up.contains('RESOURCE_EXHAUSTED') ||
      up.contains('429') ||
      up.contains('QUOTA') ||
      up.contains('RATE_LIMIT')) {
    return GeminiErrorClass.quotaRateLimit;
  }
  // Any other 5xx (500 INTERNAL, a 502/504 HTML page from Google's front
  // end) is service trouble, never a verdict on the key — checked before
  // auth, whose bare 401/403 digits an HTML error page can contain.
  // Nor is a redirect, an answer with nothing in it (204) or an HTML page in
  // the place of a 404, which Google never sends here: a Wi-Fi sign-in or a
  // proxy answered. Its page may begin with empty lines.
  if (RegExp(r'^HTTP (5\d\d|[23]\d\d|404:\s*<)').hasMatch(up)) {
    return GeminiErrorClass.networkService;
  }
  // Auth: Google's JSON statuses / API_KEY_* reasons, or an HTTP 401/403
  // whose body is JSON. NOT bare 401/403 digits anywhere — a 400 naming
  // "4031 bytes" read as a rejected key — and NOT an HTML/text 401/403:
  // that is a front end, proxy or web filter answering in Google's place,
  // the key never judged (network class, retryable, no scan pause).
  if (up.contains('API_KEY') ||
      up.contains('UNAUTHENTICATED') ||
      up.contains('PERMISSION_DENIED')) {
    return GeminiErrorClass.auth;
  }
  final authStatus = RegExp(r'^HTTP 40[13]\b').hasMatch(up);
  if (authStatus) {
    return _isJsonObjectReply(errorText)
        ? GeminiErrorClass.auth
        : GeminiErrorClass.networkService;
  }
  // AFTER auth: a key complaint that also names a location is still about
  // the key. Matched on the region SENTENCES only ("User location is not
  // supported for the API use.", "… is not available in your country",
  // incl. "Gemini API free tier is not available in your country"): any
  // other FAILED_PRECONDITION is no VPN problem, and calling it one kept
  // the photo eligible and re-uploaded it on every scan.
  if (up.contains('LOCATION IS NOT SUPPORTED') ||
      up.contains('NOT AVAILABLE IN YOUR COUNTRY')) {
    return GeminiErrorClass.regionBlocked;
  }
  if (up.contains('UNAVAILABLE') ||
      up.contains('DEADLINE') ||
      up.contains('TIMEOUT') ||
      up.contains('CONNECTION') ||
      up.contains('503')) {
    return GeminiErrorClass.networkService;
  }
  // Before INVALID_ARGUMENT, which these arrive as. Matched on Google's
  // two image sentences only: any other INVALID_ARGUMENT (JSON mode on a
  // Gemma model, say) stays a model error, as the spec has it.
  if (up.contains('UNABLE TO PROCESS INPUT IMAGE') ||
      up.contains('PROVIDED IMAGE IS NOT VALID')) {
    return GeminiErrorClass.imageRejected;
  }
  if (up.contains('INVALID_ARGUMENT') ||
      up.contains('MODEL_NOT_FOUND') ||
      up.contains('NOT_FOUND')) {
    return GeminiErrorClass.modelError;
  }
  return GeminiErrorClass.unknown;
}

/// Whether the body after `HTTP <status>: ` decodes as a JSON object.
bool _isJsonObjectReply(String errorText) {
  final colon = errorText.indexOf(':');
  if (colon < 0) return false;
  try {
    return jsonDecode(errorText.substring(colon + 1)) is Map;
  } on FormatException {
    return false;
  }
}

/// Retryable = RESOURCE_EXHAUSTED/429/UNAVAILABLE/503 and neither the daily
/// quota nor an account that cannot pay, a refused project or a model the
/// free tier does not have (spec §3.3), plus a client deadline hit /
/// transport failure (spec §3.2: "treated as a retryable network error") and
/// other 5xx statuses.
bool isRetryableGeminiError(String errorText) {
  final up = errorText.toUpperCase();
  if (isDailyFreeTierQuotaError(up) ||
      isGeminiBillingStop(up) ||
      isGeminiProjectBlocked(up) ||
      isGeminiModelNotFree(up)) {
    return false;
  }
  return up.contains('RESOURCE_EXHAUSTED') ||
      up.contains('429') ||
      up.contains('UNAVAILABLE') ||
      up.contains('503') ||
      up.contains('DEADLINE') ||
      up.contains('TIMEOUT') ||
      up.contains('CONNECTION') ||
      RegExp(r'HTTP 5\d\d').hasMatch(up);
}

/// An image refusal ([GeminiErrorClass.imageRejected]) whose text asks for
/// a retry, as "Unable to process input image. Please retry …" does.
bool _imageRefusalAsksRetry(String errorText) =>
    classifyGeminiError(errorText) == GeminiErrorClass.imageRejected &&
    errorText.toUpperCase().contains('PLEASE RETRY');

/// Parse the server's retry hint — `retryDelay: "Ns"`, `retry in Ns`,
/// `retry in Nms` — ceil to int seconds, clamp [1,
/// gemini_retry_delay_cap_seconds (60, shared/constants.json)]; default 5
/// (spec §3.3, telegram_bot.py:852-869).
int parseRetryDelaySeconds(String errorText, {int fallback = 5}) {
  double? seconds;
  final ms = RegExp(r'retry in\s+(\d+(?:\.\d+)?)\s*ms', caseSensitive: false)
      .firstMatch(errorText);
  if (ms != null) {
    seconds = double.parse(ms.group(1)!) / 1000.0;
  } else {
    final m = RegExp('retryDelay[\'"]?\\s*:\\s*[\'"]?(\\d+(?:\\.\\d+)?)s',
                caseSensitive: false)
            .firstMatch(errorText) ??
        RegExp(r'retry in\s+(\d+(?:\.\d+)?)\s*s', caseSensitive: false)
            .firstMatch(errorText);
    if (m != null) seconds = double.parse(m.group(1)!);
  }
  if (seconds == null) {
    return fallback.clamp(1, SharedConstants.geminiRetryDelayCapSeconds);
  }
  return seconds.ceil().clamp(1, SharedConstants.geminiRetryDelayCapSeconds);
}

/// When the requests of a used-up daily free limit are back, for a refusal
/// at [now]. Google counts from midnight to midnight Pacific time
/// (aistudio.google.com/docs/rate-limits); five minutes are left for its
/// clock. The new count was once seen to start about an hour late
/// (discuss.ai.google.dev, topic 197849), so a refusal in the first two hours
/// of the day is tried again after one. Never further away than
/// [GeminiAnalyzer.dailyQuotaCooldown]. The bot's twin is
/// _gemini_quota_pause_end (shared/vectors/gemini_errors.json).
DateTime geminiQuotaPauseEnd(DateTime now) {
  final utc = now.toUtc();
  var reset = _pacificMidnight(utc);
  if (utc.difference(reset) >= const Duration(hours: 2)) {
    reset = _pacificMidnight(utc.add(const Duration(days: 1)));
  }
  final end = reset.isAfter(utc)
      ? reset.add(const Duration(minutes: 5))
      : utc.add(const Duration(hours: 1));
  final longest = utc.add(GeminiAnalyzer.dailyQuotaCooldown);
  return (end.isBefore(longest) ? end : longest).toLocal();
}

/// Midnight Pacific time on the UTC day of [utc]: 07:00 UTC under daylight
/// saving time (after the second Sunday of March, up to the first Sunday of
/// November), else 08:00.
DateTime _pacificMidnight(DateTime utc) {
  DateTime sunday(int month, int nth) {
    final first = DateTime.utc(utc.year, month);
    return first.add(Duration(days: (7 - first.weekday) % 7 + 7 * (nth - 1)));
  }

  final day = DateTime.utc(utc.year, utc.month, utc.day);
  final daylight = day.isAfter(sunday(3, 2)) && !day.isAfter(sunday(11, 1));
  return day.add(Duration(hours: daylight ? 7 : 8));
}

class GeminiAnalyzer
    implements AnalyzerService, TextIntentExplainer, LeftoverExplainer {
  GeminiAnalyzer(
    this._settings, {
    http.Client? client,
    Future<void> Function(Duration)? sleep,
    Future<Uint8List?> Function(Uint8List)? normalizer,
  })  : _client = client ?? connectLimitedClient(),
        _sleep = sleep ?? ((d) => Future<void>.delayed(d)),
        _normalize = normalizer ?? _computeNormalize;

  final AppSettings _settings;
  final http.Client _client;
  final Future<void> Function(Duration) _sleep;
  final Future<Uint8List?> Function(Uint8List) _normalize;

  /// Spec §3.3: GEMINI_ANALYSIS_MAX_ATTEMPTS = 3 (auto-intake path), from
  /// shared/constants.json as the bot's.
  static const int maxAttempts = SharedConstants.geminiAnalysisMaxAttempts;

  /// Spec §3.2: GEMINI_HTTP_DEADLINE_SECONDS = 90, hard client-side.
  static const Duration httpDeadline = Duration(seconds: 90);

  /// Spec §3.3: GEMINI_DAILY_QUOTA_COOLDOWN_SECONDS default 12 h, the
  /// longest a pause runs ([geminiQuotaPauseEnd]).
  static const Duration dailyQuotaCooldown = Duration(hours: 12);

  /// Spec §3.1 step 6: on normalization failure, send the original only if
  /// it is under 5 MB, else fail.
  static const int maxOriginalFallbackBytes = 5 * 1024 * 1024;

  // Spec §3.1: normalization runs off the UI thread.
  static Future<Uint8List?> _computeNormalize(Uint8List bytes) =>
      normalizeAnyForAnalysis(bytes);

  /// The model name the user typed is ONE path segment, encoded: as typed,
  /// a '#' or '?' in it moved the key out of the query and a '/' or a '%'
  /// escape changed the path, so Google answered a rejected key or another
  /// model (hunt h4-keys2). Encoded, it reaches Google as typed and a bad
  /// name gets the model-error line. The key is the query, as before.
  Uri _endpoint(String key) => Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/'
      '${Uri.encodeComponent(_settings.model)}'
      ':generateContent?key=${Uri.encodeQueryComponent(key)}');

  /// Google refused the `store` field in this run of the app ([_post]).
  static bool _storeRefused = false;

  @visibleForTesting
  static void resetStoreRefused() => _storeRefused = false;

  /// A 400 that names the field, e.g. `Unknown name "store": Cannot find
  /// field.`
  static bool _refusesStore(http.Response resp) =>
      resp.statusCode == 400 && RegExp(r'\bstore\b').hasMatch(resp.body);

  /// One POST to generateContent (spec §3.2 request shape). Returns the raw
  /// response body on HTTP 200 — which also clears the daily-quota pause
  /// latch ("any later Gemini success clears the pause", spec §3.3). Throws
  /// [GeminiException] carrying classifiable error text otherwise.
  Future<String> _post(List<Map<String, Object?>> parts,
      {String? apiKeyOverride, Map<String, Object?>? generationConfig}) async {
    final key = (apiKeyOverride ?? _settings.geminiApiKey ?? '').trim();
    if (key.isEmpty) {
      throw const GeminiException('API_KEY missing: no Gemini key configured');
    }
    // A key no request can carry (api_key_chars.dart). Its percent-encoded
    // copy went out and came back as a key Google rejected; the other
    // providers, whose key is a header, never sent it. Nothing is sent: the
    // line says why and never holds the key.
    if (!apiKeySendable(key)) {
      throw GeminiException(
          apiKeyUnsendableMessage('Gemini', apiKeySites['gemini']!));
    }
    String body({required bool askNotToKeep}) => jsonEncode({
          'contents': [
            {'parts': parts}
          ],
          // Spec §3.2: JSON mode guarantees syntax, not schema.
          'generationConfig': generationConfig ??
              const {'response_mime_type': 'application/json'},
          // Google keeps the requests of a paid project created since
          // 2026-10-26 in its logs, 55 days by default, unless the request
          // says no (aistudio.google.com/docs/logs-datasets).
          if (askNotToKeep) 'store': false,
        });
    Future<http.Response> send(String body) async {
      try {
        final req = http.Request('POST', _endpoint(key))
          ..headers['Content-Type'] = 'application/json'
          ..body = body;
        return await sendWithin(_client, req, httpDeadline);
      } on TimeoutException {
        // Spec §3.2: a deadline hit is a retryable network error.
        throw const GeminiException(_deadlineHit);
      } catch (e) {
        // The error's type only: a transport error's text can quote the
        // address, and the key is in it.
        throw GeminiException('CONNECTION error: ${e.runtimeType}');
      }
    }

    var resp = await send(body(askNotToKeep: !_storeRefused));
    if (!_storeRefused && _refusesStore(resp)) {
      // Google refuses a request over a field it does not take, and the
      // meal matters more than the field: once more without it, and from
      // then on, while the app runs, without asking first.
      resp = await send(body(askNotToKeep: false));
      _storeRefused = resp.statusCode != 400;
    }
    if (resp.statusCode != 200) {
      throw GeminiException('HTTP ${resp.statusCode}: ${resp.body}');
    }
    try {
      jsonDecode(resp.body);
    } on FormatException {
      throw const GeminiException(_notGoogle);
    }
    // The stored end, however far out: quotaPauseUntil hides one armed
    // under a clock set ahead (r3time3-3), which left on disk came back as
    // a pause in the last hours before its end.
    if (_settings.hasStoredQuotaPause) {
      await _settings.setQuotaPauseUntil(null); // spec §3.3 pause-clear rule
    }
    return resp.body;
  }

  /// The answer's text (spec §3.2): every text part of the first candidate
  /// but the model's thoughts, as Google's own libraries read it. A Gemma
  /// model sends an empty thought part in front of the answer.
  String _extractText(String responseBody) {
    dynamic decoded;
    var text = '';
    try {
      decoded = jsonDecode(responseBody);
      text = [
        for (final part in decoded['candidates'][0]['content']['parts'] as List)
          if (part is Map && part['thought'] != true && part['text'] is String)
            part['text'] as String
      ].join();
    } catch (_) {
      // No such parts: nothing was answered.
    }
    if (text.trim().isNotEmpty) return text;
    // A WITHHELD answer is not a malformed one: it said "unexpected
    // response shape" in English, read as a glitch worth retrying.
    final reason = _blockReason(decoded);
    if (reason != null) throw GeminiException('$_blockedMarker: $reason');
    throw GeminiException(decoded is! Map
        ? _notAnAnswer
        : _cutOffAtLimit(decoded)
            ? _noAnswerAtLimit
            : _noAnswer);
  }

  /// Not Google's answer at all, or one too large to read (http_reply.dart):
  /// the same request would end the same way.
  static const _notAnAnswer = 'unexpected response shape';

  /// An answer with nothing in it, and no reason given: the next one most
  /// often has the meal, so a photo gets one more try.
  static const _noAnswer = 'unexpected response shape: no candidates text';

  /// The model had used up its output before the answer began, and would
  /// again.
  static const _noAnswerAtLimit = 'unexpected response shape: MAX_TOKENS';

  static bool _cutOffAtLimit(dynamic decoded) {
    final candidates = decoded is Map ? decoded['candidates'] : null;
    final first =
        candidates is List && candidates.isNotEmpty ? candidates.first : null;
    return first is Map && first['finishReason'] == 'MAX_TOKENS';
  }

  static const _blockingFinishReasons = {
    'SAFETY',
    'RECITATION',
    'PROHIBITED_CONTENT',
    'BLOCKLIST',
    'SPII',
  };

  /// Why Gemini withheld its answer, or null when it did not.
  static String? _blockReason(dynamic decoded) {
    if (decoded is! Map) return null;
    final feedback = decoded['promptFeedback'];
    if (feedback is Map && feedback['blockReason'] is String) {
      return 'blockReason=${feedback['blockReason']}';
    }
    final candidates = decoded['candidates'];
    if (candidates is List && candidates.isNotEmpty) {
      final first = candidates.first;
      final finish = first is Map ? first['finishReason'] : null;
      if (finish is String && _blockingFinishReasons.contains(finish)) {
        return 'finishReason=$finish';
      }
    }
    return null;
  }

  /// This app stopped waiting. Google's own DEADLINE_EXCEEDED is a reply
  /// like any other, and is tried again in place.
  static const _deadlineHit = 'DEADLINE: client-side 90s deadline hit';

  String _pausedMessage() {
    final until = _settings.quotaPauseUntil;
    if (until == null) return 'Gemini daily quota exhausted — analysis paused.';
    final remaining = until.difference(DateTime.now());
    final h = remaining.inHours;
    final m = remaining.inMinutes.remainder(60);
    // Spec §3.3 pause UX, simplified single-user wording.
    return 'Gemini daily free-tier quota exhausted — analysis paused until '
        '${until.toIso8601String()} (~${h}h ${m}m left). '
        'Photos are kept as failed and can be retried later.';
  }

  String _userMessageFor(String errorText) {
    // badModelText knows it by its start.
    if (isGeminiModelNotFree(errorText)) {
      return 'Gemini model not found in the free tier — choose another model '
          'in Settings, or turn on billing in Google AI Studio.';
    }
    switch (classifyGeminiError(errorText)) {
      case GeminiErrorClass.dailyQuotaExhausted:
        return _pausedMessage();
      case GeminiErrorClass.quotaRateLimit:
        return 'Gemini rate limit hit — please try again shortly.';
      case GeminiErrorClass.billing: // the other providers' line
        return 'Provider balance or credits exhausted — check your Gemini '
            'billing.';
      case GeminiErrorClass.auth:
        if (isApiKeyUnsendableMessage(errorText)) return errorText;
        return 'Gemini rejected the API key. Check the key in Settings.';
      case GeminiErrorClass.projectBlocked:
        return 'Gemini does not let this project use the API: verify it or '
            'turn on billing in Google AI Studio, or enable the API in '
            'Google Cloud. A new key in the same project does not help.';
      case GeminiErrorClass.regionBlocked:
        return 'Gemini is not available from your current network region '
            '(check the VPN).';
      case GeminiErrorClass.contentBlocked:
        return 'Gemini declined to analyze this photo.';
      case GeminiErrorClass.networkService:
        return 'Error contacting Gemini (network or service issue). '
            'Please try again.';
      case GeminiErrorClass.modelError:
        return 'Gemini model error — check the model name in Settings.';
      // classifyAnalysisError reads 'could not process this photo' as
      // badPhoto, the localized "this photo could not be processed". An
      // iPhone run in the background defers a badPhoto; analyzePhoto says
      // what that costs here.
      case GeminiErrorClass.imageRejected:
        return 'Gemini could not process this photo.';
      case GeminiErrorClass.unknown:
        return 'Gemini request failed. Please try again.';
    }
  }

  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    final sw = Stopwatch()..start();
    final consent = ConsentWatch(_settings);
    // Spec §3.3: while paused, skip analysis entirely — no model call. The
    // pause expires, so this is retryable by definition.
    if (_settings.isQuotaPaused) {
      return AnalysisOutcome(
          error: _pausedMessage(), retryable: true, wall: sw.elapsed);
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

    // Spec §1.3: dietary profile appends to the photo prompt only. Reply
    // language LAST, after the recent-meals block (the server's order).
    final prompt = withReplyLanguage(
        withDietaryProfile(foodDetectionPrompt, _settings.dietaryProfile) +
            formatRecentMealsBlock(recentMeals ?? const []),
        chinese: _settings.repliesInChinese);
    final parts = <Map<String, Object?>>[
      {'text': prompt},
      {
        'inline_data': {
          'mime_type': 'image/jpeg',
          'data': base64Encode(sendBytes),
        }
      },
    ];

    if (!await consent.stillGiven()) {
      return AnalysisOutcome(
          error: sendNotAllowedMessage, retryable: true, wall: sw.elapsed);
    }
    // The consent was withdrawn during a wait: nothing is sent again, and
    // the photo is kept.
    var stopped = false;
    var emptyOnce = false;
    for (var attempt = 1;; attempt++) {
      String text;
      // The credentials this request carries: _post reads the key before
      // its first await, with nothing awaited in between.
      final revision = _settings.credentialRevision;
      try {
        text = _extractText(await _post(parts));
      } on GeminiException catch (e) {
        if (isDailyFreeTierQuotaError(e.message)) {
          // Spec §3.3: latch pause-until, persisted. The photo can succeed
          // once the pause lifts → retryable. Not armed when a key or a
          // model saved since has replaced the one refused
          // ([AppSettings.setQuotaPauseUntil]).
          await _settings.setQuotaPauseUntil(
              geminiQuotaPauseEnd(DateTime.now()),
              forProvider: AiProvider.gemini,
              revision: revision);
          return AnalysisOutcome(
              error: _pausedMessage(), retryable: true, wall: sw.elapsed);
        }
        // Not after this app's own deadline: a photo that took longer once
        // does so again, and each try uploads all of it. It is kept, and a
        // later scan sends it once more.
        if (attempt < maxAttempts &&
            e.message != _deadlineHit &&
            isRetryableGeminiError(e.message)) {
          await _sleep(Duration(seconds: parseRetryDelaySeconds(e.message)));
          if (await consent.stillGiven()) continue;
          stopped = true;
        }
        // An image refusal that asks for a retry ("Unable to process input
        // image. Please retry …") gets one, in place; refused again, this
        // analyzer's verdict is final (retryable: false). Its badPhoto
        // wording is also the pipeline's mark of a photo an engine could
        // not decode, though, so an iPhone run in the background
        // (PhotoPipeline.deferUndecodable, backgrounded) defers it instead
        // of failing it: each background run sends it again, up to twice,
        // until DeferredAssets passes it over (deferralsBeforePassOver in
        // deferred_assets.dart), and a foreground run then fails it.
        // gemini_analyzer_test pins this.
        if (attempt == 1 && _imageRefusalAsksRetry(e.message)) {
          await _sleep(Duration(seconds: parseRetryDelaySeconds(e.message)));
          if (await consent.stillGiven()) continue;
          stopped = true;
        }
        // An empty answer gets one more try too. Empty again it is final, as
        // each one can be billed, and reads as any answer that cannot be used.
        if (e.message == _noAnswer && !emptyOnce && attempt < maxAttempts) {
          emptyOnce = true;
          await _sleep(const Duration(seconds: 1));
          if (await consent.stillGiven()) continue;
          stopped = true;
        }
        if (!stopped &&
            (e.message == _noAnswer || e.message == _noAnswerAtLimit)) {
          return photoOutcomeFromReply('', sw);
        }
        // Exhausted in-place retries on a transient class (429/5xx/network),
        // the key is simply not configured yet, the account cannot pay, or
        // the network exits in a region Gemini does not serve (no in-place
        // retry for either: seconds do not refill a balance or move a VPN
        // node): the PHOTO is fine either way — a later scan may succeed.
        // Auth/model/parse/withheld/unreadable-image failures are not.
        // An HTML 401/403 (a front end or web filter answering in Google's
        // place) is network-class too: no in-place retry, photo kept.
        final cls = classifyGeminiError(e.message);
        final transient = stopped ||
            isRetryableGeminiError(e.message) ||
            e.message.startsWith('API_KEY missing') ||
            cls == GeminiErrorClass.billing ||
            cls == GeminiErrorClass.regionBlocked ||
            cls == GeminiErrorClass.networkService;
        return AnalysisOutcome(
            error: _userMessageFor(e.message),
            retryable: transient,
            wall: sw.elapsed);
      }

      return photoOutcomeFromReply(text, sw);
    }
  }

  @override
  Future<Map<String, dynamic>?> leftoverIntent(
          Uint8List originalBytes, String originalCompact) async =>
      (await leftoverOutcome(originalBytes, originalCompact)).json;

  /// [leftoverIntent] plus the photo path's wording for the failure, and its
  /// tries while Gemini is busy, for as long as [stillWanted] says so.
  @override
  Future<LeftoverOutcome> leftoverOutcome(
      Uint8List originalBytes, String originalCompact,
      {bool Function()? stillWanted}) async {
    final consent = ConsentWatch(_settings);
    // Same shape as analyzePhoto minus the is_food gate: leftover replies
    // are {same_meal, leftover_fraction, items} — the PURE applyLeftover
    // layer owns every clamp, so the raw map is returned as-is.
    final sendBytes = await _normalize(originalBytes) ??
        unprocessedFallback(originalBytes, maxBytes: maxOriginalFallbackBytes);
    if (sendBytes == null) {
      return LeftoverOutcome(null,
          error: undecodablePhotoOutcome(originalBytes, Stopwatch()).error);
    }
    final prompt = sharedLeftoverPrompt(originalAnalysis: originalCompact);
    final parts = <Map<String, Object?>>[
      {'text': prompt},
      {
        'inline_data': {
          'mime_type': 'image/jpeg',
          'data': base64Encode(sendBytes),
        }
      },
    ];
    // Left, or stopped in Settings, while the photo was decoded.
    if (stillWanted?.call() == false || !await consent.stillGiven()) {
      return const LeftoverOutcome(null);
    }
    for (var attempt = 1;; attempt++) {
      final revision = _settings.credentialRevision; // as analyzePhoto's
      try {
        return LeftoverOutcome(
            leftoverFromReply(_extractText(await _post(parts))));
      } on GeminiException catch (e) {
        if (isDailyFreeTierQuotaError(e.message)) {
          await _settings.setQuotaPauseUntil(
              geminiQuotaPauseEnd(DateTime.now()),
              forProvider: AiProvider.gemini,
              revision: revision);
        } else if (attempt < maxAttempts &&
            // Not after this app's own deadline: the user waits on the
            // screen, and has done so for a minute and a half.
            !e.message.startsWith('DEADLINE: client-side') &&
            (isRetryableGeminiError(e.message) ||
                attempt == 1 && _imageRefusalAsksRetry(e.message))) {
          await _sleep(Duration(seconds: parseRetryDelaySeconds(e.message)));
          if (stillWanted?.call() != false && await consent.stillGiven()) {
            continue;
          }
        }
        // An answer without any text is an answer that cannot be used.
        if (e.message.startsWith('unexpected response shape')) {
          return const LeftoverOutcome(null);
        }
        return LeftoverOutcome(null, error: _userMessageFor(e.message));
      }
    }
  }

  @override
  Future<Map<String, dynamic>?> textIntent(String prompt) async =>
      (await textIntentOutcome(prompt)).json;

  /// [textIntent] plus the photo path's wording for the failure
  /// ([_userMessageFor]), so the chat can name a rejected key or model. It
  /// is sent once: nothing to ask [stillWanted] about.
  @override
  Future<TextIntentOutcome> textIntentOutcome(String prompt,
      {bool Function()? stillWanted}) async {
    // Single attempt: spec §3.3's retry loop is the photo path; the text
    // handler surfaces transport errors to the user directly (spec §4 step 4).
    final revision = _settings.credentialRevision; // as analyzePhoto's
    String text;
    try {
      text = _extractText(
          await _post(<Map<String, Object?>>[
        {
          'text': withReplyLanguage(prompt,
              chinese: _settings.repliesInChinese)
        }
      ]));
    } on GeminiException catch (e) {
      if (isDailyFreeTierQuotaError(e.message)) {
        await _settings.setQuotaPauseUntil(
            geminiQuotaPauseEnd(DateTime.now()),
            forProvider: AiProvider.gemini,
            revision: revision);
      }
      // Google answered, with nothing in it: no word about the connection.
      if (e.message == _noAnswer || e.message == _noAnswerAtLimit) {
        return textIntentOutcomeFromReply('');
      }
      return TextIntentOutcome(null, error: _userMessageFor(e.message));
    }
    return textIntentOutcomeFromReply(text);
  }

  @override
  Future<String?> validateKey(String apiKey) async {
    // Spec §3: a 1-token REAL generation — models.list does NOT catch region
    // blocks. Only the HTTP status matters; a MAX_TOKENS-truncated body with
    // no text part is still a valid key.
    try {
      await _post(
        const [
          {'text': 'ping'}
        ],
        apiKeyOverride: apiKey,
        generationConfig: const {'maxOutputTokens': 1},
      );
      return null;
    } on GeminiException catch (e) {
      // A quota-class response PROVES the key authenticated (bad keys get
      // 400/401/403, never 402 or 429) — report the key as accepted so it
      // persists.
      // Refusing to save a valid key while the daily quota is spent locked
      // users out of onboarding for hours (hit live on the iPhone,
      // 2026-07-24). ONLY a genuine HTTP response ('HTTP <status>: ...')
      // may qualify: transport-error texts embed arbitrary strings —
      // including the typed key inside the request URL — which could
      // substring-match the 429/QUOTA classifier and persist garbage.
      if (e.message.startsWith('HTTP ')) {
        // Nor is a model that this key has to pay for the key's fault.
        if (isGeminiModelNotFree(e.message)) return null;
        switch (classifyGeminiError(e.message)) {
          case GeminiErrorClass.quotaRateLimit:
          case GeminiErrorClass.billing:
          case GeminiErrorClass.dailyQuotaExhausted:
            return null;
          default:
            break;
        }
      }
      return _userMessageFor(e.message);
    }
  }

  @override
  Future<KeyProbe> probeKey(String apiKey) async {
    try {
      await _post(
        const [
          {'text': 'ping'}
        ],
        apiKeyOverride: apiKey,
        generationConfig: const {'maxOutputTokens': 1},
      );
      return const KeyProbe(KeyProbeResult.ok);
    } on GeminiException catch (e) {
      switch (classifyGeminiError(e.message)) {
        // Gemini's free tier has no balance to run out of; the daily cap
        // is the equivalent "the key is fine, you cannot spend now".
        case GeminiErrorClass.dailyQuotaExhausted:
          return KeyProbe(KeyProbeResult.outOfCredit,
              message: _pausedMessage());
        case GeminiErrorClass.billing:
          return KeyProbe(KeyProbeResult.outOfCredit,
              message: _userMessageFor(e.message));
        case GeminiErrorClass.projectBlocked:
          return KeyProbe(KeyProbeResult.accountBlocked,
              message: _userMessageFor(e.message));
        case GeminiErrorClass.quotaRateLimit:
        case GeminiErrorClass.networkService:
          // A DEADLINE/CONNECTION failure is a network problem, not a
          // rejected key — do not send the user to regenerate a fine key.
          return KeyProbe(KeyProbeResult.rateLimited,
              message: _userMessageFor(e.message),
              serviceDown: isServiceDown(int.tryParse(
                  RegExp(r'^HTTP (\d+)').firstMatch(e.message)?.group(1) ??
                      '')));
        // A wrong model name is not a rejected key: classifyGeminiError
        // tests API_KEY/401/403 first, so every key complaint is `auth`.
        case GeminiErrorClass.modelError:
          return KeyProbe(KeyProbeResult.modelNotFound,
              message: _userMessageFor(e.message));
        // No message for a genuine auth refusal: the diagnostics page
        // shows it as raw evidence, and the generic English sentence only
        // restated the localized summary (loop find 2026-10-08).
        // A key refused on the phone keeps its line: it says why, and
        // where to copy the key again.
        case GeminiErrorClass.auth:
          return isApiKeyUnsendableMessage(e.message)
              ? KeyProbe(KeyProbeResult.rejected, message: e.message)
              : const KeyProbe(KeyProbeResult.rejected);
        // The key was never judged: a different VPN node is the fix.
        case GeminiErrorClass.regionBlocked:
          return KeyProbe(KeyProbeResult.regionBlocked,
              message: _userMessageFor(e.message));
        // Not about the key, every complaint about which is `auth`. (A
        // 'ping' carries no photo: an image refusal or a withheld answer
        // cannot answer it.) The page shows the message as what was
        // answered, so it ends with Google's own sentence.
        case GeminiErrorClass.contentBlocked:
        case GeminiErrorClass.imageRejected:
        case GeminiErrorClass.unknown:
          return KeyProbe(KeyProbeResult.unclear,
              message: [
                _userMessageFor(e.message),
                ?providerSentence(
                    e.message.replaceFirst(RegExp(r'^HTTP \d+: '), ''),
                    key: apiKey.trim()),
              ].join(' — '));
      }
    }
  }
}
