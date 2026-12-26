/// NL executor — the hardened text-message pipeline (spec §4).
///
/// Direct port of handle_text_message / _normalize_nl_actions and the five
/// intent handlers (telegram_bot.py:3953-4376). The Python originals were
/// hardened after a 2026-07-16 production crash-loop on a compound
/// correction+delete message; every guard below is pinned by the tests named
/// in spec §4.10 and mirrored under test/nl/.
library;

import 'dart:convert' show jsonEncode;
import 'dart:math' as math;

import '../../core/cjk_spacing.dart';
import '../../core/coerce.dart';
import '../../core/contracts.dart';
import '../../core/entry_day.dart';
import '../../core/mainland_edition.dart';
import '../../core/meal_correction.dart'
    show
        MealCorrectionInput,
        MealReplyUnusable,
        cleanMealNote,
        composeMealCorrectionRequest,
        keepUserNotes,
        parseMealCorrectionReply;
import '../../core/meal_when.dart';
import '../../core/outcome_kind.dart';
import '../../core/prompts.dart';
import '../../core/restaurant_assist_logic.dart'
    show dropAssistClaims, supersedeAssist;
import '../../core/server_transport.dart'
    show
        isServerKeyOtherHostMessage,
        isServerKeyUnsendableMessage,
        isServerNeedsHttpsMessage;
import '../../core/shared_generated.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/coach_strings.dart' show localizationsFor;
import '../../ui/format.dart'
    show byMealClock, displayClock, kStoredMealPlaceholder;
import '../../ui/outcome_text.dart'
    show
        accountBlockedText,
        billingText,
        badModelText,
        dayTimeLabel,
        isBadServerAddress,
        regionProvider,
        serverLimitText,
        serverNotReadyText,
        serverReason,
        withNetworkAdvice;
import '../../ui/units.dart' show distanceText, kgToLb;
import '../settings/app_settings.dart';

export '../../core/coerce.dart' show mealCalorieMismatch;

part 'nl_logic.dart';

/// Spec §1.2 / §8: TEXT_EDIT_WINDOW_DAYS (telegram_bot.py:161), from shared/.
const int textEditWindowDays = SharedConstants.textEditWindowDaysDefault;

/// Spec §4.1: NL_MAX_ACTIONS (telegram_bot.py:4181), from shared/.
const int nlMaxActions = SharedConstants.nlMaxActions;

/// Spec §4.8 clamps (telegram_bot.py:2971-2973), from shared/.
const num activityKcalMax = SharedConstants.activityKcalMax;
const num activityStepsMax = SharedConstants.activityStepsMax;
const num activityKmMax = SharedConstants.activityKmMax;

/// Spec §4.7 / §7.1 weight bounds (nutrition.py:429-430), from shared/.
const num minWeightKg = SharedConstants.weightMinKg;
const num maxWeightKg = SharedConstants.weightMaxKg;

NlExecutor createExecutor(
        MealsDao dao, AnalyzerService analyzer, AppSettings settings) =>
    DefaultNlExecutor(dao, analyzer, settings);

