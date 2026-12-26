/// One place that turns a [PhotoOutcome] into words in the app language.
///
/// Used by the add-flow dialog AND the headless meal card (which has no
/// BuildContext — pass `localizationsFor(appLanguage)`). English values are
/// byte-identical to the pipeline's own [PhotoOutcome.message] (except an
/// undescribed meal, named like the meal cards — see [_shownName] — and a
/// share's files that gave no photo, whose line adds why: see
/// [refusedFilesLine]), so every test that pins that prose keeps holding;
/// anything the classifier does not recognise falls back to the raw message
/// rather than a wrong guess. Except a photo whose intake threw on this
/// phone ([intakeFailedReason]): its message carries the exception's text
/// (sqflite's names the SQL and the meal's values), so it gets a fixed
/// sentence ([AppLocalizations.errPhotoNotSaved],
/// [AppLocalizations.reasonPhotoNotSaved]) in both languages, or the
/// sentence of a phone whose storage is full ([intakeStorageFullReason]).
library;

import 'package:intl/intl.dart' show DateFormat;

import '../core/app_channel.dart' show photoLibraryInBuild;
import '../core/chain_match.dart' show chainByKey;
import '../core/cjk_spacing.dart';
import '../core/coerce.dart' show calendarDaysBetween;
import '../core/contracts.dart' show RefusedShareFiles, ShareRefusal;
import '../core/mainland_edition.dart';
import '../core/outcome_kind.dart';
import '../core/server_transport.dart'
    show
        isServerCertificateMessage,
        isServerKeyOtherHostMessage,
        isServerKeyUnsendableMessage,
        isServerNeedsHttpsMessage,
        serverSetupGap;
import '../l10n/app_localizations.dart';
import '../services/assist/meal_assist.dart' show AssistAppliedNotice;
import 'format.dart'
    show
        englishClock,
        formatKcal,
        friendlyHistoryDay,
        isoDate,
        mealDescription,
        phoneUses24HourClock;
import 'photo_pipeline.dart';
import 'provider_names.dart';

/// [PhotoOutcome.mealName] in the app language: the pipeline names a meal
/// whose analysis has no description 'Meal' (its English prose), which the
/// Chinese UI shows as 未命名的一餐 like every other meal title.
String? _shownName(AppLocalizations l, PhotoOutcome o) {
  final name = o.mealName, a = o.analysis;
  if (name == null || a == null) return name;
  return mealDescription(a, fallback: '').isEmpty ? l.nlUnnamedMeal : name;
}

