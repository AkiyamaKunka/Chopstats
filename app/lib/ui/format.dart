/// Render-side coercion and the shared view formulas (spec §3.5 display
/// fallbacks; §5.1 today totals/typical-day; §5.3 history grouping).
///
/// Stored analyses are untrusted (spec §1.2, §3.5): every read here degrades
/// hostile shapes instead of throwing, so a poison row can never crash a
/// screen.
library;

import 'dart:math' as math;
import 'dart:ui' as ui show PlatformDispatcher;

import 'package:flutter/widgets.dart'
    show
        BuildContext,
        MediaQuery,
        StatelessWidget,
        ValueListenableBuilder,
        Widget,
        WidgetsBinding;
import 'package:intl/intl.dart';

import '../core/coerce.dart';
import '../core/contracts.dart';
import '../services/settings/app_language_sync.dart' show PhoneSettings;
import 'meal_edit_logic.dart' show isRealIsoDate;

export '../core/coerce.dart' show isFoodTruthy, isoDate;

final NumberFormat _thousands = NumberFormat('#,##0');

/// Thousands-separated integer calories (spec §5 formatting rules).
/// Non-finite input renders as 0: `.round()` THROWS on NaN/Infinity, and
/// this helper sits inside build() methods fed by untrusted numbers — a
/// hostile value must degrade, never crash the screen (spec §1.2).
String formatKcal(num v) =>
    _thousands.format(v is double && !v.isFinite ? 0 : v.round());

/// Whole numbers bare, anything else to one decimal (12.0 → '12', 12.34 →
/// '12.3'): the Body screen's values, and the grams set beside other
/// numbers they must be told apart from (a restaurant's published ones, the
/// "Your usual numbers" offer, what a note changed in Edit meal). What a
/// meal or a day holds prints through [formatGrams]. Finite input only
/// (`round()` throws on Infinity).
///
/// A whole number that binary arithmetic left a hair off (within 1e-9 of
/// it, relative past 1) is whole: 150 lb stored as kg reads back as
/// 149.99999999999997 lb, and 23.7 + 69.4 + 14.9 g add up to
/// 108.00000000000001 g; both printed 'N.0' (h1213 r4math-1). A value
/// genuinely off a whole number keeps its '.0' (12.04 → '12.0'): that is
/// the open owner decision pinned in display_macro_test.
String formatOneDecimal(num v) {
  final r = v.roundToDouble();
  if (v == r || (v - r).abs() <= 1e-9 * math.max(1, v.abs())) {
    return '${r.round()}';
  }
  return v.toStringAsFixed(1);
}

/// The grams a screen shows for what was eaten (the meal cards, Today's
/// macro row, a day's page, the shared day image, My usual foods): whole
/// from 10 g up, at most one decimal under 10 g, never '.0' (48.1 → '48',
/// 9.4 → '9.4', 9.04 → '9', 9.96 → '10'). They are estimates: 48.1 g reads
/// as if it had been measured. Only what is drawn is rounded, never what is
/// stored, and Edit meal, the exports and the chat print the stored number.
/// Finite input only, as [formatOneDecimal].
String formatGrams(num v) => v.abs() >= 9.95
    ? '${v.round()}'
    : formatOneDecimal((v * 10).round() / 10);

bool isFoodMeal(Meal m) => isFoodTruthy(m.analysis['is_food']);

/// Meal description with a plain fallback (renderers never assume a string).
/// Screens pass `fallback: l.nlUnnamedMeal` so an analysis without a
/// description reads 未命名的一餐 in the Chinese UI; the default 'Meal'
/// stays for the pipeline's English prose ([PhotoOutcome.message]).
String mealDescription(Map<String, dynamic> analysis,
    {String fallback = 'Meal'}) {
  final d = analysis['meal_description'];
  // 'Meal' is the placeholder the editor (meal_edit_logic) and the leftover
  // rewrite (leftover_logic) store for a meal with no name; show it as the
  // caller's localized "unnamed" text like a missing name. The stored value
  // stays as is (leftover prompts and Python parity read it).
  if (d is String && d.trim().isNotEmpty && d.trim() != kStoredMealPlaceholder) {
    return d.trim();
  }
  return fallback;
}

/// The literal name stored for a meal that has none (see [mealDescription]).
const kStoredMealPlaceholder = 'Meal';

/// Card total calories: the raw stringified value, '?' only when there IS no
/// value (spec §3.5 display fallbacks: null, absent, '', false and empty
/// shapes stay '?').
///
/// A NUMERIC zero is a recorded value, not a missing one, so it renders '0'
/// rather than following Python's `0 or "?"`: the editor saves a blank
/// calories field as 0 on purpose (meal_edit_logic.dart, "blank means ZERO,
/// not unknown"), and the day header sums that same 0 via [todayTotals].
/// Treating it as unknown here put "~? kcal" on the card under a header
/// reading "~0 kcal" for the same day (found 2026-10-08).
///
/// Finite numbers go through [formatKcal] like every header and total
/// ('1,480', not '1480' beside a '2,720' header, L3); strings and
/// non-finite values still render raw.
String displayTotalCalories(Map<String, dynamic> analysis) {
  final v = analysis['total_calories'];
  if (v is num && v == 0) return '0';
  if (v is num && v.isFinite) return formatKcal(v);
  return isFoodTruthy(v) ? '$v' : '?';
}