class DefaultNlExecutor implements NlExecutor, MealNoteCorrector {
  DefaultNlExecutor(this.dao, this.analyzer, this.settings,
      {this.l10n, DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  final MealsDao dao;
  final AnalyzerService analyzer;
  final AppSettings settings;

  /// The phone's clock; a test seam.
  final DateTime Function() _now;

  /// Test seam only. Every reply template below used to be an English
  /// literal, so the whole chat spoke English inside the Chinese UI (testing
  /// loop 2026-10-07). Production resolves the language LAZILY from the live
  /// settings on every reply — the executor is built once at startup and
  /// must follow a later language switch — the same localizationsFor the
  /// headless daily summary uses. Model-authored text (chat replies, the
  /// 💬 reason) is passed through untouched; only our own templates
  /// localize.
  final AppLocalizations? l10n;
  AppLocalizations get _l => l10n ?? localizationsFor(settings.appLanguage);

  /// Stored meal clocks keep the server-parity 12-hour shape; the user sees
  /// the locale clock (24-hour in Chinese). A stray intl locale-data gap
  /// must not turn a delete into "Something went wrong", so degrade to raw.
  String _clock(String raw) {
    try {
      return displayClock(raw, localeName: _l.localeName);
    } catch (_) {
      return raw;
    }
  }

  String _kcal(dynamic v) => _l.kcalAmount('$v');

  /// A meal name for the reply, or null when the analysis has none. Nothing
  /// guarantees meal_description: a direct-provider photo reply can leave a
  /// food row with the key missing or blank, and so did a partial chat
  /// correction until it kept the stored name (hunt r2nlchat-5). The
  /// placeholder Edit meal stores for a meal saved with no description
  /// ([kStoredMealPlaceholder], 'Meal') is no name either: every screen
  /// shows that meal as 未命名的一餐 / Unnamed meal (format.mealDescription),
  /// and the chat said 'Meal' (hunt 2026-12-12). Nor is a value that is not
  /// text (a model's new_meal or correction JSON is stored as it came):
  /// the cards and Edit meal read it as unnamed, and the chat printed it
  /// raw, '42' or '[牛肉面]' (review, same hunt).
  static String? _namedDesc(dynamic d) {
    if (d is! String) return null;
    final s = d.trim();
    return s.isEmpty || s == kStoredMealPlaceholder ? null : s;
  }

  /// The stored name, else the localized "unnamed meal" — never the English
  /// 'Unknown meal' inside an otherwise Chinese delete modal or snackbar.
  String _desc(Map a) => _namedDesc(a['meal_description']) ?? _l.nlUnnamedMeal;

  /// One pending confirmation slot (spec §4.5: one per chat; the app's modal
  /// dialog replaces the server's nonce/TTL machinery). id → display label.
  final Map<int, String> _pendingDeleteLabels = {};

  @override
  Future<List<NlReply>> handleText(String userText) async {
    // handle_text_message_safe parity (spec §4.9, telegram_bot.py:4359-4376):
    // no exception may escape into the caller's event loop.
    try {
      return await _handleTextInner(userText);
    } catch (_) {
      return [NlReply(_l.nlSomethingWrong)];
    }
  }

  /// Non-null when no analysis can succeed for lack of configuration. The
  /// analyzer seam folds its precise missing-key exception into null, which
  /// used to surface as "Error contacting AI. Please try again." — advice
  /// that can never work for a missing key (review 2026-07-31).
  String? _missingKeyMessage() {
    if ((settings.activeApiKey ?? '').trim().isNotEmpty) return null;
    if (settings.provider == AiProvider.server) {
      return _l.nlMissingServer;
    }
    return joinCjkSpaces(_l.nlMissingKey(settings.providerDisplayName));
  }

  Future<List<NlReply>> _handleTextInner(String userText) async {
    // Spec §4 step 2 (telegram_bot.py:4253-4261): during a daily-quota pause,
    // refuse with the pause summary and make NO model call.
    if (settings.isQuotaPaused) {
      return [NlReply(quotaPauseMessage(settings.quotaPauseUntil!, _l))];
    }
    final missingKey = _missingKeyMessage();
    if (missingKey != null) return [NlReply(missingKey)];

    // Snapshot: last TEXT_EDIT_WINDOW_DAYS of food meals (spec §1.2) in
    // MEAL-CLOCK order, matching every screen the owner reads; the DAO's
    // timestamp order is server parity, but backdated photos and catch-up
    // scans ingest out of eating order, so "第一顿" must mean the meal shown
    // first (spec §9). Every index in every action resolves against THIS
    // list — the prompt and executeParsed share it (spec §4.2).
    final meals = byMealClock(await dao.recentMeals(days: textEditWindowDays));
    // The clock is read once, when the request is sent: the prompt tells
    // the model 'today is' this day, and a weigh-in, a workout or a new
    // meal from the reply is logged on it (a new meal at this clock), not
    // on the day the reply lands (a request sent at 23:59 whose reply came
    // after midnight went to the next day; hunt r2nlchat-3).
    final sentAt = _now();
    final prompt = buildPrompt(meals, userText, sentAt);

    final TextIntentOutcome reply;
    try {
      reply = await askTextIntent(analyzer, prompt);
    } catch (_) {
      return [NlReply(_l.nlErrorContactingAi)];
    }
    final result = reply.json;
    if (result == null) {
      // The analyzer seam folds parse + transport failures into null
      // (contract: textIntent never throws); spec §4 step 4 wording,
      // except for the causes a retry cannot fix.
      return [
        NlReply(reply.notJson ? _l.mealNoteUnusable : _textFailure(reply.error))
      ];
    }
    return executeParsed(result, userText, meals, now: sentAt);
  }

  /// The failed-text-request line. Spec §4 step 4's "Error contacting AI.
  /// Please try again." stays for network, busy, rate-limit, parse and
  /// unknown failures — a retry can fix those. A rejected key or model, an
  /// empty provider balance, or an account the provider does not let use the
  /// service, cannot be retried away: say so in the photo path's words, or a
  /// friend with a wrong key is told to retry forever (loop find 2026-10-08).
  /// Of the server's refusals only the plan's credits one is named (the
  /// selected model needs credits this plan lacks — the CLI's own words);
  /// busy, "later" and a reply that came back unusable can retry. A saved
  /// server address that is not https:// (nothing is sent to it) or not a
  /// web address, an upload key saved for another address, or a key with a
  /// character no request can carry, is named too, as the photo path names
  /// it. So is an answer that was cut off or declined: the same words sent
  /// again are billed again and most likely end the same way. And Gemini's
  /// daily limit, for the request that meets it and so starts the pause: the
  /// ones after it are not sent and get [quotaPauseMessage], or this same
  /// sentence for a described meal.
  String _textFailure(String? error) {
    final reason = error == null ? null : serverReason(error);
    return switch (classifyAnalysisError(error)) {
      AnalysisErrorKind.noServerKey when isServerNeedsHttpsMessage(error) =>
        '❌ ${_l.errServerNeedsHttps}',
      AnalysisErrorKind.noServerKey when isServerKeyOtherHostMessage(error) =>
        '❌ ${_l.errServerKeyOtherHost}',
      AnalysisErrorKind.noServerKey when isBadServerAddress(error!) =>
        '❌ ${_l.errBadServerAddress}',
      AnalysisErrorKind.noServerKey when isServerKeyUnsendableMessage(error) =>
        '❌ ${_l.errServerKeyUnsendable}',
      AnalysisErrorKind.rejectedKey => '❌ ${_l.errRejectedKey}',
      AnalysisErrorKind.unsendableKey => '❌ ${_l.errKeyUnsendable}',
      AnalysisErrorKind.badModel => '❌ ${badModelText(_l, error)}',
      AnalysisErrorKind.answerCutOff => '❌ ${_l.errAnswerCutOff}',
      AnalysisErrorKind.contentBlocked => '❌ ${_l.errDeclinedText}',
      AnalysisErrorKind.billing =>
        '❌ ${billingText(_l, error, photo: false)}',
      AnalysisErrorKind.quotaPaused when settings.isQuotaPaused =>
        _quotaPausedLine(),
      AnalysisErrorKind.accountBlocked =>
        '❌ ${accountBlockedText(_l, error)}',
      AnalysisErrorKind.regionBlocked =>
        '❌ ${joinCjkSpaces(mainlandEdition
            ? _l.errRegionBlockedMainland(regionProvider(_l, error))
            : _l.errRegionBlocked(regionProvider(_l, error)))}',
      AnalysisErrorKind.modelRefused when reason != null =>
        _l.nlServerModelRefused(reason),
      AnalysisErrorKind.serverNotReady =>
        '❌ ${serverNotReadyText(_l, error!)}',
      AnalysisErrorKind.serverError
          when reason != null && reason.toLowerCase().contains('credit') =>
        _l.nlServerModelRefused(reason),
      AnalysisErrorKind.serverSignIn => '❌ ${_l.errServerSignInText}',
      AnalysisErrorKind.serverPlanEnded => '❌ ${_l.errServerPlanEnded}',
      AnalysisErrorKind.serverPlanLimit ||
      AnalysisErrorKind.serverModelLimit
          when serverPlanLimitUntil(error) != null =>
        '❌ ${serverLimitText(_l, error)}',
      AnalysisErrorKind.network =>
        withNetworkAdvice(_l, _l.nlErrorContactingAi),
      _ => _l.nlErrorContactingAi,
    };
  }

