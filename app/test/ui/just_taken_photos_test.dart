/// The photos just taken, on the Log sheet: a photo of lunch is logged from
/// there with Log, the photo and Done, without the Recent photos page in
/// between. Shown only while the app may see all photos: that is read, never
/// asked for, and nothing is sent before a tap.
library;

import 'dart:convert';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/photo_marks.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

final _now = DateTime(2026, 12, 23, 12, 30);
final _en = AppLocalizationsEn();

/// One pixel.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUl'
    'EQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

class _Log extends FakeDao implements PhotoMarkStore {
  Map<String, PhotoMark> marks = {};

  @override
  Future<Map<String, PhotoMark>> photoMarks(Map<String, DateTime> at) async =>
      {...marks};
}

class _Roll extends FakePicker {
  int listed = 0;
  Set<String> screenshots = {};
  Object? broken;

  @override
  Future<List<RecentAsset>> recentAssets({int limit = 30}) async {
    listed++;
    if (broken case final error?) throw error;
    return [
      for (final a in await super.recentAssets(limit: limit))
        RecentAsset(a.id, a.fileName, a.createdAt,
            isScreenshot: screenshots.contains(a.id)),
    ];
  }
}

IntakePhoto _photo(String id, Duration ago) => IntakePhoto(
    _png, id, '$id.HEIC',
    capturedAt: _now.subtract(ago));

final _strip = find.byKey(const Key('justTakenPhotos'));
Finder _tile(int i) => find.byKey(Key('justTaken$i'));

