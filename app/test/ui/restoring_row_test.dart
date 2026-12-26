// While an iCloud backup is being restored, Today and the iCloud Backup row
// in Settings say so, the meals first and then the pictures; and what a
// restore says when it ends.
import 'dart:io';

import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:calorie_tracker/ui/backup_sheets.dart';
import 'package:calorie_tracker/ui/screens/settings/data_section.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_theme_harness.dart';
import '../support/fake_cloud_transport.dart';
import 'fakes.dart';

/// A coordinator whose restore is where the test puts it.
class _Restoring extends BackupCoordinator {
  _Restoring({required super.prefs})
      : super(
            dao: FakeDao(),
            transport: FakeCloudTransport(),
            tempDir: () async => Directory.systemTemp);

  final ValueNotifier<RestoreProgress?> progress = ValueNotifier(null);
  RestoreSummary answer = const RestoreSummary();

  @override
  ValueListenable<RestoreProgress?> get restoring => progress;

  @override
  Future<RestoreSummary> restore(BackupCandidate c) async => answer;
}

void main() {
  late _Restoring backup;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    backup = _Restoring(prefs: await SharedPreferences.getInstance());
  });

  for (final lang in ['en', 'zh']) {
    final l = lookupAppLocalizations(Locale(lang));

    testWidgets('[$lang] Today says a restore is running, and how far it is',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(
          tester,
          Scaffold(
              body: TodayScreen(dao: FakeDao(), restoring: backup.restoring)),
          locale: Locale(lang));
      expect(find.byKey(const Key('restoringRow')), findsNothing);

      backup.progress.value = const RestoreProgress();
      await tester.pump();
      expect(find.text(l.todayRestoring), findsOneWidget);
      expect(find.text(l.todayScanKeepOpen), findsOneWidget);

      backup.progress.value = const RestoreProgress(mealsIn: true, of: 12);
      await tester.pump();
      expect(find.text(l.todayRestoringPictures(1, 12)), findsOneWidget);
      final said = find.bySemanticsLabel(l.todayRestoringPicturesLabel);
      expect(said, findsOneWidget);

      // The count moves on; a screen reader is not told each time.
      backup.progress.value =
          const RestoreProgress(mealsIn: true, months: 12, of: 12);
      await tester.pump();
      expect(find.text(l.todayRestoringPictures(12, 12)), findsOneWidget);
      expect(said, findsOneWidget);

      backup.progress.value = null;
      await tester.pump();
      expect(find.byKey(const Key('restoringRow')), findsNothing);
      semantics.dispose();
    });

    testWidgets('[$lang] so does the iCloud Backup row', (tester) async {
      await pumpApp(
          tester,
          Scaffold(
              body: ListView(children: [
            DataSection(
                dao: FakeDao(), onOpenPrivacyPolicy: () {}, backup: backup),
          ])),
          size: const Size(390, 1400),
          locale: Locale(lang));
      String line() => tester
          .widget<Text>(find.byKey(const Key('backupStatusLine')))
          .data!;
      expect(line(), l.backupStatusNotStarted);
      backup.progress.value = const RestoreProgress();
      await tester.pump();
      expect(line(), l.todayRestoring);
    });

    for (final (what, answer, said) in [
      (
        'corrected numbers',
        const RestoreSummary(mealsAdded: 3, thumbsAdded: 2, mealsCorrected: 2),
        joinSentences(
            l, [l.backupRestoreDone(3, 2), l.importMealsCorrected(2)]),
      ),
      (
        'a full phone',
        const RestoreSummary(ok: false, storageFull: true),
        l.errStorageFull,
      ),
      (
        'a backup of a newer app',
        const RestoreSummary(ok: false, refused: 25),
        l.backupRestoreTooNew,
      ),
      (
        'a backup out of reach',
        const RestoreSummary(ok: false),
        l.backupRestoreFailed,
      ),
    ]) {
      testWidgets('[$lang] at the end it says: $what', (tester) async {
        backup.answer = answer;
        const candidate = BackupCandidate(
            kRecordsFileName,
            BackupHeader(
                kind: BackupKind.records,
                installId: 'fedcba9876543210fedcba9876543210',
                seq: 1,
                meals: 3));
        await pumpApp(
            tester,
            Scaffold(
                body: Builder(
                    builder: (context) => TextButton(
                        onPressed: () =>
                            showRestoreOffer(context, backup, candidate, 0),
                        child: const Text('offer')))),
            locale: Locale(lang));
        await tester.tap(find.text('offer'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('backupRestore')));
        await tester.pumpAndSettle();
        expect(find.text(said), findsOneWidget);
      });
    }
  }
}
