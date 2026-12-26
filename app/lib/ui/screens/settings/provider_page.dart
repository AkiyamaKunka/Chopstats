/// The AI Provider chooser (user-designed IA, 2026-08-02 v2): TWO
/// connection types, each on its OWN page —
///
///   API Key · pay per photo        → ApiKeyProviderPage
///   Your own server                → SubscriptionProviderPage
///
/// The second type is worded neutrally — "Your own server", a server icon,
/// "Claude (server)" — with no plan or price talk (owner decision
/// R-F5, 2026-10-29); what it does is unchanged.
///
/// This page shows which type is active (checkmark + the concrete choice
/// as the row value) and hosts the one Test action; everything else lives
/// one level down. Shared constants for both pages live here. The mainland
/// edition (core/mainland_edition.dart) has the first type only.
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../../core/app_channel.dart'
    show appChannel, photoLibraryInBuild;
import '../../../core/cjk_spacing.dart' show joinCjkSpaces;
import '../../../core/contracts.dart';
import '../../../core/mainland_edition.dart';
import '../../ai_consent.dart';
import '../../ai_setup.dart' show aiKeyMissing;
import '../../diagnostics.dart';
import '../../format.dart' show isoDate, phoneUses24HourClockIn;
import '../../restaurant_assist_controls.dart';
import '../../services.dart' show SettingsStore;
import '../../l10n.dart';
import '../../lighter_model.dart';
import '../../outcome_text.dart' show dayTimeLabel;
import '../../provider_names.dart';
import '../../theme/tokens.dart';
import '../../widgets/grouped.dart';
import '../diagnostics_screen.dart';
import 'api_key_page.dart';
import 'subscription_page.dart';

export '../../provider_names.dart';

/// Sentinel value for the model picker's "type it yourself" row.
const String kCustomModelSentinel = '__custom__';

/// Stands for the localized "free" mark inside a [kKnownModels] label:
/// 'FREE' in English, 'FREE 免费' in Chinese (owner decision R-F11,
/// 2026-10-29: no Chinese text in the English UI). See [modelChoiceLabel].
const String kFreeMarkToken = '{free}';

/// Between a model's name and its notes in a [kKnownModels] label.
const String _noteDash = ' — ';

/// A [kKnownModels] label as the model picker's open list shows it: the
/// name, then its notes in the app's language.
String modelChoiceLabel(AppLocalizations l, String label) {
  final name = modelChoiceName(label);
  if (name == label) return label;
  final notes = label.substring(name.length + _noteDash.length).split(', ');
  final comma = l.localeName.startsWith('zh') ? '，' : ', ';
  return name +
      _noteDash +
      [
        for (final note in notes)
          note == kFreeMarkToken
              ? l.modelFreeMark
              : l.modelNote(note.replaceAll(RegExp('[^A-Za-z0-9]'), '_'), note),
      ].join(comma);
}

/// A [kKnownModels] label without its notes: what the closed picker shows.
/// With them, its one line cut the name of the model in use.
String modelChoiceName(String label) => label.split(_noteDash).first;

