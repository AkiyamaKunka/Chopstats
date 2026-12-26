// The words typed in Describe a meal are kept for a day, on this phone
// only (services/describe_draft.dart). The screen's side is in
// test/ui/add_text_screen_test.dart.
import 'dart:async';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/data/db.dart';
import 'package:calorie_tracker/data/meals_dao_impl.dart';
import 'package:calorie_tracker/services/describe_draft.dart';
import 'package:calorie_tracker/services/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/source_code.dart';

void main() {
  late Directory support; // stands in for Application Support
  late DateTime now;
  late int meals;

  setUp(() {
    support = Directory.systemTemp.createTempSync('describe_draft_');
    now = DateTime(2026, 12, 21, 18, 38);
    meals = 3;
  });
  tearDown(() => support.deleteSync(recursive: true));

  /// As a new start of the app sees it: nothing remembered but the file.
  DescribeDraft draft({bool folder = true, Future<int?> Function()? count}) =>
      DescribeDraft(
          LocalNoBackupStore(
              root: () async => support, createMissingDirectory: folder),
          meals: count ?? () async => meals,
          clock: () => now);

  File file() =>
      File('${support.path}/$localStoreDirName/describe_draft.json');

  test('the words come back in a new process, for a day', () async {
    expect(await draft().read(), isNull);
    await draft().keep('half a roast duck\n半只烧鸭');
    now = now.add(const Duration(hours: 23, minutes: 59));
    expect(await draft().read(), 'half a roast duck\n半只烧鸭');
    expect(await draft().read(), isNotNull, reason: 'reading keeps them');
    now = now.add(const Duration(minutes: 2));
    expect(await draft().read(), isNull);
    expect(file().existsSync(), isFalse, reason: 'old words are deleted');
  });

  test('the day and the clock they are for come back with them; words kept '
      'without, as by an earlier version, are of when they were kept', () async {
    await draft()
        .keep('half a roast duck', day: '2026-12-20', time: '11:04 PM');
    expect(await draft().words(), (
      text: 'half a roast duck',
      day: '2026-12-20',
      time: '11:04 PM',
      begun: now.toLocal(),
      setBack: null,
    ));
    expect(await draft().read(), 'half a roast duck');
    await draft().keep('eggs');
    expect(await draft().words(),
        (
      text: 'eggs',
      day: null,
      time: null,
      begun: now.toLocal(),
      setBack: null,
    ));
    // What a day in the words is counted from, and one that is not wanted.
    final begun = DateTime(2026, 12, 21, 18, 30, 12, 345);
    await draft()
        .keep('yesterday: eggs', begun: begun, setBack: '2026-12-20');
    expect(await draft().words(), (
      text: 'yesterday: eggs',
      day: null,
      time: null,
      begun: begun,
      setBack: '2026-12-20',
    ));
    await draft().delete();
    expect(await draft().words(), isNull);
  });

  test('a meal logged since then: they do not come back', () async {
    await draft().keep('half a roast duck');
    meals = 4;
    expect(await draft().read(), isNull);
    expect(file().existsSync(), isFalse);
  });

  // Watch Camera Roll logs photos while the user is away. Such a meal
  // took the words with it.
  test('a photo the app logged on its own meanwhile: they come back; a meal '
      'the user logged: they do not', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final db = await openAppDatabase(path: '${support.path}/meals.db');
    addTearDown(db.close);
    final dao = SqfliteMealsDao(db, clock: () => now);
    Future<void> log(String source, [String hash = '']) => dao.saveMeal(Meal(
        id: 0,
        date: '2026-12-21',
        time: '6:40 PM',
        timestamp: '2026-12-21T18:40:00.000',
        source: source,
        imageHash: hash,
        analysis: const {'is_food': true, 'total_calories': 500}));

    await log(MealSource.manualText);
    await draft(count: dao.mealsLoggedByUser).keep('half a roast duck');
    await log(MealSource.appWatch, 'h1');
    expect(await draft(count: dao.mealsLoggedByUser).read(),
        'half a roast duck');
    for (final (i, source) in const [
      MealSource.appPhoto,
      MealSource.manualText,
      MealSource.appManual,
      MealSource.appManualPhoto,
      MealSource.appRepeat,
    ].indexed) {
      await draft(count: dao.mealsLoggedByUser).keep('half a roast duck');
      await log(source, 'u$i');
      expect(await draft(count: dao.mealsLoggedByUser).read(), isNull,
          reason: source);
    }
  });

  test('a meal deleted since then changes nothing', () async {
    await draft().keep('half a roast duck');
    meals = 2;
    expect(await draft().read(), 'half a roast duck');
  });

  test('deleted, or an empty field: nothing is kept', () async {
    await draft().keep('half a roast duck');
    await draft().delete();
    expect(await draft().read(), isNull);
    await draft().keep('half a roast duck');
    await draft().keep(' \n ');
    expect(file().existsSync(), isFalse);
  });

  test('discarded while the words are still being written: they are gone',
      () async {
    final counted = Completer<int>();
    final it = draft(count: () => counted.future);
    final kept = it.keep('half a roast duck');
    final deleted = it.delete();
    counted.complete(3);
    await Future.wait([kept, deleted]);
    expect(await draft().read(), isNull);
  });

  test('words typed while an earlier description was on its way: its meals '
      'are no reason to drop them, one or several', () async {
    await draft(count: () async => null).keep('eggs');
    expect(await draft(count: () async => 5).read(), 'eggs');
  });

  test('a meal count that cannot be read loses no words', () async {
    Future<int> broken() async => throw StateError('disk');
    await draft(count: broken).keep('eggs');
    expect(await draft().read(), 'eggs');
    expect(await draft(count: broken).read(), 'eggs');
  });

  test('no folder to write to (iPhone before the app made it): nothing is '
      'kept, and nothing fails', () async {
    await draft(folder: false).keep('eggs');
    expect(await draft(folder: false).read(), isNull);
    await draft(folder: false).delete();
    expect(support.listSync(), isEmpty);
  });

  // No phone backup and no transfer takes that folder (manifest_gate_test).
  test('they are one document of the backup-excluded folder', () async {
    await draft().keep('half a roast duck');
    expect([
      for (final f in support.listSync(recursive: true))
        if (f is File) f.path
    ], [
      file().path
    ]);
  });

  test('the app hands Describe the platform store, and drops old words at '
      'its start', () {
    final init =
        codeOf(appSource('lib/ui/di.dart')).replaceAll(RegExp(r'\s+'), ' ');
    // No count while a description is on its way: how many meals it will be
    // is not known, and they are no newer than words typed after it.
    expect(
        init,
        contains('final describeDraft = DescribeDraft('
            'LocalNoBackupStore.platform(), '
            'meals: () async => describedMeals.waiting == 0 '
            '? await dao.mealsLoggedByUser() : null); '
            'unawaited(describeDraft.read());'));
    expect(init, contains('describeDraft: describeDraft,'));
  });
}
