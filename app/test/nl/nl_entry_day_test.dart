/// A weigh-in, a workout or a new meal from Fix meals is logged on the past
/// day that the request names for sure, else on the day, and a new meal at
/// the clock, the request was sent (hunt r2nlchat-3, the bug part). The prompt tells the model 'today is' the send day, but the
/// handlers read the clock again when the reply landed: a request sent at
/// 23:59 whose reply came after midnight was logged on the next day.
/// telegram_bot.py is the same.
library;

import 'package:calorie_tracker/core/coerce.dart' show formatClock;
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/nl/executor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'executor_test.dart' show roastDuckAnalysis;
import 'fakes.dart';

/// A model that answers after midnight: [onAnswer] moves the clock on.
class _AnswersLate extends FakeAnalyzer {
  _AnswersLate(this.onAnswer);
  final void Function() onAnswer;

  @override
  Future<Map<String, dynamic>?> textIntent(String prompt) async {
    final answer = await super.textIntent(prompt);
    onAnswer();
    return answer;
  }
}

void main() {
  final sent = DateTime(2026, 12, 12, 23, 59, 50);
  final landed = DateTime(2026, 12, 13, 0, 0, 5);
  late DateTime clock;
  late FakeDao dao;
  late FakeAnalyzer analyzer;
  late DefaultNlExecutor exec;

  setUpAll(() => initializeDateFormatting('zh')); // the zh clock: 23:59

  setUp(() async {
    clock = sent;
    dao = FakeDao();
    analyzer = _AnswersLate(() => clock = landed);
    exec = DefaultNlExecutor(dao, analyzer, await testSettings(),
        clock: () => clock);
  });

  test('the prompt names the day the request was sent', () async {
    analyzer.next = {'intent': 'chat', 'reply': 'ok'};
    await exec.handleText('hi');
    expect(analyzer.lastPrompt,
        contains('today is 2026-12-12 (Saturday); yesterday was 2026-12-11'));
  });

  test('a weigh-in is logged on that day', () async {
    analyzer.next = {'intent': 'log_weight', 'weight_kg': 72.3};
    final replies = await exec.handleText('I weigh 72.3 kg');
    expect(dao.savedWeights.single, ('2026-12-12', 72.3));
    expect(replies.single.text, '⚖️ Logged 72.3 kg for 2026-12-12.');
  });

  test('a new meal is logged on that day, at that clock', () async {
    analyzer.next = {'intent': 'new_meal', 'analysis': roastDuckAnalysis};
    await exec.handleText('a plate of roast duck rice');
    final saved = dao.savedMeals.single;
    expect(saved.date, '2026-12-12');
    expect(saved.time, '11:59 PM');
    expect(saved.time, formatClock(sent));
    // The timestamp stays the insert moment: a photoless meal's import
    // identity keys on it, so two meals from one reply must not share one.
    expect(saved.timestamp, landed.toIso8601String());
  });

  // A past day that the request names for sure is the day of the meal, as on
  // the Describe page. Where the day is in doubt the meal is logged when the
  // request was sent. The reply shows the day either way.
  for (final (l10n, request, logged) in [
    (AppLocalizationsEn(), 'yesterday I had roast duck rice',
        '2026-12-11 11:59 PM'),
    (AppLocalizationsEn(), 'I had roast duck rice for dinner yesterday',
        '2026-12-11 7:00 PM'),
    (AppLocalizationsEn(), "I forgot to log yesterday's lunch: roast duck rice",
        '2026-12-11 12:30 PM'),
    (AppLocalizationsZh(), '昨天吃了烧鸭饭', '2026-12-11 23:59'),
    (AppLocalizationsZh(), '前天晚饭吃了烧鸭饭', '2026-12-10 19:00'),
    (AppLocalizationsEn(), 'last Tuesday: roast duck rice',
        '2026-12-12 11:59 PM'),
    (AppLocalizationsEn(), "yesterday's leftovers: roast duck rice",
        '2026-12-12 11:59 PM'),
    (AppLocalizationsEn(), 'roast duck rice, the same as yesterday',
        '2026-12-12 11:59 PM'),
  ]) {
    test('the reply to "$request" shows the day and clock it was logged at',
        () async {
      exec = DefaultNlExecutor(dao, analyzer, await testSettings(),
          l10n: l10n, clock: () => clock);
      analyzer.next = {'intent': 'new_meal', 'analysis': roastDuckAnalysis};
      final replies = await exec.handleText(request);
      expect(dao.savedMeals.single.date, logged.substring(0, 10));
      expect(replies.single.applied, isTrue);
      // Under the headline: a long card opens in a dialog that scrolls.
      expect(replies.single.text,
          startsWith('${l10n.nlAddedManualMeal}\n📅 $logged\n\n🍽️ 烧鸭饭\n'));
    });
  }

  test('the meals of another day each have their own clock', () async {
    analyzer.next = {
      'intent': 'multi',
      'actions': [
        for (var i = 0; i < 2; i++)
          {'intent': 'new_meal', 'analysis': roastDuckAnalysis},
      ],
    };
    await exec.handleText(
        'yesterday: toast for breakfast and roast duck rice for lunch');
    expect([for (final m in dao.savedMeals) '${m.date} ${m.time}'],
        ['2026-12-11 08:00 AM', '2026-12-11 12:30 PM']);
  });

  group('a weigh-in', () {
    Future<(String, String)> weigh(String request, {double kg = 72.5}) async {
      analyzer.next = {'intent': 'log_weight', 'weight_kg': kg};
      final replies = await exec.handleText(request);
      return (dao.savedWeights.single.$1, replies.single.text);
    }

    for (final (request, day) in [
      ('yesterday I weighed 72.5 kg', '2026-12-11'),
      ('I weighed 72.5 kg yesterday morning', '2026-12-11'),
      ('weight yesterday: 72.5', '2026-12-11'),
      ('Two days ago 72.5 kg', '2026-12-10'),
      ('Dec 9: 72.5 kg', '2026-12-09'),
      ('on Thursday I was 72.5 kg', '2026-12-10'),
      ("yesterday's weight: 72.5 kg", '2026-12-11'),
      ('昨天体重72.5公斤', '2026-12-11'),
      ('补记一下昨天的体重：72.5公斤', '2026-12-11'),
      ('昨天早上空腹称了72.5公斤', '2026-12-11'),
      ('12月9号72.5kg', '2026-12-09'),
    ]) {
      test('"$request" is of the day it names', () async {
        expect((await weigh(request)).$1, day);
      });
    }

    // One weight a day is kept: these must not write over yesterday's.
    for (final request in [
      'I weigh 72.5 kg, yesterday it was 72.8',
      'weight is 72.5 kg, was 72.8 yesterday',
      '72.5 kg, 0.4 less than yesterday',
      '72.5 kg after a big dinner last night',
      'I ate too much yesterday, 72.5 kg',
      'I had ramen yesterday. I weigh 72.5 kg',
      "72.5 kg after yesterday's pizza",
      'last Friday I was 72.5 kg', // yesterday, or a week before it
      '昨天吃多了，体重72.5公斤',
      '比昨天轻了0.5公斤，72.5公斤',
      '昨天72.8，今天72.5',
    ]) {
      test('"$request" is of the day it was sent', () async {
        expect((await weigh(request)).$1, '2026-12-12');
      });
    }

    test('the reply names that day, in the units of the Body tab', () async {
      expect((await weigh('yesterday I weighed 72.5 kg')).$2,
          '⚖️ Logged 72.5 kg for 2026-12-11.');
      final settings = await testSettings();
      await settings.setUnits('imperial');
      for (final (l10n, said) in [
        (AppLocalizationsEn(), '⚖️ Logged 159.4 lb for 2026-12-11.'),
        (AppLocalizationsZh(), '⚖️ 已记录 2026-12-11 的体重：72.3 公斤。'),
      ]) {
        dao.savedWeights.clear();
        clock = sent;
        exec = DefaultNlExecutor(dao, analyzer, settings,
            l10n: l10n, clock: () => clock);
        expect(
            (await weigh('yesterday I weighed 159.4 lb', kg: 72.3)).$2, said);
      }
    });
  });

  group('a workout', () {
    for (final (request, day) in [
      ('yesterday I ran 5 km', '2026-12-11'),
      ('burned 450 kcal running yesterday', '2026-12-11'),
      ('worked out last night, 450 kcal', '2026-12-11'),
      ('walked 8000 steps on Thursday', '2026-12-10'),
      ('昨天跑了5公里', '2026-12-11'),
      ('昨晚健身消耗450千卡', '2026-12-11'),
      ('ran 5 km, 1 km more than yesterday', '2026-12-12'),
      ("burned off yesterday's cake: 450 kcal running", '2026-12-12'),
      ("5 km run after last night's dinner", '2026-12-12'),
      ('把昨天的蛋糕跑掉了，450千卡', '2026-12-12'),
    ]) {
      test('"$request" is logged for $day', () async {
        analyzer.next = {'intent': 'log_activity', 'distance_km': 5};
        final replies = await exec.handleText(request);
        expect(dao.savedActivities.single['date'], day);
        expect(replies.single.text, contains('5 km ($day)'));
      });
    }

    test('its distance is in miles where Body shows pounds', () async {
      final settings = await testSettings();
      await settings.setUnits('imperial');
      exec = DefaultNlExecutor(dao, analyzer, settings, clock: () => clock);
      analyzer.next = {'intent': 'log_activity', 'distance_km': 4.83};
      final replies = await exec.handleText('ran 3 miles');
      expect(dao.savedActivities.single['distance_km'], 4.83);
      expect(replies.single.text, '🏃 Logged activity: 3 mi (2026-12-12).');
    });
  });

  // The day may be that of one of them alone.
  test('several entries of different kinds stay on the day they were sent',
      () async {
    analyzer.next = {
      'intent': 'multi',
      'actions': [
        {'intent': 'new_meal', 'analysis': roastDuckAnalysis},
        {'intent': 'log_weight', 'weight_kg': 72.3},
      ],
    };
    await exec.handleText('I had roast duck rice yesterday. I weigh 72.3 kg');
    expect(dao.savedMeals.single.date, '2026-12-12');
    expect(dao.savedWeights.single.$1, '2026-12-12');
  });

  test('a workout is logged on that day', () async {
    analyzer.next = {'intent': 'log_activity', 'active_calories': 450};
    final replies = await exec.handleText('burned 450 kcal');
    expect(dao.savedActivities.single['date'], '2026-12-12');
    expect(replies.single.text, contains('(2026-12-12)'));
  });

  test('every entry of a compound reply is logged on that day', () async {
    analyzer.next = {
      'intent': 'multi',
      'actions': [
        {'intent': 'log_weight', 'weight_kg': 72.3},
        {'intent': 'log_activity', 'steps': 8000},
        {'intent': 'new_meal', 'analysis': roastDuckAnalysis},
      ],
    };
    await exec.handleText('72.3 kg, 8000 steps, and roast duck rice');
    expect(dao.savedWeights.single.$1, '2026-12-12');
    expect(dao.savedActivities.single['date'], '2026-12-12');
    expect(dao.savedMeals.single.date, '2026-12-12');
  });

  test('a reply parsed on its own is logged when it is parsed, unless told',
      () async {
    clock = landed;
    final weigh = {'intent': 'log_weight', 'weight_kg': 72.3};
    await exec.executeParsed(weigh, 'I weigh 72.3 kg', []);
    await exec.executeParsed(weigh, 'I weigh 72.3 kg', [], now: sent);
    expect(dao.savedWeights, [('2026-12-13', 72.3), ('2026-12-12', 72.3)]);
  });
}
