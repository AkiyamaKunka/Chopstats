/// Whether an AI service is set up, and the way to set one up from the
/// place where it is missed: the picked photo's dialog and Today with no
/// meal yet. Settings has its own way in (the setup card, the AI Provider
/// row).
library;

import 'package:flutter/material.dart';

import '../core/mainland_edition.dart';
import '../core/outcome_kind.dart';
import '../services/analyzer/api_key_chars.dart'
    show isApiKeyUnsendableMessage;
import 'outcome_text.dart' show isUnusableServerAddress;
import 'photo_pipeline.dart' show PhotoOutcome, PhotoOutcomeKind;
import 'screens/settings/api_key_page.dart';
import 'screens/settings/profile_page.dart' show ProfileSettingsPage;
import 'screens/settings/provider_page.dart' show ProviderSettingsPage;
import 'screens/settings/restaurant_section.dart'
    show promptIfRestaurantRecipientChanged, restaurantLookupSupport;
import 'screens/settings/subscription_page.dart';
import 'services.dart';

/// Whether the chosen connection has what it needs to be asked at all: a
/// key and, for the user's own server, an address. Nothing about whether it
/// answers. A quota pause is a service that is set up, so this is not
/// [SettingsStore.canAnalyze].
bool aiSetUp(SettingsStore s) =>
    s.apiKey.trim().isNotEmpty &&
    (s.provider != 'server' || s.serverBaseUrl.trim().isNotEmpty);

/// Whether the chosen connection is an AI company with no key. Nothing is in
/// use then, and a new install starts with a company nobody picked: Settings
/// and AI Provider say "Not set" instead of its name. The user's own server
/// is chosen only by the user, and shows as chosen without a key too.
bool aiKeyMissing(SettingsStore s) =>
    s.provider != 'server' && s.apiKey.trim().isEmpty;

/// Opens the page where the missing part goes, "Your own server" when that
/// is the chosen connection and else the API Key page (always in the
/// mainland edition, which has no such server), and returns once the user is
/// back. The restaurant assist's question for a new recipient comes
/// on the way back, as it does after AI Provider in Settings; the AI
/// consent is the caller's, before it sends anything.
Future<void> openAiSetup(BuildContext context, UiServices services) {
  final settings = services.settings;
  final ownServer = settings.provider == 'server' && !mainlandEdition;
  return _openAndAsk(
      context,
      services,
      ownServer
          ? SubscriptionProviderPage(
              settings: settings,
              startClaudeAuth: services.startClaudeAuth,
              completeClaudeAuth: services.completeClaudeAuth,
              serverLoginState: services.serverLoginState)
          : ApiKeyProviderPage(settings: settings, analyzer: services.analyzer));
}

/// Opens AI Provider, the page behind Settings' row of that name, where a
/// service that stopped answering is put right (its key, its model, Test
/// This Provider), and returns once the user is back.
Future<void> openAiProvider(BuildContext context, UiServices services) =>
    _openAndAsk(
        context,
        services,
        ProviderSettingsPage(
            settings: services.settings,
            analyzer: services.analyzer,
            startClaudeAuth: services.startClaudeAuth,
            completeClaudeAuth: services.completeClaudeAuth,
            serverLoginState: services.serverLoginState,
            dao: services.dao,
            restaurantAssist: services.restaurantAssist));

/// Opens the dietary profile, the page behind Settings' row of that name.
Future<void> openDietaryProfile(BuildContext context, UiServices services) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ProfileSettingsPage(settings: services.settings)));

/// Where the failure of a photo is put right, when that is in the AI's
/// settings and not in trying again.
enum AiFix {
  /// Nothing is set up yet: [openAiSetup].
  setUp,

  /// The key or the server's address was refused or cannot be used:
  /// [openAiSetup].
  connection,

  /// The key is right, but the service does not answer with it: its account,
  /// its model, its region. AI Provider has the other services and models
  /// ([openAiProvider]).
  provider,
}

/// The [AiFix] of a photo that came to [outcome]; null when it has none.
AiFix? aiFixFor(PhotoOutcome outcome) {
  if (outcome.kind != PhotoOutcomeKind.failed) return null;
  if (isApiKeyUnsendableMessage(outcome.message)) return AiFix.connection;
  return switch (outcome.errorKind) {
    AnalysisErrorKind.noApiKey => AiFix.setUp,
    AnalysisErrorKind.noServerKey => isUnusableServerAddress(outcome.message)
        ? AiFix.connection
        : AiFix.setUp,
    AnalysisErrorKind.rejectedKey => AiFix.connection,
    AnalysisErrorKind.billing ||
    AnalysisErrorKind.accountBlocked ||
    AnalysisErrorKind.badModel ||
    AnalysisErrorKind.modelRefused ||
    AnalysisErrorKind.serverNotReady =>
      AiFix.provider,
    // The mainland edition has one service, so none to change to.
    AnalysisErrorKind.regionBlocked => mainlandEdition ? null : AiFix.provider,
    _ => null,
  };
}

/// Opens the page of [fix], and returns once the user is back.
Future<void> openAiFix(
        BuildContext context, UiServices services, AiFix fix) =>
    fix == AiFix.provider
        ? openAiProvider(context, services)
        : openAiSetup(context, services);

/// Whether a photo that came to [outcome], for want of a key or a server, can
/// be sent by now: what was missing has been added since.
bool aiSetUpSince(SettingsStore settings, PhotoOutcome outcome) =>
    aiFixFor(outcome) == AiFix.setUp && aiSetUp(settings);

Future<void> _openAndAsk(
    BuildContext context, UiServices services, Widget child) async {
  final settings = services.settings;
  final assist = services.restaurantAssist;
  final stampBefore =
      assist == null ? null : restaurantLookupSupport(assist).recipientStamp;
  final page = MaterialPageRoute<void>(builder: (_) => child);
  await Navigator.of(context).push(page);
  // The page saves what was typed last (a server address, a custom model)
  // as it closes, a moment after Back: wait until it is gone, or the caller
  // goes on without it.
  await page.completed;
  if (assist == null || stampBefore == null || !context.mounted) return;
  await promptIfRestaurantRecipientChanged(context,
      settings: settings, controls: assist, stampBefore: stampBefore);
}
