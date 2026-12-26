/// One threshold for "the user picked a large accessibility text size".
///
/// Side-by-side layouts sized for normal text (a clock beside a meal title,
/// three or four number fields in one row, the date and time pills sharing
/// a line) stop fitting a 390 pt phone well before the largest iOS size
/// (AX5, ~3.1x): titles squeeze to a couple of glyphs a line and field
/// labels end in '…'. Above this scale those layouts stack instead. Text is
/// never shrunk to fit; the size is the user's choice. The one exception is
/// a single word wider than its column ([wholeWordStyle]).
library;

import 'dart:math' show max;

import 'package:flutter/widgets.dart';

/// True when [context]'s text scale is above 1.5x (iOS's accessibility
/// sizes start around there; the standard sizes top out near 1.35x).
bool isLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.5;

/// [text] as the label on a field's border, drawn smaller where the field is
/// too narrow for it: at the largest sizes the question was cut to "What did
/// you …", and the border has one line for it.
Widget fieldLabel(String text) =>
    FittedBox(fit: BoxFit.scaleDown, child: Text(text));

/// [address] as drawn in a text: at the large sizes, where a line may be too
/// short for it, it breaks after a dot or a slash, not inside a word. For the
/// eye only, never for a link that is opened or copied.
String addressText(BuildContext context, String address) => isLargeText(context)
    ? address.replaceAllMapped(RegExp('[./]'), (m) => '${m[0]}\u200B')
    : address;

/// [text]'s width on one line, styled as a [Text] with [style] resolves it
/// in [context] (its fonts, text size, bold text and locale): what a layout
/// needs to know before it cuts a label.
double textWidth(BuildContext context, String text, TextStyle? style) {
  final painter = _painter(context, text, style, maxLines: 1)..layout();
  try {
    return painter.maxIntrinsicWidth;
  } finally {
    painter.dispose();
  }
}

/// [style] for [text] in a column [width] wide: the user's text size, or as
/// much less as its longest word is wider than the column at that size. At
/// the largest size 'Background' has no room on a 320 pt phone, and was
/// drawn 'Backgrou|nd'. Chinese breaks between any two characters, so only
/// words of letters count. An address is no word: it breaks where it must,
/// or one long one would make a whole paragraph tiny.
TextStyle? wholeWordStyle(BuildContext context, String text, TextStyle? style,
    {required double width}) {
  final size = style?.fontSize;
  if (size == null || !isLargeText(context)) return style;
  final words = [
    for (final m in _words.allMatches(text))
      if (m[0]!.length <= 20 && !m[0]!.contains('/')) m[0]!,
  ];
  final longest = words.fold(0, (n, w) => max(n, w.length));
  var widest = 0.0;
  for (final word in words) {
    // Not every word of a paragraph: a much shorter one is not the widest.
    if (word.length < longest - 3) continue;
    widest = max(widest, textWidth(context, word, style));
  }
  // A whole pixel to spare: a line's width is rounded up.
  return widest <= width || width < 2
      ? style
      : style!.copyWith(fontSize: size * (width - 1) / widest);
}

/// A run of letters no line is broken in: up to a space, a hyphen or a
/// character of Chinese.
final RegExp _words =
    RegExp(r'[^\s\u200B\u2E80-\u9FFF\uF900-\uFAFF\uFF00-\uFFEF—-]+-?');

/// The height of a [Text] of [text] with [style] that is [width] wide, on
/// as many lines as it needs.
double textHeight(BuildContext context, String text, TextStyle? style,
    {required double width}) {
  final painter = _painter(context, text, style)..layout(maxWidth: width);
  try {
    return painter.height;
  } finally {
    painter.dispose();
  }
}

/// What can be seen of [text] in a [Text] with [style] that is [width] wide,
/// takes at most [maxLines] lines and ends in '…' when that is too little:
/// all of [text] when it fits.
String textShown(BuildContext context, String text, TextStyle? style,
    {required double width, required int maxLines}) {
  final painter =
      _painter(context, text, style, maxLines: maxLines, ellipsis: '…')
        ..layout(maxWidth: width);
  try {
    if (!painter.didExceedMaxLines) return text;
    final end =
        painter.getPositionForOffset(painter.size.bottomRight(Offset.zero));
    return text.substring(0, end.offset);
  } finally {
    painter.dispose();
  }
}

/// Lays [text] out as a [Text] with [style] does in [context].
TextPainter _painter(BuildContext context, String text, TextStyle? style,
    {int? maxLines, String? ellipsis}) {
  var resolved = DefaultTextStyle.of(context).style.merge(style);
  if (MediaQuery.boldTextOf(context)) {
    resolved = resolved.merge(const TextStyle(fontWeight: FontWeight.bold));
  }
  resolved = resolved.merge(TextStyle(
    height: MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
    letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
    wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
  ));
  return TextPainter(
    text: TextSpan(text: text, style: resolved),
    textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
    locale: Localizations.maybeLocaleOf(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: maxLines,
    ellipsis: ellipsis,
  );
}
