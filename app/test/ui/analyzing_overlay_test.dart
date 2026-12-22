/// The wait for a photo picked in the app: the overlay shows which photo is
/// being analyzed and says that going back is safe. It is: the photo goes on
/// when its screen is closed, also while its original is still being read,
/// and the one line that answers it then has View for a meal, on both
/// phones.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/outcome_kind.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/main.dart'
    show messengerKey, showAppSnackbar, showAppSnackbarWithView;
import 'package:calorie_tracker/services/photo/photo_library.dart';
import 'package:calorie_tracker/services/photo/system_photo_picker.dart';
import 'package:calorie_tracker/ui/app.dart' show CalorieTrackerApp;
import 'package:calorie_tracker/ui/di.dart' show outcomeAnnouncer;
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart' show AppColors;
import 'package:calorie_tracker/ui/widgets/picked_photo_view.dart';
import 'package:calorie_tracker/ui/widgets/reveal_highlight.dart';
import 'package:calorie_tracker/ui/widgets/states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

final _en = AppLocalizationsEn();
final _zh = AppLocalizationsZh();

String get _today => isoDate(DateTime.now());

IntakePhoto _photo(String id) =>
    IntakePhoto(Uint8List.fromList(List.filled(16, 3)), id, '$id.jpg',
        capturedAt: DateTime.now());

/// The picker, with the read of the original in the test's hands.
class _Picker extends FakePicker {
  Completer<void>? hold;
  bool unreadable = false;
  bool breaks = false;

  @override
  Future<IntakePhoto?> loadOriginal(RecentAsset asset) async {
    await hold?.future;
    if (breaks) throw StateError('the photo library went away');
    final photo = await super.loadOriginal(asset);
    return unreadable ? null : photo;
  }
}

/// Notes the larger copies asked for.
class _Library implements PhotoLibrary {
  final List<(String, int)> asked = [];

  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId,
      {int size = 160}) async {
    asked.add((assetId, size));
    return null;
  }

  @override
  Future<bool> hasFullAccess() async => true;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Android's system picker, answering with [photo].
class _SystemPicker implements SystemPhotoPicker {
  _SystemPicker(this.photo);
  final IntakePhoto photo;

  @override
  Future<bool> hasBroadAccess() async => false;

  @override
  Future<SystemPick> pick({int max = 1, bool forLog = false}) async =>
      SystemPick(SystemPickStatus.ok, photos: [photo]);
}

/// A photo screen whose photos wait for [answer].
class _World {
  _World({List<IntakePhoto>? photos}) {
    picker.photos = photos ?? [_photo('a0'), _photo('a1')];
    services = makeServices(
      picker: picker,
      photoLibrary: library,
      processPhoto: (p) {
        processed.add(p);
        return answer.future;
      },
      announceOutcome: said.add,
    );
  }

  final picker = _Picker();
  final library = _Library();
  Completer<PhotoOutcome> answer = Completer();
  final processed = <IntakePhoto>[];
  final said = <PhotoOutcome>[];
  late final UiServices services;
}

const _notFood = PhotoOutcome(PhotoOutcomeKind.skipped, 'Not food.');

final _overlay = find.byType(AnalyzingOverlay);
final _picture = find.descendant(
    of: _overlay, matching: find.byType(PickedPhotoView));
final _label = find.byKey(const Key('photoAnalyzingText'));
final _note = find.byKey(const Key('photoAnalyzingNote'));

