// The rows of the meals described in words that are no meals yet
// (lib/ui/widgets/described_meals_rows.dart), in the app: Today says at once
// that a meal is on its way, the meal comes into the list by itself, and one
// that failed waits there with its reason.
import 'dart:async';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/l10n/app_localizations.dart';
import 'package:calorie_tracker/l10n/app_localizations_en.dart';
import 'package:calorie_tracker/main.dart'
    show
        kAppActionSnackDuration,
        messengerKey,
        showAppSnackbar,
        showAppSnackbarWithView;
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/described_meals.dart';
import 'package:calorie_tracker/ui/di.dart'
    show describedAnnouncer, describedFailuresTogether;
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/day_detail_screen.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:calorie_tracker/ui/widgets/described_meals_rows.dart';
import 'package:calorie_tracker/ui/widgets/meal_card.dart';
import 'package:calorie_tracker/ui/widgets/reveal_highlight.dart';
import 'package:calorie_tracker/ui/widgets/small_spinner.dart';
import 'package:calorie_tracker/ui/widgets/swipe_to_delete_meal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show DebugSemanticsDumpOrder;
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_theme_harness.dart';
import '../support/spoken_order.dart';
import 'fakes.dart';

Finder _key(String key) => find.byKey(Key(key));

final _row = _key('describedRow');
final _today = isoDate(DateTime.now());
final _daysAgo3 = isoDate(DateTime(
    DateTime.now().year, DateTime.now().month, DateTime.now().day - 3));

const _noFood =
    DescribeOutcome(error: "🚫 I couldn't detect food in that description.");

/// The message about one that failed while its row was out of view.
const _notLogged = "The meal you described wasn't logged.";

