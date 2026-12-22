// Settings › AI Provider › API Key › Model (C36). The dropdown had no
// name: VoiceOver read only its value ('gemini-3.8-flash, button'), and in
// the open menu no item was selected — the model in use was marked by
// colour alone. Every other choice list says which option is current.
//
// The closed picker shows the model's name alone: with its notes, the one
// line cut the name itself. The open menu has the notes, in the app's
// language.
import 'dart:ui' show Tristate;

import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

void main() {
  Future<void> open(WidgetTester tester, FakeSettings settings,
      {Locale locale = const Locale('en')}) async {
    await pumpApp(tester, ApiKeyProviderPage(settings: settings),
        size: const Size(390, 1600), locale: locale);
  }

  SemanticsNode pickerNode(WidgetTester tester) =>
      tester.getSemantics(find.byKey(const Key('modelPicker')));

  /// The labels of the open menu's selected items.
  List<String> selectedInMenu(WidgetTester tester) => [
        for (final node in spokenNodes(tester))
          if (node.getSemanticsData().flagsCollection.isSelected ==
              Tristate.isTrue)
            node.getSemanticsData().label,
      ];

  for (final (locale, name, flash, pro, custom) in const [
    (
      Locale('en'),
      'Model',
      'gemini-3.8-flash — fast, free-tier default',
      'gemini-3.1-pro-preview — strongest, slower',
      'Custom — type a model name…',
    ),
    (
      Locale('zh'),
      '模型',
      'gemini-3.8-flash — 速度快，有免费额度，默认',
      'gemini-3.1-pro-preview — 最强，较慢',
      '自定义 — 输入模型名…',
    ),
  ]) {
    testWidgets('$locale: the picker is named Model, and its open menu marks '
        'the model in use', (tester) async {
      final handle = tester.ensureSemantics();
      final settings = FakeSettings(apiKey: 'k'); // gemini-3.8-flash
      await open(tester, settings, locale: locale);
      final closed = pickerNode(tester).getSemanticsData();
      expect(closed.label, '$name\ngemini-3.8-flash');
      expect(closed.flagsCollection.isButton, isTrue);
      expect(closed.flagsCollection.isSelected, isNot(Tristate.isTrue),
          reason: 'the closed picker is not an option');
      expect(find.text(name), findsOneWidget,
          reason: 'the name is spoken, not drawn a second time');

      await tester.tap(find.byKey(const Key('modelPicker')));
      await tester.pumpAndSettle();
      expect(selectedInMenu(tester), [flash]);
      await tester.tap(find.text(pro).last);
      await tester.pumpAndSettle();
      expect(settings.model, 'gemini-3.1-pro-preview');
      expect(pickerNode(tester).getSemanticsData().label,
          '$name\ngemini-3.1-pro-preview');

      await tester.tap(find.byKey(const Key('modelPicker')));
      await tester.pumpAndSettle();
      expect(selectedInMenu(tester), [pro]);
      handle.dispose();
    });

    testWidgets('$locale: a model of your own marks the Custom row',
        (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, FakeSettings(apiKey: 'k', model: 'my-own-model'),
          locale: locale);
      expect(pickerNode(tester).getSemanticsData().label, '$name\n$custom');
      await tester.tap(find.byKey(const Key('modelPicker')));
      await tester.pumpAndSettle();
      expect(selectedInMenu(tester), [custom]);
      handle.dispose();
    });
  }
}
