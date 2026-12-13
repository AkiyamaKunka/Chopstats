// Restore protects someone else's backup on a shared iCloud account (review
// N1, 2026-12-12): a family with two iPhones on one Apple ID, say.
//
// Two guards in backup_coordinator.dart, which no other test fails
// without:
//  * _importBackup imports a file only while it is still the backup of the
//    install the user chose (`h.installId != installId`). Without it,
//    Restore on phone A's backup, after phone B wrote over that file,
//    merges B's meals into this log and adopts B's file.
//  * restoreTakesOver is true only while this iPhone has no backup of its
//    own (`_prefs.lastSeq == 0`). Without it, a plain Restore on a phone
//    that already backs up adopts the other phone's file, and the run
//    that follows writes over it: two phones would keep taking the backup
//    from each other.
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:calorie_tracker/services/backup/backup_prefs.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/backup_coordinator_rig.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  BackupCoordinatorRig.initFfi();

  late BackupCoordinatorRig rig;
  setUp(() async {
    rig = BackupCoordinatorRig();
    await rig.setUp();
  });
  tearDown(() => rig.tearDown());

  Future<List<String>> mealNames() async => [
        for (final m in await rig.dao.mealsBetween('2000-01-01', '2099-12-31'))
          '${m.analysis['meal_description']}',
      ];

  test('a records file that changed owner since the offer is not restored',
      () async {
    await rig.otherPhoneBackup(meals: 3);
    await rig.c.launchCheckForTest();
    final offer = rig.c.prompt.value as RestoreOfferPrompt;
    expect(offer.candidate.header.installId, otherInstall);
    expect(offer.candidate.path, kRecordsFileName);

    // Before the tap, a third iPhone on the account writes its own backup
    // over that file.
    final third = await rig.openLog('third');
    await rig.seed(third, '2026-11-20', name: 'someone else dinner');
    await rig.putRecords(third, installId: thirdInstall, seq: 1);
    expect(rig.cloud.headerOf(kRecordsFileName)!.installId, thirdInstall);

    final s = await rig.c.restore(offer.candidate);
    expect(s.ok, isFalse);
    expect(await mealNames(), isEmpty,
        reason: 'not one of the third iPhone\'s meals is merged in');
    expect((await rig.dao.backupCounts()).meals, 0);
    expect(rig.prefs.getString(BackupPrefs.kAdoptedFrom), isNull,
        reason: 'and its file is not adopted');
    expect(rig.prefs.getStringList(BackupPrefs.kOffersAnswered) ?? const [],
        isNot(contains(otherInstall)),
        reason: 'the offer comes back, for the file as it is now');
    expect(rig.cloud.headerOf(kRecordsFileName)!.installId, thirdInstall);
  });

  test('a restore on a phone that already backs up is a merge, not a '
      'takeover', () async {
    // This iPhone backs up once.
    await rig.seed(rig.dao, '2026-11-01', name: 'my lunch');
    await rig.ready();
    expect(await rig.run(), BackupState.uploading);
    expect(rig.prefs.getInt(BackupPrefs.kLastSeq), 1);
    final me = rig.prefs.getString(BackupPrefs.kInstallId)!;
    expect(rig.cloud.headerOf(kRecordsFileName)!.installId, me);

    // Then another iPhone on the account owns the canonical file, and this
    // one's next run leaves it alone (G3).
    await rig.otherPhoneBackup(meals: 2);
    await rig.seed(rig.dao, '2026-11-02', name: 'my dinner');
    expect(await rig.run(), BackupState.otherDevice);

    // The launch's look offers that backup.
    rig.c.prompt.value = null;
    await rig.c.launchCheckForTest();
    final offer = rig.c.prompt.value as RestoreOfferPrompt;
    expect(offer.candidate.path, kRecordsFileName);
    expect(offer.candidate.header.installId, otherInstall);
    expect(rig.c.restoreTakesOver(offer.candidate), isFalse,
        reason: 'the restore sheet must not say this iPhone takes it over');

    final s = await rig.c.restore(offer.candidate);
    expect(s.ok, isTrue);
    expect(s.mealsAdded, 2);
    expect(await mealNames(),
        unorderedEquals(['my lunch', 'my dinner', '2026-10-01', '2026-10-02']));
    expect(rig.prefs.getString(BackupPrefs.kAdoptedFrom), isNull);

    // Still the other iPhone's backup after the restore's own run and the
    // next one.
    await rig.seed(rig.dao, '2026-11-03', name: 'my snack');
    expect(await rig.run(), BackupState.otherDevice);
    expect(rig.cloud.headerOf(kRecordsFileName)!.installId, otherInstall);
    expect(rig.cloud.headerOf(kRecordsFileName)!.meals, 2);
  });
}