  /// Gemini's daily limit in one sentence, with when it ends. Call only
  /// while it holds.
  String _quotaPausedLine() =>
      '❌ ${_l.errQuotaPausedText(dayTimeLabel(_l, settings.quotaPauseUntil!.toLocal()))}';

  /// A note typed in Edit meal (core/meal_correction.dart): refused, with
  /// no model call, in Fix meals' own words during the quota pause and
  /// without a key or a server.
  @override
  String? noteRefusal() {
    if (settings.isQuotaPaused) {
      return quotaPauseMessage(settings.quotaPauseUntil!, _l);
    }
    return _missingKeyMessage();
  }

  /// Sends [note] about ONE meal, as the editor's form shows it, with the
  /// meal's earlier notes ([MealCorrectionInput]), through the same
  /// text-intent seam as Fix meals (every provider; the own server's
  /// /api/text_intent), and reads the answer as a patch. Reads and writes
  /// no meal: the editor fills its form with the answer and the user's
  /// Save writes it. Never throws (handleText's containment).
  @override
  Future<MealNoteOutcome> correctMeal(
      MealCorrectionInput meal, String note) async {
    try {
      return await _correctMealInner(meal, note);
    } catch (_) {
      return MealNoteOutcome(error: _l.nlSomethingWrong);
    }
  }

  Future<MealNoteOutcome> _correctMealInner(
      MealCorrectionInput meal, String note) async {
    final refusal = noteRefusal();
    if (refusal != null) return MealNoteOutcome(error: refusal);
    final cleaned = cleanMealNote(note);
    if (cleaned.isEmpty) return MealNoteOutcome(error: _l.nlTypeFirst);
    // The reply-language directive is appended by the direct provider, or
    // by the own server from `lang` — as for every text request.
    final prompt =
        mealCorrectionPrompt(composeMealCorrectionRequest(meal, cleaned));
    final TextIntentOutcome reply;
    try {
      reply = await askTextIntent(analyzer, prompt);
    } catch (_) {
      return MealNoteOutcome(error: _l.nlErrorContactingAi);
    }
    final json = reply.json;
    if (json == null) {
      // The AI did answer, but in prose (or a bare value): an answer that
      // cannot be used, like any other that is no patch — never "Error
      // contacting AI", which sent the user to retry a request that went
      // through (iPhone check, 2026-11-24). Only where the app itself read
      // the AI's text: the own server's 503 "... produced no usable
      // result" stays "Error contacting AI", as Fix meals and Describe say
      // it, because a server from before 2026-12-12 sends that one body
      // for a reply in prose and for a run that never answered (a lapsed
      // login, an overloaded API, a crashed CLI); its "Try saying it
      // another way" would not help those (review, 2026-11-24). A newer
      // server answers a run no model answered with retry "later" and its
      // own reason.
      if (reply.notJson) {
        return const MealNoteOutcome(reply: MealReplyUnusable());
      }
      return MealNoteOutcome(error: _textFailure(reply.error));
    }
    return MealNoteOutcome(reply: parseMealCorrectionReply(json, meal));
  }

