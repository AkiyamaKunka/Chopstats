// Settings › Your Data with iCloud Backup (1.7.0): the switch and its
// status line, the rows each state calls for, the footer that names the
// Files app only once a backup landed, the turn-off choice, the notice,
// the restore offer, Android's footer, and Import › Choose File… (records
// before pictures; the picked copies deleted afterwards).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:calorie_tracker/services/backup/backup_prefs.dart';
import 'package:calorie_tracker/services/backup/cloud_backup_channel.dart';
import 'package:calorie_tracker/services/backup/file_pick_channel.dart';
import 'package:calorie_tracker/ui/backup_sheets.dart';
import 'package:calorie_tracker/ui/screens/settings/data_section.dart';
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart' show GroupedSheet;
import 'package:calorie_tracker/ui/widgets/small_spinner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_theme_harness.dart';
import '../support/fake_cloud_transport.dart';
import 'fakes.dart';

const _other = 'fedcba9876543210fedcba9876543210';
final _en = AppLocalizationsEn();

class _Picker implements FilePicker {
  _Picker(this.paths);
  final List<String> paths;
  @override
  Future<PickedFiles> pickJsonFiles() async => PickedFiles(paths);
}

/// Back Up Now's answers, so a test looks once the row's handler has one.
class _BackUpNowSpy extends BackupCoordinator {
  _BackUpNowSpy(
      {required super.dao,
      required super.transport,
      required super.prefs,
      required super.tempDir,
      super.gatherWait});
  final List<BackupState> returned = [];
  @override
  Future<BackupState> backUpNow() async {
    final s = await super.backUpNow();
    returned.add(s);
    return s;
  }
}

/// Every backup the user starts answers [answer], without writing.
class _Answers extends BackupCoordinator {
  _Answers({required super.dao, required super.transport, required super.prefs})
      : super(tempDir: () async => Directory.systemTemp);
  BackupState answer = BackupState.ok;
  @override
  Future<BackupState> backUpNow() async => answer;
  @override
  Future<BackupState> backUpAgain() async => answer;
  @override
  Future<BackupState> backUpAnyway() async => answer;
}

/// A restore that ends with [summary].
class _Restored extends BackupCoordinator {
  _Restored(this.summary,
      {required super.dao,
      required super.transport,
      required super.prefs,
      required super.tempDir});
  final RestoreSummary summary;

  @override
  Future<RestoreSummary> restore(BackupCandidate candidate) async => summary;
}

/// A pick that answers when the test says (Android answers only once the
/// picked files are copied).
class _SlowPicker implements FilePicker {
  _SlowPicker(this.answer);
  final Future<PickedFiles> answer;
  int calls = 0;
  @override
  Future<PickedFiles> pickJsonFiles() {
    calls++;
    return answer;
  }
}

