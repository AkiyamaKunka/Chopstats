/// The run-7 shared components: grouped kit, states and pickers.
///
/// - RowBadge maps scheme roles to the badge tokens when it PAINTS (dark
///   badges drew a white glyph at 1.70:1), with its `color` field — what
///   tests and call sites read — unchanged (A9).
/// - Tappable cards and custom rows are buttons to VoiceOver (A11).
/// - Sections can be footer-only; separators are one physical pixel.
/// - The large-title bar's collapsed title clears the status bar.
/// - Grouped sheets lift their cells off a dark sheet.
/// - Empty states scroll at the largest text size; pickers clamp text (A6).
library;

import 'dart:math' show max, min;
import 'dart:ui' as ui;
import 'dart:ui' show Tristate;

import 'package:calorie_tracker/ui/theme/app_theme.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart';
import 'package:calorie_tracker/ui/widgets/pickers.dart';
import 'package:calorie_tracker/ui/widgets/small_spinner.dart';
import 'package:calorie_tracker/ui/widgets/states.dart';
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';

Widget _page(List<Widget> children) => Scaffold(
      body: ListView(children: children),
    );

void main() {
  group('RowBadge', () {
    for (final (b, brand, danger) in const [
      (Brightness.light, Color(0xFFA64B2A), Color(0xFFD70015)),
      (Brightness.dark, Color(0xFFB9562F), Color(0xFFFF453A)),
    ]) {
      testWidgets('$b: scheme roles paint the badge tokens, the field is '
          'unchanged', (tester) async {
        late ColorScheme scheme;
        await pumpApp(
            tester,
            Scaffold(
              body: Builder(builder: (context) {
                scheme = Theme.of(context).colorScheme;
                return Column(children: [
                  RowBadge(
                      key: const Key('brand'),
                      icon: Icons.photo,
                      color: scheme.primary),
                  RowBadge(
                      key: const Key('danger'),
                      icon: Icons.error,
                      color: scheme.error),
                  RowBadge(
                      key: const Key('neutral'),
                      icon: Icons.edit,
                      color: scheme.secondary),
                  RowBadge(
                      key: const Key('info'),
                      icon: Icons.build,
                      color: scheme.tertiary),
                  const RowBadge(
                      key: Key('custom'),
                      icon: Icons.star,
                      color: Color(0xFF123456)),
                ]);
              }),
            ),
            brightness: b);
        Color painted(String key) => (tester
                .widget<Container>(find.descendant(
                    of: find.byKey(Key(key)), matching: find.byType(Container)))
                .decoration! as BoxDecoration)
            .color!;
        final c = AppColors.forBrightness(b);
        expect(painted('brand'), brand);
        expect(painted('danger'), danger);
        expect(painted('neutral'), c.badgeNeutral);
        expect(painted('info'), c.badgeInfo);
        expect(painted('custom'), const Color(0xFF123456),
            reason: 'any other colour is used as passed');
        expect(tester.widget<RowBadge>(find.byKey(const Key('brand'))).color,
            scheme.primary,
            reason: 'call sites and tests read the role they passed');
        final glyph = tester.widget<Icon>(find.descendant(
            of: find.byKey(const Key('brand')), matching: find.byType(Icon)));
        expect(glyph.color, const Color(0xFFFFFFFF));
      });
    }
  });

  group('GroupedCard', () {
    testWidgets('with onTap: one button node, label not doubled',
        (tester) async {
      final handle = tester.ensureSemantics();
      var taps = 0;
      await pumpApp(
          tester,
          _page([
            GroupedCard(
              key: const Key('card'),
              padding: const EdgeInsets.all(16),
              onTap: () => taps++,
              child: const Text('Chicken rice bowl'),
            ),
          ]));
      final node = tester.getSemantics(find.text('Chicken rice bowl'));
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.label, 'Chicken rice bowl');
      await tester.tap(find.byKey(const Key('card')));
      expect(taps, 1);
      // The padding param wraps the child inside the cell.
      final cell = tester.getRect(find.byKey(const Key('card')));
      final text = tester.getRect(find.text('Chicken rice bowl'));
      expect(text.left - cell.left, kGroupInset + 16);
      handle.dispose();
    });

    testWidgets('without onTap: not a button', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(
          tester,
          _page([
            const GroupedCard(
                key: Key('card'), child: Text('Totals')),
          ]));
      expect(
          tester
              .getSemantics(find.text('Totals'))
              .flagsCollection
              .isButton,
          isFalse);
      handle.dispose();
    });
  });

  group('GroupedSection', () {
    testWidgets('a footer-only section renders no cell', (tester) async {
      await pumpApp(
          tester,
          _page([
            const GroupedSection(
                key: Key('s'),
                footer: 'Keys stay on this phone.',
                children: []),
          ]));
      expect(find.text('Keys stay on this phone.'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const Key('s')), matching: find.byType(Material)),
          findsNothing);
    });

    testWidgets('one-physical-pixel separators in the separator colour, '
        'header and footer in secondaryLabel', (tester) async {
      await pumpApp(
          tester,
          _page([
            const GroupedSection(
              header: 'Photos',
              footer: 'New food photos are logged automatically.',
              children: [
                GroupedRow(title: 'Watch Camera Roll'),
                GroupedRow(title: 'Catch-up window'),
              ],
            ),
          ]),
          devicePixelRatio: 3);
      final divider = tester.widget<Divider>(find.byType(Divider));
      expect(divider.thickness, closeTo(1 / 3, 1e-9));
      expect(divider.color, AppColors.light.separator);
      final header = tester.widget<Text>(find.text('Photos'));
      expect(header.style?.color, AppColors.light.secondaryLabel);
      final footer = tester.widget<Text>(
          find.text('New food photos are logged automatically.'));
      expect(footer.style?.color, AppColors.light.secondaryLabel);
    });

    // Each row sits in a semantics container of its own (C29). Unkeyed,
    // those wrappers matched by place: when a row went or came, every
    // keyed row after it was torn down and built again, its state lost,
    // where the bare Column moved it (review of C29).
    testWidgets('a keyed row keeps its state when a row before it goes or '
        'comes, as in a keyed Column', (tester) async {
      var ids = [for (var i = 0; i < 5; i++) 'd$i'];
      final states = <String, State>{};
      late StateSetter setPage;
      final kept = GlobalKey(debugLabel: 'kept');
      await pumpApp(
          tester,
          Scaffold(
            body: StatefulBuilder(builder: (context, setState) {
              setPage = setState;
              return ListView(children: [
                GroupedSection(header: 'Usual foods', children: [
                  for (final id in ids)
                    _StateProbe(key: ValueKey(id), id: id, states: states),
                  // A GlobalKey row: its wrapper's key must not be the
                  // GlobalKey again.
                  _StateProbe(key: kept, id: 'global', states: states),
                ]),
              ]);
            }),
          ));
      var before = Map.of(states);
      setPage(() => ids = ids.sublist(1));
      await tester.pumpAndSettle();
      expect(find.text('d0'), findsNothing);
      for (final id in [...ids, 'global']) {
        expect(states[id], same(before[id]), reason: '$id after d0 went');
      }
      before = Map.of(states);
      setPage(() => ids = ['n0', ...ids]);
      await tester.pumpAndSettle();
      for (final id in [...ids.skip(1), 'global']) {
        expect(states[id], same(before[id]), reason: '$id after n0 came');
      }
      // Still drawn as a section: a hairline between each two rows.
      expect(find.byType(Divider), findsNWidgets(ids.length));
      expect(tester.takeException(), isNull);
    });

    // In a list (Settings, Body, Usual foods, the Leftover picker) each
    // item is one semantics node, and everything in it that does not
    // conflict merged into it: one row with the header and the footer read
    // as ONE heading-button, 'Profile, Dietary Profile, Not set, <footer>',
    // and with more rows the footer was read inside the heading, before
    // the rows (C29).
    group('in a list, the header, each row and the footer are stops of '
        'their own, in visual order', () {
      void expectStop(WidgetTester tester, String text,
          {bool header = false, bool button = false, String? label}) {
        final data = tester.getSemantics(find.text(text)).getSemanticsData();
        expect(data.label, label ?? text, reason: '"$text" alone');
        expect(data.flagsCollection.isHeader, header, reason: text);
        expect(data.flagsCollection.isButton, button, reason: text);
        expect(data.hasAction(SemanticsAction.tap), button, reason: text);
      }

      testWidgets('one row', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpApp(
            tester,
            _page([
              GroupedSection(
                header: 'Profile',
                footer: 'Footer help text.',
                children: [
                  GroupedRow(
                      title: 'Dietary Profile', value: 'Not set', onTap: () {}),
                ],
              ),
            ]));
        expectStop(tester, 'Profile', header: true);
        expectStop(tester, 'Dietary Profile',
            button: true, label: 'Dietary Profile\nNot set');
        expectStop(tester, 'Footer help text.');
        expect(
            spokenLabels(tester),
            containsAllInOrder([
              'Profile',
              'Dietary Profile | Not set',
              'Footer help text.',
            ]));
        handle.dispose();
      });

      testWidgets('two rows, one of them not tappable', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpApp(
            tester,
            _page([
              GroupedSection(
                header: 'Report',
                footer: 'The goal footer.',
                children: [
                  GroupedRow(title: 'Daily Summary', onTap: () {}),
                  const GroupedRow(title: 'Next summary', value: '21:00'),
                ],
              ),
            ]));
        expectStop(tester, 'Report', header: true);
        expectStop(tester, 'Daily Summary', button: true);
        expectStop(tester, 'Next summary', label: 'Next summary\n21:00');
        expectStop(tester, 'The goal footer.');
        expect(
            spokenLabels(tester),
            containsAllInOrder([
              'Report',
              'Daily Summary',
              'Next summary | 21:00',
              'The goal footer.',
            ]));
        handle.dispose();
      });

      testWidgets("a row's own semantics stay with it: a custom action, a "
          'bare InkWell row', (tester) async {
        final handle = tester.ensureSemantics();
        const delete = CustomSemanticsAction(label: 'Delete');
        await pumpApp(
            tester,
            _page([
              GroupedSection(
                header: 'History',
                children: [
                  Semantics(
                    customSemanticsActions: {delete: () {}},
                    child: GroupedRow.custom(
                        onTap: () {}, child: const Text('Nov 13')),
                  ),
                ],
              ),
              GroupedSection(
                header: 'Which meal was this?',
                children: [
                  InkWell(onTap: () {}, child: const Text('Cafeteria tray')),
                ],
              ),
            ]));
        expectStop(tester, 'History', header: true);
        expectStop(tester, 'Nov 13', button: true);
        final row = tester.getSemantics(find.text('Nov 13')).getSemanticsData();
        expect(
            row.customSemanticsActionIds,
            contains(CustomSemanticsAction.getIdentifier(delete)),
            reason: "the Delete rotor action is the row's, not an unnamed "
                "parent's");
        expectStop(tester, 'Which meal was this?', header: true);
        final pick =
            tester.getSemantics(find.text('Cafeteria tray')).getSemanticsData();
        expect(pick.label, 'Cafeteria tray');
        expect(pick.hasAction(SemanticsAction.tap), isTrue);
        expect(pick.flagsCollection.isHeader, isFalse);
        expect(
            spokenLabels(tester),
            containsAllInOrder([
              'History',
              'Nov 13',
              'Which meal was this?',
              'Cafeteria tray',
            ]));
        handle.dispose();
      });
    });
  });

  // Body's history sat in one GroupedSection: every reload and tab tap
  // built and laid out a row per day logged, hundreds after a year, for
  // the three on screen (C1). The sliver form builds the rows as they
  // near the screen, and must draw and read as the Column did.
  group('SliverGroupedSection (C1)', () {
    // A Body history row: a swipe to delete, a Delete action, a button.
    Widget row(int i) => Dismissible(
          key: ValueKey('dismiss$i'),
          direction: DismissDirection.endToStart,
          background: const ColoredBox(color: Color(0xFFD70015)),
          confirmDismiss: (_) async => false,
          child: Semantics(
            customSemanticsActions: {
              const CustomSemanticsAction(label: 'Delete'): () {},
            },
            child: GroupedRow.custom(
              key: Key('row$i'),
              onTap: () {},
              child: Text('Day $i'),
            ),
          ),
        );

    Widget page({required bool sliver, int count = 4}) => Scaffold(
          body: RepaintBoundary(
            key: const Key('shot'),
            child: CustomScrollView(slivers: [
              if (sliver)
                SliverGroupedSection(
                  header: 'History',
                  footer: 'Swipe a day to delete it.',
                  separatorInset: 16,
                  itemCount: count,
                  itemBuilder: (_, i) => row(i),
                )
              else
                SliverToBoxAdapter(
                  child: GroupedSection(
                    header: 'History',
                    footer: 'Swipe a day to delete it.',
                    separatorInset: 16,
                    children: [for (var i = 0; i < count; i++) row(i)],
                  ),
                ),
            ]),
          ),
        );

    Future<Uint8List> shot(WidgetTester tester) async {
      final boundary = tester
          .renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
      return (await tester.runAsync(() async {
        final image =
            await boundary.toImage(pixelRatio: tester.view.devicePixelRatio);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return data!.buffer.asUint8List();
      }))!;
    }

    int differing(Uint8List a, Uint8List b) {
      expect(a.length, b.length);
      var n = 0;
      for (var i = 0; i < a.length; i += 4) {
        if (a[i] != b[i] ||
            a[i + 1] != b[i + 1] ||
            a[i + 2] != b[i + 2] ||
            a[i + 3] != b[i + 3]) {
          n++;
        }
      }
      return n;
    }

    // What the page looks like after [act], with the Column and with the
    // sliver: the same pixels, on an iPhone's 3x screen.
    Future<void> samePixels(WidgetTester tester, String what,
        Future<TestGesture?> Function() act, Brightness brightness) async {
      final shots = <Uint8List>[];
      for (final sliver in [false, true]) {
        await pumpApp(tester, page(sliver: sliver),
            devicePixelRatio: 3, brightness: brightness);
        final gesture = await act();
        shots.add(await shot(tester));
        await gesture?.up();
        await tester.pumpAndSettle();
      }
      expect(differing(shots[0], shots[1]), 0, reason: what);
    }

    Future<TestGesture> swipe(WidgetTester tester, String key) async {
      final g = await tester.startGesture(
          tester.getCenter(find.byKey(Key(key))));
      await g.moveBy(const Offset(-20, 0));
      await tester.pump();
      await g.moveBy(const Offset(-100, 0));
      await tester.pump();
      return g;
    }

    for (final brightness in Brightness.values) {
      testWidgets('draws what GroupedSection draws: at rest, mid-swipe on '
          'the first, a middle and the last row, a row held down '
          '($brightness)', (tester) async {
        await samePixels(tester, 'at rest', () async => null, brightness);
        for (final key in ['row0', 'row2', 'row3']) {
          await samePixels(
              tester, 'swiping $key', () => swipe(tester, key), brightness);
        }
        await samePixels(tester, 'row1 held down', () async {
          final g = await tester
              .startGesture(tester.getCenter(find.byKey(const Key('row1'))));
          await tester.pump(const Duration(milliseconds: 200));
          return g;
        }, brightness);
      });
    }

    testWidgets('scrolled: the same pixels part way and mid-list; at the '
        'end, the bottom corners within a few levels', (tester) async {
      Future<List<Uint8List>> both(double offset) async {
        final shots = <Uint8List>[];
        for (final sliver in [false, true]) {
          await pumpApp(tester, page(sliver: sliver, count: 30),
              devicePixelRatio: 3, size: const Size(390, 600));
          final position =
              tester.state<ScrollableState>(find.byType(Scrollable)).position;
          // Rows built as they come correct the estimated extent.
          do {
            position.jumpTo(min(offset, position.maxScrollExtent));
            await tester.pump();
          } while (position.pixels < min(offset, position.maxScrollExtent));
          shots.add(await shot(tester));
        }
        return shots;
      }

      int maxDifference(Uint8List a, Uint8List b) {
        var most = 0;
        for (var i = 0; i < a.length; i++) {
          most = max(most, (a[i] - b[i]).abs());
        }
        return most;
      }

      // 175.5 is half a pixel at 3x: with a layer per row, the rows were
      // drawn half a pixel off the cell there (2,152 pixels differed).
      for (final offset in [60.0, 150.0, 175.5, 400.0]) {
        final [a, b] = await both(offset);
        expect(differing(a, b), 0, reason: 'scrolled $offset');
      }
      // Scrolled to the end, with the cell running off the top of the
      // screen, the bottom corners' anti-aliasing differs by a few levels
      // in a few pixels (9, at most 13 of 255, when written): the
      // Column's Material and the sliver's decoration fill the same
      // rounded rect by different calls.
      final [a, b] = await both(double.infinity);
      expect(differing(a, b), lessThanOrEqualTo(16));
      expect(maxDifference(a, b), lessThanOrEqualTo(16));
    });

    testWidgets('builds only the rows near the screen; the last is reached '
        'by scrolling', (tester) async {
      final built = <int>{};
      await pumpApp(
          tester,
          Scaffold(
            body: CustomScrollView(slivers: [
              SliverGroupedSection(
                header: 'History',
                itemCount: 1000,
                itemBuilder: (_, i) {
                  built.add(i);
                  return row(i);
                },
              ),
            ]),
          ));
      expect(built.length, lessThan(40), reason: 'built: ${built.length}');
      await tester.scrollUntilVisible(find.byKey(const Key('row999')), 3000);
      expect(find.byKey(const Key('row999')), findsOneWidget);
      expect(find.byKey(const Key('row0')), findsNothing,
          reason: 'off screen rows are let go');
    });

    testWidgets('reads as GroupedSection reads: the header, each row with '
        'its Delete action, the footer', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, page(sliver: true, count: 2));
      expect(
          spokenLabels(tester),
          containsAllInOrder(
              ['History', 'Day 0', 'Day 1', 'Swipe a day to delete it.']));
      final header = tester.getSemantics(find.text('History'));
      expect(header.getSemanticsData().flagsCollection.isHeader, isTrue);
      expect(header.getSemanticsData().label, 'History');
      for (final i in [0, 1]) {
        final data =
            tester.getSemantics(find.byKey(Key('row$i'))).getSemanticsData();
        expect(data.label, 'Day $i');
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        expect(data.customSemanticsActionIds, hasLength(1));
      }
      handle.dispose();
    });

    testWidgets('with findItemIndex a row keeps its state when a row before '
        'it goes, as a keyed Column', (tester) async {
      var ids = [for (var i = 0; i < 5; i++) 'd$i'];
      final states = <String, State>{};
      late StateSetter setPage;
      await pumpApp(
          tester,
          Scaffold(
            body: StatefulBuilder(builder: (context, setState) {
              setPage = setState;
              return CustomScrollView(slivers: [
                SliverGroupedSection(
                  itemCount: ids.length,
                  itemBuilder: (_, i) => _StateProbe(
                      key: ValueKey(ids[i]), id: ids[i], states: states),
                  findItemIndex: (key) {
                    final i = key is ValueKey<String> ? ids.indexOf(key.value) : -1;
                    return i < 0 ? null : i;
                  },
                ),
              ]);
            }),
          ));
      final before = Map.of(states);
      setPage(() => ids = ids.sublist(1));
      await tester.pumpAndSettle();
      for (final id in ids) {
        expect(states[id], same(before[id]), reason: id);
      }
      expect(find.text('d0'), findsNothing);
    });
  });

  group('GroupedRow', () {
    testWidgets('a text row is 48 dp on Android; rounded chevron in '
        'tertiaryLabel; subtitle under the title', (tester) async {
      await pumpApp(
          tester,
          _page([
            GroupedSection(separatorInset: 16, children: [
              GroupedRow(
                  key: const Key('row'),
                  title: 'Language',
                  value: 'English',
                  onTap: () {}),
              GroupedRow(
                  key: const Key('sub'),
                  title: 'Thursday, Oct 29',
                  subtitle: const Text('2 meals'),
                  onTap: () {}),
            ]),
          ]));
      // Material's 48 dp on flutter_test's default platform, Android; 44 pt
      // on iOS (the badge row below; AppSpace.tapHeightOf).
      expect(tester.getSize(find.byKey(const Key('row'))).height, 48);
      final chevron = tester.widget<Icon>(find
          .descendant(
              of: find.byKey(const Key('row')), matching: find.byType(Icon))
          .last);
      expect(chevron.icon, Icons.chevron_right_rounded);
      expect(chevron.color, AppColors.light.tertiaryLabel);
      final title = tester.getRect(find.text('Thursday, Oct 29'));
      final sub = tester.getRect(find.text('2 meals'));
      expect(sub.top, closeTo(title.bottom + 2, 0.01));
      expect(tester.widget<RichText>(find.descendant(
              of: find.text('2 meals'), matching: find.byType(RichText)))
          .text
          .style
          ?.color, AppColors.light.secondaryLabel);
    });

    testWidgets('the value is beside the title while one line holds both, '
        'else under it, and the row reads the same', (tester) async {
      final handle = tester.ensureSemantics();
      Future<void> pump(String title, String value) => pumpApp(
          tester,
          _page([
            GroupedSection(separatorInset: 16, children: [
              GroupedRow(
                  key: const Key('row'),
                  title: title,
                  value: value,
                  onTap: () {}),
            ]),
          ]),
          size: const Size(320, 844));
      final row = find.byKey(const Key('row'));

      await pump('Scan', 'Today');
      final chevron = tester.getRect(
          find.descendant(of: row, matching: find.byType(Icon)));
      expect(tester.getCenter(find.text('Today')).dy,
          closeTo(tester.getCenter(find.text('Scan')).dy, 0.01));
      expect(tester.getRect(find.text('Today')).right,
          closeTo(chevron.left - 6, 0.01),
          reason: 'at the end of the row, as iOS has it');
      final oneLine = tester.getSize(row).height;

      // The title keeps its line; the value has the next one, from the
      // same edge.
      const title = 'Next summary', value = 'Tomorrow';
      await pump(title, value);
      final t = tester.getRect(find.text(title));
      final v = tester.getRect(find.text(value));
      expect(v.top, closeTo(t.bottom + 2, 0.01));
      expect(v.left, t.left);
      expect(tester.getSize(row).height, greaterThan(oneLine));
      expect(tester.getSemantics(row).label, '$title\n$value');
      handle.dispose();
    });

    // The app's own titles take the lines they need. A meal's name can be of
    // any length, and what is below its row needs room too.
    testWidgets('titleMaxLines cuts a title after so many lines, up to the '
        'accessibility sizes', (tester) async {
      final name = List.filled(20, 'braised pork').join(', ');
      RenderParagraph title() => tester.renderObject<RenderParagraph>(
          find.descendant(
              of: find.text(name), matching: find.byType(RichText)));
      Future<void> pump({int? maxLines, double scale = 1.0}) => pumpApp(
          tester,
          _page([
            GroupedSection(separatorInset: 16, children: [
              GroupedRow(
                  title: name, titleMaxLines: maxLines, value: '900 kcal'),
            ]),
          ]),
          scale: scale);

      for (final scale in [1.0, 1.5]) {
        await pump(maxLines: 1, scale: scale);
        final line = title().size.height;
        await pump(maxLines: 2, scale: scale);
        expect(title().size.height, closeTo(2 * line, 0.01));
        expect(title().didExceedMaxLines, isTrue);
        await pump(scale: scale);
        expect(title().size.height, greaterThan(2 * line + 1));
        expect(title().didExceedMaxLines, isFalse);
      }
      await pump(maxLines: 2, scale: 2.0);
      expect(title().didExceedMaxLines, isFalse,
          reason: 'every line there, as before');
    });

    group('row heights: the margins belong to the text (UIKit cells)', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    testWidgets('a badge row stays 44 pt; a switch adds no margins',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await pumpApp(
          tester,
          _page([
            GroupedSection(children: [
              GroupedRow(
                  key: const Key('badge'),
                  icon: Icons.photo_library,
                  title: 'Photos',
                  value: 'On',
                  onTap: () {}),
              GroupedToggleRow(
                  key: const Key('toggle'),
                  icon: Icons.notifications,
                  title: 'Daily Summary',
                  value: true,
                  onChanged: (_) {}),
            ]),
          ]));
      expect(tester.getSize(find.byKey(const Key('badge'))).height, 44,
          reason: '2 x 11 around the 29-pt badge made it 51 pt');
      // The switch keeps Material's 48-pt tap target, and no margins go
      // around it (it was 48 + 2 x 6 = 60 pt).
      expect(tester.getSize(find.byKey(const Key('toggle'))).height,
          lessThanOrEqualTo(48));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('large text: the title wraps with 12-pt margins',
        (tester) async {
      await pumpApp(
          tester,
          _page([
            const GroupedSection(children: [
              GroupedRow(
                  key: Key('row'),
                  title: 'Watch Camera Roll',
                  value: 'Off'),
            ]),
          ]),
          scale: 2.0);
      final row = tester.getRect(find.byKey(const Key('row')));
      final title = tester.getRect(find.text('Watch Camera Roll'));
      expect(title.top - row.top, closeTo(12, 0.01));
    });
  });

  testWidgets('.custom: a selected button with the accent checkmark',
        (tester) async {
      final handle = tester.ensureSemantics();
      var picked = '';
      await pumpApp(
          tester,
          _page([
            GroupedSection(separatorInset: 16, children: [
              GroupedRow.custom(
                key: const Key('zh'),
                selected: true,
                onTap: () => picked = 'zh',
                child: const Text('中文'),
              ),
              GroupedRow.custom(
                key: const Key('en'),
                onTap: () => picked = 'en',
                semanticsLabel: 'English language',
                child: const Text('English'),
              ),
            ]),
          ]));
      final zh = tester.getSemantics(find.byKey(const Key('zh')));
      expect(zh.flagsCollection.isButton, isTrue);
      expect(zh.flagsCollection.isSelected, Tristate.isTrue);
      expect(
          find.descendant(
              of: find.byKey(const Key('zh')),
              matching: find.byIcon(Icons.check_rounded)),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const Key('zh')),
              matching: find.byIcon(Icons.chevron_right_rounded)),
          findsNothing,
          reason: 'a choice shows its checkmark, not a disclosure chevron');
      expect(tester.getSemantics(find.byKey(const Key('en'))).label,
          'English language');
      await tester.tap(find.byKey(const Key('en')));
      expect(picked, 'en');
      handle.dispose();
    });
  });

  testWidgets('appLargeTitleBar: the collapsed title clears a 59-pt status '
      'bar, page colour at rest, chrome when scrolled under', (tester) async {
    // The toolbar: 48 dp on Android, 44 pt on iOS (AppSpace.tapHeightOf).
    final toolbar =
        defaultTargetPlatform == TargetPlatform.android ? 48.0 : 44.0;
    await pumpApp(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: CustomScrollView(
              slivers: [
                appLargeTitleBar(context, title: 'Settings'),
                SliverList.list(children: [
                  for (var i = 0; i < 40; i++)
                    SizedBox(height: 44, child: Text('row $i')),
                ]),
              ],
            ),
          ),
        ),
        padding: const EdgeInsets.only(top: 59));
    final bar = find.byType(AppBar);
    expect(tester.getSize(bar).height, 59 + toolbar + 28 + 41,
        reason: 'toolbar + 28 + 41 title, under the inset');
    Color background() => tester
        .widget<Material>(find
            .descendant(of: bar, matching: find.byType(Material))
            .first)
        .color!;
    expect(background(), AppColors.light.page);

    await tester.drag(find.text('row 3'), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.getSize(bar).height, 59 + toolbar);
    final collapsed = find.descendant(
        of: find.byType(NavigationToolbar), matching: find.text('Settings'));
    expect(tester.getRect(collapsed).top, greaterThanOrEqualTo(59),
        reason: 'a bare collapsedHeight of 44 put it under the status bar');
    expect(background(), AppColors.light.chrome);
  },
      variant: TargetPlatformVariant(
          const {TargetPlatform.android, TargetPlatform.iOS}));

  // At rest the bar shows the large copy of the title; the toolbar's copy,
  // the one Flutter makes a heading (and, on Android, the route's name),
  // is at opacity 0, so it reads nothing. VoiceOver got 'Today' as plain
  // text, and its Headings rotor found no page title until the bar had
  // collapsed; TalkBack's name for a pushed page was blank (C32).
  group('appLargeTitleBar: the title is a heading, at rest and collapsed',
      () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final platform in const [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets(platform.name, (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final handle = tester.ensureSemantics();
        await pumpApp(
            tester,
            Builder(
              builder: (context) => Scaffold(
                body: CustomScrollView(
                  slivers: [
                    appLargeTitleBar(context, title: 'Settings'),
                    SliverList.list(children: [
                      for (var i = 0; i < 40; i++)
                        SizedBox(height: 44, child: Text('row $i')),
                    ]),
                  ],
                ),
              ),
            ),
            padding: const EdgeInsets.only(top: 59));
        // The stops a screen reader can land on (they have a label).
        List<String> labelled(bool Function(SemanticsData) test) => [
              for (final node in spokenNodes(tester))
                if (node.getSemanticsData().label.isNotEmpty &&
                    test(node.getSemanticsData()))
                  node.getSemanticsData().label,
            ];
        final android = platform == TargetPlatform.android;
        for (final state in ['at rest', 'collapsed']) {
          if (state == 'collapsed') {
            await tester.drag(find.text('row 3'), const Offset(0, -400));
            await tester.pumpAndSettle();
          }
          expect(labelled((d) => d.label == 'Settings'), ['Settings'],
              reason: '$state: one stop reads the title');
          expect(labelled((d) => d.flagsCollection.isHeader), ['Settings'],
              reason: '$state: and it is a heading');
          expect(labelled((d) => d.flagsCollection.namesRoute),
              android ? ['Settings'] : isEmpty,
              reason: "$state: Android's name for the page, as AppBar's");
        }
        debugDefaultTargetPlatformOverride = null;
        handle.dispose();
      });
    }
  });

  // Today's small title also says what was eaten: the ring that shows it is
  // off the screen by the time the bar has collapsed.
  group('appLargeTitleBar: a note follows the small title, not the large one',
      () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final platform in const [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets(platform.name, (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final handle = tester.ensureSemantics();
        await pumpApp(
            tester,
            Scaffold(
              body: Builder(
                builder: (context) => CustomScrollView(
                  slivers: [
                    appLargeTitleBar(context,
                        title: 'Today', collapsedNote: '2,546 kcal'),
                    SliverList.list(children: [
                      for (var i = 0; i < 40; i++)
                        SizedBox(height: 44, child: Text('row $i')),
                    ]),
                  ],
                ),
              ),
            ),
            padding: const EdgeInsets.only(top: 59));
        final toolbar = find.byType(NavigationToolbar);
        final small =
            find.descendant(of: toolbar, matching: find.byType(Text));
        expect(tester.widget<Text>(small).data, 'Today · 2,546 kcal');
        expect(find.text('Today'), findsOneWidget);
        expect(find.descendant(of: toolbar, matching: find.text('Today')),
            findsNothing);
        // The headings a screen reader can land on (they have a label).
        List<String> headings() => [
              for (final node in spokenNodes(tester))
                if (node.getSemanticsData().label.isNotEmpty &&
                    node.getSemanticsData().flagsCollection.isHeader)
                  node.getSemanticsData().label,
            ];
        expect(headings(), ['Today'], reason: 'at rest');
        await tester.drag(find.text('row 3'), const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(headings(), ['Today · 2,546 kcal'], reason: 'collapsed');
        debugDefaultTargetPlatformOverride = null;
        handle.dispose();
      });
    }

    // The note is as wide as the name again and more: beside a button, at
    // the bar's largest text, it still has to fit the narrowest phone.
    for (final (locale, title, note) in [
      (const Locale('en'), 'Today', '12,546 kcal'),
      (const Locale('zh'), '今天', '12,546 千卡'),
    ]) {
      testWidgets('$locale: whole on one line at the bar\'s largest text, '
          'beside its button', (tester) async {
        await loadIphoneFonts();
        await pumpApp(
            tester,
            Scaffold(
              body: Builder(
                builder: (context) => CustomScrollView(
                  slivers: [
                    appLargeTitleBar(context,
                        title: title,
                        collapsedNote: note,
                        actions: [
                          IconButton(
                              onPressed: () {},
                              icon: const Icon(Icons.ios_share)),
                        ]),
                    const SliverToBoxAdapter(child: SizedBox(height: 2000)),
                  ],
                ),
              ),
            ),
            size: const Size(320, 568),
            locale: locale,
            scale: 3.1);
        await tester.drag(
            find.byType(CustomScrollView), const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final text = find.descendant(
            of: find.byType(NavigationToolbar), matching: find.byType(Text));
        final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: text, matching: find.byType(RichText)));
        expect(paragraph.text.toPlainText(), '$title · $note');
        expect(paragraph.didExceedMaxLines, isFalse);
        final shown = MatrixUtils.transformRect(
            paragraph.getTransformTo(null), Offset.zero & paragraph.size);
        expect(shown.left, greaterThanOrEqualTo(0));
        expect(shown.right,
            lessThanOrEqualTo(tester.getRect(find.byType(IconButton)).left));
      });
    }
  });

  // The expanded bar holds one title line. A wrapping title pushed its
  // first line up under the bar's clip: 'Your own server' at xxxLarge on a
  // 375-402 pt iPhone showed 'Your own' with its top half cut off.
  group('appLargeTitleBar: a long title stays whole on one line', () {
    setUpAll(loadIphoneFonts);
    for (final (title, locale) in [
      ('Your own server', const Locale('en')),
      ('Dietary Profile', const Locale('en')),
      ('你自己的服务器', const Locale('zh')),
    ]) {
      for (final (width, scale) in [(375.0, 1.24), (375.0, 1.35), (402.0, 3.1)]) {
        testWidgets('"$title" at ${width.toInt()} pt, ${scale}x',
            (tester) async {
          await pumpApp(
              tester,
              GroupedPage(
                  title: title, children: const [SizedBox(height: 2000)]),
              size: Size(width, 667),
              locale: locale,
              scale: scale,
              padding: const EdgeInsets.only(top: 59));
          final expanded = find
              .text(title)
              .evaluate()
              .where((e) =>
                  e.findAncestorWidgetOfExactType<NavigationToolbar>() ==
                  null)
              .single;
          // The bar hands the SAME title widget to the toolbar and the
          // flexible space, so it is told apart by its element.
          final paragraph = expanded.renderObject! as RenderParagraph;
          RenderObject? clip = paragraph.parent;
          while (clip != null && clip is! RenderClipRect) {
            clip = clip.parent;
          }
          expect(clip, isNotNull);
          final clipBox = clip! as RenderClipRect;
          final clipRect = clipBox.localToGlobal(Offset.zero) & clipBox.size;
          final textRect = MatrixUtils.transformRect(
              paragraph.getTransformTo(null), Offset.zero & paragraph.size);
          expect(textRect.top, greaterThanOrEqualTo(clipRect.top - 0.01),
              reason: 'the top of the title is not clipped');
          expect(textRect.bottom, lessThanOrEqualTo(clipRect.bottom + 0.01));
          expect(textRect.left, greaterThanOrEqualTo(0));
          expect(textRect.right, lessThanOrEqualTo(width));
          final boxes = paragraph.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: title.length));
          expect(boxes.map((b) => b.top).toSet(), hasLength(1),
              reason: 'one line, never wrapped');
        });
      }
    }
  });

  testWidgets('a grouped sheet: dark cells #2C2C2E on the #1C1C1E sheet, '
      'title2 heading', (tester) async {
    await pumpApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const Key('open'),
              onPressed: () => showGroupedSheet<void>(
                context,
                title: 'Language',
                builder: (_) => const GroupedSection(
                  key: Key('section'),
                  separatorInset: 16,
                  children: [GroupedRow(title: 'English')],
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
        brightness: Brightness.dark);
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    final cell = tester.widget<Material>(find
        .descendant(
            of: find.byKey(const Key('section')),
            matching: find.byType(Material))
        .first);
    expect(cell.color, const Color(0xFF2C2C2E));
    final sheet = tester.widget<Material>(find
        .descendant(
            of: find.byType(BottomSheet), matching: find.byType(Material))
        .first);
    expect(sheet.color, const Color(0xFF1C1C1E));
    final title = tester.widget<Text>(find.text('Language'));
    expect(title.style?.fontSize, 22);
  });

  testWidgets("a grouped sheet's footer stays in view under its scrolling "
      'content, below a line as wide as the sheet; without one there is no '
      'line', (tester) async {
    const footerKey = Key('footer');
    Widget sheet({Widget? footer}) => Scaffold(
          body: GroupedSheet(
            title: 'Meal logged',
            footer: footer,
            children: [
              for (var i = 0; i < 40; i++)
                SizedBox(height: 40, child: Text('line $i')),
            ],
          ),
        );
    await pumpApp(
        tester, sheet(footer: const SizedBox(key: footerKey, height: 60)));
    final line = find.byType(Divider);
    void expectInPlace() {
      final at = tester.getRect(find.byKey(footerKey));
      expect(at, const Rect.fromLTWH(0, 844 - 60, 390, 60));
      final drawn = tester.getRect(line);
      expect((drawn.left, drawn.right, drawn.bottom), (0, 390, at.top));
      expect(drawn.height, hairlineWidth(tester.element(line)));
      expect(tester.widget<Divider>(line).color, AppColors.light.separator);
    }

    expectInPlace();
    expect(find.text('line 0').hitTestable(), findsOneWidget);
    await tester.drag(find.byType(SingleChildScrollView),
        const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.text('line 39').hitTestable(), findsOneWidget,
        reason: 'the end of the content scrolls clear of the footer');
    expectInPlace();

    await pumpApp(tester, sheet());
    expect(line, findsNothing);
  });

  group('states', () {
    testWidgets('EmptyState.sliver scrolls at 3.1x on a 375x667 phone',
        (tester) async {
      await loadIphoneFonts();
      for (final locale in const [Locale('en'), Locale('zh')]) {
        await pumpApp(
            tester,
            Builder(
              builder: (context) => Scaffold(
                body: CustomScrollView(slivers: [
                  appLargeTitleBar(context, title: 'History'),
                  const EmptyState.sliver(
                    key: Key('empty'),
                    icon: Icons.bar_chart_rounded,
                    title: 'No meals logged in the past 30 days.',
                    message: 'Meals you log show up here, one row per day, '
                        'with a trend chart on top.',
                  ),
                ]),
              ),
            ),
            size: const Size(375, 667),
            locale: locale,
            scale: 3.1);
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('trend chart'), findsOneWidget);
      }
    });

    testWidgets('EmptyState: header title, decorative icon, tonal action',
        (tester) async {
      final handle = tester.ensureSemantics();
      var tapped = false;
      await pumpApp(
          tester,
          Scaffold(
            body: EmptyState(
              icon: Icons.restaurant_rounded,
              title: 'No meals logged yet today.',
              message: 'Tap Log to add one.',
              actionLabel: 'Log',
              onAction: () => tapped = true,
            ),
          ));
      expect(
          tester
              .getSemantics(find.text('No meals logged yet today.'))
              .flagsCollection
              .isHeader,
          isTrue);
      expect(find.byType(FilledButton), findsOneWidget);
      await tester.tap(find.text('Log'));
      expect(tapped, isTrue);
      final icon = tester.widget<Icon>(find.byIcon(Icons.restaurant_rounded));
      expect(icon.size, 44);
      expect(icon.color, AppColors.light.secondaryLabel);
      handle.dispose();
    });

    testWidgets('InlineError: danger glyph, label text, Retry', (tester) async {
      var retries = 0;
      await pumpApp(
          tester,
          Scaffold(
            body: InlineError(
                message: "Couldn't load your history.",
                onRetry: () => retries++,
                retryKey: const Key('retry')),
          ));
      expect(find.text("Couldn't load your history."), findsOneWidget);
      expect(tester.widget<Icon>(find.byIcon(Icons.error_outline_rounded)).color,
          AppColors.light.danger);
      await tester.tap(find.byKey(const Key('retry')));
      expect(retries, 1);
    });

    testWidgets('AnalyzingOverlay keeps the callers\' keys and is a live '
        'region', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(
          tester,
          const Scaffold(
            body: AnalyzingOverlay(
              label: 'Analyzing…',
              labelKey: Key('photoAnalyzingText'),
              spinnerKey: Key('photoAnalyzing'),
            ),
          ),
          settle: false);
      await tester.pump();
      expect(find.byKey(const Key('photoAnalyzingText')), findsOneWidget);
      expect(find.byKey(const Key('photoAnalyzing')), findsWidgets);
      expect(
          tester
              .getSemantics(find.byKey(const Key('photoAnalyzingText')))
              .flagsCollection
              .isLiveRegion,
          isTrue);
      handle.dispose();
    });
  });

  group('SmallSpinner', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    testWidgets('iOS: the activity indicator at the requested size',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await pumpApp(
          tester,
          const Scaffold(body: Center(child: SmallSpinner(size: 18))),
          settle: false);
      expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
      expect(tester.getSize(find.byType(SmallSpinner)), const Size(18, 18));
      expect(
          tester
              .widget<CupertinoActivityIndicator>(
                  find.byType(CupertinoActivityIndicator))
              .radius,
          9);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Android: a thin ring', (tester) async {
      await pumpApp(
          tester, const Scaffold(body: Center(child: SmallSpinner())),
          settle: false);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.getSize(find.byType(SmallSpinner)), const Size(16, 16));
    });
  });

  // Dark: the dial, the unselected hour/minute box and the selected AM/PM
  // segment were the dialog's own #2C2C2E, so they disappeared (run-7
  // review ui-shell-2).
  for (final b in Brightness.values) {
    testWidgets('time picker ($b): the dial and the hour/minute and AM/PM '
        'boxes stand off the dialog', (tester) async {
      await pumpApp(
          tester,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                  key: const Key('open'),
                  onPressed: () => showAppTimePicker(
                      context: context,
                      initialTime: const TimeOfDay(hour: 9, minute: 30)),
                  child: const Text('open')),
            ),
          ),
          brightness: b);
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      final c = b == Brightness.dark ? AppColors.dark : AppColors.light;
      final dialog = tester
          .widget<Material>(find
              .descendant(
                  of: find.byType(Dialog), matching: find.byType(Material))
              .first)
          .color;
      expect(dialog, c.elevated);
      final context = tester.element(find.byType(Dialog));
      final picker = TimePickerTheme.of(context);
      const selected = {WidgetState.selected};
      expect(picker.dialBackgroundColor, isNot(dialog));
      expect(WidgetStateProperty.resolveAs(picker.hourMinuteColor, const {}),
          isNot(dialog));
      expect(WidgetStateProperty.resolveAs(picker.hourMinuteColor, selected),
          isNot(dialog));
      expect(
          WidgetStateProperty.resolveAs(picker.dayPeriodColor, selected),
          isNot(dialog));
      expect(
          WidgetStateProperty.resolveAs(picker.dayPeriodTextColor, selected),
          c.onAccentSoft,
          reason: 'never info on elevated (4.05:1 in dark)');
      // The dial the picker PAINTS carries the themed colour.
      final dialPaint = tester
          .widgetList<CustomPaint>(find.descendant(
              of: find.byType(Dialog), matching: find.byType(CustomPaint)))
          .map((p) => p.painter)
          .where((p) => p.runtimeType.toString() == '_DialPainter')
          .single;
      expect((dialPaint as dynamic).backgroundColor, picker.dialBackgroundColor);
      if (b == Brightness.light) {
        expect(picker.dialBackgroundColor, c.fill,
            reason: 'light keeps its #EEEEF0 dial');
      }
    });
  }

  group('pickers clamp the text scale at 1.6x (A6)', () {
    Widget launcher(Future<void> Function(BuildContext) open) => Scaffold(
          body: Builder(
            builder: (context) => TextButton(
                key: const Key('open'),
                onPressed: () => open(context),
                child: const Text('open')),
          ),
        );

    testWidgets('date picker at 3.1x, zh and en, 375 pt', (tester) async {
      await loadIphoneFonts();
      for (final locale in const [Locale('zh'), Locale('en')]) {
        await pumpApp(
            tester,
            launcher((c) => showAppDatePicker(
                context: c,
                initialDate: DateTime(2026, 10, 29),
                firstDate: DateTime(2020),
                lastDate: DateTime(2026, 10, 31))),
            size: const Size(375, 667),
            locale: locale,
            scale: 3.1);
        await tester.tap(find.byKey(const Key('open')));
        await tester.pumpAndSettle();
        final grid = tester.element(find.byType(CalendarDatePicker));
        expect(MediaQuery.textScalerOf(grid).scale(1), 1.6);
        expect(tester.takeException(), isNull,
            reason: 'the zh header overflowed by 24 px unclamped');
        expect(find.text('29'), findsWidgets);
        Navigator.of(grid).pop();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('time picker at 3.1x keeps a caller builder', (tester) async {
      var builderRan = false;
      await pumpApp(
          tester,
          launcher((c) => showAppTimePicker(
                context: c,
                initialTime: const TimeOfDay(hour: 21, minute: 30),
                builder: (context, child) {
                  builderRan = true;
                  return MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(alwaysUse24HourFormat: true),
                    child: child!,
                  );
                },
              )),
          size: const Size(375, 667),
          scale: 3.1);
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(builderRan, isTrue);
      final dialog = tester.element(find.byType(TimePickerDialog));
      expect(MediaQuery.textScalerOf(dialog).scale(1), lessThanOrEqualTo(1.6));
      expect(tester.takeException(), isNull);
    });

    testWidgets('below the clamp nothing changes', (tester) async {
      await pumpApp(
          tester,
          launcher((c) => showAppDatePicker(
              context: c,
              initialDate: DateTime(2026, 10, 29),
              firstDate: DateTime(2020),
              lastDate: DateTime(2026, 10, 31))),
          scale: 1.2);
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(
          MediaQuery.textScalerOf(tester.element(find.byType(CalendarDatePicker)))
              .scale(1),
          closeTo(1.2, 1e-9));
    });
  });
}

/// A stateful row that records its State, to see it kept or rebuilt.
class _StateProbe extends StatefulWidget {
  const _StateProbe(
      {super.key, required this.id, required this.states});
  final String id;
  final Map<String, State> states;

  @override
  State<_StateProbe> createState() => _StateProbeState();
}

class _StateProbeState extends State<_StateProbe> {
  @override
  Widget build(BuildContext context) {
    widget.states[widget.id] = this;
    return SizedBox(height: 44, child: Text(widget.id));
  }
}
