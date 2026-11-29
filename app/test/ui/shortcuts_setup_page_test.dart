// Settings › Photos › Shortcuts automation (2026-11-28,
// lib/ui/screens/settings/shortcuts_setup_page.dart): what the Check new
// photos action is and that it is optional, the steps to have Shortcuts
// run it when the Camera closes (iOS 26's, read in the Shortcuts app of an
// iOS 26.2 simulator, or iOS 27's, from Apple's guide), the optional runs
// at times of day, and whether Shortcuts has been running it. In English
// and Chinese, at the largest text size, with VoiceOver, light and dark.
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/services/photo/background_runs.dart';
import 'package:calorie_tracker/services/photo/shortcuts_runs.dart';
import 'package:calorie_tracker/ui/screens/settings/shortcuts_setup_page.dart';
import 'package:calorie_tracker/ui/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';

const _ios26 = CheckPhotosAction(available: true, iosMajor: 26);
const _ios27 = CheckPhotosAction(available: true, iosMajor: 27);
const _ios17 = CheckPhotosAction(available: true, iosMajor: 17);

/// Saturday 2026-11-28, 15:00 on the test machine's clock.
final _now = DateTime(2026, 11, 28, 15);

Widget _page(
  CheckPhotosAction action, {
  ShortcutsStatus status = ShortcutsStatus.none,
  Future<ShortcutsStatus> Function()? load,
}) =>
    ShortcutsSetupPage(
      // A new page each pump, as each push makes one.
      key: UniqueKey(),
      action: action,
      loadStatus: load ?? () async => status,
      clock: () => _now,
    );

/// The step texts in order, as the page shows them.
List<String> _steps(WidgetTester tester) {
  final steps = <String>[];
  for (var i = 1;; i++) {
    final step = find.byKey(Key('shortcutsStep$i'));
    if (step.evaluate().isEmpty) return steps;
    steps.add(tester
        .widgetList<Text>(
            find.descendant(of: step, matching: find.byType(Text)))
        .last
        .data!);
  }
}

String _status(WidgetTester tester) => tester
    .widget<Text>(find.descendant(
        of: find.byKey(const Key('shortcutsStatus')),
        matching: find.byType(Text)))
    .data!;