///
/// [deliberate]: the add flow's dialog. Its photo was RELEASED on a
/// transient failure, and only the automatic scan (off by default, and
/// never past its lookback window) could re-offer it — so "照片已保留，稍后
/// 会自动重试" would promise a retry that never comes. Those kinds say
/// what happened and point at the dialog's Retry instead. Snackbars, the
/// headless meal card and the coverage screen keep the default, the last
/// one only while Watch Camera Roll is on ([promisesRetry]).
String outcomeBody(AppLocalizations l, PhotoOutcome o,
    {bool deliberate = false}) {
  final d = o.detail;
  // The photo WAS analyzed — as leftovers of a meal that changed before the
  // deduction could land (design R6a). Nothing was cut; Retry asks again.
  if (o.kind == PhotoOutcomeKind.failed &&
      o.reason == leftoverConflictReason) {
    return l.leftoverConflict;
  }
  if (deliberate && o.kind == PhotoOutcomeKind.failed && o.retryable) {
    // The same two lines without "the photo is kept".
    if (o.errorKind == AnalysisErrorKind.serverSignIn) {
      return l.errServerSignInText;
    }
    if (o.errorKind == AnalysisErrorKind.serverPlanEnded) {
      return l.errServerPlanEnded;
    }
    final limit = serverLimitText(l, o.message);
    if (limit != null) return limit;
    final reason = switch (o.errorKind) {
      // These lines promise nothing and name the fix.
      AnalysisErrorKind.noApiKey ||
      AnalysisErrorKind.noServerKey ||
      AnalysisErrorKind.regionBlocked ||
      AnalysisErrorKind.serverNotReady =>
        null,
      _ => retryReason(l, o),
    };
    if (reason != null) {
      final line = l.outcomeRetryLaterMsg(reason);
      return o.errorKind == AnalysisErrorKind.network
          ? withNetworkAdvice(l, line)
          : line;
    }
  }
  // Let go unsent: the AI recipient was not allowed when the photo's turn
  // came (photo_pipeline.dart AiSendGate). Not "kept and retried later" —
  // nothing is sent until the user allows it, and adding the photo again
  // asks first.
  if (o.kind == PhotoOutcomeKind.failed && o.reason == notAllowedReason) {
    return l.errNotAllowed;
  }
  // The intake threw on this phone (a full disk, a locked database): a
  // fixed sentence, never the exception's text, which names the SQL and
  // the meal's values (photo_pipeline.dart's outer catch).
  if (o.kind == PhotoOutcomeKind.failed && o.reason == intakeFailedReason) {
    return l.errPhotoNotSaved;
  }
  // The same for want of room: why, and what to do.
  if (o.kind == PhotoOutcomeKind.failed &&
      o.reason == intakeStorageFullReason) {
    return l.errStorageFull;
  }
  switch (o.kind) {
    case PhotoOutcomeKind.saved:
      final summary = _savedSummary(l, o);
      return summary == null ? o.message : l.outcomeSavedMsg(summary);
    case PhotoOutcomeKind.leftoverApplied:
      final name = _shownName(l, o), kcal = o.kcal, change = o.deductedKcal;
      final String summary;
      if (name != null && kcal != null && change != null) {
        summary = leftoverSummary(l, name, change, kcal);
      } else if (d != null) {
        summary = d;
      } else {
        return o.message;
      }
      return isLeftoverCut(o)
          ? l.outcomeLeftoverMsg(summary)
          : l.outcomeLeftoverUpdatedMsg(summary);
    case PhotoOutcomeKind.skipped:
      return l.outcomeNotFoodMsg;
    case PhotoOutcomeKind.duplicate:
      return l.outcomeDuplicateMsg;
    case PhotoOutcomeKind.alreadyTracked:
      return l.outcomeAlreadyTrackedMsg;
    case PhotoOutcomeKind.inFlight:
      return l.outcomeInFlightMsg;
    case PhotoOutcomeKind.refusedFiles:
      final refused = o.refused;
      return refused == null || refused.count == 0
          ? o.message
          : refusedFilesLine(l, refused);
    case PhotoOutcomeKind.failed:
      return switch (o.errorKind) {
        AnalysisErrorKind.noApiKey => l.errNoApiKey,
        AnalysisErrorKind.noServerKey => isServerKeyOtherHostMessage(o.message)
            ? l.errServerKeyOtherHost
            : isServerNeedsHttpsMessage(o.message)
                ? l.errServerNeedsHttps
                : isBadServerAddress(o.message)
                    ? l.errBadServerAddress
                    : isServerKeyUnsendableMessage(o.message)
                        ? l.errServerKeyUnsendable
                        : l.errNoServerKey,
        AnalysisErrorKind.rejectedKey => l.errRejectedKey,
        AnalysisErrorKind.unsendableKey => l.errKeyUnsendable,
        AnalysisErrorKind.regionBlocked => joinCjkSpaces(mainlandEdition
            ? l.errRegionBlockedMainland(regionProvider(l, o.message))
            : l.errRegionBlocked(regionProvider(l, o.message))),
        AnalysisErrorKind.contentBlocked => l.errContentBlocked,
        AnalysisErrorKind.answerCutOff => l.errAnswerCutOff,
        AnalysisErrorKind.rateLimited => l.errRateLimited,
        AnalysisErrorKind.quotaPaused => l.errQuotaPaused,
        AnalysisErrorKind.billing => billingText(l, o.message),
        AnalysisErrorKind.accountBlocked => accountBlockedText(l, o.message),
        // The own server's failed handshake is kept like any request that
        // did not get through, but it is not the network's doing.
        AnalysisErrorKind.network => isServerCertificateMessage(o.message)
            ? l.errServerCertificate
            : isServerNotHttpsMessage(o.message)
                ? l.errServerNotHttps
                : mainlandEdition
                    ? l.errNetworkMainland
                    : l.errNetwork,
        AnalysisErrorKind.badModel => badModelText(l, o.message),
        AnalysisErrorKind.badResponse => l.errBadResponse,
        AnalysisErrorKind.badPhoto => l.errBadPhoto,
        AnalysisErrorKind.serverBusy => l.errServerBusy,
        // retry:false — the photo is marked failed and no scan offers it
        // again, so "稍后会自动重试" would be false: say why, and where to
        // retry by hand. The no-verdict/"later" case stays retryable.
        AnalysisErrorKind.serverError => o.retryable
            ? l.errServerFailed
            : _serverFinal(l, o),
        AnalysisErrorKind.serverSignIn => l.errServerSignIn,
        AnalysisErrorKind.serverPlanEnded => l.errServerPlanEndedPhoto,
        AnalysisErrorKind.serverPlanLimit ||
        AnalysisErrorKind.serverModelLimit =>
          serverLimitPhotoText(l, o.message),
        AnalysisErrorKind.serverRejected => _inPhotoCoverage(o)
            ? l.errServerRejected(rejectionCode(o.message))
            : l.errServerRejectedPlay(rejectionCode(o.message)),
        AnalysisErrorKind.leftoverUnsure => l.errLeftoverUnsure,
        AnalysisErrorKind.profileTooLong => l.errProfileTooLong,
        // The own server's plan refused the model for good: the CLI's
        // words and where to choose another.
        AnalysisErrorKind.modelRefused =>
          l.errServerModelRefused(serverReason(o.message) ?? _bare(o.message)),
        AnalysisErrorKind.serverNotReady => serverNotReadyText(l, o.message),
        AnalysisErrorKind.none ||
        AnalysisErrorKind.unknown =>
          requestFailedText(l, o.message),
      };
  }
}

/// A refusal the app knows no reason for, by its HTTP status; any other
/// [message] as it came.
String requestFailedText(AppLocalizations l, String message) {
  final status =
      RegExp(r'^Provider request failed: HTTP (\d{3})$').firstMatch(message);
  return status == null ? message : l.errRequestFailed(status.group(1)!);
}

/// Why the picked photo [o] was not analyzed, and what to do about it: in
/// its dialog (add_flow.dart), and in the bar under Recent photos for as
/// long as the photos behind it wait. While the analysis is paused for the
/// day it says until when ([pausedUntil], null when that is not known).
///
/// A button that leads to the AI's settings stands beside it where they are
/// the way on (ai_setup.dart aiFixFor), so a missing key and an account
/// without credit are said without sending the user anywhere else.
String pickedFailureText(AppLocalizations l, PhotoOutcome o,
    {required DateTime? pausedUntil}) {
  if (o.reason == notSentYetReason) return l.pickedNotSentYet;
  if (o.errorKind == AnalysisErrorKind.noApiKey) return l.pickedNoAiYet;
  if (o.errorKind == AnalysisErrorKind.billing) {
    return billingText(l, o.message, photo: false);
  }
  if (o.errorKind != AnalysisErrorKind.quotaPaused) {
    // As a photo picked here: the own server's final lines name Photo
    // Coverage for other photos, and that page may not list this one.
    return outcomeBody(l, pickedOutcomeToSay(o), deliberate: true);
  }
  return pausedUntil == null
      ? l.outcomeQuotaPausedPickMsgNoTime
      : l.outcomeQuotaPausedPickMsg(dayTimeLabel(l, pausedUntil.toLocal()));
}

