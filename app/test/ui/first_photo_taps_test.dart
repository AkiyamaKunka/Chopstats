/// From the first start to the first meal logged from a photo: every tap the
/// app asks for on the way, counted. A screen that only passes the user on
/// makes the number grow, and the test fail.
///
/// Not counted: what the user does in the browser, where the key is made, and
/// iOS's own questions (photo access, Paste).
library;

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/services/analyzer/api_key_chars.dart';
import 'package:calorie_tracker/ui/app.dart';
import 'package:calorie_tracker/ui/format.dart' show isoDate;
import 'package:calorie_tracker/ui/photo_pipeline.dart';
import 'package:calorie_tracker/ui/screens/settings/api_key_page.dart';
import 'package:calorie_tracker/ui/screens/settings/provider_page.dart';
import 'package:calorie_tracker/ui/screens/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// Made up.
const _key = 'AIzaSyD-EXAMPLE0123456789abcdefghijklmn';

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');

void main() {
  late FakeSettings settings;
  late FakeDao dao;
  late List<String> opened;
  late List<IntakePhoto> sent;

  /// A new phone: no key, nobody allowed to get anything, two photos taken.
  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    opened = [];
    sent = [];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_launcher, (call) async {
      if (call.method == 'launch') {
        opened.add((call.arguments as Map)['url'] as String);
      }
      return true;
    });
    messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? <String, Object?>{'text': _key}
            : null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(_launcher, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    settings = FakeSettings(apiKey: '', keys: {})..aiConsent = {};
    dao = FakeDao();
    final services = makeServices(
        settings: settings,
        dao: dao,
        picker: FakePicker()
          ..photos = [
            for (var i = 0; i < 2; i++)
              IntakePhoto(Uint8List.fromList(List.filled(16, 3 + i)), 'a$i',
                  'a$i.jpg', capturedAt: DateTime.now()),
          ],
        processPhoto: (photo) async {
          sent.add(photo);
          final meal = foodMeal(
              id: 7,
              date: isoDate(DateTime.now()),
              items: [foodItem('Ramen', 600)]);
          dao.seed(meal);
          return PhotoOutcome(PhotoOutcomeKind.saved, 'Meal logged',
              mealId: 7, mealDate: meal.date, mealName: 'Ramen', kcal: '600');
        });
    await tester.pumpWidget(CalorieTrackerApp(services: services));
    await tester.pumpAndSettle();
  }

  testWidgets('eight taps from the first start to the first photo logged',
      (tester) async {
    await start(tester);
    var taps = 0;
    Future<void> tap(String key) async {
      final what = find.byKey(Key(key));
      expect(what.hitTestable(), findsOneWidget,
          reason: '$key is in reach, without scrolling');
      taps++;
      await tester.tap(what);
      await tester.pumpAndSettle();
    }

    await tap('firstRunCard');
    expect(find.byType(ApiKeyProviderPage), findsOneWidget);
    await tap('apiKeyGet');
    expect(opened, [apiKeyPages['gemini']]);
    await tap('apiKeyPaste');
    expect(settings.apiKey, _key);
    await tap('apiKeyDone');
    expect(find.byType(TodayScreen), findsOneWidget,
        reason: 'where a meal is logged');
    await tap('addMealFab');
    await tap('addFromPhotos');
    await tap('recentPhoto0');
    expect(sent, isEmpty, reason: 'nobody was asked yet');
    await tap('aiConsentAllow');
    expect(sent, hasLength(1));
    expect(dao.meals, hasLength(1));
    expect(taps, 8);
  });

  testWidgets('leaving the key page without a key that works goes back to '
      'Settings', (tester) async {
    await start(tester);
    await tester.tap(find.byKey(const Key('firstRunCard')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('firstRunCard')).hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('addMealFab')), findsNothing);
  });

  testWidgets('the card goes to AI Provider for who has chosen a server of '
      'their own', (tester) async {
    await start(tester);
    settings.provider = 'server';
    await tester.tap(find.byKey(const Key('firstRunCard')));
    await tester.pumpAndSettle();
    expect(find.byType(ProviderSettingsPage), findsOneWidget);
  });
}