/// Curated vision-capable models per provider (each vendor's models page as
/// of December 2026), with the tradeoff IN the label — users pick, they
/// don't memorize vendor id strings like doubao-seed-2-0-mini-260428. The
/// Custom row reveals a text field so a model a vendor ships NEXT month
/// never bricks the app.
const Map<String, List<(String, String)>> kKnownModels = {
  // Google has no free requests for the pro model.
  'gemini': [
    ('gemini-3.8-flash', 'gemini-3.8-flash — fast, free-tier default'),
    ('gemini-3.5-flash-lite', 'gemini-3.5-flash-lite — cheapest, free tier'),
    ('gemini-3.1-pro-preview', 'gemini-3.1-pro-preview — strongest, paid'),
  ],
  'openai': [
    ('gpt-6-luna', 'gpt-6-luna — cheap, default'),
    ('gpt-6.2-sol', 'gpt-6.2-sol — stronger, pricier'),
    ('gpt-6.3-astra', 'gpt-6.3-astra — flagship, priciest'),
  ],
  'anthropic': [
    ('claude-sonnet-5-5', 'claude-sonnet-5-5 — default'),
    ('claude-haiku-5-5', 'claude-haiku-5-5 — fastest, cheapest'),
    ('claude-opus-5-5', 'claude-opus-5-5 — strongest, priciest'),
  ],
  'xai': [
    ('grok-4.7', 'grok-4.7 — default'),
    ('grok-4.6', 'grok-4.6 — previous release'),
  ],
  // OpenRouter: `~…-latest` aliases follow each vendor's newest model, so
  // this list does not go stale the way pinned IDs do.
  'openrouter': [
    ('~google/gemini-flash-latest', 'Gemini Flash (latest) — default'),
    ('~openai/gpt-luna-latest', 'GPT Luna (latest) — cheap'),
    ('~anthropic/claude-sonnet-latest', 'Claude Sonnet (latest)'),
    ('~x-ai/grok-latest', 'Grok (latest)'),
    ('~deepseek/deepseek-flash-latest', 'DeepSeek Flash (latest) — cheapest'),
    ('~z-ai/glm-flash-latest', 'GLM Flash (latest)'),
    ('qwen/qwen3.8-flash', 'Qwen 3.8 Flash'),
    ('~moonshotai/kimi-latest', 'Kimi (latest)'),
    ('meta-llama/llama-4-maverick', 'Llama 4 Maverick'),
    ('mistralai/mistral-small-2603', 'Mistral Small'),
    ('google/gemma-4-31b-it:free', 'Gemma 4 31B — {free}'),
  ],
  // Only deepseek-flash accepts photos; deepseek-v4-pro is text-only.
  'deepseek': [
    ('deepseek-flash', 'deepseek-flash — V4.1, default'),
  ],
  'qwen': [
    ('qwen3.8-flash', 'qwen3.8-flash — cheap, default'),
    ('qwen3.7-plus', 'qwen3.7-plus — stronger, pricier'),
  ],
  'doubao': [
    ('doubao-seed-2-0-mini-260428', 'seed-2.0 mini — cheapest, default'),
    ('doubao-seed-2-0-lite-260428', 'seed-2.0 lite — mid tier'),
    ('doubao-seed-2-2-turbo-261215', 'seed-2.2 turbo — stronger'),
    ('doubao-seed-2-1-pro-260915', 'seed-2.1 pro — strongest'),
  ],
  'glm': [
    ('glm-4.6v-flash', 'glm-4.6v-flash — {free}, default'),
    ('glm-5.3-flash', 'glm-5.3-flash — stronger, paid'),
    ('glm-5.4', 'glm-5.4 — strongest, priciest'),
    ('glm-4.6v', 'glm-4.6v — previous release'),
  ],
};

/// The provider's default model as the UI names it: the FIRST curated
/// entry. Pinned equal to the AppSettings defaults by a test, so the
/// screens stay free of module imports and the two cannot drift.
String defaultModelFor(String provider) =>
    (kKnownModels[provider] ?? kKnownModels['gemini']!).first.$1;

bool isCuratedModel(String provider, String model) =>
    (kKnownModels[provider] ?? const []).any((m) => m.$1 == model);

/// The two CONNECTION TYPES: an API key is pay-per-photo with the key on
/// this phone; an Agent/Coding plan is a flat-rate subscription the
/// user's own server signs into. The note carries the one deciding fact.
/// The third element is a NOTE TAG resolved by [noteLabel] — the row value
/// is localized (the hardcoded English/hybrid notes ellipsised in the
/// Chinese UI, loop find 2026-10-07).
/// The mainland names carry the CJK brand but NOT the vendor prefix
/// (same names as [providerLabel]): 'Alibaba Qwen 通义千问' and friends
/// were 180–191 px beside a ~117 px English note and ellipsised in the
/// English UI at the default text size (loop find 2026-10-07, round 3);
/// the key footer still names the vendor console. Pinned at 375/390 pt
/// with the iPhone's own font by test/ui/row_fit_layout_test.dart.
const List<(String, String, String)> kApiKeyChoices = [
  ('gemini', 'Google Gemini', 'freeVpn'),
  ('openai', 'OpenAI', 'vpn'),
  ('anthropic', 'Anthropic Claude', 'vpn'),
  ('xai', 'xAI Grok', 'vpn'),
  ('openrouter', 'OpenRouter', 'many'),
  ('deepseek', 'DeepSeek 深度求索', 'direct'),
  ('qwen', 'Qwen 通义千问', 'direct'),
  ('doubao', 'Doubao 豆包', 'direct'),
  ('glm', 'GLM 智谱', 'freeDirect'),
];

/// Localized text for a [kApiKeyChoices] / [kPlanChoices] note tag; null
/// (no row value) where the language has no note. English has no
/// reachability notes: 'VPN in China' / 'direct in China' are empty there
/// (owner decision R-F11, 2026-10-29); Chinese keeps them.
String? noteLabel(AppLocalizations l, String tag) {
  final note = switch (tag) {
    'vpn' => l.noteVpn,
    'freeVpn' => l.noteFreeTierVpn,
    'direct' => l.noteDirect,
    'freeDirect' => l.noteFreeDirect,
    'many' => l.noteManyModels,
    'claude' => l.planClaudeNote,
    'glm' => l.planGlmNote,
    'doubao' => l.planDoubaoNote,
    _ => tag,
  };
  return note.isEmpty ? null : note;
}

