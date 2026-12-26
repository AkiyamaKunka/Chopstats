// Quick check on the screen (ui/widgets/meal_check_panel.dart). The
// arithmetic is core/meal_check_logic_test.dart's; here is what the card
// does with it:
//   * it asks only what the meal offers, and shows the answers in use with
//     the amounts the AI counted;
//   * a tap shows at once, writes one meal at a time, and the last tap wins;
//   * a save that was refused, failed or came back too late never leaves an
//     answer on screen that is not stored;
//   * a screen reader hears every answer by name, and the new total once;
//   * it holds on a 320 pt phone and at the largest text size, in both
//     languages, light and dark.
import 'dart:async';
import 'dart:convert';

import 'package:calorie_tracker/core/coerce.dart';
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart';
import 'package:calorie_tracker/core/meal_check_logic.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart';
import 'package:calorie_tracker/ui/widgets/meal_check_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';

final _now = DateTime(2026, 12, 21, 12);

final _en = lookupAppLocalizations(const Locale('en'));
final _zh = lookupAppLocalizations(const Locale('zh'));

/// Pork with 24 g of oil (216 kcal), and rice: 700 kcal.
Map<String, dynamic> _dinner() => {
      'is_food': true,
      'meal_description': 'Stir-fried pork and rice',
      'total_calories': 700,
      'total_protein_g': 30,
      'total_carbs_g': 62,
      'total_fat_g': 36.5,
      'food_items': [
        {
          'name': 'Stir-fried pork (~280 g)',
          'added_fat_g': 24,
          'added_sugar_g': 0,
          'estimated_calories': 470,
          'protein_g': 26,
          'carbs_g': 12,
          'fat_g': 36,
        },
        {
          'name': 'Steamed rice (~180 g)',
          'added_fat_g': 0,
          'added_sugar_g': 0,
          'estimated_calories': 230,
          'protein_g': 4,
          'carbs_g': 50,
          'fat_g': 0.5,
        },
      ],
    };

/// The same with a milk tea that has 40 g of sugar (160 kcal): 1,060 kcal.
Map<String, dynamic> _dinnerWithTea() {
  final m = _dinner();
  (m['food_items'] as List).add({
    'name': 'Milk tea (~500 mL)',
    'added_fat_g': 0,
    'added_sugar_g': 40,
    'estimated_calories': 360,
    'protein_g': 5,
    'carbs_g': 62,
    'fat_g': 9,
  });
  return m
    ..['total_calories'] = 1060
    ..['total_protein_g'] = 35
    ..['total_carbs_g'] = 124
    ..['total_fat_g'] = 45.5;
}

/// A meal of before the AI gave the grams: only the share can be asked.
Map<String, dynamic> _older() {
  final m = _dinner();
  for (final food in m['food_items'] as List) {
    (food as Map)
      ..remove(kAddedFatKey)
      ..remove(kAddedSugarKey);
  }
  return m;
}

MealSnapshot _row(Map<String, dynamic> analysis, {int id = 7}) {
  final raw = jsonEncode(analysis);
  return (
    meal: Meal(
      id: id,
      date: '2026-12-21',
      time: '11:40 AM',
      timestamp: '2026-12-21T11:40:00',
      source: 'photo',
      imageHash: 'abc',
      analysis: jsonDecode(raw) as Map<String, dynamic>,
    ),
    rawAnalysis: raw,
    corrected: false,
  );
}

/// A screen that shows a meal and stores what the panel writes, only while
/// the meal is still the one shown: as the result sheet does it.
class _Owner extends StatefulWidget {
  const _Owner({
    super.key,
    required this.meal,
    this.enabled = true,
    this.editFirst = false,
    this.margin = EdgeInsets.zero,
  });

  final Map<String, dynamic> meal;
  final bool enabled;
  final bool editFirst;
  final EdgeInsets margin;

  @override
  State<_Owner> createState() => _OwnerState();
}

class _OwnerState extends State<_Owner> {
  late MealSnapshot shown = _row(widget.meal);

  /// What is in the database.
  late String stored = shown.rawAnalysis;

  /// Everything the panel asked to write, in order.
  final List<Map<String, dynamic>> asked = [];

  /// Each save waits for one of these, if there is one.
  final List<Completer<void>> gates = [];

  /// The next save throws.
  bool broken = false;

  /// The next save answers false though the meal is as shown.
  bool refuse = false;

  bool gone = false;

  Map<String, dynamic> get analysis =>
      jsonDecode(stored) as Map<String, dynamic>;

  void show(Map<String, dynamic> next, {int id = 7}) {
    setState(() {
      shown = _row(next, id: id);
      stored = shown.rawAnalysis;
    });
  }

  /// Written by something else, unseen by this screen.
  void changeUnseen(Map<String, dynamic> next) => stored = jsonEncode(next);

  void close() => setState(() => gone = true);

  Future<void> _saveLate(MealCheckAnswers answers) async {
    final next = answers(jsonDecode(stored) as Map<String, dynamic>);
    if (next != null) stored = jsonEncode(next);
  }

  Future<bool> _save(MealSnapshot from, Map<String, dynamic> next) async {
    asked.add(jsonDecode(jsonEncode(next)) as Map<String, dynamic>);
    if (gates.isNotEmpty) await gates.removeAt(0).future;
    if (broken) throw StateError('disk full');
    final written = !refuse && stored == from.rawAnalysis;
    if (written) stored = jsonEncode(next);
    if (mounted) setState(() => shown = _row(analysis, id: from.meal.id));
    return written;
  }

