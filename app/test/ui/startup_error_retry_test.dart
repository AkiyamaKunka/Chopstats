// The startup error screen retries instead of needing a force-quit: the
// usual cause is an iOS launch while the phone is still locked before the
// keys have moved to the after-first-unlock keychain class (2026-10-09).
import 'package:calorie_tracker/data/db.dart' show FoodLogNotOpened;
import 'package:calorie_tracker/main.dart' show startupErrorApp;
import 'package:calorie_tracker/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('retries on resume and from the button', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(StartupErrorApp(
        error: 'PlatformException(-25308)', onRetry: () async => attempts++));
    expect(find.text('Chopstats could not start.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.widget<Title>(find.byType(Title)).title, 'Chopstats');
    expect(find.text('PlatformException(-25308)'), findsOneWidget,
        reason: 'the raw error stays, as a secondary line');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(attempts, 1, reason: 'unlocking and returning retries');

    await tester.tap(find.byKey(const Key('startupRetry')));
    await tester.pump();
    expect(attempts, 2);
  });

  testWidgets('a Chinese phone reads the screen in Chinese, raw error kept',
      (tester) async {
    // The phone's language list, as the platform hands it to the app (the
    // screen reads the whole list, as the app does on 'system').
    tester.platformDispatcher.localesTestValue = const [Locale('zh', 'CN')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(StartupErrorApp(
        error: 'PlatformException(-25308)', onRetry: () async {}));
    expect(find.text('动筷日记无法启动。'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('PlatformException(-25308)'), findsOneWidget);
    expect(find.textContaining('CalorieTracker'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    // The task's title, which Android's Recents shows (RECENTS-1).
    expect(tester.widget<Title>(find.byType(Title)).title, '动筷日记');
  });

  // What main.dart's start makes of its failures.
  const raw = 'DatabaseException(disk I/O error (code 4618))';

  for (final (lang, sentence) in const [
    (
      'en',
      "Your phone's storage is full, so Chopstats can't open your food log. "
          'Your meals are still on this phone. Free some space, then tap '
          'Retry.',
    ),
    (
      'zh',
      '手机存储空间已满，动筷日记打不开饮食记录。记录还在这台手机上。请清理一些空间，然后点「重试」。',
    ),
  ]) {
    testWidgets('[$lang] a full phone: what is wrong and what to do, never '
        'the database text, and the start is tried again', (tester) async {
      tester.platformDispatcher.localesTestValue = [Locale(lang)];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      var attempts = 0;
      await tester.pumpWidget(startupErrorApp(
          const FoodLogNotOpened(raw, storageFull: true),
          retry: () async => attempts++));
      expect(find.text(sentence), findsOneWidget);
      expect(find.textContaining('DatabaseException'), findsNothing);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(attempts, 1, reason: 'back from freeing space');
      await tester.tap(find.byKey(const Key('startupRetry')));
      await tester.pump();
      expect(attempts, 2);
    });
  }

  testWidgets('a log that did not open for another reason: the raw error '
      'stays, with Retry', (tester) async {
    await tester.pumpWidget(startupErrorApp(
        const FoodLogNotOpened(raw, storageFull: false),
        retry: () async {}));
    expect(find.text(raw), findsOneWidget);
    expect(find.textContaining('storage is full'), findsNothing);
    expect(find.byKey(const Key('startupRetry')), findsOneWidget);
  });

  testWidgets('the keychain is tried again; a later step is not',
      (tester) async {
    await tester.pumpWidget(startupErrorApp(PlatformException(code: '-25308'),
        retry: () async {}));
    expect(find.byKey(const Key('startupRetry')), findsOneWidget);
    await tester.pumpWidget(
        startupErrorApp(StateError('later'), retry: () async {}));
    expect(find.textContaining('later'), findsOneWidget);
    expect(find.byKey(const Key('startupRetry')), findsNothing,
        reason: "it would run init's side effects again on every resume");
  });

  testWidgets('no retry callback: no button, nothing to call',
      (tester) async {
    await tester.pumpWidget(const StartupErrorApp(error: 'x'));
    expect(find.byKey(const Key('startupRetry')), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  });
}
