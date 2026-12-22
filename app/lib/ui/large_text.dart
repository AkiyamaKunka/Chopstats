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
  var resolved = DefaultTextStyle.of(context).style.merge(style);
  if (MediaQuery.boldTextOf(context)) {
    resolved = resolved.merge(const TextStyle(fontWeight: FontWeight.bold));
  }
  resolved = resolved.merge(TextStyle(
    height: MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
    letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
    wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
  ));
  final painter = TextPainter(
    text: TextSpan(text: text, style: resolved),
    textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
    locale: Localizations.maybeLocaleOf(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  try {
    return painter.maxIntrinsicWidth;
  } finally {
    painter.dispose();
  }
}