  @override
  Widget build(BuildContext context) {
    final now = shown;
    return gone
        ? const SizedBox()
        : MealCheckPanel(
            shown: now,
            save: (next) => _save(now, next),
            saveLate: _saveLate,
            enabled: widget.enabled,
            editFirst: widget.editFirst,
            margin: widget.margin,
            now: () => _now,
          );
  }
}

const _card = Key('mealCheckPanel');
const _line = Key('mealCheckLine');

void main() {
  setUpAll(loadIphoneFonts);

  Future<_OwnerState> pump(
    WidgetTester tester,
    Map<String, dynamic> meal, {
    String lang = 'en',
    Brightness brightness = Brightness.light,
    double width = 390,
    double scale = 1,
    bool enabled = true,
    bool editFirst = false,
    EdgeInsets margin = EdgeInsets.zero,
    TargetPlatform platform = TargetPlatform.android,
    bool inList = false,
    bool bold = false,
    GlobalKey<_OwnerState>? sameCard,
  }) async {
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // A new card, unless it is one that is on screen already.
    final key = sameCard ?? GlobalKey<_OwnerState>();
    final card = Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.gutter),
      child: _Owner(
          key: key,
          meal: meal,
          enabled: enabled,
          editFirst: editFirst,
          margin: margin),
    );
    await tester.pumpWidget(MaterialApp(
      locale: Locale(lang),
      theme: iphoneAppTheme(brightness, cjk: lang == 'zh')
          .copyWith(platform: platform),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale), boldText: bold),
        child: child!,
      ),
      home: Scaffold(
        // A sheet's scroll view, or a page's list.
        body: inList
            ? ListView(children: [card])
            : SingleChildScrollView(child: card),
      ),
    ));
    return key.currentState!;
  }

  Finder row(MealCheckRow r) => find.byKey(Key('mealCheck_${r.name}'));
  Finder answer(MealCheckRow r, String text) =>
      find.descendant(of: row(r), matching: find.text(text));

  Set<double> selected(WidgetTester tester, MealCheckRow r) =>
      tester.widget<SegmentedButton<double>>(row(r)).selected;

  bool takesTaps(WidgetTester tester, MealCheckRow r) =>
      tester.widget<SegmentedButton<double>>(row(r)).onSelectionChanged != null;

  MealCheck asks(Map<String, dynamic> m) => readMealCheck(m, now: _now);

  group('what it asks', () {
    testWidgets('nothing: it takes no room, whatever stands around it',
        (tester) async {
      final notFood = {..._dinner(), 'is_food': false, 'total_calories': 0};
      await pump(tester, notFood, margin: const EdgeInsets.all(20));
      expect(tester.getSize(find.byType(MealCheckPanel)).height, 0);
      expect(find.byKey(_card), findsNothing);
      expect(MealCheckPanel.offers(notFood, _now), isFalse);
      expect(MealCheckPanel.offers(_older(), _now), isTrue);
    });

    testWidgets('a meal without the AI\'s grams: only how much was eaten',
        (tester) async {
      await pump(tester, _older());
      expect(find.text(_en.mealCheckTitle), findsOneWidget);
      expect(find.text(_en.mealCheckHint), findsOneWidget);
      expect(selected(tester, MealCheckRow.share), {1.0});
      expect(row(MealCheckRow.oil), findsNothing);
      expect(row(MealCheckRow.sugar), findsNothing);
    });

    for (final l in [_en, _zh]) {
      testWidgets('all three, with what the AI counted (${l.localeName})',
          (tester) async {
        await pump(tester, _dinnerWithTea(), lang: l.localeName);
        List<String> answers(MealCheckRow r) => [
              for (final t in tester.widgetList<Text>(
                  find.descendant(of: row(r), matching: find.byType(Text))))
                t.data!,
            ];
        expect(find.text(l.mealCheckAte), findsOneWidget);
        expect(answers(MealCheckRow.share),
            ['¼', '⅓', '½', '¾', l.mealCheckAteAll]);
        expect(find.text(l.mealCheckOil), findsOneWidget);
        expect(answers(MealCheckRow.oil), [
          l.mealCheckOilNone,
          l.mealCheckOilLight,
          l.mealCheckOilNormal,
          l.mealCheckOilHeavy,
        ]);
        expect(find.text(l.mealCheckSugar), findsOneWidget);
        expect(answers(MealCheckRow.sugar),
            [l.mealCheckSugarNone, '30%', '50%', '70%', l.mealCheckSugarFull]);
        // Nothing answered: the AI's own amounts are the ones in use.
        expect(selected(tester, MealCheckRow.share), {1.0});
        expect(selected(tester, MealCheckRow.oil), {1.0});
        expect(selected(tester, MealCheckRow.sugar), {1.0});
        expect(find.text(l.mealCheckCounted('24', '216')), findsOneWidget);
        expect(find.text(l.mealCheckCounted('40', '160')), findsOneWidget);
        expect(find.byKey(_line), findsNothing);
      });
    }

    testWidgets('a stored answer is the one selected, with its amount',
        (tester) async {
      final light = withMealCheck(_dinner(), oil: 0.5, share: 0.5, now: _now)!;
      await pump(tester, light);
      expect(selected(tester, MealCheckRow.share), {0.5});
      expect(selected(tester, MealCheckRow.oil), {0.5});
      // 24 g, half of it, and half of the meal.
      expect(find.text(_en.mealCheckCounted('6', '54')), findsOneWidget);
    });

    testWidgets('a share that is none of the five: no answer is selected, '
        'and one can be given', (tester) async {
      final owner = await pump(
          tester,
          withEatenShare(_dinner(), 0.4, atIso: '2026-12-21T17:00:00.000Z'));
      expect(owner.analysis['total_calories'], 280);
      expect(selected(tester, MealCheckRow.share), isEmpty);
      await tester.tap(answer(MealCheckRow.share, '½'));
      await tester.pumpAndSettle();
      expect(selected(tester, MealCheckRow.share), {0.5});
      expect(owner.analysis['total_calories'], 350);
    });

    test('a share is drawn as a sign and spoken as a word', () {
      for (final (share, sign, en, zh) in [
        (0.25, '¼', 'a quarter', '四分之一'),
        (1 / 3, '⅓', 'a third', '三分之一'),
        (1 - 2 / 3, '⅓', 'a third', '三分之一'),
        (0.5, '½', 'half', '一半'),
        (0.75, '¾', 'three quarters', '四分之三'),
        (0.4, '40%', '40%', '40%'),
      ]) {
        expect((mealShareText(_en, share), mealShareText(_zh, share)),
            (sign, sign));
        expect((mealShareSpoken(_en, share), mealShareSpoken(_zh, share)),
            (en, zh));
      }
      expect((mealShareText(_en, 1), mealShareSpoken(_en, 1)), ('All', 'all'));
      expect((mealShareText(_zh, 1), mealShareSpoken(_zh, 1)), ('全部', '全部'));
    });
  });

  group('a tap', () {
    testWidgets('shows at once and writes what the rules work out',
        (tester) async {
      final owner = await pump(tester, _dinner());
      final gate = Completer<void>();
      owner.gates.add(gate);
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilLight));
      await tester.pump();
      // The save has not finished.
      expect(selected(tester, MealCheckRow.oil), {0.5});
      expect(find.text(_en.mealCheckCounted('12', '108')), findsOneWidget);
      expect(find.byKey(_line), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(owner.asked, hasLength(1));
      expect(owner.analysis['total_calories'], 592);
      expect(selected(tester, MealCheckRow.oil), {0.5});
      expect(tester.widget<Text>(find.byKey(_line)).data,
          _en.mealNoteTotalChange('700', '592'));
    });

    testWidgets('half, then three quarters, then all: always of the whole',
        (tester) async {
      final owner = await pump(tester, _dinner());
      final before = owner.stored;
      for (final (tap, kcal) in [('½', 350), ('¾', 525), ('All', 700)]) {
        await tester.tap(answer(MealCheckRow.share, tap));
        await tester.pumpAndSettle();
        expect(owner.analysis['total_calories'], kcal);
      }
      expect(owner.stored, before, reason: 'All is the stored meal again');
      expect(tester.widget<Text>(find.byKey(_line)).data,
          _en.mealNoteTotalChange('525', '700'));
    });

    testWidgets('after another keeps the card as tall as it is: nothing under '
        'it jumps', (tester) async {
      // In the test font, wider than the iPhone's, the amounts would wrap on
      // a phone, and '0 g' on fewer lines than '24 g'.
      final owner = await pump(tester, _dinnerWithTea(),
          width: haveIphoneFonts ? 390 : 1000);
      await tester.tap(answer(MealCheckRow.share, '½'));
      await tester.pumpAndSettle();
      final height = tester.getSize(find.byKey(_card)).height;
      for (final (r, text) in [
        (MealCheckRow.share, 'All'),
        (MealCheckRow.oil, _en.mealCheckOilNone),
        (MealCheckRow.sugar, '30%'),
      ]) {
        final gate = Completer<void>();
        owner.gates.add(gate);
        await tester.tap(answer(r, text));
        for (var frame = 0; frame < 8; frame++) {
          if (frame == 3) gate.complete();
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.getSize(find.byKey(_card)).height, height,
              reason: '$text, frame $frame');
        }
      }
      expect(tester.widget<Text>(find.byKey(_line)).data,
          _en.mealNoteTotalChange('844', '732'));
    });

    for (final l in [_en, _zh]) {
      testWidgets('says the old total also where it is stored as text '
          '(${l.localeName})', (tester) async {
        await pump(tester, _dinner()..['total_calories'] = '700',
            lang: l.localeName);
        await tester.tap(answer(MealCheckRow.oil, l.mealCheckOilLight));
        await tester.pumpAndSettle();
        final line = tester.widget<Text>(find.byKey(_line));
        // In Chinese a span, which reads as the plain sentence.
        expect(line.data ?? line.textSpan!.toPlainText(),
            l.mealNoteTotalChange('700', '592'));
        // How much was eaten is asked where the app reads a total.
        expect(row(MealCheckRow.share), findsNothing);
      });
    }

    testWidgets('says no old total where there was none', (tester) async {
      for (final none in [null, 'many']) {
        final owner =
            await pump(tester, _dinner()..['total_calories'] = none);
        await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilLight));
        await tester.pumpAndSettle();
        expect(owner.analysis['total_calories'], 592, reason: '$none');
        expect(find.byKey(_line), findsNothing, reason: '$none');
      }
    });

    testWidgets('on the answer in use writes nothing', (tester) async {
      final owner = await pump(tester, _dinner());
      await tester.tap(answer(MealCheckRow.share, 'All'));
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilNormal));
      await tester.pumpAndSettle();
      expect(owner.asked, isEmpty);
      expect(find.byKey(_line), findsNothing);
    });

    testWidgets('during a save waits for it, and the last one wins',
        (tester) async {
      final owner = await pump(tester, _dinner());
      final first = Completer<void>(), second = Completer<void>();
      owner.gates.addAll([first, second]);
      for (final tap in ['¼', '½', '¾']) {
        await tester.tap(answer(MealCheckRow.share, tap));
        await tester.pump();
      }
      expect(owner.asked, hasLength(1), reason: 'one write at a time');
      expect(asks(owner.asked.single).share, 0.25);
      expect(selected(tester, MealCheckRow.share), {0.75});
      first.complete();
      await tester.pump();
      await tester.pump();
      expect(owner.asked, hasLength(2), reason: '½ was never written');
      expect(asks(owner.asked.last).share, 0.75);
      expect(selected(tester, MealCheckRow.share), {0.75});
      expect(find.byKey(_line), findsNothing, reason: 'said once, at the end');
      second.complete();
      await tester.pumpAndSettle();
      expect(owner.asked, hasLength(2));
      expect(owner.analysis['total_calories'], 525);
      expect(tester.widget<Text>(find.byKey(_line)).data,
          _en.mealNoteTotalChange('700', '525'));
    });

    testWidgets('on another row during a save is added to it', (tester) async {
      final owner = await pump(tester, _dinnerWithTea());
      final gate = Completer<void>();
      owner.gates.add(gate);
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilNone));
      await tester.pump();
      await tester.tap(answer(MealCheckRow.sugar, '30%'));
      await tester.pump();
      await tester.tap(answer(MealCheckRow.share, '½'));
      await tester.pump();
      expect(owner.asked, hasLength(1));
      expect(selected(tester, MealCheckRow.oil), {0.0});
      expect(selected(tester, MealCheckRow.sugar), {0.3});
      expect(selected(tester, MealCheckRow.share), {0.5});
      gate.complete();
      await tester.pumpAndSettle();
      expect(owner.asked, hasLength(2), reason: 'the two that waited at once');
      final check = asks(owner.analysis);
      expect((check.share, check.oil!.choice, check.sugar!.choice),
          (0.5, 0.0, 0.3));
      // 1,060 without 216 of oil and 112 of sugar, and half of that.
      expect(owner.analysis['total_calories'], 366);
    });

    testWidgets('and back again during a save leaves the meal as it was',
        (tester) async {
      final owner = await pump(tester, _dinner());
      final before = owner.analysis;
      final gate = Completer<void>();
      owner.gates.add(gate);
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilHeavy));
      await tester.pump();
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilNormal));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(owner.asked, hasLength(2));
      expect(owner.analysis, before);
      expect(find.byKey(_line), findsNothing, reason: 'no total changed');
    });
  });

  group('a save that did not work', () {
    testWidgets('the meal changed meanwhile: its answers show, said once',
        (tester) async {
      final owner = await pump(tester, _dinner());
      final other = _dinner()
        ..['total_calories'] = 730
        ..['food_items'][1]['estimated_calories'] = 260;
      owner.changeUnseen(other);
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilNone));
      await tester.pumpAndSettle();
      expect(owner.asked, hasLength(1));
      expect(jsonDecode(owner.stored), jsonDecode(jsonEncode(other)));
      expect(selected(tester, MealCheckRow.oil), {1.0});
      expect(tester.widget<Text>(find.byKey(_line)).data,
          _en.editorSaveConflict);
      // The next tap is on the meal as it is now, and the line goes.
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilNone));
      await tester.pumpAndSettle();
      expect(owner.analysis['total_calories'], 514);
      expect(tester.widget<Text>(find.byKey(_line)).data,
          _en.mealNoteTotalChange('730', '514'));
    });

    testWidgets('the meal changed meanwhile: the taps that waited were on the '
        'old one, and are not given to it', (tester) async {
      final owner = await pump(tester, _dinnerWithTea());
      final other = _dinnerWithTea()..['meal_description'] = 'Dinner, renamed';
      final gate = Completer<void>();
      owner
        ..changeUnseen(other)
        ..gates.add(gate);
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilNone));
      await tester.pump();
      await tester.tap(answer(MealCheckRow.sugar, '30%'));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(owner.asked, hasLength(1));
      expect(owner.analysis, jsonDecode(jsonEncode(other)));
      expect(selected(tester, MealCheckRow.oil), {1.0});
      expect(selected(tester, MealCheckRow.sugar), {1.0});
      expect(tester.widget<Text>(find.byKey(_line)).data,
          _en.editorSaveConflict);
    });

    testWidgets('refused though nothing changed: it was not saved',
        (tester) async {
      final owner = await pump(tester, _dinner());
      owner.refuse = true;
      await tester.tap(answer(MealCheckRow.share, '½'));
      await tester.pumpAndSettle();
      expect(selected(tester, MealCheckRow.share), {1.0});
      expect(
          tester.widget<Text>(find.byKey(_line)).data, _en.editorSaveFailed);
    });

    testWidgets('it threw: back to the answer in use, and the taps that '
        'waited are not tried', (tester) async {
      final owner = await pump(tester, _dinner());
      final gate = Completer<void>();
      owner
        ..gates.add(gate)
        ..broken = true;
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilLight));
      await tester.pump();
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilNone));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(owner.asked, hasLength(1));
      expect(selected(tester, MealCheckRow.oil), {1.0});
      expect(find.text(_en.mealCheckCounted('24', '216')), findsOneWidget);
      expect(
          tester.widget<Text>(find.byKey(_line)).data, _en.editorSaveFailed);
      // It can be tried again.
      owner.broken = false;
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilNone));
      await tester.pumpAndSettle();
      expect(owner.analysis['total_calories'], 484);
    });

    for (final (name, end) in <(String, void Function(_OwnerState))>[
      ('true', (o) {}),
      ('false', (o) => o.refuse = true),
      ('an error', (o) => o.broken = true),
    ]) {
      testWidgets('answered with $name after the card is gone: nothing',
          (tester) async {
        final owner = await pump(tester, _dinner());
        final gate = Completer<void>();
        owner.gates.add(gate);
        await tester.tap(answer(MealCheckRow.share, '½'));
        await tester.pump();
        await tester.tap(answer(MealCheckRow.share, '¼'));
        await tester.pump();
        owner.close();
        await tester.pump();
        end(owner);
        gate.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(owner.asked, hasLength(1));
      });
    }
  });

  group('the meal on screen changes', () {
    testWidgets('its own answers show, and an old total is not left standing',
        (tester) async {
      final handle = tester.ensureSemantics();
      final owner = await pump(tester, _dinner());
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilLight));
      await tester.pumpAndSettle();
      final line = _en.mealNoteTotalChange('700', '592');
      expect(find.byKey(_line), findsOneWidget);
      expect(find.semantics.byLabel(line), findsExactly(2),
          reason: 'the line, and the one a screen reader is told');
      // A number typed on the pork in the editor: 24 g of oil of the AI's no
      // longer say anything about it.
      final typed = _dinner()
        ..['total_calories'] = 530
        ..['food_items'][0].addAll({
          'estimated_calories': 300,
          'user': {
            'at': '2026-12-21T17:30:00.000Z',
            'kcal': 300,
            'p': 26,
            'c': 12,
            'f': 36,
          },
        });
      owner.show(typed);
      await tester.pumpAndSettle();
      expect(find.byKey(_line), findsNothing);
      expect(find.semantics.byLabel(line), findsNothing);
      handle.dispose();
      expect(selected(tester, MealCheckRow.share), {1.0});
      expect(row(MealCheckRow.oil),
          asks(typed).oil == null ? findsNothing : findsOneWidget);
    });

    testWidgets('to another meal: a tap that waited is not given to it',
        (tester) async {
      final owner = await pump(tester, _dinner());
      final gate = Completer<void>();
      owner.gates.add(gate);
      await tester.tap(answer(MealCheckRow.share, '½'));
      await tester.pump();
      await tester.tap(answer(MealCheckRow.share, '¼'));
      await tester.pump();
      owner.show(_dinnerWithTea(), id: 8);
      await tester.pump();
      expect(selected(tester, MealCheckRow.share), {1.0});
      gate.complete();
      await tester.pumpAndSettle();
      expect(owner.asked, hasLength(1));
      expect(selected(tester, MealCheckRow.share), {1.0});
      expect(find.byKey(_line), findsNothing);
    });
  });

  group('it waits', () {
    testWidgets('for unsaved changes in the form, and says so', (tester) async {
      final light = withMealCheck(_dinner(), oil: 0.5, now: _now)!;
      final owner = await pump(tester, light, editFirst: true);
      expect(find.text(_en.assistEditFirst), findsOneWidget);
      expect(takesTaps(tester, MealCheckRow.share), isFalse);
      expect(takesTaps(tester, MealCheckRow.oil), isFalse);
      // The answers in use still show.
      expect(selected(tester, MealCheckRow.oil), {0.5});
      await tester.tap(answer(MealCheckRow.oil, _en.mealCheckOilNone));
      await tester.pumpAndSettle();
      expect(owner.asked, isEmpty);
    });

    testWidgets('while the screen is busy, without a word', (tester) async {
      await pump(tester, _dinner(), enabled: false);
      expect(find.text(_en.assistEditFirst), findsNothing);
      expect(takesTaps(tester, MealCheckRow.share), isFalse);
      expect(takesTaps(tester, MealCheckRow.oil), isFalse);
    });
  });

  group('a screen reader', () {
    /// What it is told without being asked, now: the live regions on screen.
    Iterable<SemanticsNode> told(WidgetTester tester) => spokenNodes(tester)
        .where((n) => n.getSemanticsData().flagsCollection.isLiveRegion);

    /// What it stops at, moving through the screen, in that order.
    List<String> stops(WidgetTester tester) => [
          for (final n in spokenNodes(tester))
            if (n.getSemanticsData()
                case final d
                when d.label.isNotEmpty &&
                    !d.flagsCollection.isAccessibilityFocusBlocked)
              d.label,
        ];

    for (final (l, comma, shares, light, thirty) in [
      (
        _en,
        ', ',
        ['a quarter', 'a third', 'half', 'three quarters', 'all'],
        'Oil & sauces, Light',
        'Sugar in the drink, 30%'
      ),
      (
        _zh,
        '，',
        ['四分之一', '三分之一', '一半', '四分之三', '全部'],
        '油和酱料，少放',
        '饮料糖度，30%'
      ),
    ]) {
      testWidgets('hears each answer by its question (${l.localeName})',
          (tester) async {
        final handle = tester.ensureSemantics();
        await pump(tester, _dinnerWithTea(), lang: l.localeName);
        for (final (i, share) in shares.indexed) {
          expect(
            tester.getSemantics(
                find.bySemanticsLabel('${l.mealCheckAte}$comma$share')),
            isSemantics(
              isButton: true,
              isSelected: i == 4,
              isInMutuallyExclusiveGroup: true,
              isEnabled: true,
              hasTapAction: true,
            ),
          );
        }
        for (final name in [light, thirty]) {
          expect(tester.getSemantics(find.bySemanticsLabel(name)),
              isSemantics(isButton: true, isSelected: false));
        }
        // Question, amount, answers: in that order, and no sign on its own.
        final spoken = spokenLabels(tester);
        final asked = spoken.indexWhere((s) =>
            s.startsWith(l.mealCheckOil) &&
            s.contains(l.mealCheckCounted('24', '216')));
        expect(asked, isNot(-1));
        expect(spoken.indexOf(light), greaterThan(asked));
        expect(spoken, isNot(contains('½')));
        handle.dispose();
      });
    }

    testWidgets('an answer that cannot be given is a disabled button',
        (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, _dinner(), editFirst: true);
      expect(tester.getSemantics(find.bySemanticsLabel('I ate, half')),
          isSemantics(isButton: true, isEnabled: false, hasTapAction: false));
      expect(tester.getSemantics(find.bySemanticsLabel('I ate, all')),
          isSemantics(isSelected: true, isEnabled: false));
      handle.dispose();
    });

    testWidgets('hears the new total once, at the end of the taps',
        (tester) async {
      final handle = tester.ensureSemantics();
      final owner = await pump(tester, _dinner());
      final gate = Completer<void>();
      owner.gates.add(gate);
      await tester.tap(answer(MealCheckRow.share, '½'));
      await tester.pump();
      await tester.tap(answer(MealCheckRow.share, '¼'));
      await tester.pump();
      expect(told(tester), isEmpty);
      gate.complete();
      await tester.pumpAndSettle();
      expect(told(tester).single.label, _en.mealNoteTotalChange('700', '175'));
      handle.dispose();
    });

    for (final inList in [false, true]) {
      testWidgets('hears it though its line is far out of sight, as at the '
          'largest text (${inList ? 'a list' : 'a sheet'})', (tester) async {
        final handle = tester.ensureSemantics();
        await pump(tester, _dinnerWithTea(),
            width: 320, scale: 3.1, inList: inList);
        await tester.ensureVisible(answer(MealCheckRow.share, '½'));
        await tester.pumpAndSettle();
        await tester.tap(answer(MealCheckRow.share, '½'));
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byKey(_line)).top, greaterThan(844 + 250));
        expect(
            told(tester).single.label, _en.mealNoteTotalChange('1,060', '530'));
        handle.dispose();
      });
    }

    testWidgets('is not told an old total when a page over the card closes',
        (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, _dinner());
      await tester.tap(answer(MealCheckRow.share, '½'));
      await tester.pumpAndSettle();
      final line = _en.mealNoteTotalChange('700', '350');
      expect(told(tester).single.label, line);
      await tester.pump(const Duration(seconds: 10));
      // A live region is read out whenever it comes on screen, so none may
      // be left; the line itself stands, to be found.
      expect(told(tester), isEmpty);
      expect(stops(tester).last, line);
      handle.dispose();
    });

    for (final (layout, width) in [('above', 390.0), ('beside', 700.0)]) {
      testWidgets('moves through the card in the same order while it is told '
          '(questions $layout their answers)', (tester) async {
        final handle = tester.ensureSemantics();
        await pump(tester, _dinnerWithTea(), width: width);
        List<String> card((String, String) oil, (String, String) sugar) => [
              _en.mealCheckTitle,
              _en.mealCheckHint,
              'I ate',
              for (final s in ['a quarter', 'a third', 'half', 'three quarters', 'all'])
                'I ate, $s',
              'Oil & sauces\n${_en.mealCheckCounted(oil.$1, oil.$2)}',
              for (final s in ['None', 'Light', 'Normal', 'Heavy'])
                'Oil & sauces, $s',
              'Sugar in the drink\n${_en.mealCheckCounted(sugar.$1, sugar.$2)}',
              for (final s in ['None', '30%', '50%', '70%', 'Full'])
                'Sugar in the drink, $s',
            ];
        expect(stops(tester), card(('24', '216'), ('40', '160')));
        await tester.tap(answer(MealCheckRow.share, '½'));
        await tester.pumpAndSettle();
        expect(told(tester), hasLength(1));
        // Told, never landed on: the drawn line is the one stop.
        expect(stops(tester), [
          ...card(('12', '108'), ('20', '80')),
          _en.mealNoteTotalChange('1,060', '530'),
        ]);
        handle.dispose();
      });
    }

    testWidgets('hears the same failure again when the next tap fails too',
        (tester) async {
      final handle = tester.ensureSemantics();
      final owner = await pump(tester, _dinner());
      owner.broken = true;
      await tester.tap(answer(MealCheckRow.share, '½'));
      await tester.pumpAndSettle();
      final first = told(tester).single;
      expect(first.label, _en.editorSaveFailed);
      await tester.tap(answer(MealCheckRow.share, '½'));
      await tester.pumpAndSettle();
      // A live region is read out when it is new or its words changed, so
      // the same words must stand in a new one.
      expect(told(tester).single.label, _en.editorSaveFailed);
      expect(told(tester).single.id, isNot(first.id));
      handle.dispose();
    });
  });

  group('layout', () {
    const largest = 3.1;

    /// Every answer drawn whole, inside its own segment.
    void expectWhole(WidgetTester tester, MealCheckRow r, String at) {
      for (final e in find
          .descendant(of: row(r), matching: find.byType(Text))
          .evaluate()) {
        final text = find.byWidget(e.widget);
        final drawn = tester.getRect(text);
        final segment = tester
            .getRect(find.ancestor(of: text, matching: find.byType(TextButton)))
            .inflate(0.01);
        final name = (e.widget as Text).data;
        expect(
            segment.contains(drawn.topLeft) &&
                segment.contains(drawn.bottomRight),
            isTrue,
            reason: '$at: $name leaves its segment');
        final p = tester.renderObject<RenderParagraph>(
            find.descendant(of: text, matching: find.byType(RichText)));
        expect(p.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(p.size.width + 0.01),
            reason: '$at: $name is cut');
      }
    }

    for (final lang in ['en', 'zh']) {
      for (final brightness in Brightness.values) {
        testWidgets('from 320 pt to a tablet, at every text size '
            '($lang, ${brightness.name})', (tester) async {
          for (final width in [320.0, 360.0, 390.0, 844.0]) {
            for (final scale in [0.82, 1.0, 1.35, 1.94, 2.35, largest]) {
              for (final platform in [
                TargetPlatform.iOS,
                TargetPlatform.android,
              ]) {
                final at = '$width pt, ${scale}x, ${platform.name}';
                final owner = await pump(tester, _dinnerWithTea(),
                    lang: lang,
                    brightness: brightness,
                    width: width,
                    scale: scale,
                    platform: platform);
                expect(tester.takeException(), isNull, reason: at);
                final card = tester.getRect(find.byKey(_card));
                expect(card.width, width - 2 * AppSpace.gutter, reason: at);
                for (final r in MealCheckRow.values) {
                  expectWhole(tester, r, at);
                  final ends = tester.getRect(row(r));
                  expect(ends.left, greaterThanOrEqualTo(card.left), reason: at);
                  expect(ends.right, lessThanOrEqualTo(card.right), reason: at);
                }
                // And with everything that can stand under the rows.
                await tester.ensureVisible(answer(MealCheckRow.share, '½'));
                await tester.tap(answer(MealCheckRow.share, '½'));
                await tester.pumpAndSettle();
                expect(asks(owner.analysis).share, 0.5, reason: at);
                expect(find.byKey(_line), findsOneWidget, reason: at);
                expect(tester.takeException(), isNull, reason: at);
                await tester.pumpWidget(const SizedBox());
              }
            }
          }
        });
      }
    }

    /// Where each control stands in its card.
    Map<String, Rect> controls(WidgetTester tester) {
      final card = tester.getTopLeft(find.byKey(_card));
      return {
        for (final r in MealCheckRow.values)
          if (row(r).evaluate().isNotEmpty)
            r.name: tester.getRect(row(r)).shift(-card),
      };
    }

    void expectSamePlaces(
        Map<String, Rect> now, Map<String, Rect> before, String at) {
      expect(now.keys, before.keys, reason: at);
      for (final MapEntry(key: name, value: r) in now.entries) {
        final was = before[name]!;
        expect(
            [r.left, r.top, r.width, r.height],
            [
              for (final v in [was.left, was.top, was.width, was.height])
                closeTo(v, 0.01)
            ],
            reason: '$name, $at');
      }
    }

    for (final lang in ['en', 'zh']) {
      testWidgets('the text size changes while the card is on screen: it is '
          'laid out as one opened at that size ($lang)', (tester) async {
        const sizes = [0.82, 1.0, 1.24, 1.35, 1.64, 1.94, 2.35, 2.76, largest];
        final turned = <Axis>{};
        for (final width in [320.0, 360.0, 390.0, 440.0]) {
          final opened = <double, Map<String, Rect>>{};
          for (final scale in sizes) {
            await pump(tester, _dinnerWithTea(),
                lang: lang, width: width, scale: scale);
            opened[scale] = controls(tester);
          }
          final card = GlobalKey<_OwnerState>();
          for (final scale in [...sizes, ...sizes.reversed]) {
            final at = '$width pt, now ${scale}x';
            await pump(tester, _dinnerWithTea(),
                lang: lang, width: width, scale: scale, sameCard: card);
            expect(tester.takeException(), isNull, reason: at);
            expectSamePlaces(controls(tester), opened[scale]!, at);
            for (final r in MealCheckRow.values) {
              expectWhole(tester, r, at);
              turned.add(tester
                  .widget<SegmentedButton<double>>(row(r))
                  .direction);
            }
          }
          await tester.pumpWidget(const SizedBox());
        }
        expect(turned, Axis.values.toSet(),
            reason: 'the answers went under each other, and back');
      });

      testWidgets('no answer moves another: every control stays where it is, '
          'whatever is tapped ($lang)', (tester) async {
        for (final (width, scale, bold) in [
          for (final width in [
            320.0, 340.0, 360.0, 375.0, 384.0, 390.0, 393.0, 402.0, 412.0, //
            430.0, 440.0, 560.0,
          ])
            (width, 1.0, false),
          for (final scale in [1.35, 1.64, 1.94, 2.35, largest]) ...[
            (320.0, scale, false),
            (390.0, scale, false),
          ],
          (320.0, 1.0, true),
          (390.0, 1.0, true),
        ]) {
          for (final meal in [_dinner(), _dinnerWithTea()]) {
            await pump(tester, meal,
                lang: lang,
                width: width,
                scale: scale,
                bold: bold,
                platform: TargetPlatform.iOS);
            final before = controls(tester);
            for (final r in before.keys) {
              final answers = find.descendant(
                  of: find.byKey(Key('mealCheck_$r')),
                  matching: find.byType(TextButton));
              for (var i = 0; i < answers.evaluate().length; i++) {
                await tester.ensureVisible(answers.at(i));
                await tester.pump();
                await tester.tap(answers.at(i));
                await tester.pump();
                await tester.pump(const Duration(milliseconds: 400));
                expectSamePlaces(
                    controls(tester),
                    before,
                    'after answer $i of $r, ${before.length} questions, '
                    '$width pt, ${scale}x${bold ? ', bold' : ''}');
              }
            }
            await tester.pumpWidget(const SizedBox());
          }
        }
      });

      testWidgets('nor does the most there can be, which is not the widest: '
          '14 g, 129 kcal takes more room than 19 g, 171 kcal ($lang)',
          (tester) async {
        final meal = _dinner();
        (meal['food_items'] as List)[0][kAddedFatKey] = 12.7;
        for (var width = 380.0; width <= 540; width += 20) {
          await pump(tester, meal, lang: lang, width: width);
          final before = controls(tester);
          for (final (r, i) in [
            (MealCheckRow.oil, 3), // Heavy: the most, 19 g
            (MealCheckRow.share, 3), // of three quarters: 14 g
            (MealCheckRow.oil, 2),
            (MealCheckRow.share, 0),
          ]) {
            await tester.tap(find
                .descendant(of: row(r), matching: find.byType(TextButton))
                .at(i));
            await tester.pumpAndSettle();
            expectSamePlaces(controls(tester), before,
                'answer $i of ${r.name}, $width pt');
          }
          await tester.pumpWidget(const SizedBox());
        }
      });
    }

    testWidgets('one question fits on one line, on a 375 pt phone',
        (tester) async {
      await pump(tester, _older(), width: 375, platform: TargetPlatform.iOS);
      final label = tester.getRect(find.text(_en.mealCheckAte));
      final control = tester.getRect(row(MealCheckRow.share));
      expect(control.left, greaterThan(label.right));
      expect(control.center.dy, closeTo(label.center.dy, 1));
      expect(control.height, AppSpace.tapHeightFor(TargetPlatform.iOS));
    }, skip: !haveIphoneFonts);

    for (final lang in ['en', 'zh']) {
      testWidgets('no answer is drawn at less than three quarters of the '
          'size the user set: they stand under each other first ($lang)',
          (tester) async {
        final under = <String>{};
        for (final width in [320.0, 360.0, 390.0]) {
          for (final scale in [1.0, 1.15, 1.35, 1.5, 1.94, 2.35, largest]) {
            await pump(tester, _dinnerWithTea(),
                lang: lang,
                width: width,
                scale: scale,
                platform: TargetPlatform.iOS);
            for (final r in MealCheckRow.values) {
              final sizes = <double>[];
              for (final e in find
                  .descendant(of: row(r), matching: find.byType(Text))
                  .evaluate()) {
                final text = find.byWidget(e.widget);
                // A box that shrinks what it holds paints it smaller than it
                // was laid out.
                sizes.add(
                    tester.getRect(text).height / tester.getSize(text).height);
              }
              final at = '${r.name}, $width pt, ${scale}x: $sizes';
              expect(sizes.first, greaterThanOrEqualTo(0.745), reason: at);
              for (final size in sizes) {
                expect(size, closeTo(sizes.first, 0.001),
                    reason: 'one question, one size: $at');
              }
              if (tester.widget<SegmentedButton<double>>(row(r)).direction ==
                  Axis.vertical) {
                under.add('${r.name} $width $scale');
              }
            }
            await tester.pumpWidget(const SizedBox());
          }
        }
        // Beside each other at the usual sizes, on every phone.
        expect(under.where((u) => u.endsWith(' 1.0')), isEmpty);
        expect(under, contains('sugar 320.0 $largest'));
      }, skip: !haveIphoneFonts);
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets('every answer is large enough to hit, and named '
          '(${platform.name})', (tester) async {
        final handle = tester.ensureSemantics();
        await pump(tester, _dinnerWithTea(), width: 320, platform: platform);
        await expectLater(
            tester,
            meetsGuideline(platform == TargetPlatform.iOS
                ? iOSTapTargetGuideline
                : androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }

    test('colours: every answer reads, and the one in use stands out', () {
      double contrast(Color a, Color b) {
        final la = a.computeLuminance(), lb = b.computeLuminance();
        final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
        return (hi + 0.05) / (lo + 0.05);
      }

      for (final (name, c) in [
        ('light', AppColors.light),
        ('dark', AppColors.dark),
        ('light high contrast', AppColors.lightHighContrast),
        ('dark high contrast', AppColors.darkHighContrast),
      ]) {
        // On a screen and in a sheet, where the cells have another colour.
        for (final (where, colors) in [(name, c), ('$name, sheet', c.inSheet())]) {
          final style = mealCheckSegmentStyle(
              colors, iphoneAppTheme(colors.brightness).textTheme);
          Color of(WidgetStateProperty<Color?>? p, Set<WidgetState> s) =>
              Color.alphaBlend(p!.resolve(s)!, colors.cell);
          const on = {WidgetState.selected};
          expect(style.textStyle!.resolve(on)!.fontWeight!.value,
              greaterThan(style.textStyle!.resolve({})!.fontWeight!.value),
              reason: '$where: not by colour alone');
          expect(
              contrast(of(style.foregroundColor, on), of(style.backgroundColor, on)),
              greaterThanOrEqualTo(4.5),
              reason: '$where: the answer in use');
          expect(
              contrast(of(style.foregroundColor, {}), of(style.backgroundColor, {})),
              greaterThanOrEqualTo(4.5),
              reason: '$where: the other answers');
          expect(contrast(of(style.backgroundColor, on), of(style.backgroundColor, {})),
              greaterThanOrEqualTo(3),
              reason: '$where: in use against not in use');
          expect(contrast(style.side!.resolve({})!.color, colors.cell),
              greaterThanOrEqualTo(3),
              reason: '$where: the border');
        }
      }
    });
  });
}
