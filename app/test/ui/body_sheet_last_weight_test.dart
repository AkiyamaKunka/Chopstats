// The Log sheet names the weigh-in before the day it logs, and says how the
// weight being typed differs from it: 127.2 for 172.2 was saved without a
// word. It asks nothing and holds nothing back.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/units.dart' show lbToKg;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

void main() {
  setUpAll(loadIphoneFonts);

  Future<FakeDao> open(WidgetTester tester, Map<String, double> kg,
      {String lang = 'en',
      String units = 'metric',
      String? day,
      double scale = 1,
      Size size = const Size(390, 844)}) async {
    final dao = FakeDao();
    kg.forEach((date, kg) =>
        dao.weightsByDate[date] = WeightEntry(date, kg, source: 'manual'));
    await tester.pumpWidget(const SizedBox()); // no sheet of the one before
    await pumpApp(
        tester,
        BodyScreen(
            key: UniqueKey(),
            dao: dao,
            settings: FakeSettings()..units = units,
            clock: () => DateTime(2026, 12, 21, 7)),
        locale: Locale(lang),
        size: size,
        scale: scale);
    await tester.tap(find.byKey(
        day == null ? const Key('logBodyButton') : Key('bodyDay$day')));
    await tester.pumpAndSettle();
    return dao;
  }

  final note = find.byKey(const Key('bodySheetWeightNote'));
  String says(WidgetTester tester) {
    final text = tester.widget<Text>(note);
    return text.data ?? text.textSpan!.toPlainText();
  }

  Future<void> type(WidgetTester tester, String weight) async {
    await tester.enterText(find.byKey(const Key('bodyWeightField')), weight);
    await tester.pumpAndSettle();
  }

  testWidgets('in pounds, from an empty field to a slip that is saved as '
      'typed', (tester) async {
    final dao = await open(tester, {'2026-12-20': lbToKg(172.2)},
        units: 'imperial');
    expect(says(tester), 'Last: 172.2 lb yesterday');
    for (final (typed, line) in const [
      ('173.3', '1.1 lb more than yesterday'),
      ('172.2', 'Same as yesterday'),
      ('1', 'Last: 172.2 lb yesterday'), // no weight yet
      ('', 'Last: 172.2 lb yesterday'),
      ('127.2', '45.0 lb less than yesterday'),
    ]) {
      await type(tester, typed);
      expect(says(tester), line, reason: '"$typed"');
    }
    await tester.tap(find.byKey(const Key('bodySheetSave')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(dao.weightsByDate['2026-12-21']!.kg, closeTo(57.7, 0.05));
  });

  testWidgets('in Chinese, and from an older day', (tester) async {
    await open(tester, {'2026-12-20': 78.1}, lang: 'zh');
    expect(says(tester), '上次：昨天 78.1 kg');
    await type(tester, '78.6');
    expect(says(tester), '比昨天多 0.5 kg');
    await open(tester, {'2026-12-12': 78.1}, lang: 'zh');
    expect(says(tester), '上次：12月12日 78.1 kg');
    await type(tester, '77.6');
    expect(says(tester), '比 12月12日少 0.5 kg');
    await open(tester, {'2026-12-12': 78.1});
    expect(says(tester), 'Last: 78.1 kg on Dec 12');
  });

  testWidgets('a past day is compared with the one before it, and the first '
      'of all with nothing', (tester) async {
    const kg = {'2026-12-10': 80.0, '2026-12-12': 79.0, '2026-12-20': 70.0};
    await open(tester, kg, day: '2026-12-12');
    expect(says(tester), '1.0 kg less than on Dec 10');
    await open(tester, kg, day: '2026-12-10');
    expect(note, findsNothing);
  });

  // A short phone keeps all four fields in two rows, for Save to show over
  // the number pad: the line then stands over them.
  testWidgets('it is there on a short phone and at the largest text size',
      (tester) async {
    for (final (size, scale) in const [
      (Size(320, 568), 1.0),
      (Size(375, 667), 1.353),
      (Size(375, 667), 53 / 17),
    ]) {
      await open(tester, {'2026-12-20': 78.1}, size: size, scale: scale);
      expect(says(tester), 'Last: 78.1 kg yesterday', reason: '$size $scale');
      expect(tester.takeException(), isNull);
    }
  });

  // Typing scrolls the line being typed into view, not what stands under it.
  group('at the largest text size the line shows over the number pad while '
      'typing:', () {
    for (final (name, size, pad) in const [
      ('375x667', Size(375, 667), 260.0),
      ('320x568', Size(320, 568), 216.0),
      ('390x844', Size(390, 844), 336.0),
    ]) {
      for (final (lang, before) in const [
        ('en', '2026-12-20'),
        ('en', '2026-11-24'),
        ('zh', '2026-11-24'),
      ]) {
        testWidgets('$name $lang, last on $before', (tester) async {
          await open(tester, {before: 72.5},
              size: size, lang: lang, scale: 53 / 17);
          final field = find.byKey(const Key('bodyWeightField'));
          await tester.tap(field);
          for (var i = 1; i <= 5; i++) {
            tester.view.viewInsets = FakeViewPadding(bottom: pad * i / 5);
            await tester.pump(const Duration(milliseconds: 50));
          }
          await tester.pumpAndSettle();
          for (final weight in const ['82.1', '8', '72.5']) {
            await type(tester, weight);
            expect(tester.getRect(note).bottom,
                lessThanOrEqualTo(size.height - pad),
                reason: '"$weight": ${says(tester)}');
            final typed = tester.getRect(
                find.descendant(of: field, matching: find.byType(EditableText)));
            expect(typed.top, greaterThanOrEqualTo(0));
          }
        }, skip: !haveIphoneFonts);
      }
    }
  });

  group('a screen reader hears it once the number stands:', () {
    void announces(WidgetTester tester, bool announces) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(
              accessibleNavigation: true, supportsAnnounce: announces);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }

    List<String> said(WidgetTester tester) =>
        [for (final a in tester.takeAnnouncements()) a.message];
    Future<void> second(WidgetTester tester) =>
        tester.pump(const Duration(seconds: 1));

    testWidgets('iPhone', (tester) async {
      announces(tester, true);
      await open(tester, {'2026-12-20': 72.5});
      await second(tester);
      expect(said(tester), isEmpty, reason: 'nothing typed');
      for (final typed in const ['82', '82.', '82.1']) {
        await type(tester, typed);
      }
      expect(said(tester), isEmpty, reason: 'not on every key');
      await second(tester);
      expect(said(tester), ['9.6 kg more than yesterday']);
      await second(tester);
      expect(said(tester), isEmpty, reason: 'once');
      for (final none in const ['8', '']) {
        await type(tester, none);
        await second(tester);
        expect(said(tester), isEmpty, reason: '"$none" is no weight');
      }
      // Saved within the second: the sheet has gone.
      await type(tester, '72.1');
      await tester.tap(find.byKey(const Key('bodySheetSave')));
      await tester.pumpAndSettle();
      await second(tester);
      expect(said(tester), isEmpty);
    });

    testWidgets('Android, which takes no announcements', (tester) async {
      announces(tester, false);
      final semantics = tester.ensureSemantics();
      await open(tester, {'2026-12-20': 72.5});
      bool live() => tester.getSemantics(note).flagsCollection.isLiveRegion;
      await second(tester);
      expect(live(), isFalse);
      await type(tester, '82.1');
      expect(live(), isFalse);
      await second(tester);
      expect(live(), isTrue);
      expect(tester.getSemantics(note).label, '9.6 kg more than yesterday');
      await type(tester, '82');
      expect(live(), isFalse, reason: 'silent again while typing');
      expect(said(tester), isEmpty);
      semantics.dispose();
    });
  });
}
