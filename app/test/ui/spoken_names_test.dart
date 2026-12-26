// What a screen reader is told where the screen alone would do: the name of
// a field once something is typed into it, the unit of a number, the shape
// of a chart, what a picture does when it is tapped, and the heading before
// the line under it.
import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/screens/history_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_search_page.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/profile_page.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/widgets/chain_picker_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

/// A Monday, past midday.
final _now = DateTime(2026, 12, 21, 15);

Meal _meal(String date, num kcal) => Meal(
      id: 0,
      date: date,
      time: '12:00 PM',
      timestamp: '${date}T12:00:00',
      source: 'app_manual',
      imageHash: 'h$date$kcal',
      analysis: {
        'is_food': true,
        'meal_description': 'Lunch',
        'total_calories': kcal,
      },
    );

/// What the text field that is on screen is called.
String _nameOf(WidgetTester tester, String key) => tester
    .getSemantics(find.descendant(
        of: find.byKey(Key(key)), matching: find.byType(EditableText)))
    .getSemanticsData()
    .label;

void main() {
  setUpAll(loadIphoneFonts);

  // A hint is a field's name only while the field is empty.
  group('a field with no label keeps its name once it has text', () {
    for (final (locale, name) in [
      (const Locale('en'), 'Food, meal or restaurant'),
      (const Locale('zh'), null),
    ]) {
      testWidgets('Search meals (${locale.languageCode})', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpApp(
            tester,
            MealSearchPage(
                mealNames: FakeDao().mealNames,
                openDay: (_, {revealMealId}) async {},
                now: () => _now),
            locale: locale);
        final empty = _nameOf(tester, 'mealSearchField');
        expect(empty, name ?? isNotEmpty);
        await tester.enterText(
            find.byKey(const Key('mealSearchField')), 'flat');
        await tester.pumpAndSettle();
        expect(_nameOf(tester, 'mealSearchField'), empty);
        await tester.enterText(find.byKey(const Key('mealSearchField')), '');
        await tester.pumpAndSettle();
        expect(_nameOf(tester, 'mealSearchField'), empty,
            reason: 'said one time, not by the name and the hint');
        handle.dispose();
      });
    }

    testWidgets('Dietary profile', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester,
          ProfileSettingsPage(settings: FakeSettings(dietaryProfile: 'Vegan')));
      expect(_nameOf(tester, 'dietaryProfileField'), 'Dietary Profile');
      handle.dispose();
    });

    // There the label over the field gives way to the hint in it.
    testWidgets('the API key at accessibility text sizes', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester,
          ApiKeyProviderPage(settings: FakeSettings(apiKey: 'test-key')),
          size: const Size(375, 4000), scale: 3.1);
      expect(_nameOf(tester, 'apiKeyField'), 'Gemini API key');
      handle.dispose();
    });

    testWidgets('the restaurant to look a meal up at', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(
          tester,
          Builder(
              builder: (context) => TextButton(
                  onPressed: () => showChainPickerSheet(context),
                  child: const Text('open'))));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final field = find.descendant(
          of: find.byType(ChainPickerSheet), matching: find.byType(TextField));
      String name() => tester
          .getSemantics(find.descendant(
              of: field, matching: find.byType(EditableText)))
          .getSemanticsData()
          .label;
      final empty = name();
      expect(empty, isNotEmpty);
      await tester.enterText(field, 'zzz');
      await tester.pumpAndSettle();
      expect(name(), empty);
      handle.dispose();
    });
  });

  testWidgets('an empty Today is read heading first', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(
        tester,
        Scaffold(
            body: TodayScreen(dao: FakeDao(), settings: FakeSettings())));
    final heading = find.text('No meals logged yet today.');
    final labels = spokenLabels(tester);
    final at = labels.indexOf(tester.widget<Text>(heading).data!);
    expect(at, isNonNegative, reason: '$labels');
    expect(labels.skip(at + 1).first, startsWith('Tap'), reason: '$labels');
    expect(labels.take(at).where((l) => l.startsWith('Tap')), isEmpty);
    handle.dispose();
  });

  group('the numbers of the Log sheet have their unit', () {
    for (final (locale, imperial, weight, waist) in [
      (const Locale('en'), false, 'Weight, kilograms', 'Waist, centimeters'),
      (const Locale('en'), true, 'Weight, pounds', 'Waist, inches'),
      (const Locale('zh'), false, '体重，公斤', '腰围，厘米'),
    ]) {
      testWidgets('$weight (${locale.languageCode})', (tester) async {
        final handle = tester.ensureSemantics();
        final dao = FakeDao()
          ..weightsByDate['2026-12-21'] =
              WeightEntry('2026-12-21', 71, source: 'manual');
        await pumpApp(
            tester,
            BodyScreen(
                dao: dao,
                clock: () => _now,
                settings: FakeSettings()..units = imperial ? 'imperial' : 'metric'),
            locale: locale);
        await tester.tap(find.byKey(const Key('logBodyButton')));
        await tester.pumpAndSettle();
        expect(_nameOf(tester, 'bodyWeightField'), weight);
        expect(_nameOf(tester, 'bodyWaistField'), waist);
        // The unit drawn beside the number is no stop after it.
        expect(spokenLabels(tester), isNot(contains(imperial ? 'lb' : 'kg')));
        handle.dispose();
      });
    }
  });

  group('the chart of History says its shape', () {
    Future<List<String>> charts(WidgetTester tester, Map<String, num> days,
        {Locale locale = const Locale('en'), String? range}) async {
      final dao = FakeDao();
      days.forEach((date, kcal) => dao.put(_meal(date, kcal)));
      await pumpApp(tester,
          Scaffold(body: HistoryScreen(dao: dao, clock: () => _now)),
          size: const Size(800, 5000), locale: locale);
      if (range != null) {
        await tester.tap(find.byKey(Key('historyRange$range')));
        await tester.pumpAndSettle();
      }
      return [
        for (final label in spokenLabels(tester))
          if (label.contains('highest') || label.contains('最高')) label,
      ];
    }

    // Today, still going on, is not the lowest.
    const days = {
      '2026-12-18': 1800,
      '2026-12-19': 2240,
      '2026-12-20': 1500,
      '2026-12-21': 300,
    };

    testWidgets('in English', (tester) async {
      final handle = tester.ensureSemantics();
      expect(await charts(tester, days, range: '7'), [
        'Calorie chart from Dec 18 to Dec 21: '
            'highest ~2,240 kcal (Dec 19), lowest ~1,500 kcal (Dec 20)',
      ]);
      handle.dispose();
    });

    testWidgets('in Chinese', (tester) async {
      final handle = tester.ensureSemantics();
      expect(
          await charts(tester, days, locale: const Locale('zh'), range: '7'), [
        '12月18日到12月21日的热量图：最高 ~2,240 千卡（12月19日），最低 ~1,500 千卡（12月20日）',
      ]);
      handle.dispose();
    });

    testWidgets('not of a single day, nor of weeks, which are read one by '
        'one', (tester) async {
      final handle = tester.ensureSemantics();
      expect(await charts(tester, {'2026-12-20': 1500, '2026-12-21': 300}),
          isEmpty);
      await tester.pumpWidget(const SizedBox());
      expect(
          await charts(
              tester,
              {
                for (var i = 0; i < 80; i++)
                  isoDate(DateTime(2026, 12, 21 - i)): 1000 + i,
              },
              range: '90'),
          isEmpty);
      handle.dispose();
    });
  });

  // The border of the field has one line for it: it was cut to "What did
  // you …".
  for (final locale in const [Locale('en'), Locale('zh')]) {
    testWidgets('the question over Describe is whole at the largest text '
        '(${locale.languageCode})', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, describePage(),
          size: const Size(320, 568), scale: 53 / 17, locale: locale);
      await tester.enterText(find.byKey(const Key('addTextField')), 'eggs');
      await tester.pumpAndSettle();
      final question = lookupAppLocalizations(locale).describeLabel;
      final text = tester.renderObject<RenderParagraph>(find.descendant(
          of: find.byKey(const Key('addTextField')),
          matching: find.text(question)));
      expect(text.size.width,
          greaterThanOrEqualTo(text.getMaxIntrinsicWidth(double.infinity)));
      final drawn = tester.getRect(find.ancestor(
          of: find.text(question), matching: find.byType(FittedBox)));
      expect(drawn.right, lessThanOrEqualTo(320 - 16));
      expect(_nameOf(tester, 'addTextField'), question);
      handle.dispose();
    });
  }

  testWidgets('a recent photo is a button and a picture; the handle of a '
      'sheet is a button', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(
        tester,
        AddPhotoScreen(
            services: makeServices(
                picker: FakePicker()
                  ..photos = [
                    IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'a0',
                        'a0.jpg',
                        capturedAt: DateTime(2026, 12, 21, 9)),
                  ]),
            clock: () => _now));
    final photo = spokenNodes(tester)
        .map((n) => n.getSemanticsData())
        .singleWhere((d) => d.label.startsWith('Photo 1 of 1'));
    expect(photo.flagsCollection.isButton, isTrue);
    expect(photo.flagsCollection.isImage, isTrue);

    await tester.pumpWidget(const SizedBox());
    await pumpApp(tester, BodyScreen(dao: FakeDao(), clock: () => _now));
    await tester.tap(find.byKey(const Key('logBodyButton')));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(find.byKey(const Key('sheetDragHandle'))),
        isSemantics(isButton: true, hasTapAction: true, label: 'Dismiss'));
    handle.dispose();
  });
}
