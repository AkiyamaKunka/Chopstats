/// Every heading of the app has a level, so that VoiceOver and TalkBack can
/// jump to it (lib/ui/widgets/headings.dart). Flutter 3.47 stopped taking
/// `header: true` alone for a heading on the iPhone, and nothing on screen
/// shows the loss.
library;

import 'dart:io';

import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart';
import 'package:calorie_tracker/ui/widgets/headings.dart';
import 'package:calorie_tracker/ui/widgets/states.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

void main() {
  group('in the code', () {
    final sources = {
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart')) f.path: f.readAsStringSync(),
    };

    /// 'path:line' of every match of [pattern] under lib/.
    List<String> places(RegExp pattern) => [
          for (final MapEntry(key: path, value: text) in sources.entries)
            for (final m in pattern.allMatches(text))
              '$path:${'\n'.allMatches(text.substring(0, m.start)).length + 1}',
        ];

    test('a level follows every header: true', () {
      expect(places(RegExp(r'header:\s*true,')).length, greaterThan(8),
          reason: 'the pattern still finds the headings');
      expect(places(RegExp(r'header:\s*true,(?!\s*headingLevel:)')), isEmpty);
    });

    test("every AppBar's title is a PageTitle", () {
      expect(places(RegExp(r'\bAppBar\(')).length, greaterThan(8),
          reason: 'the pattern still finds the title bars');
      expect(places(RegExp(r'\bAppBar\((?!\s*title:\s*PageTitle\()')), isEmpty);
    });
  });

  group('to a screen reader', () {
    /// The level of every heading on the screen, by what is read; 0 is a
    /// header without a level. (Flutter marks the space of a large title as
    /// a header too: it reads nothing, so it is no stop.)
    Map<String, int> headings(WidgetTester tester) => {
          for (final data
              in spokenNodes(tester).map((n) => n.getSemanticsData()))
            if (data.label.isNotEmpty &&
                (data.headingLevel > 0 || data.flagsCollection.isHeader))
              data.label: data.headingLevel,
        };

    testWidgets('the title of a page and the header of a section',
        (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(
          tester,
          Scaffold(
            appBar: AppBar(title: const PageTitle('Photo coverage')),
            body: ListView(children: const [
              GroupedSection(header: 'Photos', children: [Text('a row')]),
            ]),
          ));
      expect(headings(tester), {
        'Photo coverage': pageHeadingLevel,
        'Photos': sectionHeadingLevel,
      });
      handle.dispose();
    });

    testWidgets('a large title, and an empty state under it', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(
          tester,
          Scaffold(
            body: Builder(
              builder: (context) => CustomScrollView(slivers: [
                appLargeTitleBar(context, title: 'Today'),
                const SliverToBoxAdapter(
                    child: EmptyState(
                        icon: Icons.restaurant_rounded,
                        title: 'No meals logged yet today.',
                        message: 'Tap Log to add one.')),
              ]),
            ),
          ));
      expect(headings(tester), {
        'Today': pageHeadingLevel,
        'No meals logged yet today.': sectionHeadingLevel,
      });
      handle.dispose();
    });

    testWidgets('Today without a meal: the hint is no part of the heading',
        (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, HomeShell(services: makeServices()));
      expect(headings(tester).keys, contains('No meals logged yet today.'));
      final spoken = [
        for (final node in spokenNodes(tester)) node.getSemanticsData().label
      ];
      expect(spoken[spoken.indexOf('No meals logged yet today.') + 1],
          isNotEmpty);
      handle.dispose();
    });

    testWidgets('the title of a sheet', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(
          tester,
          const Scaffold(
              body: GroupedSheet(
                  title: 'Log a meal', children: [Text('a row')])));
      expect(headings(tester), {'Log a meal': pageHeadingLevel});
      handle.dispose();
    });
  });
}
