// A photo meal's clock (meals.time) is written in the one stored format,
// "hh:mm AM/PM" in ASCII, whatever intl's ambient locale is.
//
// The stored time is read back by parseClock for clock order, the leftover
// window and "Around this time", and it is sent to the server. Until
// 2026-11-13 the photo path wrote it with intl's DateFormat('hh:mm a'),
// which follows Intl.defaultLocale: once the date symbols are loaded
// (Flutter's localizations load them all), zh_CN stored '09:05 上午', ar
// '09:05 ص' and fa '۰۹:۰۵ ق.ظ.', none of which parseClock can read. Nothing
// sets Intl.defaultLocale today, so the bug was latent; a one-line change
// that set it (say, to localize History's dates) would have corrupted the
// time of every new photo meal with the suite green. core/meal_clock_test
// checks the codec itself; this drives the photo writer.
//
// Deterministic: the clock comes from the photo's capturedAt (plain bytes,
// no EXIF, not a glasses photo), never from the wall clock.
import 'dart:typed_data';

import 'package:calorie_tracker/core/coerce.dart' show parseClock;
import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart' show initializeDateFormatting;
import 'package:intl/intl.dart' show DateFormat, Intl;

import 'fakes.dart';

void main() {
  final shots = [
    (DateTime(2026, 10, 8, 9, 5), '09:05 AM'),
    (DateTime(2026, 10, 8, 21, 40), '09:40 PM'),
  ];

  // en_US is the control: there intl and the stored format agree.
  for (final locale in ['zh_CN', 'ar', 'fa', 'en_US']) {
    for (final (shot, stored) in shots) {
      test('under intl locale $locale a photo taken at $stored stores '
          '"$stored"', () async {
        await initializeDateFormatting(locale);
        final previous = Intl.defaultLocale;
        addTearDown(() => Intl.defaultLocale = previous);
        Intl.defaultLocale = locale;

        // The locale really is hostile (or, for the control, really is
        // not): otherwise this test would check nothing.
        final intl = DateFormat('hh:mm a').format(shot);
        if (locale == 'en_US') {
          expect(intl, stored);
        } else {
          expect(intl, isNot(stored),
              reason: 'intl no longer localizes $locale; pick a locale '
                  'whose clock differs, or this test proves nothing');
        }

        final dao = FakeDao();
        final analyzer = FakeAnalyzer()
          ..nextPhotoOutcome = const AnalysisOutcome(
              analysis: {
                'is_food': true,
                'meal_description': 'Ramen',
                'total_calories': 600,
                'food_items': [
                  {'name': 'Ramen', 'estimated_calories': 600},
                ],
              },
              isFood: true,
              wall: Duration.zero);
        final out = await PhotoPipeline(dao: dao, analyzer: analyzer).process(
            IntakePhoto(Uint8List.fromList([1, 2, 3]), 'asset1',
                'IMG_0001.JPG',
                capturedAt: shot));
        expect(out.kind, PhotoOutcomeKind.saved, reason: out.message);

        final meal = dao.meals.single;
        expect(meal.time, stored);
        expect(meal.time, matches(RegExp(r'^\d{2}:\d{2} (AM|PM)$')));
        expect(parseClock(meal.time), (hour: shot.hour, minute: shot.minute));
        expect(meal.date, '2026-10-08');
      });
    }
  }
}
