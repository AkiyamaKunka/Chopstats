/// A weigh-in, a workout or a new meal from Fix meals is logged on the day,
/// and a new meal at the clock, the request was sent (hunt r2nlchat-3, the
/// bug part). The prompt tells the model 'today is' the send day, but the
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

  // A day named in the request does not move a new meal: it is logged on the
  // day the request was sent. The reply says so, as a correction's names the
  // day of the meal it rewrote; without it "yesterday I had…" read as done.
  for (final (l10n, request, logged) in [
    (AppLocalizationsEn(), 'yesterday I had roast duck rice',
        '2026-12-12 11:59 PM'),
    (AppLocalizationsEn(), 'last Tuesday: roast duck rice',
        '2026-12-12 11:59 PM'),
    (AppLocalizationsZh(), '昨天吃了烧鸭饭', '2026-12-12 23:59'),
  ]) {
    test('the reply to "$request" shows the day and clock it was logged at',
        () async {
      exec = DefaultNlExecutor(dao, analyzer, await testSettings(),
          l10n: l10n, clock: () => clock);
      analyzer.next = {'intent': 'new_meal', 'analysis': roastDuckAnalysis};
      final replies = await exec.handleText(request);
      expect(dao.savedMeals.single.date, '2026-12-12');
      expect(replies.single.applied, isTrue);
      // Under the headline: a long card opens in a dialog that scrolls.
      expect(replies.single.text,
          startsWith('${l10n.nlAddedManualMeal}\n📅 $logged\n\n🍽️ 烧鸭饭\n'));
    });
  }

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
