/// Why an analysis failed, as a KIND the UI can localize.
///
/// The analyzers build user-facing English prose (parity-pinned by tests,
/// and the only thing the headless paths ever had). Rather than thread a
/// code through fifteen construction sites in two analyzer files, this
/// classifies that prose — all of it ours, all of it stable — so the
/// dialog and the meal card can say it in the app language and fall back
/// to the raw line for anything unrecognised (2026-09-28).
library;

enum AnalysisErrorKind {
  none,
  noApiKey,
  noServerKey,
  rejectedKey,

  /// The saved API key has a character no request can carry (a zero-width
  /// space, an accented letter), so the app sent nothing with it
  /// (services/analyzer/api_key_chars.dart). Every photo is refused the
  /// same way until the key is changed, as for [rejectedKey], but no
  /// provider has rejected anything. The own server's upload key is
  /// [noServerKey] with a line of its own (core/server_transport.dart).
  unsendableKey,
  regionBlocked,
  contentBlocked,

  /// The AI's answer reached the token cap before it was whole. The
  /// request was billed, so nothing sends it again by itself.
  answerCutOff,
  rateLimited,
  quotaPaused,
  billing,

  /// The key works, but the provider does not let its account or project use
  /// the API or the model: Google for a project it wants verified or billed,
  /// Volcengine for a model that is not activated. Every photo is refused the
  /// same way until that is done in the provider's console, and another key
  /// changes nothing.
  accountBlocked,
  network,
  badModel,
  badResponse,
  badPhoto,
  serverBusy,
  serverError,

  /// The own server's Claude sign-in is no longer accepted: every request
  /// fails until Claude is connected again.
  serverSignIn,

  /// The own server's Claude sign-in was turned away for its account's plan
  /// (ended, a payment past due): connecting Claude again changes nothing.
  serverPlanEnded,

  /// The own server's Claude plan has reached its limit, and the server says
  /// when it answers again ([serverPlanLimitUntil]).
  serverPlanLimit,

  /// The same for the weekly limit of the one Claude model that the server
  /// was asked to use: another model on that plan may answer at once.
  serverModelLimit,
  serverRejected,

  /// The own server refused the user's dietary profile as longer than it
  /// accepts (413 profile_too_large, r171 C22): the same profile is
  /// refused for every photo until it is shortened in Settings.
  profileTooLong,

  /// The own server's plan refused the selected model for good: it needs
  /// usage credits the plan does not include (503 claude_unavailable,
  /// "retry": false, the CLI's own words naming credits — r4contract-1).
  /// Every photo is refused the same way until another model, plan or
  /// provider is chosen in AI Provider.
  modelRefused,

  /// The own server cannot run an analysis at all on the plan picked: its
  /// AI is switched off, or a command or the plan's key is missing on it
  /// (core/server_transport.dart serverSetupGap). Every photo is refused
  /// the same way until that is fixed on the server.
  serverNotReady,

  /// Not an analyzer error: the model answered that the photo shows the
  /// leftovers of an earlier meal, but nothing could be applied (it was
  /// unsure, or named a meal not in the list) and the reply carries no meal
  /// of its own. Set by the photo pipeline only — never by
  /// [classifyAnalysisError].
  leftoverUnsure,
  unknown,
}

