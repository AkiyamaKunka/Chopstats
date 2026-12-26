// The mainland edition (core/mainland_edition.dart) says of the AI's numbers
// that they are the AI's: once under the totals of Today and of a past day,
// on the sheet after a photo, in the meal editor, in the shared day picture
// and in an exported file. Not of a meal the user typed
// (core/ai_numbers.dart), and nowhere outside the edition.
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/mainland_edition.dart';
import 'package:calorie_tracker/core/meal_correction.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/backup/backup_format.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/settings/data_section.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:calorie_tracker/ui/widgets/day_report.dart';
import 'package:calorie_tracker/ui/widgets/meal_result_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show pumpApp;
import 'fakes.dart';

const _day = '2026-11-20';
DateTime _clock() => DateTime(2026, 11, 20, 19);

const _tall = Size(390, 2600);

final _line = find.byKey(const Key('aiNumbersLine'));

String _text(String lang) =>
    lookupAppLocalizations(Locale(lang)).aiNumbersMainland;

/// A meal of the day the AI read from a photo, or one typed by hand.
Meal _meal(int id, {bool typed = false}) => foodMeal(
      id: id,
      date: _day,
      time: '12:0$id PM',
      source: typed ? MealSource.appManual : MealSource.appPhoto,
      description: 'Meal $id',
      items: [foodItem('Rice $id', 300)],
    );

FakeDao _log(List<Meal> meals) {
  final dao = FakeDao();
  meals.forEach(dao.seed);
  return dao;
}

