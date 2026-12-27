import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @tabToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get tabToday;

  /// No description provided for @tabHistory.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get tabHistory;

  /// No description provided for @tabBody.
  ///
  /// In en, this message translates to:
  /// **'Body'**
  String get tabBody;

  /// No description provided for @tabSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get tabSettings;

  /// No description provided for @kcalAmount.
  ///
  /// In en, this message translates to:
  /// **'{kcal} kcal'**
  String kcalAmount(String kcal);

  /// One food item under a meal card, after a bullet: the item name, then its calories already formatted by kcalAmount. zh uses a full-width colon.
  ///
  /// In en, this message translates to:
  /// **'{name}: ~{kcal}'**
  String mealItemLine(String name, String kcal);

  /// No description provided for @mealsToday.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 meal today} other{{count} meals today}}'**
  String mealsToday(int count);

  /// No description provided for @ringKcalToday.
  ///
  /// In en, this message translates to:
  /// **'kcal today'**
  String get ringKcalToday;

  /// Screen-reader sentence for the Today ring when there is no typical day yet.
  ///
  /// In en, this message translates to:
  /// **'{kcal} kcal eaten today'**
  String ringSemantics(String kcal);

  /// Screen-reader sentence for the Today ring at or under the typical day. {typical} is the Typical row's number; {burnClause} is ringSemanticsBurn when Garmin active burn extends the budget, else empty.
  ///
  /// In en, this message translates to:
  /// **'{kcal} kcal eaten today, of a {typical} kcal typical day{burnClause}'**
  String ringSemanticsTypical(String kcal, String typical, String burnClause);

  /// Screen-reader sentence for the Today ring above the typical day. Neutral wording: the ring has no shame state. {typical} is the Typical row's number; {burnClause} is ringSemanticsBurn when Garmin active burn extends the budget, else empty.
  ///
  /// In en, this message translates to:
  /// **'{kcal} kcal eaten today, of a {typical} kcal typical day{burnClause} (above typical)'**
  String ringSemanticsAboveTypical(
    String kcal,
    String typical,
    String burnClause,
  );

  /// Clause inserted into the ring's screen-reader sentence right after the typical day when Garmin active burn is above zero (the budget is typical + burn). Starts with its own separator.
  ///
  /// In en, this message translates to:
  /// **', plus {burn} kcal active burn'**
  String ringSemanticsBurn(String burn);

  /// Snackbar action when the privacy policy could not be opened: copies its address to the clipboard.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get privacyCopyAction;

  /// Today, the small line at the foot of the totals card: the median day of the last 7, which the ring compares today with. Context only: not a goal, no 'left' and no 'over'.
  ///
  /// In en, this message translates to:
  /// **'Your typical day: ~{kcal} kcal'**
  String todayTypicalLine(String kcal);

  /// Today, in the place of todayTypicalLine while fewer than 3 of the last 7 days have meals: why the ring is empty.
  ///
  /// In en, this message translates to:
  /// **'After 3 days of meals, the ring compares today with your typical day.'**
  String get todayTypicalLater;

  /// Today, the first line of the row under the totals while photos picked in Recent photos are analyzed and that screen was left. current is the one being analyzed, from 1. No full stop: todayPickedNote is the line under it. The form for one photo is also what a screen reader calls the row.
  ///
  /// In en, this message translates to:
  /// **'{total, plural, =1{Analyzing the photo you picked} other{Analyzing your photos: {current} of {total}}}'**
  String todayPickedChecking(int current, int total);

  /// Today, the second, smaller line of the todayPickedChecking row. A tap on the row opens Recent photos.
  ///
  /// In en, this message translates to:
  /// **'The result shows here when it is ready.'**
  String get todayPickedNote;

  /// Today, the first line of the row for photos picked in Recent photos that could not be sent (no connection, a refused key) once that screen was left. The reason stands under it, then retry; a tap on the row opens Recent photos. No full stop.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 picked photo not analyzed yet} other{{count} picked photos not analyzed yet}}'**
  String todayPickedWaiting(int count);

  /// Today, the x of the todayPickedWaiting row, for a screen reader and as its tooltip: the app forgets that these photos were picked. The photos themselves stay in the library.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Don\'t log this photo} other{Don\'t log these photos}}'**
  String todayPickedRemove(int count);

  /// The message after the x of the todayPickedWaiting row, with assistUndo.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{This photo will not be logged.} other{These photos will not be logged.}}'**
  String todayPickedRemoved(int count);

  /// No description provided for @todayEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No meals logged yet today.'**
  String get todayEmptyTitle;

  /// Today with no meal yet and none in the last 7 days, while Watch Camera Roll is off. The todayTurnOnWatch button stands under it. Uses fabLog and settingsRowWatch.
  ///
  /// In en, this message translates to:
  /// **'Tap \"Log\" below to add one from a photo, a description or by hand. With \"Watch Camera Roll\" on, new food photos log themselves.'**
  String get todayEmptyHint;

  /// Button under todayEmptyHint: goes to Settings and turns the settingsRowWatch switch on, which asks what it always asks first.
  ///
  /// In en, this message translates to:
  /// **'Turn on Watch Camera Roll'**
  String get todayTurnOnWatch;

  /// todayEmptyHint while Watch Camera Roll is on: without the advice to turn it on. Uses fabLog.
  ///
  /// In en, this message translates to:
  /// **'Tap \"Log\" below to add one from a photo, a description or by hand.'**
  String get todayEmptyHintWatching;

  /// todayEmptyHint once Watch Camera Roll is on, as long as there is no meal of the last 7 days: what the user turned on works from here. Uses settingsRowWatch and fabLog.
  ///
  /// In en, this message translates to:
  /// **'\"Watch Camera Roll\" is on: new food photos log themselves. You can also tap \"Log\" below to add a meal.'**
  String get todayEmptyHintWatchOn;

  /// Today with no meal yet, instead of todayEmptyHint (and of todayEmptyHintPlay), while no AI service is set up: no API key, or no address or upload key for the user's own server. The setUpAi button stands under it. Uses fabLog.
  ///
  /// In en, this message translates to:
  /// **'Set up an AI service once, and it estimates meals from a photo or a description. Or tap \"Log\" below to enter one by hand.'**
  String get todayEmptyHintNoAi;

  /// Button that opens the settings page where the missing API key (or the own server's address and upload key) goes: under todayEmptyHintNoAi on Today, and in the picked-photo dialog titled outcomeNotSetUp, where the photo is analyzed after the user comes back.
  ///
  /// In en, this message translates to:
  /// **'Set up AI'**
  String get setUpAi;

  /// No description provided for @fabLog.
  ///
  /// In en, this message translates to:
  /// **'Log'**
  String get fabLog;

  /// No description provided for @shareDayTooltip.
  ///
  /// In en, this message translates to:
  /// **'Share today as an image'**
  String get shareDayTooltip;

  /// Today: snackbar when Share today as an image fails (drawing the image, saving it, or opening the share sheet); the button can be tapped again (the raw error goes to the debug log only).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t share today as an image. Try again.'**
  String get shareDayFailed;

  /// shareDayTooltip on the page of a day in History.
  ///
  /// In en, this message translates to:
  /// **'Share this day as an image'**
  String get shareThisDayTooltip;

  /// shareDayFailed on the page of a day in History.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t share this day as an image. Try again.'**
  String get shareThisDayFailed;

  /// No description provided for @historyAverage.
  ///
  /// In en, this message translates to:
  /// **'Average: ~{kcal} kcal / day'**
  String historyAverage(String kcal);

  /// History: under historyAverage at the top of the card, while today has meals that are left out of that average because the day is not over. Also on the page of this week or month.
  ///
  /// In en, this message translates to:
  /// **'Doesn\'t include today yet.'**
  String get historyAverageWithoutToday;

  /// History: under historyAverage at the top of the card, when some of its days have less than a third of the calories of a usual one, as a day does on which only breakfast was logged. How many they are, and the average without them. It speaks of the log, not of the person. kcal is kcalAmount ('1,950 kcal').
  ///
  /// In en, this message translates to:
  /// **'{days, plural, =1{1 day has little logged. Without it: ~{kcal}.} other{{days} days have little logged. Without them: ~{kcal}.}}'**
  String historyAverageUnfinished(int days, String kcal);

  /// History: on the line under historyAverage, how it differs from the average of as many days before the range; shown when both have enough days with meals. It is a plain fact: neither direction is praised. The kcal are whole and never below zero.
  ///
  /// In en, this message translates to:
  /// **'{direction, select, up{Up {change} kcal from the {days} days before.} down{Down {change} kcal from the {days} days before.} other{The same as the {days} days before.}}'**
  String historyAverageChange(String direction, String change, int days);

  /// History: under the calories of the chart's bar that was tapped, when the bar stands for a week or a month.
  ///
  /// In en, this message translates to:
  /// **'Average per day'**
  String get historyAveragePerDay;

  /// Tooltip of the close button beside the chart's bar that was tapped in History: the average comes back in its place.
  ///
  /// In en, this message translates to:
  /// **'Show the average'**
  String get historyShowAverage;

  /// Tooltip of the calendar button in History's title bar: it opens a calendar, and the day chosen there opens.
  ///
  /// In en, this message translates to:
  /// **'Go to a day'**
  String get historyGoToDay;

  /// No description provided for @historyNoMeals.
  ///
  /// In en, this message translates to:
  /// **'no meals logged'**
  String get historyNoMeals;

  /// No description provided for @historyEmpty.
  ///
  /// In en, this message translates to:
  /// **'No meals logged in the past {days} days.'**
  String historyEmpty(int days);

  /// History before the first meal was ever logged, in place of historyEmpty.
  ///
  /// In en, this message translates to:
  /// **'No meals yet. Every day you log will be listed here.'**
  String get historyEmptyLog;

  /// History, and Body's weight chart: the last of the four ranges above it (7 days, 30 days, 90 days, All), every day ever logged. The other three are lookbackDays.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get historyRangeAll;

  /// History: under the calorie chart when a bar stands for a week: the average of that week's days with meals, without today while it is not over. The rows below are days, so a bar is the only way to a week's page.
  ///
  /// In en, this message translates to:
  /// **'Each bar is one week\'s daily average. Tap a bar to see that week.'**
  String get historyBarsWeekly;

  /// The first sentence of historyBarsWeekly, for a bar that stands for a month: each month has a row below that opens it.
  ///
  /// In en, this message translates to:
  /// **'Each bar is one month\'s daily average.'**
  String get historyBarsMonthly;

  /// History: what a screen reader says for the bar chart, a picture, where each bar is a day or a month (not shown on screen). The first and the last day drawn, the highest and the lowest bar with its unit, and the day or month of each.
  ///
  /// In en, this message translates to:
  /// **'Calorie chart from {from} to {to}: highest {highest} ({highestOn}), lowest {lowest} ({lowestOn})'**
  String historyChartSemantics(
    String from,
    String to,
    String highest,
    String highestOn,
    String lowest,
    String lowestOn,
  );

  /// Finds logged meals by name: the title of the page, and the tooltip of the button in History's title bar that opens it.
  ///
  /// In en, this message translates to:
  /// **'Search meals'**
  String get historySearch;

  /// The hint in the search field of Search meals: what can be typed.
  ///
  /// In en, this message translates to:
  /// **'Food, meal or restaurant'**
  String get historySearchHint;

  /// Over the meals that Search meals found: how many, and how long ago the newest one was. meals is reportMeals ('168 meals').
  ///
  /// In en, this message translates to:
  /// **'{meals}, {days, plural, =0{the last one today} =1{the last one yesterday} other{the last one {days} days ago}}'**
  String historySearchFound(String meals, int days);

  /// historySearchFound for a single meal.
  ///
  /// In en, this message translates to:
  /// **'{meals}, {days, plural, =0{today} =1{yesterday} other{{days} days ago}}'**
  String historySearchFoundOne(String meals, int days);

  /// Search meals: the heading over the meals that have the letters typed only as a part of another word, below those that have the word itself. 'egg' is typed: 'Fried egg' is above it, 'Eggplant' under it.
  ///
  /// In en, this message translates to:
  /// **'Inside another word'**
  String get historySearchInWords;

  /// Under the search field, in place of the list, when no logged meal has the words typed. query is what is typed.
  ///
  /// In en, this message translates to:
  /// **'No meals match “{query}”.'**
  String historySearchNone(String query);

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @bodyWeightHeader.
  ///
  /// In en, this message translates to:
  /// **'Weight'**
  String get bodyWeightHeader;

  /// No description provided for @bodyMeasurementsHeader.
  ///
  /// In en, this message translates to:
  /// **'Measurements'**
  String get bodyMeasurementsHeader;

  /// No description provided for @bodyHistoryHeader.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get bodyHistoryHeader;

  /// No description provided for @bodyOnDate.
  ///
  /// In en, this message translates to:
  /// **'on {date}'**
  String bodyOnDate(String date);

  /// Body: yesterday, standing alone where a date would (under the latest weight, in the Log sheet's date row).
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get bodyYesterday;

  /// Body: a weight against the one before it, which was yesterday's: under the latest weight on the page, and under the Weight field of the Log sheet while a number is typed. A plain fact: neither direction is praised.
  ///
  /// In en, this message translates to:
  /// **'{direction, select, up{{change} more than yesterday} down{{change} less than yesterday} other{Same as yesterday}}'**
  String bodyThanYesterday(String direction, String change);

  /// Body: as bodyThanYesterday, when the weight before is from an earlier day; {date} is a short date such as 'Oct 28'.
  ///
  /// In en, this message translates to:
  /// **'{direction, select, up{{change} more than on {date}} down{{change} less than on {date}} other{Same as on {date}}}'**
  String bodyThanOn(String direction, String change, String date);

  /// Body, Log sheet: under the empty Weight field, the last weight logged before the day being logged, when it is yesterday's.
  ///
  /// In en, this message translates to:
  /// **'Last: {weight} yesterday'**
  String bodyLastYesterday(String weight);

  /// Body, Log sheet: as bodyLastYesterday, when that weight is from an earlier day; {date} is a short date such as 'Oct 28'.
  ///
  /// In en, this message translates to:
  /// **'Last: {weight} on {date}'**
  String bodyLastOn(String weight, String date);

  /// Body: heading over one month of the list of days, with the average of the month's weights when there are three or more.
  ///
  /// In en, this message translates to:
  /// **'{month} · average {average}'**
  String bodyMonthAverage(String month, String average);

  /// Body: the average of one month's weigh-ins, on the row and the page of an earlier month, before bodyMonthWeighIns: 'Average 75.2 kg · 26 weigh-ins'.
  ///
  /// In en, this message translates to:
  /// **'Average {average}'**
  String bodyMonthMean(String average);

  /// Body: how many days of a month have a weight.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 weigh-in} other{{count} weigh-ins}}'**
  String bodyMonthWeighIns(int count);

  /// Body: in place of bodyMonthMean and bodyMonthWeighIns for a month with waist, chest or hip measurements and no weight.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day with measurements} other{{count} days with measurements}}'**
  String bodyMonthMeasured(int count);

  /// Body: over the months before the last one, a row each, which open their days.
  ///
  /// In en, this message translates to:
  /// **'Earlier'**
  String get bodyEarlierHeader;

  /// One shared footnote under the Body measurements when every row was measured on the same day; {date} is a short localized date such as 'Oct 28'. For today and yesterday tabToday or bodyYesterday stands alone in its place.
  ///
  /// In en, this message translates to:
  /// **'as of {date}'**
  String bodyAsOf(String date);

  /// Body: bodyAsOf when every change beside the measurements also counts from one day, {since}. Both are short dates such as 'Oct 28'; {date} can also be tabToday or bodyYesterday.
  ///
  /// In en, this message translates to:
  /// **'{date}, change since {since}'**
  String bodyAsOfSince(String date, String since);

  /// No description provided for @bodyNoChange.
  ///
  /// In en, this message translates to:
  /// **'no change'**
  String get bodyNoChange;

  /// Body: on the weight card, under the average weight of the last 7 days up to today; shown with three or more weights in them. The dash before it is the line of the chart below.
  ///
  /// In en, this message translates to:
  /// **'7-day average'**
  String get bodyAverageLabel;

  /// Body: under bodyAverageLabel, the change from the average of the 7 days before; shown when they have three weights too. It is a plain fact: neither direction is praised.
  ///
  /// In en, this message translates to:
  /// **'{direction, select, up{{change} more in a week} down{{change} less in a week} other{Same as the week before}}'**
  String bodyAverageChange(String direction, String change);

  /// Body: on the weight card while only one weight is logged, where the chart will stand.
  ///
  /// In en, this message translates to:
  /// **'The chart starts with your second weigh-in.'**
  String get bodyChartStarts;

  /// Body: in place of the weight chart when the range chosen above it (7, 30 or 90 days) holds no weight, or one, which is not enough for a line. count is 0 or 1.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No weight logged in the past {days} days.} other{Only one weight logged in the past {days} days.}}'**
  String bodyRangeFew(int count, int days);

  /// Body: what a screen reader says for the weight chart, a picture. The first and the last date drawn, and the two weights that have their number on it. Not shown on screen.
  ///
  /// In en, this message translates to:
  /// **'Weight chart from {from} to {to}: highest {highest}, lowest {lowest}'**
  String bodyChartSemantics(
    String from,
    String to,
    String highest,
    String lowest,
  );

  /// Body: bodyChartSemantics when the chart's line is the 7-day average: also where that line starts and ends.
  ///
  /// In en, this message translates to:
  /// **'Weight chart from {from} to {to}: highest {highest}, lowest {lowest}, 7-day average from {first} to {last}'**
  String bodyChartSemanticsAverage(
    String from,
    String to,
    String highest,
    String lowest,
    String first,
    String last,
  );

  /// No description provided for @bodyWaist.
  ///
  /// In en, this message translates to:
  /// **'Waist'**
  String get bodyWaist;

  /// No description provided for @bodyChest.
  ///
  /// In en, this message translates to:
  /// **'Chest'**
  String get bodyChest;

  /// No description provided for @bodyHip.
  ///
  /// In en, this message translates to:
  /// **'Hip'**
  String get bodyHip;

  /// No description provided for @bodyWaistShort.
  ///
  /// In en, this message translates to:
  /// **'W'**
  String get bodyWaistShort;

  /// No description provided for @bodyChestShort.
  ///
  /// In en, this message translates to:
  /// **'C'**
  String get bodyChestShort;

  /// No description provided for @bodyHipShort.
  ///
  /// In en, this message translates to:
  /// **'H'**
  String get bodyHipShort;

  /// Body: what a screen reader says for a change drawn as '▼ 0.4 kg' or '▲ +0.4 kg': it does not read the triangle. Not shown on screen.
  ///
  /// In en, this message translates to:
  /// **'{direction, select, up{up {change}} other{down {change}}}'**
  String bodyChangeSpoken(String direction, String change);

  /// Body: over a chart (of the weight, or of the waist, chest or hip), the change from the first value it draws to the last; date is the first one's day. A plain fact: neither direction is praised.
  ///
  /// In en, this message translates to:
  /// **'{direction, select, up{Up {change} since {date}} down{Down {change} since {date}} other{No change since {date}}}'**
  String bodyRangeChange(String direction, String change, String date);

  /// Body: bodyRangeChange when the weight chart's line is the 7-day average (bodyAverageLabel): the change between the two ends of that line. Some days after the last weigh-in a dash of the line stands before it.
  ///
  /// In en, this message translates to:
  /// **'{direction, select, up{7-day average up {change} since {date}} down{7-day average down {change} since {date}} other{7-day average unchanged since {date}}}'**
  String bodyRangeAverage(String direction, String change, String date);

  /// Body, the page of one measurement (waist, chest or hip): in place of its chart when the range chosen above it (7, 30 or 90 days) holds no value, or one, which is not enough for a line. count is 0 or 1.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{Not measured in the past {days} days.} other{Measured only once in the past {days} days.}}'**
  String bodyGirthFew(int count, int days);

  /// Body, the page of one measurement: what a screen reader says for its chart, as bodyChartSemantics does for the weight. name is bodyWaist, bodyChest or bodyHip. Not shown on screen.
  ///
  /// In en, this message translates to:
  /// **'{name} chart from {from} to {to}: largest {largest}, smallest {smallest}'**
  String bodyGirthChartSemantics(
    String name,
    String from,
    String to,
    String largest,
    String smallest,
  );

  /// No description provided for @bodyEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No body data yet.'**
  String get bodyEmptyTitle;

  /// No description provided for @bodyEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Tap Log to record your weight or your waist, chest and hip measurements.'**
  String get bodyEmptyHint;

  /// Title of the Body tab's Log sheet for a day with nothing logged; the day stands in the row under it.
  ///
  /// In en, this message translates to:
  /// **'Log weight'**
  String get bodySheetLogTitle;

  /// Title of the Body tab's Log sheet for a day that has a weight or measurements; the day stands in the row under it.
  ///
  /// In en, this message translates to:
  /// **'Edit entry'**
  String get bodySheetEditTitle;

  /// Body, Log sheet: small heading over the Waist, Chest and Hip fields. Any of them may be left empty.
  ///
  /// In en, this message translates to:
  /// **'Measurements (optional)'**
  String get bodySheetMeasurements;

  /// Label of the row at the top of the Log body sheet that shows the day being logged; tapping it opens a date picker.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get bodySheetDate;

  /// Asked when the user picks another day in the Log body sheet after typing values, and that day already has an entry; {date} is a short date such as 'Oct 28'.
  ///
  /// In en, this message translates to:
  /// **'Switch to {date}?'**
  String bodySheetSwitchTitle(String date);

  /// No description provided for @bodySheetSwitchBody.
  ///
  /// In en, this message translates to:
  /// **'That day already has an entry. What you typed here is not saved and will be discarded.'**
  String get bodySheetSwitchBody;

  /// No description provided for @bodySheetDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get bodySheetDiscard;

  /// No description provided for @bodyFieldWeight.
  ///
  /// In en, this message translates to:
  /// **'Weight'**
  String get bodyFieldWeight;

  /// Log weight sheet: what a screen reader calls a number field, whose unit (kg, lb, cm, in) is drawn beside the number: 'Weight, kilograms'. Never drawn itself. The visible label stays first, for Voice Control.
  ///
  /// In en, this message translates to:
  /// **'{label}, {unit, select, kg{kilograms} lb{pounds} cm{centimeters} other{inches}}'**
  String bodyFieldWithUnit(String label, String unit);

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @saving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get saving;

  /// No description provided for @bodyErrNotNumber.
  ///
  /// In en, this message translates to:
  /// **'{label}: \"{raw}\" is not a number.'**
  String bodyErrNotNumber(String label, String raw);

  /// No description provided for @bodyErrBounds.
  ///
  /// In en, this message translates to:
  /// **'{label} must be between {min} and {max}.'**
  String bodyErrBounds(String label, String min, String max);

  /// No description provided for @bodyErrEmpty.
  ///
  /// In en, this message translates to:
  /// **'Enter at least one value.'**
  String get bodyErrEmpty;

  /// No description provided for @bodyDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete {date}?'**
  String bodyDeleteTitle(String date);

  /// No description provided for @bodyDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'Removes the {what} recorded for this day.'**
  String bodyDeleteBody(String what);

  /// No description provided for @bodyDeleteWeight.
  ///
  /// In en, this message translates to:
  /// **'weight'**
  String get bodyDeleteWeight;

  /// No description provided for @bodyDeleteMeasurements.
  ///
  /// In en, this message translates to:
  /// **'measurements'**
  String get bodyDeleteMeasurements;

  /// No description provided for @bodyDeleteBoth.
  ///
  /// In en, this message translates to:
  /// **'weight and measurements'**
  String get bodyDeleteBoth;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @settingsWelcomeTitle.
  ///
  /// In en, this message translates to:
  /// **'Set up AI to start logging'**
  String get settingsWelcomeTitle;

  /// No description provided for @settingsWelcomeBody.
  ///
  /// In en, this message translates to:
  /// **'An AI service reads your food photos. You need its API key, a kind of password from its website. For Google Gemini, a Google account is enough to start free in most countries.\nThen turn on Watch Camera Roll and new food photos log themselves.'**
  String get settingsWelcomeBody;

  /// No description provided for @settingsSectionAi.
  ///
  /// In en, this message translates to:
  /// **'AI'**
  String get settingsSectionAi;

  /// No description provided for @settingsAiFooterPaused.
  ///
  /// In en, this message translates to:
  /// **'Analyses are paused — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). New photos are kept and retried automatically. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the model, key or provider on the AI Provider page.'**
  String get settingsAiFooterPaused;

  /// No description provided for @providerQuotaPaused.
  ///
  /// In en, this message translates to:
  /// **'Analyses are paused — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). New photos are kept and retried automatically. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the key or provider.'**
  String get providerQuotaPaused;

  /// Banner on the AI Provider page itself, so unlike settingsAiFooterPaused it does not point at that page. {time} is when the pause lifts, with its day, as timeToday and timeTomorrow write it ('Tomorrow 4:00 PM'), or further out the month and day before the clock ('Dec 4 4:00 PM').
  ///
  /// In en, this message translates to:
  /// **'Analyses are paused until {time} — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). New photos are kept and retried automatically. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the key or provider.'**
  String providerQuotaPausedUntil(String time);

  /// No description provided for @settingsAiFooter.
  ///
  /// In en, this message translates to:
  /// **'Photos are analyzed by the provider you pick. Its key is stored on this phone and sent only to that provider.'**
  String get settingsAiFooter;

  /// No description provided for @settingsRowAiProvider.
  ///
  /// In en, this message translates to:
  /// **'AI Provider'**
  String get settingsRowAiProvider;

  /// No description provided for @settingsSectionPhotos.
  ///
  /// In en, this message translates to:
  /// **'Photos'**
  String get settingsSectionPhotos;

  /// No description provided for @settingsRowWatch.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll'**
  String get settingsRowWatch;

  /// Settings > Photos switch under Watch Camera Roll (design G3): whether the automatic scan logs photos taken with Meta glasses (recognized by file name, album or EXIF). Off: they are not offered; photos added on purpose still are. Kept short: the title shares its line with the switch, and 'Include Meta glasses photos' was cut at 390 pt (row_fit_layout_test).
  ///
  /// In en, this message translates to:
  /// **'Meta Glasses Photos'**
  String get settingsRowWatchGlasses;

  /// Settings > Photos switch under Watch Camera Roll, shown while that is on: a notification for each meal logged automatically (mealCardSavedTitle). On by default. The daily summary has its own switch. Kept short: the title shares its line with the switch, and 'notifications' broke inside the word at the largest text size.
  ///
  /// In en, this message translates to:
  /// **'Notify When Logged'**
  String get settingsRowMealCards;

  /// Settings > Photos: red hint under Notify When Logged while that is on, the daily summary is off and the phone does not allow the app's notifications. Followed by the openSystemSettings button.
  ///
  /// In en, this message translates to:
  /// **'Notifications are off, so nothing tells you when a meal is logged.'**
  String get mealCardsOffHint;

  /// As mealCardsOffHint, in grey, while the app has not asked for the permission. Followed by the notificationsAllowAction button.
  ///
  /// In en, this message translates to:
  /// **'To be told when a meal is logged, allow notifications.'**
  String get mealCardsAllowHint;

  /// Settings > Photos switch under Meta glasses photos (the near-copy rule, on by default): an automatic photo that looks the same as one taken within 3 minutes of it, which already has a verdict, is not sent or logged; Edit meal shows it under that meal (editorSimilarPhotos). Off: every photo is sent as before. Photos added on purpose are never skipped. Kept short: the title shares its line with the switch, and 'Skip near-copies of a photo' was cut at 375 and 390 pt (row_fit_layout_test).
  ///
  /// In en, this message translates to:
  /// **'Skip Near-Copy Photos'**
  String get settingsRowSkipNearCopies;

  /// No description provided for @watcherDisclosureTitle.
  ///
  /// In en, this message translates to:
  /// **'Photos will be sent to your AI service'**
  String get watcherDisclosureTitle;

  /// One-time notice before Watch Camera Roll is first turned on (App Store 5.1.2(i)), shown ABOVE aiConsentBody in the same dialog — which already says the developer receives nothing, so this text does not repeat it. {provider} is the current AI provider's display name, e.g. Gemini or Claude (server). {days} is the lookback window the enable sweeps right away.
  ///
  /// In en, this message translates to:
  /// **'While Watch Camera Roll is on, every new photo in your library, plus the photos from the last {days, plural, =1{day} other{{days} days}}, is sent to {provider} — including ones that are not food — so it can tell whether it is a meal. Each photo is one AI request, so a free tier\'s daily limit can run out during this first catch-up, and on some free tiers (Gemini\'s, for example) the AI company may use the photos to improve its AI and let people review them; check its terms or turn on billing. You can turn this off any time.'**
  String watcherDisclosureBody(String provider, int days);

  /// No description provided for @watcherDisclosureContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get watcherDisclosureContinue;

  /// Consent dialog (App Store 5.1.2(i)) shown before meal data first goes to an AI recipient from a foreground action: picking a photo, a photo shared into the app, Describe or Fix a meal, Leftovers, Test This Provider, Photo Coverage. Asked again for each new recipient.
  ///
  /// In en, this message translates to:
  /// **'Allow AI analysis?'**
  String get aiConsentTitle;

  /// Title of the same consent dialog (aiConsentBody, Not now / Allow), asked ONCE more when the current recipient was allowed under an older consent text (core/ai_consent.dart aiConsentWordingVersion): by the app shell on a launch or return to the app for a version-1 grant (the text now also says a photo taken before 4 a.m. carries the day before's meals, which are sent only after Allow; Not now keeps the older permission as it was), and at the first note sent in Edit meal for a grant from before version 3 (aiConsentUpdateLeadMealNote; Not now sends no note and is asked again at the next one).
  ///
  /// In en, this message translates to:
  /// **'What Chopstats sends has changed'**
  String get aiConsentUpdateTitle;

  /// First paragraph of the aiConsentUpdateTitle dialog for a version-1 grant, above aiConsentUpdateLeadMealNote, the camera-roll notice (while Watch Camera Roll is on) and aiConsentBody: names what changed, so the user need not find it in the full text. Must stay true to AppSettings.previousDayLeftoverContext (a version-1 grant sends that day's meals only) and to aiConsentNotNow's label.
  ///
  /// In en, this message translates to:
  /// **'New: a photo taken before 4 a.m. now also carries a short summary of the day before\'s meals, so leftovers from a late dinner are recognized. Until you allow it, a photo carries only that day\'s meals; Not now keeps it that way.'**
  String get aiConsentUpdateLead;

  /// Consent dialog body. {recipient} is aiConsentCompany, aiConsentRelayRecipient or aiConsentServerRecipient(NoHost). The list must stay true to what the app sends (photo_pipeline: the day's other meals; nl/executor: handleText (Fix) sends the 7-day window, describeMeal sends no meals; leftover_flow; an Edit meal note sends that one meal and its kept notes, core/meal_correction.dart). A change to WHAT it says is sent also bumps aiConsentWordingVersion (core/ai_consent.dart), so a grant given under the older text is asked again (aiConsentUpdateTitle) before the new data goes.
  ///
  /// In en, this message translates to:
  /// **'Chopstats estimates calories with an AI service. If you allow it, Chopstats sends the following to {recipient}:\n• each photo you log, with your dietary profile and a short summary of the other meals logged that day (for a photo taken before 4 a.m., the day before too)\n• leftover photos, with the meal they belong to\n• what you type to describe a meal\n• what you type to fix a meal, with your meals from the last 7 days\n• a note you type in Edit meal to correct a meal, with that meal\'s description, foods and numbers and its earlier notes (kept with the meal)\n\nChopstats has no server of its own, and its developer never receives any of this. The AI company\'s own privacy policy and terms apply to what it receives. Nothing is sent until you allow it, and you can stop at any time in Settings.'**
  String aiConsentBody(String recipient);

  /// The company that receives the data for an API-key provider id.
  ///
  /// In en, this message translates to:
  /// **'{provider, select, gemini{Google (Gemini)} openai{OpenAI} anthropic{Anthropic (Claude)} xai{xAI (Grok)} openrouter{OpenRouter} deepseek{DeepSeek} qwen{Alibaba Cloud (Qwen)} doubao{ByteDance Volcengine (Doubao)} glm{Zhipu AI (GLM)} other{your AI provider}}'**
  String aiConsentCompany(String provider);

  /// The company the user's own server passes the data to, by plan id (claude, glm, doubao).
  ///
  /// In en, this message translates to:
  /// **'{backend, select, glm{Zhipu AI (GLM)} doubao{ByteDance Volcengine (Doubao)} other{Anthropic (Claude)}}'**
  String aiConsentPlanCompany(String backend);

  /// No description provided for @aiConsentRelayRecipient.
  ///
  /// In en, this message translates to:
  /// **'OpenRouter, which passes it on to the maker of the model you picked'**
  String get aiConsentRelayRecipient;

  /// {host} is the server address the user entered; {company} is aiConsentPlanCompany.
  ///
  /// In en, this message translates to:
  /// **'your own server ({host}), which passes it to {company}'**
  String aiConsentServerRecipient(String host, String company);

  /// No description provided for @aiConsentServerRecipientNoHost.
  ///
  /// In en, this message translates to:
  /// **'your own server, which passes it to {company}'**
  String aiConsentServerRecipientNoHost(String company);

  /// Added to the consent dialog for DeepSeek, Qwen, Doubao, GLM and the GLM/Doubao server plans, whose endpoints are in mainland China.
  ///
  /// In en, this message translates to:
  /// **'{company} processes it on servers in mainland China.'**
  String aiConsentChinaNote(String company);

  /// No description provided for @aiConsentAllow.
  ///
  /// In en, this message translates to:
  /// **'Allow'**
  String get aiConsentAllow;

  /// No description provided for @aiConsentNotNow.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get aiConsentNotNow;

  /// No description provided for @aiConsentDeclined.
  ///
  /// In en, this message translates to:
  /// **'Nothing was sent.'**
  String get aiConsentDeclined;

  /// No description provided for @shareConsentDeclined.
  ///
  /// In en, this message translates to:
  /// **'The shared photo was not analyzed — nothing was sent.'**
  String get shareConsentDeclined;

  /// Settings > AI row that withdraws the AI consent for the current recipient, turns Watch Camera Roll off and, when its lookups go to that recipient, turns the restaurant assist off. {provider} is the provider's short display name.
  ///
  /// In en, this message translates to:
  /// **'Stop Sharing with {provider}'**
  String aiStopSharingRow(String provider);

  /// No description provided for @aiStopSharingTitle.
  ///
  /// In en, this message translates to:
  /// **'Stop sharing with {provider}?'**
  String aiStopSharingTitle(String provider);

  /// No description provided for @aiStopSharingBody.
  ///
  /// In en, this message translates to:
  /// **'Chopstats stops sending photos and meal text to {provider}, and Watch Camera Roll turns off. Meals already logged stay on this phone. The next time you use AI analysis, Chopstats asks again.'**
  String aiStopSharingBody(String provider);

  /// No description provided for @aiStopSharingConfirm.
  ///
  /// In en, this message translates to:
  /// **'Stop Sharing'**
  String get aiStopSharingConfirm;

  /// No description provided for @aiStopSharingDone.
  ///
  /// In en, this message translates to:
  /// **'Stopped — nothing more is sent to {provider}.'**
  String aiStopSharingDone(String provider);

  /// Stop Sharing dialog body, shown instead of aiStopSharingBody when Stop Sharing also turns the restaurant assist off: the assist is on and its lookups go to this same recipient (or its consent names it). Pending lookups are dropped, and a consent the assist holds for this recipient is forgotten, so the app asks again before a lookup goes there. {provider} as in aiStopSharingRow.
  ///
  /// In en, this message translates to:
  /// **'Chopstats stops sending photos, meal text and restaurant lookups to {provider}. Watch Camera Roll and restaurant lookups turn off, and pending lookups are cancelled. Meals already logged stay on this phone. Chopstats asks again before it sends anything to {provider}.'**
  String aiStopSharingBodyWithLookups(String provider);

  /// Snackbar after Stop Sharing also turned the restaurant assist off (instead of aiStopSharingDone).
  ///
  /// In en, this message translates to:
  /// **'Stopped — nothing more is sent to {provider}. Restaurant lookups are off.'**
  String aiStopSharingDoneWithLookups(String provider);

  /// No description provided for @settingsRowLookback.
  ///
  /// In en, this message translates to:
  /// **'Check Earlier Photos'**
  String get settingsRowLookback;

  /// No description provided for @lookbackDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day} other{{count} days}}'**
  String lookbackDays(int count);

  /// No description provided for @settingsRowCoverage.
  ///
  /// In en, this message translates to:
  /// **'Photo Coverage'**
  String get settingsRowCoverage;

  /// No description provided for @settingsRowDailySummary.
  ///
  /// In en, this message translates to:
  /// **'Daily Summary'**
  String get settingsRowDailySummary;

  /// No description provided for @settingsRowReportTime.
  ///
  /// In en, this message translates to:
  /// **'Summary Time'**
  String get settingsRowReportTime;

  /// No description provided for @settingsRowNextSummary.
  ///
  /// In en, this message translates to:
  /// **'Next Summary'**
  String get settingsRowNextSummary;

  /// No description provided for @timeToday.
  ///
  /// In en, this message translates to:
  /// **'Today {time}'**
  String timeToday(String time);

  /// No description provided for @timeTomorrow.
  ///
  /// In en, this message translates to:
  /// **'Tomorrow {time}'**
  String timeTomorrow(String time);

  /// No description provided for @nextSummaryNone.
  ///
  /// In en, this message translates to:
  /// **'Not scheduled'**
  String get nextSummaryNone;

  /// Settings › Daily summary, the value of settingsRowNextSummary while the summary is quiet: nothing was logged for three evenings in a row, so the next one comes once a meal is logged again. Short: a row value.
  ///
  /// In en, this message translates to:
  /// **'After your next meal'**
  String get nextSummaryAfterMeal;

  /// Settings › Daily summary, a second footer line while the summary's time (settingsRowReportTime) is before 12:00: the summary then reports the day that ended, not the one that has just begun.
  ///
  /// In en, this message translates to:
  /// **'Before noon, the summary is about the day before.'**
  String get summaryMorningFooter;

  /// No description provided for @timeYesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday {time}'**
  String timeYesterday(String time);

  /// No description provided for @settingsRowBackgroundScan.
  ///
  /// In en, this message translates to:
  /// **'Background Scan'**
  String get settingsRowBackgroundScan;

  /// No description provided for @backgroundScanNever.
  ///
  /// In en, this message translates to:
  /// **'Not run yet'**
  String get backgroundScanNever;

  /// No description provided for @backgroundScanDisabled.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get backgroundScanDisabled;

  /// No description provided for @backgroundScanRestricted.
  ///
  /// In en, this message translates to:
  /// **'Restricted'**
  String get backgroundScanRestricted;

  /// Settings › Photos footer, iPhone, under the Background scan row: when new photos are checked. A background turn is iOS's Background App Refresh: about 30 seconds at a time iOS picks.
  ///
  /// In en, this message translates to:
  /// **'iPhone does not let Chopstats start when you take a photo. New photos are checked when you open Chopstats, or when iOS gives it a short background turn (iOS picks the time; it can be hours). A background turn lasts about 30 seconds: usually one photo on your own server. Swiping Chopstats away in the app switcher stops background turns until you open it again.'**
  String get backgroundScanIosHint;

  /// Photos footer line in Settings when the recorded background runs keep starting but log nothing.
  ///
  /// In en, this message translates to:
  /// **'Background scan is stuck — opening Chopstats once catches up.'**
  String get backgroundScanStuck;

  /// Photos footer line in Settings, Android: Watch Camera Roll is on and no background scan has started for more than a day. A tap on the Background scan row opens App info. 'May', because a phone that was off or without a network shows it too; the names of the switches differ between makers, so no path is given.
  ///
  /// In en, this message translates to:
  /// **'No background scan since {date}. Your phone may be holding Chopstats back: in App info, set battery use to Unrestricted, and allow auto-start if your phone has that switch.'**
  String backgroundScanHeldBack(String date);

  /// iPhone, Settings › Photos: the Background scan row's value while iOS holds no request for the next background scan (it refused the last one the app made). Short: it shares the row with the title. The footer line under the group says why (backgroundScanNotScheduledUnavailable or backgroundScanNotScheduledRefused).
  ///
  /// In en, this message translates to:
  /// **'Not scheduled'**
  String get backgroundScanNotScheduled;

  /// iPhone, Settings › Photos footer line while the Background scan row reads backgroundScanNotScheduled and iOS answered the request with 'unavailable' (BGTaskScheduler error 1). It must not name a cause the app cannot see: with Background App Refresh off the row shows the Off remedy instead.
  ///
  /// In en, this message translates to:
  /// **'The next background scan is not scheduled: iOS is not taking background requests from Chopstats right now. Chopstats asks again each time you open or leave it; until then, new photos are logged when you open the app.'**
  String get backgroundScanNotScheduledUnavailable;

  /// As backgroundScanNotScheduledUnavailable, for any other refusal. {code} is the error's name as iOS gives it (notPermitted, tooManyPendingTaskRequests) or 'error 7'; never translated.
  ///
  /// In en, this message translates to:
  /// **'The next background scan is not scheduled: iOS refused the request ({code}). Chopstats asks again each time you open or leave it; until then, new photos are logged when you open the app.'**
  String backgroundScanNotScheduledRefused(String code);

  /// No description provided for @settingsRowDietaryProfile.
  ///
  /// In en, this message translates to:
  /// **'Dietary Profile'**
  String get settingsRowDietaryProfile;

  /// No description provided for @profileSet.
  ///
  /// In en, this message translates to:
  /// **'Set'**
  String get profileSet;

  /// No description provided for @profileNotSet.
  ///
  /// In en, this message translates to:
  /// **'Not set'**
  String get profileNotSet;

  /// No description provided for @settingsSectionData.
  ///
  /// In en, this message translates to:
  /// **'Your Data'**
  String get settingsSectionData;

  /// No description provided for @settingsDataFooter.
  ///
  /// In en, this message translates to:
  /// **'Import merges an exported file into this phone; importing twice never doubles your calories. Goals, dietary profile, units, API keys and other settings are not in an export.'**
  String get settingsDataFooter;

  /// No description provided for @settingsRowExport.
  ///
  /// In en, this message translates to:
  /// **'Export Data…'**
  String get settingsRowExport;

  /// No description provided for @settingsRowImport.
  ///
  /// In en, this message translates to:
  /// **'Import Data…'**
  String get settingsRowImport;

  /// No description provided for @settingsRowPrivacy.
  ///
  /// In en, this message translates to:
  /// **'Privacy Policy'**
  String get settingsRowPrivacy;

  /// No description provided for @privacyOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open the privacy policy. It is at {url}'**
  String privacyOpenFailed(String url);

  /// The row at the end of Settings that opens the help page in the browser: how things work, what to try when they do not, and where to write to the developer.
  ///
  /// In en, this message translates to:
  /// **'Help & Feedback'**
  String get settingsRowHelp;

  /// No description provided for @settingsRowVersion.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get settingsRowVersion;

  /// Second line of the Version row at the end of Settings, only in the Android app installed from GitHub, which no store updates; a tap opens the releases page. The app does not check for a new version itself.
  ///
  /// In en, this message translates to:
  /// **'New versions are on GitHub'**
  String get versionNewOnGitHub;

  /// Snackbar when the browser could not open the page behind Help & Feedback or Version, with a Copy button (privacyCopyAction). As privacyOpenFailed, for any page.
  ///
  /// In en, this message translates to:
  /// **'Could not open the page. It is at {url}'**
  String pageOpenFailed(String url);

  /// No description provided for @settingsRowLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsRowLanguage;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get languageSystem;

  /// No description provided for @languageSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get languageSheetTitle;

  /// No description provided for @lookbackSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Check earlier photos'**
  String get lookbackSheetTitle;

  /// No description provided for @lookbackSheetHint.
  ///
  /// In en, this message translates to:
  /// **'How many days back Chopstats looks for food photos it has not checked yet. Photos missed during a pause or without a network are checked later, up to 30 days back; if more than 20 wait, Today tells you instead.'**
  String get lookbackSheetHint;

  /// A line of its own below lookbackSheetHint, in the Backfill lookback sheet, while Watch Camera Roll is on. Setting more days scans them at once, or once automatic logging runs again when it is paused, so the text names no time. {provider} is the AI Provider row's name for it.
  ///
  /// In en, this message translates to:
  /// **'With more days, the photos of the added days that were not checked yet are sent to {provider} too, one AI request each.'**
  String lookbackSheetHintSends(String provider);

  /// No description provided for @lookbackSet.
  ///
  /// In en, this message translates to:
  /// **'Set {count, plural, =1{1 day} other{{count} days}}'**
  String lookbackSet(int count);

  /// No description provided for @providerPageTitle.
  ///
  /// In en, this message translates to:
  /// **'AI Provider'**
  String get providerPageTitle;

  /// No description provided for @connectionTypeHeader.
  ///
  /// In en, this message translates to:
  /// **'Connection type'**
  String get connectionTypeHeader;

  /// No description provided for @connectionTypeFooter.
  ///
  /// In en, this message translates to:
  /// **'An API key is stored on this phone. Some providers have a free tier; others charge your account for each request. Your own server analyzes photos with the AI configured on it; this phone keeps only its address and upload key.'**
  String get connectionTypeFooter;

  /// No description provided for @typeApiKey.
  ///
  /// In en, this message translates to:
  /// **'API Key'**
  String get typeApiKey;

  /// The connection type for a server the user runs (provider "server"). Neutral wording, no "Subscription" or plan upsell (owner decision R-F5, 2026-10-29).
  ///
  /// In en, this message translates to:
  /// **'Your own server'**
  String get typeSubscription;

  /// No description provided for @testProvider.
  ///
  /// In en, this message translates to:
  /// **'Test This Provider'**
  String get testProvider;

  /// No description provided for @testProviderFooter.
  ///
  /// In en, this message translates to:
  /// **'The test names exactly what is broken: configuration, network, key, account credit, reply format, or quota.'**
  String get testProviderFooter;

  /// No description provided for @apiPageTitle.
  ///
  /// In en, this message translates to:
  /// **'API Key'**
  String get apiPageTitle;

  /// No description provided for @apiProviderHeader.
  ///
  /// In en, this message translates to:
  /// **'Provider'**
  String get apiProviderHeader;

  /// No description provided for @apiProviderFooter.
  ///
  /// In en, this message translates to:
  /// **'The key is stored on this phone. Some providers have a free tier; others charge for each request.'**
  String get apiProviderFooter;

  /// No description provided for @noteVpn.
  ///
  /// In en, this message translates to:
  /// **''**
  String get noteVpn;

  /// No description provided for @noteFreeTierVpn.
  ///
  /// In en, this message translates to:
  /// **'free tier'**
  String get noteFreeTierVpn;

  /// No description provided for @noteDirect.
  ///
  /// In en, this message translates to:
  /// **''**
  String get noteDirect;

  /// Row notes on the API key page. English has no reachability notes (owner decision R-F11, 2026-10-29): noteVpn and noteDirect are empty there, and an empty note shows no value. The Chinese notes keep the VPN / direct-in-China hint.
  ///
  /// In en, this message translates to:
  /// **'free model'**
  String get noteFreeDirect;

  /// No description provided for @apiKeyHeader.
  ///
  /// In en, this message translates to:
  /// **'API key'**
  String get apiKeyHeader;

  /// No description provided for @apiKeyLabel.
  ///
  /// In en, this message translates to:
  /// **'{provider} API key'**
  String apiKeyLabel(String provider);

  /// No description provided for @apiKeyShow.
  ///
  /// In en, this message translates to:
  /// **'Show key'**
  String get apiKeyShow;

  /// No description provided for @apiKeyHide.
  ///
  /// In en, this message translates to:
  /// **'Hide key'**
  String get apiKeyHide;

  /// No description provided for @apiKeyFooterDefault.
  ///
  /// In en, this message translates to:
  /// **'The key saves as you type. Stored securely on this phone.'**
  String get apiKeyFooterDefault;

  /// No description provided for @apiKeyFooterGemini.
  ///
  /// In en, this message translates to:
  /// **'Gemini has a free tier with a limited number of photos a day. On it, Google may use what you send to improve its AI and let people review it. Turning on billing in Google AI Studio lifts the limit and avoids this; do it before photos are logged automatically. In the European Economic Area, the UK and Switzerland, Google requires billing to be on. You must be 18 or older.'**
  String get apiKeyFooterGemini;

  /// No description provided for @apiKeyFooterOpenai.
  ///
  /// In en, this message translates to:
  /// **'Pay as you go.'**
  String get apiKeyFooterOpenai;

  /// No description provided for @apiKeyFooterAnthropic.
  ///
  /// In en, this message translates to:
  /// **'Pay as you go.'**
  String get apiKeyFooterAnthropic;

  /// No description provided for @apiKeyFooterQwen.
  ///
  /// In en, this message translates to:
  /// **'New accounts get ~1M free tokens per model.'**
  String get apiKeyFooterQwen;

  /// No description provided for @apiKeyFooterDoubao.
  ///
  /// In en, this message translates to:
  /// **'After creating the key, activate the models you want to use there. 500k free tokens per model.'**
  String get apiKeyFooterDoubao;

  /// No description provided for @apiKeyFooterGlm.
  ///
  /// In en, this message translates to:
  /// **'Real-name verification is required. The default flash model is free.'**
  String get apiKeyFooterGlm;

  /// No description provided for @apiKeyFooterDeepseek.
  ///
  /// In en, this message translates to:
  /// **'Pay as you go.'**
  String get apiKeyFooterDeepseek;

  /// No description provided for @apiKeyFooterXai.
  ///
  /// In en, this message translates to:
  /// **'Pay as you go.'**
  String get apiKeyFooterXai;

  /// No description provided for @apiKeyFooterOpenrouter.
  ///
  /// In en, this message translates to:
  /// **'One key reaches GPT, Claude, Gemini, Grok, DeepSeek and more; a few models are free.'**
  String get apiKeyFooterOpenrouter;

  /// No description provided for @modelHeader.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get modelHeader;

  /// No description provided for @modelCustomRow.
  ///
  /// In en, this message translates to:
  /// **'Custom — type a model name…'**
  String get modelCustomRow;

  /// No description provided for @modelCustomLabel.
  ///
  /// In en, this message translates to:
  /// **'Custom model name'**
  String get modelCustomLabel;

  /// No description provided for @modelHelperDefault.
  ///
  /// In en, this message translates to:
  /// **'Default: {model}'**
  String modelHelperDefault(String model);

  /// No description provided for @modelHelperQwen.
  ///
  /// In en, this message translates to:
  /// **'Default: {model}. It is the cheap one — qwen3.7-plus is stronger and costs more.'**
  String modelHelperQwen(String model);

  /// No description provided for @modelHelperDoubao.
  ///
  /// In en, this message translates to:
  /// **'Default: {model}. Doubao needs the EXACT versioned ID from the Ark model list — undated names are rejected.'**
  String modelHelperDoubao(String model);

  /// No description provided for @modelHelperGlm.
  ///
  /// In en, this message translates to:
  /// **'Default: {model} (free tier). glm-5.3-flash is stronger and paid.'**
  String modelHelperGlm(String model);

  /// Replaces {free} in the model picker's curated labels (provider_page.dart kKnownModels), e.g. "glm-4.6v-flash — FREE, default". English carries no Chinese text (owner decision R-F11, 2026-10-29).
  ///
  /// In en, this message translates to:
  /// **'FREE'**
  String get modelFreeMark;

  /// One note of a model in the model picker's open list (provider_page.dart kKnownModels, modelChoiceLabel): what follows the dash in "gemini-3.5-flash-lite — cheapest, free tier", split at its commas. {words} is the note as the list has it, in English; {note} is the same with _ for every other character, to choose the translation. A note with no translation is shown as it is.
  ///
  /// In en, this message translates to:
  /// **'{note, select, other{{words}}}'**
  String modelNote(String note, String words);

  /// No description provided for @modelHelperDeepseek.
  ///
  /// In en, this message translates to:
  /// **'Default: {model} — the only DeepSeek model that accepts photos.'**
  String modelHelperDeepseek(String model);

  /// No description provided for @modelHelperOpenrouter.
  ///
  /// In en, this message translates to:
  /// **'Default: {model}. Any vendor/model slug from openrouter.ai/models that accepts images works.'**
  String modelHelperOpenrouter(String model);

  /// No description provided for @apiInactiveFooter.
  ///
  /// In en, this message translates to:
  /// **'Your own server is currently active. Pick a provider above to switch to an API key.'**
  String get apiInactiveFooter;

  /// No description provided for @subPageTitle.
  ///
  /// In en, this message translates to:
  /// **'Your own server'**
  String get subPageTitle;

  /// No description provided for @planHeader.
  ///
  /// In en, this message translates to:
  /// **'AI on your server'**
  String get planHeader;

  /// No description provided for @planFooter.
  ///
  /// In en, this message translates to:
  /// **'Pick the AI your server is signed in to. The sign-in stays on your server, never on this phone.'**
  String get planFooter;

  /// No description provided for @planClaude.
  ///
  /// In en, this message translates to:
  /// **'Claude'**
  String get planClaude;

  /// No description provided for @planClaudeNote.
  ///
  /// In en, this message translates to:
  /// **'Anthropic'**
  String get planClaudeNote;

  /// No description provided for @planGlmNote.
  ///
  /// In en, this message translates to:
  /// **'Zhipu'**
  String get planGlmNote;

  /// No description provided for @planDoubaoNote.
  ///
  /// In en, this message translates to:
  /// **'Volcengine'**
  String get planDoubaoNote;

  /// No description provided for @noteManyModels.
  ///
  /// In en, this message translates to:
  /// **'many models'**
  String get noteManyModels;

  /// No description provided for @nlDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete meals?'**
  String get nlDeleteTitle;

  /// No description provided for @nlCannotUndo.
  ///
  /// In en, this message translates to:
  /// **'This cannot be undone.'**
  String get nlCannotUndo;

  /// No description provided for @planGlm.
  ///
  /// In en, this message translates to:
  /// **'GLM'**
  String get planGlm;

  /// No description provided for @planDoubao.
  ///
  /// In en, this message translates to:
  /// **'Doubao'**
  String get planDoubao;

  /// The user's own server as a provider name outside the AI provider page (Settings root row, Stop Sharing, setup link, diagnostics). Must fit beside 'AI Provider' at 375 pt (row_fit_layout_test): 'Claude via your server' does not, so '(server)' (owner decision R-F5, 2026-10-29).
  ///
  /// In en, this message translates to:
  /// **'Claude (server)'**
  String get planShortClaude;

  /// No description provided for @planShortGlm.
  ///
  /// In en, this message translates to:
  /// **'GLM (server)'**
  String get planShortGlm;

  /// No description provided for @planShortDoubao.
  ///
  /// In en, this message translates to:
  /// **'Doubao (server)'**
  String get planShortDoubao;

  /// No description provided for @serverHeader.
  ///
  /// In en, this message translates to:
  /// **'Your server'**
  String get serverHeader;

  /// No description provided for @serverFooter.
  ///
  /// In en, this message translates to:
  /// **'The server that holds the AI sign-in and runs the analysis — not this phone. This phone keeps only the upload key it uses to talk to that server.'**
  String get serverFooter;

  /// No description provided for @serverAddressLabel.
  ///
  /// In en, this message translates to:
  /// **'Server address'**
  String get serverAddressLabel;

  /// No description provided for @serverUploadKeyLabel.
  ///
  /// In en, this message translates to:
  /// **'Server upload key'**
  String get serverUploadKeyLabel;

  /// No description provided for @connectClaude.
  ///
  /// In en, this message translates to:
  /// **'Connect Claude'**
  String get connectClaude;

  /// No description provided for @connectClaudeFooter.
  ///
  /// In en, this message translates to:
  /// **'Signs your server in to your Anthropic account.'**
  String get connectClaudeFooter;

  /// Snackbar when Connect Claude is tapped on the Your own server page while the server address or the upload key is empty: nothing is sent, and the user is pointed at the two fields above the button.
  ///
  /// In en, this message translates to:
  /// **'Enter your server address and upload key above first.'**
  String get connectNeedsServer;

  /// No description provided for @subInactiveFooter.
  ///
  /// In en, this message translates to:
  /// **'This option is for people who run their own Chopstats server: pick its AI above to have that server analyze photos instead. No server of your own? Go back and use an API key.'**
  String get subInactiveFooter;

  /// No description provided for @connectDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Finish connecting Claude'**
  String get connectDialogTitle;

  /// No description provided for @connectDialogBody.
  ///
  /// In en, this message translates to:
  /// **'Sign in on the Anthropic page that just opened. It will show you a code — paste it here.'**
  String get connectDialogBody;

  /// No description provided for @connectCodeLabel.
  ///
  /// In en, this message translates to:
  /// **'Authorization code'**
  String get connectCodeLabel;

  /// No description provided for @connect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get connect;

  /// No description provided for @connectStartFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not start the sign-in.'**
  String get connectStartFailed;

  /// No description provided for @connectBrowserFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open the browser.'**
  String get connectBrowserFailed;

  /// No description provided for @connectDone.
  ///
  /// In en, this message translates to:
  /// **'Claude connected — your server analyzes photos with your Anthropic account.'**
  String get connectDone;

  /// No description provided for @profilePageTitle.
  ///
  /// In en, this message translates to:
  /// **'Dietary Profile'**
  String get profilePageTitle;

  /// No description provided for @profileFooter.
  ///
  /// In en, this message translates to:
  /// **'The AI reads this with every photo. Say in your own words how you cook and eat. Saves as you type.'**
  String get profileFooter;

  /// Settings, Dietary Profile: over buttons (the profileTip texts) that each add their words to the text above.
  ///
  /// In en, this message translates to:
  /// **'Tap to add'**
  String get profileTipsHeader;

  /// No description provided for @profileTipVegetarian.
  ///
  /// In en, this message translates to:
  /// **'Vegetarian'**
  String get profileTipVegetarian;

  /// No description provided for @profileTipLittleOil.
  ///
  /// In en, this message translates to:
  /// **'Home cooking, little oil'**
  String get profileTipLittleOil;

  /// No description provided for @profileTipNoSugar.
  ///
  /// In en, this message translates to:
  /// **'Coffee without sugar'**
  String get profileTipNoSugar;

  /// No description provided for @profileTipSmall.
  ///
  /// In en, this message translates to:
  /// **'Small portions'**
  String get profileTipSmall;

  /// No description provided for @profileTipLarge.
  ///
  /// In en, this message translates to:
  /// **'Large portions'**
  String get profileTipLarge;

  /// No description provided for @profileTipHalal.
  ///
  /// In en, this message translates to:
  /// **'Halal'**
  String get profileTipHalal;

  /// No description provided for @profileHint.
  ///
  /// In en, this message translates to:
  /// **'Nothing yet — the AI assumes no special preferences.'**
  String get profileHint;

  /// No description provided for @addSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Log a meal'**
  String get addSheetTitle;

  /// No description provided for @addFromPhotos.
  ///
  /// In en, this message translates to:
  /// **'From recent photos'**
  String get addFromPhotos;

  /// No description provided for @addDescribe.
  ///
  /// In en, this message translates to:
  /// **'Describe a meal'**
  String get addDescribe;

  /// No description provided for @addDescribeNote.
  ///
  /// In en, this message translates to:
  /// **'any language'**
  String get addDescribeNote;

  /// No description provided for @addManual.
  ///
  /// In en, this message translates to:
  /// **'Enter manually'**
  String get addManual;

  /// No description provided for @addManualNote.
  ///
  /// In en, this message translates to:
  /// **'no AI'**
  String get addManualNote;

  /// No description provided for @addFix.
  ///
  /// In en, this message translates to:
  /// **'Fix or delete a meal'**
  String get addFix;

  /// No description provided for @addFixFooter.
  ///
  /// In en, this message translates to:
  /// **'\"the noodles were roast duck rice\" · \"delete the coffee I just logged\"'**
  String get addFixFooter;

  /// Log › From recent photos: the first line over the photos. A tap logs a photo at once, and more can be tapped while it is analyzed.
  ///
  /// In en, this message translates to:
  /// **'Tap a photo to log it. You can tap several.'**
  String get addPhotosHint;

  /// Log sheet: the header over up to four photos of the last hours that have no meal yet. A tap on one logs it, as on the Recent photos page.
  ///
  /// In en, this message translates to:
  /// **'Just taken · tap to log'**
  String get addJustTaken;

  /// No description provided for @addPhotosTip.
  ///
  /// In en, this message translates to:
  /// **'Tip: chopsticks or a hand in the shot helps the AI judge portion sizes.'**
  String get addPhotosTip;

  /// No description provided for @addNoPhotos.
  ///
  /// In en, this message translates to:
  /// **'No recent photos found.'**
  String get addNoPhotos;

  /// No description provided for @addPhotosLimited.
  ///
  /// In en, this message translates to:
  /// **'Only the photos you allowed are shown — photos you take later won\'t appear here. Allow access to all photos in system settings.'**
  String get addPhotosLimited;

  /// iPhone, Log › From recent photos and Leftovers, while Chopstats may see only the photos the user chose: the button under addPhotosLimited. It opens Apple's page for choosing which photos the app may see.
  ///
  /// In en, this message translates to:
  /// **'Choose more photos'**
  String get addPhotosChooseMore;

  /// No description provided for @analyzing.
  ///
  /// In en, this message translates to:
  /// **'Analyzing…'**
  String get analyzing;

  /// Log › From recent photos: under 'Analyzing…', on the card that covers the screen while a picked photo is analyzed (5 to 30 s), below the photo itself. Going back to the app's other screens does not stop it: the result then comes as a message at the bottom of the screen the user is on. It promises nothing about leaving the app.
  ///
  /// In en, this message translates to:
  /// **'You can go back. The result is shown when it is ready.'**
  String get analyzingLeaveNote;

  /// Log › From recent photos: in the bar at the bottom, under todayPickedChecking, while the first photo that was tapped is analyzed. More photos can be tapped meanwhile. Otherwise as analyzingLeaveNote.
  ///
  /// In en, this message translates to:
  /// **'Tap more photos if you like, or go back. The result is shown when it is ready.'**
  String get pickedPhotosMoreNote;

  /// No description provided for @reportTitle.
  ///
  /// In en, this message translates to:
  /// **'Daily intake'**
  String get reportTitle;

  /// No description provided for @reportMeals.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 meal} other{{count} meals}}'**
  String reportMeals(int count);

  /// No description provided for @reportNoMeals.
  ///
  /// In en, this message translates to:
  /// **'No meals logged.'**
  String get reportNoMeals;

  /// The shared picture of a day, the small line under its totals: the median day of the 7 before it, which the ring compares the day with. Another person reads it, so not 'your'.
  ///
  /// In en, this message translates to:
  /// **'Typical day: ~{kcal} kcal'**
  String reportTypicalLine(String kcal);

  /// No description provided for @reportFooter.
  ///
  /// In en, this message translates to:
  /// **'Logged with Chopstats'**
  String get reportFooter;

  /// intl DateFormat PATTERN for dated history-day labels, not display text: the weekday with the month and day in the language's own short form, no zero before a one-digit day. en: "Friday, Dec 4"; zh: "12月4日周五".
  ///
  /// In en, this message translates to:
  /// **'EEEE, MMM d'**
  String get historyDayPattern;

  /// No description provided for @garminBurnLine.
  ///
  /// In en, this message translates to:
  /// **'Active burn: ~{burn} kcal (Garmin) · net ~{net} kcal'**
  String garminBurnLine(String burn, String net);

  /// The Garmin line when the active burn is at least the day's intake: the net would be zero or negative, which is not an intake figure, so only the burn is stated.
  ///
  /// In en, this message translates to:
  /// **'Active burn: ~{burn} kcal (Garmin)'**
  String garminBurnOnlyLine(String burn);

  /// No description provided for @settingsRowUnits.
  ///
  /// In en, this message translates to:
  /// **'Units'**
  String get settingsRowUnits;

  /// No description provided for @unitsMetric.
  ///
  /// In en, this message translates to:
  /// **'Metric'**
  String get unitsMetric;

  /// No description provided for @unitsImperial.
  ///
  /// In en, this message translates to:
  /// **'Imperial'**
  String get unitsImperial;

  /// No description provided for @unitsMetricDetail.
  ///
  /// In en, this message translates to:
  /// **'Metric — kg · cm'**
  String get unitsMetricDetail;

  /// No description provided for @unitsImperialDetail.
  ///
  /// In en, this message translates to:
  /// **'Imperial — lb · in'**
  String get unitsImperialDetail;

  /// No description provided for @unitsSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Units'**
  String get unitsSheetTitle;

  /// No description provided for @unitsFooter.
  ///
  /// In en, this message translates to:
  /// **'How body weight and measurements are shown and entered. Food stays in grams and kcal either way.'**
  String get unitsFooter;

  /// Body: on the weight card, under the change ('▼ 0.4 kg' or bodyNoChange), the day of the weigh-in it counts from. It stands alone, so it must read as a whole without the change.
  ///
  /// In en, this message translates to:
  /// **'since {date}'**
  String bodySince(String date);

  /// No description provided for @addLeftover.
  ///
  /// In en, this message translates to:
  /// **'Leftovers'**
  String get addLeftover;

  /// No description provided for @addLeftoverNote.
  ///
  /// In en, this message translates to:
  /// **'deduct what\'s left'**
  String get addLeftoverNote;

  /// No description provided for @leftoverTitle.
  ///
  /// In en, this message translates to:
  /// **'Leftovers'**
  String get leftoverTitle;

  /// No description provided for @leftoverPickMeal.
  ///
  /// In en, this message translates to:
  /// **'Which meal are the leftovers from?'**
  String get leftoverPickMeal;

  /// No description provided for @leftoverPickPhoto.
  ///
  /// In en, this message translates to:
  /// **'Pick the photo of what\'s left over — the meal\'s calories shrink to what you ate.'**
  String get leftoverPickPhoto;

  /// Leftovers, once the meal is chosen: the heading over ¼, ⅓, ½ and ¾ (and mealCheckAteAll for a meal that has a share already). A tap on one cuts the meal to that share, with no photo and no AI.
  ///
  /// In en, this message translates to:
  /// **'How much did you eat?'**
  String get leftoverShareHeader;

  /// Leftovers: under the buttons of leftoverShareHeader, over the photos, in place of leftoverPickPhoto.
  ///
  /// In en, this message translates to:
  /// **'Or pick a photo of what\'s left, and the AI estimates it.'**
  String get leftoverOrPhoto;

  /// Leftovers: in place of leftoverOrPhoto and the photos while no AI service is set up. The setUpAi button stands under it.
  ///
  /// In en, this message translates to:
  /// **'To estimate it from a photo of what\'s left, set up AI first.'**
  String get leftoverPhotoNeedsAi;

  /// No description provided for @leftoverChangeMeal.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get leftoverChangeMeal;

  /// No description provided for @leftoverNotSame.
  ///
  /// In en, this message translates to:
  /// **'This doesn\'t look like the same meal'**
  String get leftoverNotSame;

  /// No description provided for @leftoverUseAnyway.
  ///
  /// In en, this message translates to:
  /// **'Use anyway'**
  String get leftoverUseAnyway;

  /// No description provided for @leftoverQuotaPaused.
  ///
  /// In en, this message translates to:
  /// **'Analysis is paused: the daily quota was hit. Try the leftovers again once it resets.'**
  String get leftoverQuotaPaused;

  /// No description provided for @leftoverResultTitle.
  ///
  /// In en, this message translates to:
  /// **'Deduct leftovers?'**
  String get leftoverResultTitle;

  /// No description provided for @leftoverResultLine.
  ///
  /// In en, this message translates to:
  /// **'Eaten ~{pct}% — deducting {kcal} kcal, this meal is now {now} kcal.'**
  String leftoverResultLine(String pct, String kcal, String now);

  /// No description provided for @leftoverDupRemoved.
  ///
  /// In en, this message translates to:
  /// **'This photo was also logged as its own {kcal} kcal meal — that duplicate will be removed.'**
  String leftoverDupRemoved(String kcal);

  /// No description provided for @leftoverApplied.
  ///
  /// In en, this message translates to:
  /// **'Leftovers deducted.'**
  String get leftoverApplied;

  /// No description provided for @leftoverFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t estimate the leftovers from that photo.'**
  String get leftoverFailed;

  /// No description provided for @leftoverConflict.
  ///
  /// In en, this message translates to:
  /// **'That meal changed while the leftovers were being estimated, so nothing was deducted. Try again.'**
  String get leftoverConflict;

  /// No description provided for @leftoverNoMeals.
  ///
  /// In en, this message translates to:
  /// **'No meals from today or yesterday to deduct from.'**
  String get leftoverNoMeals;

  /// No description provided for @planTuningHeader.
  ///
  /// In en, this message translates to:
  /// **'Model & thinking'**
  String get planTuningHeader;

  /// No description provided for @planTuningFooter.
  ///
  /// In en, this message translates to:
  /// **'Which Claude model your server uses, and how hard it thinks. Default follows the server\'s own setting. Only Claude offers this; GLM and Doubao choose their models themselves.'**
  String get planTuningFooter;

  /// No description provided for @planModelRow.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get planModelRow;

  /// No description provided for @planEffortRow.
  ///
  /// In en, this message translates to:
  /// **'Thinking effort'**
  String get planEffortRow;

  /// No description provided for @planChoiceDefault.
  ///
  /// In en, this message translates to:
  /// **'Server default'**
  String get planChoiceDefault;

  /// No description provided for @planModelOpus.
  ///
  /// In en, this message translates to:
  /// **'Opus — most accurate'**
  String get planModelOpus;

  /// No description provided for @planModelSonnet.
  ///
  /// In en, this message translates to:
  /// **'Sonnet — balanced'**
  String get planModelSonnet;

  /// No description provided for @planModelHaiku.
  ///
  /// In en, this message translates to:
  /// **'Haiku — fastest'**
  String get planModelHaiku;

  /// No description provided for @planEffortLow.
  ///
  /// In en, this message translates to:
  /// **'Low — fastest'**
  String get planEffortLow;

  /// No description provided for @planEffortMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get planEffortMedium;

  /// No description provided for @planEffortHigh.
  ///
  /// In en, this message translates to:
  /// **'High — most thorough'**
  String get planEffortHigh;

  /// No description provided for @planEffortLowShort.
  ///
  /// In en, this message translates to:
  /// **'Low'**
  String get planEffortLowShort;

  /// No description provided for @planEffortHighShort.
  ///
  /// In en, this message translates to:
  /// **'High'**
  String get planEffortHighShort;

  /// No description provided for @planModelFable.
  ///
  /// In en, this message translates to:
  /// **'Fable — frontier'**
  String get planModelFable;

  /// Over the numbers of an activity logged in Fix a meal (450 kcal · 5 km), in a row under the day's totals.
  ///
  /// In en, this message translates to:
  /// **'Activity you logged'**
  String get activityLogged;

  /// No description provided for @activityDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this activity?'**
  String get activityDeleteTitle;

  /// No description provided for @activityDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'Your meals and totals stay as they are. This cannot be undone.'**
  String get activityDeleteBody;

  /// No description provided for @garminIdleLine.
  ///
  /// In en, this message translates to:
  /// **'Garmin connected · no activity recorded yet today'**
  String get garminIdleLine;

  /// In the place of garminIdleLine on Today, while the user's own server cannot read Garmin until its owner signs in there again.
  ///
  /// In en, this message translates to:
  /// **'Garmin sign-in expired · sign in again on your server'**
  String get garminSignInLine;

  /// No description provided for @coachTitle.
  ///
  /// In en, this message translates to:
  /// **'Today: {kcal} kcal'**
  String coachTitle(String kcal);

  /// Notification title when a throttled background run delivers the summary after midnight — saying 'Today' then would name the wrong day.
  ///
  /// In en, this message translates to:
  /// **'Yesterday: {kcal} kcal'**
  String coachTitleYesterday(String kcal);

  /// Daily summary card title for a day with no meals, in place of coachTitle ('0 kcal' is a number nobody ate). coachEmpty or coachEmptyPlay stands under it.
  ///
  /// In en, this message translates to:
  /// **'Today: no meals logged'**
  String get coachEmptyTitle;

  /// coachEmptyTitle for a summary about the day before.
  ///
  /// In en, this message translates to:
  /// **'Yesterday: no meals logged'**
  String get coachEmptyTitleYesterday;

  /// Daily summary card body for a day with no meals while Watch Camera Roll is on. The photos of that day may still be waiting (the phone ran no background scan, or the scan is paused): opening the app logs them, or says what is wrong. The title names the day.
  ///
  /// In en, this message translates to:
  /// **'If you took photos of your meals, open Chopstats to log them.'**
  String get coachEmpty;

  /// Second line of the daily summary card on the third evening in a row with nothing logged: the last card until a meal is logged again.
  ///
  /// In en, this message translates to:
  /// **'The next summary comes after your next meal.'**
  String get coachEmptyLast;

  /// First line of the daily summary: the goal to compare the title's number with. Deliberately no difference, no praise and no comment.
  ///
  /// In en, this message translates to:
  /// **'Your goal: {goal} kcal a day'**
  String coachDayGoal(String goal);

  /// coachDayGoal without a goal: the typical day (the median of the seven days before) to compare with.
  ///
  /// In en, this message translates to:
  /// **'Your typical day: about {typical} kcal'**
  String coachDayTypical(String typical);

  /// Last line of the daily summary when less than half of the goal or of the typical day is logged. A question, not a judgment.
  ///
  /// In en, this message translates to:
  /// **'Is a meal missing? Add it in Chopstats.'**
  String get coachPartial;

  /// No description provided for @coachNoReference.
  ///
  /// In en, this message translates to:
  /// **'After 3 days of meals, the summary also shows your typical day.'**
  String get coachNoReference;

  /// No description provided for @coachDetail.
  ///
  /// In en, this message translates to:
  /// **'{meals, plural, =1{1 meal} other{{meals} meals}} · {protein} g protein'**
  String coachDetail(int meals, String protein);

  /// No description provided for @settingsRowGoal.
  ///
  /// In en, this message translates to:
  /// **'Daily Calorie Goal'**
  String get settingsRowGoal;

  /// No description provided for @goalSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Daily calorie goal'**
  String get goalSheetTitle;

  /// No description provided for @goalNotSet.
  ///
  /// In en, this message translates to:
  /// **'Not set'**
  String get goalNotSet;

  /// No description provided for @goalFooter.
  ///
  /// In en, this message translates to:
  /// **'A notification each day with what you ate, next to your goal, or to your typical day if you set none.'**
  String get goalFooter;

  /// No description provided for @goalFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'kcal per day'**
  String get goalFieldLabel;

  /// Under the daily-goal field when Save is tapped with something that is not a whole number in range; the dialog stays open. max is already formatted (20,000).
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number from 1 to {max}.'**
  String goalInvalid(String max);

  /// No description provided for @goalClear.
  ///
  /// In en, this message translates to:
  /// **'Clear goal'**
  String get goalClear;

  /// No description provided for @macroProtein.
  ///
  /// In en, this message translates to:
  /// **'Protein'**
  String get macroProtein;

  /// No description provided for @macroCarbs.
  ///
  /// In en, this message translates to:
  /// **'Carbs'**
  String get macroCarbs;

  /// No description provided for @macroFat.
  ///
  /// In en, this message translates to:
  /// **'Fat'**
  String get macroFat;

  /// No description provided for @macroProteinShort.
  ///
  /// In en, this message translates to:
  /// **'P'**
  String get macroProteinShort;

  /// No description provided for @macroCarbsShort.
  ///
  /// In en, this message translates to:
  /// **'C'**
  String get macroCarbsShort;

  /// No description provided for @macroFatShort.
  ///
  /// In en, this message translates to:
  /// **'F'**
  String get macroFatShort;

  /// No description provided for @editorProteinLabel.
  ///
  /// In en, this message translates to:
  /// **'Protein'**
  String get editorProteinLabel;

  /// No description provided for @editorCarbsLabel.
  ///
  /// In en, this message translates to:
  /// **'Carbs'**
  String get editorCarbsLabel;

  /// No description provided for @editorFatLabel.
  ///
  /// In en, this message translates to:
  /// **'Fat'**
  String get editorFatLabel;

  /// No description provided for @editorGramsSuffix.
  ///
  /// In en, this message translates to:
  /// **'g'**
  String get editorGramsSuffix;

  /// No description provided for @editorKcalSuffix.
  ///
  /// In en, this message translates to:
  /// **'kcal'**
  String get editorKcalSuffix;

  /// Edit meal: editorGramsSuffix as a screen reader says it, in editorFieldWithUnit.
  ///
  /// In en, this message translates to:
  /// **'grams'**
  String get editorGramsSpoken;

  /// Edit meal: what a screen reader calls a number field that has its unit drawn beside the number (never drawn itself): 'Protein, grams', 'Calories, kcal', 'Portion for Steamed rice, g'. The visible label stays first, for Voice Control.
  ///
  /// In en, this message translates to:
  /// **'{label}, {unit}'**
  String editorFieldWithUnit(String label, String unit);

  /// The title of the page that the row testProvider opens: the same words. The notes in this file also call the page Test AI provider.
  ///
  /// In en, this message translates to:
  /// **'Test This Provider'**
  String get diagTitle;

  /// Under the title of the page that tests the AI setup. The count: with an API key, the key check, a text and a photo; with the own server, whose key check asks no AI, two.
  ///
  /// In en, this message translates to:
  /// **'Checks your AI setup step by step and names exactly what is broken: configuration, network, key, account credit, reply format, and quota. Running the test uses up to three small AI requests.'**
  String get diagIntro;

  /// No description provided for @diagRunning.
  ///
  /// In en, this message translates to:
  /// **'Testing…'**
  String get diagRunning;

  /// No description provided for @diagRunAgain.
  ///
  /// In en, this message translates to:
  /// **'Run again'**
  String get diagRunAgain;

  /// No description provided for @diagRunChecks.
  ///
  /// In en, this message translates to:
  /// **'Run the checks'**
  String get diagRunChecks;

  /// No description provided for @diagVerdictOk.
  ///
  /// In en, this message translates to:
  /// **'Everything works. If one photo still fails, the problem is that photo: add it again, or enter the meal yourself.'**
  String get diagVerdictOk;

  /// Test AI provider: the verdict above the checks when some did not pass. Names no colour: the status signs are the theme's status colours, and the warning sign is amber in light mode and yellow in dark.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 problem found — its row below says what to do.} other{{count} problems found — their rows below say what to do.}}'**
  String diagVerdictProblems(int count);

  /// No description provided for @diagStageTestRun.
  ///
  /// In en, this message translates to:
  /// **'Test run'**
  String get diagStageTestRun;

  /// No description provided for @diagTestRunFailed.
  ///
  /// In en, this message translates to:
  /// **'The check itself failed part-way through.'**
  String get diagTestRunFailed;

  /// No description provided for @diagFixTestRun.
  ///
  /// In en, this message translates to:
  /// **'Re-run; if it keeps failing here, the provider is answering something the app cannot parse at all.'**
  String get diagFixTestRun;

  /// No description provided for @diagStageConfiguration.
  ///
  /// In en, this message translates to:
  /// **'Configuration'**
  String get diagStageConfiguration;

  /// No description provided for @diagStageEndpoint.
  ///
  /// In en, this message translates to:
  /// **'Endpoint reachability'**
  String get diagStageEndpoint;

  /// No description provided for @diagStageAuth.
  ///
  /// In en, this message translates to:
  /// **'Authentication'**
  String get diagStageAuth;

  /// No description provided for @diagStageText.
  ///
  /// In en, this message translates to:
  /// **'Text analysis'**
  String get diagStageText;

  /// No description provided for @diagStagePhoto.
  ///
  /// In en, this message translates to:
  /// **'Photo analysis'**
  String get diagStagePhoto;

  /// No description provided for @diagStageQuota.
  ///
  /// In en, this message translates to:
  /// **'Quota'**
  String get diagStageQuota;

  /// No description provided for @diagNoServerAddress.
  ///
  /// In en, this message translates to:
  /// **'No server address is set.'**
  String get diagNoServerAddress;

  /// No description provided for @diagFixEnterServer.
  ///
  /// In en, this message translates to:
  /// **'Enter your server address in Settings, then re-run.'**
  String get diagFixEnterServer;

  /// No description provided for @diagNoUploadKey.
  ///
  /// In en, this message translates to:
  /// **'No server upload key is set.'**
  String get diagNoUploadKey;

  /// No description provided for @diagNoApiKey.
  ///
  /// In en, this message translates to:
  /// **'No API key is set for this provider.'**
  String get diagNoApiKey;

  /// No description provided for @diagFixPasteKey.
  ///
  /// In en, this message translates to:
  /// **'Paste the key in Settings, then re-run.'**
  String get diagFixPasteKey;

  /// No description provided for @diagServerConfigured.
  ///
  /// In en, this message translates to:
  /// **'Server address and upload key are set (backend: {backend}).'**
  String diagServerConfigured(String backend);

  /// No description provided for @diagProviderConfigured.
  ///
  /// In en, this message translates to:
  /// **'Provider \"{provider}\" with a key and model \"{model}\".'**
  String diagProviderConfigured(String provider, String model);

  /// No description provided for @diagTargetServer.
  ///
  /// In en, this message translates to:
  /// **'server'**
  String get diagTargetServer;

  /// No description provided for @diagTargetYourServer.
  ///
  /// In en, this message translates to:
  /// **'your server'**
  String get diagTargetYourServer;

  /// No description provided for @diagEndpointAnswered.
  ///
  /// In en, this message translates to:
  /// **'The {target} endpoint answered.'**
  String diagEndpointAnswered(String target);

  /// No description provided for @diagEndpointUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Could not reach {target} at all.'**
  String diagEndpointUnreachable(String target);

  /// No description provided for @diagFixVpn.
  ///
  /// In en, this message translates to:
  /// **'This provider could not be reached from your network. Check the connection and try again, or switch to another provider.'**
  String get diagFixVpn;

  /// No description provided for @diagFixServerUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Check the server address, that the server is running, and your network.'**
  String get diagFixServerUnreachable;

  /// No description provided for @diagFixNetwork.
  ///
  /// In en, this message translates to:
  /// **'Check your network connection and try again.'**
  String get diagFixNetwork;

  /// No description provided for @diagKeyAccepted.
  ///
  /// In en, this message translates to:
  /// **'The provider accepted your key.'**
  String get diagKeyAccepted;

  /// No description provided for @diagOutOfCredit.
  ///
  /// In en, this message translates to:
  /// **'The key works, but the account cannot pay right now.'**
  String get diagOutOfCredit;

  /// No description provided for @diagDailyQuotaUsed.
  ///
  /// In en, this message translates to:
  /// **'The key works, but today\'s quota is used up.'**
  String get diagDailyQuotaUsed;

  /// No description provided for @diagFixTopUp.
  ///
  /// In en, this message translates to:
  /// **'Add credit, turn on billing or raise the spending limit at the provider. On a free tier, wait for the daily limit to reset.'**
  String get diagFixTopUp;

  /// diagFixTopUp for GLM (Zhipu), which has a free model and no free amount a day.
  ///
  /// In en, this message translates to:
  /// **'Add credit in the GLM console, or choose the free model glm-4.6v-flash.'**
  String get diagFixTopUpGlm;

  /// diagFixTopUp for services without a free amount a day (Doubao, DeepSeek).
  ///
  /// In en, this message translates to:
  /// **'Add credit in the provider\'s console, then try again.'**
  String get diagFixTopUpConsole;

  /// No description provided for @diagRateLimited.
  ///
  /// In en, this message translates to:
  /// **'The key works, but the provider is rate-limiting right now.'**
  String get diagRateLimited;

  /// No description provided for @diagFixWaitRateLimit.
  ///
  /// In en, this message translates to:
  /// **'Wait a minute and re-run; photos are kept and retried automatically meanwhile.'**
  String get diagFixWaitRateLimit;

  /// The key row of Test AI provider (a warning; the checks go on) when the short check request got no verdict on the key: the connection dropped, no answer came in time, or the provider failed (HTTP 408 or 5xx). Must not say that the key works or that anything is rate-limited. diagServerKeyNotChecked is the same for the own server.
  ///
  /// In en, this message translates to:
  /// **'The key could not be checked: no usable answer came from the provider.'**
  String get diagKeyNotChecked;

  /// No description provided for @diagKeyRejected.
  ///
  /// In en, this message translates to:
  /// **'The key was not accepted.'**
  String get diagKeyRejected;

  /// No description provided for @diagFixRecopyKey.
  ///
  /// In en, this message translates to:
  /// **'Re-copy the key from the provider console, and check that it belongs to this provider (keys are not interchangeable).'**
  String get diagFixRecopyKey;

  /// The key row of Test AI provider when the provider refused the short check request for a reason that says nothing about the key; what it answered is the line under this one. The text and photo checks follow.
  ///
  /// In en, this message translates to:
  /// **'The provider answered the key check with an error that is not about the key. The checks below show what works.'**
  String get diagKeyCheckUnclear;

  /// No description provided for @diagModelNotFound.
  ///
  /// In en, this message translates to:
  /// **'The key works, but the model \"{model}\" was not found.'**
  String diagModelNotFound(String model);

  /// No description provided for @diagTextOk.
  ///
  /// In en, this message translates to:
  /// **'The model answered JSON — \"Describe a meal\" and \"Fix or delete a meal\" work.'**
  String get diagTextOk;

  /// No description provided for @diagTextBad.
  ///
  /// In en, this message translates to:
  /// **'The text request did not succeed (busy server, rate limit or closed usage window, timeout, or no JSON from the model).'**
  String get diagTextBad;

  /// No description provided for @diagTextBadDetail.
  ///
  /// In en, this message translates to:
  /// **'\"Describe a meal\" and \"Fix or delete a meal\" may fail; photo analysis can still work.'**
  String get diagTextBadDetail;

  /// No description provided for @diagFixPickModel.
  ///
  /// In en, this message translates to:
  /// **'If this persists, pick a different model in Settings.'**
  String get diagFixPickModel;

  /// No description provided for @diagTextBadPhotoAlsoFailed.
  ///
  /// In en, this message translates to:
  /// **'\"Describe a meal\" and \"Fix or delete a meal\" may fail. The photo request below failed too, so its reason is the likely cause of both.'**
  String get diagTextBadPhotoAlsoFailed;

  /// No description provided for @diagFixTextPickModel.
  ///
  /// In en, this message translates to:
  /// **'If photo analysis works but this keeps failing, pick a different model in Settings.'**
  String get diagFixTextPickModel;

  /// No description provided for @diagFixTextFollowPhoto.
  ///
  /// In en, this message translates to:
  /// **'Follow the fix on the photo row, then run the test again.'**
  String get diagFixTextFollowPhoto;

  /// No description provided for @diagPhotoOk.
  ///
  /// In en, this message translates to:
  /// **'The model analyzed a test image and answered the meal format.'**
  String get diagPhotoOk;

  /// No description provided for @diagPhotoThoughtFood.
  ///
  /// In en, this message translates to:
  /// **'It even thought the test disc was food.'**
  String get diagPhotoThoughtFood;

  /// No description provided for @diagPhotoNotFood.
  ///
  /// In en, this message translates to:
  /// **'Verdict \"not food\" — correct for the test image.'**
  String get diagPhotoNotFood;

  /// No description provided for @diagPhotoTempFail.
  ///
  /// In en, this message translates to:
  /// **'Photo analysis failed with a temporary problem.'**
  String get diagPhotoTempFail;

  /// No description provided for @diagPhotoLimit.
  ///
  /// In en, this message translates to:
  /// **'Photo analysis failed: a limit has been reached.'**
  String get diagPhotoLimit;

  /// No description provided for @diagPhotoPermFail.
  ///
  /// In en, this message translates to:
  /// **'Photo analysis failed, and retrying will not fix it.'**
  String get diagPhotoPermFail;

  /// No description provided for @diagFixPhotoTemp.
  ///
  /// In en, this message translates to:
  /// **'Usually a rate limit or a busy server — photos are kept and retried automatically.'**
  String get diagFixPhotoTemp;

  /// No description provided for @diagFixPhotoPerm.
  ///
  /// In en, this message translates to:
  /// **'Read the message above — it names the broken piece (model, format, or account).'**
  String get diagFixPhotoPerm;

  /// No description provided for @diagQuotaPaused.
  ///
  /// In en, this message translates to:
  /// **'Analyses are paused — the daily quota was hit.'**
  String get diagQuotaPaused;

  /// No description provided for @diagQuotaPausedUntil.
  ///
  /// In en, this message translates to:
  /// **'Paused until {until}.'**
  String diagQuotaPausedUntil(String until);

  /// No description provided for @diagFixQuota.
  ///
  /// In en, this message translates to:
  /// **'Wait it out (photos are kept), or change the model, key or provider to resume immediately.'**
  String get diagFixQuota;

  /// No description provided for @diagQuotaOk.
  ///
  /// In en, this message translates to:
  /// **'No quota pause is active.'**
  String get diagQuotaOk;

  /// Heading of the background-scan history on the Test AI provider page.
  ///
  /// In en, this message translates to:
  /// **'Recent background scans'**
  String get diagBgRunsTitle;

  /// No description provided for @diagBgRunsIntro.
  ///
  /// In en, this message translates to:
  /// **'What the last background scans did, newest first. A scan with no end time was stopped by the system part-way; its last step shows where.'**
  String get diagBgRunsIntro;

  /// No description provided for @diagBgRunsNone.
  ///
  /// In en, this message translates to:
  /// **'No background scan has been recorded yet.'**
  String get diagBgRunsNone;

  /// No description provided for @diagBgRunUnfinished.
  ///
  /// In en, this message translates to:
  /// **'did not finish'**
  String get diagBgRunUnfinished;

  /// No description provided for @diagBgRunSeconds.
  ///
  /// In en, this message translates to:
  /// **'{seconds} s'**
  String diagBgRunSeconds(int seconds);

  /// No description provided for @diagBgRunCounts.
  ///
  /// In en, this message translates to:
  /// **'Photos: {listed} listed, {read} read, {processed} processed, {logged} logged, {later} left for later'**
  String diagBgRunCounts(
    int listed,
    int read,
    int processed,
    int logged,
    int later,
  );

  /// Diagnostics › Recent background scans, under the counts line (diagBgRunCounts), only when the number is above 0: photos the scan listed and did not read again because an earlier scan had already checked each one (it is a meal, or is not food, and so on).
  ///
  /// In en, this message translates to:
  /// **'Already checked, not read again: {count}'**
  String diagBgRunAlreadyLogged(int count);

  /// Diagnostics › Recent background scans, under the counts line of a scan that left photos for later (the 'left for later' number of diagBgRunCounts). {reasons} is one or more of the diagBgLeft* phrases, each with its count, joined by diagBgLeftJoin.
  ///
  /// In en, this message translates to:
  /// **'Why they were left: {reasons}'**
  String diagBgRunLeftWhy(String reasons);

  /// What goes between two reasons in diagBgRunLeftWhy.
  ///
  /// In en, this message translates to:
  /// **'; '**
  String get diagBgLeftJoin;

  /// A reason in diagBgRunLeftWhy: the AI service (the user's own server, or a provider) answered that it was busy, or that a rate limit was hit (HTTP 429: the provider's rate or spend limit). The app records both under this one reason, so the words must say both. {count} is how many photos.
  ///
  /// In en, this message translates to:
  /// **'the AI service was busy, or a rate limit was hit ({count})'**
  String diagBgLeftBusy(int count);

  /// A reason in diagBgRunLeftWhy: no connection to the AI service, or it answered with a server error. The app records both under this one reason, so the words must say both.
  ///
  /// In en, this message translates to:
  /// **'the AI service could not be reached, or answered with an error ({count})'**
  String diagBgLeftUnreachable(int count);

  /// A reason in diagBgRunLeftWhy: the photo had been sent, and the background scan had to end (iOS gives it about 30 seconds) before an answer came, or after one came and before the app had saved it. The app records both under this one reason, so the words must say both.
  ///
  /// In en, this message translates to:
  /// **'the scan\'s time ran out before the AI service answered, or before its answer was saved ({count})'**
  String diagBgLeftDeadline(int count);

  /// A reason in diagBgRunLeftWhy: the background scan had to end while the phone was still preparing the photo (hashing it, reserving it, the on-phone food check of a glasses photo, or decoding it); nothing had been sent for it.
  ///
  /// In en, this message translates to:
  /// **'the scan\'s time ran out before the photo was sent ({count})'**
  String diagBgLeftPreparing(int count);

  /// A reason in diagBgRunLeftWhy: the photos the scan listed and never started, because its time for starting photos was over.
  ///
  /// In en, this message translates to:
  /// **'not started, the scan\'s time was over ({count})'**
  String diagBgLeftNotOffered(int count);

  /// A reason in diagBgRunLeftWhy: any other reason a photo waits for a later scan (it waits for the app to be opened, another scan holds it, …).
  ///
  /// In en, this message translates to:
  /// **'another reason ({count})'**
  String diagBgLeftOther(int count);

  /// No description provided for @diagBgRunKilled.
  ///
  /// In en, this message translates to:
  /// **'Ended by the system before it finished — last step: {step}.'**
  String diagBgRunKilled(String step);

  /// No description provided for @diagBgStageBoot.
  ///
  /// In en, this message translates to:
  /// **'starting'**
  String get diagBgStageBoot;

  /// No description provided for @diagBgStageSettings.
  ///
  /// In en, this message translates to:
  /// **'loading settings'**
  String get diagBgStageSettings;

  /// No description provided for @diagBgStageScan.
  ///
  /// In en, this message translates to:
  /// **'listing photos'**
  String get diagBgStageScan;

  /// No description provided for @diagBgStagePhoto.
  ///
  /// In en, this message translates to:
  /// **'processing a photo'**
  String get diagBgStagePhoto;

  /// No description provided for @diagBgStageCheckpoint.
  ///
  /// In en, this message translates to:
  /// **'saving progress'**
  String get diagBgStageCheckpoint;

  /// No description provided for @diagBgStageDone.
  ///
  /// In en, this message translates to:
  /// **'finished'**
  String get diagBgStageDone;

  /// No description provided for @diagBgStopDone.
  ///
  /// In en, this message translates to:
  /// **'Finished.'**
  String get diagBgStopDone;

  /// No description provided for @diagBgStopBudget.
  ///
  /// In en, this message translates to:
  /// **'Used its time; the rest waits for the next scan.'**
  String get diagBgStopBudget;

  /// No description provided for @diagBgStopPaused.
  ///
  /// In en, this message translates to:
  /// **'Automatic analysis is paused.'**
  String get diagBgStopPaused;

  /// No description provided for @diagBgStopNoKey.
  ///
  /// In en, this message translates to:
  /// **'No API key is set.'**
  String get diagBgStopNoKey;

  /// No description provided for @diagBgStopWatcherOff.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is off.'**
  String get diagBgStopWatcherOff;

  /// No description provided for @diagBgStopNoPermission.
  ///
  /// In en, this message translates to:
  /// **'No access to photos.'**
  String get diagBgStopNoPermission;

  /// Test AI provider › Recent background scans: how a run ended when sending to the AI service the settings name is stopped (Stop Sharing) or was never allowed; nothing was read or sent. iPhone only.
  ///
  /// In en, this message translates to:
  /// **'Not run: sharing with the AI service is stopped.'**
  String get diagBgStopNoConsent;

  /// No description provided for @diagBgStopError.
  ///
  /// In en, this message translates to:
  /// **'Stopped by an error ({kind}).'**
  String diagBgStopError(String kind);

  /// No description provided for @diagBgRunWatermark.
  ///
  /// In en, this message translates to:
  /// **'Scanned up to: {before} → {after}'**
  String diagBgRunWatermark(String before, String after);

  /// No description provided for @diagBgRunWatermarkNone.
  ///
  /// In en, this message translates to:
  /// **'none'**
  String get diagBgRunWatermarkNone;

  /// iPhone, Diagnostics › Recent background scans, first line: iOS holds a request for the next background scan. {time} is when the app last asked iOS, as a local 'yyyy-MM-dd HH:mm'.
  ///
  /// In en, this message translates to:
  /// **'Next scan: scheduled. iOS holds the request and picks the time. Checked {time}.'**
  String diagBgScheduleOk(String time);

  /// As diagBgScheduleOk, when iOS answered the app's request with 'unavailable' and holds none.
  ///
  /// In en, this message translates to:
  /// **'Next scan: not scheduled. iOS is not taking background requests from Chopstats right now. Checked {time}.'**
  String diagBgScheduleUnavailable(String time);

  /// As diagBgScheduleUnavailable, for any other refusal; {code} as in backgroundScanNotScheduledRefused.
  ///
  /// In en, this message translates to:
  /// **'Next scan: not scheduled. iOS refused the request ({code}). Checked {time}.'**
  String diagBgScheduleRefused(String code, String time);

  /// Diagnostics section: photos other apps (the Meta AI app for glasses, AirDrop, WeChat) added to the library after they were taken, which the automatic scan caught through the photo library's change history.
  ///
  /// In en, this message translates to:
  /// **'Late imports (other apps, glasses)'**
  String get diagLateImportsTitle;

  /// {time} is when the app last checked for late imports (yyyy-MM-dd HH:mm), or 'none'.
  ///
  /// In en, this message translates to:
  /// **'{n} caught in 7 days · last {time}'**
  String diagLateImportsSummary(int n, String time);

  /// No description provided for @diagLateImportsRescanning.
  ///
  /// In en, this message translates to:
  /// **'History expired — rescanning'**
  String get diagLateImportsRescanning;

  /// No description provided for @diagLateImportsNeedsIos16.
  ///
  /// In en, this message translates to:
  /// **'Needs iOS 16'**
  String get diagLateImportsNeedsIos16;

  /// Diagnostics section (design G3): the last Meta glasses photos and what the automatic intake did with each.
  ///
  /// In en, this message translates to:
  /// **'Glasses check'**
  String get diagGlassesTitle;

  /// No description provided for @diagGlassesIntro.
  ///
  /// In en, this message translates to:
  /// **'The last 20 Meta glasses photos from the past 14 days and what happened to each. Locations are never shown.'**
  String get diagGlassesIntro;

  /// No description provided for @diagGlassesNone.
  ///
  /// In en, this message translates to:
  /// **'No Meta glasses photos in the past 14 days.'**
  String get diagGlassesNone;

  /// How the photo was recognized as a glasses photo: {signal} is diagGlassesSignalFilename, diagGlassesSignalAlbum or diagGlassesSignalExif.
  ///
  /// In en, this message translates to:
  /// **'Signal: {signal}'**
  String diagGlassesSignal(String signal);

  /// No description provided for @diagGlassesSignalFilename.
  ///
  /// In en, this message translates to:
  /// **'filename'**
  String get diagGlassesSignalFilename;

  /// No description provided for @diagGlassesSignalAlbum.
  ///
  /// In en, this message translates to:
  /// **'album'**
  String get diagGlassesSignalAlbum;

  /// No description provided for @diagGlassesSignalExif.
  ///
  /// In en, this message translates to:
  /// **'EXIF'**
  String get diagGlassesSignalExif;

  /// How long after it was taken the photo joined the photo library. {lag} is a diagDuration* string.
  ///
  /// In en, this message translates to:
  /// **'import lag {lag}'**
  String diagGlassesLag(String lag);

  /// No description provided for @diagGlassesLagUnknown.
  ///
  /// In en, this message translates to:
  /// **'import lag unknown'**
  String get diagGlassesLagUnknown;

  /// The photo carries a GPS position (never shown).
  ///
  /// In en, this message translates to:
  /// **'GPS yes'**
  String get diagGlassesGpsYes;

  /// No description provided for @diagGlassesGpsNo.
  ///
  /// In en, this message translates to:
  /// **'GPS no'**
  String get diagGlassesGpsNo;

  /// The GPS fix time minus the capture time, signed, as m:ss or h:mm:ss, e.g. +0:20.
  ///
  /// In en, this message translates to:
  /// **'GPS time {delta}'**
  String diagGlassesGpsTime(String delta);

  /// The on-device food score, 0.00–1.00, e.g. food 0.63.
  ///
  /// In en, this message translates to:
  /// **'food {score}'**
  String diagGlassesFood(String score);

  /// No on-device food check ran on this photo.
  ///
  /// In en, this message translates to:
  /// **'food —'**
  String get diagGlassesFoodNone;

  /// No description provided for @diagGlassesOutcomeLogged.
  ///
  /// In en, this message translates to:
  /// **'logged'**
  String get diagGlassesOutcomeLogged;

  /// The on-device check found no food: the photo was never sent to the AI.
  ///
  /// In en, this message translates to:
  /// **'not food'**
  String get diagGlassesOutcomeNotFood;

  /// No description provided for @diagGlassesOutcomeNotFoodAi.
  ///
  /// In en, this message translates to:
  /// **'not food (AI)'**
  String get diagGlassesOutcomeNotFoodAi;

  /// No description provided for @diagGlassesOutcomeDuplicate.
  ///
  /// In en, this message translates to:
  /// **'duplicate'**
  String get diagGlassesOutcomeDuplicate;

  /// No description provided for @diagGlassesOutcomePreviewWait.
  ///
  /// In en, this message translates to:
  /// **'waiting for full size'**
  String get diagGlassesOutcomePreviewWait;

  /// The Meta glasses photos switch (Settings > Photos) was off.
  ///
  /// In en, this message translates to:
  /// **'excluded'**
  String get diagGlassesOutcomeExcluded;

  /// The on-device food check could not run in the background; the photo waits for the app to be opened.
  ///
  /// In en, this message translates to:
  /// **'waiting for the app to open'**
  String get diagGlassesOutcomeAppWait;

  /// No description provided for @diagGlassesOutcomeQueued.
  ///
  /// In en, this message translates to:
  /// **'waiting for the next scan'**
  String get diagGlassesOutcomeQueued;

  /// No description provided for @diagGlassesOutcomeRetry.
  ///
  /// In en, this message translates to:
  /// **'will retry'**
  String get diagGlassesOutcomeRetry;

  /// No description provided for @diagGlassesOutcomeFailed.
  ///
  /// In en, this message translates to:
  /// **'failed'**
  String get diagGlassesOutcomeFailed;

  /// No description provided for @diagDurationUnderMinute.
  ///
  /// In en, this message translates to:
  /// **'<1 min'**
  String get diagDurationUnderMinute;

  /// No description provided for @diagDurationMinutes.
  ///
  /// In en, this message translates to:
  /// **'{n} min'**
  String diagDurationMinutes(int n);

  /// No description provided for @diagDurationHours.
  ///
  /// In en, this message translates to:
  /// **'{h} h {m} min'**
  String diagDurationHours(int h, int m);

  /// No description provided for @diagDurationDays.
  ///
  /// In en, this message translates to:
  /// **'{n} d'**
  String diagDurationDays(int n);

  /// No description provided for @addPhotosTitle.
  ///
  /// In en, this message translates to:
  /// **'Recent photos'**
  String get addPhotosTitle;

  /// Log › From recent photos, the bar under the grid once several photos have been checked, under 'N photos checked.': how many of them became a meal. The parts that apply are joined by ' · ', so none has a full stop.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 meal logged} other{{count} meals logged}}'**
  String pickedPhotosMeals(int count);

  /// pickedPhotosMeals when none of the meals is on Today: a photo's meal goes to the day the photo was taken. No full stop.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 meal logged on an earlier day} other{{count} meals logged on earlier days}}'**
  String pickedPhotosMealsEarlier(int count);

  /// pickedPhotosMeals when some of the meals are not on Today. No full stop.
  ///
  /// In en, this message translates to:
  /// **'{earlier, plural, =1{{count} meals logged, 1 of them on an earlier day} other{{count} meals logged, {earlier} of them on earlier days}}'**
  String pickedPhotosMealsSomeEarlier(int count, int earlier);

  /// The message about several photos picked together once their page was closed. checked: todayScanDone, a full sentence. came: the line of pickedPhotosMeals.
  ///
  /// In en, this message translates to:
  /// **'{checked} {came}'**
  String pickedPhotosSaid(String checked, String came);

  /// How many of the photos picked together showed leftovers, which changed an earlier meal. One part of the line of pickedPhotosMeals.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 with leftovers} other{{count} with leftovers}}'**
  String pickedPhotosLeftovers(int count);

  /// How many of the photos picked together were in the log before. One part of the line of pickedPhotosMeals.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 already logged} other{{count} already logged}}'**
  String pickedPhotosAlready(int count);

  /// How many of the photos picked together showed no food. One part of the line of pickedPhotosMeals.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 without food} other{{count} without food}}'**
  String pickedPhotosNoFood(int count);

  /// How many of the photos picked together another run of the app was analyzing already. One part of the line of pickedPhotosMeals.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 still being analyzed} other{{count} still being analyzed}}'**
  String pickedPhotosInFlight(int count);

  /// How many of the photos picked together could not be analyzed; their tiles say why. One part of the line of pickedPhotosMeals.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 not analyzed} other{{count} not analyzed}}'**
  String pickedPhotosFailed(int count);

  /// No description provided for @addPhotoUnreadable.
  ///
  /// In en, this message translates to:
  /// **'That photo could not be read (too large or removed).'**
  String get addPhotoUnreadable;

  /// Log › From recent photos when the photo library could not be listed (a PhotoKit or MediaStore error), above a Retry, like dayLoadFailed and todayLoadFailed. A fixed sentence: the error's own text goes to the debug log only (it used to append the error itself, a raw PlatformException in English; round 3, r3l10n-2).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load your photos.'**
  String get addPhotosLoadFailed;

  /// Screen-reader label of one recent-photo grid cell; {when} is the day and clock the photo was taken.
  ///
  /// In en, this message translates to:
  /// **'Photo {n} of {total}, {when}'**
  String photoCellLabel(int n, int total, String when);

  /// Screen-reader words for a photo picked on Recent photos whose turn to be checked is still to come, said after its place and time (photoCellLabel): 'Photo 2 of 30, Today 08:05 PM, Waiting'. On the screen the photo has its number in the line instead.
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get pickedPhotoWaiting;

  /// No description provided for @photoPermissionDenied.
  ///
  /// In en, this message translates to:
  /// **'Chopstats isn\'t allowed to see your photos.'**
  String get photoPermissionDenied;

  /// iPhone, Log › From recent photos and Leftovers: under photoPermissionDenied. Sharing from Apple's Photos app works with no photo access.
  ///
  /// In en, this message translates to:
  /// **'You can still share a photo to Chopstats from the Photos app.'**
  String get photoPermissionShareInstead;

  /// No description provided for @openSystemSettings.
  ///
  /// In en, this message translates to:
  /// **'Open system settings'**
  String get openSystemSettings;

  /// No description provided for @outcomeSaved.
  ///
  /// In en, this message translates to:
  /// **'Meal logged'**
  String get outcomeSaved;

  /// The main button of the sheet that shows the meal a picked photo was logged as (its photo, name, numbers and foods). The meal is saved already: Done closes the sheet and goes to the meal's card on Today.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get resultDone;

  /// No description provided for @outcomeSkipped.
  ///
  /// In en, this message translates to:
  /// **'No food detected'**
  String get outcomeSkipped;

  /// No description provided for @outcomeDuplicate.
  ///
  /// In en, this message translates to:
  /// **'Duplicate photo'**
  String get outcomeDuplicate;

  /// No description provided for @outcomeAlreadyTracked.
  ///
  /// In en, this message translates to:
  /// **'Already logged'**
  String get outcomeAlreadyTracked;

  /// No description provided for @outcomeInFlight.
  ///
  /// In en, this message translates to:
  /// **'Still analyzing'**
  String get outcomeInFlight;

  /// No description provided for @outcomeFailed.
  ///
  /// In en, this message translates to:
  /// **'Analysis failed'**
  String get outcomeFailed;

  /// Title of the picked-photo result dialog when no API key (or no server address/upload key) is set, instead of outcomeFailed: nothing was analyzed, so nothing failed. The body (pickedNoAiYet / errNoServerKey) says what to do.
  ///
  /// In en, this message translates to:
  /// **'AI isn\'t set up yet'**
  String get outcomeNotSetUp;

  /// Log › From recent photos, no API key set: the text under outcomeNotSetUp, and in the bar under the photos, for a photo that was picked. The button beside it is setUpAi; once the user is back with a key, the same photo is analyzed.
  ///
  /// In en, this message translates to:
  /// **'Set up an AI service once, and it estimates this photo and the ones after it.'**
  String get pickedNoAiYet;

  /// Log › From recent photos: in the bar under the photos, once an AI service has been set up for a photo that was picked before, but the user has not allowed sending photos to it. The button beside it is retry, which asks again.
  ///
  /// In en, this message translates to:
  /// **'Not sent yet.'**
  String get pickedNotSentYet;

  /// Title of the picked-photo result dialog when the saved own-server address is not a valid web address (a typo, or no http:// in front), instead of outcomeNotSetUp: the server IS set up. The body (errBadServerAddress) says to check it for typos.
  ///
  /// In en, this message translates to:
  /// **'Check your server address'**
  String get outcomeCheckServer;

  /// No description provided for @outcomeLeftoverApplied.
  ///
  /// In en, this message translates to:
  /// **'Leftovers deducted'**
  String get outcomeLeftoverApplied;

  /// No description provided for @outcomeLogManuallyHint.
  ///
  /// In en, this message translates to:
  /// **'If this IS food, log it yourself — the photo stays attached to the meal.'**
  String get outcomeLogManuallyHint;

  /// Added under a FAILED analysis in the picked-photo dialog (no key, rejected key, network, rate limit…). outcomeLogManuallyHint is for a 'not food' verdict only: a failed photo had no verdict.
  ///
  /// In en, this message translates to:
  /// **'You can still log this meal yourself — the photo stays attached to it.'**
  String get outcomeLogManuallyFailedHint;

  /// Picked-photo dialog body while the daily-quota pause is armed: nothing was sent and Retry would fail the same way, so no Retry is offered. {time} is when the pause lifts (dayTimeLabel, e.g. 'Tomorrow 07:00').
  ///
  /// In en, this message translates to:
  /// **'Analysis is paused — the daily quota is used up (until {time}), so this photo was not sent. Log this meal yourself now, or pick the photo again after that. To resume sooner, turn on billing or raise the quota for your key and run Test This Provider, or switch to another key or provider (Settings › AI Provider).'**
  String outcomeQuotaPausedPickMsg(String time);

  /// No description provided for @outcomeQuotaPausedPickMsgNoTime.
  ///
  /// In en, this message translates to:
  /// **'Analysis is paused — the daily quota is used up, so this photo was not sent. Log this meal yourself now, or pick the photo again later. To resume sooner, turn on billing or raise the quota for your key and run Test This Provider, or switch to another key or provider (Settings › AI Provider).'**
  String get outcomeQuotaPausedPickMsgNoTime;

  /// No description provided for @outcomeUndoLeftover.
  ///
  /// In en, this message translates to:
  /// **'Not leftovers, log as a new meal'**
  String get outcomeUndoLeftover;

  /// No description provided for @outcomeUndoLeftoverDone.
  ///
  /// In en, this message translates to:
  /// **'Deduction undone — the earlier meal is back as it was.'**
  String get outcomeUndoLeftoverDone;

  /// No description provided for @outcomeUndoLeftoverStale.
  ///
  /// In en, this message translates to:
  /// **'That meal was changed or deleted since, so it was left as it is.'**
  String get outcomeUndoLeftoverStale;

  /// No description provided for @okButton.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get okButton;

  /// No description provided for @logManually.
  ///
  /// In en, this message translates to:
  /// **'Log manually'**
  String get logManually;

  /// No description provided for @describeTitle.
  ///
  /// In en, this message translates to:
  /// **'Describe a meal'**
  String get describeTitle;

  /// No description provided for @describeLabel.
  ///
  /// In en, this message translates to:
  /// **'What did you eat?'**
  String get describeLabel;

  /// Two examples in the empty field. The second names another day, which the page then offers (describeDayLabel).
  ///
  /// In en, this message translates to:
  /// **'e.g. \"two eggs and toast with butter\"\nor \"last night: a bowl of beef noodle soup\"'**
  String get describeHint;

  /// On the Describe page, for a meal of today.
  ///
  /// In en, this message translates to:
  /// **'Any language works. What you describe goes on today\'s list once it is estimated. You can change it there, its day too.'**
  String get describeHelp;

  /// In place of describeHelp when the meal goes on another day than today, which the page names above or below it (describeDayLabel, describeOnDay).
  ///
  /// In en, this message translates to:
  /// **'Any language works. What you describe goes on the list once it is estimated. You can change it there.'**
  String get describeHelpOtherDay;

  /// No description provided for @describeEstimating.
  ///
  /// In en, this message translates to:
  /// **'Estimating…'**
  String get describeEstimating;

  /// No description provided for @describeEstimate.
  ///
  /// In en, this message translates to:
  /// **'Estimate and log'**
  String get describeEstimate;

  /// On the Describe page, and on the row of a description that is still being estimated, when its meal goes on another day than today. A screen reader also says it when the words typed name a day (describeDayLabel); {day} can then have a time (describeDayTime).
  ///
  /// In en, this message translates to:
  /// **'Will be logged on {day}.'**
  String describeOnDay(String day);

  /// In place of describeOnDay on the row of a description that could not be estimated: nothing is logged of it until the user sends it again.
  ///
  /// In en, this message translates to:
  /// **'For {day}'**
  String describedForDay(String day);

  /// Row of a description that could not be estimated, when the app has no reason to show for it.
  ///
  /// In en, this message translates to:
  /// **'Not estimated yet.'**
  String get describedFailed;

  /// Row of a description that did not get through to the AI. The button Retry is under it.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the AI service (network or service issue). Your text is kept.'**
  String get describedUnreachable;

  /// describedUnreachable when the user's own server is in use.
  ///
  /// In en, this message translates to:
  /// **'Could not reach your server. Your text is kept.'**
  String get describedServerUnreachable;

  /// Row of a description that the AI service, or the user's own server, had no time for. As describedUnreachable otherwise.
  ///
  /// In en, this message translates to:
  /// **'The AI is busy right now. Your text is kept.'**
  String get describedBusy;

  /// No description provided for @describedUnusable.
  ///
  /// In en, this message translates to:
  /// **'The AI\'s answer could not be used. Try again, or say it another way.'**
  String get describedUnusable;

  /// No description provided for @describedEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit text'**
  String get describedEdit;

  /// Tooltip of the x on the row of a description that is not a meal yet.
  ///
  /// In en, this message translates to:
  /// **'Remove this description'**
  String get describedRemove;

  /// No description provided for @describedRemoved.
  ///
  /// In en, this message translates to:
  /// **'Description removed.'**
  String get describedRemoved;

  /// Snackbar, when the row that says why is not on screen. True of every reason: no estimate, or one that could not be saved.
  ///
  /// In en, this message translates to:
  /// **'The meal you described wasn\'t logged.'**
  String get describedNotLogged;

  /// One description that held several meals, or a scan of the phone's photos (Watch Camera Roll) that logged several. count is 2 or more.
  ///
  /// In en, this message translates to:
  /// **'{count} meals logged — ~{kcal} kcal'**
  String describedLoggedMany(int count, String kcal);

  /// describedLoggedMany for another day than today. {day} as in outcomeSavedOnDayMsg.
  ///
  /// In en, this message translates to:
  /// **'{count} meals logged for {day} — ~{kcal} kcal'**
  String describedLoggedManyOnDay(int count, String day, String kcal);

  /// What is said once a description is logged whose words name the times of several meals ("eggs for breakfast, soup for lunch"), when the AI's answer has another number of meals: they all got the first time. {logged} is describedLoggedMany, describedLoggedManyOnDay, outcomeSavedMsg or outcomeSavedOnDayMsg; {time} is a clock, 8:00 AM.
  ///
  /// In en, this message translates to:
  /// **'{logged}. Could not match the times: logged at {time}.'**
  String describedOneTime(String logged, String time);

  /// No description provided for @notificationsOffHint.
  ///
  /// In en, this message translates to:
  /// **'Notifications are off — the daily summary can\'t be delivered.'**
  String get notificationsOffHint;

  /// Settings > Daily summary: grey line instead of notificationsOffHint while the app has not asked for the notification permission (on iPhone, since it was opened: it can also be an earlier No). Followed by the notificationsAllowAction button.
  ///
  /// In en, this message translates to:
  /// **'To get the daily summary, allow notifications.'**
  String get notificationsAllowHint;

  /// No description provided for @outcomeSavedMsg.
  ///
  /// In en, this message translates to:
  /// **'Meal logged: {summary}'**
  String outcomeSavedMsg(String summary);

  /// Snackbar after a photo was logged, in place of outcomeSavedMsg when the meal is not dated today: a photo's meal goes to the day the photo was taken, so last night's dinner logged this morning is not on Today. {day} is that day as History writes it (historyDayPattern: 'Sunday, Dec 20'; zh '12月20日周日'), {summary} the meal's name and calories (outcomeSavedSummary). Also in place of usualLoggedSnack, when My usual foods logged a food on another day than today: {summary} is then 'Oatmeal · 320 kcal', and the snackbar has Undo.
  ///
  /// In en, this message translates to:
  /// **'Meal logged for {day}: {summary}'**
  String outcomeSavedOnDayMsg(String day, String summary);

  /// No description provided for @outcomeLeftoverMsg.
  ///
  /// In en, this message translates to:
  /// **'Leftovers deducted: {summary}'**
  String outcomeLeftoverMsg(String summary);

  /// The {summary} of outcomeSavedMsg: the meal and its calories. Also what a screen reader is told when a tap on a Logged meals card (both phones) or View (mealViewAction, Android) brings that meal on screen.
  ///
  /// In en, this message translates to:
  /// **'{name} — ~{kcal} kcal'**
  String outcomeSavedSummary(String name, String kcal);

  /// The {summary} of outcomeLeftoverMsg: the meal, the calories cut and its new total.
  ///
  /// In en, this message translates to:
  /// **'{name} — −{delta} kcal, now ~{total} kcal'**
  String outcomeLeftoverSummary(String name, String delta, String total);

  /// No description provided for @outcomeFailedKeptMsg.
  ///
  /// In en, this message translates to:
  /// **'Photo analysis failed — kept for retry. {reason}'**
  String outcomeFailedKeptMsg(String reason);

  /// Snackbar for a photo that failed for good: no scan takes it again by itself (outcomeFailedKeptMsg is for one that was let go and will be). {reason} is the failure line, a whole sentence. The photo waits in Photo Coverage (settingsRowCoverage), where it can be retried or its meal entered by hand. Name the photo, never 'it': many reasons end with a key, a model name or an account to check, and 'enter it' would mean that. Keep it short: at the largest text sizes the message has to scroll. A line that already says what to do with the photo (errContentBlocked, errLeftoverUnsure, errProfileTooLong, errServerFailedFinal, errServerRejected) is shown alone, and outcomeFailedKeptMsgPlay is for a photo Photo Coverage may not list.
  ///
  /// In en, this message translates to:
  /// **'Photo not logged. {reason} Find the photo in Settings › Photo Coverage.'**
  String outcomeFailedFinalMsg(String reason);

  /// No description provided for @backlogTruncatedWarning.
  ///
  /// In en, this message translates to:
  /// **'Photo library backlog is very large — some older photos may need to be added manually.'**
  String get backlogTruncatedWarning;

  /// No description provided for @outcomeNotFoodMsg.
  ///
  /// In en, this message translates to:
  /// **'No food detected in this photo.'**
  String get outcomeNotFoodMsg;

  /// No description provided for @outcomeDuplicateMsg.
  ///
  /// In en, this message translates to:
  /// **'Looks like a duplicate of a photo logged minutes ago.'**
  String get outcomeDuplicateMsg;

  /// No description provided for @outcomeAlreadyTrackedMsg.
  ///
  /// In en, this message translates to:
  /// **'This photo was already logged.'**
  String get outcomeAlreadyTrackedMsg;

  /// No description provided for @outcomeInFlightMsg.
  ///
  /// In en, this message translates to:
  /// **'This photo is still being analyzed — check back in a moment.'**
  String get outcomeInFlightMsg;

  /// No description provided for @errNoApiKey.
  ///
  /// In en, this message translates to:
  /// **'No API key is set for this provider — add one in Settings.'**
  String get errNoApiKey;

  /// No description provided for @errNoServerKey.
  ///
  /// In en, this message translates to:
  /// **'No server address or upload key is set — add them in Settings.'**
  String get errNoServerKey;

  /// No description provided for @errBadServerAddress.
  ///
  /// In en, this message translates to:
  /// **'The server address in Settings is not a valid web address — check it for typos.'**
  String get errBadServerAddress;

  /// No description provided for @errRejectedKey.
  ///
  /// In en, this message translates to:
  /// **'The provider rejected the API key. Check the key in Settings.'**
  String get errRejectedKey;

  /// A photo was not analyzed, a leftover photo not estimated, or a text request (Describe a meal, Fix or delete a meal, a note in Edit meal) not answered, because the saved API key holds a character no request can carry (a zero-width space picked up by a copy, an accented letter, a full-width character). The app sent nothing, so it never says the provider rejected the key (errRejectedKey). Keep it short: it is also the {reason} of outcomeFailedKeptMsg, outcomeFailedFinalMsg, outcomeFailedKeptMsgPlay, covStoppedBecause and covStoppedLast, in a snackbar that is up for a few seconds and must fit the screen at the largest text size. The whole explanation is Test This Provider's (diagKeyUnsendable). errServerKeyUnsendable says the same of the own server's upload key.
  ///
  /// In en, this message translates to:
  /// **'The API key in Settings has a character that can\'t be sent — copy the key again.'**
  String get errKeyUnsendable;

  /// No description provided for @errRateLimited.
  ///
  /// In en, this message translates to:
  /// **'The provider is rate-limiting right now — the photo is kept and retried later.'**
  String get errRateLimited;

  /// No description provided for @errQuotaPaused.
  ///
  /// In en, this message translates to:
  /// **'Analysis is paused: the daily quota was hit. The photo is kept and retried later.'**
  String get errQuotaPaused;

  /// No description provided for @errNetwork.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the provider (network or service issue). The photo is kept and retried later.'**
  String get errNetwork;

  /// No description provided for @errBadModel.
  ///
  /// In en, this message translates to:
  /// **'The provider rejected the model — check the model name in Settings.'**
  String get errBadModel;

  /// No description provided for @errBadModelDoubao.
  ///
  /// In en, this message translates to:
  /// **'Doubao cannot find this model — Ark needs the exact versioned ID from its model list, and the model must be activated in the Volcengine console.'**
  String get errBadModelDoubao;

  /// The failure line for a photo, a described meal or a chat message, and the key row of Test AI provider, when Volcengine accepts the key but the account has not activated the model (开通管理). Never says that the key was rejected or that the model does not exist. The API Key page says the same in apiKeyModelNotActivated and apiKeyActivateDoubao.
  ///
  /// In en, this message translates to:
  /// **'The key is fine, but this Doubao model is not activated yet. Activate it on the model activation page of the Volcengine console.'**
  String get errModelNotActivatedDoubao;

  /// A photo was not analyzed: the AI service refused the request for a reason the app does not know. {code} is the HTTP status, e.g. 400. A model that takes no photos is a likely cause. 'AI Provider' is settingsRowAiProvider.
  ///
  /// In en, this message translates to:
  /// **'The AI service could not handle this request (HTTP {code}). If this happens every time, choose another model in Settings › AI Provider.'**
  String errRequestFailed(String code);

  /// The failure line for a photo or a chat message, and the key row of Test AI provider, when Qwen accepts the key but does not let it use the selected model: Alibaba Cloud Model Studio is not activated yet, the key's workspace has no permission for the model, or the key is limited to other models. Never says the key was rejected or that the model does not exist.
  ///
  /// In en, this message translates to:
  /// **'The key is fine, but Alibaba Cloud does not let it use this model. In the Model Studio console, check that the service is activated and that this key has access to the model, or choose another model in Settings.'**
  String get errBadModelQwen;

  /// No description provided for @errBadModelOpenRouter.
  ///
  /// In en, this message translates to:
  /// **'OpenRouter cannot find this model — use the full slug from openrouter.ai/models (vendor/model) and pick a model that accepts images.'**
  String get errBadModelOpenRouter;

  /// No description provided for @errBilling.
  ///
  /// In en, this message translates to:
  /// **'The provider account is out of credit or at a spending limit. Add credit or raise the limit in the provider\'s console, then you can analyze this photo again.'**
  String get errBilling;

  /// No description provided for @errBillingText.
  ///
  /// In en, this message translates to:
  /// **'The provider account is out of credit or at a spending limit. Add credit or raise the limit in the provider\'s console.'**
  String get errBillingText;

  /// errBilling for Qwen (Alibaba Cloud Model Studio, 百炼): its free amount is a number of tokens for each model that does not come back, and an account can be set to use that amount only.
  ///
  /// In en, this message translates to:
  /// **'Your Alibaba Cloud balance or free tokens are used up. Add credit in the Alibaba Cloud console. If Model Studio is set to stop when the free amount is used up, turn that off. Then you can analyze this photo again.'**
  String get errBillingQwen;

  /// errBillingQwen for a request without a photo.
  ///
  /// In en, this message translates to:
  /// **'Your Alibaba Cloud balance or free tokens are used up. Add credit in the Alibaba Cloud console. If Model Studio is set to stop when the free amount is used up, turn that off and try again.'**
  String get errBillingQwenText;

  /// A text request (Describe a meal, Fix or delete a meal, a note in Edit meal) that met Gemini's daily limit and so started the pause, in place of nlErrorContactingAi. It was sent, so this must not say that nothing was sent: nlQuotaPaused says that of the requests after it. Also the row of every described meal that waits for the limit to end, sent or not. {time} names the day and the clock, such as Tomorrow 2:05 AM.
  ///
  /// In en, this message translates to:
  /// **'Gemini\'s daily limit was reached, so requests are paused until {time}. To go on now, change the model, key or provider in Settings.'**
  String errQuotaPausedText(String time);

  /// No description provided for @errBadResponse.
  ///
  /// In en, this message translates to:
  /// **'The AI\'s answer could not be used.'**
  String get errBadResponse;

  /// A photo was not logged, or a text request (Describe a meal, Fix or delete a meal, a note in Edit meal) not answered, because the AI's answer reached its length limit before it was complete. The provider bills the request, so nothing is sent again by itself. Keep it short: it is also the {reason} of outcomeFailedFinalMsg, in a snackbar.
  ///
  /// In en, this message translates to:
  /// **'The AI\'s answer was too long and was cut off. Try fewer foods at a time.'**
  String get errAnswerCutOff;

  /// A text request (Describe a meal, Fix or delete a meal, a note in Edit meal) that the AI provider refused to answer, in place of nlErrorContactingAi. errContentBlocked is the same for a photo.
  ///
  /// In en, this message translates to:
  /// **'The provider declined to answer. Try other words.'**
  String get errDeclinedText;

  /// Why a photo was not analyzed: the app could not decode it, or it was sent and the AI provider could not process it. Names neither, as the line is the same for both.
  ///
  /// In en, this message translates to:
  /// **'This photo could not be read.'**
  String get errBadPhoto;

  /// Why a photo was not logged: the AI answered that it shows the leftovers of an earlier meal, but the app could not apply that answer (the AI was unsure, or named a meal that was not in the list). Said alone, as it names what to do, also for a photo the app logs by itself: it has to say that it is about a photo. photo_pipeline.dart holds the English word for word. 'Leftovers' is the Add screen's tile (addLeftover).
  ///
  /// In en, this message translates to:
  /// **'This photo looks like the leftovers of an earlier meal, but the AI wasn\'t sure which one, so nothing was logged or deducted. Use Leftovers to deduct them.'**
  String get errLeftoverUnsure;

  /// No description provided for @errServerBusy.
  ///
  /// In en, this message translates to:
  /// **'Your server is busy with another analysis — the photo is kept and retried later.'**
  String get errServerBusy;

  /// No description provided for @mealCardAutoTitle.
  ///
  /// In en, this message translates to:
  /// **'🍽️ Meal logged automatically'**
  String get mealCardAutoTitle;

  /// Title of the notification for a meal logged automatically: the calories, with the meal's name and mealCardPhotoTaken under it. mealCardAutoTitle for one without calories.
  ///
  /// In en, this message translates to:
  /// **'🍽️ Logged ~{kcal} kcal'**
  String mealCardSavedTitle(String kcal);

  /// Last line of the notification for a meal logged automatically, or changed by a photo of the leftovers. The phone can hold the scan for hours, so the card's own time is not the meal's. {time}: '12:41 PM', or 'Dec 24 7:12 PM' for a photo of another day.
  ///
  /// In en, this message translates to:
  /// **'Photo taken: {time}'**
  String mealCardPhotoTaken(String time);

  /// No description provided for @mealCardLeftoverTitle.
  ///
  /// In en, this message translates to:
  /// **'🍽️ Leftovers deducted'**
  String get mealCardLeftoverTitle;

  /// The daily summary's Android notification channel (its id is the one every install has had, so the user's settings on it survive; until the Play push it was 'Reports & meals' and also carried the meal cards). Shown under Settings › Apps › Chopstats › Notifications and in a card's long-press menu. Android never translates it, so it is re-sent in the app language on every post.
  ///
  /// In en, this message translates to:
  /// **'Daily summary'**
  String get notificationChannelName;

  /// The daily summary channel's description, shown under its name in the system notification settings.
  ///
  /// In en, this message translates to:
  /// **'Your calorie summary, at the time you set'**
  String get notificationChannelDescription;

  /// A day's page (opened from History) error state when reading that day's meals fails; shown with a Retry button (the raw error goes to the debug log only).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load this day\'s meals.'**
  String get dayLoadFailed;

  /// Today tab error state when the meals query fails; shown with a Retry button (the raw error goes to the debug log only).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load today\'s meals.'**
  String get todayLoadFailed;

  /// Today, the first line of the status row under the totals while the automatic photo scan (Watch Camera Roll: at launch, on a return to the app, or as a photo arrives) is sending photos that had no verdict yet. current is the one being checked, from 1; total is how many this scan checks as far as is known, so it can change. No full stop: todayScanKeepOpen is the line under it.
  ///
  /// In en, this message translates to:
  /// **'{total, plural, =1{Checking 1 photo} other{Checking photos: {current} of {total}}}'**
  String todayScanChecking(int current, int total);

  /// Today, the second, smaller line of the todayScanChecking row. Photos become meals one at a time, and iOS stops the scan when the app is left.
  ///
  /// In en, this message translates to:
  /// **'Keep Chopstats open.'**
  String get todayScanKeepOpen;

  /// Screen-reader label of the todayScanChecking row, said once when the row appears: its two lines as one sentence pair, ending in todayScanKeepOpen. It carries no count on purpose: the count changes with every photo and would be said again each time (todayScanCheckingValue holds it).
  ///
  /// In en, this message translates to:
  /// **'Checking photos. Keep Chopstats open.'**
  String get todayScanCheckingLabel;

  /// Screen-reader value of the todayScanChecking row, read after todayScanCheckingLabel when the row is focused: which photo is being checked, of how many.
  ///
  /// In en, this message translates to:
  /// **'{current} of {total}'**
  String todayScanCheckingValue(int current, int total);

  /// Today, the row under the totals while an iCloud backup is being restored, before its meals are here; also the iCloud Backup status line in Settings. todayScanKeepOpen is the line under it on Today.
  ///
  /// In en, this message translates to:
  /// **'Restoring your meals from iCloud…'**
  String get todayRestoring;

  /// The same row once the meals are here and their pictures still come in, one month of pictures at a time.
  ///
  /// In en, this message translates to:
  /// **'Your meals are back. Restoring pictures: {done} of {total, plural, =1{1 month} other{{total} months}}'**
  String todayRestoringPictures(int done, int total);

  /// Screen-reader label of the todayRestoringPictures row, said once: without the count, which changes with every month.
  ///
  /// In en, this message translates to:
  /// **'Your meals are back. Restoring pictures. Keep Chopstats open.'**
  String get todayRestoringPicturesLabel;

  /// Today, the status row for a few seconds after the automatic photo scan has finished: how many photos got a verdict (a meal, or not food). Then the row goes away. A screen reader says it once.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo checked.} other{{count} photos checked.}}'**
  String todayScanDone(int count);

  /// Today, the status row when the automatic photo scan let photos go without a verdict and no reason can be given (another run of the app is still analyzing them). A Retry button (retry) follows.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo is not checked yet.} other{{count} photos are not checked yet.}}'**
  String todayScanWaiting(int count);

  /// Like todayScanWaiting, with why the photos could not be checked: reason is one of the short reason lines (reasonNetwork, reasonServerBusy, reasonServerFailed, reasonRateLimited), which start lower-case and have no full stop. A Retry button (retry) follows.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo is not checked yet ({reason}).} other{{count} photos are not checked yet ({reason}).}}'**
  String todayScanWaitingReason(int count, String reason);

  /// On Today, under autoScanPausedTitle or todayScanWaiting, over a button to AI Provider: why Watch Camera Roll logs nothing. autoScanPausedKey is the long text Settings shows. time is like Today 9:30 PM.
  ///
  /// In en, this message translates to:
  /// **'The AI service rejected your API key. Your photos are kept and are logged once a key works. Next try: {time}.'**
  String todayScanPausedKey(String time);

  /// On Today, under autoScanPausedTitle or todayScanWaiting: the AI service's daily limit is used up, and only time ends that. Settings says it with autoScanWaiting. time is like Tomorrow 1:14 AM.
  ///
  /// In en, this message translates to:
  /// **'Today\'s limit of your AI service is used up. Your photos are kept. Next try: {time}.'**
  String todayScanPausedLimit(String time);

  /// Today, the status row when photos had to wait longer than the lookback window (a refused key, no network, the app not opened) and are not sent by themselves, because there are many or the user has changed the AI service since. date is a short date (Dec 16 / 12月16日): the photos from that day on are checked as usual. Up to: a few of the {count} may have been checked and were not food. The Photo Coverage button (settingsRowCoverage) follows.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo taken before {date} is not checked yet.} other{Up to {count} photos taken before {date} are not checked yet.}}'**
  String todayScanUnchecked(int count, String date);

  /// Message once a scan of the phone's photos (Watch Camera Roll) is over that logged several meals, not all of one day: a photo's meal goes to the day the photo was taken, so these are not all on Today. count is 2 or more; earlier is how many are of a day before today. describedLoggedMany and describedLoggedManyOnDay are for meals of one day.
  ///
  /// In en, this message translates to:
  /// **'{earlier, plural, =1{{count} meals logged, 1 of them on an earlier day.} other{{count} meals logged, {earlier} of them on earlier days.}}'**
  String scanLoggedSomeEarlier(int count, int earlier);

  /// As scanLoggedSomeEarlier, when none of the meals is of today.
  ///
  /// In en, this message translates to:
  /// **'{count} meals logged on earlier days.'**
  String scanLoggedEarlier(int count);

  /// History tab error state when the query fails; shown with a Retry button.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load your history.'**
  String get historyLoadFailed;

  /// In place of the calories of a day without meals, on a line of its own: at the top of the day's page, and in History for the chart's bar that was tapped. Not a full sentence, so no full stop.
  ///
  /// In en, this message translates to:
  /// **'No meals logged'**
  String get dayNoMeals;

  /// On the page of a day without meals, under dayNoMeals: what to do.
  ///
  /// In en, this message translates to:
  /// **'Tap + to add a meal.'**
  String get dayEmpty;

  /// No description provided for @dayAddMealTooltip.
  ///
  /// In en, this message translates to:
  /// **'Add a meal to this day'**
  String get dayAddMealTooltip;

  /// Tooltip of the left arrow beside the total on a day's page: goes to the page of the day before.
  ///
  /// In en, this message translates to:
  /// **'Day before'**
  String get dayBefore;

  /// No description provided for @dayAfter.
  ///
  /// In en, this message translates to:
  /// **'Day after'**
  String get dayAfter;

  /// Snackbar on Today and on the page of a day in History, after Edit meal saved a meal of that day with another date: the meal has left the list. {day} is the new day as its page is titled: 'Tuesday, Dec 15', with the year for another year's ('Sat, Dec 20, 2025'), or tabToday. Its button is mealViewAction.
  ///
  /// In en, this message translates to:
  /// **'Moved to {day}.'**
  String mealMovedToDay(String day);

  /// No description provided for @notFoodTag.
  ///
  /// In en, this message translates to:
  /// **'not food'**
  String get notFoodTag;

  /// Tooltip and screen-reader name of the pencil mark on a meal the user corrected.
  ///
  /// In en, this message translates to:
  /// **'Corrected'**
  String get correctedBadge;

  /// Badge on a meal (Today card and meal editor) whose photo was taken with Meta smart glasses (Ray-Ban/Oakley Meta) and imported by the Meta AI app. 'Meta' is the brand; keep it untranslated.
  ///
  /// In en, this message translates to:
  /// **'Meta glasses'**
  String get captureMetaGlasses;

  /// Fix a meal: note under the field when a request failed in a way the app did not expect, in practice a confirmed delete that could not be written. Other parts of the request may already be saved, so the note does not ask to send it again; the request stays in the field (only the error's type goes to the debug log, never its text).
  ///
  /// In en, this message translates to:
  /// **'That request failed.'**
  String get fixRequestFailed;

  /// No description provided for @fixTitle.
  ///
  /// In en, this message translates to:
  /// **'Fix a meal'**
  String get fixTitle;

  /// No description provided for @fixIntro.
  ///
  /// In en, this message translates to:
  /// **'Say what to change or delete — describe the meal however you like (\"the noodles\", \"breakfast\", \"the 600 kcal one\"), in any language. To move a meal to another day or time, tap it on Today or in History and change its date or time.'**
  String get fixIntro;

  /// Fix a meal: the header over the newest meals of the last 7 days. A tap opens Edit meal.
  ///
  /// In en, this message translates to:
  /// **'Tap a meal to change or delete it'**
  String get fixPickHeader;

  /// Fix a meal: under the newest six meals of fixPickHeader, where the others are. History is the tab (tabHistory).
  ///
  /// In en, this message translates to:
  /// **'Older meals are in History.'**
  String get fixOlderNote;

  /// Fix a meal: the heading over the field, under the meals of fixPickHeader.
  ///
  /// In en, this message translates to:
  /// **'Or write what to change, and the AI does it'**
  String get fixSayHeader;

  /// No description provided for @fixNamingTip.
  ///
  /// In en, this message translates to:
  /// **'This works for meals from the last 7 days. Naming the food is safest.'**
  String get fixNamingTip;

  /// No description provided for @fixLabel.
  ///
  /// In en, this message translates to:
  /// **'What should change?'**
  String get fixLabel;

  /// No description provided for @fixHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. \"the noodles were roast duck rice\"\nor \"delete the coffee I just logged\"'**
  String get fixHint;

  /// No description provided for @working.
  ///
  /// In en, this message translates to:
  /// **'Working…'**
  String get working;

  /// No description provided for @fixApply.
  ///
  /// In en, this message translates to:
  /// **'Apply the fix'**
  String get fixApply;

  /// No description provided for @fixAppliedHeader.
  ///
  /// In en, this message translates to:
  /// **'Applied this session'**
  String get fixAppliedHeader;

  /// No description provided for @editorSaveConflict.
  ///
  /// In en, this message translates to:
  /// **'This meal was just updated — please review.'**
  String get editorSaveConflict;

  /// Edit meal's error card when Save fails (the database refused the write), or when a meal changed meanwhile could not be read again after editorSaveConflict. The form keeps what was typed and Save can be tapped again (the raw error goes to the debug log only, its type).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save this meal. Try again.'**
  String get editorSaveFailed;

  /// No description provided for @editorPhotoAlreadyLogged.
  ///
  /// In en, this message translates to:
  /// **'This photo was already logged — your numbers were not saved; open that meal from Today to edit it.'**
  String get editorPhotoAlreadyLogged;

  /// Edit meal's error card when deleting the meal fails; the editor stays open and Delete can be tapped again (the raw error goes to the debug log only, its type).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t delete this meal. Try again.'**
  String get editorDeleteFailed;

  /// No description provided for @editorDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this meal?'**
  String get editorDeleteTitle;

  /// No description provided for @editorDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'It will be removed from your history and totals. This cannot be undone.'**
  String get editorDeleteBody;

  /// No description provided for @editorTitleAdd.
  ///
  /// In en, this message translates to:
  /// **'Add meal'**
  String get editorTitleAdd;

  /// No description provided for @editorTitleEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit meal'**
  String get editorTitleEdit;

  /// No description provided for @editorDeleteTooltip.
  ///
  /// In en, this message translates to:
  /// **'Delete meal'**
  String get editorDeleteTooltip;

  /// No description provided for @editorDescriptionLabel.
  ///
  /// In en, this message translates to:
  /// **'What was it?'**
  String get editorDescriptionLabel;

  /// Edit meal: what a screen reader calls the small picture beside the description, a button that opens the photo full screen, and the photo there. Never drawn.
  ///
  /// In en, this message translates to:
  /// **'Photo of this meal'**
  String get mealPhotoLabel;

  /// The full-screen photo of a meal, one line at the bottom, only when the photo itself cannot be shown (deleted from the library, no access to photos, not downloaded from iCloud in time). What shows is the small copy the app keeps with the meal, so it looks blurred.
  ///
  /// In en, this message translates to:
  /// **'Only the small copy saved with this meal is available.'**
  String get mealPhotoSmallOnly;

  /// No description provided for @editorTotalsHeader.
  ///
  /// In en, this message translates to:
  /// **'Totals'**
  String get editorTotalsHeader;

  /// No description provided for @editorCaloriesLabel.
  ///
  /// In en, this message translates to:
  /// **'Calories'**
  String get editorCaloriesLabel;

  /// No description provided for @editorItemsHeader.
  ///
  /// In en, this message translates to:
  /// **'Items'**
  String get editorItemsHeader;

  /// No description provided for @editorTotalsDerivedHint.
  ///
  /// In en, this message translates to:
  /// **'Totals follow these items'**
  String get editorTotalsDerivedHint;

  /// Edit meal, above the foods, in place of editorTotalsDerivedHint, when the AI's total is far from the sum of its own foods. Both values are kcalAmount with ~ before it. editorFoodsApartUse follows.
  ///
  /// In en, this message translates to:
  /// **'These items add up to {sum}, not {total}.'**
  String editorFoodsApart(String sum, String total);

  /// Button after editorFoodsApart: puts the foods' sum in the total. Nothing is stored before Save.
  ///
  /// In en, this message translates to:
  /// **'Use {sum}'**
  String editorFoodsApartUse(String sum);

  /// No description provided for @editorAddItem.
  ///
  /// In en, this message translates to:
  /// **'Add item'**
  String get editorAddItem;

  /// Edit meal, after the items: how many photos taken within minutes of this meal's photo looked the same and were neither sent nor counted (the near-copy rule, Settings > Photos > settingsRowSkipNearCopies). The editorSimilarLogSeparately button follows.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{+1 similar photo, not counted} other{+{count} similar photos, not counted}}'**
  String editorSimilarPhotos(int count);

  /// Edit meal, the button beside editorSimilarPhotos: sends the oldest of those photos to the AI service as a photo the user picked (asking for the AI consent first when needed), so it is logged as a meal of its own. Also in the add flow's outcomeAlreadyTracked dialog, for a picked photo that the log counts as the meal of another file (a copy of it that was shared, or the photo before an edit).
  ///
  /// In en, this message translates to:
  /// **'Log as a separate meal'**
  String get editorSimilarLogSeparately;

  /// No description provided for @editorAdd.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get editorAdd;

  /// No description provided for @editorItemLabel.
  ///
  /// In en, this message translates to:
  /// **'Item'**
  String get editorItemLabel;

  /// Edit meal, an open item row: the label of the field above its protein, carbs and fat, which shows how much of the food the numbers are for, as its name says it (140, with the unit beside it), and scales them when another amount is typed.
  ///
  /// In en, this message translates to:
  /// **'Portion'**
  String get editorPortionLabel;

  /// Edit meal, an item's row while it shows only its name and kcal (closed): the tooltip and screen-reader label of the button at the row's end. It opens the row, which then shows the item's Protein, Carbs and Fat fields and Remove item. {item} is the item's name as the form shows it. The button's state is read out as collapsed.
  ///
  /// In en, this message translates to:
  /// **'Show protein, carbs and fat for {item}'**
  String editorItemShowMacros(String item);

  /// Edit meal, an item's row while it is open: the tooltip and screen-reader label of the same button as editorItemShowMacros. It closes the row to its name and kcal; the hidden numbers are kept and still saved. The button's state is read out as expanded.
  ///
  /// In en, this message translates to:
  /// **'Hide protein, carbs and fat for {item}'**
  String editorItemHideMacros(String item);

  /// editorItemShowMacros for a row with no name yet. {n} is the row's position on screen, from 1, as in editorItemFieldProtein.
  ///
  /// In en, this message translates to:
  /// **'Show protein, carbs and fat for item {n}'**
  String editorItemShowMacrosNth(int n);

  /// editorItemHideMacros for a row with no name yet. {n} is the row's position on screen, from 1.
  ///
  /// In en, this message translates to:
  /// **'Hide protein, carbs and fat for item {n}'**
  String editorItemHideMacrosNth(int n);

  /// No description provided for @editorErrNotNumber.
  ///
  /// In en, this message translates to:
  /// **'{label} must be a number.'**
  String editorErrNotNumber(String label);

  /// No description provided for @editorErrNegative.
  ///
  /// In en, this message translates to:
  /// **'{label} cannot be negative.'**
  String editorErrNegative(String label);

  /// No description provided for @editorErrTooLarge.
  ///
  /// In en, this message translates to:
  /// **'{label} looks too large (max {max}).'**
  String editorErrTooLarge(String label, String max);

  /// Edit meal, on Save: 0 typed as the amount of a food. {label} is editorItemFieldPortion. The button that removes an item is editorRemoveItemNamed.
  ///
  /// In en, this message translates to:
  /// **'{label} cannot be 0. If you didn\'t eat it, remove the item.'**
  String editorErrPortionZero(String label);

  /// No description provided for @editorErrDescTooLong.
  ///
  /// In en, this message translates to:
  /// **'Description is too long (max {max}).'**
  String editorErrDescTooLong(String max);

  /// No description provided for @editorErrDate.
  ///
  /// In en, this message translates to:
  /// **'Date must be a real YYYY-MM-DD date.'**
  String get editorErrDate;

  /// No description provided for @editorErrTime.
  ///
  /// In en, this message translates to:
  /// **'Time must look like 07:30 PM.'**
  String get editorErrTime;

  /// No description provided for @editorErrTooManyItems.
  ///
  /// In en, this message translates to:
  /// **'Too many items (max {max}).'**
  String editorErrTooManyItems(String max);

  /// No description provided for @editorErrsNeedFixing.
  ///
  /// In en, this message translates to:
  /// **'{count} things need fixing — see the top.'**
  String editorErrsNeedFixing(int count);

  /// No description provided for @editorFieldCalories.
  ///
  /// In en, this message translates to:
  /// **'Calories'**
  String get editorFieldCalories;

  /// No description provided for @editorItemFieldCalories.
  ///
  /// In en, this message translates to:
  /// **'Item {n} calories'**
  String editorItemFieldCalories(int n);

  /// No description provided for @editorItemFieldProtein.
  ///
  /// In en, this message translates to:
  /// **'Item {n} protein'**
  String editorItemFieldProtein(int n);

  /// No description provided for @editorItemFieldCarbs.
  ///
  /// In en, this message translates to:
  /// **'Item {n} carbs'**
  String editorItemFieldCarbs(int n);

  /// No description provided for @editorItemFieldFat.
  ///
  /// In en, this message translates to:
  /// **'Item {n} fat'**
  String editorItemFieldFat(int n);

  /// Edit meal: the Portion field of item {n} (its position on screen, from 1), as the errors Save shows name it (editorErrNotNumber and the others), and what a screen reader calls it while the item has no name.
  ///
  /// In en, this message translates to:
  /// **'Item {n} portion'**
  String editorItemFieldPortion(int n);

  /// No description provided for @editorItemKcalLabel.
  ///
  /// In en, this message translates to:
  /// **'kcal'**
  String get editorItemKcalLabel;

  /// No description provided for @covPermissionRequired.
  ///
  /// In en, this message translates to:
  /// **'Photo permission is required for the check.'**
  String get covPermissionRequired;

  /// Photo Coverage error line when the check itself fails (reading the photo library or the log); Run check runs it again (the raw error goes to the debug log only).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t check your photos. Try again.'**
  String get covCheckFailed;

  /// No description provided for @covNoAnalysis.
  ///
  /// In en, this message translates to:
  /// **'The AI can\'t be used right now. Finish its setup in Settings › AI Provider, or wait until the daily limit resets.'**
  String get covNoAnalysis;

  /// No description provided for @covBulkTitle.
  ///
  /// In en, this message translates to:
  /// **'{verb} {count, plural, =1{1 photo} other{{count} photos}}?'**
  String covBulkTitle(String verb, int count);

  /// No description provided for @covBulkBody.
  ///
  /// In en, this message translates to:
  /// **'Each photo is analyzed separately, one after another — expect roughly {minutes, plural, =1{1 minute} other{{minutes} minutes}} and {count, plural, =1{1 AI request} other{{count} AI requests}}. You can leave this screen; the work continues.'**
  String covBulkBody(int minutes, int count);

  /// No description provided for @covPhotoUnreadable.
  ///
  /// In en, this message translates to:
  /// **'That photo is no longer readable.'**
  String get covPhotoUnreadable;

  /// No description provided for @covTitle.
  ///
  /// In en, this message translates to:
  /// **'Photo Coverage'**
  String get covTitle;

  /// No description provided for @covIntro.
  ///
  /// In en, this message translates to:
  /// **'Checks every photo of the last {days, plural, =1{day} other{{days} days}} against your log. The check itself sends nothing to the AI.'**
  String covIntro(int days);

  /// No description provided for @covChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get covChecking;

  /// No description provided for @covRun.
  ///
  /// In en, this message translates to:
  /// **'Run check'**
  String get covRun;

  /// No description provided for @covNeverScanned.
  ///
  /// In en, this message translates to:
  /// **'Never scanned ({count})'**
  String covNeverScanned(int count);

  /// No description provided for @covLogAll.
  ///
  /// In en, this message translates to:
  /// **'Log all'**
  String get covLogAll;

  /// Photo Coverage, the button of the never scanned photos in place of Log all (covLogAll) while the user has picked some of them.
  ///
  /// In en, this message translates to:
  /// **'Log {count}'**
  String covLogPicked(int count);

  /// No description provided for @covMissingHelp.
  ///
  /// In en, this message translates to:
  /// **'Tap the photos that show a meal to log only those. Each photo is one AI request.'**
  String get covMissingHelp;

  /// No description provided for @covMoreLogAll.
  ///
  /// In en, this message translates to:
  /// **'…and {count} more — \"Log all\" still covers every one.'**
  String covMoreLogAll(int count);

  /// No description provided for @covJudgedNotFood.
  ///
  /// In en, this message translates to:
  /// **'Judged \"not food\" ({count})'**
  String covJudgedNotFood(int count);

  /// No description provided for @covAnalyzeAgain.
  ///
  /// In en, this message translates to:
  /// **'Analyze again'**
  String get covAnalyzeAgain;

  /// Photo Coverage, in place of Analyze again (covAnalyzeAgain) while the user has picked some of the photos judged not food.
  ///
  /// In en, this message translates to:
  /// **'Analyze {count} again'**
  String covAnalyzePicked(int count);

  /// The name of the pencil button on a photo row in Photo Coverage: opens the form to type the meal in, without the AI.
  ///
  /// In en, this message translates to:
  /// **'Enter it yourself'**
  String get covEnterYourself;

  /// No description provided for @covNotFoodHelp.
  ///
  /// In en, this message translates to:
  /// **'The AI saw no food in these photos. \"Analyze again\" asks it about all of them. If one was a meal, tap that photo to ask about it alone, or its pencil to enter it yourself.'**
  String get covNotFoodHelp;

  /// No description provided for @covFailedEarlier.
  ///
  /// In en, this message translates to:
  /// **'Failed earlier ({count})'**
  String covFailedEarlier(int count);

  /// No description provided for @covRetryAll.
  ///
  /// In en, this message translates to:
  /// **'Retry all'**
  String get covRetryAll;

  /// Photo Coverage, in place of Retry all (covRetryAll) while the user has picked some of the photos that failed.
  ///
  /// In en, this message translates to:
  /// **'Retry {count}'**
  String covRetryPicked(int count);

  /// No description provided for @covFailedHelp.
  ///
  /// In en, this message translates to:
  /// **'\"Retry all\" asks the AI again (the same error often comes back). Tap photos to retry only those, or a pencil to enter that one yourself.'**
  String get covFailedHelp;

  /// No description provided for @covMoreRetryAll.
  ///
  /// In en, this message translates to:
  /// **'…and {count} more — \"Retry all\" still covers every one.'**
  String covMoreRetryAll(int count);

  /// No description provided for @covAllAccounted.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No photos to check in this window.} =1{The 1 photo is accounted for.} other{All {count} photos are accounted for.}}'**
  String covAllAccounted(int count);

  /// No description provided for @covSummary.
  ///
  /// In en, this message translates to:
  /// **'{scanned, plural, =1{1 photo checked} other{{scanned} photos checked}} — {missing} never scanned.'**
  String covSummary(int scanned, int missing);

  /// No description provided for @covLimitedAccess.
  ///
  /// In en, this message translates to:
  /// **'Note: the app has limited photo access, so only the selected photos can be checked. Grant full access in system settings for a complete answer.'**
  String get covLimitedAccess;

  /// No description provided for @covTruncated.
  ///
  /// In en, this message translates to:
  /// **'There are more than 2,000 photos in these days, so the oldest were not checked. Choose fewer days for a complete check.'**
  String get covTruncated;

  /// No description provided for @covVerbLog.
  ///
  /// In en, this message translates to:
  /// **'Log'**
  String get covVerbLog;

  /// No description provided for @covVerbRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get covVerbRetry;

  /// The bulk action's name at the start of the line that says how it ended: covDone and covDoneFailures (a snackbar), covStopped, covStoppedBecause and covStoppedLast (on the page, or a snackbar once the user has left it). Chinese uses the verb itself (记录), not an in-progress form.
  ///
  /// In en, this message translates to:
  /// **'Logging'**
  String get covProgLogging;

  /// No description provided for @covProgReanalyzing.
  ///
  /// In en, this message translates to:
  /// **'Re-analyzing'**
  String get covProgReanalyzing;

  /// No description provided for @covProgRetrying.
  ///
  /// In en, this message translates to:
  /// **'Retrying'**
  String get covProgRetrying;

  /// No description provided for @covStopped.
  ///
  /// In en, this message translates to:
  /// **'{label} stopped after {attempted} of {total}: analysis is unavailable right now (quota pause or missing key). The remaining {remaining, plural, =1{1 photo was} other{{remaining} photos were}} not touched — run this again later.'**
  String covStopped(String label, int attempted, int total, int remaining);

  /// No description provided for @covStoppedBecause.
  ///
  /// In en, this message translates to:
  /// **'{label} stopped after {attempted} of {total}: {reason} The remaining {remaining, plural, =1{1 photo was} other{{remaining} photos were}} not touched — run this again later.'**
  String covStoppedBecause(
    String label,
    int attempted,
    int total,
    String reason,
    int remaining,
  );

  /// The line when a bulk run stopped on its LAST photo, so nothing remains to run again (covStoppedBecause says how many remain).
  ///
  /// In en, this message translates to:
  /// **'{label} stopped after {attempted} of {total}: {reason}'**
  String covStoppedLast(String label, int attempted, int total, String reason);

  /// The line in place of covStoppedBecause and covStoppedLast when the service could not be reached, was busy or over its limit, and Watch Camera Roll is off. Their {reason} then says the photo is 'kept and retried later', which only Watch Camera Roll's scans do. {reason} here is the short one (reasonNetwork, reasonServerBusy, reasonRateLimited, reasonQuotaPaused, reasonServerFailed). Also said when the run stopped on its last photo: that one was let go and can be run again. The own server's failed https handshake has covStoppedNoRetryHttps.
  ///
  /// In en, this message translates to:
  /// **'{label} stopped after {attempted} of {total} ({reason}). Watch Camera Roll is off, so nothing is retried automatically — run this again later.'**
  String covStoppedNoRetry(
    String label,
    int attempted,
    int total,
    String reason,
  );

  /// covStoppedNoRetry for the own server's failed https handshake, which fails the same way on every run until its cause is fixed. So the line gives the likely causes, those errServerCertificate and errServerNotHttps give a photo, and says to run it again once that is fixed, never later. {problem} is 'certificate' for a certificate that could not be verified, anything else for a server that does not answer in https.
  ///
  /// In en, this message translates to:
  /// **'{label} stopped after {attempted} of {total}: {problem, select, certificate{the server\'s https certificate could not be verified (it may have expired or not be from an authority the phone trusts, or the phone\'s date may be wrong)} other{no https answer came from the server (the address may lead to its http port, or a Wi-Fi sign-in page may be answering)}}. Watch Camera Roll is off, so nothing is retried automatically — run this again once that is fixed.'**
  String covStoppedNoRetryHttps(
    String label,
    int attempted,
    int total,
    String problem,
  );

  /// Coverage summary when nothing is missing but some photos failed: not the all-accounted-for success state.
  ///
  /// In en, this message translates to:
  /// **'{scanned, plural, =1{1 photo checked} other{{scanned} photos checked}} — {failed, plural, =1{1 failed} other{{failed} failed}}: retry, or enter it yourself below.'**
  String covSummaryFailed(int scanned, int failed);

  /// No description provided for @covMoreNotFood.
  ///
  /// In en, this message translates to:
  /// **'…and {count} more.'**
  String covMoreNotFood(int count);

  /// Photo Coverage: the last row of a long list of photos. A tap adds the next {count} photos to it.
  ///
  /// In en, this message translates to:
  /// **'Show {count} more'**
  String covShowMore(int count);

  /// Photo Coverage, the header over the photos that became meals.
  ///
  /// In en, this message translates to:
  /// **'Logged ({count})'**
  String covLogged(int count);

  /// No description provided for @covShowLogged.
  ///
  /// In en, this message translates to:
  /// **'Show logged photos'**
  String get covShowLogged;

  /// No description provided for @covDone.
  ///
  /// In en, this message translates to:
  /// **'{label} done ({count, plural, =1{1 photo} other{{count} photos}}).'**
  String covDone(String label, int count);

  /// In place of covDone when no photo of the run showed food.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{The AI saw no food in that photo, so nothing was logged.} other{The AI saw no food in those {count} photos, so nothing was logged.}}'**
  String covDoneNoFood(int count);

  /// After covDone when some of the run's photos showed no food.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo showed no food.} other{{count} photos showed no food.}}'**
  String covDoneSomeNoFood(int count);

  /// No description provided for @covDoneFailures.
  ///
  /// In en, this message translates to:
  /// **'{label} done — {failures} of {count} could not be processed (kept in the Failed earlier list for retry).'**
  String covDoneFailures(String label, int failures, int count);

  /// No description provided for @covDaysShort.
  ///
  /// In en, this message translates to:
  /// **'{days} d'**
  String covDaysShort(int days);

  /// No description provided for @covLoggedAsMeals.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 logged as a meal} other{{count} logged as meals}}'**
  String covLoggedAsMeals(int count);

  /// No description provided for @covNotFoodCount.
  ///
  /// In en, this message translates to:
  /// **'{count} not food'**
  String covNotFoodCount(int count);

  /// No description provided for @covLeftoverCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 leftover photo (deducted from its meal)} other{{count} leftover photos (deducted from their meal)}}'**
  String covLeftoverCount(int count);

  /// No description provided for @covFailedCount.
  ///
  /// In en, this message translates to:
  /// **'{count} failed'**
  String covFailedCount(int count);

  /// No description provided for @covDeletedCount.
  ///
  /// In en, this message translates to:
  /// **'{count} deleted by you'**
  String covDeletedCount(int count);

  /// No description provided for @covInFlightCount.
  ///
  /// In en, this message translates to:
  /// **'{count} in progress'**
  String covInFlightCount(int count);

  /// No description provided for @covUnreadableCount.
  ///
  /// In en, this message translates to:
  /// **'{count} unreadable'**
  String covUnreadableCount(int count);

  /// No description provided for @covTooLargeCount.
  ///
  /// In en, this message translates to:
  /// **'{count} too large to analyze'**
  String covTooLargeCount(int count);

  /// Photo Coverage summary count: Meta glasses photos in the window that automatic intake leaves out because the 'Meta glasses photos' switch (settingsRowWatchGlasses, Settings › Photos) is off, which on Android it is until the user turns it on (owner decision 8). Not 'never scanned', and Log all never sends them.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 Meta glasses photo (switched off in Settings › Photos)} other{{count} Meta glasses photos (switched off in Settings › Photos)}}'**
  String covGlassesOffCount(int count);

  /// No description provided for @macroNoBreakdown.
  ///
  /// In en, this message translates to:
  /// **'No macro breakdown recorded.'**
  String get macroNoBreakdown;

  /// No description provided for @setupLinkTitle.
  ///
  /// In en, this message translates to:
  /// **'Set up server from this link?'**
  String get setupLinkTitle;

  /// No description provided for @setupLinkBody.
  ///
  /// In en, this message translates to:
  /// **'Server: {server}\nAI: {backend}\nUpload key: ••••{keyTail}\n\nYour meal photos will be sent to this server for analysis. Confirm only if it is yours.'**
  String setupLinkBody(String server, String backend, String keyTail);

  /// Paragraph of the setup-link dialog, only while another AI service is in use: {provider} is its name (Gemini, OpenAI, …). Its key stays in Settings.
  ///
  /// In en, this message translates to:
  /// **'This replaces {provider}, which you use now. Its key stays saved.'**
  String setupLinkReplacesAi(String provider);

  /// Paragraph of the setup-link dialog, only when the app holds the upload key of another server: {host} is that server's name or IP address. The link's address and key are saved over it.
  ///
  /// In en, this message translates to:
  /// **'This replaces your server, {host}, and its upload key.'**
  String setupLinkReplacesServer(String host);

  /// First paragraph of the setup-link dialog, only when another setup link arrived while this one was being asked about. The other link is not kept.
  ///
  /// In en, this message translates to:
  /// **'Another setup link came in. This question is about the first one. To use the other, cancel and open it again.'**
  String get setupLinkAnother;

  /// No description provided for @setupLinkConfirm.
  ///
  /// In en, this message translates to:
  /// **'Use this server'**
  String get setupLinkConfirm;

  /// No description provided for @setupLinkDone.
  ///
  /// In en, this message translates to:
  /// **'Server configured — your server will analyze the photos.'**
  String get setupLinkDone;

  /// No description provided for @setupLinkInvalid.
  ///
  /// In en, this message translates to:
  /// **'That setup link is not valid.'**
  String get setupLinkInvalid;

  /// Second paragraph of the setup-link dialog: confirming counts as the AI consent for this plan (App Store 5.1.2(i)), recorded under the current consent text (core/ai_consent.dart aiConsentWordingVersion), so it must list what that text adds: the Edit meal note (version 3). {company} is aiConsentPlanCompany.
  ///
  /// In en, this message translates to:
  /// **'The server passes your photos, dietary profile, meal descriptions, recent meals and a note you send in Edit meal (with that meal) to {company}. Confirming allows that; you can stop it in Settings.'**
  String setupLinkSharing(String company);

  /// No description provided for @serverLoginRow.
  ///
  /// In en, this message translates to:
  /// **'Server Claude sign-in'**
  String get serverLoginRow;

  /// No description provided for @serverLoginOk.
  ///
  /// In en, this message translates to:
  /// **'Signed in ✓'**
  String get serverLoginOk;

  /// No description provided for @serverLoginMissing.
  ///
  /// In en, this message translates to:
  /// **'Not signed in'**
  String get serverLoginMissing;

  /// No description provided for @serverLoginUnknown.
  ///
  /// In en, this message translates to:
  /// **'Could not check'**
  String get serverLoginUnknown;

  /// No description provided for @serverLoginChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get serverLoginChecking;

  /// No description provided for @serverLoginFooter.
  ///
  /// In en, this message translates to:
  /// **'Signed in: nothing to connect. Not signed in: use Connect Claude below. Could not check: the server is unreachable or rejected the key.'**
  String get serverLoginFooter;

  /// No description provided for @errServerFailed.
  ///
  /// In en, this message translates to:
  /// **'Your server could not analyze this photo this time — it is kept and retried later.'**
  String get errServerFailed;

  /// A photo the user's own server could not analyze because Anthropic refused the server's Claude sign-in (expired or revoked). It waits for Connect Claude (connectClaude) on the Your own server page (subPageTitle).
  ///
  /// In en, this message translates to:
  /// **'Your server\'s Claude sign-in is no longer accepted. The photo is kept. Connect Claude again in Settings › AI Provider › Your own server.'**
  String get errServerSignIn;

  /// errServerSignIn for typed words, a leftover photo and the photo row of Test AI provider, where no photo is kept.
  ///
  /// In en, this message translates to:
  /// **'Your server\'s Claude sign-in is no longer accepted. Connect Claude again in Settings › AI Provider › Your own server.'**
  String get errServerSignInText;

  /// No description provided for @errServerPlanEndedPhoto.
  ///
  /// In en, this message translates to:
  /// **'Your server can\'t use its Claude plan. The photo is kept. The plan may have ended, or a payment is past due: check it on claude.ai.'**
  String get errServerPlanEndedPhoto;

  /// In the place of errServerSignInText (errServerPlanEndedPhoto: of errServerSignIn) when Anthropic turned the server away for its account's plan: connecting Claude again would change nothing.
  ///
  /// In en, this message translates to:
  /// **'Your server can\'t use its Claude plan. The plan may have ended, or a payment is past due. Check it on claude.ai, then try again.'**
  String get errServerPlanEnded;

  /// A photo the user's own server could not analyze because its Claude plan's usage window is closed. {time} is dayTimeLabel, such as 'today 15:00': when it opens again.
  ///
  /// In en, this message translates to:
  /// **'Your server\'s Claude plan has reached its limit until {time}. The photo is kept and retried after that.'**
  String errServerPlanLimit(String time);

  /// errServerPlanLimit for typed words, which are not sent again by themselves.
  ///
  /// In en, this message translates to:
  /// **'Your server\'s Claude plan has reached its limit until {time}. Try again then.'**
  String errServerPlanLimitText(String time);

  /// errServerPlanLimit when only the weekly limit of the chosen model is used up: another model on the same plan may answer now.
  ///
  /// In en, this message translates to:
  /// **'The Claude model your server uses has reached its limit until {time}. The photo is kept and retried after that. To go on now, choose another model in Settings › AI Provider › Your own server › Model.'**
  String errServerModelLimit(String time);

  /// errServerModelLimit where no photo is kept: typed words, a picked or a leftover photo, Test AI provider.
  ///
  /// In en, this message translates to:
  /// **'The Claude model your server uses has reached its limit until {time}. Try again then, or choose another model in Settings › AI Provider › Your own server › Model.'**
  String errServerModelLimitText(String time);

  /// No description provided for @errServerFailedFinal.
  ///
  /// In en, this message translates to:
  /// **'Your server could not analyze this photo: {reason}. You can retry it from Settings › Photo Coverage.'**
  String errServerFailedFinal(String reason);

  /// No description provided for @serverReasonNoResult.
  ///
  /// In en, this message translates to:
  /// **'the AI\'s answer was unusable'**
  String get serverReasonNoResult;

  /// No description provided for @errServerModelRefused.
  ///
  /// In en, this message translates to:
  /// **'Your server cannot use the selected model: {reason} — choose another model in Settings › AI Provider › Your own server › Model.'**
  String errServerModelRefused(String reason);

  /// No description provided for @nlServerModelRefused.
  ///
  /// In en, this message translates to:
  /// **'❌ Your server cannot use the selected model: {reason} — choose another model in Settings › AI Provider › Your own server › Model.'**
  String nlServerModelRefused(String reason);

  /// No description provided for @outcomeRetryLaterMsg.
  ///
  /// In en, this message translates to:
  /// **'This photo was not analyzed this time ({reason}) — tap Retry, or pick it again later.'**
  String outcomeRetryLaterMsg(String reason);

  /// No description provided for @outcomeShareRetryMsg.
  ///
  /// In en, this message translates to:
  /// **'The shared photo was not analyzed this time ({reason}) — share it again later.'**
  String outcomeShareRetryMsg(String reason);

  /// No description provided for @outcomePickRetryMsg.
  ///
  /// In en, this message translates to:
  /// **'This photo was not analyzed ({reason}) — pick it again later.'**
  String outcomePickRetryMsg(String reason);

  /// The first sentence of outcomePickWaitsMsg. reason is reasonNetwork or another reason*, with no full stop of its own.
  ///
  /// In en, this message translates to:
  /// **'Not analyzed yet ({reason}).'**
  String pickedNotYetMsg(String reason);

  /// Message about photos picked in Recent photos that could not be sent while the user was elsewhere in the app. line is pickedNotYetMsg or another whole sentence that says why. Today has the row todayPickedWaiting for them, with Retry.
  ///
  /// In en, this message translates to:
  /// **'{line} {count, plural, =1{The photo waits on Today.} other{The {count} photos wait on Today.}}'**
  String outcomePickWaitsMsg(String line, int count);

  /// Snackbar for several photos picked on Recent photos, when the user has left the screen and the checking ended early. {line} is the snackbar of the photo it ended at, a whole sentence (outcomePickRetryMsg or outcomeFailedKeptMsg); {count} is how many photos behind it were dropped without being sent.
  ///
  /// In en, this message translates to:
  /// **'{line} {count, plural, =1{The photo picked after it was not sent.} other{The {count} photos picked after it were not sent.}}'**
  String pickedPhotosNotSent(String line, int count);

  /// Snackbar for a photo shared into the app that was not sent because the saved server address cannot be used: it is not https:// (errServerNeedsHttps), not a valid web address (errBadServerAddress), the upload key was saved for another server address (errServerKeyOtherHost), or the upload key has a character no request can carry (errServerKeyUnsendable). {reason} is that full line, which ends by saying what to change in Settings. Sharing again fails the same way until that is changed, so unlike outcomeShareRetryMsg it never says 'later'; the shared copy is gone, so the photo has to be shared again.
  ///
  /// In en, this message translates to:
  /// **'The shared photo was not analyzed. {reason} Then share it again.'**
  String outcomeShareFixAddressMsg(String reason);

  /// No description provided for @reasonRateLimited.
  ///
  /// In en, this message translates to:
  /// **'the provider is rate-limiting'**
  String get reasonRateLimited;

  /// No description provided for @reasonQuotaPaused.
  ///
  /// In en, this message translates to:
  /// **'the daily quota was hit'**
  String get reasonQuotaPaused;

  /// No description provided for @reasonBilling.
  ///
  /// In en, this message translates to:
  /// **'the provider account needs credit or a higher spending limit'**
  String get reasonBilling;

  /// No description provided for @reasonNetwork.
  ///
  /// In en, this message translates to:
  /// **'network or service issue'**
  String get reasonNetwork;

  /// No description provided for @reasonServerBusy.
  ///
  /// In en, this message translates to:
  /// **'your server is busy with another analysis'**
  String get reasonServerBusy;

  /// No description provided for @reasonServerSignIn.
  ///
  /// In en, this message translates to:
  /// **'your server\'s Claude sign-in is no longer accepted'**
  String get reasonServerSignIn;

  /// No description provided for @reasonServerPlanEnded.
  ///
  /// In en, this message translates to:
  /// **'your server\'s Claude plan may have ended, or a payment is past due'**
  String get reasonServerPlanEnded;

  /// No description provided for @reasonServerPlanLimit.
  ///
  /// In en, this message translates to:
  /// **'your server\'s Claude plan has reached its limit'**
  String get reasonServerPlanLimit;

  /// No description provided for @reasonServerModelLimit.
  ///
  /// In en, this message translates to:
  /// **'the Claude model your server uses has reached its limit'**
  String get reasonServerModelLimit;

  /// No description provided for @reasonServerFailed.
  ///
  /// In en, this message translates to:
  /// **'your server could not analyze it'**
  String get reasonServerFailed;

  /// No description provided for @reasonLeftoverConflict.
  ///
  /// In en, this message translates to:
  /// **'the meal it belongs to changed meanwhile'**
  String get reasonLeftoverConflict;

  /// No description provided for @reasonNoApiKey.
  ///
  /// In en, this message translates to:
  /// **'no API key is set'**
  String get reasonNoApiKey;

  /// No description provided for @reasonNoServerKey.
  ///
  /// In en, this message translates to:
  /// **'no server address or upload key is set'**
  String get reasonNoServerKey;

  /// No description provided for @reasonNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'this AI service is not allowed to receive your photos'**
  String get reasonNotAllowed;

  /// No description provided for @errNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'Nothing was sent: this AI service is not allowed to receive your photos. Chopstats asks first the next time you add one.'**
  String get errNotAllowed;

  /// No description provided for @errRegionBlocked.
  ///
  /// In en, this message translates to:
  /// **'{provider} is not available from your current network region. Check that the provider serves your region, or choose another provider.'**
  String errRegionBlocked(String provider);

  /// No description provided for @errContentBlocked.
  ///
  /// In en, this message translates to:
  /// **'The provider declined to analyze this photo — you can log it manually.'**
  String get errContentBlocked;

  /// The failure line for a photo or a chat message that Gemini refused because of the Google Cloud project the key belongs to, and the key row of Test AI provider for the same: Google wants the project verified, does not offer it the free tier, denied it access, or the Gemini API is not enabled for it. Never says the key was rejected: re-copying or replacing it changes nothing.
  ///
  /// In en, this message translates to:
  /// **'The key is fine, but Google does not let this project use the API. Verify it or turn on billing in AI Studio, or enable the API in Google Cloud; a new key in the same project does not help.'**
  String get errProjectBlocked;

  /// No description provided for @reasonRegionBlocked.
  ///
  /// In en, this message translates to:
  /// **'{provider} is not available from this network region'**
  String reasonRegionBlocked(String provider);

  /// No description provided for @diagFixVpnRegion.
  ///
  /// In en, this message translates to:
  /// **'Use {provider} from a region it serves, or choose another provider.'**
  String diagFixVpnRegion(String provider);

  /// No description provided for @regionProviderFallback.
  ///
  /// In en, this message translates to:
  /// **'This AI service'**
  String get regionProviderFallback;

  /// No description provided for @errServerRejected.
  ///
  /// In en, this message translates to:
  /// **'Your server rejected this request ({code}). Update the app and the server to matching versions, then retry from Settings › Photo Coverage.'**
  String errServerRejected(String code);

  /// No description provided for @watcherPermissionDenied.
  ///
  /// In en, this message translates to:
  /// **'Chopstats needs access to your photos to log them automatically.'**
  String get watcherPermissionDenied;

  /// No description provided for @watcherOnQuotaPaused.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is on, but the AI\'s daily limit is used up. New photos wait until it resets.'**
  String get watcherOnQuotaPaused;

  /// No description provided for @watcherOnNoKey.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is on, but nothing is logged until AI Provider above is set up.'**
  String get watcherOnNoKey;

  /// No description provided for @autoScanPausedKey.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: the AI service rejected the API key. Photos are kept — changing the key in AI Provider, or a passing Test This Provider, resumes it now (next try: {time}).'**
  String autoScanPausedKey(String time);

  /// No description provided for @autoScanPausedServerKey.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: your server did not accept the upload key. Photos are kept — changing the key in AI Provider, or a passing Test This Provider, resumes it now (next try: {time}).'**
  String autoScanPausedServerKey(String time);

  /// The Settings footer line and the background run's notice while the automatic scan is paused because the AI provider does not have the selected model: a wrong name, one it switched off, or one it does not offer this account yet. Another model, key or provider in AI Provider lifts the pause, as does Test This Provider when it passes: its key check asks the model. autoScanPausedModel is the same for the user's own server, where that check never runs the model.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: the selected model cannot be used. Photos are kept — choosing another model in AI Provider, or a passing Test This Provider, resumes it now (next try: {time}).'**
  String autoScanPausedModelMissing(String time);

  /// The Settings footer line and the background run's notice while the automatic scan is paused because the saved API key holds a character no request can carry (errKeyUnsendable says it for one photo). The app sent nothing, so it never says the AI service rejected the key (autoScanPausedKey). Saving the key again lifts the pause. Test This Provider is not offered: it cannot pass with such a key.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: the saved key has a character that can\'t be sent, so nothing was sent with it. Photos are kept — copying the key again into AI Provider resumes it now (next try: {time}).'**
  String autoScanPausedKeyUnsendable(String time);

  /// No description provided for @autoScanPausedRegion.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: {provider} is not available from this network region. Photos are kept — once it is reachable again, Test This Provider or add one photo via Log › From recent photos to resume now (next try: {time}).'**
  String autoScanPausedRegion(String provider, String time);

  /// No description provided for @autoScanPausedBilling.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: the {provider} account is out of credit or at a spending limit. Photos are kept — once you add credit or raise the limit, a passing Test This Provider or one photo added via Log › From recent photos resumes it now (next try: {time}).'**
  String autoScanPausedBilling(String provider, String time);

  /// The Settings footer line and the background run's notice while the automatic scan is paused because the provider refuses the key's account or project (errProjectBlocked says it for one photo): a Google project to verify or bill, a Volcengine model that is not activated, a Qwen model that is not open to the key. Test This Provider names the reason.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: the key is fine, but {provider} does not let your account use the service yet. Photos are kept — once that is settled in the provider\'s console, a passing Test This Provider or one photo added via Log › From recent photos resumes it now (next try: {time}).'**
  String autoScanPausedAccount(String provider, String time);

  /// Body of the notification posted once when a background scan stops logging photos, under autoScanPausedTitle. Short enough for a lock screen (about four lines): the reason, what to do, and that the photos are kept. autoScanPausedKey is the long text in Settings, todayScanPausedKey Today's.
  ///
  /// In en, this message translates to:
  /// **'The AI service rejected your API key. Change it in Settings › AI Provider. Your photos are kept.'**
  String get autoScanNoticeKey;

  /// As autoScanNoticeKey, for the user's own server, which has an upload key and no API key (serverUploadKeyLabel).
  ///
  /// In en, this message translates to:
  /// **'Your server did not accept the upload key. Check it in Settings › AI Provider. Your photos are kept.'**
  String get autoScanNoticeServerKey;

  /// Body of the notification posted once when a background scan stops logging photos, under autoScanPausedTitle, and Today's line for the same. Short enough for a lock screen (about four lines): the reason, what to do, and that the photos are kept.
  ///
  /// In en, this message translates to:
  /// **'Your saved API key has a character that can\'t be sent. Paste the key again in Settings › AI Provider. Your photos are kept.'**
  String get autoScanNoticeKeyUnsendable;

  /// Body of the notification posted once when a background scan stops logging photos, under autoScanPausedTitle, and Today's line for the same. Short enough for a lock screen (about four lines): the reason, what to do, and that the photos are kept.
  ///
  /// In en, this message translates to:
  /// **'{provider} is not available from this network. Once it is, run Test This Provider in Settings › AI Provider. Your photos are kept.'**
  String autoScanNoticeRegion(String provider);

  /// Body of the notification posted once when a background scan stops logging photos, under autoScanPausedTitle, and Today's line for the same. Short enough for a lock screen (about four lines): the reason, what to do, and that the photos are kept.
  ///
  /// In en, this message translates to:
  /// **'Your {provider} account is out of credit or at its limit. Add credit or raise the limit on the provider\'s website. Your photos are kept.'**
  String autoScanNoticeBilling(String provider);

  /// Body of the notification posted once when a background scan stops logging photos, under autoScanPausedTitle, and Today's line for the same. Short enough for a lock screen (about four lines): the reason, what to do, and that the photos are kept.
  ///
  /// In en, this message translates to:
  /// **'{provider} does not let your account use the service yet. Sign in on the provider\'s website to see why. Your photos are kept.'**
  String autoScanNoticeAccount(String provider);

  /// Body of the notification posted once when a background scan stops logging photos, under autoScanPausedTitle, and Today's line for the same. Short enough for a lock screen (about four lines): the reason, what to do, and that the photos are kept.
  ///
  /// In en, this message translates to:
  /// **'The selected model can\'t be used. Choose another in Settings › AI Provider. Your photos are kept.'**
  String get autoScanNoticeModel;

  /// Body of the notification posted once when a background scan stops logging photos, under autoScanPausedTitle, and Today's line for the same. Short enough for a lock screen (about four lines): the reason, what to do, and that the photos are kept.
  ///
  /// In en, this message translates to:
  /// **'Your server can\'t run its AI. Your photos are kept and are logged once it can again.'**
  String get autoScanNoticeServer;

  /// Body of the notification posted once when a background scan stops logging photos, under autoScanPausedTitle, and Today's line for the same. Short enough for a lock screen (about four lines): the reason, what to do, and that the photos are kept.
  ///
  /// In en, this message translates to:
  /// **'Your dietary profile is too long for your server. Shorten it in Settings › Dietary Profile. Your photos are kept.'**
  String get autoScanNoticeProfile;

  /// No description provided for @autoScanPausedTitle.
  ///
  /// In en, this message translates to:
  /// **'Automatic logging is paused'**
  String get autoScanPausedTitle;

  /// No description provided for @watcherLimitedAccess.
  ///
  /// In en, this message translates to:
  /// **'Only selected photos are shared, so new food photos won\'t be seen automatically. Allow access to all photos for automatic logging.'**
  String get watcherLimitedAccess;

  /// First line of the Settings Photos footer while Watch Camera Roll is on but Photos access is not full (selected photos only, or withdrawn). On Android it stands alone: the 'Allow access to all photos' link under it fixes it in place (watcherAllowAllPhotos). iOS shows watcherLimitedFooterIos, which starts with this sentence.
  ///
  /// In en, this message translates to:
  /// **'Chopstats can\'t see all your photos, so new photos are not logged automatically.'**
  String get watcherLimitedFooter;

  /// No description provided for @fixAction.
  ///
  /// In en, this message translates to:
  /// **'Fix'**
  String get fixAction;

  /// No description provided for @importDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Import exported data'**
  String get importDialogTitle;

  /// Body of the Import Data dialog, above its Choose File… button (the way for a full export with pictures, tens of MB), Import from clipboard and a field for a small paste.
  ///
  /// In en, this message translates to:
  /// **'Choose an exported file, or paste its contents. New meals are added, and meals already on this phone stay. If you corrected a meal in the file but not on this phone, your corrected numbers are used.'**
  String get importDialogBody;

  /// No description provided for @importAction.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get importAction;

  /// No description provided for @importNothingNew.
  ///
  /// In en, this message translates to:
  /// **'Nothing new to import — everything in that file is already here.'**
  String get importNothingNew;

  /// Snackbar after an import that added something. {parts} is the list of what came in, made of importPartMeals and the other importPart texts, joined with importPartsComma and importPartsAnd.
  ///
  /// In en, this message translates to:
  /// **'Imported {parts}.'**
  String importDoneParts(String parts);

  /// One part of importDoneParts.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 meal} other{{count} meals}}'**
  String importPartMeals(int count);

  /// One part of importDoneParts: pictures of meals.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 picture} other{{count} pictures}}'**
  String importPartPictures(int count);

  /// One part of importDoneParts.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 weigh-in} other{{count} weigh-ins}}'**
  String importPartWeights(int count);

  /// One part of importDoneParts: waist, chest and hips, one set a day.
  ///
  /// In en, this message translates to:
  /// **'body measurements for {count, plural, =1{1 day} other{{count} days}}'**
  String importPartMeasurements(int count);

  /// One part of importDoneParts.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 workout} other{{count} workouts}}'**
  String importPartWorkouts(int count);

  /// One part of importDoneParts: burned calories, steps or a run logged for a day.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 activity} other{{count} activities}}'**
  String importPartActivities(int count);

  /// Joins two parts of importDoneParts that more follow.
  ///
  /// In en, this message translates to:
  /// **'{first}, {next}'**
  String importPartsComma(String first, String next);

  /// Joins the last part of importDoneParts to those before it.
  ///
  /// In en, this message translates to:
  /// **'{first} and {last}'**
  String importPartsAnd(String first, String last);

  /// After importDoneParts: meals of the file that this phone had already.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 meal was} other{{count} meals were}} already on this phone.'**
  String importMealsKept(int count);

  /// After an import or an iCloud restore: this phone had logged the same meals again with the AI's estimate, which nobody had changed; they now have the numbers the user corrected on the other phone.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 meal on this phone now has} other{{count} meals on this phone now have}} your corrected numbers.'**
  String importMealsCorrected(int count);

  /// After an import: meals the user had corrected both on this phone and in the file, to different numbers.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 meal has different numbers in the file. This phone\'s numbers were kept.} other{{count} meals have different numbers in the file. This phone\'s numbers were kept.}}'**
  String importMealsDiffer(int count);

  /// After an import: rows of the file that this version of the app cannot store.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 record in the file could not be read and was} other{{count} records in the file could not be read and were}} not imported. If the file is from a newer version of the app, update the app on this phone and import it again.'**
  String importRefused(int count);

  /// Under Import Data… in Settings while a file is being imported.
  ///
  /// In en, this message translates to:
  /// **'Importing… Keep Chopstats open.'**
  String get importRunning;

  /// Settings › Your Data › Import when the import stops on an error that is not one of the parser's refusals (importErr*): the clipboard could not be read (shown in the import dialog), or a chosen file could not be read or the database refused the rows (a snackbar, after the line for what the files before it imported). Importing again adds nothing twice (the raw error goes to the debug log only, its type).
  ///
  /// In en, this message translates to:
  /// **'Import failed. Try again.'**
  String get importFailed;

  /// Settings › Your Data › Export snackbar when the export file could not be read from the database, written (a full disk) or handed to the share sheet (the raw error goes to the debug log only, its type).
  ///
  /// In en, this message translates to:
  /// **'Export failed. Try again.'**
  String get exportFailed;

  /// No description provided for @exportShareSubject.
  ///
  /// In en, this message translates to:
  /// **'Chopstats data export'**
  String get exportShareSubject;

  /// No description provided for @importErrNotJson.
  ///
  /// In en, this message translates to:
  /// **'Chopstats can\'t read this. Choose the file that Export Data saved; if you pasted it, paste all of it.'**
  String get importErrNotJson;

  /// No description provided for @importErrNotExport.
  ///
  /// In en, this message translates to:
  /// **'That file is not a Chopstats export.'**
  String get importErrNotExport;

  /// Import refused a file that says it is a Chopstats export but has no usable version or no records. Export Data is the row settingsRowExport.
  ///
  /// In en, this message translates to:
  /// **'This export is damaged. Make a new one with Export Data, then import that.'**
  String get importErrDamaged;

  /// No description provided for @importFromClipboard.
  ///
  /// In en, this message translates to:
  /// **'Import from clipboard'**
  String get importFromClipboard;

  /// No description provided for @importFieldHint.
  ///
  /// In en, this message translates to:
  /// **'Or paste a small export here'**
  String get importFieldHint;

  /// No description provided for @importClipboardRead.
  ///
  /// In en, this message translates to:
  /// **'Read {size} from the clipboard'**
  String importClipboardRead(String size);

  /// Import Data dialog, under Import from clipboard, when the clipboard gave no text. It can be empty, or the phone did not allow the paste (iOS asks, and the user tapped Don't Allow Paste): the app reads nothing either way, so the line names neither as the cause and says what to do in both. Android does not ask.
  ///
  /// In en, this message translates to:
  /// **'No text came from the clipboard. Copy the export and try again. If your phone asks, allow the paste.'**
  String get importClipboardEmpty;

  /// No description provided for @nlSomethingWrong.
  ///
  /// In en, this message translates to:
  /// **'❌ Something went wrong handling that message. Please try again.'**
  String get nlSomethingWrong;

  /// No description provided for @nlMissingServer.
  ///
  /// In en, this message translates to:
  /// **'❌ No server is configured — set your server address and upload key in Settings first.'**
  String get nlMissingServer;

  /// No description provided for @nlMissingKey.
  ///
  /// In en, this message translates to:
  /// **'❌ No {provider} API key yet — add one in Settings to use text logging.'**
  String nlMissingKey(String provider);

  /// No description provided for @nlTypeFirst.
  ///
  /// In en, this message translates to:
  /// **'Type what you ate first.'**
  String get nlTypeFirst;

  /// No description provided for @nlErrorContactingAi.
  ///
  /// In en, this message translates to:
  /// **'❌ Error contacting AI. Please try again.'**
  String get nlErrorContactingAi;

  /// No description provided for @nlNoFoodDetected.
  ///
  /// In en, this message translates to:
  /// **'🚫 I couldn\'t detect food in that description.'**
  String get nlNoFoodDetected;

  /// The reply in Fix or delete a meal when the AI's answer points at no meal of the last 7 days. The app shows no meal numbers, so neither does this.
  ///
  /// In en, this message translates to:
  /// **'❌ I couldn\'t tell which meal you mean. Name the food, for example \"the noodles\".'**
  String get nlInvalidMealIndex;

  /// The first line of the reply in Fix or delete a meal once a meal was corrected. The lines under it name its day, its time and its food.
  ///
  /// In en, this message translates to:
  /// **'✏️ Meal corrected!'**
  String get nlCorrectedMeal;

  /// oldKcal/newKcal are already kcalAmount-formatted; diff is the signed delta.
  ///
  /// In en, this message translates to:
  /// **'🔥 {oldKcal} → {newKcal} ({diff})'**
  String nlKcalChange(String oldKcal, String newKcal, String diff);

  /// No description provided for @nlDeleteAsk.
  ///
  /// In en, this message translates to:
  /// **'🗑️ Delete {count, plural, =1{1 meal} other{{count} meals}}?'**
  String nlDeleteAsk(int count);

  /// No description provided for @nlDeleteCancelled.
  ///
  /// In en, this message translates to:
  /// **'👍 Cancelled — nothing was deleted.'**
  String get nlDeleteCancelled;

  /// No description provided for @nlDeletedMeals.
  ///
  /// In en, this message translates to:
  /// **'🗑️ Deleted {count, plural, =1{1 meal} other{{count} meals}}:'**
  String nlDeletedMeals(int count);

  /// No description provided for @nlAddedManualMeal.
  ///
  /// In en, this message translates to:
  /// **'✅ Added new manual meal:'**
  String get nlAddedManualMeal;

  /// One staged-delete line. time is already in the locale clock; kcal is already kcalAmount-formatted.
  ///
  /// In en, this message translates to:
  /// **'{desc} ({date} {time}, ~{kcal})'**
  String nlMealLabel(String desc, String date, String time, String kcal);

  /// Stands in for meal_description in chat replies (delete labels, the correction line, the added-meal card) when the stored analysis has no name.
  ///
  /// In en, this message translates to:
  /// **'Unnamed meal'**
  String get nlUnnamedMeal;

  /// One food item on the added-meal card. kcal is already kcalAmount-formatted.
  ///
  /// In en, this message translates to:
  /// **'  • {name}: ~{kcal}'**
  String nlResultItem(String name, String kcal);

  /// Total line of the added-meal card (Fix a meal → new meal). kcal is already kcalAmount-formatted.
  ///
  /// In en, this message translates to:
  /// **'📊 This meal: ~{kcal}'**
  String nlThisMeal(String kcal);

  /// One macro, e.g. 'P: 25g' (Chinese '蛋白 25g', with no colon): the chat's added-meal card, the macro chips of the meal cards on Today and Day detail, and the numbers of a My usual foods row. label is macroProteinShort / macroCarbsShort / macroFatShort; grams is the number as shown.
  ///
  /// In en, this message translates to:
  /// **'{label}: {grams}g'**
  String nlMacroAmount(String label, String grams);

  /// Added-meal card warning when the items do not add up to the total. Both values are already kcalAmount-formatted. No 'reply' wording: there is no chat to reply in.
  ///
  /// In en, this message translates to:
  /// **'⚠️ Item calories sum to ~{itemSum} but the meal total is ~{total} — if this looks wrong, open the meal on Today to fix it.'**
  String nlItemSumMismatch(String itemSum, String total);

  /// Describe / Fix a meal refusal during the daily-quota pause (an Edit meal note gets it too); no model call is made. until is when the pause lifts, as dayTimeLabel writes it for the add flow's and Settings' pause: 'Today 9:30 PM', 'Tomorrow 7:00 AM' ('Tomorrow 07:00' on a 24-hour phone; Chinese is always 24-hour, '明天 07:00'); remaining is nlPauseRemaining.
  ///
  /// In en, this message translates to:
  /// **'⏸️ Gemini is paused right now.\n\nGemini daily free-tier quota is paused until {until} (about {remaining} remaining).\n\nText corrections and manual meal parsing need Gemini too, so I did not send this request.\n\nTo go on now, choose another model or provider in Settings › AI Provider.'**
  String nlQuotaPaused(String until, String remaining);

  /// Time left in the quota pause. unit is 'seconds', 'minutes' or 'hours'; in the hours form minutes is zero-padded ('3h05m').
  ///
  /// In en, this message translates to:
  /// **'{unit, select, seconds{{seconds}s} minutes{{minutes}m} other{{hours}h{minutes}m}}'**
  String nlPauseRemaining(
    String unit,
    String hours,
    String minutes,
    String seconds,
  );

  /// No description provided for @nlNoActions.
  ///
  /// In en, this message translates to:
  /// **'❌ I couldn\'t work out what to do with that. Try one request at a time, e.g. “change the noodles to roast duck rice”.'**
  String get nlNoActions;

  /// No description provided for @nlRequestFailed.
  ///
  /// In en, this message translates to:
  /// **'❌ That request failed. Please try again.'**
  String get nlRequestFailed;

  /// Every action in a compound request failed; must never claim partial success.
  ///
  /// In en, this message translates to:
  /// **'❌ All {count} requested actions failed. Please try again.'**
  String nlAllActionsFailed(int count);

  /// No description provided for @nlSomeActionsFailed.
  ///
  /// In en, this message translates to:
  /// **'⚠️ {failed} of {total, plural, =1{1 requested action} other{{total} requested actions}} failed — the rest were applied.'**
  String nlSomeActionsFailed(int failed, int total);

  /// No description provided for @nlCannotCorrectNoMeals.
  ///
  /// In en, this message translates to:
  /// **'❌ There is no meal from the last 7 days to change.'**
  String get nlCannotCorrectNoMeals;

  /// Silent-delete guard: an empty or non-food analysis would hide the meal without the delete confirmation.
  ///
  /// In en, this message translates to:
  /// **'❌ The AI\'s answer could not be used, so I left the meal unchanged. Try saying it another way, e.g. “the noodles were roast duck rice, ~780 kcal”.'**
  String get nlCorrectionUnusable;

  /// No description provided for @nlCannotDeleteNoMeals.
  ///
  /// In en, this message translates to:
  /// **'❌ There is no meal from the last 7 days to delete.'**
  String get nlCannotDeleteNoMeals;

  /// No description provided for @nlDeleteWhich.
  ///
  /// In en, this message translates to:
  /// **'❌ Didn\'t catch which meals to delete. Try being more specific.'**
  String get nlDeleteWhich;

  /// No description provided for @nlDeleteNoMatch.
  ///
  /// In en, this message translates to:
  /// **'❌ Couldn\'t match those meals to the recent list.'**
  String get nlDeleteNoMatch;

  /// No description provided for @nlWeightUnreadable.
  ///
  /// In en, this message translates to:
  /// **'⚖️ I couldn\'t read a valid body weight (30–300 kg). Try “I weigh 72.5 kg”.'**
  String get nlWeightUnreadable;

  /// kg is already %g-formatted (72.5, 80); date is ISO yyyy-MM-dd.
  ///
  /// In en, this message translates to:
  /// **'⚖️ Logged {kg} kg for {date}.'**
  String nlWeightLogged(String kg, String date);

  /// nlWeightLogged for a user whose units are imperial; only in English.
  ///
  /// In en, this message translates to:
  /// **'⚖️ Logged {lb} lb for {date}.'**
  String nlWeightLoggedLb(String lb, String date);

  /// No description provided for @nlActivityUnreadable.
  ///
  /// In en, this message translates to:
  /// **'🏃 I couldn\'t find any activity numbers to log. Try “burned 450 kcal running 5 km”.'**
  String get nlActivityUnreadable;

  /// bits is the ' · '-joined list of kcalAmount / nlStepsAmount / nlKmAmount parts that were non-zero.
  ///
  /// In en, this message translates to:
  /// **'🏃 Logged activity: {bits} ({date}).'**
  String nlActivityLogged(String bits, String date);

  /// steps is already thousands-grouped (8,000).
  ///
  /// In en, this message translates to:
  /// **'{steps} steps'**
  String nlStepsAmount(String steps);

  /// No description provided for @nlKmAmount.
  ///
  /// In en, this message translates to:
  /// **'{km} km'**
  String nlKmAmount(String km);

  /// nlKmAmount for a user whose units are imperial; only in English.
  ///
  /// In en, this message translates to:
  /// **'{miles} mi'**
  String nlMilesAmount(String miles);

  /// No description provided for @nlChatFallback.
  ///
  /// In en, this message translates to:
  /// **'I\'m not sure what you mean. Try describing a meal or correction!'**
  String get nlChatFallback;

  /// Snackbar after the restaurant assist replaced a meal's numbers with the chain's published ones. brand is the chain's name as an English possessive (McDonald's, Chipotle's); before and after are the meal's total kcal.
  ///
  /// In en, this message translates to:
  /// **'Used {brand} published numbers: {before} → {after} kcal'**
  String assistAppliedSnack(String brand, String before, String after);

  /// The action on assistAppliedSnack: puts the AI estimate back.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get assistUndo;

  /// Settings group header for the restaurant assist (design R7a).
  ///
  /// In en, this message translates to:
  /// **'Restaurant Nutrition'**
  String get settingsSectionRestaurant;

  /// The mode row's title; its value is Off / When unsure / Always. Short in English so the title reads in full beside 'When unsure' on a 375 pt phone ('Nutrition lookup' was cut); the group header already says 'Restaurant nutrition'.
  ///
  /// In en, this message translates to:
  /// **'Lookups'**
  String get settingsRowRestaurantMode;

  /// Title of the sheet that picks the restaurant lookup mode.
  ///
  /// In en, this message translates to:
  /// **'Restaurant nutrition lookup'**
  String get restaurantModeSheetTitle;

  /// Restaurant lookup mode: never.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get restaurantModeOff;

  /// Restaurant lookup mode: when the AI says its estimate of a restaurant or takeout meal is unsure (low confidence), or fairly sure (medium) and a chain's brand is printed on an item or a receipt.
  ///
  /// In en, this message translates to:
  /// **'When unsure'**
  String get restaurantModeAuto;

  /// Restaurant lookup mode: every restaurant or takeout meal (still never a home meal's location).
  ///
  /// In en, this message translates to:
  /// **'Always'**
  String get restaurantModeAlways;

  /// Footer line under the Restaurant nutrition group.
  ///
  /// In en, this message translates to:
  /// **'When your AI is unsure about a restaurant meal, or fairly sure about one that shows a chain\'s brand on a cup, bag or receipt, Chopstats checks whether the chain publishes nutrition for it. Only meals eaten in the US are looked up.'**
  String get restaurantModeHelper;

  /// In place of restaurantModeHelper while the mode is Always.
  ///
  /// In en, this message translates to:
  /// **'Chopstats checks every restaurant or takeout photo, and any other photo with a chain\'s brand on a cup or bag, for nutrition the chain publishes. Only meals eaten in the US are looked up.'**
  String get restaurantModeHelperAlways;

  /// Switch: automatic lookups may use where a restaurant meal photo was taken (iOS only).
  ///
  /// In en, this message translates to:
  /// **'Use photo location'**
  String get settingsRowRestaurantLocation;

  /// Footer line while 'Use photo location' is off.
  ///
  /// In en, this message translates to:
  /// **'Brand only: uses brand names printed on cups, bags or receipts.'**
  String get restaurantLocationOffHint;

  /// Footer line on Android, where the photo location is never read.
  ///
  /// In en, this message translates to:
  /// **'On Android, lookups use printed brands only.'**
  String get restaurantLocationAndroidHint;

  /// Footer line when the own server's address is http:// — chain names found from the photo location are never sent over plain http.
  ///
  /// In en, this message translates to:
  /// **'Nearby-restaurant lookups need https on your server. Brand-only lookups still work.'**
  String get restaurantLocationHttpHint;

  /// Footer line while the assist is on and the phone's UTC offset is not one the US keeps (UTC-10 to UTC-4): no lookup is made at all (the chain table is US-only).
  ///
  /// In en, this message translates to:
  /// **'Your phone\'s time zone is outside the US, so nothing is looked up now: published nutrition is for US restaurants only.'**
  String get restaurantTimeZoneHint;

  /// Footer line while the assist is on, the phone's region is not the US (or not set) and no photo location can be used (Android, Brand only, an http:// own server): only a photo taken in the US could be looked up, and none can be read.
  ///
  /// In en, this message translates to:
  /// **'Your phone\'s region is not the US and the photo\'s location is not used here, so nothing is looked up. Published nutrition is for US restaurants only.'**
  String get restaurantRegionHint;

  /// Footer line naming who receives lookups on Claude Plan.
  ///
  /// In en, this message translates to:
  /// **'Lookups go to your own server, which uses Claude web search (Anthropic).'**
  String get restaurantRecipientClaudePlan;

  /// Footer line naming who receives lookups with an Anthropic key.
  ///
  /// In en, this message translates to:
  /// **'Lookups go to Anthropic (Claude web search) with your key.'**
  String get restaurantRecipientAnthropic;

  /// Footer line naming who receives lookups with an OpenRouter key. A lookup is answered by the model picked in Settings (openrouter_lookup_client.dart), so OpenRouter passes it on to that model's maker, as aiConsentRelayRecipient says for photos.
  ///
  /// In en, this message translates to:
  /// **'Lookups go to OpenRouter, which passes them on to the maker of the model you picked, and to its search partner Exa.'**
  String get restaurantRecipientOpenrouter;

  /// Footer line when the selected AI service has no lookup. provider is its display name.
  ///
  /// In en, this message translates to:
  /// **'Not available with {provider} yet. It works with an Anthropic or OpenRouter key, or with Claude on your own server.'**
  String restaurantUnsupported(String provider);

  /// Footer line on Claude Plan with no usable server address.
  ///
  /// In en, this message translates to:
  /// **'Add your server address to use this.'**
  String get restaurantNeedsServerAddress;

  /// Footer line on Claude Plan: lookups there never change a meal by themselves (the server's search text is not verbatim page text).
  ///
  /// In en, this message translates to:
  /// **'With your own server, published numbers are only suggested: you decide whether to use them.'**
  String get restaurantSuggestOnly;

  /// Footer line when the own server predates restaurant lookups.
  ///
  /// In en, this message translates to:
  /// **'Your server needs an update for this feature.'**
  String get restaurantServerOutdated;

  /// Footer line when the own server's lookup switch is off.
  ///
  /// In en, this message translates to:
  /// **'Restaurant lookup is turned off on your server.'**
  String get restaurantServerDisabled;

  /// Row shown while lookups wait for consent to a new recipient (another AI service or server).
  ///
  /// In en, this message translates to:
  /// **'Lookups paused'**
  String get settingsRowRestaurantPaused;

  /// Value of the paused row; tapping opens the consent sheet.
  ///
  /// In en, this message translates to:
  /// **'Review'**
  String get restaurantPausedReview;

  /// Footer line while paused for a new recipient.
  ///
  /// In en, this message translates to:
  /// **'Lookups are paused until you agree to send them to the new AI service or server.'**
  String get restaurantPausedHint;

  /// Row: forgets the restaurants and spots the user taught (kept only on this phone).
  ///
  /// In en, this message translates to:
  /// **'Clear learned places'**
  String get settingsRowClearLearnedPlaces;

  /// Confirm dialog title.
  ///
  /// In en, this message translates to:
  /// **'Clear learned places?'**
  String get clearPlacesTitle;

  /// Body of the iPhone confirm dialog for Clear learned places. It also clears the saved lookup answers and the lookups still waiting.
  ///
  /// In en, this message translates to:
  /// **'Chopstats forgets the restaurants you confirmed or marked as wrong, the spots you marked as not a restaurant, the saved lookup answers and the lookups still waiting. They are kept only on this phone.'**
  String get clearPlacesBody;

  /// Confirm dialog action.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clearPlacesConfirm;

  /// Snackbar after clearing.
  ///
  /// In en, this message translates to:
  /// **'Learned places cleared.'**
  String get clearPlacesDone;

  /// Dialog when the mode is set to Off.
  ///
  /// In en, this message translates to:
  /// **'Turn off restaurant lookup?'**
  String get restaurantOffTitle;

  /// Body of the Off dialog.
  ///
  /// In en, this message translates to:
  /// **'Pending lookups are cancelled.'**
  String get restaurantOffBody;

  /// Checkbox in the Off dialog on iOS: one clear deletes the learned places, the saved lookup answers and the lookups still waiting.
  ///
  /// In en, this message translates to:
  /// **'Also clear learned places and saved lookup answers'**
  String get restaurantOffClearPlaces;

  /// The Off dialog's action.
  ///
  /// In en, this message translates to:
  /// **'Turn off'**
  String get restaurantOffConfirm;

  /// Consent sheet title.
  ///
  /// In en, this message translates to:
  /// **'Look up restaurant nutrition?'**
  String get restaurantConsentTitle;

  /// Consent sheet bullet: what the feature does.
  ///
  /// In en, this message translates to:
  /// **'When a meal looks like it came from a restaurant, Chopstats can check whether the chain publishes nutrition for it.'**
  String get restaurantConsentWhat;

  /// Consent sheet bullet (iPhone): the photo's location is checked on the phone for being in the US (the chain table is US-only) and goes only to Apple Maps.
  ///
  /// In en, this message translates to:
  /// **'On this phone, Chopstats reads where the photo was taken, checks whether it was in the US (lookups cover US restaurants only) and asks Apple Maps which restaurants are nearby. Apple receives that location, as when you use Maps.'**
  String get restaurantConsentMaps;

  /// Consent sheet bullet (iPhone): exactly what leaves the phone, and to whom. recipient is one of restaurantRecipientName*.
  ///
  /// In en, this message translates to:
  /// **'If a nearby restaurant, or a brand printed on a cup, bag or receipt, is a chain Chopstats knows (for example, Chipotle), or if you choose a chain yourself, the chain\'s name, the food names and amounts, the country code US (only meals eaten in the US are looked up) and the reply language are sent to {recipient}, which searches the web for the chain\'s published nutrition. While your phone\'s time zone is outside the US, nothing is looked up. A chain found nearby shows you were near it. The photo, its location, the city, the street and the distance are never sent.'**
  String restaurantConsentSent(String recipient);

  /// Consent sheet bullet (Android): what leaves the phone, and to whom.
  ///
  /// In en, this message translates to:
  /// **'On Android, Chopstats does not read where the photo was taken: your phone\'s time zone and region tell whether a meal was eaten in the US. If a brand printed on a cup, bag or receipt is a chain Chopstats knows (for example, Chipotle), or if you choose a chain yourself, the chain\'s name, the food names and amounts, the country code US (only meals eaten in the US are looked up) and the reply language are sent to {recipient}, which searches the web for the chain\'s published nutrition. The photo is never sent for this.'**
  String restaurantConsentSentAndroid(String recipient);

  /// Consent sheet bullet (iPhone): what the Brand only button means.
  ///
  /// In en, this message translates to:
  /// **'Brand only skips the location and uses only brand names printed on cups, bags or receipts in the photo.'**
  String get restaurantConsentBrandOnly;

  /// Consent sheet bullet (iPhone, Claude Plan): the https rule for the own server.
  ///
  /// In en, this message translates to:
  /// **'Chain names found from the photo\'s location go to your server only over https.'**
  String get restaurantConsentHttps;

  /// Consent sheet bullet (Anthropic, OpenRouter): when numbers change by themselves.
  ///
  /// In en, this message translates to:
  /// **'Chopstats replaces your AI\'s numbers only when the chain\'s own website publishes them and the match is clear. Otherwise you get a suggestion. You can undo any change.'**
  String get restaurantConsentApply;

  /// Consent sheet bullet (Claude Plan): lookups there are suggestions only.
  ///
  /// In en, this message translates to:
  /// **'With your own server, Chopstats only suggests the chain\'s published numbers. Your AI\'s numbers change only when you accept a suggestion, and you can undo it.'**
  String get restaurantConsentSuggestOnly;

  /// Consent sheet last bullet.
  ///
  /// In en, this message translates to:
  /// **'You can turn this off at any time in Settings.'**
  String get restaurantConsentOff;

  /// The recipient inside restaurantConsentSent on Claude Plan.
  ///
  /// In en, this message translates to:
  /// **'your own server (it uses Claude web search, by Anthropic)'**
  String get restaurantRecipientNameClaudePlan;

  /// The recipient inside restaurantConsentSent with an Anthropic key.
  ///
  /// In en, this message translates to:
  /// **'Anthropic (Claude web search)'**
  String get restaurantRecipientNameAnthropic;

  /// The recipient inside restaurantConsentSent with an OpenRouter key: OpenRouter, the maker of the model picked in Settings (which answers the lookup) and Exa (the web search). Exa stays last: the sentence goes on ', which searches the web'.
  ///
  /// In en, this message translates to:
  /// **'OpenRouter (which passes them on to the maker of the model you picked) and its search partner Exa'**
  String get restaurantRecipientNameOpenrouter;

  /// Consent button: lookups may use the photo's location (not shown on Android, disabled for an http server).
  ///
  /// In en, this message translates to:
  /// **'Use location'**
  String get restaurantConsentUseLocation;

  /// The consent sheet's main button on Android, where a photo's location is never read, so there is no choice between Use location and Brand only.
  ///
  /// In en, this message translates to:
  /// **'Turn on'**
  String get restaurantConsentTurnOn;

  /// Consent button: printed brands only, no location.
  ///
  /// In en, this message translates to:
  /// **'Brand only'**
  String get restaurantConsentBrandOnlyButton;

  /// Consent button: nothing is turned on.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get restaurantConsentNotNow;

  /// Meal card chip while a chain's published numbers stand on the meal (design R7b). brand is the chain's name from the app's table; count is how many items use them.
  ///
  /// In en, this message translates to:
  /// **'{brand} numbers used for {count, plural, =1{1 item} other{{count} items}}'**
  String assistChipApplied(String brand, int count);

  /// Meal card chip for a one-tap suggestion: the chain's published calories for the covered items (a number or a range like 540–620).
  ///
  /// In en, this message translates to:
  /// **'{brand} publishes {kcal} kcal — tap to review'**
  String assistChipSuggested(String brand, String kcal);

  /// Accessibility label of the dot on a meal card that an automatic restaurant lookup changed and the user has not opened since.
  ///
  /// In en, this message translates to:
  /// **'Updated from restaurant numbers'**
  String get assistUnseenLabel;

  /// Editor source card status line: the chain's published numbers replaced the AI's estimate.
  ///
  /// In en, this message translates to:
  /// **'Published numbers in use'**
  String get assistCardApplied;

  /// Editor source card status line: published numbers are only suggested.
  ///
  /// In en, this message translates to:
  /// **'Suggestion: your AI\'s numbers are unchanged'**
  String get assistCardSuggested;

  /// The web host the published numbers came from (a link that opens the browser), e.g. Source: mcdonalds.com.
  ///
  /// In en, this message translates to:
  /// **'Source: {host}'**
  String assistSourceHost(String host);

  /// Screen-reader label of the source link on the editor's restaurant source card (announced as a link). Starts with the visible text so voice control can name it.
  ///
  /// In en, this message translates to:
  /// **'Source: {host}, opens in your browser'**
  String assistSourceLinkLabel(String host);

  /// Under the source link when the page is not on the chain's own website.
  ///
  /// In en, this message translates to:
  /// **'Not the chain\'s own website'**
  String get assistSourceNotOfficial;

  /// Who looked the numbers up and when: provider is Claude Plan, Claude or OpenRouter; date is a short localized date such as 'Oct 28'.
  ///
  /// In en, this message translates to:
  /// **'via {provider} · {date}'**
  String assistVia(String provider, String date);

  /// The calorie number appeared in text taken from the source page.
  ///
  /// In en, this message translates to:
  /// **'Number found on the source page'**
  String get assistGrounded;

  /// The calorie number was not found in text taken from the source page.
  ///
  /// In en, this message translates to:
  /// **'Not confirmed on the source page'**
  String get assistNotGrounded;

  /// Editor button: put the AI's own numbers back.
  ///
  /// In en, this message translates to:
  /// **'Use AI estimate'**
  String get assistUseEstimate;

  /// Editor button: the chain is wrong; then asks which chain it was.
  ///
  /// In en, this message translates to:
  /// **'Wrong restaurant'**
  String get assistWrongRestaurant;

  /// Editor button: this meal did not come from a restaurant.
  ///
  /// In en, this message translates to:
  /// **'Not from a restaurant'**
  String get assistNotRestaurant;

  /// Editor button: the chain is right (remembered for the place the photo was taken).
  ///
  /// In en, this message translates to:
  /// **'Correct'**
  String get assistCorrect;

  /// Editor button on the card of a lookup that found nothing: opens the chain search, then looks the chosen chain up.
  ///
  /// In en, this message translates to:
  /// **'Choose the restaurant'**
  String get assistPickRestaurant;

  /// Button under a food on the source card, title of the dialog it opens and that dialog's confirm button on numbers in use: another size the chain publishes. A noun such as portion is wrong here; it is Small, Medium, Large.
  ///
  /// In en, this message translates to:
  /// **'Change size'**
  String get assistChangeSize;

  /// Under a food's published numbers on the source card: what the AI estimated for it. amount reads '~540 kcal'.
  ///
  /// In en, this message translates to:
  /// **'AI estimate: {amount}'**
  String assistItemEstimate(String amount);

  /// Editor button on a suggestion: replace the AI's numbers with the chain's published ones.
  ///
  /// In en, this message translates to:
  /// **'Use published numbers'**
  String get assistUsePublished;

  /// Editor button: look up the chain's published nutrition for this meal now.
  ///
  /// In en, this message translates to:
  /// **'Look up restaurant nutrition'**
  String get assistLookUp;

  /// Replaces 'Use AI estimate' when the meal no longer shows the numbers the lookup applied.
  ///
  /// In en, this message translates to:
  /// **'This meal was changed after the restaurant numbers were used.'**
  String get assistStale;

  /// Replaces 'Use published numbers' when the meal changed after the suggestion was made.
  ///
  /// In en, this message translates to:
  /// **'This meal was changed after this suggestion.'**
  String get assistSuggestionStale;

  /// A lookup found nothing usable. Names no restaurant.
  ///
  /// In en, this message translates to:
  /// **'No published nutrition found — AI estimate kept'**
  String get assistContextOnly;

  /// Shown in place of assistContextOnly when a lookup did find published numbers, all under 0.4 or over 2.5 times the AI's estimate (reason ratio_implausible), so none is offered. Names no restaurant.
  ///
  /// In en, this message translates to:
  /// **'Published numbers found, but too far from the AI\'s estimate to use — AI estimate kept'**
  String get assistContextFar;

  /// Title of the chain search after 'Wrong restaurant'. Lists only chains from the app's own table.
  ///
  /// In en, this message translates to:
  /// **'Which restaurant?'**
  String get assistPickerTitle;

  /// Hint in the chain search field.
  ///
  /// In en, this message translates to:
  /// **'Search chains'**
  String get assistPickerSearch;

  /// Under the title of the chain search when it opens by itself, after a lookup that had no chain to ask about.
  ///
  /// In en, this message translates to:
  /// **'No chain was found for this meal. If it came from one, choose it.'**
  String get assistPickerNoneFound;

  /// The chain search found nothing.
  ///
  /// In en, this message translates to:
  /// **'No chain matches. This list has {count} US chains. For another restaurant, keep the AI estimate or type the numbers.'**
  String assistPickerNone(int count);

  /// Shown in the editor while a manual lookup runs (up to 4 minutes on your own server).
  ///
  /// In en, this message translates to:
  /// **'Looking up restaurant nutrition…'**
  String get assistLookingUp;

  /// The manual lookup is still running on the server after 4 minutes.
  ///
  /// In en, this message translates to:
  /// **'Still looking. Open this meal again in a minute.'**
  String get assistLookupStillRunning;

  /// A manual lookup had no chain to ask about (no printed brand, no chain nearby).
  ///
  /// In en, this message translates to:
  /// **'No restaurant chain Chopstats knows was found for this meal.'**
  String get assistLookupNoChain;

  /// A manual lookup was not made: the phone's time zone is outside the US, the photo was taken outside the US (or too close to a border to tell), or the phone's region is not the US. The chain table holds US chains and their US-published nutrition only.
  ///
  /// In en, this message translates to:
  /// **'This meal looks like it was eaten outside the US (going by the photo\'s location, your phone\'s time zone or its region). Chopstats looks up published nutrition for US restaurants only, so nothing was looked up.'**
  String get assistLookupOutsideUs;

  /// A manual lookup was not made: no photo location could be used and the phone has no region setting, so it is unknown whether the meal was eaten in the US.
  ///
  /// In en, this message translates to:
  /// **'Chopstats can\'t tell whether this meal was eaten in the US, so nothing was looked up. Published nutrition is for US restaurants only.'**
  String get assistLookupRegionUnknown;

  /// The daily cap of restaurant lookups is reached.
  ///
  /// In en, this message translates to:
  /// **'Today\'s restaurant lookups are used up. Try again tomorrow.'**
  String get assistLookupDailyCap;

  /// A manual lookup failed (network, busy, timeout).
  ///
  /// In en, this message translates to:
  /// **'The lookup didn\'t finish. Try again later.'**
  String get assistLookupFailed;

  /// A manual restaurant lookup on the user's own server: the upload key is missing or was refused.
  ///
  /// In en, this message translates to:
  /// **'Your server did not accept the upload key. Check it in Settings.'**
  String get assistLookupUploadKey;

  /// A manual restaurant lookup was refused because an administrator turned web search off for the account.
  ///
  /// In en, this message translates to:
  /// **'Web search is turned off for your Anthropic account, so nothing can be looked up. Turn it on in the Claude Console, then try again.'**
  String get assistLookupSearchOff;

  /// A manual restaurant lookup did not reach the service, or a Wi-Fi sign-in page answered.
  ///
  /// In en, this message translates to:
  /// **'No connection for the lookup. Check your network, then try again.'**
  String get assistLookupNoConnection;

  /// Snackbar after 'Not from a restaurant'.
  ///
  /// In en, this message translates to:
  /// **'Got it: not from a restaurant.'**
  String get assistNotRestaurantDone;

  /// Snackbar with Undo after 'Use AI estimate', or 'Wrong restaurant' with no other chain chosen: the meal's calories before and after.
  ///
  /// In en, this message translates to:
  /// **'AI estimate used: {before} → {after} kcal'**
  String assistEstimateBack(String before, String after);

  /// In place of assistEstimateBack when the calories are the same.
  ///
  /// In en, this message translates to:
  /// **'AI estimate used.'**
  String get assistEstimateBackSame;

  /// Snackbar with Undo after 'Wrong restaurant' on a suggestion, with no other chain chosen.
  ///
  /// In en, this message translates to:
  /// **'Suggestion removed. Your numbers are unchanged.'**
  String get assistSuggestionRemoved;

  /// Snackbar after 'Correct': the chain is remembered for the spot the photo was taken (kept on this phone only).
  ///
  /// In en, this message translates to:
  /// **'Thanks. Chopstats will remember {brand} here.'**
  String assistCorrectDone(String brand);

  /// Edit meal, on the Quick check card beside its title while the form has unsaved changes (assistEditFirst is the line under it): saves them and stays on the page, so the answers can be tapped. Save closes the page.
  ///
  /// In en, this message translates to:
  /// **'Save now'**
  String get mealCheckSaveFirst;

  /// Shown on the source card while the editor has unsaved changes.
  ///
  /// In en, this message translates to:
  /// **'Save your changes first to use these buttons.'**
  String get assistEditFirst;

  /// Source card line under a suggestion that was not applied because the photo showed a shared plate or a partly eaten portion (reason portion_not_whole).
  ///
  /// In en, this message translates to:
  /// **'The photo looked shared or partly eaten — the published number is one whole serving.'**
  String get assistWhyPortion;

  /// Source card line under a suggestion not applied because the size is unclear (reason size_ambiguous); the sizes are listed per item.
  ///
  /// In en, this message translates to:
  /// **'The photo doesn\'t show which size. Check the published sizes before using these numbers.'**
  String get assistWhySize;

  /// Source card line under a suggestion not applied because the menu entry is a combo or lists alternatives (reason combo).
  ///
  /// In en, this message translates to:
  /// **'This looks like a combo or a choice of items — the published number may not match what you had.'**
  String get assistWhyCombo;

  /// Source card line under a suggestion not applied because the chain's menu has no exact match (reason closest_item).
  ///
  /// In en, this message translates to:
  /// **'The closest menu item, not an exact match.'**
  String get assistWhyClosest;

  /// Source card line under a suggestion not applied because the published unit differs from the photographed amount (reason unit_mismatch).
  ///
  /// In en, this message translates to:
  /// **'The published serving may not match the amount in the photo.'**
  String get assistWhyUnits;

  /// Line in the confirmation of 'Use published numbers' above the chain's published sizes of one food, each to choose with its kcal, the app's guess chosen first. In place of assistWhySize, which the source card shows.
  ///
  /// In en, this message translates to:
  /// **'The photo doesn\'t show which size. Choose the one you had.'**
  String get assistWhySizeChoose;

  /// Source card and confirmation line about one food of a restaurant suggestion whose published number is under 0.6 or over 1.7 times the AI's estimate (reason ratio_out_of_band).
  ///
  /// In en, this message translates to:
  /// **'Far from the AI\'s estimate for this food. Check that it is the same dish and amount.'**
  String get assistWhyFar;

  /// Source card and confirmation line under a restaurant suggestion whose source is the chain's own page or file for a country other than the US (reason source_foreign).
  ///
  /// In en, this message translates to:
  /// **'This is the chain\'s page for another country. Portions and recipes may differ.'**
  String get assistWhyForeign;

  /// Source card and confirmation line under a restaurant suggestion whose source is more than two years old (reason source_old). {year} is the oldest year the page shows, such as 2016.
  ///
  /// In en, this message translates to:
  /// **'This page is from {year}. The numbers may have changed.'**
  String assistWhyOld(String year);

  /// Source card and confirmation line under a restaurant suggestion whose published dish includes something the meal also lists as its own food, such as a bowl's guacamole (reason components_overlap). Only the names are compared (chips and guacamole match the bowl's guacamole), so it says 'may'.
  ///
  /// In en, this message translates to:
  /// **'Part of a dish here is also listed as its own food, so it may count twice.'**
  String get assistWhyOverlap;

  /// Source card line under a suggestion not applied because the user undid or rejected the same published numbers for the same items before (reason declined_before).
  ///
  /// In en, this message translates to:
  /// **'You turned these numbers down before, so they were not used by themselves.'**
  String get assistWhyDeclined;

  /// Source card line under a suggested item listing every size the chain publishes, e.g. 'Small 230 kcal · Medium 320 kcal'.
  ///
  /// In en, this message translates to:
  /// **'Published sizes: {sizes}'**
  String assistSizes(String sizes);

  /// Meal card chip for a suggestion on a shared or partly eaten meal: the chain's number is for one whole serving, not what was eaten.
  ///
  /// In en, this message translates to:
  /// **'{brand}: {kcal} kcal for a whole serving'**
  String assistChipSuggestedWhole(String brand, String kcal);

  /// Confirm dialog before 'Use published numbers' on a suggestion whose numbers may not fit what was eaten (shared plate, combo, unclear size or unit).
  ///
  /// In en, this message translates to:
  /// **'Use the published numbers?'**
  String get assistAcceptTitle;

  /// Second line of the accept confirm dialog: the meal's total after using the published numbers.
  ///
  /// In en, this message translates to:
  /// **'This meal\'s total will be {kcal} kcal.'**
  String assistAcceptTotal(String kcal);

  /// Snackbar when the user picked a chain after 'Wrong restaurant' but their own server is on http: only printed brands may be sent there, so nothing was sent.
  ///
  /// In en, this message translates to:
  /// **'Looking up a restaurant you pick needs https on your server.'**
  String get assistLookupPickNeedsHttps;

  /// Diagnostics section (design R7b): today's restaurant lookups and the last decisions.
  ///
  /// In en, this message translates to:
  /// **'Restaurant lookups'**
  String get diagRestaurantTitle;

  /// count lookups sent today of the daily cap; code is the last decision's reason code (or —).
  ///
  /// In en, this message translates to:
  /// **'Today {count}/{cap} · last {code}'**
  String diagRestaurantToday(int count, int cap, String code);

  /// Explains the decision list.
  ///
  /// In en, this message translates to:
  /// **'The last 20 decisions: reason code, kcal before → after, provider. No restaurant names or places are kept.'**
  String get diagRestaurantIntro;

  /// The decision list is empty.
  ///
  /// In en, this message translates to:
  /// **'No restaurant decisions yet.'**
  String get diagRestaurantNone;

  /// Diagnostics: how sure the AI said it was about photo meals in the last 14 days.
  ///
  /// In en, this message translates to:
  /// **'AI confidence (14 days)'**
  String get diagConfidenceTitle;

  /// Explains the confidence counts.
  ///
  /// In en, this message translates to:
  /// **'How sure your AI said it was about each photo meal. \"When unsure\" looks up low-confidence restaurant meals, and medium-confidence ones that show a chain\'s brand.'**
  String get diagConfidenceIntro;

  /// Counts of photo meals by the AI's estimate_confidence; Not given = an older server or model that did not say.
  ///
  /// In en, this message translates to:
  /// **'Low {low} · Medium {medium} · High {high} · Not given {unknown}'**
  String diagConfidenceLine(int low, int medium, int high, int unknown);

  /// Source card's via line when the numbers came from an answer saved on this phone: provider is Claude Plan, Claude or OpenRouter; date is the day the answer was fetched, a short localized date such as 'Oct 28'.
  ///
  /// In en, this message translates to:
  /// **'via {provider} · saved answer from {date}'**
  String assistViaSaved(String provider, String date);

  /// Source card, under 'No published nutrition found', when that answer was a saved one: date is the day it was fetched, a short localized date such as 'Oct 28'.
  ///
  /// In en, this message translates to:
  /// **'Saved answer from {date}.'**
  String assistContextSaved(String date);

  /// Source card button: ask the provider for a new answer instead of the saved one. On suggested-stale and context-only cards it replaces 'Look up restaurant nutrition'.
  ///
  /// In en, this message translates to:
  /// **'Search again'**
  String get assistSearchAgain;

  /// Meal editor snackbar after Look up used an answer saved on this phone instead of searching: date is the day it was fetched, a short localized date such as 'Oct 28'. Do not say 'Used': on Claude Plan it is only a suggestion.
  ///
  /// In en, this message translates to:
  /// **'Found a saved answer from {date}. Tap Search again for a new search.'**
  String assistFoundSaved(String date);

  /// Meal editor snackbar: Search again over numbers already in use found nothing usable, so the meal keeps its numbers.
  ///
  /// In en, this message translates to:
  /// **'The new search found nothing better. These numbers stay.'**
  String get assistSearchAgainNoChange;

  /// Meal editor snackbar: Search again over numbers already in use found the same numbers.
  ///
  /// In en, this message translates to:
  /// **'The new search found the same numbers.'**
  String get assistSearchAgainSame;

  /// Meal editor snackbar: Search again over numbers already in use found different ones, which are not applied. kcal is the found total for the looked-up items, already formatted.
  ///
  /// In en, this message translates to:
  /// **'The new search found {kcal} kcal for these items. To use it, tap Use AI estimate, then look up again.'**
  String assistSearchAgainDiffers(String kcal);

  /// Settings › Restaurant nutrition footer, right after the line naming who receives lookups, only while lookups are on.
  ///
  /// In en, this message translates to:
  /// **'Chain nutrition that was found is kept on this phone for up to a year and used again, so the same food is not searched again.'**
  String get restaurantSavedAnswersHint;

  /// Settings › Restaurant nutrition row on Android (which has no learned places): clears the saved lookup answers.
  ///
  /// In en, this message translates to:
  /// **'Clear saved lookup answers'**
  String get settingsRowClearSavedAnswers;

  /// Title of the Android confirm dialog for Clear saved lookup answers.
  ///
  /// In en, this message translates to:
  /// **'Clear saved lookup answers?'**
  String get clearAnswersTitle;

  /// Body of the Android confirm dialog for Clear saved lookup answers.
  ///
  /// In en, this message translates to:
  /// **'Chopstats forgets the restaurant nutrition it looked up and the lookups still waiting. Your meals keep their numbers. These answers are kept only on this phone.'**
  String get clearAnswersBody;

  /// Snackbar after clearing the saved lookup answers on Android.
  ///
  /// In en, this message translates to:
  /// **'Saved lookup answers cleared.'**
  String get clearAnswersDone;

  /// Checkbox in the Off dialog on Android (iOS shows 'Also clear learned places and saved lookup answers' there).
  ///
  /// In en, this message translates to:
  /// **'Also clear saved lookup answers'**
  String get restaurantOffClearAnswers;

  /// Today chip for one food, and each food on the meal editor's Your usual numbers card: the AI's kcal and the kcal you set for this food before. name is the food's name; ai and mine are kcal, already formatted.
  ///
  /// In en, this message translates to:
  /// **'{name}: AI {ai} → your usual {mine} kcal'**
  String usualItemLine(String name, String ai, String mine);

  /// Today chip when two or more foods in the meal have your usual numbers: count is 2 or more.
  ///
  /// In en, this message translates to:
  /// **'Your usual numbers for {count} items'**
  String usualChipMany(int count);

  /// Today chip button for one food: use your usual numbers for it.
  ///
  /// In en, this message translates to:
  /// **'Use'**
  String get usualChipUse;

  /// Today chip button for two or more foods: opens the meal editor.
  ///
  /// In en, this message translates to:
  /// **'Review'**
  String get usualChipReview;

  /// Screen-reader label of the Today chip's Use button: name is the food's name.
  ///
  /// In en, this message translates to:
  /// **'Use your usual numbers for {name}'**
  String usualChipUseLabel(String name);

  /// Title of the meal editor card that offers your usual numbers.
  ///
  /// In en, this message translates to:
  /// **'Your usual numbers'**
  String get usualCardTitle;

  /// Meal editor card, under each food: the meal the usual numbers came from. name is that food's name; date is a short localized date such as 'Oct 28'.
  ///
  /// In en, this message translates to:
  /// **'From your {name} on {date}.'**
  String usualCardFrom(String name, String date);

  /// Meal editor card button: use your usual numbers for every food it lists.
  ///
  /// In en, this message translates to:
  /// **'Use my numbers'**
  String get usualUseMine;

  /// Meal editor card button: keep the AI's numbers. The card goes away and the meal is not changed.
  ///
  /// In en, this message translates to:
  /// **'Keep AI estimate'**
  String get usualKeepAi;

  /// Snackbar after Use, with Undo: before and after are the meal's total kcal, already formatted.
  ///
  /// In en, this message translates to:
  /// **'Used your usual numbers: {before} → {after} kcal'**
  String usualUsedSnack(String before, String after);

  /// Snackbar when Undo (of Use, or of a log from My usual foods) finds the meal changed since, so nothing was undone.
  ///
  /// In en, this message translates to:
  /// **'This meal changed since, so nothing was undone.'**
  String get usualUndoStale;

  /// Log sheet row (right after From recent photos) and the title of the My usual foods screen.
  ///
  /// In en, this message translates to:
  /// **'My usual foods'**
  String get addUsual;

  /// My usual foods and the Log sheet: header over the meals you usually log around this time of day.
  ///
  /// In en, this message translates to:
  /// **'Around this time'**
  String get usualNowHeader;

  /// My usual foods: header over the meals of yesterday and today that are in neither other list, say a dinner eaten once.
  ///
  /// In en, this message translates to:
  /// **'Since yesterday'**
  String get usualRecentHeader;

  /// My usual foods: header over the rest of the list.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get usualMoreHeader;

  /// My usual foods row, third line, when the meal was already logged today: time is that clock time.
  ///
  /// In en, this message translates to:
  /// **'Logged today at {time}'**
  String usualLoggedToday(String time);

  /// My usual foods: the line over the foods.
  ///
  /// In en, this message translates to:
  /// **'Tap a food to log it now with these numbers. No photo, no AI.'**
  String get usualScreenHint;

  /// My usual foods: the line over the foods in place of usualScreenHint, when the screen was opened from the + of a day in History that is not today: a tap logs on that day. {day} is the day as its page is titled ('Sunday, Dec 20').
  ///
  /// In en, this message translates to:
  /// **'Tap a food to log it on {day} with these numbers, at the time you last had it. No photo, no AI.'**
  String usualScreenHintDay(String day);

  /// Snackbar after a one-tap log on My usual foods, with Undo: name is the meal's title; kcal is already formatted.
  ///
  /// In en, this message translates to:
  /// **'Logged {name} · {kcal} kcal'**
  String usualLoggedSnack(String name, String kcal);

  /// When a one-tap log of a usual food could not be saved: a snackbar on My usual foods, a note under the rows in the Log sheet.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t log it. Try again.'**
  String get usualLogFailed;

  /// My usual foods error state, shown above Retry.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load your usual foods.'**
  String get usualListFailed;

  /// The only item in a My usual foods row's more menu.
  ///
  /// In en, this message translates to:
  /// **'Hide from this list'**
  String get usualHide;

  /// Snackbar after hiding a meal from My usual foods, with Undo.
  ///
  /// In en, this message translates to:
  /// **'Hidden from My usual foods.'**
  String get usualHiddenSnack;

  /// My usual foods footer row that opens the hidden meals: count is how many are hidden.
  ///
  /// In en, this message translates to:
  /// **'Hidden foods ({count})'**
  String usualHiddenRow(int count);

  /// Button on each meal in the hidden foods sheet: list it again.
  ///
  /// In en, this message translates to:
  /// **'Show again'**
  String get usualUnhide;

  /// My usual foods when nothing is listed yet and nothing is hidden: the title over usualEmpty or usualEmptyDay.
  ///
  /// In en, this message translates to:
  /// **'No usual foods yet'**
  String get usualEmptyTitle;

  /// My usual foods when nothing is listed yet and nothing is hidden: what the list will hold, the meals under usualRecentHeader and the foods logged on 2 days.
  ///
  /// In en, this message translates to:
  /// **'Meals since yesterday, and foods you log on at least 2 of the last 90 days, show up here. Keep logging as usual.'**
  String get usualEmpty;

  /// usualEmpty on the page for another day (the + of a day in History): that list has no meals under usualRecentHeader, so it does not name them.
  ///
  /// In en, this message translates to:
  /// **'Foods you log on at least 2 of the last 90 days show up here. Keep logging as usual.'**
  String get usualEmptyDay;

  /// My usual foods when every meal it would list is hidden. The Hidden foods row shows under it.
  ///
  /// In en, this message translates to:
  /// **'All your usual foods are hidden.'**
  String get usualAllHidden;

  /// Title of the dialog before a one-tap log, when a similar meal was logged in the last 3 hours, or on the other day the food would be logged on.
  ///
  /// In en, this message translates to:
  /// **'Log it again?'**
  String get usualAgainTitle;

  /// Body of that dialog: name is the earlier meal's title; time is its clock time. For another day than today, that day stands on a line above it.
  ///
  /// In en, this message translates to:
  /// **'You logged {name} at {time}.'**
  String usualAgainBody(String name, String time);

  /// That dialog's action: log the meal anyway.
  ///
  /// In en, this message translates to:
  /// **'Log again'**
  String get usualAgainConfirm;

  /// Today chip for one food, and each food on the meal editor's Your usual numbers card, when your numbers for it differ in protein, carbs or fat but hardly in kcal. name is the food's name; ai and mine are its three macros, already formatted (P 10g · C 54g · F 6g).
  ///
  /// In en, this message translates to:
  /// **'{name}: AI {ai} → your usual {mine}'**
  String usualItemLineMacros(String name, String ai, String mine);

  /// usualItemLine or usualItemLineMacros when your usual numbers are for an amount of the food you typed: Oatmeal: AI 300 → your usual 350 kcal (250 g). line is that text; amount is written as in the food's name (200 g, 2 slices, 200 克).
  ///
  /// In en, this message translates to:
  /// **'{line} ({amount})'**
  String usualItemLineAmount(String line, String amount);

  /// Snackbar after Use, with Undo, when the meal's total kcal is the same before and after (your numbers changed only its protein, carbs or fat).
  ///
  /// In en, this message translates to:
  /// **'Used your usual numbers.'**
  String get usualUsedSnackSame;

  /// What a screen reader says for the check on a My usual foods row logged since the screen opened.
  ///
  /// In en, this message translates to:
  /// **'Logged'**
  String get usualLoggedLabel;

  /// Settings › Your Data (iPhone): the switch for the automatic backup to the user's own iCloud Drive.
  ///
  /// In en, this message translates to:
  /// **'iCloud Backup'**
  String get backupRowICloud;

  /// Settings › Your Data (iPhone): writes the backup now.
  ///
  /// In en, this message translates to:
  /// **'Back Up Now'**
  String get backupRowBackUpNow;

  /// Settings › Your Data (iPhone): shown when the Chopstats folder in iCloud holds a backup of another install; opens the restore sheet.
  ///
  /// In en, this message translates to:
  /// **'Restore From iCloud…'**
  String get backupRowRestore;

  /// Settings › Your Data (iPhone): shown when the backup file in iCloud belongs to another iPhone, was changed outside the app, or cannot be read; opens the takeover sheet.
  ///
  /// In en, this message translates to:
  /// **'Back Up From This iPhone…'**
  String get backupRowTakeOver;

  /// Settings › Your Data (iPhone): shown when two iPhones wrote the backup at the same time; merges the other copy in and backs up.
  ///
  /// In en, this message translates to:
  /// **'Combine the Two Copies'**
  String get backupRowCombine;

  /// Settings › Your Data (iPhone): shown when the backup this iPhone wrote is gone from iCloud; writes it again.
  ///
  /// In en, this message translates to:
  /// **'Back Up Again'**
  String get backupRowBackUpAgain;

  /// Settings › Your Data (iPhone): shown when a backup was paused because it would replace one with far more meals.
  ///
  /// In en, this message translates to:
  /// **'Back Up Anyway'**
  String get backupRowBackUpAnyway;

  /// Settings › Your Data (iPhone): shown when this iPhone has no meals but its backup does, or when iCloud Backup is off and this iPhone's backup is still in iCloud; deletes the backup after a confirmation.
  ///
  /// In en, this message translates to:
  /// **'Delete iCloud Backup…'**
  String get backupRowDelete;

  /// Footer of Settings › Your Data on iPhone before the first backup has been written (no mention of the Files app yet).
  ///
  /// In en, this message translates to:
  /// **'Your meals, weight, measurements, workouts and meal pictures are copied to your own iCloud, so they come back if you reinstall Chopstats or move to a new iPhone. API keys are never included, and the developer receives nothing.'**
  String get backupICloudFooterBefore;

  /// Footer of Settings › Your Data on iPhone once a backup has been written.
  ///
  /// In en, this message translates to:
  /// **'Your meals, weight, measurements, workouts and meal pictures are copied to iCloud Drive › Chopstats, which you can see, copy or delete in the Files app. API keys are never included, and the developer receives nothing.'**
  String get backupICloudFooter;

  /// Footer of Settings › Your Data on iPhone while iCloud Backup is off, the iPhone has no iCloud account, iCloud Drive is not available for the app, or backups are blocked (another iPhone's backup, a file changed outside the app or unreadable) or paused (the backup gone from iCloud, a much smaller record): nothing is copied, so it says to export a file before reinstalling or changing phones.
  ///
  /// In en, this message translates to:
  /// **'Nothing is being copied to iCloud Drive, so your meals would not come back after a reinstall, or on a new iPhone that does not get this iPhone\'s data from a backup or a transfer. Before either, export a file, then import it afterwards. API keys are never included, and the developer receives nothing.'**
  String get backupICloudFooterOff;

  /// Footer of Settings › Your Data on Android (there is no automatic backup file on Android). Says Android's own Auto Backup can restore the food log from the Google account but not the keys, and that Export Data › Save to Device… is how to move phones. The keys part holds together with the backup rules that keep flutter_secure_storage's preference files out of cloud backup and device transfer (res/xml/data_extraction_rules.xml and backup_rules.xml, the native lane's PR #62): on a build without them those encrypted files do travel, though another phone cannot decrypt them. The screen-lock sentence holds together with the same files' end-to-end-only rules (owner decision 5, 2026-11-20): disableIfNoEncryptionCapabilities on the cloud-backup section for Android 12 and later, requireFlags clientSideEncryption on the includes of res/xml-v28/backup_rules.xml for Android 9 to 11, and for Android 8.1 and earlier, which cannot encrypt a backup end to end, res/xml/backup_rules.xml, which includes none of the app's data (a transfer to a new phone carries none there either; from Android 9 a transfer is not affected). Keep this text and those rules in step.
  ///
  /// In en, this message translates to:
  /// **'Android\'s own backup can keep your food log in your Google account, but not your API keys or server upload key: on a new phone you enter them again. On Android 9 and later that backup is end-to-end encrypted with this phone\'s screen lock (PIN, pattern or password); without a screen lock, or on Android 8.1 and earlier, your log is not backed up. To move to a new phone, use Export Data, then Save to Device, and import that file on the new phone. Import merges: importing twice never doubles your calories.'**
  String get backupAndroidFooter;

  /// Status line under the iCloud Backup switch: the user turned it off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get backupStatusOff;

  /// Status line under the iCloud Backup switch: on, but the one-time notice has not been answered, so nothing has been uploaded.
  ///
  /// In en, this message translates to:
  /// **'Not started yet'**
  String get backupStatusNotStarted;

  /// Status line under the iCloud Backup switch while a backup or restore is running.
  ///
  /// In en, this message translates to:
  /// **'Checking iCloud…'**
  String get backupStatusChecking;

  /// Status line under the iCloud Backup switch: on, but nothing written yet (the first backup waits a day so an existing backup can arrive from iCloud first).
  ///
  /// In en, this message translates to:
  /// **'No backup yet'**
  String get backupStatusNever;

  /// Status line under the iCloud Backup switch: when the last backup was written and how big it was.
  ///
  /// In en, this message translates to:
  /// **'Last backup {when} · {size}'**
  String backupStatusLast(String when, String size);

  /// Status line under the iCloud Backup switch: the file is written and iCloud has not finished uploading it.
  ///
  /// In en, this message translates to:
  /// **'Saved to iCloud Drive; uploading…'**
  String get backupStatusUploading;

  /// Status line under the iCloud Backup switch.
  ///
  /// In en, this message translates to:
  /// **'Your iCloud storage is full, so the backup cannot upload.'**
  String get backupStatusQuota;

  /// Status line under the iCloud Backup switch: iOS gives no iCloud identity, which is the case when signed out and also while iCloud Drive is off for the phone or for the app (iOS does not say which).
  ///
  /// In en, this message translates to:
  /// **'Sign in to iCloud and turn on iCloud Drive for Chopstats in the Settings app to back up.'**
  String get backupStatusNoAccount;

  /// Status line under the iCloud Backup switch: iOS gives an iCloud identity but no container for the app, or the build has no iCloud container.
  ///
  /// In en, this message translates to:
  /// **'iCloud Drive is not available for Chopstats.'**
  String get backupStatusUnavailable;

  /// Status line under the iCloud Backup switch: the backup file belongs to another install.
  ///
  /// In en, this message translates to:
  /// **'The backup in iCloud is another iPhone\'s (from {date}). This iPhone does not overwrite it.'**
  String backupStatusOtherDevice(String date);

  /// Status line under the iCloud Backup switch.
  ///
  /// In en, this message translates to:
  /// **'The backup was changed outside Chopstats, so it is not overwritten.'**
  String get backupStatusChangedElsewhere;

  /// Status line under the iCloud Backup switch.
  ///
  /// In en, this message translates to:
  /// **'The backup file in iCloud is not one Chopstats can read, so it is left alone.'**
  String get backupStatusUnknownFile;

  /// Status line under the iCloud Backup switch: iCloud kept two versions of the file.
  ///
  /// In en, this message translates to:
  /// **'Two iPhones saved the backup at the same time.'**
  String get backupStatusTwoCopies;

  /// Status line under the iCloud Backup switch: the file this iPhone wrote was deleted elsewhere.
  ///
  /// In en, this message translates to:
  /// **'The backup is gone from iCloud. Backups are paused.'**
  String get backupStatusMissing;

  /// Status line under the iCloud Backup switch: the shrink guard.
  ///
  /// In en, this message translates to:
  /// **'Paused: this would replace a backup of {count, plural, =1{1 meal} other{{count} meals}} with far fewer.'**
  String backupStatusShrink(int count);

  /// Status line under the iCloud Backup switch: the log on the owner phone is empty.
  ///
  /// In en, this message translates to:
  /// **'This iPhone has no meals, so the backup of {count, plural, =1{1 meal} other{{count} meals}} is kept as it is.'**
  String backupStatusEmptyLog(int count);

  /// Status line under the iCloud Backup switch.
  ///
  /// In en, this message translates to:
  /// **'The last backup did not finish. It will try again.'**
  String get backupStatusFailed;

  /// Added after the status line under the iCloud Backup switch when a backup landed but some months of this iPhone's pictures are in files another iPhone wrote, which this iPhone never overwrites.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 month of pictures is} other{{count} months of pictures are}} in another iPhone\'s backup files, so this iPhone does not back {count, plural, =1{it} other{them}} up.'**
  String backupStatusSkippedMonths(int count);

  /// Title of the one-time notice shown in the foreground before the first backup.
  ///
  /// In en, this message translates to:
  /// **'iCloud Backup is on'**
  String get backupNoticeTitle;

  /// Body of the one-time iCloud Backup notice.
  ///
  /// In en, this message translates to:
  /// **'Chopstats will copy your meals, weight, measurements, workouts and meal pictures to your own iCloud, so they come back if you reinstall the app or move to a new iPhone. API keys are never included, and the developer receives nothing. You can turn it off any time in Settings › Your Data.'**
  String get backupNoticeBody;

  /// Button on the iCloud Backup notice.
  ///
  /// In en, this message translates to:
  /// **'Keep On'**
  String get backupNoticeKeep;

  /// Button on the iCloud Backup notice.
  ///
  /// In en, this message translates to:
  /// **'Turn Off'**
  String get backupNoticeOff;

  /// Title of the restore sheet (a backup of another install was found in iCloud).
  ///
  /// In en, this message translates to:
  /// **'Restore your meals?'**
  String get backupRestoreTitle;

  /// Restore sheet: what the backup holds.
  ///
  /// In en, this message translates to:
  /// **'iCloud has a Chopstats backup with {meals, plural, =1{1 meal} other{{meals} meals}}, last saved {date}.'**
  String backupRestoreBody(int meals, String date);

  /// Restore and takeover sheets, when this phone already has meals.
  ///
  /// In en, this message translates to:
  /// **'This iPhone already has {meals, plural, =1{1 meal} other{{meals} meals}}. Restoring adds the backup\'s meals to them; nothing here is removed.'**
  String backupRestoreMergeNote(int meals);

  /// Restore sheet: what a restore does not bring back.
  ///
  /// In en, this message translates to:
  /// **'Your goals, dietary profile, units, API keys and other settings are not in the backup. Set them again in Settings.'**
  String get backupRestoreNotIncluded;

  /// Restore sheet (iPhone), shown when restoring makes this iPhone take over the backup file of the iPhone that wrote it (this iPhone has no backup of its own yet): it will write over that backup from now on.
  ///
  /// In en, this message translates to:
  /// **'After restoring, this iPhone takes the backup over and keeps it up to date; the iPhone that made it no longer writes to it.'**
  String get backupRestoreTakesOver;

  /// Restore sheet button (the default).
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get backupRestoreAction;

  /// Restore sheet button: deletes the old backup after a red confirmation.
  ///
  /// In en, this message translates to:
  /// **'Start Fresh…'**
  String get backupStartFresh;

  /// Restore sheet button: the offer is not raised again; Restore From iCloud… stays in Settings.
  ///
  /// In en, this message translates to:
  /// **'Not Now'**
  String get backupNotNow;

  /// Confirmation after Start Fresh.
  ///
  /// In en, this message translates to:
  /// **'Delete the old backup?'**
  String get backupStartFreshTitle;

  /// Confirmation after Start Fresh.
  ///
  /// In en, this message translates to:
  /// **'The backup of {meals, plural, =1{1 meal} other{{meals} meals}} will be deleted from iCloud. This cannot be undone.'**
  String backupStartFreshBody(int meals);

  /// Red confirmation button that deletes an iCloud backup.
  ///
  /// In en, this message translates to:
  /// **'Delete Backup'**
  String get backupDeleteAction;

  /// Snackbar after a restore.
  ///
  /// In en, this message translates to:
  /// **'Restored {meals, plural, =1{1 meal} other{{meals} meals}} and {pictures, plural, =1{1 picture} other{{pictures} pictures}}.'**
  String backupRestoreDone(int meals, int pictures);

  /// Snackbar after a restore when some months of pictures failed.
  ///
  /// In en, this message translates to:
  /// **'Some pictures ({months, plural, =1{1 month} other{{months} months}}) could not be read from iCloud; the rest came in.'**
  String backupRestorePartial(int months);

  /// Snackbar after a restore when some months of pictures did not come in, most often offline, and the app will fetch them by itself later.
  ///
  /// In en, this message translates to:
  /// **'The pictures of {months, plural, =1{1 month} other{{months} months}} have not come in from iCloud yet. Chopstats tries again the next time you open it.'**
  String backupRestorePicturesLater(int months);

  /// After backupRestoreDone: rows of the backup that this version of the app cannot store.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 record in the backup could not be read.} other{{count} records in the backup could not be read.}}'**
  String backupRestoreRefused(int count);

  /// Snackbar when a restore read a backup most of whose meals this version of the app cannot store.
  ///
  /// In en, this message translates to:
  /// **'This version of Chopstats cannot read most of the meals in that backup. The backup was left as it is. Update the app, then restore again.'**
  String get backupRestoreTooNew;

  /// Snackbar when a restore could not read the file.
  ///
  /// In en, this message translates to:
  /// **'Could not read the backup from iCloud. Try again later.'**
  String get backupRestoreFailed;

  /// Title of the takeover sheet.
  ///
  /// In en, this message translates to:
  /// **'Back up from this iPhone?'**
  String get backupTakeOverTitle;

  /// Takeover sheet: both sides' counts.
  ///
  /// In en, this message translates to:
  /// **'The backup in iCloud has {theirs, plural, =1{1 meal} other{{theirs} meals}}; this iPhone has {mine, plural, =1{1 meal} other{{mine} meals}}.'**
  String backupTakeOverBody(int theirs, int mine);

  /// Takeover sheet when the file's header cannot be read.
  ///
  /// In en, this message translates to:
  /// **'The file in iCloud is not a backup Chopstats can read. Replacing it deletes what it holds.'**
  String get backupTakeOverUnreadable;

  /// Takeover sheet button (the default): imports the backup's meals, then writes this phone's.
  ///
  /// In en, this message translates to:
  /// **'Combine, Then Back Up'**
  String get backupTakeOverMerge;

  /// Takeover sheet button: overwrites the backup after a red confirmation.
  ///
  /// In en, this message translates to:
  /// **'Replace the Backup…'**
  String get backupTakeOverReplace;

  /// Confirmation after Replace the Backup.
  ///
  /// In en, this message translates to:
  /// **'Replace the backup?'**
  String get backupReplaceTitle;

  /// Confirmation after Replace the Backup.
  ///
  /// In en, this message translates to:
  /// **'Meals in the backup that are not on this iPhone will be lost. This cannot be undone.'**
  String get backupReplaceBody;

  /// Red confirmation button.
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get backupReplaceAction;

  /// Snackbar after a backup the user started, once iCloud has it.
  ///
  /// In en, this message translates to:
  /// **'Backed up.'**
  String get backupDone;

  /// Snackbar when a backup action failed.
  ///
  /// In en, this message translates to:
  /// **'That did not work. Try again later.'**
  String get backupActionFailed;

  /// Snackbar after Combine the Two Copies.
  ///
  /// In en, this message translates to:
  /// **'Combined the two copies. Keep this iPhone online until the backup has uploaded.'**
  String get backupCombineDone;

  /// Sheet shown when the switch is turned off.
  ///
  /// In en, this message translates to:
  /// **'Turn off iCloud Backup?'**
  String get backupTurnOffTitle;

  /// Turn-off sheet button (the default).
  ///
  /// In en, this message translates to:
  /// **'Keep the Backup in iCloud'**
  String get backupTurnOffKeep;

  /// Turn-off sheet button (red): deletes this iPhone's backup after a confirmation.
  ///
  /// In en, this message translates to:
  /// **'Delete It…'**
  String get backupTurnOffDelete;

  /// Confirmation before deleting this iPhone's backup.
  ///
  /// In en, this message translates to:
  /// **'Delete the iCloud backup?'**
  String get backupDeleteTitle;

  /// Confirmation before deleting this iPhone's backup.
  ///
  /// In en, this message translates to:
  /// **'This iPhone\'s backup will be deleted from iCloud. The meals on this iPhone stay. This cannot be undone.'**
  String get backupDeleteBody;

  /// Snackbar after the backup was deleted.
  ///
  /// In en, this message translates to:
  /// **'The iCloud backup was deleted.'**
  String get backupDeleted;

  /// Snackbar after a delete of the iCloud backup (Delete It…, Delete iCloud Backup…, Start Fresh) had to leave some files for now: mostly ones iCloud had not yet downloaded to the iPhone, or (rarely) one another iPhone saved at the same moment.
  ///
  /// In en, this message translates to:
  /// **'Some backup files could not be deleted yet (iCloud may still be downloading them to this iPhone). Try again in a minute.'**
  String get backupDeletePartial;

  /// Import dialog: opens the system file picker (several files at once).
  ///
  /// In en, this message translates to:
  /// **'Choose File…'**
  String get importChooseFile;

  /// Snackbar after importing a pictures-only file that matched no meal.
  ///
  /// In en, this message translates to:
  /// **'None of these pictures belong to a meal on this phone. Import the backup or export file first.'**
  String get importNoMatchingMeals;

  /// Snackbar when a picked file is too large.
  ///
  /// In en, this message translates to:
  /// **'A file over 100 MB was not imported.'**
  String get importTooBig;

  /// Snackbar when the file picker is not available, or a picked file could not be read or copied (Android: a cloud file that cannot be fetched now, a full disk).
  ///
  /// In en, this message translates to:
  /// **'Files could not be opened here. Paste the file\'s contents with Import from clipboard instead.'**
  String get importPickUnavailable;

  /// Snackbar after an import that skipped photo meals deleted on this phone.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 meal you deleted on this phone was} other{{count} meals you deleted on this phone were}} left out.'**
  String importDeletedLeftOut(int count);

  /// Body tab error state when reading the weight or measurements fails; shown with a Retry button and no Log button (the raw error goes to the debug log only).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load your weight and measurements.'**
  String get bodyLoadFailed;

  /// Log body sheet: shown under the fields when saving the weight or measurements fails. The sheet stays open with what was typed, and Save can be tapped again.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save. Try again.'**
  String get bodySaveFailed;

  /// Test AI provider: what a screen reader says for a check's tick, read before the check's name.
  ///
  /// In en, this message translates to:
  /// **'Passed'**
  String get diagStatusPass;

  /// Test AI provider: what a screen reader says for a check's warning sign, read before the check's name.
  ///
  /// In en, this message translates to:
  /// **'Warning'**
  String get diagStatusWarn;

  /// Test AI provider: what a screen reader says for a check's error sign, read before the check's name.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get diagStatusFail;

  /// Leftovers screen error state when reading today's and yesterday's meals fails; shown with a Retry button (the raw error goes to the debug log only).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load today\'s and yesterday\'s meals.'**
  String get leftoverLoadFailed;

  /// Leftovers screen snackbar when reading or saving the meals fails part-way through a deduction. The screen stays on the photo step; picking the photo again repeats the deduction from the meal as it was, so nothing is deducted twice.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t finish deducting the leftovers. Try again.'**
  String get leftoverSaveFailed;

  /// Photo coverage: what a screen reader calls the slider that sets how many days back the check looks. Read with its value, lookbackDays ('7 days'). Not shown on screen.
  ///
  /// In en, this message translates to:
  /// **'Days to check'**
  String get covWindowLabel;

  /// Body tab: deleting a day's weight or measurements failed. Shown under the Log body sheet's fields when its Delete failed (the sheet stays open), else in a snackbar after a history row's swipe or its screen-reader Delete action (the row stays). The raw error goes to the debug log only (its type).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t delete. Try again.'**
  String get bodyDeleteFailed;

  /// In the place of a failed write's own sentence (editorSaveFailed, editorDeleteFailed, bodySaveFailed, bodyDeleteFailed, leftoverSaveFailed, usualLogFailed, importFailed, errPhotoNotSaved) when the phone's storage is full: until there is room, trying again ends the same way. Also after outcomeFailedKeptMsg and inside covStoppedBecause and covStoppedLast.
  ///
  /// In en, this message translates to:
  /// **'Your phone\'s storage is full. Free some space, then try again.'**
  String get errStorageFull;

  /// The short why of errStorageFull, inside the parentheses of outcomeRetryLaterMsg, outcomeShareRetryMsg and outcomePickRetryMsg, as reasonPhotoNotSaved is for any other failure on the phone. Lower case, no full stop.
  ///
  /// In en, this message translates to:
  /// **'your phone\'s storage is full'**
  String get reasonStorageFull;

  /// The startup error screen, under its headline and in the place of the raw error, when the food log cannot be opened because the phone's storage is full. The screen has a Retry button and also tries again when the user comes back to the app.
  ///
  /// In en, this message translates to:
  /// **'Your phone\'s storage is full, so Chopstats can\'t open your food log. Your meals are still on this phone. Free some space, then tap Retry.'**
  String get startStorageFull;

  /// AI consent dialog, own server only, added after the consent text when the https switch is OFF (core/server_transport.dart kRequireHttpsServer = false) and the saved server address starts with http://. Not shown while the switch is on.
  ///
  /// In en, this message translates to:
  /// **'This server\'s address starts with http://, so what Chopstats sends, and your upload key, cross the network unencrypted.'**
  String get serverHttpConsentNote;

  /// AI consent dialog, own server only, added after the consent text when the saved server address is refused by the https switch (core/server_transport.dart): plain http://, or no scheme. Nothing is sent to it.
  ///
  /// In en, this message translates to:
  /// **'This server\'s address does not start with https://, so Chopstats sends it nothing until you change the address to https://.'**
  String get serverHttpsRequiredConsentNote;

  /// Settings > Your own server: added under the server section's footer when the https switch is OFF and the saved address starts with http://. Not shown while the switch is on.
  ///
  /// In en, this message translates to:
  /// **'This address starts with http://: photos, meal text and the upload key travel unencrypted. Change it to https:// once your server has a certificate.'**
  String get serverHttpFooter;

  /// Settings > Your own server: added under the server section's footer when the saved server address is refused by the https switch (an address saved before the switch, or by an older app version). The address stays saved; nothing is sent to it.
  ///
  /// In en, this message translates to:
  /// **'Needs https:// — Chopstats sends nothing to an address that does not start with https://: no photos, no meal text, no upload key. Set up https on your server, then change the address here.'**
  String get serverNeedsHttpsFooter;

  /// Settings > Your own server: the server address field's error line when the address typed (not saved) or the address saved does not start with https://. Short: shown under the field.
  ///
  /// In en, this message translates to:
  /// **'Needs https://'**
  String get serverNeedsHttpsField;

  /// Snackbar when a bitewise://setup link is well formed but its server address is plain http:// (refused by the https switch). Nothing was saved.
  ///
  /// In en, this message translates to:
  /// **'That setup link names a server without https://. Chopstats sends nothing to a plain http:// server, so nothing was set up.'**
  String get setupLinkNeedsHttps;

  /// A photo or a typed meal was not analyzed because the saved server address is not https:// (refused by the https switch). Nothing was sent; the photo is kept.
  ///
  /// In en, this message translates to:
  /// **'Your server address does not start with https:// — Chopstats sends nothing to it. Change it to an https:// address in Settings.'**
  String get errServerNeedsHttps;

  /// Short reason in parentheses, as reasonNoServerKey: a photo was not analyzed because the saved server address is not https://.
  ///
  /// In en, this message translates to:
  /// **'the server address needs https://'**
  String get reasonServerNeedsHttps;

  /// Test AI provider, Configuration check, own server: the saved address is refused by the https switch. The page stops here and contacts nothing.
  ///
  /// In en, this message translates to:
  /// **'The server address does not start with https://, so nothing is sent to it.'**
  String get diagServerNeedsHttps;

  /// Test AI provider: the fix shown under diagServerNeedsHttps.
  ///
  /// In en, this message translates to:
  /// **'Set up https on your server, then change the server address to https://… in Settings.'**
  String get diagFixServerHttps;

  /// Snackbar after Not now on the AI consent question for a share of several photos: one Not now covers that share and any shared while the question was open (not the start-up batch of copies an earlier run left unread, which is asked about on its own). count is 2 or more; one photo uses shareConsentDeclined. The count is those shares' photos not passed on, as known at the answer: a copy not read yet that turns out unusable (an unsupported type, over 25 MB, a read that fails) is counted too, so it can be a little high, never low.
  ///
  /// In en, this message translates to:
  /// **'{count} shared photos were not analyzed — nothing was sent.'**
  String shareConsentDeclinedMany(int count);

  /// Under the title of the Android Export Data sheet (Save to Device, Share).
  ///
  /// In en, this message translates to:
  /// **'Your goals, dietary profile, units, API keys and other settings are not in the file. Set them again on the new phone.'**
  String get exportNotIncluded;

  /// Android: title of the sheet Export Data… opens, offering Save to Device… and Share….
  ///
  /// In en, this message translates to:
  /// **'Export Data'**
  String get exportSheetTitle;

  /// Android, Export sheet: first option. Opens the system's save screen (Downloads, or any folder it offers) for the export file.
  ///
  /// In en, this message translates to:
  /// **'Save to Device…'**
  String get exportSaveToDevice;

  /// Android, Export sheet: second option. Opens the share sheet with the export file, as iPhone's Export does.
  ///
  /// In en, this message translates to:
  /// **'Share…'**
  String get exportShare;

  /// Snackbar: Save to Device… wrote the export file where the user chose.
  ///
  /// In en, this message translates to:
  /// **'Export saved.'**
  String get exportSaved;

  /// Snackbar: Save to Device… could not open because another system file screen (a save or a file pick) is still open.
  ///
  /// In en, this message translates to:
  /// **'Another file window is still open. Close it, then try again.'**
  String get exportSaveBusy;

  /// Snackbar: Save to Device… could not write the file (the folder refused it, the disk is full, or the system screen could not run).
  ///
  /// In en, this message translates to:
  /// **'The export could not be saved. Try Share… instead.'**
  String get exportSaveFailed;

  /// Android: snackbar, as the user comes back from the photo picker. Android closed the app while that picker was open for Leftovers, so the photo the user chose there cannot be used (a photo chosen to be logged is logged, and says nothing).
  ///
  /// In en, this message translates to:
  /// **'Android closed Chopstats while you were choosing. Choose the photo again.'**
  String get latePickPhoto;

  /// Android: the same snackbar as latePickPhoto, for a file chosen for Settings › Your Data › Import.
  ///
  /// In en, this message translates to:
  /// **'Android closed Chopstats while you were choosing. Choose the file again.'**
  String get latePickFile;

  /// Settings › Your Data, both platforms: a line under the section. Google Play's Health Content and Services policy asks apps to remind users to consult a healthcare professional. The policy's full not-a-medical-device disclaimer belongs in the store description, which the release lane writes; it is not part of this string.
  ///
  /// In en, this message translates to:
  /// **'Chopstats does not give medical advice. For decisions about your health or diet, consult a healthcare professional.'**
  String get settingsHealthReminder;

  /// Settings › Your Data on Android, and the Test AI provider page: shown when what Android's own backup would carry for this app (meal pictures included) is over 20 MB. size is like '21.4 MB'.
  ///
  /// In en, this message translates to:
  /// **'Your data here is {size}. Android\'s own backup stops at 25 MB per app, without telling you: keep a copy with Export Data, then Save to Device.'**
  String backupSizeNearLimit(String size);

  /// Test AI provider page, Android only: heading of the section with the size of what Android's own backup would carry for this app.
  ///
  /// In en, this message translates to:
  /// **'Android backup'**
  String get diagBackupSizeTitle;

  /// Test AI provider page, Android only: the size of what Android's own backup would carry for this app (the database with meal pictures, preferences and files, minus what is excluded). size is like '3.2 MB'.
  ///
  /// In en, this message translates to:
  /// **'About {size} for Android\'s own backup, which keeps at most 25 MB per app.'**
  String diagBackupSizeLine(String size);

  /// Settings › Photos footer while Watch Camera Roll is on (and the snackbar when it is turned on): the own server's saved address is not https://, so the automatic scan does not run at all (no photo is read). A photo added by hand is still tried and gets errServerNeedsHttps.
  ///
  /// In en, this message translates to:
  /// **'Automatic logging is not running: your server address does not start with https://, and Chopstats sends nothing to it. Change it in AI Provider › Your own server.'**
  String get autoScanNeedsHttps;

  /// Test AI provider › Recent background scans: how a run ended when the own server's address is not https:// (nothing was read or sent).
  ///
  /// In en, this message translates to:
  /// **'Not run: the server address does not start with https://.'**
  String get diagBgStopNeedsHttps;

  /// Android, Log › From recent photos and Leftovers: the button that opens Android's system photo picker, where every photo on the phone can be chosen. Shown under the recent-photos grid when the app has full photo access, and as the screen's one button when it has none.
  ///
  /// In en, this message translates to:
  /// **'Choose from all photos…'**
  String get addChooseAllPhotos;

  /// Android, Log › From recent photos and Leftovers, when the app has no full photo access: the line above the Choose from all photos button. The system picker needs no permission; the app gets only the photo the user picks there.
  ///
  /// In en, this message translates to:
  /// **'Android\'s photo picker shows all your photos. Chopstats receives only the one you choose.'**
  String get addPickerNote;

  /// Like addPickerNote, for Log › From recent photos, where several photos can be chosen at once. count is the most the picker allows (10).
  ///
  /// In en, this message translates to:
  /// **'Android\'s photo picker shows all your photos. Chopstats receives only the ones you choose, up to {count} at a time.'**
  String addPickerNoteSeveral(int count);

  /// Android, Log › From recent photos: some of the photos chosen together could not be read; the others are checked. count is how many could not be read.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo could not be read.} other{{count} photos could not be read.}}'**
  String addSomePhotosUnreadable(int count);

  /// Android, Log › From recent photos and Leftovers: shown instead of the Choose from all photos button when the system photo picker could not open. Sharing a photo into the app from the gallery needs no permission and still works.
  ///
  /// In en, this message translates to:
  /// **'The photo picker can\'t open on this phone. You can still share a photo to Chopstats from your gallery app.'**
  String get addPickerUnavailable;

  /// Log › From recent photos: a line under the meal's numbers on the sheet that shows the meal just logged, when the photo was taken before the dating window (spec §8: 45 days), so the meal was logged for today. {taken} is the day the photo was taken, with its year (e.g. 'Sep 1, 2026'); {days} is the window (45). The meal editor's date field moves the meal.
  ///
  /// In en, this message translates to:
  /// **'This photo was taken on {taken}, more than {days} days ago, so its meal was logged for today. To log it on its own day, open the meal and change its date.'**
  String addOldPhotoLoggedToday(String taken, int days);

  /// Android push (ui lane): asked when back (gesture, button, app-bar back or a tap outside a sheet) would close Edit meal, Fix meals or the Body log sheet with unsaved typing.
  ///
  /// In en, this message translates to:
  /// **'Discard changes?'**
  String get discardChangesTitle;

  /// Discard-changes dialog body, under discardChangesTitle: why the question is asked. The typing is kept on Keep editing, dropped on Discard.
  ///
  /// In en, this message translates to:
  /// **'What you changed here has not been saved.'**
  String get discardChangesBody;

  /// Discard-changes dialog: stays on the screen with the typing kept.
  ///
  /// In en, this message translates to:
  /// **'Keep editing'**
  String get discardChangesKeep;

  /// Discard-changes dialog: closes the screen and drops the unsaved typing (destructive style).
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get discardChangesDiscard;

  /// Settings › Daily summary, Android only: red hint shown while the summary is on and the app's battery usage is set to Restricted (App info › App battery usage), under which Android fires none of the app's alarms, the summary's included. Followed by the 'Open system settings' button. Worded like notificationsOffHint.
  ///
  /// In en, this message translates to:
  /// **'Battery use is Restricted — the daily summary can\'t be delivered.'**
  String get summaryBatteryRestrictedHint;

  /// Settings › Daily summary: the button under notificationsAllowHint while the app has not asked for the notification permission (on iPhone, since it was opened). Tapping it shows the system's own permission dialog (asked once); after that the button reads openSystemSettings and opens the app's notification settings.
  ///
  /// In en, this message translates to:
  /// **'Allow notifications'**
  String get notificationsAllowAction;

  /// Android notification channel for the cards posted when a meal is logged automatically from the camera roll (and when automatic logging pauses), separate from the daily summary's channel since the Play push. Shown under Settings › Apps › Chopstats › Notifications and in a card's long-press menu; re-sent in the app language on every post.
  ///
  /// In en, this message translates to:
  /// **'Logged meals'**
  String get notificationMealChannelName;

  /// The meal-card channel's description, shown under its name in the system notification settings.
  ///
  /// In en, this message translates to:
  /// **'A card for each meal logged automatically from your camera roll'**
  String get notificationMealChannelDescription;

  /// Settings › Photos, Android only: a link under the footer while Watch Camera Roll is on and Photos access is partial. It shows Android 14+'s own dialog to change the selection or allow all photos (App info when that cannot help).
  ///
  /// In en, this message translates to:
  /// **'Allow access to all photos'**
  String get watcherAllowAllPhotos;

  /// Daily summary card: the short weekday name of the day the card describes, put in coachTitleOnDay and coachEmptyTitleOnDay. The weekday is one of mon, tue, wed, thu, fri, sat, sun.
  ///
  /// In en, this message translates to:
  /// **'{weekday, select, mon{Mon} tue{Tue} wed{Wed} thu{Thu} fri{Fri} sat{Sat} sun{Sun} other{}}'**
  String coachWeekday(String weekday);

  /// Daily summary card title, naming the day it describes (coachWeekday) instead of 'Today' or 'Yesterday': on Android an inexact alarm can come after midnight, and a card re-fired after a reboot can come the next morning; on both phones several cards can lie unread together. Same shape as coachTitle.
  ///
  /// In en, this message translates to:
  /// **'{day}: {kcal} kcal'**
  String coachTitleOnDay(String day, String kcal);

  /// coachEmptyTitle naming the day (coachWeekday), as coachTitleOnDay does. Also the title of the nights armed ahead, which are rebuilt whenever something is logged.
  ///
  /// In en, this message translates to:
  /// **'{day}: no meals logged'**
  String coachEmptyTitleOnDay(String day);

  /// Diagnostics › Recent background scans: an entry with no end time that the next scan has not labelled yet — the newest, which may still be running, or may have been stopped by the system since. Once a later scan starts it is labelled and reads diagBgRunKilled. {step} is one of the diagBgStage* words.
  ///
  /// In en, this message translates to:
  /// **'Not finished yet — still running, or stopped since; last step: {step}.'**
  String diagBgRunNotFinished(String step);

  /// iOS: first line of the Settings Photos footer while Watch Camera Roll is on but Photos access is not full; watcherLimitedFooter plus where to fix it (the Settings app). Must start with watcherLimitedFooter.
  ///
  /// In en, this message translates to:
  /// **'Chopstats can\'t see all your photos, so new photos are not logged automatically. Allow access to all photos in the Settings app.'**
  String get watcherLimitedFooterIos;

  /// Google Play build only: title of the ONE notice shown after the Play version replaced a GitHub install that had Watch Camera Roll on. The Play version has no automatic camera-roll logging (it has no photo-library permission), so the switch was turned off. Uses settingsRowWatch.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is off'**
  String get watchRetiredTitle;

  /// Body of the watchRetiredTitle notice: what changed, that nothing was lost, and the two ways to log a photo in the Play version: Log › From recent photos (fabLog › addFromPhotos, Android's photo picker) and sharing from the gallery.
  ///
  /// In en, this message translates to:
  /// **'Automatic camera-roll logging isn\'t in the Google Play version of Chopstats, so Watch Camera Roll has been turned off. Your meals and settings are all still here.\n\nTo log a meal photo, tap \"Log\" › From recent photos, or share the photo to Chopstats from your gallery app.'**
  String get watchRetiredBody;

  /// Test AI provider page (Android), under the intro: which build this is. The Google Play build has no photo-library permission; Log › From recent photos opens Android's photo picker, and the share sheet still works.
  ///
  /// In en, this message translates to:
  /// **'Build: Google Play. It has no access to your photo library: photos come in only through Android\'s photo picker or by sharing them to Chopstats.'**
  String get diagChannelPlay;

  /// Test AI provider page (Android), under the intro: the GitHub APK (or a build from source), which keeps Watch Camera Roll and every other feature.
  ///
  /// In en, this message translates to:
  /// **'Build: GitHub (the full app).'**
  String get diagChannelGithub;

  /// Google Play build: todayEmptyHint without Watch Camera Roll, which the Play version does not have. Uses fabLog.
  ///
  /// In en, this message translates to:
  /// **'Tap \"Log\" below to add one from a photo, a description or by hand — or share a food photo to Chopstats from your gallery app.'**
  String get todayEmptyHintPlay;

  /// Google Play build: settingsWelcomeBody without Watch Camera Roll, which the Play version does not have. Uses tabToday and fabLog.
  ///
  /// In en, this message translates to:
  /// **'An AI service reads your food photos. You need its API key, a kind of password from its website. For Google Gemini, a Google account is enough to start free in most countries.\nThen tap \"Log\" on Today to add a meal from a photo, or share a food photo to Chopstats from your gallery app.'**
  String get settingsWelcomeBodyPlay;

  /// Google Play build: aiStopSharingBody without Watch Camera Roll, which the Play version does not have.
  ///
  /// In en, this message translates to:
  /// **'Chopstats stops sending photos and meal text to {provider}. Meals already logged stay on this phone. The next time you use AI analysis, Chopstats asks again.'**
  String aiStopSharingBodyPlay(String provider);

  /// Google Play build: aiStopSharingBodyWithLookups without Watch Camera Roll, which the Play version does not have.
  ///
  /// In en, this message translates to:
  /// **'Chopstats stops sending photos, meal text and restaurant lookups to {provider}. Restaurant lookups turn off, and pending lookups are cancelled. Meals already logged stay on this phone. Chopstats asks again before it sends anything to {provider}.'**
  String aiStopSharingBodyWithLookupsPlay(String provider);

  /// errServerFailedFinal without Settings › Photo Coverage, for a photo that page may not list: every photo in the Google Play build, which has no such page; in the other build a shared photo, or one picked in Log. A photo picked or shared again is analyzed again.
  ///
  /// In en, this message translates to:
  /// **'Your server could not analyze this photo: {reason}. To try again, log the photo again from \"Log\" or share it once more.'**
  String errServerFailedFinalPlay(String reason);

  /// errServerRejected without Settings › Photo Coverage, for the same photos as errServerFailedFinalPlay.
  ///
  /// In en, this message translates to:
  /// **'Your server rejected this request ({code}). Update the app and the server to matching versions, then log the photo again.'**
  String errServerRejectedPlay(String code);

  /// coachEmpty where nothing logs a photo on its own: the Google Play build, or Watch Camera Roll off.
  ///
  /// In en, this message translates to:
  /// **'Log your next meal from a photo, a description or by hand.'**
  String get coachEmptyPlay;

  /// Used whenever nothing logs a photo on its own: the Google Play build, or Watch Camera Roll off. settingsAiFooterPaused without 'New photos are kept and retried automatically'. Then no scan or catch-up runs (and the Play version has no Photo Coverage either), so a photo picked or shared during the pause is not analyzed and nothing retries it; the add flow says so too (outcomeQuotaPausedPickMsg).
  ///
  /// In en, this message translates to:
  /// **'Analyses are paused — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). A photo added now is not analyzed: log the meal yourself, or add the photo again after the pause. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the model, key or provider on the AI Provider page.'**
  String get settingsAiFooterPausedPlay;

  /// Used whenever nothing logs a photo on its own: the Google Play build, or Watch Camera Roll off. providerQuotaPaused (the banner on the AI Provider page itself) without 'New photos are kept and retried automatically', which nothing does then.
  ///
  /// In en, this message translates to:
  /// **'Analyses are paused — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). A photo added now is not analyzed: log the meal yourself, or add the photo again after the pause. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the key or provider.'**
  String get providerQuotaPausedPlay;

  /// Used whenever nothing logs a photo on its own: the Google Play build, or Watch Camera Roll off. providerQuotaPausedUntil without 'New photos are kept and retried automatically'. {time} is when the pause lifts, written as for providerQuotaPausedUntil.
  ///
  /// In en, this message translates to:
  /// **'Analyses are paused until {time} — Gemini\'s daily limit was reached (a free tier allows only a limited number of requests a day). A photo added now is not analyzed: log the meal yourself, or add the photo again after the pause. To resume now, turn on billing in Google AI Studio and run Test This Provider, or change the key or provider.'**
  String providerQuotaPausedUntilPlay(String time);

  /// Used whenever nothing logs a photo on its own: the Google Play build, or Watch Camera Roll off. diagFixWaitRateLimit (Test This Provider, the fix line under a rate-limited key) without 'photos are kept and retried automatically', which nothing does then.
  ///
  /// In en, this message translates to:
  /// **'Wait a minute and re-run. A photo added meanwhile may not be analyzed: add it again afterwards.'**
  String get diagFixWaitRateLimitPlay;

  /// Used whenever nothing logs a photo on its own: the Google Play build, or Watch Camera Roll off. diagFixPhotoTemp (Test This Provider, the fix line under a temporary photo failure) without 'photos are kept and retried automatically'.
  ///
  /// In en, this message translates to:
  /// **'Usually a rate limit or a busy server — re-run in a minute, and add again any photo that was not analyzed.'**
  String get diagFixPhotoTempPlay;

  /// Used whenever nothing logs a photo on its own: the Google Play build, or Watch Camera Roll off. diagFixQuota (Test This Provider, the fix line under a quota pause) without '(photos are kept)'.
  ///
  /// In en, this message translates to:
  /// **'Wait it out and add photos again afterwards (they are not analyzed meanwhile), or change the model, key or provider to resume immediately.'**
  String get diagFixQuotaPlay;

  /// The snackbar for a photo that failed for good, when Photo Coverage may not list it: in the Google Play build, which has no Photo Coverage; for a shared photo, which need not be in the phone's library; and for one picked in Log whose screen was closed before the answer, which may be older than the days Photo Coverage looks back. Otherwise outcomeFailedFinalMsg. {reason} is the failure line, a whole sentence. What to do then holds for all three: a photo added again on purpose is analyzed again.
  ///
  /// In en, this message translates to:
  /// **'Photo not logged. {reason} Add the photo again, or log the meal by hand.'**
  String outcomeFailedKeptMsgPlay(String reason);

  /// Last line of the Settings › Photos footer, Android only (owner decision 8, 2026-11-20): why the 'Meta glasses photos' switch (settingsRowWatchGlasses) is off until the user turns it on there. An iPhone checks each glasses photo for food on the phone before sending it; Android has no such check. 'starts off' stays true after the user turns it on. Not shown in the Google Play build, which has no Photos section.
  ///
  /// In en, this message translates to:
  /// **'On Android, the Meta Glasses Photos switch starts off: these photos can\'t be checked for food on the phone first, so each one would go to the AI service unchecked.'**
  String get watchGlassesAndroidNote;

  /// A photo, a typed meal or a leftover was not analyzed because the server upload key was saved for another server address than the one now saved: the key is only ever sent to the server it was saved for, so nothing was sent. The photo is kept. Says where to fix it.
  ///
  /// In en, this message translates to:
  /// **'Your server upload key was saved for another server address, and Chopstats sends it only there. In AI Provider › Your own server, paste this server\'s key or use the saved one for it.'**
  String get errServerKeyOtherHost;

  /// Short reason inside parentheses, like reasonNoServerKey: the server upload key was saved for another server address, so nothing was sent.
  ///
  /// In en, this message translates to:
  /// **'the upload key was saved for another server address'**
  String get reasonServerKeyOtherHost;

  /// Line under the Server upload key field when the saved key was saved for another server address than the one above. {host} is the host it was saved for (e.g. 203.0.113.5 or my.server.example). Nothing is sent with the key to the address above until the user pastes that server's key or taps serverKeyUseHere.
  ///
  /// In en, this message translates to:
  /// **'Saved for {host}: not sent to the address above.'**
  String serverKeyOtherHostField(String host);

  /// Row shown with serverKeyOtherHostField or serverKeyUnknownHostField under the Server upload key field: one tap makes the saved key the key for the address above (the same server at a new IP address, domain or port; or the server a key saved without its server address is for). {host} is the host of the address above.
  ///
  /// In en, this message translates to:
  /// **'Use this key for {host}'**
  String serverKeyUseHere(String host);

  /// Line under the Server upload key field, in place of serverKeyOtherHostField, when the app keeps a key saved without its server address: one that version 1.7.0 (or 1.6.0 on iPhone) stored with no record of its server, found with no server address saved (the address was cleared, or the key typed before any address), or one an iPhone reinstall kept without the settings that said which server it was for. The field is empty, and nothing is sent with that key until the user taps serverKeyUseHere (shown under this line once the address above names a host; 'one' is a server address) or enters another key, which replaces it. serverKeyRemoveKept, under it, deletes the key.
  ///
  /// In en, this message translates to:
  /// **'Saved without its server address: not sent anywhere until you use it for one.'**
  String get serverKeyUnknownHostField;

  /// Row under serverKeyUnknownHostField (and under serverKeyUseHere when that row shows), in the Your own server settings: one tap deletes the upload key saved without its server address from this phone, so it is never used. Its field is empty, so clearing the field cannot remove it, and an iPhone keeps it in the Keychain even after the app is deleted. Nothing is sent. A destructive row (shown in red), like other delete rows.
  ///
  /// In en, this message translates to:
  /// **'Remove this key'**
  String get serverKeyRemoveKept;

  /// Settings line, like autoScanNeedsHttps: the automatic scan does not run because the server upload key was saved for another server address, so nothing could be sent.
  ///
  /// In en, this message translates to:
  /// **'Automatic logging is not running: your server upload key was saved for another server address, and Chopstats sends it only there. Fix it in AI Provider › Your own server.'**
  String get autoScanServerKeyOtherHost;

  /// Test This Provider, configuration stage: the server upload key was saved for another server address, so nothing is sent with it to the address now saved.
  ///
  /// In en, this message translates to:
  /// **'The upload key was saved for another server address, so it is not sent to this one.'**
  String get diagServerKeyOtherHost;

  /// Test This Provider: the fix line under diagServerKeyOtherHost.
  ///
  /// In en, this message translates to:
  /// **'In Settings › AI Provider › Your own server, paste this server\'s upload key, or use the saved key for it.'**
  String get diagFixServerKeyOtherHost;

  /// The action on the snackbar that says a photo was logged (outcomeSavedMsg) or that its leftovers were deducted (outcomeLeftoverMsg): a shared photo on Android, and on both phones a photo picked in the app whose screen was closed before the answer came. Also on the one that says a meal's day was changed (mealMovedToDay). Goes to that meal: any screen open over the app's tabs with nothing unsaved closes, then Today scrolls to the meal and briefly outlines it, or the meal's day opens in History when it was logged for another day. Offered only while the app can go there at once (no screen holding unsaved changes, no dialog or sheet open, nobody typing), and taken away when that stops.
  ///
  /// In en, this message translates to:
  /// **'View'**
  String get mealViewAction;

  /// Snackbar after a share into the app, once every shared file has been looked at, when some gave no photo and every one of those is an image of a type Chopstats does not read (AVIF, DNG and other RAW files, BMP). One line per share, after the lines for its photos, which are logged as usual; nothing was sent for the skipped files. count is how many files of that share were skipped. type is the file type as the file names give it, upper-case (AVIF), or up to three joined by '/' (AVIF/DNG); never a file name.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{One shared file was skipped} other{{count} shared files were skipped}}: Chopstats can\'t read {type} photos yet.'**
  String shareSkippedPhotoType(int count, String type);

  /// Like shareSkippedPhotoType, when every skipped file is a video (a share that mixes photos and videos). count is how many files of that share were skipped.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{One shared file was skipped} other{{count} shared files were skipped}}: Chopstats logs photos, not videos.'**
  String shareSkippedVideo(int count);

  /// Like shareSkippedPhotoType, when every skipped file is not a photo (a PDF, a document) or has a name that gives no photo type. count is how many files of that share were skipped; more than one can be of different kinds.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{One shared file was skipped: Chopstats can\'t read that kind of file.} other{{count} shared files were skipped: Chopstats can\'t read those kinds of files.}}'**
  String shareSkippedFileType(int count);

  /// Snackbar after a share into the app when every file of it that gave no photo was over 25 MB, the most a photo may be. count is how many. One line per share, after the lines for its photos.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{One shared file was skipped because it is over 25 MB.} other{{count} shared files were skipped because they are over 25 MB.}}'**
  String shareSkippedTooBig(int count);

  /// Snackbar after a share into the app when every file of it that gave no photo could not be read (empty, or the app sharing it would not hand it over). count is how many. One line per share, after the lines for its photos.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{One shared file was skipped because it could not be read.} other{{count} shared files were skipped because they could not be read.}}'**
  String shareSkippedUnreadable(int count);

  /// Like shareSkippedTooBig, when the files were skipped for more than one reason and being over 25 MB is the reason that covers the most files. count (2 or more) is how many files of that share were skipped; some (fewer than count) is how many of them were over 25 MB.
  ///
  /// In en, this message translates to:
  /// **'{count} shared files were skipped, {some, plural, =1{one of them because it is over 25 MB} other{{some} of them because they are over 25 MB}}.'**
  String shareSkippedSomeTooBig(int count, int some);

  /// Like shareSkippedUnreadable, when the files were skipped for more than one reason and not being readable is the reason that covers the most files. count (2 or more) is how many files of that share were skipped; some (fewer than count) is how many of them could not be read.
  ///
  /// In en, this message translates to:
  /// **'{count} shared files were skipped, {some, plural, =1{one of them because it could not be read} other{{some} of them because they could not be read}}.'**
  String shareSkippedSomeUnreadable(int count, int some);

  /// Like shareSkippedPhotoType, when the files were skipped for more than one reason and being an image of a type Chopstats does not read is the reason that covers the most files. count (2 or more) is how many files of that share were skipped; some (fewer than count) is how many of them are such images; type as in shareSkippedPhotoType.
  ///
  /// In en, this message translates to:
  /// **'{count} shared files were skipped, {some, plural, =1{one of them because Chopstats can\'t read {type} photos yet} other{{some} of them because Chopstats can\'t read {type} photos yet}}.'**
  String shareSkippedSomePhotoType(int count, int some, String type);

  /// Like shareSkippedVideo, when the files were skipped for more than one reason and being a video is the reason that covers the most files. count (2 or more) is how many files of that share were skipped; some (fewer than count) is how many of them are videos.
  ///
  /// In en, this message translates to:
  /// **'{count} shared files were skipped, {some, plural, =1{one of them a video} other{{some} of them videos}}: Chopstats logs photos, not videos.'**
  String shareSkippedSomeVideo(int count, int some);

  /// Like shareSkippedFileType, when the files were skipped for more than one reason and not being a photo (or having a name that gives no photo type) is the reason that covers the most files. count (2 or more) is how many files of that share were skipped; some (fewer than count) is how many of them are such files.
  ///
  /// In en, this message translates to:
  /// **'{count} shared files were skipped, {some, plural, =1{one of them because Chopstats can\'t read that kind of file} other{{some} of them because Chopstats can\'t read those kinds of files}}.'**
  String shareSkippedSomeFileType(int count, int some);

  /// Android: the title of the summary the app posts for its Logged meals cards once two or more of them show, which groups them in the notification shade (the cards' own title is mealCardAutoTitle). The shade draws the group from the cards themselves, under a header with the app's name, so this line did not show there (Android 15); it shows only where the summary itself is shown instead. No count: a card the user dismisses would make it wrong.
  ///
  /// In en, this message translates to:
  /// **'🍽️ Meals logged automatically'**
  String get mealGroupSummaryTitle;

  /// Android: the body of the Logged meals cards' group summary, under mealGroupSummaryTitle. A tap on the collapsed group opens the day of the group's newest card's meal, with nothing outlined: Today, or that day in History (for a group left in the notification shade past midnight, say), and clears the group's cards; a tap on one card of the expanded group still goes to its meal. It names no tab or day, since which one opens depends on the cards.
  ///
  /// In en, this message translates to:
  /// **'Tap to see them'**
  String get mealGroupSummaryBody;

  /// Edit meal (a stored meal only): the header of the section at the end of the form where the user tells the AI what was different about this meal. A semantics header.
  ///
  /// In en, this message translates to:
  /// **'Correct with a note'**
  String get mealNoteHeader;

  /// Edit meal: the label of the note field (mealNoteHeader's section). Short: an empty field rests it inside the box at full size, and at the largest accessibility text size on a 390 pt phone a longer one ('What was different?') was cut to an ellipsis. The question is in mealNoteHint.
  ///
  /// In en, this message translates to:
  /// **'Your note'**
  String get mealNoteLabel;

  /// Edit meal: the hint inside the note field (shown once the field is focused): the question the note answers, then two short examples, an amount and an added food. It wraps.
  ///
  /// In en, this message translates to:
  /// **'What was different? e.g. \"only half the rice\" or \"add a fried egg\"'**
  String get mealNoteHint;

  /// Edit meal: the line under the note field. {provider} is the current AI provider's short name (providerDisplayLabel). Must stay true to what core/meal_correction.dart composeMealCorrectionRequest sends: the note, the meal's description, foods and their four numbers, its totals, and the notes kept on this meal; no photo, no date or time, no other meal. The answer only fills the form.
  ///
  /// In en, this message translates to:
  /// **'Your note and this meal\'s description, foods, numbers and earlier notes go to {provider}. Nothing is saved until you tap Save.'**
  String mealNoteFooter(String provider);

  /// Edit meal: the button that sends the note (and the keyboard's send key). Named in mealNoteUnsentBody and aiConsentUpdateLeadMealNote.
  ///
  /// In en, this message translates to:
  /// **'Correct with AI'**
  String get mealNoteSend;

  /// Edit meal: shown with a spinner while the note is being answered; the form is read-only meanwhile. {provider} as in mealNoteFooter.
  ///
  /// In en, this message translates to:
  /// **'Asking {provider}…'**
  String mealNoteAsking(String provider);

  /// Edit meal: beside mealNoteAsking. Stops waiting for the answer (a late answer is ignored) and unlocks the form; nothing was written.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get mealNoteStop;

  /// Edit meal: the title of the card that lists what the AI's answer changed in the form. Nothing is written until the user taps Save.
  ///
  /// In en, this message translates to:
  /// **'Changed from your note — not saved yet'**
  String get mealNoteChangedTitle;

  /// Edit meal, the changes card: the note that was sent.
  ///
  /// In en, this message translates to:
  /// **'Your note: {note}'**
  String mealNoteYourNote(String note);

  /// Edit meal, the changes card: the meal's description before and after, shown only when it changed.
  ///
  /// In en, this message translates to:
  /// **'Meal: {before} → {after}'**
  String mealNoteDescChange(String before, String after);

  /// Edit meal, the changes card: the meal's total calories before and after (the form's totals follow its foods).
  ///
  /// In en, this message translates to:
  /// **'Total: {before} → {after} kcal'**
  String mealNoteTotalChange(String before, String after);

  /// Edit meal, the changes card: one macro total that moved, in grams. {macro} is macroProtein, macroCarbs or macroFat.
  ///
  /// In en, this message translates to:
  /// **'{macro}: {before} → {after} g'**
  String mealNoteMacroChange(String macro, String before, String after);

  /// Edit meal, the changes card: a food whose amount or numbers changed, under the same name.
  ///
  /// In en, this message translates to:
  /// **'{name}: {kcalBefore} → {kcalAfter} kcal'**
  String mealNoteItemChanged(String name, String kcalBefore, String kcalAfter);

  /// Edit meal, the changes card: a food the AI renamed (often with its new amount, 'Steamed rice (~100 g)') or replaced.
  ///
  /// In en, this message translates to:
  /// **'{before} → {after}: {kcalBefore} → {kcalAfter} kcal'**
  String mealNoteItemRenamed(
    String before,
    String after,
    String kcalBefore,
    String kcalAfter,
  );

  /// Edit meal, the changes card: a food the note added.
  ///
  /// In en, this message translates to:
  /// **'Added {name}, {kcal} kcal'**
  String mealNoteItemAdded(String name, String kcal);

  /// Edit meal, the changes card: a food the note said was not eaten.
  ///
  /// In en, this message translates to:
  /// **'Removed {name}, {kcal} kcal'**
  String mealNoteItemRemoved(String name, String kcal);

  /// Edit meal, the changes card: what a food saved with no name is called in mealNoteItemChanged, mealNoteItemRenamed (before the arrow) and mealNoteItemRemoved. {n} is its place in the meal, from 1.
  ///
  /// In en, this message translates to:
  /// **'Food {n}'**
  String mealNoteUnnamedFood(int n);

  /// Edit meal, the changes card: after six food lines, how many more foods changed (see the form).
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{and 1 more change} other{and {count} more changes}}'**
  String mealNoteMoreChanges(int count);

  /// Edit meal, the changes card: how many foods the note left as they were.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 other food unchanged} other{{count} other foods unchanged}}'**
  String mealNoteUnchangedCount(int count);

  /// Edit meal, the changes card: its last line, above Undo. The answer only filled the form.
  ///
  /// In en, this message translates to:
  /// **'Check the numbers above, then tap Save.'**
  String get mealNoteCheckThenSave;

  /// Edit meal, the changes card: the screen-reader label of its Undo button (assistUndo), which puts the form back as it was before the note and the note back in the field.
  ///
  /// In en, this message translates to:
  /// **'Undo the changes from your note'**
  String get mealNoteUndoLabel;

  /// Edit meal: the AI could not tell what the note means for this meal. {reply} is its question, shown as written. The note stays in the field.
  ///
  /// In en, this message translates to:
  /// **'Nothing changed yet. The AI asks: {reply}'**
  String mealNoteUnclear(String reply);

  /// Edit meal: the AI found nothing in the note to change in this meal (it is about something else, or the meal already shows it). {reply} is its sentence, shown as written.
  ///
  /// In en, this message translates to:
  /// **'Nothing changed. The AI says: {reply}'**
  String mealNoteNoChange(String reply);

  /// Edit meal: as mealNoteNoChange, when the AI gave no sentence.
  ///
  /// In en, this message translates to:
  /// **'The AI found nothing to change in this meal.'**
  String get mealNoteNoChangeBare;

  /// Edit meal: the AI's answer was not a usable correction of this meal (a wrong shape, or numbers outside the editor's limits). Nothing changed; the note stays.
  ///
  /// In en, this message translates to:
  /// **'❌ The AI\'s answer could not be used, so nothing changed. Try saying it another way.'**
  String get mealNoteUnusable;

  /// Edit meal: the AI's answer removed every food (or set a meal with only totals to 0 kcal). Nothing changed; deleting goes through Delete meal (editorDeleteTooltip), which asks first.
  ///
  /// In en, this message translates to:
  /// **'❌ The AI\'s answer would leave this meal empty, so nothing changed. To remove the meal, use Delete meal.'**
  String get mealNoteEmpties;

  /// Edit meal: the title of the question Save asks when the note field holds a note no answer put into the form: never sent, or sent and stopped, failed, answered unusably, or undone. It must not say the note was not sent: often it was.
  ///
  /// In en, this message translates to:
  /// **'Your note isn\'t in this meal yet'**
  String get mealNoteUnsentTitle;

  /// Edit meal: the body of mealNoteUnsentTitle. A Save never sends a note, and the note in the field is not kept.
  ///
  /// In en, this message translates to:
  /// **'Save keeps the numbers shown. To use your note, tap Correct with AI first.'**
  String get mealNoteUnsentBody;

  /// Edit meal: the button of mealNoteUnsentTitle that saves without the note (the other is discardChangesKeep).
  ///
  /// In en, this message translates to:
  /// **'Save anyway'**
  String get mealNoteUnsentSave;

  /// Edit meal: above the notes kept on this meal (sent with a correction and saved), oldest first, each with its date. A later correction sends them again as earlier notes, already applied.
  ///
  /// In en, this message translates to:
  /// **'Notes on this meal'**
  String get mealNoteSavedHeader;

  /// First paragraph (after aiConsentUpdateLead for a version-1 grant) of the aiConsentUpdateTitle dialog for a grant given before consent text version 3 (core/ai_consent.dart aiConsentMealNoteVersion): asked at the first note sent in Edit meal (ui/ai_consent.dart ensureMealNoteConsent), and in the app shell's question to a version-1 grant. Must stay true to mealNoteFooter and to aiConsentNotNow's label in both places: Not now sends no note. At launch Not now keeps the older grant (photos go on as before), so the line must not say that Not now sends nothing.
  ///
  /// In en, this message translates to:
  /// **'New: in Edit meal you can tell the AI what was different about a meal. Your note goes with that meal\'s description, foods and numbers and its earlier notes, and only when you tap Correct with AI or Estimate again. Not now sends no note.'**
  String get aiConsentUpdateLeadMealNote;

  /// Edit meal, an open item row: the tooltip and screen-reader label of its Remove button (a minus in a ring), naming the item as the form shows it, as editorItemShowMacros does. With no name yet, editorRemoveItemNth. It was one 'Remove item' in every row, so a Remove reached by touch did not say which food it takes out.
  ///
  /// In en, this message translates to:
  /// **'Remove {item}'**
  String editorRemoveItemNamed(String item);

  /// editorRemoveItemNamed for a row with no name yet. {n} is the row's position on screen, from 1, as in editorItemShowMacrosNth.
  ///
  /// In en, this message translates to:
  /// **'Remove item {n}'**
  String editorRemoveItemNth(int n);

  /// Edit meal, a number field of an item row: what a screen reader calls it (never drawn). {label} is the field's visible label (editorItemKcalLabel, or macroProteinShort / macroCarbsShort / macroFatShort with ' g'), kept first because Voice Control users say what they see. Then which number it is, {field} being calories, protein, carbs or fat (fat is the select's other case), and for which item, by its name as the form shows it. With no name yet, editorItemFieldNth.
  ///
  /// In en, this message translates to:
  /// **'{label}, {field, select, calories{calories} protein{protein} carbs{carbs} other{fat}} for {item}'**
  String editorItemFieldNamed(String label, String field, String item);

  /// Edit meal, under a food whose name was changed to another food's while its numbers were not: whose numbers they still are. {name} is the old name without its portion (Grilled chicken breast). Gone once a number is typed, the old name is put back or the AI's answer fills the row.
  ///
  /// In en, this message translates to:
  /// **'Still the numbers for {name}.'**
  String editorOldNumbers(String name);

  /// Edit meal, the button under editorOldNumbers: asks the AI for the numbers of the food the row now names, by the path of a note (mealNoteSend), with editorRenamedNote as the note. A screen reader hears the new name after it. Named in aiConsentUpdateLeadMealNote.
  ///
  /// In en, this message translates to:
  /// **'Estimate again'**
  String get editorEstimateAgain;

  /// Edit meal, under a food added by hand with a name and no number: what Save would store for it. Under it, on a stored meal, the button mealNoteSend asks the AI for its numbers. Gone once a number is typed.
  ///
  /// In en, this message translates to:
  /// **'No numbers yet: counts as 0 kcal.'**
  String get editorNoNumbers;

  /// The note the button under editorNoNumbers sends to the AI, also kept with the meal and shown on the changes card, as editorRenamedNote. {food} is the name as typed, with its portion if it has one.
  ///
  /// In en, this message translates to:
  /// **'{food} was added by hand and has no numbers yet. Estimate it and leave the rest as it is.'**
  String editorAddedNote(String food);

  /// Edit meal, where a food stood that Remove (editorRemoveItemNamed) took out, with the button assistUndo beside it. {item} is its name without its portion. Not saved yet.
  ///
  /// In en, this message translates to:
  /// **'Removed {item}'**
  String editorItemRemoved(String item);

  /// editorItemRemoved for a food with no name. {n} is the place it had, from 1.
  ///
  /// In en, this message translates to:
  /// **'Removed item {n}'**
  String editorItemRemovedNth(int n);

  /// Edit meal, an open item row: what a screen reader calls the buttons ×½ ×¾ ×1 ×1½ ×2 under the Portion field (never drawn). Each writes that multiple of the amount the food was logged with into the field.
  ///
  /// In en, this message translates to:
  /// **'Portion, {times, select, half{half} threeQuarters{three quarters} same{as logged} oneAndHalf{one and a half times} other{double}}'**
  String editorPortionTimes(String times);

  /// The note editorEstimateAgain sends to the AI, also kept with the meal like a note the user typed and shown on the changes card (mealNoteYourNote). {before} is the food's old name (Grilled chicken breast), {after} the name typed over it, with its portion (Roast duck (~140 g)).
  ///
  /// In en, this message translates to:
  /// **'{before} was actually {after}'**
  String editorRenamedNote(String before, String after);

  /// Edit meal, an item row's Portion field: what a screen reader calls it (never drawn). It starts with the field's visible label (editorPortionLabel), because Voice Control users say what they see, then says for which item, by its name as the form shows it, as editorItemFieldNamed does. With no name yet, editorItemFieldPortion.
  ///
  /// In en, this message translates to:
  /// **'Portion for {item}'**
  String editorPortionNamed(String item);

  /// editorItemFieldNamed for a row with no name yet. {n} is the row's position on screen, from 1.
  ///
  /// In en, this message translates to:
  /// **'{label}, {field, select, calories{calories} protein{protein} carbs{carbs} other{fat}} for item {n}'**
  String editorItemFieldNth(String label, String field, int n);

  /// A photo was not analyzed because the user's own server refused their dietary profile as longer than it accepts (HTTP 413 profile_too_large). The same profile is refused for every photo until it is shortened in Settings › Dietary Profile. English must stay word for word ServerAnalyzer's own line, which the pipeline's message carries.
  ///
  /// In en, this message translates to:
  /// **'Your dietary profile is too long for your server: shorten it in Settings › Dietary Profile, then retry the photo.'**
  String get errProfileTooLong;

  /// The Settings footer line and the background run's notice while the automatic scan is paused because the user's own server refused their dietary profile as too long (r171 C22). A photo added by hand whose analysis succeeds lifts the pause. Test This Provider is not offered: its key check never sends the profile (only its photo stage does), so a passing key check proves nothing about it.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: your dietary profile is too long for your server. Photos are kept — after shortening it in Settings › Dietary Profile, add one photo via Log › From recent photos to resume now (next try: {time}).'**
  String autoScanPausedProfile(String time);

  /// The Settings footer line and the background run's notice while the automatic scan is paused because the user's own server refused the selected model for good (the Claude plan needs usage credits for it: the server's 503 claude_unavailable with retry false, r4contract-1). autoScanPausedModelMissing is the line for a model the AI provider does not have. Choosing another model, plan or provider in AI Provider lifts the pause, as does a photo added by hand whose analysis succeeds. Test This Provider is not offered: the own server's key check never runs the model.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: the selected model cannot be used. Photos are kept — choosing another model in AI Provider resumes it now (next try: {time}).'**
  String autoScanPausedModel(String time);

  /// Settings › AI Provider › Your own server: the line under the address field, and the snackbar of Connect Claude or a plan pick, for an edit the field refuses, which is not saved (core/server_transport.dart serverAddressFieldRefuses: a path naming the API such as /api or /api/auth_check — the docs' curl URL pasted —, a query ?…, a fragment #…, or an address that does not parse, e.g. a letter O in the port). The app appends /api/… itself. Shown too under such an address saved before. The example is the field's hint text, not translated.
  ///
  /// In en, this message translates to:
  /// **'Enter just the server\'s address, like https://your.server, with nothing after it such as /api'**
  String get serverAddressInvalidField;

  /// Settings › AI Provider › Your own server › Connect Claude: the snackbar when no answer came back (no connection, a dropped one, or no answer in time). Not for a server that answered with an error (connectServerAnswered).
  ///
  /// In en, this message translates to:
  /// **'Could not reach your server. Check its address and that it is running.'**
  String get connectUnreachable;

  /// Settings › AI Provider › Your own server › Connect Claude: the snackbar when the server answered with nothing to go on: an error page (a crash, or the proxy in front of a stopped server), or a server too old for Connect Claude. {status} is the HTTP status, e.g. 502.
  ///
  /// In en, this message translates to:
  /// **'Your server\'s answer could not be used (HTTP {status}). Check that it is running and up to date.'**
  String connectServerAnswered(String status);

  /// Settings › AI Provider › Your own server › Connect Claude: the snackbar when the server refused the upload key (its own 401).
  ///
  /// In en, this message translates to:
  /// **'Your server did not accept the upload key. Check it above, or copy it again from your server\'s setup.'**
  String get connectKeyRejected;

  /// Settings › AI Provider › Your own server › Connect Claude: the snackbar when the server has no Claude CLI to sign in with (claude_cli_missing).
  ///
  /// In en, this message translates to:
  /// **'The Claude command-line tool is not installed on your server. Install it there, then try again.'**
  String get connectCliMissing;

  /// Settings › AI Provider › Your own server › Connect Claude: the snackbar when the sign-in the code was for is over: it expired, a newer one replaced it, or none is in progress. 'Connect Claude' is the button's label (connectClaude).
  ///
  /// In en, this message translates to:
  /// **'This sign-in expired or was replaced by a newer one. Tap Connect Claude to start again.'**
  String get connectExpired;

  /// Settings › AI Provider › Your own server › Connect Claude: the snackbar when the pasted code was refused. Each sign-in takes one code, so the user starts again. 'Connect Claude' is the button's label (connectClaude).
  ///
  /// In en, this message translates to:
  /// **'The code was not accepted. Tap Connect Claude to sign in again, and paste the whole code.'**
  String get connectCodeRejected;

  /// Settings › AI Provider › Your own server › Connect Claude: the snackbar when the sign-in address the server sent is not an https address of Anthropic (claude.ai, claude.com, anthropic.com). Nothing was opened, and no code is asked for.
  ///
  /// In en, this message translates to:
  /// **'Your server sent a sign-in address that is not Anthropic\'s, so it was not opened.'**
  String get connectNotAnthropic;

  /// Settings › AI Provider › Your own server › Connect Claude: the snackbar when the server's https certificate failed verification (expired, or not from an authority the phone trusts). Nothing was sent.
  ///
  /// In en, this message translates to:
  /// **'Your server\'s https certificate could not be verified. Check the server\'s https setup.'**
  String get connectCertificateFailed;

  /// Settings › AI Provider › Your own server › Connect Claude: the snackbar when the server gave a reason the app has no line for. {reason} is the server's own words, in English.
  ///
  /// In en, this message translates to:
  /// **'Could not connect Claude. Your server said: {reason}'**
  String connectFailedReason(String reason);

  /// Test AI provider page (Settings › AI Provider › Test AI provider), own server: the fix under errBadServerAddress when the saved server address is the problem, not the key: no request can be built on it (a query ?…, a fragment #…, or it does not parse), or the server answered 404 (an address with /api after it, saved by an older app, or another web server there). 'AI Provider' and 'Your own server' are the Settings row and page names; the example is the address field's hint text, not translated.
  ///
  /// In en, this message translates to:
  /// **'In Settings › AI Provider › Your own server, enter just the server\'s address, like https://your.server, then re-run.'**
  String get diagFixServerAddress;

  /// Test AI provider page, own server, Authentication stage (a warning; the checks go on): the server's key check reached no verdict on the upload key — the proxy in front of a stopped server answered an error (502), no answer came in time, the connection dropped, the https handshake failed, or a Wi-Fi sign-in page answered. Must not say the key works or that anything is rate-limited: nobody checked. Shown with diagFixServerUnreachable and the evidence in English below.
  ///
  /// In en, this message translates to:
  /// **'The upload key could not be checked: no usable answer came from your server.'**
  String get diagServerKeyNotChecked;

  /// My usual foods, the more button (⋯) at the end of a row, whose menu holds usualHide: its tooltip and screen-reader label, naming the row's meal as the row shows it, as editorRemoveItemNamed does. It was the same 'More actions' on every row, so a ⋯ reached by touch, or in a screen reader's list of buttons, did not say which meal it acts on.
  ///
  /// In en, this message translates to:
  /// **'More actions for {name}'**
  String usualMoreActionsNamed(String name);

  /// The hidden foods sheet (usualHiddenRow): what a screen reader calls a meal's Show again button, naming the meal as the sheet shows it. The button still draws usualUnhide, kept first here because Voice Control users say what they see. Every meal's button was the same 'Show again'.
  ///
  /// In en, this message translates to:
  /// **'Show again: {name}'**
  String usualUnhideNamed(String name);

  /// Settings › Photos footer while Watch Camera Roll is on (and the snackbar when it is turned on), like autoScanNeedsHttps: the own server's saved address is one no request can be built on (a query ?…, a fragment #…, or it does not parse, e.g. a letter O in the port; AppSettings.autoAnalysisBadAddress), so the automatic scan does not run at all (no photo is read). The address field refuses such an address; this is for one saved before. A photo added by hand is still tried and gets errBadServerAddress. 'AI Provider' and 'Your own server' are the Settings row and page names; the example is the address field's hint text, not translated.
  ///
  /// In en, this message translates to:
  /// **'Automatic logging is not running: your server address is not a valid web address, and Chopstats sends nothing to it. Enter just the server\'s address, like https://your.server, in AI Provider › Your own server.'**
  String get autoScanBadServerAddress;

  /// Test AI provider › Recent background scans: how a run ended when the own server's saved address is one no request can be built on (a query ?…, a fragment #…, or it does not parse; AppSettings.autoAnalysisBadAddress), like diagBgStopNeedsHttps: nothing was read or sent. Settings says the same with autoScanBadServerAddress.
  ///
  /// In en, this message translates to:
  /// **'Not run: the server address is not a valid web address.'**
  String get diagBgStopBadAddress;

  /// Edit meal: the tooltip and screen-reader label of the button beside a note kept on this meal, naming the note by how it starts, as editorRemoveItemNamed names an item's Remove. {start} is the note as written, up to about 24 characters, cut where a word ends (Chinese between two characters), with no ellipsis; further into the note where two notes kept on the meal would start the same. It was one 'Remove this note' beside every note, so a screen reader or Voice Control could not tell them apart (C33). Removing is an unsaved change: Save removes it from the meal, and the meal's numbers stay as they are.
  ///
  /// In en, this message translates to:
  /// **'Remove note: {start}'**
  String mealNoteRemoveNamed(String start);

  /// Source card line under a restaurant suggestion whose covered items publish only a calorie range, no single value: 'Use published numbers' is not offered, since there is nothing to use as is. Shown in place of the reason's own line. Never picks or averages a number from the range.
  ///
  /// In en, this message translates to:
  /// **'Published as a range, not one number, so there is nothing to use as is. You can type the calories yourself.'**
  String get assistWhyRange;

  /// Meal editor snackbar when 'Use published numbers' wrote nothing (the stored meal's suggestion could not be used, or the write failed). The form then shows the meal as stored.
  ///
  /// In en, this message translates to:
  /// **'These published numbers can\'t be used on this meal, so nothing was changed.'**
  String get assistAcceptNothing;

  /// Source card line under a restaurant suggestion on a meal whose leftovers were deducted after the suggestion (the Leftovers flow): the published numbers are one whole serving and would wipe the deduction, so 'Use published numbers' is not offered. Shown in place of the reason's or the range's line. Wrong restaurant and Not from a restaurant stay. Also the meal editor's snackbar when 'Look up restaurant nutrition' is tapped on such a meal, and nothing is looked up.
  ///
  /// In en, this message translates to:
  /// **'Leftovers were deducted from this meal — the published number is one whole serving, so it can\'t be used here.'**
  String get assistWhyLeftover;

  /// In the two places of assistWhyLeftover, for a meal the user set their own share of ('I ate ½' under Quick check, mealCheckAte): no leftovers were deducted, and choosing All again (mealCheckAteAll) lets the published number be used.
  ///
  /// In en, this message translates to:
  /// **'You said you ate part of this meal — the published number is one whole serving, so it can only be used on the whole meal.'**
  String get assistWhyShare;

  /// A photo was not analyzed (added, shared, retried in Photo Coverage or scanned automatically), or Connect Claude did not start, because the saved server upload key holds a character no request can carry (a zero-width space picked up by a copy, an accented letter, a control character): nothing was sent, and the photo is kept. Says to copy the key again (Settings › AI Provider › Your own server). Also the {reason} of outcomeShareFixAddressMsg for a shared photo.
  ///
  /// In en, this message translates to:
  /// **'The upload key in Settings has a character that can\'t be sent — copy the key again.'**
  String get errServerKeyUnsendable;

  /// Short reason inside parentheses, like reasonServerKeyOtherHost: the saved server upload key holds a character no request can carry, so nothing was sent.
  ///
  /// In en, this message translates to:
  /// **'the upload key has a character that can\'t be sent'**
  String get reasonServerKeyUnsendable;

  /// Fix or delete a meal: the reply when the meal a correction was for changed (an Edit meal save, a leftover deduction, another fix) while the request was out. The correction is not applied: the AI built it from the meal as it was before. Nothing about the meal is changed by this reply. A meal deleted meanwhile has its own line, nlCorrectionMealDeleted.
  ///
  /// In en, this message translates to:
  /// **'❌ That meal changed while I was working on your fix, so I left it as it is. Please send the fix again.'**
  String get nlCorrectionMealChanged;

  /// Fix or delete a meal: the reply when the meal a correction was for was deleted while the request was out. Nothing is changed. Must not ask the user to send the fix again: the meal it was for is gone, and the same words could now fix another day's meal of the same name.
  ///
  /// In en, this message translates to:
  /// **'❌ That meal was deleted while I was working on your fix, so nothing was changed.'**
  String get nlCorrectionMealDeleted;

  /// A photo was not analyzed because the https certificate of the user's own server failed verification: it expired, it is not from an authority the phone trusts (a server's own local CA), it names another host, or the phone's date is wrong. Nothing was analyzed; the photo is kept and the automatic scan tries it again. Shown where errNetwork was shown for it before.
  ///
  /// In en, this message translates to:
  /// **'Your server\'s https certificate could not be verified: it may have expired or not be from an authority the phone trusts, or the phone\'s date may be wrong. The photo is kept and retried later.'**
  String get errServerCertificate;

  /// A photo was not analyzed because what answered at the own server's https:// address does not speak https at all: the address leads to the server's plain http port (such as :5000), or a Wi-Fi sign-in page answered in plain text. Nothing was analyzed; the photo is kept and the automatic scan tries it again. Shown where errNetwork was shown for it before.
  ///
  /// In en, this message translates to:
  /// **'No https answer came from your server: the address may lead to its http port, or a Wi-Fi sign-in page may be answering. The photo is kept and retried later.'**
  String get errServerNotHttps;

  /// Short reason inside parentheses, like reasonNetwork: the own server's https certificate failed verification (errServerCertificate), so the photo was not analyzed this time.
  ///
  /// In en, this message translates to:
  /// **'the server\'s https certificate could not be verified'**
  String get reasonServerCertificate;

  /// Short reason inside parentheses, like reasonNetwork: what answered at the own server's https:// address does not speak https (errServerNotHttps: its http port, or a Wi-Fi sign-in page), so the photo was not analyzed this time.
  ///
  /// In en, this message translates to:
  /// **'no https answer came from the server'**
  String get reasonServerNotHttps;

  /// Short reason inside parentheses, like reasonNoServerKey: the own server's address IS saved, but no request can be built on it (it does not parse, or carries a query or a fragment), or the server answered 404 there (errBadServerAddress). Must not say that the address is missing.
  ///
  /// In en, this message translates to:
  /// **'the server address is not a valid web address'**
  String get reasonBadServerAddress;

  /// Test AI provider page (Settings › AI Provider › Test AI provider), own server, Endpoint reachability stage (a failure; the checks stop): the server answered, but its https certificate failed verification (expired, not from an authority the phone trusts, for another host, or the phone's date is wrong). Must not say the server could not be reached. Shown with diagFixServerCertificate and the evidence in English below.
  ///
  /// In en, this message translates to:
  /// **'Your server\'s https certificate could not be verified.'**
  String get diagServerCertificate;

  /// Test AI provider page, own server: the fix under diagServerCertificate. The certificate is fixed on the server (renewed, or one from a public authority); a phone whose date is wrong fails every certificate check, so the phone's date and time are named too.
  ///
  /// In en, this message translates to:
  /// **'Check the https certificate on your server (it may have expired, or not be from an authority the phone trusts), and that the phone\'s date and time are right.'**
  String get diagFixServerCertificate;

  /// Test AI provider page (Settings › AI Provider › Test AI provider), own server, Endpoint reachability stage (a failure; the checks stop): something answered at the saved https:// address, but not in https: the address leads to the server's plain http port (such as :5000), or a Wi-Fi sign-in page answered in plain text. The same failure as errServerNotHttps on a photo. Must not say the server could not be reached. Shown with diagFixServerNotHttps and the evidence in English below.
  ///
  /// In en, this message translates to:
  /// **'No https answer came from your server.'**
  String get diagServerNotHttps;

  /// Test AI provider page, own server: the fix under diagServerNotHttps. The address is corrected in the Settings page named ('AI Provider' and 'Your own server' are the Settings row and page names); ':5000' is the server's usual plain http port, not translated. A Wi-Fi that wants a sign-in answers in plain text, so signing in is the other fix.
  ///
  /// In en, this message translates to:
  /// **'In Settings › AI Provider › Your own server, check that the address leads to the server\'s https port, not its http port (such as :5000), and sign in to the Wi-Fi if it asks you to. Then re-run.'**
  String get diagFixServerNotHttps;

  /// The add flow's dialog title for a leftover photo of a meal already cut that put calories back (more was eaten since) or changed nothing; outcomeLeftoverApplied for a cut (h1212 r2reports-1).
  ///
  /// In en, this message translates to:
  /// **'Leftovers updated'**
  String get outcomeLeftoverUpdated;

  /// outcomeLeftoverMsg for a leftover photo of a meal already cut that put calories back or changed nothing: the snackbar and the add flow's dialog. {summary} is outcomeLeftoverRiseSummary or outcomeLeftoverSameSummary. English must stay word for word the pipeline's message.
  ///
  /// In en, this message translates to:
  /// **'Leftovers updated: {summary}'**
  String outcomeLeftoverUpdatedMsg(String summary);

  /// The {summary} of outcomeLeftoverUpdatedMsg, and a Logged meals card's body, when a later photo of a meal already cut shows more eaten since: the meal, the calories put back and its new total.
  ///
  /// In en, this message translates to:
  /// **'{name} — +{delta} kcal, now ~{total} kcal'**
  String outcomeLeftoverRiseSummary(String name, String delta, String total);

  /// The {summary} of outcomeLeftoverUpdatedMsg, and a Logged meals card's body, when a later photo of a meal already cut changed nothing: the meal and its total.
  ///
  /// In en, this message translates to:
  /// **'{name} — no change, still ~{total} kcal'**
  String outcomeLeftoverSameSummary(String name, String total);

  /// The Leftovers screen's confirm line when a photo of a meal already cut shows more eaten since (leftoverResultLine for a cut). {pct} is the share of the original meal eaten, {was} the total the chosen meal's row shows, {now} the total after Save.
  ///
  /// In en, this message translates to:
  /// **'Eaten ~{pct}% — this meal goes from {was} to {now} kcal.'**
  String leftoverResultLineRise(String pct, String was, String now);

  /// The Leftovers screen's confirm line when a photo of a meal already cut changes nothing. {pct} is the share of the original meal eaten, {now} the meal's total.
  ///
  /// In en, this message translates to:
  /// **'Eaten ~{pct}% — no change, this meal stays at {now} kcal.'**
  String leftoverResultLineSame(String pct, String now);

  /// The Leftovers screen's confirm title when the photo puts calories back on a meal already cut (more eaten since) or changes nothing; leftoverResultTitle for a cut (h1212 r2reports-1).
  ///
  /// In en, this message translates to:
  /// **'Update leftovers?'**
  String get leftoverUpdateTitle;

  /// The Leftovers screen's snackbar after Save when the change written put calories back on a meal already cut or changed nothing; leftoverApplied for a cut.
  ///
  /// In en, this message translates to:
  /// **'Leftovers updated.'**
  String get leftoverUpdated;

  /// A Logged meals card's title for a leftover photo of a meal already cut that put calories back or changed nothing (its body is outcomeLeftoverRiseSummary or outcomeLeftoverSameSummary); mealCardLeftoverTitle for a cut.
  ///
  /// In en, this message translates to:
  /// **'🍽️ Leftovers updated'**
  String get mealCardLeftoverUpdatedTitle;

  /// The add flow's snackbar after the leftover undo (outcomeUndoLeftover) took back a leftover update that had put calories back or changed nothing, so the meal's total went down or stayed; outcomeUndoLeftoverDone when the undo put calories back.
  ///
  /// In en, this message translates to:
  /// **'Update undone — the earlier meal is back as it was.'**
  String get outcomeUndoLeftoverUpdateDone;

  /// Test AI provider › Configuration: the saved API key holds a character no request can carry (a zero-width or no-break space copied from a web page, an accented letter, an emoji, a tab or a line break inside it). The app sends nothing with such a key, so the check stops here; photos and the chat say it in short (errKeyUnsendable). Followed by diagFixRecopyKeyFrom.
  ///
  /// In en, this message translates to:
  /// **'The saved key has a character that can\'t be sent (an invisible space or a letter picked up by a copy, perhaps), so nothing was sent with it.'**
  String get diagKeyUnsendable;

  /// Test AI provider: the fix under diagKeyUnsendable, worded like diagFixPasteKey. {site} is where the provider's keys are made, as the Settings key field's footer names it (for example platform.openai.com/api-keys); it is never translated.
  ///
  /// In en, this message translates to:
  /// **'Copy the key again from {site}, paste it in Settings, then re-run.'**
  String diagFixRecopyKeyFrom(String site);

  /// A photo whose intake failed on the phone itself (outcome_text.dart, intakeFailedReason): the meal's write, the reservation or the duplicate check threw (a full disk, a locked database). The add flow's dialog under outcomeFailed, Photo Coverage's stop line (covStoppedBecause, covStoppedLast) and the snackbar for a photo that failed for good (outcomeFailedFinalMsg, outcomeFailedKeptMsgPlay). It replaces the exception's raw text, which named the SQL statement and the meal's values (round 3, r3l10n-1). Paired with reasonPhotoNotSaved, the same in the lines that ask for the photo again.
  ///
  /// In en, this message translates to:
  /// **'Chopstats couldn\'t save this photo\'s meal on this phone.'**
  String get errPhotoNotSaved;

  /// The short why of errPhotoNotSaved, inside the parentheses of outcomeRetryLaterMsg, outcomeShareRetryMsg and outcomePickRetryMsg: a photo released because its reservation or the duplicate check failed on the phone (a full disk, a locked database), asked for again. Lower case, no full stop, like the other reason* lines.
  ///
  /// In en, this message translates to:
  /// **'it couldn\'t be saved on this phone'**
  String get reasonPhotoNotSaved;

  /// Edit meal's error card and snackbar when Correct with AI (mealNoteSend) found that the meal changed since the form was loaded (editorSaveConflict, typed over a newer meal) and reading the newer meal then failed (a database error): nothing was sent, the note stays in its field and the form still shows the older meal. Sending again shows the newer meal. Used there instead of editorSaveFailed, as Save was never tapped (the raw error goes to the debug log only, its type).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the updated meal, so your note wasn\'t sent. Try again.'**
  String get mealNoteReloadFailed;

  /// Added to the consent dialog for OpenRouter whatever the model (core/ai_consent.dart aiRoutesMaybeInMainlandChina; sweep C14): OpenRouter hands a request to one of the services that host the model picked, and for a DeepSeek or Qwen model that can be DeepSeek's or Alibaba Cloud's own, in mainland China. Hedged ('may'): most requests go elsewhere, and the model can change without a new question. The company names are aiConsentCompany's. A processing-location disclosure like aiConsentChinaNote, which R-F11 keeps in English.
  ///
  /// In en, this message translates to:
  /// **'Depending on the model you pick, OpenRouter may pass it to a company that processes it on servers in mainland China, such as DeepSeek or Alibaba Cloud (Qwen).'**
  String get aiConsentRelayChinaNote;

  /// Restaurant nutrition consent sheet bullet for an OpenRouter key, right after restaurantConsentSent / restaurantConsentSentAndroid, whatever the model (ui/widgets/restaurant_consent_sheet.dart restaurantConsentBullets; review of sweep C14): an OpenRouter lookup is answered by the model picked in Settings (openrouter_lookup_client.dart), and for a DeepSeek or Qwen model OpenRouter can hand it to DeepSeek's or Alibaba Cloud's own service, in mainland China. Hedged ('may') like aiConsentRelayChinaNote, the photo consent's line: the model can change without a new question. A processing-location disclosure, which R-F11 keeps in English.
  ///
  /// In en, this message translates to:
  /// **'Depending on the model you pick, OpenRouter may pass your lookups to a company that processes them on servers in mainland China, such as DeepSeek or Alibaba Cloud (Qwen).'**
  String get restaurantConsentRelayChinaNote;

  /// The user's own server is missing something it needs before it can run any analysis on the plan picked (the reason of its 503 without a retry, or the readiness its key check lists; core/server_transport.dart serverSetupGap). Shown as a photo's failure line, as the red result of the key stage in Test AI provider, and in the chat after an X. The fix is on the server. gap: off, cli or npx; anything else is a key that is not set there, named in setting (GLM_PLAN_KEY).
  ///
  /// In en, this message translates to:
  /// **'Your server cannot run its AI: {gap, select, off{AI analysis is switched off on it} cli{it has no claude command} npx{it has no npx command (part of Node.js)} other{{setting} is not set on it}}.'**
  String errServerNotReady(String gap, String setting);

  /// The Settings footer line and the background run's notice while the automatic scan is paused because the user's own server cannot run its AI at all (errServerNotReady says what is missing). A photo added by hand whose analysis succeeds resumes it too.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: your server cannot run its AI. Photos are kept — once that is fixed on the server, a passing Test This Provider resumes it now (next try: {time}).'**
  String autoScanPausedServer(String time);

  /// The Settings footer line while the automatic scan leaves its photos waiting for some minutes, after the AI service could not take a few of them in a row (a rate limit, no connection, a busy server). Also there while Gemini's daily limit pauses the scan (reasonQuotaPaused; Today says that with todayScanPausedLimit). reason is one of the short reason* lines Today's row shows for the same photos; time is like Today 9:30 PM.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is waiting ({reason}). Photos are kept; next try: {time}.'**
  String autoScanWaiting(String reason, String time);

  /// Title of the card that asks what a photo cannot show: how much of the meal was eaten, how much oil and sauce went in, how sweet the drink was (ui/widgets/meal_check_panel.dart). Each answer changes the meal's numbers at once, on the phone; no AI is asked.
  ///
  /// In en, this message translates to:
  /// **'Quick check'**
  String get mealCheckTitle;

  /// The one line under mealCheckTitle: why it asks, and what a tap does. It promises no accuracy.
  ///
  /// In en, this message translates to:
  /// **'A photo can\'t show these. One tap fixes the numbers.'**
  String get mealCheckHint;

  /// Quick check: the label of the first row. Its segments are ¼, ⅓, ½, ¾ (drawn as they are in both languages) and mealCheckAteAll. Read aloud before the answer: 'I ate, half' (mealCheckShareSpoken).
  ///
  /// In en, this message translates to:
  /// **'I ate'**
  String get mealCheckAte;

  /// Quick check: the last segment of the mealCheckAte row, the whole meal. It stands in a fifth of a phone's width: one short word.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get mealCheckAteAll;

  /// A share of the meal in words, where a screen reader would meet the sign: ¼, ⅓, ½, ¾ or mealCheckAteAll. It follows mealCheckAte ('I ate, half').
  ///
  /// In en, this message translates to:
  /// **'{share, select, quarter{a quarter} third{a third} half{half} threeQuarters{three quarters} other{all}}'**
  String mealCheckShareSpoken(String share);

  /// Quick check: the label of the second row, the oil, butter, dressing, dips and mayonnaise the AI counted in the foods. Its segments are mealCheckOilNone, mealCheckOilLight, mealCheckOilNormal and mealCheckOilHeavy; mealCheckCounted says the amount.
  ///
  /// In en, this message translates to:
  /// **'Oil & sauces'**
  String get mealCheckOil;

  /// Quick check, a segment of the mealCheckOil row: no oil or sauce went in. It stands in a fifth of a phone's width: one short word.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get mealCheckOilNone;

  /// Quick check, a segment of the mealCheckOil row: half of what the AI counted. One short word.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get mealCheckOilLight;

  /// Quick check, a segment of the mealCheckOil row: the amount the AI counted, in use until another is tapped. One short word.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get mealCheckOilNormal;

  /// Quick check, a segment of the mealCheckOil row: half as much again as the AI counted. One short word.
  ///
  /// In en, this message translates to:
  /// **'Heavy'**
  String get mealCheckOilHeavy;

  /// Quick check: the label of the third row, the sugar stirred into a drink made to order. Its segments are mealCheckSugarNone, 30%, 50%, 70% (drawn as they are in both languages) and mealCheckSugarFull, as such drinks are ordered in China.
  ///
  /// In en, this message translates to:
  /// **'Sugar in the drink'**
  String get mealCheckSugar;

  /// Quick check, a segment of the mealCheckSugar row: no sugar was added. It stands in a fifth of a phone's width: one short word.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get mealCheckSugarNone;

  /// Quick check, a segment of the mealCheckSugar row: the shop's usual sweetness, as the AI counted it, in use until another is tapped. One short word.
  ///
  /// In en, this message translates to:
  /// **'Full'**
  String get mealCheckSugarFull;

  /// Quick check, under the label of the oil row or the sugar row: how much of it the meal's numbers hold for the answers in use. {grams} is a whole number, {kcal} the calories of that amount.
  ///
  /// In en, this message translates to:
  /// **'About {grams} g counted, {kcal} kcal'**
  String mealCheckCounted(String grams, String kcal);

  /// Today: the chip on the one meal most worth a question, when that question is mealCheckOil. A tap opens Quick check. {grams} is what the AI counted.
  ///
  /// In en, this message translates to:
  /// **'Check the oil & sauces (~{grams} g)'**
  String mealCheckChipOil(String grams);

  /// As mealCheckChipOil, when the question is mealCheckSugar.
  ///
  /// In en, this message translates to:
  /// **'Check the sugar (~{grams} g)'**
  String mealCheckChipSugar(String grams);

  /// As mealCheckChipOil, when the photo shows food for several people and the question is mealCheckAte.
  ///
  /// In en, this message translates to:
  /// **'Shared dish? Set your share'**
  String get mealCheckChipShare;

  /// A meal card's chip when the user said they ate a part of the meal: {share} is ¼, ⅓, ½ or ¾ (read aloud with mealCheckShareSpoken). The numbers on the card are that part's. In Edit meal, the same of one food, under its portion; after a leftovers photo it follows leftoverApplied, with {share} an estimate such as ~60%.
  ///
  /// In en, this message translates to:
  /// **'Ate {share}'**
  String mealCardAte(String share);

  /// The sheet after a photo, a food's second line, when only a part of it was eaten: the amount that was served, then the part its calories are for. {share} is ¼, ⅓, ½ or ¾ as in mealCardAte (read aloud with mealCheckShareSpoken), or an estimate such as ~60% after a leftovers photo.
  ///
  /// In en, this message translates to:
  /// **'{portion}, ate {share}'**
  String foodPortionAte(String portion, String share);

  /// foodPortionAte on one line with the food's name: the food's line on a meal card and in the picture of the day, before its calories (mealItemLine).
  ///
  /// In en, this message translates to:
  /// **'{food} ({portion}, ate {share})'**
  String foodNamePortionAte(String food, String portion, String share);

  /// foodNamePortionAte for a food whose name states no amount.
  ///
  /// In en, this message translates to:
  /// **'{food} (ate {share})'**
  String foodNameAte(String food, String share);

  /// The edition for mainland China (core/mainland_edition.dart): settingsWelcomeBody with nothing to choose, as Qwen (Alibaba Cloud) is its only AI service. Names no other AI service.
  ///
  /// In en, this message translates to:
  /// **'Chopstats uses Qwen to read food photos. Create an API key in Alibaba Cloud Model Studio, paste it (it saves as you type), then tap Test This Provider.\nThen turn on Watch Camera Roll and new food photos log themselves.'**
  String get settingsWelcomeBodyMainland;

  /// The edition for mainland China: apiProviderFooter, and connectionTypeFooter one page up, as it has no server of the user's own. Names no company but Alibaba Cloud.
  ///
  /// In en, this message translates to:
  /// **'The key is stored on this phone. Alibaba Cloud charges by use, with a free amount for new accounts.'**
  String get apiProviderFooterMainland;

  /// The edition for mainland China: watcherDisclosureBody without what holds for another company's free tier only.
  ///
  /// In en, this message translates to:
  /// **'While Watch Camera Roll is on, every new photo in your library, plus the photos from the last {days, plural, =1{day} other{{days} days}}, is sent to {provider} — including ones that are not food — so it can tell whether it is a meal. Each photo is one AI request: it uses your free amount first, if you have one, and is charged by use after that. You can turn this off any time.'**
  String watcherDisclosureBodyMainland(String provider, int days);

  /// The edition for mainland China: backgroundScanIosHint without the user's own server, which it does not offer.
  ///
  /// In en, this message translates to:
  /// **'iPhone does not let Chopstats start when you take a photo. New photos are checked when you open Chopstats, or when iOS gives it a short background turn (iOS picks the time; it can be hours). A background turn lasts about 30 seconds: enough for a few photos at most. Swiping Chopstats away in the app switcher stops background turns until you open it again.'**
  String get backgroundScanIosHintMainland;

  /// The edition for mainland China: errRegionBlocked without a VPN or another provider to choose. {provider} is a name such as Qwen.
  ///
  /// In en, this message translates to:
  /// **'{provider} is not available from your current network. Try another network.'**
  String errRegionBlockedMainland(String provider);

  /// The edition for mainland China: autoScanPausedRegion without a VPN. The names are those of testProvider, fabLog and addFromPhotos.
  ///
  /// In en, this message translates to:
  /// **'Watch Camera Roll is paused: {provider} is not available from this network. Photos are kept — on another network, Test This Provider or add one photo via Log › From recent photos to resume now (next try: {time}).'**
  String autoScanPausedRegionMainland(String provider, String time);

  /// The edition for mainland China: errNetwork. An iPhone sold there asks for each app whether it may use the network, and the answer is changed in the iPhone's Settings (设置 › App), on the app's own page: 无线数据, in English Wireless Data.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the provider. Check your network, and that Wireless Data is on in iPhone Settings › Apps › Chopstats. The photo is kept and retried later.'**
  String get errNetworkMainland;

  /// The edition for mainland China: said after outcomeRetryLaterMsg and nlErrorContactingAi when a picked photo or a description did not get through. The place is that of errNetworkMainland, which is not used there: nothing keeps that photo and sends it again.
  ///
  /// In en, this message translates to:
  /// **'If Chopstats is not allowed to use data, turn on Wireless Data in iPhone Settings › Apps › Chopstats.'**
  String get wirelessDataOffMainland;

  /// The edition for mainland China: diagIntro without the VPN.
  ///
  /// In en, this message translates to:
  /// **'Checks your AI setup step by step and names exactly what is broken: configuration, network, key, account credit, reply format, and quota. Running the test uses up to three small AI requests.'**
  String get diagIntroMainland;

  /// Test AI provider page, under the intro, in the edition for mainland China: which version of the app this is, where Android has diagChannelPlay.
  ///
  /// In en, this message translates to:
  /// **'Build: App Store, mainland China. Its only AI service is Qwen.'**
  String get diagEditionMainland;

  /// The edition for mainland China: diagFixVpnRegion without a VPN or another provider to choose.
  ///
  /// In en, this message translates to:
  /// **'Try another network, for example mobile data instead of Wi-Fi.'**
  String get diagFixVpnRegionMainland;

  /// diagFixTopUp for Qwen, in every edition: Alibaba Cloud's Model Studio (百炼), where an account can be set to use its free amount only.
  ///
  /// In en, this message translates to:
  /// **'Add credit in the Alibaba Cloud console. If Model Studio is set to stop when the free amount is used up, turn that off and try again.'**
  String get diagFixTopUpMainland;

  /// The edition for mainland China: diagFixNetwork. The place in the iPhone's Settings is that of errNetworkMainland.
  ///
  /// In en, this message translates to:
  /// **'Check your network connection, and turn on Wireless Data in iPhone Settings › Apps › Chopstats. Then try again.'**
  String get diagFixNetworkMainland;

  /// Said when a setup link (bitewise://setup) is opened in the mainland edition (core/mainland_edition.dart), which has no such service. Nothing is saved from the link.
  ///
  /// In en, this message translates to:
  /// **'This edition cannot connect to a server of your own. Nothing was changed.'**
  String get setupLinkMainland;

  /// Settings, last group, in the mainland edition: the row naming the AI model the app uses. Its value is the service's name, Qwen 通义千问.
  ///
  /// In en, this message translates to:
  /// **'AI model'**
  String get aiModelRowMainland;

  /// Settings, last group, in the mainland edition: the row with the number under which the app is filed with the Ministry of Industry and Information Technology. A tap opens the ministry's page.
  ///
  /// In en, this message translates to:
  /// **'App filing number'**
  String get filingRowMainland;

  /// Title of the one dialog the mainland edition shows at its first launch.
  ///
  /// In en, this message translates to:
  /// **'Welcome to Chopstats'**
  String get firstLaunchTitleMainland;

  /// Body of the mainland edition's first dialog. It asks for nothing: the question whether to send anything to the AI company comes later, at the first use (aiConsentTitle). iCloud Backup, as in backupRowICloud, is on by default, and its own notice (backupNoticeBody) can follow at once. Under it: a link to the privacy policy (settingsRowPrivacy) and one button (firstLaunchButtonMainland).
  ///
  /// In en, this message translates to:
  /// **'Your food log is kept on this phone and, while iCloud Backup is on, copied to your own iCloud.\n\nPhotos and descriptions are sent to Alibaba Cloud (Qwen) only after you allow it, to estimate calories and nutrition.'**
  String get firstLaunchBodyMainland;

  /// The last paragraph of the mainland edition's first dialog, for a user who had set up another AI service: that one is not in use, and its key and settings are kept. Names no other AI service.
  ///
  /// In en, this message translates to:
  /// **'This edition uses Qwen only. The AI service you set up before stays saved on this phone.'**
  String get firstLaunchKeptMainland;

  /// The one button that closes the mainland edition's first dialog.
  ///
  /// In en, this message translates to:
  /// **'Get started'**
  String get firstLaunchButtonMainland;

  /// The mainland edition's mark on numbers from the AI: under the totals on Today and in the day picture, under a meal's totals in the editor, and as the notice in an exported file. The Chinese has to contain AI生成 without a space.
  ///
  /// In en, this message translates to:
  /// **'AI-generated nutrition info, for reference only'**
  String get aiNumbersMainland;

  /// The edition for mainland China: settingsRowWatchGlasses without the maker's name, as on the first screen of a new user. The switch does what it does everywhere. As short as that one, which shares its line with the switch.
  ///
  /// In en, this message translates to:
  /// **'Smart Glasses Photos'**
  String get settingsRowWatchGlassesMainland;

  /// The edition for mainland China: captureMetaGlasses without the maker's name.
  ///
  /// In en, this message translates to:
  /// **'Smart glasses'**
  String get captureMetaGlassesMainland;

  /// The edition for mainland China: covGlassesOffCount without the maker's name. The switch it speaks of is settingsRowWatchGlassesMainland.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 smart glasses photo (switched off in Settings › Photos)} other{{count} smart glasses photos (switched off in Settings › Photos)}}'**
  String covGlassesOffCountMainland(int count);

  /// The edition for mainland China: diagGlassesIntro without the maker's name.
  ///
  /// In en, this message translates to:
  /// **'The last 20 smart glasses photos from the past 14 days and what happened to each. Locations are never shown.'**
  String get diagGlassesIntroMainland;

  /// The edition for mainland China: diagGlassesNone without the maker's name.
  ///
  /// In en, this message translates to:
  /// **'No smart glasses photos in the past 14 days.'**
  String get diagGlassesNoneMainland;

  /// Under a text that says that Gemini's daily limit pauses the analyses (the banner on the AI Provider page, Today's row of waiting photos), over the button lighterModelUse. Google counts each model's requests on its own. {model} is a model's name, e.g. gemini-3.5-flash-lite.
  ///
  /// In en, this message translates to:
  /// **'Gemini\'s simpler model {model} has its own daily limit, so you can go on now. Its estimates can be rougher. It stays in use until you change it back.'**
  String lighterModelOffer(String model);

  /// Button under a text that names the lighter model: the app uses it from now on, and goes on with what waits. Without the name, which breaks in the middle at the largest text sizes.
  ///
  /// In en, this message translates to:
  /// **'Use simpler model'**
  String get lighterModelUse;

  /// Message after a tap on lighterModelUse. The names are those of settingsRowAiProvider and typeApiKey.
  ///
  /// In en, this message translates to:
  /// **'Now using {model}. You can change it back in Settings › AI Provider › API Key.'**
  String lighterModelInUse(String model);

  /// Photos section footer while Watch Camera Roll is off. {days} is the current lookback window: turning the watcher on sweeps it right away, so photos taken before the user agreed are sent too.
  ///
  /// In en, this message translates to:
  /// **'Logs new food photos by itself. While it is on, new photos are sent to {provider}, food or not. Turning it on also sends the photos of the last {days, plural, =1{day} other{{days} days}}.'**
  String settingsPhotosFooterOff(String provider, int days);

  /// Photos section footer while Watch Camera Roll is on, iPhone.
  ///
  /// In en, this message translates to:
  /// **'New photos are sent to {provider}, food or not. They are checked when you open Chopstats, and now and then in the background; iOS decides when.'**
  String settingsPhotosFooterOnIos(String provider);

  /// The same on Android.
  ///
  /// In en, this message translates to:
  /// **'New photos are sent to {provider}, food or not. They are checked when you open Chopstats, and in the background when Android allows it.'**
  String settingsPhotosFooterOnAndroid(String provider);

  /// The same while the phone does not let the app work in the background.
  ///
  /// In en, this message translates to:
  /// **'New photos are sent to {provider}, food or not. They are checked when you open Chopstats.'**
  String settingsPhotosFooterOnOpen(String provider);

  /// Last line of the Settings > Photos footer while Watch Camera Roll and settingsRowSkipNearCopies are both on: what that switch does.
  ///
  /// In en, this message translates to:
  /// **'Of two almost identical photos taken within 3 minutes, usually only one is sent.'**
  String get settingsNearCopiesFooter;

  /// No description provided for @settingsRowCoverageHint.
  ///
  /// In en, this message translates to:
  /// **'Find photos that were not logged'**
  String get settingsRowCoverageHint;

  /// The button above the key field: opens, in the browser, the page where the service makes keys.
  ///
  /// In en, this message translates to:
  /// **'Get your {provider} key'**
  String apiKeyGet(String provider);

  /// No description provided for @apiKeyHowTo.
  ///
  /// In en, this message translates to:
  /// **'Opens {site} in your browser. Sign in, create a key, copy it, then come back and tap Paste. The key is then checked with {provider}; no meal data is sent.'**
  String apiKeyHowTo(String site, String provider);

  /// No description provided for @apiKeyPaste.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get apiKeyPaste;

  /// No description provided for @apiKeyPasteNew.
  ///
  /// In en, this message translates to:
  /// **'Paste a new key'**
  String get apiKeyPasteNew;

  /// No description provided for @apiKeyPasteNothing.
  ///
  /// In en, this message translates to:
  /// **'No API key found to paste'**
  String get apiKeyPasteNothing;

  /// No description provided for @apiKeyPasteNothingFix.
  ///
  /// In en, this message translates to:
  /// **'Copy the key at {site}, then tap Paste again.'**
  String apiKeyPasteNothingFix(String site);

  /// The key that was pasted belongs to another AI service than the one chosen.
  ///
  /// In en, this message translates to:
  /// **'This is a key for {provider}'**
  String apiKeyOfOther(String provider);

  /// Under apiKeyOfOther; {provider} is the one chosen.
  ///
  /// In en, this message translates to:
  /// **'It does not work with {provider}, so it was not saved.'**
  String apiKeyOfOtherNotSaved(String provider);

  /// Under the key field, instead of apiKeyOfOther, when the key's beginning does not tell which service it is from.
  ///
  /// In en, this message translates to:
  /// **'This is not a {provider} key'**
  String apiKeyNotOfThis(String provider);

  /// No description provided for @apiKeyNotOfThisFix.
  ///
  /// In en, this message translates to:
  /// **'Choose its service in the list on this page, then paste it again. It was not saved or sent.'**
  String get apiKeyNotOfThisFix;

  /// Under the key field after Not now to the question whether data may go to the service, over the button apiKeyCheck, which asks again.
  ///
  /// In en, this message translates to:
  /// **'Key saved. It is checked once you allow sending to {provider}.'**
  String apiKeyNotAllowed(String provider);

  /// No description provided for @apiKeyCheck.
  ///
  /// In en, this message translates to:
  /// **'Check the key'**
  String get apiKeyCheck;

  /// Button beside apiKeyPaste when a new key was refused that took the place of a saved one.
  ///
  /// In en, this message translates to:
  /// **'Put the old key back'**
  String get apiKeyRestore;

  /// No description provided for @apiKeySwitchTo.
  ///
  /// In en, this message translates to:
  /// **'Switch to {provider}'**
  String apiKeySwitchTo(String provider);

  /// No description provided for @apiKeyChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking the key…'**
  String get apiKeyChecking;

  /// No description provided for @apiKeyWorks.
  ///
  /// In en, this message translates to:
  /// **'Key works'**
  String get apiKeyWorks;

  /// No description provided for @apiKeyWorksNext.
  ///
  /// In en, this message translates to:
  /// **'You can now log meals from a photo or a description.'**
  String get apiKeyWorksNext;

  /// No description provided for @apiKeyRefused.
  ///
  /// In en, this message translates to:
  /// **'{provider} did not accept this key'**
  String apiKeyRefused(String provider);

  /// No description provided for @apiKeyRefusedFix.
  ///
  /// In en, this message translates to:
  /// **'Copy the whole key again, or create a new one, and paste it.'**
  String get apiKeyRefusedFix;

  /// No description provided for @apiKeySavedNotChecked.
  ///
  /// In en, this message translates to:
  /// **'The key is saved, but it could not be checked.'**
  String get apiKeySavedNotChecked;

  /// Under apiKeySavedNotChecked, over the button Retry: the AI service answered with an error of its own (too busy, or broken), so neither the key nor the connection is to blame. {provider} is a name like 'Gemini'.
  ///
  /// In en, this message translates to:
  /// **'{provider} was reached, but it is not working properly right now. Your connection is fine. Try again in a few minutes.'**
  String apiKeyServiceDown(String provider);

  /// No description provided for @apiKeyPickModel.
  ///
  /// In en, this message translates to:
  /// **'Pick another model below.'**
  String get apiKeyPickModel;

  /// Under the key field: the account has to turn the model on in the console of the service (Doubao).
  ///
  /// In en, this message translates to:
  /// **'The key works, but this model is not activated yet.'**
  String get apiKeyModelNotActivated;

  /// What to do about apiKeyModelNotActivated. The button is retry.
  ///
  /// In en, this message translates to:
  /// **'Activate it on the model activation page of the Volcengine console, then tap Retry.'**
  String get apiKeyActivateDoubao;

  /// No description provided for @apiKeyFooterQwenMainland.
  ///
  /// In en, this message translates to:
  /// **'From bailian.console.aliyun.com (Alibaba Cloud Model Studio → API-KEY). New accounts get ~1M free tokens per model. Stored securely on this phone.'**
  String get apiKeyFooterQwenMainland;

  /// No description provided for @summaryOffFooter.
  ///
  /// In en, this message translates to:
  /// **'A notification each day with what you ate.'**
  String get summaryOffFooter;

  /// Settings › Photos › Background scan, a scan's own line: how many photos it logged. Followed by diagBgRunLaterCount when some are left.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo logged} other{{count} photos logged}}'**
  String diagBgRunLoggedCount(int count);

  /// Settings › Photos › Background scan, a scan's own line: how many photos it left for a later scan.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 left for the next scan} other{{count} left for the next scan}}'**
  String diagBgRunLaterCount(int count);

  /// Settings › Photos › Background scan, a scan's own line when it checked photos, logged none and left none.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo checked, none logged} other{{count} photos checked, none logged}}'**
  String diagBgRunNoneLogged(int count);

  /// Settings › Photos › Background scan, a scan's own line when there was no new photo to check.
  ///
  /// In en, this message translates to:
  /// **'No new photos'**
  String get diagBgRunNoNewPhotos;

  /// Settings › Photos › Background scan, under 'Recent background scans' (the test page shows diagBgRunsIntro, with more detail).
  ///
  /// In en, this message translates to:
  /// **'What the last scans did while the app was closed, newest first.'**
  String get diagBgRunsIntroShort;

  /// outcomeQuotaPausedPickMsg while the app can offer Gemini's lighter model, over the buttons lighterModelUse and logManually. {model} and {lighter} are model names (gemini-3.8-flash, gemini-3.5-flash-lite); {time} is when the pause lifts (dayTimeLabel, e.g. 'Tomorrow 12:05 AM').
  ///
  /// In en, this message translates to:
  /// **'The daily limit of {model} is used up until {time}, so this photo was not sent. The simpler model {lighter} has its own limit: use it to analyze the photo now, or log this meal yourself. Its estimates can be rougher, and it stays in use until you change it back.'**
  String outcomeQuotaPausedLighterMsg(
    String model,
    String time,
    String lighter,
  );

  /// Said by a screen reader when the user sets the day that the words name back to today.
  ///
  /// In en, this message translates to:
  /// **'Goes on today\'s list.'**
  String get describeOnToday;

  /// On the Describe page, over two choices, once the words typed name another day ("yesterday I had ramen"): that day, which is chosen, and today or the day of the page.
  ///
  /// In en, this message translates to:
  /// **'Log this meal on'**
  String get describeDayLabel;

  /// describeDayLabel when the words describe several meals and the choice names the time of each: "Today, 8:00 AM, 12:30 PM".
  ///
  /// In en, this message translates to:
  /// **'Log these meals on'**
  String get describeDayLabelMeals;

  /// Beside "Today, 3:00 PM" under describeDayLabel, when the words typed name an earlier time of today ("an apple at 3 pm"): the meal gets the present time instead.
  ///
  /// In en, this message translates to:
  /// **'Now'**
  String get describeNow;

  /// A choice under describeDayLabel. {date} is a short date: Dec 24.
  ///
  /// In en, this message translates to:
  /// **'Yesterday, {date}'**
  String describeYesterday(String date);

  /// A day under describeDayLabel or in describeOnDay with the time the words give the meal: Yesterday, Dec 24, 7:00 PM.
  ///
  /// In en, this message translates to:
  /// **'{day}, {time}'**
  String describeDayTime(String day, String time);

  /// The failure line for a photo or a chat message when Gemini refuses the selected model because the free tier does not have it (the pro model): waiting does not help, nothing was used up.
  ///
  /// In en, this message translates to:
  /// **'Google has no free requests for this model. Choose another model in Settings, or turn on billing in Google AI Studio.'**
  String get errModelNotFree;

  /// errQuotaPausedText in the row of a described meal, while the app can offer Gemini's lighter model, over the buttons lighterModelUse and describedEdit. {time} as there; {model} is a model's name, e.g. gemini-3.5-flash-lite.
  ///
  /// In en, this message translates to:
  /// **'Gemini\'s daily limit was reached, so requests are paused until {time}. The simpler model {model} has its own limit: use it to go on now. Its estimates can be rougher, and it stays in use until you change it back.'**
  String describedQuotaPausedLighter(String time, String model);

  /// No description provided for @editorTimeTitle.
  ///
  /// In en, this message translates to:
  /// **'Time'**
  String get editorTimeTitle;

  /// No description provided for @restaurantRowPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get restaurantRowPaused;

  /// Value of the Restaurant nutrition row in Settings while lookups are switched on but the AI service in use has none. The page behind the row says why. Kept short: it shares its line with the title.
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get restaurantRowUnavailable;

  /// Footer of Settings › Your Data on iPhone while the user's iCloud storage is full: the backup is written on the phone but cannot upload (an older one may still be in iCloud), so it says to free storage, or to export a file before reinstalling or changing phones.
  ///
  /// In en, this message translates to:
  /// **'Your meals are not reaching iCloud, so they may not come back after a reinstall, or on a new iPhone that does not get this iPhone\'s data from a backup or a transfer. Free some iCloud storage, or export a file before either and import it afterwards. API keys are never included, and the developer receives nothing.'**
  String get backupICloudFooterQuota;

  /// Snackbar after a backup the user started was written on this iPhone; iCloud uploads it later, and only then is it safe to erase or change the phone.
  ///
  /// In en, this message translates to:
  /// **'Saved to iCloud Drive. Keep this iPhone online until it has uploaded.'**
  String get backupDoneUploading;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
