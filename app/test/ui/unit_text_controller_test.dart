// A food's name in Edit meal keeps a number and its unit on one line:
// "(~140 g)" wrapped as "(~140" / "g)". Only what is drawn changes; the
// text that is saved, found, copied and read aloud stays as typed.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/unit_text_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderEditable;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _nbsp = '\u00A0';

/// What a field of [text] draws, and what it reads to a screen reader.
Future<(TextSpan, String)> _span(WidgetTester tester, String text,
    {TextRange composing = TextRange.empty, bool withComposing = true}) async {
  final controller = UnitTextController()
    ..value = TextEditingValue(text: text, composing: composing);
  addTearDown(controller.dispose);
  await tester.pumpWidget(const SizedBox());
  final span = controller.buildTextSpan(
      context: tester.element(find.byType(SizedBox)),
      style: const TextStyle(fontSize: 17),
      withComposing: withComposing);
  expect(controller.text, text, reason: 'the text itself is as typed');
  return (span, span.toPlainText(includeSemanticsLabels: false));
}

RenderEditable _field(WidgetTester tester, Finder field) => tester
    .state<EditableTextState>(
        find.descendant(of: field, matching: find.byType(EditableText)))
    .renderEditable;

/// The line the character at [offset] is drawn on, by its top.
double _line(RenderEditable field, int offset) =>
    field.getLocalRectForCaret(TextPosition(offset: offset)).top;

/// Whether [amount] is on one line in [field], which shows [text].
bool _together(RenderEditable field, String text, String amount) {
  final from = text.indexOf(amount);
  return _line(field, from) == _line(field, from + amount.length - 1);
}