/// [pickedFailureText] for Today's row of the photos that wait
/// (widgets/picked_photos_row.dart). Its first line says that they are not
/// analyzed, and Retry stands under it: where that is all there is to do, the
/// reason alone is left.
String pickedWaitingText(AppLocalizations l, PhotoOutcome o,
    {required DateTime? pausedUntil}) {
  final reason = couldNotBeHad(o.errorKind) &&
          o.errorKind != AnalysisErrorKind.serverSignIn &&
          serverLimitText(l, o.message) == null
      ? retryReason(l, o)
      : null;
  if (reason == null) return pickedFailureText(l, o, pausedUntil: pausedUntil);
  final line =
      _sentence(l, '${reason[0].toUpperCase()}${reason.substring(1)}');
  return o.errorKind == AnalysisErrorKind.network
      ? withNetworkAdvice(l, line)
      : line;
}

/// Whether [outcomeBody] says of the failed photo [o] that it "is kept and
/// retried later". Watch Camera Roll's scans are what retries it, so Photo
/// Coverage, which works with it off too, asks before it says so.
bool promisesRetry(PhotoOutcome o) =>
    o.kind == PhotoOutcomeKind.failed &&
    o.retryable &&
    // Their lines ask for a new sign-in, or a renewed plan, instead.
    o.errorKind != AnalysisErrorKind.serverSignIn &&
    o.errorKind != AnalysisErrorKind.serverPlanEnded &&
    (couldNotBeHad(o.errorKind) ||
        o.errorKind == AnalysisErrorKind.quotaPaused);

/// Whether a leftover verdict [o] cut its meal: its change is unknown
/// (built without it) or positive. A second photo of a meal already cut
/// can also put calories back (more eaten since) or change nothing; those
/// are "updated", never "deducted" (h1212 r2reports-1).
bool isLeftoverCut(PhotoOutcome o) => (o.deductedKcal ?? 1) > 0;

/// The {summary} of a leftover verdict in the app language: the meal
/// [name], the [change] THIS photo made to the meal as the user saw it,
/// and its new [total]. '−N' for a cut, '+N' for calories put back, or
/// no change; N with its thousands separator like every other total
/// (h1212 notif-5). English is byte-identical to the pipeline's detail.
String leftoverSummary(
        AppLocalizations l, String name, int change, String total) =>
    change > 0
        ? l.outcomeLeftoverSummary(name, formatKcal(change), total)
        : change < 0
            ? l.outcomeLeftoverRiseSummary(name, formatKcal(-change), total)
            : l.outcomeLeftoverSameSummary(name, total);

/// A saved meal's name and calories; null when the outcome has neither
/// them nor a ready-made summary.
String? _savedSummary(AppLocalizations l, PhotoOutcome o) {
  final name = _shownName(l, o), kcal = o.kcal;
  return name != null && kcal != null
      ? l.outcomeSavedSummary(name, kcal)
      : o.detail;
}

/// The line for a photo that was logged: [outcomeBody]'s, with the meal's
/// day when that is not [now]'s ([savedLine]).
String outcomeSavedLine(AppLocalizations l, PhotoOutcome o, {DateTime? now}) {
  final summary = _savedSummary(l, o);
  return summary == null
      ? outcomeBody(l, o)
      : savedLine(l, summary, day: o.mealDate, now: now);
}

/// "Meal logged: [summary]", with the meal's [day] when that is not [now]'s.
/// A photo's meal goes to the day the photo was taken, so last night's
/// dinner, logged this morning, is not on Today, where the user would look
/// for it; nor is a meal described for another day.
String savedLine(AppLocalizations l, String summary,
    {String? day, DateTime? now}) {
  final other = savedOnDay(l, day, now: now);
  return other == null
      ? l.outcomeSavedMsg(summary)
      : l.outcomeSavedOnDayMsg(other, summary);
}

/// [day] as History writes it, for the line that says what was logged on it.
/// Null when it is [now]'s, which needs no name.
String? savedOnDay(AppLocalizations l, String? day, {DateTime? now}) {
  final at = now ?? DateTime.now();
  if (day == null || day == isoDate(at)) return null;
  try {
    return friendlyHistoryDay(day,
        now: at,
        localeName: l.localeName,
        pattern: l.historyDayPattern,
        todayLabel: l.tabToday);
  } catch (_) {
    // The names of the days are loaded with the app's first frame. Before
    // it the meal is said without its day, rather than not at all.
    return null;
  }
}

/// The snackbar line for a pipeline `notify`: a save ([outcomeSavedLine]),
/// a leftover deduction or a failure, and for a share-sheet photo also the
/// refusals — not food, duplicate, already logged, still analyzing
/// (bindStream, 2026-10-10) — and its transient failures, worded below.
/// English is byte-identical to the strings the pipeline used to hand the
/// snackbar, except that a save of another day names it, and a failure for
/// good says what to do.
///
/// A failure is "kept for retry" only while the photo is let go
/// ([PhotoOutcome.retryable]): the next scan takes it again. One that
/// failed for good no scan takes again. It was not logged, and the line
/// says so, with where the photo waits ([_inPhotoCoverage]) or that it can
/// be added again, unless the reason already says what to do with it
/// ([_namesNextStep]).
///
/// A [PhotoOutcome.shared] transient failure says so and asks for a
/// re-share: the share copy is gone and nothing re-offers it, so "kept for
/// retry" would be untrue (2026-10-12). A photo picked in the add flow is
/// answered on its own screen; once that is closed, every kind of its
/// verdict is said here (pickedOutcomeToSay), and a failure
/// ([PhotoOutcome.picked]) asks for the photo again.
///
/// A share refused because the saved server address cannot be used (not
/// https://, or not a web address: [isUnusableServerAddress]) is not
/// "share it again later": a later share fails the same way until the
/// address is changed (Android QA Q5). It says what to change, then to
/// share again, as the add flow's dialog offers no Retry for it.
///
/// A share's files that gave no photo get one line after its photos'
/// ([refusedFilesLine]). Picked photos that were not sent because of this
/// one ([PhotoOutcome.unsent]) are counted at the end of its line. Those that
/// wait on Today ([PhotoOutcome.waits]) are not to be picked again: the line
/// says where they are.
String outcomeSnackbar(AppLocalizations l, PhotoOutcome o, {DateTime? now}) {
  if (o.waits) {
    final reason = retryReason(l, o);
    return l.outcomePickWaitsMsg(
        reason == null
            ? _sentence(l, outcomeBody(l, o))
            : l.pickedNotYetMsg(reason),
        o.unsent + 1);
  }
  final line = _snackbarLine(l, o, now: now);
  return o.unsent == 0 ? line : l.pickedPhotosNotSent(line, o.unsent);
}

