// Source screening: the domains a client's search is limited to, URL
// normalization, official-domain matching, number grounding, and what
// decideAssist makes of an answer over fake / uncited / third-party
// sources.
import 'package:calorie_tracker/core/restaurant_assist_logic.dart';
import 'package:calorie_tracker/services/assist/clients/citation_check.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_contract_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _bigMac = 'https://www.mcdonalds.com/us/en-us/product/big-mac.html';

/// A client's finished answer: McDonald's Big Mac at [kcal], found at
/// [source]; the search returned [cited], and [evidence] is the text it
/// came with.
LookupOutcome _found({
  required String? source,
  required List<String> cited,
  required List<LookupEvidence> evidence,
  int kcal = 590,
}) =>
    _answer(source: source, cited: cited, evidence: evidence, options: [
      {
        'label': 'Big Mac',
        'serving': '1 sandwich',
        'unit': 'sandwich',
        'calories': kcal,
        'calories_range': null,
        'protein_g': 25,
        'carbs_g': 46,
        'fat_g': 34,
      }
    ]);

/// The same answer as a sum of published parts, or with no numbers.
LookupOutcome _answer({
  required String? source,
  required List<String> cited,
  required List<LookupEvidence> evidence,
  List<Map<String, Object?>> options = const [],
  List<Map<String, Object?>> components = const [],
}) =>
    LookupOutcome(
      kind: LookupOutcomeKind.done,
      provider: LookupRecipient.anthropic,
      result: LookupResult.parse({
        'status': 'found',
        'chain_key': 'mcdonalds',
        'restaurant_name': "McDonald's",
        'matches': [
          {
            'item_index': 0,
            'menu_item': 'Big Mac',
            'match_type': components.isEmpty ? 'exact_item' : 'components_sum',
            'is_drink': false,
            'components': components,
            'options': options,
          }
        ],
        'source_url': source,
        'source_title': 'Big Mac',
        'source_type': 'official_site',
        'source_year': 2026,
        'match_confidence': 0.9,
        'notes': '',
      }, itemCount: 1),
      citedUrls: cited,
      evidence: evidence,
    );