  /// Describe-only path (app-only, spec §9): analyze [text] as a brand-new
  /// meal and hand the analysis back. NOTHING is saved here: the line of
  /// described meals logs it (ui/described_meals.dart).
  ///
  /// The prompt is built with an EMPTY meals list on purpose — the shared
  /// prompt's own rule ("If the user describes food but meals_list is empty,
  /// it MUST be a new_meal") then makes the intent deterministic, so no new
  /// prompt and no server divergence: only its limit of five actions is
  /// lifted ([_everyMealRule]). Multi-action replies are normalized the same
  /// way handleText does.
  @override
  Future<DescribeOutcome> describeMeal(String text,
      {bool Function()? stillWanted}) async {
    final userText = text.trim();
    if (userText.isEmpty) {
      return DescribeOutcome(error: _l.nlTypeFirst);
    }
    if (settings.isQuotaPaused) {
      // The short sentence, as for the request that starts the pause
      // ([_textFailure]): a row of the day's list shows it.
      return DescribeOutcome(error: _quotaPausedLine(), quotaPaused: true);
    }
    final missingKey = _missingKeyMessage();
    if (missingKey != null) {
      return DescribeOutcome(error: missingKey, help: DescribeHelp.settings);
    }
    final prompt =
        buildPrompt(const [], userText, DateTime.now()) + _everyMealRule;
    final TextIntentOutcome reply;
    try {
      reply = await askTextIntent(analyzer, prompt, stillWanted: stillWanted);
    } catch (_) {
      return DescribeOutcome(error: _l.nlErrorContactingAi, passing: true);
    }
    final result = reply.json;
    if (result == null) {
      return DescribeOutcome(
          error: reply.notJson
              ? _l.describedUnusable
              : _describeFailure(reply.error),
          passing: _mayPass(reply),
          quotaPaused: settings.isQuotaPaused &&
              classifyAnalysisError(reply.error) ==
                  AnalysisErrorKind.quotaPaused,
          help: reply.notJson ? DescribeHelp.again : _helpFor(reply.error));
    }
    // Reuse the hardened normalization: bare arrays, {actions:[...]},
    // single objects and junk all collapse to a list of actions (§4.1).
    // A compound description ("eggs for breakfast, then a salad for lunch")
    // legitimately yields SEVERAL new_meals, and each is a meal of its own.
    // Every one of them, not the chat's first five; and one that cannot be
    // read makes the answer unusable: nobody looks at it before it is
    // logged, so a meal left out would be missing without a word.
    final unusable = DescribeOutcome(error: _l.describedUnusable);
    final actions = normalizeActions(result, max: _maxDescribed + 1);
    if (actions.length > _maxDescribed || _leavesMealsOut(result, actions)) {
      return unusable;
    }
    final meals = <Map<String, dynamic>>[];
    for (final action in actions) {
      if (action['intent'] != 'new_meal') {
        if (_mayBeMeal(action)) return unusable; // under another name
        continue;
      }
      final dynamic analysis = action['analysis'];
      // Read as for a photo: a service may put its yes or no in quotes.
      final food = coerceIsFood(analysis);
      if (analysis is! Map || food == null) return unusable;
      if (!food) continue;
      final sanitized = <String, dynamic>{
        for (final e in analysis.entries) '${e.key}': e.value,
      };
      if (sanitized.containsKey('food_items')) {
        sanitized['food_items'] = safeFoodItems(sanitized);
      }
      meals.add(sanitized);
    }
    if (meals.isEmpty) {
      return DescribeOutcome(
          error: _l.nlNoFoodDetected, help: DescribeHelp.words);
    }
    return DescribeOutcome(analysis: meals.first, more: meals.sublist(1));
  }

  /// More meals than one description holds: an answer that ran away.
  static const _maxDescribed = 20;

  /// Added to the shared prompt for a description. Its own limit is for the
  /// chat, where each action changes the log: here it would leave out a meal.
  static const _everyMealRule =
      '- If the message names more than 5 separate meals, return a "new_meal" '
      'action for every one of them, up to $_maxDescribed. The limit of 5 '
      'actions does not apply to them.\n';

  /// What a description can also hold, and is no meal.
  static const _chatIntents = {
    'chat',
    'delete',
    'log_weight',
    'log_activity',
  };

  /// Whether [action] holds a meal, for all one can tell: it is no request of
  /// the chat, and does not say that it is no food.
  static bool _mayBeMeal(Map action) =>
      !_chatIntents.contains(action['intent']) &&
      action['analysis'] is Map &&
      coerceIsFood(action['analysis']) != false;

  /// Whether [actions], read from the reply [result], are short of a meal
  /// that is in it: one in the list that is no object, or one beside a single
  /// action, which alone is read. Its own meal, written alike, is not one.
  static bool _leavesMealsOut(Map<String, dynamic> result, List<Map> actions) {
    final listed = result['actions'];
    if (listed is! List) return false;
    if (!identical(actions.firstOrNull, result)) {
      return listed.any((a) => a is! Map);
    }
    final own = result['analysis'];
    final meals = [
      for (final a in listed)
        if (a is Map && _mayBeMeal(a)) a['analysis'] as Map,
    ];
    return meals.length > 1 ||
        meals.any((meal) => own is! Map || !_sameAnalysis(meal, own));
  }

  /// [_textFailure] for a description. Its row stays on Today with the
  /// words, so it says why they did not get through, and that they are kept.
  String _describeFailure(String? error) =>
      switch (classifyAnalysisError(error)) {
        AnalysisErrorKind.network when settings.provider == AiProvider.server =>
          _l.describedServerUnreachable,
        AnalysisErrorKind.network =>
          withNetworkAdvice(_l, _l.describedUnreachable),
        AnalysisErrorKind.rateLimited ||
        AnalysisErrorKind.serverBusy =>
          _l.describedBusy,
        _ => _textFailure(error),
      };

  static DescribeHelp _helpFor(String? error) =>
      switch (classifyAnalysisError(error)) {
        AnalysisErrorKind.noApiKey ||
        AnalysisErrorKind.noServerKey ||
        AnalysisErrorKind.rejectedKey ||
        AnalysisErrorKind.unsendableKey ||
        AnalysisErrorKind.billing ||
        AnalysisErrorKind.accountBlocked ||
        AnalysisErrorKind.badModel ||
        AnalysisErrorKind.regionBlocked ||
        AnalysisErrorKind.modelRefused ||
        AnalysisErrorKind.serverNotReady =>
          DescribeHelp.settings,
        // The model needs credits the plan lacks, as in [_textFailure].
        AnalysisErrorKind.serverError
            when serverReason(error!)?.toLowerCase().contains('credit') ??
                false =>
          DescribeHelp.settings,
        AnalysisErrorKind.contentBlocked ||
        AnalysisErrorKind.answerCutOff =>
          DescribeHelp.words,
        _ => DescribeHelp.again,
      };

