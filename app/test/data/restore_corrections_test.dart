/// A meal corrected on the old phone keeps its corrected numbers through an
/// import or an iCloud restore, also when the new phone has logged the same
/// meal again by itself; and the backup that had them is not lost.
///
/// test/fixtures/old_exports holds the files the released versions write:
/// each was made by that version's own code, from a log with two photo
/// meals (Noodles, 900 kcal by the AI, corrected to 450 and moved to
/// 01:10 PM; Rice and fish, 610, untouched) and two typed ones (Porridge,
/// 700, corrected to 320 and moved a day back; Apple, 95, untouched).
library;

import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/backup/backup_coordinator.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/backup_coordinator_rig.dart';
import '../support/full_phone.dart';

const _versions = ['1.9.0', '1.10.0', '1.11.0'];

String _file(String version, String kind) =>
    File('test/fixtures/old_exports/v${version}_$kind.json')
        .readAsStringSync();

const _lunchPhoto = 'aa11';
const _porridgeStamp = '2026-11-09T08:01:00.000300';

Meal _meal(
        {required int cal,
        String hash = '',
        String date = '2026-11-08',
        String time = '12:30 PM',
        String stamp = '2026-11-11T07:00:00.000000',
        bool corrected = false}) =>
    Meal(
        id: 0,
        date: date,
        time: time,
        timestamp: stamp,
        source: hash.isEmpty ? MealSource.manualText : MealSource.appWatch,
        imageHash: hash,
        corrected: corrected,
        analysis: {
          'is_food': true,
          'meal_description': 'here',
          'total_calories': cal,
        });

