/// How long a message without a button stays up (ui/message_time.dart): long
/// enough to read, at four words or Chinese characters a second.
library;

import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/ui/message_time.dart';
import 'package:calorie_tracker/ui/outcome_text.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter/material.dart' show SnackBar, Text;
import 'package:flutter_test/flutter_test.dart';

void main() {
  final AppLocalizations en = AppLocalizationsEn(), zh = AppLocalizationsZh();

  test("a short message keeps a snackbar's four seconds", () {
    expect(shortMessageTime, const SnackBar(content: Text('')).duration);
    for (final line in [
      '',
      'Meal logged: Ramen — ~600 kcal',
      '已记录：红烧肉 —— 约 485 千卡',
      List.filled(16, 'word').join(' '),
      '字' * 16,
    ]) {
      expect(messageTime(line), shortMessageTime, reason: line);
    }
  });

  test('a longer one gets a quarter of a second a word or a character, up to '
      'twelve seconds', () {
    expect(messageTime(List.filled(17, 'word').join(' ')),
        const Duration(milliseconds: 4250));
    expect(messageTime(List.filled(40, 'word').join(' ')),
        const Duration(seconds: 10));
    expect(messageTime('字' * 40), const Duration(seconds: 10));
    expect(messageTime(List.filled(49, 'word').join(' ')), longestMessageTime);
    expect(messageTime('字' * 500), longestMessageTime);
  });

  test('marks between words are not words, and a Latin word in Chinese is '
      'one', () {
    final words = List.filled(20, "can't").join(' ');
    expect(messageTime('$words — › (…) 。'), messageTime(words));
    expect(messageTime('${'字' * 20}，。「」——'), messageTime('字' * 20));
    expect(messageTime('${'字' * 20} Key，${'字' * 3}'),
        const Duration(seconds: 6));
  });

  test('the messages this is for', () {
    // A photo that failed for good.
    const failed = PhotoOutcome(PhotoOutcomeKind.failed, 'x',
        errorKind: AnalysisErrorKind.badResponse);
    expect(messageTime(outcomeSnackbar(en, failed)),
        const Duration(milliseconds: 4500));
    expect(messageTime(outcomeSnackbar(zh, failed)),
        greaterThan(const Duration(seconds: 6)));
    // The longest line about a Photo Coverage run that stopped, 52 words.
    expect(
        messageTime(en.covStoppedNoRetryHttps(
            en.covProgLogging, 1, 3, 'certificate')),
        longestMessageTime);
  });
}
