// The coach notification must speak the app's language (user requirement
// 2026-08-06). It is built in a HEADLESS isolate with no BuildContext, so
// the language selection is its own code path — and therefore its own way
// to silently regress to English.
import 'package:calorie_tracker/services/report/coach_summary.dart';
import 'package:calorie_tracker/ui/coach_strings.dart';
import 'package:flutter_test/flutter_test.dart';

CoachSummary summaryIn(String language,
        {num eaten = 1600, int goal = 2000, int meals = 3, int? typical}) =>
    buildCoachSummary(
      eatenKcal: eaten,
      mealCount: meals,
      proteinG: 100,
      goalKcal: goal,
      typicalKcal: typical,
      strings: coachStringsFor(language),
      formatKcal: (v) => v.round().toString(),
    );

void main() {
  test('zh renders the whole notification in Chinese', () {
    final s = summaryIn('zh');
    expect(s.title, contains('今天'));
    expect(s.title, contains('千卡'));
    expect(s.body, contains('每天的目标：2000 千卡'));
    expect(s.body, contains('蛋白质'));
    // No English leaking into a Chinese lock screen.
    expect(s.body, isNot(contains('kcal')));
    expect(s.body, isNot(contains('protein')));
    expect(s.title, isNot(contains('Today')));
  });

  test('en renders in English', () {
    final s = summaryIn('en');
    expect(s.title, contains('Today'));
    expect(s.body, contains('Your goal: 2000 kcal a day'));
    expect(s.body, contains('protein'));
  });

  test('every branch is translated in zh — no fallback to English', () {
    // The goal, the usual day, the question, empty and no reference all
    // get real Chinese, not a half-localized message.
    expect(summaryIn('zh', eaten: 1600).body, contains('每天的目标'));
    expect(summaryIn('zh', goal: 0, typical: 2000).body, contains('平时一天'));
    expect(summaryIn('zh', eaten: 180, meals: 1).body,
        contains('没记上的餐'));
    expect(summaryIn('zh', meals: 0).title, '今天：没有记录');
    expect(summaryIn('zh', goal: 0).body, startsWith('记录 3 天后'));
    for (final s in [
      summaryIn('zh', eaten: 1600),
      summaryIn('zh', eaten: 180, meals: 1),
      summaryIn('zh', goal: 0, typical: 2000),
      summaryIn('zh', meals: 0),
      summaryIn('zh', goal: 0),
    ]) {
      expect(RegExp(r'[a-zA-Z]{4,}').hasMatch(s.body), isFalse,
          reason: 'no English words should survive in: ${s.body}');
    }
  });

  test('with no goal set, the line never speaks of a goal', () {
    // Leaving the goal empty means "compare me with my usual day".
    final zh = summaryIn('zh', goal: 0, typical: 2000, eaten: 1950).body;
    expect(zh, contains('平时一天约 2000 千卡'));
    expect(zh, isNot(contains('目标')));
    final en = summaryIn('en', goal: 0, typical: 2000, eaten: 1950).body;
    expect(en, contains('Your typical day: about 2000 kcal'));
    expect(en.toLowerCase(), isNot(contains('goal')));
  });

  test('a catch-up summary never calls the day it covers today/tomorrow',
      () {
    // The lines said 今天…明天继续 under a 昨天 title: a 07:10 catch-up for the
    // missed 23:30 slot called the new, empty day "today" and the current
    // one "tomorrow". They are day-neutral so every branch reads right on
    // both the same-day and the catch-up card.
    for (final lang in ['zh', 'en']) {
      CoachSummary catchUp({int? goal, int? typical, num eaten = 2000}) =>
          buildCoachSummary(
            eatenKcal: eaten,
            mealCount: 3,
            proteinG: 95,
            goalKcal: goal,
            typicalKcal: typical,
            strings: coachStringsFor(lang),
            formatKcal: (v) => v.round().toString(),
            forYesterday: true,
          );
      final cases = {
        'goal': catchUp(goal: 2000, eaten: 1500),
        'partial goal': catchUp(goal: 2000, eaten: 300),
        'typical': catchUp(typical: 2000, eaten: 2600),
        'partial typical': catchUp(typical: 2000, eaten: 300),
        'no reference': catchUp(),
      };
      for (final MapEntry(key: branch, value: s) in cases.entries) {
        expect(s.title, contains(lang == 'zh' ? '昨天' : 'Yesterday'));
        final body = s.body.toLowerCase();
        for (final word in ['今天', '明天', '今日', '明日', 'today', 'tomorrow']) {
          expect(body, isNot(contains(word)),
              reason: '$lang $branch catch-up body names the wrong day: '
                  '${s.body}');
        }
      }
    }
  });

  test('no day is praised or blamed, whatever was eaten', () {
    // 610 kcal against a goal of 1,200 read 'a real cut. Discipline like
    // this compounds'; a day over it, 'one day doesn't undo a week'.
    for (final lang in ['zh', 'en']) {
      for (final typical in [false, true]) {
        for (var eaten = 0; eaten <= 4000; eaten += 100) {
          final s = summaryIn(lang,
              eaten: eaten,
              goal: typical ? 0 : 2000,
              typical: typical ? 2000 : null);
          for (final word in [
            '自律', '很棒', '有效', '坚持', '达标', '没关系', '焦虑', '缺口', //
            '比目标', '比平时', '💪', '!', '！', 'cut', 'discipline', 'strong',
            'target', 'keep', 'worry', 'undo', 'under', 'over', 'above',
            'below', 'left',
          ]) {
            expect(s.body.toLowerCase(), isNot(contains(word)),
                reason: '$lang typical=$typical $eaten kcal: ${s.body}');
          }
        }
      }
    }
  });

  // Run 7 (L6): a one-meal day's lock-screen card read '1 meals'.
  test('the meal count is singular for one meal in English', () {
    expect(summaryIn('en', meals: 1).body, endsWith('1 meal · 100 g protein'));
    expect(summaryIn('en', meals: 2).body, endsWith('2 meals · 100 g protein'));
    expect(summaryIn('zh', meals: 1).body, endsWith('1 餐 · 蛋白质 100 克'));
  });

  test('the Android channel names follow the app language too', () {
    // 设置 › 应用 › 动筷日记 › 通知 showed "Reports & meals" under a Chinese app.
    // Two channels since the Play push: the summary's, and the meal cards'.
    final zh = notificationChannelFor('zh');
    expect(zh.name, '每日总结');
    expect(zh.description, '在你设定的时间发送当天的热量总结');
    final zhMeals = mealNotificationChannelFor('zh');
    expect(zhMeals.name, '自动记录的餐食');
    expect(zhMeals.description, '从相册自动记录每一餐时发送的卡片');
    expect(
        RegExp(r'[a-zA-Z]').hasMatch(zh.name +
            zh.description +
            zhMeals.name +
            zhMeals.description),
        isFalse);
    final en = notificationChannelFor('en');
    expect(en.name, 'Daily summary');
    expect(en.description, 'Your calorie summary, at the time you set');
    final enMeals = mealNotificationChannelFor('en');
    expect(enMeals.name, 'Logged meals');
    expect(enMeals.description,
        'A card for each meal logged automatically from your camera roll');
  });

  // PR80-B2: the summary Android shows over two or more Logged meals cards.
  test("the meal cards' group summary follows the app language", () {
    final zh = mealGroupSummaryFor('zh');
    expect(zh.title, '🍽️ 已自动记录餐食');
    expect(zh.body, '点按查看');
    expect(RegExp(r'[a-zA-Z]').hasMatch(zh.title + zh.body), isFalse);
    final en = mealGroupSummaryFor('en');
    expect(en.title, '🍽️ Meals logged automatically');
    expect(en.body, 'Tap to see them');
  });

  test('an unknown/system language still produces a usable notification',
      () {
    for (final tag in ['system', '', 'fr']) {
      final s = summaryIn(tag);
      expect(s.title, isNotEmpty);
      expect(s.body, isNotEmpty);
    }
  });
}