void main() {
  tearDown(() => debugMainlandEditionOverride = null);

  test('the Chinese line has the words the rules ask for, in one piece', () {
    expect(_text('zh'), contains('AI生成'));
  });

  group('Today', () {
    Future<void> today(WidgetTester tester, List<Meal> meals,
            {String lang = 'zh'}) =>
        pumpApp(
            tester,
            Scaffold(
                body: TodayScreen(
                    key: UniqueKey(), dao: _log(meals), now: _clock)),
            size: _tall,
            locale: Locale(lang));

    for (final lang in ['zh', 'en']) {
      testWidgets('$lang: one line for the day, however many meals',
          (tester) async {
        debugMainlandEditionOverride = true;
        await today(tester, [_meal(1), _meal(2, typed: true), _meal(3)],
            lang: lang);
        expect(find.text(_text(lang)), findsOneWidget);
        expect(
            find.descendant(
                of: find.byKey(const Key('todayHero')), matching: _line),
            findsOneWidget);
      });
    }

    testWidgets('not without a number from the AI: no meal, or typed ones only',
        (tester) async {
      debugMainlandEditionOverride = true;
      await today(tester, []);
      expect(_line, findsNothing);
      await today(tester, [_meal(1, typed: true), _meal(2, typed: true)]);
      expect(_line, findsNothing);
      expect(find.text('Meal 2'), findsOneWidget);
    });

    testWidgets('not outside the edition', (tester) async {
      await today(tester, [_meal(1)]);
      expect(find.text('Meal 1'), findsOneWidget);
      expect(_line, findsNothing);
    });
  });

  testWidgets('a past day has it as Today had it', (tester) async {
    Future<void> day(List<Meal> meals) => pumpApp(
        tester,
        DayDetailScreen(
            key: UniqueKey(),
            dao: _log(meals),
            date: _day,
            now: () => _clock().add(const Duration(days: 1))),
        size: _tall,
        locale: const Locale('zh'));
    debugMainlandEditionOverride = true;
    await day([_meal(1), _meal(2, typed: true), _meal(3)]);
    expect(find.text(_text('zh')), findsOneWidget);
    // A stored row that is no food has no number in the day's total.
    await day([
      _meal(1, typed: true),
      Meal(
          id: 2,
          date: _day,
          time: '1:00 PM',
          timestamp: '${_day}T13:00:00.000',
          source: MealSource.appPhoto,
          imageHash: 'h2',
          corrected: false,
          analysis: const {'is_food': false, 'meal_description': 'A cat'}),
    ]);
    expect(find.text('A cat'), findsOneWidget);
    expect(_line, findsNothing);
    debugMainlandEditionOverride = null;
    await day([_meal(1)]);
    expect(find.text('Meal 1'), findsOneWidget);
    expect(_line, findsNothing);
  });

  testWidgets('the sheet after a photo has it under the numbers',
      (tester) async {
    Future<void> sheet(Meal meal) async {
      final dao = _log([meal]);
      await pumpApp(
          tester,
          Scaffold(
              body: MealResultSheet(
                  key: UniqueKey(),
                  services: UiServices(
                    dao: dao,
                    analyzer: FakeAnalyzer(),
                    executor: FakeExecutor(),
                    settings: FakeSettings(),
                    picker: FakePicker(),
                    requestPhotoPermission: () async => true,
                  ),
                  stored: (await dao.mealSnapshot(meal.id))!)),
          size: _tall,
          locale: const Locale('zh'));
      expect(find.byKey(const Key('mealResultCard')), findsOneWidget);
    }

    debugMainlandEditionOverride = true;
    await sheet(_meal(1));
    expect(find.text(_text('zh')), findsOneWidget);
    await sheet(_meal(1, typed: true));
    expect(_line, findsNothing);
    debugMainlandEditionOverride = null;
    await sheet(_meal(1));
    expect(_line, findsNothing);
  });

  group('the meal editor', () {
    Future<FakeExecutor> open(WidgetTester tester,
        {Meal? meal, Map<String, dynamic>? analysis}) async {
      final executor = FakeExecutor();
      await pumpApp(
          tester,
          MealEditorScreen(
              key: UniqueKey(),
              dao: _log([?meal]),
              meal: meal,
              initialAnalysis: analysis,
              settings: FakeSettings(keys: {'qwen': 'k'})..provider = 'qwen',
              noteCorrector: executor,
              now: _clock),
          size: _tall,
          locale: const Locale('zh'));
      return executor;
    }

    testWidgets('a meal of the AI says it, a typed one does not',
        (tester) async {
      debugMainlandEditionOverride = true;
      await open(tester, meal: _meal(1));
      expect(find.text(_text('zh')), findsOneWidget);
      await open(tester, meal: _meal(1, typed: true));
      expect(_line, findsNothing);
    });

    testWidgets('a new meal says it once the AI has filled it in',
        (tester) async {
      debugMainlandEditionOverride = true;
      await open(tester);
      expect(_line, findsNothing);
      await open(tester, analysis: _meal(1).analysis);
      expect(_line, findsOneWidget);
    });

    testWidgets('a typed meal says it as soon as a note changed its numbers',
        (tester) async {
      debugMainlandEditionOverride = true;
      final executor = await open(tester, meal: _meal(1, typed: true));
      executor.nextNoteOutcome = const MealNoteOutcome(
          reply: MealCorrected(MealCorrectionProposal(changed: {
        0: MealCorrectionItem(
            name: 'Rice 1', calories: 150, protein: 5, carbs: 25, fat: 3),
      })));
      await tester.enterText(
          find.byKey(const Key('mealNoteField')), 'only half the rice');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mealNoteChanges')), findsOneWidget);
      expect(_line, findsOneWidget);
    });

    testWidgets('not outside the edition', (tester) async {
      await open(tester, meal: _meal(1));
      expect(_line, findsNothing);
    });
  });

  group('the day picture', () {
    Future<void> picture(WidgetTester tester, List<Meal> meals,
            {String lang = 'zh'}) =>
        pumpApp(
            tester,
            SingleChildScrollView(
                child: DayReportCard(
                    date: _day,
                    meals: [for (final m in meals) ReportMeal(meal: m)])),
            size: _tall,
            locale: Locale(lang));

    testWidgets('says it once, for the reader who has no app', (tester) async {
      debugMainlandEditionOverride = true;
      for (final lang in ['zh', 'en']) {
        await picture(tester, [_meal(1), _meal(2)], lang: lang);
        expect(find.text(_text(lang)), findsOneWidget, reason: lang);
      }
      await picture(tester, [_meal(1, typed: true)]);
      expect(_line, findsNothing);
      await picture(tester, []);
      expect(_line, findsNothing);
    });

    testWidgets('not outside the edition', (tester) async {
      await picture(tester, [_meal(1)]);
      expect(_line, findsNothing);
    });
  });

  group('an exported file', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('ct_ai_numbers'));
    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    /// What the file says that Export hands to the share sheet.
    Future<Map<String, dynamic>> export(
        WidgetTester tester, List<Meal> meals) async {
      String? text;
      await pumpApp(
          tester,
          Scaffold(
              body: DataSection(
                  key: UniqueKey(),
                  dao: _log(meals),
                  onOpenPrivacyPolicy: () {},
                  platform: 'ios',
                  tempDir: () async => tmp,
                  shareFile: (path, _) async =>
                      text = await File(path).readAsString())),
          locale: const Locale('zh'));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('exportButton')));
        for (var i = 0; i < 150 && text == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
      return jsonDecode(text!) as Map<String, dynamic>;
    }

    testWidgets('says it beside its date, and is read as before',
        (tester) async {
      debugMainlandEditionOverride = true;
      final file = await export(tester, [_meal(1), _meal(2, typed: true)]);
      expect(file['notice'], _text('zh'));
      expect(file.keys,
          ['format', 'version', 'exported_at', 'notice', 'backup', 'tables']);
      expect(backupHeaderFromEnvelope(file)!.meals, 2);
    });

    testWidgets('not with typed meals only, nor outside the edition',
        (tester) async {
      debugMainlandEditionOverride = true;
      expect((await export(tester, [_meal(1, typed: true)])).keys,
          isNot(contains('notice')));
      debugMainlandEditionOverride = null;
      expect((await export(tester, [_meal(1)])).keys,
          ['format', 'version', 'exported_at', 'backup', 'tables']);
    });
  });
}