String _snackbarLine(AppLocalizations l, PhotoOutcome o, {DateTime? now}) {
  if (o.shared && o.kind == PhotoOutcomeKind.failed && o.retryable) {
    if (o.errorKind == AnalysisErrorKind.noServerKey &&
        isUnusableServerAddress(o.message)) {
      return l.outcomeShareFixAddressMsg(outcomeBody(l, o));
    }
    return l.outcomeShareRetryMsg(retryReason(l, o) ?? _bare(o.message));
  }
  // The same for a photo picked in the add flow and backed out of
  // mid-analysis (pickedOutcomeToSay): released, so ask for a re-pick.
  if (o.picked && o.kind == PhotoOutcomeKind.failed && o.retryable) {
    return l.outcomePickRetryMsg(retryReason(l, o) ?? _bare(o.message));
  }
  if (o.kind == PhotoOutcomeKind.saved) {
    return outcomeSavedLine(l, o, now: now);
  }
  final body = outcomeBody(l, o);
  if (o.kind != PhotoOutcomeKind.failed) return body;
  // Unsent for want of the AI consent: its own sentence, never "kept for
  // retry" — nothing retries it until the user allows the recipient.
  if (o.reason == notAllowedReason) return body;
  final listed = _inPhotoCoverage(o);
  if (o.retryable && listed) return l.outcomeFailedKeptMsg(body);
  if (_namesNextStep(o)) return body;
  final reason = _sentence(l, body);
  return listed
      ? l.outcomeFailedFinalMsg(reason)
      : l.outcomeFailedKeptMsgPlay(reason);
}

/// Whether Settings › Photo Coverage is sure to offer the failed photo [o]
/// again. The Play build has no such page (core/app_channel.dart). The page
/// lists the photos in the phone's library, which a shared photo need not be
/// one of, and goes back no further than the days it is set to, two at first:
/// a photo picked in the add flow may be older. Such a photo is added again
/// instead.
bool _inPhotoCoverage(PhotoOutcome o) =>
    photoLibraryInBuild && !o.shared && !o.picked;

/// Whether [outcomeBody]'s line for a photo that failed for good ends with
/// what to do about the photo: log it by hand, deduct it in Leftovers, or
/// retry it ([_serverFinal], whose credits refusal names another model
/// instead). A line that says how to get the key, the model or the account
/// to work again is not one: once that is done, the photo still waits.
bool _namesNextStep(PhotoOutcome o) => switch (o.errorKind) {
      AnalysisErrorKind.contentBlocked ||
      AnalysisErrorKind.leftoverUnsure ||
      AnalysisErrorKind.profileTooLong ||
      AnalysisErrorKind.serverRejected =>
        true,
      AnalysisErrorKind.serverError => _creditsRefusal(o.message) == null,
      _ => false,
    };

/// [line] as a whole sentence, for a message that goes on after it: a line
/// the app has no words for is shown as it came, often without a full stop.
String _sentence(AppLocalizations l, String line) {
  final s = line.trim();
  if (RegExp(r'[。！？!?…]$').hasMatch(s)) return s;
  return '${_bare(s)}${l.localeName.startsWith('zh') ? '。' : '.'}';
}

/// The most photo types [refusedFilesLine] names ('AVIF/DNG/CR2').
const int refusedTypesNamed = 3;

/// The one line for a share's files that gave no photo (2026-11-21): how
/// many, and the reason that covers the most files
/// ([RefusedShareFiles.mainReason]). "2 shared files were skipped:
/// Chopstats can't read AVIF photos yet." / "One shared file was skipped
/// because it is over 25 MB." A reason that covers only some of the files
/// says how many it covers, whichever it is ("3 shared files were skipped,
/// 2 of them because they are over 25 MB." / "5 shared files were
/// skipped, 2 of them because Chopstats can't read AVIF/DNG photos yet."),
/// so a big photo is never called a video. Never a file's name or path: a
/// photo type is the extension its name gives, when that is an image
/// format Chopstats does not read (sharedPhotoTypeOf), up to
/// [refusedTypesNamed] of them.
String refusedFilesLine(AppLocalizations l, RefusedShareFiles r) {
  final n = r.count;
  final main = r.mainReason;
  final some = r.countOf(main);
  final all = some >= n;
  final types = r.typesNamed.take(refusedTypesNamed).join('/');
  return switch (main) {
    ShareRefusal.photoType when types.isNotEmpty => all
        ? l.shareSkippedPhotoType(n, types)
        : l.shareSkippedSomePhotoType(n, some, types),
    ShareRefusal.photoType || ShareRefusal.fileType => all
        ? l.shareSkippedFileType(n)
        : l.shareSkippedSomeFileType(n, some),
    ShareRefusal.video =>
      all ? l.shareSkippedVideo(n) : l.shareSkippedSomeVideo(n, some),
    ShareRefusal.tooBig =>
      all ? l.shareSkippedTooBig(n) : l.shareSkippedSomeTooBig(n, some),
    ShareRefusal.unreadable => all
        ? l.shareSkippedUnreadable(n)
        : l.shareSkippedSomeUnreadable(n, some),
  };
}

