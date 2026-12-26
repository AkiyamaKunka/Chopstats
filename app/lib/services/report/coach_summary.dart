/// The daily coach notification's CONTENT — pure, so every sentence the
/// user reads on their lock screen is unit-tested (user request
/// 2026-08-06).
///
/// It reports and does not grade: the day's number, the number to compare
/// it with (the Settings calorie goal when the user set one, otherwise the
/// typical-day median Today already shows), the meals and the protein. No
/// praise for a small number and no comment on a large one: it used to call
/// 610 kcal against a goal of 1,200 'a real cut' (the app does not know
/// what is good for whoever reads it), and other people see a lock screen.
library;

/// Which number today is being measured against — the wording differs
/// ("your goal" reads as a promise you made; "your usual" as a habit).
enum CoachReference { goal, typical, none }

class CoachSummary {
  const CoachSummary({
    required this.title,
    required this.body,
    required this.eaten,
    required this.reference,
  });

  final String title;
  final String body;
  final int eaten;

  final CoachReference reference;
}

/// The strings the builder needs, injected so the pure layer never imports
/// Flutter's l10n (the headless WorkManager path has no BuildContext).
class CoachStrings {
  const CoachStrings({
    required this.title,
    required this.titleYesterday,
    required this.emptyTitle,
    required this.emptyTitleYesterday,
    required this.empty,
    required this.emptyLast,
    required this.dayGoal,
    required this.dayTypical,
    required this.partial,
    required this.noReference,
    required this.detail,
  });

  /// (kcal) → "Today: 2,180 kcal"
  final String Function(String kcal) title;

  /// (kcal) → "Yesterday: 2,180 kcal". Used when a throttled background run
  /// delivers the summary after midnight; "Today" would then name the wrong
  /// day (2026-08-16 — an Honor device ran the 30-minute job at 1–6 hour
  /// intervals, so a 23:34 slot was routinely first seen at 00:52).
  final String Function(String kcal) titleYesterday;

  /// The titles of a day with no meals: '0 kcal' is a number nobody ate.
  final String emptyTitle;
  final String emptyTitleYesterday;

  /// The line under them: what to do, whichever day the title names.
  final String empty;

  /// Under [empty] on the last card before the summary goes quiet: when the
  /// next one comes.
  final String emptyLast;

  /// (reference) → the line that names the number to compare with.
  final String Function(String goal) dayGoal;
  final String Function(String typical) dayTypical;

  /// The last line of a day far under the reference
  /// ([kPartialDayFraction]): asks whether a meal is missing.
  /// Day-neutral, so the 昨天 catch-up card reads right too.
  final String partial;

  /// No goal and too few logged days for a median yet.
  final String noReference;

  /// (meals, protein) → "4 meals · 118 g protein"
  final String Function(int meals, String protein) detail;
}

/// A day logged below this share of the reference is far more likely to
/// be missing meals (a lunch-only day, a snack, meals with no estimate)
/// than to be the whole day, so the card asks about them.
const double kPartialDayFraction = 0.5;

/// Build the notification. [goalKcal] 0/null = unset; [typicalKcal] null
/// until there is a typical day (≥3 prior days).
CoachSummary buildCoachSummary({
  required num eatenKcal,
  required int mealCount,
  required num proteinG,
  int? goalKcal,
  int? typicalKcal,
  required CoachStrings strings,
  required String Function(num) formatKcal,
  /// The summary covers the previous day (a late catch-up run).
  bool forYesterday = false,

  /// With no meals: the last card before the summary goes quiet.
  bool lastBeforeQuiet = false,
}) {
  final eaten = _finite(eatenKcal).round();
  final goal = (goalKcal != null && goalKcal > 0) ? goalKcal : null;
  final typical =
      (typicalKcal != null && typicalKcal > 0) ? typicalKcal : null;
  final reference = goal ?? typical;
  final kind = goal != null
      ? CoachReference.goal
      : (typical != null ? CoachReference.typical : CoachReference.none);

  final title = (forYesterday ? strings.titleYesterday : strings.title)(
      formatKcal(eaten));

  if (mealCount <= 0) {
    return CoachSummary(
      title: forYesterday ? strings.emptyTitleYesterday : strings.emptyTitle,
      body: lastBeforeQuiet
          ? '${strings.empty}\n${strings.emptyLast}'
          : strings.empty,
      eaten: eaten,
      reference: kind,
    );
  }

  final detail =
      strings.detail(mealCount, formatKcal(_finite(proteinG).round()));

  if (reference == null) {
    return CoachSummary(
      title: title,
      body: '${strings.noReference}\n$detail',
      eaten: eaten,
      reference: CoachReference.none,
    );
  }

  final line = (kind == CoachReference.goal
      ? strings.dayGoal
      : strings.dayTypical)(formatKcal(reference));
  final partial = eaten < reference * kPartialDayFraction;

  return CoachSummary(
    title: title,
    body: [line, detail, if (partial) strings.partial].join('\n'),
    eaten: eaten,
    reference: kind,
  );
}

/// Hostile numbers must never reach a lock screen (the same rule the rest
/// of the app follows): NaN/Infinity read as 0.
num _finite(num v) => (v is double && !v.isFinite) ? 0 : v;
