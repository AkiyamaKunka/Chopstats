/// Recent photos says what became of each photo: the mark on a photo and the
/// words a screen reader gets for it, and where a tap on a marked photo goes.
/// Nothing is read from the library and nothing is sent for what the phone
/// knows already. The photos stand under their days, and older ones follow as
/// the user scrolls (recent_photo_grid_test.dart).
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/photo_marks.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

final _en = AppLocalizationsEn();
final _zh = AppLocalizationsZh();

/// A log that also knows what became of the library's photos.
class _Log extends FakeDao implements PhotoMarkStore {
  Map<String, PhotoMark> marks = {};

  /// The photos asked about, one entry per read.
  final asked = <List<String>>[];
  bool breaks = false;
  Completer<void>? hold;

  /// Holds the reading of a meal.
  Completer<void>? holdMeal;

  @override
  Future<MealSnapshot?> mealSnapshot(int id) async {
    await holdMeal?.future;
    return super.mealSnapshot(id);
  }

  @override
  Future<Map<String, PhotoMark>> photoMarks(
      Map<String, DateTime> takenAtById) async {
    asked.add([...takenAtById.keys]);
    final answer = {...marks};
    await hold?.future;
    if (breaks) throw StateError('no such table: near_copy_photos');
    return answer;
  }
}

IntakePhoto _photo(String id) =>
    IntakePhoto(Uint8List.fromList(List.filled(16, 3)), id, '$id.jpg',
        capturedAt: DateTime(2026, 7, 30, 12, 5));

const _saved = PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged: ok');

/// The photo screen over a log with one meal (id 7), "Noodles".
class _World {
  _World(List<PhotoMark?> marks, {FakeSettings? settings, FakeDao? store}) {
    picker.photos = [for (var i = 0; i < marks.length; i++) _photo('a$i')];
    dao
      ..marks = {
        for (final (i, mark) in marks.indexed) 'a$i': ?mark,
      }
      ..seed(foodMeal(
          id: 7, date: '2026-07-30', items: [foodItem('Noodles', 500)]));
    services = makeServices(
      dao: store ?? dao,
      settings: settings,
      picker: picker,
      processPhoto: (p) async {
        processed.add(p);
        return outcome;
      },
      announceOutcome: said.add,
    );
  }

  final dao = _Log();
  final picker = FakePicker();
  PhotoOutcome outcome = _saved;
  final processed = <IntakePhoto>[];
  final said = <PhotoOutcome>[];
  late final UiServices services;

  void expectNothingReadOrSent() {
    expect(picker.loadedOriginals, isEmpty);
    expect(processed, isEmpty);
  }
}

const _logged = PhotoMark(PhotoMarkKind.logged, mealId: 7);
const _nearCopy = PhotoMark(PhotoMarkKind.nearCopy, mealId: 7);
const _leftovers = PhotoMark(PhotoMarkKind.leftovers);
const _noFood = PhotoMark(PhotoMarkKind.noFood);
const _failed = PhotoMark(PhotoMarkKind.failed);
const _analyzing = PhotoMark(PhotoMarkKind.analyzing);

Finder _tile(int i) => find.byKey(Key('recentPhoto$i'));
final _dialog = find.byType(AlertDialog);
final _consent = find.byKey(const Key('aiConsentDialog'));
final _sheet = find.byKey(const Key('mealResultSheet'));
final _done = find.byKey(const Key('mealResultDone'));
final _apart = find.byKey(const Key('mealResultLogSeparately'));
final _again = find.byKey(const Key('analyzeAgainButton'));
final _manual = find.byKey(const Key('logManuallyButton'));

/// The photo screen over a screen that says 'home'.
Future<void> _open(WidgetTester tester, _World w,
    {Size size = const Size(390, 844),
    Locale locale = const Locale('en'),
    double scale = 1,
    Brightness brightness = Brightness.light}) async {
  await pumpApp(tester, const Scaffold(body: Center(child: Text('home'))),
      size: size, locale: locale, scale: scale, brightness: brightness);
  unawaited(tester.state<NavigatorState>(find.byType(Navigator).first).push(
      MaterialPageRoute<void>(
          builder: (_) => AddPhotoScreen(
              services: w.services, clock: () => DateTime(2026, 8, 1, 9)))));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.tap(what);
  await tester.pumpAndSettle();
}

