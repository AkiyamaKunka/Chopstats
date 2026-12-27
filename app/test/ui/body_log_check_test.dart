// Body's log check card: what it says in both languages, when it is not
// there, its source, and Hide.
import 'dart:async' show Completer;

import 'package:calorie_tracker/core/coerce.dart' show addCalendarDays, isoDate;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/body_screen.dart';
import 'package:calorie_tracker/ui/widgets/log_check_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

/// A Monday: the eight weeks are 2026-10-26 to 2026-12-20.
final _now = DateTime(2026, 12, 21, 9);

/// 75 kg every Monday from 2026-10-26 on ([kgPerWeek] more each week), and
/// [kcal] on every day asked for.
class _Dao extends FakeDao {
  _Dao({this.kcal = 1450, this.fails = false, double kgPerWeek = 0}) {
    for (var w = 0; w < 60; w++) {
      final date = isoDate(addCalendarDays(DateTime(2026, 10, 26), 7 * w));
      weightsByDate[date] = WeightEntry(date, 75 + kgPerWeek * w);
    }
  }
  num kcal;
  final bool fails;
  final asked = <(String?, String?)>[];

  /// While set, a read of the meals waits for it.
  Completer<void>? hold;

  /// The same for a read of the weigh-ins, which fails while [broken].
  Completer<void>? holdWeights;
  bool broken = false;

  @override
  Future<List<WeightEntry>> listBodyWeights(
      String startDate, String endDate) async {
    await holdWeights?.future;
    if (broken) throw StateError('weigh-ins');
    return super.listBodyWeights(startDate, endDate);
  }

  @override
  Future<List<DayIntake>> dayIntakes({String? from, String? to}) async {
    asked.add((from, to));
    await hold?.future;
    if (fails) throw StateError('meals');
    return [
      for (var d = DateTime.parse(from!);
          isoDate(d).compareTo(to!) <= 0;
          d = addCalendarDays(d, 1))
        DayIntake(date: isoDate(d), kcal: kcal),
    ];
  }
}

final _card = find.byKey(const Key('bodyLogCheck'));
final _hide = find.byKey(const Key('bodyLogCheckHide'));
final _source = find.byKey(const Key('bodyLogCheckSource'));
final _weightCard = find.byKey(const Key('bodyWeightCard'));

Future<void> _pump(WidgetTester tester, _Dao dao, FakeSettings? settings,
        {DateTime? now,
        String lang = 'en',
        double scale = 1,
        Size size = const Size(390, 1600),
        Brightness brightness = Brightness.light}) =>
    pumpApp(
        tester,
        // The shell's Scaffold, which has the page's colour.
        Scaffold(
            key: UniqueKey(),
            body: BodyScreen(
                dao: dao, settings: settings, clock: () => now ?? _now)),
        locale: Locale(lang),
        scale: scale,
        size: size,
        brightness: brightness);

Future<void> _reload(WidgetTester tester) async {
  await tester.state<BodyScreenState>(find.byType(BodyScreen)).reload();
  await tester.pumpAndSettle();
}

/// The card's text as it is read, without what only holds a unit together.
String _said(WidgetTester tester) => tester
    .widget<RichText>(find.descendant(
        of: find.byKey(const Key('bodyLogCheckText')),
        matching: find.byType(RichText)))
    .text
    .toPlainText()
    .replaceAll('\u2060', '')
    .replaceAll('\u00a0', ' ');

