/// Lines for a screen reader only: they say what the screen shows already,
/// where a sighted user sees it come.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show AccessibilityFocusBlockType;

/// A live region saying [text] in a Stack or an Overlay: it draws nothing
/// and takes no touch. A screen reader says it as it appears, and has no
/// stop at it.
class SpokenLine extends StatelessWidget {
  const SpokenLine(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Positioned(
        left: 0,
        top: 0,
        width: 1,
        height: 1,
        child: Semantics(
          container: true,
          liveRegion: true,
          accessibilityFocusBlockType: AccessibilityFocusBlockType.blockNode,
          label: text,
          child: const SizedBox.expand(),
        ),
      );
}

/// What a page or a sheet says by itself once it is open: [line], one time,
/// in a Stack with what the page shows.
///
/// A second after it opened, not at once: a screen reader reads the new
/// screen first, and that cuts a line off. Never once something is open over
/// the page, or it closes: it would be said over the next screen.
class OpeningLine extends StatefulWidget {
  const OpeningLine(this.line, {super.key});

  /// Asked for as it is said; a change after that is not said over it.
  final String Function() line;

  @override
  State<OpeningLine> createState() => _OpeningLineState();
}

class _OpeningLineState extends State<OpeningLine> {
  static const _after = Duration(seconds: 1);

  /// Long past a screen reader saying it; then the line is gone, so that it
  /// is never found later, when it may no longer hold.
  static const _stays = Duration(seconds: 10);

  late Timer _next;
  String? _said;

  @override
  void initState() {
    super.initState();
    _next = Timer(_after, () {
      setState(() => _said = widget.line());
      _next = Timer(_stays, () => setState(() => _said = null));
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) ?? true) return;
    _next.cancel();
    _said = null;
  }

  @override
  void dispose() {
    _next.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final said = _said;
    return said == null
        ? const Positioned(width: 0, height: 0, child: SizedBox.shrink())
        : SpokenLine(said);
  }
}
