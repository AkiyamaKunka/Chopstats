/// Photo coverage, to a screen reader: a photo section's header (with its
/// bulk action beside it), each photo row and each line under the rows are
/// stops of their own, in the order drawn; so are the window card's
/// slider, its button and, during a run, the progress.
///
/// The section is one item of the screen's list, and inside a list item
/// everything that did not conflict merged into the item's node: with one
/// photo judged not food, the header, the photo row and the help text were
/// ONE heading-button with the row's tap action (C29's miss; GroupedSection
/// was fixed in #139, this section draws its own). A node's own label is
/// read before its children, so what merged into the window card ('2 d'
/// beside the slider, the count under the bar) was read before the slider
/// and the button.
library;

import 'dart:async';
import 'dart:ui' show CheckedState;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/photo/coverage.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/coverage_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';

import '../photo/watcher_test.dart' show FakeAsset, FakePhotoLibrary, bytesOf;
import '../support/spoken_order.dart';
import 'fakes.dart';

Future<String> _hash(List<int> bytes) async => 'h${bytes.first}';

void main() {
  late FakePhotoLibrary library;
  late FakeDao dao;
  late CoverageAuditor auditor;
  final l = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    library = FakePhotoLibrary();
    dao = FakeDao();
    auditor = CoverageAuditor(
        library: library,
        dao: dao,
        hasher: _hash,
        clock: () => DateTime(2026, 7, 26, 12, 0));
  });

  /// [manual]: a photo row opens the editor (Settings passes one).
  Future<void> runCheck(WidgetTester tester, {bool manual = true}) async {
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async =>
            const PhotoOutcome(PhotoOutcomeKind.saved, 'ok'),
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: (_) async => true,
        library: library,
        logManually: manual ? (photo) async => false : null,
      ),
    ));
    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
  }

  /// A photo row as it is read: when it was taken.
  String rowLabel(WidgetTester tester, String id) => tester
      .widget<Text>(find.descendant(
          of: find.byKey(ValueKey('coveragePhoto_$id')),
          matching: find.byType(Text)))
      .data!;

  void expectStop(WidgetTester tester, String text,
      {required String label, bool header = false, bool button = false}) {
    final data = tester.getSemantics(find.text(text)).getSemanticsData();
    expect(data.label, label, reason: '"$text" alone');
    expect(data.flagsCollection.isHeader, header, reason: text);
    expect(data.flagsCollection.isButton, button, reason: text);
    expect(data.hasAction(SemanticsAction.tap), button, reason: text);
  }

  testWidgets('one photo judged not food: the header, its action, the row '
      'and the help are stops of their own, in the order drawn',
      (tester) async {
    final handle = tester.ensureSemantics();
    library.assets = [
      FakeAsset('a9', 'Screenshot_order.jpg', DateTime(2026, 7, 26, 8),
          bytesOf(9)),
    ];
    dao.ledger['h9'] = IngestionStatus.skipped;
    await runCheck(tester);

    final header = l.covJudgedNotFood(1);
    final row = rowLabel(tester, 'a9');
    expectStop(tester, header, label: header, header: true);
    expectStop(tester, l.covAnalyzeAgain,
        label: l.covAnalyzeAgain, button: true);
    expectStop(tester, row, label: row, button: true);
    // To pick, and picked once tapped; the pencil is a stop of its own.
    CheckedState checked() => tester
        .getSemantics(find.text(row))
        .getSemanticsData()
        .flagsCollection
        .isChecked;
    expect(checked(), CheckedState.isFalse);
    await tester.tap(find.text(row));
    await tester.pumpAndSettle();
    expect(checked(), CheckedState.isTrue);
    await tester.tap(find.text(row));
    await tester.pumpAndSettle();
    expect(checked(), CheckedState.isFalse);
    final pencil =
        tester.getSemantics(find.byTooltip(l.covEnterYourself));
    expect(pencil.id, isNot(tester.getSemantics(find.text(row)).id));
    expect(pencil.getSemanticsData().flagsCollection.isButton, isTrue);
    expectStop(tester, l.covNotFoodHelp, label: l.covNotFoodHelp);
    expect(
        spokenLabels(tester),
        containsAllInOrder([
          header,
          l.covAnalyzeAgain,
          row,
          l.covNotFoodHelp,
        ]));
    handle.dispose();
  });

  testWidgets('rows without a pencil are stops of their own too, and the '
      '"…and N more" line is the last stop', (tester) async {
    final handle = tester.ensureSemantics();
    // A tall screen: every row and the line under them on it.
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // 61 never scanned: 60 rows drawn, one more counted under them.
    library.assets = [
      for (var i = 1; i <= 61; i++)
        FakeAsset('m$i', 'IMG_$i.jpg', DateTime(2026, 7, 26, 8, i), bytesOf(i)),
    ];
    await runCheck(tester, manual: false);

    final header = l.covNeverScanned(61);
    final more = l.covMoreLogAll(1);
    expectStop(tester, header, label: header, header: true);
    expectStop(tester, l.covLogAll, label: l.covLogAll, button: true);
    final names = [
      for (final t in tester.widgetList<ListTile>(find.byType(ListTile)))
        ((t.title! as Text).data)!,
    ];
    expect(names, hasLength(60));
    for (final name in [names.first, names[30], names.last]) {
      expectStop(tester, name, label: name, button: true);
    }
    expectStop(tester, more, label: more);
    final spoken = spokenLabels(tester);
    expect(
        spoken,
        containsAllInOrder([
          header,
          l.covLogAll,
          ...names,
          l.covMissingHelp,
          more,
        ]));
    expect(spoken.last, more);
    handle.dispose();
  });

  testWidgets('the window card reads the slider, then its button, then the '
      'progress, in the order drawn, and the days beside the slider are '
      'not read again', (tester) async {
    final handle = tester.ensureSemantics();
    library.assets = [
      FakeAsset('a1', 'IMG_1.jpg', DateTime(2026, 7, 26, 8), bytesOf(1)),
      FakeAsset('a2', 'IMG_2.jpg', DateTime(2026, 7, 26, 9), bytesOf(2)),
    ];
    final hold = Completer<void>();
    await tester.pumpWidget(MaterialApp(
      home: CoverageScreen(
        auditor: auditor,
        processPhoto: (photo) async {
          await hold.future; // Log all stays on the screen until released
          dao.ledger[await _hash(photo.bytes)] = IngestionStatus.saved;
          return const PhotoOutcome(PhotoOutcomeKind.saved, 'ok');
        },
        requestPhotoPermission: () async => true,
        initialLookbackDays: 2,
        ensureConsent: (_) async => true,
        library: library,
      ),
    ));
    await tester.pumpAndSettle();

    /// The stops after the intro: the card's come first.
    List<String> afterIntro() {
      final spoken = spokenLabels(tester);
      return spoken.sublist(spoken.indexOf(l.covIntro(2)) + 1);
    }

    /// '2 d' read aloud, alone or as a line of a stop: the slider already
    /// says its days ('Days to check', '2 days').
    bool readsDaysShort() => spokenLabels(tester)
        .any((stop) => stop.split(' | ').contains(l.covDaysShort(2)));

    expect(find.text(l.covDaysShort(2)), findsOneWidget,
        reason: 'still drawn beside the slider');
    expect(afterIntro().take(2).toList(), [l.covWindowLabel, l.covRun]);
    expect(readsDaysShort(), isFalse);

    await tester.tap(find.byKey(const Key('runCoverageCheck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('logAllMissing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmBulkAction')));
    await tester.pumpAndSettle(); // the dialog gone, the first photo held

    // The bar and the count under it are one stop, after the button.
    expect(afterIntro().take(3).toList(),
        [l.covWindowLabel, l.working, '0 / 2']);
    final progress = tester.getSemantics(find.text('0 / 2'));
    expect(
        tester.getSemantics(find.byKey(const Key('coverageProgress'))).id,
        progress.id);
    expect(progress.getSemanticsData().value, '0');
    expect(readsDaysShort(), isFalse);

    hold.complete();
    await tester.pumpAndSettle();
    handle.dispose();
  }, variant: TargetPlatformVariant(const {
    TargetPlatform.iOS,
    TargetPlatform.android,
  }));
}
