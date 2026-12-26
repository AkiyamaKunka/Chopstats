part of 'provider_analyzers.dart';

/// The user's OWN CalorieTracker server as an analyzer: photos and prompts
/// go to its /api/analyze_photo and /api/text_intent endpoints, which run
/// the Claude Code CLI under the owner's Claude SUBSCRIPTION — so analyses
/// cost no API money.
///
/// Why the phone does NOT carry a subscription token directly: Claude
/// subscription credentials authorize Claude Code itself, not arbitrary
/// third-party clients, and an APK is a shipping container for whatever is
/// baked into it (this build gets handed to other people). The server
/// already holds that credential legitimately and runs the real CLI, so the
/// device only ever stores the server's own upload key.
///
/// Transport: https:// only. A plain http:// address would carry the
/// upload key, the photo bytes and the meal text across the network
/// unencrypted (sweep finding P0), so while the https switch is on
/// (core/server_transport.dart, owner decision 2026-11-13) every method
/// here sends NOTHING to it — no photo, no text, no X-API-Key — and says
/// [kServerNeedsHttpsMessage] instead ([_refused]). docs/SERVER_TLS.md
/// puts Caddy in front of Flask for the certificate.
///
/// Every request goes through an [HttpsOnlyServerClient] wrapped around
/// [client] (services/server_http_client.dart): the choke point that
/// refuses such an address whatever method sends, sends the upload key
/// only to the host it was saved for, and turns redirects off. The
/// [_refused] and [_keyElsewhere] checks below are only for the words the
/// user sees (and to skip a photo's decode).
class ServerAnalyzer extends _HttpVisionAnalyzer {
  ServerAnalyzer(super.settings,
      {http.Client? client, super.sleep, super.normalizer})
      : super(
            client: HttpsOnlyServerClient.wrap(client,
                keyFor: settings.serverKeyFor));

  @override
  String? get apiKey => settings.serverApiKey;
  @override
  String get model => 'server';
  @override
  String get providerLabel => 'server';

