// The meal's photo in Edit meal: the small copy beside the description, and
// a tap shows the photo itself full screen (meal_photo_screen.dart). Only
// for a meal with a photo; looking never touches the form.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/ui/meal_thumbs.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_photo_screen.dart';
import 'package:calorie_tracker/ui/widgets/meal_thumb.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../photo/watcher_test.dart' show FakePhotoLibrary;
import '../support/app_theme_harness.dart';
import 'fakes.dart';

Finder _key(String k) => find.byKey(Key(k));

Uint8List _picture(int width, int height) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(200, 120, 60));
  return img.encodeJpg(image, quality: 60);
}

final _small = _picture(160, 120);
final _large = _picture(800, 600);

const _assetId = 'ED7AC36B-A150-4C38-BB8C-B6D696F4F2ED/L0/001';

Meal _meal({String hash = 'h1', String description = 'Chicken bowl'}) => Meal(
      id: 1,
      date: '2026-12-04',
      time: '12:10 PM',
      timestamp: '2026-12-04T12:10:00.000',
      source: hash.isEmpty ? 'manual_text' : 'app_photo',
      imageHash: hash,
      fileId: hash.isEmpty ? '' : _assetId,
      analysis: {
        'is_food': true,
        'meal_description': description,
        'total_calories': 459,
        'total_protein_g': 46,
        'total_carbs_g': 51,
        'total_fat_g': 5.5,
        'food_items': [
          for (final (name, kcal, p, c, f) in [
            ('Grilled chicken breast (~140 g)', 225, 42, 0, 5),
            ('Steamed rice (~180 g)', 234, 4, 51, 0.5),
          ])
            {
              'name': name,
              'estimated_calories': kcal,
              'protein_g': p,
              'carbs_g': c,
              'fat_g': f,
            },
        ],
      },
    );

/// The editor on [meal] over a page of its own, with the pictures the app
/// has: [small] in its database, [large] in the library.
Future<FakeDao> _open(
  WidgetTester tester, {
  Meal? meal,
  Uint8List? small,
  Uint8List? large,
  bool thumbs = true,
  Locale locale = const Locale('en'),
  double scale = 1.0,
  Size size = const Size(390, 844),
  FakeExecutor? noteCorrector,
}) async {
  final dao = FakeDao()..seed(meal ?? _meal());
  if (small != null) dao.thumbs[1] = small;
  final library = FakePhotoLibrary();
  if (large != null) library.thumbnails[_assetId] = large;
  await _over(
      tester,
      MealEditorScreen(
        dao: dao,
        meal: dao.meals.first,
        settings: FakeSettings(),
        noteCorrector: noteCorrector,
        thumbs: thumbs
            ? MealThumbResolver(
                dao: dao, library: library, access: () async => true)
            : null,
        now: () => DateTime(2026, 12, 4, 19),
      ),
      locale: locale,
      scale: scale,
      size: size);
  return dao;
}

/// [editor] pushed over a page that says 'home'.
Future<void> _over(WidgetTester tester, Widget editor,
    {Locale locale = const Locale('en'),
    double scale = 1.0,
    Size size = const Size(390, 844)}) async {
  await pumpApp(
      tester,
      Builder(
          builder: (context) => Center(
              child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => editor)),
                  child: const Text('home')))),
      locale: locale,
      scale: scale,
      size: size);
  await tester.tap(find.text('home'));
  await tester.pumpAndSettle();
  await _decode(tester);
}

/// Lets the engine decode what is waiting for it: real time, then a frame.
Future<void> _decode(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 40));
  }
}

/// The bytes of the picture an image under [of] shows.
Uint8List _bytes(WidgetTester tester, Finder of) {
  var image = tester
      .widget<Image>(find.descendant(of: of, matching: find.byType(Image)))
      .image;
  if (image is ResizeImage) image = image.imageProvider;
  return (image as MemoryImage).bytes;
}

