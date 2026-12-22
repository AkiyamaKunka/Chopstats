// A message at the largest text size, over the app's own shell: it sits
// above the tab bar and the Log button, so it has far less room than the
// screen is tall. A message of several sentences is taller than that room:
// drawn whole, its first lines, which say what happened, are off the screen
// and out of reach. So its bar ends below the status bar, and it scrolls.
//
// The sizes need no iPhone fonts: whatever the glyphs' width, the bar must
// fit, and the end of the message must be a scroll away.
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/main.dart' show messengerKey, showAppSnackbar;
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/message_time.dart';
import 'package:calorie_tracker/ui/widgets/message_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// A phone's size and its safe areas.
typedef _Phone = ({Size size, double top, double bottom});

const _Phone _iphone14 = (size: Size(390, 844), top: 47, bottom: 34);
const _Phone _iphoneSe = (size: Size(375, 667), top: 20, bottom: 0);

/// iOS's largest text size, of its standard one.
const double _largest = 53 / 17;

Future<void> _pumpShell(WidgetTester tester, _Phone phone,
    {String lang = 'en', double scale = 1}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = phone.size;
  final insets = FakeViewPadding(top: phone.top, bottom: phone.bottom);
  tester.view.padding = insets;
  tester.view.viewPadding = insets;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(CalorieTrackerApp(
      services: makeServices(settings: FakeSettings()..appLanguage = lang),
      messengerKey: messengerKey));
  await tester.pumpAndSettle();
}

/// [message] on the app's message queue, in place.
Future<void> _say(WidgetTester tester, String message) async {
  showAppSnackbar(message);
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Nothing left up or waiting for the next test.
Future<void> _untilGone(WidgetTester tester) async {
  for (var i = 0; i < 20 && find.byType(SnackBar).evaluate().isNotEmpty; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  expect(find.byType(SnackBar), findsNothing);
}

Finder get _scroll => find.descendant(
    of: find.byType(SnackBar), matching: find.byType(SingleChildScrollView));

void main() {
  for (final (name, phone) in [
    ('iPhone 14', _iphone14),
    ('iPhone SE', _iphoneSe),
  ]) {
    for (final lang in ['en', 'zh']) {
      testWidgets('[$name, $lang] at the largest text size a long message '
          'starts on the screen, and its end is a scroll away',
          (tester) async {
        final l = lookupAppLocalizations(Locale(lang));
        await _pumpShell(tester, phone, lang: lang, scale: _largest);
        for (final line in [
          l.outcomeFailedFinalMsg(l.errBadModel),
          l.outcomeFailedFinalMsg(l.errProjectBlocked),
        ]) {
          await _say(tester, line);
          expect(tester.takeException(), isNull, reason: 'off the screen');
          final button = tester.getRect(find.byKey(const Key('addMealFab')));
          final bar = tester.getRect(_scroll);
          expect(bar.top, greaterThanOrEqualTo(phone.top), reason: line);
          expect(bar.bottom, lessThanOrEqualTo(button.top), reason: line);
          Rect text() => tester.getRect(find.text(line));
          expect(text().height, greaterThan(bar.height),
              reason: 'premise: longer than its room');
          expect(text().top, bar.top, reason: 'the first line shows');
          // Half of the last line in view: it shows that there is more.
          final style = DefaultTextStyle.of(tester.element(_scroll)).style;
          final row = style.fontSize! * style.height! * _largest;
          expect(bar.height / row % 1, closeTo(0.5, 0.01));

          await tester.drag(_scroll, const Offset(0, -3000));
          await tester.pump();
          expect(text().bottom, moreOrLessEquals(bar.bottom),
              reason: 'the last line can be reached');
          await _untilGone(tester);
        }
      });
    }
  }

  testWidgets('a short message is whole at the largest text size, and stays '
      'as tall as its text', (tester) async {
    await _pumpShell(tester, _iphoneSe, scale: _largest);
    await _say(tester, 'Saved.');
    expect(tester.getRect(find.text('Saved.')), tester.getRect(_scroll));
    await _untilGone(tester);
  });

  testWidgets('at the standard text sizes a message is its text and nothing '
      'more', (tester) async {
    // Not one of the longest: the test font's letters are twice as wide as
    // the phone's.
    final l = lookupAppLocalizations(const Locale('en'));
    final line = l.outcomeFailedFinalMsg(l.errBadModel);
    for (final scale in [1.0, 23 / 17]) {
      await _pumpShell(tester, _iphoneSe, scale: scale);
      await _say(tester, line);
      expect(tester.takeException(), isNull);
      expect(find.text(line), findsOneWidget);
      expect(_scroll, findsNothing, reason: 'scale $scale');
      await _untilGone(tester);
    }
  });

  // VoiceOver and TalkBack read out the bar's live region as it comes up. A
  // scroll view has a node of its own, which would take the words out of it.
  testWidgets('a screen reader is told the whole message at every text size',
      (tester) async {
    final handle = tester.ensureSemantics();
    for (final lang in ['en', 'zh']) {
      final l = lookupAppLocalizations(Locale(lang));
      final line = l.outcomeFailedFinalMsg(l.errProjectBlocked);
      for (final scale in [1.0, _largest]) {
        await _pumpShell(tester, _iphoneSe, lang: lang, scale: scale);
        await _say(tester, line);
        expect(
            tester.getSemantics(find.descendant(
                of: find.byType(SnackBar), matching: find.byType(MessageText))),
            isSemantics(label: line, isLiveRegion: true),
            reason: '$lang, scale $scale');
        await _untilGone(tester);
      }
    }
    handle.dispose();
  });

  test('a message bar stays up for as long as its message takes to read', () {
    for (final message in ['Saved.', List.filled(40, 'word').join(' ')]) {
      final bar = messageBar(message);
      expect(bar.duration, messageTime(message));
      expect(bar.action, isNull);
      expect((bar.content as MessageText).message, message);
    }
  });
}
