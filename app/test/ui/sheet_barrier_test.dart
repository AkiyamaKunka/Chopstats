/// The dimmed area around an open sheet closes it on a tap. A screen reader
/// stops there too, and hears what a tap does ("Dismiss"), as at the sheet's
/// handle, not the area's name in Material's design ("Scrim", in Chinese a
/// word for gauze).
library;

import 'dart:async';
import 'dart:io';

import 'package:calorie_tracker/ui/widgets/grouped.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/source_code.dart';
import '../support/spoken_order.dart';

void main() {
  for (final (lang, dismiss) in const [('en', 'Dismiss'), ('zh', '关闭')]) {
    testWidgets('$lang: the last stop of a sheet closes it, and says so',
        (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, const Scaffold(body: Center(child: Text('page'))),
          locale: Locale(lang));
      unawaited(showGroupedSheet<void>(tester.element(find.text('page')),
          title: 'A sheet', builder: (_) => const Text('content')));
      await tester.pumpAndSettle();

      final scrim = (await GlobalMaterialLocalizations.delegate
              .load(Locale(lang)))
          .scrimLabel;
      expect(spokenLabels(tester), isNot(contains(scrim)));
      final around = spokenNodes(tester).last;
      expect(around.label, dismiss);
      around.owner!.performAction(around.id, SemanticsAction.tap);
      await tester.pumpAndSettle();
      expect(find.text('A sheet'), findsNothing);
      expect(find.text('page'), findsOneWidget);
      handle.dispose();
    },
        variant: TargetPlatformVariant(
            const {TargetPlatform.android, TargetPlatform.iOS}));
  }

  test('every sheet of the app names the area around it', () {
    final unnamed = <String>[];
    var sheets = 0;
    for (final file in Directory('${appRoot().path}/lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final code = codeOf(file.readAsStringSync());
      for (final call in RegExp(r'showModalBottomSheet\b').allMatches(code)) {
        sheets++;
        // Its arguments up to what it shows.
        final args =
            code.substring(call.start, code.indexOf('builder:', call.start));
        if (!args.contains('barrierLabel:')) {
          unnamed.add(file.uri.pathSegments.last);
        }
      }
    }
    expect(sheets, greaterThan(0));
    expect(unnamed, isEmpty);
  });
}