/// A chain's name as the app language shows it: the Chinese name our chain
/// table gives it in the Chinese UI (麦当劳), else [brandName] — the
/// table's canonical name the assist block carries. Never the model's
/// spelling.
String assistBrandLabel(AppLocalizations l, String? chainKey, String brandName) {
  if (l.localeName.startsWith('zh')) {
    final zh = chainByKey(chainKey)?.zhName;
    if (zh != null && zh.isNotEmpty) return zh;
  }
  return brandName;
}

/// The snackbar after the restaurant assist applied a chain's published
/// numbers (design R6b): "Used McDonald's published numbers: 540 → 590
/// kcal" / "已采用麦当劳公布的数值：540 → 590 千卡". Its action is
/// [AppLocalizations.assistUndo]. English takes the name's possessive
/// ([_possessive]); Chinese the name as it is, with the template's spaces
/// beside a Chinese name joined (joinCjkSpaces, owner 2026-12-13); a Latin
/// name keeps them ("已采用 Chipotle 公布的数值"). No chain name has a space
/// of its own between two Chinese characters (cjk_spacing_test). The
/// totals are grouped as everywhere else ("1,250"), never "1250".
String assistAppliedSnackbar(AppLocalizations l, AssistAppliedNotice n) {
  final name = assistBrandLabel(l, n.chainKey, n.brandName);
  return joinCjkSpaces(l.assistAppliedSnack(
    l.localeName.startsWith('zh') ? name : _possessive(name),
    formatKcal(n.oldKcal),
    formatKcal(n.newKcal),
  ));
}

/// That snackbar's Undo: reverts the application, and when nothing was
/// undone — the meal changed since, or is gone — calls [onNothingUndone]
/// (di.dart says [AppLocalizations.usualUndoStale], as the usual foods'
/// Undo does). It was a silent no-op: the bar went and the meal kept the
/// chain's numbers.
void Function() assistUndoAction(
  AssistAppliedNotice n, {
  required void Function() onNothingUndone,
}) =>
    () {
      n.undo().then((undone) {
        if (!undone) onNothingUndone();
      }, onError: (Object _) => onNothingUndone());
    };

/// An English possessive of a chain name: "Chipotle's", "Popeyes'", and
/// a name that already is one as it is ("McDonald's", "Wendy’s").
String _possessive(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith("'s") || lower.endsWith('’s')) return name;
  if (lower.endsWith('s')) return "$name'";
  return "$name's";
}

/// A short "why" for a released (retryable) failure, for the lines that
/// wrap it in parentheses; null for a kind without one (the caller falls
/// back to its own wording).
///
/// Said by the line where the kind covers several: the own server's
/// failed handshake is network (kept, waiting) but not the network's
/// doing, and a saved address no request can be built on is noServerKey
/// but no missing address. Today's "not checked yet" row passes the kind
/// alone, so it keeps the kind's words.
String? retryReason(AppLocalizations l, PhotoOutcome o) {
  // Analyzed, but the meal its leftovers belong to changed (design R6a).
  if (o.reason == leftoverConflictReason) return l.reasonLeftoverConflict;
  // Not sent: the AI recipient was not allowed at the photo's turn.
  if (o.reason == notAllowedReason) return l.reasonNotAllowed;
  // The intake threw on this phone: never the exception's text.
  if (o.reason == intakeFailedReason) return l.reasonPhotoNotSaved;
  if (o.reason == intakeStorageFullReason) return l.reasonStorageFull;
  return switch (o.errorKind) {
    AnalysisErrorKind.rateLimited => l.reasonRateLimited,
    AnalysisErrorKind.quotaPaused => l.reasonQuotaPaused,
    AnalysisErrorKind.billing => l.reasonBilling,
    AnalysisErrorKind.network => isServerCertificateMessage(o.message)
        ? l.reasonServerCertificate
        : isServerNotHttpsMessage(o.message)
            ? l.reasonServerNotHttps
            : l.reasonNetwork,
    AnalysisErrorKind.serverBusy => l.reasonServerBusy,
    AnalysisErrorKind.serverSignIn => l.reasonServerSignIn,
    AnalysisErrorKind.serverPlanEnded => l.reasonServerPlanEnded,
    AnalysisErrorKind.serverPlanLimit => l.reasonServerPlanLimit,
    AnalysisErrorKind.serverModelLimit => l.reasonServerModelLimit,
    AnalysisErrorKind.serverError ||
    AnalysisErrorKind.serverNotReady =>
      l.reasonServerFailed,
    AnalysisErrorKind.noApiKey => l.reasonNoApiKey,
    AnalysisErrorKind.noServerKey => isServerKeyOtherHostMessage(o.message)
        ? l.reasonServerKeyOtherHost
        : isServerNeedsHttpsMessage(o.message)
            ? l.reasonServerNeedsHttps
            : isBadServerAddress(o.message)
                ? l.reasonBadServerAddress
                : isServerKeyUnsendableMessage(o.message)
                    ? l.reasonServerKeyUnsendable
                    : l.reasonNoServerKey,
    AnalysisErrorKind.regionBlocked =>
      joinCjkSpaces(l.reasonRegionBlocked(regionProvider(l, o.message))),
    _ => null,
  };
}