  /// Whether the same words sent again may be answered: the request did not
  /// get through, or the AI was busy. Not what it did answer, whatever that
  /// was, nor the own server's "later" and "retry": false.
  static bool _mayPass(TextIntentOutcome reply) =>
      !reply.notJson &&
      const {
        AnalysisErrorKind.none,
        AnalysisErrorKind.network,
        AnalysisErrorKind.rateLimited,
        AnalysisErrorKind.serverBusy,
      }.contains(classifyAnalysisError(reply.error));

  /// The full TEXT_HANDLER_PROMPT with the five placeholders (spec §1.2).
  /// Note the dietary profile is deliberately NOT appended here — spec §1.3
  /// pins it to the photo prompt only.
  String buildPrompt(List<Meal> meals, String userText, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    return textHandlerPrompt(
      mealsList: buildMealsList(meals),
      userMessage: userText,
      today: isoDate(today),
      weekday: _weekdayNames[today.weekday - 1],
      yesterday: isoDate(yesterday),
    );
  }

  /// Post-parse pipeline: normalize → dispatch → per-action containment
  /// (spec §4.1/§4.2/§4.9). Public and dynamically typed because production
  /// models have returned bare JSON arrays despite the prompt (spec §4.1);
  /// [snapshot] must be the same list the prompt showed so indices resolve
  /// to DB ids that earlier actions can never shift (spec §4.2), and [now]
  /// the moment the prompt was built (its 'today'): the entries the reply
  /// adds are logged then. Without it, the clock now.
  Future<List<NlReply>> executeParsed(
      dynamic result, String userText, List<Meal> snapshot,
      {DateTime? now}) async {
    final sentAt = now ?? _now();
    final actions = normalizeActions(result);
    if (actions.isEmpty) {
      return [NlReply(_l.nlNoActions)];
    }

    final replies = <NlReply>[];
    // What this reply's own corrections wrote, by meal id: a second
    // correction of the same meal builds on the first (see _correction).
    final ownWrites = <int, Map<String, dynamic>>{};
    final days = _entryDays(userText, actions, sentAt);
    var failures = 0;
    for (final (i, action) in actions.indexed) {
      try {
        replies.add(await _dispatch(
            action, userText, snapshot, days[i], ownWrites));
      } catch (_) {
        // One malformed action must not abort its siblings (spec §4.9).
        failures++;
      }
    }
    if (failures == actions.length) {
      // The wording must never claim partial success (spec §4.9).
      replies.add(NlReply(failures == 1
          ? _l.nlRequestFailed
          : _l.nlAllActionsFailed(failures)));
    } else if (failures > 0) {
      replies.add(NlReply(_l.nlSomeActionsFailed(failures, actions.length)));
    }
    return replies;
  }

  /// When what each of [actions] adds is logged: on the day that [text] names
  /// for sure ("yesterday I had roast duck rice for dinner", 昨天体重72公斤), a
  /// meal at the clock it says, else at the moment it was sent ([sentAt]).
  ///
  /// Of a request for several things that are not all meals, every one is of
  /// the day it was sent: the day may be that of one of them alone ("I had
  /// ramen yesterday. I weigh 72.3 kg").
  static List<DateTime> _entryDays(
      String text, List<Map> actions, DateTime sentAt) {
    DateTime on(String? day, [int? minute]) {
      if (day == null) return sentAt;
      final d = DateTime.parse(day);
      return minute == null
          ? DateTime(d.year, d.month, d.day, sentAt.hour, sentAt.minute)
          : DateTime(d.year, d.month, d.day, 0, minute);
    }

    if (actions.every((a) => a['intent'] == 'new_meal')) {
      final when = mealWhen(text, sentAt);
      final day = when.sure ? when.day : null;
      final times = day == null || actions.length == 1
          ? const <int>[]
          : mealTimes(text, day: day, at: sentAt);
      return [
        for (var i = 0; i < actions.length; i++)
          on(day, times.length == actions.length ? times[i] : when.minute),
      ];
    }
    return [
      for (final action in actions)
        on(switch (action['intent']) {
          _ when actions.length > 1 => null,
          'log_weight' => weighInDay(text, sentAt),
          'log_activity' => workoutDay(text, sentAt),
          _ => null,
        }),
    ];
  }

  Future<NlReply> _dispatch(Map action, String text, List<Meal> meals,
      DateTime at, Map<int, Map<String, dynamic>> ownWrites) {
    // Non-string / unknown intents fall back to chat (spec §4.2); switching
    // on the dynamic value cannot throw for list/map-typed intents.
    switch (action['intent']) {
      case 'correction':
        return _correction(text, meals, action, ownWrites);
      case 'delete':
        return _delete(text, meals, action);
      case 'new_meal':
        return _newMeal(action, at);
      case 'log_weight':
        return _logWeight(text, action, at);
      case 'log_activity':
        return _logActivity(action, at);
      default:
        return _chat(action);
    }
  }

