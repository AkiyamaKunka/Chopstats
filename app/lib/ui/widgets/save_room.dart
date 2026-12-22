/// Edit meal's form and its Save button.
///
/// With no keyboard up the form ends above Save, which is as wide as the
/// form: nothing of the form is ever under it. A keyboard first covers that
/// room; then the form ends at the keyboard, and Save floats over it in its
/// own width, as a floating button does (the fields keep the line being
/// typed clear of it by their scrollPadding).
///
/// These widgets follow the keyboard frame by frame, so the form they hold
/// is not built again while it moves.
library;

import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// Shares the room out for the [FormAboveSave] and the [WideSave] in
/// [page], a Scaffold with Save as its floating button.
class SaveRoom extends StatelessWidget {
  const SaveRoom({super.key, required this.saveHeight, required this.page});

  /// Save's height as laid out.
  final double saveHeight;

  final Widget page;

  /// Between the form's edge and Save.
  static const double _gap = 8;

  @override
  Widget build(BuildContext context) {
    // Up to the form's edge: the system's bottom inset, the margin a
    // Scaffold leaves under a floating button, Save. Its height, not its
    // place: a snackbar may lift Save, and the form must not move with it.
    final room = MediaQuery.viewPaddingOf(context).bottom +
        kFloatingActionButtonMargin +
        saveHeight +
        _gap;
    final left = max(0.0, room - MediaQuery.viewInsetsOf(context).bottom);
    return _Shares(
      underForm: left,
      // What the room under the form does not give yet.
      atFormEnd: max(16, AppSpace.fabClearanceOf(context) - left),
      saveWidth: left /
          room *
          max(
              0,
              MediaQuery.sizeOf(context).width -
                  MediaQuery.paddingOf(context).horizontal -
                  2 * kFloatingActionButtonMargin),
      child: page,
    );
  }
}

class _Shares extends InheritedWidget {
  const _Shares(
      {required this.underForm,
      required this.atFormEnd,
      required this.saveWidth,
      required super.child});

  /// Left free under the form.
  final double underForm;

  /// Left free under the form's last line, inside the form.
  final double atFormEnd;

  /// The width Save has at least.
  final double saveWidth;

  static _Shares of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Shares>()!;

  @override
  bool updateShouldNotify(_Shares old) =>
      underForm != old.underForm ||
      atFormEnd != old.atFormEnd ||
      saveWidth != old.saveWidth;
}

/// The form: a list that ends above Save.
class FormAboveSave extends StatelessWidget {
  const FormAboveSave(
      {super.key,
      required this.controller,
      required this.top,
      required this.children});

  final ScrollController controller;

  /// The space above the first of [children].
  final double top;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final shares = _Shares.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: shares.underForm),
      child: ListView(
        controller: controller,
        // The decimal pad has no Return key: a drag of the form puts the
        // keyboard away.
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(16, top, 16, shares.atFormEnd),
        children: children,
      ),
    );
  }
}

/// Save, [child]: as wide as the form with no keyboard up.
class WideSave extends StatelessWidget {
  const WideSave({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(minWidth: _Shares.of(context).saveWidth),
        child: child,
      );
}
