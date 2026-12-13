// Today's Share day (L4, as Day detail and Photo Coverage): a share that
// failed printed shareDayFailed('$e'), the exception's English text inside
// the translated sentence, in the Chinese UI too: sqflite's with its
// statement and arguments, a file error's path, the share sheet's message.
// One translated sentence now; the raw error is for the debug log only.
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart' show pumpApp;
import 'fakes.dart';

const _day = '2026-12-10';

/// sqflite's text for a locked database: the statement and its arguments.
class _Locked implements Exception {
  const _Locked();

  @override
  String toString() => "DatabaseException(database is locked (code 5)) "
      "sql 'SELECT thumb FROM meals WHERE chat_id = ? AND id = ?' args [0, 1]";
}

/// A meal's photo that cannot be read: the first step of Share day throws.
class _LockedThumbs extends FakeDao {
  @override
  Future<Uint8List?> mealThumb(int mealId) async => throw const _Locked();
}

void main() {
  for (final (lang, sentence) in const [
    ('en', "Couldn't share today as an image. Try again."),
    ('zh', '没能把今天分享为图片，请再试一次。'),
  ]) {
    testWidgets('$lang: a Share day that fails says one translated sentence',
        (tester) async {
      final dao = _LockedThumbs()
        ..seed(Meal(
          id: 1,
          date: _day,
          time: '12:30 PM',
          timestamp: '${_day}T12:30:00',
          source: 'app_photo',
          imageHash: 'a' * 32,
          analysis: const {
            'is_food': true,
            'meal_description': 'Rice bowl',
            'total_calories': 650,
          },
        ));
      await pumpApp(
          tester,
          Scaffold(
              body: TodayScreen(
                  dao: dao, now: () => DateTime(2026, 12, 10, 13))),
          locale: Locale(lang),
          size: const Size(800, 2400));
      final logged = <String>[];
      final debugPrintBefore = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logged.add(message);
      };
      try {
        await tester.tap(find.byKey(const Key('shareDayButton')));
        await tester.pumpAndSettle();
      } finally {
        debugPrint = debugPrintBefore;
      }
      expect(find.text(sentence), findsOneWidget);
      expect(find.textContaining('database is locked'), findsNothing,
          reason: 'the raw exception is for the debug log only');
      expect(find.textContaining('SELECT'), findsNothing);
      expect(logged.join('\n'), contains('database is locked'));
      expect(find.byIcon(Icons.ios_share), findsOneWidget,
          reason: 'Share day is over, and can be tapped again');
    });
  }
}
