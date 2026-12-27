/// Copy that must agree with itself (run 7, U23):
/// - the + Log sheet and the no-action reply teach the phrasing the Fix
///   screen recommends (name the food), never meal numbers — those count
///   across the last 7 days, so "meal 2" can rewrite yesterday's lunch;
/// - the API Key page's footer does not say every photo is billed right
///   under the free-tier rows;
/// - no footer says that a key is only on this phone: an iPhone's own
///   backups hold it too;
/// - the Today empty state names Watch Camera Roll exactly as Settings
///   does, and offers the no-AI path too, also with no AI service set up;
/// - plain emphasis instead of ALL CAPS in the strings that shouted;
/// - Chinese quotes a button name or an example in corner brackets 「」,
///   never ASCII straight quotes (L7) nor curly ones (review r171);
/// - review r171 also: a count of one reads as one; no provider-page
///   footer bills every photo; the iCloud-off footer does not say a new
///   iPhone always loses the meals;
/// - the support page (docs/SUPPORT.md, the store listings' support URL)
///   describes the App Store version: since 1.8.0 it names that version's
///   controls as the app does (each later version's too since it went
///   live) and says a backup holds what an export does, and
///   docs/RELEASING.md § 12 names the README's and the slides' release
///   lists by their headings;
/// - the limits the support page and the READMEs give (History's ranges,
///   photos in one share, how long a photo waits, how far back a scan goes,
///   from how much oil and sugar Quick check asks) are the app's own.
library;

import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/core/history_logic.dart' show HistoryRange;
import 'package:calorie_tracker/core/meal_check_logic.dart'
    show MealCheck, readMealCheck;
import 'package:calorie_tracker/core/shared_generated.dart'
    show SharedConstants, sharedFoodDetectionPrompt;
import 'package:calorie_tracker/data/db.dart' show kExportTables;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/analyzer/api_key_chars.dart'
    show apiKeySites;
import 'package:calorie_tracker/services/photo/catch_up_reach.dart'
    show catchUpSendLimit;
import 'package:calorie_tracker/services/photo/watcher.dart'
    show lookbackCutoff, widestLookbackDays;
import 'package:calorie_tracker/ui/described_meals.dart' show DescribedMeals;
import 'package:flutter_test/flutter_test.dart';

