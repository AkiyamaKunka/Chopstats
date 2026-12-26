// Android may close the app while its photo or file picker is up, to free
// memory; it starts the app again, and the call that opened the picker is
// gone. MainActivity logs a photo chosen for the log (manifest_gate_test
// pins that). One chosen for Leftovers, or a file chosen for Import, has to
// be chosen again, and the app says so once.
import 'package:calorie_tracker/services/backup/file_pick_channel.dart';
import 'package:calorie_tracker/ui/app.dart' show CalorieTrackerApp;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(filesChannelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  group('takeLatePick', () {
    test('a photo, a file, or nothing to tell', () async {
      final calls = <MethodCall>[];
      Object? reply;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return reply;
      });
      for (final (wire, pick) in [
        ('photo', LatePick.photo),
        ('file', LatePick.file),
        (null, null),
        ('something new', null),
        (1, null),
      ]) {
        reply = wire;
        expect(await takeLatePick(), pick, reason: '$wire');
      }
      expect(calls.map((c) => c.method).toSet(), {'takeLatePick'});
      expect(calls.first.arguments, isNull);
    });

    test('a build without the method, or a platform error: nothing to tell',
        () async {
      expect(await takeLatePick(), isNull);
      messenger.setMockMethodCallHandler(
          channel, (_) async => throw PlatformException(code: 'x'));
      expect(await takeLatePick(), isNull);
    });
  });

  group('the app shell', () {
    Future<void> start(WidgetTester tester, Future<LatePick?> Function() take,
        {String language = 'en'}) async {
      await tester.pumpWidget(CalorieTrackerApp(
          services: makeServices(
              settings: FakeSettings()..appLanguage = language,
              latePick: take)));
      await tester.pumpAndSettle();
    }

    for (final (pick, en, zh) in [
      (
        LatePick.photo,
        'Android closed Chopstats while you were choosing. '
            'Choose the photo again.',
        '选择时系统关闭了动筷日记。请重新选择照片。',
      ),
      (
        LatePick.file,
        'Android closed Chopstats while you were choosing. '
            'Choose the file again.',
        '选择时系统关闭了动筷日记。请重新选择文件。',
      ),
    ]) {
      for (final (language, line) in [('en', en), ('zh', zh)]) {
        testWidgets('${pick.name} ($language): said once at the start',
            (tester) async {
          var asks = 0;
          await start(tester, () async {
            asks++;
            return pick;
          }, language: language);
          expect(find.text(line), findsOneWidget);
          expect(asks, 1);
        });
      }
    }

    // The photo picker leaves some of the app in view, so Android starts
    // the app again behind it as soon as the user is back at the picker:
    // the ask at the start comes before anything is chosen.
    testWidgets('chosen only after the app has started: said once, at the '
        'return to the app', (tester) async {
      LatePick? waiting; // MainActivity's, handed out once
      await start(tester, () async {
        final pick = waiting;
        waiting = null;
        return pick;
      });
      final line = find.textContaining('Choose the photo again');
      void lifecycle(AppLifecycleState state) =>
          tester.binding.handleAppLifecycleStateChanged(state);
      // Behind the picker the app is in view, not in front.
      lifecycle(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(line, findsNothing);
      waiting = LatePick.photo; // onActivityResult comes before onResume
      lifecycle(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(line, findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(line, findsNothing);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(line, findsNothing, reason: 'said once');
    });

    testWidgets('nothing to tell, or a failed ask: nothing said',
        (tester) async {
      await start(tester, () async => null);
      expect(find.byType(SnackBar), findsNothing);
      await start(tester, () async => throw StateError('no channel'));
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
