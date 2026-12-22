/// The text of a food's name in Edit meal, whose field keeps a number and
/// its unit on one line: "(~140 g)" wrapped as "(~140" / "g)".
///
/// Only what is drawn changes. The space between the two is drawn as a
/// no-break space, one character for one character, so the caret and the
/// selection stay in place; the text itself (what is saved, found, copied
/// and read aloud) is as typed. With no space between them ("约140克") a
/// line can still end at the number: the word joiner that unit_text.dart
/// draws there would be one character more than the text has.
library;

import 'package:flutter/widgets.dart';

import 'unit_text.dart' show noBreakSpace;

/// The space between a number and its unit, and the one in "fl oz".
final RegExp _held = RegExp(
    r'(?<=[0-9½¼¾⅓⅔⅛⅜⅝⅞]) '
    r'(?=(?:kg|mg|g|mL|ml|L|fl oz|oz|lbs?|kcal)(?![A-Za-z])|克|毫升)'
    r'|(?<=[0-9½¼¾⅓⅔⅛⅜⅝⅞] fl) (?=oz(?![A-Za-z]))');

class UnitTextController extends TextEditingController {
  UnitTextController({super.text});

  @override
  TextSpan buildTextSpan(
      {required BuildContext context,
      TextStyle? style,
      required bool withComposing}) {
    final span = super.buildTextSpan(
        context: context, style: style, withComposing: withComposing);
    final drawn = text.replaceAll(_held, noBreakSpace);
    if (drawn == text) return span;
    // The span is the text whole, or in the parts that underline what a
    // keyboard is composing: the same parts are drawn, so that the lines do
    // not move as a word is typed.
    var at = 0;
    TextSpan redrawn(TextSpan part) {
      final from = at;
      at += part.text?.length ?? 0;
      return TextSpan(
        style: part.style,
        text: part.text == null ? null : drawn.substring(from, at),
        semanticsLabel: part.text,
        children: part.children?.cast<TextSpan>().map(redrawn).toList(),
      );
    }

    return redrawn(span);
  }
}
