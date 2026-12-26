/// The calories of a meal stand at the right edge, where the floating button
/// is: on Today and on a day's page the last meal scrolls clear of it.
library;

import 'package:calorie_tracker/ui/app.dart' show HomeShell;
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/widgets/swipe_to_delete_meal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import 'fakes.dart';

void main() {
  setUpAll(loadIphoneFonts);

  for (final (size, padding) in const [
    (Size(390, 844), EdgeInsets.only(top: 47, bottom: 34)),
    (Size(320, 568), EdgeInsets.only(top: 20)),
  ]) {
    for (final scale in const [1.0, 53 / 17]) {
      for (final today in const [true, false]) {
        testWidgets(
            '${today ? 'Today' : 'a day'}, ${size.width.round()} pt, text '
            '${scale.toStringAsFixed(1)}', (tester) async {
          final dao = FakeDao();
          final date = isoDate(DateTime.now());
          for (var i = 1; i <= 6; i++) {
            dao.seed(foodMeal(
                id: i,
                date: date,
                time: '12:0$i AM',
                description: 'Noodles $i',
                items: [foodItem('Noodles $i', 540)]));
          }
          await pumpApp(
              tester,
              today
                  ? HomeShell(services: makeServices(dao: dao))
                  : DayDetailScreen(dao: dao, date: date),
              size: size,
              padding: padding,
              scale: scale);
          final list = tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position;
          for (var i = 0; i < 4; i++) {
            list.jumpTo(list.maxScrollExtent);
            await tester.pumpAndSettle();
          }
          expect(list.pixels, greaterThan(0));
          final button = tester.getRect(
              find.byKey(Key(today ? 'addMealFab' : 'addMealToDay')));
          final bottoms = [
            for (final e in find.byType(SwipeToDeleteMeal).evaluate())
              tester.getRect(find.byWidget(e.widget)).bottom,
          ];
          expect(bottoms, isNotEmpty);
          expect(bottoms.reduce((a, b) => a > b ? a : b),
              lessThanOrEqualTo(button.top));
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
