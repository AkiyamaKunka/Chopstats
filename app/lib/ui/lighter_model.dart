/// The way on while Gemini's free daily limit is reached: its lighter model.
///
/// Google counts the requests of each model on its own (the limit's name in
/// its refusal ends in PerProjectPerModel), so requests with that one get
/// through at once, and another model ends the pause (AppSettings.setModel).
/// The offer stands where the user meets the pause: on the AI Provider page,
/// in the answer to a picked photo and the bar under the photos, and on
/// Today's rows of waiting photos and
/// of a described meal. Only a tap changes the model.
library;

import 'package:flutter/material.dart';

import '../core/mainland_edition.dart';
import '../core/outcome_kind.dart';
import 'l10n.dart';
import 'outcome_text.dart' show dayTimeLabel;
import 'photo_pipeline.dart' show PhotoOutcome, PhotoOutcomeKind;
import 'services.dart' show SettingsStore;
import 'widgets/message_bar.dart';

const String lighterGeminiModel = 'gemini-3.5-flash-lite';

/// The model to offer while the daily limit of the one in use holds every
/// request up. Null when there is none: nothing is held up, another service
/// is in use, or it is the lighter model's own limit.
String? lighterModelFor(SettingsStore settings) =>
    settings.isQuotaPaused &&
            settings.provider == 'gemini' &&
            !mainlandEdition &&
            settings.model.trim() != lighterGeminiModel
        ? lighterGeminiModel
        : null;

/// [lighterModelFor] for a photo picked by hand that came back with
/// [outcome]: null unless the limit is what kept it from being sent.
String? lighterModelForPicked(SettingsStore settings, PhotoOutcome outcome) =>
    outcome.kind == PhotoOutcomeKind.failed &&
            outcome.errorKind == AnalysisErrorKind.quotaPaused &&
            settings.quotaPauseUntil != null
        ? lighterModelFor(settings)
        : null;

/// What such a photo came to, with [lighter] as the way on.
String lighterModelPickedText(
        AppLocalizations l, SettingsStore settings, String lighter) =>
    l.outcomeQuotaPausedLighterMsg(settings.model,
        dayTimeLabel(l, settings.quotaPauseUntil!.toLocal()), lighter);

/// The user's tap: [model], the one offered, is in use from now on. The
/// message says so, and where the choice is.
///
/// Nothing changes when the offer no longer stands ([lighterModelFor]): the
/// pause is over, or another service is in use by now, whose model this is
/// not.
Future<void> useLighterModel(
    BuildContext context, SettingsStore settings, String model) async {
  if (lighterModelFor(settings) != model) return;
  final messenger = ScaffoldMessenger.of(context);
  final said = messageBar(context.l10n.lighterModelInUse(model));
  await settings.update(model: model);
  messenger.showSnackBar(said);
}
