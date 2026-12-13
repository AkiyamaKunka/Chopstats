// Fix a meal (L4, as Day detail and Photo Coverage): a request that threw
// printed fixRequestFailed('$e'), the exception's English text inside the
// translated note, in the Chinese UI too: a network error's host and OS
// message, or sqflite's statement with its arguments, which for a write
// are the meal's own analysis. One translated sentence now. The debug log
// gets the error's type only (debugPrint stays in release builds), and the
// request stays in the field, so Apply sends it again.
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/ui/screens/fix_meal_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

const _request = 'the noodles were roast duck rice';

/// sqflite's text for a write that failed: the statement and its
/// arguments, the meal's analysis among them.
class _Locked implements Exception {
  const _Locked();

  @override
  String toString() => "DatabaseException(database is locked (code 5)) "
      "sql 'UPDATE meals SET analysis = ? WHERE chat_id = ? AND id = ?' "
      'args [{"meal_description":"Roast duck rice","total_calories":720}, '
      '0, 12]';
}

/// An executor that throws, which it is spec'd never to do (§4.9).
class _ThrowingExecutor extends FakeExecutor {
  _ThrowingExecutor(this.error);
  final Object error;

  @override
  Future<List<NlReply>> handleText(String userText) async {
    handledTexts.add(userText);
    throw error;
  }
}

void main() {
  // (what threw, its type's name, text of it that must not show or log)
  final errors = <(Object, String, List<String>)>[
    (
      const SocketException("Failed host lookup: 'api.deepseek.com'",
          osError: OSError('nodename nor servname provided, or not known', 8)),
      'SocketException',
      ['api.deepseek.com', 'nodename'],
    ),
    (
      const _Locked(),
      '_Locked',
      ['database is locked', 'UPDATE', 'Roast duck rice'],
    ),
  ];
  for (final (lang, sentence) in const [
    ('en', 'That request failed. Try again.'),
    ('zh', '这个请求失败了，请再试一次。'),
  ]) {
    for (final (error, type, raw) in errors) {
      testWidgets('$lang: a request that throws $type says one translated '
          'sentence', (tester) async {
        final executor = _ThrowingExecutor(error);
        await tester.pumpWidget(MaterialApp(
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: FixMealScreen(executor: executor, settings: FakeSettings()),
        ));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('fixMealField')), _request);
        final logged = <String>[];
        final debugPrintBefore = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) logged.add(message);
        };
        try {
          await tester.tap(find.byKey(const Key('fixMealSend')));
          await tester.pumpAndSettle();
        } finally {
          debugPrint = debugPrintBefore;
        }
        expect(executor.handledTexts, [_request]);
        expect(find.byKey(const Key('fixMealNote')), findsOneWidget);
        expect(find.text(sentence), findsOneWidget);
        final log = logged.join('\n');
        expect(log, contains(type), reason: 'the failure is still logged');
        for (final text in raw) {
          expect(find.textContaining(text), findsNothing,
              reason: 'the raw exception is not shown');
          expect(log, isNot(contains(text)), reason: log);
        }
        expect(
            tester
                .widget<TextField>(find.byKey(const Key('fixMealField')))
                .controller!
                .text,
            _request,
            reason: 'kept, so Apply sends it again');
      });
    }
  }
}
