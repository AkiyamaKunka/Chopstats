import 'package:calorie_tracker/core/cjk_spacing.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:flutter_test/flutter_test.dart';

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
  });
}