  @override
  String? unavailableMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final reason = decoded['reason'];
        if (reason is String && reason.isNotEmpty) {
          // retry:true (busy CLI) — seconds fix it, so let the normal
          // in-place retry run. Anything else is terminal for this photo:
          // the run HAPPENED and produced nothing usable, and three more
          // 120 s CLI runs would spend the subscription for the same
          // answer (review 2026-07-31).
          //
          // retry:false on the plan's credits refusal (telegram_bot.py
          // _api_plan_refused: the CLI's words name credits, or the
          // server's own line for it): the selected model is refused for
          // every photo until another is chosen (r4contract-1). Said apart
          // so the pipeline pauses the scan rather than burn each photo;
          // it keeps the words serverReason reads the reason after.
          if (decoded['retry'] == false && _refusesModel(reason)) {
            return 'The server cannot use the selected model, so it '
                'cannot analyze right now: $reason.';
          }
          // No "retry" and a reason the server gives for a plan it cannot
          // run at all (telegram_bot.py _backend_unavailable): the same for
          // every photo until that is fixed on the server. Said apart for
          // the same pause.
          if (!decoded.containsKey('retry') && serverSetupGap(reason) != null) {
            return 'The server cannot run its AI, so it cannot analyze right '
                'now: $reason.';
          }
          final until = _planLimitUntil(decoded);
          if (until != null) {
            final whose = decoded['code'] == 'model_limit' ? 'model' : 'plan';
            return "The server's Claude $whose has reached its limit until "
                '${until.toIso8601String()}, so it cannot analyze right now: '
                '$reason.';
          }
          return 'The server cannot analyze right now: $reason.';
        }
      }
    } on FormatException {
      // fall through to the generic transient message
    }
    return null;
  }

  /// When the server's Claude plan, or the one model it was asked to use,
  /// answers again (telegram_bot.py _api_plan_refused, "resets_at" in epoch
  /// seconds), in UTC. Null when the
  /// server does not say, or names a time that is over or more than a month
  /// away, further than any window of a plan.
  static DateTime? _planLimitUntil(Map decoded) {
    final at = decoded['resets_at'];
    if (!const {'plan_limit', 'model_limit'}.contains(decoded['code']) ||
        at is! num ||
        !at.isFinite) {
      return null;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final ms = at * 1000;
    if (ms <= now || ms > now + const Duration(days: 32).inMilliseconds) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(ms.toInt(), isUtc: true);
  }

  /// The plan's terminal refusal of the model, in the words the server
  /// passes on: the CLI's sentence names credits (claude_analyzer
  /// _plan_refusal calls exactly those terminal), or, with no sentence,
  /// the server's own "cannot serve the selected model".
  static bool _refusesModel(String reason) {
    final r = reason.toLowerCase();
    return r.contains('credit') || r.contains('cannot serve the selected model');
  }

  @override
  bool? unavailableRetry(String body) {
    try {
      final decoded = jsonDecode(body);
      // Bools only, ON PURPOSE. The server's "retry": "later" (a closed
      // Claude-plan usage window, a CLI timeout — 2026-10-07) lands on
      // the null branch below: keep the photo for the next scan, but do
      // not spend three in-place attempts on a window that is still
      // closed. Server-side fix; this reader needed no change.
      if (decoded is Map && decoded['retry'] is bool) {
        return decoded['retry'] as bool;
      }
    } on FormatException {
      // fall through
    }
    return null; // old server / configuration refusal / "later"
  }

  /// The server's own 400 codes (no_image, bad_recent_meals, bad_model,
  /// bad_effort, bad_backend, …): repeat the code so the outcome names
  /// WHICH contract broke. Anything without a string `error` (an old
  /// server, a proxy page) keeps the generic path.
  @override
  String? rejectedMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is String) {
        final code = (decoded['error'] as String).trim();
        if (code.isNotEmpty && RegExp(r'^[a-z_]{1,40}$').hasMatch(code)) {
          return 'The server rejected this request ($code).';
        }
      }
    } on FormatException {
      // fall through
    }
    return null;
  }

  /// The server refuses a dietary profile over its API_PROFILE_MAX_CHARS
  /// (4000 by default) with 413 profile_too_large — before any CLI run,
  /// and again for every photo until the profile is shortened. The bare
  /// 'HTTP 413' named nothing to change (r171 C22). Any other 413 (a
  /// proxy's size limit, image_too_large) keeps the generic path.
  @override
  String? tooLargeMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] == 'profile_too_large') {
        return 'Your dietary profile is too long for your server: shorten '
            'it in Settings › Dietary Profile, then retry the photo.';
      }
    } on FormatException {
      // fall through
    }
    return null;
  }

  /// The server runs a Claude CLI analysis (up to ~120 s, and up to ~240 s
  /// across its internal stream→file fallback) behind a synchronous Flask
  /// handler, so the 90 s API default would abandon work that is still
  /// running — and the retry would only meet the server's own
  /// single-flight lock, turning a slow success into a hard failure.
  @override
  Duration get deadline => const Duration(minutes: 5);

  /// The server keeps the answer of a run whose phone has stopped waiting,
  /// for 10 minutes (claude_analyzer.py's answer memo).
  @override
  bool get resendsAfterDeadline => true;

  /// The server composes the prompt: it gets `lang` and appends the
  /// directive itself (an old server ignores the field).
  @override
  bool get appendsReplyLanguage => false;

  /// `lang` for /api/analyze_photo and /api/text_intent — never for
  /// /api/analyze_leftover, whose item names must stay verbatim.
  Map<String, String> _replyLanguage() =>
      settings.repliesInChinese ? const {'lang': 'zh'} : const {};

  /// The URL of [path] on the saved address. FormatException when the
  /// address cannot carry it ([serverAddressUnusable]): it does not parse,
  /// or carries a query or a fragment, which would swallow [path] and send
  /// the request to the server's root.
  Uri _uri(String path) {
    final base = settings.serverBaseUrl;
    if (serverAddressUnusable(base)) {
      throw FormatException('not a server address', base);
    }
    return Uri.parse('$base$path');
  }

  /// What an address that cannot become a URL says ('http://host:5OOO' —
  /// a letter O in the port — throws FormatException in [_uri]). It names
  /// the 'server address', so classifyAnalysisError reads it as
  /// noServerKey: user state, the photo kept (run 7, B2).
  static const String _badAddressMessage =
      'Check your server address in Settings — it is not a valid web '
      'address.';

  /// What a 404 from the server says: the address leads to no Chopstats
  /// API (a path such as '…/api' saved after it by an older app, or
  /// another web server there). Permanent, as before: a retry would upload
  /// the photo again for the same 404, and Photo Coverage's Retry all
  /// recovers it once the address is fixed. But it names the 'server
  /// address' and 'not a valid web address', and nothing about the key, so
  /// the user reads errBadServerAddress in the app's language instead of
  /// 'Provider request failed: HTTP 404' (settings-2).
  static const String _notFoundAddressMessage =
      'Check your server address in Settings — it is not a valid web '
      'address for your server (HTTP 404). Enter just the server\'s '
      'address, like https://your.server.';

  @override
  String? get notFoundMessage => _notFoundAddressMessage;

  /// Whether nothing may be sent to the saved address: the https switch
  /// is on and it does not start with https:// (core/server_transport.dart;
  /// a debug build keeps http:// to this device itself). Read at every
  /// call, before anything is built, decoded or sent, like the address.
  bool get _refused => serverAddressRefused(settings.serverBaseUrl);

  /// Whether the user allows the server on its current plan
  /// (aiConsentRoute). The consent says nothing is sent before Allow, and
  /// nothing more after Stop Sharing; the free auth_check that Settings
  /// reads by itself carries the upload key, so [serverLoginState] and
  /// [serverFeatures] send nothing without it either (a cold start sent
  /// one while sharing was stopped: Android QA Q2), nor does
  /// [startClaudeAuth], whose page asks first. The photo, text and
  /// leftover calls are let through by the consent before they get here
  /// (AiSendGate, ensureAiConsent).
  bool get _allowed =>
      settings.hasAiConsent(aiConsentRoute('server', settings.serverBackend));

  /// Whether the upload key was saved for another host than the saved
  /// address (AppSettings.serverKeyHost): the client sends it nowhere
  /// else, so nothing is sent; said as user state
  /// ([kServerKeyOtherHostMessage], classified noServerKey: kept, not
  /// burned). Read at every call, like the address.
  bool get _keyElsewhere =>
      (settings.serverApiKey ?? '').trim().isNotEmpty &&
      serverKeyForOtherHost(settings.serverKeyHost, settings.serverBaseUrl);

  /// Whether the saved upload key has a character no request can carry in
  /// its header (core/server_transport.dart serverKeySendable: a zero-width
  /// space from a copy, an accented letter, a control character). dart:io
  /// refused such a header before anything left the phone, which read as a
  /// dropped connection: three tries and 15 s of waits per photo, at every
  /// scan (hunt r2setup-2). Nothing is built with it; said as user state
  /// ([kServerKeyUnsendableMessage], classified noServerKey: kept, not
  /// burned). Read at every call, like the address.
  bool get _keyUnsendable =>
      !serverKeySendable((settings.serverApiKey ?? '').trim());

  /// Whether the saved address can carry a request ([_uri]; an empty one
  /// is reported on its own, by [buildRequest]).
  bool get _addressUsable {
    try {
      _uri('/api/auth_check');
      return true;
    } on FormatException {
      return false;
    }
  }

  /// The plan ('claude', 'glm' or 'doubao') a photo or text call is bound
  /// to: read once, as the call starts — in the same turn as the consent
  /// check that let it through (the pipeline's AiSendGate awaits nothing
  /// before the analyzer call) — and sent with every attempt. Each attempt
  /// used to read it again, after the decode and the retry waits, so a plan
  /// switched to meanwhile got the photo or the typed text: GLM or Doubao,
  /// whose consent and mainland-China note the user never saw (review
  /// 171). A zone value, not a field: the chat, diagnostics and leftover
  /// calls share this instance with the photo in flight.
  static final Object _callPlan = Object();

  /// The plan of the call this runs in; the live setting outside one.
  String get _plan =>
      Zone.current[_callPlan] as String? ?? settings.serverBackend;

  /// Runs [call] bound to the plan selected now ([_callPlan]).
  Future<T> _onPlanNow<T>(Future<T> Function() call) =>
      runZoned(call, zoneValues: {_callPlan: settings.serverBackend});

  /// An address that cannot become a URL used to throw out of analyzePhoto
  /// (the pipeline then burned every automatic photo to 'failed'). Checked
  /// before the photo is decoded: until the address is fixed, each scan
  /// would otherwise decode every window photo only to fail on the URL.
  /// A refused (http://) address is the same user state: kept, no
  /// in-place retry, nothing decoded or sent.
  @override
  Future<AnalysisOutcome> analyzePhoto(Uint8List originalBytes,
      {List<Map<String, dynamic>>? recentMeals}) async {
    if (_refused) {
      return const AnalysisOutcome(
          error: kServerNeedsHttpsMessage,
          retryable: true,
          wall: Duration.zero);
    }
    if (settings.serverBaseUrl.isNotEmpty && !_addressUsable) {
      return const AnalysisOutcome(
          error: _badAddressMessage, retryable: true, wall: Duration.zero);
    }
    if (_keyElsewhere) {
      return const AnalysisOutcome(
          error: kServerKeyOtherHostMessage,
          retryable: true,
          wall: Duration.zero);
    }
    if (_keyUnsendable) {
      return const AnalysisOutcome(
          error: kServerKeyUnsendableMessage,
          retryable: true,
          wall: Duration.zero);
    }
    return _onPlanNow(
        () => super.analyzePhoto(originalBytes, recentMeals: recentMeals));
  }

  /// Bound to the plan selected as it starts ([_callPlan]): its busy wait
  /// can last about 105 s. [textIntent] comes through here too.
  @override
  Future<TextIntentOutcome> textIntentOutcome(String prompt,
          {bool Function()? stillWanted}) =>
      _onPlanNow(
          () => super.textIntentOutcome(prompt, stillWanted: stillWanted));

  /// The `backend` each request carried. The analyzed_by receipt is
  /// checked against THAT, not the live setting: a plan switched while a
  /// 20-60 s photo run was in flight discarded the correct (already paid)
  /// reply and failed the photo with "update the server" (run 7, B3).
  /// Per request, not a field: the chat, diagnostics and leftover calls
  /// share this instance with the photo in flight.
  final Expando<String> _sentBackend = Expando<String>('sentBackend');

  /// The user's Claude-plan model/effort choice (2026-08-05). Sent ONLY
  /// on the claude backend ('' = omit = server default): the vendor plans
  /// map model names server-side and the API 400s overrides for them.
  /// [plan] is the backend the request carries.
  Map<String, String> _planChoice(String plan) {
    if (plan != 'claude') return const {};
    return {
      if (settings.serverModel.isNotEmpty) 'model': settings.serverModel,
      if (settings.serverEffort.isNotEmpty) 'effort': settings.serverEffort,
    };
  }

  static const String _notSetUpMessage =
      'No server address or upload key is set — add them in Settings.';

  /// Why nothing can be sent to the saved server right now, in the photo
  /// path's words; null when something can.
  String? get _unsendableMessage {
    if ((apiKey ?? '').trim().isEmpty || settings.serverBaseUrl.isEmpty) {
      return _notSetUpMessage;
    }
    if (_refused) return kServerNeedsHttpsMessage;
    if (!_addressUsable) return _badAddressMessage;
    if (_keyElsewhere) return kServerKeyOtherHostMessage;
    if (_keyUnsendable) return kServerKeyUnsendableMessage;
    return null;
  }

  @override
  Future<LeftoverOutcome> leftoverOutcome(
      Uint8List originalBytes, String originalCompact,
      {bool Function()? stillWanted}) async {
    // Server path: ship the COMPACT ORIGINAL ANALYSIS, never a prompt —
    // the server re-sanitizes it and composes the leftover prompt from
    // its own shared/ copy (same posture as analyze_photo).
    final unsendable = _unsendableMessage;
    if (unsendable != null) {
      // Refused before the decode, not only at the client.
      return LeftoverOutcome(null, error: unsendable);
    }
    final key = (apiKey ?? '').trim();
    // The plan as the call starts, before the decode ([_callPlan]).
    final sentBackend = settings.serverBackend;
    final consent = ConsentWatch(settings);
    final sendBytes = await _normalize(originalBytes) ??
        unprocessedFallback(originalBytes,
            maxBytes: _HttpVisionAnalyzer.maxOriginalFallbackBytes);
    if (sendBytes == null) {
      return LeftoverOutcome(null,
          error: undecodablePhotoOutcome(originalBytes, Stopwatch()).error);
    }
    final body = jsonEncode({
      'image_b64': base64Encode(sendBytes),
      'original_analysis': originalCompact,
      'backend': sentBackend,
      ..._planChoice(sentBackend),
    });
    // Left, or stopped in Settings, while the photo was decoded.
    if (stillWanted?.call() == false || !await consent.stillGiven()) {
      return const LeftoverOutcome(null);
    }
    try {
      http.Response resp;
      for (var attempt = 1;; attempt++) {
        final req = http.Request('POST', _uri('/api/analyze_leftover'))
          ..headers['content-type'] = 'application/json'
          ..headers['X-API-Key'] = key
          ..headers['X-Client-Platform'] = 'app'
          ..body = body;
        resp = await client.send(req).then(readReply).timeout(deadline);
        // Same busy wait as textIntent: the server answers an instant 503
        // {reason, retry: true} while a photo run holds its CLI lock — the
        // auto-scan's run on every app open — and one attempt showed the
        // leftover screen's "couldn't estimate" error exactly then. Only
        // that verdict waits (the screen's spinner is up and its re-entry
        // guard blocks a second tap); retry: false (the run happened) and
        // "later" (a closed usage window) stay single-attempt, like every
        // other non-200.
        if (resp.statusCode == 503 &&
            unavailableMessage(resp.body) != null &&
            unavailableRetry(resp.body) == true &&
            attempt < _HttpVisionAnalyzer.textBusyAttempts) {
          await _sleep(Duration(seconds: 5 * attempt));
          if (stillWanted?.call() != false && await consent.stillGiven()) {
            continue;
          }
        }
        break;
      }
      if (resp.statusCode != 200) _throwHttpFailure(resp.statusCode, resp.body);
      final decoded = jsonDecode(resp.body);
      if (decoded is Map && decoded['leftover'] is Map) {
        // Same receipt rule as the photo path: a pre-upgrade server
        // ignores the backend field and answers analyzed_by:'claude' —
        // accepting that reply silently bills the wrong plan forever
        // (pressure-test find). Compared with the backend this request
        // asked for: a plan switched meanwhile is not a wrong payer.
        final paidBy = decoded['analyzed_by'];
        if (paidBy is String && paidBy != sentBackend) {
          throw _wrongPayer(paidBy, sentBackend);
        }
        return LeftoverOutcome(
            (decoded['leftover'] as Map).cast<String, dynamic>());
      }
      return const LeftoverOutcome(null); // an answer without an estimate
    } on _ProviderException catch (e) {
      return LeftoverOutcome(null, error: e.userMessage);
    } on ServerHandshakeException catch (e) {
      return LeftoverOutcome(null, error: e.message);
    } catch (_) {
      // No connection, the deadline, or a page in the server's place: the
      // photo path's line for a request that did not get through.
      return LeftoverOutcome(null,
          error: const _ProviderException('connection error', transient: true)
              .userMessage);
    }
  }

  /// The refusal of a reply another plan than [sent] paid for.
  static _ProviderException _wrongPayer(String by, String sent) =>
      _ProviderException(
          'The server analyzed with "$by", not the selected '
          '"$sent" — update the server so it '
          'understands backend selection.',
          transient: false,
          verbatimMessage: true);

  @override
  http.Request buildRequest(String key,
      {required String prompt,
      Uint8List? jpegBytes,
      required int maxTokens,
      List<Map<String, dynamic>> recentMeals = const []}) {
    if (settings.serverBaseUrl.isEmpty) {
      // Retryable at the OUTCOME level (the user may add the address later)
      // but nothing to retry in place.
      throw const _ProviderException(
          'Add your server address in Settings to use the subscription path.',
          transient: true,
          retryInPlace: false,
          verbatimMessage: true);
    }
    if (_refused) {
      // Kept for when the address is https://; nothing to retry in place.
      throw const _ProviderException(kServerNeedsHttpsMessage,
          transient: true, retryInPlace: false, verbatimMessage: true);
    }
    if (_keyElsewhere) {
      // Kept for when the key is this server's; nothing to retry in place.
      throw const _ProviderException(kServerKeyOtherHostMessage,
          transient: true, retryInPlace: false, verbatimMessage: true);
    }
    if (!serverKeySendable(key)) {
      // Kept for the key copied again; nothing to retry in place.
      throw const _ProviderException(kServerKeyUnsendableMessage,
          transient: true, retryInPlace: false, verbatimMessage: true);
    }
    final isPhoto = jpegBytes != null;
    final Uri url;
    try {
      url = _uri(isPhoto ? '/api/analyze_photo' : '/api/text_intent');
    } on FormatException {
      // Outside _post's transport try: anything but a _ProviderException
      // here escaped the analyzer's "never throws" contract.
      throw const _ProviderException(_badAddressMessage,
          transient: true, retryInPlace: false, verbatimMessage: true);
    }
    final backend = _plan;
    final req = http.Request('POST', url)
      ..headers['content-type'] = 'application/json'
      ..headers['X-API-Key'] = key
      ..headers['X-Client-Platform'] = 'app'
      // PHOTO: send only the dietary PROFILE, never a whole prompt. The
      // server composes the analysis prompt from its own shared/ copy — a
      // caller-authored prompt is an instruction channel into the CLI, and
      // the CLI's image path necessarily has the Read tool enabled.
      // TEXT: the prompt IS the user's request, and that endpoint runs
      // with tools disabled.
      ..body = jsonEncode(isPhoto
          ? {
              'image_b64': base64Encode(jpegBytes),
              'dietary_profile': settings.dietaryProfile ?? '',
              // Whose subscription pays on the server: 'claude' (default),
              // 'glm' (coding plan) or 'doubao' (agent plan). The plan
              // keys live in the SERVER's .env — never on the phone.
              'backend': backend,
              // Nobody waits for this one ([forScanPhoto]): while the plan's
              // usage window is closed the server may answer it without a
              // run. Not the first photo of a look the user asked for.
              if (isScanPhoto && !settings.autoScanAsked) 'automatic': true,
              if (recentMeals.isNotEmpty) 'recent_meals': recentMeals,
              ..._planChoice(backend),
              ..._replyLanguage(),
            }
          : {
              'prompt': prompt,
              'backend': backend,
              ..._planChoice(backend),
              ..._replyLanguage(),
            });
    _sentBackend[req] = backend;
    return req;
  }

  @override
  String extractTextFor(http.BaseRequest req, Map<String, dynamic> body) =>
      _extractPaidBy(_sentBackend[req] ?? settings.serverBackend, body);

  @override
  String extractText(Map<String, dynamic> body) =>
      _extractPaidBy(settings.serverBackend, body);

  String _extractPaidBy(String sent, Map<String, dynamic> body) {
    // Photos answer {ok, analysis}, text answers {ok, result}. The base
    // layer wants TEXT to parseAiJson, so hand the payload back as JSON —
    // that keeps every downstream rule (coerceIsFood, bare-array handling)
    // identical to the direct-API providers.
    //
    // analyzed_by is the payer receipt: a pre-upgrade server IGNORES the
    // request's backend field, answers analyzed_by:'claude', and would
    // silently spend the Claude plan forever while the user believes GLM
    // or Doubao is paying. Refuse the mismatch loudly — permanent, since
    // only a server update fixes it (a retry would spend the WRONG plan
    // again and discard the result again).
    final by = body['analyzed_by'];
    if (by is String && by.isNotEmpty && by != sent) {
      throw _wrongPayer(by, sent);
    }
    final payload = body['analysis'] ?? body['result'];
    if (payload == null) throw const FormatException('no payload');
    return jsonEncode(payload);
  }

  /// Begin the server's Claude OAuth re-connect (the server spawns its own
  /// `claude setup-token`): returns the OFFICIAL Anthropic authorize URL
  /// for the system browser, or an error message. No credential is
  /// involved on this side beyond the server upload key.
  Future<({String? url, String? error})> startClaudeAuth() async {
    final base = settings.serverBaseUrl;
    final key = (settings.serverApiKey ?? '').trim();
    if (base.isEmpty || key.isEmpty) {
      return (url: null, error: 'Set the server address and key first.');
    }
    if (_refused) return (url: null, error: kServerNeedsHttpsMessage);
    // Connect Claude asks first (ensureAiConsent) and says when the key
    // was saved for another address; these are the backstops, with no
    // words of their own: the page says it could not start.
    if (!_allowed || _keyElsewhere) return (url: null, error: null);
    if (!serverKeySendable(key)) {
      return (url: null, error: kServerKeyUnsendableMessage);
    }
    final Uri url;
    try {
      url = _uri('/api/claude_auth/start');
    } on FormatException {
      return (url: null, error: _badAddressMessage);
    }
    try {
      final req = http.Request('POST', url)
        ..headers['content-type'] = 'application/json'
        ..headers['X-API-Key'] = key
        ..body = '{}';
      // Body read inside the timeout, as in _post: a body that stalled
      // after the headers left Connect Claude spinning (review 171, C27).
      final resp = await client
          .send(req)
          .then(readReply)
          .timeout(deadline);
      final body = _jsonObjectOf(resp.body);
      final link = body?['url'];
      if (resp.statusCode == 200 && link is String) {
        return (url: link, error: null);
      }
      return (url: null, error: _connectFailure(resp.statusCode, body));
    } on ServerCertificateException catch (e) {
      return (url: null, error: e.message);
    } catch (_) {
      return (url: null, error: kConnectUnreachableMessage);
    }
  }

  /// Hand the pasted authorization code to the waiting server flow.
  /// Null = connected; otherwise a user-facing error.
  Future<String?> completeClaudeAuth(String code) async {
    final key = (settings.serverApiKey ?? '').trim();
    if (_refused) return kServerNeedsHttpsMessage;
    if (!serverKeySendable(key)) return kServerKeyUnsendableMessage;
    final Uri url;
    try {
      url = _uri('/api/claude_auth/complete');
    } on FormatException {
      return _badAddressMessage;
    }
    try {
      final req = http.Request('POST', url)
        ..headers['content-type'] = 'application/json'
        ..headers['X-API-Key'] = key
        ..body = jsonEncode({'code': code.trim()});
      final resp = await client
          .send(req)
          .then(readReply)
          .timeout(deadline);
      if (resp.statusCode == 200) return null;
      return _connectFailure(resp.statusCode, _jsonObjectOf(resp.body));
    } on ServerCertificateException catch (e) {
      return e.message;
    } catch (_) {
      return kConnectUnreachableMessage;
    }
  }

  /// [body] as a JSON object, or null (an HTML error page, an empty body).
  static Map<String, dynamic>? _jsonObjectOf(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  /// Connect Claude's line for a reply that is not a success
  /// (settings-4): one of the kConnect* lines, which the page words in the
  /// app's language, or the server's own reason when it is none of them.
  /// The server sends no code per sign-in failure (claude_auth.py), so its
  /// reasons are told apart by their words; connect_claude_errors_test
  /// holds them to claude_auth.py. A 404 is the address: no claude_auth
  /// route answers 404 (they exist since 2026-07-26), so the address leads
  /// elsewhere ('…/api' saved by an older app) — the photo path's address
  /// line, which the page words as errBadServerAddress. Any other reply
  /// with nothing to go on is 'Server answered HTTP N.': the server
  /// answered, so not "could not reach".
  static String _connectFailure(int status, Map<String, dynamic>? body) {
    if (body != null && (status == 401 || status == 403)) {
      return kConnectKeyRejectedMessage; // the server's own JSON refusal
    }
    if (status == 404) return _notFoundAddressMessage;
    final error = body?['error'];
    if (error == 'claude_cli_missing') return kConnectCliMissingMessage;
    if (error == 'no_code') return kConnectCodeRejectedMessage;
    final reason = body?['reason'];
    if (reason is String && reason.trim().isNotEmpty) {
      final r = reason.toLowerCase();
      if (r.contains('expired') ||
          r.contains('no sign-in in progress') ||
          r.contains('replaced this one')) {
        return kConnectExpiredMessage;
      }
      if (r.contains('not accepted') || r.contains('valid code')) {
        return kConnectCodeRejectedMessage;
      }
      return reason.trim();
    }
    return 'Server answered HTTP $status.';
  }

  /// The server's probe is its FREE /api/auth_check — never the inherited
  /// one. The base probeKey sends a 'ping' prompt, which for this provider
  /// means POST /api/text_intent: a full CLI run under the owner's
  /// subscription (up to the 5-minute deadline) whose prose reply then
  /// fails the JSON contract, so a perfectly good setup was reported as
  /// "The key was not accepted" — and the readiness verdicts this class
  /// exists to produce were lost (regression caught 2026-07-31).
  ///
  /// [KeyProbeResult.rejected] is a check that refused ([_authCheck]): the
  /// server's own JSON 401/403, a check that could not be made with the
  /// key at all, or an address that leads to no auth_check (a 404 says so
  /// in the address line, which Test AI provider shows as the address,
  /// not the key: ui/diagnostics.dart). Everything else never reached a
  /// verdict on the key, and is rate-limited, the closest class that
  /// rejects nothing ("try again"), with the verbatim message: a portal or
  /// proxy page, a server-side configuration fact ("not ready", "update
  /// the server": the key was accepted), and the rule the base probeKey
  /// has followed since 2026-07-31 — a 5xx, a 429, a timeout, a dropped
  /// connection or a failed handshake. The probe called those "The key was
  /// not accepted" with "Re-copy the key": Caddy answers an empty 502
  /// while Flask is down or restarting (docs/SERVER_TLS.md), which is when
  /// the page gets opened, and the server answers a wrong key with its own
  /// JSON 401.
  @override
  Future<KeyProbe> probeKey(String apiKey) async {
    final check = await _authCheck(apiKey);
    final error = check.error;
    if (error == null) return const KeyProbe(KeyProbeResult.ok);
    return KeyProbe(
        check.refused ? KeyProbeResult.rejected : KeyProbeResult.rateLimited,
        message: error);
  }

  /// What validateKey says when something between the phone and the
  /// server answered in its place (a 3xx, or a 200 that is not JSON).
  static const String _interceptedMessage =
      'A captive portal or proxy page answered instead of your server — '
      'sign in to the Wi-Fi (or switch network) and test again.';

  /// Whether the SERVER already holds a Claude-plan sign-in — the fact a
  /// freshly provisioned phone needs, so it stops implying "Connect Claude"
  /// is required (2026-09-28). 'token' | 'none' from the server;
  /// 'unreachable' / 'rejected' when it could not be asked (the page shows
  /// "could not check"); null for a 200 without the field — an older
  /// server — where the page hides the row rather than guess, for an
  /// address nothing is sent to ([_refused]), where the page says
  /// "needs https" instead, and while the server is not allowed
  /// ([_allowed]), where nothing is sent at all.
  Future<String?> serverLoginState() async {
    final base = settings.serverBaseUrl;
    final key = (settings.serverApiKey ?? '').trim();
    if (base.isEmpty || key.isEmpty || _refused || !_allowed || _keyElsewhere) {
      return null;
    }
    // Could not be asked with this key: "could not check", nothing sent.
    if (!serverKeySendable(key)) return 'rejected';
    try {
      final req = http.Request('POST', _uri('/api/auth_check'))
        ..headers['content-type'] = 'application/json'
        ..headers['X-API-Key'] = key
        ..headers['X-Client-Platform'] = 'app'
        ..body = '{}';
      // A short cap, NOT the 5-minute analysis deadline: this row is read
      // while the page is open, and against an unreachable host it sat on
      // "checking…" for the whole deadline (seen on the simulator).
      final resp = await client
          .send(req)
          .then(readReply)
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        return isJsonObjectBody(resp.body) ? 'rejected' : 'unreachable';
      }
      if (resp.statusCode != 200) return 'unreachable';
      final decoded = jsonDecode(resp.body);
      final v = decoded is Map ? decoded['claude_login'] : null;
      return (v == 'token' || v == 'none') ? v as String : null;
    } catch (_) {
      return 'unreachable';
    }
  }

  /// What the server says it supports: the `features` map of the FREE
  /// /api/auth_check (restaurant assist, R1). Null when the server could not
  /// be asked — no address or key, the server not allowed ([_allowed]:
  /// nothing is sent), unreachable, a rejected key, or a reply that is not
  /// a JSON object (a captive portal, a proxy page). A JSON 200 WITHOUT the
  /// map is an older server: [ServerFeatures.oldServer], every capability
  /// off, so nothing new is ever attempted against it.
  Future<ServerFeatures?> serverFeatures() async {
    final base = settings.serverBaseUrl;
    final key = (settings.serverApiKey ?? '').trim();
    if (base.isEmpty ||
        key.isEmpty ||
        !_allowed ||
        _keyElsewhere ||
        !serverKeySendable(key)) {
      return null;
    }
    try {
      final req = http.Request('POST', _uri('/api/auth_check'))
        ..headers['content-type'] = 'application/json'
        ..headers['X-API-Key'] = key
        ..headers['X-Client-Platform'] = 'app'
        ..body = '{}';
      // The same short cap as serverLoginState: a settings row reads this,
      // and the 5-minute analysis deadline would leave it spinning.
      final resp = await client
          .send(req)
          .then(readReply)
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final Object? decoded;
      try {
        decoded = jsonDecode(resp.body);
      } on FormatException {
        return null;
      }
      if (decoded is! Map) return null;
      return ServerFeatures.fromAuthCheck(decoded);
    } catch (_) {
      return null;
    }
  }

  /// /api/auth_check proves "address reachable + key accepted" with no side
  /// effects and no CLI run. Deliberately NOT /ping: that is the Termux
  /// watcher's liveness channel, and stamping it from here would forge
  /// watcher liveness and mute the stale-watcher outage alert.
  @override
  Future<String?> validateKey(String apiKey) async =>
      (await _authCheck(apiKey)).error;

  /// [validateKey]'s check, with whether it refused ([probeKey] reads
  /// that, never the English text). Refused: the key, by the server's own
  /// JSON 401/403; the check, before any request, when it cannot be made
  /// with the key — no address or key, an address nothing is sent to or no
  /// request can be built on, a key saved for another one or one no request
  /// can carry; or the address,
  /// by a 404 (no auth_check there: the address line) or another 4xx, the
  /// same answer at every try. Any other failure reached no verdict: a 3xx
  /// or a page that is not the server's, a 5xx or a 429, a timeout, a
  /// dropped connection, a failed handshake; and a 200 whose backend is
  /// not ready accepted the key.
  Future<({String? error, bool refused})> _authCheck(String apiKey) async {
    ({String? error, bool refused}) refused(String error) =>
        (error: error, refused: true);
    ({String? error, bool refused}) notTheKey(String? error) =>
        (error: error, refused: false);
    final base = settings.serverBaseUrl;
    if (base.isEmpty) return refused('Add your server address first.');
    if (_refused) return refused(kServerNeedsHttpsMessage);
    final key = apiKey.trim();
    if (key.isEmpty) return refused('Enter your server upload key.');
    if (_keyElsewhere) return refused(kServerKeyOtherHostMessage);
    if (!serverKeySendable(key)) return refused(kServerKeyUnsendableMessage);
    final Uri url;
    try {
      url = _uri('/api/auth_check');
    } on FormatException {
      return refused(_badAddressMessage); // used to throw out of validateKey
    }
    final req = http.Request('POST', url)
      ..headers['content-type'] = 'application/json'
      ..headers['X-API-Key'] = key
      ..headers['X-Client-Platform'] = 'app'
      ..body = '{}';
    try {
      // Body read inside the timeout, as in _post — a stalled body would
      // otherwise hang the Test-connection button forever.
      final resp = await client
          .send(req)
          .then(readReply)
          .timeout(deadline);
      final status = resp.statusCode;
      if (status >= 300 && status < 400) {
        return notTheKey(_interceptedMessage);
      }
      if (status == 200) {
        // auth_check answers JSON. A non-JSON 200 is a captive portal or
        // proxy page answering INSTEAD of the server (plain HTTP on port
        // 80 is exactly what hotel Wi-Fi intercepts) — "null" here said
        // the server was fine while every photo failed on the same page
        // (loop find 2026-10-10). `is`-checks below, not casts: a
        // JSON-but-not-object body must not fall into the generic catch
        // and lie "could not reach" about a server that answered.
        final Object? decoded;
        try {
          decoded = jsonDecode(resp.body);
        } on FormatException {
          return notTheKey(_interceptedMessage);
        }
        // The server reports per-backend readiness — surface a chosen
        // backend whose plan key is missing NOW, at test time, instead of
        // as a 503 on tonight's dinner photo.
        // Claude's is 'enabled', which older servers send too, so only a
        // known gap counts there.
        final backend = settings.serverBackend;
        if (decoded is Map) {
          final backends = decoded['backends'];
          if (backends is Map) {
            final readiness = backends[backend]?.toString();
            if (readiness != null &&
                (backend == 'claude'
                    ? serverSetupGap(readiness) != null
                    : readiness != 'ready')) {
              return notTheKey('$kServerKeyCheckedLead its $backend '
                  'backend is not ready: $readiness.');
            }
          } else if (backend != 'claude') {
            // A real auth_check reply WITHOUT a backends map is the
            // pre-upgrade server — which ignores the backend field and
            // silently analyzes on the CLAUDE plan. The user chose a
            // different payer; say so here, not never.
            return notTheKey('$kServerKeyCheckedLead it predates backend '
                'selection — update the server, or analyses will use '
                'the Claude plan instead of $backend.');
          }
        }
        return notTheKey(null);
      }
      if (status == 401 || status == 403) {
        // The server's own 401 is JSON; an HTML/text one is a web filter
        // or portal on the plain-HTTP path, not a verdict on the key.
        return isJsonObjectBody(resp.body)
            ? refused('Your server rejected that key.')
            : notTheKey(_interceptedMessage);
      }
      // A proxy's 5xx (Flask down behind Caddy) or a 429 never reached a
      // verdict on the key.
      if (_isTransientStatus(status)) {
        return notTheKey('Server answered HTTP $status.');
      }
      // No auth_check at this address: the photo path's own line.
      if (status == 404) return refused(_notFoundAddressMessage);
      return refused('Server answered HTTP $status.');
    } on TimeoutException {
      return notTheKey('Server did not respond (timeout).');
    } on ServerHandshakeException catch (e) {
      // Reached, but its certificate failed, or no https answered there.
      return notTheKey(e.message);
    } catch (e) {
      return notTheKey('Could not reach $base.');
    }
  }
}