/// Card macro grams: the value `or 0` (spec §3.5 display fallbacks), a
/// finite number through [formatGrams]; strings and non-finite values still
/// render raw.
String displayMacro(Map<String, dynamic> analysis, String key) {
  final v = analysis[key];
  if (!isFoodTruthy(v)) return '0';
  return v is num && v.isFinite ? formatGrams(v) : '$v';
}

/// Meals in the order the user experienced them: by the DISPLAY clock, not
/// the ingestion timestamp the DAO sorts on. A meal moved to another day (or
/// added by hand later) otherwise lands wherever its row was created —
/// always last on the target day. Unparseable times keep their relative
/// order at the end.
List<Meal> byMealClock(Iterable<Meal> meals) {
  int minutes(Meal m) {
    final t = parseClock(m.time);
    return t == null ? 24 * 60 + 1 : t.hour * 60 + t.minute;
  }

  // Index-decorated so the sort is STABLE without pulling in a package:
  // equal (date, clock) pairs keep the DAO's own order.
  final decorated = meals.toList().asMap().entries.toList();
  decorated.sort((a, b) {
    final byDate = a.value.date.compareTo(b.value.date);
    if (byDate != 0) return byDate;
    final byClock = minutes(a.value).compareTo(minutes(b.value));
    return byClock != 0 ? byClock : a.key.compareTo(b.key);
  });
  return [for (final e in decorated) e.value];
}

/// Numeric macro grams for CHARTS (the display helpers above return
/// strings): coerced, negatives clamped to 0 so a hostile value can't
/// invert a stacked segment.
num safeMacro(Map<String, dynamic> analysis, String key) {
  final v = safeNumber(analysis[key]);
  return v < 0 ? 0 : v;
}

/// A food's calories (spec §3.5 / §5.4 item display fallback), printed the
/// way its meal's total is ([displayTotalCalories]): a number through
/// [formatKcal] ('1,200', not '1200' or '1200.4'), '?' when there is none,
/// other text as it is stored. A number no food can have is 0, as in every
/// sum ([safeNumber]).
String displayItemCalories(dynamic v) {
  if (v is num) return formatKcal(safeNumber(v));
  return isFoodTruthy(v) ? '$v' : '?';
}

/// Today-header totals: Σ safeNumber over food meals, NO negative clamp on
/// this path (spec §5.1).
({num cal, num protein, num carbs, num fat, int meals}) todayTotals(
    List<Meal> meals) {
  num cal = 0, p = 0, c = 0, f = 0;
  var n = 0;
  for (final m in meals.where(isFoodMeal)) {
    n++;
    cal += safeNumber(m.analysis['total_calories']);
    p += safeNumber(m.analysis['total_protein_g']);
    c += safeNumber(m.analysis['total_carbs_g']);
    f += safeNumber(m.analysis['total_fat_g']);
  }
  return (cal: cal, protein: p, carbs: c, fat: f, meals: n);
}

/// Per-day calorie totals: food meals only, per-meal contribution clamped to
/// max(0, safeNumber(total_calories)), grouped by the stored date
/// (spec §5.1 typical-day / §5.3 history).
Map<String, num> dailyCalorieTotals(Iterable<Meal> meals) {
  final out = <String, num>{};
  for (final m in meals.where(isFoodMeal)) {
    final v = safeNumber(m.analysis['total_calories']);
    out[m.date] = (out[m.date] ?? 0) + (v > 0 ? v : 0);
  }
  return out;
}

/// Median of the per-day totals, only when >= 2 days have data — median, not
/// mean, so under-logged days don't bias low (spec §5.1). Display as int().
int? typicalDayKcal(Map<String, num> perDay) {
  if (perDay.length < 2) return null;
  final vals = perDay.values.map((v) => v.toDouble()).toList()..sort();
  final mid = vals.length ~/ 2;
  final median =
      vals.length.isOdd ? vals[mid] : (vals[mid - 1] + vals[mid]) / 2;
  return median.truncate(); // int(median) truncation, spec §5.1
}

