/// Settings › Restaurant nutrition (design R7a): the mode (Off / When
/// unsure / Always), 'Use photo location' (iOS; disabled with a hint for
/// an http:// own server), who receives lookups, the owner's server hints
/// (outdated / lookups off / needs https), a paused row while a new
/// recipient waits for consent, and 'Clear learned places' (iOS: the
/// places, the saved lookup answers and the waiting lookups) or, on
/// Android where no places are kept, 'Clear saved lookup answers'. While
/// a mode is on, the footer says found chain answers are kept up to a year.
///
/// Turning a mode on asks for consent first unless the consent already
/// names the current recipient (restaurant_consent_sheet.dart); turning it
/// back on stamps a fresh consent time, so meals logged while it was off
/// are never looked up. Turning it Off asks, with 'Also clear learned
/// places' (Android: 'Also clear saved lookup answers'); MealAssist hears
/// the change and cancels what is in flight.
library;

import 'dart:async' show Timer, unawaited;

import 'package:flutter/material.dart';

import '../../../core/ai_consent.dart' show aiConsentRoute;
import '../../../core/cjk_spacing.dart' show joinCjkSpaces;
import '../../../core/server_transport.dart'
    show serverAddressRefused, serverAddressUnusable;
import '../../../services/assist/clients/lookup_client.dart'
    show LookupRecipient, LookupSupport, LookupUnsupportedReason;
import '../../../services/assist/meal_assist.dart' show AssistWhereNow;
import '../../l10n.dart';
import '../../provider_names.dart' show providerDisplayLabel;
import '../../restaurant_assist_controls.dart';
import '../../services.dart' show SettingsStore, serverKeyForOtherAddress;
import '../../theme/app_dialog.dart';
import '../../theme/app_theme.dart' show AppButtonStyles;
import '../../widgets/grouped.dart';
import '../../widgets/restaurant_consent_sheet.dart';

/// Who a lookup would reach now, by [controls]; unsupported when asking
/// fails, so a broken answer never breaks Settings.
LookupSupport restaurantLookupSupport(RestaurantAssistControls controls) {
  try {
    return controls.lookupSupport();
  } catch (_) {
    return const LookupSupport.unsupported('error');
  }
}

/// After the AI provider page: when the recipient a lookup would reach
/// changed there ([stampBefore] is [restaurantLookupSupport]'s stamp from
/// before) and a mode is on, ask now — the assist is paused until this is
/// answered. Settings calls it, not [RestaurantAssistSection]: its list
/// builds groups as they scroll near, and at the larger text sizes this
/// group is not built while the user is at the top, where the page opens.
Future<void> promptIfRestaurantRecipientChanged(
  BuildContext context, {
  required SettingsStore settings,
  required RestaurantAssistControls controls,
  required String stampBefore,
}) async {
  if (settings.restaurantAssist == 'off') return;
  final support = restaurantLookupSupport(controls);
  if (!support.supported || support.recipientStamp == stampBefore) return;
  if (restaurantConsentCovers(settings, support)) return;
  await askRestaurantConsent(context,
      settings: settings,
      controls: controls,
      kind: RestaurantConsentKind.recipientChanged);
}

/// The mode in a row's value: Off / When unsure / Always.
String restaurantModeLabel(AppLocalizations l, String mode) => switch (mode) {
      'auto' => l.restaurantModeAuto,
      'always' => l.restaurantModeAlways,
      _ => l.restaurantModeOff,
    };

/// Whether a mode is on but nothing is looked up until the user agrees to
/// the recipient a lookup would reach now.
bool restaurantAssistPaused(AppLocalizations l, SettingsStore settings,
    RestaurantAssistControls controls) {
  if (settings.restaurantAssist == 'off') return false;
  final support = restaurantLookupSupport(controls);
  return support.supported &&
      restaurantRecipientCopy(l, support.recipient) != null &&
      !restaurantConsentCovers(settings, support);
}

/// Whether a mode is on but the service in use has no lookups: the mode
/// stays saved for the next service, and nothing is looked up.
bool restaurantAssistUnavailable(AppLocalizations l, SettingsStore settings,
    RestaurantAssistControls controls) {
  if (settings.restaurantAssist == 'off') return false;
  final support = restaurantLookupSupport(controls);
  return !support.supported ||
      restaurantRecipientCopy(l, support.recipient) == null;
}

/// The page behind Settings › Restaurant nutrition.
class RestaurantAssistPage extends StatelessWidget {
  const RestaurantAssistPage(
      {super.key, required this.settings, required this.controls});

  final SettingsStore settings;
  final RestaurantAssistControls controls;

  @override
  Widget build(BuildContext context) => GroupedPage(
        title: context.l10n.settingsSectionRestaurant,
        children: [
          // The provider can change under it (a mode of the own server).
          ListenableBuilder(
            listenable: settings.changes,
            builder: (context, _) =>
                RestaurantAssistSection(settings: settings, controls: controls),
          ),
        ],
      );
}

