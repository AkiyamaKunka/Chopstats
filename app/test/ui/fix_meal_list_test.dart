/// Fix or delete a meal lists the newest meals: a tap opens Edit meal, which
/// changes and deletes without any AI. The page used to be an empty field
/// with a long text, and a dead end while no AI was set up.
library;

import 'package:calorie_tracker/core/coerce.dart' show addCalendarDays;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/fix_meal_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

final _en = AppLocalizationsEn();
final _field = find.byKey(const Key('fixMealField'));
final _send = find.byKey(const Key('fixMealSend'));
Finder _row(int id) => find.byKey(Key('fixMeal-$id'));

String _day(int back) => isoDate(addCalendarDays(DateTime.now(), -back));

Meal _meal(int id, int back, String time, String name, num kcal) => foodMeal(
    id: id,
    date: _day(back),
    time: time,
    source: MealSource.manualText,
    description: name,
    items: [foodItem(name, kcal)]);

void main() {
  setUpAll(loadIphoneFonts);

  late FakeDao dao;
  setUp(() => dao = FakeDao());

  Future<void> pump(WidgetTester tester,
      {FakeSettings? settings,
      FakeExecutor? executor,
      Size size = const Size(390, 844),
      double scale = 1,
      Locale locale = const Locale('en')}) async {
    final s = makeServices(
        dao: dao, settings: settings ?? FakeSettings(), executor: executor);
    await pumpApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => FixMealScreen(
                          executor: s.executor,
                          settings: s.settings,
                          services: s))),
              child: const Text('open'),
            ),
          ),
        ),
        size: size,
        scale: scale,
        locale: locale);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  bool keyboard(WidgetTester tester) => tester
      .state<EditableTextState>(
          find.descendant(of: _field, matching: find.byType(EditableText)))
      .widget
      .focusNode
      .hasFocus;

  testWidgets('the six newest meals, newest first, with day, time and '
      'calories; the keyboard stays down', (tester) async {
    for (var i = 1; i <= 7; i++) {
      dao.seed(_meal(i, 2, '0$i:00 PM', 'Soup $i', 100 * i));
    }
    dao
      ..seed(_meal(8, 1, '07:40 PM', 'Dumplings', 520))
      ..seed(_meal(9, 0, '12:05 AM', 'Coffee', 5));
    await pump(tester);
    expect(find.text(_en.fixPickHeader), findsOneWidget);
    expect(find.text('Today 12:05 AM · ~5 kcal'), findsOneWidget);
    expect(find.text('Yesterday 7:40 PM · ~520 kcal'), findsOneWidget);
    double top(int id) => tester.getTopLeft(_row(id)).dy;
    expect(top(9), lessThan(top(8)));
    expect(top(8), lessThan(top(7)));
    expect(_row(4), findsOneWidget);
    expect(_row(3), findsNothing);
    expect(keyboard(tester), isFalse);
    expect(find.text(_en.fixOlderNote), findsOneWidget,
        reason: 'the list ends, and says where the others are');
    // The list does what the long text explained.
    expect(find.text(_en.fixIntro), findsNothing);
    expect(find.text(_en.fixNamingTip), findsOneWidget);
  });

  testWidgets('a tap opens Edit meal; what was deleted there is gone from the '
      'list, and Today is told', (tester) async {
    dao
      ..seed(_meal(1, 0, '12:05 AM', 'Coffee', 5))
      ..seed(_meal(2, 0, '12:06 AM', 'Coffee again', 5));
    await pump(tester);
    final told = mealsChangedSignal.value;
    await tester.tap(_row(2));
    await tester.pumpAndSettle();
    expect(tester.widget<MealEditorScreen>(find.byType(MealEditorScreen)).meal
        ?.id, 2);
    dao.meals.removeWhere((m) => m.id == 2);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(FixMealScreen), findsOneWidget);
    expect(_row(1), findsOneWidget);
    expect(_row(2), findsNothing);
    expect(mealsChangedSignal.value, greaterThan(told));
  });

  testWidgets('no AI: the meals still open, and the field has Set up AI '
      'instead of a button that cannot work', (tester) async {
    dao.seed(_meal(1, 0, '12:05 AM', 'Coffee', 5));
    final settings = FakeSettings(apiKey: '');
    await pump(tester, settings: settings);
    expect(_send, findsNothing);
    expect(find.text(_en.outcomeNotSetUp), findsOneWidget);
    await tester.enterText(_field, 'delete the coffee');
    await tester.tap(find.byKey(const Key('fixSetUpAi')));
    await tester.pumpAndSettle();
    expect(find.byType(FixMealScreen), findsNothing);
    settings.apiKey = 'k';
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('fixSetUpAi')), findsNothing);
    expect(find.text('delete the coffee'), findsOneWidget,
        reason: 'what was typed stays');
    expect(tester.widget<FilledButton>(_send).enabled, isTrue);
    await tester.tap(find.byType(BackButton), warnIfMissed: false);
  });

  testWidgets('the button is off until something is typed', (tester) async {
    dao.seed(_meal(1, 0, '12:05 AM', 'Coffee', 5));
    await pump(tester);
    expect(tester.widget<FilledButton>(_send).enabled, isFalse);
    await tester.enterText(_field, '  ');
    await tester.pump();
    expect(tester.widget<FilledButton>(_send).enabled, isFalse);
    await tester.enterText(_field, 'it was tea');
    await tester.pump();
    expect(tester.widget<FilledButton>(_send).enabled, isTrue);
  });

  for (final (size, keyboard) in const [
    (Size(390, 844), 336.0),
    (Size(375, 667), 260.0),
    (Size(320, 568), 253.0),
  ]) {
    testWidgets('$size: a tap on the field under the meals keeps the button '
        'above the keyboard', (tester) async {
      for (var i = 1; i <= 6; i++) {
        dao.seed(_meal(i, i, '11:0$i AM', 'Soup $i', 300));
      }
      await pump(tester, size: size);
      await tester.ensureVisible(_field);
      await tester.pumpAndSettle();
      await tester.tap(_field);
      await tester.pump();
      tester.view.viewInsets =
          FakeViewPadding(bottom: keyboard * tester.view.devicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(_send).dy,
          lessThanOrEqualTo(size.height - keyboard));
      expect(tester.getTopLeft(_field).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(find.byType(AppBar)).dy));
    }, skip: !haveIphoneFonts);
  }

  testWidgets('no meals: the field with the keyboard up and the whole help',
      (tester) async {
    await pump(tester);
    expect(find.text(_en.fixPickHeader), findsNothing);
    expect(find.text(_en.fixOlderNote), findsNothing);
    expect(find.text(_en.fixIntro), findsOneWidget);
    expect(keyboard(tester), isTrue);
  });

  for (final locale in const [Locale('en'), Locale('zh')]) {
    testWidgets('${locale.languageCode}: at 320 pt and the largest text every '
        'row and the button are in reach', (tester) async {
      for (var i = 1; i <= 6; i++) {
        dao.seed(_meal(i, i, '11:0$i AM', 'Braised pork with rice $i', 1200));
      }
      await pump(tester,
          size: const Size(320, 568), scale: 53 / 17, locale: locale);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(_send);
      await tester.pumpAndSettle();
      expect(_send.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
