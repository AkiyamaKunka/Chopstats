// Today's line about photos that had to wait since before the look-back
// window and that no scan sends by itself (services/photo/
// catch_up_reach.dart): how many there may be, up to which day, and Photo
// Coverage one tap away. It is a state of the "Checking photos" row
// (today_scan_row_test.dart) and gives way to a scan.
import 'dart:async';

import 'package:calorie_tracker/services/photo/catch_up_reach.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/services/photo/photo_library.dart'
    show LibraryAsset;
import 'package:calorie_tracker/services/photo/scan_status.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/coverage_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart';
import 'package:calorie_tracker/ui/widgets/photo_scan_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../photo/watcher_test.dart' show FakePhotoLibrary;
import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _se = Size(375, 667);
const _row = Key('photoScanRow');
const _line = Key('photoScanLine');
const _text = Key('photoScanText');
const _show = Key('photoScanShowUnchecked');

/// Nineteen photos taken before March 16th of this year.
final UncheckedPhotos _nineteen = (
  count: 19,
  from: DateTime(DateTime.now().year, 3, 14, 8),
  before: DateTime(DateTime.now().year, 3, 16),
);

String _lineIn(String lang) => lang == 'en'
    ? 'Up to 19 photos taken before Mar 16 are not checked yet.'
    : '3月16日之前拍的照片，最多有 19 张还没有检查。';

Widget _today(PhotoScanStatus status, {VoidCallback? onShow}) => Scaffold(
    body: TodayScreen(
        dao: FakeDao(), scanStatus: status, onShowUncheckedPhotos: onShow));

/// Past the row's open or close (the spinner never settles).
Future<void> _pumpMotion(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(AppMotion.standard + const Duration(milliseconds: 50));
}

/// A library whose list comes once [listing] is complete.
class _SlowLibrary extends FakePhotoLibrary {
  Future<void>? listing;

  @override
  Future<List<LibraryAsset>> imagesCreatedAfter(DateTime cutoff,
      {int limit = 500}) async {
    await listing;
    return super.imagesCreatedAfter(cutoff, limit: limit);
  }
}

