// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get tabToday => 'Today';

  @override
  String get tabHistory => 'History';

  @override
  String get tabBody => 'Body';

  @override
  String get tabSettings => 'Settings';

  @override
  String kcalAmount(String kcal) {
    return '$kcal kcal';
  }

  @override
  String mealItemLine(String name, String kcal) {
    return '$name: ~$kcal';
  }

  @override
  String mealsToday(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count meals today',
      one: '1 meal today',
    );
    return '$_temp0';
  }

  @override
  String get ringKcalToday => 'kcal today';

  @override
  String ringSemantics(String kcal) {
    return '$kcal kcal eaten today';
  }

  @override
  String ringSemanticsTypical(String kcal, String typical, String burnClause) {
    return '$kcal kcal eaten today, of a $typical kcal typical day$burnClause';
  }

  @override
  String ringSemanticsAboveTypical(
    String kcal,
    String typical,
    String burnClause,
  ) {
    return '$kcal kcal eaten today, of a $typical kcal typical day$burnClause (above typical)';
  }

  @override
  String ringSemanticsBurn(String burn) {
    return ', plus $burn kcal active burn';
  }

  @override
  String get privacyCopyAction => 'Copy';

  @override
  String todayTypicalLine(String kcal) {
    return 'Your typical day: ~$kcal kcal';
  }

  @override
  String get todayTypicalLater =>
      'After 3 days of meals, the ring compares today with your typical day.';

  @override
  String todayPickedChecking(int current, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: 'Analyzing your photos: $current of $total',
      one: 'Analyzing the photo you picked',
    );
    return '$_temp0';
  }

  @override
  String get todayPickedNote => 'The result shows here when it is ready.';

  @override
  String todayPickedWaiting(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count picked photos not analyzed yet',
      one: '1 picked photo not analyzed yet',
    );
    return '$_temp0';
  }

  @override
  String todayPickedRemove(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Don\'t log these photos',
      one: 'Don\'t log this photo',
    );
    return '$_temp0';
  }

  @override
  String todayPickedRemoved(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'These photos will not be logged.',
      one: 'This photo will not be logged.',
    );
    return '$_temp0';
  }

  @override
  String get todayEmptyTitle => 'No meals logged yet today.';

  @override
  String get todayEmptyHint =>
      'Tap \"Log\" below to add one from a photo, a description or by hand. With \"Watch Camera Roll\" on, new food photos log themselves.';

  @override
  String get todayTurnOnWatch => 'Turn on Watch Camera Roll';

  @override
  String get todayEmptyHintWatching =>
      'Tap \"Log\" below to add one from a photo, a description or by hand.';

  @override
  String get todayEmptyHintWatchOn =>
      '\"Watch Camera Roll\" is on: new food photos log themselves. You can also tap \"Log\" below to add a meal.';

  @override
  String get todayEmptyHintNoAi =>
      'Set up an AI service once, and it estimates meals from a photo or a description. Or tap \"Log\" below to enter one by hand.';

  @override
  String get setUpAi => 'Set up AI';

  @override
  String get fabLog => 'Log';

  @override
  String get shareDayTooltip => 'Share today as an image';

  @override
  String get shareDayFailed => 'Couldn\'t share today as an image. Try again.';

  @override
  String get shareThisDayTooltip => 'Share this day as an image';

  @override
  String get shareThisDayFailed =>
      'Couldn\'t share this day as an image. Try again.';

  @override
  String historyAverage(String kcal) {
    return 'Average: ~$kcal kcal / day';
  }

  @override
  String get historyAverageWithoutToday => 'Doesn\'t include today yet.';

  @override
  String historyAverageUnfinished(int days, String kcal) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days have little logged. Without them: ~$kcal.',
      one: '1 day has little logged. Without it: ~$kcal.',
    );
    return '$_temp0';
  }

  @override
  String historyAverageChange(String direction, String change, int days) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': 'Up $change kcal from the $days days before.',
      'down': 'Down $change kcal from the $days days before.',
      'other': 'The same as the $days days before.',
    });
    return '$_temp0';
  }

  @override
  String get historyAveragePerDay => 'Average per day';

  @override
  String get historyShowAverage => 'Show the average';

  @override
  String get historyGoToDay => 'Go to a day';

  @override
  String get historyNoMeals => 'no meals logged';

  @override
  String historyEmpty(int days) {
    return 'No meals logged in the past $days days.';
  }

  @override
  String get historyEmptyLog =>
      'No meals yet. Every day you log will be listed here.';

  @override
  String get historyRangeAll => 'All';

  @override
  String get historyBarsWeekly =>
      'Each bar is one week\'s daily average. Tap a bar to see that week.';

  @override
  String get historyBarsMonthly => 'Each bar is one month\'s daily average.';

  @override
  String historyChartSemantics(
    String from,
    String to,
    String highest,
    String highestOn,
    String lowest,
    String lowestOn,
  ) {
    return 'Calorie chart from $from to $to: highest $highest ($highestOn), lowest $lowest ($lowestOn)';
  }

  @override
  String get historySearch => 'Search meals';

  @override
  String get historySearchHint => 'Food, meal or restaurant';

  @override
  String historySearchFound(String meals, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'the last one $days days ago',
      one: 'the last one yesterday',
      zero: 'the last one today',
    );
    return '$meals, $_temp0';
  }

  @override
  String historySearchFoundOne(String meals, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days ago',
      one: 'yesterday',
      zero: 'today',
    );
    return '$meals, $_temp0';
  }

  @override
  String get historySearchInWords => 'Inside another word';

  @override
  String historySearchNone(String query) {
    return 'No meals match “$query”.';
  }

  @override
  String get retry => 'Retry';

  @override
  String get bodyWeightHeader => 'Weight';

  @override
  String get bodyMeasurementsHeader => 'Measurements';

  @override
  String get bodyHistoryHeader => 'History';

  @override
  String bodyOnDate(String date) {
    return 'on $date';
  }

  @override
  String get bodyYesterday => 'Yesterday';

  @override
  String bodyThanYesterday(String direction, String change) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '$change more than yesterday',
      'down': '$change less than yesterday',
      'other': 'Same as yesterday',
    });
    return '$_temp0';
  }

  @override
  String bodyThanOn(String direction, String change, String date) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '$change more than on $date',
      'down': '$change less than on $date',
      'other': 'Same as on $date',
    });
    return '$_temp0';
  }

  @override
  String bodyLastYesterday(String weight) {
    return 'Last: $weight yesterday';
  }

  @override
  String bodyLastOn(String weight, String date) {
    return 'Last: $weight on $date';
  }

  @override
  String bodyMonthAverage(String month, String average) {
    return '$month · average $average';
  }

  @override
  String bodyMonthMean(String average) {
    return 'Average $average';
  }

  @override
  String bodyMonthWeighIns(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count weigh-ins',
      one: '1 weigh-in',
    );
    return '$_temp0';
  }

  @override
  String bodyMonthMeasured(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days with measurements',
      one: '1 day with measurements',
    );
    return '$_temp0';
  }

  @override
  String get bodyEarlierHeader => 'Earlier';

  @override
  String bodyAsOf(String date) {
    return 'as of $date';
  }

  @override
  String bodyAsOfSince(String date, String since) {
    return '$date, change since $since';
  }

  @override
  String get bodyNoChange => 'no change';

  @override
  String get bodyAverageLabel => '7-day average';

  @override
  String bodyAverageChange(String direction, String change) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '$change more in a week',
      'down': '$change less in a week',
      'other': 'Same as the week before',
    });
    return '$_temp0';
  }

  @override
  String get bodyChartStarts => 'The chart starts with your second weigh-in.';

  @override
  String bodyRangeFew(int count, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Only one weight logged in the past $days days.',
      zero: 'No weight logged in the past $days days.',
    );
    return '$_temp0';
  }

  @override
  String bodyChartSemantics(
    String from,
    String to,
    String highest,
    String lowest,
  ) {
    return 'Weight chart from $from to $to: highest $highest, lowest $lowest';
  }

  @override
  String bodyChartSemanticsAverage(
    String from,
    String to,
    String highest,
    String lowest,
    String first,
    String last,
  ) {
    return 'Weight chart from $from to $to: highest $highest, lowest $lowest, 7-day average from $first to $last';
  }

  @override
  String get bodyWaist => 'Waist';

  @override
  String get bodyChest => 'Chest';

  @override
  String get bodyHip => 'Hip';

  @override
  String get bodyWaistShort => 'W';

  @override
  String get bodyChestShort => 'C';

  @override
  String get bodyHipShort => 'H';

  @override
  String bodyChangeSpoken(String direction, String change) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': 'up $change',
      'other': 'down $change',
    });
    return '$_temp0';
  }

  @override
  String bodyRangeChange(String direction, String change, String date) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': 'Up $change since $date',
      'down': 'Down $change since $date',
      'other': 'No change since $date',
    });
    return '$_temp0';
  }

  @override
  String bodyRangeAverage(String direction, String change, String date) {
    String _temp0 = intl.Intl.selectLogic(direction, {
      'up': '7-day average up $change since $date',
      'down': '7-day average down $change since $date',
      'other': '7-day average unchanged since $date',
    });
    return '$_temp0';
  }

  @override
  String bodyGirthFew(int count, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Measured only once in the past $days days.',
      zero: 'Not measured in the past $days days.',
    );
    return '$_temp0';
  }

  @override
  String bodyGirthChartSemantics(
    String name,
    String from,
    String to,
    String largest,
    String smallest,
  ) {
    return '$name chart from $from to $to: largest $largest, smallest $smallest';
  }

  @override
  String get bodyEmptyTitle => 'No body data yet.';

  @override
  String get bodyEmptyHint =>
      'Tap Log to record your weight or your waist, chest and hip measurements.';

  @override
  String get logCheckTitle => 'Your food log is probably missing calories';

  @override
  String logCheckBody(String date, String kcal) {
    return 'In the 8 weeks to $date your food log averages ~$kcal kcal a day, and your weight stayed about the same. Nearly all adults of your weight need more than that. Oil, drinks and snacks are easy to miss. If everything is in the log, a doctor or dietitian can tell you more.';
  }

  @override
  String get logCheckHide => 'Hide';

  @override
  String get bodySheetLogTitle => 'Log weight';

  @override
  String get bodySheetEditTitle => 'Edit entry';

  @override
  String get bodySheetMeasurements => 'Measurements (optional)';

  @override
  String get bodySheetDate => 'Date';

  @override
  String bodySheetSwitchTitle(String date) {
    return 'Switch to $date?';
  }

  @override
  String get bodySheetSwitchBody =>
      'That day already has an entry. What you typed here is not saved and will be discarded.';

  @override
  String get bodySheetDiscard => 'Discard';

  @override
  String get bodyFieldWeight => 'Weight';

  @override
  String bodyFieldWithUnit(String label, String unit) {
    String _temp0 = intl.Intl.selectLogic(unit, {
      'kg': 'kilograms',
      'lb': 'pounds',
      'cm': 'centimeters',
      'other': 'inches',
    });
    return '$label, $_temp0';
  }

  @override
  String get save => 'Save';

  @override
  String get saving => 'Saving…';

  @override
  String bodyErrNotNumber(String label, String raw) {
    return '$label: \"$raw\" is not a number.';
  }

  @override
  String bodyErrBounds(String label, String min, String max) {
    return '$label must be between $min and $max.';
  }

  @override
  String get bodyErrEmpty => 'Enter at least one value.';

  @override
  String bodyDeleteTitle(String date) {
    return 'Delete $date?';
  }

  @override
  String bodyDeleteBody(String what) {
    return 'Removes the $what recorded for this day.';
  }

  @override
  String get bodyDeleteWeight => 'weight';

  @override
  String get bodyDeleteMeasurements => 'measurements';

  @override
  String get bodyDeleteBoth => 'weight and measurements';

  @override
  String get cancel => 'Cancel';

  @override
  String get delete => 'Delete';

  @override
  String get settingsWelcomeTitle => 'Set up AI to start logging';

  @override
  String get settingsWelcomeBody =>
      'An AI service reads your food photos. You need its API key, a kind of password from its website. For Google Gemini, a Google account is enough to start free in most countries.\nThen turn on Watch Camera Roll and new food photos log themselves.';

  @override
  String get settingsSectionAi => 'AI';

  @override
  String get settingsAiFooterPaused =>
      'Analyses are paused — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). New photos are kept and retried automatically. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the model, key or provider on the AI Provider page.';

  @override
  String get providerQuotaPaused =>
      'Analyses are paused — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). New photos are kept and retried automatically. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the key or provider.';

  @override
  String providerQuotaPausedUntil(String time) {
    return 'Analyses are paused until $time — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). New photos are kept and retried automatically. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the key or provider.';
  }

  @override
  String get settingsAiFooter =>
      'Photos are analyzed by the provider you pick. Its key is stored on this phone and sent only to that provider.';

  @override
  String get settingsRowAiProvider => 'AI Provider';

  @override
  String get settingsSectionPhotos => 'Photos';

  @override
  String get settingsRowWatch => 'Watch Camera Roll';

  @override
  String get settingsRowWatchGlasses => 'Meta Glasses Photos';

  @override
  String get settingsRowMealCards => 'Notify When Logged';

  @override
  String get mealCardsOffHint =>
      'Notifications are off, so nothing tells you when a meal is logged.';

  @override
  String get mealCardsAllowHint =>
      'To be told when a meal is logged, allow notifications.';

  @override
  String get settingsRowSkipNearCopies => 'Skip Near-Copy Photos';

  @override
  String get watcherDisclosureTitle => 'Photos will be sent to your AI service';

  @override
  String watcherDisclosureBody(String provider, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: 'day',
    );
    return 'While Watch Camera Roll is on, every new photo in your library, plus the photos from the last $_temp0, is sent to $provider — including ones that are not food — so it can tell whether it is a meal. Each photo is one AI request, so a free tier\'s daily limit can run out during this first catch-up, and on some free tiers (Gemini\'s, for example) the AI company may use the photos to improve its AI and let people review them; check its terms or turn on billing. You can turn this off any time.';
  }

  @override
  String get watcherDisclosureContinue => 'Continue';

  @override
  String get aiConsentTitle => 'Allow AI analysis?';

  @override
  String get aiConsentUpdateTitle => 'What Chopstats sends has changed';

  @override
  String get aiConsentUpdateLead =>
      'New: a photo taken before 4 a.m. now also carries a short summary of the day before\'s meals, so leftovers from a late dinner are recognized. Until you allow it, a photo carries only that day\'s meals; Not now keeps it that way.';

  @override
  String aiConsentBody(String recipient) {
    return 'Chopstats estimates calories with an AI service. If you allow it, Chopstats sends the following to $recipient:\n• each photo you log, with your dietary profile and a short summary of the other meals logged that day (for a photo taken before 4 a.m., the day before too)\n• leftover photos, with the meal they belong to\n• what you type to describe a meal\n• what you type to fix a meal, with your meals from the last 7 days\n• a note you type in Edit meal to correct a meal, with that meal\'s description, foods and numbers and its earlier notes (kept with the meal)\n\nChopstats has no server of its own, and its developer never receives any of this. The AI company\'s own privacy policy and terms apply to what it receives. Nothing is sent until you allow it, and you can stop at any time in Settings.';
  }

  @override
  String aiConsentCompany(String provider) {
    String _temp0 = intl.Intl.selectLogic(provider, {
      'gemini': 'Google (Gemini)',
      'openai': 'OpenAI',
      'anthropic': 'Anthropic (Claude)',
      'xai': 'xAI (Grok)',
      'openrouter': 'OpenRouter',
      'deepseek': 'DeepSeek',
      'qwen': 'Alibaba Cloud (Qwen)',
      'doubao': 'ByteDance Volcengine (Doubao)',
      'glm': 'Zhipu AI (GLM)',
      'other': 'your AI provider',
    });
    return '$_temp0';
  }

  @override
  String aiConsentPlanCompany(String backend) {
    String _temp0 = intl.Intl.selectLogic(backend, {
      'glm': 'Zhipu AI (GLM)',
      'doubao': 'ByteDance Volcengine (Doubao)',
      'other': 'Anthropic (Claude)',
    });
    return '$_temp0';
  }

  @override
  String get aiConsentRelayRecipient =>
      'OpenRouter, which passes it on to the maker of the model you picked';

  @override
  String aiConsentServerRecipient(String host, String company) {
    return 'your own server ($host), which passes it to $company';
  }

  @override
  String aiConsentServerRecipientNoHost(String company) {
    return 'your own server, which passes it to $company';
  }

  @override
  String aiConsentChinaNote(String company) {
    return '$company processes it on servers in mainland China.';
  }

  @override
  String get aiConsentAllow => 'Allow';

  @override
  String get aiConsentNotNow => 'Not now';

  @override
  String get aiConsentDeclined => 'Nothing was sent.';

  @override
  String get shareConsentDeclined =>
      'The shared photo was not analyzed — nothing was sent.';

  @override
  String aiStopSharingRow(String provider) {
    return 'Stop Sharing with $provider';
  }

  @override
  String aiStopSharingTitle(String provider) {
    return 'Stop sharing with $provider?';
  }

  @override
  String aiStopSharingBody(String provider) {
    return 'Chopstats stops sending photos and meal text to $provider, and Watch Camera Roll turns off. Meals already logged stay on this phone. The next time you use AI analysis, Chopstats asks again.';
  }

  @override
  String get aiStopSharingConfirm => 'Stop Sharing';

  @override
  String aiStopSharingDone(String provider) {
    return 'Stopped — nothing more is sent to $provider.';
  }

  @override
  String aiStopSharingBodyWithLookups(String provider) {
    return 'Chopstats stops sending photos, meal text and restaurant lookups to $provider. Watch Camera Roll and restaurant lookups turn off, and pending lookups are cancelled. Meals already logged stay on this phone. Chopstats asks again before it sends anything to $provider.';
  }

  @override
  String aiStopSharingDoneWithLookups(String provider) {
    return 'Stopped — nothing more is sent to $provider. Restaurant lookups are off.';
  }

  @override
  String get settingsRowLookback => 'Check Earlier Photos';

  @override
  String lookbackDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String get settingsRowCoverage => 'Photo Coverage';

  @override
  String get settingsRowDailySummary => 'Daily Summary';

  @override
  String get settingsRowReportTime => 'Summary Time';

  @override
  String get settingsRowNextSummary => 'Next Summary';

  @override
  String timeToday(String time) {
    return 'Today $time';
  }

  @override
  String timeTomorrow(String time) {
    return 'Tomorrow $time';
  }

  @override
  String get nextSummaryNone => 'Not scheduled';

  @override
  String get nextSummaryAfterMeal => 'After your next meal';

  @override
  String get summaryMorningFooter =>
      'Before noon, the summary is about the day before.';

  @override
  String timeYesterday(String time) {
    return 'Yesterday $time';
  }

  @override
  String get settingsRowBackgroundScan => 'Background Scan';

  @override
  String get backgroundScanNever => 'Not run yet';

  @override
  String get backgroundScanDisabled => 'Off';

  @override
  String get backgroundScanRestricted => 'Restricted';

  @override
  String get backgroundScanIosHint =>
      'iPhone does not let Chopstats start when you take a photo. New photos are checked when you open Chopstats, or when iOS gives it a short background turn (iOS picks the time; it can be hours). A background turn lasts about 30 seconds: usually one photo on your own server. Swiping Chopstats away in the app switcher stops background turns until you open it again.';

  @override
  String get backgroundScanStuck =>
      'Background scan is stuck — opening Chopstats once catches up.';

  @override
  String backgroundScanHeldBack(String date) {
    return 'No background scan since $date. Your phone may be holding Chopstats back: in App info, set battery use to Unrestricted, and allow auto-start if your phone has that switch.';
  }

  @override
  String get backgroundScanNotScheduled => 'Not scheduled';

  @override
  String get backgroundScanNotScheduledUnavailable =>
      'The next background scan is not scheduled: iOS is not taking background requests from Chopstats right now. Chopstats asks again each time you open or leave it; until then, new photos are logged when you open the app.';

  @override
  String backgroundScanNotScheduledRefused(String code) {
    return 'The next background scan is not scheduled: iOS refused the request ($code). Chopstats asks again each time you open or leave it; until then, new photos are logged when you open the app.';
  }

  @override
  String get settingsRowDietaryProfile => 'Dietary Profile';

  @override
  String get profileSet => 'Set';

  @override
  String get profileNotSet => 'Not set';

  @override
  String get settingsSectionData => 'Your Data';

  @override
  String get settingsDataFooter =>
      'Import merges an exported file into this phone; importing twice never doubles your calories. Goals, dietary profile, units, API keys and other settings are not in an export.';

  @override
  String get settingsRowExport => 'Export Data…';

  @override
  String get settingsRowImport => 'Import Data…';

  @override
  String get settingsRowPrivacy => 'Privacy Policy';

  @override
  String privacyOpenFailed(String url) {
    return 'Could not open the privacy policy. It is at $url';
  }

  @override
  String get settingsRowHelp => 'Help & Feedback';

  @override
  String get settingsRowVersion => 'Version';

  @override
  String get versionNewOnGitHub => 'New versions are on GitHub';

  @override
  String pageOpenFailed(String url) {
    return 'Could not open the page. It is at $url';
  }

  @override
  String get settingsRowLanguage => 'Language';

  @override
  String get languageSystem => 'System';

  @override
  String get languageSheetTitle => 'Language';

  @override
  String get lookbackSheetTitle => 'Check earlier photos';

  @override
  String get lookbackSheetHint =>
      'How many days back Chopstats looks for food photos it has not checked yet. Photos missed during a pause or without a network are checked later, up to 30 days back; if more than 20 wait, Today tells you instead.';

  @override
  String lookbackSheetHintSends(String provider) {
    return 'With more days, the photos of the added days that were not checked yet are sent to $provider too, one AI request each.';
  }

  @override
  String lookbackSet(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days',
      one: '1 day',
    );
    return 'Set $_temp0';
  }

  @override
  String get providerPageTitle => 'AI Provider';

  @override
  String get connectionTypeHeader => 'Connection type';

  @override
  String get connectionTypeFooter =>
      'An API key is stored on this phone. Some providers have a free tier; others charge your account for each request. Your own server analyzes photos with the AI configured on it; this phone keeps only its address and upload key.';

  @override
  String get typeApiKey => 'API Key';

  @override
  String get typeSubscription => 'Your own server';

  @override
  String get testProvider => 'Test This Provider';

  @override
  String get testProviderFooter =>
      'The test names exactly what is broken: configuration, network, key, account credit, reply format, or quota.';

  @override
  String get apiPageTitle => 'API Key';

  @override
  String get apiProviderHeader => 'Provider';

  @override
  String get apiProviderFooter =>
      'The key is stored on this phone. Some providers have a free tier; others charge for each request.';

  @override
  String get noteVpn => '';

  @override
  String get noteFreeTierVpn => 'free tier';

  @override
  String get noteDirect => '';

  @override
  String get noteFreeDirect => 'free model';

  @override
  String get apiKeyHeader => 'API key';

  @override
  String apiKeyLabel(String provider) {
    return '$provider API key';
  }

  @override
  String get apiKeyShow => 'Show key';

  @override
  String get apiKeyHide => 'Hide key';

  @override
  String get apiKeyFooterDefault =>
      'The key saves as you type. Stored securely on this phone.';

  @override
  String get apiKeyFooterGemini =>
      'Gemini has a free tier with a limited number of photos a day. On it, Google may use what you send to improve its AI and let people review it. Turning on billing in Google AI Studio lifts the limit and avoids this; do it before photos are logged automatically. In the European Economic Area, the UK and Switzerland, Google requires billing to be on. You must be 18 or older.';

  @override
  String get apiKeyFooterOpenai => 'Pay as you go.';

  @override
  String get apiKeyFooterAnthropic => 'Pay as you go.';

  @override
  String get apiKeyFooterQwen => 'New accounts get ~1M free tokens per model.';

  @override
  String get apiKeyFooterDoubao =>
      'After creating the key, activate the models you want to use there. 500k free tokens per model.';

  @override
  String get apiKeyFooterGlm =>
      'Real-name verification is required. The default flash model is free.';

  @override
  String get apiKeyFooterDeepseek => 'Pay as you go.';

  @override
  String get apiKeyFooterXai => 'Pay as you go.';

  @override
  String get apiKeyFooterOpenrouter =>
      'One key reaches GPT, Claude, Gemini, Grok, DeepSeek and more; a few models are free.';

  @override
  String get modelHeader => 'Model';

  @override
  String get modelCustomRow => 'Custom — type a model name…';

  @override
  String get modelCustomLabel => 'Custom model name';

  @override
  String modelHelperDefault(String model) {
    return 'Default: $model';
  }

  @override
  String modelHelperQwen(String model) {
    return 'Default: $model. It is the cheap one — qwen3.7-plus is stronger and costs more.';
  }

  @override
  String modelHelperDoubao(String model) {
    return 'Default: $model. Doubao needs the EXACT versioned ID from the Ark model list — undated names are rejected.';
  }

  @override
  String modelHelperGlm(String model) {
    return 'Default: $model (free tier). glm-5.3-flash is stronger and paid.';
  }

  @override
  String get modelFreeMark => 'FREE';

  @override
  String modelNote(String note, String words) {
    String _temp0 = intl.Intl.selectLogic(note, {'other': '$words'});
    return '$_temp0';
  }

  @override
  String modelHelperDeepseek(String model) {
    return 'Default: $model — the only DeepSeek model that accepts photos.';
  }

  @override
  String modelHelperOpenrouter(String model) {
    return 'Default: $model. Any vendor/model slug from openrouter.ai/models that accepts images works.';
  }

  @override
  String get apiInactiveFooter =>
      'Your own server is currently active. Pick a provider above to switch to an API key.';

  @override
  String get subPageTitle => 'Your own server';

  @override
  String get planHeader => 'AI on your server';

  @override
  String get planFooter =>
      'Pick the AI your server is signed in to. The sign-in stays on your server, never on this phone.';

  @override
  String get planClaude => 'Claude';

  @override
  String get planClaudeNote => 'Anthropic';

  @override
  String get planGlmNote => 'Zhipu';

  @override
  String get planDoubaoNote => 'Volcengine';

  @override
  String get noteManyModels => 'many models';

  @override
  String get nlDeleteTitle => 'Delete meals?';

  @override
  String get nlCannotUndo => 'This cannot be undone.';

  @override
  String get planGlm => 'GLM';

  @override
  String get planDoubao => 'Doubao';

  @override
  String get planShortClaude => 'Claude (server)';

  @override
  String get planShortGlm => 'GLM (server)';

  @override
  String get planShortDoubao => 'Doubao (server)';

  @override
  String get serverHeader => 'Your server';

  @override
  String get serverFooter =>
      'The server that holds the AI sign-in and runs the analysis — not this phone. This phone keeps only the upload key it uses to talk to that server.';

  @override
  String get serverAddressLabel => 'Server address';

  @override
  String get serverUploadKeyLabel => 'Server upload key';

  @override
  String get connectClaude => 'Connect Claude';

  @override
  String get connectClaudeFooter =>
      'Signs your server in to your Anthropic account.';

  @override
  String get connectNeedsServer =>
      'Enter your server address and upload key above first.';

  @override
  String get subInactiveFooter =>
      'This option is for people who run their own Chopstats server: pick its AI above to have that server analyze photos instead. No server of your own? Go back and use an API key.';

  @override
  String get connectDialogTitle => 'Finish connecting Claude';

  @override
  String get connectDialogBody =>
      'Sign in on the Anthropic page that just opened. It will show you a code — paste it here.';

  @override
  String get connectCodeLabel => 'Authorization code';

  @override
  String get connect => 'Connect';

  @override
  String get connectStartFailed => 'Could not start the sign-in.';

  @override
  String get connectBrowserFailed => 'Could not open the browser.';

  @override
  String get connectDone =>
      'Claude connected — your server analyzes photos with your Anthropic account.';

  @override
  String get profilePageTitle => 'Dietary Profile';

  @override
  String get profileFooter =>
      'The AI reads this with every photo. Say in your own words how you cook and eat. Saves as you type.';

  @override
  String get profileTipsHeader => 'Tap to add';

  @override
  String get profileTipVegetarian => 'Vegetarian';

  @override
  String get profileTipLittleOil => 'Home cooking, little oil';

  @override
  String get profileTipNoSugar => 'Coffee without sugar';

  @override
  String get profileTipSmall => 'Small portions';

  @override
  String get profileTipLarge => 'Large portions';

  @override
  String get profileTipHalal => 'Halal';

  @override
  String get profileHint =>
      'Nothing yet — the AI assumes no special preferences.';

  @override
  String get addSheetTitle => 'Log a meal';

  @override
  String get addFromPhotos => 'From recent photos';

  @override
  String get addDescribe => 'Describe a meal';

  @override
  String get addDescribeNote => 'any language';

  @override
  String get addManual => 'Enter manually';

  @override
  String get addManualNote => 'no AI';

  @override
  String get addFix => 'Fix or delete a meal';

  @override
  String get addFixFooter =>
      '\"the noodles were roast duck rice\" · \"delete the coffee I just logged\"';

  @override
  String get addPhotosHint => 'Tap a photo to log it. You can tap several.';

  @override
  String get addJustTaken => 'Just taken · tap to log';

  @override
  String get addPhotosTip =>
      'Tip: chopsticks or a hand in the shot helps the AI judge portion sizes.';

  @override
  String get addNoPhotos => 'No recent photos found.';

  @override
  String get addPhotosLimited =>
      'Only the photos you allowed are shown — photos you take later won\'t appear here. Allow access to all photos in system settings.';

  @override
  String get addPhotosChooseMore => 'Choose more photos';

  @override
  String get analyzing => 'Analyzing…';

  @override
  String get analyzingLeaveNote =>
      'You can go back. The result is shown when it is ready.';

  @override
  String get pickedPhotosMoreNote =>
      'Tap more photos if you like, or go back. The result is shown when it is ready.';

  @override
  String get reportTitle => 'Daily intake';

  @override
  String reportMeals(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString meals',
      one: '1 meal',
    );
    return '$_temp0';
  }

  @override
  String get reportNoMeals => 'No meals logged.';

  @override
  String reportTypicalLine(String kcal) {
    return 'Typical day: ~$kcal kcal';
  }

  @override
  String get reportFooter => 'Logged with Chopstats';

  @override
  String get historyDayPattern => 'EEEE, MMM d';

  @override
  String garminBurnLine(String burn, String net) {
    return 'Active burn: ~$burn kcal (Garmin) · net ~$net kcal';
  }

  @override
  String garminBurnOnlyLine(String burn) {
    return 'Active burn: ~$burn kcal (Garmin)';
  }

  @override
  String get settingsRowUnits => 'Units';

  @override
  String get unitsMetric => 'Metric';

  @override
  String get unitsImperial => 'Imperial';

  @override
  String get unitsMetricDetail => 'Metric — kg · cm';

  @override
  String get unitsImperialDetail => 'Imperial — lb · in';

  @override
  String get unitsSheetTitle => 'Units';

  @override
  String get unitsFooter =>
      'How body weight and measurements are shown and entered. Food stays in grams and kcal either way.';

  @override
  String bodySince(String date) {
    return 'since $date';
  }

  @override
  String get addLeftover => 'Leftovers';

  @override
  String get addLeftoverNote => 'deduct what\'s left';

  @override
  String get leftoverTitle => 'Leftovers';

  @override
  String get leftoverPickMeal => 'Which meal are the leftovers from?';

  @override
  String get leftoverPickPhoto =>
      'Pick the photo of what\'s left over — the meal\'s calories shrink to what you ate.';

  @override
  String get leftoverShareHeader => 'How much did you eat?';

  @override
  String get leftoverOrPhoto =>
      'Or pick a photo of what\'s left, and the AI estimates it.';

  @override
  String get leftoverPhotoNeedsAi =>
      'To estimate it from a photo of what\'s left, set up AI first.';

  @override
  String get leftoverChangeMeal => 'Change';

  @override
  String get leftoverNotSame => 'This doesn\'t look like the same meal';

  @override
  String get leftoverUseAnyway => 'Use anyway';

  @override
  String get leftoverQuotaPaused =>
      'Analysis is paused: the daily quota was hit. Try the leftovers again once it resets.';

  @override
  String get leftoverResultTitle => 'Deduct leftovers?';

  @override
  String leftoverResultLine(String pct, String kcal, String now) {
    return 'Eaten ~$pct% — deducting $kcal kcal, this meal is now $now kcal.';
  }

  @override
  String leftoverDupRemoved(String kcal) {
    return 'This photo was also logged as its own $kcal kcal meal — that duplicate will be removed.';
  }

  @override
  String get leftoverApplied => 'Leftovers deducted.';

  @override
  String get leftoverFailed =>
      'Couldn\'t estimate the leftovers from that photo.';

  @override
  String get leftoverConflict =>
      'That meal changed while the leftovers were being estimated, so nothing was deducted. Try again.';

  @override
  String get leftoverNoMeals =>
      'No meals from today or yesterday to deduct from.';

  @override
  String get planTuningHeader => 'Model & thinking';

  @override
  String get planTuningFooter =>
      'Which Claude model your server uses, and how hard it thinks. Default follows the server\'s own setting. Only Claude offers this; GLM and Doubao choose their models themselves.';

  @override
  String get planModelRow => 'Model';

  @override
  String get planEffortRow => 'Thinking effort';

  @override
  String get planChoiceDefault => 'Server default';

  @override
  String get planModelOpus => 'Opus — most accurate';

  @override
  String get planModelSonnet => 'Sonnet — balanced';

  @override
  String get planModelHaiku => 'Haiku — fastest';

  @override
  String get planEffortLow => 'Low — fastest';

  @override
  String get planEffortMedium => 'Medium';

  @override
  String get planEffortHigh => 'High — most thorough';

  @override
  String get planEffortLowShort => 'Low';

  @override
  String get planEffortHighShort => 'High';

  @override
  String get planModelFable => 'Fable — frontier';

  @override
  String get activityLogged => 'Activity you logged';

  @override
  String get activityDeleteTitle => 'Delete this activity?';

  @override
  String get activityDeleteBody =>
      'Your meals and totals stay as they are. This cannot be undone.';

  @override
  String get garminIdleLine =>
      'Garmin connected · no activity recorded yet today';

  @override
  String get garminSignInLine =>
      'Garmin sign-in expired · sign in again on your server';

  @override
  String coachTitle(String kcal) {
    return 'Today: $kcal kcal';
  }

  @override
  String coachTitleYesterday(String kcal) {
    return 'Yesterday: $kcal kcal';
  }

  @override
  String get coachEmptyTitle => 'Today: no meals logged';

  @override
  String get coachEmptyTitleYesterday => 'Yesterday: no meals logged';

  @override
  String get coachEmpty =>
      'If you took photos of your meals, open Chopstats to log them.';

  @override
  String get coachEmptyLast => 'The next summary comes after your next meal.';

  @override
  String coachDayGoal(String goal) {
    return 'Your goal: $goal kcal a day';
  }

  @override
  String coachDayTypical(String typical) {
    return 'Your typical day: about $typical kcal';
  }

  @override
  String get coachPartial => 'Is a meal missing? Add it in Chopstats.';

  @override
  String get coachNoReference =>
      'After 3 days of meals, the summary also shows your typical day.';

  @override
  String coachDetail(int meals, String protein) {
    String _temp0 = intl.Intl.pluralLogic(
      meals,
      locale: localeName,
      other: '$meals meals',
      one: '1 meal',
    );
    return '$_temp0 · $protein g protein';
  }

  @override
  String get settingsRowGoal => 'Daily Calorie Goal';

  @override
  String get goalSheetTitle => 'Daily calorie goal';

  @override
  String get goalNotSet => 'Not set';

  @override
  String get goalFooter =>
      'A notification each day with what you ate, next to your goal, or to your typical day if you set none.';

  @override
  String get goalFieldLabel => 'kcal per day';

  @override
  String goalInvalid(String max) {
    return 'Enter a whole number from 1 to $max.';
  }

  @override
  String get goalClear => 'Clear goal';

  @override
  String get macroProtein => 'Protein';

  @override
  String get macroCarbs => 'Carbs';

  @override
  String get macroFat => 'Fat';

  @override
  String get macroProteinShort => 'P';

  @override
  String get macroCarbsShort => 'C';

  @override
  String get macroFatShort => 'F';

  @override
  String get editorProteinLabel => 'Protein';

  @override
  String get editorCarbsLabel => 'Carbs';

  @override
  String get editorFatLabel => 'Fat';

  @override
  String get editorGramsSuffix => 'g';

  @override
  String get editorKcalSuffix => 'kcal';

  @override
  String get editorGramsSpoken => 'grams';

  @override
  String editorFieldWithUnit(String label, String unit) {
    return '$label, $unit';
  }

  @override
  String get diagTitle => 'Test This Provider';

  @override
  String get diagIntro =>
      'Checks your AI setup step by step and names exactly what is broken: configuration, network, key, account credit, reply format, and quota. Running the test uses up to three small AI requests.';

  @override
  String get diagRunning => 'Testing…';

  @override
  String get diagRunAgain => 'Run again';

  @override
  String get diagRunChecks => 'Run the checks';

  @override
  String get diagVerdictOk =>
      'Everything works. If one photo still fails, the problem is that photo: add it again, or enter the meal yourself.';

  @override
  String diagVerdictProblems(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count problems found — their rows below say what to do.',
      one: '1 problem found — its row below says what to do.',
    );
    return '$_temp0';
  }

  @override
  String get diagStageTestRun => 'Test run';

  @override
  String get diagTestRunFailed => 'The check itself failed part-way through.';

  @override
  String get diagFixTestRun =>
      'Re-run; if it keeps failing here, the provider is answering something the app cannot parse at all.';

  @override
  String get diagStageConfiguration => 'Configuration';

  @override
  String get diagStageEndpoint => 'Endpoint reachability';

  @override
  String get diagStageAuth => 'Authentication';

  @override
  String get diagStageText => 'Text analysis';

  @override
  String get diagStagePhoto => 'Photo analysis';

  @override
  String get diagStageQuota => 'Quota';

  @override
  String get diagNoServerAddress => 'No server address is set.';

  @override
  String get diagFixEnterServer =>
      'Enter your server address in Settings, then re-run.';

  @override
  String get diagNoUploadKey => 'No server upload key is set.';

  @override
  String get diagNoApiKey => 'No API key is set for this provider.';

  @override
  String get diagFixPasteKey => 'Paste the key in Settings, then re-run.';

  @override
  String diagServerConfigured(String backend) {
    return 'Server address and upload key are set (backend: $backend).';
  }

  @override
  String diagProviderConfigured(String provider, String model) {
    return 'Provider \"$provider\" with a key and model \"$model\".';
  }

  @override
  String get diagTargetServer => 'server';

  @override
  String get diagTargetYourServer => 'your server';

  @override
  String diagEndpointAnswered(String target) {
    return 'The $target endpoint answered.';
  }

  @override
  String diagEndpointUnreachable(String target) {
    return 'Could not reach $target at all.';
  }

  @override
  String get diagFixVpn =>
      'This provider could not be reached from your network. Check the connection and try again, or switch to another provider.';

  @override
  String get diagFixServerUnreachable =>
      'Check the server address, that the server is running, and your network.';

  @override
  String get diagFixNetwork => 'Check your network connection and try again.';

  @override
  String get diagKeyAccepted => 'The provider accepted your key.';

  @override
  String get diagOutOfCredit =>
      'The key works, but the account cannot pay right now.';

  @override
  String get diagDailyQuotaUsed =>
      'The key works, but today\'s quota is used up.';

  @override
  String get diagFixTopUp =>
      'Add credit, turn on billing or raise the spending limit at the provider. On a free tier, wait for the daily limit to reset.';

  @override
  String get diagFixTopUpGlm =>
      'Add credit in the GLM console, or choose the free model glm-4.6v-flash.';

  @override
  String get diagFixTopUpConsole =>
      'Add credit in the provider\'s console, then try again.';

  @override
  String get diagRateLimited =>
      'The key works, but the provider is rate-limiting right now.';

  @override
  String get diagFixWaitRateLimit =>
      'Wait a minute and re-run; photos are kept and retried automatically meanwhile.';

  @override
  String get diagKeyNotChecked =>
      'The key could not be checked: no usable answer came from the provider.';

  @override
  String get diagKeyRejected => 'The key was not accepted.';

  @override
  String get diagFixRecopyKey =>
      'Re-copy the key from the provider console, and check that it belongs to this provider (keys are not interchangeable).';

  @override
  String get diagKeyCheckUnclear =>
      'The provider answered the key check with an error that is not about the key. The checks below show what works.';

  @override
  String diagModelNotFound(String model) {
    return 'The key works, but the model \"$model\" was not found.';
  }

  @override
  String get diagTextOk =>
      'The model answered JSON — \"Describe a meal\" and \"Fix or delete a meal\" work.';

  @override
  String get diagTextBad =>
      'The text request did not succeed (busy server, rate limit or closed usage window, timeout, or no JSON from the model).';

  @override
  String get diagTextBadDetail =>
      '\"Describe a meal\" and \"Fix or delete a meal\" may fail; photo analysis can still work.';

  @override
  String get diagFixPickModel =>
      'If this persists, pick a different model in Settings.';

  @override
  String get diagTextBadPhotoAlsoFailed =>
      '\"Describe a meal\" and \"Fix or delete a meal\" may fail. The photo request below failed too, so its reason is the likely cause of both.';

  @override
  String get diagFixTextPickModel =>
      'If photo analysis works but this keeps failing, pick a different model in Settings.';

  @override
  String get diagFixTextFollowPhoto =>
      'Follow the fix on the photo row, then run the test again.';

  @override
  String get diagPhotoOk =>
      'The model analyzed a test image and answered the meal format.';

  @override
  String get diagPhotoThoughtFood => 'It even thought the test disc was food.';

  @override
  String get diagPhotoNotFood =>
      'Verdict \"not food\" — correct for the test image.';

  @override
  String get diagPhotoTempFail =>
      'Photo analysis failed with a temporary problem.';

  @override
  String get diagPhotoLimit =>
      'Photo analysis failed: a limit has been reached.';

  @override
  String get diagPhotoPermFail =>
      'Photo analysis failed, and retrying will not fix it.';

  @override
  String get diagFixPhotoTemp =>
      'Usually a rate limit or a busy server — photos are kept and retried automatically.';

  @override
  String get diagFixPhotoPerm =>
      'Read the message above — it names the broken piece (model, format, or account).';

  @override
  String get diagQuotaPaused =>
      'Analyses are paused — the daily quota was hit.';

  @override
  String diagQuotaPausedUntil(String until) {
    return 'Paused until $until.';
  }

  @override
  String get diagFixQuota =>
      'Wait it out (photos are kept), or change the model, key or provider to resume immediately.';

  @override
  String get diagQuotaOk => 'No quota pause is active.';

  @override
  String get diagBgRunsTitle => 'Recent background scans';

  @override
  String get diagBgRunsIntro =>
      'What the last background scans did, newest first. A scan with no end time was stopped by the system part-way; its last step shows where.';

  @override
  String get diagBgRunsNone => 'No background scan has been recorded yet.';

  @override
  String get diagBgRunUnfinished => 'did not finish';

  @override
  String diagBgRunSeconds(int seconds) {
    return '$seconds s';
  }

  @override
  String diagBgRunCounts(
    int listed,
    int read,
    int processed,
    int logged,
    int later,
  ) {
    return 'Photos: $listed listed, $read read, $processed processed, $logged logged, $later left for later';
  }

  @override
  String diagBgRunAlreadyLogged(int count) {
    return 'Already checked, not read again: $count';
  }

  @override
  String diagBgRunLeftWhy(String reasons) {
    return 'Why they were left: $reasons';
  }

  @override
  String get diagBgLeftJoin => '; ';

  @override
  String diagBgLeftBusy(int count) {
    return 'the AI service was busy, or a rate limit was hit ($count)';
  }

  @override
  String diagBgLeftUnreachable(int count) {
    return 'the AI service could not be reached, or answered with an error ($count)';
  }

  @override
  String diagBgLeftDeadline(int count) {
    return 'the scan\'s time ran out before the AI service answered, or before its answer was saved ($count)';
  }

  @override
  String diagBgLeftPreparing(int count) {
    return 'the scan\'s time ran out before the photo was sent ($count)';
  }

  @override
  String diagBgLeftNotOffered(int count) {
    return 'not started, the scan\'s time was over ($count)';
  }

  @override
  String diagBgLeftOther(int count) {
    return 'another reason ($count)';
  }

  @override
  String diagBgRunKilled(String step) {
    return 'Ended by the system before it finished — last step: $step.';
  }

  @override
  String get diagBgStageBoot => 'starting';

  @override
  String get diagBgStageSettings => 'loading settings';

  @override
  String get diagBgStageScan => 'listing photos';

  @override
  String get diagBgStagePhoto => 'processing a photo';

  @override
  String get diagBgStageCheckpoint => 'saving progress';

  @override
  String get diagBgStageDone => 'finished';

  @override
  String get diagBgStopDone => 'Finished.';

  @override
  String get diagBgStopBudget =>
      'Used its time; the rest waits for the next scan.';

  @override
  String get diagBgStopPaused => 'Automatic analysis is paused.';

  @override
  String get diagBgStopNoKey => 'No API key is set.';

  @override
  String get diagBgStopWatcherOff => 'Watch Camera Roll is off.';

  @override
  String get diagBgStopNoPermission => 'No access to photos.';

  @override
  String get diagBgStopNoConsent =>
      'Not run: sharing with the AI service is stopped.';

  @override
  String diagBgStopError(String kind) {
    return 'Stopped by an error ($kind).';
  }

  @override
  String diagBgRunWatermark(String before, String after) {
    return 'Scanned up to: $before → $after';
  }

  @override
  String get diagBgRunWatermarkNone => 'none';

  @override
  String diagBgScheduleOk(String time) {
    return 'Next scan: scheduled. iOS holds the request and picks the time. Checked $time.';
  }

  @override
  String diagBgScheduleUnavailable(String time) {
    return 'Next scan: not scheduled. iOS is not taking background requests from Chopstats right now. Checked $time.';
  }

  @override
  String diagBgScheduleRefused(String code, String time) {
    return 'Next scan: not scheduled. iOS refused the request ($code). Checked $time.';
  }

  @override
  String get diagLateImportsTitle => 'Late imports (other apps, glasses)';

  @override
  String diagLateImportsSummary(int n, String time) {
    return '$n caught in 7 days · last $time';
  }

  @override
  String get diagLateImportsRescanning => 'History expired — rescanning';

  @override
  String get diagLateImportsNeedsIos16 => 'Needs iOS 16';

  @override
  String get diagGlassesTitle => 'Glasses check';

  @override
  String get diagGlassesIntro =>
      'The last 20 Meta glasses photos from the past 14 days and what happened to each. Locations are never shown.';

  @override
  String get diagGlassesNone => 'No Meta glasses photos in the past 14 days.';

  @override
  String diagGlassesSignal(String signal) {
    return 'Signal: $signal';
  }

  @override
  String get diagGlassesSignalFilename => 'filename';

  @override
  String get diagGlassesSignalAlbum => 'album';

  @override
  String get diagGlassesSignalExif => 'EXIF';

  @override
  String diagGlassesLag(String lag) {
    return 'import lag $lag';
  }

  @override
  String get diagGlassesLagUnknown => 'import lag unknown';

  @override
  String get diagGlassesGpsYes => 'GPS yes';

  @override
  String get diagGlassesGpsNo => 'GPS no';

  @override
  String diagGlassesGpsTime(String delta) {
    return 'GPS time $delta';
  }

  @override
  String diagGlassesFood(String score) {
    return 'food $score';
  }

  @override
  String get diagGlassesFoodNone => 'food —';

  @override
  String get diagGlassesOutcomeLogged => 'logged';

  @override
  String get diagGlassesOutcomeNotFood => 'not food';

  @override
  String get diagGlassesOutcomeNotFoodAi => 'not food (AI)';

  @override
  String get diagGlassesOutcomeDuplicate => 'duplicate';

  @override
  String get diagGlassesOutcomePreviewWait => 'waiting for full size';

  @override
  String get diagGlassesOutcomeExcluded => 'excluded';

  @override
  String get diagGlassesOutcomeAppWait => 'waiting for the app to open';

  @override
  String get diagGlassesOutcomeQueued => 'waiting for the next scan';

  @override
  String get diagGlassesOutcomeRetry => 'will retry';

  @override
  String get diagGlassesOutcomeFailed => 'failed';

  @override
  String get diagDurationUnderMinute => '<1 min';

  @override
  String diagDurationMinutes(int n) {
    return '$n min';
  }

  @override
  String diagDurationHours(int h, int m) {
    return '$h h $m min';
  }

  @override
  String diagDurationDays(int n) {
    return '$n d';
  }

  @override
  String get addPhotosTitle => 'Recent photos';

  @override
  String pickedPhotosMeals(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count meals logged',
      one: '1 meal logged',
    );
    return '$_temp0';
  }

  @override
  String pickedPhotosMealsEarlier(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count meals logged on earlier days',
      one: '1 meal logged on an earlier day',
    );
    return '$_temp0';
  }

  @override
  String pickedPhotosMealsSomeEarlier(int count, int earlier) {
    String _temp0 = intl.Intl.pluralLogic(
      earlier,
      locale: localeName,
      other: '$count meals logged, $earlier of them on earlier days',
      one: '$count meals logged, 1 of them on an earlier day',
    );
    return '$_temp0';
  }

  @override
  String pickedPhotosSaid(String checked, String came) {
    return '$checked $came';
  }

  @override
  String pickedPhotosLeftovers(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count with leftovers',
      one: '1 with leftovers',
    );
    return '$_temp0';
  }

  @override
  String pickedPhotosAlready(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count already logged',
      one: '1 already logged',
    );
    return '$_temp0';
  }

  @override
  String pickedPhotosNoFood(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count without food',
      one: '1 without food',
    );
    return '$_temp0';
  }

  @override
  String pickedPhotosInFlight(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count still being analyzed',
      one: '1 still being analyzed',
    );
    return '$_temp0';
  }

  @override
  String pickedPhotosFailed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count not analyzed',
      one: '1 not analyzed',
    );
    return '$_temp0';
  }

  @override
  String get addPhotoUnreadable =>
      'That photo could not be read (too large or removed).';

  @override
  String get addPhotosLoadFailed => 'Couldn\'t load your photos.';

  @override
  String photoCellLabel(int n, int total, String when) {
    return 'Photo $n of $total, $when';
  }

  @override
  String get pickedPhotoWaiting => 'Waiting';

  @override
  String get photoPermissionDenied =>
      'Chopstats isn\'t allowed to see your photos.';

  @override
  String get photoPermissionShareInstead =>
      'You can still share a photo to Chopstats from the Photos app.';

  @override
  String get openSystemSettings => 'Open system settings';

  @override
  String get outcomeSaved => 'Meal logged';

  @override
  String get resultDone => 'Done';

  @override
  String get outcomeSkipped => 'No food detected';

  @override
  String get outcomeDuplicate => 'Duplicate photo';

  @override
  String get outcomeAlreadyTracked => 'Already logged';

  @override
  String get outcomeInFlight => 'Still analyzing';

  @override
  String get outcomeFailed => 'Analysis failed';

  @override
  String get outcomeNotSetUp => 'AI isn\'t set up yet';

  @override
  String get pickedNoAiYet =>
      'Set up an AI service once, and it estimates this photo and the ones after it.';

  @override
  String get pickedNotSentYet => 'Not sent yet.';

  @override
  String get outcomeCheckServer => 'Check your server address';

  @override
  String get outcomeLeftoverApplied => 'Leftovers deducted';

  @override
  String get outcomeLogManuallyHint =>
      'If this IS food, log it yourself — the photo stays attached to the meal.';

  @override
  String get outcomeLogManuallyFailedHint =>
      'You can still log this meal yourself — the photo stays attached to it.';

  @override
  String outcomeQuotaPausedPickMsg(String time) {
    return 'Analysis is paused — the daily quota is used up (until $time), so this photo was not sent. Log this meal yourself now, or pick the photo again after that. To resume sooner, turn on billing or raise the quota for your key and run Test This Provider, or switch to another key or provider (Settings › AI Provider).';
  }

  @override
  String get outcomeQuotaPausedPickMsgNoTime =>
      'Analysis is paused — the daily quota is used up, so this photo was not sent. Log this meal yourself now, or pick the photo again later. To resume sooner, turn on billing or raise the quota for your key and run Test This Provider, or switch to another key or provider (Settings › AI Provider).';

  @override
  String get outcomeUndoLeftover => 'Not leftovers, log as a new meal';

  @override
  String get outcomeUndoLeftoverDone =>
      'Deduction undone — the earlier meal is back as it was.';

  @override
  String get outcomeUndoLeftoverStale =>
      'That meal was changed or deleted since, so it was left as it is.';

  @override
  String get okButton => 'OK';

  @override
  String get logManually => 'Log manually';

  @override
  String get describeTitle => 'Describe a meal';

  @override
  String get describeLabel => 'What did you eat?';

  @override
  String get describeHint =>
      'e.g. \"two eggs and toast with butter\"\nor \"last night: a bowl of beef noodle soup\"';

  @override
  String get describeHelp =>
      'Any language works. What you describe goes on today\'s list once it is estimated. You can change it there, its day too.';

  @override
  String get describeHelpOtherDay =>
      'Any language works. What you describe goes on the list once it is estimated. You can change it there.';

  @override
  String get describeEstimating => 'Estimating…';

  @override
  String get describeEstimate => 'Estimate and log';

  @override
  String describeOnDay(String day) {
    return 'Will be logged on $day.';
  }

  @override
  String describedForDay(String day) {
    return 'For $day';
  }

  @override
  String get describedFailed => 'Not estimated yet.';

  @override
  String get describedUnreachable =>
      'Could not reach the AI service (network or service issue). Your text is kept.';

  @override
  String get describedServerUnreachable =>
      'Could not reach your server. Your text is kept.';

  @override
  String get describedBusy => 'The AI is busy right now. Your text is kept.';

  @override
  String get describedUnusable =>
      'The AI\'s answer could not be used. Try again, or say it another way.';

  @override
  String get describedEdit => 'Edit text';

  @override
  String get describedRemove => 'Remove this description';

  @override
  String get describedRemoved => 'Description removed.';

  @override
  String get describedNotLogged => 'The meal you described wasn\'t logged.';

  @override
  String describedLoggedMany(int count, String kcal) {
    return '$count meals logged — ~$kcal kcal';
  }

  @override
  String describedLoggedManyOnDay(int count, String day, String kcal) {
    return '$count meals logged for $day — ~$kcal kcal';
  }

  @override
  String describedOneTime(String logged, String time) {
    return '$logged. Could not match the times: logged at $time.';
  }

  @override
  String get notificationsOffHint =>
      'Notifications are off — the daily summary can\'t be delivered.';

  @override
  String get notificationsAllowHint =>
      'To get the daily summary, allow notifications.';

  @override
  String outcomeSavedMsg(String summary) {
    return 'Meal logged: $summary';
  }

  @override
  String outcomeSavedOnDayMsg(String day, String summary) {
    return 'Meal logged for $day: $summary';
  }

  @override
  String outcomeLeftoverMsg(String summary) {
    return 'Leftovers deducted: $summary';
  }

  @override
  String outcomeSavedSummary(String name, String kcal) {
    return '$name — ~$kcal kcal';
  }

  @override
  String outcomeLeftoverSummary(String name, String delta, String total) {
    return '$name — −$delta kcal, now ~$total kcal';
  }

  @override
  String outcomeFailedKeptMsg(String reason) {
    return 'Photo analysis failed — kept for retry. $reason';
  }

  @override
  String outcomeFailedFinalMsg(String reason) {
    return 'Photo not logged. $reason Find the photo in Settings › Photo Coverage.';
  }

  @override
  String get backlogTruncatedWarning =>
      'Photo library backlog is very large — some older photos may need to be added manually.';

  @override
  String get outcomeNotFoodMsg => 'No food detected in this photo.';

  @override
  String get outcomeDuplicateMsg =>
      'Looks like a duplicate of a photo logged minutes ago.';

  @override
  String get outcomeAlreadyTrackedMsg => 'This photo was already logged.';

  @override
  String get outcomeInFlightMsg =>
      'This photo is still being analyzed — check back in a moment.';

  @override
  String get errNoApiKey =>
      'No API key is set for this provider — add one in Settings.';

  @override
  String get errNoServerKey =>
      'No server address or upload key is set — add them in Settings.';

  @override
  String get errBadServerAddress =>
      'The server address in Settings is not a valid web address — check it for typos.';

  @override
  String get errRejectedKey =>
      'The provider rejected the API key. Check the key in Settings.';

  @override
  String get errKeyUnsendable =>
      'The API key in Settings has a character that can\'t be sent — copy the key again.';

  @override
  String get errRateLimited =>
      'The provider is rate-limiting right now — the photo is kept and retried later.';

  @override
  String get errQuotaPaused =>
      'Analysis is paused: the daily quota was hit. The photo is kept and retried later.';

  @override
  String get errNetwork =>
      'Could not reach the provider (network or service issue). The photo is kept and retried later.';

  @override
  String get errBadModel =>
      'The provider rejected the model — check the model name in Settings.';

  @override
  String get errBadModelDoubao =>
      'Doubao cannot find this model — Ark needs the exact versioned ID from its model list, and the model must be activated in the Volcengine console.';

  @override
  String get errModelNotActivatedDoubao =>
      'The key is fine, but this Doubao model is not activated yet. Activate it on the model activation page of the Volcengine console.';

  @override
  String errRequestFailed(String code) {
    return 'The AI service could not handle this request (HTTP $code). If this happens every time, choose another model in Settings › AI Provider.';
  }

  @override
  String get errBadModelQwen =>
      'The key is fine, but Alibaba Cloud does not let it use this model. In the Model Studio console, check that the service is activated and that this key has access to the model, or choose another model in Settings.';

  @override
  String get errBadModelOpenRouter =>
      'OpenRouter cannot find this model — use the full slug from openrouter.ai/models (vendor/model) and pick a model that accepts images.';

  @override
  String get errBilling =>
      'The provider account is out of credit or at a spending limit. Add credit or raise the limit in the provider\'s console, then you can analyze this photo again.';

  @override
  String get errBillingText =>
      'The provider account is out of credit or at a spending limit. Add credit or raise the limit in the provider\'s console.';

  @override
  String get errBillingQwen =>
      'Your Alibaba Cloud balance or free tokens are used up. Add credit in the Alibaba Cloud console. If Model Studio is set to stop when the free amount is used up, turn that off. Then you can analyze this photo again.';

  @override
  String get errBillingQwenText =>
      'Your Alibaba Cloud balance or free tokens are used up. Add credit in the Alibaba Cloud console. If Model Studio is set to stop when the free amount is used up, turn that off and try again.';

  @override
  String errQuotaPausedText(String time) {
    return 'Gemini\'s daily limit was reached, so requests are paused until $time. To go on now, change the model, key or provider in Settings.';
  }

  @override
  String get errBadResponse => 'The AI\'s answer could not be used.';

  @override
  String get errAnswerCutOff =>
      'The AI\'s answer was too long and was cut off. Try fewer foods at a time.';

  @override
  String get errDeclinedText =>
      'The provider declined to answer. Try other words.';

  @override
  String get errBadPhoto => 'This photo could not be read.';

  @override
  String get errLeftoverUnsure =>
      'This photo looks like the leftovers of an earlier meal, but the AI wasn\'t sure which one, so nothing was logged or deducted. Use Leftovers to deduct them.';

  @override
  String get errServerBusy =>
      'Your server is busy with another analysis — the photo is kept and retried later.';

  @override
  String get mealCardAutoTitle => '🍽️ Meal logged automatically';

  @override
  String mealCardSavedTitle(String kcal) {
    return '🍽️ Logged ~$kcal kcal';
  }

  @override
  String mealCardPhotoTaken(String time) {
    return 'Photo taken: $time';
  }

  @override
  String get mealCardLeftoverTitle => '🍽️ Leftovers deducted';

  @override
  String get notificationChannelName => 'Daily summary';

  @override
  String get notificationChannelDescription =>
      'Your calorie summary, at the time you set';

  @override
  String get dayLoadFailed => 'Couldn\'t load this day\'s meals.';

  @override
  String get todayLoadFailed => 'Couldn\'t load today\'s meals.';

  @override
  String todayScanChecking(int current, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: 'Checking photos: $current of $total',
      one: 'Checking 1 photo',
    );
    return '$_temp0';
  }

  @override
  String get todayScanKeepOpen => 'Keep Chopstats open.';

  @override
  String get todayScanCheckingLabel => 'Checking photos. Keep Chopstats open.';

  @override
  String todayScanCheckingValue(int current, int total) {
    return '$current of $total';
  }

  @override
  String get todayRestoring => 'Restoring your meals from iCloud…';

  @override
  String todayRestoringPictures(int done, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total months',
      one: '1 month',
    );
    return 'Your meals are back. Restoring pictures: $done of $_temp0';
  }

  @override
  String get todayRestoringPicturesLabel =>
      'Your meals are back. Restoring pictures. Keep Chopstats open.';

  @override
  String todayScanDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos checked.',
      one: '1 photo checked.',
    );
    return '$_temp0';
  }

  @override
  String todayScanWaiting(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos are not checked yet.',
      one: '1 photo is not checked yet.',
    );
    return '$_temp0';
  }

  @override
  String todayScanWaitingReason(int count, String reason) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos are not checked yet ($reason).',
      one: '1 photo is not checked yet ($reason).',
    );
    return '$_temp0';
  }

  @override
  String todayScanPausedKey(String time) {
    return 'The AI service rejected your API key. Your photos are kept and are logged once a key works. Next try: $time.';
  }

  @override
  String todayScanPausedLimit(String time) {
    return 'Today\'s limit of your AI service is used up. Your photos are kept. Next try: $time.';
  }

  @override
  String todayScanUnchecked(int count, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Up to $count photos taken before $date are not checked yet.',
      one: '1 photo taken before $date is not checked yet.',
    );
    return '$_temp0';
  }

  @override
  String scanLoggedSomeEarlier(int count, int earlier) {
    String _temp0 = intl.Intl.pluralLogic(
      earlier,
      locale: localeName,
      other: '$count meals logged, $earlier of them on earlier days.',
      one: '$count meals logged, 1 of them on an earlier day.',
    );
    return '$_temp0';
  }

  @override
  String scanLoggedEarlier(int count) {
    return '$count meals logged on earlier days.';
  }

  @override
  String get historyLoadFailed => 'Couldn\'t load your history.';

  @override
  String get dayNoMeals => 'No meals logged';

  @override
  String get dayEmpty => 'Tap + to add a meal.';

  @override
  String get dayAddMealTooltip => 'Add a meal to this day';

  @override
  String get dayBefore => 'Day before';

  @override
  String get dayAfter => 'Day after';

  @override
  String mealMovedToDay(String day) {
    return 'Moved to $day.';
  }

  @override
  String get notFoodTag => 'not food';

  @override
  String get correctedBadge => 'Corrected';

  @override
  String get captureMetaGlasses => 'Meta glasses';

  @override
  String get fixRequestFailed => 'That request failed.';

  @override
  String get fixTitle => 'Fix a meal';

  @override
  String get fixIntro =>
      'Say what to change or delete — describe the meal however you like (\"the noodles\", \"breakfast\", \"the 600 kcal one\"), in any language. To move a meal to another day or time, tap it on Today or in History and change its date or time.';

  @override
  String get fixPickHeader => 'Tap a meal to change or delete it';

  @override
  String get fixOlderNote => 'Older meals are in History.';

  @override
  String get fixSayHeader => 'Or write what to change, and the AI does it';

  @override
  String get fixNamingTip =>
      'This works for meals from the last 7 days. Naming the food is safest.';

  @override
  String get fixLabel => 'What should change?';

  @override
  String get fixHint =>
      'e.g. \"the noodles were roast duck rice\"\nor \"delete the coffee I just logged\"';

  @override
  String get working => 'Working…';

  @override
  String get fixApply => 'Apply the fix';

  @override
  String get fixAppliedHeader => 'Applied this session';

  @override
  String get editorSaveConflict =>
      'This meal was just updated — please review.';

  @override
  String get editorSaveFailed => 'Couldn\'t save this meal. Try again.';

  @override
  String get editorPhotoAlreadyLogged =>
      'This photo was already logged — your numbers were not saved; open that meal from Today to edit it.';

  @override
  String get editorDeleteFailed => 'Couldn\'t delete this meal. Try again.';

  @override
  String get editorDeleteTitle => 'Delete this meal?';

  @override
  String get editorDeleteBody =>
      'It will be removed from your history and totals. This cannot be undone.';

  @override
  String get editorTitleAdd => 'Add meal';

  @override
  String get editorTitleEdit => 'Edit meal';

  @override
  String get editorDeleteTooltip => 'Delete meal';

  @override
  String get editorDescriptionLabel => 'What was it?';

  @override
  String get mealPhotoLabel => 'Photo of this meal';

  @override
  String get mealPhotoSmallOnly =>
      'Only the small copy saved with this meal is available.';

  @override
  String get editorTotalsHeader => 'Totals';

  @override
  String get editorCaloriesLabel => 'Calories';

  @override
  String get editorItemsHeader => 'Items';

  @override
  String get editorTotalsDerivedHint => 'Totals follow these items';

  @override
  String editorFoodsApart(String sum, String total) {
    return 'These items add up to $sum, not $total.';
  }

  @override
  String editorFoodsApartUse(String sum) {
    return 'Use $sum';
  }

  @override
  String get editorAddItem => 'Add item';

  @override
  String editorSimilarPhotos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '+$count similar photos, not counted',
      one: '+1 similar photo, not counted',
    );
    return '$_temp0';
  }

  @override
  String get editorSimilarLogSeparately => 'Log as a separate meal';

  @override
  String get editorAdd => 'Add';

  @override
  String get editorItemLabel => 'Item';

  @override
  String get editorPortionLabel => 'Portion';

  @override
  String editorItemShowMacros(String item) {
    return 'Show protein, carbs and fat for $item';
  }

  @override
  String editorItemHideMacros(String item) {
    return 'Hide protein, carbs and fat for $item';
  }

  @override
  String editorItemShowMacrosNth(int n) {
    return 'Show protein, carbs and fat for item $n';
  }

  @override
  String editorItemHideMacrosNth(int n) {
    return 'Hide protein, carbs and fat for item $n';
  }

  @override
  String editorErrNotNumber(String label) {
    return '$label must be a number.';
  }

  @override
  String editorErrNegative(String label) {
    return '$label cannot be negative.';
  }

  @override
  String editorErrTooLarge(String label, String max) {
    return '$label looks too large (max $max).';
  }

  @override
  String editorErrPortionZero(String label) {
    return '$label cannot be 0. If you didn\'t eat it, remove the item.';
  }

  @override
  String editorErrDescTooLong(String max) {
    return 'Description is too long (max $max).';
  }

  @override
  String get editorErrDate => 'Date must be a real YYYY-MM-DD date.';

  @override
  String get editorErrTime => 'Time must look like 07:30 PM.';

  @override
  String editorErrTooManyItems(String max) {
    return 'Too many items (max $max).';
  }

  @override
  String editorErrsNeedFixing(int count) {
    return '$count things need fixing — see the top.';
  }

  @override
  String get editorFieldCalories => 'Calories';

  @override
  String editorItemFieldCalories(int n) {
    return 'Item $n calories';
  }

  @override
  String editorItemFieldProtein(int n) {
    return 'Item $n protein';
  }

  @override
  String editorItemFieldCarbs(int n) {
    return 'Item $n carbs';
  }

  @override
  String editorItemFieldFat(int n) {
    return 'Item $n fat';
  }

  @override
  String editorItemFieldPortion(int n) {
    return 'Item $n portion';
  }

  @override
  String get editorItemKcalLabel => 'kcal';

  @override
  String get covPermissionRequired =>
      'Photo permission is required for the check.';

  @override
  String get covCheckFailed => 'Couldn\'t check your photos. Try again.';

  @override
  String get covNoAnalysis =>
      'The AI can\'t be used right now. Finish its setup in Settings › AI Provider, or wait until the daily limit resets.';

  @override
  String covBulkTitle(String verb, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos',
      one: '1 photo',
    );
    return '$verb $_temp0?';
  }

  @override
  String covBulkBody(int minutes, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      minutes,
      locale: localeName,
      other: '$minutes minutes',
      one: '1 minute',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count AI requests',
      one: '1 AI request',
    );
    return 'Each photo is analyzed separately, one after another — expect roughly $_temp0 and $_temp1. You can leave this screen; the work continues.';
  }

  @override
  String get covPhotoUnreadable => 'That photo is no longer readable.';

  @override
  String get covTitle => 'Photo Coverage';

  @override
  String covIntro(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: 'day',
    );
    return 'Checks every photo of the last $_temp0 against your log. The check itself sends nothing to the AI.';
  }

  @override
  String get covChecking => 'Checking…';

  @override
  String get covRun => 'Run check';

  @override
  String covNeverScanned(int count) {
    return 'Never scanned ($count)';
  }

  @override
  String get covLogAll => 'Log all';

  @override
  String covLogPicked(int count) {
    return 'Log $count';
  }

  @override
  String get covMissingHelp =>
      'Tap the photos that show a meal to log only those. Each photo is one AI request.';

  @override
  String covMoreLogAll(int count) {
    return '…and $count more — \"Log all\" still covers every one.';
  }

  @override
  String covJudgedNotFood(int count) {
    return 'Judged \"not food\" ($count)';
  }

  @override
  String get covAnalyzeAgain => 'Analyze again';

  @override
  String covAnalyzePicked(int count) {
    return 'Analyze $count again';
  }

  @override
  String get covEnterYourself => 'Enter it yourself';

  @override
  String get covNotFoodHelp =>
      'The AI saw no food in these photos. \"Analyze again\" asks it about all of them. If one was a meal, tap that photo to ask about it alone, or its pencil to enter it yourself.';

  @override
  String covFailedEarlier(int count) {
    return 'Failed earlier ($count)';
  }

  @override
  String get covRetryAll => 'Retry all';

  @override
  String covRetryPicked(int count) {
    return 'Retry $count';
  }

  @override
  String get covFailedHelp =>
      '\"Retry all\" asks the AI again (the same error often comes back). Tap photos to retry only those, or a pencil to enter that one yourself.';

  @override
  String covMoreRetryAll(int count) {
    return '…and $count more — \"Retry all\" still covers every one.';
  }

  @override
  String covAllAccounted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'All $count photos are accounted for.',
      one: 'The 1 photo is accounted for.',
      zero: 'No photos to check in this window.',
    );
    return '$_temp0';
  }

  @override
  String covSummary(int scanned, int missing) {
    String _temp0 = intl.Intl.pluralLogic(
      scanned,
      locale: localeName,
      other: '$scanned photos checked',
      one: '1 photo checked',
    );
    return '$_temp0 — $missing never scanned.';
  }

  @override
  String get covLimitedAccess =>
      'Note: the app has limited photo access, so only the selected photos can be checked. Grant full access in system settings for a complete answer.';

  @override
  String get covTruncated =>
      'There are more than 2,000 photos in these days, so the oldest were not checked. Choose fewer days for a complete check.';

  @override
  String get covVerbLog => 'Log';

  @override
  String get covVerbRetry => 'Retry';

  @override
  String get covProgLogging => 'Logging';

  @override
  String get covProgReanalyzing => 'Re-analyzing';

  @override
  String get covProgRetrying => 'Retrying';

  @override
  String covStopped(String label, int attempted, int total, int remaining) {
    String _temp0 = intl.Intl.pluralLogic(
      remaining,
      locale: localeName,
      other: '$remaining photos were',
      one: '1 photo was',
    );
    return '$label stopped after $attempted of $total: analysis is unavailable right now (quota pause or missing key). The remaining $_temp0 not touched — run this again later.';
  }

  @override
  String covStoppedBecause(
    String label,
    int attempted,
    int total,
    String reason,
    int remaining,
  ) {
    String _temp0 = intl.Intl.pluralLogic(
      remaining,
      locale: localeName,
      other: '$remaining photos were',
      one: '1 photo was',
    );
    return '$label stopped after $attempted of $total: $reason The remaining $_temp0 not touched — run this again later.';
  }

  @override
  String covStoppedLast(String label, int attempted, int total, String reason) {
    return '$label stopped after $attempted of $total: $reason';
  }

  @override
  String covStoppedNoRetry(
    String label,
    int attempted,
    int total,
    String reason,
  ) {
    return '$label stopped after $attempted of $total ($reason). Watch Camera Roll is off, so nothing is retried automatically — run this again later.';
  }

  @override
  String covStoppedNoRetryHttps(
    String label,
    int attempted,
    int total,
    String problem,
  ) {
    String _temp0 = intl.Intl.selectLogic(problem, {
      'certificate':
          'the server\'s https certificate could not be verified (it may have expired or not be from an authority the phone trusts, or the phone\'s date may be wrong)',
      'other':
          'no https answer came from the server (the address may lead to its http port, or a Wi-Fi sign-in page may be answering)',
    });
    return '$label stopped after $attempted of $total: $_temp0. Watch Camera Roll is off, so nothing is retried automatically — run this again once that is fixed.';
  }

  @override
  String covSummaryFailed(int scanned, int failed) {
    String _temp0 = intl.Intl.pluralLogic(
      scanned,
      locale: localeName,
      other: '$scanned photos checked',
      one: '1 photo checked',
    );
    String _temp1 = intl.Intl.pluralLogic(
      failed,
      locale: localeName,
      other: '$failed failed',
      one: '1 failed',
    );
    return '$_temp0 — $_temp1: retry, or enter it yourself below.';
  }

  @override
  String covMoreNotFood(int count) {
    return '…and $count more.';
  }

  @override
  String covShowMore(int count) {
    return 'Show $count more';
  }

  @override
  String covLogged(int count) {
    return 'Logged ($count)';
  }

  @override
  String get covShowLogged => 'Show logged photos';

  @override
  String covDone(String label, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos',
      one: '1 photo',
    );
    return '$label done ($_temp0).';
  }

  @override
  String covDoneNoFood(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'The AI saw no food in those $count photos, so nothing was logged.',
      one: 'The AI saw no food in that photo, so nothing was logged.',
    );
    return '$_temp0';
  }

  @override
  String covDoneSomeNoFood(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos showed no food.',
      one: '1 photo showed no food.',
    );
    return '$_temp0';
  }

  @override
  String covDoneFailures(String label, int failures, int count) {
    return '$label done — $failures of $count could not be processed (kept in the Failed earlier list for retry).';
  }

  @override
  String covDaysShort(int days) {
    return '$days d';
  }

  @override
  String covLoggedAsMeals(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count logged as meals',
      one: '1 logged as a meal',
    );
    return '$_temp0';
  }

  @override
  String covNotFoodCount(int count) {
    return '$count not food';
  }

  @override
  String covLeftoverCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count leftover photos (deducted from their meal)',
      one: '1 leftover photo (deducted from its meal)',
    );
    return '$_temp0';
  }

  @override
  String covFailedCount(int count) {
    return '$count failed';
  }

  @override
  String covDeletedCount(int count) {
    return '$count deleted by you';
  }

  @override
  String covInFlightCount(int count) {
    return '$count in progress';
  }

  @override
  String covUnreadableCount(int count) {
    return '$count unreadable';
  }

  @override
  String covTooLargeCount(int count) {
    return '$count too large to analyze';
  }

  @override
  String covGlassesOffCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Meta glasses photos (switched off in Settings › Photos)',
      one: '1 Meta glasses photo (switched off in Settings › Photos)',
    );
    return '$_temp0';
  }

  @override
  String get macroNoBreakdown => 'No macro breakdown recorded.';

  @override
  String get setupLinkTitle => 'Set up server from this link?';

  @override
  String setupLinkBody(String server, String backend, String keyTail) {
    return 'Server: $server\nAI: $backend\nUpload key: ••••$keyTail\n\nYour meal photos will be sent to this server for analysis. Confirm only if it is yours.';
  }

  @override
  String setupLinkReplacesAi(String provider) {
    return 'This replaces $provider, which you use now. Its key stays saved.';
  }

  @override
  String setupLinkReplacesServer(String host) {
    return 'This replaces your server, $host, and its upload key.';
  }

  @override
  String get setupLinkAnother =>
      'Another setup link came in. This question is about the first one. To use the other, cancel and open it again.';

  @override
  String get setupLinkConfirm => 'Use this server';

  @override
  String get setupLinkDone =>
      'Server configured — your server will analyze the photos.';

  @override
  String get setupLinkInvalid => 'That setup link is not valid.';

  @override
  String setupLinkSharing(String company) {
    return 'The server passes your photos, dietary profile, meal descriptions, recent meals and a note you send in Edit meal (with that meal) to $company. Confirming allows that; you can stop it in Settings.';
  }

  @override
  String get serverLoginRow => 'Server Claude sign-in';

  @override
  String get serverLoginOk => 'Signed in ✓';

  @override
  String get serverLoginMissing => 'Not signed in';

  @override
  String get serverLoginUnknown => 'Could not check';

  @override
  String get serverLoginChecking => 'Checking…';

  @override
  String get serverLoginFooter =>
      'Signed in: nothing to connect. Not signed in: use Connect Claude below. Could not check: the server is unreachable or rejected the key.';

  @override
  String get errServerFailed =>
      'Your server could not analyze this photo this time — it is kept and retried later.';

  @override
  String get errServerSignIn =>
      'Your server\'s Claude sign-in is no longer accepted. The photo is kept. Connect Claude again in Settings › AI Provider › Your own server.';

  @override
  String get errServerSignInText =>
      'Your server\'s Claude sign-in is no longer accepted. Connect Claude again in Settings › AI Provider › Your own server.';

  @override
  String get errServerPlanEndedPhoto =>
      'Your server can\'t use its Claude plan. The photo is kept. The plan may have ended, or a payment is past due: check it on claude.ai.';

  @override
  String get errServerPlanEnded =>
      'Your server can\'t use its Claude plan. The plan may have ended, or a payment is past due. Check it on claude.ai, then try again.';

  @override
  String errServerPlanLimit(String time) {
    return 'Your server\'s Claude plan has reached its limit until $time. The photo is kept and retried after that.';
  }

  @override
  String errServerPlanLimitText(String time) {
    return 'Your server\'s Claude plan has reached its limit until $time. Try again then.';
  }

  @override
  String errServerModelLimit(String time) {
    return 'The Claude model your server uses has reached its limit until $time. The photo is kept and retried after that. To go on now, choose another model in Settings › AI Provider › Your own server › Model.';
  }

  @override
  String errServerModelLimitText(String time) {
    return 'The Claude model your server uses has reached its limit until $time. Try again then, or choose another model in Settings › AI Provider › Your own server › Model.';
  }

  @override
  String errServerFailedFinal(String reason) {
    return 'Your server could not analyze this photo: $reason. You can retry it from Settings › Photo Coverage.';
  }

  @override
  String get serverReasonNoResult => 'the AI\'s answer was unusable';

  @override
  String errServerModelRefused(String reason) {
    return 'Your server cannot use the selected model: $reason — choose another model in Settings › AI Provider › Your own server › Model.';
  }

  @override
  String nlServerModelRefused(String reason) {
    return '❌ Your server cannot use the selected model: $reason — choose another model in Settings › AI Provider › Your own server › Model.';
  }

  @override
  String outcomeRetryLaterMsg(String reason) {
    return 'This photo was not analyzed this time ($reason) — tap Retry, or pick it again later.';
  }

  @override
  String outcomeShareRetryMsg(String reason) {
    return 'The shared photo was not analyzed this time ($reason) — share it again later.';
  }

  @override
  String outcomePickRetryMsg(String reason) {
    return 'This photo was not analyzed ($reason) — pick it again later.';
  }

  @override
  String pickedNotYetMsg(String reason) {
    return 'Not analyzed yet ($reason).';
  }

  @override
  String outcomePickWaitsMsg(String line, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'The $count photos wait on Today.',
      one: 'The photo waits on Today.',
    );
    return '$line $_temp0';
  }

  @override
  String pickedPhotosNotSent(String line, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'The $count photos picked after it were not sent.',
      one: 'The photo picked after it was not sent.',
    );
    return '$line $_temp0';
  }

  @override
  String outcomeShareFixAddressMsg(String reason) {
    return 'The shared photo was not analyzed. $reason Then share it again.';
  }

  @override
  String get reasonRateLimited => 'the provider is rate-limiting';

  @override
  String get reasonQuotaPaused => 'the daily quota was hit';

  @override
  String get reasonBilling =>
      'the provider account needs credit or a higher spending limit';

  @override
  String get reasonNetwork => 'network or service issue';

  @override
  String get reasonServerBusy => 'your server is busy with another analysis';

  @override
  String get reasonServerSignIn =>
      'your server\'s Claude sign-in is no longer accepted';

  @override
  String get reasonServerPlanEnded =>
      'your server\'s Claude plan may have ended, or a payment is past due';

  @override
  String get reasonServerPlanLimit =>
      'your server\'s Claude plan has reached its limit';

  @override
  String get reasonServerModelLimit =>
      'the Claude model your server uses has reached its limit';

  @override
  String get reasonServerFailed => 'your server could not analyze it';

  @override
  String get reasonLeftoverConflict =>
      'the meal it belongs to changed meanwhile';

  @override
  String get reasonNoApiKey => 'no API key is set';

  @override
  String get reasonNoServerKey => 'no server address or upload key is set';

  @override
  String get reasonNotAllowed =>
      'this AI service is not allowed to receive your photos';

  @override
  String get errNotAllowed =>
      'Nothing was sent: this AI service is not allowed to receive your photos. Chopstats asks first the next time you add one.';

  @override
  String errRegionBlocked(String provider) {
    return '$provider is not available from your current network region. Check that the provider serves your region, or choose another provider.';
  }

  @override
  String get errContentBlocked =>
      'The provider declined to analyze this photo — you can log it manually.';

  @override
  String get errProjectBlocked =>
      'The key is fine, but Google does not let this project use the API. Verify it or turn on billing in AI Studio, or enable the API in Google Cloud; a new key in the same project does not help.';

  @override
  String reasonRegionBlocked(String provider) {
    return '$provider is not available from this network region';
  }

  @override
  String diagFixVpnRegion(String provider) {
    return 'Use $provider from a region it serves, or choose another provider.';
  }

  @override
  String get regionProviderFallback => 'This AI service';

  @override
  String errServerRejected(String code) {
    return 'Your server rejected this request ($code). Update the app and the server to matching versions, then retry from Settings › Photo Coverage.';
  }

  @override
  String get watcherPermissionDenied =>
      'Chopstats needs access to your photos to log them automatically.';

  @override
  String get watcherOnQuotaPaused =>
      'Watch Camera Roll is on, but the AI\'s daily limit is used up. New photos wait until it resets.';

  @override
  String get watcherOnNoKey =>
      'Watch Camera Roll is on, but nothing is logged until AI Provider above is set up.';

  @override
  String autoScanPausedKey(String time) {
    return 'Watch Camera Roll is paused: the AI service rejected the API key. Photos are kept — changing the key in AI Provider, or a passing Test This Provider, resumes it now (next try: $time).';
  }

  @override
  String autoScanPausedServerKey(String time) {
    return 'Watch Camera Roll is paused: your server did not accept the upload key. Photos are kept — changing the key in AI Provider, or a passing Test This Provider, resumes it now (next try: $time).';
  }

  @override
  String autoScanPausedModelMissing(String time) {
    return 'Watch Camera Roll is paused: the selected model cannot be used. Photos are kept — choosing another model in AI Provider, or a passing Test This Provider, resumes it now (next try: $time).';
  }

  @override
  String autoScanPausedKeyUnsendable(String time) {
    return 'Watch Camera Roll is paused: the saved key has a character that can\'t be sent, so nothing was sent with it. Photos are kept — copying the key again into AI Provider resumes it now (next try: $time).';
  }

  @override
  String autoScanPausedRegion(String provider, String time) {
    return 'Watch Camera Roll is paused: $provider is not available from this network region. Photos are kept — once it is reachable again, Test This Provider or add one photo via Log › From recent photos to resume now (next try: $time).';
  }

  @override
  String autoScanPausedBilling(String provider, String time) {
    return 'Watch Camera Roll is paused: the $provider account is out of credit or at a spending limit. Photos are kept — once you add credit or raise the limit, a passing Test This Provider or one photo added via Log › From recent photos resumes it now (next try: $time).';
  }

  @override
  String autoScanPausedAccount(String provider, String time) {
    return 'Watch Camera Roll is paused: the key is fine, but $provider does not let your account use the service yet. Photos are kept — once that is settled in the provider\'s console, a passing Test This Provider or one photo added via Log › From recent photos resumes it now (next try: $time).';
  }

  @override
  String get autoScanNoticeKey =>
      'The AI service rejected your API key. Change it in Settings › AI Provider. Your photos are kept.';

  @override
  String get autoScanNoticeServerKey =>
      'Your server did not accept the upload key. Check it in Settings › AI Provider. Your photos are kept.';

  @override
  String get autoScanNoticeKeyUnsendable =>
      'Your saved API key has a character that can\'t be sent. Paste the key again in Settings › AI Provider. Your photos are kept.';

  @override
  String autoScanNoticeRegion(String provider) {
    return '$provider is not available from this network. Once it is, run Test This Provider in Settings › AI Provider. Your photos are kept.';
  }

  @override
  String autoScanNoticeBilling(String provider) {
    return 'Your $provider account is out of credit or at its limit. Add credit or raise the limit on the provider\'s website. Your photos are kept.';
  }

  @override
  String autoScanNoticeAccount(String provider) {
    return '$provider does not let your account use the service yet. Sign in on the provider\'s website to see why. Your photos are kept.';
  }

  @override
  String get autoScanNoticeModel =>
      'The selected model can\'t be used. Choose another in Settings › AI Provider. Your photos are kept.';

  @override
  String get autoScanNoticeServer =>
      'Your server can\'t run its AI. Your photos are kept and are logged once it can again.';

  @override
  String get autoScanNoticeProfile =>
      'Your dietary profile is too long for your server. Shorten it in Settings › Dietary Profile. Your photos are kept.';

  @override
  String get autoScanPausedTitle => 'Automatic logging is paused';

  @override
  String get watcherLimitedAccess =>
      'Only selected photos are shared, so new food photos won\'t be seen automatically. Allow access to all photos for automatic logging.';

  @override
  String get watcherLimitedFooter =>
      'Chopstats can\'t see all your photos, so new photos are not logged automatically.';

  @override
  String get fixAction => 'Fix';

  @override
  String get importDialogTitle => 'Import exported data';

  @override
  String get importDialogBody =>
      'Choose an exported file, or paste its contents. New meals are added, and meals already on this phone stay. If you corrected a meal in the file but not on this phone, your corrected numbers are used.';

  @override
  String get importAction => 'Import';

  @override
  String get importNothingNew =>
      'Nothing new to import — everything in that file is already here.';

  @override
  String importDoneParts(String parts) {
    return 'Imported $parts.';
  }

  @override
  String importPartMeals(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString meals',
      one: '1 meal',
    );
    return '$_temp0';
  }

  @override
  String importPartPictures(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString pictures',
      one: '1 picture',
    );
    return '$_temp0';
  }

  @override
  String importPartWeights(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString weigh-ins',
      one: '1 weigh-in',
    );
    return '$_temp0';
  }

  @override
  String importPartMeasurements(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString days',
      one: '1 day',
    );
    return 'body measurements for $_temp0';
  }

  @override
  String importPartWorkouts(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString workouts',
      one: '1 workout',
    );
    return '$_temp0';
  }

  @override
  String importPartActivities(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString activities',
      one: '1 activity',
    );
    return '$_temp0';
  }

  @override
  String importPartsComma(String first, String next) {
    return '$first, $next';
  }

  @override
  String importPartsAnd(String first, String last) {
    return '$first and $last';
  }

  @override
  String importMealsKept(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString meals were',
      one: '1 meal was',
    );
    return '$_temp0 already on this phone.';
  }

  @override
  String importMealsCorrected(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString meals on this phone now have',
      one: '1 meal on this phone now has',
    );
    return '$_temp0 your corrected numbers.';
  }

  @override
  String importMealsDiffer(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$countString meals have different numbers in the file. This phone\'s numbers were kept.',
      one:
          '1 meal has different numbers in the file. This phone\'s numbers were kept.',
    );
    return '$_temp0';
  }

  @override
  String importRefused(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString records in the file could not be read and were',
      one: '1 record in the file could not be read and was',
    );
    return '$_temp0 not imported. If the file is from a newer version of the app, update the app on this phone and import it again.';
  }

  @override
  String get importRunning => 'Importing… Keep Chopstats open.';

  @override
  String get importFailed => 'Import failed. Try again.';

  @override
  String get exportFailed => 'Export failed. Try again.';

  @override
  String get exportShareSubject => 'Chopstats data export';

  @override
  String get importErrNotJson =>
      'Chopstats can\'t read this. Choose the file that Export Data saved; if you pasted it, paste all of it.';

  @override
  String get importErrNotExport => 'That file is not a Chopstats export.';

  @override
  String get importErrDamaged =>
      'This export is damaged. Make a new one with Export Data, then import that.';

  @override
  String get importFromClipboard => 'Import from clipboard';

  @override
  String get importFieldHint => 'Or paste a small export here';

  @override
  String importClipboardRead(String size) {
    return 'Read $size from the clipboard';
  }

  @override
  String get importClipboardEmpty =>
      'No text came from the clipboard. Copy the export and try again. If your phone asks, allow the paste.';

  @override
  String get nlSomethingWrong =>
      '❌ Something went wrong handling that message. Please try again.';

  @override
  String get nlMissingServer =>
      '❌ No server is configured — set your server address and upload key in Settings first.';

  @override
  String nlMissingKey(String provider) {
    return '❌ No $provider API key yet — add one in Settings to use text logging.';
  }

  @override
  String get nlTypeFirst => 'Type what you ate first.';

  @override
  String get nlErrorContactingAi => '❌ Error contacting AI. Please try again.';

  @override
  String get nlNoFoodDetected =>
      '🚫 I couldn\'t detect food in that description.';

  @override
  String get nlInvalidMealIndex =>
      '❌ I couldn\'t tell which meal you mean. Name the food, for example \"the noodles\".';

  @override
  String get nlCorrectedMeal => '✏️ Meal corrected!';

  @override
  String nlKcalChange(String oldKcal, String newKcal, String diff) {
    return '🔥 $oldKcal → $newKcal ($diff)';
  }

  @override
  String nlDeleteAsk(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count meals',
      one: '1 meal',
    );
    return '🗑️ Delete $_temp0?';
  }

  @override
  String get nlDeleteCancelled => '👍 Cancelled — nothing was deleted.';

  @override
  String nlDeletedMeals(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count meals',
      one: '1 meal',
    );
    return '🗑️ Deleted $_temp0:';
  }

  @override
  String get nlAddedManualMeal => '✅ Added new manual meal:';

  @override
  String nlMealLabel(String desc, String date, String time, String kcal) {
    return '$desc ($date $time, ~$kcal)';
  }

  @override
  String get nlUnnamedMeal => 'Unnamed meal';

  @override
  String nlResultItem(String name, String kcal) {
    return '  • $name: ~$kcal';
  }

  @override
  String nlThisMeal(String kcal) {
    return '📊 This meal: ~$kcal';
  }

  @override
  String nlMacroAmount(String label, String grams) {
    return '$label: ${grams}g';
  }

  @override
  String nlItemSumMismatch(String itemSum, String total) {
    return '⚠️ Item calories sum to ~$itemSum but the meal total is ~$total — if this looks wrong, open the meal on Today to fix it.';
  }

  @override
  String nlQuotaPaused(String until, String remaining) {
    return '⏸️ Gemini is paused right now.\n\nGemini daily free-tier quota is paused until $until (about $remaining remaining).\n\nText corrections and manual meal parsing need Gemini too, so I did not send this request.\n\nTo go on now, choose another model or provider in Settings › AI Provider.';
  }

  @override
  String nlPauseRemaining(
    String unit,
    String hours,
    String minutes,
    String seconds,
  ) {
    String _temp0 = intl.Intl.selectLogic(unit, {
      'seconds': '${seconds}s',
      'minutes': '${minutes}m',
      'other': '${hours}h${minutes}m',
    });
    return '$_temp0';
  }

  @override
  String get nlNoActions =>
      '❌ I couldn\'t work out what to do with that. Try one request at a time, e.g. “change the noodles to roast duck rice”.';

  @override
  String get nlRequestFailed => '❌ That request failed. Please try again.';

  @override
  String nlAllActionsFailed(int count) {
    return '❌ All $count requested actions failed. Please try again.';
  }

  @override
  String nlSomeActionsFailed(int failed, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total requested actions',
      one: '1 requested action',
    );
    return '⚠️ $failed of $_temp0 failed — the rest were applied.';
  }

  @override
  String get nlCannotCorrectNoMeals =>
      '❌ There is no meal from the last 7 days to change.';

  @override
  String get nlCorrectionUnusable =>
      '❌ The AI\'s answer could not be used, so I left the meal unchanged. Try saying it another way, e.g. “the noodles were roast duck rice, ~780 kcal”.';

  @override
  String get nlCannotDeleteNoMeals =>
      '❌ There is no meal from the last 7 days to delete.';

  @override
  String get nlDeleteWhich =>
      '❌ Didn\'t catch which meals to delete. Try being more specific.';

  @override
  String get nlDeleteNoMatch =>
      '❌ Couldn\'t match those meals to the recent list.';

  @override
  String get nlWeightUnreadable =>
      '⚖️ I couldn\'t read a valid body weight (30–300 kg). Try “I weigh 72.5 kg”.';

  @override
  String nlWeightLogged(String kg, String date) {
    return '⚖️ Logged $kg kg for $date.';
  }

  @override
  String nlWeightLoggedLb(String lb, String date) {
    return '⚖️ Logged $lb lb for $date.';
  }

  @override
  String get nlActivityUnreadable =>
      '🏃 I couldn\'t find any activity numbers to log. Try “burned 450 kcal running 5 km”.';

  @override
  String nlActivityLogged(String bits, String date) {
    return '🏃 Logged activity: $bits ($date).';
  }

  @override
  String nlStepsAmount(String steps) {
    return '$steps steps';
  }

  @override
  String nlKmAmount(String km) {
    return '$km km';
  }

  @override
  String nlMilesAmount(String miles) {
    return '$miles mi';
  }

  @override
  String get nlChatFallback =>
      'I\'m not sure what you mean. Try describing a meal or correction!';

  @override
  String assistAppliedSnack(String brand, String before, String after) {
    return 'Used $brand published numbers: $before → $after kcal';
  }

  @override
  String get assistUndo => 'Undo';

  @override
  String get settingsSectionRestaurant => 'Restaurant Nutrition';

  @override
  String get settingsRowRestaurantMode => 'Lookups';

  @override
  String get restaurantModeSheetTitle => 'Restaurant nutrition lookup';

  @override
  String get restaurantModeOff => 'Off';

  @override
  String get restaurantModeAuto => 'When unsure';

  @override
  String get restaurantModeAlways => 'Always';

  @override
  String get restaurantModeHelper =>
      'When your AI is unsure about a restaurant meal, or fairly sure about one that shows a chain\'s brand on a cup, bag or receipt, Chopstats checks whether the chain publishes nutrition for it. Only meals eaten in the US are looked up.';

  @override
  String get restaurantModeHelperAlways =>
      'Chopstats checks every restaurant or takeout photo, and any other photo with a chain\'s brand on a cup or bag, for nutrition the chain publishes. Only meals eaten in the US are looked up.';

  @override
  String get settingsRowRestaurantLocation => 'Use photo location';

  @override
  String get restaurantLocationOffHint =>
      'Brand only: uses brand names printed on cups, bags or receipts.';

  @override
  String get restaurantLocationAndroidHint =>
      'On Android, lookups use printed brands only.';

  @override
  String get restaurantLocationHttpHint =>
      'Nearby-restaurant lookups need https on your server. Brand-only lookups still work.';

  @override
  String get restaurantTimeZoneHint =>
      'Your phone\'s time zone is outside the US, so nothing is looked up now: published nutrition is for US restaurants only.';

  @override
  String get restaurantRegionHint =>
      'Your phone\'s region is not the US and the photo\'s location is not used here, so nothing is looked up. Published nutrition is for US restaurants only.';

  @override
  String get restaurantRecipientClaudePlan =>
      'Lookups go to your own server, which uses Claude web search (Anthropic).';

  @override
  String get restaurantRecipientAnthropic =>
      'Lookups go to Anthropic (Claude web search) with your key.';

  @override
  String get restaurantRecipientOpenrouter =>
      'Lookups go to OpenRouter, which passes them on to the maker of the model you picked, and to its search partner Exa.';

  @override
  String restaurantUnsupported(String provider) {
    return 'Not available with $provider yet. It works with an Anthropic or OpenRouter key, or with Claude on your own server.';
  }

  @override
  String get restaurantNeedsServerAddress =>
      'Add your server address to use this.';

  @override
  String get restaurantSuggestOnly =>
      'With your own server, published numbers are only suggested: you decide whether to use them.';

  @override
  String get restaurantServerOutdated =>
      'Your server needs an update for this feature.';

  @override
  String get restaurantServerDisabled =>
      'Restaurant lookup is turned off on your server.';

  @override
  String get settingsRowRestaurantPaused => 'Lookups paused';

  @override
  String get restaurantPausedReview => 'Review';

  @override
  String get restaurantPausedHint =>
      'Lookups are paused until you agree to send them to the new AI service or server.';

  @override
  String get settingsRowClearLearnedPlaces => 'Clear learned places';

  @override
  String get clearPlacesTitle => 'Clear learned places?';

  @override
  String get clearPlacesBody =>
      'Chopstats forgets the restaurants you confirmed or marked as wrong, the spots you marked as not a restaurant, the saved lookup answers and the lookups still waiting. They are kept only on this phone.';

  @override
  String get clearPlacesConfirm => 'Clear';

  @override
  String get clearPlacesDone => 'Learned places cleared.';

  @override
  String get restaurantOffTitle => 'Turn off restaurant lookup?';

  @override
  String get restaurantOffBody => 'Pending lookups are cancelled.';

  @override
  String get restaurantOffClearPlaces =>
      'Also clear learned places and saved lookup answers';

  @override
  String get restaurantOffConfirm => 'Turn off';

  @override
  String get restaurantConsentTitle => 'Look up restaurant nutrition?';

  @override
  String get restaurantConsentWhat =>
      'When a meal looks like it came from a restaurant, Chopstats can check whether the chain publishes nutrition for it.';

  @override
  String get restaurantConsentMaps =>
      'On this phone, Chopstats reads where the photo was taken, checks whether it was in the US (lookups cover US restaurants only) and asks Apple Maps which restaurants are nearby. Apple receives that location, as when you use Maps.';

  @override
  String restaurantConsentSent(String recipient) {
    return 'If a nearby restaurant, or a brand printed on a cup, bag or receipt, is a chain Chopstats knows (for example, Chipotle), or if you choose a chain yourself, the chain\'s name, the food names and amounts, the country code US (only meals eaten in the US are looked up) and the reply language are sent to $recipient, which searches the web for the chain\'s published nutrition. While your phone\'s time zone is outside the US, nothing is looked up. A chain found nearby shows you were near it. The photo, its location, the city, the street and the distance are never sent.';
  }

  @override
  String restaurantConsentSentAndroid(String recipient) {
    return 'On Android, Chopstats does not read where the photo was taken: your phone\'s time zone and region tell whether a meal was eaten in the US. If a brand printed on a cup, bag or receipt is a chain Chopstats knows (for example, Chipotle), or if you choose a chain yourself, the chain\'s name, the food names and amounts, the country code US (only meals eaten in the US are looked up) and the reply language are sent to $recipient, which searches the web for the chain\'s published nutrition. The photo is never sent for this.';
  }

  @override
  String get restaurantConsentBrandOnly =>
      'Brand only skips the location and uses only brand names printed on cups, bags or receipts in the photo.';

  @override
  String get restaurantConsentHttps =>
      'Chain names found from the photo\'s location go to your server only over https.';

  @override
  String get restaurantConsentApply =>
      'Chopstats replaces your AI\'s numbers only when the chain\'s own website publishes them and the match is clear. Otherwise you get a suggestion. You can undo any change.';

  @override
  String get restaurantConsentSuggestOnly =>
      'With your own server, Chopstats only suggests the chain\'s published numbers. Your AI\'s numbers change only when you accept a suggestion, and you can undo it.';

  @override
  String get restaurantConsentOff =>
      'You can turn this off at any time in Settings.';

  @override
  String get restaurantRecipientNameClaudePlan =>
      'your own server (it uses Claude web search, by Anthropic)';

  @override
  String get restaurantRecipientNameAnthropic =>
      'Anthropic (Claude web search)';

  @override
  String get restaurantRecipientNameOpenrouter =>
      'OpenRouter (which passes them on to the maker of the model you picked) and its search partner Exa';

  @override
  String get restaurantConsentUseLocation => 'Use location';

  @override
  String get restaurantConsentTurnOn => 'Turn on';

  @override
  String get restaurantConsentBrandOnlyButton => 'Brand only';

  @override
  String get restaurantConsentNotNow => 'Not now';

  @override
  String assistChipApplied(String brand, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return '$brand numbers used for $_temp0';
  }

  @override
  String assistChipSuggested(String brand, String kcal) {
    return '$brand publishes $kcal kcal — tap to review';
  }

  @override
  String get assistUnseenLabel => 'Updated from restaurant numbers';

  @override
  String get assistCardApplied => 'Published numbers in use';

  @override
  String get assistCardSuggested =>
      'Suggestion: your AI\'s numbers are unchanged';

  @override
  String assistSourceHost(String host) {
    return 'Source: $host';
  }

  @override
  String assistSourceLinkLabel(String host) {
    return 'Source: $host, opens in your browser';
  }

  @override
  String get assistSourceNotOfficial => 'Not the chain\'s own website';

  @override
  String assistVia(String provider, String date) {
    return 'via $provider · $date';
  }

  @override
  String get assistGrounded => 'Number found on the source page';

  @override
  String get assistNotGrounded => 'Not confirmed on the source page';

  @override
  String get assistUseEstimate => 'Use AI estimate';

  @override
  String get assistWrongRestaurant => 'Wrong restaurant';

  @override
  String get assistNotRestaurant => 'Not from a restaurant';

  @override
  String get assistCorrect => 'Correct';

  @override
  String get assistPickRestaurant => 'Choose the restaurant';

  @override
  String get assistChangeSize => 'Change size';

  @override
  String assistItemEstimate(String amount) {
    return 'AI estimate: $amount';
  }

  @override
  String get assistUsePublished => 'Use published numbers';

  @override
  String get assistLookUp => 'Look up restaurant nutrition';

  @override
  String get assistStale =>
      'This meal was changed after the restaurant numbers were used.';

  @override
  String get assistSuggestionStale =>
      'This meal was changed after this suggestion.';

  @override
  String get assistContextOnly =>
      'No published nutrition found — AI estimate kept';

  @override
  String get assistContextFar =>
      'Published numbers found, but too far from the AI\'s estimate to use — AI estimate kept';

  @override
  String get assistPickerTitle => 'Which restaurant?';

  @override
  String get assistPickerSearch => 'Search chains';

  @override
  String get assistPickerNoneFound =>
      'No chain was found for this meal. If it came from one, choose it.';

  @override
  String assistPickerNone(int count) {
    return 'No chain matches. This list has $count US chains. For another restaurant, keep the AI estimate or type the numbers.';
  }

  @override
  String get assistLookingUp => 'Looking up restaurant nutrition…';

  @override
  String get assistLookupStillRunning =>
      'Still looking. Open this meal again in a minute.';

  @override
  String get assistLookupNoChain =>
      'No restaurant chain Chopstats knows was found for this meal.';

  @override
  String get assistLookupOutsideUs =>
      'This meal looks like it was eaten outside the US (going by the photo\'s location, your phone\'s time zone or its region). Chopstats looks up published nutrition for US restaurants only, so nothing was looked up.';

  @override
  String get assistLookupRegionUnknown =>
      'Chopstats can\'t tell whether this meal was eaten in the US, so nothing was looked up. Published nutrition is for US restaurants only.';

  @override
  String get assistLookupDailyCap =>
      'Today\'s restaurant lookups are used up. Try again tomorrow.';

  @override
  String get assistLookupFailed =>
      'The lookup didn\'t finish. Try again later.';

  @override
  String get assistLookupUploadKey =>
      'Your server did not accept the upload key. Check it in Settings.';

  @override
  String get assistLookupSearchOff =>
      'Web search is turned off for your Anthropic account, so nothing can be looked up. Turn it on in the Claude Console, then try again.';

  @override
  String get assistLookupNoConnection =>
      'No connection for the lookup. Check your network, then try again.';

  @override
  String get assistNotRestaurantDone => 'Got it: not from a restaurant.';

  @override
  String assistEstimateBack(String before, String after) {
    return 'AI estimate used: $before → $after kcal';
  }

  @override
  String get assistEstimateBackSame => 'AI estimate used.';

  @override
  String get assistSuggestionRemoved =>
      'Suggestion removed. Your numbers are unchanged.';

  @override
  String assistCorrectDone(String brand) {
    return 'Thanks. Chopstats will remember $brand here.';
  }

  @override
  String get mealCheckSaveFirst => 'Save now';

  @override
  String get assistEditFirst => 'Save your changes first to use these buttons.';

  @override
  String get assistWhyPortion =>
      'The photo looked shared or partly eaten — the published number is one whole serving.';

  @override
  String get assistWhySize =>
      'The photo doesn\'t show which size. Check the published sizes before using these numbers.';

  @override
  String get assistWhyCombo =>
      'This looks like a combo or a choice of items — the published number may not match what you had.';

  @override
  String get assistWhyClosest => 'The closest menu item, not an exact match.';

  @override
  String get assistWhyUnits =>
      'The published serving may not match the amount in the photo.';

  @override
  String get assistWhySizeChoose =>
      'The photo doesn\'t show which size. Choose the one you had.';

  @override
  String get assistWhyFar =>
      'Far from the AI\'s estimate for this food. Check that it is the same dish and amount.';

  @override
  String get assistWhyForeign =>
      'This is the chain\'s page for another country. Portions and recipes may differ.';

  @override
  String assistWhyOld(String year) {
    return 'This page is from $year. The numbers may have changed.';
  }

  @override
  String get assistWhyOverlap =>
      'Part of a dish here is also listed as its own food, so it may count twice.';

  @override
  String get assistWhyDeclined =>
      'You turned these numbers down before, so they were not used by themselves.';

  @override
  String assistSizes(String sizes) {
    return 'Published sizes: $sizes';
  }

  @override
  String assistChipSuggestedWhole(String brand, String kcal) {
    return '$brand: $kcal kcal for a whole serving';
  }

  @override
  String get assistAcceptTitle => 'Use the published numbers?';

  @override
  String assistAcceptTotal(String kcal) {
    return 'This meal\'s total will be $kcal kcal.';
  }

  @override
  String get assistLookupPickNeedsHttps =>
      'Looking up a restaurant you pick needs https on your server.';

  @override
  String get diagRestaurantTitle => 'Restaurant lookups';

  @override
  String diagRestaurantToday(int count, int cap, String code) {
    return 'Today $count/$cap · last $code';
  }

  @override
  String get diagRestaurantIntro =>
      'The last 20 decisions: reason code, kcal before → after, provider. No restaurant names or places are kept.';

  @override
  String get diagRestaurantNone => 'No restaurant decisions yet.';

  @override
  String get diagConfidenceTitle => 'AI confidence (14 days)';

  @override
  String get diagConfidenceIntro =>
      'How sure your AI said it was about each photo meal. \"When unsure\" looks up low-confidence restaurant meals, and medium-confidence ones that show a chain\'s brand.';

  @override
  String diagConfidenceLine(int low, int medium, int high, int unknown) {
    return 'Low $low · Medium $medium · High $high · Not given $unknown';
  }

  @override
  String assistViaSaved(String provider, String date) {
    return 'via $provider · saved answer from $date';
  }

  @override
  String assistContextSaved(String date) {
    return 'Saved answer from $date.';
  }

  @override
  String get assistSearchAgain => 'Search again';

  @override
  String assistFoundSaved(String date) {
    return 'Found a saved answer from $date. Tap Search again for a new search.';
  }

  @override
  String get assistSearchAgainNoChange =>
      'The new search found nothing better. These numbers stay.';

  @override
  String get assistSearchAgainSame => 'The new search found the same numbers.';

  @override
  String assistSearchAgainDiffers(String kcal) {
    return 'The new search found $kcal kcal for these items. To use it, tap Use AI estimate, then look up again.';
  }

  @override
  String get restaurantSavedAnswersHint =>
      'Chain nutrition that was found is kept on this phone for up to a year and used again, so the same food is not searched again.';

  @override
  String get settingsRowClearSavedAnswers => 'Clear saved lookup answers';

  @override
  String get clearAnswersTitle => 'Clear saved lookup answers?';

  @override
  String get clearAnswersBody =>
      'Chopstats forgets the restaurant nutrition it looked up and the lookups still waiting. Your meals keep their numbers. These answers are kept only on this phone.';

  @override
  String get clearAnswersDone => 'Saved lookup answers cleared.';

  @override
  String get restaurantOffClearAnswers => 'Also clear saved lookup answers';

  @override
  String usualItemLine(String name, String ai, String mine) {
    return '$name: AI $ai → your usual $mine kcal';
  }

  @override
  String usualChipMany(int count) {
    return 'Your usual numbers for $count items';
  }

  @override
  String get usualChipUse => 'Use';

  @override
  String get usualChipReview => 'Review';

  @override
  String usualChipUseLabel(String name) {
    return 'Use your usual numbers for $name';
  }

  @override
  String get usualCardTitle => 'Your usual numbers';

  @override
  String usualCardFrom(String name, String date) {
    return 'From your $name on $date.';
  }

  @override
  String get usualUseMine => 'Use my numbers';

  @override
  String get usualKeepAi => 'Keep AI estimate';

  @override
  String usualUsedSnack(String before, String after) {
    return 'Used your usual numbers: $before → $after kcal';
  }

  @override
  String get usualUndoStale =>
      'This meal changed since, so nothing was undone.';

  @override
  String get addUsual => 'My usual foods';

  @override
  String get usualNowHeader => 'Around this time';

  @override
  String get usualRecentHeader => 'Since yesterday';

  @override
  String get usualMoreHeader => 'More';

  @override
  String usualLoggedToday(String time) {
    return 'Logged today at $time';
  }

  @override
  String get usualScreenHint =>
      'Tap a food to log it now with these numbers. No photo, no AI.';

  @override
  String usualScreenHintDay(String day) {
    return 'Tap a food to log it on $day with these numbers, at the time you last had it. No photo, no AI.';
  }

  @override
  String usualLoggedSnack(String name, String kcal) {
    return 'Logged $name · $kcal kcal';
  }

  @override
  String get usualLogFailed => 'Couldn\'t log it. Try again.';

  @override
  String get usualListFailed => 'Couldn\'t load your usual foods.';

  @override
  String get usualHide => 'Hide from this list';

  @override
  String get usualHiddenSnack => 'Hidden from My usual foods.';

  @override
  String usualHiddenRow(int count) {
    return 'Hidden foods ($count)';
  }

  @override
  String get usualUnhide => 'Show again';

  @override
  String get usualEmptyTitle => 'No usual foods yet';

  @override
  String get usualEmpty =>
      'Meals since yesterday, and foods you log on at least 2 of the last 90 days, show up here. Keep logging as usual.';

  @override
  String get usualEmptyDay =>
      'Foods you log on at least 2 of the last 90 days show up here. Keep logging as usual.';

  @override
  String get usualAllHidden => 'All your usual foods are hidden.';

  @override
  String get usualAgainTitle => 'Log it again?';

  @override
  String usualAgainBody(String name, String time) {
    return 'You logged $name at $time.';
  }

  @override
  String get usualAgainConfirm => 'Log again';

  @override
  String usualItemLineMacros(String name, String ai, String mine) {
    return '$name: AI $ai → your usual $mine';
  }

  @override
  String usualItemLineAmount(String line, String amount) {
    return '$line ($amount)';
  }

  @override
  String get usualUsedSnackSame => 'Used your usual numbers.';

  @override
  String get usualLoggedLabel => 'Logged';

  @override
  String get backupRowICloud => 'iCloud Backup';

  @override
  String get backupRowBackUpNow => 'Back Up Now';

  @override
  String get backupRowRestore => 'Restore From iCloud…';

  @override
  String get backupRowTakeOver => 'Back Up From This iPhone…';

  @override
  String get backupRowCombine => 'Combine the Two Copies';

  @override
  String get backupRowBackUpAgain => 'Back Up Again';

  @override
  String get backupRowBackUpAnyway => 'Back Up Anyway';

  @override
  String get backupRowDelete => 'Delete iCloud Backup…';

  @override
  String get backupICloudFooterBefore =>
      'Your meals, weight, measurements, workouts and meal pictures are copied to your own iCloud, so they come back if you reinstall Chopstats or move to a new iPhone. API keys are never included, and the developer receives nothing.';

  @override
  String get backupICloudFooter =>
      'Your meals, weight, measurements, workouts and meal pictures are copied to iCloud Drive › Chopstats, which you can see, copy or delete in the Files app. API keys are never included, and the developer receives nothing.';

  @override
  String get backupICloudFooterOff =>
      'Nothing is being copied to iCloud Drive, so your meals would not come back after a reinstall, or on a new iPhone that does not get this iPhone\'s data from a backup or a transfer. Before either, export a file, then import it afterwards. API keys are never included, and the developer receives nothing.';

  @override
  String get backupAndroidFooter =>
      'Android\'s own backup can keep your food log in your Google account, but not your API keys or server upload key: on a new phone you enter them again. On Android 9 and later that backup is end-to-end encrypted with this phone\'s screen lock (PIN, pattern or password); without a screen lock, or on Android 8.1 and earlier, your log is not backed up. To move to a new phone, use Export Data, then Save to Device, and import that file on the new phone. Import merges: importing twice never doubles your calories.';

  @override
  String get backupStatusOff => 'Off';

  @override
  String get backupStatusNotStarted => 'Not started yet';

  @override
  String get backupStatusChecking => 'Checking iCloud…';

  @override
  String get backupStatusNever => 'No backup yet';

  @override
  String backupStatusLast(String when, String size) {
    return 'Last backup $when · $size';
  }

  @override
  String get backupStatusUploading => 'Saved to iCloud Drive; uploading…';

  @override
  String get backupStatusQuota =>
      'Your iCloud storage is full, so the backup cannot upload.';

  @override
  String get backupStatusNoAccount =>
      'Sign in to iCloud and turn on iCloud Drive for Chopstats in the Settings app to back up.';

  @override
  String get backupStatusUnavailable =>
      'iCloud Drive is not available for Chopstats.';

  @override
  String backupStatusOtherDevice(String date) {
    return 'The backup in iCloud is another iPhone\'s (from $date). This iPhone does not overwrite it.';
  }

  @override
  String get backupStatusChangedElsewhere =>
      'The backup was changed outside Chopstats, so it is not overwritten.';

  @override
  String get backupStatusUnknownFile =>
      'The backup file in iCloud is not one Chopstats can read, so it is left alone.';

  @override
  String get backupStatusTwoCopies =>
      'Two iPhones saved the backup at the same time.';

  @override
  String get backupStatusMissing =>
      'The backup is gone from iCloud. Backups are paused.';

  @override
  String backupStatusShrink(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count meals',
      one: '1 meal',
    );
    return 'Paused: this would replace a backup of $_temp0 with far fewer.';
  }

  @override
  String backupStatusEmptyLog(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count meals',
      one: '1 meal',
    );
    return 'This iPhone has no meals, so the backup of $_temp0 is kept as it is.';
  }

  @override
  String get backupStatusFailed =>
      'The last backup did not finish. It will try again.';

  @override
  String backupStatusSkippedMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count months of pictures are',
      one: '1 month of pictures is',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'them',
      one: 'it',
    );
    return '$_temp0 in another iPhone\'s backup files, so this iPhone does not back $_temp1 up.';
  }

  @override
  String get backupNoticeTitle => 'iCloud Backup is on';

  @override
  String get backupNoticeBody =>
      'Chopstats will copy your meals, weight, measurements, workouts and meal pictures to your own iCloud, so they come back if you reinstall the app or move to a new iPhone. API keys are never included, and the developer receives nothing. You can turn it off any time in Settings › Your Data.';

  @override
  String get backupNoticeKeep => 'Keep On';

  @override
  String get backupNoticeOff => 'Turn Off';

  @override
  String get backupRestoreTitle => 'Restore your meals?';

  @override
  String backupRestoreBody(int meals, String date) {
    String _temp0 = intl.Intl.pluralLogic(
      meals,
      locale: localeName,
      other: '$meals meals',
      one: '1 meal',
    );
    return 'iCloud has a Chopstats backup with $_temp0, last saved $date.';
  }

  @override
  String backupRestoreMergeNote(int meals) {
    String _temp0 = intl.Intl.pluralLogic(
      meals,
      locale: localeName,
      other: '$meals meals',
      one: '1 meal',
    );
    return 'This iPhone already has $_temp0. Restoring adds the backup\'s meals to them; nothing here is removed.';
  }

  @override
  String get backupRestoreNotIncluded =>
      'Your goals, dietary profile, units, API keys and other settings are not in the backup. Set them again in Settings.';

  @override
  String get backupRestoreTakesOver =>
      'After restoring, this iPhone takes the backup over and keeps it up to date; the iPhone that made it no longer writes to it.';

  @override
  String get backupRestoreAction => 'Restore';

  @override
  String get backupStartFresh => 'Start Fresh…';

  @override
  String get backupNotNow => 'Not Now';

  @override
  String get backupStartFreshTitle => 'Delete the old backup?';

  @override
  String backupStartFreshBody(int meals) {
    String _temp0 = intl.Intl.pluralLogic(
      meals,
      locale: localeName,
      other: '$meals meals',
      one: '1 meal',
    );
    return 'The backup of $_temp0 will be deleted from iCloud. This cannot be undone.';
  }

  @override
  String get backupDeleteAction => 'Delete Backup';

  @override
  String backupRestoreDone(int meals, int pictures) {
    String _temp0 = intl.Intl.pluralLogic(
      meals,
      locale: localeName,
      other: '$meals meals',
      one: '1 meal',
    );
    String _temp1 = intl.Intl.pluralLogic(
      pictures,
      locale: localeName,
      other: '$pictures pictures',
      one: '1 picture',
    );
    return 'Restored $_temp0 and $_temp1.';
  }

  @override
  String backupRestorePartial(int months) {
    String _temp0 = intl.Intl.pluralLogic(
      months,
      locale: localeName,
      other: '$months months',
      one: '1 month',
    );
    return 'Some pictures ($_temp0) could not be read from iCloud; the rest came in.';
  }

  @override
  String backupRestorePicturesLater(int months) {
    String _temp0 = intl.Intl.pluralLogic(
      months,
      locale: localeName,
      other: '$months months',
      one: '1 month',
    );
    return 'The pictures of $_temp0 have not come in from iCloud yet. Chopstats tries again the next time you open it.';
  }

  @override
  String backupRestoreRefused(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString records in the backup could not be read.',
      one: '1 record in the backup could not be read.',
    );
    return '$_temp0';
  }

  @override
  String get backupRestoreTooNew =>
      'This version of Chopstats cannot read most of the meals in that backup. The backup was left as it is. Update the app, then restore again.';

  @override
  String get backupRestoreFailed =>
      'Could not read the backup from iCloud. Try again later.';

  @override
  String get backupTakeOverTitle => 'Back up from this iPhone?';

  @override
  String backupTakeOverBody(int theirs, int mine) {
    String _temp0 = intl.Intl.pluralLogic(
      theirs,
      locale: localeName,
      other: '$theirs meals',
      one: '1 meal',
    );
    String _temp1 = intl.Intl.pluralLogic(
      mine,
      locale: localeName,
      other: '$mine meals',
      one: '1 meal',
    );
    return 'The backup in iCloud has $_temp0; this iPhone has $_temp1.';
  }

  @override
  String get backupTakeOverUnreadable =>
      'The file in iCloud is not a backup Chopstats can read. Replacing it deletes what it holds.';

  @override
  String get backupTakeOverMerge => 'Combine, Then Back Up';

  @override
  String get backupTakeOverReplace => 'Replace the Backup…';

  @override
  String get backupReplaceTitle => 'Replace the backup?';

  @override
  String get backupReplaceBody =>
      'Meals in the backup that are not on this iPhone will be lost. This cannot be undone.';

  @override
  String get backupReplaceAction => 'Replace';

  @override
  String get backupDone => 'Backed up.';

  @override
  String get backupActionFailed => 'That did not work. Try again later.';

  @override
  String get backupCombineDone =>
      'Combined the two copies. Keep this iPhone online until the backup has uploaded.';

  @override
  String get backupTurnOffTitle => 'Turn off iCloud Backup?';

  @override
  String get backupTurnOffKeep => 'Keep the Backup in iCloud';

  @override
  String get backupTurnOffDelete => 'Delete It…';

  @override
  String get backupDeleteTitle => 'Delete the iCloud backup?';

  @override
  String get backupDeleteBody =>
      'This iPhone\'s backup will be deleted from iCloud. The meals on this iPhone stay. This cannot be undone.';

  @override
  String get backupDeleted => 'The iCloud backup was deleted.';

  @override
  String get backupDeletePartial =>
      'Some backup files could not be deleted yet (iCloud may still be downloading them to this iPhone). Try again in a minute.';

  @override
  String get importChooseFile => 'Choose File…';

  @override
  String get importNoMatchingMeals =>
      'None of these pictures belong to a meal on this phone. Import the backup or export file first.';

  @override
  String get importTooBig => 'A file over 100 MB was not imported.';

  @override
  String get importPickUnavailable =>
      'Files could not be opened here. Paste the file\'s contents with Import from clipboard instead.';

  @override
  String importDeletedLeftOut(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count meals you deleted on this phone were',
      one: '1 meal you deleted on this phone was',
    );
    return '$_temp0 left out.';
  }

  @override
  String get bodyLoadFailed => 'Couldn\'t load your weight and measurements.';

  @override
  String get bodySaveFailed => 'Couldn\'t save. Try again.';

  @override
  String get diagStatusPass => 'Passed';

  @override
  String get diagStatusWarn => 'Warning';

  @override
  String get diagStatusFail => 'Failed';

  @override
  String get leftoverLoadFailed =>
      'Couldn\'t load today\'s and yesterday\'s meals.';

  @override
  String get leftoverSaveFailed =>
      'Couldn\'t finish deducting the leftovers. Try again.';

  @override
  String get covWindowLabel => 'Days to check';

  @override
  String get bodyDeleteFailed => 'Couldn\'t delete. Try again.';

  @override
  String get errStorageFull =>
      'Your phone\'s storage is full. Free some space, then try again.';

  @override
  String get reasonStorageFull => 'your phone\'s storage is full';

  @override
  String get startStorageFull =>
      'Your phone\'s storage is full, so Chopstats can\'t open your food log. Your meals are still on this phone. Free some space, then tap Retry.';

  @override
  String get serverHttpConsentNote =>
      'This server\'s address starts with http://, so what Chopstats sends, and your upload key, cross the network unencrypted.';

  @override
  String get serverHttpsRequiredConsentNote =>
      'This server\'s address does not start with https://, so Chopstats sends it nothing until you change the address to https://.';

  @override
  String get serverHttpFooter =>
      'This address starts with http://: photos, meal text and the upload key travel unencrypted. Change it to https:// once your server has a certificate.';

  @override
  String get serverNeedsHttpsFooter =>
      'Needs https:// — Chopstats sends nothing to an address that does not start with https://: no photos, no meal text, no upload key. Set up https on your server, then change the address here.';

  @override
  String get serverNeedsHttpsField => 'Needs https://';

  @override
  String get setupLinkNeedsHttps =>
      'That setup link names a server without https://. Chopstats sends nothing to a plain http:// server, so nothing was set up.';

  @override
  String get errServerNeedsHttps =>
      'Your server address does not start with https:// — Chopstats sends nothing to it. Change it to an https:// address in Settings.';

  @override
  String get reasonServerNeedsHttps => 'the server address needs https://';

  @override
  String get diagServerNeedsHttps =>
      'The server address does not start with https://, so nothing is sent to it.';

  @override
  String get diagFixServerHttps =>
      'Set up https on your server, then change the server address to https://… in Settings.';

  @override
  String shareConsentDeclinedMany(int count) {
    return '$count shared photos were not analyzed — nothing was sent.';
  }

  @override
  String get exportNotIncluded =>
      'Your goals, dietary profile, units, API keys and other settings are not in the file. Set them again on the new phone.';

  @override
  String get exportSheetTitle => 'Export Data';

  @override
  String get exportSaveToDevice => 'Save to Device…';

  @override
  String get exportShare => 'Share…';

  @override
  String get exportSaved => 'Export saved.';

  @override
  String get exportSaveBusy =>
      'Another file window is still open. Close it, then try again.';

  @override
  String get exportSaveFailed =>
      'The export could not be saved. Try Share… instead.';

  @override
  String get latePickPhoto =>
      'Android closed Chopstats while you were choosing. Choose the photo again.';

  @override
  String get latePickFile =>
      'Android closed Chopstats while you were choosing. Choose the file again.';

  @override
  String get settingsHealthReminder =>
      'Chopstats does not give medical advice. For decisions about your health or diet, consult a healthcare professional.';

  @override
  String backupSizeNearLimit(String size) {
    return 'Your data here is $size. Android\'s own backup stops at 25 MB per app, without telling you: keep a copy with Export Data, then Save to Device.';
  }

  @override
  String get diagBackupSizeTitle => 'Android backup';

  @override
  String diagBackupSizeLine(String size) {
    return 'About $size for Android\'s own backup, which keeps at most 25 MB per app.';
  }

  @override
  String get autoScanNeedsHttps =>
      'Automatic logging is not running: your server address does not start with https://, and Chopstats sends nothing to it. Change it in AI Provider › Your own server.';

  @override
  String get diagBgStopNeedsHttps =>
      'Not run: the server address does not start with https://.';

  @override
  String get addChooseAllPhotos => 'Choose from all photos…';

  @override
  String get addPickerNote =>
      'Android\'s photo picker shows all your photos. Chopstats receives only the one you choose.';

  @override
  String addPickerNoteSeveral(int count) {
    return 'Android\'s photo picker shows all your photos. Chopstats receives only the ones you choose, up to $count at a time.';
  }

  @override
  String addSomePhotosUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos could not be read.',
      one: '1 photo could not be read.',
    );
    return '$_temp0';
  }

  @override
  String get addPickerUnavailable =>
      'The photo picker can\'t open on this phone. You can still share a photo to Chopstats from your gallery app.';

  @override
  String addOldPhotoLoggedToday(String taken, int days) {
    return 'This photo was taken on $taken, more than $days days ago, so its meal was logged for today. To log it on its own day, open the meal and change its date.';
  }

  @override
  String get discardChangesTitle => 'Discard changes?';

  @override
  String get discardChangesBody => 'What you changed here has not been saved.';

  @override
  String get discardChangesKeep => 'Keep editing';

  @override
  String get discardChangesDiscard => 'Discard';

  @override
  String get summaryBatteryRestrictedHint =>
      'Battery use is Restricted — the daily summary can\'t be delivered.';

  @override
  String get notificationsAllowAction => 'Allow notifications';

  @override
  String get notificationMealChannelName => 'Logged meals';

  @override
  String get notificationMealChannelDescription =>
      'A card for each meal logged automatically from your camera roll';

  @override
  String get watcherAllowAllPhotos => 'Allow access to all photos';

  @override
  String coachWeekday(String weekday) {
    String _temp0 = intl.Intl.selectLogic(weekday, {
      'mon': 'Mon',
      'tue': 'Tue',
      'wed': 'Wed',
      'thu': 'Thu',
      'fri': 'Fri',
      'sat': 'Sat',
      'sun': 'Sun',
      'other': '',
    });
    return '$_temp0';
  }

  @override
  String coachTitleOnDay(String day, String kcal) {
    return '$day: $kcal kcal';
  }

  @override
  String coachEmptyTitleOnDay(String day) {
    return '$day: no meals logged';
  }

  @override
  String diagBgRunNotFinished(String step) {
    return 'Not finished yet — still running, or stopped since; last step: $step.';
  }

  @override
  String get watcherLimitedFooterIos =>
      'Chopstats can\'t see all your photos, so new photos are not logged automatically. Allow access to all photos in the Settings app.';

  @override
  String get watchRetiredTitle => 'Watch Camera Roll is off';

  @override
  String get watchRetiredBody =>
      'Automatic camera-roll logging isn\'t in the Google Play version of Chopstats, so Watch Camera Roll has been turned off. Your meals and settings are all still here.\n\nTo log a meal photo, tap \"Log\" › From recent photos, or share the photo to Chopstats from your gallery app.';

  @override
  String get diagChannelPlay =>
      'Build: Google Play. It has no access to your photo library: photos come in only through Android\'s photo picker or by sharing them to Chopstats.';

  @override
  String get diagChannelGithub => 'Build: GitHub (the full app).';

  @override
  String get todayEmptyHintPlay =>
      'Tap \"Log\" below to add one from a photo, a description or by hand — or share a food photo to Chopstats from your gallery app.';

  @override
  String get settingsWelcomeBodyPlay =>
      'An AI service reads your food photos. You need its API key, a kind of password from its website. For Google Gemini, a Google account is enough to start free in most countries.\nThen tap \"Log\" on Today to add a meal from a photo, or share a food photo to Chopstats from your gallery app.';

  @override
  String aiStopSharingBodyPlay(String provider) {
    return 'Chopstats stops sending photos and meal text to $provider. Meals already logged stay on this phone. The next time you use AI analysis, Chopstats asks again.';
  }

  @override
  String aiStopSharingBodyWithLookupsPlay(String provider) {
    return 'Chopstats stops sending photos, meal text and restaurant lookups to $provider. Restaurant lookups turn off, and pending lookups are cancelled. Meals already logged stay on this phone. Chopstats asks again before it sends anything to $provider.';
  }

  @override
  String errServerFailedFinalPlay(String reason) {
    return 'Your server could not analyze this photo: $reason. To try again, log the photo again from \"Log\" or share it once more.';
  }

  @override
  String errServerRejectedPlay(String code) {
    return 'Your server rejected this request ($code). Update the app and the server to matching versions, then log the photo again.';
  }

  @override
  String get coachEmptyPlay =>
      'Log your next meal from a photo, a description or by hand.';

  @override
  String get settingsAiFooterPausedPlay =>
      'Analyses are paused — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). A photo added now is not analyzed: log the meal yourself, or add the photo again after the pause. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the model, key or provider on the AI Provider page.';

  @override
  String get providerQuotaPausedPlay =>
      'Analyses are paused — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). A photo added now is not analyzed: log the meal yourself, or add the photo again after the pause. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the key or provider.';

  @override
  String providerQuotaPausedUntilPlay(String time) {
    return 'Analyses are paused until $time — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). A photo added now is not analyzed: log the meal yourself, or add the photo again after the pause. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the key or provider.';
  }

  @override
  String get diagFixWaitRateLimitPlay =>
      'Wait a minute and re-run. A photo added meanwhile may not be analyzed: add it again afterwards.';

  @override
  String get diagFixPhotoTempPlay =>
      'Usually a rate limit or a busy server — re-run in a minute, and add again any photo that was not analyzed.';

  @override
  String get diagFixQuotaPlay =>
      'Wait it out and add photos again afterwards (they are not analyzed meanwhile), or change the model, key or provider to resume immediately.';

  @override
  String outcomeFailedKeptMsgPlay(String reason) {
    return 'Photo not logged. $reason Add the photo again, or log the meal by hand.';
  }

  @override
  String get watchGlassesAndroidNote =>
      'On Android, the Meta Glasses Photos switch starts off: these photos can\'t be checked for food on the phone first, so each one would go to the AI service unchecked.';

  @override
  String get errServerKeyOtherHost =>
      'Your server upload key was saved for another server address, and Chopstats sends it only there. In AI Provider › Your own server, paste this server\'s key or use the saved one for it.';

  @override
  String get reasonServerKeyOtherHost =>
      'the upload key was saved for another server address';

  @override
  String serverKeyOtherHostField(String host) {
    return 'Saved for $host: not sent to the address above.';
  }

  @override
  String serverKeyUseHere(String host) {
    return 'Use this key for $host';
  }

  @override
  String get serverKeyUnknownHostField =>
      'Saved without its server address: not sent anywhere until you use it for one.';

  @override
  String get serverKeyRemoveKept => 'Remove this key';

  @override
  String get autoScanServerKeyOtherHost =>
      'Automatic logging is not running: your server upload key was saved for another server address, and Chopstats sends it only there. Fix it in AI Provider › Your own server.';

  @override
  String get diagServerKeyOtherHost =>
      'The upload key was saved for another server address, so it is not sent to this one.';

  @override
  String get diagFixServerKeyOtherHost =>
      'In Settings › AI Provider › Your own server, paste this server\'s upload key, or use the saved key for it.';

  @override
  String get mealViewAction => 'View';

  @override
  String shareSkippedPhotoType(int count, String type) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count shared files were skipped',
      one: 'One shared file was skipped',
    );
    return '$_temp0: Chopstats can\'t read $type photos yet.';
  }

  @override
  String shareSkippedVideo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count shared files were skipped',
      one: 'One shared file was skipped',
    );
    return '$_temp0: Chopstats logs photos, not videos.';
  }

  @override
  String shareSkippedFileType(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count shared files were skipped: Chopstats can\'t read those kinds of files.',
      one:
          'One shared file was skipped: Chopstats can\'t read that kind of file.',
    );
    return '$_temp0';
  }

  @override
  String shareSkippedTooBig(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count shared files were skipped because they are over 25 MB.',
      one: 'One shared file was skipped because it is over 25 MB.',
    );
    return '$_temp0';
  }

  @override
  String shareSkippedUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count shared files were skipped because they could not be read.',
      one: 'One shared file was skipped because it could not be read.',
    );
    return '$_temp0';
  }

  @override
  String shareSkippedSomeTooBig(int count, int some) {
    String _temp0 = intl.Intl.pluralLogic(
      some,
      locale: localeName,
      other: '$some of them because they are over 25 MB',
      one: 'one of them because it is over 25 MB',
    );
    return '$count shared files were skipped, $_temp0.';
  }

  @override
  String shareSkippedSomeUnreadable(int count, int some) {
    String _temp0 = intl.Intl.pluralLogic(
      some,
      locale: localeName,
      other: '$some of them because they could not be read',
      one: 'one of them because it could not be read',
    );
    return '$count shared files were skipped, $_temp0.';
  }

  @override
  String shareSkippedSomePhotoType(int count, int some, String type) {
    String _temp0 = intl.Intl.pluralLogic(
      some,
      locale: localeName,
      other: '$some of them because Chopstats can\'t read $type photos yet',
      one: 'one of them because Chopstats can\'t read $type photos yet',
    );
    return '$count shared files were skipped, $_temp0.';
  }

  @override
  String shareSkippedSomeVideo(int count, int some) {
    String _temp0 = intl.Intl.pluralLogic(
      some,
      locale: localeName,
      other: '$some of them videos',
      one: 'one of them a video',
    );
    return '$count shared files were skipped, $_temp0: Chopstats logs photos, not videos.';
  }

  @override
  String shareSkippedSomeFileType(int count, int some) {
    String _temp0 = intl.Intl.pluralLogic(
      some,
      locale: localeName,
      other: '$some of them because Chopstats can\'t read those kinds of files',
      one: 'one of them because Chopstats can\'t read that kind of file',
    );
    return '$count shared files were skipped, $_temp0.';
  }

  @override
  String get mealGroupSummaryTitle => '🍽️ Meals logged automatically';

  @override
  String get mealGroupSummaryBody => 'Tap to see them';

  @override
  String get mealNoteHeader => 'Correct with a note';

  @override
  String get mealNoteLabel => 'Your note';

  @override
  String get mealNoteHint =>
      'What was different? e.g. \"only half the rice\" or \"add a fried egg\"';

  @override
  String mealNoteFooter(String provider) {
    return 'Your note and this meal\'s description, foods, numbers and earlier notes go to $provider. Nothing is saved until you tap Save.';
  }

  @override
  String get mealNoteSend => 'Correct with AI';

  @override
  String mealNoteAsking(String provider) {
    return 'Asking $provider…';
  }

  @override
  String get mealNoteStop => 'Stop';

  @override
  String get mealNoteChangedTitle => 'Changed from your note — not saved yet';

  @override
  String mealNoteYourNote(String note) {
    return 'Your note: $note';
  }

  @override
  String mealNoteDescChange(String before, String after) {
    return 'Meal: $before → $after';
  }

  @override
  String mealNoteTotalChange(String before, String after) {
    return 'Total: $before → $after kcal';
  }

  @override
  String mealNoteMacroChange(String macro, String before, String after) {
    return '$macro: $before → $after g';
  }

  @override
  String mealNoteItemChanged(String name, String kcalBefore, String kcalAfter) {
    return '$name: $kcalBefore → $kcalAfter kcal';
  }

  @override
  String mealNoteItemRenamed(
    String before,
    String after,
    String kcalBefore,
    String kcalAfter,
  ) {
    return '$before → $after: $kcalBefore → $kcalAfter kcal';
  }

  @override
  String mealNoteItemAdded(String name, String kcal) {
    return 'Added $name, $kcal kcal';
  }

  @override
  String mealNoteItemRemoved(String name, String kcal) {
    return 'Removed $name, $kcal kcal';
  }

  @override
  String mealNoteUnnamedFood(int n) {
    return 'Food $n';
  }

  @override
  String mealNoteMoreChanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'and $count more changes',
      one: 'and 1 more change',
    );
    return '$_temp0';
  }

  @override
  String mealNoteUnchangedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count other foods unchanged',
      one: '1 other food unchanged',
    );
    return '$_temp0';
  }

  @override
  String get mealNoteCheckThenSave => 'Check the numbers above, then tap Save.';

  @override
  String get mealNoteUndoLabel => 'Undo the changes from your note';

  @override
  String mealNoteUnclear(String reply) {
    return 'Nothing changed yet. The AI asks: $reply';
  }

  @override
  String mealNoteNoChange(String reply) {
    return 'Nothing changed. The AI says: $reply';
  }

  @override
  String get mealNoteNoChangeBare =>
      'The AI found nothing to change in this meal.';

  @override
  String get mealNoteUnusable =>
      '❌ The AI\'s answer could not be used, so nothing changed. Try saying it another way.';

  @override
  String get mealNoteEmpties =>
      '❌ The AI\'s answer would leave this meal empty, so nothing changed. To remove the meal, use Delete meal.';

  @override
  String get mealNoteUnsentTitle => 'Your note isn\'t in this meal yet';

  @override
  String get mealNoteUnsentBody =>
      'Save keeps the numbers shown. To use your note, tap Correct with AI first.';

  @override
  String get mealNoteUnsentSave => 'Save anyway';

  @override
  String get mealNoteSavedHeader => 'Notes on this meal';

  @override
  String get aiConsentUpdateLeadMealNote =>
      'New: in Edit meal you can tell the AI what was different about a meal. Your note goes with that meal\'s description, foods and numbers and its earlier notes, and only when you tap Correct with AI or Estimate again. Not now sends no note.';

  @override
  String editorRemoveItemNamed(String item) {
    return 'Remove $item';
  }

  @override
  String editorRemoveItemNth(int n) {
    return 'Remove item $n';
  }

  @override
  String editorItemFieldNamed(String label, String field, String item) {
    String _temp0 = intl.Intl.selectLogic(field, {
      'calories': 'calories',
      'protein': 'protein',
      'carbs': 'carbs',
      'other': 'fat',
    });
    return '$label, $_temp0 for $item';
  }

  @override
  String editorOldNumbers(String name) {
    return 'Still the numbers for $name.';
  }

  @override
  String get editorEstimateAgain => 'Estimate again';

  @override
  String get editorNoNumbers => 'No numbers yet: counts as 0 kcal.';

  @override
  String editorAddedNote(String food) {
    return '$food was added by hand and has no numbers yet. Estimate it and leave the rest as it is.';
  }

  @override
  String editorItemRemoved(String item) {
    return 'Removed $item';
  }

  @override
  String editorItemRemovedNth(int n) {
    return 'Removed item $n';
  }

  @override
  String editorPortionTimes(String times) {
    String _temp0 = intl.Intl.selectLogic(times, {
      'half': 'half',
      'threeQuarters': 'three quarters',
      'same': 'as logged',
      'oneAndHalf': 'one and a half times',
      'other': 'double',
    });
    return 'Portion, $_temp0';
  }

  @override
  String editorRenamedNote(String before, String after) {
    return '$before was actually $after';
  }

  @override
  String editorPortionNamed(String item) {
    return 'Portion for $item';
  }

  @override
  String editorItemFieldNth(String label, String field, int n) {
    String _temp0 = intl.Intl.selectLogic(field, {
      'calories': 'calories',
      'protein': 'protein',
      'carbs': 'carbs',
      'other': 'fat',
    });
    return '$label, $_temp0 for item $n';
  }

  @override
  String get errProfileTooLong =>
      'Your dietary profile is too long for your server: shorten it in Settings › Dietary Profile, then retry the photo.';

  @override
  String autoScanPausedProfile(String time) {
    return 'Watch Camera Roll is paused: your dietary profile is too long for your server. Photos are kept — after shortening it in Settings › Dietary Profile, add one photo via Log › From recent photos to resume now (next try: $time).';
  }

  @override
  String autoScanPausedModel(String time) {
    return 'Watch Camera Roll is paused: the selected model cannot be used. Photos are kept — choosing another model in AI Provider resumes it now (next try: $time).';
  }

  @override
  String get serverAddressInvalidField =>
      'Enter just the server\'s address, like https://your.server, with nothing after it such as /api';

  @override
  String get connectUnreachable =>
      'Could not reach your server. Check its address and that it is running.';

  @override
  String connectServerAnswered(String status) {
    return 'Your server\'s answer could not be used (HTTP $status). Check that it is running and up to date.';
  }

  @override
  String get connectKeyRejected =>
      'Your server did not accept the upload key. Check it above, or copy it again from your server\'s setup.';

  @override
  String get connectCliMissing =>
      'The Claude command-line tool is not installed on your server. Install it there, then try again.';

  @override
  String get connectExpired =>
      'This sign-in expired or was replaced by a newer one. Tap Connect Claude to start again.';

  @override
  String get connectCodeRejected =>
      'The code was not accepted. Tap Connect Claude to sign in again, and paste the whole code.';

  @override
  String get connectNotAnthropic =>
      'Your server sent a sign-in address that is not Anthropic\'s, so it was not opened.';

  @override
  String get connectCertificateFailed =>
      'Your server\'s https certificate could not be verified. Check the server\'s https setup.';

  @override
  String connectFailedReason(String reason) {
    return 'Could not connect Claude. Your server said: $reason';
  }

  @override
  String get diagFixServerAddress =>
      'In Settings › AI Provider › Your own server, enter just the server\'s address, like https://your.server, then re-run.';

  @override
  String get diagServerKeyNotChecked =>
      'The upload key could not be checked: no usable answer came from your server.';

  @override
  String usualMoreActionsNamed(String name) {
    return 'More actions for $name';
  }

  @override
  String usualUnhideNamed(String name) {
    return 'Show again: $name';
  }

  @override
  String get autoScanBadServerAddress =>
      'Automatic logging is not running: your server address is not a valid web address, and Chopstats sends nothing to it. Enter just the server\'s address, like https://your.server, in AI Provider › Your own server.';

  @override
  String get diagBgStopBadAddress =>
      'Not run: the server address is not a valid web address.';

  @override
  String mealNoteRemoveNamed(String start) {
    return 'Remove note: $start';
  }

  @override
  String get assistWhyRange =>
      'Published as a range, not one number, so there is nothing to use as is. You can type the calories yourself.';

  @override
  String get assistAcceptNothing =>
      'These published numbers can\'t be used on this meal, so nothing was changed.';

  @override
  String get assistWhyLeftover =>
      'Leftovers were deducted from this meal — the published number is one whole serving, so it can\'t be used here.';

  @override
  String get assistWhyShare =>
      'You said you ate part of this meal — the published number is one whole serving, so it can only be used on the whole meal.';

  @override
  String get errServerKeyUnsendable =>
      'The upload key in Settings has a character that can\'t be sent — copy the key again.';

  @override
  String get reasonServerKeyUnsendable =>
      'the upload key has a character that can\'t be sent';

  @override
  String get nlCorrectionMealChanged =>
      '❌ That meal changed while I was working on your fix, so I left it as it is. Please send the fix again.';

  @override
  String get nlCorrectionMealDeleted =>
      '❌ That meal was deleted while I was working on your fix, so nothing was changed.';

  @override
  String get errServerCertificate =>
      'Your server\'s https certificate could not be verified: it may have expired or not be from an authority the phone trusts, or the phone\'s date may be wrong. The photo is kept and retried later.';

  @override
  String get errServerNotHttps =>
      'No https answer came from your server: the address may lead to its http port, or a Wi-Fi sign-in page may be answering. The photo is kept and retried later.';

  @override
  String get reasonServerCertificate =>
      'the server\'s https certificate could not be verified';

  @override
  String get reasonServerNotHttps => 'no https answer came from the server';

  @override
  String get reasonBadServerAddress =>
      'the server address is not a valid web address';

  @override
  String get diagServerCertificate =>
      'Your server\'s https certificate could not be verified.';

  @override
  String get diagFixServerCertificate =>
      'Check the https certificate on your server (it may have expired, or not be from an authority the phone trusts), and that the phone\'s date and time are right.';

  @override
  String get diagServerNotHttps => 'No https answer came from your server.';

  @override
  String get diagFixServerNotHttps =>
      'In Settings › AI Provider › Your own server, check that the address leads to the server\'s https port, not its http port (such as :5000), and sign in to the Wi-Fi if it asks you to. Then re-run.';

  @override
  String get outcomeLeftoverUpdated => 'Leftovers updated';

  @override
  String outcomeLeftoverUpdatedMsg(String summary) {
    return 'Leftovers updated: $summary';
  }

  @override
  String outcomeLeftoverRiseSummary(String name, String delta, String total) {
    return '$name — +$delta kcal, now ~$total kcal';
  }

  @override
  String outcomeLeftoverSameSummary(String name, String total) {
    return '$name — no change, still ~$total kcal';
  }

  @override
  String leftoverResultLineRise(String pct, String was, String now) {
    return 'Eaten ~$pct% — this meal goes from $was to $now kcal.';
  }

  @override
  String leftoverResultLineSame(String pct, String now) {
    return 'Eaten ~$pct% — no change, this meal stays at $now kcal.';
  }

  @override
  String get leftoverUpdateTitle => 'Update leftovers?';

  @override
  String get leftoverUpdated => 'Leftovers updated.';

  @override
  String get mealCardLeftoverUpdatedTitle => '🍽️ Leftovers updated';

  @override
  String get outcomeUndoLeftoverUpdateDone =>
      'Update undone — the earlier meal is back as it was.';

  @override
  String get diagKeyUnsendable =>
      'The saved key has a character that can\'t be sent (an invisible space or a letter picked up by a copy, perhaps), so nothing was sent with it.';

  @override
  String diagFixRecopyKeyFrom(String site) {
    return 'Copy the key again from $site, paste it in Settings, then re-run.';
  }

  @override
  String get errPhotoNotSaved =>
      'Chopstats couldn\'t save this photo\'s meal on this phone.';

  @override
  String get reasonPhotoNotSaved => 'it couldn\'t be saved on this phone';

  @override
  String get mealNoteReloadFailed =>
      'Couldn\'t load the updated meal, so your note wasn\'t sent. Try again.';

  @override
  String errServerNotReady(String gap, String setting) {
    String _temp0 = intl.Intl.selectLogic(gap, {
      'off': 'AI analysis is switched off on it',
      'cli': 'it has no claude command',
      'npx': 'it has no npx command (part of Node.js)',
      'other': '$setting is not set on it',
    });
    return 'Your server cannot run its AI: $_temp0.';
  }

  @override
  String autoScanPausedServer(String time) {
    return 'Watch Camera Roll is paused: your server cannot run its AI. Photos are kept — once that is fixed on the server, a passing Test This Provider resumes it now (next try: $time).';
  }

  @override
  String autoScanWaiting(String reason, String time) {
    return 'Watch Camera Roll is waiting ($reason). Photos are kept; next try: $time.';
  }

  @override
  String get mealCheckTitle => 'Quick check';

  @override
  String get mealCheckHint =>
      'A photo can\'t show these. One tap fixes the numbers.';

  @override
  String get mealCheckAte => 'I ate';

  @override
  String get mealCheckAteAll => 'All';

  @override
  String mealCheckShareSpoken(String share) {
    String _temp0 = intl.Intl.selectLogic(share, {
      'quarter': 'a quarter',
      'third': 'a third',
      'half': 'half',
      'threeQuarters': 'three quarters',
      'other': 'all',
    });
    return '$_temp0';
  }

  @override
  String get mealCheckOil => 'Oil & sauces';

  @override
  String get mealCheckOilNone => 'None';

  @override
  String get mealCheckOilLight => 'Light';

  @override
  String get mealCheckOilNormal => 'Normal';

  @override
  String get mealCheckOilHeavy => 'Heavy';

  @override
  String get mealCheckSugar => 'Sugar in the drink';

  @override
  String get mealCheckSugarNone => 'None';

  @override
  String get mealCheckSugarFull => 'Full';

  @override
  String mealCheckCounted(String grams, String kcal) {
    return 'About $grams g counted, $kcal kcal';
  }

  @override
  String mealCheckChipOil(String grams) {
    return 'Check the oil & sauces (~$grams g)';
  }

  @override
  String mealCheckChipSugar(String grams) {
    return 'Check the sugar (~$grams g)';
  }

  @override
  String get mealCheckChipShare => 'Shared dish? Set your share';

  @override
  String mealCardAte(String share) {
    return 'Ate $share';
  }

  @override
  String foodPortionAte(String portion, String share) {
    return '$portion, ate $share';
  }

  @override
  String foodNamePortionAte(String food, String portion, String share) {
    return '$food ($portion, ate $share)';
  }

  @override
  String foodNameAte(String food, String share) {
    return '$food (ate $share)';
  }

  @override
  String get settingsWelcomeBodyMainland =>
      'Chopstats uses Qwen to read food photos. Create an API key in Alibaba Cloud Model Studio, paste it (it saves as you type), then tap Test This Provider.\nThen turn on Watch Camera Roll and new food photos log themselves.';

  @override
  String get apiProviderFooterMainland =>
      'The key is stored on this phone. Alibaba Cloud charges by use, with a free amount for new accounts.';

  @override
  String watcherDisclosureBodyMainland(String provider, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: 'day',
    );
    return 'While Watch Camera Roll is on, every new photo in your library, plus the photos from the last $_temp0, is sent to $provider — including ones that are not food — so it can tell whether it is a meal. Each photo is one AI request: it uses your free amount first, if you have one, and is charged by use after that. You can turn this off any time.';
  }

  @override
  String get backgroundScanIosHintMainland =>
      'iPhone does not let Chopstats start when you take a photo. New photos are checked when you open Chopstats, or when iOS gives it a short background turn (iOS picks the time; it can be hours). A background turn lasts about 30 seconds: enough for a few photos at most. Swiping Chopstats away in the app switcher stops background turns until you open it again.';

  @override
  String errRegionBlockedMainland(String provider) {
    return '$provider is not available from your current network. Try another network.';
  }

  @override
  String autoScanPausedRegionMainland(String provider, String time) {
    return 'Watch Camera Roll is paused: $provider is not available from this network. Photos are kept — on another network, Test This Provider or add one photo via Log › From recent photos to resume now (next try: $time).';
  }

  @override
  String get errNetworkMainland =>
      'Could not reach the provider. Check your network, and that Wireless Data is on in iPhone Settings › Apps › Chopstats. The photo is kept and retried later.';

  @override
  String get wirelessDataOffMainland =>
      'If Chopstats is not allowed to use data, turn on Wireless Data in iPhone Settings › Apps › Chopstats.';

  @override
  String get diagIntroMainland =>
      'Checks your AI setup step by step and names exactly what is broken: configuration, network, key, account credit, reply format, and quota. Running the test uses up to three small AI requests.';

  @override
  String get diagEditionMainland =>
      'Build: App Store, mainland China. Its only AI service is Qwen.';

  @override
  String get diagFixVpnRegionMainland =>
      'Try another network, for example mobile data instead of Wi-Fi.';

  @override
  String get diagFixTopUpMainland =>
      'Add credit in the Alibaba Cloud console. If Model Studio is set to stop when the free amount is used up, turn that off and try again.';

  @override
  String get diagFixNetworkMainland =>
      'Check your network connection, and turn on Wireless Data in iPhone Settings › Apps › Chopstats. Then try again.';

  @override
  String get setupLinkMainland =>
      'This edition cannot connect to a server of your own. Nothing was changed.';

  @override
  String get aiModelRowMainland => 'AI model';

  @override
  String get filingRowMainland => 'App filing number';

  @override
  String get firstLaunchTitleMainland => 'Welcome to Chopstats';

  @override
  String get firstLaunchBodyMainland =>
      'Your food log is kept on this phone and, while iCloud Backup is on, copied to your own iCloud.\n\nPhotos and descriptions are sent to Alibaba Cloud (Qwen) only after you allow it, to estimate calories and nutrition.';

  @override
  String get firstLaunchKeptMainland =>
      'This edition uses Qwen only. The AI service you set up before stays saved on this phone.';

  @override
  String get firstLaunchButtonMainland => 'Get started';

  @override
  String get aiNumbersMainland =>
      'AI-generated nutrition info, for reference only';

  @override
  String get settingsRowWatchGlassesMainland => 'Smart Glasses Photos';

  @override
  String get captureMetaGlassesMainland => 'Smart glasses';

  @override
  String covGlassesOffCountMainland(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count smart glasses photos (switched off in Settings › Photos)',
      one: '1 smart glasses photo (switched off in Settings › Photos)',
    );
    return '$_temp0';
  }

  @override
  String get diagGlassesIntroMainland =>
      'The last 20 smart glasses photos from the past 14 days and what happened to each. Locations are never shown.';

  @override
  String get diagGlassesNoneMainland =>
      'No smart glasses photos in the past 14 days.';

  @override
  String lighterModelOffer(String model) {
    return 'Gemini\'s simpler model $model has its own daily limit, so you can go on now. Its estimates can be rougher. It stays in use until you change it back.';
  }

  @override
  String get lighterModelUse => 'Use simpler model';

  @override
  String lighterModelInUse(String model) {
    return 'Now using $model. You can change it back in Settings › AI Provider › API Key.';
  }

  @override
  String settingsPhotosFooterOff(String provider, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: 'day',
    );
    return 'Logs new food photos by itself. While it is on, new photos are sent to $provider, food or not. Turning it on also sends the photos of the last $_temp0.';
  }

  @override
  String settingsPhotosFooterOnIos(String provider) {
    return 'New photos are sent to $provider, food or not. They are checked when you open Chopstats, and now and then in the background; iOS decides when.';
  }

  @override
  String settingsPhotosFooterOnAndroid(String provider) {
    return 'New photos are sent to $provider, food or not. They are checked when you open Chopstats, and in the background when Android allows it.';
  }

  @override
  String settingsPhotosFooterOnOpen(String provider) {
    return 'New photos are sent to $provider, food or not. They are checked when you open Chopstats.';
  }

  @override
  String get settingsNearCopiesFooter =>
      'Of two almost identical photos taken within 3 minutes, usually only one is sent.';

  @override
  String get settingsRowCoverageHint => 'Find photos that were not logged';

  @override
  String apiKeyGet(String provider) {
    return 'Get your $provider key';
  }

  @override
  String apiKeyHowTo(String site, String provider) {
    return 'Opens $site in your browser. Sign in, create a key, copy it, then come back and tap Paste. The key is then checked with $provider; no meal data is sent.';
  }

  @override
  String get apiKeyPaste => 'Paste';

  @override
  String get apiKeyPasteNew => 'Paste a new key';

  @override
  String get apiKeyPasteNothing => 'No API key found to paste';

  @override
  String apiKeyPasteNothingFix(String site) {
    return 'Copy the key at $site, then tap Paste again.';
  }

  @override
  String apiKeyOfOther(String provider) {
    return 'This is a key for $provider';
  }

  @override
  String apiKeyOfOtherNotSaved(String provider) {
    return 'It does not work with $provider, so it was not saved.';
  }

  @override
  String apiKeyNotOfThis(String provider) {
    return 'This is not a $provider key';
  }

  @override
  String get apiKeyNotOfThisFix =>
      'Choose its service in the list on this page, then paste it again. It was not saved or sent.';

  @override
  String apiKeyNotAllowed(String provider) {
    return 'Key saved. It is checked once you allow sending to $provider.';
  }

  @override
  String get apiKeyCheck => 'Check the key';

  @override
  String get apiKeyRestore => 'Put the old key back';

  @override
  String apiKeySwitchTo(String provider) {
    return 'Switch to $provider';
  }

  @override
  String get apiKeyChecking => 'Checking the key…';

  @override
  String get apiKeyWorks => 'Key works';

  @override
  String get apiKeyWorksNext =>
      'You can now log meals from a photo or a description.';

  @override
  String apiKeyRefused(String provider) {
    return '$provider did not accept this key';
  }

  @override
  String get apiKeyRefusedFix =>
      'Copy the whole key again, or create a new one, and paste it.';

  @override
  String get apiKeySavedNotChecked =>
      'The key is saved, but it could not be checked.';

  @override
  String apiKeyServiceDown(String provider) {
    return '$provider was reached, but it is not working properly right now. Your connection is fine. Try again in a few minutes.';
  }

  @override
  String get apiKeyPickModel => 'Pick another model below.';

  @override
  String get apiKeyModelNotActivated =>
      'The key works, but this model is not activated yet.';

  @override
  String get apiKeyActivateDoubao =>
      'Activate it on the model activation page of the Volcengine console, then tap Retry.';

  @override
  String get apiKeyFooterQwenMainland =>
      'From bailian.console.aliyun.com (Alibaba Cloud Model Studio → API-KEY). New accounts get ~1M free tokens per model. Stored securely on this phone.';

  @override
  String get summaryOffFooter => 'A notification each day with what you ate.';

  @override
  String diagBgRunLoggedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos logged',
      one: '1 photo logged',
    );
    return '$_temp0';
  }

  @override
  String diagBgRunLaterCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count left for the next scan',
      one: '1 left for the next scan',
    );
    return '$_temp0';
  }

  @override
  String diagBgRunNoneLogged(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos checked, none logged',
      one: '1 photo checked, none logged',
    );
    return '$_temp0';
  }

  @override
  String get diagBgRunNoNewPhotos => 'No new photos';

  @override
  String get diagBgRunsIntroShort =>
      'What the last scans did while the app was closed, newest first.';

  @override
  String outcomeQuotaPausedLighterMsg(
    String model,
    String time,
    String lighter,
  ) {
    return 'The daily limit of $model is used up until $time, so this photo was not sent. The simpler model $lighter has its own limit: use it to analyze the photo now, or log this meal yourself. Its estimates can be rougher, and it stays in use until you change it back.';
  }

  @override
  String get describeOnToday => 'Goes on today\'s list.';

  @override
  String get describeDayLabel => 'Log this meal on';

  @override
  String get describeDayLabelMeals => 'Log these meals on';

  @override
  String get describeNow => 'Now';

  @override
  String describeYesterday(String date) {
    return 'Yesterday, $date';
  }

  @override
  String describeDayTime(String day, String time) {
    return '$day, $time';
  }

  @override
  String get errModelNotFree =>
      'Google has no free requests for this model. Choose another model in Settings, or turn on billing in Google AI Studio.';

  @override
  String describedQuotaPausedLighter(String time, String model) {
    return 'Gemini\'s daily limit was reached, so requests are paused until $time. The simpler model $model has its own limit: use it to go on now. Its estimates can be rougher, and it stays in use until you change it back.';
  }

  @override
  String get editorTimeTitle => 'Time';

  @override
  String get restaurantRowPaused => 'Paused';

  @override
  String get restaurantRowUnavailable => 'Unavailable';

  @override
  String get backupICloudFooterQuota =>
      'Your meals are not reaching iCloud, so they may not come back after a reinstall, or on a new iPhone that does not get this iPhone\'s data from a backup or a transfer. Free some iCloud storage, or export a file before either and import it afterwards. API keys are never included, and the developer receives nothing.';

  @override
  String get backupDoneUploading =>
      'Saved to iCloud Drive. Keep this iPhone online until it has uploaded.';
}