void main() {
  setUpAll(loadIphoneFonts);

  for (final (text, drawn) in [
    ('Grilled chicken breast (~140 g)', 'Grilled chicken breast (~140_g)'),
    ('Steamed rice (~0.5 kg)', 'Steamed rice (~0.5_kg)'),
    ('Salt (600 mg)', 'Salt (600_mg)'),
    ('Milk (250 ml)', 'Milk (250_ml)'),
    ('Milk (250 mL)', 'Milk (250_mL)'),
    ('Water (1.5 L)', 'Water (1.5_L)'),
    ('Steak (8 oz)', 'Steak (8_oz)'),
    ('Coke (12 fl oz)', 'Coke (12_fl_oz)'),
    ('Beef (½ lb)', 'Beef (½_lb)'),
    ('Turkey (2 lbs)', 'Turkey (2_lbs)'),
    ('Bar (200 kcal)', 'Bar (200_kcal)'),
    ('Chicken 140 g with rice 180 g', 'Chicken 140_g with rice 180_g'),
    ('香煎鸡胸肉（约140 克）', '香煎鸡胸肉（约140_克）'),
    ('豆浆（约300 毫升）', '豆浆（约300_毫升）'),
    // No unit, or none after a space.
    ('Eggs (2 large)', 'Eggs (2 large)'),
    ('Dumplings (6 pieces)', 'Dumplings (6 pieces)'),
    ('5 grains bread', '5 grains bread'),
    ('Rice (~200g)', 'Rice (~200g)'),
    ('白米饭（约180克）', '白米饭（约180克）'),
    ('Vitamin B12 gummies', 'Vitamin B12 gummies'),
    ('', ''),
  ]) {
    testWidgets('"$text"', (tester) async {
      final (span, shown) = await _span(tester, text);
      expect(shown, drawn.replaceAll('_', _nbsp));
      expect(shown.length, text.length, reason: 'the caret keeps its place');
      expect(span.toPlainText(), text, reason: 'read aloud as typed');
      expect(span.style, const TextStyle(fontSize: 17));
    });
  }

  // An Android keyboard marks the word at the caret as it is typed, a
  // Chinese one what it is spelling. The lines must not move for that.
  testWidgets('what a keyboard is composing is underlined, and the units '
      'stay together', (tester) async {
    const text = 'Chicken breast (~140 g)';
    for (final composing in const [
      TextRange(start: 0, end: 7),
      TextRange(start: 21, end: 22), // the g
      TextRange(start: 17, end: 22), // 140 g
      TextRange(start: 0, end: 23),
    ]) {
      final (span, shown) = await _span(tester, text, composing: composing);
      expect(shown, 'Chicken breast (~140${_nbsp}g)', reason: '$composing');
      expect(span.toPlainText(), text, reason: '$composing');
      final underlined = StringBuffer();
      span.visitChildren((part) {
        if (part.style?.decoration == TextDecoration.underline) {
          underlined.write(part.toPlainText());
        }
        return true;
      });
      expect('$underlined', composing.textInside(text));
      // A read-only field shows no composing.
      final (plain, _) = await _span(tester, text,
          composing: composing, withComposing: false);
      expect(plain.children, isNull);
    }
  });

  testWidgets('at every width the amount is on one line, where a plain '
      'field breaks it at some', (tester) async {
    const text = 'Grilled chicken breast (~140 g)';
    Future<int> broken(TextEditingController controller) async {
      addTearDown(controller.dispose);
      var count = 0;
      for (var width = 160.0; width <= 420; width += 4) {
        await tester.pumpWidget(MaterialApp(
            theme: iphoneAppTheme(Brightness.light),
            home: Scaffold(
                body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                        width: width,
                        child: TextField(
                            controller: controller, maxLines: null))))));
        final field = _field(tester, find.byType(TextField));
        if (!_together(field, text, '140 g')) count++;
      }
      return count;
    }

    expect(await broken(TextEditingController(text: text)), greaterThan(0));
    expect(await broken(UnitTextController(text: text)), 0);
  });

  group('in Edit meal', () {
    Future<FakeDao> open(WidgetTester tester, List<String> names,
        {Size size = const Size(390, 844), double scale = 1.0}) async {
      final dao = FakeDao()
        ..seed(Meal(
          id: 1,
          date: '2026-12-04',
          time: '12:10 PM',
          timestamp: '2026-12-04T12:10:00.000',
          source: 'app_photo',
          imageHash: 'h',
          analysis: {
            'is_food': true,
            'meal_description': 'Lunch',
            'total_calories': 100 * names.length,
            'total_protein_g': 0,
            'total_carbs_g': 0,
            'total_fat_g': 0,
            'food_items': [
              for (final name in names)
                {'name': name, 'estimated_calories': 100}
            ],
          },
        ));
      await pumpApp(tester,
          MealEditorScreen(dao: dao, meal: dao.meals.first),
          size: size, scale: scale);
      return dao;
    }

    testWidgets('each food\'s amount is on one line', (tester) async {
      // Names of many lengths, so that some would break inside it.
      final names = [
        for (var i = 8; i < 32; i++)
          '${'Beef noodle soup with greens and egg'.substring(0, i)} (~140 g)'
      ];
      await open(tester, names, size: const Size(390, 6000));
      for (final (i, name) in names.indexed) {
        final field = _field(tester, find.byKey(Key('itemName$i')));
        expect(_together(field, name, '140 g'), isTrue, reason: name);
      }
    });

    testWidgets('the name is saved, found and read aloud as it was typed',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final dao = await open(tester, ['Grilled chicken breast (~140 g)']);
      expect(find.text('Grilled chicken breast (~140 g)'), findsOneWidget);
      final node = tester.getSemantics(find.descendant(
          of: find.byKey(const Key('itemName0')),
          matching: find.byType(EditableText)));
      expect(node.getSemanticsData().value, 'Grilled chicken breast (~140 g)');
      await tester.enterText(
          find.byKey(const Key('itemName0')), 'Chicken (~150 g)');
      await tester.tap(find.byKey(const Key('saveMealButton')));
      await tester.pumpAndSettle();
      final items = dao.meals.first.analysis['food_items'] as List;
      expect((items.single as Map)['name'], 'Chicken (~150 g)');
      semantics.dispose();
    });
  });
}
