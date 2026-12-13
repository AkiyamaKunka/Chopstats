// Today's reload() reads today's meals, then the restaurant lookups'
// 'updated' dots (a file read), then the prior week, and shows what it
// read. Reloads overlap (a save's meals-changed signal, the return to the
// app, Retry, Use usual), and nothing ordered them: an older reload that
// finished last put back the list from before the newer one, and a meal
// just logged left the list and the ring until the next reload (h1213
// r3life-3). A reload older than the last one now shows nothing, as
// _refreshUsual's replies already did.
import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart';
import 'package:calorie_tracker/ui/restaurant_assist_controls.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

DateTime _clock() => DateTime(2026, 7, 24, 19, 5);
const _today = '2026-07-24';

Meal _meal(String name, num kcal, String time) => Meal(
      id: 0,
      date: _today,
      time: time,
      timestamp: '${_today}T12:00:00',
      source: 'manual_text',
      analysis: {
        'is_food': true,
        'meal_description': name,
        'total_calories': kcal,
        'total_protein_g': 1,
        'total_carbs_g': 1,
        'total_fat_g': 1,
      },
    );

/// One reload's prior-week read held by [holdPrior], then failing: the
/// database busy, then an error.
class _PriorDao extends FakeDao {
  Completer<void>? holdPrior;

  @override
  Future<List<Meal>> mealsBetween(String startDate, String endDate) async {
    final hold = holdPrior;
    if (startDate != endDate && hold != null) {
      holdPrior = null;
      await hold.future;
      throw StateError('database is locked');
    }
    return super.mealsBetween(startDate, endDate);
  }
}

Future<GlobalKey<TodayScreenState>> _pump(WidgetTester tester, FakeDao dao,
    {Future<Set<int>> Function()? unseen}) async {
  final key = GlobalKey<TodayScreenState>();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: TodayScreen(
        key: key,
        dao: dao,
        now: _clock,
        restaurantAssist: unseen == null
            ? null
            : RestaurantAssistControls(
                lookupSupport: () =>
                    const LookupSupport.unsupported('no_server_address'),
                clearLearnedPlaces: () async => true,
                unseen: unseen,
              ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return key;
}

String? _ring(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('ringCenterValue'))).data;

void main() {
  testWidgets('an older reload finishing last leaves the newer list',
      (tester) async {
    final dao = FakeDao()..seed(_meal('Oatmeal', 300, '8:00 AM'));
    // Each reload's dots read: the second one (reload A below) is slow.
    final slow = Completer<Set<int>>();
    var calls = 0;
    Future<Set<int>> unseen() =>
        ++calls == 2 ? slow.future : Future.value(<int>{});
    final key = await _pump(tester, dao, unseen: unseen);
    expect(find.text('Oatmeal'), findsOneWidget);

    // Reload A (the return to the app, say) reads one meal, then waits on
    // the dots read.
    unawaited(key.currentState!.reload());
    await tester.pump();
    // Lunch is logged, and its meals-changed signal reloads Today (B).
    dao.seed(_meal('Beef noodle soup', 650, '12:30 PM'));
    await key.currentState!.reload();
    await tester.pumpAndSettle();
    expect(find.text('Beef noodle soup'), findsOneWidget,
        reason: 'premise: the newer reload shows lunch');

    slow.complete(<int>{});
    await tester.pumpAndSettle();

    expect(find.text('Beef noodle soup'), findsOneWidget,
        reason: 'the older reload put back the list from before lunch');
    expect(_ring(tester), '950');
  });

  testWidgets('an older reload failing last shows no error over the newer '
      'list', (tester) async {
    final dao = _PriorDao()..seed(_meal('Oatmeal', 300, '8:00 AM'));
    final key = await _pump(tester, dao);
    final hold = Completer<void>();
    dao.holdPrior = hold;
    unawaited(key.currentState!.reload()); // A: its prior week waits
    await tester.pump();
    dao.seed(_meal('Beef noodle soup', 650, '12:30 PM'));
    await key.currentState!.reload(); // B
    await tester.pumpAndSettle();
    expect(find.text('Beef noodle soup'), findsOneWidget,
        reason: 'premise: the newer reload shows lunch');

    hold.complete();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('todayLoadError')), findsNothing,
        reason: "the older reload's failure is not the newer list's");
    expect(find.text('Beef noodle soup'), findsOneWidget);
    expect(_ring(tester), '950');
  });

  // reveal() awaits reload() and then reads the list it left: a reload
  // that a newer one overtook returns once that one has shown its list.
  testWidgets("an overtaken reload's caller waits for the newer list",
      (tester) async {
    final dao = FakeDao()..seed(_meal('Oatmeal', 300, '8:00 AM'));
    // The dots read of reload B (the third read) is slow.
    final slow = Completer<Set<int>>();
    var calls = 0;
    Future<Set<int>> unseen() =>
        ++calls == 3 ? slow.future : Future.value(<int>{});
    final key = await _pump(tester, dao, unseen: unseen);

    var aDone = false;
    unawaited(key.currentState!.reload().then((_) => aDone = true)); // A
    dao.seed(_meal('Beef noodle soup', 650, '12:30 PM'));
    unawaited(key.currentState!.reload()); // B, its dots read slow
    await tester.pump();
    await tester.pump();
    expect(aDone, isFalse, reason: 'A read before lunch: B shows the list');

    slow.complete(<int>{});
    await tester.pumpAndSettle();
    expect(aDone, isTrue);
    expect(find.text('Beef noodle soup'), findsOneWidget);
    expect(_ring(tester), '950');
  });

  testWidgets('a failure of the newest reload is still shown',
      (tester) async {
    final dao = _PriorDao()..seed(_meal('Oatmeal', 300, '8:00 AM'));
    final key = await _pump(tester, dao);
    final hold = Completer<void>()..complete();
    dao.holdPrior = hold;
    await key.currentState!.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('todayLoadError')), findsOneWidget);
  });
}
