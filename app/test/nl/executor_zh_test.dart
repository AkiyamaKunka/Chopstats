/// The chat executor speaks the APP language, not English (testing loop
/// 2026-10-07): every reply template the executor authors itself — the
/// missing-key refusal, "type something first", the AI-error line, the
/// no-food line, the invalid-index line, the correction summary, the delete
/// staging/confirmation/cancel lines, the "added" line, and (second pass,
/// same loop) the delete/correction refusals, the silent-delete guard, the
/// weight and activity lines, the no-action and failure-tally lines, the
/// blank-chat fallback and the describe-meal multi-meal warning — comes from
/// the ARB, and the staged-delete meal label uses the locale clock (24-hour
/// in Chinese) and 千卡. Model-authored text (chat replies, 💬 reason) is
/// passed through untouched. The English values are pinned byte-identical by
/// executor_test.dart / delete_confirmation_test.dart; this file pins zh.
library;

import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/gemini_analyzer.dart'
    show GeminiAnalyzer;
import 'package:calorie_tracker/services/nl/executor.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/format.dart' show mealDescription;
import 'package:calorie_tracker/ui/outcome_text.dart' show dayTimeLabel;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'executor_test.dart' show roastDuckAnalysis;
import 'fakes.dart';

void main() {
  late FakeDao dao;
  late FakeAnalyzer analyzer;
  late AppSettings settings;
  late DefaultNlExecutor exec;

  setUpAll(() => initializeDateFormatting('zh'));

  setUp(() async {
    dao = FakeDao();
    analyzer = FakeAnalyzer();
    settings = await testSettings();
    exec = DefaultNlExecutor(dao, analyzer, settings, l10n: AppLocalizationsZh());
  });

  test('staged delete: Chinese header, 24-hour clock, 千卡, Chinese footer',
      () async {
    dao.seed('白粥', 150, time: '08:00 AM');
    final dinnerId = dao.seed('米饭', 400, time: '07:00 PM');
    final snapshot = await dao.recentMeals();

    final replies = await exec.executeParsed([
      {'intent': 'delete', 'meal_indices': [1], 'reason': '用户要求删除晚饭'},
    ], '删除晚饭', snapshot);

    final r = replies.single;
    expect(r.needsDeleteConfirmation, isTrue);
    expect(r.pendingDeleteIds, [dinnerId]);
    expect(r.text, startsWith('🗑️ 删除 1 餐？'));
    expect(r.pendingDeleteLabels.single, contains('米饭'));
    expect(r.pendingDeleteLabels.single, contains('19:00'),
        reason: 'zh clocks are 24-hour');
    expect(r.pendingDeleteLabels.single, contains('~400 千卡'));
    expect(r.text, isNot(contains('PM')));
    expect(r.text, isNot(contains('kcal')));
    expect(r.text, contains('💬 用户要求删除晚饭'), reason: 'reason passes through');
    expect(r.text, endsWith('此操作无法撤销。'));

    // Cancel and confirm lines.
    expect(await exec.confirmPendingDelete(const []), '👍 已取消——没有删除任何记录。');
    final done = await exec.confirmPendingDelete([dinnerId]);
    expect(done, startsWith('🗑️ 已删除 1 餐：'));
    expect(done, contains('19:00'));
    expect(dao.deletedIds, [dinnerId]);
  });

  test('correction summary is Chinese with 千卡 on both sides', () async {
    dao.seed('白粥', 150, time: '08:00 AM');
    dao.seed('面条', 550, time: '12:30 PM');
    final snapshot = await dao.recentMeals();
    final replies = await exec.executeParsed([
      {'intent': 'correction', 'meal_index': 1, 'reason': '第二顿改为烧鸭饭', 'analysis': roastDuckAnalysis},
    ], '第二顿是烧鸭饭', snapshot);
    final text = replies.single.text;
    expect(text, startsWith('✏️ 已修正这一餐！\n📅 2026-07-17 12:30\n'),
        reason: 'the rewritten row\'s date and 24-hour clock');
    expect(text, contains('面条 → 烧鸭饭'));
    expect(text, contains('🔥 550 千卡 → 780 千卡（+230）'));
    expect(text, contains('💬 第二顿改为烧鸭饭'));
    expect(text, isNot(contains('kcal')));
  });

  test('a food meal with no meal_description is 未命名的一餐, not "Unknown meal"',
      () async {
    // A direct-provider photo reply or a partial chat correction can leave a
    // stored food row with the key missing or blank; the delete modal, the
    // post-delete snackbar and the correction line must not fall back to
    // English inside a Chinese sentence.
    final nameless = dao.seed('', 400, time: '12:30 PM', analysis: {
      'is_food': true,
      'total_calories': 400,
      'food_items': <Map<String, dynamic>>[],
    });
    final blank = dao.seed('', 250, time: '06:00 PM', analysis: {
      'is_food': true,
      'meal_description': '   ',
      'total_calories': 250,
    });
    final snapshot = await dao.recentMeals();

    final staged = await exec.executeParsed([
      {'intent': 'delete', 'meal_indices': [0, 1]},
    ], '删掉这两顿', snapshot);
    final r = staged.single;
    expect(r.pendingDeleteIds, [nameless, blank]);
    expect(r.pendingDeleteLabels[0], '未命名的一餐（2026-07-17 12:30，~400 千卡）');
    expect(r.pendingDeleteLabels[1], '未命名的一餐（2026-07-17 18:00，~250 千卡）');
    expect(r.text, isNot(contains('Unknown')));
    final done = await exec.confirmPendingDelete([nameless]);
    expect(done, contains('• 未命名的一餐（2026-07-17 12:30，~400 千卡）'));
    expect(done, isNot(contains('Unknown')));

    // The blank one: the nameless one was just deleted, and a fix of a
    // meal deleted meanwhile is not applied (hunt r2nlchat-4).
    final fixed = await exec.executeParsed([
      {
        'intent': 'correction',
        'meal_index': 1,
        'analysis': {'is_food': true, 'total_calories': 600, 'meal_description': '牛肉面'},
      },
    ], '第二顿是牛肉面', snapshot);
    expect(fixed.single.text, contains('未命名的一餐 → 牛肉面'));
    expect(fixed.single.text, isNot(contains('Unknown')));

    final added = await exec.executeParsed([
      {'intent': 'new_meal', 'analysis': {'is_food': true, 'total_calories': 300}},
    ], '我吃了点东西', const [], now: DateTime(2026, 7, 17, 19));
    expect(
        added.single.text,
        startsWith('✅ 已添加手动记录的一餐：\n📅 2026-07-17 19:00\n\n'
            '🍽️ 未命名的一餐\n'));
    expect(added.single.text, isNot(contains('Unknown')));
  });

  // Hunt 2026-12-12 (link-2's twin): Edit meal stores the placeholder 'Meal'
  // for a meal saved with no description (kStoredMealPlaceholder), and every
  // screen shows that meal as 未命名的一餐 / Unnamed meal
  // (format.mealDescription). The chat read the placeholder as a name:
  // 'Meal' in the delete modal, its snackbar, the correction line and the
  // added-meal card — English inside the Chinese UI.
  for (final (l10n, unnamed, lunchLabel, dinnerLabel, addedAt) in [
    (
      AppLocalizationsZh(),
      '未命名的一餐',
      '未命名的一餐（2026-07-17 12:30，~400 千卡）',
      '未命名的一餐（2026-07-17 18:00，~250 千卡）',
      '✅ 已添加手动记录的一餐：\n📅 2026-07-17 19:00',
    ),
    (
      AppLocalizationsEn(),
      'Unnamed meal',
      'Unnamed meal (2026-07-17 12:30 PM, ~400 kcal)',
      'Unnamed meal (2026-07-17 6:00 PM, ~250 kcal)',
      '✅ Added new manual meal:\n📅 2026-07-17 7:00 PM',
    ),
  ]) {
    test('${l10n.localeName}: a meal stored as "Meal" is $unnamed, not "Meal"',
        () async {
      final e = DefaultNlExecutor(dao, analyzer, settings, l10n: l10n);
      final lunch = dao.seed('Meal', 400, time: '12:30 PM');
      final dinner = dao.seed(' Meal  ', 250, time: '06:00 PM');
      final named = dao.seed('Meal prep bowl', 500, time: '08:00 PM');
      final snapshot = await dao.recentMeals();

      final renamed = (await e.executeParsed([
        {
          'intent': 'correction',
          'meal_index': 0,
          'analysis': {'is_food': true, 'total_calories': 600, 'meal_description': '牛肉面'},
        },
      ], 'x', snapshot))
          .single
          .text;
      expect(renamed, contains('\n$unnamed → 牛肉面\n'));
      // The prompt lists such a meal as "Meal: Meal", and a model can copy
      // the placeholder back: the meal stays unnamed on both sides.
      final kept = (await e.executeParsed([
        {
          'intent': 'correction',
          'meal_index': 1,
          'analysis': {'is_food': true, 'total_calories': 300, 'meal_description': 'Meal'},
        },
      ], 'x', snapshot))
          .single
          .text;
      expect(kept, contains('\n$unnamed → $unnamed\n'));

      final staged = (await e.executeParsed([
        {'intent': 'delete', 'meal_indices': [0, 1, 2]},
      ], 'x', snapshot))
          .single;
      expect(staged.pendingDeleteIds, [lunch, dinner, named]);
      expect(staged.pendingDeleteLabels[0], lunchLabel);
      expect(staged.pendingDeleteLabels[1], dinnerLabel);
      expect(staged.pendingDeleteLabels[2], startsWith('Meal prep bowl'),
          reason: 'only the exact placeholder is no name, as on the cards');
      final done = await e.confirmPendingDelete([lunch, dinner]);
      expect(done, endsWith('\n• $lunchLabel\n• $dinnerLabel'));

      final added = (await e.executeParsed([
        {
          'intent': 'new_meal',
          'analysis': {'is_food': true, 'total_calories': 300, 'meal_description': 'Meal'},
        },
      ], 'x', const [], now: DateTime(2026, 7, 17, 19)))
          .single
          .text;
      expect(added, startsWith('$addedAt\n\n🍽️ $unnamed\n'));
      final blank = (await e.executeParsed([
        {
          'intent': 'new_meal',
          'analysis': {'is_food': true, 'total_calories': 300, 'meal_description': '  '},
        },
      ], 'x', const [], now: DateTime(2026, 7, 17, 19)))
          .single
          .text;
      expect(blank, startsWith('$addedAt\n\n🍽️ $unnamed\n'),
          reason: 'a blank name is no name, as in the delete line');

      for (final text in [renamed, kept, done, added]) {
        expect(text.replaceFirst(l10n.nlCorrectedMeal, ''),
            isNot(contains('Meal')));
      }
    });

    // Review of the test above's fix: on the correction's AFTER side the
    // placeholder is stored as the model wrote it, so the meal's card then
    // reads unnamed. The line must say so, not repeat the old name as if
    // it had been kept ('牛肉面 → 牛肉面').
    test('${l10n.localeName}: a correction that writes "Meal" reads '
        '"牛肉面 → $unnamed", as the card then does', () async {
      // Each correction is its own request about a meal still named
      // 牛肉面 (a fix built from an older view of a meal changed since is
      // not applied: hunt r2nlchat-4).
      Future<(String, FakeDao)> correct(Map<String, dynamic> analysis) async {
        final noodles = FakeDao()..seed('牛肉面', 400, time: '12:30 PM');
        final e = DefaultNlExecutor(noodles, analyzer, settings, l10n: l10n);
        final replies = await e.executeParsed([
          {'intent': 'correction', 'meal_index': 0, 'analysis': analysis},
        ], 'x', await noodles.recentMeals());
        return (replies.single.text, noodles);
      }

      for (final written in ['Meal', ' Meal  ']) {
        final (text, noodles) = await correct(
            {'is_food': true, 'total_calories': 500, 'meal_description': written});
        expect(text, contains('\n牛肉面 → $unnamed\n'));
        final (updated, stored) = noodles.updates.single;
        expect(updated, noodles.meals.single.id);
        expect(stored['meal_description'], written,
            reason: 'stored as the model wrote it');
        expect(mealDescription(stored, fallback: l10n.nlUnnamedMeal), unnamed,
            reason: 'what the meal card then shows');
      }
      // A correction with no name at all, or a blank one, keeps the
      // stored name, so the line's '牛肉面 → 牛肉面' is what the card then
      // shows (hunt r2nlchat-5).
      for (final analysis in [
        {'is_food': true, 'total_calories': 500},
        {'is_food': true, 'total_calories': 500, 'meal_description': null},
        {'is_food': true, 'total_calories': 500, 'meal_description': '  '},
      ]) {
        final (text, noodles) = await correct(analysis);
        expect(text, contains('\n牛肉面 → 牛肉面\n'));
        expect(noodles.meals.single.analysis['meal_description'], '牛肉面',
            reason: '$analysis');
      }
    });

    // Review: a stored meal_description that is not text (a model's
    // new_meal or correction JSON is stored as it came) is no name on every
    // card (format.mealDescription) and in Edit meal; the chat printed it
    // raw ('42', '[牛肉面]') in the delete modal, its snackbar, the
    // correction line and the added-meal card.
    test('${l10n.localeName}: a description that is not text is $unnamed, '
        'as on the cards', () async {
      final e = DefaultNlExecutor(dao, analyzer, settings, l10n: l10n);
      final lunch = dao.seed('', 400, time: '12:30 PM', analysis: {
        'is_food': true,
        'meal_description': 42,
        'total_calories': 400,
      });
      final dinner = dao.seed('', 250, time: '06:00 PM', analysis: {
        'is_food': true,
        'meal_description': ['牛肉面'],
        'total_calories': 250,
      });
      final named = dao.seed('牛肉面', 500, time: '08:00 PM');
      final snapshot = await dao.recentMeals();
      expect([for (final m in snapshot) m.id], [lunch, dinner, named]);
      for (final m in snapshot.take(2)) {
        expect(mealDescription(m.analysis, fallback: l10n.nlUnnamedMeal),
            unnamed, reason: 'what the meal card shows');
      }

      final renamed = (await e.executeParsed([
        {
          'intent': 'correction',
          'meal_index': 0,
          'analysis': {'is_food': true, 'total_calories': 600, 'meal_description': '面条'},
        },
      ], 'x', snapshot))
          .single
          .text;
      expect(renamed, contains('\n$unnamed → 面条\n'));
      // Each write over 牛肉面 is its own request about the meal as named
      // then: a fix built from an older view of a meal changed since is
      // not applied (hunt r2nlchat-4).
      final unnamedNow = <String>[];
      for (final written in [
        42,
        ['面条'],
        {'name': '面条'},
        true,
      ]) {
        final noodles = FakeDao();
        noodles.seed('牛肉面', 500, time: '08:00 PM');
        final text = (await DefaultNlExecutor(noodles, analyzer, settings,
                    l10n: l10n)
                .executeParsed([
          {
            'intent': 'correction',
            'meal_index': 0,
            'analysis': {'is_food': true, 'total_calories': 500, 'meal_description': written},
          },
        ], 'x', await noodles.recentMeals()))
            .single
            .text;
        expect(text, contains('\n牛肉面 → $unnamed\n'),
            reason: '$written is stored as is, and the card reads it unnamed');
        expect(
            mealDescription(noodles.updates.single.$2,
                fallback: l10n.nlUnnamedMeal),
            unnamed);
        unnamedNow.add(text);
      }

      final staged = (await e.executeParsed([
        {'intent': 'delete', 'meal_indices': [0, 1]},
      ], 'x', snapshot))
          .single;
      expect(staged.pendingDeleteIds, [lunch, dinner]);
      expect(staged.pendingDeleteLabels, [lunchLabel, dinnerLabel]);
      expect(staged.text, contains('\n• $lunchLabel\n• $dinnerLabel\n'));
      final done = await e.confirmPendingDelete([lunch, dinner]);
      expect(done, endsWith('\n• $lunchLabel\n• $dinnerLabel'));

      final added = (await e.executeParsed([
        {
          'intent': 'new_meal',
          'analysis': {'is_food': true, 'total_calories': 300, 'meal_description': 42},
        },
        // At 7:00 PM: the reply shows the clock, and 42 is looked for below.
      ], 'x', const [], now: DateTime(2026, 7, 17, 19)))
          .single
          .text;
      expect(added, startsWith('$addedAt\n\n🍽️ $unnamed\n'));

      for (final text in [renamed, ...unnamedNow, staged.text, done, added]) {
        expect(text, isNot(contains('42')));
        expect(text, isNot(contains('[')));
        expect(text, isNot(contains('{')));
        expect(text, isNot(contains('true')));
      }
    });
  }

  // The model sent the changed numbers only, with no meal_description:
  // the write erased the name while the reply said it was kept ('白粥 →
  // 白粥'), and Today then listed 未命名的一餐 (hunt r2nlchat-5). Edit
  // meal's note path reads a missing description the same way
  // (MealCorrectionProposal.description: null keeps the current one).
  // telegram_bot.py is the same.
  group('a correction without a name keeps the stored one', () {
    Map<String, dynamic> porridge() => {
          'is_food': true,
          'meal_description': '白粥',
          'total_calories': 150,
          'total_protein_g': 4,
          'total_carbs_g': 32,
          'total_fat_g': 1,
          'food_items': [
            {'name': '白粥', 'estimated_calories': 150},
          ],
        };
    Map<String, dynamic> twoBowls([Map<String, dynamic> extra = const {}]) => {
          'intent': 'correction',
          'meal_index': 0,
          'analysis': {
            'is_food': true,
            'food_items': [
              {'name': '白粥', 'estimated_calories': 300},
            ],
            'total_calories': 300,
            ...extra,
          },
        };

    test('missing, null or blank: the name stays, and the line is true',
        () async {
      for (final extra in <Map<String, dynamic>>[
        {},
        {'meal_description': null},
        {'meal_description': '   '},
      ]) {
        final meals = FakeDao();
        final id =
            meals.seed('白粥', 150, time: '08:00 AM', analysis: porridge());
        final replies = await DefaultNlExecutor(meals, analyzer, settings,
                l10n: AppLocalizationsZh())
            .executeParsed(
                [twoBowls(extra)], '早饭的粥改成两碗', await meals.recentMeals());
        expect(replies.single.applied, isTrue);
        expect(replies.single.text, contains('\n白粥 → 白粥\n'),
            reason: '$extra');
        final stored = meals.byId(id).analysis;
        expect(stored['meal_description'], '白粥', reason: '$extra');
        expect(stored['total_calories'], 300);
        expect(mealDescription(stored, fallback: '未命名的一餐'), '白粥');
      }
    });

    test('a name the model sends still renames', () async {
      final id = dao.seed('白粥', 150, time: '08:00 AM', analysis: porridge());
      final replies = await exec.executeParsed(
          [twoBowls({'meal_description': '牛肉面'})], '早饭其实是牛肉面',
          await dao.recentMeals());
      expect(replies.single.text, contains('\n白粥 → 牛肉面\n'));
      expect(dao.byId(id).analysis['meal_description'], '牛肉面');
    });

    test('a meal with no name gains none', () async {
      final id = dao.seed('', 150, time: '08:00 AM',
          analysis: porridge()..remove('meal_description'));
      final replies = await exec.executeParsed(
          [twoBowls()], '早饭的粥改成两碗', await dao.recentMeals());
      expect(replies.single.text, contains('\n未命名的一餐 → 未命名的一餐\n'));
      expect(dao.byId(id).analysis.containsKey('meal_description'), isFalse);
    });

    test('the name kept is the row as it is now, not the prompt snapshot',
        () async {
      final id = dao.seed('白粥', 150, time: '08:00 AM', analysis: porridge());
      final snapshot = await dao.recentMeals(); // the prompt's view
      // A write that marks no meal corrected (a restaurant lookup's) lands
      // while the request is out, renaming the meal.
      final snap = (await dao.mealSnapshot(id))!;
      expect(
          await dao.applyAssist(id,
              expectedRaw: snap.rawAnalysis,
              analysis: {...porridge(), 'meal_description': '小米粥'}),
          isTrue);
      final replies = await exec.executeParsed(
          [twoBowls()], '早饭的粥改成两碗', snapshot);
      expect(replies.single.applied, isTrue);
      expect(dao.byId(id).analysis['meal_description'], '小米粥');
      expect(replies.single.text, contains('\n白粥 → 小米粥\n'));
    });
  });

  test('invalid index, no food, type-first and AI-error lines are Chinese',
      () async {
    dao.seed('白粥', 150);
    final snapshot = await dao.recentMeals();
    final bad = await exec.executeParsed(
        [{'intent': 'correction', 'meal_index': 7, 'analysis': roastDuckAnalysis}],
        'x', snapshot);
    expect(bad.single.text, '❌ 没弄清你说的是哪一餐。请说出食物名，例如「那碗面」。');

    final noFood = await exec.executeParsed(
        [{'intent': 'new_meal', 'analysis': {'is_food': false}}], 'x', snapshot);
    expect(noFood.single.text, '🚫 这段描述里没有识别出食物。');

    expect((await exec.describeMeal('   ')).error, '先输入你吃了什么。');

    analyzer.next = null; // transport/parse failure folded to null
    expect((await exec.handleText('hi')).single.text, '❌ 联系 AI 失败，请重试。');
    expect((await exec.describeMeal('two eggs')).error, '❌ 联系 AI 失败，请重试。');
  });

  test('added-meal header is Chinese; model-authored chat passes through',
      () async {
    final added = await exec.executeParsed(
        [{'intent': 'new_meal', 'analysis': roastDuckAnalysis}], 'x', const []);
    expect(added.single.text, startsWith('✅ 已添加手动记录的一餐：'));
    final chat = await exec.executeParsed(
        [{'intent': 'chat', 'reply': 'Sure thing!'}], 'x', const []);
    expect(chat.single.text, 'Sure thing!');
  });

  // Run 7 (L5): the card under that header was English — '📊 This meal:
  // ~780 kcal', 'P: | C: | F:' and a Telegram-era 'reply with a correction'.
  test('the whole added-meal card is Chinese, not just its header', () async {
    final added = await exec.executeParsed(
        [{'intent': 'new_meal', 'analysis': roastDuckAnalysis}], 'x', const []);
    final text = added.single.text;
    expect(text, contains('  • 烧鸭饭：~780 千卡'));
    expect(text, contains('📊 这一餐：~780 千卡'));
    expect(text, contains('🥩 蛋白 35g | 🍞 碳水 90g | 🧈 脂肪 28g'));
    expect(text, contains('    蛋白 35g | 碳水 90g | 脂肪 28g'));
    for (final english in ['This meal', 'kcal', 'reply', 'P:', 'C:', 'F:']) {
      expect(text, isNot(contains(english)), reason: english);
    }
  });

  test('the added-meal item-sum warning is Chinese and asks for no reply',
      () async {
    final added = await exec.executeParsed([
      {
        'intent': 'new_meal',
        'analysis': {
          'is_food': true,
          'meal_description': '苹果',
          'total_calories': 300,
          'food_items': [
            {'name': '苹果', 'estimated_calories': 95},
          ],
        },
      }
    ], 'x', const []);
    final text = added.single.text;
    expect(text, contains('⚠️ 各项食物合计约 95 千卡，但这一餐总计约 300 千卡'));
    expect(text, contains('「今天」'));
    expect(text, isNot(contains('reply')));
    expect(text, isNot(contains('kcal')));
  });

  test('the quota-pause refusal is Chinese in Describe and in Fix', () async {
    await settings
        .setQuotaPauseUntil(DateTime.now().add(const Duration(hours: 3)));
    // Describe's page asks before it sends; one that was in line already
    // gets one sentence for its row.
    expect((await exec.describeMeal('两个鸡蛋')).error,
        startsWith('❌ Gemini 今天的额度已用完'));
    final described = exec.noteRefusal()!;
    final fixed = (await exec.handleText('那碗面改成 500 千卡')).single.text;
    for (final text in [described, fixed]) {
      expect(text, startsWith('⏸️ Gemini 暂停中。'));
      expect(text, contains('免费额度已用完'));
      expect(text, contains('小时'));
      expect(text, isNot(contains('Gemini is paused right now')));
      expect(text, isNot(contains('so I did not send')));
      expect(text, isNot(contains('T')), reason: 'no ISO "T" in the time');
    }
    expect(analyzer.lastPrompt, isNull); // still NO model call
  });

  // The time lane's C18 rule (#65): a time the app shows is dayTimeLabel's
  // — 今天 / 明天, 24-hour in Chinese, the phone's clock in English — as
  // the add flow's and Settings' quota pause read. This refusal printed a
  // raw local 'yyyy-MM-dd HH:mm' instead (hunt 2026-12-12).
  group('the quota-pause refusal names the day as the add flow does', () {
    final zh = AppLocalizationsZh();
    final en = AppLocalizationsEn();
    final now = DateTime(2026, 7, 17, 9);
    final endsToday = DateTime(2026, 7, 17, 21, 30);
    final endsTomorrow = DateTime(2026, 7, 18, 7);

    test('zh: 今天 / 明天, 24-hour whatever the phone uses', () {
      for (final use24h in const [false, true]) {
        expect(quotaPauseMessage(endsToday, zh, now: now, use24h: use24h),
            contains('暂停到 今天 21:30（还剩约 12 小时 30 分）'));
        expect(quotaPauseMessage(endsTomorrow, zh, now: now, use24h: use24h),
            contains('暂停到 明天 07:00（还剩约 22 小时 00 分）'));
      }
    });

    test('en: Today / Tomorrow on the phone\'s 12- or 24-hour clock', () {
      expect(quotaPauseMessage(endsToday, en, now: now, use24h: false),
          contains('paused until Today 9:30 PM (about 12h30m remaining)'));
      expect(quotaPauseMessage(endsTomorrow, en, now: now, use24h: false),
          contains('paused until Tomorrow 7:00 AM (about 22h00m remaining)'));
      expect(quotaPauseMessage(endsToday, en, now: now, use24h: true),
          contains('paused until Today 21:30 (about 12h30m remaining)'));
      expect(quotaPauseMessage(endsTomorrow, en, now: now, use24h: true),
          contains('paused until Tomorrow 07:00 (about 22h00m remaining)'));
    });

    test('an end stored in UTC reads as the local day and clock', () {
      for (final l in [zh, en]) {
        expect(
            quotaPauseMessage(endsTomorrow.toUtc(), l, now: now, use24h: true),
            quotaPauseMessage(endsTomorrow, l, now: now, use24h: true));
      }
    });

    test('Describe, Fix meals and an Edit meal note, in zh and en', () async {
      // What GeminiAnalyzer arms: no pause runs further out than that
      // (AppSettings.quotaPauseMaxSpan, h1213 r3time3-3).
      final now = DateTime.now();
      final until = now.add(GeminiAnalyzer.dailyQuotaCooldown);
      await settings.setQuotaPauseUntil(until);
      final sameDay = isoDate(until) == isoDate(now);
      for (final (l, day) in [
        (AppLocalizationsZh(), sameDay ? '暂停到 今天 ' : '暂停到 明天 '),
        (AppLocalizationsEn(),
            sameDay ? 'paused until Today ' : 'paused until Tomorrow '),
      ]) {
        final e = DefaultNlExecutor(dao, analyzer, settings, l10n: l);
        final label = dayTimeLabel(l, until);
        for (final text in [
          (await e.handleText('那碗面改成 500 千卡')).single.text,
          e.noteRefusal()!,
        ]) {
          expect(text, contains(day));
          expect(text, contains(label), reason: 'the add flow\'s own label');
          expect(text, isNot(contains(isoDate(until))));
        }
        expect((await e.describeMeal('两个鸡蛋')).error,
            '❌ ${l.errQuotaPausedText(label)}');
      }
      expect(analyzer.lastPrompt, isNull); // still NO model call
    });
  });

  test('missing key refusal is Chinese and names Settings', () async {
    SharedPreferences.setMockInitialValues(const {});
    final keyless = await AppSettings.load(
        prefs: await SharedPreferences.getInstance(), keyStore: MemoryKeyStore());
    await keyless.setProvider(AiProvider.qwen);
    final e = DefaultNlExecutor(dao, analyzer, keyless, l10n: AppLocalizationsZh());
    final text = (await e.handleText('记一杯拿铁')).single.text;
    expect(text, contains('Qwen'));
    expect(text, contains('「设置」'));
    expect(text, isNot(contains('Settings')));
    expect(analyzer.lastPrompt, isNull);
  });

  test('without an injected l10n the language follows the live setting',
      () async {
    final live = DefaultNlExecutor(dao, analyzer, settings);
    dao.seed('白粥', 150);
    final snapshot = await dao.recentMeals();
    final action = [{'intent': 'correction', 'meal_index': 9, 'analysis': roastDuckAnalysis}];
    await settings.setAppLanguage('en');
    expect((await live.executeParsed(action, 'x', snapshot)).single.text,
        AppLocalizationsEn().nlInvalidMealIndex);
    await settings.setAppLanguage('zh'); // switched at runtime, same executor
    expect((await live.executeParsed(action, 'x', snapshot)).single.text,
        AppLocalizationsZh().nlInvalidMealIndex);
  });
  test('delete refusals are Chinese: no meals, no indices, no match', () async {
    final noMeals = await exec.executeParsed(
        [{'intent': 'delete', 'meal_indices': [0]}], '删除', const []);
    expect(noMeals.single.text, '❌ 最近 7 天没有可以删除的餐。');

    dao.seed('白粥', 150);
    final snapshot = await dao.recentMeals();
    final which = await exec.executeParsed([{'intent': 'delete'}], '删除', snapshot);
    expect(which.single.text, '❌ 没弄清要删除哪几餐，请说得具体一点。');
    expect(which.single.needsDeleteConfirmation, isFalse);

    final noMatch = await exec.executeParsed(
        [{'intent': 'delete', 'meal_indices': [7]}], '删除', snapshot);
    expect(noMatch.single.text, '❌ 在最近的记录里没有找到对应的餐。');
    expect(dao.deletedIds, isEmpty);
  });

  test('correction refusals are Chinese: no meals, silent-delete guard',
      () async {
    final noMeals = await exec.executeParsed(
        [{'intent': 'correction', 'meal_index': 0, 'analysis': roastDuckAnalysis}],
        '改', const []);
    expect(noMeals.single.text, '❌ 最近 7 天没有可以修改的餐。');

    dao.seed('白粥', 150);
    final snapshot = await dao.recentMeals();
    final guarded = await exec.executeParsed(
        [{'intent': 'correction', 'meal_index': 0, 'analysis': {'is_food': false}}],
        '改', snapshot);
    expect(guarded.single.text, startsWith('❌ AI 的回答无法使用，所以这一餐没有修改。'));
    expect(guarded.single.text, contains('780 千卡'));
    expect(guarded.single.text, isNot(contains('kcal')));
    expect(dao.updates, isEmpty, reason: 'the guard refuses, it does not write');
  });

  test('a fix refused because the meal changed meanwhile is Chinese',
      () async {
    final id = dao.seed('面条', 800);
    final snapshot = await dao.recentMeals(); // the prompt's view
    // An Edit meal save lands while the request is out.
    await dao.updateMealAnalysis(
        id, {'is_food': true, 'meal_description': '面条', 'total_calories': 650});
    final replies = await exec.executeParsed(
        [{'intent': 'correction', 'meal_index': 0, 'analysis': roastDuckAnalysis}],
        '那碗面其实是烧鸭饭', snapshot);
    expect(replies.single.applied, isFalse);
    expect(replies.single.text, '❌ 处理修正期间那一餐被改动了，所以没有应用这次修正。请再发一次。');
    expect(dao.byId(id).analysis['total_calories'], 650);
  });

  test('a fix refused because the meal was deleted meanwhile is Chinese',
      () async {
    final id = dao.seed('面条', 800);
    final snapshot = await dao.recentMeals(); // the prompt's view
    await dao.deleteMeal(id);
    final replies = await exec.executeParsed(
        [{'intent': 'correction', 'meal_index': 0, 'analysis': roastDuckAnalysis}],
        '那碗面其实是烧鸭饭', snapshot);
    expect(replies.single.applied, isFalse);
    expect(replies.single.text, '❌ 处理修正期间那一餐被删除了，所以没有做任何改动。');
  });

  test('weight and activity replies are Chinese with 公斤 / 步 / 公里', () async {
    final weight = await exec.executeParsed(
        [{'intent': 'log_weight', 'weight_kg': 72.5}], '记一下体重', const []);
    expect(dao.savedWeights.single.$2, 72.5);
    expect(weight.single.text, startsWith('⚖️ 已记录 '));
    expect(weight.single.text, endsWith(' 的体重：72.5 公斤。'));
    expect(weight.single.text, isNot(contains('kg')));

    final badWeight = await exec.executeParsed(
        [{'intent': 'log_weight', 'weight_kg': '72.5'}], '记一下体重', const []);
    expect(badWeight.single.text,
        '⚖️ 没有读到有效的体重（30–300 公斤）。试试「我今天 72.5 公斤」。');

    final activity = await exec.executeParsed([
      {'intent': 'log_activity', 'active_calories': 450, 'steps': 8000, 'distance_km': 5},
    ], '跑步', const []);
    expect(dao.savedActivities.single['steps'], 8000);
    expect(activity.single.text,
        startsWith('🏃 已记录活动：450 千卡 · 8,000 步 · 5 公里（'));
    expect(activity.single.text, endsWith('）。'));
    expect(activity.single.text, isNot(contains('kcal')));
    expect(activity.single.text, isNot(contains('steps')));
    expect(activity.single.text, isNot(contains('km')));

    final noActivity = await exec.executeParsed(
        [{'intent': 'log_activity', 'steps': 'many'}], '跑步', const []);
    expect(noActivity.single.text,
        '🏃 没有找到可记录的运动数据。试试「跑了 5 公里，消耗 450 千卡」。');
  });

  test('the Chinese UI reads a bare weigh-in number as kg, imperial stored',
      () async {
    // Imperial is English-only (the Chinese UI is always metric, as on
    // the Body tab): a stored 'imperial' never turns 75 into pounds here
    // (hunt r4input2-1).
    await settings.setUnits('imperial');
    analyzer.next = {'intent': 'log_weight', 'weight_kg': null};
    await exec.handleText('weighed 75');
    expect(dao.savedWeights.single.$2, 75.0);

    // Production resolves the language from settings, not the test seam.
    dao.savedWeights.clear();
    await settings.setAppLanguage('zh');
    final live = createExecutor(dao, analyzer, settings);
    analyzer.next = {'intent': 'log_weight', 'weight_kg': null};
    await live.handleText('weighed 75');
    expect(dao.savedWeights.single.$2, 75.0);
  });

  test('no-action, failure-tally and blank-chat lines are Chinese', () async {
    final nothing = await exec.executeParsed('just a string', 'x', const []);
    expect(nothing.single.text, startsWith('❌ 我没弄明白该做什么。'));

    dao.seed('白粥', 150);
    dao.seed('面条', 550);
    final snapshot = await dao.recentMeals();
    dao.throwOnUpdate = true;
    final one = await exec.executeParsed(
        [{'intent': 'correction', 'meal_index': 0, 'analysis': roastDuckAnalysis}],
        'x', snapshot);
    expect(one.single.text, '❌ 这个请求失败了，请重试。');

    final all = await exec.executeParsed([
      {'intent': 'correction', 'meal_index': 0, 'analysis': roastDuckAnalysis},
      {'intent': 'correction', 'meal_index': 1, 'analysis': roastDuckAnalysis},
    ], 'x', snapshot);
    expect(all.single.text, '❌ 请求的 2 项操作全部失败，请重试。');

    final some = await exec.executeParsed([
      {'intent': 'correction', 'meal_index': 0, 'analysis': roastDuckAnalysis},
      {'intent': 'chat', 'reply': '还在'},
    ], 'x', snapshot);
    expect(some.first.text, '还在', reason: 'model-authored chat passes through');
    expect(some.last.text, '⚠️ 请求的 2 项操作中有 1 项失败——其余已生效。');

    final blank =
        await exec.executeParsed({'intent': 'chat', 'reply': '  '}, 'x', const []);
    expect(blank.single.text, '我不太明白你的意思。试着描述一餐，或者说说要改什么吧！');
  });

  test('describe-meal takes every meal of a Chinese description', () async {
    analyzer.next = {
      'actions': [
        {'intent': 'new_meal', 'analysis': roastDuckAnalysis},
        {'intent': 'new_meal', 'analysis': roastDuckAnalysis},
      ],
    };
    final out = await exec.describeMeal('早上烧鸭饭，晚上一碗粥');
    expect(out.meals, hasLength(2));
  });
}
