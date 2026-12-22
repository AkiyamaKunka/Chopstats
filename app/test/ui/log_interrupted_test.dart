/// Logging in the whole app when something comes between the + Log button
/// and the meal: a second tap, the phone closing the app over typed words,
/// a setup link opened in another app.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/describe_draft.dart';
import 'package:calorie_tracker/services/local_store.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/meal_reveal.dart';
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/refresh_signal.dart';
import 'package:calorie_tracker/ui/screens/add_flow.dart';
import 'package:calorie_tracker/ui/screens/leftover_flow.dart';
import 'package:calorie_tracker/ui/screens/meal_editor_screen.dart';
import 'package:calorie_tracker/ui/screens/usual_foods_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

String _daysAgo(int n) {
  final now = DateTime.now();
  return isoDate(DateTime(now.year, now.month, now.day - n));
}

String get _today => _daysAgo(0);

Finder _key(String key) => find.byKey(Key(key));

Meal _meal(int id, String date, String name, num kcal) => foodMeal(
    id: id,
    date: date,
    time: '12:05 AM',
    description: name,
    items: [foodItem(name, kcal)]);

const _foods = [
  'Oatmeal',
  'Latte',
  'Fried eggs',
  'Banana',
  'Beef noodles',
  'Green salad',
  'Yogurt',
  'Lentil soup',
  'Buttered toast',
  'Pizza',
  'Dumplings',
  'Burrito',
];

/// Usual foods, more than a screen of rows, and one meal of today.
FakeDao _log() {
  final dao = FakeDao();
  var id = 100;
  for (final food in _foods) {
    for (final back in [2, 4]) {
      dao.seed(_meal(id++, _daysAgo(back), food, 300));
    }
  }
  return dao
    ..seed(_meal(1, _today, 'Fried rice', 700))
    ..nextId = 500;
}

const _phones =
    TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

String _title(Meal meal) => meal.analysis['meal_description'] as String;

/// What the user logged in the test.
List<Meal> _new(FakeDao dao) =>
    [for (final m in dao.meals) if (m.id >= 500) m];

Future<void> _start(
  WidgetTester tester,
  FakeDao dao, {
  FakeExecutor? executor,
  FakeAnalyzer? analyzer,
  FakeSettings? settings,
  Stream<Uri>? links,
  Future<PhotoOutcome> Function(IntakePhoto photo)? processPhoto,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(CalorieTrackerApp(
      services: makeServices(
    dao: dao,
    settings: settings ?? (FakeSettings()..mealLogged = true),
    executor: executor,
    analyzer: analyzer,
    picker: FakePicker()
      ..photos = [
        for (var i = 0; i < 30; i++)
          IntakePhoto(Uint8List.fromList(List.filled(16, 3)), 'p$i', 'p$i.jpg',
              capturedAt: DateTime.now()),
      ],
    processPhoto: processPhoto,
    setupLinks: links,
    mealReveals: MealReveals(),
    usualFoods: await makeUsualFoods(dao,
        clock: DateTime.now, signal: mealsChangedSignal),
  )));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  await tester.pumpAndSettle();
}

/// Frames for [ms] milliseconds; pumpAndSettle would run a spinner forever.
Future<void> _frames(WidgetTester tester, int ms) async {
  for (var t = 0; t < ms; t += 20) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

// ─── The kept words, on a phone that can close the app ─────────────────

/// The files the app leaves on the phone.
class _Files implements LocalNoBackupStore {
  Map<String, Object?>? words;

  @override
  Future<Map<String, Object?>> read(String name, {int? version}) async =>
      {...?words};

  @override
  Future<bool> write(String name, Map<String, Object?> document,
      {required int version}) async {
    words = document;
    return true;
  }

  @override
  Future<bool> delete(String name) async {
    words = null;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A phone whose clock the test sets.
class _Phone {
  _Phone(this.tester);
  final WidgetTester tester;
  final dao = FakeDao();
  final files = _Files();
  var clock = DateTime(2026, 12, 20, 23, 4); // Sunday night

  /// The Log button of Today, or the + of the page of [day], then Describe.
  Future<void> describe({String? day}) async {
    final services = makeServices(
        dao: dao,
        describeDraft: DescribeDraft(files,
            meals: () async => dao.meals.length, clock: () => clock));
    await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    key: const Key('log'),
                    onPressed: () => openAddFlow(context, services,
                        day: day, now: () => clock),
                    child: const Text('+'))))));
    await _tap(tester, _key('log'));
    await _tap(tester, _key('addFromText'));
  }

  String get field =>
      tester.widget<TextField>(_key('addTextField')).controller!.text;

  Future<void> type(String words) async {
    await tester.enterText(_key('addTextField'), words);
    await tester.pump();
  }

  Future<void> _go(List<AppLifecycleState> states) async {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
  }

  Future<void> leave() => _go(const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]);

  Future<void> comeBack() => _go(const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);

  /// The user goes to another app, and the phone ends this one: no screen
  /// is told, and the files stay as they are.
  Future<void> leaveAndClose() async {
    await leave();
    final left = files.words;
    await comeBack();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    files.words = left;
  }

  /// Estimate, then the day the form opens on; Add saves it there.
  Future<String> estimateAndAdd() async {
    await _tap(tester, _key('addTextSend'));
    expect(find.byType(MealEditorScreen), findsOneWidget);
    await _tap(tester, _key('saveMealButton'));
    return dao.saved.last.date;
  }
}

