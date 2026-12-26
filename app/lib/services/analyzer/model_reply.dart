/// What a model's reply means, read one way by GeminiAnalyzer and
/// _HttpVisionAnalyzer (OpenAI, Anthropic, the user's own server and the
/// OpenAI-compatible providers). Each analyzer keeps its own transport,
/// retries and quota handling; once a reply has arrived, these rules turn
/// it into the outcome, so a rule changed here changes for all ten
/// providers' photos and text intents. Leftovers are the exception: the
/// user's own server parses the model's leftover reply itself, and
/// ServerAnalyzer.leftoverOutcome takes its `leftover` object as sent, so
/// leftoverFromReply covers the other nine and a change to it does not
/// reach the server (model_reply_test runs the server's leftover against
/// the same table).
///
/// core/outcome_kind.dart classifies the English lines below by substring
/// (badResponse, badPhoto) to say them in the app's language: a reworded
/// line falls out of that and shows in English. model_reply_test pins each
/// line word for word, with its kind, for every provider.
library;

import 'dart:typed_data';

import '../../core/coerce.dart';
import '../../core/contracts.dart';
import 'platform_decode.dart' show looksLikeJpeg;

/// The outcome for a photo that no decoder could read and that may not go
/// out unprocessed either: nothing was sent. [sw] is the analysis's
/// stopwatch, read as the outcome is built.
AnalysisOutcome undecodablePhotoOutcome(
        Uint8List originalBytes, Stopwatch sw) =>
    AnalysisOutcome(
        error: looksLikeJpeg(originalBytes)
            ? 'Could not process this photo (decode failed and it is '
                'too large to send unprocessed).'
            : 'Could not process this photo (decode failed and it is '
                'not a JPEG).',
        wall: sw.elapsed);

/// Whether [text], a model's reply or as much of one as arrived, is JSON the
/// functions below can read.
bool replyIsReadable(Object? text) {
  if (text is! String) return false;
  try {
    parseAiJson(text);
    return true;
  } on FormatException {
    return false;
  }
}

/// A photo's outcome from the model's reply [text]: the analysis when the
/// reply is a JSON object whose is_food coerces, else a failure that is
/// never retried. [sw] is the analysis's stopwatch, read as the outcome
/// is built.
AnalysisOutcome photoOutcomeFromReply(String text, Stopwatch sw) {
  // Spec §3.3/§3.4: a JSON parse failure is parse_error — never retried.
  dynamic parsed;
  try {
    parsed = parseAiJson(text);
  } on FormatException {
    return AnalysisOutcome(
        error: "Couldn't understand the AI response.", wall: sw.elapsed);
  }
  // One answer in a list of its own is that answer.
  if (parsed is List && parsed.length == 1) parsed = parsed.single;
  if (parsed is! Map) {
    return AnalysisOutcome(
        error: 'The AI returned an unusable analysis.', wall: sw.elapsed);
  }
  final analysis = Map<String, dynamic>.from(parsed);
  // coerceIsFood gate (task contract): the ONLY mutation applied here —
  // totals/items stay raw; safeNumber/safeFoodItems are the consumers'
  // job (spec §3.5 parity).
  final isFood = coerceIsFood(analysis);
  if (isFood == null) {
    return AnalysisOutcome(
        error: 'The AI returned an unusable analysis.', wall: sw.elapsed);
  }
  analysis['is_food'] = isFood;
  // Food, but nothing of it: no name, no foods and no calories. Saved, it was
  // a nameless meal of "~? kcal", and the photo counted as done.
  if (isFood &&
      analysis['leftover_of'] == null &&
      storedMealName(analysis) == null &&
      analysis['total_calories'] == null &&
      safeFoodItems(analysis).isEmpty) {
    return AnalysisOutcome(
        error: 'The AI returned an unusable analysis.', wall: sw.elapsed);
  }
  return AnalysisOutcome(analysis: analysis, isFood: isFood, wall: sw.elapsed);
}

/// A text intent's outcome from the model's reply [text]: the JSON object,
/// a bare JSON array as {'actions': [...]}, or notJson for prose and bare
/// values.
TextIntentOutcome textIntentOutcomeFromReply(String text) {
  dynamic parsed;
  try {
    parsed = parseAiJson(text);
  } on FormatException {
    return const TextIntentOutcome(null, notJson: true); // prose
  }
  if (parsed is Map) {
    return TextIntentOutcome(Map<String, dynamic>.from(parsed));
  }
  // Spec §4.1: real models emit bare JSON arrays despite the prompt. The
  // Map-typed seam carries them as {'actions': [...]}: the NL normalizer
  // treats a map with no recognized single intent and a non-empty actions
  // list exactly like a bare array.
  if (parsed is List) return TextIntentOutcome({'actions': parsed});
  // Scalar JSON: an unusable response.
  return const TextIntentOutcome(null, notJson: true);
}

/// A leftover estimate from the model's reply [text]: the JSON object as
/// it came (the pure applyLeftover layer owns every clamp), or null. Not
/// the own server's: ServerAnalyzer.leftoverOutcome reads its own reply.
Map<String, dynamic>? leftoverFromReply(String text) {
  dynamic parsed;
  try {
    parsed = parseAiJson(text);
  } on FormatException {
    return null;
  }
  return parsed is Map ? Map<String, dynamic>.from(parsed) : null;
}