/// The icon drawn on photo [i], null for a photo with no mark.
IconData? _iconOn(WidgetTester tester, int i) {
  final icon = find.descendant(of: _tile(i), matching: find.byType(Icon));
  return icon.evaluate().isEmpty ? null : tester.widget<Icon>(icon).icon;
}

void main() {
  setUpAll(loadIphoneFonts);

  group('the mark, and what a screen reader hears for the photo', () {
    for (final (locale, l, first, last) in <(Locale, AppLocalizations, String, String)>[
      (
        const Locale('en'),
        _en,
        'Photo 1 of 7, Thursday, Jul 30 12:05 PM',
        'Photo 7 of 7, Thursday, Jul 30 12:05 PM'
      ),
      (
        const Locale('zh'),
        _zh,
        '第 1/7 张照片，7月30日周四 12:05',
        '第 7/7 张照片，7月30日周四 12:05'
      ),
    ]) {
      testWidgets(locale.languageCode, (tester) async {
        final handle = tester.ensureSemantics();
        await _open(
            tester,
            _World([
              null,
              _logged,
              _nearCopy,
              _leftovers,
              _noFood,
              _failed,
              _analyzing,
            ]),
            locale: locale);
        final comma = locale.languageCode == 'zh' ? '，' : ', ';
        for (final (i, icon, words) in [
          (0, null, null),
          (1, Icons.check_rounded, l.usualLoggedLabel),
          (2, Icons.check_rounded, l.usualLoggedLabel),
          (3, Icons.restaurant_outlined, l.outcomeLeftoverApplied),
          (4, Icons.no_meals_rounded, l.outcomeSkipped),
          (5, Icons.error_outline_rounded, l.outcomeFailed),
          (6, Icons.hourglass_empty_rounded, l.outcomeInFlight),
        ]) {
          expect(_iconOn(tester, i), icon, reason: 'photo $i');
          final label = tester.getSemantics(_tile(i)).label;
          expect(label, words == null ? first : endsWith('$comma$words'),
              reason: 'photo $i');
        }
        expect(tester.getSemantics(_tile(6)).label,
            '$last$comma${l.outcomeInFlight}');
        handle.dispose();
      });
    }

    testWidgets('it is drawn on the photo, not in the colours of the theme, '
        'and stands out on a white plate', (tester) async {
      for (final brightness in Brightness.values) {
        await _open(tester, _World([_noFood]), brightness: brightness);
        final icon = find.descendant(
            of: _tile(0), matching: find.byIcon(Icons.no_meals_rounded));
        final circle = tester
            .widget<DecoratedBox>(find
                .ancestor(of: icon, matching: find.byType(DecoratedBox))
                .first)
            .decoration as BoxDecoration;
        expect(circle.shape, BoxShape.circle);
        final color = tester.widget<Icon>(icon).color!;
        expect(color, Colors.white);
        final onWhite = Color.alphaBlend(circle.color!, Colors.white);
        final contrast = (color.computeLuminance() + 0.05) /
            (onWhite.computeLuminance() + 0.05);
        expect(contrast, greaterThan(4.5));
      }
    });

    testWidgets('it stands in the photo\'s bottom right corner, and grows '
        'with the text up to one and a half times', (tester) async {
      Future<Rect> at(double scale) async {
        await _open(tester, _World([_logged]), scale: scale);
        await tester.ensureVisible(_tile(0));
        await tester.pumpAndSettle();
        final tile = tester.getRect(_tile(0));
        final circle = tester.getRect(find
            .ancestor(
                of: find.byIcon(Icons.check_rounded),
                matching: find.byType(DecoratedBox))
            .first);
        expect(tile.right - circle.right, 4);
        expect(tile.bottom - circle.bottom, 4);
        return circle;
      }

      expect((await at(1)).size, const Size(24, 24));
      expect((await at(1.25)).size, const Size(30, 30));
      expect((await at(3.12)).size, const Size(36, 36));
    });
  });

  group('the grid does not wait for the marks, and stands without them', () {
    testWidgets('they are drawn when they have been read', (tester) async {
      final w = _World([_logged]);
      w.dao.hold = Completer();
      await _open(tester, w);
      expect(_tile(0), findsOneWidget);
      expect(_iconOn(tester, 0), isNull);
      w.dao.hold!.complete();
      await tester.pumpAndSettle();
      expect(_iconOn(tester, 0), Icons.check_rounded);
      expect(w.dao.asked, [
        ['a0']
      ]);
    });

    testWidgets('marks that cannot be read: no mark and no message, and a '
        'tap picks the photo', (tester) async {
      final w = _World([_logged]);
      w.dao.breaks = true;
      await _open(tester, w);
      expect(_iconOn(tester, 0), isNull);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
      await _tap(tester, _tile(0));
      expect(w.processed, hasLength(1));
    });

    testWidgets('a store that knows nothing of photos', (tester) async {
      final w = _World([_logged], store: FakeDao());
      await _open(tester, w);
      expect(_tile(0), findsOneWidget);
      expect(_iconOn(tester, 0), isNull);
      await _tap(tester, _tile(0));
      expect(w.processed, hasLength(1));
    });

    testWidgets('read again when the log changes under the screen: the scan '
        'can log a photo meanwhile', (tester) async {
      final w = _World([null, null]);
      await _open(tester, w);
      expect(_iconOn(tester, 0), isNull);
      w.dao.marks = {'a0': _logged};
      signalMealsChanged();
      await tester.pumpAndSettle();
      expect(_iconOn(tester, 0), Icons.check_rounded);

      // An older read that answers late does not win.
      w.dao.hold = Completer();
      signalMealsChanged();
      await tester.pump();
      final late = w.dao.hold!;
      w.dao
        ..hold = null
        ..marks = {'a1': _noFood};
      signalMealsChanged();
      await tester.pumpAndSettle();
      late.complete();
      await tester.pumpAndSettle();
      expect(_iconOn(tester, 0), isNull);
      expect(_iconOn(tester, 1), Icons.no_meals_rounded);
    });
  });

  group('a logged photo', () {
    testWidgets('opens its meal: nothing is asked, read or sent; Done goes '
        'back to the photos', (tester) async {
      final w = _World([_logged], settings: FakeSettings(apiKey: 'k')
        ..aiConsent = {});
      await _open(tester, w);
      await _tap(tester, _tile(0));
      expect(_consent, findsNothing);
      expect(_sheet, findsOneWidget);
      expect(find.text(_en.outcomeAlreadyTracked), findsOneWidget);
      expect(find.text('Noodles'), findsWidgets);
      expect(_apart, findsNothing, reason: 'it is that meal');
      w.expectNothingReadOrSent();

      await _tap(tester, _done);
      expect(_sheet, findsNothing);
      expect(find.byType(AddPhotoScreen), findsOneWidget);
      expect(find.text('home'), findsNothing);
      w.expectNothingReadOrSent();

      // And the next photo can be opened.
      await _tap(tester, _tile(0));
      expect(_sheet, findsOneWidget);
    });

    testWidgets('two taps open it once, also while it is still being read',
        (tester) async {
      final w = _World([_logged]);
      await _open(tester, w);
      w.dao.holdMeal = Completer<void>();
      await tester.tap(_tile(0));
      await tester.tap(_tile(0));
      w.dao.holdMeal!.complete();
      await tester.pumpAndSettle();
      expect(_sheet, findsOneWidget);
      await _tap(tester, _done);
      expect(_sheet, findsNothing);
    });

    testWidgets('its meal was deleted since the marks were read: they are '
        'read again, and the photo is picked', (tester) async {
      final w = _World([_logged]);
      // Another run has the photo now: that is no mark of its own.
      w.outcome = const PhotoOutcome(PhotoOutcomeKind.inFlight, 'busy',
          retryable: true);
      await _open(tester, w);
      w.dao
        ..meals.clear()
        ..marks = {};
      final reads = w.dao.asked.length;
      await _tap(tester, _tile(0));
      expect(_sheet, findsNothing);
      expect(w.dao.asked.length, greaterThan(reads));
      expect(_iconOn(tester, 0), isNull);
      expect(w.processed.single.assetId, 'a0');
    });
  });

  group('a photo the scan logs while it is picked', () {
    const again = PhotoOutcome(PhotoOutcomeKind.duplicate, 'duplicate');
    const already = PhotoOutcome(PhotoOutcomeKind.alreadyTracked, 'logged');

    for (final (what, outcome, mark) in [
      ('a repeat of minutes ago', again, _logged),
      ('already logged', already, _logged),
      ('already logged as the meal of a near copy', already, _nearCopy),
    ]) {
      testWidgets('$what: its meal is the answer', (tester) async {
        final w = _World([null])..outcome = outcome;
        await _open(tester, w);
        w.dao.marks = {'a0': mark};
        await _tap(tester, _tile(0));
        expect(w.processed, hasLength(1));
        expect(_dialog, findsNothing);
        expect(_sheet, findsOneWidget);
        expect(find.text(_en.outcomeAlreadyTracked), findsOneWidget);
        expect(find.text('Noodles'), findsWidgets);
        expect(_apart, mark == _nearCopy ? findsOneWidget : findsNothing);
        await _tap(tester, _done);
        expect(find.byType(AddPhotoScreen), findsOneWidget);
        expect(w.processed, hasLength(1));
        expect(w.said, isEmpty);
      });
    }

    testWidgets('its meal cannot be read: the words, and it is not sent again',
        (tester) async {
      final w = _World([null])..outcome = again;
      await _open(tester, w);
      w.dao
        ..marks = {'a0': _logged}
        ..meals.clear();
      await _tap(tester, _tile(0));
      expect(_sheet, findsNothing);
      expect(find.text(_en.outcomeDuplicate), findsOneWidget);
      expect(w.processed, hasLength(1));
    });

    testWidgets('left while the marks are read: said once', (tester) async {
      final w = _World([null])..outcome = already;
      await _open(tester, w);
      w.dao.marks = {'a0': _logged};
      w.dao.hold = Completer<void>();
      await tester.tap(_tile(0));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      w.dao.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(_sheet, findsNothing);
      expect(w.said.map((o) => o.kind), [PhotoOutcomeKind.alreadyTracked]);
    });
  });

  group('a photo that looks like a logged one', () {
    testWidgets('opens that meal, and can be logged as a meal of its own',
        (tester) async {
      final w = _World([_nearCopy]);
      await _open(tester, w);
      await _tap(tester, _tile(0));
      expect(_sheet, findsOneWidget);
      expect(find.text(_en.outcomeAlreadyTracked), findsOneWidget);
      expect(find.descendant(
              of: _apart, matching: find.text(_en.editorSimilarLogSeparately)),
          findsOneWidget);
      w.expectNothingReadOrSent();

      await _tap(tester, _apart);
      expect(_sheet, findsNothing);
      expect(w.picker.loadedOriginals, ['a0']);
      final sent = w.processed.single;
      expect(sent.deliberate, isTrue);
      expect(sent.separateMeal, isTrue,
          reason: 'the photo it looks like is a meal of the same day, and '
              'must not be taken for the plate these are the leftovers of');
    });

    testWidgets('Done logs nothing', (tester) async {
      final w = _World([_nearCopy]);
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _done);
      expect(find.byType(AddPhotoScreen), findsOneWidget);
      w.expectNothingReadOrSent();
    });

    testWidgets('the consent question comes first', (tester) async {
      final settings = FakeSettings(apiKey: 'k')..aiConsent = {};
      final w = _World([_nearCopy], settings: settings);
      await _open(tester, w);
      await _tap(tester, _tile(0));
      expect(_consent, findsNothing);
      await _tap(tester, _apart);
      expect(_consent, findsOneWidget);
      w.expectNothingReadOrSent();
      await _tap(tester, find.byKey(const Key('aiConsentNotNow')));
      w.expectNothingReadOrSent();
    });

    testWidgets('the button is in reach at the largest text on a small phone',
        (tester) async {
      for (final locale in const [Locale('en'), Locale('zh')]) {
        final w = _World([_nearCopy]);
        await _open(tester, w,
            locale: locale, size: const Size(320, 568), scale: 3.12);
        await tester.scrollUntilVisible(_tile(0), 100,
            scrollable: find.descendant(
                of: find.byKey(const Key('addPhotoScroll')),
                matching: find.byType(Scrollable)));
        await tester.pumpAndSettle();
        await _tap(tester, _tile(0));
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(_apart, 60,
            scrollable: find
                .descendant(of: _sheet, matching: find.byType(Scrollable))
                .first);
        await _tap(tester, _apart);
        expect(w.processed, hasLength(1), reason: '$locale');
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('a photo with no food on it', () {
    for (final (locale, l) in <(Locale, AppLocalizations)>[
      (const Locale('en'), _en),
      (const Locale('zh'), _zh),
    ]) {
      testWidgets('says so at once, and sends nothing '
          '(${locale.languageCode})', (tester) async {
        final w = _World([_noFood],
            settings: FakeSettings(apiKey: 'k')..aiConsent = {});
        await _open(tester, w, locale: locale);
        await _tap(tester, _tile(0));
        expect(_dialog, findsOneWidget);
        expect(_consent, findsNothing);
        expect(find.text(l.outcomeSkipped), findsOneWidget);
        expect(find.textContaining(l.outcomeNotFoodMsg), findsOneWidget);
        expect(find.textContaining('照片会附在这一餐上'),
            locale.languageCode == 'zh' ? findsOneWidget : findsNothing);
        expect(find.descendant(
            of: _again, matching: find.text(l.covAnalyzeAgain)), findsOneWidget);
        expect(find.descendant(of: _manual, matching: find.text(l.logManually)),
            findsOneWidget);

        await _tap(tester, find.text(l.okButton));
        expect(_dialog, findsNothing);
        expect(find.byType(AddPhotoScreen), findsOneWidget);
        w.expectNothingReadOrSent();
      });
    }

    testWidgets('Analyze again asks for the consent, then sends the photo '
        'once', (tester) async {
      final settings = FakeSettings(apiKey: 'k')..aiConsent = {};
      final w = _World([_noFood], settings: settings);
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _again);
      expect(_consent, findsOneWidget);
      w.expectNothingReadOrSent();
      await _tap(tester, find.byKey(const Key('aiConsentNotNow')));
      w.expectNothingReadOrSent();

      await _tap(tester, _tile(0));
      await _tap(tester, _again);
      await _tap(tester, find.byKey(const Key('aiConsentAllow')));
      expect(w.picker.loadedOriginals, ['a0']);
      expect(w.processed.single.assetId, 'a0');
      expect(w.processed.single.deliberate, isTrue);
      expect(w.processed.single.separateMeal, isFalse);
    });

    testWidgets('Log manually reads the photo for the form, and sends '
        'nothing; Back comes back to the photos', (tester) async {
      final w = _World([_noFood],
          settings: FakeSettings(apiKey: 'k')..aiConsent = {});
      await _open(tester, w);
      await _tap(tester, _tile(0));
      expect(w.picker.loadedOriginals, isEmpty);
      await _tap(tester, _manual);
      expect(w.picker.loadedOriginals, ['a0']);
      final form = tester.widget<MealEditorScreen>(
          find.byType(MealEditorScreen));
      expect(form.fromPhoto?.assetId, 'a0');
      expect(form.meal, isNull);
      expect(_consent, findsNothing);
      expect(w.processed, isEmpty);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AddPhotoScreen), findsOneWidget);
      // The grid answers taps again.
      await _tap(tester, _tile(0));
      expect(_dialog, findsOneWidget);
    });

    testWidgets('a meal typed by hand closes the photos too', (tester) async {
      final w = _World([_noFood]);
      await _open(tester, w);
      await _tap(tester, _tile(0));
      await _tap(tester, _manual);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop(true);
      await tester.pumpAndSettle();
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('a photo that is gone from the library cannot be logged by '
        'hand either, and says so', (tester) async {
      final w = _World([_noFood]);
      await _open(tester, w);
      w.picker.photos = const [];
      await _tap(tester, _tile(0));
      await tester.tap(_manual);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.text(_en.addPhotoUnreadable), findsOneWidget);
      await tester.pumpAndSettle();
      await _tap(tester, _tile(0));
      expect(_dialog, findsOneWidget);
    });
  });

  group('the others are picked, as a photo with no mark is', () {
    for (final (name, mark) in [
      ('no mark', null),
      ('failed', _failed),
      // Picked again, the answer is the one that has "Not leftovers".
      ('leftovers', _leftovers),
      // The pipeline says that it is still being analyzed.
      ('another run has it', _analyzing),
    ]) {
      testWidgets(name, (tester) async {
        final settings = FakeSettings(apiKey: 'k')..aiConsent = {};
        final w = _World([mark], settings: settings);
        await _open(tester, w);
        await _tap(tester, _tile(0));
        expect(_consent, findsOneWidget);
        w.expectNothingReadOrSent();
        await _tap(tester, find.byKey(const Key('aiConsentAllow')));
        expect(w.picker.loadedOriginals, ['a0']);
        expect(w.processed.single.assetId, 'a0');
      });
    }
  });
}