/// History day label: [todayLabel] for today, else [pattern] via intl —
/// the default is the English one, 'Friday, Dec 4': the weekday, then the
/// month and day as AppFormats.shortDate writes them, with no zero before
/// a one-digit day (the server's `%b %d` has one: spec §5.3). UI callers go
/// through `context.friendlyDay`, which feeds the locale's pattern and
/// 今天/Today.
String friendlyHistoryDay(String date,
    {DateTime? now,
    String? localeName,
    String pattern = 'EEEE, MMM d',
    String todayLabel = 'Today'}) {
  final today = isoDate(now ?? DateTime.now());
  if (date == today) return todayLabel;
  // isRealIsoDate: DateTime.tryParse ROLLS OVER impossible components
  // ('2026-02-30' → Mar 2), which would label the day with a confident
  // WRONG date. Degrading to the raw string matches the Python reference
  // (strict fromisoformat + fallback) and the module contract.
  if (!isRealIsoDate(date)) return date;
  final parsed = DateTime.tryParse(date);
  if (parsed == null) return date;
  return DateFormat(pattern, localeName).format(parsed);
}

/// The phone's own 12/24-hour setting (Android's 'Use 24-hour format',
/// iOS's 24-Hour Time), as Flutter reports it: the same value
/// MediaQuery.alwaysUse24HourFormat carries under [PhoneClockScope], read
/// here for code without a BuildContext.
///
/// On Android 13 and later, once the app has a language of its own,
/// Flutter's follows that language instead (Android asks the app's main
/// locale): English on a phone in Chinese, or a bare 'en', read 12-hour
/// beside a 24-hour status bar. There it is the phone's own, as
/// MainActivity reads it (PhoneSettings.use24HourClock, the app engine's
/// app_language_sync.dart).
///
/// A headless engine (the background scan's) has no view on screen, and
/// its reading is the platform default, not the phone's (Android reports
/// 12-hour there): with no view, or a view of no size yet, this is true —
/// the 24-hour clock the background pause notice always had (review
/// 2026-11-13).
bool phoneUses24HourClock() {
  ui.PlatformDispatcher dispatcher;
  try {
    dispatcher = WidgetsBinding.instance.platformDispatcher;
  } catch (_) {
    // No binding yet (a plain unit test or an early isolate).
    dispatcher = ui.PlatformDispatcher.instance;
  }
  final view = dispatcher.implicitView;
  if (view == null || view.physicalSize.isEmpty) return true;
  return PhoneSettings.use24HourClock.value ?? dispatcher.alwaysUse24HourFormat;
}

/// [child] with MediaQuery's alwaysUse24HourFormat set to the phone's own
/// clock where Android reports it apart from Flutter's
/// (PhoneSettings.use24HourClock, [phoneUses24HourClock]): Report Time,
/// its picker's dial and every time under the app's MaterialApp follow the
/// clock the status bar shows. Unchanged elsewhere (iOS, Android 12 and
/// lower, before Android answers). Always one MediaQuery, so nothing below
/// is rebuilt from scratch when the clock changes.
class PhoneClockScope extends StatelessWidget {
  const PhoneClockScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool?>(
        valueListenable: PhoneSettings.use24HourClock,
        builder: (context, own, child) {
          final data = MediaQuery.of(context);
          return MediaQuery(
              data: own == null
                  ? data
                  : data.copyWith(alwaysUse24HourFormat: own),
              child: child!);
        },
        child: child,
      );
}

/// [phoneUses24HourClock] for a widget building in [context], which then
/// builds again when the switch changes (MediaQuery's
/// alwaysUse24HourFormat aspect). Read alone, the value changed and
/// nothing on screen redrew until something else did: a meal time or
/// "Next summary" kept the old clock (Android QA Q7).
bool phoneUses24HourClockIn(BuildContext context) {
  MediaQuery.maybeAlwaysUse24HourFormatOf(context);
  return phoneUses24HourClock();
}

/// A time of day for an English reader: '9:30 PM' (no leading zero, the
/// way Material's formatTimeOfDay and Report Time write it) or '21:30'.
String englishClock(int hour, int minute, {required bool use24h}) {
  final mm = minute.toString().padLeft(2, '0');
  if (use24h) return '${hour.toString().padLeft(2, '0')}:$mm';
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  return '$h12:$mm ${hour < 12 ? 'AM' : 'PM'}';
}

/// Stored meal clock → locale display. English follows the phone's 12/24-
/// hour setting ([use24h] overrides it; tests): '4:56 AM' or '04:56' for a
/// stored '04:56 AM' (it was passed through as stored, so a 24-hour phone
/// read '04:56 AM' on every meal card, beside a 24-hour Report Time).
/// Chinese reformats to the 24-hour '08:05' CLDR gives zh either way.
/// STORAGE is untouched — meals.time keeps the server-parity `%I:%M %p`
/// shape; anything unparseable renders raw (poison rows degrade, spec
/// §1.2).
String displayClock(String raw, {String? localeName, bool? use24h}) {
  final t = parseClock(raw);
  if (t == null) return raw;
  if (localeName == null || !localeName.startsWith('zh')) {
    return englishClock(t.hour, t.minute,
        use24h: use24h ?? phoneUses24HourClock());
  }
  return DateFormat.jm(localeName)
      .format(DateTime(2000, 1, 1, t.hour, t.minute));
}
