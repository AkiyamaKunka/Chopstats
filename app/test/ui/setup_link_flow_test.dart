// One-click setup (2026-09-28): a bitewise://setup link must be CONFIRMED
// before it changes where photos go, then land the user on Settings with
// the server configured. Malformed links are refused with a message.
import 'dart:async';

import 'package:calorie_tracker/core/ai_consent.dart'
    show aiConsentMealNoteVersion;
import 'package:calorie_tracker/core/cjk_spacing.dart' show joinCjkSpaces;
import 'package:calorie_tracker/core/server_transport.dart';
import 'package:calorie_tracker/core/setup_link.dart'
    show setupLinkRepeatWindow;
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/l10n/app_localizations_zh.dart';
import 'package:calorie_tracker/services/settings/app_settings.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/di.dart' show createSettingsStore;
import 'package:calorie_tracker/ui/provider_names.dart'
    show providerDisplayLabel;
import 'package:calorie_tracker/ui/screens/settings/subscription_page.dart';
import 'package:calorie_tracker/ui/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analyzer/server_analyzer_test.dart' show MemoryKeyStore;
import 'fakes.dart';

void main() {
  const key = 'k1234567890abcdef';
  final good = Uri.parse(
      'bitewise://setup?server=https%3A%2F%2F10.0.0.7&key=$key&backend=claude');
  const anotherCame = 'Another setup link came in. This question is about the '
      'first one. To use the other, cancel and open it again.';

  (UiServices, FakeSettings, StreamController<Uri>) rig() {
    final settings = FakeSettings(apiKey: 'old', watcherEnabled: false);
    final links = StreamController<Uri>.broadcast();
    return (
      UiServices(
        dao: FakeDao(),
        analyzer: FakeAnalyzer(),
        executor: FakeExecutor(),
        settings: settings,
        picker: FakePicker(),
        requestPhotoPermission: () async => true,
        setupLinks: links.stream,
      ),
      settings,
      links,
    );
  }

  testWidgets('a valid link asks first, then configures the server',
      (tester) async {
    final (services, settings, links) = rig();
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    links.add(good);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsOneWidget);
    expect(find.textContaining('https://10.0.0.7'), findsOneWidget);
    expect(find.textContaining('••••cdef'), findsOneWidget,
        reason: 'the key is shown masked, never in full');
    // The AI is named as Settings names it, not by the link's raw id, and
    // never as a 'Plan' (owner decision R-F5, 2026-10-29).
    expect(find.textContaining('AI: Claude (server)'), findsOneWidget);
    expect(find.textContaining(': claude'), findsNothing);
    expect(find.textContaining('Plan'), findsNothing);
    // Confirming is the consent, recorded under the current text: the
    // dialog lists what that text adds, the Edit meal note.
    expect(
        find.textContaining('recent meals and a note you send in Edit meal '
            '(with that meal) to Anthropic'),
        findsOneWidget);
    expect(settings.serverBaseUrl, isNot('https://10.0.0.7'),
        reason: 'nothing changes before confirmation');

    await tester.tap(find.byKey(const Key('setupLinkConfirm')));
    await tester.pumpAndSettle();
    expect(settings.provider, 'server');
    expect(settings.serverBackend, 'claude');
    expect(settings.serverBaseUrl, 'https://10.0.0.7');
    expect(settings.apiKey, key);
    // Address and key in one change (review of PR 74): written one after
    // the other, a frame between them saw the link's address with the
    // previous server's key.
    expect(settings.serverSetups, [('claude', 'https://10.0.0.7', key)]);
    expect(settings.updateCalls, 0);
    expect(settings.aiConsentWrites, [('server:claude', true)]);
    expect(settings.aiConsentVersion('server:claude'),
        greaterThanOrEqualTo(aiConsentMealNoteVersion),
        reason: 'the first note asks nothing more');
    await links.close();
  });

  // The owner's phone is Chinese: the sheet read 套餐：claude (the raw
  // backend id) while the Settings row it lands on said Claude 订阅 (since
  // R-F5, 2026-10-29: AI：你服务器上的 Claude), and
  // its 12-glyph title wrapped to an orphaned 器？ on the iPhone 17 Pro
  // (loop find 2026-10-10). The id is still what gets saved.
  testWidgets('zh: the sheet names the plan as Settings does, title fits',
      (tester) async {
    final (services, settings, links) = rig();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: HomeShell(services: services),
    ));
    links.add(Uri.parse(
        'bitewise://setup?server=https%3A%2F%2F10.0.0.7&key=$key&backend=glm'));
    await tester.pumpAndSettle();
    expect(find.text('用此链接配置服务器？'), findsOneWidget);
    expect(find.textContaining('AI：你服务器上的 GLM'), findsOneWidget);
    expect(find.textContaining('：glm'), findsNothing);
    expect(find.textContaining('套餐'), findsNothing);
    expect(find.textContaining('以及你在「编辑这一餐」里发送的说明（连同那一餐）'),
        findsOneWidget);

    await tester.tap(find.byKey(const Key('setupLinkConfirm')));
    await tester.pumpAndSettle();
    expect(settings.serverBackend, 'glm',
        reason: 'the raw id is saved; only the sheet shows the label');
    await links.close();
  });

  // zh puts an ASCII space beside {company}: wrong between two Chinese
  // characters (core/cjk_spacing), kept inside 智谱 AI.
  testWidgets('zh: no space between two Chinese characters by the company',
      (tester) async {
    final (services, _, links) = rig();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: HomeShell(services: services),
    ));
    links.add(Uri.parse(
        'bitewise://setup?server=https%3A%2F%2F10.0.0.7&key=$key&backend=doubao'));
    await tester.pumpAndSettle();
    expect(find.textContaining('转交给火山引擎（豆包）。确认即表示'), findsOneWidget);
    expect(find.textContaining('火山引擎（豆包）在中国大陆'), findsOneWidget);
    await links.close();
  });

  testWidgets('cancel leaves settings untouched', (tester) async {
    final (services, settings, links) = rig();
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    links.add(good);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(settings.apiKey, 'old');
    expect(settings.serverBaseUrl, isNot('https://10.0.0.7'));
    await links.close();
  });

  testWidgets('a malformed link is refused, not guessed', (tester) async {
    final (services, settings, links) = rig();
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    links.add(Uri.parse('bitewise://setup?server=ftp%3A%2F%2Fx&key=$key'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsNothing);
    expect(find.text('That setup link is not valid.'), findsOneWidget);
    expect(settings.apiKey, 'old');
    await links.close();
  });

  // Review of the setup lane: a percent-escape that is not UTF-8 (a key's
  // accented letter escaped as Latin-1) threw out of the parser after the
  // handler had noted the link: nothing was said at all. It is not valid.
  testWidgets('a link whose escape is not UTF-8 is said to be not valid',
      (tester) async {
    final (services, settings, links) = rig();
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    links.add(Uri.parse('bitewise://setup?server=https%3A%2F%2F10.0.0.7'
        '&key=k1234567890abcd%E9'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('setupLinkConfirm')), findsNothing);
    expect(find.text('That setup link is not valid.'), findsOneWidget);
    expect(settings.apiKey, 'old');
    await links.close();
  });

  // Owner decision 2026-11-13: plain http is refused everywhere. A link
  // naming an http:// server sets nothing up and says why, in both
  // languages; with the https switch off it is confirmed as before.
  final plain = Uri.parse(
      'bitewise://setup?server=http%3A%2F%2F10.0.0.7&key=$key&backend=claude');

  for (final (locale, text) in [
    (const Locale('en'), 'That setup link names a server without https://. '
        'Chopstats sends nothing to a plain http:// server, so nothing was '
        'set up.'),
    (const Locale('zh'), '这个配置链接里的服务器地址不是 https://。动筷日记不会向普通的 '
        'http:// 服务器发送任何内容，所以没有进行任何设置。'),
  ]) {
    testWidgets('an http:// server link is refused and says why '
        '(${locale.languageCode})', (tester) async {
      debugRequireHttpsServerOverride = true;
      addTearDown(() => debugRequireHttpsServerOverride = null);
      final (services, settings, links) = rig();
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomeShell(services: services),
      ));
      links.add(plain);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('setupLinkConfirm')), findsNothing);
      expect(find.text(text), findsOneWidget);
      expect(settings.apiKey, 'old');
      expect(settings.serverBaseUrl, isNot(contains('10.0.0.7')));
      expect(settings.aiConsentWrites, isEmpty);
      await links.close();
    });
  }

  testWidgets('an http:// server link with the https switch off is '
      'confirmed as before', (tester) async {
    debugRequireHttpsServerOverride = false;
    addTearDown(() => debugRequireHttpsServerOverride = null);
    final (services, settings, links) = rig();
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    links.add(plain);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('setupLinkConfirm')));
    await tester.pumpAndSettle();
    expect(settings.serverBaseUrl, 'http://10.0.0.7');
    expect(settings.apiKey, key);
    await links.close();
  });

  testWidgets('a cold-start link is handled too', (tester) async {
    final settings = FakeSettings(apiKey: 'old', watcherEnabled: false);
    final services = UiServices(
      dao: FakeDao(),
      analyzer: FakeAnalyzer(),
      executor: FakeExecutor(),
      settings: settings,
      picker: FakePicker(),
      requestPhotoPermission: () async => true,
      initialSetupLink: () async => good,
    );
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsOneWidget);
  });

  // Review 2026-10-25: app_links' stream also carries the link that
  // cold-started the app, which the initial-link read delivered already —
  // two confirmations for one link (simctl openurl on a cold start).
  testWidgets('a cold-start link that the stream repeats asks once',
      (tester) async {
    final settings = FakeSettings(apiKey: 'old', watcherEnabled: false);
    final links = StreamController<Uri>.broadcast();
    final services = UiServices(
      dao: FakeDao(),
      analyzer: FakeAnalyzer(),
      executor: FakeExecutor(),
      settings: settings,
      picker: FakePicker(),
      requestPhotoPermission: () async => true,
      setupLinks: links.stream,
      initialSetupLink: () async => good,
    );
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    links.add(good);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsOneWidget);
    expect(find.textContaining(anotherCame), findsNothing);
    await tester.tap(find.byKey(const Key('setupLinkConfirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsNothing,
        reason: 'no second dialog behind the first');
    expect(settings.apiKey, key);
    await links.close();
  });

  // LINK-1 (2026-11-22): app_links answers every initial-link read with the
  // first link it was given, for as long as the plugin lives, and each shell
  // reads it in initState. The second shell that a bare link's route pushed
  // (RCREL-V-1), or a shell built again, asked about that link once more.
  // di.dart reads the plugin through launchLinkOnce (production_wiring_test
  // pins the line).
  for (final pushed in [true, false]) {
    testWidgets(
        'two shells in a row ask about the launch link once '
        '(${pushed ? 'the second pushed over the first' : 'the first gone'})',
        (tester) async {
      final settings = FakeSettings(apiKey: 'old', watcherEnabled: false);
      var pluginReads = 0;
      // As app_links: the same link, to every read.
      final initial = launchLinkOnce(() async {
        pluginReads++;
        return good;
      });
      var shellReads = 0;
      final services = UiServices(
        dao: FakeDao(),
        analyzer: FakeAnalyzer(),
        executor: FakeExecutor(),
        settings: settings,
        picker: FakePicker(),
        requestPhotoPermission: () async => true,
        initialSetupLink: () {
          shellReads++;
          return initial();
        },
      );
      await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('setupLinkConfirm')), findsOneWidget);
      await tester.tap(find.byKey(const Key('setupLinkConfirm')));
      await tester.pumpAndSettle();
      expect(settings.serverSetups, [('claude', 'https://10.0.0.7', key)]);

      if (pushed) {
        unawaited(Navigator.of(tester.element(find.byType(HomeShell))).push(
            MaterialPageRoute<void>(
                builder: (_) => HomeShell(services: services))));
      } else {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester
            .pumpWidget(MaterialApp(home: HomeShell(services: services)));
      }
      await tester.pumpAndSettle();
      expect(shellReads, 2, reason: 'the second shell read it too');
      expect(find.byKey(const Key('setupLinkConfirm')), findsNothing,
          reason: 'the launch link is asked about once');
      expect(settings.serverSetups, hasLength(1));
      expect(pluginReads, 1);
    });
  }

  testWidgets('the same link opened again later asks again, but not over its '
      'own question', (tester) async {
    final (services, settings, links) = rig();
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    links.add(good);
    await tester.pumpAndSettle();
    // The window is measured on the wall clock.
    await tester.runAsync(() => Future<void>.delayed(
        setupLinkRepeatWindow + const Duration(milliseconds: 50)));
    links.add(good);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsOneWidget,
        reason: 'its question is still open');
    expect(find.textContaining(anotherCame), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsNothing);
    links.add(good);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsOneWidget);
    expect(settings.apiKey, 'old');
    await links.close();
  });

  // Several links in a row (a web page, or codes scanned one after the
  // other). With one question each, the newest on top, confirming them all
  // would leave the server of the FIRST link.
  testWidgets('a link that comes while a question is open is dropped: the '
      'question says so, and it asks when it is opened again', (tester) async {
    final (services, settings, links) = rig();
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    final other = Uri.parse(
        'bitewise://setup?server=https%3A%2F%2Fother.example&key=$key');
    links
      ..add(good)
      ..add(other);
    await tester.pumpAndSettle();
    links
      ..add(other)
      ..add(Uri.parse('bitewise://setup?server=nothing'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsOneWidget);
    expect(find.textContaining('https://10.0.0.7'), findsOneWidget);
    expect(find.textContaining(anotherCame), findsOneWidget);
    expect(find.text('That setup link is not valid.'), findsNothing,
        reason: 'it would read as said about the link being asked about');

    await tester.tap(find.byKey(const Key('setupLinkConfirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsNothing);
    expect(settings.serverSetups, [('claude', 'https://10.0.0.7', key)]);

    links.add(other);
    await tester.pumpAndSettle();
    expect(find.textContaining('https://other.example'), findsOneWidget);
    expect(find.textContaining(anotherCame), findsNothing,
        reason: 'said about the question before');
    await links.close();
  });

  // The question on the screen is then not about the link just opened: the
  // setup script run again with a corrected key, a second code scanned, or
  // one's own link after a stranger's that was left unanswered. It says so
  // where reading starts, also when it had been read down to its end.
  for (final (locale, line, other) in const [
    (
      Locale('en'),
      anotherCame,
      // The same server with another key.
      'bitewise://setup?server=https%3A%2F%2F10.0.0.7&key=k1234567890bbbb'
          '&backend=claude'
    ),
    (
      Locale('zh'),
      '又收到一个配置链接。这里问的仍是第一个。要用另一个，请取消后重新打开它。',
      'bitewise://setup?server=damaged'
    ),
  ]) {
    testWidgets('the open question starts with the line that another link '
        'came (${locale.languageCode})', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 360);
      addTearDown(tester.view.reset);
      final (services, settings, links) = rig();
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomeShell(services: services),
      ));
      links.add(good);
      await tester.pumpAndSettle();
      final question = find.textContaining('••••cdef');
      ScrollPosition scrolled() => tester
          .state<ScrollableState>(find
              .descendant(
                  of: find.byType(AlertDialog),
                  matching: find.byType(Scrollable))
              .first)
          .position;
      scrolled().jumpTo(scrolled().maxScrollExtent);
      await tester.pumpAndSettle();
      expect(scrolled().pixels, greaterThan(0), reason: 'read to its end');

      // Neither is another setup link.
      links
        ..add(good)
        ..add(Uri.parse('ShareMedia-dev.calorietracker.calorieTracker:share'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(question).data, isNot(contains(line)));

      final confirm = find.byKey(const Key('setupLinkConfirm'));
      final press = await tester.startGesture(tester.getCenter(confirm));
      links.add(Uri.parse(other));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(question).data, startsWith('$line\n\n'));
      expect(scrolled().pixels, 0, reason: 'back at its start');
      expect(
          tester
              .getSemantics(question)
              .getSemanticsData()
              .flagsCollection
              .isLiveRegion,
          isTrue,
          reason: 'a screen reader says it');
      await press.up();
      await tester.pumpAndSettle();
      expect(confirm, findsOneWidget,
          reason: 'the press began before the line was there');

      // Confirming it is still the answer to the link that it names.
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(settings.serverSetups, [('claude', 'https://10.0.0.7', key)]);
      await links.close();
    });
  }

  // The question fades in, and its button is in place from the first frame:
  // a tap meant for what was on the screen before would confirm it unread.
  testWidgets('a tap that began before the question was fully drawn confirms '
      'nothing', (tester) async {
    final (services, settings, links) = rig();
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    links.add(good);
    await tester.pump();
    await tester.pump();
    final confirm = find.byKey(const Key('setupLinkConfirm'));
    final at = tester.getCenter(confirm);
    await tester.tapAt(at); // in its first frame
    await tester.pump(const Duration(milliseconds: 100));
    final press = await tester.startGesture(at); // as it fades in
    await tester.pumpAndSettle();
    await press.up(); // once it is drawn
    await tester.pumpAndSettle();
    expect(confirm, findsOneWidget, reason: 'still asking');
    expect(settings.serverSetups, isEmpty);
    expect(settings.aiConsentWrites, isEmpty);

    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(settings.serverSetups, [('claude', 'https://10.0.0.7', key)]);
    await links.close();
  });

  // Confirming overwrites the upload key of the server in use, or moves
  // photos from another AI service to the server: the question names both.
  group('the question names what the link replaces', () {
    final link = Uri.parse('bitewise://setup?server=https%3A%2F%2Fnew.example'
        '&key=$key&backend=claude');

    /// Opens [link] over [settings]; the question's text.
    Future<String> ask(WidgetTester tester, SettingsStore settings,
        {Locale locale = const Locale('en')}) async {
      final links = StreamController<Uri>.broadcast();
      addTearDown(links.close);
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(), // no question left from the ask before
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomeShell(
            services: UiServices(
          dao: FakeDao(),
          analyzer: FakeAnalyzer(),
          executor: FakeExecutor(),
          settings: settings,
          picker: FakePicker(),
          requestPhotoPermission: () async => true,
          setupLinks: links.stream,
        )),
      ));
      links.add(link);
      await tester.pumpAndSettle();
      return tester
          .widgetList<Text>(find.descendant(
              of: find.byType(AlertDialog), matching: find.byType(Text)))
          .map((t) => t.data ?? '')
          .singleWhere((t) => t.contains('••••'));
    }

    FakeSettings using(String provider, Map<String, String> keys,
            {String server = ''}) =>
        FakeSettings(keys: keys)
          ..provider = provider
          ..serverBaseUrl = server;

    const serverLine =
        'This replaces your server, mine.example, and its upload key.';
    const geminiLine =
        'This replaces Gemini, which you use now. Its key stays saved.';

    testWidgets('the server in use, by its host', (tester) async {
      final text = await ask(
          tester,
          using('server', {'server': 'mine-key-1'},
              server: 'https://Mine.example:8443'));
      expect(text, contains('\n\n$serverLine\n\n'));
      expect(text.indexOf(serverLine),
          greaterThan(text.indexOf('Confirm only if it is yours.')));
      expect(text, isNot(contains('which you use now')));
      expect(text, isNot(contains('mine-key-1')));
    });

    testWidgets('another AI in use, whose key stays', (tester) async {
      final text = await ask(tester, using('gemini', {'gemini': 'g-key'}));
      expect(text, contains('\n\n$geminiLine\n\n'));
      expect(text, isNot(contains('your server, ')));
    });

    testWidgets('both: another AI in use, and a server saved before',
        (tester) async {
      final text = await ask(
          tester,
          using('gemini', {'gemini': 'g-key', 'server': 'mine-key-1'},
              server: 'https://mine.example'));
      expect(text, contains('\n\n$geminiLine\n\n$serverLine\n\n'));
    });

    testWidgets('in Chinese', (tester) async {
      final text = await ask(
          tester,
          using('qwen', {'qwen': 'q-key', 'server': 'mine-key-1'},
              server: 'https://mine.example'),
          locale: const Locale('zh'));
      expect(
          text,
          contains('\n\n这会替换你现在使用的 Qwen 通义千问，它的 API Key 会保留。'
              '\n\n这会替换你的服务器 mine.example 和它的上传密钥。\n\n'));
    });

    testWidgets('nothing on a first setup, or for the same server',
        (tester) async {
      for (final (name, settings) in [
        ('no AI set up yet', using('gemini', {})),
        // Nothing was ever sent to it: no key.
        ('an address without a key',
            using('server', {}, server: 'https://mine.example')),
        ('a new key for the same server',
            using('server', {'server': 'k'}, server: 'https://new.example')),
        ('the same server at another port',
            using('server', {'server': 'k'}, server: 'https://NEW.example:8443')),
      ]) {
        expect(await ask(tester, settings), isNot(contains('This replaces')),
            reason: name);
      }
    });

    // With the address field cleared, the upload key is still kept for its
    // server, and the link overwrites it.
    testWidgets('a server whose address was cleared but whose key is kept',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final app = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: MemoryKeyStore());
      await app.setProvider(AiProvider.server);
      await app.setServerBaseUrl('https://mine.example');
      await app.setServerApiKey('mine-key-1');
      await app.setServerBaseUrl('');
      expect(await ask(tester, createSettingsStore(app)), contains(serverLine));
    });
  });

  // iOS share sheet: receive_sharing_intent bounces the extension to the
  // host app by opening `ShareMedia-<bundle>:share`, and app_links forwards
  // that URL to us too. It is not a setup link; it must not produce the
  // "not valid" snackbar (seen on every share before this test existed).
  final shareBounce =
      Uri.parse('ShareMedia-dev.calorietracker.calorieTracker:share');

  testWidgets('the share-extension bounce URL is ignored silently (warm)',
      (tester) async {
    final (services, settings, links) = rig();
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    links.add(shareBounce);
    await tester.pumpAndSettle();
    expect(find.text('That setup link is not valid.'), findsNothing);
    expect(find.byKey(const Key('setupLinkConfirm')), findsNothing);
    expect(settings.apiKey, 'old');
    await links.close();
  });

  testWidgets('the share-extension bounce URL is ignored silently (cold)',
      (tester) async {
    final settings = FakeSettings(apiKey: 'old', watcherEnabled: false);
    final services = UiServices(
      dao: FakeDao(),
      analyzer: FakeAnalyzer(),
      executor: FakeExecutor(),
      settings: settings,
      picker: FakePicker(),
      requestPhotoPermission: () async => true,
      initialSetupLink: () async => shareBounce,
    );
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    await tester.pumpAndSettle();
    expect(find.text('That setup link is not valid.'), findsNothing);
    expect(find.byKey(const Key('setupLinkConfirm')), findsNothing);
    expect(settings.apiKey, 'old');
  });

  // Android push (ui lane, sweep C12): confirming a link while Watch
  // Camera Roll is on sends every new library photo, non-food included, to
  // the new server from then on, yet the dialog never said so (the
  // recipient-change dialog does). Every case above has the watcher off.
  group('with Watch Camera Roll on', () {
    (UiServices, FakeSettings, StreamController<Uri>) watching(
        {int lookbackDays = 3}) {
      final settings = FakeSettings(
          apiKey: 'old', watcherEnabled: true, lookbackDays: lookbackDays);
      final links = StreamController<Uri>.broadcast();
      return (
        UiServices(
          dao: FakeDao(),
          analyzer: FakeAnalyzer(),
          executor: FakeExecutor(),
          settings: settings,
          picker: FakePicker(),
          requestPhotoPermission: () async => true,
          setupLinks: links.stream,
        ),
        settings,
        links,
      );
    }

    // The dialog's body: the one text that shows the masked key.
    String dialogText(WidgetTester tester) => tester
        .widgetList<Text>(find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(Text)))
        .map((t) => t.data ?? '')
        .singleWhere((t) => t.contains('••••'));

    testWidgets('the camera-roll notice leads, as in the recipient-change '
        'dialog', (tester) async {
      final (services, settings, links) = watching();
      await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
      links.add(good);
      await tester.pumpAndSettle();
      final l = AppLocalizationsEn();
      final notice = l.watcherDisclosureBody(
          providerDisplayLabel(l, 'server', 'claude'), 3);
      final text = dialogText(tester);
      expect(text, startsWith(notice));
      expect(text.indexOf(notice), lessThan(text.indexOf('Server: ')));
      expect(text, contains(l.setupLinkSharing(
          l.aiConsentPlanCompany('claude'))));

      await tester.tap(find.byKey(const Key('setupLinkConfirm')));
      await tester.pumpAndSettle();
      expect(settings.provider, 'server');
      expect(settings.watcherEnabled, isTrue);
      await links.close();
    });

    testWidgets('zh: the notice names the plan as Settings does',
        (tester) async {
      final (services, _, links) = watching(lookbackDays: 45);
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomeShell(services: services),
      ));
      links.add(Uri.parse('bitewise://setup?server=https%3A%2F%2Fmy.example'
          '&key=$key&backend=glm'));
      await tester.pumpAndSettle();
      final l = AppLocalizationsZh();
      // The lookback is clamped to 30 days, as the switch's notice is.
      expect(
          dialogText(tester),
          startsWith(joinCjkSpaces(l.watcherDisclosureBody(
              providerDisplayLabel(l, 'server', 'glm'), 30))));
      // No space between 发送给 and the plan's name.
      expect(dialogText(tester), contains('都会发送给你服务器上的 GLM，'));
      await links.close();
    });

    testWidgets('cancel still changes nothing', (tester) async {
      final (services, settings, links) = watching();
      await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
      links.add(good);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(settings.apiKey, 'old');
      expect(settings.provider, isNot('server'));
      await links.close();
    });
  });

  // Review of PR 74, recheck: a link confirmed while Settings › Your own
  // server was open left the page on top with both fields on the previous
  // server. Its key, edited at the caret, was saved as the link's host's
  // key and sent there; the address field invited typing the old address
  // back. With the real store and the shell's own dialog: the page shows
  // the link's server, and nothing of the previous key reaches it.
  for (final (start, name) in const [
    ('https://a.example', 'at the previous server'),
    ('', 'with the address cleared'),
  ]) {
    testWidgets('confirmed with the server page open $name: the page shows '
        'the link\'s address and key, and an edit carries none of the '
        'previous key', (tester) async {
      const keyA = 'key-a-0123456789';
      SharedPreferences.setMockInitialValues({});
      final app = await AppSettings.load(
          prefs: await SharedPreferences.getInstance(),
          keyStore: MemoryKeyStore());
      await app.setProvider(AiProvider.server);
      await app.setServerBaseUrl('https://a.example');
      await app.setServerApiKey(keyA);
      await app.setServerBaseUrl(start);
      final store = createSettingsStore(app);
      final links = StreamController<Uri>.broadcast();
      addTearDown(links.close);
      await tester.pumpWidget(MaterialApp(
          home: HomeShell(
              services: UiServices(
        dao: FakeDao(),
        analyzer: FakeAnalyzer(),
        executor: FakeExecutor(),
        settings: store,
        picker: FakePicker(),
        requestPhotoPermission: () async => true,
        setupLinks: links.stream,
      ))));
      await tester.pumpAndSettle();
      unawaited(Navigator.of(tester.element(find.byType(HomeShell))).push(
          MaterialPageRoute<void>(
              builder: (_) => SubscriptionProviderPage(settings: store))));
      await tester.pumpAndSettle();
      final keyField = find.byKey(const Key('serverUploadKeyField'));
      String text(Key key) => tester
          .widget<EditableText>(find.descendant(
              of: find.byKey(key), matching: find.byType(EditableText)))
          .controller
          .text;
      // The key field focused, as when the link comes in mid-edit.
      await tester.tap(keyField);
      await tester.pumpAndSettle();

      links.add(good);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('setupLinkConfirm')));
      await tester.pumpAndSettle();
      expect(find.byType(SubscriptionProviderPage), findsOneWidget);
      expect(text(const Key('serverUrlField')), 'https://10.0.0.7');
      expect(text(const Key('serverUploadKeyField')), key);

      await tester.tap(keyField);
      await tester.pumpAndSettle();
      final value = tester
          .state<EditableTextState>(find.descendant(
              of: keyField, matching: find.byType(EditableText)))
          .textEditingValue;
      tester.testTextInput
          .updateEditingValue(value.replaced(value.selection, 'x'));
      await tester.pumpAndSettle();
      expect((app.serverApiKey, app.serverKeyHost), ('${key}x', '10.0.0.7'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(app.serverBaseUrl, 'https://10.0.0.7');
      expect((app.serverApiKey, app.serverKeyHost), ('${key}x', '10.0.0.7'));
    });
  }

  testWidgets('with the watcher off there is no camera-roll notice',
      (tester) async {
    final (services, _, links) = rig();
    await tester.pumpWidget(MaterialApp(home: HomeShell(services: services)));
    links.add(good);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setupLinkConfirm')), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining('Watch Camera Roll')),
        findsNothing);
    await links.close();
  });
}
