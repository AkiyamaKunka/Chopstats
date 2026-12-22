// Shared harness for the lookup-client tests: fixture loading, a scripted
// MockClient that records every request, a standard request, and what the
// app decides for a client's answer.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:calorie_tracker/core/contracts.dart';
import 'package:calorie_tracker/core/restaurant_assist_logic.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_client.dart';
import 'package:calorie_tracker/services/assist/clients/lookup_contract_adapter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Directory _appRoot() {
  var dir = Directory.current;
  while (!File('${dir.path}/pubspec.yaml').existsSync()) {
    dir = dir.parent;
  }
  return dir;
}

/// A fixture's raw text (test/assist/clients/fixtures/[name]).
String fixtureText(String name) =>
    File('${_appRoot().path}/test/assist/clients/fixtures/$name')
        .readAsStringSync();

Map<String, dynamic> fixture(String name) =>
    jsonDecode(fixtureText(name)) as Map<String, dynamic>;

/// One scripted answer.
typedef Reply = FutureOr<http.Response> Function(http.Request req);

http.Response json200(Map<String, dynamic> body) => http.Response(
    jsonEncode(body), 200,
    headers: {'content-type': 'application/json; charset=utf-8'});

http.Response fixture200(String name) => http.Response(fixtureText(name), 200,
    headers: {'content-type': 'application/json; charset=utf-8'});

/// Serves [replies] in order (the last one repeats) and records requests.
class ScriptedClient {
  ScriptedClient(this.replies);
  final List<Reply> replies;
  final List<http.Request> requests = [];

  late final http.Client client = MockClient((req) async {
    requests.add(req);
    final i = requests.length - 1;
    final r = replies[i < replies.length ? i : replies.length - 1];
    return r(req);
  });

  List<Map<String, dynamic>> get bodies => [
        for (final r in requests) jsonDecode(r.body) as Map<String, dynamic>
      ];
}

/// The standard lookup: one Big Mac, item brand printed on the box, and
/// McDonald's from our chain table — composed by lane B's composer, as
/// every request is.
final LookupRequest bigMacRequest = LookupRequest.compose({
  'items': [
    {'name': 'Big Mac', 'qty': 1, 'unit': 'sandwich', 'brand': "McDonald's"}
  ],
  'chains': ['mcdonalds'],
});

/// A one-item request with nothing else in it.
LookupRequest itemRequest(String name, {String? country}) =>
    LookupRequest.compose({
      'items': [
        {'name': name}
      ],
      'country': ?country,
    });

const List<String> mcdDomains = ['mcdonalds.com'];

/// The meal [bigMacRequest] asks about: a Big Mac in its printed box,
/// 540 kcal by the photo model.
Map<String, dynamic> bigMacMeal() => {
      'is_food': true,
      'food_items': [
        {
          'name': 'Big Mac',
          'estimated_calories': 540,
          'protein_g': 24,
          'carbs_g': 44,
          'fat_g': 30,
          'brand': "McDonald's",
          'qty': 1,
          'unit': 'sandwich',
        }
      ],
      'total_calories': 540,
      'total_protein_g': 24,
      'total_carbs_g': 44,
      'total_fat_g': 30,
      'meal_description': "A Big Mac in its McDonald's box",
      'estimate_confidence': 'low',
      'restaurant_context': 'restaurant',
      'portion_state': 'whole',
      'order_merchant': '',
    };

/// The only match of [r], and that match's only size, as the model sent
/// them.
Map onlyMatch(LookupResult r) => (r.json['matches'] as List).single as Map;
Map onlyOption(LookupResult r) =>
    (onlyMatch(r)['options'] as List).single as Map;

/// What the app does with a client's answer: [o] goes into decideAssist as
/// is (LookupOutcome.toAssistLookup), for a meal logged at 12:30 and
/// decided at 14:00 the same day. Nothing about the meal stands in the
/// way, so the answer's source and numbers alone decide.
AssistDecision decide(LookupOutcome o,
    {LookupRequest? request, Map<String, dynamic>? analysis}) {
  final asked = request ?? bigMacRequest;
  return decideAssist(
    Meal(
      id: 7,
      date: '2026-10-23',
      time: '12:30 PM',
      timestamp: '2026-10-23T12:30:00',
      source: MealSource.appWatch,
      analysis: analysis ?? bigMacMeal(),
    ),
    o.toAssistLookup()!,
    AssistContext(
      now: DateTime(2026, 10, 23, 14, 0),
      trigger: AssistTrigger.autoLowConfidence,
      country: 'US',
      requestChainKeys: asked.chainKeys,
      requestItems: asked.items,
    ),
  );
}

/// The `<data>…</data>` JSON at the end of a prompt (the instructions
/// mention the tags too, so the LAST pair is the data).
Map<String, dynamic> dataBlock(String prompt) {
  final s = prompt.lastIndexOf('<data>');
  final e = prompt.lastIndexOf('</data>');
  return jsonDecode(prompt.substring(s + 6, e)) as Map<String, dynamic>;
}