void main() {
  setUpAll(loadIphoneFonts);

  testWidgets('says that the log is probably missing calories', (tester) async {
    for (final (lang, title, text, source) in const [
      (
        'en',
        'Your food log is probably missing calories',
        'In the 8 weeks to Dec 20 your food log averages ~1,450 kcal a day, '
            'and your weight stayed about the same. Nearly all adults of your '
            'weight need more than that. Oil, drinks and snacks are easy to '
            'miss. If everything is in the log, a doctor or dietitian can '
            'tell you more.',
        'Source: nature.com'
      ),
      (
        'zh',
        '饮食记录很可能少算了',
        '截至 12月20日的 8 周里，平均每天记录约 1,450 千卡，体重基本没变。'
            '和你体重相近的成年人，几乎都需要比这更多。油、饮料和零食容易漏记。'
            '如果确实都记了，可以问问医生或营养师。',
        '来源：nature.com'
      ),
    ]) {
      await _pump(tester, _Dao(), FakeSettings(), lang: lang);
      expect(find.descendant(of: _card, matching: find.text(title)),
          findsOneWidget);
      expect(_said(tester), text);
      expect(find.descendant(of: _source, matching: find.text(source)),
          findsOneWidget);
      // No percentage, no verdict on the person, nothing to aim at.
      expect(
          '$title $text',
          isNot(matches(RegExp(
              r'%|accura|you burn|your body|too low|goal|target|limit|should|'
              r'must |eat less|\bleft\b|\bover\b|'
              '准确|你的身体|偏低|目标|应该|必须|少吃|剩|超',
              caseSensitive: false))));
    }
  });

  testWidgets('no card, and no meals read, without enough weigh-ins or a store '
      'for Hide', (tester) async {
    final thin = _Dao()
      ..weightsByDate.removeWhere((d, _) => d.compareTo('2026-11-10') < 0);
    await _pump(tester, thin, FakeSettings());
    expect(_weightCard, findsOneWidget);
    expect(_card, findsNothing);
    expect(thin.asked, isEmpty);
    final dao = _Dao();
    await _pump(tester, dao, null);
    expect(_weightCard, findsOneWidget);
    expect(_card, findsNothing);
    expect(dao.asked, isEmpty);
  });

  testWidgets('no card, and no meals read, while weight falls or rises',
      (tester) async {
    for (final perWeek in const [-.5, .5]) {
      final dao = _Dao(kgPerWeek: perWeek);
      await _pump(tester, dao, FakeSettings());
      expect(_weightCard, findsOneWidget);
      expect(_card, findsNothing);
      expect(dao.asked, isEmpty);
    }
  });

  testWidgets('no card, and no meals read, next to a 7-day average that has '
      'begun to fall', (tester) async {
    final dao = _Dao(kcal: 1300);
    dao.weightsByDate.clear();
    void weigh(int day, double kg) {
      final date = isoDate(addCalendarDays(DateTime(2026, 10, 26), day));
      dao.weightsByDate[date] = WeightEntry(date, kg);
    }

    // Steady for 47 days, then the first nine of a strict diet.
    for (var d = 0; d < 56; d++) {
      weigh(d, 75 + (d.isEven ? .1 : -.1));
    }
    await _pump(tester, dao, FakeSettings());
    expect(_card, findsOneWidget);
    dao.asked.clear();
    const falling = [74.4, 73.9, 73.6, 73.3, 73.1, 72.9, 72.8, 72.6, 72.5];
    for (final (i, kg) in falling.indexed) {
      weigh(47 + i, kg);
    }
    await _reload(tester);
    expect(
        find.descendant(
            of: _weightCard,
            matching: find.textContaining(RegExp(r'^1\.7.kg less in a week'),
                findRichText: true)),
        findsOneWidget);
    expect(_card, findsNothing);
    expect(dao.asked, isEmpty);
  });

  testWidgets('no card for a log that fits: the eight weeks are read, once',
      (tester) async {
    final dao = _Dao(kcal: 2300);
    await _pump(tester, dao, FakeSettings());
    expect(dao.asked, [('2026-10-26', '2026-12-20')]);
    expect(_weightCard, findsOneWidget);
    expect(_card, findsNothing);
    // Later in the week also the days since, without today.
    final saturday = _Dao();
    await _pump(tester, saturday, FakeSettings(), now: DateTime(2026, 12, 26));
    expect(saturday.asked, [('2026-10-26', '2026-12-25')]);
    expect(_card, findsOneWidget);
  });

  testWidgets('a failed read of the meals costs the card, never the page',
      (tester) async {
    final dao = _Dao(fails: true);
    await _pump(tester, dao, FakeSettings());
    expect(dao.asked, hasLength(1));
    expect(_card, findsNothing);
    expect(_weightCard, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('follows the log at the next load', (tester) async {
    final dao = _Dao();
    await _pump(tester, dao, FakeSettings());
    expect(_card, findsOneWidget);
    dao.kcal = 2300;
    await _reload(tester);
    expect(_card, findsNothing);
    dao.kcal = 1300;
    await _reload(tester);
    expect(_said(tester), contains('~1,300 kcal a day'));
  });

  testWidgets('a load that ends after a newer one does not undo it',
      (tester) async {
    final dao = _Dao();
    // Tall: the oldest day is the last row, and the test font on Linux takes
    // more lines.
    await _pump(tester, dao, FakeSettings(), size: const Size(390, 2600));
    expect(find.byKey(const Key('bodyDay2026-10-26')), findsOneWidget);
    // This load waits for the meals. Meanwhile the first weigh-ins are
    // deleted, and the load after that needs no meals.
    final hold = dao.hold = Completer<void>();
    final body = tester.state<BodyScreenState>(find.byType(BodyScreen));
    final older = body.reload();
    await tester.pump();
    dao.weightsByDate.removeWhere((d, _) => d.compareTo('2026-12-01') < 0);
    await _reload(tester);
    expect(find.byKey(const Key('bodyDay2026-10-26')), findsNothing);
    expect(_card, findsNothing);
    hold.complete();
    await older;
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('bodyDay2026-10-26')), findsNothing);
    expect(_card, findsNothing);
  });

  testWidgets('a load that ends after a newer one failed does not take the '
      'error away', (tester) async {
    final dao = _Dao();
    await _pump(tester, dao, FakeSettings());
    final hold = dao.hold = Completer<void>();
    final older =
        tester.state<BodyScreenState>(find.byType(BodyScreen)).reload();
    await tester.pump();
    dao.broken = true;
    await _reload(tester);
    final error = find.byKey(const Key('bodyLoadError'));
    expect(error, findsOneWidget);
    hold.complete();
    await older;
    await tester.pumpAndSettle();
    expect(error, findsOneWidget);
    expect(_card, findsNothing);
    // Retry reads everything again.
    dao.broken = false;
    await tester.tap(find.byKey(const Key('bodyRetry')));
    await tester.pumpAndSettle();
    expect(error, findsNothing);
    expect(_card, findsOneWidget);
    // Nor does one that fails after a newer one put the error on its page.
    final holdWeights = dao.holdWeights = Completer<void>();
    final failing =
        tester.state<BodyScreenState>(find.byType(BodyScreen)).reload();
    await tester.pump();
    dao.holdWeights = null;
    await _reload(tester);
    dao.broken = true;
    holdWeights.complete();
    await failing;
    await tester.pumpAndSettle();
    expect(error, findsNothing);
    expect(_card, findsOneWidget);
  });

  testWidgets('Hide ends the card for good', (tester) async {
    final settings = FakeSettings();
    final dao = _Dao();
    await _pump(tester, dao, settings);
    // A load that is under way at the tap does not bring the card back.
    final hold = dao.hold = Completer<void>();
    final under =
        tester.state<BodyScreenState>(find.byType(BodyScreen)).reload();
    await tester.pump();
    await tester.tap(_hide);
    await tester.pumpAndSettle();
    expect(_card, findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(settings.logCheckHidden, isTrue);
    hold.complete();
    await under;
    await tester.pumpAndSettle();
    expect(_card, findsNothing);
    // Not after a reload and not a year later, and the meals are not read for
    // it any more.
    dao.asked.clear();
    await _reload(tester);
    expect(_card, findsNothing);
    await _pump(tester, dao, settings, now: DateTime(2027, 12, 6, 9));
    expect(_weightCard, findsOneWidget);
    expect(_card, findsNothing);
    expect(dao.asked, isEmpty);
  });

  testWidgets('the source opens in the browser, and a page that did not open '
      'says so', (tester) async {
    for (final (answer, failed) in <(Future<bool> Function(), bool)>[
      (() async => true, false),
      (() async => false, true),
      (() async => throw StateError('no browser'), true),
    ]) {
      final opened = <Uri>[];
      await pumpApp(
          tester,
          Scaffold(
              key: UniqueKey(),
              body: LogCheckCard(
                  check: (to: '2026-12-20', loggedKcal: 1450),
                  now: _now,
                  onHide: () {},
                  openUrl: (url) {
                    opened.add(url);
                    return answer();
                  })));
      await tester.tap(_source);
      await tester.pumpAndSettle();
      expect(opened,
          [Uri.parse('https://doi.org/10.1038/s43016-024-01089-5')]);
      expect(find.text('Could not open the browser.'),
          failed ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('read in one stop after the weight card, then its source, Hide '
      'and the rest', (tester) async {
    final semantics = tester.ensureSemantics();
    final dao = _Dao();
    dao.measurementsByDate['2026-12-20'] =
        const BodyMeasurements('2026-12-20', waistCm: 80);
    await _pump(tester, dao, FakeSettings(), size: const Size(390, 2400));
    final said = spokenLabels(tester);
    final at = said.indexWhere(
        (s) => s.startsWith('Your food log is probably missing calories | In '));
    expect(at, isNot(-1), reason: '$said');
    expect(said[at], endsWith('a doctor or dietitian can tell you more.'));
    expect(said.sublist(at + 1, at + 3),
        ['Source: nature.com, opens in your browser', 'Hide']);
    expect(said.indexWhere((s) => s.contains('75')), lessThan(at));
    expect(said.indexWhere((s) => s.contains('Waist')), greaterThan(at + 2));
    // The list says where it is: the weight, the check, the measurements,
    // then the History rows, without a gap or a number used twice.
    final indexes = tester
        .widgetList<IndexedSemantics>(find.byType(IndexedSemantics))
        .map((w) => w.index)
        .toList();
    expect(indexes, [for (var i = 0; i < indexes.length; i++) i]);
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('wraps at every phone width and text size', (tester) async {
    for (final lang in const ['en', 'zh']) {
      for (final width in const [320.0, 393.0, 430.0]) {
        for (final scale in const [1.0, 2.0, 3.118]) {
          await _pump(tester, _Dao(), FakeSettings(),
              lang: lang, scale: scale, size: Size(width, 6000));
          final reason = '$lang $width x$scale';
          expect(tester.takeException(), isNull, reason: reason);
          final card = tester.getRect(_card);
          for (final text in find
              .descendant(of: _card, matching: find.byType(RichText))
              .evaluate()) {
            final p = text.renderObject! as RenderParagraph;
            expect(p.didExceedMaxLines, isFalse, reason: reason);
            final at = p.localToGlobal(Offset.zero) & p.size;
            expect(card.expandToInclude(at), card, reason: reason);
          }
          expect(tester.getSize(_hide).height, greaterThanOrEqualTo(44),
              reason: reason);
          expect(tester.getSize(_source).height, greaterThanOrEqualTo(44),
              reason: reason);
        }
      }
    }
  });
}