/// The photo screen over a screen that says 'home'.
Future<void> _open(WidgetTester tester, _World w,
    {Size size = const Size(390, 844),
    Locale locale = const Locale('en'),
    double scale = 1,
    Brightness brightness = Brightness.light,
    SystemPhotoPicker? system}) async {
  await pumpApp(tester, const Scaffold(body: Center(child: Text('home'))),
      size: size, locale: locale, scale: scale, brightness: brightness);
  unawaited(tester.state<NavigatorState>(find.byType(Navigator).first).push(
      MaterialPageRoute<void>(
          builder: (_) =>
              AddPhotoScreen(services: w.services, systemPicker: system))));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Taps photo [i]; the overlay is up afterwards (its spinner never
/// settles).
Future<void> _tapPhoto(WidgetTester tester, [int i = 0]) async {
  await tester.tap(find.byKey(Key('recentPhoto$i')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _back(WidgetTester tester) async {
  await tester.tap(find.byType(BackButton));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  expect(find.byType(AddPhotoScreen), findsNothing);
  expect(find.text('home'), findsOneWidget);
}

void main() {
  setUpAll(loadIphoneFonts);

  group('which photo', () {
    testWidgets('the tapped one, from the tap on: its grid copy at once, and '
        'one larger copy for the whole wait', (tester) async {
      final w = _World();
      w.picker.hold = Completer();
      await _open(tester, w);
      final before = w.picker.thumbnailed.length;
      await _tapPhoto(tester, 1);

      PickedPhotoView shown() => tester.widget(_picture);
      expect(shown().assetId, 'a1');
      expect(await shown().small, w.picker.photos[1].bytes);
      expect(w.picker.thumbnailed, hasLength(before),
          reason: "the grid's own copy, not read again");
      expect(find.text('Analyzing…'), findsOneWidget);
      expect(find.text(_en.analyzingLeaveNote), findsOneWidget);
      expect(w.processed, isEmpty, reason: 'premise: still being read');

      w.picker.hold!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(w.processed, hasLength(1));
      expect(shown().assetId, 'a1');
      expect(shown().bytes, isNull);
      expect(w.library.asked, [('a1', kPickedPhotoPx)]);
      w.answer.complete(_notFood);
      await tester.pumpAndSettle();
      expect(_overlay, findsNothing);
    });

    testWidgets("one from Android's system picker: its own bytes",
        (tester) async {
      final w = _World();
      final picked = _photo('');
      await _open(tester, w, system: _SystemPicker(picked));
      await tester.pump();
      final shown = tester.widget<PickedPhotoView>(_picture);
      expect(shown.assetId, '');
      expect(shown.bytes, same(picked.bytes));
      expect(shown.small, isNull);
      expect(find.text(_en.analyzingLeaveNote), findsOneWidget);
      w.answer.complete(_notFood);
      await tester.pumpAndSettle();
    });

    testWidgets('Retry shows it again', (tester) async {
      final w = _World();
      await _open(tester, w);
      await _tapPhoto(tester, 1);
      w.answer.complete(const PhotoOutcome(PhotoOutcomeKind.failed, 'Offline.',
          retryable: true, errorKind: AnalysisErrorKind.network));
      await tester.pumpAndSettle();
      expect(_overlay, findsNothing);
      w.answer = Completer();
      await tester.tap(find.byKey(const Key('retryAnalysisButton')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<PickedPhotoView>(_picture).assetId, 'a1');
      expect(find.text(_en.analyzingLeaveNote), findsOneWidget);
      w.answer.complete(_notFood);
      await tester.pumpAndSettle();
    });
  });

  // An original in iCloud takes seconds to arrive, and the overlay says
  // that the user can go back meanwhile.
  group('left while the photo is still being read', () {
    testWidgets('it is analyzed all the same, and its answer is said once',
        (tester) async {
      final w = _World();
      w.picker.hold = Completer();
      await _open(tester, w);
      await _tapPhoto(tester);
      await _back(tester);

      w.picker.hold!.complete();
      await tester.pumpAndSettle();
      expect([for (final p in w.processed) p.assetId], ['a0']);
      expect(w.processed.single.deliberate, isTrue);
      w.answer.complete(_notFood);
      await tester.pumpAndSettle();
      expect(w.said, [_notFood]);
      expect(find.text('home'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one that cannot be read is said on the screen the user is '
        'on', (tester) async {
      final w = _World();
      w.picker
        ..hold = Completer()
        ..unreadable = true;
      await _open(tester, w);
      await _tapPhoto(tester);
      await _back(tester);

      w.picker.hold!.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(_en.addPhotoUnreadable), findsOneWidget);
      expect(w.processed, isEmpty);
      expect(w.said, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
    });
  });

  testWidgets('a read that breaks is a photo that cannot be read: the '
      'overlay goes, and another photo can be picked', (tester) async {
    final w = _World();
    w.picker.breaks = true;
    await _open(tester, w);
    await _tapPhoto(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(_overlay, findsNothing);
    expect(find.text(_en.addPhotoUnreadable), findsOneWidget);

    w.picker.breaks = false;
    await _tapPhoto(tester, 1);
    expect([for (final p in w.processed) p.assetId], ['a1']);
    w.answer.complete(_notFood);
    await tester.pumpAndSettle();
  });

  group('the card', () {
    for (final (locale, l) in [
      (const Locale('en'), _en),
      (const Locale('zh'), _zh),
    ]) {
      testWidgets('the photo over the label over the note '
          '(${locale.languageCode})', (tester) async {
        final w = _World();
        await _open(tester, w, locale: locale);
        await _tapPhoto(tester);
        final photo = tester.getRect(_picture);
        expect(photo.size, const Size(280, 200));
        expect(photo.center.dx, 195);
        final label = tester.getRect(_label);
        final note = tester.getRect(_note);
        expect(label.top, greaterThanOrEqualTo(photo.bottom));
        expect(note.top, greaterThanOrEqualTo(label.bottom));
        expect(find.text(l.analyzingLeaveNote), findsOneWidget);
        w.answer.complete(_notFood);
        await tester.pumpAndSettle();
      });

      for (final (size, scale) in [
        (const Size(390, 844), 2.0),
        (const Size(320, 568), 3.12),
      ]) {
        testWidgets('large text: the words alone, all of them '
            '(${locale.languageCode}, ${size.width}, $scale)', (tester) async {
          final w = _World();
          await _open(tester, w, locale: locale, size: size, scale: scale);
          await tester.ensureVisible(find.byKey(const Key('recentPhoto0')));
          await tester.pump(const Duration(seconds: 1));
          await _tapPhoto(tester);
          expect(_overlay, findsOneWidget);
          expect(_picture, findsNothing);
          expect(tester.takeException(), isNull);
          // From the first word to the last, by a scroll where they are
          // taller than the screen: how many lines they take is the font's.
          final body = tester.getRect(_overlay);
          await Scrollable.ensureVisible(tester.element(_note), alignment: 1);
          await tester.pump();
          final note = tester.getRect(_note);
          expect(note.bottom, lessThanOrEqualTo(body.bottom));
          expect(note.left, greaterThanOrEqualTo(0));
          expect(note.right, lessThanOrEqualTo(size.width));
          await Scrollable.ensureVisible(tester.element(_label));
          await tester.pump();
          expect(tester.getRect(_label).top, greaterThanOrEqualTo(body.top));
          expect(w.library.asked, isEmpty,
              reason: 'nothing is read for a picture that is not shown');
          w.answer.complete(_notFood);
          await tester.pumpAndSettle();
        });
      }
    }

    testWidgets('a short window has no room for the photo', (tester) async {
      Future<void> at(double height) => pumpApp(
          tester,
          SizedBox(
            height: height,
            child: AnalyzingOverlay(
              label: 'Analyzing…',
              note: _en.analyzingLeaveNote,
              picture: const PickedPhotoView(height: 200),
            ),
          ),
          size: Size(390, height),
          settle: false);
      await at(400);
      expect(_picture, findsNothing);
      expect(find.text(_en.analyzingLeaveNote), findsOneWidget);
      await at(460);
      expect(_picture, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('without a photo and a note it is the small capsule of the '
        'leftovers flow', (tester) async {
      await pumpApp(tester,
          const Scaffold(body: AnalyzingOverlay(label: 'Analyzing…')),
          settle: false);
      expect(find.descendant(of: _overlay, matching: find.byType(Scrollable)),
          findsNothing);
      final capsule = tester.getSize(find.descendant(
          of: _overlay, matching: find.byType(DecoratedBox)).first);
      final text = tester.getSize(find.text('Analyzing…'));
      // The label beside a 20 pt spinner, 12 apart, with 16 and 12 around.
      expect(capsule, Size(text.width + 20 + 12 + 32, 20 + 24));
    });

    testWidgets('a screen reader hears "Analyzing…" as before, the note is '
        'its next stop, and it passes over the photo', (tester) async {
      final handle = tester.ensureSemantics();
      final w = _World();
      await _open(tester, w);
      await _tapPhoto(tester);
      expect(tester.getSemantics(_label),
          isSemantics(label: 'Analyzing…', isLiveRegion: true));
      expect(tester.getSemantics(_note),
          isSemantics(label: _en.analyzingLeaveNote, isLiveRegion: false));
      final spoken = spokenLabels(tester);
      final at = spoken.indexOf('Analyzing…');
      expect(spoken.sublist(at, at + 2),
          ['Analyzing…', _en.analyzingLeaveNote],
          reason: '$spoken');
      w.answer.complete(_notFood);
      await tester.pumpAndSettle();
      handle.dispose();
    });

    for (final brightness in Brightness.values) {
      testWidgets('readable in ${brightness.name} mode', (tester) async {
        final w = _World();
        await _open(tester, w, brightness: brightness);
        await _tapPhoto(tester);
        final colors =
            brightness == Brightness.dark ? AppColors.dark : AppColors.light;
        expect(tester.widget<Text>(_label).style?.color, colors.label);
        expect(tester.widget<Text>(_note).style?.color, colors.secondaryLabel);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        w.answer.complete(_notFood);
        await tester.pumpAndSettle();
      });
    }
  });

  group('the answer after leaving, in the app', () {
    late FakeDao dao;
    late Completer<PhotoOutcome> answer;

    /// The app on Today with thirteen meals; a photo is picked through Log,
    /// and the user goes back at once.
    Future<void> pickAndLeave(WidgetTester tester) async {
      dao = FakeDao();
      answer = Completer();
      for (var i = 1; i <= 13; i++) {
        dao.seed(foodMeal(
            id: 100 + i,
            date: _today,
            time: '${(i > 9 ? '' : '0')}$i:00 AM',
            items: [foodItem('Snack $i', 100 + i)]));
      }
      final reveals = MealReveals();
      final services = makeServices(
          dao: dao,
          picker: FakePicker()..photos = [_photo('a0')],
          mealReveals: reveals,
          processPhoto: (_) => answer.future,
          // As di.dart builds it.
          announceOutcome: outcomeAnnouncer(
              l10n: AppLocalizationsEn.new,
              notify: showAppSnackbar,
              reveals: reveals,
              revealFor: revealForMeal,
              notifyView: showAppSnackbarWithView));
      await tester.pumpWidget(
          CalorieTrackerApp(services: services, messengerKey: messengerKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addFromPhotos')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pump();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(AddPhotoScreen), findsNothing);
    }

    /// A second of frames: a message slides in, or the list scrolls and the
    /// card's ring is lit, short of the ring's end.
    Future<void> frames(WidgetTester tester) async {
      for (var t = 0; t < 1000; t += 50) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> drain(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.byType(SnackBar), findsNothing);
    }

    final both = TargetPlatformVariant(
        const {TargetPlatform.iOS, TargetPlatform.android});

    testWidgets('a meal: one line with View, which goes to its card',
        (tester) async {
      await pickAndLeave(tester);
      dao.seed(foodMeal(
          id: 7,
          date: _today,
          time: '12:42 PM',
          items: [foodItem('Ramen', 600)]));
      signalMealsChanged();
      answer.complete(PhotoOutcome(
          PhotoOutcomeKind.saved, 'Meal logged: Ramen — ~600 kcal',
          detail: 'Ramen — ~600 kcal',
          mealName: 'Ramen',
          kcal: '600',
          mealId: 7,
          mealDate: _today));
      await frames(tester);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('Meal logged: Ramen — ~600 kcal'), findsOneWidget);

      await tester.tap(find.widgetWithText(SnackBarAction, 'View'));
      await frames(tester);
      final card = find.byKey(const ValueKey('meal7'));
      expect(card, findsOneWidget);
      expect(
          tester
              .state<RevealHighlightState>(find.ancestor(
                  of: card, matching: find.byType(RevealHighlight)))
              .lit,
          isTrue);
      await drain(tester);
    }, variant: both);

    testWidgets('not food: one line, and nothing to view', (tester) async {
      await pickAndLeave(tester);
      answer.complete(_notFood);
      await frames(tester);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text(_en.outcomeNotFoodMsg), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing);
      await drain(tester);
    }, variant: both);
  });
}
