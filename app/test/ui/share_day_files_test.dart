// Today's Share day writes the day's report image (the meals' photos,
// names and kcal) into the cache to hand it to the share sheet. It used to
// stay there for good, one per shared day, even after a meal in it was
// deleted (h1212 priv-2). Now older ones go before the next is written, as
// older exports do (settings/data_section.dart); on Android, where
// share_plus shares a copy it made, the image goes once the sheet closes;
// on iPhone, which shares the file itself, it stays until the next Share
// day. One that was never shared goes at once.
//
// The channels are share_plus 13.3.1's and path_provider's: Android's
// Share.kt empties cacheDir/share_plus/, copies each file there and shares
// the copy; iOS (FPPSharePlusPlugin.m) shares the file's own URL.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show pumpApp;
import 'fakes.dart';

const _pathChannel = MethodChannel('plugins.flutter.io/path_provider');
const _shareChannel = MethodChannel('dev.fluttercommunity.plus/share');

Meal _meal(String date, String desc, num kcal, {String hash = ''}) => Meal(
      id: 0,
      date: date,
      time: '12:30 PM',
      timestamp: '${date}T12:30:00',
      source: 'app_photo',
      imageHash: hash,
      analysis: {
        'is_food': true,
        'total_calories': kcal,
        'total_protein_g': 20,
        'total_carbs_g': 50,
        'total_fat_g': 10,
        'meal_description': desc,
        'food_items': [
          {'name': desc, 'estimated_calories': kcal},
        ],
      },
    );

