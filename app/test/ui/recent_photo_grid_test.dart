/// The photos of Recent photos under the day each was taken, and the older
/// ones that follow as the user scrolls. What a photo's mark says is in
/// add_flow_marks_test.dart, what one tap reads in add_flow_grid_test.dart.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/photo_marks.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

/// A camera roll that notes how many photos were asked for.
class _Roll extends FakePicker {
  final limits = <int>[];
  bool breaks = false;
  Completer<void>? hold;

  /// Entries whose file is gone. Android counts them, and leaves them out.
  final gone = <String>{};

  @override
  Future<List<RecentAsset>> recentAssets({int limit = 30}) async {
    limits.add(limit);
    final listed = await super.recentAssets(limit: limit);
    await hold?.future;
    if (breaks) throw PlatformException(code: 'PHPhotosErrorDomain');
    return [
      for (final asset in listed)
        if (!gone.contains(asset.id)) asset,
    ];
  }
}

/// The picture of the photo [slow] waits for [pending].
class _SlowThumb extends _Roll {
  _SlowThumb(this.slow, this.pending);
  final String slow;
  final Completer<Uint8List?> pending;

  @override
  Future<Uint8List?> thumbnail(String assetId) =>
      assetId == slow ? pending.future : super.thumbnail(assetId);
}

class _Log extends FakeDao implements PhotoMarkStore {
  final asked = <int>[];

  /// The photos asked about last, in the order they stand on the grid.
  List<String> ids = [];

  @override
  Future<Map<String, PhotoMark>> photoMarks(
      Map<String, DateTime> takenAtById) async {
    asked.add(takenAtById.length);
    ids = [...takenAtById.keys];
    return {for (final id in takenAtById.keys) id: const PhotoMark(PhotoMarkKind.noFood)};
  }
}

IntakePhoto _photo(String id, DateTime at) =>
    IntakePhoto(Uint8List.fromList(List.filled(16, 3)), id, '$id.jpg',
        capturedAt: at);

/// [n] photos, newest first, one each hour before [from].
List<IntakePhoto> _hourly(int n, DateTime from) => [
      for (var i = 0; i < n; i++)
        _photo('a$i', from.subtract(Duration(hours: i))),
    ];

Finder _tile(int i) => find.byKey(Key('recentPhoto$i'));
Finder _day(String day) => find.byKey(Key('photoDay-$day'));
final _scroll = find.byKey(const Key('addPhotoScroll'));

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(
        find.descendant(of: _scroll, matching: find.byType(Scrollable)))
    .position;

Future<void> _toEnd(WidgetTester tester) async {
  final position = _position(tester);
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();
}

/// How many photos the grid holds, as its labels say.
int _total(WidgetTester tester) {
  final label = tester
      .widgetList<Semantics>(find.byType(Semantics))
      .map((s) => s.properties.label ?? '')
      .firstWhere((l) => l.startsWith('Photo '));
  return int.parse(RegExp(r'^Photo \d+ of (\d+),').firstMatch(label)![1]!);
}