void main() {
  setUpAll(loadIphoneFonts);

  group('in the form', () {
    testWidgets('it stands beside the description, as the card shows it',
        (tester) async {
      await _open(tester, small: _small);
      final photo = tester.getRect(_key('editorPhoto'));
      final description = tester.getRect(_key('editorDescription'));
      expect(photo.size, const Size(64, 64));
      expect(photo.left, 16);
      expect(photo.top, description.top);
      expect(description.left, photo.right + 12);
      expect(description.right, 390 - 16);
      expect(_bytes(tester, _key('editorPhoto')), _small);
      expect(tester.takeException(), isNull);
    });

    for (final locale in const [Locale('en'), Locale('zh')]) {
      testWidgets('${locale.languageCode} at the largest text it stands above '
          'it, clear of its label', (tester) async {
        await _open(tester,
            small: _small,
            locale: locale,
            scale: 53 / 17,
            size: const Size(375, 2400));
        expect(tester.takeException(), isNull);
        final photo = tester.getRect(_key('editorPhoto'));
        final description = tester.getRect(_key('editorDescription'));
        expect(photo.size, const Size(64, 64));
        expect(photo.left, 16);
        expect(description.left, 16);
        expect(description.right, 375 - 16);
        final label = tester.getRect(
            find.text(locale.languageCode == 'zh' ? '吃了什么？' : 'What was it?'));
        expect(label.top, greaterThanOrEqualTo(photo.bottom));
      });
    }

    testWidgets('a long description wraps beside it', (tester) async {
      await _open(tester,
          small: _small,
          size: const Size(320, 844),
          meal: _meal(
              description: 'Grilled chicken bowl with rice, black beans, '
                  'corn, tomato salsa and guacamole'));
      expect(tester.takeException(), isNull);
      final photo = tester.getRect(_key('editorPhoto'));
      final description = tester.getRect(_key('editorDescription'));
      expect(description.top, photo.top);
      expect(description.height, greaterThan(photo.height));
      expect(tester.getRect(_key('editorDateButton')).top,
          greaterThan(description.bottom));
    });

    testWidgets('a typed meal has none: its page is as without pictures',
        (tester) async {
      Future<List<Rect>> page({required bool thumbs}) async {
        await _open(tester,
            meal: _meal(hash: ''), small: _small, thumbs: thumbs);
        expect(find.byType(MealThumbView), findsNothing);
        final rects = [
          for (final k in [
            'editorDescription',
            'editorDateButton',
            'editorCalories',
            'itemName0',
          ])
            tester.getRect(_key(k))
        ];
        await tester.pumpWidget(const SizedBox());
        return rects;
      }

      expect(await page(thumbs: true), await page(thumbs: false));
    });

    testWidgets('a caller with no pictures shows none', (tester) async {
      await _open(tester, thumbs: false);
      expect(find.byType(MealThumbView), findsNothing);
      expect(tester.getRect(_key('editorDescription')).left, 16);
    });

    for (final (what, small) in [
      ('is gone', null),
      ('was saved with nothing in it', Uint8List(0)),
    ]) {
      testWidgets('a photo meal whose picture $what: the card\'s camera '
          'tile, which is no button', (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester, small: small);
        expect(find.byType(MealThumbView), findsOneWidget);
        expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
        expect(_key('editorPhoto'), findsNothing);
        expect(find.bySemanticsLabel('Photo of this meal'), findsNothing);
        await tester.tap(find.byType(MealThumbView), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.byType(MealPhotoScreen), findsNothing);
        semantics.dispose();
      });
    }

    for (final (locale, label) in [
      (const Locale('en'), 'Photo of this meal'),
      (const Locale('zh'), '这一餐的照片'),
    ]) {
      testWidgets('${locale.languageCode}: a button to a screen reader, '
          'before the description', (tester) async {
        final semantics = tester.ensureSemantics();
        await _open(tester, small: _small, locale: locale);
        expect(
            tester.getSemantics(_key('editorPhoto')),
            isSemantics(
                label: label,
                isButton: true,
                hasTapAction: true,
                hasEnabledState: true,
                isEnabled: true));
        semantics.dispose();
      });
    }

    testWidgets('a refused Save puts the error card above it: the same '
        'photo and field, moved down', (tester) async {
      await _open(tester, small: _small);
      final photo = tester.element(_key('editorPhoto'));
      final field = tester.element(_key('editorDescription'));
      final before = tester.getRect(_key('editorPhoto'));
      await tester.enterText(_key('editorCalories'), '99999');
      await tester.tap(_key('saveMealButton'));
      await tester.pumpAndSettle();
      expect(_key('editorErrors'), findsOneWidget);
      expect(tester.element(_key('editorPhoto')), same(photo),
          reason: 'not made again, with a frame of the camera tile');
      expect(tester.element(_key('editorDescription')), same(field),
          reason: 'it keeps its focus and its undo history');
      expect(tester.getRect(_key('editorPhoto')).top, greaterThan(before.top));
    });

    testWidgets('a new meal made from a photo shows that photo',
        (tester) async {
      final made = <Uint8List>[];
      await _over(
          tester,
          MealEditorScreen(
            dao: FakeDao(),
            fromPhoto: IntakePhoto(_large, 'a', 'IMG_1.jpg'),
            makeThumb: (bytes) async {
              made.add(bytes);
              return _small;
            },
          ));
      expect(_bytes(tester, _key('editorPhoto')), _small);
      expect(made, [_large]);
      await tester.tap(_key('editorPhoto'));
      await _decode(tester);
      final screen = find.byType(MealPhotoScreen);
      expect(_bytes(tester, screen), _large);
      expect(find.descendant(of: screen, matching: find.byType(Text)),
          findsNothing);
    });

    testWidgets('saved, that meal keeps the very picture the form showed, '
        'made once', (tester) async {
      final dao = FakeDao();
      var made = 0;
      await _over(
          tester,
          MealEditorScreen(
            dao: dao,
            fromPhoto: IntakePhoto(_large, 'a', 'IMG_1.jpg'),
            makeThumb: (_) async {
              made++;
              return _small;
            },
          ));
      await tester.enterText(_key('editorDescription'), 'Noodles');
      await tester.enterText(_key('editorCalories'), '320');
      await tester.tap(_key('saveMealButton'));
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(dao.thumbs, {dao.meals.single.id: _small});
      expect(made, 1);
    });

    testWidgets('a photo no picture can be made of: the camera tile',
        (tester) async {
      await _over(
          tester,
          MealEditorScreen(
            dao: FakeDao(),
            fromPhoto: IntakePhoto(_large, 'a', 'IMG_1.jpg'),
            makeThumb: (_) => Future.error(StateError('no')),
          ));
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.photo_camera_outlined), findsOneWidget);
      expect(_key('editorPhoto'), findsNothing);
    });
  });

  group('a tap', () {
    testWidgets('shows the photo full screen; the form is as it was after',
        (tester) async {
      await _open(tester, small: _small, large: _large);
      await tester.tap(_key('editorCalories'));
      await tester.pump();
      await tester.enterText(_key('editorCalories'), '500');
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.tap(_key('editorPhoto'));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isFalse,
          reason: 'the keyboard is put away');
      await _decode(tester);
      final viewer = find.byType(MealPhotoScreen);
      expect(viewer, findsOneWidget);
      expect(_bytes(tester, viewer), _large);
      final route = ModalRoute.of(tester.element(viewer))! as PageRoute<void>;
      expect(route.fullscreenDialog, isTrue,
          reason: 'on an iPhone, a drag from the left edge moves the photo '
              'and does not go back');

      await tester.tap(_key('mealPhotoClose'));
      await tester.pumpAndSettle();
      expect(find.byType(MealPhotoScreen), findsNothing);
      expect(
          tester
              .widget<TextField>(_key('editorCalories'))
              .controller!
              .text,
          '500');
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('looking changes nothing: Back then asks nothing',
        (tester) async {
      final dao = await _open(tester, small: _small, large: _large);
      await tester.tap(_key('editorPhoto'));
      await _decode(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(dao.fieldUpdates, isEmpty);
      expect(dao.thumbs, {1: _small}, reason: 'no larger copy is kept');
    });

    testWidgets('not while the meal is being saved: the save closes the '
        'editor, not the photo over it', (tester) async {
      final semantics = tester.ensureSemantics();
      final dao = await _open(tester, small: _small, large: _large);
      final gate = Completer<void>();
      dao.beforeCompareAndSet = (_) => gate.future;
      await tester.enterText(_key('editorCalories'), '500');
      await tester.tap(_key('saveMealButton'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getSemantics(_key('editorPhoto')),
          isSemantics(hasTapAction: false, isEnabled: false));
      await tester.tap(_key('editorPhoto'), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(MealPhotoScreen), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
      semantics.dispose();
    });
  });

  group('open while a note is being answered', () {
    Future<(FakeDao, Completer<void>)> send(WidgetTester tester) async {
      final gate = Completer<void>();
      final executor = FakeExecutor()
        ..onCorrect = (() => gate.future)
        ..nextNoteOutcome = const MealNoteOutcome(
            reply: MealCorrected(MealCorrectionProposal(
          changed: {
            1: MealCorrectionItem(
                name: 'Steamed rice (~90 g)',
                calories: 117,
                protein: 2,
                carbs: 25.5,
                fat: 0.3),
          },
          reason: 'Half the rice.',
        )));
      final dao = await _open(tester,
          small: _small,
          large: _large,
          noteCorrector: executor,
          size: const Size(390, 2400));
      await tester.enterText(_key('mealNoteField'), 'only half the rice');
      await tester.pump();
      await tester.tap(_key('mealNoteSend'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(executor.correctedNotes, hasLength(1));
      await tester.tap(_key('editorPhoto'));
      await _decode(tester);
      expect(find.byType(MealPhotoScreen), findsOneWidget);
      return (dao, gate);
    }

    testWidgets('the answer fills the form behind it', (tester) async {
      final (_, gate) = await send(tester);
      gate.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(MealPhotoScreen), findsOneWidget);
      await tester.tap(_key('mealPhotoClose'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
          tester.widget<TextField>(_key('editorCalories')).controller!.text,
          '342');
      expect(_key('mealNoteChanges'), findsOneWidget);
    });

    testWidgets('the meal deleted meanwhile: the editor closes, with the '
        'photo over it', (tester) async {
      final (dao, gate) = await send(tester);
      dao.meals.clear();
      gate.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(MealPhotoScreen), findsNothing);
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });
  });
}
