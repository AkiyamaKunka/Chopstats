// Log › From recent photos on Android (Play's Photo and Video Permissions
// policy, 2026-11): the system Photo Picker, not a permission prompt.
//
// The screen asked for READ_MEDIA_IMAGES first, and a denial dead-ended
// on "isn't allowed to see your photos" with only Open system settings;
// "selected photos" showed only the earlier picks. The Play build ships
// without the permission at all, so with no access the picker must carry
// the whole flow: consent, pick, analysis, the same dialogs. With full
// access the grid stays, plus a row for the picker. iOS (no picker
// passed) is unchanged; add_flow_grid_test covers it.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/app_channel.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/outcome_kind.dart' show AnalysisErrorKind;
import 'package:calorie_tracker/services/photo/glasses.dart'
    show captureMetaFor;
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/system_photo_picker.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/picked_photo_queue.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/leftover_flow.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// The picker as the screens see it: [broad] is the full-access answer,
/// [replies] the picks in order (cancelled once they run out); [held]
/// keeps a pick open until completed. [picks] holds each pick's maximum,
/// [forLog] whether it was for a photo to log.
class FakeSystemPicker implements SystemPhotoPicker {
  FakeSystemPicker({this.broad = false, List<SystemPick>? replies})
      : replies = replies ?? [];
  bool broad;
  final List<SystemPick> replies;
  Completer<SystemPick>? held;
  int broadAsks = 0;
  final List<int> picks = [];
  final List<bool> forLog = [];

  @override
  Future<bool> hasBroadAccess() async {
    broadAsks++;
    return broad;
  }

  @override
  Future<SystemPick> pick({int max = 1, bool forLog = false}) async {
    picks.add(max);
    this.forLog.add(forLog);
    final h = held;
    if (h != null) return h.future;
    return replies.isEmpty
        ? const SystemPick(SystemPickStatus.cancelled)
        : replies.removeAt(0);
  }
}

/// Every library call is counted; the picker path must make none that can
/// prompt.
class _CountingLibrary implements PhotoLibrary {
  _CountingLibrary({required this.full});
  final bool full;
  int permissionRequests = 0;
  int fullAccessAsks = 0;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  Future<bool> hasFullAccess() async {
    fullAccessAsks++;
    return full;
  }

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return full;
  }
}

/// A grid source that counts listings: in production the listing itself
/// asks for library access (di.dart _ShareIntakePicker.recentAssets).
class _CountingPicker extends FakePicker {
  int listings = 0;
  @override
  Future<List<RecentAsset>> recentAssets({int limit = 30}) {
    listings++;
    return super.recentAssets(limit: limit);
  }
}

final _bytes = Uint8List.fromList(List.filled(32, 7));

IntakePhoto _picked([String name = 'PXL_20261113_123000000.jpg']) =>
    IntakePhoto(_bytes, '', name,
        capturedAt: DateTime(2026, 11, 13, 12, 30), deliberate: true);

SystemPick _ok([IntakePhoto? photo]) =>
    SystemPick(SystemPickStatus.ok, photos: [photo ?? _picked()]);

IntakePhoto _gridPhoto(String id) => IntakePhoto(
    Uint8List.fromList(List.filled(16, 3)), id, '$id.jpg',
    capturedAt: DateTime(2026, 11, 13, 9));

class _World {
  _World({bool full = false, FakeSettings? settings, this.outcome})
      : library = _CountingLibrary(full: full),
        settings = settings ?? FakeSettings();
  final _CountingLibrary library;
  final FakeSettings settings;
  final picker = _CountingPicker();
  final processed = <IntakePhoto>[];
  PhotoOutcome? outcome;
  int permissionRequests = 0;

  late final UiServices services = UiServices(
    dao: FakeDao(),
    analyzer: FakeAnalyzer(),
    executor: FakeExecutor(),
    settings: settings,
    picker: picker,
    requestPhotoPermission: () async {
      permissionRequests++;
      return false; // the Play build: nothing to grant
    },
    photoLibrary: library,
    openSystemSettings: () async {},
    processPhoto: (p) async {
      processed.add(p);
      return outcome ?? const PhotoOutcome(PhotoOutcomeKind.saved, 'ok');
    },
  );

