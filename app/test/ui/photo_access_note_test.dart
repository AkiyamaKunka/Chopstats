// What the two photo steps, Recent photos and Leftovers, say on an iPhone
// when Chopstats may see only the photos the user chose, or none
// (widgets/photo_access.dart).
import 'dart:async' show Completer;
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart'
    show PhotoAccessFix, PhotoLibrary, debugReselectPhotoAccess;
import 'package:calorie_tracker/services/photo/system_photo_picker.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/leftover_flow.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'add_flow_system_picker_test.dart' show FakeSystemPicker;
import 'fakes.dart';

class _Library implements PhotoLibrary {
  _Library({required this.full});
  bool full;

  @override
  Future<bool> hasFullAccess() async => full;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

IntakePhoto _photo(String id) =>
    IntakePhoto(Uint8List.fromList([1, 2, 3]), id, '$id.jpg');

FakeDao _daoWithAMeal() {
  final today = isoDate(DateTime.now());
  return FakeDao()
    ..seed(Meal(
        id: 1,
        date: today,
        time: '12:30',
        timestamp: '${today}T12:30:00',
        source: 'app_photo',
        imageHash: '',
        analysis: const {
          'is_food': true,
          'meal_description': 'Rice',
          'total_calories': 300,
        }));
}

typedef _Step = ({
  String name,
  Widget Function(UiServices, SystemPhotoPicker?) page,
  Key note,
  Key denied,
  Key photo,
});

final List<_Step> _steps = [
  (
    name: 'Recent photos',
    page: (s, p) => AddPhotoScreen(services: s, systemPicker: p),
    note: const Key('addPhotosLimited'),
    denied: const Key('photoPermissionDenied'),
    photo: const Key('recentPhoto0'),
  ),
  (
    name: 'Leftovers',
    page: (s, p) => LeftoverScreen(services: s, systemPicker: p),
    note: const Key('leftoverPhotosLimited'),
    denied: const Key('leftoverPhotoPermissionDenied'),
    photo: const Key('leftoverPhoto-a0'),
  ),
];

const _chooseMore = Key('addPhotosChooseMore');
const _shareInstead = Key('photoPermissionShareInstead');

void main() {
  late FakePicker picker;
  late _Library library;
  late int settingsOpened;

  setUp(() {
    picker = FakePicker()..photos = [];
    library = _Library(full: false);
    settingsOpened = 0;
  });
  tearDown(() => debugReselectPhotoAccess = null);

  /// Opens [step] on a phone of [size]; Leftovers at its photos.
  Future<void> open(WidgetTester tester, _Step step,
      {bool granted = true,
      Locale locale = const Locale('en'),
      Size size = const Size(390, 844),
      double scale = 1,
      SystemPhotoPicker? systemPicker}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: step.page(
          makeServices(
              dao: _daoWithAMeal(),
              picker: picker,
              photoLibrary: library,
              grantPhotoPermission: granted,
              openSystemSettings: () async => settingsOpened++),
          systemPicker),
    ));
    await tester.pumpAndSettle();
    final meal = find.byKey(const Key('leftoverMeal-1'));
    if (meal.evaluate().isEmpty) return;
    await tester.ensureVisible(meal);
    await tester.pumpAndSettle();
    await tester.tap(meal);
    await tester.pumpAndSettle();
  }

  for (final step in _steps) {
    group(step.name, () {
      testWidgets('only chosen photos: says so, and Choose more photos lists '
          'them again', (tester) async {
        var asked = 0;
        debugReselectPhotoAccess = () async {
          asked++;
          picker.photos = [_photo('a0')];
          return PhotoAccessFix.answered;
        };
        await open(tester, step);
        expect(find.byKey(step.note), findsOneWidget);
        expect(find.text('No recent photos found.'), findsNothing,
            reason: 'the user has photos, Chopstats may not see them');

        await tester.tap(find.text('Choose more photos'));
        await tester.pumpAndSettle();
        expect(asked, 1);
        expect(settingsOpened, 0);
        expect(find.byKey(step.photo), findsOneWidget);
        expect(find.byKey(_chooseMore), findsOneWidget,
            reason: 'the next new photo needs it again');
      });

      testWidgets('a double tap opens Apple\'s page once', (tester) async {
        final pages = <Completer<PhotoAccessFix>>[];
        debugReselectPhotoAccess = () {
          pages.add(Completer());
          return pages.last.future;
        };
        await open(tester, step);
        Future<void> tap() async {
          await tester.tap(find.byKey(_chooseMore));
          await tester.pump(const Duration(milliseconds: 120));
        }

        await tap();
        await tap();
        expect(pages, hasLength(1));

        // Closed again, the button opens it again.
        pages.single.complete(PhotoAccessFix.answered);
        await tester.pumpAndSettle();
        await tap();
        expect(pages, hasLength(2));
        pages.last.complete(PhotoAccessFix.answered);
        await tester.pumpAndSettle();
      });

      testWidgets('all photos allowed there: the note goes', (tester) async {
        debugReselectPhotoAccess = () async {
          library.full = true;
          picker.photos = [_photo('a0')];
          return PhotoAccessFix.full;
        };
        await open(tester, step);
        await tester.tap(find.byKey(_chooseMore));
        await tester.pumpAndSettle();
        expect(find.byKey(step.photo), findsOneWidget);
        expect(find.byKey(step.note), findsNothing);
      });

      testWidgets('Apple\'s page can\'t be shown: system settings',
          (tester) async {
        debugReselectPhotoAccess = () async => PhotoAccessFix.openSettings;
        picker.photos = [_photo('a0')];
        await open(tester, step);
        await tester.tap(find.byKey(_chooseMore));
        await tester.pumpAndSettle();
        expect(settingsOpened, 1);
        expect(find.byKey(step.photo), findsOneWidget);
      });

      testWidgets('every photo allowed: no note', (tester) async {
        library.full = true;
        await open(tester, step);
        expect(find.byKey(step.note), findsNothing);
        expect(find.text('No recent photos found.'), findsOneWidget);
      });

      testWidgets('Android\'s own picker needs no access: neither text',
          (tester) async {
        await open(tester, step,
            granted: false, systemPicker: FakeSystemPicker());
        expect(find.byKey(step.note), findsNothing);
        expect(find.byKey(step.denied), findsNothing);
        expect(find.byKey(_shareInstead), findsNothing);
      });

      for (final (locale, more, instead) in [
        (
          const Locale('en'),
          'Choose more photos',
          'You can still share a photo to Chopstats from the Photos app.'
        ),
        (
          const Locale('zh'),
          '选择更多照片',
          '你仍然可以在「照片」里把照片分享给动筷日记。'
        ),
      ]) {
        testWidgets('${locale.languageCode}: no access says how to share one '
            'instead', (tester) async {
          await open(tester, step, granted: false, locale: locale);
          expect(find.byKey(step.denied), findsOneWidget);
          expect(find.text(instead), findsOneWidget);
        });

        // The largest text size on the smallest iPhone width.
        testWidgets('${locale.languageCode}: all of it can be reached at the '
            'largest text size', (tester) async {
          Future<void> reach(Finder what) async {
            await tester.ensureVisible(what);
            await tester.pumpAndSettle();
            expect(what.hitTestable(), findsOneWidget);
            expect(tester.takeException(), isNull);
          }

          const small = Size(320, 568);
          await open(tester, step,
              locale: locale, size: small, scale: 53 / 17);
          await reach(find.text(more));
          await reach(find.byKey(const Key('addPhotosLimitedSettings')));

          await tester.pumpWidget(const SizedBox());
          await open(tester, step,
              granted: false, locale: locale, size: small, scale: 53 / 17);
          await reach(find.text(instead));
          // The one that opens the settings: Leftovers has the shares above.
          await reach(find.byType(FilledButton).last);
        });
      }
    });
  }

  // With Choose more photos on both, iOS's own question, once in every run
  // of the app, is off.
  test('iOS does not ask about more photos by itself', () {
    expect(
        File('ios/Runner/Info.plist').readAsStringSync(),
        matches('<key>PHPhotoLibraryPreventAutomaticLimitedAccessAlert</key>'
            r'\s*<true/>'));
  });
}