/// (backend id, name, note) — all three ride the user's server. Notes
/// name the VENDOR, never a price: plan pricing changes under vendors'
/// feet and a stale number reads as unprofessional (user, 2026-08-05).
/// In English the note is the bare vendor name: 'Volcengine subscription'
/// beside 'Doubao Agent Plan' cut BOTH to fragments (loop find
/// 2026-10-07, round 3).
const List<(String, String, String)> kPlanChoices = [
  ('claude', 'Claude Plan', 'claude'),
  ('glm', 'GLM Coding Plan', 'glm'),
  ('doubao', 'Doubao Agent Plan', 'doubao'),
];

/// The quota-pause banner's text, with the time the pause lifts when it is
/// known (its day read against [now], the wall clock when null). Where
/// nothing logs a photo on its own, nothing keeps one for later or retries
/// it: the Google Play build (no Watch Camera Roll, no Photo Coverage;
/// core/app_channel.dart), and [watcherEnabled] off (hunt 2026-12-12). Its
/// words say to add the photo again.
String _quotaPauseText(BuildContext context, DateTime? until,
    {DateTime? now, required bool watcherEnabled}) {
  final l = context.l10n;
  final keepsPhotos = photoLibraryInBuild && watcherEnabled;
  if (until == null) {
    return keepsPhotos ? l.providerQuotaPaused : l.providerQuotaPausedPlay;
  }
  // The day and the clock as Settings and the add flow write them
  // ('Tomorrow 4:00 PM', '明天 16:00'; ui-4). TimeOfDay.format gave zh a
  // 12-hour '下午 4:00' on a 12-hour phone, and no day: a pause lifting at
  // 16:00 tomorrow read as today's, already past.
  final time = dayTimeLabel(l, until.toLocal(),
      now: now, use24h: phoneUses24HourClockIn(context));
  return keepsPhotos
      ? l.providerQuotaPausedUntil(time)
      : l.providerQuotaPausedUntilPlay(time);
}

class ProviderSettingsPage extends StatefulWidget {
  const ProviderSettingsPage({
    super.key,
    required this.settings,
    required this.analyzer,
    this.startClaudeAuth,
    this.completeClaudeAuth,
    this.serverLoginState,
    this.openUrl,
    this.dao,
    this.restaurantAssist,
    this.now,
  });

  final SettingsStore settings;
  final AnalyzerService analyzer;

  /// The clock the quota-pause banner reads its day against ('Tomorrow
  /// 4:00 PM'); null is the wall clock. Tests pin it.
  final DateTime Function()? now;

  /// For Diagnostics' AI-confidence counts (design R7b); null hides them.
  final MealsDao? dao;

  /// For Diagnostics' 'Restaurant lookups' (design R7b); null hides it.
  final RestaurantAssistControls? restaurantAssist;
  final Future<({String? url, String? error})> Function()? startClaudeAuth;
  final Future<String?> Function(String code)? completeClaudeAuth;
  final Future<String?> Function()? serverLoginState;
  final Future<bool> Function(Uri url)? openUrl;

  @override
  State<ProviderSettingsPage> createState() => _ProviderSettingsPageState();
}

class _ProviderSettingsPageState extends State<ProviderSettingsPage> {
  late final Listenable _changes;

  /// Whether the page was last drawn as the mainland edition's.
  bool _drawnForMainland = mainlandEdition;

  @override
  void initState() {
    super.initState();
    _changes = widget.settings.changes..addListener(_onSettingsChanged);
  }

  /// The App Store's answer can turn the mainland edition on or off while
  /// the page is open.
  void _onSettingsChanged() {
    if (mounted && _drawnForMainland != mainlandEdition) setState(() {});
  }