  /// No prompt of any kind was raised for the library.
  void expectNoPermissionAsked() {
    expect(permissionRequests, 0, reason: 'services.requestPhotoPermission');
    expect(library.permissionRequests, 0, reason: 'library.requestPermission');
    expect(picker.listings, 0,
        reason: 'the grid listing asks for access in production');
  }
}

/// Today in miniature: a button that pushes the screen, so a pop shows.
Future<void> _open(WidgetTester tester, Widget screen) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            key: const Key('openAdd'),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => screen)),
            child: const Text('Log'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.byKey(const Key('openAdd')));
  await tester.pumpAndSettle();
}

Finder get _screen => find.byType(AddPhotoScreen);

void main() {
  group('no photo access (the Play build ships without READ_MEDIA_IMAGES)',
      () {
    testWidgets('the picker opens at once and the photo is logged: no '
        'permission request, no "isn\'t allowed" dead end', (tester) async {
      final w = _World();
      final system = FakeSystemPicker(replies: [_ok()]);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));

      expect(system.picks, [10], reason: 'the picker opens at once');
      expect(system.forLog, [true],
          reason: 'Android may close the app behind the picker: the photo '
              'is then logged when it comes back (MainActivity)');
      w.expectNoPermissionAsked();
      expect(find.byKey(const Key('photoPermissionDenied')), findsNothing);
      expect(w.processed, hasLength(1));
      final photo = w.processed.single;
      expect(photo.deliberate, isTrue,
          reason: 'user-picked: reclaims failed/skipped rows (spec §2.3)');
      expect(photo.bytes, _bytes);
      // The outcome dialog, then the saved meal closes the screen.
      expect(find.text('OK'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(_screen, findsNothing);
    });

    testWidgets('"selected photos" and denied read the same: the picker, '
        'never the grid of earlier picks', (tester) async {
      for (final library in ['limited', 'denied']) {
        final w = _World();
        final system = FakeSystemPicker(broad: false);
        await _open(tester,
            AddPhotoScreen(services: w.services, systemPicker: system));
        expect(system.picks, [10], reason: library);
        w.expectNoPermissionAsked();
        expect(find.byKey(const Key('addPhotosLimited')), findsNothing,
            reason: library);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('the AI consent comes BEFORE the picker; Not now opens '
        'nothing and leaves the screen', (tester) async {
      final w = _World(settings: FakeSettings()..aiConsent = {});
      final system = FakeSystemPicker(replies: [_ok()]);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));

      expect(find.byKey(const Key('aiConsentDialog')), findsOneWidget);
      expect(system.picks, isEmpty,
          reason: 'no photo is chosen before the recipient is allowed');
      await tester.tap(find.byKey(const Key('aiConsentNotNow')));
      await tester.pumpAndSettle();
      expect(system.picks, isEmpty);
      expect(w.processed, isEmpty);
      expect(_screen, findsNothing, reason: 'nothing to show without a pick');
      expect(find.text('Nothing was sent.'), findsOneWidget);
    });

    testWidgets('Allow is saved, then the picker opens', (tester) async {
      final w = _World(settings: FakeSettings()..aiConsent = {});
      final system = FakeSystemPicker(replies: [_ok()]);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));
      await tester.tap(find.byKey(const Key('aiConsentAllow')));
      await tester.pumpAndSettle();
      expect(w.settings.aiConsentWrites, [('gemini', true)]);
      expect(system.picks, [10]);
      expect(w.processed, hasLength(1));
    });

    testWidgets('cancelling the picker closes the screen', (tester) async {
      final w = _World();
      final system = FakeSystemPicker(
          replies: [const SystemPick(SystemPickStatus.cancelled)]);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));
      expect(system.picks, [10]);
      expect(_screen, findsNothing);
      expect(w.processed, isEmpty);
      w.expectNoPermissionAsked();
    });

    testWidgets('after a verdict that is not a save, the screen offers the '
        'picker again', (tester) async {
      final w = _World(
          outcome: const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food'));
      final system = FakeSystemPicker(replies: [_ok(), _ok(_picked('b.jpg'))]);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));
      expect(find.byKey(const Key('logManuallyButton')), findsOneWidget,
          reason: 'the same dialog as the grid: not food is no dead end');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(_screen, findsOneWidget);
      final again = find.byKey(const Key('addChooseAllPhotos'));
      expect(again, findsOneWidget);
      expect(find.byKey(const Key('photoPermissionDenied')), findsNothing);
      await tester.tap(again);
      await tester.pumpAndSettle();
      expect(system.picks, [10, 10]);
      expect(w.processed.map((p) => p.fileName),
          ['PXL_20261113_123000000.jpg', 'b.jpg']);
      w.expectNoPermissionAsked();
    });

    testWidgets('Log manually opens the editor with the picked photo',
        (tester) async {
      final w = _World(
          outcome: const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food'));
      await _open(
          tester,
          AddPhotoScreen(
              services: w.services,
              systemPicker: FakeSystemPicker(replies: [_ok()])));
      await tester.tap(find.byKey(const Key('logManuallyButton')));
      await tester.pumpAndSettle();
      final editor =
          tester.widget<MealEditorScreen>(find.byType(MealEditorScreen));
      expect(identical(editor.fromPhoto?.bytes, _bytes), isTrue,
          reason: 'the manual log keeps the picked photo attached');
    });

    testWidgets('a photo too big or unreadable says so and stays',
        (tester) async {
      for (final pick in const [
        SystemPick(SystemPickStatus.ok, tooBig: 1),
        SystemPick(SystemPickStatus.ok, failed: 1),
      ]) {
        final w = _World();
        await _open(
            tester,
            AddPhotoScreen(
                services: w.services,
                systemPicker: FakeSystemPicker(replies: [pick])));
        expect(find.text('That photo could not be read (too large or '
                'removed).'),
            findsOneWidget);
        expect(_screen, findsOneWidget);
        expect(find.byKey(const Key('addChooseAllPhotos')), findsOneWidget);
        expect(w.processed, isEmpty);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a picker that cannot open says so, without asking for the '
        'library or the "isn\'t allowed" dead end', (tester) async {
      final w = _World();
      await _open(
          tester,
          AddPhotoScreen(
              services: w.services,
              systemPicker: FakeSystemPicker(
                  replies: [const SystemPick(SystemPickStatus.unavailable)])));
      expect(find.byKey(const Key('addPickerUnavailable')), findsOneWidget);
      expect(find.byKey(const Key('photoPermissionDenied')), findsNothing);
      expect(_screen, findsOneWidget);
      w.expectNoPermissionAsked();
    });

    testWidgets('a pick still open ignores a second tap', (tester) async {
      final w = _World(
          outcome: const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food'));
      final system = FakeSystemPicker(replies: [_ok()]);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      system.held = Completer<SystemPick>();
      final again = find.byKey(const Key('addChooseAllPhotos'));
      await tester.tap(again);
      await tester.pump();
      await tester.tap(again);
      await tester.pump();
      expect(system.picks, [10, 10], reason: 'one pick open at a time');
      system.held!.complete(const SystemPick(SystemPickStatus.cancelled));
      await tester.pumpAndSettle();
      expect(_screen, findsOneWidget,
          reason: 'a cancel from the button is not leaving the screen');
    });
  });

  group('several photos chosen at once', () {
    late List<String> disk;
    late List<String> read;

    PickedCopy copy(String name, DateTime at) {
      disk.add(name);
      return PickedCopy(
          name: name,
          takenAt: at,
          read: () async {
            read.add(name);
            return disk.contains(name) && !name.startsWith('bad')
                ? IntakePhoto(_bytes, '', name,
                    capturedAt: at, deliberate: true)
                : null;
          },
          picture: () async => null,
          delete: () async => disk.remove(name));
    }

    SystemPick three({int tooBig = 0, String second = 'b.jpg'}) =>
        SystemPick(SystemPickStatus.ok, tooBig: tooBig, copies: [
          copy('a.jpg', DateTime(2026, 11, 13, 9)),
          copy(second, DateTime(2026, 11, 13, 12)),
          copy('c.jpg', DateTime(2026, 11, 12, 19)),
        ]);

    /// The world of a test whose answers it gives itself, one by one.
    late List<(IntakePhoto, Completer<PhotoOutcome>)> turns;
    late List<PhotoOutcome> said;
    late PickedPhotoQueue line;
    UiServices services(_World w, {PickedPhotoQueue? waiting}) {
      line = waiting ??
          PickedPhotoQueue(
          loadOriginal: (_) => throw StateError('not a photo of the library'),
          process: (photo) {
            final turn = Completer<PhotoOutcome>();
            turns.add((photo, turn));
            return turn.future;
          },
          settings: w.settings,
          announce: said.add);
      return UiServices(
          dao: FakeDao(),
          analyzer: FakeAnalyzer(),
          executor: FakeExecutor(),
          settings: w.settings,
          picker: w.picker,
          requestPhotoPermission: () async => false,
          photoLibrary: w.library,
          pickedPhotos: line,
          announceOutcome: said.add);
    }

    setUp(() {
      disk = [];
      read = [];
      turns = [];
      said = [];
    });

    List<String> sent() => [for (final (photo, _) in turns) photo.fileName];

    Future<void> answer(WidgetTester tester, PhotoOutcome outcome) async {
      turns.last.$2.complete(outcome);
      // A bar that checks turns for ever: no pumpAndSettle.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    const saved = PhotoOutcome(PhotoOutcomeKind.saved, 'ok');

    Future<void> openWith(WidgetTester tester, SystemPick pick,
        {_World? world}) async {
      final w = world ?? _World();
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => TextButton(
                  key: const Key('openAdd'),
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) => AddPhotoScreen(
                              services: services(w),
                              clock: () => DateTime(2026, 11, 13, 13),
                              systemPicker: FakeSystemPicker(
                                  broad: w.library.full, replies: [pick])))),
                  child: const Text('Log')))));
      await tester.tap(find.byKey(const Key('openAdd')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('they stand on the grid and are checked one after another, in '
        'the order they were chosen', (tester) async {
      final w = _World();
      await openWith(tester, three(), world: w);
      expect(find.byKey(const Key('recentPhoto2')), findsOneWidget);
      expect(find.byKey(const Key('recentPhoto3')), findsNothing);
      expect(sent(), ['a.jpg']);
      expect(read, ['a.jpg'], reason: 'one original in memory at a time');
      expect(line.total, 3);
      await answer(tester, saved);
      await answer(tester, const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
      await answer(tester, saved);
      expect(sent(), ['a.jpg', 'b.jpg', 'c.jpg']);
      expect(line.checked, 3);
      expect(_screen, findsOneWidget, reason: 'no answer closes the grid');
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const Key('addChooseAllPhotos')), findsOneWidget,
          reason: 'more can be chosen');
      w.expectNoPermissionAsked();

      // The user may ask for one of them again: the copies go with the page.
      expect(disk, hasLength(3));
      Navigator.of(tester.element(_screen)).pop();
      await tester.pumpAndSettle();
      expect(disk, isEmpty);
    });

    testWidgets('the page is closed: the line goes on, and each copy goes '
        'once its photo has its answer', (tester) async {
      await openWith(tester, three());
      Navigator.of(tester.element(_screen)).pop();
      await tester.pumpAndSettle();
      expect(disk, hasLength(3));
      await answer(tester, saved);
      expect(disk, ['b.jpg', 'c.jpg']);
      await answer(tester, saved);
      await answer(tester, saved);
      expect(sent(), ['a.jpg', 'b.jpg', 'c.jpg']);
      expect(said, hasLength(3));
      expect(disk, isEmpty);
    });

    testWidgets('the line ends with nobody there: the copies stay for Retry, '
        'and go with the photos',
        (tester) async {
      await openWith(tester, three());
      Navigator.of(tester.element(_screen)).pop();
      await tester.pumpAndSettle();
      await answer(
          tester,
          const PhotoOutcome(PhotoOutcomeKind.failed, 'offline',
              retryable: true, errorKind: AnalysisErrorKind.network));
      expect(sent(), ['a.jpg']);
      expect(disk, ['a.jpg', 'b.jpg', 'c.jpg']);
      expect(line.waitsOnToday, isTrue);

      // The page opened again shows them, and no picker over them.
      final picker = FakeSystemPicker();
      unawaited(tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(
              builder: (_) => AddPhotoScreen(
                  services: services(_World(), waiting: line),
                  systemPicker: picker))));
      await tester.pumpAndSettle();
      expect(picker.picks, isEmpty);
      expect(_screen, findsOneWidget);
      await tester.tap(find.byKey(const Key('pickedPhotosRetry')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(sent(), ['a.jpg', 'a.jpg']);
      await answer(
          tester,
          const PhotoOutcome(PhotoOutcomeKind.failed, 'offline',
              retryable: true, errorKind: AnalysisErrorKind.network));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(_screen)).pop();
      await tester.pumpAndSettle();

      // Another photo is logged meanwhile: the screen closes as ever, and
      // they wait on.
      final w = _World(
          outcome: const PhotoOutcome(PhotoOutcomeKind.saved, 'ok',
              mealId: 404, mealName: 'Soup', kcal: '200'));
      unawaited(tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(
              builder: (_) => AddPhotoScreen(
                  services: UiServices(
                      dao: FakeDao(),
                      analyzer: FakeAnalyzer(),
                      executor: FakeExecutor(),
                      settings: w.settings,
                      picker: w.picker,
                      requestPhotoPermission: () async => false,
                      photoLibrary: w.library,
                      pickedPhotos: line,
                      processPhoto: (_) async => w.outcome!),
                  systemPicker: FakeSystemPicker(replies: [_ok()])))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addChooseAllPhotos')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(_screen, findsNothing);
      expect(line.waitsOnToday, isTrue);
      expect(line.unanswered, 3);
      line.takeAway();
      await tester.pumpAndSettle();
      expect(disk, isEmpty);
    });

    testWidgets('a waiting one is taken out with a tap', (tester) async {
      await openWith(tester, three());
      // Newest first: b, a, c.
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pump();
      expect(line.total, 2);
      await answer(tester, saved);
      expect(sent(), ['a.jpg', 'c.jpg']);
      await answer(tester, saved);
    });

    testWidgets('one that did not come is counted, and one that cannot be '
        'read is said at its turn', (tester) async {
      await openWith(tester, three(tooBig: 1, second: 'bad.jpg'));
      expect(find.text('1 photo could not be read.'),
          findsOneWidget);
      await answer(tester, saved);
      expect(sent(), ['a.jpg', 'c.jpg']);
      await answer(tester, saved);
    });

    testWidgets('with full access they stand before the photos of the '
        'library', (tester) async {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final w = _World(full: true);
      w.picker.photos = [_gridPhoto('g1'), _gridPhoto('g2')];
      await openWith(tester, three(), world: w);
      expect(turns, isEmpty, reason: 'the grid first');
      await tester.tap(find.byKey(const Key('addChooseAllPhotos')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const Key('recentPhoto4')), findsOneWidget);
      expect(sent(), ['a.jpg']);
      await answer(tester, saved);
      await answer(tester, saved);
      await answer(tester, saved);
    });
  });

  // The picker page at accessibility sizes: the note, the button and the
  // tip scroll instead of overflowing, and the button can still be reached.
  for (final (size, scale) in const [
    (Size(320, 568), 53 / 17), // AX5 on an SE (1st gen)
    (Size(375, 667), 2.35), // AX3 on an SE
  ]) {
    testWidgets(
        'at ${scale.toStringAsFixed(2)}x on ${size.width.toInt()} pt the '
        'picker page fits and its button is reachable', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final w = _World(
          outcome: const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food'));
      final system = FakeSystemPicker(replies: [_ok()]);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: AddPhotoScreen(services: w.services, systemPicker: system),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final button = find.byKey(const Key('addChooseAllPhotos'));
      await tester.scrollUntilVisible(button, 120,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(system.picks, [10, 10]);
    });
  }

  // Review 2026-11-13, finding 6: the picker refuses no image type. It
  // replaces the grid, which lists every image the library holds (no
  // extension filter), and an image that cannot be decoded is not dropped
  // in silence: the analysis says so and offers Log manually. AVIF, which
  // the share sheet's coarse name filter refuses, decodes through the
  // engine codec on Android 12+.
  testWidgets('a picked photo of any image type goes on to the analysis; '
      'one that cannot be decoded says so, with Log manually',
      (tester) async {
    final w = _World(
        outcome: const PhotoOutcome(PhotoOutcomeKind.failed,
            'Could not process this photo (decode failed).',
            errorKind: AnalysisErrorKind.badPhoto));
    await _open(
        tester,
        AddPhotoScreen(
            services: w.services,
            systemPicker:
                FakeSystemPicker(replies: [_ok(_picked('IMG_0042.avif'))])));
    expect(w.processed.single.fileName, 'IMG_0042.avif');
    expect(find.textContaining('This photo could not be read'), findsOneWidget);
    expect(find.byKey(const Key('logManuallyButton')), findsOneWidget);
  });

  // Review 2026-11-13, finding 7: a photo past the 45-day dating window
  // (spec §8) is logged for today — and "Choose from all photos…" exists
  // for older photos. The rule stays; the dialog says which day was used,
  // so the user can move the meal.
  group('a photo older than the dating window', () {
    IntakePhoto takenAgo(Duration age) {
      final taken = DateTime.now().subtract(age);
      return IntakePhoto(_bytes, '', 'lunch.jpg',
          deliberate: true,
          capture: captureMetaFor(_bytes, 'lunch.jpg', createDate: taken));
    }

    PhotoOutcome savedFor(String date) => PhotoOutcome(
        PhotoOutcomeKind.saved, 'Meal logged: Noodles — ~500 kcal',
        detail: 'Noodles — ~500 kcal',
        mealName: 'Noodles',
        kcal: '500',
        mealId: 7,
        mealDate: date);

    testWidgets('logged for today: the dialog says when it was taken',
        (tester) async {
      final photo = takenAgo(const Duration(days: 60));
      final w = _World(outcome: savedFor(isoDate(DateTime.now())));
      await _open(
          tester,
          AddPhotoScreen(
              services: w.services,
              systemPicker: FakeSystemPicker(replies: [_ok(photo)])));
      expect(find.textContaining('more than 45 days ago, so its meal was '
              'logged for today'),
          findsOneWidget);
      expect(find.textContaining(', ${photo.capture!.createDate!.year}'),
          findsOneWidget,
          reason: 'the day it was taken, with its year');
    });

    testWidgets('no note for a photo inside the window, or one its own day '
        'dated', (tester) async {
      for (final (age, logged) in [
        (const Duration(days: 3), isoDate(DateTime.now())), // in the window
        (
          const Duration(days: 60),
          isoDate(DateTime.now().subtract(const Duration(days: 60)))
        ), // dated by the photo itself
      ]) {
        final w = _World(outcome: savedFor(logged));
        await _open(
            tester,
            AddPhotoScreen(
                services: w.services,
                systemPicker: FakeSystemPicker(replies: [_ok(takenAgo(age))])));
        expect(find.text('OK'), findsOneWidget);
        expect(find.textContaining('days ago'), findsNothing,
            reason: '$age');
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('full photo access (the GitHub APK, once granted)', () {
    testWidgets('the grid as before, plus a row that opens the picker',
        (tester) async {
      final w = _World(full: true);
      w.picker.photos = [_gridPhoto('a0'), _gridPhoto('a1')];
      final system = FakeSystemPicker(broad: true, replies: [_ok()]);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));

      expect(system.picks, isEmpty, reason: 'the grid first');
      expect(find.byKey(const Key('recentPhoto1')), findsOneWidget);
      expect(find.byKey(const Key('addPhotosLimited')), findsNothing);
      expect(w.permissionRequests, 0,
          reason: 'full access is read, never asked for');

      await tester.tap(find.byKey(const Key('addChooseAllPhotos')));
      await tester.pumpAndSettle();
      expect(system.picks, [10]);
      expect(w.processed.single.assetId, '');
      expect(w.processed.single.deliberate, isTrue);
    });

    testWidgets('a grid photo is still read from the library', (tester) async {
      final w = _World(full: true);
      w.picker.photos = [_gridPhoto('a0')];
      final system = FakeSystemPicker(broad: true);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      expect(w.picker.loadedOriginals, ['a0']);
      expect(system.picks, isEmpty);
      expect(w.processed.single.assetId, 'a0');
    });

    testWidgets('a picker that cannot open from the row says so; the grid '
        'stays', (tester) async {
      final w = _World(full: true);
      w.picker.photos = [_gridPhoto('a0')];
      final system = FakeSystemPicker(
          broad: true,
          replies: [const SystemPick(SystemPickStatus.unavailable)]);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));
      await tester.tap(find.byKey(const Key('addChooseAllPhotos')));
      await tester.pumpAndSettle();
      expect(
          find.text("The photo picker can't open on this phone. You can still "
              'share a photo to Chopstats from your gallery app.'),
          findsOneWidget,
          reason: 'it did nothing at all');
      expect(find.byKey(const Key('recentPhoto0')), findsOneWidget);
    });

    testWidgets('cancelling the picker from the row keeps the grid',
        (tester) async {
      final w = _World(full: true);
      w.picker.photos = [_gridPhoto('a0')];
      final system = FakeSystemPicker(broad: true);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));
      await tester.tap(find.byKey(const Key('addChooseAllPhotos')));
      await tester.pumpAndSettle();
      expect(system.picks, [10]);
      expect(_screen, findsOneWidget);
      expect(find.byKey(const Key('recentPhoto0')), findsOneWidget);
    });
  });

  // The Google Play build (core/app_channel.dart) declares no photo
  // permission: the picker is its ONE way in, and it never even reads
  // whether broad access exists. An upgraded GitHub install's old grant
  // does not bring the grid back.
  group('the Google Play build', () {
    setUp(() => debugAppChannelOverride = AppChannel.play);
    tearDown(() => debugAppChannelOverride = null);

    testWidgets('the picker, never the grid, even with a full grant left '
        'from the GitHub APK; nothing asked of the library', (tester) async {
      final w = _World(full: true);
      w.picker.photos = [_gridPhoto('a0')];
      final system = FakeSystemPicker(broad: true, replies: [_ok()]);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));

      expect(system.broadAsks, 0, reason: 'not even read in this build');
      expect(system.picks, [10], reason: 'the picker opens at once');
      expect(find.byKey(const Key('recentPhoto0')), findsNothing);
      w.expectNoPermissionAsked();
      expect(w.library.fullAccessAsks, 0);
      expect(w.processed.single.assetId, '');
      expect(w.processed.single.deliberate, isTrue);
    });

    testWidgets('the GitHub APK with the same grant keeps its grid',
        (tester) async {
      debugAppChannelOverride = AppChannel.github;
      final w = _World(full: true);
      w.picker.photos = [_gridPhoto('a0')];
      final system = FakeSystemPicker(broad: true);
      await _open(tester,
          AddPhotoScreen(services: w.services, systemPicker: system));
      expect(system.broadAsks, 1);
      expect(find.byKey(const Key('recentPhoto0')), findsOneWidget);
    });
  });

  testWidgets('openAddFlow hands both photo screens the platform picker',
      (tester) async {
    final system = FakeSystemPicker(broad: true);
    debugSystemPhotoPicker = () => system;
    addTearDown(() => debugSystemPhotoPicker = null);
    final w = _World(full: true);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            key: const Key('fab'),
            onPressed: () => openAddFlow(context, w.services),
            child: const Text('+'),
          ),
        ),
      ),
    ));
    for (final (row, type) in [
      ('addFromPhotos', AddPhotoScreen),
      ('addLeftover', LeftoverScreen),
    ]) {
      await tester.tap(find.byKey(const Key('fab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(row)));
      await tester.pumpAndSettle();
      final screen = tester.widget(find.byType(type));
      final passed = switch (screen) {
        AddPhotoScreen(:final systemPicker) => systemPicker,
        LeftoverScreen(:final systemPicker) => systemPicker,
        _ => null,
      };
      expect(identical(passed, system), isTrue, reason: row);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });
}
