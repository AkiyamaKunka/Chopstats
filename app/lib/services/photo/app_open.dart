/// Android: whether the app is open, for its background scan to know.
///
/// WorkManager starts an overdue scan as soon as the user opens the app,
/// also on a phone that starts none while the app is closed. Settings tells
/// the user of such a phone by the time of the last scan, so one that
/// begins while the app is open does not count there
/// (ui/background_glue.dart runHeadlessBackfill).
///
/// The scan runs in an engine of its own, in the app's process.
/// [IsolateNameServer] holds one list of names for the whole process: the
/// app's engine keeps a name in it while the app is open. The list goes
/// with the process, so a crash leaves nothing behind.
library;

import 'dart:isolate' show ReceivePort;
import 'dart:ui' show AppLifecycleState, IsolateNameServer;

import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver;

import 'background_time.dart' show appEngineBackgrounded;

const String _name = 'chopstats.app_open';

/// Whether the app is open: on the screen, or some of it. False in a
/// process Android started for the scan alone.
bool appIsOpen() => IsolateNameServer.lookupPortByName(_name) != null;

/// Called by the app's engine at its start (di.dart), and again when a
/// start that failed is tried again: [appIsOpen] is true from here on,
/// except while the app is out of view.
void watchAppOpen() {
  _mark(!appEngineBackgrounded());
  WidgetsBinding.instance
    ..removeObserver(_watch)
    ..addObserver(_watch);
}

final _Watch _watch = _Watch();

class _Watch with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _mark(state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive);
}

/// A name needs a port to stand for; nobody sends to this one.
final ReceivePort _port = ReceivePort();

void _mark(bool open) {
  IsolateNameServer.removePortNameMapping(_name);
  if (open) IsolateNameServer.registerPortWithName(_port.sendPort, _name);
}