void main() {
  group('normalizeSourceUrl', () {
    final cases = <String?, String?>{
      _bigMac: 'https://mcdonalds.com/us/en-us/product/big-mac.html',
      '$_bigMac?utm_source=openai': 'https://mcdonalds.com/us/en-us/product/big-mac.html',
      '$_bigMac#nutrition': 'https://mcdonalds.com/us/en-us/product/big-mac.html',
      'https://WWW.McDonalds.COM/us/': 'https://mcdonalds.com/us',
      'https://mcdonalds.com': 'https://mcdonalds.com',
      'https://mcdonalds.com./a': 'https://mcdonalds.com/a',
      'HTTPS://www.mcdonalds.com/a': 'https://mcdonalds.com/a',
      '  https://order.chipotle.com/menu//  ': 'https://order.chipotle.com/menu',
      // Not launchable:
      'http://www.mcdonalds.com/us': null,
      'javascript:alert(1)': null,
      'ftp://mcdonalds.com/a': null,
      // Lane B: no port at all, not even the default one.
      'https://mcdonalds.com:443/a': null,
      'https://mcdonalds.com:8443/a': null,
      'https://192.168.1.10/a': null,
      r'https://mcdonalds.com\a': null,
      'https://mcdonalds.com@evil.example/a': null,
      'https://chipötle.com/nutrition': null, // IDN lookalike
      'https://chip%C3%B6tle.com/nutrition': null,
      // Dart would decode %2e in a host into a launchable lookalike.
      'https://chipotle.com%2eevil.com/': null,
      'https://chipotle%2ecom/nutrition': null,
      // A percent-escape in the PATH is fine (and kept as sent).
      'https://mcdonalds.com/menu/big%20mac': 'https://mcdonalds.com/menu/big%20mac',
      'https://mc donalds.com/a': null,
      'https://localhost/a': null,
      '': null,
      null: null,
    };
    for (final e in cases.entries) {
      test('${e.key} → ${e.value}', () {
        expect(normalizeSourceUrl(e.key), e.value);
      });
    }
  });

  test('an official page: the chain\'s domain or a subdomain, never a '
      'lookalike', () {
    bool official(String host) =>
        verifySource('https://$host/menu', const [], 'chipotle').official;
    expect(official('chipotle.com'), isTrue);
    expect(official('www.chipotle.com'), isTrue);
    expect(official('order.chipotle.com'), isTrue);
    expect(official('ORDER.Chipotle.com'), isTrue);
    expect(official('chipotle-nutrition-calculator.com'), isFalse);
    expect(official('notchipotle.com'), isFalse);
    expect(official('chipotle.com.evil.net'), isFalse);
    expect(official('chipotle.co'), isFalse);
  });

  test('cleanDomains: canonical, unique, capped at 5', () {
    expect(
        cleanDomains(const [
          'https://www.McDonalds.com/',
          'mcdonalds.com',
          'bad domain',
          'a.com',
          'b.com',
          'c.com',
          'd.com',
          'e.com',
        ]),
        ['mcdonalds.com', 'a.com', 'b.com', 'c.com', 'd.com']);
  });

  test('canonicalDomain: a plain host name, or null', () {
    expect(canonicalDomain('HTTPS://WWW.Chipotle.com//'), 'chipotle.com');
    expect(canonicalDomain('chipötle.com'), isNull);
    expect(canonicalDomain('chipotle.com:443'), isNull);
  });

  group('grounded', () {
    final rows = <(int, String, bool)>[
      (590, 'Big Mac® | 590 Cal.', true),
      (590, 'Calories 590, Total Fat 34g', true),
      (1050, 'Burrito: 1,050 calories', true),
      (1050, 'Burrito: 1050 calories', true),
      (1050, 'Burrito: 11050 calories', false),
      (1050, 'Burrito: 1050.5 calories', false),
      (1050, 'Burrito: 1,0500', false),
      (590, '5900 Cal', false),
      (590, 'item 2590', false),
      (590, 'ratio 0.590', false),
      (590, 'no numbers here', false),
      (12345, '12,345 kcal', true),
      (0, 'Diet Coke 0 Cal', true),
    ];
    for (final (kcal, text, want) in rows) {
      test('$kcal in "$text" → $want', () {
        expect(grounded(kcal, text), want);
      });
    }
  });

  group('decideAssist on a client\'s answer', () {
    const verbatim = LookupEvidence(
        url: _bigMac, text: 'Big Mac® | 590 Cal. Protein 25g', verbatim: true);

    test('cited + official + grounded applies (query stripped for matching)',
        () {
      final d = decide(_found(
          source: '$_bigMac?utm_source=openai',
          cited: const [_bigMac],
          evidence: const [verbatim]));
      expect(d.outcome, AssistOutcome.apply, reason: d.reason);
      expect(d.reason, AssistReason.ok);
      expect(
          d.source!.url, 'https://mcdonalds.com/us/en-us/product/big-mac.html');
      expect(d.source!.host, 'mcdonalds.com');
    });

    test('a URL on a cited domain that the search did not return → not cited',
        () {
      const other =
          'https://www.mcdonalds.com/us/en-us/product/big-mac-nutrition.html';
      final d = decide(_found(
          source: other,
          cited: const [_bigMac],
          evidence: const [
            verbatim,
            LookupEvidence(url: other, text: '590 Cal', verbatim: true),
          ]));
      expect(d.source!.cited, isFalse);
      expect(d.source!.official, isTrue);
      expect(d.outcome, AssistOutcome.suggest);
      expect(d.reason, AssistReason.sourceNotCited);
    });

    test('missing source → nothing to offer', () {
      final d = decide(_found(
          source: null,
          cited: const [_bigMac],
          evidence: const [verbatim]));
      expect(d.source, isNull);
      expect(d.outcome, AssistOutcome.contextOnly);
      expect(d.reason, AssistReason.sourceNotLaunchable);
    });

    test('third-party page: cited but not official', () {
      const third = 'https://www.fastfoodnutrition.org/mcdonalds/big-mac';
      final d = decide(_found(
          source: third,
          cited: const [third],
          evidence: const [
            LookupEvidence(url: third, text: '563 calories', verbatim: true)
          ],
          kcal: 563));
      expect(d.source!.cited, isTrue);
      expect(d.source!.official, isFalse);
      expect(d.outcome, AssistOutcome.suggest);
      expect(d.reason, AssistReason.sourceNotOfficial);
    });

    test('a number only in the model\'s own span is not grounded', () {
      final d = decide(_found(
          source: _bigMac,
          cited: const [_bigMac],
          evidence: const [
            LookupEvidence(
                url: _bigMac, text: 'The Big Mac has 590 Cal', verbatim: false)
          ]));
      expect(d.grounded, isFalse);
      expect(d.outcome, AssistOutcome.suggest);
      expect(d.reason, AssistReason.notGrounded);
    });

    test('evidence for ANOTHER url does not ground this one', () {
      const other = 'https://www.mcdonalds.com/other';
      final d = decide(_found(
          source: _bigMac,
          cited: const [_bigMac, other],
          evidence: const [
            LookupEvidence(url: other, text: '590 Cal', verbatim: true)
          ]));
      expect(d.outcome, AssistOutcome.suggest);
      expect(d.reason, AssistReason.notGrounded);
    });

    test('a fabricated figure is caught even when another is grounded', () {
      AssistDecision sum(String pageText) => decide(_answer(
              source: _bigMac,
              cited: const [_bigMac],
              evidence: [
                LookupEvidence(url: _bigMac, text: pageText, verbatim: true)
              ],
              components: const [
                {
                  'name': 'Bun',
                  'calories': 240,
                  'protein_g': 8,
                  'carbs_g': 44,
                  'fat_g': 4,
                },
                {
                  'name': 'Patties',
                  'calories': 350,
                  'protein_g': 17,
                  'carbs_g': 2,
                  'fat_g': 30,
                },
              ]));
      final both = sum('Bun 240 Cal. Patties 350 Cal.');
      expect(both.items.single.pick.figures, [240, 350]);
      expect(both.outcome, AssistOutcome.apply, reason: both.reason);
      final one = sum('Bun 240 Cal. Patties 310 Cal.');
      expect(one.grounded, isFalse);
      expect(one.outcome, AssistOutcome.suggest);
      expect(one.reason, AssistReason.notGrounded);
    });

    test('no figures → nothing to offer', () {
      final d = decide(_answer(
          source: _bigMac,
          cited: const [_bigMac],
          evidence: const [verbatim]));
      expect(d.outcome, AssistOutcome.contextOnly);
      expect(d.reason, AssistReason.noUsableMatch);
    });
  });
}
