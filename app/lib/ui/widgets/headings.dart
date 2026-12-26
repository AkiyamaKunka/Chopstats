import 'package:flutter/widgets.dart';

/// The levels of the app's headings, for [Semantics.headingLevel].
///
/// VoiceOver and TalkBack jump from heading to heading, and both take a text
/// for one only when it has a level: Android always did, the iPhone does so
/// since Flutter 3.47 (flutter/flutter#186916). `header: true` alone gives
/// them nothing, so in this app a level stands beside every one of them
/// (test/ui/headings_test.dart).
const int pageHeadingLevel = 1;

/// A heading inside a page or a sheet: a section, a card, a day.
const int sectionHeadingLevel = 2;

/// A page's name in the title of an AppBar. The bar itself says
/// `header: true`; this adds the level.
class PageTitle extends StatelessWidget {
  const PageTitle(this.text,
      {super.key, this.onOneLine = false, this.live = false});

  final String text;

  /// Drawn smaller instead of wrapped where the bar has no room for it, as
  /// the large titles are (appLargeTitleBar).
  final bool onOneLine;

  /// Read by itself when it changes: the page goes to another day.
  final bool live;

  @override
  Widget build(BuildContext context) => Semantics(
      headingLevel: pageHeadingLevel,
      liveRegion: live,
      child: onOneLine
          ? FittedBox(fit: BoxFit.scaleDown, child: Text(text))
          : Text(text));
}