void main() {
  setUpAll(BackupCoordinatorRig.initFfi);
  late BackupCoordinatorRig rig;
  setUp(() => (rig = BackupCoordinatorRig()).setUp());
  tearDown(() => rig.tearDown());

  Future<List<(String, String, Object?, bool)>> log([SqfliteMealsDao? d]) async =>
      [
        for (final m
            in await (d ?? rig.dao).mealsBetween('2026-01-01', '2026-12-31'))
          (m.date, m.time, m.analysis['total_calories'], m.corrected)
      ]..sort((a, b) => '$a'.compareTo('$b'));

  const whole = [
    ('2026-11-08', '01:10 PM', 450, true),
    ('2026-11-08', '06:45 PM', 610, false),
    ('2026-11-08', '08:00 AM', 320, true),
    ('2026-11-09', '10:00 AM', 95, false),
  ];

  /// This phone, as its own photo scan and an earlier move left it: both
  /// meals are here with the numbers nobody has corrected yet.
  Future<(int, int)> loggedAgainHere() async => (
        await rig.dao.saveMeal(_meal(cal: 880, hash: _lunchPhoto),
            markStatus: IngestionStatus.saved),
        await rig.dao.saveMeal(_meal(
            cal: 700,
            date: '2026-11-09',
            time: '08:00 AM',
            stamp: _porridgeStamp)),
      );

  for (final v in _versions) {
    for (final kind in ['export', 'icloud']) {
      test('$v, $kind: corrected numbers replace the untouched ones here',
          () async {
        final (lunch, porridge) = await loggedAgainHere();
        final s = await rig.dao.importJson(_file(v, kind));
        expect(await log(), whole);
        expect(s.mealsCorrected, 2);
        expect(s.added['meals'], 2);
        expect(s.skipped['meals'], 2);
        expect(s.refusedRecords, 0);
        // The same meals, so their pictures and ledger rows still belong.
        expect((await rig.dao.mealSnapshot(lunch))!.meal.imageHash, _lunchPhoto);
        expect((await rig.dao.mealSnapshot(porridge))!.meal.timestamp,
            _porridgeStamp);

        final again = await rig.dao.importJson(_file(v, kind));
        expect(again.mealsCorrected, 0);
        expect(again.totalAdded, 0);
        expect(again.changedAnything, isFalse);
        expect(await log(), whole);
      });
    }

    test('$v: into an empty phone, with the corrected numbers', () async {
      final s = await rig.dao.importJson(_file(v, 'export'));
      expect(await log(), whole);
      expect((s.mealsCorrected, s.thumbsAdded), (0, 2));
    });

    test('$v: a restore brings them back, and the next backup keeps them',
        () async {
      await loggedAgainHere();
      final theirs = utf8.encode(_file(v, 'icloud'));
      rig.cloud.files[kRecordsFileName] = theirs;
      await rig.ready();
      await rig.c.launchCheckForTest();
      final offer = rig.c.prompt.value! as RestoreOfferPrompt;
      final s = await rig.c.restore(offer.candidate);
      expect((s.ok, s.mealsAdded, s.mealsCorrected), (true, 2, 2));
      expect(await log(), whole);

      await rig.run();
      final now = rig.cloud.files[kRecordsFileName]!;
      expect(now, isNot(theirs), reason: 'this phone wrote its own');
      final read = await rig.openLog('read-back');
      await read.importJson(utf8.decode(now));
      expect(await log(read), whole);
      expect(rig.cloud.files[kPreviousFileName], theirs,
          reason: 'the backup it took over is kept as the previous copy');
    });
  }

  test('a meal edited on this phone stays as it is', () async {
    await rig.dao.saveMeal(
        _meal(cal: 500, hash: _lunchPhoto, corrected: true),
        markStatus: IngestionStatus.saved);
    await rig.dao.saveMeal(
        _meal(cal: 333, stamp: _porridgeStamp, corrected: true));
    final s = await rig.dao.importJson(_file('1.11.0', 'export'));
    expect(s.mealsCorrected, 0);
    expect([for (final m in await log()) m.$3],
        unorderedEquals([500, 333, 610, 95]));
  });

  test('an estimate in the file replaces nothing', () async {
    await rig.dao.saveMeal(_meal(cal: 777, hash: 'bb22'),
        markStatus: IngestionStatus.saved);
    final s = await rig.dao.importJson(_file('1.11.0', 'export'));
    expect(s.mealsCorrected, 0);
    expect([for (final m in await log()) m.$3], contains(777));
  });

  test('of several meals here with one stamp, none is guessed at', () async {
    for (final cal in [700, 701]) {
      await rig.dao.saveMeal(_meal(cal: cal, stamp: _porridgeStamp));
    }
    final s = await rig.dao.importJson(_file('1.11.0', 'export'));
    expect(s.mealsCorrected, 0);
    expect([for (final m in await log()) m.$3], containsAll([700, 701]));
  });

  test('a corrected row that holds no meal replaces nothing', () async {
    await loggedAgainHere();
    final file =
        jsonDecode(_file('1.11.0', 'export')) as Map<String, Object?>;
    final meals = (file['tables']! as Map)['meals']! as List;
    for (final m in meals.cast<Map<String, Object?>>()) {
      if (m['corrected'] == 1) m['analysis'] = 'not a meal';
    }
    final s = await rig.dao.importJson(jsonEncode(file));
    expect(s.mealsCorrected, 0);
    expect([for (final m in await log()) m.$3], containsAll([880, 700]));
  });

  test('entries that are no rows, or that this version cannot store, are '
      'counted apart from those already here', () async {
    final file =
        jsonDecode(_file('1.11.0', 'export')) as Map<String, Object?>;
    final meals = (file['tables']! as Map)['meals']! as List;
    meals
      ..add('not a row')
      ..add({...meals.first as Map, 'a_column_of_the_future': 1});
    final s = await rig.dao.importJson(jsonEncode(file));
    expect((s.added['meals'], s.skipped['meals'], s.refused['meals']),
        (4, 2, 2));
    expect(await log(), whole);
  });

  test('meals corrected to other numbers here than in the file keep the '
      'ones here, and the import counts them', () async {
    await rig.dao.importJson(_file('1.11.0', 'export'));
    final file =
        jsonDecode(_file('1.11.0', 'export')) as Map<String, Object?>;
    final meals = ((file['tables']! as Map)['meals']! as List).cast<Map>();
    // A photo meal and a typed one, corrected once more on the old phone.
    for (final m in meals.where((m) => m['corrected'] == 1)) {
      m['analysis'] = jsonEncode(
          {...jsonDecode(m['analysis'] as String) as Map, 'total_calories': 1});
    }
    final s = await rig.dao.importJson(jsonEncode(file));
    expect((s.mealsDiffer, s.mealsCorrected, s.skipped['meals']), (2, 0, 4));
    expect(s.changedAnything, isFalse);
    expect(await log(), whole);
    final same = await rig.dao.importJson(_file('1.11.0', 'export'));
    expect(same.mealsDiffer, 0);
  });

  test('the correction of a plate logged here from another shot of it',
      () async {
    // This phone logged shot "here-1" and set "aa11" aside as its copy.
    await rig.dao.saveMeal(_meal(cal: 880, hash: 'here-1'),
        markStatus: IngestionStatus.saved);
    await rig.db.insert('photo_ingestions', {
      'chat_id': 1,
      'image_hash': _lunchPhoto,
      'first_seen_at': '2026-11-08T12:31:00',
      'last_seen_at': '2026-11-08T12:31:00',
      'status': 'skipped',
    });
    await rig.db.insert('near_copy_photos',
        {
          'chat_id': 1,
          'image_hash': _lunchPhoto,
          'copy_of': 'here-1',
          'taken_ms': 1,
          'claimed_ms': 1,
        });
    final s = await rig.dao.importJson(_file('1.11.0', 'export'));
    expect(s.mealsCorrected, 1);
    expect([for (final m in await log()) m.$3],
        unorderedEquals([450, 610, 320, 95]),
        reason: 'one plate, once, with the user\'s own number');
  });

  group('a restore that cannot finish', () {
    Future<BackupCandidate> offered() async {
      await rig.ready();
      await rig.c.launchCheckForTest();
      return (rig.c.prompt.value! as RestoreOfferPrompt).candidate;
    }

    test('a full phone says so, and the backup stays the other phone\'s',
        () async {
      await rig.otherPhoneBackup();
      final theirs = Map.of(rig.cloud.files);
      final c = await offered();
      await fillUp(rig.db);
      final s = await rig.c.restore(c);
      expect((s.ok, s.storageFull), (false, true));
      expect(rig.c.restoring.value, isNull);
      expect(rig.c.status.value.busy, isFalse);
      await makeRoom(rig.db);
      expect(rig.cloud.files, theirs);
      expect(await log(), isEmpty);
    });

    test('a backup this version cannot read is not taken over', () async {
      final file =
          jsonDecode(_file('1.11.0', 'icloud')) as Map<String, Object?>;
      for (final m in ((file['tables']! as Map)['meals']! as List).cast<Map>()) {
        m['a_column_of_the_future'] = 1;
      }
      rig.cloud.files[kRecordsFileName] = utf8.encode(jsonEncode(file));
      final theirs = Map.of(rig.cloud.files);
      final s = await rig.c.restore(await offered());
      expect((s.ok, s.refused, s.mealsAdded), (false, 4, 0));
      await rig.seed(rig.dao, '2026-11-11');
      expect(await rig.run(), isNot(BackupState.uploading));
      expect(rig.cloud.files, theirs, reason: 'the only good copy');
    });
  });

  // The older copy is the first phone's whole log, under its own id.
  group('Start Fresh over a backup that was itself restored from another '
      'phone', () {
    Future<BackupCandidate> thirdPhone() async {
      await rig.otherPhoneBackup();
      await rig.ready();
      await rig.c.launchCheckForTest();
      final offer = rig.c.prompt.value! as RestoreOfferPrompt;
      expect((await rig.c.restore(offer.candidate)).ok, isTrue);
      rig.now = rig.now.add(const Duration(hours: 1));
      await rig.run();
      expect(rig.cloud.headerOf(kPreviousFileName)!.installId, otherInstall);
      await rig.c.stop();
      await rig.prefs.clear();
      rig.dao = await rig.openLog('third');
      rig.c = rig.make();
      await rig.ready();
      await rig.c.launchCheckForTest();
      return (rig.c.prompt.value! as RestoreOfferPrompt).candidate;
    }

    test('the older copy and its pictures go too', () async {
      final c = await thirdPhone();
      expect(c.path, kRecordsFileName);
      expect(await rig.c.startFresh(c), BackupDeleteResult.deleted);
      expect(rig.cloud.files, isEmpty);
    });

    test('one whose older copy cannot be read now deletes nothing and is '
        'offered again', () async {
      final c = await thirdPhone();
      rig.cloud.unreachable.add(kPreviousFileName);
      final before = Map.of(rig.cloud.files);
      expect(await rig.c.startFresh(c), BackupDeleteResult.failed);
      expect(rig.cloud.files, before);
    });

    test('pictures another backup of that phone still names stay', () async {
      await rig.putRecords(rig.otherDao,
          installId: otherInstall, path: 'Chopstats Backup 2.json');
      final c = await thirdPhone();
      final theirs = [
        for (final p in rig.cloud.files.keys)
          if (p != kRecordsFileName &&
              p != kPreviousFileName &&
              rig.cloud.headerOf(p)!.installId == otherInstall)
            p,
      ];
      expect(theirs, contains('Chopstats Backup 2.json'));
      expect(await rig.c.startFresh(c), BackupDeleteResult.deleted);
      expect(rig.cloud.files.keys, unorderedEquals(theirs));
    });
  });

  test('the meals are announced before the pictures, and a restore says how '
      'far it is', () async {
    await rig.otherPhoneBackup();
    final steps = <String>[];
    rig.c = rig.make(onDataImported: () {
      final p = rig.c.restoring.value;
      steps.add('screens: ${p == null ? 'over' : 'running'}');
    });
    rig.c.restoring.addListener(() {
      final p = rig.c.restoring.value;
      steps.add(p == null
          ? 'end'
          : p.mealsIn
              ? 'pictures ${p.months}/${p.of}'
              : 'meals');
    });
    await rig.ready();
    await rig.c.launchCheckForTest();
    await rig.c.restore((rig.c.prompt.value! as RestoreOfferPrompt).candidate);
    expect(steps, [
      'meals',
      'screens: running',
      'pictures 0/1',
      'pictures 1/1',
      'end',
      'screens: over',
    ]);
  });
}