  @override
  void dispose() {
    _changes.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final settings = widget.settings;
    final mainland = _drawnForMainland = mainlandEdition;
    final planActive = settings.provider == 'server';
    final keyActive = !planActive && !aiKeyMissing(settings);
    // Said here already: it is where Fix leads after a photo.
    final keyRefused = keyActive && settings.activeKeyRefused;
    final lighter = lighterModelFor(settings);
    return GroupedPage(
      title: context.l10n.providerPageTitle,
      children: [
        if (settings.isQuotaPaused)
          GroupedCard(
            key: const Key('quotaPauseBanner'),
            margin: const EdgeInsets.fromLTRB(
                kGroupInset, AppSpace.s16, kGroupInset, 0),
            padding: const EdgeInsets.all(AppSpace.cardPadding),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Icon(Icons.pause_circle_outline_rounded,
                      size: 22, color: context.colors.warning),
                ),
                const SizedBox(width: AppSpace.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Its own key, not settingsAiFooterPaused: that one
                      // points the reader AT this page.
                      Text(
                        _quotaPauseText(context, settings.quotaPauseUntil,
                            now: widget.now?.call(),
                            watcherEnabled: settings.watcherEnabled),
                        key: const Key('quotaPauseText'),
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: context.colors.label),
                      ),
                      if (lighter != null) ...[
                        const SizedBox(height: AppSpace.s12),
                        Text(
                          context.l10n.lighterModelOffer(lighter),
                          key: const Key('lighterModelOffer'),
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: context.colors.label),
                        ),
                        const SizedBox(height: AppSpace.s12),
                        FilledButton.tonal(
                          key: const Key('useLighterModel'),
                          onPressed: () async {
                            await useLighterModel(context, settings, lighter);
                            if (mounted) setState(() {}); // the pause is over
                          },
                          child: Text(context.l10n.lighterModelUse),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        GroupedSection(
          header: context.l10n.connectionTypeHeader,
          footer: mainland
              ? context.l10n.apiProviderFooterMainland
              : context.l10n.connectionTypeFooter,
          children: [
            GroupedRow(
              key: const Key('apiKeyTypeRow'),
              icon: Icons.vpn_key_outlined,
              iconColor: scheme.primary,
              title: context.l10n.typeApiKey,
              // Refused: the line under the title names the service.
              value: planActive || keyRefused
                  ? null
                  : keyActive
                      ? providerLabel(settings.provider)
                      : context.l10n.profileNotSet,
              subtitle: keyRefused
                  ? Text(joinCjkSpaces(context.l10n
                      .apiKeyRefused(providerLabel(settings.provider))))
                  : null,
              selected: keyActive,
              trailing: keyRefused
                  ? ExcludeSemantics(
                      child: Icon(Icons.error,
                          size: 20, color: context.colors.danger))
                  : keyActive
                      ? Icon(Icons.check, size: 20, color: scheme.primary)
                      : null,
              showChevron: true,
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ApiKeyProviderPage(
                      settings: settings,
                      analyzer: widget.analyzer,
                      openUrl: widget.openUrl),
                ));
                if (mounted) setState(() {});
              },
            ),
            // The user's own server (owner decision R-F5, 2026-10-29): a
            // server icon, "Your own server", and the bare AI name as the
            // value — the title already says where it runs.
            if (!mainland)
              GroupedRow(
                key: const Key('subscriptionTypeRow'),
                icon: Icons.dns_outlined,
                iconColor: scheme.tertiary,
                title: context.l10n.typeSubscription,
                value: planActive
                    ? serverPlanName(context.l10n, settings.serverBackend)
                    : null,
                selected: planActive,
                trailing: planActive
                    ? Icon(Icons.check, size: 20, color: scheme.primary)
                    : null,
                showChevron: true,
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SubscriptionProviderPage(
                      settings: settings,
                      startClaudeAuth: widget.startClaudeAuth,
                      completeClaudeAuth: widget.completeClaudeAuth,
                      serverLoginState: widget.serverLoginState,
                      openUrl: widget.openUrl,
                    ),
                  ));
                  if (mounted) setState(() {});
                },
              ),
          ],
        ),
        GroupedSection(
          footer: context.l10n.testProviderFooter,
          children: [
            GroupedRow(
              key: const Key('testProviderButton'),
              icon: Icons.verified_outlined,
              iconColor: scheme.primary,
              title: context.l10n.testProvider,
              onTap: () async {
                // App Store 5.1.2(i): the test sends a photo and the
                // dietary profile to this recipient — permission first.
                if (!await ensureAiConsent(context, settings) ||
                    !context.mounted) {
                  return;
                }
                await Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => DiagnosticsScreen(
                    diagnostics: ProviderDiagnostics(
                      settings: settings,
                      analyzer: widget.analyzer,
                      l10n: context.l10n,
                    ),
                    // Which Android build this is: the GitHub APK or the
                    // Google Play one (core/app_channel.dart).
                    channel: Platform.isAndroid ? appChannel : null,
                    // Both are about the restaurant lookups, which the
                    // mainland edition does not have.
                    loadRestaurantLookups: mainlandEdition
                        ? null
                        : widget.restaurantAssist?.lookupsDiagnostics,
                    loadConfidence: mainlandEdition || widget.dao == null
                        ? null
                        : () async {
                            final now = DateTime.now();
                            final meals = await widget.dao!.mealsBetween(
                              isoDate(DateTime(now.year, now.month,
                                  now.day - (diagConfidenceDays - 1))),
                              isoDate(now),
                            );
                            return confidenceCounts(meals);
                          },
                  ),
                ));
                if (mounted) setState(() {}); // the consent may have changed
              },
            ),
          ],
        ),
      ],
    );
  }
}
