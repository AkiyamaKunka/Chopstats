// The daily coach notification's WORDS (user request 2026-08-06). These
// run on a lock screen where the user cannot tap "undo", so every branch
// is pinned: which reference is used, that nothing is graded, and what an
// empty day says.
import 'package:calorie_tracker/services/report/coach_summary.dart';
import 'package:flutter_test/flutter_test.dart';

String _fmt(num v) {
  final s = v.round().toString();
  return s.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
}

final strings = CoachStrings(
  title: (k) => 'Today: $k kcal',
  titleYesterday: (k) => 'Yesterday: $k kcal',
  emptyTitle: 'Today: no meals',
  emptyTitleYesterday: 'Yesterday: no meals',
  empty: 'Open the app.',
  emptyLast: 'Next one after your next meal.',
  dayGoal: (g) => 'Your goal: $g',
  dayTypical: (t) => 'Your usual day: $t',
  partial: 'Missed a meal?',
  noReference: 'Logged and counted.',
  detail: (m, p) => '$m meals · $p g protein',
);

CoachSummary build({
  num eaten = 2000,
  int meals = 3,
  num protein = 100,
  int? goal,
  int? typical,
}) =>
    buildCoachSummary(
      eatenKcal: eaten,
      mealCount: meals,
      proteinG: protein,
      goalKcal: goal,
      typicalKcal: typical,
      strings: strings,
      formatKcal: _fmt,
    );

void main() {
  test('the GOAL wins when set, even with a median available', () {
    final s = build(eaten: 1600, goal: 2000, typical: 2600);
    expect(s.reference, CoachReference.goal);
    expect(s.body, 'Your goal: 2,000\n3 meals · 100 g protein');
  });

  test('no goal falls back to the typical-day median', () {
    final s = build(eaten: 1600, typical: 2000);
    expect(s.reference, CoachReference.typical);
    expect(s.body, 'Your usual day: 2,000\n3 meals · 100 g protein');
  });

  test('the day is not graded: the same words for 1,010 as for 3,400 kcal',
      () {
    // 1,010 kcal used to be 'a real cut', 3,400 'one day'.
    final bodies = {
      for (final eaten in [1010, 1600, 1950, 2000, 2100, 2600, 3400])
        build(eaten: eaten, goal: 2000).body,
    };
    expect(bodies, {'Your goal: 2,000\n3 meals · 100 g protein'});
  });

  test('a day with no meals says so, and gives no number', () {
    final s = build(eaten: 0, meals: 0, goal: 2000);
    expect(s.title, 'Today: no meals');
    expect(s.body, 'Open the app.');
  });

  test('the last card before the summary goes quiet says when the next '
      'comes', () {
    final s = buildCoachSummary(
      eatenKcal: 0,
      mealCount: 0,
      proteinG: 0,
      strings: strings,
      formatKcal: _fmt,
      lastBeforeQuiet: true,
    );
    expect(s.body, 'Open the app.\nNext one after your next meal.');
  });

  test('a day under half of the reference asks about missing meals', () {
    expect(build(eaten: 180, meals: 1, goal: 2000).body,
        'Your goal: 2,000\n1 meals · 100 g protein\nMissed a meal?');
    // Meals logged with no calorie estimate total 0 kcal.
    expect(build(eaten: 0, meals: 2, goal: 2000).body,
        endsWith('Missed a meal?'));
    expect(build(eaten: 400, typical: 2000).body, endsWith('Missed a meal?'));
    // Half is not under half.
    expect(build(eaten: 1000, goal: 2000).body,
        isNot(contains('Missed a meal?')));
  });

  test('no goal and no median yet: honest, still useful', () {
    final s = build(eaten: 1800, meals: 2);
    expect(s.reference, CoachReference.none);
    expect(s.body, contains('Logged and counted.'));
    expect(s.body, contains('2 meals'));
  });

  test('a zero/negative goal counts as unset', () {
    expect(build(eaten: 1600, goal: 0, typical: 2000).reference,
        CoachReference.typical);
    expect(build(eaten: 1600, goal: -500, typical: 2000).reference,
        CoachReference.typical);
  });

  test('the title carries the intake, formatted', () {
    expect(build(eaten: 2180).title, 'Today: 2,180 kcal');
  });

  test('hostile numbers never reach the lock screen', () {
    final s = build(eaten: double.nan, protein: double.infinity, goal: 2000);
    expect(s.eaten, 0);
    expect(s.title, 'Today: 0 kcal');
    expect(s.body, isNot(contains('NaN')));
    expect(s.body, isNot(contains('Infinity')));
  });

  test('a catch-up card for a day with no meals names yesterday', () {
    final s = buildCoachSummary(
      eatenKcal: 0,
      mealCount: 0,
      proteinG: 0,
      goalKcal: 2000,
      strings: strings,
      formatKcal: _fmt,
      forYesterday: true,
    );
    expect(s.title, 'Yesterday: no meals');
    expect(s.body, 'Open the app.');
  });

  test('the detail line reports meals and protein', () {
    final s = build(eaten: 2000, meals: 4, protein: 118, goal: 2000);
    expect(s.body, contains('4 meals · 118 g protein'));
  });
}
