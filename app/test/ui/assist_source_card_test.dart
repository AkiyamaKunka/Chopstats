/// The restaurant assist on screen (design R7b): the meal card's chip and
/// dot, the editor's source card in its applied, suggested, stale and
/// context-only states (en and zh), what can never be a link, and the
/// 'Which restaurant?' search over the app's own chain table only.
library;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/leftover_logic.dart'
    show applyFoundLeftover;
import 'package:calorie_tracker/core/meal_check_logic.dart'
    show withMealCheck;
import 'package:calorie_tracker/core/restaurant_assist_logic.dart';
import 'package:calorie_tracker/core/shared_generated.dart' show sharedUsChains;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/main.dart'
    show messengerKey, showAppSnackbarWithAction;
import 'package:calorie_tracker/services/assist/meal_assist.dart'
    show AssistAppliedNotice;
import 'package:calorie_tracker/ui/assist_view.dart';
import 'package:calorie_tracker/ui/outcome_text.dart'
    show assistAppliedSnackbar;
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/widgets/assist_source_card.dart';
import 'package:calorie_tracker/ui/widgets/chain_picker_sheet.dart';
import 'package:calorie_tracker/ui/widgets/meal_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';

import '../support/assist_fixtures.dart';
import 'fakes.dart';

Widget _app(Widget child, {String lang = 'en'}) => MaterialApp(
  locale: Locale(lang),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

final AppLocalizations _en = AppLocalizationsEn();
final AppLocalizations _zh = AppLocalizationsZh();

/// The day the cards below are read: the year of every date they show.
final _now = DateTime(2026, 10, 26, 12);

/// [analysis] with its block's source and notes replaced.
Map<String, dynamic> _withSource(
  Map<String, dynamic> analysis, {
  Object? url,
  String? notes,
}) {
  final block = Map<String, dynamic>.from(analysis['assist'] as Map);
  block['source'] = {...(block['source'] as Map), 'url': url};
  if (notes != null) block['notes'] = notes;
  return Map<String, dynamic>.from(analysis)..['assist'] = block;
}

/// [analysis] as decided on a saved lookup answer fetched on [on] (usual
/// foods D11: the block's `fetched_on`).
Map<String, dynamic> _saved(Map<String, dynamic> analysis, Object? on) {
  final block = Map<String, dynamic>.from(analysis['assist'] as Map)
    ..['fetched_on'] = on;
  return Map<String, dynamic>.from(analysis)..['assist'] = block;
}

/// Every line [v] says beside its numbers, the meal's and then each food's;
/// null when it says none.
String? _why(AssistView v, AppLocalizations l) {
  final lines = [
    ...v.whyLines(l),
    for (final item in v.items) ...v.whyLines(l, item),
  ];
  return lines.isEmpty ? null : lines.join('\n');
}

const String _sizeEn =
    "The photo doesn't show which size. Check the published sizes before "
    'using these numbers.';
const String _sizeZh = '照片看不出是哪种份量。使用这些数值前，请先核对公布的各个份量。';

void main() {
  group('AssistView', () {
    test('applied, suggested, stale and context-only, read from the block', () {
      expect(AssistView.of(bigMacAnalysis()).kind, AssistViewKind.none);
      final applied = AssistView.of(appliedBigMac());
      expect(applied.kind, AssistViewKind.applied);
      expect(applied.chainKey, 'mcdonalds');
      expect(applied.brandName, "McDonald's");
      expect(applied.items.single.menuItem, 'Big Mac');
      expect(applied.items.single.calories, 590);
      expect(
        applied.sourceUrl,
        'https://mcdonalds.com/us/en-us/product/big-mac.html',
      );
      expect(applied.sourceHost, 'mcdonalds.com');
      expect(applied.sourceOfficial, isTrue);
      expect(applied.grounded, isTrue);
      expect(applied.provider, 'anthropic');
      expect(applied.decidedOn, '2026-10-24');

      final suggested = AssistView.of(suggestedBigMac());
      expect(suggested.kind, AssistViewKind.suggested);
      expect(suggested.grounded, isFalse);
      expect(suggested.provider, 'claude_plan');

      expect(
        AssistView.of(editedFirstItem(appliedBigMac(), 600)).kind,
        AssistViewKind.appliedStale,
      );
      expect(
        AssistView.of(editedFirstItem(suggestedBigMac(), 600)).kind,
        AssistViewKind.suggestedStale,
      );
      final context = AssistView.of(contextOnlyBigMac());
      expect(context.kind, AssistViewKind.contextOnly);
      expect(context.brandName, isEmpty);
      expect(context.chainKey, isNull);
      expect(context.items, isEmpty);
    });

    test('the chip, en and zh, only while the stamps hold', () {
      expect(
        AssistView.of(appliedBigMac()).chipText(_en),
        "McDonald's numbers used for 1 item",
      );
      expect(
        AssistView.of(appliedBigMac()).chipText(_zh),
        '已采用麦当劳公布的数值（1 项）',
      );
      expect(
        AssistView.of(suggestedBigMac()).chipText(_en),
        "McDonald's publishes 590 kcal — tap to review",
      );
      expect(
        AssistView.of(suggestedBigMac()).chipText(_zh),
        '麦当劳公布为 590 千卡 — 点按查看',
      );
      for (final a in [
        bigMacAnalysis(),
        editedFirstItem(appliedBigMac(), 600),
        editedFirstItem(suggestedBigMac(), 600),
        contextOnlyBigMac(),
        revertAssist(appliedBigMac())!,
      ]) {
        expect(AssistView.of(a).chipText(_en), isNull);
      }
    });

    // Review 2026-10-25 (PROBE6): a suggestion never said why it was not
    // applied, and listed none of the sizes it stores.
    test('why a suggestion was not used, its sizes, and the chip of a '
        'shared plate', () {
      final shared = AssistView.of(suggestedSharedBigMac());
      expect(shared.reason, AssistReason.portionNotWhole);
      expect(shared.acceptNeedsConfirm, isTrue);
      expect(
        _why(shared, _en),
        'The photo looked shared or partly eaten — the published number is '
        'one whole serving.',
      );
      expect(_why(shared, _zh), '从照片看，这餐像是几个人合吃的，或者没吃完 — 公布的数值是一整份。');
      expect(shared.chipText(_en), "McDonald's: 590 kcal for a whole serving");
      expect(shared.chipText(_zh), '麦当劳：整份 590 千卡');

      final fries = AssistView.of(suggestedFriesSizes());
      expect(fries.reason, AssistReason.sizeAmbiguous);
      expect(fries.acceptNeedsConfirm, isTrue);
      expect(fries.items.single.sizes.map((z) => z.calories), [230, 320, 480]);
      expect(
        assistSizesText(_en, fries.items.single),
        'Published sizes: Small 230 kcal · Medium 320 kcal · Large 480 kcal',
      );
      expect(
        assistSizesText(_zh, fries.items.single),
        '公布的份量：Small 230 千卡 · Medium 320 千卡 · Large 480 千卡',
      );

      // Claude Plan's plain suggestion: nothing to add (the grounding line
      // says it), no confirm.
      final plain = AssistView.of(suggestedBigMac());
      expect(plain.reason, AssistReason.notGrounded);
      expect(_why(plain, _en), isNull);
      expect(plain.acceptNeedsConfirm, isFalse);
      expect(assistSizesText(_en, plain.items.single), isNull);

      // An applied or stale block says nothing of the kind.
      expect(_why(AssistView.of(appliedBigMac()), _en), isNull);
      final stale = AssistView.of(
        editedFirstItem(suggestedSharedBigMac(), 600),
      );
      expect(_why(stale, _en), isNull);
      expect(stale.acceptNeedsConfirm, isFalse);

      // Every reason line, en and zh.
      for (final (reason, en, zh) in [
        (AssistReason.combo, 'combo', '套餐'),
        (AssistReason.closestItem, 'closest menu item', '最接近'),
        (AssistReason.unitMismatch, 'published serving', '公布的份量'),
        (AssistReason.ratioOutOfBand, "Far from the AI's", '相差很大'),
        (AssistReason.declinedBefore, 'turned these numbers down', '拒绝过'),
      ]) {
        final a = suggestedBigMac();
        (a['assist'] as Map)['reason'] = reason;
        final v = AssistView.of(a);
        expect(_why(v, _en), contains(en), reason: reason);
        expect(_why(v, _zh), contains(zh), reason: reason);
      }
      // A reason that is not a code is no reason.
      final hostile = suggestedBigMac();
      (hostile['assist'] as Map)['reason'] = '<b>portion_not_whole</b>';
      expect(AssistView.of(hostile).reason, isEmpty);
    });

    test('two foods: the one with an unclear size says so and makes the card '
        'ask first, whichever is listed first', () {
      for (final friesFirst in [false, true]) {
        final v = AssistView.of(suggestedBigMacAndFries(friesFirst: friesFirst));
        final [first, second] = v.items;
        final (fries, bigMac) = friesFirst ? (first, second) : (second, first);
        // The card's one reason is the first food's.
        expect(
          v.reason,
          friesFirst ? AssistReason.sizeAmbiguous : AssistReason.notGrounded,
        );
        expect(v.whyLines(_en), isEmpty);
        expect(v.whyLines(_en, bigMac), isEmpty);
        expect(v.whyLines(_en, fries), [_sizeEn]);
        expect(v.whyLines(_zh, fries), [_sizeZh]);
        expect(v.acceptNeedsConfirm, isTrue, reason: 'fries $friesFirst');
      }
    });

    test('a suggestion stored before checks were says its reason as one', () {
      final a = suggestedBigMacAndFries();
      final block = a['assist'] as Map;
      for (final m in block['matches'] as List) {
        (m as Map).remove('checks');
      }
      expect(AssistView.of(a).acceptNeedsConfirm, isFalse);
      block['reason'] = AssistReason.sizeAmbiguous;
      final v = AssistView.of(a);
      expect(v.whyLines(_en), [_sizeEn]);
      expect(v.items.expand((i) => v.whyLines(_en, i)), isEmpty);
      expect(v.acceptNeedsConfirm, isTrue);
    });

    test('an unclear size can be chosen, the one offered chosen first', () {
      Map<int, String> choices(AssistItemView item) =>
          item.choices.map((i, z) => MapEntry(i, assistSizeText(_en, z)));
      Map<String, dynamic> suggested(void Function(Map match) change) {
        final a = suggestedFriesSizes();
        change(((a['assist'] as Map)['matches'] as List).single as Map);
        return a;
      }

      final v = AssistView.of(suggestedFriesSizes());
      final fries = v.items.single;
      expect(fries.index, 0);
      expect(choices(fries), {
        0: 'Small 230 kcal',
        1: 'Medium 320 kcal',
        2: 'Large 480 kcal',
      });
      expect(fries.offered, 1);
      // Beside the sizes to choose from; the card only lists them.
      expect(v.confirmLines(_en, fries), [
        "The photo doesn't show which size. Choose the one you had.",
      ]);
      expect(v.confirmLines(_zh, fries), ['照片看不出是哪种份量，请选择你点的那一种。']);
      expect(v.whyLines(_en, fries), [_sizeEn]);
      final alsoFar = suggested(
        (m) => m['checks'] = [
          AssistReason.sizeAmbiguous,
          AssistReason.ratioOutOfBand,
        ],
      );
      final both = AssistView.of(alsoFar);
      expect(
        both.confirmLines(_en, both.items.single).last,
        "The photo doesn't show which size. Choose the one you had.",
        reason: 'right above the sizes',
      );
      expect(both.confirmLines(_en, both.items.single), hasLength(2));
      // A food with nothing to choose has no such line.
      final far = AssistView.of(farBigMac(1300));
      expect(far.items.single.choices, isEmpty);
      expect(
        far.confirmLines(_en, far.items.single),
        far.whyLines(_en, far.items.single),
      );

      // A size published as a range has no number to use.
      final range = AssistView.of(
        suggested((m) {
          m['sizes'] = [
            {
              'label': 'Kids',
              'calories': null,
              'calories_range': [100, 140],
              'qty': 1,
            },
            ...m['sizes'] as List,
          ];
          m['size_index'] = 2;
        }),
      ).items.single;
      expect(choices(range).keys, [1, 2, 3]);
      expect(range.offered, 2);
      expect(range.sizes, hasLength(4));

      // Nothing to choose: the size is clear, or the stored list cannot be
      // used (a block from before sizes could be chosen, no such place).
      for (final change in <void Function(Map)>[
        (m) => m.remove('checks'),
        (m) => m.remove('size_index'),
        (m) => m['size_index'] = 3,
        (m) => m['size_index'] = '1',
        (m) => m['sizes'] = [
          for (final z in m['sizes'] as List) {...z as Map}..remove('qty'),
        ],
        (m) => m['sizes'] = [null, (m['sizes'] as List)[1], 'Large'],
      ]) {
        final view = AssistView.of(suggested(change));
        final item = view.items.single;
        expect(item.choices, isEmpty);
        expect(item.offered, -1);
        expect(view.canAccept, isTrue);
        expect(
          view.confirmLines(_en, item),
          item.checks.isEmpty ? isEmpty : [_sizeEn],
        );
      }
    });

    test('several of a food: each size to choose says how many of it count '
        'and their number', () {
      List<String> rows(Map<String, dynamic> a, AppLocalizations l) {
        final item = AssistView.of(a).items.single;
        return [
          for (final z in item.choices.values) assistChoiceText(l, item, z),
        ];
      }

      expect(rows(suggestedFriesSizes(), _en), [
        'Small 230 kcal',
        'Medium 320 kcal',
        'Large 480 kcal',
      ]);
      // Two servings, published by the serving.
      final two = suggestedFriesSizes(qty: 2, kcal: 640);
      expect(rows(two, _en), [
        '2 × Small · 460 kcal',
        '2 × Medium · 640 kcal',
        '2 × Large · 960 kcal',
      ]);
      expect(rows(two, _zh).first, '2 × Small · 460 千卡');
      // Two cartons offered as one Large: that only one counts is said.
      expect(rows(suggestedFriesSizes(qty: 2, kcal: 474, unit: 'carton'), _en), [
        '2 × Small · 460 kcal',
        '2 × Medium · 640 kcal',
        '1 × Large · 480 kcal',
      ]);
      // Each size counted once for the two of them.
      expect(rows(suggestedFriesSizes(qty: 2, kcal: 300, unit: 'carton'), _en), [
        '1 × Small · 230 kcal',
        '1 × Medium · 320 kcal',
        '1 × Large · 480 kcal',
      ]);
      // A size with neither a label nor a serving, and half of it.
      final bare = suggestedFriesSizes(qty: 0.5, kcal: 160);
      final match = ((bare['assist'] as Map)['matches'] as List).single as Map;
      for (final z in match['sizes'] as List) {
        (z as Map)
          ..remove('label')
          ..remove('serving');
      }
      expect(rows(bare, _en).first, '0.5 × 230 kcal');
    });

    test('a size the name says, far from the estimate, can be changed too', () {
      final v = AssistView.of(
        suggestedFriesSizes(name: 'Small French Fries', kcal: 450),
      );
      final fries = v.items.single;
      expect(fries.checks, [AssistReason.ratioOutOfBand]);
      expect(fries.option, 'Small');
      expect(fries.choices.keys, [0, 1, 2]);
      expect(fries.offered, 0);
      // The photo did show a size, so only the distance is said.
      expect(v.confirmLines(_en, fries), v.whyLines(_en, fries));
      expect(v.confirmLines(_en, fries).single, startsWith("Far from the AI's"));
    });

    test('a number far from the estimate says so and asks first', () {
      final v = AssistView.of(farBigMac(1300));
      expect(v.whyLines(_en, v.items.single), [
        "Far from the AI's estimate for this food. Check that it is the same "
            'dish and amount.',
      ]);
      expect(v.whyLines(_zh, v.items.single), [
        '与 AI 对这份食物的估算相差很大，请确认是同一道菜、同样的份量。',
      ]);
      expect(v.acceptNeedsConfirm, isTrue);
    });

    test('another country\'s page, an old one and a part counted twice are '
        'said for the whole card, and ask first', () {
      const ukFile =
          'https://www.mcdonalds.com/content/dam/sites/uk/nfl/pdf/'
          'nutrition/menu.pdf';
      const usPage =
          'https://www.mcdonalds.com/us/en-us/product/big-mac.html';
      for (final (analysis, en, zh) in [
        (
          bigMacFrom(ukFile),
          "This is the chain's page for another country. Portions and "
              'recipes may differ.',
          '这是该品牌其他国家的页面，份量和配方可能不同。',
        ),
        (
          bigMacFrom(usPage, year: 2016),
          'This page is from 2016. The numbers may have changed.',
          '这个页面是 2016 年的，数值可能已经变了。',
        ),
        (
          bowlWithCreamTwice(),
          // "May": chips and guacamole is another food than the guacamole of
          // the bowl beside it, and only the names are compared.
          'Part of a dish here is also listed as its own food, so it may '
              'count twice.',
          '有道菜的一部分也单独列成了一种食物，可能会被重复计算。',
        ),
      ]) {
        final v = AssistView.of(analysis);
        expect(v.whyLines(_en), [en]);
        expect(v.whyLines(_zh), [zh]);
        expect(v.whyLines(_en, v.items.single), isEmpty);
        expect(v.acceptNeedsConfirm, isTrue, reason: en);
      }
      // Both at once: both are said.
      expect(
        AssistView.of(bigMacFrom(ukFile, year: 2016)).whyLines(_en),
        hasLength(2),
      );
      // The US page of this year has nothing to say.
      expect(AssistView.of(bigMacFrom(usPage)).acceptNeedsConfirm, isFalse);
      // A stored year that is no year is not said.
      final noYear = bigMacFrom(usPage, year: 2016);
      ((noYear['assist'] as Map)['source'] as Map)['year'] = '<b>2016</b>';
      expect(AssistView.of(noYear).whyLines(_en), isEmpty);
      expect(AssistView.of(noYear).acceptNeedsConfirm, isFalse);
    });

    test('checks are read as untrusted: known codes, each once, in order', () {
      final a = suggestedBigMac();
      final block = a['assist'] as Map;
      final match = (block['matches'] as List).single as Map;
      block['checks'] = ['<b>', AssistReason.combo, 7, null, 'not_grounded'];
      match['checks'] = [
        AssistReason.unitMismatch,
        AssistReason.portionNotWhole,
        AssistReason.combo,
        AssistReason.combo,
        {'x': 1},
      ];
      final v = AssistView.of(a);
      expect(v.checks, isEmpty);
      expect(v.items.single.checks, [
        AssistReason.combo,
        AssistReason.unitMismatch,
      ]);
      for (final junk in ['combo', 3, <String, Object?>{}, null]) {
        block['checks'] = junk;
        match['checks'] = junk;
        expect(AssistView.of(a).acceptNeedsConfirm, isFalse, reason: '$junk');
      }
    });

    test('a food published as a range beside one with a number: the range '
        'says it is not used, and is nothing to ask about', () {
      final a = suggestedBigMacAndFries();
      final matches = (a['assist'] as Map)['matches'] as List;
      final fries = matches[1] as Map;
      fries['published'] = {...fries['published'] as Map, 'calories': null};
      fries['calories_range'] = [230, 480];
      final v = AssistView.of(a);
      expect(v.canAccept, isTrue);
      expect(v.whyLines(_en), isEmpty);
      expect(v.whyLines(_en, v.items[1]), [
        'Published as a range, not one number, so there is nothing to use as '
            'is. You can type the calories yourself.',
      ]);
      expect(v.acceptNeedsConfirm, isFalse);
    });

    test('the place step named the chain: only then can Correct teach the '
        'spot', () {
      expect(AssistView.of(appliedBigMac()).namedByPlace, isFalse);
      expect(AssistView.of(appliedBigMacAtSpot()).namedByPlace, isTrue);
      expect(AssistView.of(suggestedBigMacAtSpot()).namedByPlace, isTrue);
    });

    test('a hostile source is never a link; notes stay plain text', () {
      for (final url in [
        'javascript:alert(1)',
        'http://www.mcdonalds.com/us/en-us/product/big-mac.html',
        'https://www.mcdönalds.com/menu',
        'https://user:pw@mcdonalds.com/menu',
        'https://mcdonalds.com:8443/menu',
        'https://192.168.1.1/menu',
        42,
        null,
      ]) {
        final v = AssistView.of(_withSource(appliedBigMac(), url: url));
        expect(v.sourceUrl, isNull, reason: '$url');
        expect(v.sourceHost, isNull, reason: '$url');
      }
      final notes = AssistView.of(
        _withSource(
          appliedBigMac(),
          url: assistMcdUrl,
          notes:
              'See <a href="https://evil.example">here</a>\u202e '
              '${'x' * 400}',
        ),
      ).notes;
      expect(notes, isNot(contains('<')));
      expect(notes.contains('\u202e'), isFalse);
      expect(notes.runes.length, lessThanOrEqualTo(kAssistNotesMax));
    });

    test('an imported block is re-checked: junk numbers and names', () {
      final a = appliedBigMac();
      final block = Map<String, dynamic>.from(a['assist'] as Map);
      block['chain_key'] = 'joes_diner';
      block['brand_name'] = "<b>Joe's</b>\u0007";
      block['provider'] = 'Evil Corp';
      block['decided_on'] = 'yesterday';
      block['matches'] = [
        {
          ...(block['matches'] as List).first as Map,
          'menu_item': 'Big\u0000Mac <script>',
          'published': {'calories': 590.5, 'protein_g': -3, 'fat_g': 'x'},
        },
      ];
      final v = AssistView.of(Map<String, dynamic>.from(a)..['assist'] = block);
      expect(v.chainKey, isNull);
      expect(v.brandName, isNot(contains('<')));
      expect(v.provider, isEmpty);
      expect(v.decidedOn, isEmpty);
      expect(v.items.single.menuItem, isNot(contains('<')));
      expect(v.items.single.calories, isNull);
      expect(v.items.single.proteinG, isNull);
      expect(v.items.single.fatG, isNull);
      expect(AssistView.of({'assist': 'applied'}).kind, AssistViewKind.none);
      expect(AssistView.of('junk').kind, AssistViewKind.none);
    });

    test('the day a saved answer was fetched, read as untrusted', () {
      expect(AssistView.of(appliedBigMac()).fetchedOn, isEmpty);
      for (final a in [
        appliedBigMac(),
        suggestedBigMac(),
        editedFirstItem(suggestedBigMac(), 600),
        contextOnlyBigMac(),
      ]) {
        final view = AssistView.of(_saved(a, '2026-03-02'));
        expect(view.fetchedOn, '2026-03-02', reason: '${view.kind}');
        for (final junk in ['March 2', 20260302, '2026-03-02T00:00', null]) {
          expect(AssistView.of(_saved(a, junk)).fetchedOn, isEmpty,
              reason: '$junk');
        }
      }
      expect(
        AssistView.of(_saved(contextOnlyBigMac(), '2026-03-02')).brandName,
        isEmpty,
        reason: 'a context-only record still names no restaurant',
      );
    });

    test('provider labels as Settings names them', () {
      expect(assistProviderLabel(_en, 'claude_plan'), 'Claude (server)');
      expect(assistProviderLabel(_zh, 'claude_plan'), '你服务器上的 Claude');
      expect(assistProviderLabel(_en, 'anthropic'), 'Claude');
      expect(assistProviderLabel(_en, 'openrouter'), 'OpenRouter');
      expect(assistProviderLabel(_en, 'gemini'), '');
    });
  });

  group('AssistSourceCard', () {
    testWidgets('applied (en): items, numbers, source, provider, grounding '
        'and the four answers', (tester) async {
      final opened = <String>[];
      var used = 0;
      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(appliedBigMac(notes: 'Regular size.')),
            now: _now,
            onUseEstimate: () => used++,
            onWrongRestaurant: () {},
            onNotRestaurant: () {},
            onCorrect: () {},
            onOpenSource: opened.add,
          ),
        ),
      );
      expect(find.text("McDonald's"), findsOneWidget);
      expect(find.text('Published numbers in use'), findsOneWidget);
      expect(find.text('Big Mac'), findsOneWidget);
      expect(find.text('Regular · 1 sandwich'), findsOneWidget);
      expect(find.text('590 kcal · P 25 g · C 46 g · F 34 g'), findsOneWidget);
      expect(find.text('Source: mcdonalds.com'), findsOneWidget);
      expect(find.byKey(const Key('assistSourceNotOfficial')), findsNothing);
      expect(find.text('via Claude · Oct 24'), findsOneWidget);
      expect(find.text('Number found on the source page'), findsOneWidget);
      expect(find.text('Regular size.'), findsOneWidget);
      for (final k in [
        'assistUseEstimate',
        'assistWrongRestaurant',
        'assistNotRestaurant',
        'assistCorrect',
      ]) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
      expect(find.byKey(const Key('assistUsePublished')), findsNothing);
      await tester.tap(find.byKey(const Key('assistSourceLink')));
      expect(opened, ['https://mcdonalds.com/us/en-us/product/big-mac.html']);
      await tester.tap(find.byKey(const Key('assistUseEstimate')));
      expect(used, 1);
    });

    testWidgets('published grams print whole bare, else to 0.1 g',
        (tester) async {
      final analysis = appliedBigMac();
      final block = Map<String, dynamic>.from(analysis['assist'] as Map);
      final match = Map<String, dynamic>.from(
          (block['matches'] as List).single as Map);
      match['published'] = {
        ...(match['published'] as Map),
        'protein_g': 25.54,
        'carbs_g': 46.0,
      };
      block['matches'] = [match];
      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(
                Map<String, dynamic>.from(analysis)..['assist'] = block),
            onUseEstimate: () {},
            onWrongRestaurant: () {},
            onNotRestaurant: () {},
            onCorrect: () {},
          ),
        ),
      );
      expect(find.text('590 kcal · P 25.5 g · C 46 g · F 34 g'),
          findsOneWidget);
    });

    testWidgets('applied (zh)', (tester) async {
      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(appliedBigMac()),
            now: _now,
            onUseEstimate: () {},
            onWrongRestaurant: () {},
            onNotRestaurant: () {},
            onCorrect: () {},
          ),
          lang: 'zh',
        ),
      );
      expect(find.text('麦当劳'), findsOneWidget);
      expect(find.text('已采用公布的数值'), findsOneWidget);
      expect(find.text('590 千卡 · 蛋白 25 g · 碳水 46 g · 脂肪 34 g'), findsOneWidget);
      expect(find.text('来源：mcdonalds.com'), findsOneWidget);
      expect(find.text('通过 Claude · 10月24日'), findsOneWidget);
      expect(find.text('数值见于来源页面'), findsOneWidget);
      expect(find.text('改用 AI 估算'), findsOneWidget);
      expect(find.text('不是这家'), findsOneWidget);
      expect(find.text('不是餐厅的'), findsOneWidget);
      expect(find.text('没错'), findsOneWidget);
    });

    testWidgets('suggested (en and zh): Use published numbers, not the AI '
        'estimate; not confirmed on the source page', (tester) async {
      for (final (lang, use, grounding, via) in [
        (
          'en',
          'Use published numbers',
          'Not confirmed on the source page',
          'via Claude (server) · Oct 24',
        ),
        // No space between 通过 and the plan's name (joinCjkSpaces).
        ('zh', '采用公布数值', '未在来源页面确认', '通过你服务器上的 Claude · 10月24日'),
      ]) {
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(suggestedBigMac()),
              now: _now,
              onUseEstimate: () {},
              onAccept: () {},
              onWrongRestaurant: () {},
              onNotRestaurant: () {},
              onCorrect: () {},
            ),
            lang: lang,
          ),
        );
        expect(find.text(use), findsOneWidget, reason: lang);
        expect(find.text(grounding), findsOneWidget, reason: lang);
        expect(find.text(via), findsOneWidget, reason: lang);
        expect(find.byKey(const Key('assistUseEstimate')), findsNothing);
        expect(
          find.byKey(const Key('assistCorrect')),
          findsNothing,
          reason: 'accepting is the confirmation',
        );
      }
    });

    testWidgets('what the AI had estimated stands under each published '
        'number, while either can be used (en, zh)', (tester) async {
      for (final (lang, analysis, line) in [
        ('en', suggestedBigMac(), 'AI estimate: ~540 kcal'),
        ('en', appliedBigMac(), 'AI estimate: ~540 kcal'),
        ('zh', appliedBigMac(), 'AI 估算：~540 千卡'),
      ]) {
        await tester.pumpWidget(
          _app(AssistSourceCard(view: AssistView.of(analysis)), lang: lang),
        );
        await tester.pumpAndSettle();
        expect(find.text(line), findsOneWidget);
      }
    });

    testWidgets('stale stamps: a note replaces Use AI estimate (en, zh)', (
      tester,
    ) async {
      for (final (lang, note) in [
        (
          'en',
          'This meal was changed after the restaurant numbers were '
              'used.',
        ),
        ('zh', '使用餐厅数值后，这餐又被修改过。'),
      ]) {
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(editedFirstItem(appliedBigMac(), 600)),
              onUseEstimate: () {},
              onWrongRestaurant: () {},
              onNotRestaurant: () {},
            ),
            lang: lang,
          ),
        );
        expect(find.text(note), findsOneWidget, reason: lang);
        expect(find.byKey(const Key('assistUseEstimate')), findsNothing);
      }
      // A stale suggestion can only be looked up again.
      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(editedFirstItem(suggestedBigMac(), 600)),
            onAccept: () {},
            onWrongRestaurant: () {},
            onLookUp: () {},
          ),
        ),
      );
      expect(
        find.text('This meal was changed after this suggestion.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('assistUsePublished')), findsNothing);
      expect(find.byKey(const Key('assistWrongRestaurant')), findsNothing);
      expect(find.byKey(const Key('assistLookUp')), findsOneWidget);
    });

    testWidgets('a suggestion says why it was not used and lists the '
        'published sizes (en, zh)', (tester) async {
      for (final (lang, why, sizes) in [
        (
          'en',
          "The photo doesn't show which size. Check the published sizes "
              'before using these numbers.',
          'Published sizes: Small 230 kcal · Medium 320 kcal · Large 480 kcal',
        ),
        (
          'zh',
          '照片看不出是哪种份量。使用这些数值前，请先核对公布的各个份量。',
          '公布的份量：Small 230 千卡 · Medium 320 千卡 · Large 480 千卡',
        ),
      ]) {
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(suggestedFriesSizes()),
              onAccept: () {},
            ),
            lang: lang,
          ),
        );
        expect(find.byKey(const Key('assistWhy')), findsOneWidget);
        expect(find.text(why), findsOneWidget, reason: lang);
        expect(find.text(sizes), findsOneWidget, reason: lang);
      }
      // Applied numbers list no sizes and no reason.
      await tester.pumpWidget(
        _app(AssistSourceCard(view: AssistView.of(appliedBigMac()))),
      );
      expect(find.byKey(const Key('assistWhy')), findsNothing);
      expect(find.byKey(const Key('assistSizes')), findsNothing);
    });

    testWidgets('a card of two foods: the line stands under the food it is '
        'about, in either order (en, zh)', (tester) async {
      for (final (lang, why) in [('en', _sizeEn), ('zh', _sizeZh)]) {
        for (final friesFirst in [false, true]) {
          await tester.pumpWidget(
            _app(
              AssistSourceCard(
                view: AssistView.of(
                  suggestedBigMacAndFries(friesFirst: friesFirst),
                ),
                onAccept: () {},
              ),
              lang: lang,
            ),
          );
          final reason = '$lang, fries first: $friesFirst';
          expect(find.text(why), findsOneWidget, reason: reason);
          final line = tester.getTopLeft(find.text(why)).dy;
          final fries = tester.getTopLeft(find.text('World Famous Fries')).dy;
          final bigMac = tester.getTopLeft(find.text('Big Mac')).dy;
          expect(line, greaterThan(fries), reason: reason);
          if (friesFirst) expect(line, lessThan(bigMac), reason: reason);
        }
      }
    });

    testWidgets('context only names no restaurant (en, zh), and says when '
        'numbers were found but are too far off', (tester) async {
      for (final (lang, analysis, text) in [
        (
          'en',
          contextOnlyBigMac(),
          'No published nutrition found — AI estimate kept',
        ),
        ('zh', contextOnlyBigMac(), '未找到公布的营养信息 — 保留 AI 估算'),
        (
          'en',
          farBigMac(1600),
          "Published numbers found, but too far from the AI's estimate to "
              'use — AI estimate kept',
        ),
        (
          'zh',
          farBigMac(1600),
          '找到了公布的数值，但与 AI 估算相差太大，没有采用 — 保留 AI 估算',
        ),
      ]) {
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(analysis),
              onLookUp: () {},
            ),
            lang: lang,
          ),
        );
        expect(find.text(text), findsOneWidget, reason: lang);
        expect(find.textContaining('McDonald'), findsNothing);
        expect(find.textContaining('麦当劳'), findsNothing);
        expect(find.byKey(const Key('assistSourceLink')), findsNothing);
        expect(find.byKey(const Key('assistLookUp')), findsOneWidget);
      }
    });

    testWidgets('a hostile source shows no link; URL-bearing notes are '
        'plain text', (tester) async {
      final opened = <String>[];
      for (final url in [
        'javascript:alert(1)',
        'http://www.mcdonalds.com/us/en-us/product/big-mac.html',
        'https://www.mcdönalds.com/menu',
      ]) {
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(
                _withSource(
                  appliedBigMac(),
                  url: url,
                  notes: 'More at https://evil.example/nutrition',
                ),
              ),
              onOpenSource: opened.add,
            ),
          ),
        );
        expect(
          find.byKey(const Key('assistSourceLink')),
          findsNothing,
          reason: url,
        );
        expect(find.textContaining('Source:'), findsNothing, reason: url);
        final notes = find.byKey(const Key('assistNotes'));
        expect(
          tester.widget<Text>(notes).data,
          'More at https://evil.example/nutrition',
        );
        expect(
          find.ancestor(of: notes, matching: find.byType(InkWell)),
          findsNothing,
        );
        await tester.tap(notes);
      }
      expect(opened, isEmpty);
    });

    // Run 4 decision 2 (owner, 2026-12-13): the source link sat on its own
    // line 28 pt tall (4-pt padding around one line), under both
    // platforms' minimum tap size. Its hit area is now 44 pt on iOS and 48
    // on Android; the text, its look and where it starts stay the same.
    testWidgets('the source link is 44 pt tall on iOS and 48 on Android, '
        'its text as it was', (tester) async {
      for (final (platform, height) in const [
        (TargetPlatform.iOS, 44.0),
        (TargetPlatform.android, 48.0),
      ]) {
        final opened = <String>[];
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(platform: platform),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: AssistSourceCard(
                view: AssistView.of(appliedBigMac()),
                onUseEstimate: () {},
                onOpenSource: opened.add,
              ),
            ),
          ),
        ));
        // The theme animates from the last platform's.
        await tester.pumpAndSettle();
        final link = find.byKey(const Key('assistSourceLink'));
        final box = tester.getRect(link);
        expect(box.height, height, reason: '$platform');
        expect(box.width, greaterThanOrEqualTo(48), reason: '$platform');
        final text = find.descendant(
          of: link,
          matching: find.text('Source: mcdonalds.com'),
        );
        final textBox = tester.getRect(text);
        // One line of text where it was: at the link's start, 4 pt below
        // the link's top (the padding it always had). The extra height
        // goes below the text, so the text does not move.
        expect(textBox.height, 20, reason: '$platform');
        expect(textBox.left, box.left, reason: '$platform');
        expect(textBox.top, box.top + 4, reason: '$platform');
        final style = tester.widget<Text>(text).style!;
        expect(style.decoration, TextDecoration.underline);
        // A tap anywhere in the hit area opens the source, even at its
        // top and bottom edges, outside the text.
        await tester.tapAt(Offset(textBox.left + 4, box.top + 1));
        await tester.tapAt(Offset(textBox.left + 4, box.bottom - 1));
        expect(opened, [
          'https://mcdonalds.com/us/en-us/product/big-mac.html',
          'https://mcdonalds.com/us/en-us/product/big-mac.html',
        ], reason: '$platform');
      }
    });

    // RC 1.6.0: VoiceOver read the source link as plain text inside the
    // card's text, with no link trait — nothing said it could be opened.
    testWidgets('the source link is announced as a link, with its own '
        'label (en and zh)', (tester) async {
      final handle = tester.ensureSemantics();
      for (final (lang, label) in [
        ('en', 'Source: mcdonalds.com, opens in your browser'),
        ('zh', '来源：mcdonalds.com，在浏览器中打开'),
      ]) {
        final opened = <String>[];
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(appliedBigMac()),
              onUseEstimate: () {},
              onOpenSource: opened.add,
            ),
            lang: lang,
          ),
        );
        final link = find.byKey(const Key('assistSourceLink'));
        expect(
          tester.getSemantics(link),
          matchesSemantics(
            isLink: true,
            label: label,
            hasTapAction: true,
            hasFocusAction: true,
            isFocusable: true,
          ),
          reason: lang,
        );
        // Its own node: the card's text no longer swallows the host, and
        // the host is not read twice.
        final card = tester
            .getSemantics(find.byKey(const Key('assistBrand')))
            .getSemanticsData();
        expect(card.label, isNot(contains('mcdonalds.com')), reason: lang);
        tester.semantics.tap(find.semantics.byLabel(label));
        expect(opened, [
          'https://mcdonalds.com/us/en-us/product/big-mac.html',
        ], reason: lang);
      }

      // No callback: not tappable, so not announced as a link either.
      await tester.pumpWidget(
        _app(AssistSourceCard(view: AssistView.of(appliedBigMac()))),
      );
      final data = tester
          .getSemantics(find.byKey(const Key('assistSourceLink')))
          .getSemanticsData();
      expect(data.flagsCollection.isLink, isFalse);
      expect(data.hasAction(SemanticsAction.tap), isFalse);
      expect(data.label, 'Source: mcdonalds.com');
      handle.dispose();
    });

    // Usual foods §2.4 / D12 / D14: a block decided on a saved answer says
    // when it was fetched and offers Search again.
    testWidgets('a saved answer: the via line names the day it was fetched '
        '(en, zh); Search again on applied and suggested cards', (
      tester,
    ) async {
      for (final (lang, via) in [
        ('en', 'via Claude · saved answer from Mar 2'),
        ('zh', '通过 Claude · 3月2日保存的结果'),
      ]) {
        var again = 0;
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(_saved(appliedBigMac(), '2026-03-02')),
              now: _now,
              onUseEstimate: () {},
              onWrongRestaurant: () {},
              onNotRestaurant: () {},
              onSearchAgain: () => again++,
            ),
            lang: lang,
          ),
        );
        expect(find.text(via), findsOneWidget, reason: lang);
        expect(find.textContaining(lang == 'en' ? 'Oct 24' : '10月24日'),
            findsNothing, reason: lang);
        final button = find.byKey(const Key('assistSearchAgain'));
        expect(button, findsOneWidget, reason: lang);
        expect(
          find.descendant(of: button, matching: find.byIcon(Icons.refresh)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: button,
            matching: find.text(lang == 'en' ? 'Search again' : '重新查询'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('assistUseEstimate')), findsOneWidget);
        await tester.tap(button);
        expect(again, 1);
      }

      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(_saved(suggestedBigMac(), '2026-03-02')),
            now: _now,
            onAccept: () {},
            onSearchAgain: () {},
          ),
        ),
      );
      expect(
        find.text('via Claude (server) · saved answer from Mar 2'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('assistUsePublished')), findsOneWidget);
      expect(find.byKey(const Key('assistSearchAgain')), findsOneWidget);

      // No callback, or a lookup running: no Search again.
      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(_saved(appliedBigMac(), '2026-03-02')),
            onUseEstimate: () {},
          ),
        ),
      );
      expect(find.byKey(const Key('assistSearchAgain')), findsNothing);
      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(_saved(appliedBigMac(), '2026-03-02')),
            lookingUp: true,
            onSearchAgain: () {},
          ),
        ),
      );
      expect(find.byKey(const Key('assistSearchAgain')), findsNothing);
      expect(find.byKey(const Key('assistLookingUp')), findsOneWidget);

      // Unsaved typing: it waits like every answer.
      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(_saved(appliedBigMac(), '2026-03-02')),
            editFirst: true,
            onSearchAgain: () {},
          ),
        ),
      );
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.byKey(const Key('assistSearchAgain')),
            )
            .onPressed,
        isNull,
      );
    });

    // RC 1.6.0: alone on the card, Look up (and a context-only record's
    // Search again) was greyed on a typed-over form with no reason given.
    testWidgets('a lone Look up or Search again waiting for unsaved typing '
        'says why (en, zh)', (tester) async {
      for (final (lang, line) in const [
        ('en', 'Save your changes first to use these buttons.'),
        ('zh', '请先保存修改，再使用这些按钮。'),
      ]) {
        for (final (analysis, button, search) in [
          (bigMacAnalysis(), 'assistLookUp', false),
          (_saved(contextOnlyBigMac(), '2026-03-02'), 'assistSearchAgain',
              true),
        ]) {
          for (final editFirst in [true, false]) {
            await tester.pumpWidget(
              _app(
                lang: lang,
                AssistSourceCard(
                  view: AssistView.of(analysis),
                  editFirst: editFirst,
                  onLookUp: () {},
                  onSearchAgain: search ? () {} : null,
                ),
              ),
            );
            expect(
              tester
                  .widget<ButtonStyleButton>(find.byKey(Key(button)))
                  .onPressed,
              editFirst ? isNull : isNotNull,
            );
            expect(find.text(line), editFirst ? findsOneWidget : findsNothing,
                reason: '$lang $button editFirst=$editFirst');
          }
        }
      }
    });

    testWidgets('a stale suggestion and a context-only record: Search again '
        'replaces Look up; exactly one shows', (tester) async {
      for (final a in [
        editedFirstItem(suggestedBigMac(), 600),
        contextOnlyBigMac(),
      ]) {
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(_saved(a, '2026-03-02')),
              onLookUp: () {},
              onSearchAgain: () {},
            ),
          ),
        );
        expect(find.byKey(const Key('assistSearchAgain')), findsOneWidget);
        expect(find.byKey(const Key('assistLookUp')), findsNothing);

        // Not a saved answer: Look up, as before.
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(a),
              onLookUp: () {},
              onSearchAgain: () {},
            ),
          ),
        );
        expect(find.byKey(const Key('assistSearchAgain')), findsNothing);
        expect(find.byKey(const Key('assistLookUp')), findsOneWidget);

        // A saved answer without the callback: Look up stays.
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(_saved(a, '2026-03-02')),
              onLookUp: () {},
            ),
          ),
        );
        expect(find.byKey(const Key('assistSearchAgain')), findsNothing);
        expect(find.byKey(const Key('assistLookUp')), findsOneWidget);
      }
    });

    testWidgets('a context-only record from a saved answer says so (en, zh)', (
      tester,
    ) async {
      for (final (lang, contextOnly, saved) in [
        (
          'en',
          'No published nutrition found — AI estimate kept',
          'Saved answer from Mar 2.',
        ),
        ('zh', '未找到公布的营养信息 — 保留 AI 估算', '3月2日保存的结果。'),
      ]) {
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(_saved(contextOnlyBigMac(), '2026-03-02')),
              now: _now,
              onSearchAgain: () {},
            ),
            lang: lang,
          ),
        );
        expect(find.text(contextOnly), findsOneWidget, reason: lang);
        expect(find.text(saved), findsOneWidget, reason: lang);
        expect(find.textContaining('McDonald'), findsNothing);
        expect(find.byKey(const Key('assistSearchAgain')), findsOneWidget);
      }
      // Not a saved answer: no such line.
      await tester.pumpWidget(
        _app(AssistSourceCard(view: AssistView.of(contextOnlyBigMac()))),
      );
      expect(find.byKey(const Key('assistContextSaved')), findsNothing);
    });

    testWidgets("last year's answer carries its year (en, zh)",
        (tester) async {
      for (final (lang, via) in [
        ('en', 'via Claude · saved answer from Mar 2, 2026'),
        ('zh', '通过 Claude · 2026年3月2日保存的结果'),
      ]) {
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(_saved(appliedBigMac(), '2026-03-02')),
              now: DateTime(2027, 1, 5),
              onSearchAgain: () {},
            ),
            lang: lang,
          ),
        );
        expect(find.text(via), findsOneWidget, reason: lang);
      }
    });

    testWidgets('without fetched_on nothing changes: the decision day, and no '
        'Search again even with the callback', (tester) async {
      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(appliedBigMac()),
            now: _now,
            onUseEstimate: () {},
            onSearchAgain: () {},
          ),
        ),
      );
      expect(find.text('via Claude · Oct 24'), findsOneWidget);
      expect(find.byKey(const Key('assistSearchAgain')), findsNothing);
    });

    testWidgets('busy or unsaved typing: every answer waits', (tester) async {
      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(appliedBigMac()),
            editFirst: true,
            onUseEstimate: () {},
            onWrongRestaurant: () {},
            onNotRestaurant: () {},
            onCorrect: () {},
          ),
        ),
      );
      expect(
        find.text('Save your changes first to use these buttons.'),
        findsOneWidget,
      );
      for (final k in ['assistUseEstimate', 'assistWrongRestaurant']) {
        final b = tester.widget<ButtonStyleButton>(find.byKey(Key(k)));
        expect(b.onPressed, isNull, reason: k);
      }
    });
  });

  group('MealCard', () {
    // Run 5 decision 1 (owner, 2026-12-13): in zh the chain's Chinese
    // name joins the template's own spaces, on the card's chip and in the
    // "used the chain's numbers" bar; a Latin name keeps them.
    testWidgets('zh: the chip and the applied snackbar join a Chinese '
        'chain name', (tester) async {
      await tester.pumpWidget(
        _app(MealCard(meal: assistMeal(appliedBigMac())), lang: 'zh'),
      );
      expect(find.text('已采用麦当劳公布的数值（1 项）'), findsOneWidget);

      await tester.pumpWidget(
        _app(MealCard(meal: assistMeal(suggestedBigMac())), lang: 'zh'),
      );
      expect(find.text('麦当劳公布为 590 千卡 — 点按查看'), findsOneWidget);

      await tester.pumpWidget(MaterialApp(
        scaffoldMessengerKey: messengerKey,
        home: const Scaffold(body: Text('')),
      ));
      AssistAppliedNotice notice(String key, String name) =>
          AssistAppliedNotice(
            mealId: 1,
            chainKey: key,
            brandName: name,
            oldKcal: 540,
            newKcal: 590,
            undo: () async => true,
          );
      showAppSnackbarWithAction(
          assistAppliedSnackbar(_zh, notice('mcdonalds', "McDonald's")),
          _zh.assistUndo,
          () {});
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('已采用麦当劳公布的数值：540 → 590 千卡'), findsOneWidget);
      expect(find.text('撤销'), findsOneWidget);
      // No Chinese name in the table: the Latin name keeps its spaces.
      expect(assistAppliedSnackbar(_zh, notice('chipotle', 'Chipotle')),
          '已采用 Chipotle 公布的数值：540 → 590 千卡');
      expect(
        AssistView.of(appliedBigMac()).chipText(_en),
        "McDonald's numbers used for 1 item",
      );
    });

    testWidgets('the chip while the stamps hold, and the unseen dot', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(MealCard(meal: assistMeal(appliedBigMac()), assistUnseen: true)),
      );
      expect(
        find.text("McDonald's numbers used for 1 item"),
        findsOneWidget,
      );
      expect(find.byKey(const Key('assistUnseenDot')), findsOneWidget);
      expect(
        find.bySemanticsLabel('Updated from restaurant numbers'),
        findsOneWidget,
      );

      await tester.pumpWidget(
        _app(MealCard(meal: assistMeal(suggestedBigMac()))),
      );
      expect(
        find.text("McDonald's publishes 590 kcal — tap to review"),
        findsOneWidget,
      );
      expect(find.byKey(const Key('assistUnseenDot')), findsNothing);

      await tester.pumpWidget(
        _app(MealCard(meal: assistMeal(suggestedBigMac())), lang: 'zh'),
      );
      expect(find.text('麦当劳公布为 590 千卡 — 点按查看'), findsOneWidget);

      for (final a in [
        editedFirstItem(appliedBigMac(), 600),
        contextOnlyBigMac(),
        bigMacAnalysis(),
      ]) {
        await tester.pumpWidget(
          _app(MealCard(meal: assistMeal(a), assistUnseen: true)),
        );
        expect(find.byKey(const Key('assistChip')), findsNothing);
        expect(find.byKey(const Key('assistUnseenDot')), findsNothing);
      }
    });

    testWidgets('Today: the dot goes once the meal is opened', (tester) async {
      final dao = FakeDao();
      final now = DateTime.now();
      final today =
          '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      final id = dao.put(
        Meal(
          id: 0,
          date: today,
          time: '12:30 PM',
          timestamp: '${today}T12:30:00.000',
          source: MealSource.appWatch,
          analysis: appliedBigMac(),
        ),
      );
      final assist = FakeAssist(dao)..unseenIds = {id};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TodayScreen(
              dao: dao,
              restaurantAssist: assist.controls(),
              settings: FakeSettings(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistUnseenDot')), findsOneWidget);
      await tester.tap(find.byKey(const Key('assistChip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editorAssistCard')), findsOneWidget);
      expect(assist.seen, [id]);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assistUnseenDot')), findsNothing);
    });
  });

  group('chain picker', () {
    test('only names from the chain table; a search filters them', () {
      final keys = {for (final c in sharedUsChains) c.key};
      final all = chainPickerMatches('');
      expect(all, hasLength(sharedUsChains.length));
      expect(all.every((c) => keys.contains(c.key)), isTrue);
      expect(
        chainPickerMatches('mcd').map((c) => c.key),
        contains('mcdonalds'),
      );
      expect(chainPickerMatches("mcdonald's").first.key, 'mcdonalds');
      expect(chainPickerMatches('麦当', zh: true).map((c) => c.key), [
        'mcdonalds',
      ]);
      expect(
        chainPickerMatches('mcd', exclude: 'mcdonalds').map((c) => c.key),
        isNot(contains('mcdonalds')),
      );
      expect(chainPickerMatches('zzzzqqq'), isEmpty);
    });

    test('names that begin with what is typed come first', () {
      List<String> keys(String q) => [
        for (final c in chainPickerMatches(q)) c.key,
      ];
      expect(keys('st').first, 'starbucks');
      expect(keys('su').first, 'subway');
      expect(keys('mcd').first, 'mcdonalds');
      expect(keys('chi').take(8), containsAll(['chick_fil_a', 'chipotle']));
      expect(keys('in').indexOf('in_n_out'), inInclusiveRange(0, 2));
      // Then a later word, then the letters anywhere.
      expect(keys('king'), containsAll(['burger_king', 'smoothie_king']));
    });

    test('a chain whose name starts with "The" stays listed while it is '
        'typed', () {
      List<String> keys(String q) => [
        for (final c in chainPickerMatches(q)) c.key,
      ];
      const theChains = [
        'boiling_crab',
        'capital_grille',
        'cheesecake_factory',
        'coffee_bean',
        'habit_burger',
        'halal_guys',
        'honeybaked',
        'human_bean',
        'kickin_crab',
        'melting_pot',
        'old_spaghetti_factory',
        'original_pancake_house',
      ];
      for (final q in ['The', 'the ', 'THE']) {
        expect(keys(q), containsAll(theChains), reason: q);
        // "the" inside a name still counts.
        expect(keys(q), contains('jack_in_the_box'), reason: q);
      }
      for (final q in [
        'Thec',
        'Thecheese',
        'The Cheese',
        'the cheesecake factory',
        'TheCheesecakeFactory',
        'Cheesecake',
      ]) {
        expect(keys(q), contains('cheesecake_factory'), reason: q);
      }
      expect(keys('Thecheese'), ['cheesecake_factory']);
    });

    testWidgets('the sheet lists table rows only and returns the key', (
      tester,
    ) async {
      String? picked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => picked = await showChainPickerSheet(
                  context,
                  exclude: 'mcdonalds',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Which restaurant?'), findsOneWidget);
      final keys = {for (final c in sharedUsChains) c.key};
      for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
        final k = (tile.key as ValueKey<String>).value;
        expect(k.startsWith('chainPick-'), isTrue);
        expect(keys.contains(k.substring('chainPick-'.length)), isTrue);
      }
      await tester.enterText(
        find.byKey(const Key('chainPickerSearch')),
        'mcdonald',
      );
      await tester.pump();
      expect(
        find.byKey(const Key('chainPick-mcdonalds')),
        findsNothing,
        reason: 'the chain just called wrong is not offered',
      );
      await tester.enterText(
        find.byKey(const Key('chainPickerSearch')),
        'burger king',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('chainPick-burger_king')));
      await tester.pumpAndSettle();
      expect(picked, 'burger_king');

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('chainPickerSearch')),
        'zzzzqqq',
      );
      await tester.pump();
      expect(
        find.text(
          'No chain matches. This list has ${sharedUsChains.length} US '
          'chains. For another restaurant, keep the AI estimate or type the '
          'numbers.',
        ),
        findsOneWidget,
      );
      // The whole table can be scrolled to, not only its first letters.
      await tester.enterText(find.byKey(const Key('chainPickerSearch')), '');
      await tester.pump();
      final list = find.byKey(const Key('chainPickerList'));
      final last = chainPickerMatches('').last;
      await tester.dragUntilVisible(
        find.byKey(Key('chainPick-${last.key}')),
        list,
        const Offset(0, -2000),
      );
      expect(find.byKey(Key('chainPick-${last.key}')), findsOneWidget);
    });
  });

  // Hunt r2assist-1: 'Use published numbers' was offered on suggestions
  // accepting writes nothing for (a published range alone, a leftover
  // deduction since), and the tap did nothing and said nothing. A leftover
  // deduction keeps the suggestion's other answers and offers no lookup
  // (its review: shown stale, the card offered only Look up, which on such
  // a meal can only answer has_leftover).
  group('a suggestion accepting cannot write (hunt r2assist-1)', () {
    const rangeEn =
        'Published as a range, not one number, so there is nothing to use '
        'as is. You can type the calories yourself.';
    const rangeZh = '公布的是热量范围，不是单个数值，无法直接采用。你可以自己输入热量。';
    const leftoverEn =
        'Leftovers were deducted from this meal — the published number is '
        "one whole serving, so it can't be used here.";
    const leftoverZh = '这餐已扣除剩菜 — 公布的数值是一整份，无法直接采用。';

    test('AssistView.canAccept is the write\'s own rule; a range says why in '
        'place of its reason and asks nothing; so does a leftover since', () {
      expect(AssistView.of(suggestedBigMac()).canAccept, isTrue);
      expect(AssistView.of(suggestedSharedBigMac()).canAccept, isTrue);

      for (final a in [suggestedBigMacRange(), suggestedBigMacMealRange()]) {
        final v = AssistView.of(a);
        final reason = v.reason;
        expect(v.kind, AssistViewKind.suggested, reason: reason);
        expect(v.canAccept, isFalse, reason: reason);
        expect(acceptAssistSuggestion(a, now: assistFixtureNow), isNull);
        // A combo asks first; with nothing to use there is nothing to ask.
        expect(v.acceptNeedsConfirm, isFalse, reason: reason);
        expect(_why(v, _en), rangeEn, reason: reason);
        expect(_why(v, _zh), rangeZh, reason: reason);
      }
      expect(
        AssistView.of(suggestedBigMacMealRange()).reason,
        AssistReason.combo,
      );
      // The chip shows what was published, a range as designed.
      expect(
        AssistView.of(suggestedBigMacRange()).chipText(_en),
        "McDonald's publishes 540–620 kcal — tap to review",
      );
      expect(
        AssistView.of(suggestedBigMacRange()).chipText(_zh),
        '麦当劳公布为 540–620 千卡 — 点按查看',
      );

      final eaten = suggestedBigMacThenLeftover();
      expect(
        assistStampValid(eaten),
        isTrue,
        reason: 'the Big Mac is as stamped',
      );
      // Still a suggestion, which Wrong restaurant and Not from a
      // restaurant answer (review of r2assist-1: shown stale, the card
      // offered only Look up, which can only answer has_leftover), with
      // nothing to accept, no chip, and a line saying why.
      final left = AssistView.of(eaten);
      expect(left.kind, AssistViewKind.suggested);
      expect(left.canAccept, isFalse);
      expect(left.acceptNeedsConfirm, isFalse);
      expect(left.showsChip, isFalse);
      expect(left.chipText(_en), isNull);
      expect(left.chipText(_zh), isNull);
      expect(_why(left, _en), leftoverEn);
      expect(_why(left, _zh), leftoverZh);
      expect(left.hasSource, isTrue);
      expect(left.items.single.calories, 590);
      // The deduction comes first, whatever the reason or a range says.
      for (final a in [suggestedSharedBigMac(), suggestedBigMacMealRange()]) {
        final v = AssistView.of({...a, 'leftover': eaten['leftover']});
        expect(v.kind, AssistViewKind.suggested);
        expect(v.canAccept, isFalse);
        expect(v.acceptNeedsConfirm, isFalse);
        expect(v.chipText(_en), isNull);
        expect(_why(v, _en), leftoverEn);
      }
      // A suggestion whose numbers changed since stays stale, leftover or
      // not.
      expect(
        AssistView.of({
          ...editedFirstItem(suggestedBigMac(), 600),
          'leftover': eaten['leftover'],
        }).kind,
        AssistViewKind.suggestedStale,
      );

      // An imported block naming a chain outside the table: shown, with
      // nothing to accept.
      final foreign = suggestedBigMac();
      (foreign['assist'] as Map)['chain_key'] = 'joes_diner';
      expect(AssistView.of(foreign).kind, AssistViewKind.suggested);
      expect(AssistView.of(foreign).canAccept, isFalse);
      // Anything but a suggestion: never.
      for (final a in [
        appliedBigMac(),
        editedFirstItem(suggestedBigMac(), 600),
        contextOnlyBigMac(),
        bigMacAnalysis(),
      ]) {
        expect(AssistView.of(a).canAccept, isFalse);
      }
    });

    testWidgets('a range alone: no Use published numbers, a line says why '
        '(en, zh), and the card can still be answered', (tester) async {
      for (final (lang, why) in [('en', rangeEn), ('zh', rangeZh)]) {
        for (final a in [suggestedBigMacRange(), suggestedBigMacMealRange()]) {
          await tester.pumpWidget(
            _app(
              AssistSourceCard(
                view: AssistView.of(a),
                onAccept: () {},
                onWrongRestaurant: () {},
                onNotRestaurant: () {},
              ),
              lang: lang,
            ),
          );
          final reason = '$lang ${(a['assist'] as Map)['reason']}';
          expect(
            find.byKey(const Key('assistUsePublished')),
            findsNothing,
            reason: reason,
          );
          expect(find.byKey(const Key('assistWhy')), findsOneWidget);
          expect(find.text(why), findsOneWidget, reason: reason);
          expect(
            find.byKey(const Key('assistWrongRestaurant')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('assistNotRestaurant')), findsOneWidget);
        }
      }
      // A suggestion accepting can write keeps the button.
      await tester.pumpWidget(
        _app(
          AssistSourceCard(
            view: AssistView.of(suggestedBigMac()),
            onAccept: () {},
          ),
        ),
      );
      expect(find.byKey(const Key('assistUsePublished')), findsOneWidget);
    });

    testWidgets('a leftover deduction since: a line says why (en, zh), no '
        'Use published numbers and no Look up; Wrong restaurant and Not '
        'from a restaurant still answer it', (tester) async {
      for (final (lang, why) in [('en', leftoverEn), ('zh', leftoverZh)]) {
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(suggestedBigMacThenLeftover()),
              onAccept: () {},
              onWrongRestaurant: () {},
              onNotRestaurant: () {},
              onLookUp: () {},
            ),
            lang: lang,
          ),
        );
        expect(find.byKey(const Key('assistWhy')), findsOneWidget);
        expect(find.text(why), findsOneWidget, reason: lang);
        expect(find.byKey(const Key('assistStale')), findsNothing);
        expect(find.byKey(const Key('assistUsePublished')), findsNothing);
        // A lookup on a meal with a leftover deduction can only answer
        // has_leftover (and would write that over the suggestion).
        expect(find.byKey(const Key('assistLookUp')), findsNothing);
        expect(find.byKey(const Key('assistWrongRestaurant')), findsOneWidget);
        expect(find.byKey(const Key('assistNotRestaurant')), findsOneWidget);
      }
    });

    testWidgets('the meal card: no chip once a leftover deduction left the '
        'suggestion nothing to use; a range keeps its chip', (tester) async {
      await tester.pumpWidget(
        _app(MealCard(meal: assistMeal(suggestedBigMacThenLeftover()))),
      );
      expect(find.byKey(const Key('assistChip')), findsNothing);
      await tester.pumpWidget(
        _app(MealCard(meal: assistMeal(suggestedBigMacRange()))),
      );
      expect(
        find.text("McDonald's publishes 540–620 kcal — tap to review"),
        findsOneWidget,
      );
    });
  });

  // The user's own share of a meal (Quick check, "I ate ½") is a cut with no
  // photo. It scales every food, so the suggestion's own ones too.
  group('on a meal the user ate a part of', () {
    const shareEn =
        'You said you ate part of this meal — the published number is one '
        'whole serving, so it can only be used on the whole meal.';
    const shareZh = '这餐你只吃了一部分 — 公布的数值是一整份，按整餐计算时才能采用。';

    Map<String, dynamic> ate(Map<String, dynamic> analysis, double share) =>
        withMealCheck(analysis, share: share, now: assistFixtureNow)!;

    test('a suggestion stays one, with nothing to accept and the reason; the '
        'whole meal has it back', () {
      for (final share in [0.25, 0.5, 0.75]) {
        final v = AssistView.of(ate(suggestedBigMac(), share));
        expect(v.kind, AssistViewKind.suggested, reason: '$share');
        expect(v.canAccept, isFalse, reason: '$share');
        expect(v.acceptNeedsConfirm, isFalse, reason: '$share');
        expect(v.showsChip, isFalse, reason: '$share');
        expect(v.chipText(_en), isNull, reason: '$share');
        expect(v.whyLines(_en), [shareEn], reason: '$share');
        expect(v.whyLines(_zh), [shareZh], reason: '$share');
        expect(v.items.single.calories, 590, reason: '$share');
      }
      // The share comes first, whatever the reason or a range says.
      for (final a in [suggestedSharedBigMac(), suggestedBigMacMealRange()]) {
        expect(AssistView.of(ate(a, 0.5)).whyLines(_en), [shareEn]);
      }
      final whole = AssistView.of(ate(ate(suggestedBigMac(), 0.5), 1));
      expect(whole.canAccept, isTrue);
      expect(whole.whyLines(_en), isEmpty);
    });

    test('with a leftovers photo on its block too: the same reason, and All '
        'has the suggestion back', () {
      final found = applyFoundLeftover(
              ate(suggestedBigMac(), 0.5), {'leftover_fraction': 0.4},
              leftoverPhotoMd5: 'a' * 32,
              appliedAtIso: '2026-10-24T13:10:00.000')!
          .adjusted;
      final part = AssistView.of(found);
      expect(part.kind, AssistViewKind.suggested);
      expect(part.canAccept, isFalse);
      expect(part.whyLines(_en), [shareEn]);
      final all = ate(found, 1);
      expect((all['leftover'] as Map)['leftover_photo_md5'], 'a' * 32);
      final whole = AssistView.of(all);
      expect(whole.kind, AssistViewKind.suggested);
      expect(whole.canAccept, isTrue);
      expect(whole.showsChip, isTrue);
      expect(whole.whyLines(_en), isEmpty);
    });

    test('a suggestion that no longer fits the whole meal is stale', () {
      for (final (what, a) in [
        ('changed first', ate(editedFirstItem(suggestedBigMac(), 600), 0.5)),
        ('changed since', editedFirstItem(ate(suggestedBigMac(), 0.5), 600)),
      ]) {
        final v = AssistView.of(a);
        expect(v.kind, AssistViewKind.suggestedStale, reason: what);
        expect(v.canAccept, isFalse, reason: what);
      }
    });

    test('published numbers in use were changed since', () {
      expect(AssistView.of(ate(appliedBigMac(), 0.5)).kind,
          AssistViewKind.appliedStale);
      expect(AssistView.of(ate(ate(appliedBigMac(), 0.5), 1)).kind,
          AssistViewKind.applied);
    });

    test('a lookup refused for it did not find that nothing is published', () {
      final half = ate(bigMacAnalysis(), 0.5);
      final refused = recordAssistDecision(
          half,
          decideFixture(half, bigMacFound(),
              verbatim: false, provider: 'claude_plan'))!;
      expect((refused['assist'] as Map)['reason'], AssistReason.hasLeftover);
      expect(AssistView.of(refused).kind, AssistViewKind.none);
      expect(AssistView.of(ate(refused, 1)).kind, AssistViewKind.none);
      // One that found nothing says so, on a part of a meal as on a whole.
      expect(AssistView.of(ate(contextOnlyBigMac(), 0.5)).kind,
          AssistViewKind.contextOnly);
    });

    testWidgets('the card: a line says why (en, zh), no Use published numbers '
        'and no Look up; Wrong restaurant and Not from a restaurant still '
        'answer it', (tester) async {
      for (final (lang, why) in [('en', shareEn), ('zh', shareZh)]) {
        await tester.pumpWidget(
          _app(
            AssistSourceCard(
              view: AssistView.of(ate(suggestedBigMac(), 0.5)),
              onAccept: () {},
              onWrongRestaurant: () {},
              onNotRestaurant: () {},
              onLookUp: () {},
            ),
            lang: lang,
          ),
        );
        expect(find.byKey(const Key('assistWhy')), findsOneWidget);
        expect(find.text(why), findsOneWidget, reason: lang);
        expect(find.byKey(const Key('assistStale')), findsNothing);
        expect(find.byKey(const Key('assistUsePublished')), findsNothing);
        expect(find.byKey(const Key('assistLookUp')), findsNothing);
        expect(find.byKey(const Key('assistWrongRestaurant')), findsOneWidget);
        expect(find.byKey(const Key('assistNotRestaurant')), findsOneWidget);
      }
    });
  });
}
