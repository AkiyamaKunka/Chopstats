import 'package:calorie_tracker/core/cjk_spacing.dart';
import 'package:calorie_tracker/core/shared_generated.dart' show sharedUsChains;
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/ui/outcome_text.dart' show autoScanPausedLine;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  group('joinCjkSpaces', () {
    test('drops a single space between two CJK characters', () {
      expect(joinCjkSpaces('停止发送给 你服务器上的 Claude'), '停止发送给你服务器上的 Claude');
      expect(joinCjkSpaces('豆包 在当前网络地区不可用'), '豆包在当前网络地区不可用');
      // CJK punctuation and full-width forms count as CJK.
      expect(joinCjkSpaces('已停止。 不再'), '已停止。不再');
      expect(joinCjkSpaces('（豆包） 在'), '（豆包）在');
      // Ext-A.
      expect(joinCjkSpaces('㐀 一'), '㐀一');
    });

    test('keeps a space next to a Latin letter, digit or dash', () {
      expect(joinCjkSpaces('停止发送给 Google Gemini'), '停止发送给 Google Gemini');
      expect(joinCjkSpaces('Claude 发送'), 'Claude 发送');
      expect(joinCjkSpaces('约 550 千卡'), '约 550 千卡');
      expect(joinCjkSpaces('已停止 — 不再'), '已停止 — 不再');
    });

    test('leaves double spaces, NBSP and newlines alone', () {
      expect(joinCjkSpaces('豆包  在'), '豆包  在');
      expect(joinCjkSpaces('豆包 在'), '豆包 在');
      expect(joinCjkSpaces('豆包\n在'), '豆包\n在');
    });

    test('is a no-op for English text', () {
      final en = AppLocalizationsEn();
      for (final s in [
        en.aiStopSharingRow('your server’s Claude'),
        en.errRegionBlocked('Google Gemini'),
        'a b  c d',
      ]) {
        expect(joinCjkSpaces(s), s);
      }
    });

    test('the zh provider strings read joined beside a CJK name and spaced '
        'beside a Latin one', () {
      final zh = AppLocalizationsZh();
      expect(
        joinCjkSpaces(zh.aiStopSharingRow(zh.planShortClaude)),
        '停止发送给你服务器上的 Claude',
      );
      expect(
        joinCjkSpaces(zh.aiStopSharingRow('Google Gemini')),
        '停止发送给 Google Gemini',
      );
      expect(joinCjkSpaces(zh.reasonRegionBlocked('豆包')), '豆包在当前网络地区不可用');
      expect(
        joinCjkSpaces(zh.errRegionBlocked('豆包')),
        startsWith('豆包在当前网络地区不可用'),
      );
    });

    // A template check only: it calls joinCjkSpaces itself. The display
    // sites are pinned by cjk_spacing_guard_test.dart, by zh widget tests
    // with a server plan (ui/meal_note_editor, ui/restaurant_assist_settings,
    // ui/watcher_disclosure, ui/assist_source_card, ui/setup_link_flow) and
    // by the autoScanPausedLine group below. nlMissingKey always gets a
    // Latin name today (providerDisplayName), so no site shows it joined.
    test('templates: the eight provider strings #193 left out read joined '
        'beside a server plan, spaced beside a Latin name', () {
      final zh = AppLocalizationsZh();
      final plan = zh.planShortDoubao; // 你服务器上的豆包
      // The card's date is AppFormats.shortDate's: it ends in 日.
      expect(joinCjkSpaces(zh.assistVia(plan, '12月13日')),
          '通过你服务器上的豆包 · 12月13日');
      expect(joinCjkSpaces(zh.assistViaSaved(zh.planShortClaude, '12月13日')),
          '通过你服务器上的 Claude · 12月13日保存的结果');
      // These two are drawn as they are, so their template has no space
      // after the date (usualCardFrom holds a food name the user typed).
      expect(zh.assistContextSaved('12月13日'), '12月13日保存的结果。');
      expect(zh.assistFoundSaved('12月13日'), startsWith('找到了 12月13日保存的结果。'));
      expect(zh.usualCardFrom('红烧 牛肉', '12月13日'),
          '来自你 12月13日记录的「红烧 牛肉」。');
      expect(joinCjkSpaces(zh.mealNoteAsking(plan)), '正在询问你服务器上的豆包…');
      expect(joinCjkSpaces(zh.mealNoteFooter(plan)), contains('会发送给你服务器上的豆包。'));
      expect(joinCjkSpaces(zh.nlMissingKey('豆包')), startsWith('❌ 还没有豆包的 API Key'));
      expect(joinCjkSpaces(zh.restaurantUnsupported(plan)), startsWith('你服务器上的豆包暂不支持此功能。'));
      final watcher = joinCjkSpaces(zh.watcherDisclosureBody(plan, 3));
      expect(watcher, contains('都会发送给你服务器上的豆包，'));
      // The template's other spaces sit beside a digit or a Latin word.
      expect(watcher, contains('最近 3 天内'));
      expect(watcher, contains('（例如 Gemini）'));

      const latin = 'Google Gemini';
      expect(joinCjkSpaces(zh.assistVia(latin, '12月13日')),
          '通过 Google Gemini · 12月13日');
      expect(joinCjkSpaces(zh.mealNoteAsking(latin)), '正在询问 Google Gemini…');
      expect(joinCjkSpaces(zh.mealNoteFooter(latin)), contains('会发送给 Google Gemini。'));
      expect(joinCjkSpaces(zh.nlMissingKey('Qwen')), startsWith('❌ 还没有 Qwen 的 API Key'));
      expect(joinCjkSpaces(zh.restaurantUnsupported(latin)), startsWith('Google Gemini 暂不支持此功能。'));
      expect(joinCjkSpaces(zh.watcherDisclosureBody(latin, 3)),
          contains('都会发送给 Google Gemini，'));
    });
  });

  group('autoScanPausedLine', () {
    setUpAll(() => initializeDateFormatting('zh'));

    String? billing(String provider, String backend) => autoScanPausedLine(
        AppLocalizationsZh(),
        kind: 'billing',
        until: DateTime(2026, 12, 13, 21),
        provider: provider,
        serverBackend: backend,
        now: DateTime(2026, 12, 13, 20));

    test('billing: no space between a server plan and 账户; kept beside a '
        'Latin name', () {
      expect(billing('server', 'doubao'), startsWith('监控相册已暂停：你服务器上的豆包账户的余额'));
      expect(billing('server', 'claude'), startsWith('监控相册已暂停：你服务器上的 Claude 账户的余额'));
      expect(billing('doubao', ''), startsWith('监控相册已暂停：Doubao 豆包账户的余额'));
      expect(billing('gemini', ''), startsWith('监控相册已暂停：Gemini 账户的余额'));
    });
  });

  // assistAppliedSnack and the chip (assistChipApplied, assistChipSuggested)
  // are wrapped whole in joinCjkSpaces, which would also drop a space
  // between two Chinese characters inside the chain's own name. None has
  // one: the brand's own text never changes.
  test('no chain name the assist shows has a space joinCjkSpaces drops', () {
    for (final c in sharedUsChains) {
      for (final v in [c.name, if (c.zhName != null) c.zhName!]) {
        expect(joinCjkSpaces(v), v, reason: c.key);
      }
    }
  });

  // Edit meal note, the food lines: the zh template has no space of its
  // own before {name}, so a Han food name reads as one phrase and the
  // food's own text (a space in it included) is never touched.
  group('mealNoteItemAdded / mealNoteItemRemoved (zh)', () {
    final zh = AppLocalizationsZh();
    final en = AppLocalizationsEn();

    test('a Han food name follows 新增 / 去掉 with no space', () {
      expect(zh.mealNoteItemAdded('红烧肉', '350'), '新增红烧肉，350 千卡');
      expect(zh.mealNoteItemRemoved('红烧肉', '350'), '去掉红烧肉，350 千卡');
    });

    test('a Latin food name does too; en keeps its space', () {
      expect(zh.mealNoteItemAdded('Pizza', '1,250'), '新增Pizza，1,250 千卡');
      expect(zh.mealNoteItemRemoved('Pizza', '1,250'), '去掉Pizza，1,250 千卡');
      expect(en.mealNoteItemAdded('Pizza', '1,250'), 'Added Pizza, 1,250 kcal');
      expect(en.mealNoteItemRemoved('Pizza', '1,250'),
          'Removed Pizza, 1,250 kcal');
    });
  });
}
