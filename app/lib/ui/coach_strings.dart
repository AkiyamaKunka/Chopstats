/// Coach-notification strings for the HEADLESS path.
///
/// The WorkManager isolate has no BuildContext, so it cannot use
/// `context.l10n`. These read the SAME generated localization classes the
/// UI uses, selected by the user's saved language preference — one source
/// of wording, two delivery paths.
library;

import '../core/app_channel.dart' show photoLibraryInBuild;
import '../core/app_locales.dart' show systemAppLanguage;
import '../l10n/app_localizations.dart';
import '../l10n/app_localizations_en.dart';
import '../l10n/app_localizations_zh.dart';
import '../services/report/coach_summary.dart';
import '../services/report/daily_summary.dart' show SummaryDayNaming;

/// [appLanguage] is the persisted 'system' | 'en' | 'zh'.
///
/// [watcherEnabled]: Watch Camera Roll's switch (settings.watcherEnabled).
/// With it off — the default setting — nothing logs on its own either
/// (hunt 2026-12-12). A caller that leaves it out gets the build's
/// wording alone.
CoachStrings coachStringsFor(String appLanguage, {bool watcherEnabled = true}) {
  final l = localizationsFor(appLanguage);
  final auto = _logsOnItsOwn(watcherEnabled);
  return CoachStrings(
    title: l.coachTitle,
    titleYesterday: l.coachTitleYesterday,
    // No "it lands here automatically" where nothing logs on its own.
    empty: auto ? l.coachEmpty : l.coachEmptyPlay,
    emptyYesterday: auto ? l.coachEmptyYesterday : l.coachEmptyYesterdayPlay,
    underGoal: l.coachUnderGoal,
    underTypical: l.coachUnderTypical,
    partialGoal: l.coachPartialGoal,
    partialTypical: l.coachPartialTypical,
    onTarget: l.coachOnTarget,
    onTypical: l.coachOnTypical,
    overGoal: l.coachOverGoal,
    overTypical: l.coachOverTypical,
    noReference: l.coachNoReference,
    detail: l.coachDetail,
  );
}

/// Android's day-named card wording (SummaryDayNaming, daily_summary.dart)
/// in [appLanguage]: 'Thu: 1,850 kcal' / '周四：1,850 千卡'.
/// [watcherEnabled]: as [coachStringsFor]'s.
SummaryDayNaming summaryDayNamingFor(String appLanguage,
    {bool watcherEnabled = true}) {
  final l = localizationsFor(appLanguage);
  const keys = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
  return SummaryDayNaming(
    dayName: (day) => l.coachWeekday(keys[day.weekday - 1]),
    title: l.coachTitleOnDay,
    empty: _logsOnItsOwn(watcherEnabled)
        ? l.coachEmptyOnDay
        : l.coachEmptyOnDayPlay,
  );
}

/// Whether a meal photo logs itself: the build reads the photo library
/// (the Play build does not, core/app_channel.dart) and Watch Camera Roll
/// is on. Where it does not, the empty-day line says how to log one (the
/// coach*Play keys) instead of "it lands here automatically".
bool _logsOnItsOwn(bool watcherEnabled) =>
    photoLibraryInBuild && watcherEnabled;

/// The daily summary's Android notification channel, name and
/// description, in the app language — Android shows them in its own
/// Settings and in a card's long-press menu, and never translates them
/// itself.
({String name, String description}) notificationChannelFor(
    String appLanguage) {
  final l = localizationsFor(appLanguage);
  return (
    name: l.notificationChannelName,
    description: l.notificationChannelDescription,
  );
}

/// The meal cards' Android channel (Play push), likewise.
({String name, String description}) mealNotificationChannelFor(
    String appLanguage) {
  final l = localizationsFor(appLanguage);
  return (
    name: l.notificationMealChannelName,
    description: l.notificationMealChannelDescription,
  );
}

/// The summary the app posts over two or more Logged meals cards on
/// Android (ReportNotifier.mealGroupKey, PR80-B2), title and body, in the
/// app language.
({String title, String body}) mealGroupSummaryFor(String appLanguage) {
  final l = localizationsFor(appLanguage);
  return (title: l.mealGroupSummaryTitle, body: l.mealGroupSummaryBody);
}

AppLocalizations localizationsFor(String appLanguage) {
  if (appLanguage == 'zh') return AppLocalizationsZh();
  if (appLanguage == 'en') return AppLocalizationsEn();
  // 'system': the language the UI shows for it, chosen over the phone's
  // whole language list as MaterialApp chooses it (core/app_locales.dart;
  // a phone set to [ja-JP, zh-Hans-CN] gets the Chinese app, hunt
  // r2setup-1). The background isolate still knows the phone's languages,
  // so a headless notification matches the UI the user reads.
  return systemAppLanguage() == 'zh'
      ? AppLocalizationsZh()
      : AppLocalizationsEn();
}
