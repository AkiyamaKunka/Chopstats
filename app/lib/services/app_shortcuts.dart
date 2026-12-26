/// The shortcuts of the app icon (touch and hold it): Log a photo, Describe a
/// meal and My usual foods. Each opens what its row in the Log button's sheet
/// opens (ui/screens/add_flow.dart openAddFlow), through the same questions.
///
/// Their names and icons are the phone's to show, in the phone's language:
/// ios/Runner/Info.plist (UIApplicationShortcutItems) with the words of
/// InfoPlist.strings, and res/xml/shortcuts.xml on Android.
///
/// The phone's side (ios/Runner/ShortcutsPlugin.swift, MainActivity.kt)
/// keeps the one that was picked until it is taken here, once, and says
/// "picked" for each. So the one that started the app, picked before anything
/// here listened, is found by asking, and none opens twice.
library;

import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show VoidCallback, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;

/// ShortcutsPlugin.swift's channelName and MainActivity's SHORTCUTS_CHANNEL.
const String appShortcutsChannelName = 'dev.calorietracker/shortcuts';

/// One shortcut. Its name is its id on the phone's side, and the row of the
/// Log button's sheet it stands for.
enum AppShortcut { photos, text, usual }

/// Carries the shortcut that was picked to the app shell, which [attach]es
/// once it is up. One waits at a time, the newest: one that started the app
/// waits for the first screen, and for the questions that come first there;
/// one picked over an edit with unsaved changes waits for that to end. For at
/// most [waitLimit].
class AppShortcuts {
  AppShortcuts(
      {this._channel = const MethodChannel(appShortcutsChannelName),
      DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final MethodChannel _channel;
  final DateTime Function() _clock;

  /// How long one waits: a user who still has something else open a minute
  /// later has moved on, and no page comes up over what they do then.
  static const Duration waitLimit = Duration(seconds: 60);

  ({AppShortcut shortcut, DateTime at})? _waiting;
  VoidCallback? _wake;

  /// Hears of the ones picked from now on, and asks for the one that started
  /// the app.
  void listen() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'picked') await _takePicked();
    });
    unawaited(_takePicked());
  }

  Future<void> _takePicked() async {
    try {
      final name = await _channel.invokeMethod<String>('take');
      final shortcut = AppShortcut.values.asNameMap()[name];
      if (shortcut != null) request(shortcut);
    } catch (_) {
      // Nobody answers there (tests): the app just opens.
    }
  }

  /// [shortcut] was picked. It takes the place of one still waiting.
  @visibleForTesting
  void request(AppShortcut shortcut) {
    _waiting = (shortcut: shortcut, at: _clock());
    _wake?.call();
  }

  /// The one waiting to be opened, unless it waited longer than [waitLimit]:
  /// then it is dropped.
  AppShortcut? get waiting {
    final w = _waiting;
    if (w == null) return null;
    final age = _clock().difference(w.at);
    if (age > waitLimit || age.isNegative) _waiting = null;
    return _waiting?.shortcut;
  }

  /// Takes [waiting]: the shell opens it now, or what it opens is on the
  /// screen already.
  AppShortcut? take() {
    final shortcut = waiting;
    _waiting = null;
    return shortcut;
  }

  /// The shell is up: [wake] is called for each one picked, and now for one
  /// already waiting.
  void attach(VoidCallback wake) {
    _wake = wake;
    if (_waiting != null) wake();
  }

  /// The shell that attached [wake] is going.
  void detach(VoidCallback wake) {
    // ==, not identical: two tear-offs of one method are equal only.
    if (_wake == wake) _wake = null;
  }
}