// ─── A setup link while the AI is asked ────────────────────────────────

final _link = Uri.parse('bitewise://setup?server=https%3A%2F%2F10.0.0.7'
    '&key=k1234567890abcdef&backend=claude');

class _SlowExecutor extends FakeExecutor {
  final answer = Completer<void>();

  @override
  Future<DescribeOutcome> describeMeal(String text) async {
    await answer.future;
    return super.describeMeal(text);
  }
}

class _SlowAnalyzer extends FakeAnalyzer {
  final answer = Completer<void>();

  @override
  Future<Map<String, dynamic>?> leftoverIntent(
      Uint8List originalBytes, String originalCompact) async {
    await answer.future;
    return super.leftoverIntent(originalBytes, originalCompact);
  }
}

void main() {
  group('a double tap on a row of the Log sheet', () {
    for (final still in [false, true]) {
      final how = still ? ', animations turned off' : '';
      // At 440 ms the page is still sliding in, on both phones.
      for (final gap in [120, 300, if (!still) 440]) {
        /// Taps [row] twice, [gap] ms apart, on the same spot.
        Future<Offset> doubleTap(WidgetTester tester, String row) async {
          if (still) {
            tester.platformDispatcher.accessibilityFeaturesTestValue =
                const FakeAccessibilityFeatures(disableAnimations: true);
            addTearDown(tester
                .platformDispatcher.clearAccessibilityFeaturesTestValue);
          }
          await _tap(tester, _key('addMealFab'));
          final at = tester.getCenter(_key(row));
          await tester.tapAt(at);
          await _frames(tester, gap);
          await tester.tapAt(at);
          await _frames(tester, 1000);
          return at;
        }

        testWidgets('My usual foods, $gap ms$how: the list opens, nothing is '
            'logged; the next tap logs', (tester) async {
          final dao = _log();
          await _start(tester, dao);
          final at = await doubleTap(tester, 'addUsual');
          expect(find.byType(UsualFoodsScreen), findsOneWidget);
          expect(_new(dao), isEmpty);
          await tester.tapAt(at); // where a food is by now
          await tester.pumpAndSettle();
          expect(_foods, contains(_title(_new(dao).single)));
        }, variant: _phones);

        testWidgets('From recent photos, $gap ms$how: the photos open, none '
            'is sent; the next tap sends one', (tester) async {
          final sent = <String>[];
          await _start(tester, _log(), processPhoto: (photo) async {
            sent.add(photo.assetId);
            return const PhotoOutcome(PhotoOutcomeKind.skipped, 'not food');
          });
          final at = await doubleTap(tester, 'addFromPhotos');
          expect(find.byType(AddPhotoScreen), findsOneWidget);
          expect(sent, isEmpty);
          await tester.tapAt(at);
          await tester.pumpAndSettle();
          expect(sent, hasLength(1));
        }, variant: _phones);
      }
    }
  });

  group('words typed in Describe when the phone closes the app', () {
    const sunday = '2026-12-20';
    const monday = '2026-12-21';
    final morning = DateTime(2026, 12, 21, 7, 30);

    testWidgets('last night: back in the morning, and the form opens on last '
        "night's day", (tester) async {
      final phone = _Phone(tester);
      await phone.describe();
      await phone.type('dumplings, a beer');
      await phone.leaveAndClose();
      phone.clock = morning;
      await phone.describe();
      expect(phone.field, 'dumplings, a beer');
      // Left once more, they stay last night's.
      await phone.type('dumplings, two beers');
      await phone.leaveAndClose();
      await phone.describe();
      expect(phone.field, 'dumplings, two beers');
      expect(await phone.estimateAndAdd(), sunday);
    });

    testWidgets('last night, and the app is still there in the morning: the '
        'same', (tester) async {
      final phone = _Phone(tester);
      await phone.describe();
      await phone.type('dumplings, a beer');
      await phone.leave();
      phone.clock = morning;
      await phone.comeBack();
      expect(await phone.estimateAndAdd(), sunday);
    });

    testWidgets('on the page of a day: from Today the form opens on that day',
        (tester) async {
      final phone = _Phone(tester)..clock = morning;
      await phone.describe(day: '2026-12-18');
      await phone.type('half a roast duck');
      await phone.leaveAndClose();
      await phone.describe();
      expect(phone.field, 'half a roast duck');
      expect(await phone.estimateAndAdd(), '2026-12-18');
    });

    testWidgets("on Today: the page of another day does not take them, and "
        'they are still there for their own', (tester) async {
      final phone = _Phone(tester)..clock = morning;
      await phone.describe();
      await phone.type('oatmeal');
      await phone.leaveAndClose();
      await phone.describe(day: sunday);
      expect(phone.field, '');
      // Neither a look at another app nor Back throws them away.
      await phone.leave();
      await phone.comeBack();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AddTextScreen), findsNothing);
      await phone.describe(day: monday);
      expect(phone.field, 'oatmeal', reason: "Monday's own page");
      expect(await phone.estimateAndAdd(), monday);
    });

    testWidgets("other words on another day's page take their place",
        (tester) async {
      final phone = _Phone(tester)..clock = morning;
      await phone.describe();
      await phone.type('oatmeal');
      await phone.leaveAndClose();
      await phone.describe(day: sunday);
      await phone.type('pizza');
      await phone.leaveAndClose();
      await phone.describe();
      expect(phone.field, 'pizza');
      expect(await phone.estimateAndAdd(), sunday);
    });

    for (final (how, replace) in [
      ('deleted', (_Phone phone) async {
        await phone.type('');
        await phone.type('oatmeal');
      }),
      ('typed over', (_Phone phone) async {
        final field =
            phone.tester.widget<TextField>(_key('addTextField')).controller!;
        field.selection =
            TextSelection(baseOffset: 0, extentOffset: field.text.length);
        await phone.type('oatmeal');
      }),
    ]) {
      testWidgets("last night's, $how in the morning: what is typed instead "
          "is this morning's", (tester) async {
        final phone = _Phone(tester);
        await phone.describe();
        await phone.type('dumplings, a beer');
        await phone.leaveAndClose();
        phone.clock = morning;
        await phone.describe();
        expect(phone.field, 'dumplings, a beer');
        await replace(phone);
        await phone.leaveAndClose();
        expect(phone.files.words!['text'], 'oatmeal');
        await phone.describe();
        expect(phone.field, 'oatmeal');
        expect(await phone.estimateAndAdd(), monday);
      });
    }

    testWidgets('kept by an earlier version, with no day: put back on any '
        "page, for that page's day", (tester) async {
      for (final day in [null, monday, sunday]) {
        final phone = _Phone(tester)
          ..clock = morning
          ..files.words = {
            'text': 'half a roast duck',
            'at': morning.toUtc().toIso8601String(),
            'meals': 0,
          };
        await phone.describe(day: day);
        expect(phone.field, 'half a roast duck');
        expect(await phone.estimateAndAdd(), day ?? monday);
      }
    });
  });

  group('a setup link while the AI is asked: its question waits for an '
      'answer, and the screen of the meal closes', () {
    late StreamController<Uri> links;
    setUp(() => links = StreamController<Uri>.broadcast());
    tearDown(() => links.close());

    Future<void> answerTheLink(WidgetTester tester, FakeSettings settings) async {
      expect(_key('setupLinkConfirm').hitTestable(), findsOneWidget,
          reason: 'the question is on the screen, not answered for the user');
      await tester.tap(_key('setupLinkConfirm'));
      await tester.pumpAndSettle();
      expect(settings.serverBaseUrl, 'https://10.0.0.7');
    }

    testWidgets('Describe a meal', (tester) async {
      final dao = _log();
      final executor = _SlowExecutor();
      final settings = FakeSettings()..mealLogged = true;
      await _start(tester, dao,
          executor: executor, settings: settings, links: links.stream);
      await _tap(tester, _key('addMealFab'));
      await _tap(tester, _key('addFromText'));
      await tester.enterText(_key('addTextField'), 'beef noodle soup');
      await tester.tap(_key('addTextSend'));
      await tester.pump();
      links.add(_link);
      await _frames(tester, 600);
      expect(_key('setupLinkConfirm'), findsOneWidget);
      executor.answer.complete();
      await tester.pumpAndSettle();
      await _tap(tester, _key('saveMealButton'));
      expect(_title(_new(dao).single), 'Beef noodle soup');
      expect(find.byType(AddTextScreen, skipOffstage: false), findsNothing);
      await answerTheLink(tester, settings);
    });

    testWidgets('Log leftovers', (tester) async {
      final dao = _log();
      final analyzer = _SlowAnalyzer()
        ..nextLeftover = {
          'same_meal': true,
          'confidence': 0.9,
          'leftover_fraction': 0.5,
          'items': const <Object>[],
          'note': '',
        };
      final settings = FakeSettings()..mealLogged = true;
      await _start(tester, dao,
          analyzer: analyzer, settings: settings, links: links.stream);
      await _tap(tester, _key('addMealFab'));
      await _tap(tester, _key('addLeftover'));
      await _tap(tester, _key('leftoverMeal-1'));
      await tester.tap(_key('leftoverPhoto-p0'));
      await _frames(tester, 200);
      links.add(_link);
      await _frames(tester, 600);
      expect(_key('setupLinkConfirm'), findsOneWidget);
      analyzer.answer.complete();
      await tester.pumpAndSettle();
      await tester.tap(_key('leftoverConfirm'));
      await tester.pumpAndSettle();
      expect(dao.meals.singleWhere((m) => m.id == 1).analysis['total_calories'],
          350);
      expect(find.byType(LeftoverScreen, skipOffstage: false), findsNothing);
      await answerTheLink(tester, settings);
    });
  });
}