/// A 32x32 PNG: a meal photo's thumbnail.
Future<Uint8List> _thumb() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 32, 32),
      Paint()..color = const Color(0xFFFF00FF));
  final image = await recorder.endRecording().toImage(32, 32);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  late List<String> shared;

  final day1 = DateTime(2026, 12, 1, 13);
  final day2 = DateTime(2026, 12, 2, 13);

  /// share_plus as [platform] does it; [fails] throws as a share that
  /// could not open its sheet.
  void shareAs(TargetPlatform platform, {bool fails = false}) {
    messenger.setMockMethodCallHandler(_shareChannel, (call) async {
      final args = (call.arguments as Map).cast<String, Object?>();
      final paths = (args['paths'] as List).cast<String>();
      shared.addAll(paths);
      if (fails) throw PlatformException(code: 'share', message: 'no sheet');
      if (platform == TargetPlatform.android) {
        final folder = Directory('${tmp.path}/share_plus');
        if (folder.existsSync()) folder.deleteSync(recursive: true);
        folder.createSync();
        for (final p in paths) {
          File(p).copySync('${folder.path}/${p.split('/').last}');
        }
      }
      return 'dev.fluttercommunity.plus/share/unavailable';
    });
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('share_day_files_');
    shared = [];
    // getTemporaryDirectory: Android's cacheDir, iOS's Library/Caches.
    messenger.setMockMethodCallHandler(
        _pathChannel,
        (call) async =>
            call.method == 'getTemporaryDirectory' ? tmp.path : null);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_pathChannel, null);
    messenger.setMockMethodCallHandler(_shareChannel, null);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// Every file under the cache folder, by its path there.
  List<String> files() => [
        for (final f in tmp.listSync(recursive: true).whereType<File>())
          f.path.substring(tmp.path.length + 1)
      ]..sort();

  FakeDao dayDao(Uint8List thumb) {
    final dao = FakeDao();
    final lunch =
        dao.put(_meal(isoDate(day1), 'Late-night snack', 900, hash: 'a' * 32));
    dao.thumbs[lunch] = thumb;
    dao.put(_meal(isoDate(day2), 'Rice bowl', 650));
    return dao;
  }

  /// Today opened on [day] and Share day tapped, or, at [now], that past
  /// day's own page; returns once Share day is over. Drawing and writing the
  /// image are real, so real time is waited.
  Future<void> shareDay(WidgetTester tester, FakeDao dao, DateTime day,
      {DateTime? now}) async {
    await pumpApp(
        tester,
        now == null
            ? Scaffold(
                body: TodayScreen(key: UniqueKey(), dao: dao, now: () => day))
            : DayDetailScreen(
                key: UniqueKey(), dao: dao, date: isoDate(day), now: () => now),
        size: const Size(800, 2400));
    final before = shared.length;
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('shareDayButton')));
      final until = DateTime.now().add(const Duration(seconds: 30));
      while (shared.length == before && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(shared.length, before + 1, reason: 'the share sheet got the image');
    expect(shared.last, '${tmp.path}/intake_${isoDate(day)}.png');
    expect(find.byIcon(Icons.ios_share), findsOneWidget,
        reason: 'Share day is over');
  }

  /// What an earlier version, or Today closed mid-share, left in the
  /// cache, and files that are not Share day's.
  void leftBefore() {
    File('${tmp.path}/intake_2026-11-30.png').writeAsBytesSync([1, 2, 3]);
    Directory('${tmp.path}/shared_photos/abc').createSync(recursive: true);
    File('${tmp.path}/shared_photos/abc/intake_2026-11-28.png')
        .writeAsBytesSync([1]);
    File('${tmp.path}/intake_notes.png').writeAsBytesSync([1]);
    File('${tmp.path}/chopstats-2026-11-30.json').writeAsStringSync('{}');
  }

  const others = [
    'chopstats-2026-11-30.json',
    'intake_notes.png',
    'shared_photos/abc/intake_2026-11-28.png',
  ];

  testWidgets(
      'Android: the image goes once the sheet closes, and older ones '
      'before the next is written', (tester) async {
    shareAs(TargetPlatform.android);
    final dao = dayDao((await tester.runAsync(_thumb))!);
    leftBefore();

    await shareDay(tester, dao, day1);
    // Only share_plus's copy, which the app it went to reads.
    expect(files(), [...others, 'share_plus/intake_2026-12-01.png']..sort());

    await dao.deleteMeal(dao.meals.first.id);
    await shareDay(tester, dao, day2);
    expect(files(), [...others, 'share_plus/intake_2026-12-02.png']..sort(),
        reason: "the deleted meal's photo is in no image left in the cache");
  });

  testWidgets(
      'iPhone: the image the sheet shared stays until the next Share day',
      (tester) async {
    shareAs(TargetPlatform.iOS);
    final dao = dayDao((await tester.runAsync(_thumb))!);
    leftBefore();

    await shareDay(tester, dao, day1);
    // The app it went to may read it after the sheet closes.
    expect(files(), [...others, 'intake_2026-12-01.png']..sort());

    await shareDay(tester, dao, day2);
    expect(files(), [...others, 'intake_2026-12-02.png']..sort());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('the picture of a day has a typical day from three days before '
      'it on, from Today and from its own page', (tester) async {
    shareAs(TargetPlatform.iOS); // leaves the picture where it was written
    for (final now in [null, DateTime(2026, 12, 20, 13)]) {
      final dao = FakeDao()..put(_meal('2026-12-10', 'Rice bowl', 650));
      final day = DateTime(2026, 12, 10, 13);
      Future<Uint8List> picture() async {
        await shareDay(tester, dao, day, now: now);
        return File('${tmp.path}/intake_2026-12-10.png').readAsBytesSync();
      }

      final alone = await picture();
      dao
        ..put(_meal('2026-12-08', 'Lunch', 533))
        ..put(_meal('2026-12-09', 'Lunch', 1950));
      expect(await picture(), equals(alone), reason: 'two days, now: $now');
      dao.put(_meal('2026-12-07', 'Lunch', 1900));
      expect(await picture(), isNot(equals(alone)),
          reason: 'three days, now: $now');
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a past day is shared from its page, and swept as Today\'s is',
      (tester) async {
    shareAs(TargetPlatform.iOS);
    final dao = dayDao((await tester.runAsync(_thumb))!);
    leftBefore();

    await shareDay(tester, dao, day1, now: day2);
    expect(files(), [...others, 'intake_2026-12-01.png']..sort());
    expect(find.byTooltip('Share this day as an image'), findsOneWidget);

    await shareDay(tester, dao, day2);
    expect(files(), [...others, 'intake_2026-12-02.png']..sort());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a past day that cannot be shared says so', (tester) async {
    shareAs(TargetPlatform.iOS, fails: true);
    final dao = dayDao((await tester.runAsync(_thumb))!);
    await shareDay(tester, dao, day1, now: day2);
    expect(find.text("Couldn't share this day as an image. Try again."),
        findsOneWidget);
    expect(files(), isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('an image the sheet never got goes at once', (tester) async {
    shareAs(TargetPlatform.iOS, fails: true);
    final dao = dayDao((await tester.runAsync(_thumb))!);

    await shareDay(tester, dao, day1);
    expect(find.text("Couldn't share today as an image. Try again."),
        findsOneWidget,
        reason: 'the failure is said');
    expect(find.textContaining('no sheet'), findsNothing,
        reason: 'in one translated sentence; the raw error is for the log '
            '(L4)');
    expect(files(), isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