AnalysisErrorKind classifyAnalysisError(String? error) {
  if (error == null || error.trim().isEmpty) return AnalysisErrorKind.none;
  final e = error.toLowerCase();
  // First: ServerAnalyzer's 413 line names "your server", and it is the
  // profile that was refused, never the address, the key or the photo.
  if (e.contains('dietary profile is too long')) {
    return AnalysisErrorKind.profileTooLong;
  }
  // ServerAnalyzer's line for the plan's terminal refusal of the model
  // (503, "retry": false, credits). Before 'credits exhausted': the fix is
  // another model, not a top-up.
  if (e.contains('cannot use the selected model')) {
    return AnalysisErrorKind.modelRefused;
  }
  // Its line for a plan that has reached its limit, with the time. Before
  // the pauses and limits below, which the CLI's own words can name.
  if (e.contains('claude plan has reached its limit until ')) {
    return AnalysisErrorKind.serverPlanLimit;
  }
  if (e.contains('claude model has reached its limit until ')) {
    return AnalysisErrorKind.serverModelLimit;
  }
  // claude_analyzer.py _claude_sign_in_refused's reason, passed on as it is.
  if (e.contains("the server's claude sign-in was refused")) {
    return e.contains('its plan has ended or a payment')
        ? AnalysisErrorKind.serverPlanEnded
        : AnalysisErrorKind.serverSignIn;
  }
  // ServerAnalyzer's line for a server that cannot run its AI at all.
  if (e.contains('cannot run its ai')) return AnalysisErrorKind.serverNotReady;
  if (e.contains('server upload key') || e.contains('server address')) {
    return AnalysisErrorKind.noServerKey;
  }
  if (e.startsWith('no ') && e.contains('api key')) {
    return AnalysisErrorKind.noApiKey;
  }
  // Before the rejected key: this line says the APP rejected the key.
  if (e.contains('has a character no request can carry')) {
    return AnalysisErrorKind.unsendableKey;
  }
  if (e.contains('rejected the api key')) return AnalysisErrorKind.rejectedKey;
  if (e.contains('does not let this')) return AnalysisErrorKind.accountBlocked;
  // Gemini's region refusal (a Hong Kong VPN exit) and its withheld answer
  // (finishReason SAFETY …): neither is the key, nor worth "请重试" (2026-10-12).
  if (e.contains('not available from your current network region')) {
    return AnalysisErrorKind.regionBlocked;
  }
  if (e.contains('declined to analyze')) return AnalysisErrorKind.contentBlocked;
  if (e.contains('answer was too long and was cut off')) {
    return AnalysisErrorKind.answerCutOff;
  }
  // The provider's out-of-money line (402 / insufficient_quota / Arrearage
  // …): a retry cannot refill a balance, so it gets its own words rather
  // than the raw English line or the chat's "请重试" (2026-10-12).
  if (e.contains('credits exhausted')) return AnalysisErrorKind.billing;
  // Order matters: the Gemini pause line also mentions the free tier, and
  // the provider pause line says "(quota)" — both are pauses, not limits.
  if (e.contains('quota exhausted') || e.contains('analysis paused')) {
    return AnalysisErrorKind.quotaPaused;
  }
  if (e.contains('rate limit') || e.contains('rate/spend limit')) {
    return AnalysisErrorKind.rateLimited;
  }
  // The own server's failed handshakes land here on purpose (core/
  // server_transport.dart: a certificate that fails verification, an answer
  // that is not https): kept like any request that did not get through, and
  // waiting on Today. outcome_text tells them apart by their line
  // (isServerCertificateMessage, isServerNotHttpsMessage) and says each in
  // words of its own.
  if (e.contains('network or service')) return AnalysisErrorKind.network;
  // 'model not found': the Doubao and OpenRouter 404 hints name neither
  // the "model name" nor a "model error" (2026-10-12).
  if (e.contains('model error') ||
      e.contains('model name') ||
      e.contains('model not found')) {
    return AnalysisErrorKind.badModel;
  }
  if (e.contains("couldn't understand") ||
      e.contains('unusable analysis') ||
      // JSON, but not the answer's: said in English, whatever the language.
      e.contains('unexpected response shape')) {
    return AnalysisErrorKind.badResponse;
  }
  if (e.contains('decode failed') || e.contains('could not process this photo')) {
    return AnalysisErrorKind.badPhoto;
  }
  if (e.contains('busy')) return AnalysisErrorKind.serverBusy;
  if (e.contains('rejected this request')) {
    return AnalysisErrorKind.serverRejected;
  }
  if (e.contains('cannot analyze right now')) return AnalysisErrorKind.serverError;
  return AnalysisErrorKind.unknown;
}

/// When the own server's Claude plan answers again, out of ServerAnalyzer's
/// [AnalysisErrorKind.serverPlanLimit] or
/// [AnalysisErrorKind.serverModelLimit] line; null for any other line.
DateTime? serverPlanLimitUntil(String? error) {
  final at = RegExp(r'has reached its limit until (\S+Z),').firstMatch(
      error ?? '');
  return at == null ? null : DateTime.tryParse(at.group(1)!)?.toLocal();
}

/// Whether [error] says that the provider does not have the chosen model (a
/// wrong name, or one it switched off), which it says of every photo. Not
/// every [AnalysisErrorKind.badModel] line does: Gemini's "model error" is
/// each request Google calls invalid, one about a single photo among them.
bool isModelMissing(String? error) =>
    classifyAnalysisError(error) == AnalysisErrorKind.badModel &&
    // OpenAI's and Anthropic's lines quote the model's name in between.
    RegExp(r'model (".*" )?not found').hasMatch(error!);
