/// The note to the AI from the result sheet: one tap from the meal that was
/// just logged to the note's field in Edit meal, ready to type in.
library;

import 'dart:async';

import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/widgets/meal_result_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';
import 'quick_check_fixtures.dart';

final _way = find.byKey(const Key('mealResultNoteToAi'));
final _field = find.byKey(const Key('mealNoteField'));

Future<FakeDao> _open(WidgetTester tester,
    {Size size = const Size(390, 844),
    double scale = 1,
    Locale locale = const Locale('en')}) async {
  final dao = FakeDao()..seed(checkMeal(date: '2026-12-21'));
  await pumpApp(tester, const Scaffold(body: Center(child: Text('home'))),
      size: size,
      scale: scale,
      locale: locale,
      padding: const EdgeInsets.only(top: 47, bottom: 34));
  final stored = await dao.mealSnapshot(7);
  unawaited(showMealResultSheet(tester.element(find.text('home')),
      services: makeServices(dao: dao), stored: stored!));
  await tester.pumpAndSettle();
  return dao;
}

void main() {
  setUpAll(loadIphoneFonts);

  for (final (size, scale, lang) in [
    (const Size(390, 844), 1.0, 'en'),
    (const Size(390, 844), 1.0, 'zh'),
    (const Size(320, 568), 2.0, 'en'),
    (const Size(375, 667), 53 / 17, 'zh'),
  ]) {
    testWidgets('opens Edit meal with the note ready to type in: $lang, '
        '${size.width.round()} pt, text ${scale.toStringAsFixed(1)}',
        (tester) async {
      final dao =
          await _open(tester, size: size, scale: scale, locale: Locale(lang));
      await tester.ensureVisible(_way);
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: _way,
              matching: find.text(
                  lookupAppLocalizations(Locale(lang)).mealNoteHeader)),
          findsOneWidget);
      await tester.tap(_way);
      await tester.pumpAndSettle();

      expect(find.byType(MealEditorScreen), findsOneWidget);
      final typing = tester.widget<EditableText>(
          find.descendant(of: _field, matching: find.byType(EditableText)));
      expect(typing.focusNode.hasFocus, isTrue);
      final field = tester.getRect(_field);
      expect(field.top, greaterThanOrEqualTo(0));
      expect(
          field.top + 48,
          lessThan(
              tester.getRect(find.byKey(const Key('saveMealButton'))).top));

      // Nothing was typed: Back asks nothing, and the sheet is still there.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MealEditorScreen), findsNothing);
      expect(find.byType(MealResultSheet), findsOneWidget);
      expect(dao.updates, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('tapped twice in one frame, it opens once', (tester) async {
    await _open(tester);
    await tester.ensureVisible(_way);
    await tester.pumpAndSettle();
    await tester.tap(_way);
    await tester.tap(_way, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(MealEditorScreen), findsOneWidget);
  });
}
