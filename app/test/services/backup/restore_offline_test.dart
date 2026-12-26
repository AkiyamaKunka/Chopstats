/// A restore whose pictures do not come: offline, with iCloud out of reach,
/// or on a phone that is full by then. The meals are in; the pictures are
/// not waited for one long time after another, and come in later.
library;

import 'dart:io';

import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/services/backup/backup_files.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:calorie_tracker/services/backup/cloud_backup_channel.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/backup_coordinator_rig.dart';
import '../../support/fake_cloud_transport.dart';

/// Adds up how long the calls waited for files that did not come.
class _CountingCloud extends FakeCloudTransport {
  Duration waited = Duration.zero;
  bool full = false;

  @override
  Future<CloudResult> fetch(String path, String destPath,
      {required Duration timeout}) async {
    if (full && path != kRecordsFileName) {
      return const CloudResult(CloudResultKind.diskFull);
    }
    final r = await super.fetch(path, destPath, timeout: timeout);
    if (r.kind == CloudResultKind.timeout) waited += timeout;
    return r;
  }
}

const _months = 24;
String _month(int i) =>
    '${2024 + i ~/ 12}-${'${i % 12 + 1}'.padLeft(2, '0')}';

void main() {
  setUpAll(BackupCoordinatorRig.initFfi);
  late BackupCoordinatorRig rig;
  late _CountingCloud cloud;
  setUp(() async {
    rig = BackupCoordinatorRig();
    await rig.setUp();
    await rig.c.stop();
    rig.cloud = cloud = _CountingCloud();
    rig.c = rig.make();
    // Two years of the other phone's meals, a picture in each month.
    final w = BackupFileWriter(
        dao: rig.otherDao, platform: 'ios', clock: () => rig.now);
    for (var i = 0; i < _months; i++) {
      final id = await rig
          .seed(rig.otherDao, '${_month(i)}-05', hash: 'photo$i');
      await rig.otherDao.saveMealThumb(id, rigJpeg(i));
      final f = await w.writePictures('${rig.tmp.path}/$i.json',
          installId: otherInstall, seq: 5, month: _month(i));
      cloud.files[picturesPath(_month(i))] = await File(f.path).readAsBytes();
    }
    await rig.putRecords(rig.otherDao, installId: otherInstall);
    await rig.ready();
  });
  tearDown(() => rig.tearDown());

  Future<RestoreSummary> restore() async {
    await rig.c.launchCheckForTest();
    return rig.c
        .restore((rig.c.prompt.value! as RestoreOfferPrompt).candidate);
  }

  Future<int> pictures(SqfliteMealsDao d) async =>
      (await d.backupCounts()).thumbs;

  test('offline, a restore ends after a few minutes, and the pictures come '
      'in once iCloud is back', () async {
    cloud.unreachable
        .addAll([for (var i = 0; i < _months; i++) picturesPath(_month(i))]);
    final s = await restore();
    expect((s.ok, s.mealsAdded, s.thumbsAdded), (true, _months, 0));
    expect((s.failedMonths, s.picturesFollow), (_months, true));
    expect(cloud.waited, lessThanOrEqualTo(const Duration(minutes: 3)));

    // Nor does a backup later on wait for every month.
    await rig.run();
    cloud.waited = Duration.zero;
    await rig.run();
    expect(cloud.waited, lessThanOrEqualTo(const Duration(seconds: 40)));

    cloud.unreachable.clear();
    cloud.notDownloaded.clear();
    await rig.c.backUpNow();
    expect(await pictures(rig.dao), _months);
  });

  test('a month that is on the phone by now still comes in', () async {
    cloud.unreachable.addAll(
        [for (var i = 0; i < _months - 1; i++) picturesPath(_month(i))]);
    final s = await restore();
    expect((s.thumbsAdded, s.failedMonths), (1, _months - 1));
  });

  test('one that does not come costs the others nothing', () async {
    cloud.unreachable.addAll([picturesPath(_month(3)), picturesPath(_month(9))]);
    final s = await restore();
    expect((s.thumbsAdded, s.failedMonths), (_months - 2, 2));
  });

  test('a phone that is full by then is said to be full', () async {
    cloud.full = true;
    final s = await restore();
    expect((s.ok, s.mealsAdded, s.storageFull), (true, _months, true));
  });
}
