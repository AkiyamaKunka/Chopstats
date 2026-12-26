/// The app icon's shortcuts on Dart's side (services/app_shortcuts.dart):
/// what is asked of the phone, and how one waits for the app shell. What the
/// shell opens is in test/ui/app_shortcuts_flow_test.dart, the phone's side
/// in test/app_shortcuts_native_test.dart.
library;

import 'package:calorie_tracker/services/app_shortcuts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel(appShortcutsChannelName);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// The phone's side: one id, handed out once.
  String? picked;
  var asked = 0;

  setUp(() {
    picked = null;
    asked = 0;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      expect(call.method, 'take');
      asked++;
      final id = picked;
      picked = null;
      return id;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    _channel.setMethodCallHandler(null);
  });

  /// The phone picks [id] while the app runs.
  Future<void> pick(String id) async {
    picked = id;
    await messenger.handlePlatformMessage(appShortcutsChannelName,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('picked')),
        (_) {});
    await pumpEventQueue();
  }

  test('the one that started the app is asked for, and waits for the shell',
      () async {
    picked = 'text';
    final shortcuts = AppShortcuts()..listen();
    await pumpEventQueue();
    expect(asked, 1);
    expect(shortcuts.waiting, AppShortcut.text);

    var woken = 0;
    shortcuts.attach(() => woken++);
    expect(woken, 1, reason: 'one waits already');
    expect(shortcuts.take(), AppShortcut.text);
    expect(shortcuts.waiting, isNull);
    expect(shortcuts.take(), isNull);
  });

  test('a start by the icon itself opens nothing', () async {
    final shortcuts = AppShortcuts()..listen();
    var woken = 0;
    shortcuts.attach(() => woken++);
    await pumpEventQueue();
    expect(asked, 1);
    expect(woken, 0);
    expect(shortcuts.waiting, isNull);
  });

  test('each one picked while the app runs wakes the shell', () async {
    final shortcuts = AppShortcuts()..listen();
    await pumpEventQueue();
    final seen = <AppShortcut?>[];
    shortcuts.attach(() => seen.add(shortcuts.take()));
    for (final shortcut in AppShortcut.values) {
      await pick(shortcut.name);
    }
    expect(seen, AppShortcut.values);
  });

  test('told twice of one (it started the app, and "picked" came too): it '
      'opens once', () async {
    picked = 'usual';
    final shortcuts = AppShortcuts();
    final seen = <AppShortcut?>[];
    shortcuts.attach(() => seen.add(shortcuts.take()));
    shortcuts.listen();
    await messenger.handlePlatformMessage(appShortcutsChannelName,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('picked')),
        (_) {});
    await pumpEventQueue();
    expect(asked, 2);
    expect(seen, [AppShortcut.usual]);
  });

  test('an id nobody knows opens nothing', () async {
    final shortcuts = AppShortcuts()..listen();
    var woken = 0;
    shortcuts.attach(() => woken++);
    await pick('weight');
    expect(woken, 0);
    expect(shortcuts.waiting, isNull);
  });

  test('a phone with nobody on the channel, or one that fails: nothing is '
      'thrown', () async {
    messenger.setMockMethodCallHandler(_channel, null);
    AppShortcuts().listen();
    await pumpEventQueue();
    messenger.setMockMethodCallHandler(
        _channel, (_) => throw PlatformException(code: 'no'));
    final shortcuts = AppShortcuts()..listen();
    await pumpEventQueue();
    expect(shortcuts.waiting, isNull);
  });

  test('the newest takes the place of one still waiting', () {
    final shortcuts = AppShortcuts()
      ..request(AppShortcut.photos)
      ..request(AppShortcut.usual);
    expect(shortcuts.take(), AppShortcut.usual);
    expect(shortcuts.take(), isNull);
  });

  test('one waits for a minute, no longer, and not over a clock set back', () {
    var now = DateTime(2026, 8, 3, 12);
    final shortcuts = AppShortcuts(clock: () => now)
      ..request(AppShortcut.photos);
    now = now.add(AppShortcuts.waitLimit);
    expect(shortcuts.waiting, AppShortcut.photos);
    now = now.add(const Duration(seconds: 1));
    expect(shortcuts.waiting, isNull);
    expect(shortcuts.take(), isNull);

    shortcuts.request(AppShortcut.text);
    now = now.subtract(const Duration(hours: 1));
    expect(shortcuts.waiting, isNull);
  });

  test('a shell that is gone is not woken; the next one is, and the old one '
      'going late does not take its place', () {
    final shortcuts = AppShortcuts();
    var first = 0, second = 0;
    void wakeFirst() => first++;
    void wakeSecond() => second++;
    shortcuts
      ..attach(wakeFirst)
      ..attach(wakeSecond)
      ..detach(wakeFirst)
      ..request(AppShortcut.text);
    expect((first, second), (0, 1));
    shortcuts
      ..detach(wakeSecond)
      ..request(AppShortcut.photos);
    expect((first, second), (0, 1));
    expect(shortcuts.waiting, AppShortcut.photos);
  });
}