/// Why Leftovers has no estimate for a photo, in the words the same photo
/// added as a meal fails with. Nothing sends a leftover photo again and Photo
/// Coverage does not list it, so no line here says that it is kept or points
/// there: after a failure that passes, the user picks the photo again.
/// [error] is LeftoverOutcome.error. Without one, or when the AI's answer
/// cannot be read, it is the photo that gave no estimate.
String leftoverFailureText(AppLocalizations l, String? error) {
  final o = PhotoOutcome(PhotoOutcomeKind.failed, error ?? '',
      errorKind: classifyAnalysisError(error));
  // The own server's run is over, as when any other service answers with
  // something that cannot be read: "pick it again later" would ask for the
  // same run once more.
  if (_ranWithoutResult(o.message)) return l.leftoverFailed;
  return switch (o.errorKind) {
    AnalysisErrorKind.none ||
    AnalysisErrorKind.badResponse ||
    // Their own lines are advice for logging a meal: by hand, or fewer foods
    // at a time. Logging what was left would add its calories.
    AnalysisErrorKind.contentBlocked ||
    AnalysisErrorKind.answerCutOff =>
      l.leftoverFailed,
    AnalysisErrorKind.quotaPaused => l.leftoverQuotaPaused,
    // These lines promise nothing and name the fix.
    AnalysisErrorKind.noApiKey ||
    AnalysisErrorKind.noServerKey ||
    AnalysisErrorKind.regionBlocked =>
      outcomeBody(l, o),
    AnalysisErrorKind.serverSignIn => l.errServerSignInText,
    AnalysisErrorKind.serverPlanEnded => l.errServerPlanEnded,
    AnalysisErrorKind.serverPlanLimit ||
    AnalysisErrorKind.serverModelLimit
        when serverPlanLimitUntil(o.message) != null =>
      serverLimitText(l, o.message)!,
    AnalysisErrorKind.serverRejected =>
      l.errServerRejectedPlay(rejectionCode(o.message)),
    _ => switch (retryReason(l, o)) {
        final reason? => l.outcomePickRetryMsg(reason),
        null => outcomeBody(l, o),
      },
  };
}

/// ServerAnalyzer's "Check your server address … not a valid web address":
/// the address IS set, so "no server address or upload key is set" would
/// send the user looking for a missing field (run 7, B2).
bool isBadServerAddress(String message) =>
    message.contains('not a valid web address');

/// The own server's "No https answer came from `host` …"
/// (core/server_transport.dart serverNotHttpsMessage): what answers at its
/// https:// address does not speak https at all, the server's http port or
/// a Wi-Fi sign-in page. Its twin for a certificate that fails verification
/// is isServerCertificateMessage there.
bool isServerNotHttpsMessage(String message) =>
    message.contains('No https answer came from');

/// The saved server address is set but nothing is sent to it: it does not
/// parse ([isBadServerAddress]), it is not https:// while the https
/// switch is on (core/server_transport.dart), the upload key was saved
/// for another address ([isServerKeyOtherHostMessage]), or the key has a
/// character no request can carry ([isServerKeyUnsendableMessage]).
/// Either way "check your server settings", not "AI isn't set up yet", and
/// Retry would fail the same way.
bool isUnusableServerAddress(String message) =>
    isBadServerAddress(message) ||
    isServerNeedsHttpsMessage(message) ||
    isServerKeyOtherHostMessage(message) ||
    isServerKeyUnsendableMessage(message);

/// Who refused the network region, out of the analyzers' "`Provider` is
/// not available from your current network region …" (Gemini's region
/// 400, OpenAI's `unsupported_country_region_territory` 403, Anthropic's
/// `forbidden` 403) — the zh line used to say Gemini for every provider.
/// Anthropic is Claude on every screen, the pause's line among them.
String regionProvider(AppLocalizations l, String? message) {
  const marker = ' is not available from your current network region';
  final m = message ?? '';
  final at = m.indexOf(marker);
  final name = at > 0 ? m.substring(0, at).trim() : '';
  if (name == 'Anthropic') return providerLabel('anthropic');
  return name.isEmpty || name.length > 40 ? l.regionProviderFallback : name;
}

/// [line], for a send that did not get through. An iPhone sold in mainland
/// China has a switch for each app's network, and while it is off every
/// retry fails the same way: in the mainland edition the line names it.
String withNetworkAdvice(AppLocalizations l, String line) => mainlandEdition
    ? joinCjkSpaces('$line ${l.wirelessDataOffMainland}')
    : line;

/// A terminal server refusal. The Claude plan's credits refusal ("Fable 5
/// requires usage credits") repeats for every photo until another model is
/// picked, so "retry it from 照片覆盖检查" sent the user into the same
/// refusal: it names the model switch instead, like the chat does.
String _serverFinal(AppLocalizations l, PhotoOutcome o) {
  final credits = _creditsRefusal(o.message);
  if (credits != null) return l.errServerModelRefused(credits);
  final why = serverReasonText(l, o.message);
  return _inPhotoCoverage(o)
      ? l.errServerFailedFinal(why)
      : l.errServerFailedFinalPlay(why);
}

/// The server's reason in [message] when the plan refused the model for
/// want of credits; null otherwise.
String? _creditsRefusal(String message) {
  final reason = serverReason(message);
  return reason != null && reason.toLowerCase().contains('credit')
      ? reason
      : null;
}

/// [message] without its trailing periods, to sit inside parentheses.
String _bare(String message) {
  var m = message.trim();
  while (m.endsWith('.')) {
    m = m.substring(0, m.length - 1).trimRight();
  }
  return m;
}

/// The `(code)` a server rejection carries, e.g. `bad_model` out of
/// "The server rejected this request (bad_model)."; '?' when absent.
String rejectionCode(String message) =>
    RegExp(r'\(([a-z_]+)\)').firstMatch(message)?.group(1) ?? '?';

/// claude_analyzer.py _plan_refusal, for a model the service does not know.
final RegExp _modelNotServed =
    RegExp(r'cannot serve the selected model \(([^()]+)\)$');