void main() {
  setUpAll(loadIphoneFonts);

  group('days', () {
    final midnight = [
      _photo('a0', DateTime(2026, 7, 31, 9)),
      _photo('a1', DateTime(2026, 7, 31, 0, 1)),
      _photo('a2', DateTime(2026, 7, 30, 23, 59)),
      _photo('a3', DateTime(2026, 7, 30, 19)),
      _photo('a4', DateTime(2026, 7, 30, 12)),
      _photo('a5', DateTime(2026, 7, 30, 8)),
      _photo('a6', DateTime(2025, 12, 24, 18)),
    ];

    for (final (locale, days, lastPhoto) in [
      (
        const Locale('en'),
        ['Friday, Jul 31', 'Thursday, Jul 30', 'Wed, Dec 24, 2025'],
        'Photo 7 of 7, Wed, Dec 24, 2025 6:00 PM'
      ),
      (
        const Locale('zh'),
        ['7月31日周五', '7月30日周四', '2025年12月24日周三'],
        '第 7/7 张照片，2025年12月24日周三 18:00'
      ),
    ]) {
      testWidgets('each photo stands under the day it was taken, three to a '
          'row, and a day of another year has its year '
          '(${locale.languageCode})', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpApp(
            tester,
            AddPhotoScreen(
                services: makeServices(picker: _Roll()..photos = midnight),
                clock: () => DateTime(2026, 8, 1, 9)),
            locale: locale);
        for (final (key, day) in [
          ('2026-07-31', days[0]),
          ('2026-07-30', days[1]),
          ('2025-12-24', days[2]),
        ]) {
          final header =
              find.descendant(of: _day(key), matching: find.text(day));
          expect(header, findsOneWidget);
          expect(tester.getSemantics(header),
              isSemantics(label: day, isHeader: true));
        }
        Rect at(Finder f) => tester.getRect(f);
        // (390 - 2 * 8 - 2 * 4) / 3.
        const side = 122.0;
        for (var i = 0; i < 7; i++) {
          expect(at(_tile(i)).size, const Size(side, side), reason: '$i');
        }
        expect(at(_tile(0)).left, 8);
        expect(at(_tile(1)).left, 8 + side + 4);
        expect(at(_tile(0)).top, greaterThan(at(_day('2026-07-31')).top));
        expect(at(_tile(0)).bottom,
            lessThanOrEqualTo(at(_day('2026-07-30')).top));
        // Four photos on the 30th: three, then one.
        expect(at(_tile(4)).left, 8 + 2 * (side + 4));
        expect(at(_tile(4)).top, at(_tile(2)).top);
        expect(at(_tile(5)).topLeft, Offset(8, at(_tile(2)).bottom + 4));
        // The day before its photos, and the photos in their order.
        final spoken = spokenLabels(tester)
            .where((l) => days.contains(l) || RegExp('^(Photo|第) ?').hasMatch(l))
            .map((l) => days.contains(l)
                ? l
                : RegExp(r'\d+').firstMatch(l)![0])
            .toList();
        expect(spoken,
            [days[0], '1', '2', days[1], '3', '4', '5', '6', days[2], '7']);
        expect(spokenLabels(tester), contains(lastPhoto));
        handle.dispose();
      });
    }

    testWidgets("today's photos stand under Today", (tester) async {
      await pumpApp(
          tester,
          AddPhotoScreen(
              services: makeServices(
                  picker: _Roll()..photos = [_photo('a0', DateTime.now())])));
      expect(find.text('Today'), findsOneWidget);
    });

    // Android lists a photo by the day it joined the phone.
    testWidgets('a photo of another year between two of today: Today is there '
        'once, and the photo keeps its place and its date', (tester) async {
      final handle = tester.ensureSemantics();
      final now = DateTime(2026, 12, 25, 21);
      await pumpApp(
          tester,
          AddPhotoScreen(
              services: makeServices(
                  picker: _Roll()
                    ..photos = [
                      _photo('dinner', DateTime(2026, 12, 25, 19)),
                      _photo('sent', DateTime(2025, 7, 4, 12)),
                      _photo('lunch', DateTime(2026, 12, 25, 12)),
                      _photo('eve', DateTime(2026, 12, 24, 19)),
                    ]),
              clock: () => now));
      expect(_day('2025-07-04'), findsNothing);
      expect(find.text('Today'), findsOneWidget);
      expect(_day('2026-12-24'), findsOneWidget);
      expect(tester.getRect(_tile(1)).top, tester.getRect(_tile(0)).top);
      expect(tester.getRect(_tile(2)).top, tester.getRect(_tile(0)).top);
      expect(spokenLabels(tester),
          contains('Photo 2 of 4, Fri, Jul 4, 2025 12:00 PM'));
      handle.dispose();
    });

    testWidgets('photos copied from another phone, a folder at a time: each '
        'stands under its own day', (tester) async {
      await pumpApp(
          tester,
          AddPhotoScreen(
              services: makeServices(
                  picker: _Roll()
                    ..photos = [
                      for (var folder = 0; folder < 2; folder++)
                        for (var i = 0; i < 8; i++)
                          _photo('o$folder-$i', DateTime(2026, 3, 20 - i, 12)),
                    ]),
              clock: () => DateTime(2026, 12, 25, 21)));
      for (var i = 0; i < 4; i++) {
        expect(_day('2026-03-${20 - i}'), findsOneWidget, reason: '$i');
      }
    });

    testWidgets('no picture is read for a day that is far below',
        (tester) async {
      final picker = _Roll()
        ..photos = [
          for (var i = 0; i < 30; i++)
            _photo('a$i', DateTime(2026, 7, 31).subtract(Duration(days: i))),
        ];
      await pumpApp(
          tester, AddPhotoScreen(services: makeServices(picker: picker)));
      expect(_tile(0), findsOneWidget);
      expect(picker.thumbnailed.length, lessThan(12));
      expect(picker.loadedOriginals, isEmpty);
    });
  });

  group('older photos', () {
    final now = DateTime(2026, 7, 31, 21);

    Future<(_Roll, _Log)> open(WidgetTester tester, int photos) async {
      final picker = _Roll()..photos = _hourly(photos, now);
      final dao = _Log();
      await pumpApp(tester,
          AddPhotoScreen(services: makeServices(picker: picker, dao: dao)));
      return (picker, dao);
    }

    testWidgets('sixty more follow when the end comes near, and what was '
        'there stays while they are listed', (tester) async {
      final (picker, dao) = await open(tester, 200);
      expect(picker.limits, [30], reason: 'one listing until a scroll');
      expect(_total(tester), 30);

      picker.hold = Completer();
      await _toEnd(tester);
      expect(picker.limits, [30, 90]);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(_total(tester), 30);
      final at = _position(tester).pixels;

      picker.hold!.complete();
      picker.hold = null;
      await tester.pumpAndSettle();
      expect(_total(tester), 90);
      expect(_position(tester).pixels, at, reason: 'nothing jumps');
      expect(dao.asked, [30, 90], reason: 'the older photos have marks too');

      await _toEnd(tester);
      expect(picker.limits, [30, 90, 150]);
    });

    testWidgets('a listing that brings nothing more was the last one',
        (tester) async {
      final (picker, _) = await open(tester, 45);
      await _toEnd(tester);
      expect(picker.limits, [30, 90]);
      expect(_total(tester), 45);
      await _toEnd(tester);
      await _toEnd(tester);
      await _toEnd(tester);
      expect(picker.limits, [30, 90, 150]);
      expect(_total(tester), 45);
    });

    testWidgets('an entry whose file is gone does not end them',
        (tester) async {
      final (picker, _) = await open(tester, 0);
      picker
        ..photos = _hourly(200, now)
        ..gone.addAll(['a3', 'a40']);
      await pumpApp(tester,
          AddPhotoScreen(key: UniqueKey(), services: makeServices(picker: picker)));
      expect(_total(tester), 29);
      await _toEnd(tester);
      expect(_total(tester), 88);
      for (var i = 0; i < 4; i++) {
        await _toEnd(tester);
      }
      expect(_total(tester), 198);
    });

    // Android lists photos by the day they joined the phone, and dates them
    // by the day they were taken.
    testWidgets('they follow in the order of the library, whatever their '
        'dates', (tester) async {
      final roll = [
        // Taken on this phone, but for one that somebody sent.
        for (var i = 0; i < 40; i++)
          _photo(
              'n$i',
              i == 29
                  ? DateTime(2019, 3, 2, 18)
                  : now.subtract(Duration(hours: 6 * i))),
        // Copied from the phone before, a folder at a time, each of them
        // newest first.
        for (var folder = 0; folder < 3; folder++)
          for (var i = 0; i < 100; i++)
            _photo('o$folder-$i',
                now.subtract(Duration(days: 20 + 4 * i + folder))),
      ];
      final dao = _Log();
      await pumpApp(
          tester,
          AddPhotoScreen(
              services: makeServices(
                  picker: _Roll()..photos = roll, dao: dao)));
      for (var i = 0; i < 12; i++) {
        await _toEnd(tester);
      }
      expect(_total(tester), 340);
      expect(dao.ids, [for (final p in roll) p.assetId]);
    });

    testWidgets('a roll of a few photos is listed once', (tester) async {
      final (picker, _) = await open(tester, 12);
      await _toEnd(tester);
      expect(picker.limits, [30]);
      expect(_total(tester), 12);
    });

    testWidgets('it stops at 600', (tester) async {
      final (picker, _) = await open(tester, 900);
      for (var i = 0; i < 40; i++) {
        await _toEnd(tester);
      }
      expect(picker.limits,
          [30, 90, 150, 210, 270, 330, 390, 450, 510, 570, 600]);
      expect(_total(tester), 600);
    });

    testWidgets('a listing that fails keeps the photos, says nothing, and is '
        'tried again at the next scroll', (tester) async {
      final (picker, _) = await open(tester, 100);
      picker.breaks = true;
      // One drag that goes on after the listing failed.
      final drag = await tester.startGesture(tester.getCenter(_scroll));
      for (var i = 0; i < 12; i++) {
        await drag.moveBy(const Offset(0, -120));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(picker.limits, [30, 90]);
      await drag.up();
      await tester.pumpAndSettle();
      expect(picker.limits, [30, 90]);
      expect(_total(tester), 30);
      expect(find.byKey(const Key('addPhotosLoadError')), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);

      picker.breaks = false;
      await tester.drag(_scroll, const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(picker.limits, [30, 90, 90]);
      expect(_total(tester), 90);
    });

    testWidgets('a photo taken meanwhile is not put among the older ones',
        (tester) async {
      final (picker, _) = await open(tester, 100);
      picker.photos = [
        _photo('new', now.add(const Duration(minutes: 5))),
        ...picker.photos,
      ];
      await _toEnd(tester);
      expect(picker.limits, [30, 90]);
      expect(_total(tester), 89);
      expect(_day('2026-07-31'), findsNothing);
      _position(tester).jumpTo(0);
      await tester.pumpAndSettle();
      expect(_day('2026-07-31'), findsOneWidget);
      await tester.tap(_tile(0));
      await tester.pumpAndSettle();
      expect(picker.loadedOriginals, isEmpty, reason: 'the no-food dialog');
    });

    group('the app has no camera: the user goes and takes the photo', () {
      Future<void> away(WidgetTester tester,
          {FutureOr<void> Function()? meanwhile}) async {
        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await meanwhile?.call();
        for (final state in const [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pumpAndSettle();
      }

      IntakePhoto taken() =>
          _photo('new', now.add(const Duration(minutes: 5)));

      testWidgets('back in the app it is the first one, and can be picked',
          (tester) async {
        final (picker, dao) = await open(tester, 4);
        expect(_total(tester), 4);
        await away(tester,
            meanwhile: () => picker.photos = [taken(), ...picker.photos]);
        expect(_total(tester), 5);
        expect(dao.ids.first, 'new', reason: 'it has its mark as the others');
        expect(find.byType(CircularProgressIndicator), findsNothing);
      });

      testWidgets('the first photo of an empty library too', (tester) async {
        final (picker, _) = await open(tester, 0);
        expect(_tile(0), findsNothing);
        await away(tester, meanwhile: () => picker.photos = [taken()]);
        expect(_tile(0), findsOneWidget);
      });

      testWidgets('the older photos listed so far stay, and the place of the '
          'scroll when nothing is new', (tester) async {
        final (picker, dao) = await open(tester, 200);
        await _toEnd(tester);
        expect(_total(tester), 90);
        final at = _position(tester).pixels;
        await away(tester);
        expect(picker.limits, [30, 90, 90]);
        expect(_total(tester), 90);
        expect(_position(tester).pixels, at);

        // The listing is as long as before: the last one is not in it.
        await away(tester,
            meanwhile: () => picker.photos = [taken(), ...picker.photos]);
        expect(_total(tester), 91);
        expect(dao.ids, ['new', for (var i = 0; i < 90; i++) 'a$i']);
        await _toEnd(tester);
        expect(dao.ids.length, 150);
        expect(dao.ids.toSet().length, 150, reason: 'none stands there twice');
      });

      testWidgets('a photo deleted meanwhile is gone', (tester) async {
        final (picker, dao) = await open(tester, 5);
        await away(tester,
            meanwhile: () => picker.photos = [
                  for (final p in picker.photos)
                    if (p.assetId != 'a4' && p.assetId != 'a1') p,
                ]);
        expect(dao.ids, ['a0', 'a2', 'a3']);
      });

      testWidgets('a library that cannot be read then: the photos stay, and '
          'nothing is said', (tester) async {
        final (picker, _) = await open(tester, 5);
        await away(tester, meanwhile: () => picker.breaks = true);
        expect(_total(tester), 5);
        expect(find.byType(SnackBar), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Control Center or a question of the phone is no way out: '
          'nothing is listed again', (tester) async {
        final (picker, _) = await open(tester, 5);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(picker.limits, [30]);
      });

      testWidgets('no tile shows the picture of the photo that stood there',
          (tester) async {
        final hold = Completer<Uint8List?>();
        final picker = _SlowThumb('new', hold)..photos = _hourly(4, now);
        await pumpApp(
            tester, AddPhotoScreen(services: makeServices(picker: picker)));
        await away(tester,
            meanwhile: () => picker.photos = [taken(), ...picker.photos]);
        expect(find.descendant(of: _tile(0), matching: find.byType(Image)),
            findsNothing);
        expect(find.descendant(of: _tile(1), matching: find.byType(Image)),
            findsOneWidget);
        hold.complete(Uint8List.fromList(List.filled(16, 3)));
        await tester.pumpAndSettle();
        expect(find.descendant(of: _tile(0), matching: find.byType(Image)),
            findsOneWidget);
      });
    });

    testWidgets('one of them is picked as any other', (tester) async {
      final picker = _Roll()..photos = _hourly(70, now);
      final processed = <String>[];
      await pumpApp(
          tester,
          AddPhotoScreen(
              services: makeServices(
                  picker: picker,
                  processPhoto: (p) async {
                    processed.add(p.assetId);
                    return const PhotoOutcome(
                        PhotoOutcomeKind.saved, 'Meal logged: ok');
                  })));
      await _toEnd(tester);
      await _toEnd(tester);
      await tester.tap(_tile(69));
      await tester.pumpAndSettle();
      expect(picker.loadedOriginals, ['a69']);
      expect(processed, ['a69']);
    });
  });

  for (final locale in const [Locale('en'), Locale('zh')]) {
    testWidgets('at the largest text on a small phone the whole page is one '
        'scroll, and a photo can be reached and picked '
        '(${locale.languageCode})', (tester) async {
      final picker = _Roll()..photos = _hourly(30, DateTime(2026, 7, 31, 21));
      final processed = <String>[];
      await pumpApp(
          tester,
          AddPhotoScreen(
              services: makeServices(
                  picker: picker,
                  processPhoto: (p) async {
                    processed.add(p.assetId);
                    return const PhotoOutcome(
                        PhotoOutcomeKind.saved, 'Meal logged: ok');
                  })),
          locale: locale,
          size: const Size(320, 568),
          scale: 3.12);
      expect(tester.takeException(), isNull);
      expect(find.byType(Scrollable), findsOneWidget);
      await tester.scrollUntilVisible(_tile(7), 200);
      await tester.pumpAndSettle();
      await tester.tap(_tile(7));
      await tester.pumpAndSettle();
      expect(processed, ['a7']);
      expect(tester.takeException(), isNull);
    });
  }
}
