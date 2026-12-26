/// Every API-key provider's page says where its key comes from, while there
/// is none, and what to know about the service's keys. Gemini (the default),
/// OpenAI and Anthropic fell through to the generic 'The key saves as you
/// type' footer while the six newer providers named their console
/// (2026-10-12 testing loop).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/services/analyzer/api_key_chars.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';

import 'fakes.dart';

Future<void> _pump(WidgetTester tester, Locale locale, String provider,
    {String key = ''}) async {
  tester.view.physicalSize = const Size(800, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final settings = FakeSettings(keys: {provider: key})..provider = provider;
  await tester.pumpWidget(MaterialApp(
    key: UniqueKey(),
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: ApiKeyProviderPage(settings: settings),
  ));
  await tester.pumpAndSettle();
}

void main() {
  for (final MapEntry(key: provider, value: site) in apiKeySites.entries) {
    testWidgets('$provider: the key footer names $site in en and zh, until '
        'there is a key', (tester) async {
      for (final (locale, generic) in [
        (const Locale('en'), 'The key saves as you type.'),
        (const Locale('zh'), '输入即保存。'),
      ]) {
        await _pump(tester, locale, provider);
        expect(find.textContaining(site), findsOneWidget);
        expect(find.textContaining(generic), findsNothing);
        await _pump(tester, locale, provider, key: 'k');
        expect(find.textContaining(site), findsNothing);
        expect(find.textContaining(generic), findsNothing);
      }
    });
  }

  // English is neutral (owner decision R-F11, 2026-10-29): the free tier,
  // no VPN note. The Chinese footer keeps its mainland-China hint.
  // Run 7 (U1/U4): the free tier's small daily limit and its data use
  // (Google may use inputs and have people review them) are said where
  // the free tier is offered, with billing as the way out.
  // What Google's terms for its API ask of the person with the key is said
  // there as well.
  testWidgets('Gemini says it has a free tier, and what Google asks; only '
      'Chinese adds the VPN hint', (tester) async {
    await _pump(tester, const Locale('en'), 'gemini', key: 'k');
    expect(
        find.text('Gemini has a free tier, but it allows only a limited '
            'number of photos a day, and on it Google may use what you send '
            'to improve its AI and let people review it. Turning on billing '
            'in AI Studio lifts the limit and avoids this — worth doing '
            "before photos are logged automatically. Google's terms: you "
            'must be 18 or older; in the European Economic Area, the UK and '
            'Switzerland, apps may use only the paid tier. Stored securely '
            'on this phone.'),
        findsOneWidget);
    await _pump(tester, const Locale('zh'), 'gemini', key: 'k');
    final zh = tester.widget<Text>(find.textContaining('Google 的条款')).data!;
    expect(zh, startsWith('Gemini 有免费额度，中国大陆需 VPN。'));
    for (final word in [
      '改进',
      '人工',
      '开通付费',
      '18 岁',
      '欧洲经济区、英国和瑞士',
      '。安全存储在本机。',
    ]) {
      expect(zh, contains(word));
    }
  });
}
