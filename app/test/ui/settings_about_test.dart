// The last group of Settings: Help & Feedback, and which version this is.
//
// The app named no way to its support page, and a problem report could not
// say which version it was about. An APK from GitHub has no store that says
// when a newer version is out, so that build's Version row leads to the
// releases. The app itself never asks a server for one: each row opens a
// page in the browser.
import 'dart:io';

import 'package:calorie_tracker/core/app_channel.dart';
import 'package:calorie_tracker/services/backup/backup_files.dart'
    show kAppVersion;
import 'package:calorie_tracker/ui/screens/settings_screen.dart';
import 'package:calorie_tracker/ui/widgets/grouped.dart' show GroupedRow;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

const _repo = 'https://github.com/AkiyamaKunka/Chopstats';

final _help = find.byKey(const Key('helpRow'));
final _version = find.byKey(const Key('versionRow'));

void main() {
  setUpAll(loadIphoneFonts);
  tearDown(() => debugAppChannelOverride = null);

  /// The Settings tab, tall enough to show its last group; the pages it
  /// opens are collected, or [open] answers for the browser.
  Future<List<Uri>> pump(
    WidgetTester tester, {
    String lang = 'en',
    Future<bool> Function(Uri)? open,
  }) async {
    final opened = <Uri>[];
    await pumpApp(
      tester,
      Scaffold(
        body: SettingsScreen(
          key: UniqueKey(),
          settings: FakeSettings(apiKey: 'k'),
          analyzer: FakeAnalyzer(),
          dao: FakeDao(),
          requestPhotoPermission: () async => true,
          openUrl:
              open ??
              (uri) async {
                opened.add(uri);
                return true;
              },
        ),
      ),
      size: const Size(390, 3600),
      locale: Locale(lang),
    );
    return opened;
  }

  for (final (platform, lang, page) in const [
    (TargetPlatform.iOS, 'en', 'blob/main/docs/SUPPORT.md'),
    (TargetPlatform.iOS, 'zh', 'blob/main/docs/SUPPORT.md#中文'),
    (TargetPlatform.android, 'en', 'blob/main/README.md#questions'),
    (TargetPlatform.android, 'zh', 'blob/main/README.zh-CN.md#常见问题'),
  ]) {
    testWidgets('${platform.name}, $lang: Help & Feedback opens the page for '
        'this phone and language', (tester) async {
      final opened = await pump(tester, lang: lang);
      expect(
        find.descendant(
          of: _help,
          matching: find.text(lang == 'en' ? 'Help & Feedback' : '帮助与反馈'),
        ),
        findsOneWidget,
      );
      await tester.tap(_help);
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse('$_repo/$page')]);
      // The page is in the repository, and so is the part it opens at.
      final file = opened.single.path.split('/blob/main/').last;
      final text = File('../$file').readAsStringSync();
      final part = Uri.decodeComponent(opened.single.fragment);
      if (part.isNotEmpty) {
        expect(
          text.toLowerCase().split('\n'),
          contains('## $part'),
          reason: '$file has the heading the link jumps to',
        );
      }
    }, variant: TargetPlatformVariant.only(platform));
  }

  // Help & Feedback opens this README on an Android phone in Chinese.
  test('the Chinese README leads on to the Chinese part of the support '
      'page', () {
    final readme = File('../README.zh-CN.md').readAsStringSync();
    expect(readme, contains('[支持页面](docs/SUPPORT.md#中文)，'));
    expect(readme, isNot(contains('[支持页面](docs/SUPPORT.md)')));
  });

  testWidgets('the group is the last one: help, then the version', (
    tester,
  ) async {
    await pump(tester);
    final rows = tester
        .widgetList<GroupedRow>(find.byType(GroupedRow))
        .map((row) => row.key)
        .toList();
    expect(rows.sublist(rows.length - 2), const [
      Key('helpRow'),
      Key('versionRow'),
    ]);
  });

  for (final (what, platform, channel) in const [
    ('an iPhone', TargetPlatform.iOS, null),
    ('the Google Play build', TargetPlatform.android, AppChannel.play),
  ]) {
    testWidgets('$what: the version, and nothing to tap', (tester) async {
      debugAppChannelOverride = channel;
      for (final (lang, name) in const [('en', 'Version'), ('zh', '版本')]) {
        final opened = await pump(tester, lang: lang);
        expect(
          find.descendant(of: _version, matching: find.text(name)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: _version, matching: find.text(kAppVersion)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: _version, matching: find.textContaining('GitHub')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: _version,
            matching: find.byIcon(Icons.chevron_right_rounded),
          ),
          findsNothing,
        );
        await tester.tap(_version);
        await tester.pumpAndSettle();
        expect(opened, isEmpty);
      }
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('the GitHub APK: the version row says where new versions are, '
      'and opens the releases', (tester) async {
    for (final (lang, where) in const [
      ('en', 'New versions are on GitHub'),
      ('zh', '新版本在 GitHub 上发布'),
    ]) {
      final opened = await pump(tester, lang: lang);
      for (final text in [kAppVersion, where]) {
        expect(
          find.descendant(of: _version, matching: find.text(text)),
          findsOneWidget,
          reason: text,
        );
      }
      expect(opened, isEmpty, reason: 'nothing is fetched on its own');
      await tester.tap(_version);
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse('$_repo/releases/latest')]);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final (label, fails) in <(String, Future<bool> Function(Uri))>[
    ('returns false', (_) async => false),
    ('throws', (_) async => throw StateError('no browser')),
  ]) {
    testWidgets('a launch that $label shows the address, and Copy copies it', (
      tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      for (final (lang, row, said, address) in [
        (
          'en',
          _version,
          'Could not open the page. It is at $_repo/releases/latest',
          '$_repo/releases/latest',
        ),
        (
          'zh',
          _help,
          // As the browser's address bar shows it, not as %E5%B8%B8…
          '无法打开网页，网址：$_repo/blob/main/README.zh-CN.md#常见问题',
          Uri.parse(
            '$_repo/blob/main/README.zh-CN.md#常见问题',
          ).toString(),
        ),
      ]) {
        await pump(tester, lang: lang, open: fails);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.text(said), findsOneWidget);
        await tester.tap(find.text(lang == 'en' ? 'Copy' : '复制'));
        await tester.pumpAndSettle();
        expect(copied, address);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('a screen reader hears links where a page opens, and the '
      'version with its number', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester);
    final help = tester.getSemantics(_help);
    expect(help.flagsCollection.isLink, isTrue);
    expect(help.label, 'Help & Feedback');
    final version = tester.getSemantics(_version);
    expect(version.flagsCollection.isLink, isFalse);
    expect(version.label, 'Version\n$kAppVersion');
    handle.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