/// The capabilities a server reports in /api/auth_check's `features` map
/// (restaurant assist, R1). Read strictly: a capability is on only for a
/// literal JSON `true` — "true", 1, null or a missing key are all off.
class ServerFeatures {
  const ServerFeatures({
    required this.reported,
    this.estimateConfidence = false,
    this.restaurantLookup = false,
    this.lookupJobs = false,
  });

  /// A server that predates the `features` map (the VM until its next
  /// deploy). Its photo replies carry no estimate_confidence, so nothing
  /// that waits on one can trigger.
  static const ServerFeatures oldServer = ServerFeatures(reported: false);

  /// False for an [oldServer]: the reply had no `features` map at all.
  final bool reported;

  /// Photo replies carry the meal-context fields (estimate_confidence,
  /// restaurant_context, portion_state, order_merchant, item brand/qty/unit).
  final bool estimateConfidence;

  /// The server's restaurant-lookup knob is on.
  final bool restaurantLookup;

  /// The server runs lookups as async jobs (/api/restaurant_lookup/status).
  final bool lookupJobs;

  /// Parses an auth_check reply body. A body that is not a map, or whose
  /// `features` is missing or not a map, is an [oldServer].
  factory ServerFeatures.fromAuthCheck(Object? body) {
    final f = body is Map ? body['features'] : null;
    if (f is! Map) return oldServer;
    return ServerFeatures(
      reported: true,
      estimateConfidence: f['estimate_confidence'] == true,
      restaurantLookup: f['restaurant_lookup'] == true,
      lookupJobs: f['lookup_jobs'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ServerFeatures &&
      other.reported == reported &&
      other.estimateConfidence == estimateConfidence &&
      other.restaurantLookup == restaurantLookup &&
      other.lookupJobs == lookupJobs;

  @override
  int get hashCode =>
      Object.hash(reported, estimateConfidence, restaurantLookup, lookupJobs);

  @override
  String toString() => 'ServerFeatures(reported: $reported, '
      'estimateConfidence: $estimateConfidence, '
      'restaurantLookup: $restaurantLookup, lookupJobs: $lookupJobs)';
}
