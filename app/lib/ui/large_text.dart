/// One threshold for "the user picked a large accessibility text size".
///
/// Side-by-side layouts sized for normal text (a clock beside a meal title,
/// three or four number fields in one row, the date and time pills sharing
/// a line) stop fitting a 390 pt phone well before the largest iOS size
/// (AX5, ~3.1x): titles squeeze to a couple of glyphs a line and field
/// labels end in '…'. Above this scale those layouts stack instead. Text is
/// never shrunk to fit; the size is the user's choice.
library;

import 'package:flutter/widgets.dart';

/// True when [context]'s text scale is above 1.5x (iOS's accessibility
/// sizes start around there; the standard sizes top out near 1.35x).
bool isLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.5;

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
    {required int maxLines, String? ellipsis}) {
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