/// The server's own reason out of "The server cannot analyze right now:
/// `<reason>.`" (ServerAnalyzer.unavailableMessage) — trailing periods off,
/// bounded, since it is the server's (or the Claude CLI's) prose; null
/// when the message carries none. Of a model the plan does not serve, only
/// its name: every line that takes it says the rest.
String? serverReason(String message) {
  const marker = 'cannot analyze right now: ';
  final at = message.indexOf(marker);
  if (at < 0) return null;
  var reason = message.substring(at + marker.length).trim();
  while (reason.endsWith('.')) {
    reason = reason.substring(0, reason.length - 1).trimRight();
  }
  if (reason.isEmpty) return null;
  final model = _modelNotServed.firstMatch(reason)?.group(1);
  if (model != null) return model;
  final runes = reason.runes.toList();
  return runes.length <= 160
      ? reason
      : '${String.fromCharCodes(runes.take(159))}…';
}

/// Whether the own server gives as its [serverReason] that the run is over
/// and gave nothing to use ("the analysis ran but …" for a meal photo, "the
/// estimation ran but …" for a leftover one).
bool _ranWithoutResult(String message) =>
    serverReason(message)?.contains('produced no usable result') ?? false;

/// [serverReason] for display: the server's known "ran but produced no
/// usable result" in the app language, any other reason verbatim (the
/// CLI's own sentence, e.g. "Fable 5 requires usage credits").
String serverReasonText(AppLocalizations l, String message) {
  final reason = serverReason(message);
  if (reason == null) return message;
  if (_ranWithoutResult(message)) return l.serverReasonNoResult;
  return reason;
}

/// What the own server is missing before it can run its AI
/// (core/server_transport.dart serverSetupGap), out of [message]; [message]
/// itself when it names nothing known.
String serverNotReadyText(AppLocalizations l, String message) {
  final missing = serverSetupGap(message);
  return missing == null
      ? message
      : l.errServerNotReady(missing.gap, missing.name);
}

/// The own server's Claude plan, or the one model it uses, has reached its
/// limit: until when, and that the photo is kept.
String serverLimitPhotoText(AppLocalizations l, String message) {
  final until = serverPlanLimitUntil(message);
  if (until == null) return l.errServerFailed;
  final time = dayTimeLabel(l, until);
  return classifyAnalysisError(message) == AnalysisErrorKind.serverModelLimit
      ? l.errServerModelLimit(time)
      : l.errServerPlanLimit(time);
}

/// [serverLimitPhotoText] where no photo is kept: typed words, a picked or
/// a leftover photo, Test AI provider. Null for any other line.
String? serverLimitText(AppLocalizations l, String? message) {
  final until = serverPlanLimitUntil(message);
  if (until == null) return null;
  final time = dayTimeLabel(l, until);
  return classifyAnalysisError(message) == AnalysisErrorKind.serverModelLimit
      ? l.errServerModelLimitText(time)
      : l.errServerPlanLimitText(time);
}

/// The bad-model line, keeping the provider-specific remedy where the
/// analyzer's 404 hint has one: Doubao needs the versioned id AND the model
/// activated (开通管理); OpenRouter needs the full slug of a model that
/// accepts images. "Check the model name" alone would not fix either, nor a
/// Gemini model that exists for paid projects only.
String badModelText(AppLocalizations l, String? message) {
  final m = message ?? '';
  if (m.startsWith('Doubao model not found')) return l.errBadModelDoubao;
  if (m.startsWith('OpenRouter model not found')) {
    return l.errBadModelOpenRouter;
  }
  if (isModelNotFree(m)) return l.errModelNotFree;
  return l.errBadModel;
}

/// Whether [message] is the Gemini analyzer's about a model that exists, but
/// for paid projects only.
bool isModelNotFree(String? message) =>
    (message ?? '').startsWith('Gemini model not found in the free tier');

/// The line for a key whose account or project may not use the service
/// ([AnalysisErrorKind.accountBlocked]): Google's project, a Doubao model
/// that is not activated, or a Qwen model that is not open to the key.
String accountBlockedText(AppLocalizations l, String? message) {
  final m = message ?? '';
  if (m.startsWith('Doubao')) return l.errModelNotActivatedDoubao;
  if (m.startsWith('Qwen')) return l.errBadModelQwen;
  return l.errProjectBlocked;
}

/// The line for an account that cannot pay ([AnalysisErrorKind.billing]),
/// [photo]: for a photo that can be analyzed again. Qwen's free amount has a
/// switch of its own, and the analyzer's line ends in the name of the service.
String billingText(AppLocalizations l, String? message, {bool photo = true}) {
  if ((message ?? '').endsWith('Qwen billing.')) {
    return photo ? l.errBillingQwen : l.errBillingQwenText;
  }
  return photo ? l.errBilling : l.errBillingText;
}

/// What to do about an account at [provider] that cannot pay. The free amount
/// of the Chinese services does not come back the next day, or there is none.
String topUpFix(AppLocalizations l, String provider) => switch (provider) {
      'qwen' => l.diagFixTopUpMainland,
      _ when mainlandEdition => l.diagFixTopUpMainland,
      'glm' => l.diagFixTopUpGlm,
      'doubao' || 'deepseek' => l.diagFixTopUpConsole,
      _ => l.diagFixTopUp,
    };

/// Calendar days from [from]'s date to [to]'s date (1 = the next day): the
/// core's [calendarDaysBetween], under the name run 7's callers and tests
/// use. Two LOCAL midnights are 23 h apart across a spring-forward change,
/// and `inDays` truncated that to 0 ("Today" for tomorrow).
int calendarDayDiff(DateTime from, DateTime to) =>
    calendarDaysBetween(from, to);