class RestaurantAssistSection extends StatefulWidget {
  const RestaurantAssistSection({
    super.key,
    required this.settings,
    required this.controls,
  });

  final SettingsStore settings;
  final RestaurantAssistControls controls;

  @override
  State<RestaurantAssistSection> createState() =>
      RestaurantAssistSectionState();
}

class RestaurantAssistSectionState extends State<RestaurantAssistSection>
    with WidgetsBindingObserver {
  AssistServerState _server = AssistServerState.unknown;

  /// What the hint was asked for: the server address and a hash of the
  /// upload key it went with (null = none asked).
  (String, int)? _serverAskedFor;
  int _serverAsk = 0;

  /// The address and key hash the last look saw, asked or not.
  (String, int)? _serverSeen;

  /// A key edit's ask, held until the key field rests: the field saves on
  /// every keystroke, and each save would otherwise ask once.
  Timer? _serverAskLater;
  static const Duration _keyRest = Duration(seconds: 1);

  SettingsStore get _s => widget.settings;
  RestaurantAssistControls get _c => widget.controls;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _maybeAskServer();
  }

  /// Back in the app while the group says that the server is too old, or has
  /// lookups turned off: the user may have been away to change just that, so
  /// the server is asked again. The line stays until it answers.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_server != AssistServerState.outdated &&
        _server != AssistServerState.disabled) {
      return;
    }
    final said = _server;
    _serverAskedFor = null;
    _maybeAskServer();
    if (_serverAskedFor != null) _server = said;
  }

  @override
  void didUpdateWidget(RestaurantAssistSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _maybeAskServer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _serverAskLater?.cancel();
    super.dispose();
  }

  /// Claude Plan on the claude backend: what the server says about
  /// lookups, once per address and upload key (asked again when either
  /// changes, so a key pasted after the address is asked with). Only while
  /// the user allows that server: before Allow, and after Stop Sharing,
  /// nothing is sent to it, not even this free check with the upload key
  /// (the group is built at launch, so a cold start sent it: Android QA
  /// Q2). The rebuild after an Allow asks. Never while the key was saved
  /// for another server: it is sent nowhere else (a new address saved
  /// before its key asked the new host with the previous server's key,
  /// review of PR 74), so the ask waits for this server's key.
  void _maybeAskServer() {
    final ask = _c.serverState;
    final address = _s.serverBaseUrl.trim();
    final keyHash = _s.apiKey.trim().hashCode;
    // Only the key changed since the last look: it is being typed or
    // pasted (the field saves on every keystroke).
    final seen = _serverSeen;
    _serverSeen = (address, keyHash);
    final keyEdit = seen != null && seen.$1 == address && seen.$2 != keyHash;
    final ownServer = _s.provider == 'server' &&
        _s.serverBackend == 'claude' &&
        address.isNotEmpty &&
        _s.hasAiConsent(aiConsentRoute('server', 'claude')) &&
        !serverKeyForOtherAddress(_s);
    final askFor = ownServer && ask != null ? (address, keyHash) : null;
    if (askFor == _serverAskedFor) return;
    _serverAskedFor = askFor;
    final ticket = ++_serverAsk;
    _serverAskLater?.cancel();
    // No setState: initState and didUpdateWidget are followed by a build.
    _server = AssistServerState.unknown;
    if (askFor == null) return;
    Future<void> asking() async {
      AssistServerState state;
      try {
        state = await ask!();
      } catch (_) {
        state = AssistServerState.unknown;
      }
      if (!mounted || ticket != _serverAsk) return;
      setState(() => _server = state);
    }

    // A key edit is asked once it rests. A new address (saved when its
    // edit ends), Allow, a setup link and the first ask go at once.
    if (keyEdit) {
      _serverAskLater = Timer(_keyRest, () => unawaited(asking()));
    } else {
      unawaited(asking());
    }
  }

  LookupSupport _support() => restaurantLookupSupport(_c);

  Future<void> _pickMode() async {
    final current = _s.restaurantAssist;
    final picked = await showGroupedSheet<String>(
      context,
      title: context.l10n.restaurantModeSheetTitle,
      builder: (ctx) => GroupedSection(
        separatorInset: 16,
        children: [
          for (final mode in const ['off', 'auto', 'always'])
            GroupedRow(
              key: Key('restaurantMode-$mode'),
              title: restaurantModeLabel(ctx.l10n, mode),
              selected: current == mode,
              showChevron: false,
              trailing: current == mode
                  ? Icon(Icons.check,
                      size: 20, color: Theme.of(ctx).colorScheme.primary)
                  : const SizedBox(width: 20),
              onTap: () => Navigator.pop(ctx, mode),
            ),
        ],
      ),
    );
    if (picked == null || picked == current || !mounted) return;
    await setMode(picked);
  }

  /// [mode] chosen in the picker (tests drive it through the sheet).
  Future<void> setMode(String mode) async {
    final current = _s.restaurantAssist;
    if (mode == current) return;
    if (mode == 'off') {
      final answer = await confirmRestaurantAssistOff(context,
          offerClearPlaces: true, placesKept: _c.locationSupported);
      if (answer == null || !mounted) return;
      await _s.updateRestaurantAssist(mode: 'off');
      if (answer.clearPlaces) await _clearPlaces(announce: null);
      if (mounted) setState(() {});
      return;
    }
    if (current != 'off') {
      // When unsure ↔ Always: the consent stays as it is.
      await _s.updateRestaurantAssist(mode: mode);
      if (mounted) setState(() {});
      return;
    }
    final support = _support();
    if (restaurantConsentCovers(_s, support)) {
      // Back on with the same recipient: a fresh consent time, so the
      // meals logged while it was off are not looked up.
      await _s.updateRestaurantAssist(mode: mode, consentAt: _c.now());
    } else {
      await askRestaurantConsent(context,
          settings: _s,
          controls: _c,
          kind: RestaurantConsentKind.enable,
          mode: mode);
    }
    if (mounted) setState(() {});
  }

  /// The paused row: the consent sheet for the current recipient.
  Future<void> _review() async {
    await askRestaurantConsent(context,
        settings: _s,
        controls: _c,
        kind: RestaurantConsentKind.recipientChanged);
    if (mounted) setState(() {});
  }

  Future<void> _confirmClearPlaces() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('clearPlacesDialog'),
        // Title and body scroll together: a fixed title overflowed at the
        // largest text size on a 320 pt phone.
        scrollable: true,
        title: Text(ctx.l10n.clearPlacesTitle),
        content: Text(ctx.l10n.clearPlacesBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.l10n.cancel)),
          FilledButton(
              key: const Key('clearPlacesConfirm'),
              style: AppButtonStyles.destructive(ctx),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.l10n.clearPlacesConfirm)),
        ],
      ),
    );
    if (go != true || !mounted) return;
    await _clearPlaces(announce: context.l10n.clearPlacesDone);
  }

  /// Android (no places are kept): the saved lookup answers and the
  /// waiting lookups, through the same clear (the places store is never
  /// written there).
  Future<void> _confirmClearAnswers() async {
    final go = await showDialog<bool>(
      context: context,
      // The app's dialog: title and body scroll together (a fixed title
      // overflowed at the largest text size on a 320 pt phone).
      builder: (ctx) => appAlertDialog(
        key: const Key('clearAnswersDialog'),
        title: Text(ctx.l10n.clearAnswersTitle),
        content: Text(ctx.l10n.clearAnswersBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.l10n.cancel)),
          FilledButton(
              key: const Key('clearAnswersConfirm'),
              style: AppButtonStyles.destructive(ctx),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.l10n.clearPlacesConfirm)),
        ],
      ),
    );
    if (go != true || !mounted) return;
    await _clearPlaces(announce: context.l10n.clearAnswersDone);
  }

  /// Clears what the lookups learned; [announce] is the snackbar, or null.
  /// A clear that failed says so, from the row and from Off's box alike:
  /// never "cleared", and never nothing over a delete the user confirmed.
  /// The line names the delete: after Off, which has already taken effect,
  /// a generic "That did not work" would read as if Off had failed.
  /// The clear reads nothing from the screen before it runs: Settings
  /// closed while Off was saving still deletes what the user ticked. Only
  /// the line is skipped then: nothing is said over the screen the user
  /// went back to (#179's rule), also while Settings is still sliding away
  /// (mounted, but its route already popped).
  Future<void> _clearPlaces({required String? announce}) async {
    var ok = false;
    try {
      ok = await _c.clearLearnedPlaces();
    } catch (_) {}
    if (!mounted || _popped) return;
    final say = ok ? announce : context.l10n.bodyDeleteFailed;
    if (say != null) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(say)));
    }
  }

  /// Settings' route was popped: it may still be sliding away (mounted),
  /// but a line shown now lands over the screen below. Read only while
  /// [mounted].
  bool get _popped => !(ModalRoute.of(context)?.isActive ?? true);

  AssistWhereNow? _whereNow() {
    try {
      return _c.whereNow?.call();
    } catch (_) {
      return null;
    }
  }

  /// The footer lines under the group, in order.
  List<String> _footer(AppLocalizations l, LookupSupport support,
      {required bool on, required bool paused}) {
    final copy = support.supported
        ? restaurantRecipientCopy(l, support.recipient)
        : null;
    final ownServer = _s.provider == 'server';
    final lines = <String>[
      _s.restaurantAssist == 'always'
          ? l.restaurantModeHelperAlways
          : l.restaurantModeHelper,
    ];
    if (paused) lines.add(l.restaurantPausedHint);
    if (copy == null) {
      lines.add(support.reason == LookupUnsupportedReason.noServerAddress
          // An address is saved, but nothing is sent to it: not https://
          // while the https switch is on, or no request can be built on it
          // (core/server_transport.dart). Never "add an address" for it.
          ? serverAddressRefused(_s.serverBaseUrl)
              ? l.errServerNeedsHttps
              : serverAddressUnusable(_s.serverBaseUrl)
                  ? l.errBadServerAddress
                  : l.restaurantNeedsServerAddress
          : joinCjkSpaces(l.restaurantUnsupported(
              providerDisplayLabel(l, _s.provider, _s.serverBackend))));
      return lines;
    }
    if (!_c.locationSupported) {
      if (on) lines.add(l.restaurantLocationAndroidHint);
    } else if (!support.locationAllowed) {
      lines.add(l.restaurantLocationHttpHint);
    } else if (on && !_s.restaurantAssistLocation) {
      lines.add(l.restaurantLocationOffHint);
    }
    // Lookups are for US meals only: say so when, on this phone as it is
    // set now, nothing would be looked up (a time zone outside the US), or
    // only a photo's position could say the US and none can be read here.
    if (on) {
      switch (_whereNow()) {
        case AssistWhereNow.timeZone:
          lines.add(l.restaurantTimeZoneHint);
        case AssistWhereNow.region
            when !_c.locationSupported ||
                !support.locationAllowed ||
                !_s.restaurantAssistLocation:
          lines.add(l.restaurantRegionHint);
        case AssistWhereNow.region || AssistWhereNow.us || null:
          break;
      }
    }
    lines.add(copy.footnote);
    // Found chain answers are kept up to a year (usual foods D16).
    if (on) lines.add(l.restaurantSavedAnswersHint);
    if (support.recipient == LookupRecipient.claudePlan) {
      lines.add(l.restaurantSuggestOnly);
    }
    if (ownServer) {
      switch (_server) {
        case AssistServerState.outdated:
          lines.add(l.restaurantServerOutdated);
        case AssistServerState.disabled:
          lines.add(l.restaurantServerDisabled);
        case AssistServerState.ready || AssistServerState.unknown:
          break;
      }
    }
    return lines;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final support = _support();
    final mode = _s.restaurantAssist;
    final on = mode != 'off';
    final available = support.supported &&
        restaurantRecipientCopy(l, support.recipient) != null;
    final paused = on && available && !restaurantConsentCovers(_s, support);
    final locationUsable = _c.locationSupported && support.locationAllowed;
    final modeTappable = available || on;
    return GroupedSection(
      footer: _footer(l, support, on: on, paused: paused).join('\n'),
      children: [
        GroupedRow(
          key: const Key('restaurantModeRow'),
          icon: Icons.restaurant_outlined,
          iconColor: theme.colorScheme.primary,
          title: l.settingsRowRestaurantMode,
          value: restaurantModeLabel(l, mode),
          enabled: modeTappable,
          onTap: modeTappable ? _pickMode : null,
          showChevron: modeTappable,
        ),
        if (on && available)
          GroupedToggleRow(
            key: const Key('restaurantLocationRow'),
            switchKey: const Key('restaurantLocationToggle'),
            icon: Icons.place_outlined,
            iconColor: theme.colorScheme.secondary,
            title: l.settingsRowRestaurantLocation,
            value: locationUsable && _s.restaurantAssistLocation,
            onChanged: locationUsable
                ? (v) async {
                    await _s.updateRestaurantAssist(location: v);
                    if (mounted) setState(() {});
                  }
                : null,
          ),
        if (paused)
          GroupedRow(
            key: const Key('restaurantPausedRow'),
            icon: Icons.pause_circle_outline,
            iconColor: theme.colorScheme.error,
            title: l.settingsRowRestaurantPaused,
            value: l.restaurantPausedReview,
            onTap: _review,
          ),
        if (_c.locationSupported)
          GroupedRow(
            key: const Key('clearLearnedPlacesRow'),
            icon: Icons.location_off_outlined,
            iconColor: theme.colorScheme.tertiary,
            title: l.settingsRowClearLearnedPlaces,
            showChevron: false,
            onTap: _confirmClearPlaces,
          )
        else
          GroupedRow(
            key: const Key('clearSavedAnswersRow'),
            icon: Icons.delete_sweep_outlined,
            iconColor: theme.colorScheme.tertiary,
            title: l.settingsRowClearSavedAnswers,
            showChevron: false,
            onTap: _confirmClearAnswers,
          ),
      ],
    );
  }
}
