// Today's row for the photos picked in Recent photos: a spinner and how far
// they are while they are analyzed, after that screen was left.
import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/photo/system_photo_picker.dart';
import 'package:calorie_tracker/ui/app.dart' show HomeShell;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/picked_photo_queue.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart' show AddPhotoScreen;
import 'package:calorie_tracker/ui/services.dart' show RecentAsset;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _row = Key('pickedPhotosRow');

/// The phone's own picker, for an app that may not see all photos.
class _PhonePicker implements SystemPhotoPicker {
  @override
  Future<bool> hasBroadAccess() async => false;

  @override
  Future<SystemPick> pick({int max = 1, bool forLog = false}) async =>
      SystemPick(SystemPickStatus.ok, photos: [
        IntakePhoto(Uint8List(0), '', 'p.jpg', deliberate: true),
      ]);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

void main() {
  late List<Completer<PhotoOutcome>> turns;
  late PickedPhotoQueue line;
  late FakeSettings settings;

  setUp(() {
    turns = [];
    settings = FakeSettings();
    line = PickedPhotoQueue(
        loadOriginal: (a) async => IntakePhoto(
            Uint8List(0), a.id, a.fileName,
            capturedAt: DateTime.now(), deliberate: true),
        process: (_) {
          final turn = Completer<PhotoOutcome>();
          turns.add(turn);
          return turn.future;
        },
        settings: settings);
  });

  void pick(int n) {
    for (var i = 0; i < n; i++) {
      line.add(RecentAsset('a$i', 'IMG_$i.HEIC', DateTime.now()),
          onUnreadable: () {});
    }
  }

  Future<void> some(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpShell(WidgetTester tester, {String lang = 'en'}) =>
      pumpApp(
          tester,
          HomeShell(
              services: makeServices(settings: settings, pickedPhotos: line)),
          locale: Locale(lang));

  for (final (lang, one, second) in const [
    (
      'en',
      'Analyzing the photo you picked',
      'Analyzing your photos: 2 of 3'
    ),
    ('zh', '正在分析你选的照片', '正在分析照片：第 2 张，共 3 张'),
  ]) {
    testWidgets('$lang: it comes with the photos, counts them and goes with '
        'the last', (tester) async {
      await pumpShell(tester, lang: lang);
      expect(find.byKey(_row), findsNothing);
      expect(find.byKey(const Key('todayEmpty')), findsOneWidget);

      pick(1);
      await some(tester);
      expect(find.text(one), findsOneWidget);
      expect(find.byKey(const Key('todayEmpty')), findsNothing,
          reason: 'not "No meals logged yet" while one is on its way');
      turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
      await some(tester);
      expect(find.byKey(_row), findsNothing);
      expect(find.byKey(const Key('todayEmpty')), findsOneWidget);

      pick(3);
      await some(tester);
      turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
      await some(tester);
      expect(find.text(second), findsOneWidget);
      for (var left = 2; left > 0; left--) {
        turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
        await some(tester);
      }
      expect(find.byKey(_row), findsNothing);
    });
  }

  testWidgets('a tap opens Recent photos', (tester) async {
    await pumpShell(tester);
    pick(1);
    await some(tester);
    await tester.tap(find.byKey(_row));
    await some(tester);
    expect(find.byType(AddPhotoScreen), findsOneWidget);
    turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
    await some(tester);
  });

  testWidgets('a photo of the phone\'s own picker has a row too, which is no '
      'button', (tester) async {
    final verdict = Completer<PhotoOutcome>();
    final services = makeServices(
        settings: settings,
        pickedPhotos: line,
        processPhoto: (_) => verdict.future);
    await pumpApp(tester, HomeShell(services: services));
    final nav = Navigator.of(tester.element(find.byType(HomeShell)));
    unawaited(nav.push(MaterialPageRoute<void>(
        builder: (_) =>
            AddPhotoScreen(services: services, systemPicker: _PhonePicker()))));
    await some(tester);
    nav.pop();
    await some(tester);
    expect(find.text('Analyzing the photo you picked'), findsOneWidget);
    expect(find.byKey(const Key('todayEmpty')), findsNothing);
    // Its page would open the picker a second time.
    await tester.tap(find.byKey(_row));
    await some(tester);
    expect(find.byType(AddPhotoScreen), findsNothing);

    verdict.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
    await some(tester);
    expect(find.byKey(_row), findsNothing);
    expect(find.byKey(const Key('todayEmpty')), findsOneWidget);
  });

  testWidgets('the count is not broken over two lines', (tester) async {
    await pumpShell(tester);
    pick(3);
    await some(tester);
    final drawn = tester
        .widget<Text>(find.byKey(const Key('pickedPhotosRowText')))
        .textSpan!
        .toPlainText(includeSemanticsLabels: false);
    expect(drawn, 'Analyzing your photos: 1\u00A0of\u00A03');
    while (line.checking) {
      turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
      await some(tester);
    }
  });

  testWidgets('a screen reader hears one name, and the count as its value',
      (tester) async {
    final handle = tester.ensureSemantics();
    await pumpShell(tester);
    pick(3);
    await some(tester);
    final l = AppLocalizationsEn();
    final node = tester.getSemantics(find.byKey(const Key('pickedPhotosRowText')));
    expect(node.label, l.todayPickedChecking(1, 1));
    expect(node.value, l.todayScanCheckingValue(1, 3));
    expect(node.flagsCollection.isButton, isTrue);
    while (line.checking) {
      turns.last.complete(const PhotoOutcome(PhotoOutcomeKind.skipped, ''));
      await some(tester);
    }
    handle.dispose();
  });
}