/// Frames for a second: a page has slid away, a message is up, and a ring is
/// lit, short of its end.
Future<void> _frames(WidgetTester tester) async {
  for (var t = 0; t < 1000; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// What the row says under the words.
String _status(WidgetTester tester) {
  final text = tester.widget<Text>(find.descendant(
      of: _key('describedStatus'), matching: find.byType(Text)));
  return text.data ?? text.textSpan!.toPlainText();
}

void main() {
  setUpAll(loadIphoneFonts);

  late FakeDao dao;
  late FakeExecutor executor;
  late FakeSettings settings;
  late DescribedMeals line;

  /// Completed, the AI answers. Made by the test itself: one made in setUp
  /// would complete outside the test's clock.
  Completer<void>? held;
  Completer<void> answer() => held ??= Completer<void>();

  setUp(() {
    dao = FakeDao();
    executor = FakeExecutor();
    settings = FakeSettings();
    held = null;
    executor.onDescribe = () => answer().future;
  });

  /// The app over the fakes, as di.dart wires the line.
  Future<void> pumpTheApp(WidgetTester tester,
      {Size? size, double? scale}) async {
    if (size != null) {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    if (scale != null) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }
    final reveals = MealReveals();
    line = DescribedMeals(
        executor: executor,
        dao: dao,
        settings: settings,
        announce: describedAnnouncer(
            l10n: AppLocalizationsEn.new,
            notify: showAppSnackbar,
            reveals: reveals,
            notifyView: showAppSnackbarWithView,
            clock: tester.binding.clock.now));
    await tester.pumpWidget(CalorieTrackerApp(
        services: makeServices(
            dao: dao,
            executor: executor,
            settings: settings,
            mealReveals: reveals,
            describedMeals: line),
        messengerKey: messengerKey));
    await tester.pumpAndSettle();
  }

  /// Through the Log button, as the user does.
  Future<void> describe(WidgetTester tester, String words) async {
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.ensureVisible(_key('addFromText'));
    await tester.tap(_key('addFromText'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('addTextField'), words);
    await tester.pumpAndSettle(); // the page scrolls to the words first
    await tester.ensureVisible(_key('addTextSend'));
    await tester.pumpAndSettle();
    await tester.tap(_key('addTextSend'));
    await _frames(tester);
    expect(find.byType(AddTextScreen), findsNothing);
  }

  /// To a page without the rows.
  Future<void> openBody(WidgetTester tester) async {
    await tester.tap(find.descendant(
        of: find.byType(NavigationBar), matching: find.text('Body')));
    await _frames(tester);
  }

  void seedMany() {
    for (var i = 1; i <= 13; i++) {
      dao.seed(foodMeal(
          id: 100 + i,
          date: _today,
          time: '${(i > 9 ? '' : '0')}$i:00 AM',
          items: [foodItem('Snack $i', 100 + i)]));
    }
  }

  Set<int> ringed(WidgetTester tester) => {
        for (final e in find.byType(RevealHighlight).evaluate())
          if (tester.state<RevealHighlightState>(find.byWidget(e.widget)).lit)
            ((e.widget as RevealHighlight).child as SwipeToDeleteMeal).meal.id,
      };

  group('Today', () {
    testWidgets('says at once that the meal is on its way; then it is in the '
        'list by itself', (tester) async {
      await pumpTheApp(tester);
      expect(_key('todayEmpty'), findsOneWidget);
      await describe(tester, 'a big bowl of beef noodle soup');

      expect(find.descendant(of: _row, matching: find.byType(SmallSpinner)),
          findsOneWidget);
      expect(find.text('a big bowl of beef noodle soup'), findsOneWidget);
      expect(_status(tester), 'Estimating…');
      expect(_key('describedDay'), findsNothing, reason: 'it is of today');
      expect(_key('todayEmpty'), findsNothing, reason: 'a meal is coming');
      expect(find.byType(MealCard), findsNothing, reason: 'no meal yet');

      answer().complete();
      await _frames(tester);
      expect(find.byType(MealCard), findsOneWidget);
      expect(_status(tester), 'Meal logged: Beef noodle soup — ~650 kcal');
      expect(find.byType(SnackBar), findsNothing, reason: 'the row says it');

      await tester.pump(DescribedMeals.loggedFor);
      await tester.pumpAndSettle();
      expect(_row, findsNothing);
      expect(find.byType(MealCard), findsOneWidget);
    });

    testWidgets('scrolled down, it is at the top again when the page closes',
        (tester) async {
      seedMany();
      await pumpTheApp(tester);
      await tester.drag(find.byType(MealCard).first, const Offset(0, -900));
      await tester.pumpAndSettle();
      await describe(tester, 'eggs');
      expect(_row.hitTestable(), findsOneWidget);
      answer().complete();
      await _frames(tester);
      // A tap on the row goes to the meal, wherever its time puts it.
      final id = dao.saved.isEmpty ? -1 : dao.meals.last.id;
      await tester.tap(_row);
      await _frames(tester);
      expect(ringed(tester), {id});
      await tester.pumpAndSettle();
    });

    testWidgets('one that failed stays with its reason, and Retry sends it '
        'again', (tester) async {
      executor.nextDescribe = _noFood;
      answer().complete();
      await pumpTheApp(tester);
      await describe(tester, 'a rock');
      expect(_status(tester), "I couldn't detect food in that description.",
          reason: 'the row has a sign of its own');
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.byType(MealCard), findsNothing);
      await tester.pump(const Duration(minutes: 5));
      expect(_row, findsOneWidget);

      executor.nextDescribe = FakeExecutor().nextDescribe;
      await tester.tap(_key('describedRetry'));
      await _frames(tester);
      expect(executor.describedTexts, ['a rock', 'a rock']);
      expect(find.byType(MealCard), findsOneWidget);
      await tester.pump(DescribedMeals.loggedFor);
      await tester.pumpAndSettle();
      expect(_row, findsNothing);
    });

    testWidgets('its words can be changed', (tester) async {
      executor.nextDescribe = _noFood;
      answer().complete();
      await pumpTheApp(tester);
      await describe(tester, 'a rock');
      await tester.tap(_key('describedEdit'));
      await tester.pumpAndSettle();
      expect(
          tester.widget<TextField>(_key('addTextField')).controller!.text,
          'a rock');
      executor.nextDescribe = FakeExecutor().nextDescribe;
      await tester.enterText(_key('addTextField'), 'a rock cake');
      await tester.tap(_key('addTextSend'));
      await _frames(tester);
      expect(executor.describedTexts, ['a rock', 'a rock cake']);
      expect(dao.meals, hasLength(1));
      await tester.pumpAndSettle();
    });

    testWidgets('the x takes it out; Undo puts it back, and it goes on',
        (tester) async {
      await pumpTheApp(tester);
      await describe(tester, 'eggs');
      await tester.tap(_key('describedRemove'));
      await tester.pump();
      await _frames(tester);
      expect(_row, findsNothing);
      expect(_key('todayEmpty'), findsOneWidget);
      expect(find.text('Description removed.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await _frames(tester);
      expect(_row, findsOneWidget);
      answer().complete();
      await _frames(tester);
      expect(executor.describedTexts, ['eggs']);
      expect(dao.meals, hasLength(1));
      await tester.pumpAndSettle();
    });

    testWidgets('a double tap on the x takes out one, not the next as well',
        (tester) async {
      await pumpTheApp(tester);
      await describe(tester, 'eggs');
      line.add('salad');
      await _frames(tester);
      expect(_row, findsNWidgets(2));
      final x = tester.getCenter(_key('describedRemove').first);
      await tester.tapAt(x);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tapAt(x);
      await _frames(tester);
      expect([for (final e in line.entries) e.text], ['salad']);
      await tester.tapAt(tester.getCenter(_key('describedRemove')));
      await tester.pump();
      expect(line.entries, isEmpty);
      answer().complete();
      await tester.pumpAndSettle();
    });

    // Between the sign and the x a line had no room for a long word: it
    // broke before its last letters.
    testWidgets('at the largest text the words have the width of the row, '
        'under the sign and the x', (tester) async {
      await pumpTheApp(tester, size: const Size(320, 3000), scale: 3.1);
      await describe(tester, 'Yesterday I had a bowl of ramen');
      final row = tester.getRect(_row);
      final x = tester.getRect(_key('describedRemove'));
      final status = tester.getRect(_key('describedStatus'));
      final words = tester.renderObject<RenderBox>(_key('describedWords'));
      // The cell's inset from the page and its own padding, on both sides.
      expect(words.constraints.maxWidth, row.width - 4 * 16);
      expect(tester.getRect(_key('describedWords')).top,
          greaterThanOrEqualTo(x.bottom));
      expect(status.right, lessThanOrEqualTo(row.right - 2 * 16));
      expect(x.size.shortestSide, greaterThanOrEqualTo(44));
      expect(tester.takeException(), isNull);
      // Read as at every size: the words, then the x.
      final handle = tester.ensureSemantics();
      await tester.pump();
      final said = spokenLabels(tester);
      final at = said.indexWhere((l) => l.startsWith('Yesterday I had'));
      expect(at, isNonNegative, reason: '$said');
      handle.dispose();
      await tester.tap(_key('describedRemove'));
      await tester.pumpAndSettle();
      expect(line.entries, isEmpty);
    });

    // A meal comes up to the finger as the row goes.
    for (final still in [false, true]) {
      testWidgets('nor does it open the meal under the only row'
          '${still ? ', without animations either' : ''}', (tester) async {
        if (still) {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
              tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
        }
        seedMany();
        await pumpTheApp(tester, size: const Size(390, 844));
        await describe(tester, 'eggs');
        final x = tester.getCenter(_key('describedRemove'));
        await tester.tapAt(x);
        for (var ms = 0; ms < 192; ms += 16) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.tapAt(x);
        await _frames(tester);
        expect(line.entries, isEmpty);
        expect(find.byType(MealEditorScreen), findsNothing);

        await tester.tapAt(x);
        await tester.pumpAndSettle();
        expect(find.byType(MealEditorScreen), findsOneWidget,
            reason: 'premise: a meal is there by now, and opens');
        answer().complete();
        await tester.pumpAndSettle();
      });
    }

    // The row of one that is sent again closes over its reason.
    for (final still in [false, true]) {
      testWidgets('a double tap on Retry does not open the meal that comes up'
          '${still ? ', without animations either' : ''}', (tester) async {
        if (still) {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
              tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
        }
        seedMany();
        executor.nextDescribe = _noFood;
        answer().complete();
        await pumpTheApp(tester, size: const Size(390, 844));
        await describe(tester, 'a rock');
        held = null;
        final retry = tester.getCenter(_key('describedRetry'));
        await tester.tapAt(retry);
        for (var ms = 0; ms < 192; ms += 16) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(_status(tester), 'Estimating…');
        await tester.tapAt(retry);
        await _frames(tester);
        expect(find.byType(MealEditorScreen), findsNothing);
        expect(executor.describedTexts, hasLength(2));

        await tester.tapAt(retry);
        await _frames(tester);
        expect(find.byType(MealEditorScreen), findsOneWidget,
            reason: 'premise: a meal is there by now, and opens');
        answer().complete();
        await tester.pumpAndSettle();
      });
    }

    testWidgets('taken out and left there, no meal comes of it',
        (tester) async {
      await pumpTheApp(tester);
      await describe(tester, 'eggs');
      await tester.tap(_key('describedRemove'));
      answer().complete();
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(dao.meals, isEmpty);
      expect(_key('todayEmpty'), findsOneWidget);
    });

    testWidgets('a row that opens or closes above what is on the screen '
        'moves nothing on it', (tester) async {
      seedMany();
      await pumpTheApp(tester, size: const Size(390, 844));
      final list = tester
          .state<ScrollableState>(find.descendant(
              of: find.byType(TodayScreen), matching: find.byType(Scrollable)))
          .position;
      // Of another day: it is on Today as well, and its meal is not.
      final entry = line.add('dumplings', day: _daysAgo3);
      await _frames(tester);
      expect(_row.hitTestable(), findsOneWidget, reason: 'premise');
      list.jumpTo(list.maxScrollExtent / 2);
      await tester.pump();
      expect(_row.hitTestable(), findsNothing, reason: 'premise');
      final card = find.byType(MealCard).hitTestable().first;
      final name = tester
          .widget<Text>(find.descendant(
              of: card, matching: find.textContaining('Snack')).first)
          .data!;
      final at = tester.getTopLeft(find.text(name)).dy;
      for (final (change, longer) in [
        (() => line.remove(entry), false),
        (() => line.putBack(entry), true),
        (() => answer().complete(), false),
      ]) {
        final length = list.maxScrollExtent;
        change();
        for (var t = 0; t < 1000; t += 50) {
          await tester.pump(const Duration(milliseconds: 50));
          expect(tester.getTopLeft(find.text(name)).dy,
              moreOrLessEquals(at, epsilon: .5));
        }
        expect(list.maxScrollExtent,
            longer ? greaterThan(length) : lessThan(length),
            reason: 'premise: the row is ${longer ? 'there' : 'gone'}');
      }
      expect(line.entries, isEmpty);
      await tester.pumpAndSettle();
    });

    testWidgets('a screen reader hears the totals in one go',
        (tester) async {
      final handle = tester.ensureSemantics();
      seedMany();
      await pumpTheApp(tester);
      expect(
          spokenLabels(tester),
          contains(allOf(
              contains('kcal eaten today'),
              contains('13 meals today'),
              contains('Protein'),
              contains('Carbs'),
              contains('Fat'))));
      handle.dispose();
    });

    // Retry would be refused the same.
    testWidgets('one the key is refused for leads to AI Provider; once that '
        'is changed, all of them go on', (tester) async {
      executor.nextDescribe = const DescribeOutcome(
          error: '❌ The provider rejected the API key.',
          help: DescribeHelp.settings);
      var opened = 0;
      void Function()? there;
      line = DescribedMeals(
          executor: executor,
          dao: dao,
          settings: settings,
          clock: tester.binding.clock.now);
      await pumpApp(
          tester,
          Scaffold(
              body: TodayScreen(
                  dao: dao,
                  settings: settings,
                  described: line,
                  onOpenAiProvider: () async {
                    opened++;
                    there?.call();
                  })));
      answer().complete();
      line
        ..add('eggs')
        ..add('salad');
      await _frames(tester);
      final fix = _key('describedFix');
      expect(fix, findsNWidgets(2));
      expect(tester.widget(fix.first), isA<FilledButton>());
      expect(tester.widget(_key('describedRetry').first), isA<TextButton>());

      await tester.tap(fix.first);
      await _frames(tester);
      expect(opened, 1);
      expect(executor.describedTexts, ['eggs', 'salad'],
          reason: 'nothing was changed there');

      executor.nextDescribe = FakeExecutor().nextDescribe;
      there = () => settings.apiKey = 'another-key';
      await tester.tap(fix.first);
      await _frames(tester);
      expect(executor.describedTexts, ['eggs', 'salad', 'eggs', 'salad']);
      expect(dao.meals, hasLength(2));
      await tester.pump(DescribedMeals.loggedFor);
      await tester.pumpAndSettle();
    });

    testWidgets('where only other words help, Edit text comes first',
        (tester) async {
      executor.nextDescribe = const DescribeOutcome(
          error: "🚫 I couldn't detect food in that description.",
          help: DescribeHelp.words);
      await pumpTheApp(tester);
      answer().complete();
      await describe(tester, 'a rock');
      final edit = _key('describedEdit'), retry = _key('describedRetry');
      expect(tester.widget(edit), isA<FilledButton>());
      expect(tester.widget(retry), isA<TextButton>());
      expect(tester.getTopLeft(edit).dx, lessThan(tester.getTopLeft(retry).dx));
      expect(_key('describedFix'), findsNothing);
    });

    testWidgets('Retry asks before another AI gets the words', (tester) async {
      executor.nextDescribe = _noFood;
      answer().complete();
      await pumpTheApp(tester);
      await describe(tester, 'a rock');
      settings
        ..provider = 'deepseek'
        ..apiKey = 'k'
        ..aiConsent = {};
      await tester.tap(_key('describedRetry'));
      await tester.pumpAndSettle();
      expect(_key('aiConsentDialog'), findsOneWidget);
      expect(executor.describedTexts, hasLength(1));
      await tester.tap(_key('aiConsentNotNow'));
      await tester.pumpAndSettle();
      expect(executor.describedTexts, hasLength(1));
      expect(line.entries.single.state, DescribedState.failed);
    });
  });

  // The totals alone fill the screen then, and more: the page at its top
  // does not show the row.
  testWidgets('at the largest text on a small phone the row comes into view, '
      'after the page and after View', (tester) async {
    seedMany();
    executor.nextDescribe = _noFood;
    await pumpTheApp(tester, size: const Size(375, 667), scale: 53 / 17);
    final list = tester
        .state<ScrollableState>(find.descendant(
            of: find.byType(TodayScreen), matching: find.byType(Scrollable)))
        .position;
    await describe(tester, 'a rock');
    expect(_key('describedStatus').hitTestable(), findsOneWidget);
    expect(list.pixels, greaterThan(0), reason: 'premise: not at the top');

    list.jumpTo(list.maxScrollExtent);
    await tester.pump();
    answer().complete();
    await _frames(tester);
    expect(_key('describedStatus').hitTestable(), findsNothing);
    await tester.tap(find.text('View'));
    await _frames(tester);
    expect(_key('describedStatus').hitTestable(), findsOneWidget);
    // Seen, it moves the page no more.
    list.jumpTo(0);
    await tester.pump();
    line.retry(line.entries.single);
    await _frames(tester);
    expect(list.pixels, 0);
  });

  testWidgets('and of a reason longer than the screen, its start',
      (tester) async {
    seedMany();
    executor.nextDescribe = DescribeOutcome(
        error: '❌ ${'Your own server could not estimate this meal. ' * 8}');
    await pumpTheApp(tester, size: const Size(375, 667), scale: 53 / 17);
    final list = tester
        .state<ScrollableState>(find.descendant(
            of: find.byType(TodayScreen), matching: find.byType(Scrollable)))
        .position;
    await describe(tester, 'a rock');
    answer().complete();
    await _frames(tester);
    expect(tester.getSize(_key('describedStatus')).height, greaterThan(667),
        reason: 'premise');
    expect(find.byType(SnackBar), findsNothing, reason: 'it can be read');

    list.jumpTo(list.maxScrollExtent);
    await tester.pump();
    line.retry(line.entries.single);
    await _frames(tester);
    await tester.tap(find.text('View'));
    await _frames(tester);
    final top = tester.getTopLeft(_key('describedStatus')).dy;
    expect(top, inInclusiveRange(0, 250));
    final x = tester.getCenter(_key('describedStatus')).dx;
    expect(
        tester.hitTestOnBinding(Offset(x, top + 20)).path.map((e) => e.target),
        contains(tester.renderObject(_key('describedStatus'))),
        reason: 'not under the title bar');
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  // The row closes over all of its reason, and ends above the screen.
  for (final edit in [false, true]) {
    testWidgets('and after ${edit ? 'Edit text' : 'Retry'} under a long reason',
        (tester) async {
      seedMany();
      executor.nextDescribe = DescribeOutcome(
          error: '❌ ${'Your own server could not estimate this meal. ' * 8}');
      await pumpTheApp(tester, size: const Size(375, 667), scale: 53 / 17);
      await describe(tester, 'a rock');
      answer().complete();
      await _frames(tester);
      held = null;
      executor.nextDescribe = FakeExecutor().nextDescribe;
      final button = _key(edit ? 'describedEdit' : 'describedRetry');
      await Scrollable.ensureVisible(tester.element(button), alignment: .5);
      await tester.pump();
      expect(_key('describedWords').hitTestable(), findsNothing,
          reason: 'premise');
      await tester.tap(button);
      if (edit) {
        await tester.pumpAndSettle();
        await tester.enterText(_key('addTextField'), 'a rock cake');
        await tester.pumpAndSettle();
        await tester.ensureVisible(_key('addTextSend'));
        await tester.pumpAndSettle();
        await tester.tap(_key('addTextSend'));
      }
      await _frames(tester);
      expect(_status(tester), 'Estimating…');
      expect(_key('describedStatus').hitTestable(), findsOneWidget);
      answer().complete();
      await _frames(tester);
      expect(find.byType(SnackBar), findsNothing, reason: 'the row says it');
      await tester.pump(DescribedMeals.loggedFor);
      await tester.pumpAndSettle();
      expect(_row, findsNothing);
    });
  }

  testWidgets('and on a day without meals, whose end moves down with it',
      (tester) async {
    await pumpTheApp(tester, size: const Size(375, 667), scale: 53 / 17);
    await describe(tester, 'eggs');
    expect(_key('describedStatus').hitTestable(), findsOneWidget);
    answer().complete();
    await tester.pumpAndSettle();
  });

  group('while the user is elsewhere', () {
    testWidgets('a message says that the meal is logged; View goes to it',
        (tester) async {
      seedMany();
      await pumpTheApp(tester);
      await describe(tester, 'eggs');
      await openBody(tester);
      answer().complete();
      await _frames(tester);
      expect(find.text('Meal logged: Beef noodle soup — ~650 kcal'),
          findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(line.entries, isEmpty, reason: 'said');
      await tester.tap(find.text('View'));
      await _frames(tester);
      expect(ringed(tester), {dao.meals.last.id});
      await tester.pumpAndSettle();
    });

    testWidgets('a message says that it was not logged; View goes to the '
        'row that says why', (tester) async {
      seedMany();
      executor.nextDescribe = _noFood;
      await pumpTheApp(tester);
      await describe(tester, 'a rock');
      await tester.drag(find.byType(MealCard).first, const Offset(0, -900));
      await _frames(tester);
      expect(_row.hitTestable(), findsNothing);
      answer().complete();
      await _frames(tester);
      expect(find.text(_notLogged), findsOneWidget);
      expect(
          tester
              .widget<Semantics>(find.byKey(const Key('describedStatus'),
                  skipOffstage: false))
              .properties
              .liveRegion,
          isFalse,
          reason: 'a screen reader hears it once');
      await tester.tap(find.text('View'));
      await _frames(tester);
      expect(_row.hitTestable(), findsOneWidget);
      expect(line.looked, isNull, reason: 'gone to: not once more later');
      expect(line.entries.single.state, DescribedState.failed);
      await tester.pumpAndSettle();
    });

    // Android says a new node, or one with other words; not one that is only
    // to be said from now on.
    testWidgets('a screen reader hears the reason once View has shown it',
        (tester) async {
      final handle = tester.ensureSemantics();
      seedMany();
      executor.nextDescribe = _noFood;
      await pumpTheApp(tester, size: const Size(390, 844));
      await describe(tester, 'a rock');
      final list = tester
          .state<ScrollableState>(find.descendant(
              of: find.byType(TodayScreen), matching: find.byType(Scrollable)))
          .position;
      final status =
          find.byKey(const Key('describedStatus'), skipOffstage: false);
      // Behind the title bar, and still built.
      list.jumpTo(tester.getTopLeft(status).dy - 20);
      await tester.pump();
      answer().complete();
      await _frames(tester);
      expect(find.text(_notLogged), findsOneWidget, reason: 'premise');
      final before = tester.getSemantics(status);
      expect(before, isSemantics(isLiveRegion: false));
      await tester.tap(find.text('View'));
      await _frames(tester);
      final after = tester.getSemantics(status);
      expect(
          after,
          isSemantics(
              label: "I couldn't detect food in that description.",
              isLiveRegion: true));
      expect(after.id, isNot(before.id));
      handle.dispose();
      await tester.pumpAndSettle();
    });

    testWidgets('a message that has waited behind others is not shown once '
        'the meal is logged, or taken out', (tester) async {
      for (final logged in [true, false]) {
        held = null;
        executor.nextDescribe = _noFood;
        if (logged) await pumpTheApp(tester);
        final entry = line.add('a rock');
        await openBody(tester);
        showAppSnackbar('Meal logged: Toast');
        await tester.pump();
        answer().complete();
        await _frames(tester);
        expect(entry.state, DescribedState.failed);
        expect(find.text(_notLogged), findsNothing, reason: 'premise');
        if (logged) {
          executor.nextDescribe = FakeExecutor().nextDescribe;
          line.retry(entry);
        } else {
          line.remove(entry);
        }
        final seen = <String>{};
        for (var s = 0; s < 15; s++) {
          await tester.pump(const Duration(seconds: 1));
          seen.addAll([
            for (final text in tester.widgetList<Text>(find.descendant(
                of: find.byType(SnackBar), matching: find.byType(Text))))
              text.data!,
          ]);
        }
        expect(seen, contains('Meal logged: Toast'));
        expect(seen, isNot(contains(_notLogged)));
        expect(seen.any((text) => text.contains('Beef noodle soup')), logged);
        await tester.pumpAndSettle();
      }
    });
  });

  test('as long as the message about the first one is up', () {
    expect(describedFailuresTogether, kAppActionSnackDuration);
  });

  // No network: what is in line fails together.
  testWidgets('several that fail together are said once; View goes with the '
      'reason', (tester) async {
    executor.nextDescribe = _noFood;
    await pumpTheApp(tester);
    await describe(tester, 'a rock');
    line
      ..add('a stone')
      ..add('a brick');
    await openBody(tester);
    answer().complete();
    await _frames(tester);
    expect([for (final e in line.entries) e.state],
        everyElement(DescribedState.failed));
    expect(find.text(_notLogged), findsOneWidget);
    expect(find.text('View'), findsOneWidget);

    // Sent again meanwhile, all three: there is no reason to go to any more.
    held = null;
    final [rock, stone, brick] = line.entries;
    line
      ..retry(rock)
      ..retry(stone);
    await _frames(tester);
    expect(find.text('View'), findsOneWidget, reason: 'the third has one');
    line.retry(brick);
    await _frames(tester);
    expect(find.text('View'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await _frames(tester);
    expect(find.text(_notLogged), findsNothing, reason: 'nor the other two');

    // One that fails later is said.
    answer().complete();
    await _frames(tester);
    expect(rock.state, DescribedState.failed);
    expect(find.text(_notLogged), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('View of a message about several goes to one that still waits',
      (tester) async {
    executor.nextDescribe = _noFood;
    seedMany();
    await pumpTheApp(tester);
    final [rock, stone] = [line.add('a rock'), line.add('a stone')];
    await openBody(tester);
    answer().complete();
    await _frames(tester);
    line.remove(rock);
    await _frames(tester);
    await tester.tap(find.text('View'));
    await _frames(tester);
    expect(line.entries, [stone]);
    expect(_key('describedStatus').hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
  });

  // Within the time in which others would be said with it.
  testWidgets('one that fails again right after Retry is said again',
      (tester) async {
    executor.nextDescribe = _noFood;
    await pumpTheApp(tester);
    final entry = line.add('a rock');
    await openBody(tester);
    answer().complete();
    await _frames(tester);
    expect(find.text(_notLogged), findsOneWidget);
    held = null;
    line.retry(entry);
    await _frames(tester);
    expect(find.text(_notLogged), findsNothing, reason: 'it is on its way');
    answer().complete();
    await _frames(tester);
    expect(entry.state, DescribedState.failed);
    expect(find.text(_notLogged), findsOneWidget);
    expect(find.text('View'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  group('a meal of another day', () {
    testWidgets('is named on Today, and listed on the page of its day only',
        (tester) async {
      line = DescribedMeals(executor: executor, dao: dao, settings: settings);
      line
        ..add('dumplings', day: _daysAgo3)
        ..add('eggs');
      int? shown;
      await pumpApp(
          tester,
          TodayScreen(
              dao: dao, described: line, onShowMeal: (id) => shown = id),
          settle: false);
      await _frames(tester);
      expect(_row, findsNWidgets(2));
      expect(tester.widget<Text>(_key('describedDay')).data,
          startsWith('Will be logged on '));
      answer().complete();
      await _frames(tester);
      await tester.tap(find.textContaining('Meal logged for'));
      await tester.pump();
      expect(shown, dao.meals.firstWhere((m) => m.date == _daysAgo3).id);
      await tester.pump(DescribedMeals.loggedFor);

      held = null;
      line
        ..add('dumplings', day: _daysAgo3)
        ..add('eggs');
      await pumpApp(
          tester, DayDetailScreen(dao: dao, date: _daysAgo3, described: line),
          settle: false);
      await _frames(tester);
      expect(_row, findsOneWidget);
      expect(find.text('dumplings'), findsOneWidget);
      expect(_key('describedDay'), findsNothing, reason: 'the page is it');
      answer().complete();
      await _frames(tester);
      await tester.pump(DescribedMeals.loggedFor);
      await tester.pumpAndSettle();
      expect(_row, findsNothing);
    });
  });

  group('the row itself', () {
    Future<void> pumpRows(WidgetTester tester,
        {Locale locale = const Locale('en'),
        Size size = const Size(390, 844),
        double scale = 1,
        Brightness brightness = Brightness.light}) async {
      line = DescribedMeals(executor: executor, dao: dao, settings: settings)
        ..add('half a roast duck with a bowl of rice, a plate of greens and '
            'two cups of milk tea without sugar, and then some more', day: _daysAgo3);
      settings.appLanguage = locale.languageCode;
      await pumpApp(
          tester,
          // As high as the screen, as the pages are, however short the row.
          Scaffold(
              body: SizedBox.expand(
                  child: SingleChildScrollView(
                      child: DescribedMealsRows(line: line, onShow: (_) {})))),
          locale: locale,
          size: size,
          scale: scale,
          brightness: brightness,
          settle: false);
      await _frames(tester);
    }

    for (final locale in const [Locale('en'), Locale('zh')]) {
      testWidgets('$locale: every state fits a 320 pt screen at the largest '
          'text', (tester) async {
        final l = lookupAppLocalizations(locale);
        executor.nextDescribe = DescribeOutcome(error: l.nlNoFoodDetected);
        await pumpRows(tester,
            locale: locale, size: const Size(320, 640), scale: 53 / 17);
        expect(tester.takeException(), isNull);
        expect(find.text(l.describeEstimating), findsOneWidget);
        answer().complete();
        await _frames(tester);
        expect(tester.takeException(), isNull);
        for (final button in ['describedRetry', 'describedEdit']) {
          final box = tester.getRect(_key(button));
          expect(box.left, greaterThanOrEqualTo(0));
          expect(box.right, lessThanOrEqualTo(320));
        }
        executor.nextDescribe = FakeExecutor().nextDescribe;
        held = null;
        line.retry(line.entries.single);
        await _frames(tester); // "Estimating…" is in view, or the row goes
        answer().complete();
        await _frames(tester);
        expect(tester.takeException(), isNull);
        expect(line.entries.single.state, DescribedState.logged);
        await tester.pump(DescribedMeals.loggedFor);
        await tester.pumpAndSettle();
        expect(_row, findsNothing);
      });
    }

    testWidgets('a screen reader is told what changed, not the words again',
        (tester) async {
      final handle = tester.ensureSemantics();
      executor.nextDescribe = _noFood;
      await pumpRows(tester);
      final status = tester.getSemantics(_key('describedStatus'));
      expect(status,
          isSemantics(label: 'Estimating…', isLiveRegion: true));
      expect(find.byTooltip('Remove this description'), findsOneWidget);
      answer().complete();
      await _frames(tester);
      expect(
          tester.getSemantics(_key('describedStatus')),
          isSemantics(
              label: "I couldn't detect food in that description.",
              isLiveRegion: true));
      // The words, what became of them, the day, the buttons, and the x.
      List<String> inOrder(SemanticsNode node) => [
            if (node.label.isNotEmpty || node.tooltip.isNotEmpty)
              '${node.label}${node.tooltip}'.split(' ').first,
            for (final child in node.debugListChildrenInOrder(
                DebugSemanticsDumpOrder.traversalOrder))
              ...inOrder(child),
          ];
      expect(
          inOrder(tester
              .binding.renderViews.single.owner!.semanticsOwner!.rootSemanticsNode!),
          ['half', 'I', 'For', 'Retry', 'Edit', 'Remove']);
      executor.nextDescribe = FakeExecutor().nextDescribe;
      line.retry(line.entries.single);
      await _frames(tester);
      final row = tester.getSemantics(
          find.descendant(of: _row, matching: find.byType(InkWell)));
      expect(row, isSemantics(isButton: true, hasTapAction: true));
      expect(row.label, startsWith('Meal logged for'));
      handle.dispose();
      await tester.pump(DescribedMeals.loggedFor);
      await tester.pumpAndSettle();
    });

    for (final brightness in Brightness.values) {
      testWidgets('readable in ${brightness.name} mode', (tester) async {
        executor.nextDescribe = _noFood;
        await pumpRows(tester, brightness: brightness);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        answer().complete();
        await _frames(tester);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      });
    }
  });
}
