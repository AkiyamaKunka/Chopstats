/// The bar of a message without a button ([messageBar]) and the text any
/// message bar holds ([MessageText]).
library;

import 'package:flutter/material.dart';

import '../l10n.dart';
import '../large_text.dart';
import '../message_time.dart';
import '../unit_text.dart';

/// [message] in a bar without a button, up for as long as it takes to read
/// ([messageTime]).
SnackBar messageBar(String message) => SnackBar(
    duration: messageTime(message), content: MessageText(message));

/// [message], in the app language of the screen it shows on: a number keeps
/// its unit in Chinese ('已记录：… —— 约 485 千卡').
///
/// A bar grows upwards from the Log button. At the accessibility text sizes a
/// message of several sentences is taller than the room above that button:
/// its first lines, which say what happened, would be off the screen and out
/// of reach. So at those sizes the text takes up to [tallest] of the screen's
/// height and scrolls. The last line in view is cut in half, which shows that
/// there is more.
class MessageText extends StatelessWidget {
  const MessageText(this.message, {super.key});

  final String message;

  /// What the tab bar, the Log button above it and the status bar leave, also
  /// on an iPhone SE.
  static const double tallest = 0.65;

  @override
  Widget build(BuildContext context) {
    final text = unitText(context.l10n, message);
    if (!isLargeText(context)) return text;
    final style = DefaultTextStyle.of(context).style;
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize ?? 14) *
        (style.height ?? 1.4);
    final lines = MediaQuery.sizeOf(context).height * tallest / line;
    // The bar is a live region, which a screen reader reads out as it comes
    // up. A scroll view has a node of its own and would take the words out
    // of the bar's: the whole message is that node's label instead.
    return Semantics(
      label: message,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: ((lines - 0.5).floor() + 0.5) * line),
        child: SingleChildScrollView(primary: false, child: text),
      ),
    );
  }
}
