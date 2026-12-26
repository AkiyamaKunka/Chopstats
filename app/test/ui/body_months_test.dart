// The list of days on Body: this month and the last day by day, the months
// before them a row each once there are many days in them, and the page such
// a row opens.
import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

final _now = DateTime(2026, 12, 21, 9);

String _ago(int days) => isoDate(DateTime(2026, 12, 21 - days));

FakeDao _dao(Iterable<int> daysAgo) {
  final dao = FakeDao();
  for (final days in daysAgo) {
    dao.weightsByDate[_ago(days)] =
        WeightEntry(_ago(days), 78 + days % 3, source: 'manual');
  }
  return dao;
}

Future<void> _pump(WidgetTester tester, FakeDao dao,
        {Locale locale = const Locale('en')}) =>
    pumpApp(tester,
        BodyScreen(key: UniqueKey(), dao: dao, clock: () => _now),
        size: const Size(393, 12000), locale: locale);

/// The names of the rows built, top to bottom: 'Day2026-12-21',
/// 'Month2026-10'.
List<String> _rows(WidgetTester tester) => [
      for (final e in find
          .byWidgetPredicate((w) =>
              w.key is ValueKey<String> &&
              RegExp(r'^body(Day|Month)2')
                  .hasMatch((w.key! as ValueKey<String>).value))
          .evaluate())
        (e.widget.key! as ValueKey<String>).value.substring(4),
    ];

Finder _key(String key) => find.byKey(Key(key));