/// "Today 9:30 PM" / "Tomorrow 7:00 AM" / "Yesterday 2:02 PM" /
/// "Sep 28 2:02 PM", or "Today 21:30" ... on a 24-hour phone: English
/// follows the phone's 12/24-hour setting ([use24h] overrides it), as
/// Report Time beside it does (it was always 24-hour: 'Report Time 9:30
/// PM' above 'Next summary Today 21:30'); Chinese is 24-hour either way.
/// [now] is a test seam. Callers pass nothing new: the phone's setting is
/// read here, so Settings, the backup status, the add flow's quota pause
/// and the background notice all follow it.
String dayTimeLabel(AppLocalizations l, DateTime when,
    {DateTime? now, bool? use24h}) {
  final hhmm = englishClock(when.hour, when.minute,
      use24h: l.localeName.startsWith('zh') ||
          (use24h ?? phoneUses24HourClock()));
  // CALENDAR days apart (calendarDaysBetween), not the hours between two
  // local midnights: those are 23 on the day DST starts, which read as 0
  // days — tomorrow's slot said "Today" all that day, and yesterday's run
  // said "Today" all the next.
  final diff = calendarDaysBetween(now ?? DateTime.now(), when);
  if (diff == 0) return l.timeToday(hhmm);
  if (diff == 1) return l.timeTomorrow(hhmm);
  if (diff == -1) return l.timeYesterday(hhmm);
  return '${_monthDay(l, when)} $hhmm';
}

/// When a photo was taken, for the card of its meal: the time, with the
/// date when that is another day than [now]'s. No 'Today': the card can be
/// read the next morning.
String photoTakenLabel(AppLocalizations l, DateTime taken,
    {required DateTime now, bool? use24h}) {
  final hhmm = englishClock(taken.hour, taken.minute,
      use24h: l.localeName.startsWith('zh') ||
          (use24h ?? phoneUses24HourClock()));
  return calendarDaysBetween(now, taken) == 0
      ? hhmm
      : '${_monthDay(l, taken)} $hhmm';
}

/// 'Sep 28' / '9月28日', as DateFormat.MMMd writes them. Chinese is spelled
/// out here, and English asks for 'en_US': the background scan's isolate
/// loads no date symbols, where intl knows that one locale and throws for
/// any other.
String _monthDay(AppLocalizations l, DateTime d) =>
    l.localeName.startsWith('zh')
        ? '${d.month}月${d.day}日'
        : DateFormat.MMMd('en_US').format(d);

/// Why the automatic scan is paused and when it is next tried — the
/// Settings footer line and the background run's notice. Null for a kind
/// that is not a pause.
String? autoScanPausedLine(AppLocalizations l,
        {required String? kind,
        required DateTime until,
        required String provider,
        required String serverBackend,
        DateTime? now}) =>
    switch (kind) {
      // The own server has an upload key, not an API key.
      'rejectedKey' => provider == 'server'
          ? l.autoScanPausedServerKey(dayTimeLabel(l, until, now: now))
          : l.autoScanPausedKey(dayTimeLabel(l, until, now: now)),
      // A saved key with a character no request can carry. Test This
      // Provider is not offered: it cannot pass with such a key.
      'unsendableKey' =>
        l.autoScanPausedKeyUnsendable(dayTimeLabel(l, until, now: now)),
      'regionBlocked' => joinCjkSpaces(mainlandEdition
          ? l.autoScanPausedRegionMainland(
              providerDisplayLabel(l, provider, serverBackend),
              dayTimeLabel(l, until, now: now))
          : l.autoScanPausedRegion(
              providerDisplayLabel(l, provider, serverBackend),
              dayTimeLabel(l, until, now: now))),
      'billing' => joinCjkSpaces(l.autoScanPausedBilling(
          providerDisplayLabel(l, provider, serverBackend),
          dayTimeLabel(l, until, now: now))),
      'accountBlocked' => joinCjkSpaces(l.autoScanPausedAccount(
          providerDisplayLabel(l, provider, serverBackend),
          dayTimeLabel(l, until, now: now))),
      // A dietary profile too long for the own server (r171 C22).
      'profileTooLong' =>
        l.autoScanPausedProfile(dayTimeLabel(l, until, now: now)),
      // A model the provider does not have. Test This Provider asks the
      // model, so passing it resumes the scan, as another model does.
      'badModel' =>
        l.autoScanPausedModelMissing(dayTimeLabel(l, until, now: now)),
      // One the own server's plan refuses for good (r4contract-1).
      'modelRefused' =>
        l.autoScanPausedModel(dayTimeLabel(l, until, now: now)),
      // The own server's AI is off, or something it needs is missing there.
      'serverNotReady' =>
        l.autoScanPausedServer(dayTimeLabel(l, until, now: now)),
      _ => null,
    };

/// The body of the notice a background run posts when automatic logging
/// stops: [autoScanPausedLine]'s reason in words a lock screen has room
/// for. Null for a pause that needs none, as there.
String? autoScanPausedNotice(AppLocalizations l,
        {required String? kind,
        required String provider,
        required String serverBackend}) =>
    switch (kind) {
      'rejectedKey' => provider == 'server'
          ? l.autoScanNoticeServerKey
          : l.autoScanNoticeKey,
      'unsendableKey' => l.autoScanNoticeKeyUnsendable,
      'regionBlocked' => joinCjkSpaces(l.autoScanNoticeRegion(
          providerDisplayLabel(l, provider, serverBackend))),
      'billing' => joinCjkSpaces(l.autoScanNoticeBilling(
          providerDisplayLabel(l, provider, serverBackend))),
      'accountBlocked' => joinCjkSpaces(l.autoScanNoticeAccount(
          providerDisplayLabel(l, provider, serverBackend))),
      'profileTooLong' => l.autoScanNoticeProfile,
      'badModel' || 'modelRefused' => l.autoScanNoticeModel,
      'serverNotReady' => l.autoScanNoticeServer,
      _ => null,
    };