void main() {
  late SharedPreferences prefs;
  late FakeCloudTransport cloud;
  late FakeDao dao;
  late BackupCoordinator backup;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    cloud = FakeCloudTransport()..state = CloudStateUnavailable.value;
    dao = FakeDao();
    backup = BackupCoordinator(
        dao: dao,
        transport: cloud,
        prefs: prefs,
        tempDir: () async => Directory.systemTemp);
  });

  Future<void> pump(WidgetTester tester,
      {BackupCoordinator? b,
      bool android = false,
      FilePicker? picker,
      String platform = 'ios',
      Locale locale = const Locale('en')}) =>
      pumpApp(
          tester,
          Scaffold(
            body: ListView(children: [
              DataSection(
                dao: dao,
                onOpenPrivacyPolicy: () {},
                backup: b,
                androidBackupNote: android,
                filePicker: picker ?? _Picker(const []),
                platform: platform,
              ),
            ]),
          ),
          size: const Size(390, 1400),
          locale: locale);

  String footerOf(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data ?? '')
      .where((s) => s.contains('API keys are never included'))
      .join();

  testWidgets('the switch shows the status line; nothing names Files before '
      'a backup landed', (tester) async {
    await pump(tester, b: backup);
    expect(find.byKey(const Key('backupSwitch')), findsOneWidget);
    expect(find.text(_en.backupStatusNotStarted), findsOneWidget);
    expect(footerOf(tester), contains(_en.backupICloudFooterBefore));
    expect(footerOf(tester), isNot(contains('Files')));

    backup.debugSetStatus(BackupStatus(BackupState.ok,
        lastOkAt: DateTime.now(), bytes: 3 * 1024 * 1024));
    await tester.pumpAndSettle();
    expect(find.textContaining('Last backup'), findsOneWidget);
    expect(find.textContaining('3.0 MB'), findsOneWidget);
    expect(footerOf(tester), contains('Files app'));
    expect(find.byKey(const Key('backupNowRow')), findsOneWidget);
  });

  testWidgets('a backup that skipped months of pictures says so',
      (tester) async {
    await pump(tester, b: backup);
    backup.debugSetStatus(BackupStatus(BackupState.ok,
        lastOkAt: DateTime.now(), bytes: 1024, skippedMonths: 2));
    await tester.pumpAndSettle();
    expect(find.textContaining(_en.backupStatusSkippedMonths(2)),
        findsOneWidget);
    backup.debugSetStatus(BackupStatus(BackupState.ok,
        lastOkAt: DateTime.now(), bytes: 1024));
    await tester.pumpAndSettle();
    expect(find.textContaining('months of pictures'), findsNothing);
  });

  testWidgets('off, no account or iCloud unavailable: the footer says '
      'nothing is copied and points to an export, in English and Chinese',
      (tester) async {
    final zh = AppLocalizationsZh();
    for (final locale in const [Locale('en'), Locale('zh')]) {
      await pumpApp(
          tester,
          Scaffold(
            body: ListView(children: [
              DataSection(
                dao: dao,
                onOpenPrivacyPolicy: () {},
                backup: backup,
                filePicker: _Picker(const []),
              ),
            ]),
          ),
          locale: locale,
          size: const Size(390, 1400));
      final l = locale.languageCode == 'zh' ? zh : _en;
      String footer() => tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .where((s) => s.contains(l.settingsDataFooter))
          .join();
      for (final state in const [
        BackupState.off,
        BackupState.noAccount,
        BackupState.unavailable,
      ]) {
        // A backup landed before: the footer still goes by the state.
        backup.debugSetStatus(
            BackupStatus(state, lastOkAt: DateTime.now(), bytes: 10));
        await tester.pumpAndSettle();
        expect(footer(), contains(l.backupICloudFooterOff),
            reason: '$locale $state');
        expect(footer(), isNot(contains(l.backupICloudFooterBefore)));
        expect(footer(), isNot(contains(l.backupICloudFooter)));
      }
      backup.debugSetStatus(BackupStatus(BackupState.ok,
          lastOkAt: DateTime.now(), bytes: 10));
      await tester.pumpAndSettle();
      expect(footer(), contains(l.backupICloudFooter), reason: '$locale ok');
    }
    expect(_en.backupICloudFooterOff, contains('export a file'));
    expect(zh.backupICloudFooterOff, contains('导出'));
  });

  test('blocked or paused (nothing of this iPhone\'s is copied): the footer '
      'says so too, in English and Chinese', () {
    final other = BackupHeader(
        kind: BackupKind.records, installId: _other, seq: 3, meals: 40,
        exportedAt: '2026-11-01T08:00:00.000Z');
    for (final l in [_en, AppLocalizationsZh()]) {
      for (final state in const [
        BackupState.otherDevice,
        BackupState.changedElsewhere,
        BackupState.unknownFile,
        BackupState.missing,
        BackupState.shrink,
      ]) {
        for (final last in [null, DateTime.now()]) {
          expect(
              backupFooter(l,
                  BackupStatus(state, lastOkAt: last, other: other, count: 40)),
              l.backupICloudFooterOff,
              reason: '${l.localeName} $state last=$last');
        }
      }
      // Still backing up: the copy is promised.
      expect(backupFooter(l, const BackupStatus(BackupState.never)),
          l.backupICloudFooterBefore);
      expect(
          backupFooter(
              l, BackupStatus(BackupState.ok, lastOkAt: DateTime.now())),
          l.backupICloudFooter);
    }
  });

  // The copy is on this phone and cannot upload: no promise that the meals
  // come back, and no claim that iCloud has nothing (an older one may be).
  test('iCloud storage full, or no backup landed yet and the last one '
      'failed: the footer promises nothing and points to an export, in '
      'English and Chinese', () {
    for (final l in [_en, AppLocalizationsZh()]) {
      for (final last in [null, DateTime.now()]) {
        expect(
            backupFooter(l, BackupStatus(BackupState.quota, lastOkAt: last)),
            l.backupICloudFooterQuota,
            reason: '${l.localeName} last=$last');
      }
      // Failed before any backup landed: there is no copy to promise.
      expect(backupFooter(l, const BackupStatus(BackupState.failed)),
          l.backupICloudFooterOff);
      expect(
          backupFooter(
              l, BackupStatus(BackupState.failed, lastOkAt: DateTime.now())),
          l.backupICloudFooter);
    }
    expect(_en.backupICloudFooterQuota,
        allOf(contains('not reaching iCloud'), contains('export a file')));
    expect(AppLocalizationsZh().backupICloudFooterQuota,
        allOf(contains('传不到 iCloud'), contains('导出')));
  });

  group('a backup the user starts is "Backed up" once iCloud has it', () {
    for (final l in [_en, AppLocalizationsZh()]) {
      for (final (row, state) in const [
        ('backupNowRow', BackupState.ok),
        ('backupAgainRow', BackupState.missing),
        ('backupAnywayRow', BackupState.shrink),
      ]) {
        testWidgets('${l.localeName} $row', (tester) async {
          final b = _Answers(dao: dao, transport: cloud, prefs: prefs);
          addTearDown(b.stop);
          await pump(tester, b: b, locale: Locale(l.localeName));
          for (final (answer, said) in [
            // Written on this iPhone; airplane mode gets as far as this.
            (BackupState.uploading, l.backupDoneUploading),
            (BackupState.quota, l.backupStatusQuota),
            (BackupState.ok, l.backupDone),
          ]) {
            b.debugSetStatus(
                BackupStatus(state, lastOkAt: DateTime.now(), count: 40));
            b.answer = answer;
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(Key(row)));
            await tester.pumpAndSettle();
            expect(find.widgetWithText(SnackBar, said), findsOneWidget,
                reason: '$answer');
            if (answer != BackupState.ok) {
              expect(find.text(l.backupDone), findsNothing);
            }
            ScaffoldMessenger.of(tester.element(find.byType(DataSection)))
                .removeCurrentSnackBar();
            await tester.pumpAndSettle();
          }
        });
      }
    }
  });

  testWidgets('no iCloud identity: the line asks to sign in AND to turn on '
      'iCloud Drive for Chopstats, in English and Chinese', (tester) async {
    // iOS gives no identity token when signed out and also while iCloud
    // Drive is off for the phone or for the app, without saying which
    // (CloudBackupPlugin.statusName): "sign in" alone tells a signed-in
    // user to do what they did.
    await pump(tester, b: backup);
    backup.debugSetStatus(const BackupStatus(BackupState.noAccount));
    await tester.pumpAndSettle();
    expect(find.text(_en.backupStatusNoAccount), findsOneWidget);
    expect(_en.backupStatusNoAccount,
        allOf(contains('Sign in to iCloud'),
            contains('turn on iCloud Drive for Chopstats')));
    expect(AppLocalizationsZh().backupStatusNoAccount,
        allOf(contains('登录 iCloud'), contains('为动筷日记打开 iCloud 云盘')));
  });

  testWidgets('each state shows only its own rows', (tester) async {
    await pump(tester, b: backup);
    final other = BackupHeader(
        kind: BackupKind.records, installId: _other, seq: 3, meals: 40,
        exportedAt: '2026-11-01T08:00:00.000Z');
    final cases = <BackupState, Key>{
      BackupState.otherDevice: const Key('backupTakeOverRow'),
      BackupState.changedElsewhere: const Key('backupTakeOverRow'),
      BackupState.unknownFile: const Key('backupTakeOverRow'),
      BackupState.twoCopies: const Key('backupCombineRow'),
      BackupState.missing: const Key('backupAgainRow'),
      BackupState.shrink: const Key('backupAnywayRow'),
      BackupState.emptyLog: const Key('backupDeleteRow'),
    };
    const all = [
      Key('backupTakeOverRow'),
      Key('backupCombineRow'),
      Key('backupAgainRow'),
      Key('backupAnywayRow'),
      Key('backupDeleteRow'),
    ];
    for (final MapEntry(key: state, value: row) in cases.entries) {
      backup.debugSetStatus(BackupStatus(state, other: other, count: 40));
      await tester.pumpAndSettle();
      for (final k in all) {
        expect(find.byKey(k), k == row ? findsOneWidget : findsNothing,
            reason: '$state $k');
      }
    }
    // Off: no Back Up Now, no repair rows.
    backup.debugSetStatus(const BackupStatus(BackupState.off));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backupNowRow')), findsNothing);
    expect(find.text(_en.backupStatusOff), findsOneWidget);
    // A backup of another install: Restore From iCloud…
    backup.debugSetStatus(BackupStatus(BackupState.never,
        restorable: [BackupCandidate(kRecordsFileName, other)]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backupRestoreRow')), findsOneWidget);
  });

  testWidgets('turning it off asks Keep / Delete / Cancel; Keep keeps the '
      'files', (tester) async {
    await prefs.setBool(BackupPrefs.kNoticeSeen, true);
    backup.debugSetStatus(
        BackupStatus(BackupState.ok, lastOkAt: DateTime.now(), bytes: 10));
    await pump(tester, b: backup);
    await tester.tap(find.byKey(const Key('backupSwitch')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backupTurnOffKeep')), findsOneWidget);
    expect(find.byKey(const Key('backupTurnOffDelete')), findsOneWidget);
    await tester.tap(find.byKey(const Key('backupTurnOffCancel')));
    await tester.pumpAndSettle();
    expect(prefs.getBool(BackupPrefs.kEnabled), isNull, reason: 'Cancel');
    await tester.tap(find.byKey(const Key('backupSwitch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('backupTurnOffKeep')));
    await tester.pumpAndSettle();
    expect(prefs.getBool(BackupPrefs.kEnabled), isFalse);
    expect(cloud.log, isEmpty);
    expect(find.text(_en.backupStatusOff), findsOneWidget);
  });

  testWidgets('nothing of this iPhone\'s in iCloud: the switch turns off '
      'without asking to keep a backup that is not there', (tester) async {
    await prefs.setBool(BackupPrefs.kNoticeSeen, true);
    await pump(tester, b: backup);
    for (final state in const [BackupState.noAccount, BackupState.never]) {
      await prefs.remove(BackupPrefs.kEnabled);
      backup.debugSetStatus(BackupStatus(state));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backupSwitch')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backupTurnOffKeep')), findsNothing,
          reason: '$state: "Keep the Backup in iCloud" with none there');
      expect(prefs.getBool(BackupPrefs.kEnabled), isFalse, reason: '$state');
      expect(find.text(_en.backupStatusOff), findsOneWidget);
    }
    expect(cloud.log, isEmpty);
  });

  testWidgets('the switch turned off while the notice waits to be asked '
      'leaves no notice to ask over it', (tester) async {
    // The launch raised the notice while a screen was on top of the shell,
    // so it waits; meanwhile the user turns the switch off here.
    final ok = FakeCloudTransport();
    final b = BackupCoordinator(
        dao: dao,
        transport: ok,
        prefs: prefs,
        tempDir: () async => Directory.systemTemp,
        gatherWait: Duration.zero);
    addTearDown(b.stop);
    await tester.runAsync(() => b.launchCheckForTest());
    expect(b.prompt.value, isA<NoticePrompt>());
    await pump(tester, b: b);
    await tester.tap(find.byKey(const Key('backupSwitch')));
    await tester.pumpAndSettle();
    expect(prefs.getBool(BackupPrefs.kEnabled), isFalse);
    expect(b.prompt.value, isNull,
        reason: '"iCloud Backup is on" would show over a switch that is off, '
            'and its Keep On turn it back on');
  });

  testWidgets('switched off with this iPhone\'s backup still in iCloud: '
      'Delete iCloud Backup… is offered', (tester) async {
    await pump(tester, b: backup);
    backup.debugSetStatus(const BackupStatus(BackupState.off));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backupDeleteRow')), findsNothing,
        reason: 'nothing of this install\'s in iCloud');
    backup.debugSetStatus(
        const BackupStatus(BackupState.off, ownsFiles: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backupDeleteRow')), findsOneWidget);
    await tester.tap(find.byKey(const Key('backupDeleteRow')));
    await tester.pumpAndSettle();
    expect(find.text(_en.backupDeleteTitle), findsOneWidget);
  });

  testWidgets('paused after a relaunch (no last backup time): the turn-off '
      'sheet still offers Delete It…', (tester) async {
    await prefs.setBool(BackupPrefs.kNoticeSeen, true);
    backup.debugSetStatus(
        const BackupStatus(BackupState.missing, ownsFiles: true));
    await pump(tester, b: backup);
    await tester.tap(find.byKey(const Key('backupSwitch')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backupTurnOffDelete')), findsOneWidget);
  });

  testWidgets('Back Up Now before the notice was answered asks it, and Keep '
      'On backs up', (tester) async {
    // Nothing uploads before the notice (G1); dismissed at launch, it is
    // only asked again at the next one. (Made in the test's zone: its runs
    // are awaited here.)
    final ok = FakeCloudTransport();
    final b = BackupCoordinator(
        dao: dao,
        transport: ok,
        prefs: prefs,
        tempDir: () async => Directory.systemTemp);
    addTearDown(b.stop);
    await pump(tester, b: b);
    expect(find.text(_en.backupStatusNotStarted), findsOneWidget);
    await tester.tap(find.byKey(const Key('backupNowRow')));
    await tester.pumpAndSettle();
    // The notice shows only when the run stopped at G1 (needsNotice);
    // the coordinator's G1 tests pin that nothing uploads before it.
    expect(find.text(_en.backupNoticeTitle), findsOneWidget);
    expect(ok.statusCalls, 1, reason: 'the run asked iCloud first (G7)');
    await tester.tap(find.byKey(const Key('backupNoticeKeep')));
    await tester.pumpAndSettle();
    expect(prefs.getBool(BackupPrefs.kNoticeSeen), isTrue);
    expect(prefs.getBool(BackupPrefs.kEnabled), isTrue);
    expect(ok.statusCalls, 3,
        reason: 'the run Keep On starts, then the Back Up Now asked for');
  });

  testWidgets('Back Up Now without iCloud, before the notice: no notice '
      'saying iCloud Backup is on, and the status and footer say nothing is '
      'copied (IOS-180 B1)', (tester) async {
    final b = BackupCoordinator(
        dao: dao,
        transport: cloud, // iCloud Drive not available for the app
        prefs: prefs,
        tempDir: () async => Directory.systemTemp);
    addTearDown(b.stop);
    await pump(tester, b: b);
    await tester.tap(find.byKey(const Key('backupNowRow')));
    await tester.pumpAndSettle();
    expect(find.text(_en.backupNoticeTitle), findsNothing);
    expect(find.text(_en.backupStatusUnavailable), findsNWidgets(2),
        reason: 'the status, and the answer to the tap');
    expect(find.text(_en.backupStatusNotStarted), findsNothing);
    expect(footerOf(tester), contains(_en.backupICloudFooterOff));
    expect(prefs.getBool(BackupPrefs.kNoticeSeen), isNull);
    expect(cloud.log, isEmpty);
  });

  testWidgets('the notice: Keep On records the answer', (tester) async {
    await pump(tester);
    final ctx = tester.element(find.byType(DataSection));
    final shown = showBackupNotice(ctx, backup);
    await tester.pumpAndSettle();
    expect(find.text(_en.backupNoticeTitle), findsOneWidget);
    expect(find.textContaining('API keys are never included'), findsOneWidget);
    await tester.tap(find.byKey(const Key('backupNoticeKeep')));
    await tester.pumpAndSettle();
    await shown;
    expect(prefs.getBool(BackupPrefs.kNoticeSeen), isTrue);
    expect(prefs.getBool(BackupPrefs.kEnabled), isTrue);
  });

  testWidgets('the restore offer shows the counts and warns about a merge',
      (tester) async {
    await pump(tester);
    final ctx = tester.element(find.byType(DataSection));
    final h = BackupHeader(
        kind: BackupKind.records, installId: _other, seq: 3, meals: 412,
        exportedAt: '2026-11-01T08:00:00.000Z');
    final shown = showRestoreOffer(
        ctx, backup, BackupCandidate(kRecordsFileName, h), 5);
    await tester.pumpAndSettle();
    expect(find.textContaining('412 meals'), findsOneWidget);
    expect(find.textContaining('already has 5 meals'), findsOneWidget);
    expect(find.textContaining(_en.backupRestoreNotIncluded), findsOneWidget);
    expect(find.textContaining(_en.backupRestoreTakesOver), findsOneWidget,
        reason: 'no backup of its own yet: restoring takes this one over');
    expect(find.byKey(const Key('backupRestore')), findsOneWidget);
    expect(find.byKey(const Key('backupStartFresh')), findsOneWidget);
    await tester.tap(find.byKey(const Key('backupNotNow')));
    await tester.pumpAndSettle();
    await shown;
    expect(prefs.getStringList(BackupPrefs.kOffersAnswered), [_other]);
  });

  // The AI reads the dietary profile with every photo, and it is a setting,
  // which no backup holds: someone restoring on a new phone reads here that
  // it has to be written again, by the name its Settings row has.
  for (final l in <AppLocalizations>[_en, AppLocalizationsZh()]) {
    testWidgets('the restore offer says the dietary profile is not in the '
        'backup (${l.localeName})', (tester) async {
      await pump(tester, locale: Locale(l.localeName));
      final ctx = tester.element(find.byType(DataSection));
      final h = BackupHeader(
          kind: BackupKind.records, installId: _other, seq: 3, meals: 2,
          exportedAt: '2026-11-01T08:00:00.000Z');
      final shown = showRestoreOffer(
          ctx, backup, BackupCandidate(kRecordsFileName, h), 0);
      await tester.pumpAndSettle();
      final offer = tester
          .widgetList<Text>(find.descendant(
              of: find.byType(GroupedSheet), matching: find.byType(Text)))
          // zh draws a line with a date through a span (ui/unit_text.dart).
          .map((t) => (t.data ?? t.textSpan!.toPlainText()).toLowerCase())
          .join('\n');
      for (final name in [
        l.settingsRowDietaryProfile,
        l.settingsRowUnits,
        'API Key',
      ]) {
        expect(offer, contains(name.toLowerCase()), reason: name);
      }
      await tester.tap(find.byKey(const Key('backupNotNow')));
      await tester.pumpAndSettle();
      await shown;
    });
  }

  for (final l in <AppLocalizations>[_en, AppLocalizationsZh()]) {
    final asked = l.backupRestorePartial(3);
    for (final (what, summary, line) in [
      (
        'are still to come',
        const RestoreSummary(
            mealsAdded: 2, failedMonths: 3, picturesFollow: true),
        l.backupRestorePicturesLater(3)
      ),
      (
        'need another restore',
        const RestoreSummary(mealsAdded: 2, failedMonths: 3),
        asked
      ),
      (
        'did not fit on the phone',
        const RestoreSummary(
            mealsAdded: 2,
            failedMonths: 3,
            picturesFollow: true,
            storageFull: true),
        l.errStorageFull
      ),
    ]) {
      testWidgets('a restore whose pictures $what says so (${l.localeName})',
          (tester) async {
        final b = _Restored(summary,
            dao: dao,
            transport: cloud,
            prefs: prefs,
            tempDir: () async => Directory.systemTemp);
        addTearDown(b.stop);
        await pump(tester, locale: Locale(l.localeName));
        final h = BackupHeader(
            kind: BackupKind.records, installId: _other, seq: 3, meals: 2,
            exportedAt: '2026-11-01T08:00:00.000Z');
        final shown = showRestoreOffer(tester.element(find.byType(DataSection)),
            b, BackupCandidate(kRecordsFileName, h), 0);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('backupRestore')));
        await tester.tap(find.byKey(const Key('backupRestore')));
        await tester.pumpAndSettle();
        await shown;
        for (final other in {
          l.backupRestorePicturesLater(3),
          asked,
          l.errStorageFull,
        }) {
          expect(find.textContaining(other),
              other == line ? findsOneWidget : findsNothing);
        }
      });
    }
  }

  testWidgets('the restore offer says nothing about taking over when this '
      'iPhone already has its own backup', (tester) async {
    await prefs.setInt(BackupPrefs.kLastSeq, 4);
    await pump(tester);
    final ctx = tester.element(find.byType(DataSection));
    final h = BackupHeader(
        kind: BackupKind.records, installId: _other, seq: 3, meals: 2,
        exportedAt: '2026-11-01T08:00:00.000Z');
    unawaited(showRestoreOffer(
        ctx, backup, BackupCandidate('Chopstats Backup 2.json', h), 0));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 meals'), findsOneWidget);
    expect(find.textContaining(_en.backupRestoreTakesOver), findsNothing);
    await tester.tap(find.byKey(const Key('backupNotNow')));
    await tester.pumpAndSettle();
  });

  testWidgets('the restore offer swiped away holds the photo catch-up no '
      'longer', (tester) async {
    // The launch holds it (30 min lease) while the offer is open; every
    // answer lets it go, and so does dismissing it (Not Now for this
    // launch only).
    final ok = FakeCloudTransport();
    final h = BackupHeader(
        kind: BackupKind.records, installId: _other, seq: 3, meals: 4,
        exportedAt: '2026-11-01T08:00:00.000Z');
    ok.put(kRecordsFileName,
        '${h.envelopePrefix(DateTime.utc(2026, 11, 1))}{"meals":[]}}');
    final b = BackupCoordinator(
        dao: dao,
        transport: ok,
        prefs: prefs,
        tempDir: () async => Directory.systemTemp,
        gatherWait: Duration.zero);
    addTearDown(b.stop);
    await tester.runAsync(() => b.launchCheckForTest());
    final offer = b.prompt.value as RestoreOfferPrompt;
    expect(backupHoldsCatchUp(prefs, DateTime.now()), isTrue);
    await pump(tester);
    final shown = showRestoreOffer(tester.element(find.byType(DataSection)),
        b, offer.candidate, 0);
    await tester.pumpAndSettle();
    expect(find.text(_en.backupRestoreTitle), findsOneWidget);
    await tester.tapAt(const Offset(195, 20)); // the barrier
    await tester.pumpAndSettle();
    await shown;
    expect(find.text(_en.backupRestoreTitle), findsNothing);
    expect(b.prompt.value, isNull);
    expect(backupHoldsCatchUp(prefs, DateTime.now()), isFalse);
    expect(prefs.getStringList(BackupPrefs.kOffersAnswered), isNull,
        reason: 'unanswered: it comes back at the next launch');
  });

  group('Back Up Now that wrote nothing says why (r2backup-4)', () {
    /// One meal to back up, and another iPhone's backup in iCloud.
    FakeCloudTransport otherPhonesBackup() {
      dao.seed(const Meal(
          id: 0,
          date: '2026-12-12',
          time: '12:00 PM',
          timestamp: '2026-12-12T12:00:00.000',
          source: MealSource.manualText,
          analysis: {'is_food': true, 'total_calories': 500}));
      final ok = FakeCloudTransport();
      final h = BackupHeader(
          kind: BackupKind.records, installId: _other, seq: 5, meals: 40,
          exportedAt: '2026-11-01T08:00:00.000Z');
      ok.put(kRecordsFileName,
          '${h.envelopePrefix(DateTime.utc(2026, 11, 1))}{"meals":[]}}');
      return ok;
    }

    _BackUpNowSpy spyOn(FakeCloudTransport ok) {
      final b = _BackUpNowSpy(
          dao: dao,
          transport: ok,
          prefs: prefs,
          tempDir: () async => Directory.systemTemp,
          gatherWait: Duration.zero);
      addTearDown(b.stop);
      return b;
    }

    /// The launch raised the restore offer and it was swiped away: Not
    /// Now for this launch only, so the offer is still unanswered.
    Future<void> offerSwipedAway(
        WidgetTester tester, BackupCoordinator b) async {
      await tester.runAsync(() => b.launchCheckForTest());
      expect(b.prompt.value, isA<RestoreOfferPrompt>());
      await tester.runAsync(b.dismissOffer);
      expect(prefs.getStringList(BackupPrefs.kOffersAnswered), isNull);
    }

    /// Until Back Up Now answered [n] times, then its sheet or snackbar.
    Future<void> answered(
        WidgetTester tester, _BackUpNowSpy b, int n) async {
      for (var i = 0; i < 100 && b.returned.length < n; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(b.returned, hasLength(n));
      await tester.pumpAndSettle();
    }

    testWidgets('another iPhone\'s backup not answered yet: the offer is '
        'asked, and Not Now backs up as far as it can', (tester) async {
      await prefs.setBool(BackupPrefs.kNoticeSeen, true);
      await prefs.setBool(BackupPrefs.kEnabled, true);
      final ok = otherPhonesBackup();
      final b = spyOn(ok);
      await offerSwipedAway(tester, b);
      await pump(tester, b: b);
      await tester.tap(find.byKey(const Key('backupNowRow')));
      await answered(tester, b, 1);
      expect(b.returned, [BackupState.never], reason: 'G4: no write yet');
      expect(find.text(_en.backupRestoreTitle), findsOneWidget);
      expect(find.textContaining('40 meals'), findsOneWidget);
      await tester.tap(find.byKey(const Key('backupNotNow')));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text(_en.backupRestoreTitle), findsNothing);
      expect(prefs.getStringList(BackupPrefs.kOffersAnswered), [_other]);
      expect(b.status.value.state, BackupState.otherDevice,
          reason: 'past G4: the file is the other iPhone\'s (G3)');
      expect(ok.log, isEmpty, reason: 'nothing written over it');
    });

    testWidgets('after a reinstall: the notice, Keep On, then the offer',
        (tester) async {
      final ok = otherPhonesBackup();
      final b = spyOn(ok);
      await offerSwipedAway(tester, b);
      await pump(tester, b: b);
      await tester.tap(find.byKey(const Key('backupNowRow')));
      await answered(tester, b, 1);
      expect(find.text(_en.backupNoticeTitle), findsOneWidget);
      await tester.tap(find.byKey(const Key('backupNoticeKeep')));
      await answered(tester, b, 2);
      expect(b.returned, [BackupState.needsNotice, BackupState.never]);
      expect(find.text(_en.backupRestoreTitle), findsOneWidget);
      await tester.tap(find.byKey(const Key('backupNotNow')));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(ok.log, isEmpty);
    });

    testWidgets('iCloud not checked in time: "That did not work"; with '
        'nothing to back up, nothing is said', (tester) async {
      await prefs.setBool(BackupPrefs.kNoticeSeen, true);
      await prefs.setBool(BackupPrefs.kEnabled, true);
      final ok = FakeCloudTransport()
        ..watching = true
        ..gathered = false;
      final b = spyOn(ok);
      await pump(tester, b: b);
      // Nothing to back up (G2).
      await tester.tap(find.byKey(const Key('backupNowRow')));
      await answered(tester, b, 1);
      expect(b.returned, [BackupState.never]);
      expect(find.byType(SnackBar), findsNothing);
      // A meal to back up; the folder never gathered (G4).
      dao.seed(const Meal(
          id: 0,
          date: '2026-12-12',
          time: '12:00 PM',
          timestamp: '2026-12-12T12:00:00.000',
          source: MealSource.manualText,
          analysis: {'is_food': true, 'total_calories': 500}));
      await tester.tap(find.byKey(const Key('backupNowRow')));
      await answered(tester, b, 2);
      expect(b.returned.last, BackupState.never);
      expect(find.text(_en.backupRestoreTitle), findsNothing);
      expect(find.widgetWithText(SnackBar, _en.backupActionFailed),
          findsOneWidget);
      expect(ok.log, isEmpty);
    });
  });

  testWidgets('with iCloud Backup off, the restore offer says nothing about '
      'taking the backup over', (tester) async {
    // Nothing would write over it, and its iPhone goes on backing up.
    await prefs.setBool(BackupPrefs.kNoticeSeen, true);
    await prefs.setBool(BackupPrefs.kEnabled, false);
    await pump(tester);
    final ctx = tester.element(find.byType(DataSection));
    final h = BackupHeader(
        kind: BackupKind.records, installId: _other, seq: 3, meals: 2,
        exportedAt: '2026-11-01T08:00:00.000Z');
    unawaited(showRestoreOffer(
        ctx, backup, BackupCandidate(kRecordsFileName, h), 0));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 meals'), findsOneWidget);
    expect(find.textContaining(_en.backupRestoreTakesOver), findsNothing);
    await tester.tap(find.byKey(const Key('backupNotNow')));
    await tester.pumpAndSettle();
  });

  testWidgets('Android: no iCloud rows, its own footer', (tester) async {
    await pump(tester, android: true);
    expect(find.byKey(const Key('backupSwitch')), findsNothing);
    expect(find.text(_en.backupAndroidFooter), findsOneWidget);
  });

  testWidgets('Choose File… imports records before pictures and deletes '
      'the copies', (tester) async {
    final dir = Directory.systemTemp.createTempSync('ct_pick');
    addTearDown(() => dir.deleteSync(recursive: true));
    String file(String name, BackupKind kind, {String? month}) {
      final h = BackupHeader(
          kind: kind, installId: _other, seq: 1, month: month);
      final tables = kind == BackupKind.pictures
          ? '{"meal_thumbs":[]}'
          : '{"meals":[]}';
      final f = File('${dir.path}/$name')
        ..writeAsStringSync('${h.envelopePrefix(DateTime.utc(2026))}$tables}');
      return f.path;
    }

    final paths = [
      file('b.json', BackupKind.pictures, month: '2026-11'),
      file('a.json', BackupKind.pictures, month: '2026-10'),
      file('r.json', BackupKind.records),
    ];
    await pump(tester, picker: _Picker(paths));
    await tester.tap(find.byKey(const Key('importButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('importChooseFile')));
    // Real file I/O: each await needs the real event loop, then a pump for
    // the continuation in the test's zone.
    for (var i = 0; i < 40 && dao.imported.length < 3; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    final kinds = [
      for (final j in dao.imported)
        ((jsonDecode(j) as Map)['backup'] as Map)['month'] ??
            ((jsonDecode(j) as Map)['backup'] as Map)['kind'],
    ];
    expect(kinds, ['records', '2026-10', '2026-11']);
    for (final p in paths) {
      expect(File(p).existsSync(), isFalse, reason: 'copies are deleted');
    }
  });

  testWidgets('Android Choose File…: a file that could not be read is never '
      'called over 100 MB', (tester) async {
    // MainActivity.kt answers how many picks were too big and how many
    // could not be copied at all (a Drive file offline, a full disk).
    Object? answer;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel(filesChannelName),
        (call) async => call.method == 'pickFiles' ? answer : null);
    addTearDown(() => messenger.setMockMethodCallHandler(
        const MethodChannel(filesChannelName), null));
    await pump(tester, picker: const PlatformFilePicker());

    Future<String> pick(Map<String, Object?> reply) async {
      answer = reply;
      await tester.tap(find.byKey(const Key('importButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('importChooseFile')));
      await tester.pumpAndSettle();
      final shown = tester
          .widgetList<Text>(find.descendant(
              of: find.byType(SnackBar), matching: find.byType(Text)))
          .map((t) => t.data ?? '')
          .join();
      ScaffoldMessenger.of(tester.element(find.byType(DataSection)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
      return shown;
    }

    final failed = await pick(
        {'status': 'ok', 'paths': <String>[], 'tooBig': 0, 'failed': 1});
    expect(failed, _en.importPickUnavailable);
    final both = await pick(
        {'status': 'ok', 'paths': <String>[], 'tooBig': 1, 'failed': 1});
    expect(both, '${_en.importTooBig} ${_en.importPickUnavailable}');
  });

  testWidgets('Android Choose File…: Import is busy until the picked files '
      'are copied, so a second pick cannot empty the first one\'s copies',
      (tester) async {
    Future<void> chooseFile() async {
      await tester.tap(find.byKey(const Key('importButton')));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const Key('importChooseFile')));
      await tester.pump(const Duration(milliseconds: 500));
    }

    final copying = Completer<PickedFiles>();
    final picker = _SlowPicker(copying.future);
    await pump(tester, picker: picker, platform: 'android');
    await chooseFile();
    expect(picker.calls, 1);
    expect(find.byType(SmallSpinner), findsOneWidget);
    await tester.tap(find.byKey(const Key('importButton')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('importChooseFile')), findsNothing,
        reason: 'no second pick while the first one is copied');
    copying.complete(const PickedFiles([], cancelled: true));
    await tester.pumpAndSettle();
    expect(find.byType(SmallSpinner), findsNothing);

    // iOS answers only after its own picker's copy, and a picker swiped
    // away is reported not to answer on some iOS versions: the row stays
    // usable while it is up.
    final open = _SlowPicker(Completer<PickedFiles>().future);
    await pump(tester, picker: open);
    await chooseFile();
    expect(open.calls, 1);
    expect(find.byType(SmallSpinner), findsNothing);
  });

  // r2native-2 (2026-12-12): a pick that meets an earlier one still holding
  // the system's file window answered "busy", which read as "Files could
  // not be opened here" and sent the user to paste the file instead (a
  // full export is tens of MB). On iOS a picker that left the screen
  // without a word kept every later pick busy until the app was quit. The
  // macOS test host takes PlatformFilePicker's files-channel branch for
  // either row; the iPhone's branch reads the same answers alike
  // (file_pick_channel_test.dart).
  group('Choose File… after an earlier pick', () {
    const channel = MethodChannel(filesChannelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Future<void> chooseFile(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('importButton')));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const Key('importChooseFile')));
      await tester.pump(const Duration(milliseconds: 500));
    }

    String snackbar(WidgetTester tester) => tester
        .widgetList<Text>(find.descendant(
            of: find.byType(SnackBar), matching: find.byType(Text)))
        .map((t) => t.data ?? '')
        .join();

    for (final platform in ['ios', 'android']) {
      testWidgets('$platform: a busy answer says another file window is '
          'open, never that files cannot be opened here', (tester) async {
        messenger.setMockMethodCallHandler(channel,
            (call) async => call.method == 'pickFiles' ? {'status': 'busy'} : null);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await pump(tester,
            picker: const PlatformFilePicker(), platform: platform);
        await chooseFile(tester);
        expect(snackbar(tester), _en.exportSaveBusy);
        expect(find.text(_en.importPickUnavailable), findsNothing);
        expect(find.byType(SmallSpinner), findsNothing);
        expect(dao.imported, isEmpty);
      });
    }

    // What CloudBackupPlugin.swift does now when the earlier picker is no
    // longer on screen: its call is answered cancelled, and the new pick
    // goes on. The row stays usable on iOS for this (above); the earlier
    // call then ends without a word, and the new one imports.
    testWidgets('ios: a pick that never answered ends cancelled when the '
        'next one opens, silently, and the next one imports', (tester) async {
      final dir = Directory.systemTemp.createTempSync('ct_pick_again');
      addTearDown(() => dir.deleteSync(recursive: true));
      final h = BackupHeader(
          kind: BackupKind.records, installId: _other, seq: 1);
      final copy = File('${dir.path}/r.json')
        ..writeAsStringSync(
            '${h.envelopePrefix(DateTime.utc(2026))}{"meals":[]}}');
      final silent = Completer<Object?>();
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) {
        if (call.method != 'pickFiles') return Future.value(null);
        if (++calls == 1) return silent.future;
        silent.complete({'status': 'cancelled'});
        return Future.value({
          'status': 'ok',
          'paths': [copy.path],
        });
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await pump(tester, picker: const PlatformFilePicker());

      await chooseFile(tester);
      expect(calls, 1);
      expect(snackbar(tester), isEmpty);
      expect(find.byType(SmallSpinner), findsNothing);

      await chooseFile(tester);
      expect(calls, 2);
      // Real file I/O: each await needs the real event loop, then a pump
      // for the continuation in the test's zone.
      for (var i = 0; i < 40 && copy.existsSync(); i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(dao.imported, hasLength(1));
      expect(copy.existsSync(), isFalse, reason: 'the copy is deleted');
      expect(snackbar(tester), isNot(contains(_en.importPickUnavailable)));
      expect(snackbar(tester), isNot(contains(_en.exportSaveBusy)));
    });
  });

  // A restore keeps a meal the phone logged from a photo over the backup's
  // own, maybe corrected, one: no scan may log photos while it is offered.
  testWidgets('a longer look-back starts no scan while a restore is offered, '
      'and an offer ends one that runs', (tester) async {
    // With no look for a backup under way, which holds the photos too.
    final held = BackupCoordinator(
        dao: dao,
        transport: cloud,
        prefs: prefs,
        tempDir: () async => Directory.systemTemp,
        uiEngine: false);
    final intake = FakeIntake();
    await pumpApp(
        tester,
        Scaffold(
          body: SettingsScreen(
            settings: FakeSettings(apiKey: 'k', watcherEnabled: true),
            analyzer: FakeAnalyzer(),
            dao: dao,
            photoIntake: intake,
            requestPhotoPermission: () async => true,
            cloudBackup: held,
          ),
        ),
        size: const Size(390, 3600));
    Future<void> setDays(int days) async {
      await tester.tap(find.text(_en.settingsRowLookback));
      await tester.pumpAndSettle();
      tester
          .widget<Slider>(find.byKey(const Key('lookbackSlider')))
          .onChanged!(days.toDouble());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('lookbackSetButton')));
      await tester.pumpAndSettle();
    }

    final offer = RestoreOfferPrompt(
        BackupCandidate(
            kRecordsFileName,
            BackupHeader(
                kind: BackupKind.records,
                installId: _other,
                seq: 3,
                meals: 412,
                exportedAt: '2026-11-01T08:00:00.000Z')),
        0);
    held.prompt.value = offer;
    await setDays(20);
    expect(intake.backfillScans, 0,
        reason: 'the end of the hold catches up on them');

    held.prompt.value = null;
    await setDays(30);
    expect(intake.backfillScans, 1);
    expect(intake.scanShouldContinue!(), isTrue);
    held.prompt.value = offer;
    expect(intake.scanShouldContinue!(), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('the import dialog says to choose the file first, and to paste '
      'only as the other way, in English and Chinese', (tester) async {
    // Choose File… is the first button since 1.7.0: a full export with
    // its pictures is tens of MB, which no clipboard carries.
    await pump(tester);
    await tester.tap(find.byKey(const Key('importButton')));
    await tester.pumpAndSettle();
    expect(find.text(_en.importDialogBody), findsOneWidget);
    expect(_en.importDialogBody, startsWith('Choose an exported file'));
    expect(_en.importDialogBody, contains('paste'));
    expect(_en.importDialogBody, isNot(contains('Paste the contents')));
    final zh = AppLocalizationsZh();
    expect(zh.importDialogBody, startsWith('选择导出的文件'));
    expect(zh.importDialogBody, contains('粘贴'));
    expect(zh.importDialogBody, isNot(startsWith('粘贴')));
  });

  test('a delete says done, done in part (try again), or not done', () {
    expect(backupDeleteMessage(_en, BackupDeleteResult.deleted),
        _en.backupDeleted);
    expect(backupDeleteMessage(_en, BackupDeleteResult.partial),
        allOf(_en.backupDeletePartial, contains('Try again')));
    expect(backupDeleteMessage(_en, BackupDeleteResult.failed),
        _en.backupActionFailed);
  });

  test('the import summary names pictures and what was left out', () {
    const s = ImportSummary({'meals': 2}, {},
        thumbsAdded: 2, mealsSkippedDeleted: 1);
    final text = importSummaryText(_en, s);
    expect(text, contains('Imported 2 meals and 2 pictures.'));
    expect(text, contains('1 meal you deleted on this phone was left out.'));
    expect(importSummaryText(_en, const ImportSummary({}, {}, noMatchingMeals: true)),
        _en.importNoMatchingMeals);
    expect(
        combineImportSummaries(const [
          ImportSummary({'meals': 1}, {}),
          ImportSummary({}, {}, thumbsAdded: 3),
        ]).thumbsAdded,
        3);
  });
}

/// Keeps every automatic run out of the widget tests' fake async (the
/// coordinator stops at G7 when iCloud is unavailable).
abstract final class CloudStateUnavailable {
  static const value = CloudState.unavailable;
}
