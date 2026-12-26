/// What the mainland edition (core/mainland_edition.dart) never says, and
/// every text a screen shows, for the tests that hold one against the other.
library;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// The AI services the edition does not offer and the companies behind
/// them, a VPN, a server of the user's own, and the glasses by their maker.
const foreignToMainland = [
  'Gemini',
  'Google',
  'OpenAI',
  'ChatGPT',
  'GPT',
  'Claude',
  'Anthropic',
  'Grok',
  'xAI',
  'OpenRouter',
  'DeepSeek',
  '深度求索',
  'Doubao',
  '豆包',
  'GLM',
  '智谱',
  'VPN',
  'your own server',
  '你自己的服务器',
  'Meta glasses',
  'Meta 眼镜',
];

/// Which of [foreignToMainland] [text] names, in capitals or not.
List<String> foreignIn(String text) {
  final said = text.toLowerCase();
  return [
    for (final name in foreignToMainland)
      if (said.contains(name.toLowerCase())) name,
  ];
}

/// Every text on the screen now, whichever way it is said: drawn, in a
/// field, in a tooltip, or for a screen reader. What is built but out of
/// sight counts too: one can scroll to it.
Set<String> shownTexts(WidgetTester tester) {
  final texts = <String>{};
  void add(String? text) {
    if (text != null && text.trim().isNotEmpty) texts.add(text);
  }

  for (final widget in tester.allWidgets) {
    switch (widget) {
      case Text(:final data, :final textSpan, :final semanticsLabel):
        add(data ?? textSpan?.toPlainText(includePlaceholders: false));
        add(semanticsLabel);
      case RichText(:final text):
        add(text.toPlainText(includePlaceholders: false));
      case EditableText(:final controller):
        add(controller.text);
      case Tooltip(:final message, :final richMessage):
        add(message ?? richMessage?.toPlainText());
      case Semantics(:final properties):
        add(properties.label);
        add(properties.value);
        add(properties.hint);
        add(properties.tooltip);
    }
  }
  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    for (final said in [data.label, data.value, data.hint, data.tooltip]) {
      add(said);
    }
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  for (final view in tester.binding.renderViews) {
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) visit(root);
  }
  return texts;
}

/// Checks that nothing on the screen now names what the edition never says.
/// [where] is for the failure.
void expectNothingForeign(WidgetTester tester, String where) {
  final texts = shownTexts(tester);
  expect(texts, isNotEmpty, reason: '$where shows nothing at all');
  for (final text in texts) {
    expect(foreignIn(text), isEmpty, reason: '$where: "$text"');
  }
}
