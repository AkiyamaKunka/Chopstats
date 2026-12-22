/// What a page does about its own place on the screen: closing itself and
/// nothing over it, and not taking the tap that opened it for one of its
/// own.
library;

import 'dart:async' show Timer;

import 'package:flutter/widgets.dart';

/// Closes the page of [context], unless it has closed already, and nothing
/// over it. A question can come up here while the page waits for the AI (a
/// setup link opened in another app), and the page's answer then covers it:
/// a pop would close that question, unanswered, in the page's place.
void closeOwnRoute(BuildContext context) {
  final navigator = Navigator.of(context);
  final route = ModalRoute.of(context);
  if (route == null || route.isCurrent) {
    navigator.pop();
  } else if (route.isActive) {
    navigator.removeRoute(route);
  }
}

/// For a page on which one tap logs a meal or sends a photo. The second tap
/// of a double tap on the row that opened the page lands on whatever has
/// come up under the finger, and nobody has seen that yet: the page leaves
/// a tap alone while [opening].
mixin IgnoresOpeningTap<T extends StatefulWidget> on State<T> {
  /// How long at least: the page can stand at once (animations turned off),
  /// and a second tap ends up to 300 ms (kDoubleTapTimeout) and its own
  /// press after the first.
  static const Duration atLeast = Duration(milliseconds: 400);

  late final Timer _atLeast;

  @override
  void initState() {
    super.initState();
    _atLeast = Timer(atLeast, () {});
  }

  @override
  void dispose() {
    _atLeast.cancel();
    super.dispose();
  }

  /// Whether the page is still coming up, or has only just.
  bool get opening {
    final route = ModalRoute.of(context);
    // The app's first page was not opened by a tap.
    if (route == null || route.isFirst) return false;
    return _atLeast.isActive ||
        route.animation?.status == AnimationStatus.forward;
  }
}
