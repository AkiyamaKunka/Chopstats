// Whether the app is open, as its background scan can tell
// (services/photo/app_open.dart). What the scan makes of it is in
// test/ui/background_glue_test.dart.
import 'dart:isolate';

import 'package:calorie_tracker/services/photo/app_open.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/source_code.dart';

void main() {
  test('open from the app\'s start on, except while it is out of view; '
      'another isolate of the process sees it', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    expect(appIsOpen(), isFalse, reason: 'started for the scan alone');
    watchAppOpen();
    expect(appIsOpen(), isTrue);
    watchAppOpen(); // a start that failed is tried again
    for (final (state, open) in const [
      (AppLifecycleState.resumed, true),
      (AppLifecycleState.inactive, true),
      (AppLifecycleState.hidden, false),
      (AppLifecycleState.paused, false),
      (AppLifecycleState.hidden, false),
      (AppLifecycleState.inactive, true),
      (AppLifecycleState.resumed, true),
      (AppLifecycleState.inactive, true),
      (AppLifecycleState.hidden, false),
      (AppLifecycleState.paused, false),
      (AppLifecycleState.detached, false),
    ]) {
      binding.handleAppLifecycleStateChanged(state);
      expect(appIsOpen(), open, reason: '$state');
      expect(await Isolate.run(appIsOpen), open, reason: '$state, elsewhere');
    }
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  test('the user has left before the start got here: not open', () {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    watchAppOpen();
    expect(appIsOpen(), isFalse);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(appIsOpen(), isTrue);
  });

  test('the app says so before anything else at its start', () {
    final di = codeOf(appSource('lib/ui/di.dart'));
    final init = di.substring(di.indexOf('static Future<AppServices> init('));
    expect(
        init.indexOf('if (Platform.isAndroid) watchAppOpen();'),
        allOf(greaterThan(0),
            lessThan(init.indexOf('await AppSettings.load()'))));
  });
}