void main() {
  final AppLocalizations en = AppLocalizationsEn();

  setUpAll(loadIphoneFonts);

  testWidgets('en, iOS 26: what it is, that it is optional, the seven steps '
      'with the Shortcuts labels, the times of day and the footer',
      (tester) async {
    await pumpApp(tester, _page(_ios26), size: const Size(390, 3000));
    expect(find.text('Shortcuts automation'), findsWidgets);
    expect(
        find.text('iPhone does not let Chopstats start when you take a '
            'photo, so a new photo waits until you open Chopstats or iOS '
            'gives it a short background turn, which can be hours later.'),
        findsOneWidget);
    // Review, 2026-11-28: it said "new photos are checked right after you
    // take them", more than a 30-second run of one photo can promise.
    // Recheck, 2026-11-28: then "each run checks the photo you just took
    // first", which a run does not keep: the same day's photos not checked
    // yet go before it, in the order they were taken (RecentFirst).
    expect(
        find.text('Check new photos is an action Chopstats adds to the '
            'Shortcuts app. An automation can run it each time you close the '
            'Camera, so new photos are checked without waiting for iOS to '
            'give Chopstats a background turn. It sends the same photos Watch '
            'Camera Roll already sends, to the same AI service, only sooner.'),
        findsOneWidget);
    expect(find.text('It is optional. Chopstats works the same without it.'),
        findsOneWidget);
    expect(_status(tester), 'Not run from Shortcuts yet.');
    expect(_steps(tester), [
      'Open the Shortcuts app and tap Automation.',
      'Tap New Automation, or + if you already have automations.',
      'Tap App.',
      'Tap Choose, select Camera, then tap the checkmark.',
      'Select Is Closed, and clear Is Opened.',
      'Select Run Immediately, then tap Next.',
      'Tap Chopstats in the list (or search for it), then tap Check new '
          'photos. The automation is saved.',
    ]);
    expect(find.text('1.'), findsOneWidget);
    expect(find.text('7.'), findsOneWidget);
    expect(find.text(en.shortcutsStepsOlderIos), findsNothing);
    expect(find.text('Optional: at set times'), findsOneWidget);
    expect(find.textContaining('choose Time of Day instead of App'),
        findsOneWidget);
    expect(
        find.textContaining('ask Siri, "Check new photos in Chopstats"'),
        findsOneWidget);
    expect(
        find.textContaining('while Chopstats is open, it checks photos '
            'itself'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('zh, iOS 26: the same page with the Chinese Shortcuts labels',
      (tester) async {
    await pumpApp(tester, _page(_ios26),
        size: const Size(390, 3000), locale: const Locale('zh'));
    expect(find.text('「快捷指令」自动化'), findsWidgets);
    expect(_status(tester), '还没有从「快捷指令」运行过。');
    expect(_steps(tester), [
      '打开「快捷指令」App，轻点「自动化」。',
      '轻点「新建自动化」；如果已经有自动化，轻点「+」。',
      '轻点「App」。',
      '轻点「选取」，选择「相机」，然后轻点勾号。',
      '选中「已关闭」，并取消选中「已打开」。',
      '选择「立即运行」，然后轻点「下一步」。',
      '在列表里轻点「筷拍」（也可以搜索），再轻点「检查新照片」。自动化就保存好了。',
    ]);
    // Recheck, 2026-11-28: no longer 每次运行都会先检查刚拍的照片 (the
    // same day's photos not checked yet go first), as in English.
    expect(
        find.text('「检查新照片」是筷拍添加到「快捷指令」App 里的一个操作。用一个自动化在你每次'
            '关闭「相机」时运行它，这样新照片不用等 iOS 给筷拍后台时间就会被检查。'
            '它发送的照片和「监控相册」本来就会发送的一样，发给同一个 AI 服务，只是更早。'),
        findsOneWidget);
    expect(find.text('这是可选的，不设置的话筷拍照常工作。'), findsOneWidget);
    expect(find.text('可选：在固定时间检查'), findsOneWidget);
    expect(find.textContaining('选择「特定时间」而不是「App」'), findsOneWidget);
    expect(find.textContaining('对 Siri 说「用筷拍检查新照片」'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iOS 27: the steps inside a shortcut, from Apple\'s guide, in '
      'both languages', (tester) async {
    await pumpApp(tester, _page(_ios27), size: const Size(390, 3000));
    expect(_steps(tester), [
      'Open the Shortcuts app, tap +, then Add Action, and add Check new '
          'photos from Chopstats.',
      'Tap Edit, then Automation, and choose App: Camera, Is Closed.',
      // Review, 2026-11-28: and the note Apple's guide gives with it.
      'To let it run without asking, tap Edit, then the Info button, then '
          'Privacy, and turn on Allow Running When Locked. Apple\'s guide '
          'adds that some actions may also need to be set to run '
          'automatically.',
      'Tap Done.',
    ]);
    expect(find.text('Tap App.'), findsNothing);
    expect(find.text(en.shortcutsStepsOlderIos), findsNothing);

    await pumpApp(tester, _page(_ios27),
        size: const Size(390, 3000), locale: const Locale('zh'));
    expect(_steps(tester), [
      '打开「快捷指令」App，轻点「+」，再轻点「添加操作」，添加筷拍的「检查新照片」。',
      '轻点「编辑」，然后轻点「自动化」，选择「App」：「相机」，「已关闭」。',
      '要让它不经询问就运行：轻点「编辑」，再轻点信息按钮，进入隐私设置，打开锁定时也允许运行的开关。'
          'Apple 的使用手册还提到，有些操作可能也要单独设为自动运行。',
      '轻点「完成」。',
    ]);
  });

  // Review, 2026-11-28: "a few of these names differ" understated iOS 16
  // to 18, whose flow Apple's guide gives differently (Create Personal
  // Automation, Add Action, Next, Done; Ask Before Running). Its labels in
  // both languages are Apple's (the iOS 16 guide, English and Chinese).
  testWidgets('iOS 16 to 18: the iOS 26 steps, and how those versions differ',
      (tester) async {
    await pumpApp(tester, _page(_ios17), size: const Size(390, 3000));
    expect(_steps(tester), hasLength(7));
    expect(
        find.text('These steps are from iOS 26. On iOS 16 to 18 some screens '
            "and names differ. Apple's guide for those versions: tap Create "
            'Personal Automation, add the action with Add Action, then tap '
            'Next and Done; to let it run without asking, open the automation '
            'and turn off Ask Before Running.'),
        findsOneWidget);
    await pumpApp(tester, _page(_ios17),
        size: const Size(390, 3000), locale: const Locale('zh'));
    expect(
        find.text('这些步骤来自 iOS 26。iOS 16 到 18 上有些界面和名称不同。Apple 使用手册对这些版本的'
            '说明是：轻点「创建个人自动化」，用「添加操作」添加这个操作，再轻点「下一步」和「完成」；'
            '要让它不经询问就运行，打开这个自动化并关闭「运行前询问」。'),
        findsOneWidget);
  });

  group('the status', () {
    final lunch = DateTime(2026, 11, 28, 12, 7);

    testWidgets('the last run: its time and the line Shortcuts showed',
        (tester) async {
      await pumpApp(
          tester,
          _page(_ios26,
              status: ShortcutsStatus(
                  note: ShortcutsRunNote(at: lunch.toUtc(), meals: 1))),
          size: const Size(390, 3000));
      expect(_status(tester),
          'Last run from Shortcuts: Today 12:07 PM. Logged 1 meal.');
      await pumpApp(
          tester,
          _page(_ios26,
              status: ShortcutsStatus(
                  note: ShortcutsRunNote(
                      at: lunch.toUtc(), waiting: 2, listed: 2))),
          size: const Size(390, 3000),
          locale: const Locale('zh'));
      expect(_status(tester), '上次从「快捷指令」运行：今天 12:07。没有记录餐食，2 张照片还没有检查。');
    });

    testWidgets('a run that wrote no note: its record, said the same way',
        (tester) async {
      await pumpApp(
          tester,
          _page(_ios26,
              status: ShortcutsStatus(
                  record: BackgroundRunRecord(
                      start: lunch.toUtc(),
                      platform: 'ios',
                      trigger: BackgroundTrigger.shortcuts))),
          size: const Size(390, 3000));
      expect(
          _status(tester),
          'Last run from Shortcuts: Today 12:07 PM. The check ran out of '
          'time. Open Chopstats to check new photos.');
    });

    testWidgets('no run for more than three days: check that it is still on',
        (tester) async {
      final old = DateTime(2026, 11, 20, 12, 7);
      await pumpApp(
          tester,
          _page(_ios26,
              status: ShortcutsStatus(
                  note: ShortcutsRunNote(at: old.toUtc(), meals: 1))),
          size: const Size(390, 3000));
      expect(
          _status(tester),
          'No run from Shortcuts since 11-20 12:07 PM. If you added the '
          'automation, check in Shortcuts that it is still on.');
      await pumpApp(
          tester,
          _page(_ios26,
              status: ShortcutsStatus(
                  note: ShortcutsRunNote(at: old.toUtc(), meals: 1))),
          size: const Size(390, 3000),
          locale: const Locale('zh'));
      expect(_status(tester),
          '自 11-20 12:07 以来没有从「快捷指令」运行过。如果你添加了自动化，请在「快捷指令」里确认它仍然开启。');
    });

    testWidgets('read again when the app comes back from Shortcuts',
        (tester) async {
      var status = ShortcutsStatus.none;
      var reads = 0;
      await pumpApp(
          tester,
          _page(_ios26, load: () async {
            reads++;
            return status;
          }),
          size: const Size(390, 3000));
      expect(_status(tester), en.shortcutsStatusNever);
      status =
          ShortcutsStatus(note: ShortcutsRunNote(at: lunch.toUtc(), meals: 2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(_status(tester),
          'Last run from Shortcuts: Today 12:07 PM. Logged 2 meals.');
    });

    testWidgets('a read that fails says no run, never an error',
        (tester) async {
      await pumpApp(
          tester, _page(_ios26, load: () async => throw StateError('x')),
          size: const Size(390, 3000));
      expect(_status(tester), en.shortcutsStatusNever);
    });
  });

  testWidgets('VoiceOver: each step is one stop that starts with its number, '
      'and the sections are headers', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester, _page(_ios26), size: const Size(390, 3000));
    for (var i = 1; i <= 7; i++) {
      final node = tester.getSemantics(find.byKey(Key('shortcutsStep$i')));
      expect(node.label, startsWith('$i.'), reason: 'step $i');
      expect(node.label, contains(_steps(tester)[i - 1]), reason: 'step $i');
    }
    for (final header in [
      en.shortcutsStatusHeader,
      en.shortcutsStepsHeader,
      en.shortcutsTimesHeader,
    ]) {
      expect(tester.getSemantics(find.text(header)).flagsCollection.isHeader,
          isTrue,
          reason: header);
    }
    handle.dispose();
  });

  // SF's own figures differ in width: "1." left its step's text 6 pt left
  // of step 2's on the simulator (2026-11-28). Tabular figures line every
  // step's text up. Only the iPhone's fonts show it: the test font's
  // glyphs are all one width.
  testWidgets('the steps\' text starts at one edge, whatever the number',
      (tester) async {
    for (final action in [_ios26, _ios27]) {
      await pumpApp(tester, _page(action), size: const Size(390, 3000));
      final edges = {
        for (var i = 1; i <= (action == _ios26 ? 7 : 4); i++)
          tester
              .getTopLeft(find
                  .descendant(
                      of: find.byKey(Key('shortcutsStep$i')),
                      matching: find.byType(Text))
                  .last)
              .dx,
      };
      expect(edges, hasLength(1), reason: '$edges');
    }
  }, skip: !haveIphoneFonts);

  testWidgets('dark: the cells, the text and the step numbers use the dark '
      'tokens', (tester) async {
    await pumpApp(tester, _page(_ios26),
        size: const Size(390, 3000), brightness: Brightness.dark);
    final dark = AppColors.forBrightness(Brightness.dark);
    final number = tester.widget<Text>(find.text('1.'));
    expect(number.style?.color, dark.accent);
    final step = tester.widget<Text>(
        find.text('Open the Shortcuts app and tap Automation.'));
    expect(step.style?.color, dark.label);
    expect(tester.takeException(), isNull);
  });

  // The largest accessibility size (AX5, about 3.1 times) on the
  // narrowest iPhone width the app supports (320 pt, an SE with Display
  // Zoom) and on a 390 pt phone, in both languages and both modes: no
  // overflow, nothing cut to an ellipsis, and the footer at the end
  // reachable by scrolling.
  for (final lang in const ['en', 'zh']) {
    for (final width in const [320.0, 390.0]) {
      for (final brightness in Brightness.values) {
        testWidgets(
            '$lang, ${width.toInt()} pt, ${brightness.name}, AX5: everything '
            'wraps and the end can be reached', (tester) async {
          await pumpApp(tester, _page(_ios26),
              size: Size(width, 700),
              locale: Locale(lang),
              scale: 3.1,
              brightness: brightness);
          expect(tester.takeException(), isNull);
          for (final p in tester.renderObjectList<RenderParagraph>(
              find.byType(RichText))) {
            expect(p.didExceedMaxLines, isFalse,
                reason: '"${p.text.toPlainText()}" is cut');
          }
          await tester.dragUntilVisible(
              find.byKey(const Key('shortcutsMore')),
              find.byType(CustomScrollView),
              const Offset(0, -400));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final footer = find.descendant(
              of: find.byKey(const Key('shortcutsMore')),
              matching: find.byType(Text));
          expect(tester.getRect(footer).top, lessThan(700));
        }, skip: !haveIphoneFonts);
      }
    }
  }

  // CI has no iPhone fonts: the test font is a full em per glyph, wider
  // than the phone's, so this is the harder case for overflow.
  testWidgets('AX5 with the test font, 320 pt: no overflow anywhere',
      (tester) async {
    for (final lang in const ['en', 'zh']) {
      await pumpApp(tester, _page(_ios27),
          size: const Size(320, 700), locale: Locale(lang), scale: 3.1);
      expect(tester.takeException(), isNull);
      await tester.dragUntilVisible(find.byKey(const Key('shortcutsMore')),
          find.byType(CustomScrollView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  }, skip: haveIphoneFonts);
}
