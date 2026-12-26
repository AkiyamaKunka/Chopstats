/// Guard for joinCjkSpaces (core/cjk_spacing.dart): every zh template whose
/// ASCII space sits between a CJK character and a {placeholder} that can
/// hold a provider, plan, company or recipient name ('通过 {provider}',
/// '{provider} 暂不支持') shows a space between two Chinese characters once
/// that name is CJK (你服务器上的豆包, 豆包). Each such key must be listed
/// here with the lib files that show it, and every call in those files must
/// sit inside joinCjkSpaces(…). A new zh string with such a space fails
/// this test until its display sites are wrapped and it is listed.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Placeholders that can hold a provider, plan, company or recipient name,
/// plus {name} (a food name the user typed, never wrapped: below) and
/// {brand} (a chain's name, Chinese in zh: 麦当劳).
const _namePlaceholders = {
  'provider',
  'company',
  'recipient',
  'plan',
  'name',
  'brand',
  'target',
};

/// Key → the lib files that show it, each call wrapped in joinCjkSpaces.
const _wrapped = <String, List<String>>{
  'aiStopSharingBody': ['lib/ui/screens/settings_screen.dart'],
  'aiStopSharingBodyPlay': ['lib/ui/screens/settings_screen.dart'],
  'aiStopSharingBodyWithLookups': ['lib/ui/screens/settings_screen.dart'],
  'aiStopSharingBodyWithLookupsPlay': ['lib/ui/screens/settings_screen.dart'],
  'aiStopSharingDone': ['lib/ui/screens/settings_screen.dart'],
  'aiStopSharingDoneWithLookups': ['lib/ui/screens/settings_screen.dart'],
  'aiStopSharingRow': ['lib/ui/screens/settings_screen.dart'],
  'aiStopSharingTitle': ['lib/ui/screens/settings_screen.dart'],
  'apiKeyGet': ['lib/ui/screens/settings/api_key_page.dart'],
  'apiKeyHowTo': ['lib/ui/screens/settings/api_key_page.dart'],
  'apiKeyNotAllowed': ['lib/ui/screens/settings/api_key_page.dart'],
  'apiKeyNotOfThis': ['lib/ui/screens/settings/api_key_page.dart'],
  'apiKeyOfOther': ['lib/ui/screens/settings/api_key_page.dart'],
  'apiKeyOfOtherNotSaved': ['lib/ui/screens/settings/api_key_page.dart'],
  'apiKeyRefused': [
    'lib/ui/screens/settings/api_key_status.dart',
    'lib/ui/screens/settings/provider_page.dart',
  ],
  'apiKeyServiceDown': ['lib/ui/screens/settings/api_key_status.dart'],
  'apiKeySwitchTo': ['lib/ui/screens/settings/api_key_page.dart'],
  'assistVia': ['lib/ui/widgets/assist_source_card.dart'],
  'assistViaSaved': ['lib/ui/widgets/assist_source_card.dart'],
  // {brand} is the chain's zh name (assistBrandLabel: 麦当劳); no chain name
  // has a space of its own between two Chinese characters
  // (cjk_spacing_test), so only the template's spaces are joined.
  'assistAppliedSnack': ['lib/ui/outcome_text.dart'],
  'assistChipApplied': ['lib/ui/assist_view.dart'],
  'assistChipSuggested': ['lib/ui/assist_view.dart'],
  'autoScanNoticeAccount': ['lib/ui/outcome_text.dart'],
  'autoScanNoticeBilling': ['lib/ui/outcome_text.dart'],
  'autoScanNoticeRegion': ['lib/ui/outcome_text.dart'],
  'autoScanPausedAccount': ['lib/ui/outcome_text.dart'],
  'autoScanPausedBilling': ['lib/ui/outcome_text.dart'],
  'autoScanPausedRegion': ['lib/ui/outcome_text.dart'],
  'autoScanPausedRegionMainland': ['lib/ui/outcome_text.dart'],
  // {target} is '智谱 GLM', '你的服务器' or a Latin name.
  'diagEndpointAnswered': ['lib/ui/diagnostics.dart'],
  'diagEndpointUnreachable': ['lib/ui/diagnostics.dart'],
  'diagFixVpnRegion': ['lib/ui/diagnostics.dart'],
  'errRegionBlocked': [
    'lib/services/nl/executor.dart',
    'lib/ui/diagnostics.dart',
    'lib/ui/outcome_text.dart',
    'lib/ui/screens/settings/api_key_status.dart',
  ],
  'errRegionBlockedMainland': [
    'lib/services/nl/executor.dart',
    'lib/ui/diagnostics.dart',
    'lib/ui/outcome_text.dart',
  ],
  'lookbackSheetHintSends': ['lib/ui/screens/settings_screen.dart'],
  'mealNoteAsking': ['lib/ui/screens/meal_editor_screen.dart'],
  'mealNoteFooter': ['lib/ui/screens/meal_editor_screen.dart'],
  'nlMissingKey': ['lib/services/nl/executor.dart'],
  'reasonRegionBlocked': ['lib/ui/outcome_text.dart'],
  'restaurantUnsupported': ['lib/ui/screens/settings/restaurant_section.dart'],
  'settingsPhotosFooterOff': ['lib/ui/screens/settings_screen.dart'],
  'settingsPhotosFooterOnAndroid': ['lib/ui/screens/settings_screen.dart'],
  'settingsPhotosFooterOnIos': ['lib/ui/screens/settings_screen.dart'],
  'settingsPhotosFooterOnOpen': ['lib/ui/screens/settings_screen.dart'],
  'watcherDisclosureBody': [
    'lib/ui/ai_consent.dart',
    'lib/ui/app.dart',
    'lib/ui/screens/settings_screen.dart',
  ],
  'watcherDisclosureBodyMainland': [
    'lib/ui/ai_consent.dart',
    'lib/ui/screens/settings_screen.dart',
  ],
  'aiConsentChinaNote': ['lib/ui/ai_consent.dart', 'lib/ui/app.dart'],
  'setupLinkReplacesAi': ['lib/ui/app.dart'],
  'setupLinkSharing': ['lib/ui/app.dart'],
  // Built into the consent text first, then the whole text is wrapped
  // (ai_consent.dart: `final text = joinCjkSpaces(…)`): see _downstream.
  'aiConsentBody': ['lib/ui/ai_consent.dart'],
  'aiConsentServerRecipient': ['lib/ui/ai_consent.dart'],
  'aiConsentServerRecipientNoHost': ['lib/ui/ai_consent.dart'],
};