void main() {
  setUpAll(loadIphoneFonts);

  late _Log dao;
  late _Roll roll;
  late FakeSettings settings;
  late List<String> sent;
  bool? access;

  setUp(() {
    dao = _Log();
    settings = FakeSettings();
    sent = [];
    access = true;
    roll = _Roll()
      ..photos = [
        _photo('lunch', const Duration(minutes: 2)),
        _photo('drink', const Duration(minutes: 5)),
      ];
  });

  Future<void> openSheet(WidgetTester tester,
      {String? day,
      Size size = const Size(390, 844),
      EdgeInsets padding = const EdgeInsets.only(top: 47, bottom: 34),
      double scale = 1,
      Locale locale = const Locale('en'),
      bool usual = false}) async {
    final services = makeServices(
        dao: dao,
        usualFoods:
            usual ? await makeUsualFoods(dao, clock: () => _now) : null,
        picker: roll,
        settings: settings,
        fullPhotoAccess: () async => access,
        processPhoto: (p) async {
          sent.add(p.assetId);
          return const PhotoOutcome(PhotoOutcomeKind.skipped, 'no food');
        });
    await pumpApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const Key('open'),
              onPressed: () =>
                  openAddFlow(context, services, day: day, now: () => _now),
              child: const Text('open'),
            ),
          ),
        ),
        size: size,
        padding: padding,
        scale: scale,
        locale: locale);
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('addFromPhotos')), findsOneWidget);
  }

  testWidgets('logged by the scan while the sheet is open: a tap shows its '
      'meal, and sends nothing', (tester) async {
    dao.seed(foodMeal(
        id: 7, date: '2026-12-23', items: [foodItem('Noodles', 500)]));
    await openSheet(tester);
    dao.marks = {'lunch': const PhotoMark(PhotoMarkKind.logged, mealId: 7)};
    await tester.tap(_tile(0));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mealResultSheet')), findsOneWidget);
    expect(find.text(_en.outcomeAlreadyTracked), findsOneWidget);
    expect(find.text('Noodles'), findsWidgets);
    expect(sent, isEmpty);
    expect(roll.loadedOriginals, isEmpty);
  });

  testWidgets('a tap on the newest photo sends that one, with the page of '
      'Recent photos under its answer', (tester) async {
    await openSheet(tester);
    expect(_strip, findsOneWidget);
    expect(find.text(_en.addJustTaken), findsOneWidget);
    expect(tester.getTopLeft(_strip).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('addFromPhotos'))).dy));
    expect(_tile(1), findsOneWidget);
    expect(_tile(2), findsNothing);
    expect(roll.loadedOriginals, isEmpty, reason: 'nothing is read yet');

    await tester.tap(_tile(0));
    await tester.pumpAndSettle();
    expect(sent, ['lunch']);
    expect(roll.loadedOriginals, ['lunch']);
    expect(find.byType(AddPhotoScreen), findsOneWidget);
    expect(find.byKey(const Key('addFixMeal')), findsNothing,
        reason: 'the sheet closed');
  });

  testWidgets('the consent comes first; Not now sends nothing',
      (tester) async {
    settings.aiConsent = {};
    await openSheet(tester);
    await tester.tap(_tile(0));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('aiConsentDialog')), findsOneWidget);
    expect(roll.loadedOriginals, isEmpty);
    await tester.tap(find.byKey(const Key('aiConsentNotNow')));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(roll.loadedOriginals, isEmpty);
  });

  testWidgets('up to four of the last three hours, without screenshots and '
      'those the app has an answer for', (tester) async {
    roll
      ..screenshots = {'shot'}
      ..photos = [
        _photo('tomorrow', const Duration(days: -1)),
        for (final (id, minutes) in [
          ('shot', 1), ('a', 2), ('logged', 3), ('b', 4), ('nofood', 5),
          ('c', 90), ('d', 170), ('e', 175), //
        ])
          _photo(id, Duration(minutes: minutes)),
        _photo('old', const Duration(hours: 4)),
      ];
    dao.marks = {
      'logged': const PhotoMark(PhotoMarkKind.logged, mealId: 7),
      'nofood': const PhotoMark(PhotoMarkKind.noFood),
    };
    await openSheet(tester);
    expect(roll.thumbnailed.toSet(), {'a', 'b', 'c', 'd'});
    expect(_tile(3), findsOneWidget);
    expect(_tile(4), findsNothing);
  });

  for (final full in [false, null]) {
    testWidgets('access to all photos: $full. The library is not listed, '
        'which would ask for it', (tester) async {
      access = full;
      await openSheet(tester);
      expect(_strip, findsNothing);
      expect(roll.listed, 0);
    });
  }

  testWidgets('no photo of the last hours, a library that cannot be read, '
      'another day: the sheet as it was', (tester) async {
    roll.photos = [_photo('old', const Duration(hours: 4))];
    await openSheet(tester);
    expect(_strip, findsNothing);
    await tester.pumpWidget(const SizedBox());

    roll
      ..photos = [_photo('lunch', const Duration(minutes: 2))]
      ..broken = StateError('library');
    await openSheet(tester);
    expect(_strip, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());

    roll
      ..broken = null
      ..listed = 0;
    await openSheet(tester, day: '2026-12-20');
    expect(_strip, findsNothing);
    expect(roll.listed, 0);
  });

  testWidgets('at the largest text and without room they stay out',
      (tester) async {
    await openSheet(tester, scale: 53 / 17);
    expect(_strip, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await openSheet(tester, size: const Size(320, 480));
    expect(_strip, findsNothing);
    expect(tester.takeException(), isNull);
  });

  // A food in the way of the photos hid them from everybody who logs daily.
  const notch = EdgeInsets.only(top: 47, bottom: 34);
  for (final (name, size, padding, scale, foods) in const [
    ('no room for both', Size(375, 667), EdgeInsets.only(top: 20), 1.0, 0),
    ('no room for both, larger text', Size(390, 844), notch, 1.12, 0),
    ('room for both', Size(440, 956), notch, 1.0, 1),
  ]) {
    testWidgets('$name: a usual food of this hour does not take the place of '
        'the photos', (tester) async {
      for (final day in ['20', '21', '22']) {
        dao.seed(foodMeal(
            id: 0,
            date: '2026-12-$day',
            time: '12:10 PM',
            description: 'Chicken salad',
            items: [foodItem('Chicken salad', 450)]));
      }
      await openSheet(tester,
          size: size, padding: padding, scale: scale, usual: true);
      expect(_strip, findsOneWidget);
      expect(find.text(_en.usualNowHeader), findsNWidgets(foods));
    }, skip: !haveIphoneFonts);
  }

  for (final usual in [false, true]) {
    testWidgets('no photo yet, so to the Camera and back to the open sheet: it '
        'is there, and no row has moved (usual foods: $usual)', (tester) async {
      final lunch = roll.photos;
      roll.photos = [];
      for (final day in ['20', '21', '22']) {
        dao.seed(foodMeal(
            id: 0,
            date: '2026-12-$day',
            time: '12:10 PM',
            description: 'Chicken salad',
            items: [foodItem('Chicken salad', 450)]));
      }
      await openSheet(tester, usual: usual);
      expect(_strip, findsNothing);
      final row = tester.getTopLeft(find.byKey(const Key('addFromPhotos')));

      roll.photos = lunch;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(_strip, findsOneWidget);
      expect(tester.getTopLeft(find.byKey(const Key('addFromPhotos'))), row);
      expect(sent, isEmpty);

      // Another one: beside it, and nothing opens or closes.
      roll.photos = [_photo('dessert', Duration.zero), ...lunch];
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(_tile(2), findsOneWidget);
      await tester.tap(_tile(0));
      await tester.pumpAndSettle();
      expect(sent, ['dessert']);
      // Beside the usual foods, whether there is room for three is measured.
    }, skip: usual && !haveIphoneFonts);
  }

  for (final (size, lang, usual) in [
    for (final size in const [Size(320, 568), Size(320, 693), Size(360, 640)])
      for (final (lang, usual) in const [
        ('en', false), ('en', true), ('zh', false), ('zh', true), //
      ])
        (size, lang, usual),
  ]) {
    testWidgets('a small phone, $size, $lang, usual foods: $usual: the photos have '
        'their place', (tester) async {
      roll.photos = [
        for (var i = 0; i < 4; i++) _photo('p$i', Duration(minutes: 2 + i)),
      ];
      for (final day in ['20', '21', '22']) {
        dao.seed(foodMeal(
            id: 0,
            date: '2026-12-$day',
            time: '12:10 PM',
            description: 'Chicken salad',
            items: [foodItem('Chicken salad', 450)]));
      }
      await openSheet(tester,
          size: size,
          padding: size.height == 693
              ? const EdgeInsets.only(top: 47, bottom: 34)
              : const EdgeInsets.only(top: 20),
          locale: Locale(lang),
          usual: usual);
      expect(_strip, findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(tester.getBottomLeft(find.byKey(const Key('addFixMeal'))).dy,
          lessThanOrEqualTo(size.height),
          reason: 'no row leaves the screen for them');
      await tester.tap(_tile(1));
      await tester.pumpAndSettle();
      expect(sent, ['p1']);
    }, skip: !haveIphoneFonts);
  }

  testWidgets('each is a button that says which photo it is', (tester) async {
    final handle = tester.ensureSemantics();
    await openSheet(tester);
    expect(
        tester.getSemantics(find
            .ancestor(of: _tile(0), matching: find.byType(ClipRRect))
            .first),
        isSemantics(isButton: true, hasTapAction: true));
    expect(find.bySemanticsLabel(RegExp('12:28')), findsOneWidget);
    handle.dispose();
  });
}