void main() {
  setUpAll(loadIphoneFonts);

  for (final lang in const ['en', 'zh']) {
    testWidgets('$lang: how many photos, up to which day, and Photo Coverage',
        (tester) async {
      final handle = tester.ensureSemantics();
      final status = PhotoScanStatus();
      var shown = 0;
      await pumpApp(tester, _today(status, onShow: () => shown++),
          size: _se, locale: Locale(lang));
      expect(find.byKey(_row), findsNothing);

      status.unchecked = _nineteen;
      await _pumpMotion(tester);
      expect(find.text(_lineIn(lang)), findsOneWidget);
      final node = tester.getSemantics(find.byKey(_line));
      expect(node.label, _lineIn(lang));
      expect(node.flagsCollection.isLiveRegion, isTrue);
      expect(
          find.descendant(
              of: find.byKey(_show),
              matching: find.text(lang == 'en' ? 'Photo Coverage' : '照片覆盖检查')),
          findsOneWidget);
      await tester.tap(find.byKey(_show));
      expect(shown, 1);

      status.unchecked = null;
      await tester.pumpAndSettle();
      expect(find.byKey(_row), findsNothing);
      handle.dispose();
    });

    testWidgets('$lang: read whole at the largest text size, the button '
        'under it', (tester) async {
      final status = PhotoScanStatus()..unchecked = _nineteen;
      await pumpApp(tester, _today(status, onShow: () {}),
          size: _se, locale: Locale(lang), scale: 3.1);
      await tester.scrollUntilVisible(find.byKey(_show), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final key in [_text, _show]) {
        final paragraph = tester.renderObject<RenderParagraph>(find
            .descendant(of: find.byKey(key), matching: find.byType(RichText))
            .first);
        expect(paragraph.didExceedMaxLines, isFalse);
      }
      final row = tester.getRect(find.byKey(_row));
      final button = tester.getRect(find.byKey(_show));
      expect(button.top,
          greaterThanOrEqualTo(tester.getRect(find.byKey(_text)).bottom));
      expect(button.left, greaterThanOrEqualTo(row.left));
      expect(button.right, lessThanOrEqualTo(row.right));
      expect(button.height, greaterThanOrEqualTo(44));
    }, skip: !haveIphoneFonts);
  }

  testWidgets('one photo reads as one, and without a Photo Coverage to open '
      'there is no button', (tester) async {
    final status = PhotoScanStatus()
      ..unchecked =
          (count: 1, from: _nineteen.from, before: _nineteen.before);
    await pumpApp(tester, _today(status), size: _se);
    expect(find.text('1 photo taken before Mar 16 is not checked yet.'),
        findsOneWidget);
    expect(find.byKey(_show), findsNothing);
  });

  testWidgets('a scan goes first: the line is back when the scan has nothing '
      'more to say', (tester) async {
    final status = PhotoScanStatus()..unchecked = _nineteen;
    await pumpApp(tester, _today(status, onShow: () {}), size: _se);
    expect(find.text(_lineIn('en')), findsOneWidget);

    final scan = status.begin(expected: ['a']);
    status.checking('a');
    await _pumpMotion(tester);
    expect(find.text('Checking 1 photo'), findsOneWidget);
    expect(find.text(_lineIn('en')), findsNothing);
    expect(find.byKey(_show), findsNothing);

    status.finished('a', ScanVerdict.checked);
    scan.end();
    await _pumpMotion(tester);
    expect(find.text('1 photo checked.'), findsOneWidget);
    expect(find.byKey(_show), findsNothing);

    await tester.pump(PhotoScanRow.doneFor);
    await tester.pumpAndSettle();
    expect(find.text(_lineIn('en')), findsOneWidget);
    expect(find.byKey(_show), findsOneWidget);
  });

  testWidgets('in the app: the button opens Photo Coverage back to the day '
      'the first of them was taken, and the line has done its work',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {uncheckedPhotosPrefsKey: '{"count":19}'});
    final prefs = await SharedPreferences.getInstance();
    final today = DateTime.now();
    final status = PhotoScanStatus()
      ..unchecked = (
        count: 19,
        from: DateTime(today.year, today.month, today.day - 5, 8),
        before: DateTime(today.year, today.month, today.day - 1),
      );
    final dao = FakeDao();
    final library = _SlowLibrary();
    final settings = FakeSettings();
    await tester.pumpWidget(CalorieTrackerApp(
        services: UiServices(
      dao: dao,
      analyzer: FakeAnalyzer(),
      executor: FakeExecutor(),
      settings: settings,
      settingsChanges: settings,
      picker: FakePicker(),
      photoIntake: FakeIntake(),
      requestPhotoPermission: () async => true,
      processPhoto: (_) async =>
          const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'),
      coverage: CoverageAuditor(
          library: library, dao: dao, hasher: (bytes) async => 'hash'),
      photoLibrary: library,
      photoScanStatus: status,
      hashPhoto: hashPhotoHere,
    )));
    await tester.pumpAndSettle();
    // Left before the check is through: the line has not done its work.
    final listing = Completer<void>();
    library.listing = listing.future;
    await tester.tap(find.byKey(_show));
    await _pumpMotion(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Checking…'), findsOneWidget);
    await tester.pageBack();
    await _pumpMotion(tester);
    await tester.pump(const Duration(seconds: 1));
    listing.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(_row), findsOneWidget);
    expect(prefs.getString(uncheckedPhotosPrefsKey), isNotNull);

    library.listing = null;
    await tester.tap(find.byKey(_show));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('coverageSummary')), findsOneWidget,
        reason: 'the photos are there without a tap on Run check');
    expect(
        tester
            .widget<CoverageScreen>(find.byType(CoverageScreen))
            .initialLookbackDays,
        6,
        reason: 'five days ago, and today');
    expect(prefs.getString(uncheckedPhotosPrefsKey), isNull);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(_row), findsNothing);
  });
}
