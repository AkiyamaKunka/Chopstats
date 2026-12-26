/// The result sheet: a photo picked in the app is answered with the meal it
/// was logged as (photo, name, numbers, every food) instead of a "Meal
/// logged" dialog, and with the two ways on from there: Edit meal, and Done,
/// which goes to the meal's card. The meal is in the log before the sheet
/// opens, so no way out of it can lose anything.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/photo/glasses.dart'
    show captureMetaFor;
import 'package:calorie_tracker/services/photo/photo_library.dart'
    show PhotoLibrary;
import 'package:calorie_tracker/services/photo/system_photo_picker.dart';
import 'package:calorie_tracker/ui/app.dart' show CalorieTrackerApp;
import 'package:calorie_tracker/ui/format.dart'
    show friendlyHistoryDay, isoDate;
import 'package:calorie_tracker/ui/meal_in_use.dart';
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/meal_thumbs.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_photo_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart' show AppColors;
import 'package:calorie_tracker/ui/widgets/meal_result_sheet.dart';
import 'package:calorie_tracker/ui/widgets/picked_photo_view.dart';
import 'package:calorie_tracker/ui/widgets/reveal_highlight.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../support/app_theme_harness.dart';
import '../support/assist_fixtures.dart';
import '../support/back_gesture.dart';
import '../support/drawn_picture.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

final _en = AppLocalizationsEn();
final _zh = AppLocalizationsZh();

String get _today => isoDate(DateTime.now());

String get _yesterday {
  final now = DateTime.now();
  return isoDate(DateTime(now.year, now.month, now.day - 1));
}

const _bowlName = 'Chicken rice bowl with egg and greens';

final _bowlFoods = [
  foodItem('Grilled chicken breast (~140 g)', 230, p: 30, c: 0, f: 5),
  foodItem('White rice (~160 g)', 205, p: 4, c: 45, f: 0),
  foodItem('Fried egg', 90, p: 3, c: 1, f: 7),
  foodItem('Stir-fried greens (~60 g)', 27, p: 1, c: 6, f: 6),
];

final _smallCopy = Uint8List.fromList([1, 2, 3]);

/// Starts as a JPEG does.
final _pickedJpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);

/// The meal the picked photo was logged as.
Meal _meal({
  int id = 7,
  String? date,
  String name = _bowlName,
  List<Map<String, dynamic>>? foods,
}) =>
    foodMeal(
        id: id,
        date: date ?? _today,
        time: '12:42 PM',
        description: name,
        items: foods ?? _bowlFoods);

/// [analysis] as the picked photo's meal.
Meal _mcdonalds(Map<String, dynamic> analysis) => Meal(
    id: 7,
    date: _today,
    time: '12:42 PM',
    timestamp: '${_today}T12:42:00',
    source: MealSource.appPhoto,
    imageHash: 'h7',
    analysis: analysis);

PhotoOutcome _savedAs(Meal m, {int? mealId}) => PhotoOutcome(
    PhotoOutcomeKind.saved, 'Meal logged: logged',
    detail: 'logged',
    mealName: '${m.analysis['meal_description']}',
    kcal: '${m.analysis['total_calories']}',
    mealId: mealId ?? m.id,
    mealDate: m.date);

/// The DAO with the read-back of a saved meal in the test's hands.
class _Dao extends FakeDao {
  /// Awaited before [mealSnapshot] reads the row.
  Future<void> Function()? beforeRead;

  /// Awaited after it has read the row, before it answers.
  Future<void> Function()? beforeAnswer;
  bool failReads = false;

  @override
  Future<MealSnapshot?> mealSnapshot(int mealId) async {
    if (beforeRead != null) await beforeRead!();
    if (failReads) throw StateError('disk');
    final read = await super.mealSnapshot(mealId);
    if (beforeAnswer != null) await beforeAnswer!();
    return read;
  }
}

/// Every meal the app shell was asked for.
class _Reveals extends MealReveals {
  final List<MealReveal> asked = [];

  @override
  void request(MealReveal reveal) {
    asked.add(reveal);
    super.request(reveal);
  }
}

/// A photo library picture of one photo, picked and logged as [meal].
class _World {
  _World(
      {Meal? meal,
      PhotoOutcome? outcome,
      IntakePhoto? photo,
      PhotoLibrary? library,
      Stream<Uri>? setupLinks})
      : meal = meal ?? _meal() {
    picker.photos = [
      photo ??
          IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0', 'a0.jpg',
              capturedAt: DateTime.now())
    ];
    services = makeServices(
      dao: dao,
      picker: picker,
      thumbs: thumbs,
      photoLibrary: library,
      mealReveals: reveals,
      mealInUse: inUse,
      setupLinks: setupLinks,
      processPhoto: (p) async {
        processed.add(p);
        await holdAnalysis?.future;
        dao.seed(this.meal);
        signalMealsChanged();
        return outcome ?? _savedAs(this.meal);
      },
      announceOutcome: said.add,
    );
  }

  final Meal meal;
  final dao = _Dao();
  final picker = FakePicker();
  final reveals = _Reveals();
  final inUse = MealInUseRegistry();
  late final thumbs = _Thumbs(dao, []);
  final processed = <IntakePhoto>[];
  final said = <PhotoOutcome>[];
  Completer<void>? holdAnalysis;
  late final UiServices services;
}

/// Notes the meals whose stored picture was asked for, and those whose
/// cached one was dropped.
class _Thumbs extends MealThumbResolver {
  _Thumbs(FakeDao dao, this.asked) : super(dao: dao);
  final List<int> asked;
  final List<int> dropped = [];

  /// Each read of a meal's photo itself, answered with [view].
  final List<int> viewed = [];
  Uint8List? view;

  @override
  Future<Uint8List?> viewFor(Meal meal) async {
    viewed.add(meal.id);
    return view;
  }

  @override
  void evict(int mealId) {
    dropped.add(mealId);
    super.evict(mealId);
  }

  @override
  Future<Uint8List?> thumbFor(Meal meal) {
    asked.add(meal.id);
    return super.thumbFor(meal);
  }
}

/// A photo library that has [copy] of every photo, and notes what it was
/// asked for.
class _Library implements PhotoLibrary {
  _Library(this.copy);
  final Uint8List copy;
  final List<(String, int)> asked = [];

  @override
  Future<Uint8List?> thumbnailByAssetId(String assetId,
      {int size = 160}) async {
    asked.add((assetId, size));
    return copy;
  }