  /// _nl_correction (spec §4.4, telegram_bot.py:3974-4032). [ownWrites]
  /// holds what this reply's earlier corrections wrote, by meal id; a
  /// landed write is added to it.
  Future<NlReply> _correction(String text, List<Meal> meals, Map action,
      Map<int, Map<String, dynamic>> ownWrites) async {
    final mealIndex =
        coerceMealIndex(action.containsKey('meal_index') ? action['meal_index'] : 0);
    final dynamic newAnalysis =
        action.containsKey('analysis') ? action['analysis'] : <String, dynamic>{};
    final dynamic reason = action['reason'] ?? '';

    if (meals.isEmpty) {
      return NlReply(_l.nlCannotCorrectNoMeals);
    }
    if (mealIndex == null || mealIndex < 0 || mealIndex >= meals.length) {
      // meal_index is raw model output, and no screen numbers the meals:
      // the reply asks which meal instead of showing it (spec §4.4.2).
      return NlReply(_l.nlInvalidMealIndex);
    }

    // Silent-delete guard (spec §4.4.3): an empty or non-food analysis would
    // overwrite the meal into a row every is_food view filters out — a
    // delete that skipped the delete confirmation. Refuse it.
    if (newAnalysis is! Map || !isTruthy(newAnalysis['is_food'])) {
      return NlReply(_l.nlCorrectionUnusable);
    }

    final sanitized = <String, dynamic>{
      for (final e in newAnalysis.entries) '${e.key}': e.value,
    };
    // A hostile food_items shape persisted here would crash every later
    // prompt build over the edit window; store maps only (spec §3.5).
    if (sanitized.containsKey('food_items')) {
      sanitized['food_items'] = safeFoodItems(sanitized);
    }

    // Compute EVERY reply input BEFORE the write: safeNumber means a
    // hallucinated string calorie can no longer throw after the write
    // already ran (the user would be told "failed" for a change that
    // happened — spec §4.4.5).
    final target = meals[mealIndex];
    final old = target.analysis;
    // The row as it is NOW, for what the correction carries over and for
    // the compare-and-set write: the prompt's snapshot was taken before
    // the model call. A restaurant lookup may have landed on this meal
    // since (design R6a; it never marks a meal corrected), and the
    // correction supersedes it below. Any other write that landed (an Edit
    // meal save, a leftover deduction, another fix: each marks the meal
    // corrected), or a delete, means the model's numbers were built from a
    // meal that is no longer there: the fix is not applied, as every other
    // analysis writer refuses a meal that changed under it (hunt
    // r2nlchat-4; meal_in_use.dart). A meal deleted meanwhile says so:
    // 'send the fix again' would now fix another day's meal of that name.
    // When this reply's own earlier action corrected the meal ('那碗面是
    // 牛肉面，而且只有600千卡': two corrections of one meal), the row is
    // what that action wrote, and this one builds on it.
    final snap = await dao.mealSnapshot(target.id);
    if (snap == null) return NlReply(_l.nlCorrectionMealDeleted);
    if (snap.corrected &&
        !_sameAnalysis(snap.meal.analysis, ownWrites[target.id] ?? old)) {
      return NlReply(_l.nlCorrectionMealChanged);
    }
    final current = snap.meal.analysis;
    // The app's own blocks are none of the model's: what it wrote there is
    // dropped first, then the stored meal's are carried over.
    dropAssistClaims(sanitized);
    // How the photo was taken (analysis.capture, design G2a) is the
    // intake's reading of the photo's own bytes, never a model's: the chat
    // model never even sees it (buildMealsList leaves it out). So the
    // stored block is carried over and anything the model wrote there is
    // dropped — the Meta glasses badge stays, and the duplicate-capture
    // guard (mealIdsWithShutterKey) still finds this shutter press, so a
    // later file of the same press is not logged as a second meal.
    sanitized.remove('capture');
    final capture = current['capture'];
    if (capture is Map) {
      sanitized['capture'] = Map<String, dynamic>.from(capture);
    }
    // The leftover record (analysis.leftover: the leftover photo's md5,
    // what the cut left, the meal before the cut) is the leftover flow's,
    // never a model's: the chat model never sees it (buildMealsList leaves
    // it out). So the stored record is carried over, as Edit meal's Save
    // keeps it, and anything the model wrote there is dropped. Without it
    // Photo Coverage offered the leftover photo as 'not food' to analyze
    // again, and a second leftover photo cut from the remainder (hunt
    // r2nlchat-1). leftoverBase's applied_total stamp decides whether the
    // record's original still applies after this correction.
    // finiteAnalysis is a deep copy that never throws: an imported row
    // can hold 1e999, which jsonEncode refuses.
    final leftover = current['leftover'];
    if (leftover is Map) sanitized['leftover'] = finiteAnalysis(leftover);
    // The restaurant assist's block (design R6a), likewise never shown to
    // the model: whatever the model wrote there, or as a `published` flag,
    // is dropped, and the stored block is kept as provenance — an applied
    // or suggested one marked 'superseded', since its stamps describe
    // numbers this correction replaces.
    final assist = supersedeAssist(current['assist']);
    if (assist != null) sanitized['assist'] = assist;
    // The notes the user corrected this meal with in Edit meal
    // (analysis.user_notes) are theirs, never the model's: the chat model
    // never sees them (buildMealsList leaves them out), and whatever it
    // wrote there was dropped above. They stay exactly as stored.
    keepUserNotes(sanitized, current);
    // A correction with no name (missing, null or blank: the model sent
    // only the numbers it changed) keeps the meal's own. The write erased
    // it while the line said '白粥 → 白粥', and every card then read
    // 未命名的一餐 (hunt r2nlchat-5); Edit meal's note path reads a missing
    // description the same way (MealCorrectionProposal.description).
    // telegram_bot.py is the same.
    final written = sanitized['meal_description'];
    if (written == null || (written is String && written.trim().isEmpty)) {
      final kept = current['meal_description'];
      if (kept == null) {
        sanitized.remove('meal_description');
      } else {
        sanitized['meal_description'] = kept;
      }
    }
    final oldCal = safeNumber(old['total_calories']);
    final newCal = safeNumber(sanitized['total_calories']);
    final oldDesc = _desc(old);
    // The name the meal's card shows after the write. The placeholder
    // 'Meal' and a value that is not text are stored as the model wrote
    // them and every card reads them as unnamed, so the line says so; the
    // old name would claim it was kept.
    final newDesc = _desc(sanitized);
    // The change to 0.1 kcal, a whole one bare: a total with a decimal
    // (typed in Edit meal, or as the model answered it) printed the raw
    // double difference, '(-32.39999999999998)' (h1213 r4math-2). The
    // magnitude is rounded and the sign put back, so a tie goes to even
    // either way, as telegram_bot.py's round() does. The old and new
    // totals read the same way, so a whole double total is '550', not
    // '550.0', next to a bare change (h1213 review of r4math-2).
    double tenth(num v) {
      final mag = _round1(v.abs());
      return v < 0 ? -mag : mag;
    }

    final diff = tenth(newCal - oldCal);
    final diffStr = diff > 0 ? '+${_g(diff)}' : _g(diff);
    // Which day's row was rewritten. A correction has no confirmation step
    // (unlike delete, whose modal lists date and time), and over the
    // seven-day window the same dish recurs — without this line the owner
    // could not tell whether today's or Tuesday's 白粥 changed. From the
    // snapshot row, so it names the row the write targets (spec §4.4.6).
    final when = '${target.date} ${_clock(target.time)}';

    // Update by the snapshot row's DB id, so a meal logged mid-conversation
    // cannot shift the target (spec §4.4.6), and only while the row is the
    // one just read: a write that lands in between is never overwritten.
    // The DAO sets corrected=1 (spec §2.4).
    if (!await dao.updateMealAnalysisIfUnchanged(target.id,
        expectedRaw: snap.rawAnalysis, analysis: sanitized)) {
      return NlReply(await dao.mealSnapshot(target.id) == null
          ? _l.nlCorrectionMealDeleted
          : _l.nlCorrectionMealChanged);
    }
    ownWrites[target.id] = sanitized;

    final lines = <String>[
      _l.nlCorrectedMeal,
      '📅 $when',
      '',
      '$oldDesc → $newDesc',
      _l.nlKcalChange(
          _kcal(_g(tenth(oldCal))), _kcal(_g(tenth(newCal))), diffStr),
    ];
    if (isTruthy(reason)) lines.add('\n💬 $reason');
    return NlReply(lines.join('\n'), applied: true);
  }

