// The iCloud Backup status line with months of pictures in another
// iPhone's backup files (round 3, r3l10n-3).
//
// backupStatusLine glued the skipped-months sentence onto the status with
// one space, and the status has no full stop, so the size ran into the
// count: 'Last backup Today 9:30 PM · 1.2 MB 2 months of pictures are …',
// and in Chinese '… · 1.2 MB 有 2 个月的图片…' could read as the backup
// holding those 2 months. The sentence now starts on a line of its own, in
// both languages. backup_settings_test only looked for the sentence with
// textContaining.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/ui/backup_sheets.dart';

Future<String> _line(WidgetTester tester, Locale locale, BackupStatus s,
    DateTime now) async {
  late String out;
  await tester.pumpWidget(MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(builder: (context) {
      out = backupStatusLine(context, s, now: now);
      return const SizedBox();
    }),
  ));
  return out;
}

void main() {
  final now = DateTime(2026, 12, 13, 22);
  final lastOk = DateTime(2026, 12, 13, 21, 30);
  final bytes = (1.2 * 1024 * 1024).round();

  BackupStatus ok(int skipped) => BackupStatus(BackupState.ok,
      lastOkAt: lastOk, bytes: bytes, skippedMonths: skipped);
  BackupStatus uploading(int skipped) => BackupStatus(BackupState.uploading,
      lastOkAt: lastOk, bytes: bytes, skippedMonths: skipped);

  testWidgets('en: the skipped months start a line of their own',
      (tester) async {
    const en = Locale('en');
    expect(
        await _line(tester, en, ok(2), now),
        'Last backup Today 9:30 PM · 1.2 MB\n'
        "2 months of pictures are in another iPhone's backup files, so this "
        'iPhone does not back them up.');
    expect(
        await _line(tester, en, ok(1), now),
        'Last backup Today 9:30 PM · 1.2 MB\n'
        "1 month of pictures is in another iPhone's backup files, so this "
        'iPhone does not back it up.');
    expect(
        await _line(tester, en, uploading(2), now),
        'Saved to iCloud Drive; uploading…\n'
        "2 months of pictures are in another iPhone's backup files, so this "
        'iPhone does not back them up.');
    // None skipped: the status line as it was.
    expect(await _line(tester, en, ok(0), now),
        'Last backup Today 9:30 PM · 1.2 MB');
    expect(await _line(tester, en, uploading(0), now),
        'Saved to iCloud Drive; uploading…');
  });

  testWidgets('zh: the skipped months are not read as part of the size',
      (tester) async {
    const zh = Locale('zh');
    expect(await _line(tester, zh, ok(2), now),
        '上次备份：今天 21:30 · 1.2 MB\n有 2 个月的图片在另一台 iPhone 的备份文件里，所以这台 iPhone 不会备份它们。');
    expect(await _line(tester, zh, uploading(2), now),
        '已存入 iCloud 云盘，正在上传…\n有 2 个月的图片在另一台 iPhone 的备份文件里，所以这台 iPhone 不会备份它们。');
    expect(await _line(tester, zh, ok(0), now), '上次备份：今天 21:30 · 1.2 MB');
    expect(await _line(tester, zh, uploading(0), now), '已存入 iCloud 云盘，正在上传…');
  });

  testWidgets('a state that has not landed says nothing of skipped months',
      (tester) async {
    final s = BackupStatus(BackupState.quota,
        lastOkAt: lastOk, bytes: bytes, skippedMonths: 2);
    final line = await _line(tester, const Locale('en'), s, now);
    expect(line, isNot(contains('months of pictures')));
    expect(line, isNot(contains('\n')));
  });
}