/// Keys whose call builds a part that joinCjkSpaces wraps a few lines later,
/// so the call itself is not inside the wrap.
const _downstream = {
  'aiConsentBody',
  'aiConsentServerRecipient',
  'aiConsentServerRecipientNoHost',
};

/// Known and NOT wrapped: none. {name} is a food name the user typed, and
/// joinCjkSpaces would also drop a space inside it ('红烧 牛肉'), so the
/// Edit meal note lines are never wrapped: their zh templates carry no
/// space of their own ('新增{name}，', '去掉{name}，'), so the guard does not
/// flag them. outcomeSavedSummary ('{name} —— 约') is not flagged either:
/// its space sits beside a dash, which joinCjkSpaces keeps anyway.
const _knownUnwrapped = <String>{};

const _cjk = r'[　-〿㐀-䶿一-鿿＀-￯]';

/// zh keys with an ASCII space between a CJK character and one of
/// [_namePlaceholders] (either side; ICU plural/select bodies included).
Set<String> _flaggedKeys() {
  final arb = jsonDecode(File('lib/l10n/app_zh.arb').readAsStringSync())
      as Map<String, dynamic>;
  final names = _namePlaceholders.join('|');
  final before = RegExp('$_cjk \\{($names)\\}');
  final after = RegExp('\\{($names)\\} $_cjk');
  return {
    for (final e in arb.entries)
      if (!e.key.startsWith('@') &&
          e.value is String &&
          (before.hasMatch(e.value as String) ||
              after.hasMatch(e.value as String)))
        e.key,
  };
}

/// lib/**.dart files (generated l10n left out) that call `.key(`.
Map<String, String> _libSources() => {
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) =>
              f.path.endsWith('.dart') && !f.path.startsWith('lib/l10n/')))
        f.path: f.readAsStringSync(),
    };

void main() {
  test('every zh space beside a CJK-capable name is listed, wrapped or known',
      () {
    final flagged = _flaggedKeys();
    final listed = {..._wrapped.keys, ..._knownUnwrapped};
    expect(flagged.difference(listed), isEmpty,
        reason: 'a zh template puts an ASCII space beside a name that can '
            'be Chinese: wrap its display sites in joinCjkSpaces and list it '
            'in _wrapped');
    expect(listed.difference(flagged), isEmpty,
        reason: 'listed keys no longer have such a space: drop them');
  });

  test('each listed key is shown only by its files, every call wrapped', () {
    final sources = _libSources();
    for (final entry in _wrapped.entries) {
      final call = RegExp('\\.${entry.key}\\(');
      final callers = {
        for (final s in sources.entries)
          if (call.hasMatch(s.value)) s.key,
      };
      expect(callers, entry.value.toSet(),
          reason: '${entry.key} is shown by files the guard does not list');
      for (final file in entry.value) {
        final src = sources[file]!;
        expect(src, contains('joinCjkSpaces('), reason: file);
        if (_downstream.contains(entry.key)) continue;
        for (final m in call.allMatches(src)) {
          final from = m.start < 400 ? 0 : m.start - 400;
          final lead = src.substring(from, m.start);
          final open = lead.lastIndexOf('joinCjkSpaces(');
          expect(open, isNot(-1),
              reason: '${entry.key} in $file at offset ${m.start} is not '
                  'inside joinCjkSpaces(…)');
          // Still inside the wrap: more '(' than ')' since it opened.
          final tail = lead.substring(open);
          final depth = '('.allMatches(tail).length -
              ')'.allMatches(tail).length;
          expect(depth, greaterThan(0),
              reason: '${entry.key} in $file at offset ${m.start} is not '
                  'inside joinCjkSpaces(…)');
        }
      }
    }
  });
}