  @override
  Future<bool> hasFullAccess() async => true;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Uint8List _jpeg(int width, int height) =>
    img.encodeJpg(img.Image(width: width, height: height));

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

final _sheet = find.byKey(const Key('mealResultSheet'));
final _done = find.byKey(const Key('mealResultDone'));
final _edit = find.byKey(const Key('mealResultEdit'));

NavigatorState _nav(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

/// The photo screen, over a screen that says 'home'.
Future<void> _open(
  WidgetTester tester,
  _World w, {
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  double scale = 1,
  Brightness brightness = Brightness.light,
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  await pumpApp(tester, const Scaffold(body: Center(child: Text('home'))),
      size: size,
      locale: locale,
      scale: scale,
      brightness: brightness,
      padding: padding);
  unawaited(_nav(tester).push(MaterialPageRoute<void>(
      builder: (_) => AddPhotoScreen(services: w.services))));
  await tester.pumpAndSettle();
}

/// [_open], then the photo is tapped and analyzed.
Future<void> _pick(
  WidgetTester tester,
  _World w, {
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  double scale = 1,
  Brightness brightness = Brightness.light,
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  await _open(tester, w,
      size: size,
      locale: locale,
      scale: scale,
      brightness: brightness,
      padding: padding);
  await tester.tap(find.byKey(const Key('recentPhoto0')));
  await tester.pumpAndSettle();
}

/// What a screen reader reads from [first] on, up to and with [to].
List<String> _spokenFrom(WidgetTester tester, String first,
    {required String to}) {
  final spoken = spokenLabels(tester);
  final a = spoken.indexOf(first), b = spoken.indexOf(to);
  expect(a >= 0 && b >= a, isTrue, reason: '$spoken');
  return spoken.sublist(a, b + 1);
}

/// What a screen reader is told without a stop at it: the live regions.
List<String> _saidByItself(WidgetTester tester) => [
      for (final node in spokenNodes(tester))
        if (node.getSemanticsData().flagsCollection.isLiveRegion) node.label,
    ];

Meal _ramen({String? date}) =>
    _meal(date: date, name: 'Ramen', foods: [foodItem('Ramen', 620)]);

void main() {
  setUpAll(loadIphoneFonts);

  testWidgets('a photo that was logged is answered with the meal: its name, '
      'its numbers and every food, and no dialog', (tester) async {
    final w = _World();
    await _pick(tester, w);

    expect(find.byType(AlertDialog), findsNothing);
    expect(_sheet, findsOneWidget);
    expect(find.text(_en.outcomeSaved), findsOneWidget);
    expect(find.text('Today 12:42 PM'), findsOneWidget);
    expect(find.text(_bowlName), findsOneWidget);
    expect(find.text('~552 kcal'), findsOneWidget);
    for (final macro in ['P: 38g', 'C: 52g', 'F: 18g']) {
      expect(find.text(macro), findsOneWidget);
    }
    // Each food, and the portion its stored name states under it.
    for (final (i, food, portion, kcal) in [
      (0, 'Grilled chicken breast', '~140 g', '~230 kcal'),
      (1, 'White rice', '~160 g', '~205 kcal'),
      (2, 'Fried egg', null, '~90 kcal'),
      (3, 'Stir-fried greens', '~60 g', '~27 kcal'),
    ]) {
      final row = find.byKey(Key('mealResultItem$i'));
      Finder text(String text) =>
          find.descendant(of: row, matching: find.text(text));
      expect(text(food), findsOneWidget);
      expect(text(kcal), findsOneWidget);
      expect(tester.getRect(text(kcal)).top, tester.getRect(text(food)).top);
      if (portion == null) continue;
      expect(tester.getRect(text(portion)).top,
          greaterThanOrEqualTo(tester.getRect(text(food)).bottom));
      expect(tester.getRect(text(portion)).left,
          tester.getRect(text(food)).left);
    }
    expect(find.byKey(const Key('mealResultItem4')), findsNothing);
    expect(_done, findsOneWidget);
    expect(_edit, findsOneWidget);
    expect(w.said, isEmpty, reason: 'the sheet is the answer: no snackbar');
  });

  group('every way out is the same: the photo screen closes too, and the '
      'app goes to the meal, once:', () {
    for (final (name, leave) in <(String, Future<void> Function(WidgetTester))>[
      ('Done', (t) => t.tap(_done)),
      (
        'a swipe down',
        (t) => t.flingFrom(t.getTopLeft(find.byType(BottomSheet)) +
                const Offset(195, 12), const Offset(0, 500), 1500)
      ),
      ('a tap outside', (t) => t.tapAt(const Offset(195, 10))),
      ("the system's Back", (t) => t.binding.handlePopRoute()),
      ('the back gesture of Android 14', predictiveBack),
    ]) {
      testWidgets(name, (tester) async {
        final w = _World(
            meal: _meal(foods: [_bowlFoods.first], name: 'Chicken'));
        // Tall enough for a strip above the sheet in any font.
        await _pick(tester, w, size: const Size(390, 1000));
        expect(_sheet, findsOneWidget);

        await leave(tester);
        await tester.pumpAndSettle();

        expect(_sheet, findsNothing);
        expect(find.byType(AddPhotoScreen), findsNothing);
        expect(find.text('home'), findsOneWidget);
        expect(w.reveals.asked, const [MealReveal(7)]);
        expect(w.dao.meals.single.analysis, w.meal.analysis,
            reason: 'saved before the sheet opened; leaving changes nothing');
        expect(w.said, isEmpty);
      },
          // In the test font the sheet is as high as the screen: there is no
          // outside.
          skip: name == 'a tap outside' && !haveIphoneFonts);
    }
  });

  testWidgets('Done twice in one frame closes the sheet and the photo screen, '
      'and nothing under them', (tester) async {
    final w = _World();
    await _pick(tester, w);
    // Not two taps: the navigator lets no second touch through before the
    // next frame. A screen reader's activation is no touch.
    final done = tester.widget<FilledButton>(_done).onPressed!;
    done();
    done();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(w.reveals.asked, const [MealReveal(7)]);
  });

  testWidgets('a card tapped meanwhile wins over the meal just logged',
      (tester) async {
    final w = _World();
    await _pick(tester, w);
    w.reveals.request(const MealReveal(3));
    await tester.tap(_done);
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(w.reveals.asked, const [MealReveal(3)]);
    expect(w.reveals.waiting, const MealReveal(3));
  });

  testWidgets('taken elsewhere while the sheet is open, the app is not '
      'brought back to the meal', (tester) async {
    final w = _World();
    await _pick(tester, w);
    expect(_sheet, findsOneWidget);
    _nav(tester).popUntil((route) => route.isFirst);
    await tester.pumpAndSettle();
    expect(find.text('home').hitTestable(), findsOneWidget);
    expect(find.byType(AddPhotoScreen), findsNothing);
    expect(w.reveals.asked, isEmpty);
  });

  testWidgets('without a shell to go to, Done still closes both',
      (tester) async {
    final w = _World();
    final bare = makeServices(
        dao: w.dao, picker: w.picker, processPhoto: w.services.processPhoto);
    await pumpApp(tester, const Scaffold(body: Text('home')));
    unawaited(_nav(tester).push(MaterialPageRoute<void>(
        builder: (_) => AddPhotoScreen(services: bare))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recentPhoto0')));
    await tester.pumpAndSettle();
    await tester.tap(_done);
    await tester.pumpAndSettle();
    expect(find.byType(AddPhotoScreen), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  group('Edit meal, over the sheet:', () {
    Future<_World> edit(WidgetTester tester) async {
      final w = _World();
      await _pick(tester, w);
      await tester.tap(_edit);
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsOneWidget);
      return w;
    }

    testWidgets('Back returns to the sheet', (tester) async {
      final w = await edit(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(_sheet, findsOneWidget);
      expect(find.text('~552 kcal'), findsOneWidget);
      expect(w.reveals.asked, isEmpty);
    });

    testWidgets('Back after a card of the editor wrote the meal: the sheet '
        'shows it as it is now', (tester) async {
      final w = await edit(tester);
      await w.dao.applyAssist(7,
          expectedRaw: w.dao.rawOf(w.dao.byId(7)), analysis: appliedBigMac());
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_sheet, findsOneWidget);
      expect(find.text('~590 kcal'), findsWidgets);
      expect(find.text('~552 kcal'), findsNothing);
    });

    testWidgets('Save closes the sheet and the photo screen, and goes to the '
        'meal', (tester) async {
      final w = await edit(tester);
      await tester.enterText(
          find.byKey(const Key('editorDescription')), 'Chicken bowl');
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pumpAndSettle();
      expect(w.dao.byId(7).analysis['meal_description'], 'Chicken bowl');
      expect(_sheet, findsNothing);
      expect(find.text('home'), findsOneWidget);
      expect(w.reveals.asked, const [MealReveal(7)]);
      expect(w.thumbs.dropped, [7],
          reason: 'as Today does after its editor: the picture may have gone');
    });

    testWidgets('Delete closes both too', (tester) async {
      final w = await edit(tester);
      await tester.ensureVisible(find.byKey(const Key('deleteMealButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deleteMealButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
      await tester.pumpAndSettle();
      expect(w.dao.meals, isEmpty);
      expect(_sheet, findsNothing);
      expect(find.text('home'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapped twice in one frame, it opens once', (tester) async {
      final w = _World();
      await _pick(tester, w);
      final edit = tester.widget<FilledButton>(_edit).onPressed!;
      edit();
      edit();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(_sheet, findsOneWidget);
    });

    testWidgets('Done in the same frame as Edit meal does not close the '
        'editor', (tester) async {
      final w = _World();
      await _pick(tester, w);
      final done = tester.widget<FilledButton>(_done).onPressed!;
      tester.widget<FilledButton>(_edit).onPressed!();
      done();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsOneWidget);
      expect(w.reveals.asked, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_sheet, findsOneWidget);
    });
  });

  testWidgets('a tap on a food opens Edit meal at that food, with the '
      "meal's photo beside the description", (tester) async {
    final w = _World();
    w.dao.thumbs[7] = _smallCopy;
    await _pick(tester, w);
    await tester.tap(find.byKey(const Key('mealResultItem1')));
    await tester.pumpAndSettle();
    final editor =
        tester.widget<MealEditorScreen>(find.byType(MealEditorScreen));
    expect(editor.openItem, 1);
    final portion = tester.widget<TextField>(find.byKey(const Key('itemPortion1')));
    expect(portion.controller!.text, '160');

    // Edit meal opens it at the top, where the photo is.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(_edit);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<MealEditorScreen>(find.byType(MealEditorScreen))
            .openItem,
        isNull);
    expect(find.byKey(const Key('editorPhoto')), findsOneWidget);
  });

  group('a tap on the photo shows it full screen:', () {
    Future<_World> open(WidgetTester tester, Uint8List picked,
        {Uint8List? small}) async {
      final w = _World(
          photo: IntakePhoto(picked, 'a0', 'a0.jpg',
              capturedAt: DateTime.now()));
      w.thumbs.view = Uint8List.fromList([4, 5, 6]);
      if (small != null) w.dao.thumbs[7] = small;
      await _pick(tester, w);
      return w;
    }

    final photo = find.byKey(const Key('mealResultPhoto'));

    testWidgets('a JPEG is the picked file itself', (tester) async {
      final w = await open(tester, _pickedJpeg);
      await tester.tap(photo);
      await tester.pumpAndSettle();
      final full =
          tester.widget<MealPhotoScreen>(find.byType(MealPhotoScreen));
      expect(await full.photo(), _pickedJpeg);
      expect(w.thumbs.viewed, isEmpty);
      await tester.tap(find.byKey(const Key('mealPhotoClose')));
      await tester.pumpAndSettle();
      expect(_sheet, findsOneWidget);
    });

    testWidgets("any other format is the library's copy: decoded whole, an "
        'iPhone original takes 190 MB', (tester) async {
      final w = await open(tester, Uint8List.fromList(List.filled(16, 3)),
          small: _smallCopy);
      await tester.tap(photo);
      await tester.pumpAndSettle();
      final full =
          tester.widget<MealPhotoScreen>(find.byType(MealPhotoScreen));
      expect(full.small, _smallCopy);
      expect(await full.photo(), w.thumbs.view);
      expect(w.thumbs.viewed, contains(7));
    });

    testWidgets('activated twice in one frame, it opens once', (tester) async {
      await open(tester, _pickedJpeg);
      final show = tester
          .widget<InkWell>(
              find.descendant(of: photo, matching: find.byType(InkWell)))
          .onTap!;
      show();
      show();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mealPhotoClose')));
      await tester.pumpAndSettle();
      expect(find.byType(MealPhotoScreen), findsNothing);
      expect(_sheet, findsOneWidget);
    });

    testWidgets('with no copy of it there is nothing to open, and no button',
        (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, Uint8List.fromList(List.filled(16, 3)));
      expect(find.byKey(const Key('pickedPhotoTile')), findsOneWidget);
      await tester.tap(photo, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(MealPhotoScreen), findsNothing);
      expect(find.bySemanticsLabel(_en.mealPhotoLabel), findsNothing);
      handle.dispose();
    });

    testWidgets('a screen reader hears it as a button, after the time',
        (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, _pickedJpeg);
      expect(_spokenFrom(tester, 'Meal logged', to: _bowlName),
          ['Meal logged', 'Today 12:42 PM', _en.mealPhotoLabel, _bowlName]);
      expect(
          tester
              .getSemantics(find.bySemanticsLabel(_en.mealPhotoLabel))
              .flagsCollection
              .isButton,
          isTrue);
      handle.dispose();
    });
  });

  group('a restaurant answer that lands while the sheet is open', () {
    testWidgets('is not turned away, and shows at once: the numbers and the '
        'chip', (tester) async {
      final w = _World(meal: _mcdonalds(bigMacAnalysis()));
      await _pick(tester, w);
      expect(find.text('~540 kcal'), findsNWidgets(2));
      expect(find.byKey(const Key('assistChip')), findsNothing);
      expect(w.inUse.isInUse(7), isFalse,
          reason: 'MealAssist drops the answer for a meal in use, for good');

      // As MealAssist writes it, then tells the screens.
      expect(
          await w.dao.applyAssist(7,
              expectedRaw: w.dao.rawOf(w.dao.byId(7)),
              analysis: appliedBigMac()),
          isTrue);
      signalMealsChanged();
      await tester.pumpAndSettle();

      expect(find.text('~590 kcal'), findsNWidgets(2),
          reason: 'the total and its one food');
      expect(find.text('~540 kcal'), findsNothing);
      expect(
          find.descendant(
              of: find.byKey(const Key('assistChip')),
              matching: find.textContaining("McDonald's numbers used for 1")),
          findsOneWidget);
      expect(w.inUse.isInUse(7), isFalse);
    });

    testWidgets("written after the meal was read for the sheet and before it "
        'could listen, shows as well', (tester) async {
      final w = _World(meal: _mcdonalds(bigMacAnalysis()));
      await _open(tester, w);
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      // The frame that opens the sheet has not been drawn: nobody listens.
      while (w.dao.snapshotReads.isEmpty) {
        await tester.idle();
        await tester.pump();
      }
      await w.dao.applyAssist(7,
          expectedRaw: w.dao.rawOf(w.dao.byId(7)), analysis: appliedBigMac());
      await tester.pumpAndSettle();
      expect(find.text('~590 kcal'), findsNWidgets(2));
    });

    testWidgets('an older read that answers last does not bring the old '
        'numbers back', (tester) async {
      final w = _World(meal: _mcdonalds(bigMacAnalysis()));
      await _pick(tester, w);
      final slow = Completer<void>();
      w.dao.beforeAnswer = () => slow.future;
      signalMealsChanged();
      await tester.pump(); // read, and not answered yet
      w.dao.beforeAnswer = null;
      await w.dao.applyAssist(7,
          expectedRaw: w.dao.rawOf(w.dao.byId(7)), analysis: appliedBigMac());
      signalMealsChanged();
      await tester.pumpAndSettle();
      expect(find.text('~590 kcal'), findsNWidgets(2));
      slow.complete();
      await tester.pumpAndSettle();
      expect(find.text('~590 kcal'), findsNWidgets(2));
      expect(find.text('~540 kcal'), findsNothing);
    });

    testWidgets('as a suggestion "to review" opens the editor when tapped',
        (tester) async {
      final w = _World(meal: _mcdonalds(suggestedBigMac()));
      await _pick(tester, w);
      final chip = find.textContaining('tap to review');
      expect(chip, findsOneWidget);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsOneWidget);
    });
  });

  group('the old dialog, when there is no meal to show:', () {
    Future<void> expectDialog(WidgetTester tester, _World w) async {
      expect(_sheet, findsNothing);
      expect(
          find.descendant(
              of: find.byType(AlertDialog), matching: find.text('Meal logged')),
          findsOneWidget);
      await tester.tap(find.text(_en.okButton));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(w.said, isEmpty);
    }

    testWidgets('the answer names none', (tester) async {
      final w = _World(
          outcome: const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'));
      await _pick(tester, w);
      await expectDialog(tester, w);
    });

    testWidgets('it is gone already', (tester) async {
      final w = _World(outcome: _savedAs(_meal(), mealId: 99));
      await _pick(tester, w);
      await expectDialog(tester, w);
    });

    testWidgets('it cannot be read, and is not of today: the dialog names '
        'its day', (tester) async {
      final w = _World(meal: _meal(date: _yesterday));
      w.dao.failReads = true;
      await _pick(tester, w);
      final day = friendlyHistoryDay(_yesterday,
          localeName: 'en',
          pattern: _en.historyDayPattern,
          todayLabel: _en.tabToday);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Meal logged for $day: $_bowlName — ~552 kcal'),
          findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(AddPhotoScreen), findsNothing);
    });

    testWidgets('it cannot be read', (tester) async {
      final w = _World();
      w.dao.failReads = true;
      await _pick(tester, w);
      await expectDialog(tester, w);
    });

    testWidgets('OK twice in one frame closes it and the photo screen, and '
        'nothing under them', (tester) async {
      final w = _World();
      w.dao.failReads = true;
      await _pick(tester, w);
      final ok = tester
          .widget<TextButton>(find.widgetWithText(TextButton, _en.okButton))
          .onPressed!;
      ok();
      ok();
      await tester.pumpAndSettle();
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('OK when the photo screen has just gone from under it closes '
        'the dialog alone', (tester) async {
      final w = _World();
      w.dao.failReads = true;
      await _pick(tester, w);
      final ok = tester
          .widget<TextButton>(find.widgetWithText(TextButton, _en.okButton))
          .onPressed!;
      _nav(tester).removeRoute(
          ModalRoute.of(tester.element(find.byType(AddPhotoScreen)))!);
      ok();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('home').hitTestable(), findsOneWidget);
    });
  });

  group('a question that came up over the photo screen meanwhile stays for '
      'its answer:', () {
    final exits = <String, (PhotoOutcome?, Future<void> Function(WidgetTester))>{
      'Done': (null, (tester) => tester.tap(_done)),
      'OK on the old dialog': (
        const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'),
        (tester) => tester.tap(find.text(_en.okButton)),
      ),
      'OK on "Leftovers deducted"': (
        const PhotoOutcome(PhotoOutcomeKind.leftoverApplied, 'cut',
            detail: 'cut', mealId: 7),
        (tester) => tester.tap(find.text(_en.okButton)),
      ),
      'the meal logged by hand': (
        const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food'),
        (tester) async {
          await tester.tap(find.byKey(const Key('logManuallyButton')));
          await tester.pumpAndSettle();
          expect(find.byType(MealEditorScreen), findsOneWidget);
          // As its Save does.
          _nav(tester).pop(true);
        },
      ),
    };
    for (final MapEntry(key: name, value: (outcome, leave)) in exits.entries) {
      testWidgets(name, (tester) async {
        final w = _World(outcome: outcome)..holdAnalysis = Completer();
        await _open(tester, w);
        await tester.tap(find.byKey(const Key('recentPhoto0')));
        await tester.pump();
        final answers = <bool?>[];
        unawaited(showDialog<bool>(
                context: tester.element(find.byType(AddPhotoScreen)),
                builder: (_) =>
                    const AlertDialog(title: Text('Use this server?')))
            .then(answers.add));
        await tester.pump();
        w.holdAnalysis!.complete();
        await tester.pumpAndSettle();
        await leave(tester);
        await tester.pumpAndSettle();

        expect(find.byType(AddPhotoScreen, skipOffstage: false), findsNothing);
        expect(find.text('Use this server?').hitTestable(), findsOneWidget);
        expect(answers, isEmpty);
        _nav(tester).pop(true);
        await tester.pumpAndSettle();
        expect(answers, [true]);
        expect(find.text('home').hitTestable(), findsOneWidget);
      });
    }
  });

  testWidgets('leaving while the meal is read back: one line on the snackbar, '
      'no sheet over the screen below', (tester) async {
    final w = _World();
    final read = Completer<void>();
    w.dao.beforeRead = () => read.future;
    await _open(tester, w);
    await tester.tap(find.byKey(const Key('recentPhoto0')));
    await tester.pump();
    await tester.pump();
    expect(w.said, isEmpty);
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    read.complete();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(_sheet, findsNothing);
    expect(w.said.single.mealId, 7);
    expect(w.reveals.asked, isEmpty, reason: 'they are somewhere else by now');
  });

  testWidgets('a photo too old for its own day: the sheet says when it was '
      'taken, in view without a scroll, however many foods it lists',
      (tester) async {
    final bytes = Uint8List.fromList(List.filled(16, 3));
    final taken = DateTime.now().subtract(const Duration(days: 60));
    final w = _World(
        meal: _meal(foods: [
      for (var i = 0; i < 8; i++) foodItem('Food number $i (~100 g)', 100)
    ]));
    await pumpApp(tester, const Scaffold(body: Text('home')));
    unawaited(_nav(tester).push(MaterialPageRoute<void>(
        builder: (_) => AddPhotoScreen(
            services: w.services,
            systemPicker: _SystemPicker(IntakePhoto(bytes, '', 'lunch.jpg',
                deliberate: true,
                capture: captureMetaFor(bytes, 'lunch.jpg',
                    createDate: taken)))))));
    await tester.pumpAndSettle();
    expect(_sheet, findsOneWidget);
    expect(
        find.descendant(
            of: _sheet,
            matching: find.textContaining('more than 45 days ago, so its meal '
                'was logged for today')),
        findsOneWidget);
    expect(find.textContaining(', ${taken.year}'), findsOneWidget,
        reason: 'the day it was taken, with its year');
    final note = tester.getRect(find.byKey(const Key('mealResultNote')));
    final numbers = tester.getRect(find.byKey(const Key('mealResultCard')));
    expect(note.top, greaterThan(numbers.bottom));
    expect(note.bottom, lessThan(tester.getRect(_edit).top));
  });

  group('the meal deleted elsewhere', () {
    testWidgets('while the sheet is open: it closes, and the photo screen '
        'with it', (tester) async {
      final w = _World();
      await _pick(tester, w);
      await w.dao.deleteMeal(7);
      signalMealsChanged();
      await tester.pumpAndSettle();
      expect(_sheet, findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('while something is open over the sheet: that stays, and the '
        'sheet goes when it is back on top', (tester) async {
      final w = _World();
      await _pick(tester, w);
      unawaited(showDialog<void>(
          context: tester.element(_done),
          builder: (_) => const AlertDialog(content: Text('a question'))));
      await tester.pumpAndSettle();
      await w.dao.deleteMeal(7);
      signalMealsChanged();
      await tester.pumpAndSettle();
      expect(find.text('a question'), findsOneWidget);
      _nav(tester).pop();
      await tester.pumpAndSettle();
      expect(_sheet, findsNothing);
      expect(find.text('home'), findsOneWidget);
    });
  });

  testWidgets('a meal read that fails later leaves the sheet as it is',
      (tester) async {
    final w = _World();
    await _pick(tester, w);
    w.dao.failReads = true;
    signalMealsChanged();
    await tester.pumpAndSettle();
    expect(find.text('~552 kcal'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a meal with no foods has no Items; one with no total shows '
      '"~? kcal", as its card does', (tester) async {
    final w = _World(
        meal: Meal(
            id: 7,
            date: _today,
            time: '12:42 PM',
            timestamp: '${_today}T12:42:00',
            source: MealSource.appPhoto,
            imageHash: 'h7',
            analysis: const {'is_food': true, 'meal_description': 'Soup'}));
    await _pick(tester, w);
    expect(find.text('Soup'), findsOneWidget);
    expect(find.text('~? kcal'), findsOneWidget);
    expect(find.text(_en.editorItemsHeader), findsNothing);
    expect(find.byKey(const Key('mealResultItem0')), findsNothing);
  });

  group('the photo on the sheet', () {
    final photo = find.byKey(const Key('mealResultPhoto'));
    final large = find.descendant(
        of: photo, matching: find.byKey(const Key('pickedPhotoLarge')));

    testWidgets("one tapped in the grid: the library's copy of it, asked for "
        'by its id', (tester) async {
      final library = _Library(_jpeg(1200, 900));
      await _pick(tester, _World(library: library));
      expect(await waitForPicture(tester, large), const Size(1200, 900));
      expect(library.asked.last, ('a0', kPickedPhotoPx));
    });

    testWidgets("one from Android's system picker, which has no id: its own "
        'bytes, never at full size', (tester) async {
      final w = _World();
      await pumpApp(tester, const Scaffold(body: Text('home')));
      unawaited(_nav(tester).push(MaterialPageRoute<void>(
          builder: (_) => AddPhotoScreen(
              services: w.services,
              systemPicker: _SystemPicker(
                  IntakePhoto(_jpeg(2400, 1800), '', 'lunch.jpg',
                      deliberate: true))))));
      await tester.pumpAndSettle();
      expect(_sheet, findsOneWidget);
      expect(await waitForPicture(tester, large), const Size(1200, 900));
    });

    testWidgets('a fifth of the screen, between 120 and 180, and 120 '
        'where the text needs the room', (tester) async {
      for (final (size, scale, height) in const [
        (Size(390, 844), 1.0, 844 * 0.2),
        (Size(820, 1180), 1.0, 180.0),
        (Size(844, 390), 1.0, 120.0),
        (Size(390, 844), 2.0, 120.0),
      ]) {
        await _pick(tester, _World(), size: size, scale: scale);
        expect(tester.getSize(photo).height, moreOrLessEquals(height),
            reason: '$size at ${scale}x');
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    });
  });

  testWidgets("the sheet stays clear of the clock and of the home bar",
      (tester) async {
    await _pick(
        tester,
        _World(
            meal: _meal(foods: [
          for (var i = 0; i < 20; i++) foodItem('Food number $i', 100)
        ])),
        padding: const EdgeInsets.only(top: 59, bottom: 34));
    expect(tester.getRect(find.byType(BottomSheet)).top, 59,
        reason: 'as tall as it may be, with this many foods');
    expect(tester.getRect(_done).bottom, lessThanOrEqualTo(844 - 34));
  });

  testWidgets("a food's calories are printed as the meal's are: whole, with "
      'a separator', (tester) async {
    Future<void> show(num kcal, String text) async {
      await _pick(
          tester, _World(meal: _meal(foods: [foodItem('Roast duck', kcal)])));
      expect(find.text(text), findsNWidgets(2),
          reason: 'the total and the row under it');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }

    await show(1200, '~1,200 kcal');
    await show(187.5, '~188 kcal');
  });

  group('the buttons stay in view, whatever is above them:', () {
    /// Both buttons whole on the screen, now, and the sheet under the top.
    void expectButtonsInView(WidgetTester tester, Size size,
        {bool large = false}) {
      for (final button in [if (!large) _edit, _done]) {
        final at = tester.getRect(button);
        expect(at.left, greaterThanOrEqualTo(0));
        expect(at.right, lessThanOrEqualTo(size.width));
        expect(at.top, greaterThanOrEqualTo(0));
        expect(at.bottom, lessThanOrEqualTo(size.height));
        expect(button.hitTestable(), findsOneWidget);
      }
    }

    /// No word of either button is cut or drawn past its edge.
    void expectLabelsWhole(WidgetTester tester) {
      for (final button in [_edit, _done]) {
        final label = find.descendant(
            of: button, matching: find.byType(RichText));
        final text = tester.renderObject<RenderParagraph>(label);
        expect(text.didExceedMaxLines, isFalse);
        final inside = tester.getRect(button);
        final at = tester.getRect(label);
        expect(at.left, greaterThanOrEqualTo(inside.left));
        expect(at.right, lessThanOrEqualTo(inside.right));
        expect(at.top, greaterThanOrEqualTo(inside.top));
        expect(at.bottom, lessThanOrEqualTo(inside.bottom));
      }
    }

    final eight = [
      for (final f in [..._bowlFoods, ..._bowlFoods])
        {...f, 'name': 'Another ${f['name']}'},
    ];

    testWidgets('eight foods on a 390 x 844 phone', (tester) async {
      const size = Size(390, 844);
      final w = _World(meal: _meal(foods: eight));
      await _pick(tester, w, size: size);
      expectButtonsInView(tester, size);
      // The last food scrolls clear of them.
      final last = find.byKey(const Key('mealResultItem7'));
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      expect(tester.getRect(last).bottom,
          lessThanOrEqualTo(tester.getRect(_done).top));
      expectButtonsInView(tester, size);
      expect(tester.takeException(), isNull);
    });

    double labelHeight(WidgetTester tester, Finder button) => tester
        .getSize(find.descendant(of: button, matching: find.byType(RichText)))
        .height;

    for (final locale in const [Locale('en'), Locale('zh')]) {
      // 1.5: the largest at which the two still stand side by side.
      for (final scale in [1.0, 1.35, 1.5, 53 / 17]) {
        testWidgets('320 x 568, ${locale.languageCode}, '
            '${scale.toStringAsFixed(2)}x', (tester) async {
          const size = Size(320, 568);
          final w = _World(
              meal: locale.languageCode == 'en'
                  ? _meal(foods: eight)
                  : _meal(name: '鸡肉饭配煎蛋和炒青菜', foods: [
                      foodItem('香煎鸡胸肉（约 140 克）', 1230),
                      foodItem('白米饭（约 160 克）', 205),
                      foodItem('清炒时蔬', 90),
                    ]));
          await _pick(tester, w, size: size, locale: locale, scale: scale);
          expect(tester.takeException(), isNull);
          expectButtonsInView(tester, size, large: scale > 1.5);
          expectLabelsWhole(tester);
          final edit = tester.getRect(_edit), done = tester.getRect(_done);
          if (scale > 1.5) {
            // Edit meal is the end of the page: over Done it took the room
            // the meal needs.
            expect(
                tester.getRect(find.byKey(const Key('mealResultName'))).top,
                lessThan(done.top),
                reason: 'the meal is on the screen as the sheet opens');
          } else {
            expect(edit.right, lessThan(done.left), reason: 'side by side');
            // As tall as each other, also where Edit meal takes two lines
            // beside a one-line Done: in Chinese at 1.5x, and at any size
            // in a wider font than the iPhone's.
            expect(edit.top, done.top);
            expect(edit.bottom, done.bottom);
            if (haveIphoneFonts && scale < 1.5) {
              expect(labelHeight(tester, _edit), labelHeight(tester, _done),
                  reason: 'one line each');
            }
          }

          // All of it can be reached above them, the last food too.
          final last = find.byKey(Key(locale.languageCode == 'en'
              ? 'mealResultItem7'
              : 'mealResultItem2'));
          await tester.dragUntilVisible(last,
              find.descendant(
                  of: _sheet, matching: find.byType(SingleChildScrollView)),
              const Offset(0, -60));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.tap(_done);
          await tester.pumpAndSettle();
          expect(find.text('home'), findsOneWidget);
        }, skip: !haveIphoneFonts && scale > 1.5);
      }
    }

    testWidgets('a long name is shown to its end on a 320 pt phone, and its '
        'calories stay beside it', (tester) async {
      const long = 'Slow-roasted free-range chicken thigh with rosemary, '
          'garlic and lemon, skin on';
      final w = _World(
          meal: _meal(
              name: long,
              foods: [foodItem('$long (~180 g, 1.5 pieces)', 415)]));
      await _pick(tester, w, size: const Size(320, 568));
      for (final name in [
        find.byKey(const Key('mealResultName')),
        find.descendant(
            of: find.byKey(const Key('mealResultItem0')),
            matching: find.text(long)),
      ]) {
        final text = tester.renderObject<RenderParagraph>(
            find.descendant(of: name, matching: find.byType(RichText)));
        expect(text.didExceedMaxLines, isFalse);
        expect(text.size.height, greaterThan(40), reason: 'it wraps');
      }
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the total is the largest number, beside the meal\'s name; '
      'over 1,000 it takes no more room', (tester) async {
    final total = find.byKey(const Key('mealResultTotal'));
    final name = find.byKey(const Key('mealResultName'));
    double? nameWidth;
    for (final (kcal, text) in [(700, '~700 kcal'), (1050, '~1,050 kcal')]) {
      await _pick(
          tester,
          _World(
              meal: _meal(foods: [
            foodItem('Roast duck', kcal - 100),
            foodItem('Rice', 100),
          ])));
      expect(find.text(text), findsOneWidget);
      expect(tester.widget<Text>(total).style!.fontSize,
          greaterThan(Theme.of(tester.element(total))
              .textTheme
              .bodyLarge!
              .fontSize!));
      expect(tester.getRect(total).left,
          greaterThan(tester.getRect(name).right));
      nameWidth ??= tester.getSize(name).width;
      expect(tester.getSize(name).width,
          moreOrLessEquals(nameWidth, epsilon: 1));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  }, skip: !haveIphoneFonts);

  for (final size in [const Size(375, 667), const Size(320, 568)]) {
    testWidgets('at the largest text the calories are in view under a long '
        'name too (${size.width.round()} pt)', (tester) async {
      await _pick(
          tester,
          _World(
              meal: _meal(
                  name: 'Stir-fried pork with peppers, steamed rice and a '
                      'cucumber salad with peanuts',
                  foods: [foodItem('Stir-fried pork with peppers', 700)])),
          size: size,
          scale: 53 / 17);
      expect(tester.takeException(), isNull);
      expect(
          tester.getRect(find.byKey(const Key('mealResultTotal'))).bottom,
          lessThan(tester.getRect(_done).top));
    }, skip: !haveIphoneFonts);
  }

  testWidgets('at the largest text the sheet opens on the meal: its name and '
      'its calories, with Done in view and Edit meal at the end',
      (tester) async {
    await _pick(tester, _World(),
        size: const Size(375, 667), scale: 53 / 17);
    expect(tester.takeException(), isNull);
    final done = tester.getRect(_done);
    expect(tester.getRect(find.byKey(const Key('mealResultTotal'))).top,
        lessThan(done.top));
    expect(tester.getRect(find.byKey(const Key('mealResultPhoto'))).top,
        greaterThan(tester
            .getRect(find.byKey(const Key('mealResultTotal')))
            .bottom));
    await tester.ensureVisible(_edit);
    await tester.pumpAndSettle();
    await tester.tap(_edit);
    await tester.pumpAndSettle();
    expect(find.byType(MealEditorScreen), findsOneWidget);
  }, skip: !haveIphoneFonts);

  testWidgets("a food's calories stand beside its name, and under it at the "
      'large text sizes', (tester) async {
    for (final (scale, below) in [(1.0, false), (2.0, true)]) {
      await _pick(tester, _World(meal: _meal(foods: [_bowlFoods.first])),
          scale: scale);
      final row = find.byKey(const Key('mealResultItem0'));
      Rect of(String text) => tester.getRect(
          find.descendant(of: row, matching: find.text(text)));
      final name = of('Grilled chicken breast');
      final kcal = of('~230 kcal');
      if (below) {
        expect(kcal.top, greaterThanOrEqualTo(name.bottom));
        expect(kcal.left, name.left);
      } else {
        expect(kcal.top, name.top);
        expect(kcal.left, greaterThanOrEqualTo(name.right));
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  group('for a screen reader', () {
    testWidgets('it reads in order: what happened, when, the meal, each food '
        'as one stop, the Quick check, the note, then the two buttons',
        (tester) async {
      final handle = tester.ensureSemantics();
      final w = _World();
      // Tall enough for all of it in any font: a food scrolled out of view
      // is not among the stops.
      await _pick(tester, w, size: const Size(390, 1600));
      // The first stop is the handle: it says how to close the sheet.
      expect(_spokenFrom(tester, 'Dismiss', to: 'Done'), [
        'Dismiss',
        'Meal logged',
        'Today 12:42 PM',
        _bowlName,
        '~552 kcal',
        'Protein 38 g',
        'Carbs 52 g',
        'Fat 18 g',
        'Items',
        'Grilled chicken breast | ~140 g | ~230 kcal',
        'White rice | ~160 g | ~205 kcal',
        'Fried egg | ~90 kcal',
        'Stir-fried greens | ~60 g | ~27 kcal',
        _en.mealCheckTitle,
        _en.mealCheckHint,
        'I ate',
        for (final share in ['a quarter', 'a third', 'half', 'three quarters', 'all'])
          'I ate, $share',
        'Correct with a note',
        'Edit meal',
        'Done',
      ]);
      expect(
          tester
              .getSemantics(find.text('Meal logged'))
              .flagsCollection
              .isHeader,
          isTrue);
      handle.dispose();
    });

    testWidgets('in Chinese', (tester) async {
      final handle = tester.ensureSemantics();
      final w = _World(
          meal: _meal(
              name: '鸡肉饭', foods: [foodItem('香煎鸡胸肉（约 140 克）', 230)]));
      await _pick(tester, w, locale: const Locale('zh'));
      expect(_spokenFrom(tester, '关闭', to: _zh.resultDone), [
        '关闭',
        '已记录一餐',
        '今天 12:42',
        '鸡肉饭',
        '~230 千卡',
        '蛋白质 10 g',
        '碳水 50 g',
        '脂肪 6 g',
        '食物',
        '香煎鸡胸肉 | 约 140 克 | ~230 千卡',
        _zh.mealCheckTitle,
        _zh.mealCheckHint,
        '我吃了',
        for (final share in ['四分之一', '三分之一', '一半', '四分之三', '全部']) '我吃了，$share',
        '用一句话修正',
        '编辑这一餐',
        '完成',
      ]);
      handle.dispose();
    });

    group('says by itself what was logged:', () {
      for (final (locale, line) in const [
        (Locale('en'), 'Meal logged: Ramen — ~620 kcal'),
        (Locale('zh'), '已记录：Ramen —— 约 620 千卡'),
      ]) {
        testWidgets('which meal and how many calories, once, a second after '
            'the sheet opened, in ${locale.languageCode}', (tester) async {
          final handle = tester.ensureSemantics();
          await _pick(tester, _World(meal: _ramen()), locale: locale);
          expect(_saidByItself(tester), isEmpty,
              reason: 'the screen changing would cut it off');

          await tester.pump(const Duration(seconds: 1));
          expect(_saidByItself(tester), [line]);
          expect(
              spokenNodes(tester)
                  .singleWhere((n) => n.label == line)
                  .getSemanticsData()
                  .flagsCollection
                  .isAccessibilityFocusBlocked,
              isTrue,
              reason: 'no stop between the ones the sheet shows');

          await tester.pump(const Duration(seconds: 10));
          expect(_saidByItself(tester), isEmpty);
          await tester.pump(const Duration(minutes: 1));
          expect(_saidByItself(tester), isEmpty, reason: 'once');
          handle.dispose();
        });
      }

      testWidgets('with its day, when that is not today', (tester) async {
        final handle = tester.ensureSemantics();
        await _pick(tester, _World(meal: _ramen(date: _yesterday)));
        await tester.pump(const Duration(seconds: 1));
        final day = friendlyHistoryDay(_yesterday,
            localeName: 'en',
            pattern: _en.historyDayPattern,
            todayLabel: _en.tabToday);
        expect(_saidByItself(tester),
            ['Meal logged for $day: Ramen — ~620 kcal']);
        handle.dispose();
      });

      testWidgets('the numbers of the moment it speaks; what a restaurant '
          'adds later is not said over it', (tester) async {
        final handle = tester.ensureSemantics();
        final w = _World(meal: _ramen());
        await _pick(tester, w);
        Future<void> becomes(num kcal) async {
          final meal = w.dao.byId(7);
          await w.dao.applyAssist(7,
              expectedRaw: w.dao.rawOf(meal),
              analysis: {...meal.analysis, 'total_calories': kcal});
          signalMealsChanged();
          await tester.pump();
          await tester.pump();
          expect(find.text('~$kcal kcal'), findsWidgets);
        }

        await becomes(700);
        await tester.pump(const Duration(seconds: 1));
        const line = 'Meal logged: Ramen — ~700 kcal';
        expect(_saidByItself(tester), [line]);
        await becomes(810);
        expect(_saidByItself(tester), [line]);
        handle.dispose();
      });

      for (final (name, leave) in [
        ('Done', _done),
        ('Edit meal', _edit),
      ]) {
        testWidgets('not once $name was tapped: not over the next screen, '
            'and not on the way back', (tester) async {
          final handle = tester.ensureSemantics();
          await _pick(tester, _World(meal: _ramen()));
          await tester.tap(leave);
          for (var t = 0; t < 30; t++) {
            await tester.pump(const Duration(milliseconds: 100));
            expect(_saidByItself(tester), isEmpty);
          }
          if (leave == _edit) {
            await tester.pageBack();
            for (var t = 0; t < 30; t++) {
              await tester.pump(const Duration(milliseconds: 100));
              expect(_saidByItself(tester), isEmpty);
            }
            expect(_sheet, findsOneWidget);
          }
          handle.dispose();
        });
      }

      testWidgets('nothing on a sheet with a title of its own: no meal was '
          'just logged', (tester) async {
        final handle = tester.ensureSemantics();
        final dao = _Dao()..seed(_ramen());
        await pumpApp(
            tester, const Scaffold(body: Center(child: Text('home'))));
        final stored = await dao.mealSnapshot(7);
        unawaited(showMealResultSheet(tester.element(find.text('home')),
            services: makeServices(dao: dao),
            stored: stored!,
            title: _en.outcomeAlreadyTracked));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        expect(_saidByItself(tester), isEmpty);
        handle.dispose();
      });
    });

    testWidgets('a restaurant\'s chip is a button, as its "tap to review" '
        'says', (tester) async {
      final handle = tester.ensureSemantics();
      await _pick(tester, _World(meal: _mcdonalds(suggestedBigMac())));
      final chip =
          tester.getSemantics(find.byKey(const Key('mealResultReview')));
      expect(chip, isSemantics(isButton: true, hasTapAction: true));
      expect(chip.label, contains('tap to review'));
      handle.dispose();
    });

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets('the targets are large enough and named, light and dark, '
          'on ${platform.name}', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final handle = tester.ensureSemantics();
        try {
          for (final brightness in Brightness.values) {
            // With the restaurant chip, whose tap is the smallest thing here.
            final w = _World(meal: _mcdonalds(suggestedBigMac()));
            await _pick(tester, w, brightness: brightness);
            expect(_sheet, findsOneWidget);
            await expectLater(
                tester,
                meetsGuideline(platform == TargetPlatform.iOS
                    ? iOSTapTargetGuideline
                    : androidTapTargetGuideline));
            await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
            await tester.pumpWidget(const SizedBox());
            await tester.pumpAndSettle();
            // Without the chip: the guideline takes the outline round its
            // small text for the text. On a screen that shows all of the
            // sheet, or it takes the buttons' edge over a line for the line.
            await _pick(tester, _World(),
                brightness: brightness, size: const Size(390, 1200));
            await expectLater(tester, meetsGuideline(textContrastGuideline));
            await tester.pumpWidget(const SizedBox());
            await tester.pumpAndSettle();
          }
        } finally {
          handle.dispose();
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  });

  testWidgets('dark: the cells are the in-sheet grey, on the sheet',
      (tester) async {
    await _pick(tester, _World(), brightness: Brightness.dark);
    final cell = tester.widget<Material>(find
        .descendant(
            of: find.byKey(const Key('mealResultCard')),
            matching: find.byType(Material))
        .first);
    expect(cell.color, const Color(0xFF2C2C2E));
  });

  group('the slot for one more question', () {
    /// The sheet on [meal] over 'home', with [slot].
    Future<_Dao> open(WidgetTester tester, MealResultSlot slot,
        {Meal? meal}) async {
      final dao = _Dao()..seed(meal ?? _meal());
      await pumpApp(tester, const Scaffold(body: Center(child: Text('home'))));
      final stored = await dao.mealSnapshot(7);
      unawaited(showMealResultSheet(tester.element(find.text('home')),
          services: makeServices(dao: dao),
          stored: stored!,
          accuracySlot: slot));
      await tester.pumpAndSettle();
      return dao;
    }

    final slotKey = find.byKey(const Key('mealResultAccuracySlot'));
    double sheetTop(WidgetTester tester) =>
        tester.getRect(find.byType(BottomSheet)).top;

    testWidgets('with nothing to ask it draws nothing, not a gap',
        (tester) async {
      await open(tester, (_, _) => null);
      expect(slotKey, findsNothing);
      final top = sheetTop(tester);
      // The same sheet with no slot at all is as tall.
      _nav(tester).pop();
      await tester.pumpAndSettle();
      final dao = _Dao()..seed(_meal());
      final stored = await dao.mealSnapshot(7);
      unawaited(showMealResultSheet(tester.element(find.text('home')),
          services: makeServices(dao: dao),
          stored: stored!,
          accuracySlot: null));
      await tester.pumpAndSettle();
      expect(sheetTop(tester), top);
    });

    testWidgets('it stands between the foods and the buttons, in the '
        "sheet's colours, and Done never waits for it", (tester) async {
      Color? cell;
      MealSnapshot? given;
      final dao = await open(tester, (context, args) {
        cell = Theme.of(context).extension<AppColors>()!.cell;
        given = args.shown;
        return const SizedBox(height: 60, child: Text('how much rice?'));
      }, meal: _meal(foods: [_bowlFoods.first]));
      expect(cell, AppColors.light.inSheet().cell);
      expect(given!.rawAnalysis, dao.rawOf(dao.byId(7)));
      final slot = tester.getRect(slotKey);
      final food = tester.getRect(find.byKey(const Key('mealResultItem0')));
      expect(slot.top, greaterThanOrEqualTo(food.bottom));
      expect(slot.bottom, lessThanOrEqualTo(tester.getRect(_edit).top));
      expect(
          find.descendant(of: slotKey, matching: find.text('how much rice?')),
          findsOneWidget);
      await tester.tap(_done);
      await tester.pumpAndSettle();
      expect(_sheet, findsNothing);
    });

    testWidgets('an answer is written, told to every screen, and shown',
        (tester) async {
      late MealResultSlotArgs args;
      final dao = await open(tester, (_, a) {
        args = a;
        return Text('asks about ${a.shown.meal.analysis['total_calories']}');
      });
      var told = 0;
      void heard() => told++;
      mealsChangedSignal.addListener(heard);
      addTearDown(() => mealsChangedSignal.removeListener(heard));

      final more = Map<String, dynamic>.from(_meal(foods: [
        foodItem('White rice (~320 g)', 410),
      ]).analysis);
      bool? written;
      unawaited(args.save(more).then((ok) => written = ok));
      await tester.pumpAndSettle();

      expect(written, isTrue);
      expect(told, 1);
      expect(dao.byId(7).analysis['total_calories'], 410);
      expect(find.text('~410 kcal'), findsNWidgets(2));
      expect(find.text('~320 g'), findsOneWidget);
      expect(find.text('Fried egg'), findsNothing);
      expect(find.text('asks about 410'), findsOneWidget,
          reason: 'built again from the meal as it is now');
    });

    testWidgets('save answers once the sheet has read the meal again: what '
        'is asked next is about the meal as it is', (tester) async {
      late MealResultSlotArgs args;
      final dao = await open(tester, (_, a) {
        args = a;
        return const Text('asks');
      });
      final read = Completer<void>();
      dao.beforeAnswer = () => read.future;
      bool? written;
      unawaited(args
          .save({..._meal().analysis, 'total_calories': 700})
          .then((ok) => written = ok));
      await tester.pumpAndSettle();
      expect(dao.byId(7).analysis['total_calories'], 700);
      expect(written, isNull, reason: 'the sheet still shows the old meal');
      read.complete();
      await tester.pumpAndSettle();
      expect(written, isTrue);
      expect(args.shown.meal.analysis['total_calories'], 700);
    });

    testWidgets('the meal changed meanwhile: nothing is written, and it is '
        'asked again about the meal as it is', (tester) async {
      late MealResultSlotArgs args;
      final dao = await open(tester, (_, a) {
        args = a;
        return Text('asks about ${a.shown.meal.analysis['total_calories']}');
      }, meal: _mcdonalds(bigMacAnalysis()));
      final stale = args;
      // Written with no word to anyone, as another engine does.
      await dao.applyAssist(7,
          expectedRaw: stale.shown.rawAnalysis, analysis: appliedBigMac());
      bool? written;
      unawaited(stale
          .save({...stale.shown.meal.analysis, 'total_calories': 999})
          .then((ok) => written = ok));
      await tester.pumpAndSettle();
      expect(written, isFalse);
      expect(dao.byId(7).analysis['total_calories'], 590);
      expect(find.text('asks about 590'), findsOneWidget);
      expect(find.text('~590 kcal'), findsNWidgets(2));
    });

    testWidgets('a write that fails is a "nothing written", not an error',
        (tester) async {
      late MealResultSlotArgs args;
      final dao = await open(tester, (_, a) {
        args = a;
        return const Text('asks');
      });
      dao.throwOnUpdate = true;
      bool? written;
      unawaited(args.save(const {}).then((ok) => written = ok));
      await tester.pumpAndSettle();
      expect(written, isFalse);
      expect(find.text('~552 kcal'), findsOneWidget);
    });

    testWidgets('an answer that lands after Done is still written',
        (tester) async {
      late MealResultSlotArgs args;
      final dao = await open(tester, (_, a) {
        args = a;
        return const Text('asks');
      });
      final hold = Completer<void>();
      dao.beforeCompareAndSet = (_) => hold.future;
      bool? written;
      unawaited(args
          .save({..._meal().analysis, 'total_calories': 700})
          .then((ok) => written = ok));
      await tester.tap(_done);
      await tester.pumpAndSettle();
      expect(_sheet, findsNothing);
      hold.complete();
      await tester.pumpAndSettle();
      expect(written, isTrue);
      expect(dao.byId(7).analysis['total_calories'], 700);
      expect(tester.takeException(), isNull);
    });
  });

  group('any meal of the log', () {
    Future<void> open(WidgetTester tester, Meal meal,
        {String? title,
        PhotoLibrary? library,
        MealThumbResolver Function(FakeDao dao)? thumbs}) async {
      final dao = _Dao()..seed(meal);
      await pumpApp(tester, const Scaffold(body: Center(child: Text('home'))));
      final stored = await dao.mealSnapshot(meal.id);
      unawaited(showMealResultSheet(tester.element(find.text('home')),
          services: makeServices(
              dao: dao, photoLibrary: library, thumbs: thumbs?.call(dao)),
          stored: stored!,
          title: title));
      await tester.pumpAndSettle();
    }

    Meal logged({required String fileId, String imageHash = 'h7'}) => Meal(
        id: 7,
        date: _yesterday,
        time: '07:05 PM',
        timestamp: '${_yesterday}T19:05:00',
        source: MealSource.appPhoto,
        imageHash: imageHash,
        fileId: fileId,
        analysis: _meal().analysis);

    PickedPhotoView photo(WidgetTester tester) =>
        tester.widget(find.byKey(const Key('mealResultPhoto')));

    testWidgets('opens with its own title and day, and Done closes the sheet '
        'only', (tester) async {
      await open(tester, logged(fileId: 'ABC/L0/001'),
          title: _en.outcomeAlreadyTracked);
      expect(find.text('Already logged'), findsOneWidget);
      expect(find.text('Meal logged'), findsNothing);
      final day = friendlyHistoryDay(_yesterday,
          localeName: 'en',
          pattern: _en.historyDayPattern,
          todayLabel: _en.tabToday);
      expect(find.text('$day 7:05 PM'), findsOneWidget);
      await tester.tap(_done);
      await tester.pumpAndSettle();
      expect(_sheet, findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('its picture is the one Edit meal looks at too '
        '(MealThumbResolver.viewFor), read once, over the small copy',
        (tester) async {
      late _Thumbs thumbs;
      await open(tester, logged(fileId: '1000004321'), thumbs: (dao) {
        dao.thumbs[7] = _smallCopy;
        return thumbs = _Thumbs(dao, [])..view = _pickedJpeg;
      });
      expect(photo(tester).assetId, '',
          reason: "an Android id can name another phone's photo: only "
              'viewFor checks it');
      expect(await photo(tester).small, _smallCopy);
      expect(await photo(tester).large, _pickedJpeg);

      await tester.tap(find.byKey(const Key('mealResultPhoto')));
      await tester.pumpAndSettle();
      final full = tester.widget<MealPhotoScreen>(find.byType(MealPhotoScreen));
      expect(full.small, _pickedJpeg, reason: 'what was on the sheet, at once');
      expect(await full.photo(), _pickedJpeg);
      expect(thumbs.viewed, [7]);
    });

    testWidgets('one with no photo has no picture', (tester) async {
      await open(tester, logged(fileId: '', imageHash: ''));
      expect(find.byKey(const Key('mealResultPhoto')), findsNothing);
      expect(find.text(_bowlName), findsOneWidget);
    });
  });

  group('back in the app', () {
    /// Today with thirteen meals before the new one, on the tabs, with the
    /// photo picked through Log.
    Future<_World> pickInApp(WidgetTester tester, Meal logged,
        {PhotoOutcome? outcome}) async {
      final w = _World(meal: logged, outcome: outcome);
      for (var i = 1; i <= 13; i++) {
        w.dao.seed(foodMeal(
            id: 100 + i,
            date: _today,
            time: '${(i > 9 ? '' : '0')}$i:00 AM',
            items: [foodItem('Snack $i', 100 + i)]));
      }
      await tester.pumpWidget(CalorieTrackerApp(services: w.services));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addFromPhotos')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pumpAndSettle();
      return w;
    }

    Finder card(int id) => find.byKey(ValueKey('meal$id'));
    bool ringed(WidgetTester tester, int id) => tester
        .state<RevealHighlightState>(find.ancestor(
            of: card(id), matching: find.byType(RevealHighlight)))
        .lit;

    /// Frames enough for the scroll and the ring, short of the ring's end.
    Future<void> frames(WidgetTester tester) async {
      for (var t = 0; t < 1200; t += 50) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets("Done shows the meal's card on Today, ringed, wherever the "
        'list was', (tester) async {
      await pickInApp(tester, _meal());
      expect(_sheet, findsOneWidget);
      await tester.tap(_done);
      await frames(tester);
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(card(7), findsOneWidget);
      final at = tester.getRect(card(7));
      expect(at.top, greaterThanOrEqualTo(0));
      expect(at.bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(NavigationBar)).top));
      expect(ringed(tester, 7), isTrue);
      await tester.pumpAndSettle();
    });

    testWidgets("a photo of yesterday: that day opens on it", (tester) async {
      await pickInApp(tester, _meal(date: _yesterday));
      await tester.tap(_done);
      await frames(tester);
      final day = tester.widget<DayDetailScreen>(find.byType(DayDetailScreen));
      expect(day.date, _yesterday);
      expect(ringed(tester, 7), isTrue);
      await tester.pumpAndSettle();
    });

    testWidgets('OK on "Leftovers deducted" shows the meal they were '
        'deducted from the same way', (tester) async {
      await pickInApp(tester, _meal(),
          outcome: const PhotoOutcome(
              PhotoOutcomeKind.leftoverApplied, 'Leftovers deducted',
              mealId: 7));
      expect(_sheet, findsNothing);
      await tester.tap(find.text(_en.okButton));
      await frames(tester);
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(card(7), findsOneWidget);
      expect(ringed(tester, 7), isTrue);
      await tester.pumpAndSettle();
    });

    testWidgets('a question that came up over the photo screen meanwhile (a '
        'setup link) is not closed by Done: it stays for its answer, and '
        "then the meal's card shows", (tester) async {
      final links = StreamController<Uri>.broadcast();
      addTearDown(links.close);
      final w = _World(setupLinks: links.stream)..holdAnalysis = Completer();
      await tester.pumpWidget(CalorieTrackerApp(services: w.services));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addFromPhotos')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recentPhoto0')));
      await tester.pump();
      links.add(Uri.parse('bitewise://setup?server=https%3A%2F%2F10.0.0.7'
          '&key=k1234567890abcdef&backend=claude'));
      await frames(tester);
      final question = find.byKey(const Key('setupLinkConfirm'));
      expect(question, findsOneWidget);

      w.holdAnalysis!.complete();
      await tester.pumpAndSettle();
      expect(_sheet, findsOneWidget);
      await tester.tap(_done);
      await tester.pumpAndSettle();
      expect(_sheet, findsNothing);
      expect(question.hitTestable(), findsOneWidget);
      expect(find.byType(AddPhotoScreen, skipOffstage: false), findsNothing);

      await tester.tap(find.text(_en.cancel));
      await frames(tester);
      expect(question, findsNothing);
      expect(ringed(tester, 7), isTrue);
      await tester.pumpAndSettle();
    });

    testWidgets('deleted from the sheet: Today, nothing ringed',
        (tester) async {
      await pickInApp(tester, _meal());
      await tester.tap(_edit);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('deleteMealButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deleteMealButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDeleteMeal')));
      await frames(tester);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(AddPhotoScreen), findsNothing);
      expect(card(7), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
    });
  });
}
