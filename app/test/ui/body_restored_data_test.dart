// A backup's weights and measurements reach Body while it is on screen. The
// restore offer is answered over whichever tab is open; Body went on saying
// 'No body data yet' until another tab was tapped, and its Log sheet, empty
// for a day that had measurements by then, wrote over them.
import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart' show signalBodyChanged;
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

void main() {
  setUpAll(loadIphoneFonts);

  testWidgets('weights and measurements from a backup show at once, and the '
      'Log sheet has them', (tester) async {
    final dao = FakeDao();
    await pumpApp(
      tester,
      HomeShell(
        services: UiServices(
          dao: dao,
          analyzer: FakeAnalyzer(),
          executor: FakeExecutor(),
          settings: FakeSettings(apiKey: 'k'),
          picker: FakePicker(),
          requestPhotoPermission: () async => true,
        ),
      ),
      padding: const EdgeInsets.only(top: 47, bottom: 34),
    );
    await tester.tap(find.text('Body'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('bodyEmpty')), findsOneWidget);

    final today = isoDate(DateTime.now());
    dao.weightsByDate[today] = WeightEntry(today, 72.5);
    dao.measurementsByDate[today] =
        BodyMeasurements(today, waistCm: 80, chestCm: 95, hipCm: 98);
    signalBodyChanged();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('bodyEmpty')), findsNothing);
    expect(find.byKey(const Key('bodyWeightHeadline')), findsOneWidget);

    // One value changed keeps the day's others.
    await tester.tap(find.byKey(const Key('logBodyButton')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const Key('bodyWaistField')), '79');
    final save = find.byKey(const Key('bodySheetSave'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final stored = dao.measurementsByDate[today]!;
    expect((stored.waistCm, stored.chestCm, stored.hipCm), (79.0, 95.0, 98.0));
  });

  testWidgets('a backup that lands while the Log sheet is open keeps what the '
      'sheet does not show', (tester) async {
    const day = '2026-12-21';
    final dao = FakeDao();
    final body = GlobalKey<BodyScreenState>();
    await pumpApp(
        tester,
        BodyScreen(
            key: body, dao: dao, clock: () => DateTime(2026, 12, 21, 9)));
    await tester.tap(find.byKey(const Key('logBodyButton')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));

    dao.weightsByDate[day] = const WeightEntry(day, 72.5);
    dao.measurementsByDate[day] =
        const BodyMeasurements(day, waistCm: 80, chestCm: 95, hipCm: 98);
    await body.currentState!.reload();
    await tester.pump();

    await tester.enterText(find.byKey(const Key('bodyWaistField')), '79');
    final save = find.byKey(const Key('bodySheetSave'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final stored = dao.measurementsByDate[day]!;
    expect((stored.waistCm, stored.chestCm, stored.hipCm), (79.0, 95.0, 98.0));
    expect(dao.weightsByDate[day]!.kg, 72.5);
  });
}