void main() {
  final en = AppLocalizationsEn();
  final zh = AppLocalizationsZh();
  final locales = <String, AppLocalizations>{'en': en, 'zh': zh};

  final mealNumber = RegExp(
      r'\bmeal\s*\d|\bfirst meal\b|第\s*[一二三四五六七八九十\d]+\s*[餐顿]');

  test('the Log sheet and the no-action reply name the food, not a number',
      () {
    for (final MapEntry(key: tag, value: l) in locales.entries) {
      for (final text in [l.addFixFooter, l.nlNoActions, l.nlCorrectionUnusable]) {
        expect(mealNumber.hasMatch(text), isFalse, reason: '$tag: $text');
      }
      // No screen numbers the meals, so no reply or tip speaks of a number.
      for (final text in [
        l.nlCorrectedMeal,
        l.nlInvalidMealIndex,
        l.fixNamingTip,
      ]) {
        expect(text, isNot(matches(RegExp('number|index|编号|第'))),
            reason: tag);
      }
    }
    expect(en.addFixFooter, contains('the noodles were roast duck rice'));
    expect(zh.addFixFooter, contains('那碗面其实是烧鸭饭'));
  });

  test('the provider footer does not bill every photo beside a free tier',
      () {
    expect(en.apiProviderFooter, isNot(contains('every photo')));
    expect(en.apiProviderFooter, isNot(contains('billed')));
    expect(en.apiProviderFooter, contains('free tier'));
    expect(en.apiProviderFooter, contains('stored on this phone'));
    expect(zh.apiProviderFooter, isNot(contains('每张照片都是')));
    expect(zh.apiProviderFooter, isNot(contains('按张计费')));
    expect(zh.apiProviderFooter, contains('免费额度'));
  });

  // Review r171: U23 made the API Key page's footer neutral, but the
  // Connection type footer one screen up still said the provider "bills
  // each photo to your account", and the own-server page offered "a
  // pay-per-photo API key" — to a free-tier Gemini or GLM user too.
  test('no provider-page footer says every photo is billed', () {
    for (final text in [en.connectionTypeFooter, en.apiInactiveFooter]) {
      expect(text, isNot(contains('each photo')), reason: text);
      expect(text, isNot(contains('per-photo')), reason: text);
      expect(text, isNot(contains('bills')), reason: text);
    }
    for (final text in [zh.connectionTypeFooter, zh.apiInactiveFooter]) {
      expect(text, isNot(contains('每张照片')), reason: text);
      expect(text, isNot(contains('按张计费')), reason: text);
    }
    expect(en.connectionTypeFooter,
        startsWith('An API key is stored on this phone. Some providers have a '
            'free tier; others charge your account for each request.'));
    expect(zh.connectionTypeFooter,
        startsWith('API Key 保存在这台手机上。有的服务商提供免费额度，有的按次向你的账户计费。'));
    // The own-server sentence is unchanged.
    expect(en.connectionTypeFooter,
        endsWith(' Your own server analyzes photos with the AI configured '
            'on it; this phone keeps only its address and upload key.'));
    expect(zh.connectionTypeFooter,
        endsWith('你自己的服务器用它上面配置的 AI 分析照片；这台手机只保存它的地址和上传密钥。'));
    expect(en.apiInactiveFooter,
        'Your own server is currently active. Pick a provider above to '
        'switch to an API key.');
    expect(zh.apiInactiveFooter, '当前使用的是你自己的服务器。在上方选择一家服务商即可切换为 API Key。');
  });

  // The keys are in the Keychain class that an iPhone's own backups carry
  // (keystore_migration_test: never a this-device class), as
  // docs/PRIVACY.md says. Where a key is stored and who gets it is true on
  // both phones; that it is nowhere else is not.
  test('no footer says that a key is only on this phone', () {
    final onlyHere = RegExp(r'\bonly on this\b|\b(?:phone|device) only\b|'
        r'\bstays on this\b|\bnever leaves\b|'
        '[仅只][^，。]{0,6}(?:本机|手机)|不会离开');
    for (final MapEntry(key: tag, value: l) in locales.entries) {
      for (final text in [
        l.settingsAiFooter,
        l.connectionTypeFooter,
        l.apiProviderFooter,
        l.apiKeyFooterDefault,
        l.apiKeyFooterGemini,
        l.apiKeyFooterOpenai,
        l.apiKeyFooterAnthropic,
        l.apiKeyFooterQwen,
        l.apiKeyFooterDoubao,
        l.apiKeyFooterGlm,
        l.apiKeyFooterDeepseek,
        l.apiKeyFooterXai,
        l.apiKeyFooterOpenrouter,
      ]) {
        expect(text, isNot(matches(onlyHere)), reason: tag);
      }
      // Said once on each page, and not again under every service's key.
      for (final text in [
        l.settingsAiFooter,
        l.connectionTypeFooter,
        l.apiProviderFooter,
      ]) {
        expect(text, matches(RegExp('on this phone|本机|这台手机')), reason: tag);
      }
    }
  });

  test('the Today empty state names Watch Camera Roll as Settings does', () {
    for (final MapEntry(key: tag, value: l) in locales.entries) {
      expect(l.todayEmptyHint, contains(l.settingsRowWatch), reason: tag);
      expect(l.todayEmptyHint, contains(l.fabLog), reason: tag);
      expect(l.todayEmptyHintWatchOn, contains(l.settingsRowWatch),
          reason: tag);
      expect(l.todayEmptyHintWatchOn, contains(l.fabLog), reason: tag);
      // Every other day, the same advice without the switch.
      final watching = l.todayEmptyHintWatching;
      expect(watching, isNot(contains(l.settingsRowWatch)), reason: tag);
      expect(l.todayEmptyHint,
          startsWith(watching.substring(0, watching.length - 1)),
          reason: tag);
    }
    expect(en.todayEmptyHint, contains('by hand'));
    expect(zh.todayEmptyHint, contains('手动输入'));
  });

  test('with no AI service set up, the Today empty state still offers Log, '
      'by hand, and nothing that needs the AI', () {
    for (final MapEntry(key: tag, value: l) in locales.entries) {
      expect(l.todayEmptyHintNoAi, contains(l.fabLog), reason: tag);
      // Watch Camera Roll logs nothing without an AI service, and the Play
      // build, which shows this text too, has no such switch.
      expect(l.todayEmptyHintNoAi, isNot(contains(l.settingsRowWatch)),
          reason: tag);
    }
    expect(en.todayEmptyHintNoAi, contains('by hand'));
    expect(zh.todayEmptyHintNoAi, contains('手动输入'));
  });

  // It is shown while no own server is chosen, which a phone with no AI
  // service set up is too: it said an API key was in use.
  test('the own-server footer does not say what is in use', () {
    expect(en.subInactiveFooter, isNot(contains('active')));
    expect(en.subInactiveFooter, isNot(contains('current')));
    expect(zh.subInactiveFooter, isNot(contains('当前')));
  });

  test('the page behind Test This Provider is named as its row, and its good '
      'verdict sends nobody to a button a failed photo does not have', () {
    for (final MapEntry(key: tag, value: l) in locales.entries) {
      expect(l.diagTitle, l.testProvider, reason: tag);
      // Analyze again is for photos judged not food, and the Play version
      // has neither it nor Retry all.
      expect(l.diagVerdictOk, isNot(contains(l.covAnalyzeAgain)), reason: tag);
      expect(l.diagVerdictOk, isNot(contains(l.covRetryAll)), reason: tag);
    }
  });

  // The help said that drinks and order screenshots land under "Judged not
  // food", long after the prompt counted both as food.
  test('the help of Judged not food names nothing the AI counts as food', () {
    expect(sharedFoodDetectionPrompt, contains('Beverages COUNT as food'));
    expect(sharedFoodDetectionPrompt, contains('takeout/delivery ORDER'));
    expect(en.covNotFoodHelp.toLowerCase(),
        isNot(matches('drink|beverage|order|receipt|screenshot')));
    expect(zh.covNotFoodHelp, isNot(matches('饮|订单|外卖|小票|截图')));
    // What it advises is on the page: Analyze again, or a tap on a photo.
    expect(en.covNotFoodHelp, contains('"${en.covAnalyzeAgain}"'));
    expect(zh.covNotFoodHelp, contains('「${zh.covAnalyzeAgain}」'));
  });

  // Review r171: Log all on one never-scanned photo asked "Log 1 photo?",
  // then said "Logging done (1 photos)."; the summary card read "1 logged
  // as meals · … · 1 leftover photos".
  test('a count of one reads as one', () {
    expect(en.covDone(en.covProgLogging, 1), 'Logging done (1 photo).');
    expect(en.covDone(en.covProgLogging, 3), 'Logging done (3 photos).');
    expect(en.covLoggedAsMeals(1), '1 logged as a meal');
    expect(en.covLoggedAsMeals(0), '0 logged as meals');
    expect(en.covLoggedAsMeals(5), '5 logged as meals');
    expect(en.covLeftoverCount(1),
        '1 leftover photo (deducted from its meal)');
    expect(en.covLeftoverCount(2),
        '2 leftover photos (deducted from their meal)');
    // These four printed 'meal(s)', 'action(s)' and 'item(s)'.
    expect(en.nlDeleteAsk(1), '🗑️ Delete 1 meal?');
    expect(en.nlDeleteAsk(2), '🗑️ Delete 2 meals?');
    expect(en.nlDeletedMeals(1), '🗑️ Deleted 1 meal:');
    expect(en.nlDeletedMeals(2), '🗑️ Deleted 2 meals:');
    expect(en.nlSomeActionsFailed(1, 2),
        '⚠️ 1 of 2 requested actions failed — the rest were applied.');
    expect(en.assistChipApplied('Chipotle', 1),
        'Chipotle numbers used for 1 item');
    expect(en.assistChipApplied('Chipotle', 5),
        'Chipotle numbers used for 5 items');
    // Chinese has no plural forms: unchanged.
    expect(zh.covDone('记录', 1), '记录完成（1 张照片）。');
    expect(zh.covLoggedAsMeals(1), '已记录 1 餐');
    expect(zh.covLeftoverCount(1), '1 张剩菜照片（已从原餐扣除）');
    expect(zh.nlDeleteAsk(1), '🗑️ 删除 1 餐？');
    expect(zh.nlDeletedMeals(1), '🗑️ 已删除 1 餐：');
    expect(zh.nlSomeActionsFailed(1, 2), '⚠️ 请求的 2 项操作中有 1 项失败——其余已生效。');
    expect(zh.assistChipApplied('Chipotle', 5),
        '已采用 Chipotle 公布的数值（5 项）');
  });

  // A count is a plural in the ARB ('{count, plural, …}'), never '(s)'.
  test('no English string prints "(s)"', () {
    final arb = (jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
            as Map)
        .cast<String, Object?>();
    for (final MapEntry(:key, :value) in arb.entries) {
      if (key.startsWith('@') || value is! String) continue;
      expect(value, isNot(contains('(s)')), reason: key);
    }
  });

  // Review r171: the footer shown while iCloud Backup copies nothing said
  // the meals "would not come back … on a new iPhone". The meal database
  // is in the iPhone's own backups (only the local store is excluded), so
  // a new iPhone restored from one, or given this one's data by a
  // transfer, does get them back.
  test('the iCloud Backup off footer says when a new iPhone loses the meals',
      () {
    expect(en.backupICloudFooterOff,
        startsWith('Nothing is being copied to iCloud Drive, so your meals '
            'would not come back after a reinstall, or on a new iPhone that '
            "does not get this iPhone's data from a backup or a transfer."));
    expect(zh.backupICloudFooterOff,
        startsWith('现在没有任何内容复制到 iCloud 云盘，所以重新安装动筷日记后，'
            '或者在没有从这台 iPhone 的备份恢复或传输数据的新 iPhone 上，'
            '你的餐食都不会回来。'));
    // Still points to an export first (backup_settings_test).
    expect(en.backupICloudFooterOff, contains('export a file'));
    expect(zh.backupICloudFooterOff, contains('导出'));

    // The fact the copy rests on: the one folder kept out of device
    // backups is the local store, and the database lives elsewhere.
    final appDelegate =
        File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect('isExcludedFromBackup = true'.allMatches(appDelegate),
        hasLength(1));
    expect(appDelegate, contains('func prepareLocalStore('));
    expect(File('lib/data/db.dart').readAsStringSync(),
        contains(r"'${await getDatabasesPath()}/$kDatabaseFileName'"));
  });

  // Review r171: after a bulk action the Chinese snackbar read
  // 记录中完成（3 张照片） or 重试中在第 2/5 张后停止. The label is the
  // action's name said before 完成 / 停止, so in Chinese it is the verb
  // itself; and the English one sent failures to "the Failed list", which
  // the screen calls Failed earlier.
  test('the coverage snackbars name the action and the list as the screen '
      'does', () {
    expect(zh.covDone(zh.covProgLogging, 3), '记录完成（3 张照片）。');
    expect(zh.covDoneFailures(zh.covProgRetrying, 1, 3),
        '重试完成 —— 3 张中有 1 张无法处理（已保留在「之前失败」列表中以便重试）。');
    expect(zh.covStoppedLast(zh.covProgReanalyzing, 2, 5, '原因'),
        '重新分析到第 2 张时停止了（共 5 张）：原因');
    expect(en.covFailedEarlier(3), startsWith('Failed earlier'));
    expect(en.covDoneFailures(en.covProgRetrying, 1, 3),
        'Retrying done — 1 of 3 could not be processed (kept in the Failed '
        'earlier list for retry).');
  });

  test('no ALL-CAPS emphasis in the strings that used it', () {
    final shouting = RegExp(r'\b[A-Z]{3,}\b');
    for (final text in [
      en.leftoverPickPhoto,
      en.settingsDataFooter,
      en.diagPhotoTempFail,
      en.diagPhotoPermFail,
      en.diagQuotaPaused,
      en.diagFixRecopyKey,
      en.covLimitedAccess,
      en.apiProviderFooter,
    ]) {
      final words = shouting
          .allMatches(text)
          .map((m) => m[0]!)
          .where((w) => w != 'API')
          .toList();
      expect(words, isEmpty, reason: text);
    }
  });

  // L7 (run 7) turned the zh ASCII quotes into 「」 in nine strings; the
  // restaurant consent's Brand only bullet (PR #19) and the Fix screen's
  // intro and hint were missed (review 2026-11-11, round 2).
  test('Chinese quotes in corner brackets, never ASCII straight quotes', () {
    final arb = jsonDecode(File('lib/l10n/app_zh.arb').readAsStringSync())
        as Map<String, dynamic>;
    final straight = [
      for (final e in arb.entries)
        if (!e.key.startsWith('@') &&
            e.value is String &&
            (e.value as String).contains('"'))
          e.key,
    ];
    expect(straight, isEmpty);
    expect(zh.restaurantConsentBrandOnly,
        startsWith('「${zh.restaurantConsentBrandOnlyButton}」'));
    expect(zh.fixIntro, contains('（「那碗面」、「早餐」、「600 千卡那个」）'));
    expect(zh.fixHint, '例如：「那碗面其实是烧鸭饭」\n或「删除刚才那杯咖啡」');
  });

  // Review r171 (2026-11-12): the check above sees only ASCII quotes, so
  // fifteen control names still sat in curly quotes — Test This Provider
  // read 「测试当前服务」 in six strings and “测试当前服务” in three, and
  // autoScanPausedBilling and errLeftoverUnsure are new on main.
  test('Chinese quotes in corner brackets, never curly quotes either', () {
    final arb = jsonDecode(File('lib/l10n/app_zh.arb').readAsStringSync())
        as Map<String, dynamic>;
    final curly = [
      for (final e in arb.entries)
        if (!e.key.startsWith('@') &&
            e.value is String &&
            (e.value as String).contains(RegExp('[“”]')))
          e.key,
    ];
    expect(curly, isEmpty);

    // Each bracketed name is the control's own label, so the two cannot
    // drift apart unnoticed.
    final fromPhotos = '「${zh.fabLog} › ${zh.addFromPhotos}」';
    expect(zh.autoScanPausedKey('9:00'), contains('「${zh.testProvider}」'));
    expect(zh.autoScanPausedModelMissing('9:00'),
        contains('「${zh.testProvider}」'));
    for (final text in [
      zh.autoScanPausedRegion('OpenAI', '9:00'),
      zh.autoScanPausedBilling('OpenAI', '9:00'),
      zh.autoScanPausedAccount('OpenAI', '9:00'),
    ]) {
      expect(text, contains('「${zh.testProvider}」'));
      expect(text, contains(fromPhotos));
    }
    expect(zh.errLeftoverUnsure, contains('「${zh.addLeftover}」'));
    for (final text in [
      zh.diagTextOk,
      zh.diagTextBadDetail,
      zh.diagTextBadPhotoAlsoFailed,
    ]) {
      expect(text, contains('「${zh.addDescribe}」'));
      expect(text, contains('「${zh.addFix}」'));
    }
    expect(zh.serverLoginFooter, contains('「${zh.connectClaude}」'));
    expect(zh.outcomeRetryLaterMsg('超时'), contains('「${zh.retry}」'));
    expect(zh.diagConfidenceIntro, contains('「${zh.restaurantModeAuto}」'));
    expect(zh.diagPhotoNotFood,
        contains('「${zh.diagGlassesOutcomeNotFood}」'));
    // Labels shown with a value after them are named without it: the
    // 之前失败（3） header and the background scans' 最后一步：… line.
    expect(zh.covFailedEarlier(3), startsWith('之前失败'));
    expect(zh.covDoneFailures('重试', 1, 3), contains('「之前失败」'));
    expect(zh.diagBgRunKilled('读取照片'), contains('最后一步：'));
    expect(zh.diagBgRunsIntro, contains('「最后一步」'));
  });

  // Review r171: docs/SUPPORT.md is the support URL of both store listings
  // and describes the App Store version. Its export list left out
  // activities (1.6.0's export has them), and "uninstall Chopstats; that
  // removes everything it stored on the phone" is not so: iOS can keep
  // Keychain items after an app is deleted. iCloud Backup, the pictures in
  // an export, Choose File…, Remove this key and Correct with a note came
  // with 1.8.0: their text waited in docs/RELEASING.md § 12 until 1.8.0 was
  // in the App Store, and the page has it since, so the check that the page
  // named none of those controls went, and these check the page itself.
  group('the support page', () {
    String flat(String path) =>
        File(path).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');
    final support = flat('../docs/SUPPORT.md');
    final releasing = flat('../docs/RELEASING.md');
    const heading = '## 12. The support page';
    // § 12 up to the next level-2 heading (" ## " once flattened).
    final s12 = () {
      final at = releasing.indexOf(heading);
      if (at < 0) return '';
      final next = releasing.indexOf(' ## ', at + heading.length);
      return releasing.substring(at, next < 0 ? releasing.length : next);
    }();

    /// The page's text from [from] up to [to].
    String part(String from, String to) {
      final at = support.indexOf(from);
      if (at < 0) return '';
      final end = support.indexOf(to, at);
      return support.substring(at, end < 0 ? support.length : end);
    }

    test('lists what an export holds, and what uninstalling leaves', () {
      expect(support, contains('workouts and activities'));
      expect(support,
          isNot(contains('that removes everything it stored on the phone')));
      expect(support,
          contains('iOS can keep API keys in the Keychain after an app is '
              'deleted'));
      expect(support,
          contains('first clear each key you entered in Settings › AI '
              'Provider'));
    });

    test("names 1.8.0's controls as the app does", () {
      for (final label in [
        en.backupRowICloud,
        en.backupRowDelete,
        en.backupTurnOffDelete,
        en.backupTurnOffKeep,
        en.importChooseFile,
        en.importFromClipboard,
        en.settingsRowImport,
        en.settingsRowExport,
        en.settingsSectionData,
        // Review of PR 78: the row that removes a key kept without its
        // server address, which clearing the empty field cannot.
        en.serverKeyRemoveKept,
        en.serverUploadKeyLabel,
        en.subPageTitle,
        // Correct with a note, and removing a note. Since 1.10.0 a screen
        // reader names a note's × by how the note starts, and so does the
        // page's example.
        en.mealNoteHeader,
        en.mealNoteSend,
        '*${en.mealNoteRemoveNamed('the pork was lean')}*',
        en.editorTitleEdit,
        en.save,
      ]) {
        expect(support, contains(label), reason: label);
      }
      expect(en.serverKeyUnknownHostField,
          startsWith('Saved without its server address'));
      expect(support, contains('*Saved without its server address*'));
      expect(support, contains('Uninstalling does not delete it'));
      expect(support, contains('iCloud Drive › Chopstats'));
    });

    // iPhone 1.9.0 went live on 2026-12-07, and the page took what it
    // added that a user may ask about: Edit meal's calories and protein,
    // carbs and fat that move together, near-copy photos sent once (and
    // how to log one anyway or turn the rule off), the background scan
    // that checks the photos just taken first, its Not scheduled, Today's
    // count of photos not checked, with Retry, and Recent background scans.
    test("names 1.9.0's controls as the app does", () {
      for (final label in [
        en.settingsRowSkipNearCopies,
        en.editorSimilarLogSeparately,
        en.editorSimilarPhotos(1),
        en.settingsRowBackgroundScan,
        en.backgroundScanNotScheduled,
        en.retry,
        en.diagBgRunsTitle,
        en.testProvider,
        en.settingsRowCoverage,
        en.settingsRowWatch,
        en.editorTitleEdit,
      ]) {
        expect(support, contains(label), reason: label);
      }
      // The paths to them, as the page writes them: "Photos" alone is on
      // the page anyway (iOS Settings › Privacy & Security › Photos).
      for (final path in [
        'Settings › ${en.settingsSectionPhotos} › '
            '**${en.settingsRowSkipNearCopies}**',
        'Settings › ${en.settingsSectionPhotos} › '
            '**${en.settingsRowBackgroundScan}** reads '
            '*${en.backgroundScanNotScheduled}*',
      ]) {
        expect(support, contains(path), reason: path);
      }
      expect(support, contains('4 kcal for each gram of protein or carbs, 9 '
          'for each gram of fat'));
      expect(support, contains('within 3 minutes of each other'));
      expect(support, contains('checks the photos you just took first'));
    });

    // The Chinese part stands on its own, for someone the app sends there
    // (Settings › Help & Feedback), so it names the controls as the
    // Chinese app spells them.
    test('has a Chinese part that names the controls as the app does', () {
      expect(support, contains('[中文](#中文)'));
      final at = support.indexOf('## 中文');
      expect(at, isNonNegative);
      for (final path in [
        '「${zh.tabSettings} › ${zh.settingsRowAiProvider}」',
        '「${zh.testProvider}」',
        '「${zh.tabSettings} › ${zh.settingsRowCoverage}」',
      ]) {
        expect(support.substring(at), contains(path), reason: path);
      }
    });

    // What a user of 1.10.0 may ask about: the card after a photo, a
    // food's Portion and Estimate again, a tap on Background scan, which
    // opens what the last scans did, the app's words for an account that is
    // out of credit, and the version at the bottom of Settings. Also where
    // the photos from before the update are: its first scan keeps to the
    // look-back window (catch_up_reach_test), and Today says nothing of the
    // older ones.
    test("names 1.10.0's controls as the app does", () {
      for (final label in [
        '**${en.mealCheckTitle}**',
        '**${en.editorPortionLabel}**',
        '**${en.editorEstimateAgain}**',
        '**${en.tabHistory}**',
        'A tap on that row opens *${en.diagBgRunsTitle}*',
        'Please include the version shown at the bottom of '
            '${en.tabSettings}.',
        'Settings › ${en.settingsSectionPhotos} › '
            '**${en.settingsRowLookback}**',
        'Settings › **${en.settingsRowCoverage}**, choose up to '
            '$widestLookbackDays days and tap **${en.covRun}**',
      ]) {
        expect(support, contains(label), reason: label);
      }
      expect(en.errBilling, contains('out of credit or at a spending limit'));
      expect(support, contains('"Out of credit or at a spending limit"'));
      final chinese = support.substring(support.indexOf('## 中文'));
      expect(
          chinese,
          contains('「${zh.tabSettings} › ${zh.settingsSectionPhotos} › '
              '${zh.settingsRowBackgroundScan}」'));
      expect(chinese, contains('「${zh.tabSettings}」页底部的版本号'));
      expect(
          chinese,
          contains('「${zh.tabSettings} › ${zh.settingsSectionPhotos} › '
              '${zh.settingsRowLookback}」'));
      expect(
          chinese,
          contains('「${zh.tabSettings} › ${zh.settingsRowCoverage}」，把天数调大'
              '（最多 $widestLookbackDays 天），点「${zh.covRun}」'));
    });

    // 1.11.0 estimates a described meal in the background. What a user may
    // ask is where it is meanwhile, and what to do when that fails. Its row
    // says so in these words, and the page has them in both languages.
    test("names 1.11.0's controls as the app does", () {
      for (final label in [
        '(*${en.describeTitle}*: the page closes at once,',
        '*${en.describeEstimating}*',
        'tap **${en.retry}**, or **${en.describedEdit}** to',
      ]) {
        expect(support, contains(label), reason: label);
      }
      final chinese = support.substring(support.indexOf('## 中文'));
      for (final label in [
        '「${zh.describeEstimating}」',
        '点「${zh.retry}」',
        '点「${zh.describedEdit}」',
      ]) {
        expect(chinese, contains(label), reason: label);
      }
    });

    // 1.12.0: a key is made, pasted and checked from one page, Gemini's
    // simpler model goes on past the daily limit, photos picked in the app
    // wait on Today, and some rows have new names. The READMEs say the same.
    test("names 1.12.0's controls as the app does, and so do the READMEs", () {
      final readme = flat('../README.md');
      final readmeZh = flat('../README.zh-CN.md');
      final chinese = support.substring(support.indexOf('## 中文'));
      for (final (name, text) in [('SUPPORT', support), ('README', readme)]) {
        for (final label in [
          '**${en.apiKeyGet('Gemini')}**',
          'tap **${en.apiKeyPaste}**',
          'tap **${en.aiConsentAllow}**',
          '**${en.lighterModelUse}**',
          '**${en.settingsRowLookback}**',
          en.settingsRowSkipNearCopies,
        ]) {
          expect(text, contains(label), reason: '$name: $label');
        }
        // Up to 1.11.0.
        expect(text, isNot(contains('Backfill')), reason: name);
      }
      for (final (name, text) in [
        ('SUPPORT', chinese),
        ('README.zh-CN', readmeZh),
      ]) {
        for (final label in [
          '点「${zh.apiKeyGet('Gemini')}」',
          '点「${zh.apiKeyPaste}」',
          '点「${zh.aiConsentAllow}」',
          '点「${zh.lighterModelUse}」',
          '${zh.settingsRowLookback}」',
          '可以点「${zh.retry}」',
        ]) {
          expect(text, contains(label), reason: '$name: $label');
        }
        expect(text, isNot(contains('补扫天数')), reason: name);
      }
      expect(support, contains('**${en.settingsRowBackgroundScan}**'));
      // Right after a photo, and in Edit meal.
      expect(support, contains('the button **${en.mealNoteHeader}**'));
      expect(readme, contains('Right after a photo, ${en.mealNoteHeader} '));
      expect(readmeZh, contains('点「${zh.mealNoteHeader}」就能直接到这里'));
      // The notification for each meal logged by itself.
      expect(readme, contains('**${en.settingsRowMealCards}** (Settings › '
          '${en.settingsSectionPhotos})'));
      expect(readmeZh, contains('「${zh.tabSettings} › '
          '${zh.settingsSectionPhotos}」里的「${zh.settingsRowMealCards}」'));
      expect(readme, contains('"${en.dayNoMeals}"'));
      expect(readmeZh, contains('“${zh.dayNoMeals}”'));
      expect(readme, contains('**${en.settingsRowWatchGlasses}**'));
      // Where the services' keys are made, as the key page opens them.
      for (final site in apiKeySites.values) {
        expect(support, contains(site), reason: site);
      }
    });

    test('the limits on the page and in the READMEs are the app\'s', () {
      final readme = flat('../README.md');
      final readmeZh = flat('../README.zh-CN.md');
      expect([for (final r in HistoryRange.values) r.days], [7, 30, 90, null]);
      expect(support,
          contains('the last 7, 30 or 90 days, or everything you logged'));
      expect(readme,
          contains('over 7, 30 or 90 days or over everything you logged'));
      expect(readmeZh, contains('最近 7 天、30 天、90 天或全部'));
      // As many photos in one share as iOS offers the app for.
      final share = RegExp(r'NSExtensionActivationSupportsImageWithMaxCount'
              r'</key>\s*<integer>(\d+)<')
          .firstMatch(File('ios/ShareExtension/Info.plist').readAsStringSync())!
          .group(1);
      expect(support, contains('up to $share at once'));
      expect(readme, contains('share up to $share photos at once'));
      expect(readmeZh, contains('一次分享最多 $share 张'));
      // Photos that had to wait.
      for (final page in [support, readme]) {
        expect(page, contains('up to $widestLookbackDays days back'));
        expect(page.toLowerCase(),
            contains('if more than $catchUpSendLimit wait, '));
      }
      expect(
          readmeZh,
          contains('最多往回 $widestLookbackDays 天。如果超过 '
              '$catchUpSendLimit 张'));
      // How often the app sends a described meal by itself.
      expect(DescribedMeals.maxSends, 3);
      expect(readme, contains('at most three times in all'));
      expect(readmeZh, contains('总共最多三次'));
      // How far back a scan goes unless the user sets more days. The days
      // are the calendar's, and the first one is today (lookbackCutoff).
      const window = SharedConstants.syncLookbackDaysDefault;
      expect(lookbackCutoff(DateTime(2026, 12, 22, 9), window),
          DateTime(2026, 12, 21));
      expect(support,
          contains('only the last $window days by itself, today and yesterday'));
      expect(support, contains('只会自动补扫最近 $window 天（今天和昨天）的照片'));
      // From how many grams Quick check asks about oil, and about sugar.
      MealCheck dish({int oil = 0, int sugar = 0}) => readMealCheck({
            'is_food': true,
            'total_calories': 900,
            'total_protein_g': 10,
            'total_carbs_g': 90,
            'total_fat_g': 55,
            'food_items': [
              {
                'name': 'Dish',
                'added_fat_g': oil,
                'added_sugar_g': sugar,
                'estimated_calories': 900,
                'protein_g': 10,
                'carbs_g': 90,
                'fat_g': 55,
              },
            ],
          }, now: DateTime(2026, 12, 22));
      final grams = [for (var g = 1; g <= 50; g++) g];
      final oil = grams.firstWhere((g) => dish(oil: g).oil != null);
      final sugar = grams.firstWhere((g) => dish(sugar: g).sugar != null);
      for (final page in [support, readme]) {
        expect(page, contains('at least $oil g of added oil'));
        expect(page, contains('at least $sugar g of sugar added to a drink'));
      }
      expect(readmeZh, contains('$oil 克以上的油'));
      expect(readmeZh, contains('$sugar 克以上的糖'));
    });

    // Review r171, second pass: § 12's iCloud Backup bullet said the backup
    // copies "your meals, weight, body measurements, workouts and meal
    // pictures", right under an export that also holds activities, the
    // fitness profile and the processed-photo list. A backup copies every
    // export table (MealsDaoImpl.backupRecordTables) and the same pictures
    // as an export (BackupFileWriter.writeFull), as docs/PRIVACY.md says.
    // Since 1.8.0 those words are on the page, so the page is checked.
    test('says iCloud Backup copies everything an export holds', () {
      // What the page calls each export table.
      const names = {
        'meals': 'meals',
        'photo_ingestions': 'processed photos',
        'body_weight': 'weight',
        'body_measurements': 'body measurements',
        'workouts': 'workouts',
        'activities': 'activities',
        'fitness_profile': 'fitness profile',
      };
      expect(names.keys, unorderedEquals(kExportTables),
          reason: 'a new export table needs its name here and on the page');
      final export = part('- **Export**:', '- **iCloud Backup**');
      expect(export, isNotEmpty);
      for (final name in [...names.values, 'their pictures']) {
        expect(export, contains(name), reason: name);
      }
      final backup = part('- **iCloud Backup**', '- **Delete a meal**');
      expect(backup, isNotEmpty);
      expect(backup, contains('It copies everything an export holds'));
    });

    // A merge can keep a paragraph on what waits for a version beside the
    // sentence that nothing does, once that version is live.
    test('§ 12 says that a text waits, or that none does, not both', () {
      final waits = s12.contains('Waiting now') || s12.contains('that day');
      expect(s12.contains('Nothing waits now'), !waits);
    });

    // § 12 names the README's and the slides' lists by their headings, not
    // by item numbers, so that a releaser goes through all of each list,
    // however long it gets.
    test("§ 12 points to the README's and the slides' whole lists", () {
      expect(releasing, contains(heading));
      expect(releasing, isNot(contains('When 1.7.0 ships')));
      expect(s12, contains('app/test/ui/copy_consistency_test.dart'));
      expect(flat('../README.md'),
          contains('Lines tied to a release. Re-read them when a new App '
              'Store version ships:'));
      expect(flat('../docs/readme/src/README.md'),
          contains('## Slides tied to a release'));
      expect(s12, contains('*Lines tied to a release*'));
      expect(s12, contains('*Slides tied to a release*'));
      expect(s12, isNot(contains(RegExp(r'\bitems? \d'))));
    });
  });
}
