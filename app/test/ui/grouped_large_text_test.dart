// A grouped row at the accessibility text sizes: its own words get the whole
// width. The badge, the chevron and a switch beside them left a strip in
// which names broke inside their words ('Backgrou|nd scan', 'Watc|h') on a
// 320 to 375 pt phone.
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

const double _largest = 53 / 17;

void main() {
  setUpAll(loadIphoneFonts);

  Widget rows(void Function(bool) onChanged) => Scaffold(
        body: GroupedSection(children: [
          GroupedRow(
              icon: Icons.history, title: 'Name', value: 'Value', onTap: () {}),
          GroupedToggleRow(
              icon: Icons.history,
              title: 'Switch',
              value: true,
              onChanged: onChanged),
        ]),
      );

  testWidgets('no badge and no chevron, and the switch under its name; at '
      'the default size as before', (tester) async {
    for (final (scale, large) in [(1.0, false), (_largest, true)]) {
      final handle = tester.ensureSemantics();
      final changes = <bool>[];
      await pumpApp(tester, rows(changes.add),
          size: const Size(375, 667), scale: scale);
      expect(find.byType(RowBadge), large ? findsNothing : findsNWidgets(2));
      expect(find.byIcon(Icons.chevron_right_rounded),
          large ? findsNothing : findsOneWidget);
      final name = tester.getRect(find.text('Switch'));
      final toggle = tester.getRect(find.byType(Switch));
      expect(toggle.top >= name.bottom - 0.5, large);
      expect(tester.takeException(), isNull);

      // Still one stop for a screen reader, with its name and state, and
      // still one tap on the switch or anywhere on the row.
      expect(tester.getSemantics(find.text('Switch')),
          isSemantics(label: 'Switch', isToggled: true, hasTapAction: true));
      await tester.tap(find.byType(Switch));
      await tester.tap(find.text('Switch'));
      expect(changes, [false, false]);
      expect(tester.getSemantics(find.text('Name').first),
          isSemantics(isButton: true, hasTapAction: true));
      handle.dispose();
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('no name in Settings is broken inside a word at 375 pt',
      (tester) async {
    await pumpApp(
      tester,
      Scaffold(
        body: SettingsScreen(
          settings: FakeSettings(apiKey: 'k', watcherEnabled: true)
            ..calorieGoal = 1800,
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          lastBackgroundScan: () async => DateTime.now(),
          backgroundRefreshEnabled: () async => true,
          openSystemSettings: () async {},
        ),
      ),
      size: const Size(375, 9000),
      scale: _largest,
    );
    final broken = <String>[];
    var seen = 0;
    for (final row in tester.widgetList<GroupedRow>(find.byType(GroupedRow))) {
      if (row.title.isEmpty) continue;
      seen++;
      final text = tester.renderObject<RenderParagraph>(find.descendant(
          of: find.byWidget(row), matching: find.text(row.title)).first);
      for (final word in RegExp(r'[A-Za-z]+').allMatches(row.title)) {
        final boxes = text.getBoxesForSelection(
            TextSelection(baseOffset: word.start, extentOffset: word.end));
        if ({for (final b in boxes) b.top.round()}.length > 1) {
          broken.add('${row.title}: ${word[0]}');
        }
      }
    }
    expect(seen, greaterThan(8), reason: 'premise: the page was built');
    expect(broken, isEmpty);
  }, skip: !haveIphoneFonts);
}