  /// Whether two analyses hold the same JSON, keys in the same order. A stored
  /// meal that nobody changed does. So does a meal that the AI wrote twice
  /// alike ([_leavesMealsOut]); a copy it wrote another way counts as another
  /// meal, the safe side when nobody looks. finiteAnalysis, because jsonEncode
  /// refuses the Infinity that 1e999 decodes to.
  static bool _sameAnalysis(Map a, Map b) =>
      jsonEncode(finiteAnalysis(a)) == jsonEncode(finiteAnalysis(b));

  /// _nl_delete (spec §4.5, telegram_bot.py:4035-4094). Stages ids + labels
  /// and returns needsDeleteConfirmation — the executor NEVER deletes here;
  /// [confirmPendingDelete] performs the deletes after the modal confirm.
  Future<NlReply> _delete(String text, List<Meal> meals, Map action) async {
    final dynamic raw =
        action.containsKey('meal_indices') ? action['meal_indices'] : const [];
    List<dynamic> mealIndices;
    if (raw is List) {
      mealIndices = raw;
    } else if (raw is int) {
      // Honor a bare integer as [n]. In Python a scalar string "12" iterated
      // per character would stage meals 1 and 2 — anything non-list and
      // non-int means "no match". (Dart bool is not int, so the Python
      // bool-excluding check is implicit.)
      mealIndices = [raw];
    } else {
      mealIndices = const [];
    }
    final dynamic reason = action['reason'] ?? '';

    if (meals.isEmpty) return NlReply(_l.nlCannotDeleteNoMeals);
    if (mealIndices.isEmpty) return NlReply(_l.nlDeleteWhich);

    // Coerce, de-duplicate, ascending, in-range only (spec §4.5.3); resolve
    // ids and labels from the SNAPSHOT the model indexed.
    final valid = <int>{};
    for (final x in mealIndices) {
      final i = coerceMealIndex(x);
      if (i != null) valid.add(i);
    }
    final ids = <int>[];
    final labels = <String>[];
    for (final index in valid.toList()..sort()) {
      if (index >= 0 && index < meals.length) {
        final meal = meals[index];
        final a = meal.analysis;
        ids.add(meal.id);
        // A whole double total reads bare, as the Fix meals line says it:
        // '~550 kcal', not '~550.0 kcal' (h1213 review of r4math-2).
        // Bounded as telegram_bot.py is, so both print the same.
        final total = _orElse(a['total_calories'], 0);
        labels.add(_l.nlMealLabel(
            _desc(a),
            meal.date,
            _clock(meal.time),
            _kcal(total is double && total.abs() < 1e15 ? _g(total) : total)));
      }
    }
    if (ids.isEmpty) return NlReply(_l.nlDeleteNoMatch);

    // One pending slot per chat (spec §4.5.4): staging a new delete
    // supersedes any older pending set.
    _pendingDeleteLabels
      ..clear()
      ..addEntries([
        for (var i = 0; i < ids.length; i++) MapEntry(ids[i], labels[i]),
      ]);

    final lines = <String>[_l.nlDeleteAsk(ids.length), ''];
    lines.addAll(labels.map((l) => '• $l'));
    if (isTruthy(reason)) lines.add('\n💬 $reason');
    lines.add('\n${_l.nlCannotUndo}');
    return NlReply(lines.join('\n'),
        needsDeleteConfirmation: true,
        pendingDeleteIds: ids,
        pendingDeleteLabels: labels);
  }