void main() {
  setUpAll(loadIphoneFonts);

  testWidgets('three years of days: two months of rows, then a row for each '
      'month', (tester) async {
    await _pump(tester, _dao([for (var i = 0; i < 1095; i++) i]));
    final rows = _rows(tester);
    expect(rows.where((r) => r.startsWith('Day')), hasLength(21 + 30));
    expect(rows.skip(51), [
      for (var month = 10; month > -26; month--)
        'Month${isoDate(DateTime(2026, month)).substring(0, 7)}',
    ].take(rows.length - 51));
    expect(rows.last, 'Month2023-12');
    expect(find.text('December 2026 · average 79.0 kg'), findsOneWidget);
    expect(find.text('Earlier'), findsOneWidget);
    expect(find.text('October 2026'), findsOneWidget);
    expect(
        find.descendant(
            of: _key('bodyMonth2026-10'),
            matching: find.text('Average 79.0 kg · 31 weigh-ins')),
        findsOneWidget);
  });

  testWidgets('a few days a month stay as they are, each under its month',
      (tester) async {
    await _pump(tester, _dao([for (var i = 0; i < 60; i++) i * 14]));
    expect(_rows(tester).where((r) => r.startsWith('Month')), isEmpty);
    expect(_rows(tester), hasLength(60));
    expect(find.text('October 2026'), findsOneWidget, reason: 'a heading');
  });

  testWidgets('a month of measurements only, and one weigh-in',
      (tester) async {
    final dao = _dao([for (var i = 80; i < 200; i++) i]);
    for (final day in const ['2026-10-01', '2026-10-15']) {
      dao.weightsByDate.remove(day);
      dao.measurementsByDate[day] = BodyMeasurements(day, waistCm: 84);
    }
    dao.weightsByDate
        .removeWhere((day, _) => day.startsWith('2026-10') || day == _ago(82));
    dao.weightsByDate.removeWhere((day, _) =>
        day.startsWith('2026-09') && day != '2026-09-08');
    String line(String month) {
      final text = tester
          .widgetList<Text>(find.descendant(
              of: _key('bodyMonth$month'), matching: find.byType(Text)))
          .last;
      return text.data ?? text.textSpan!.toPlainText();
    }

    await _pump(tester, dao);
    expect(line('2026-10'), '2 days with measurements');
    expect(line('2026-09'), '1 weigh-in');
    await _pump(tester, dao, locale: const Locale('zh'));
    expect(line('2026-10'), '2 天有围度记录');
    expect(line('2026-09'), '称重 1 次');
    expect(line('2026-08'), '平均 79.0 kg · 称重 31 次');
    expect(find.text('更早'), findsOneWidget);
  });

  testWidgets("a month's page: a day in it is edited and deleted, and it "
      'closes with its last day', (tester) async {
    final dao = _dao([for (var i = 0; i < 200; i++) i]);
    dao.weightsByDate.removeWhere((day, _) =>
        day.startsWith('2026-09') &&
        day != '2026-09-08' &&
        day != '2026-09-20');
    await _pump(tester, dao);
    await tester.tap(_key('bodyMonth2026-09'));
    await tester.pump(const Duration(milliseconds: 100));
    // The second tap of a double tap opens no day.
    await tester.tapAt(const Offset(196, 200));
    await tester.pumpAndSettle();
    expect(_key('bodyWeightField'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('September 2026'), findsWidgets);
    expect(_rows(tester), ['Day2026-09-20', 'Day2026-09-08']);

    await tester.tap(_key('bodyDay2026-09-08'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('bodyWeightField'), '71.5');
    await tester.tap(_key('bodySheetSave'));
    await tester.pumpAndSettle();
    expect(dao.weightsByDate['2026-09-08']!.kg, 71.5);
    expect(
        find.descendant(
            of: _key('bodyDay2026-09-08'), matching: find.text('71.5 kg')),
        findsOneWidget,
        reason: 'the page shows it at once');

    Future<void> confirm() async {
      await tester.pumpAndSettle();
      await tester.tap(_key('confirmDeleteBodyDay'));
      await tester.pumpAndSettle();
    }

    await tester.drag(_key('bodyDay2026-09-08'), const Offset(-500, 0));
    await confirm();
    expect(_rows(tester), ['Day2026-09-20']);
    // The last one from its sheet: both close, and Body is there.
    await tester.tap(_key('bodyDay2026-09-20'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bodySheetDelete'));
    await confirm();
    expect(tester.takeException(), isNull);
    expect(_key('bodyWeightField'), findsNothing);
    expect(find.text('September 2026'), findsNothing);
    expect(_key('logBodyButton'), findsOneWidget);
    expect(_key('bodyMonth2026-10'), findsOneWidget);
  });

  testWidgets('at the largest text size every weekday is short, and none '
      'breaks inside the word',
      (tester) async {
    await pumpApp(
        tester,
        BodyScreen(
            dao: _dao([for (var i = 0; i < 7; i++) i]), clock: () => _now),
        size: const Size(375, 6000), scale: 53 / 17);
    expect(tester.takeException(), isNull);
    // Dec 16 is a Wednesday, the longest; Dec 18 a Friday.
    expect(
        find.descendant(
            of: _key('bodyDay2026-12-16'), matching: find.text('Wed, Dec 16')),
        findsOneWidget);
    expect(
        find.descendant(
            of: _key('bodyDay2026-12-18'),
            matching: find.text('Fri, Dec 18')),
        findsOneWidget);
  }, skip: !haveIphoneFonts);

  testWidgets('at the largest text size no line begins with the comma after '
      'the weekday, and Measurements stays one word', (tester) async {
    for (var width = 375.0; width <= 430; width += 5) {
      final dao = _dao([for (var i = 0; i < 7; i++) i]);
      dao.measurementsByDate['2026-12-18'] =
          const BodyMeasurements('2026-12-18', waistCm: 84);
      await pumpApp(tester, BodyScreen(dao: dao, clock: () => _now),
          size: Size(width, 6000), scale: 53 / 17);
      expect(tester.takeException(), isNull);
      for (final day in ['2026-12-16', '2026-12-18']) {
        final text = tester.renderObject<RenderParagraph>(find
            .descendant(of: _key('bodyDay$day'), matching: find.byType(RichText))
            .first);
        final comma = text.text.toPlainText().indexOf(',');
        if (comma < 0) continue; // The date alone.
        double top(int at) => text
            .getBoxesForSelection(
                TextSelection(baseOffset: at, extentOffset: at + 1))
            .single
            .top;
        expect(top(comma), top(comma - 1), reason: '$day at $width');
      }
      final title = tester.renderObject<RenderParagraph>(find.descendant(
          of: find.text('Measurements').first,
          matching: find.byType(RichText),
          matchRoot: true));
      expect(title.didExceedMaxLines, isFalse);
      expect(
          title
              .getBoxesForSelection(
                  const TextSelection(baseOffset: 0, extentOffset: 12))
              .map((b) => b.top)
              .toSet(),
          hasLength(1),
          reason: 'at $width');
    }
  }, skip: !haveIphoneFonts);
}