  @override
  Future<String> confirmPendingDelete(List<int> mealIds) async {
    if (mealIds.isEmpty) return _l.nlDeleteCancelled;
    final labels = <String>[];
    for (final id in mealIds) {
      // deleteMeal tombstones the ledger row (spec §2.4) so the backfill
      // scan never resurrects the photo.
      await dao.deleteMeal(id);
      labels.add(_pendingDeleteLabels[id] ?? 'meal #$id');
    }
    _pendingDeleteLabels.clear();
    return [
      _l.nlDeletedMeals(mealIds.length),
      ...labels.map((l) => '• $l'),
    ].join('\n');
  }

  /// _nl_new_meal (spec §4.6, telegram_bot.py:4097-4109), logged on the day
  /// and at the clock of [at] ([_entryDays]).
  Future<NlReply> _newMeal(Map action, DateTime at) async {
    final dynamic analysis =
        action.containsKey('analysis') ? action['analysis'] : <String, dynamic>{};
    if (analysis is! Map || !isTruthy(analysis['is_food'])) {
      return NlReply(_l.nlNoFoodDetected);
    }
    final sanitized = <String, dynamic>{
      for (final e in analysis.entries) '${e.key}': e.value,
    };
    if (sanitized.containsKey('food_items')) {
      sanitized['food_items'] = safeFoodItems(sanitized);
    }
    // A text meal has no photo and no lookup behind it: a capture or
    // assist block the model wrote is not evidence of either (design R6a).
    // Nor was it photographed half-eaten: a leftover record is the
    // leftover flow's, never a model's (as in _correction).
    sanitized.remove('capture');
    sanitized.remove('leftover');
    dropAssistClaims(sanitized);
    final date = isoDate(at);
    final time = formatClock(at);
    await dao.saveMeal(Meal(
      id: 0, // assigned by the DAO
      date: date,
      time: time,
      // The insert moment, as before: a photoless meal's import identity
      // keys on it (meals_dao_impl.dart _importRowExists), so two meals
      // from one reply must not share it.
      timestamp: _now().toIso8601String(),
      source: MealSource.manualText, // spec §4.6
      imageHash: '',
      fileId: '',
      analysis: sanitized,
    ));
    // The day it went to, as a correction's reply names its row's. Nobody
    // confirmed the day that was read from the request, or that none was
    // ("last Tuesday: …" may be one of two), so the user has to see it.
    return NlReply(
        '${_l.nlAddedManualMeal}\n'
        '📅 $date ${_clock(time)}\n\n'
        '${formatFoodResult(sanitized, _l)}',
        applied: true);
  }

  /// _nl_log_weight (spec §4.7, telegram_bot.py:4112-4128): deterministic
  /// text parse first; the model's weight_kg is only a bounded-numeric
  /// fallback (string numerics are deliberately NOT trusted). Logged for
  /// the day of [at] ([_entryDays]). A bare number is read in the unit the
  /// Body tab shows ([_imperial]). Pounds are stored exactly
  /// ([storedWeightKg]); the reply is the weight stored, to one decimal and
  /// in that unit, as Body shows it.
  Future<NlReply> _logWeight(String text, Map action, DateTime at) async {
    var kg = parseWeightKg(text, bareInPounds: _imperial);
    if (kg == null) {
      final field = safeNumber(action['weight_kg']);
      if (field >= minWeightKg && field <= maxWeightKg) kg = _round1(field);
    }
    if (kg == null) return NlReply(_l.nlWeightUnreadable);
    final stored = storedWeightKg(text, kg, bareInPounds: _imperial);
    final date = isoDate(at);
    // Upsert-by-day (spec §2.1 body_weight: re-log overwrites).
    await dao.saveBodyWeight(date, stored);
    return NlReply(
        _imperial
            ? _l.nlWeightLoggedLb(_g(_round1(kgToLb(stored))), date)
            : _l.nlWeightLogged(_g(_round1(stored)), date),
        applied: true);
  }

  /// The user's own units are pounds and miles, as on the Body tab (ui/
  /// units.dart useImperial): only in the English UI.
  bool get _imperial =>
      settings.units == 'imperial' && !_l.localeName.startsWith('zh');

  /// _nl_log_activity (spec §4.8, telegram_bot.py:4131-4158), for the day
  /// of [at] ([_entryDays]).
  Future<NlReply> _logActivity(Map action, DateTime at) async {
    final kcal = _clamp(safeNumber(action['active_calories']), 0, activityKcalMax);
    final steps =
        _clamp(safeNumber(action['steps']), 0, activityStepsMax).round();
    final km = _clamp(safeNumber(action['distance_km']), 0, activityKmMax);
    if (kcal <= 0 && steps <= 0 && km <= 0) {
      return NlReply(_l.nlActivityUnreadable);
    }
    final date = isoDate(at);
    // Zeros store as null; steps ride in raw={"steps": n} inside the DAO.
    await dao.saveActivity(date,
        activeCalories: kcal > 0 ? kcal : null,
        steps: steps > 0 ? steps : null,
        distanceKm: km > 0 ? km.toDouble() : null);
    final bits = <String>[
      if (kcal > 0) _kcal(_comma(kcal.round())),
      if (steps > 0) _l.nlStepsAmount(_comma(steps)),
      if (km > 0) distanceText(_l, km, imperial: _imperial),
    ];
    return NlReply(_l.nlActivityLogged(bits.join(' · '), date),
        applied: true);
  }

  /// _nl_chat (spec §4.9, telegram_bot.py:4161-4168): a null/non-string/blank
  /// reply must never render an empty bubble.
  Future<NlReply> _chat(Map action) async {
    final reply = action['reply'];
    if (reply is String && reply.trim().isNotEmpty) return NlReply(reply);
    return NlReply(_l.nlChatFallback);
  }
}
