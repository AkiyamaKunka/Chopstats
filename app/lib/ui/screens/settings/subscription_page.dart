/// The "Your own server" connection type (user-designed IA, 2026-08-02 v2:
/// each connection type gets its OWN page; called Subscription until the
/// owner's R-F5 decision, 2026-10-29). Three flat-rate plans as a
/// checkmark list; picking one selects the server route AND that plan.
/// The server config (address, upload key, Claude connect) appears once
/// a plan is active.
///
/// The address must be https:// while the https switch is on
/// (core/server_transport.dart, owner decision 2026-11-13): an address
/// that is not is never saved ("Needs https://" under the field), and one
/// saved before (an older app, the switch off) shows the same line and a
/// footer saying nothing is sent to it. With the switch off, an http://
/// address is saved and the footer says it travels unencrypted. An
/// address no request can be built on (a query, a fragment, or one that
/// does not parse) or whose path names the API (/api, the docs' curl URL
/// pasted: core/server_transport.dart serverAddressFieldRefuses) is not
/// saved either, under its own line, and one saved before shows that line.
/// Another path (a path-prefixed proxy) and user:password@ are saved as
/// before. Typed last before Back, an address it does not save keeps the
/// page open once, with the reason; the next Back leaves without it.
///
/// The upload key is sent only to the host it was saved for
/// (services/server_http_client.dart). The key field shows the saved key
/// only at that host (SettingsStore.serverKeyForAddress): at an address on
/// another host, or one naming none ('' or 'https://'), it is empty and
/// says which host the key was saved for, and at another host one tap makes
/// it the new address's key (the same server at a new IP, domain or port).
/// What the user types or pastes into the empty field is the key for the
/// address it was entered at, alone (SettingsStore.setServerKeyFromField):
/// the previous server's key is never in the field to be edited in place,
/// and an edit of a field filled at another host than the saved address's
/// is refused. A key kept whose server is not known (one an earlier
/// version saved without its server address, SettingsStore
/// .serverKeyHostUnknown) leaves the field empty at every address and says
/// so under it; at an address naming a host, the same one tap makes it that
/// address's key, and only that tap, another key or the Remove this key row
/// under it (SettingsStore.removeServerKeyOfUnknownHost: the field cannot
/// clear a key it does not show) ends it. A change from elsewhere while the
/// page is open (a setup link confirmed over it) refills both fields.
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../../../core/mainland_edition.dart';
import '../../../core/server_transport.dart'
    show
        claudeSignInLink,
        connectAnsweredStatusOf,
        isCleartextServerUrl,
        isServerCertificateMessage,
        isServerKeyOtherHostMessage,
        isServerKeyUnsendableMessage,
        isServerNeedsHttpsMessage,
        kConnectCliMissingMessage,
        kConnectCodeRejectedMessage,
        kConnectExpiredMessage,
        kConnectKeyRejectedMessage,
        kConnectUnreachableMessage,
        requireHttpsServer,
        serverAddressFieldRefuses,
        serverAddressFromField,
        serverAddressRefused,
        serverAddressUnusable,
        serverKeyHostOf,
        serverKeySendable;
import '../../ai_consent.dart';
import '../../services.dart' show SettingsStore, serverKeyForOtherAddress;
import '../../l10n.dart';
import '../../outcome_text.dart' show isBadServerAddress;
import '../../provider_names.dart' show serverPlanName;
import '../../widgets/grouped.dart';
import '../../widgets/message_bar.dart';
import '../../widgets/small_spinner.dart';
import '../../theme/app_dialog.dart';
import '../../theme/tokens.dart';
import 'settings_kit.dart';
import 'provider_page.dart' show kPlanChoices, noteLabel;

class SubscriptionProviderPage extends StatefulWidget {
  const SubscriptionProviderPage({
    super.key,
    required this.settings,
    this.startClaudeAuth,
    this.completeClaudeAuth,
    this.serverLoginState,
    this.openUrl,
  });

  final SettingsStore settings;
  final Future<({String? url, String? error})> Function()? startClaudeAuth;
  final Future<String?> Function(String code)? completeClaudeAuth;
  final Future<String?> Function()? serverLoginState;
  final Future<bool> Function(Uri url)? openUrl;

  @override
  State<SubscriptionProviderPage> createState() =>
      _SubscriptionProviderPageState();
}

class _SubscriptionProviderPageState
    extends State<SubscriptionProviderPage> {
  late final TextEditingController _keyController;
  late final TextEditingController _serverUrlController;
  final FocusNode _serverUrlFocus = FocusNode();

  /// The saved address the key field was last filled at, or found to show
  /// what the store does at ([_syncKeyField]): what an edit of the field
  /// is the key for. The store refuses the edit once the saved address is
  /// on another host (SettingsStore.setServerKeyFromField).
  late String _keyFilledAt;

  /// The saved address as this page last saw it. Any other one in the
  /// store was saved from elsewhere while the page is open (a setup link
  /// confirmed over it): the address field shows it ([_onSettingsChanged]).
  late String _addressSeen;

  /// The address field holds an edit that is not saved yet.
  bool _serverUrlEdited = false;

  /// The last attempt to save the field's edit was refused: it does not
  /// start with https:// (core/server_transport.dart). Cleared by the next
  /// keystroke.
  bool _refusedEdit = false;

  /// The same for an edit the field refuses on its own line: one no
  /// request can be built on (a query, a fragment, or one that does not
  /// parse), or whose path names the API (serverAddressFieldRefuses).
  bool _unusableEdit = false;

  /// The address field holds an edit it refuses, and has not said so.
  /// Leaving now would drop it without a word ([dispose] saves no such
  /// address), so Back is held until it has.
  bool get _refusalUnsaid {
    if (!_serverUrlEdited || _refusedEdit || _unusableEdit) return false;
    final url = serverAddressFromField(_serverUrlController.text);
    return serverAddressRefused(url) || serverAddressFieldRefuses(url);
  }

  /// The key field holds an edit of the user's (typed, pasted, deleted)
  /// since the page last filled it ([_fillKeyField]). Done and a tap
  /// outside save the field again only then.
  bool _keyEdited = false;
  bool _authBusy = false;

  /// 'token' | 'none' | null (unknown / not applicable). Fetched on open
  /// and after a Connect round-trip, so the row never lies about state it
  /// just changed.
  String? _loginState;
  bool _loginChecking = false;

  /// Numbers the asks: an answer of the server asked before is dropped.
  int _loginAsk = 0;

  /// The plan, the address and the upload key [_loginState] is about.
  (String, String, String, int)? _loginAbout;

  /// The ask after an edit of the key, held until the field rests: it saves
  /// on every keystroke.
  Timer? _loginAskLater;
  static const Duration _keyRest = Duration(seconds: 1);

  (String, String, String, int) get _loginSubject => (
        widget.settings.provider,
        widget.settings.serverBackend,
        widget.settings.serverBaseUrl.trim(),
        widget.settings.serverKeyForAddress.trim().hashCode,
      );

  /// Another server, key or plan than the sign-in row speaks of: what it
  /// said goes at once, and the server in use now is asked ("Signed in ✓"
  /// stayed for one that was never asked).
  void _loginFollowsServer() {
    final now = _loginSubject;
    final about = _loginAbout;
    if (about == null || now == about) return;
    final keyEdit =
        now.$1 == about.$1 && now.$2 == about.$2 && now.$3 == about.$3;
    _loginAbout = now;
    _loginAsk++;
    _loginAskLater?.cancel();
    _loginState = null;
    _loginChecking = false;
    _loginAskLater = Timer(
        keyEdit ? _keyRest : Duration.zero, () => unawaited(_refreshLoginState()));
  }

  bool get _planActive => widget.settings.provider == 'server';

  /// Fills the key field with what the store shows at the saved address
  /// (SettingsStore.serverKeyForAddress: the saved key at its own host,
  /// nothing at any other or at an address naming none), the caret at the
  /// end; no edit of the user's until the next keystroke. In the field, the
  /// obscured key was edited in place: a paste at the cursor (iOS's Paste
  /// in the focused field, a keyboard's clipboard chip, Android's
  /// long-press past the dots) or one backspace made a new key out of the
  /// previous server's, bound to the address above and sent there (review
  /// of PR 74). The line under the field names the host it was saved for;
  /// the row under that makes it this address's.
  void _fillKeyField() {
    final settings = widget.settings;
    final text = settings.serverKeyForAddress;
    _keyController.value = TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: text.length));
    _keyFilledAt = settings.serverBaseUrl;
    _keyEdited = false;
  }

  /// The key field after the store changed: filled again ([_fillKeyField])
  /// unless it already shows what the store does at the saved address,
  /// spaces aside (the user's own edit, which the store took as it was
  /// made). So an address on another host, or naming none, empties a field
  /// that held the previous host's key, the key's own host puts it back,
  /// and a setup link puts its key in. Run straight after each change the
  /// page makes, and at each one the store reports.
  void _syncKeyField() {
    final settings = widget.settings;
    if (_keyController.text.trim() == settings.serverKeyForAddress) {
      _keyFilledAt = settings.serverBaseUrl;
    } else {
      _fillKeyField();
    }
  }

  /// The store changed: by this page (its own saves read the store back as
  /// they make them) or by something else while the page is open. A setup
  /// link confirmed over the page replaces the address and the key: both
  /// fields show them, so the key field never keeps the previous server's
  /// key at the link's address, and the address field drops an edit not
  /// saved yet, which leaving the page would have saved over the link's
  /// address.
  void _onSettingsChanged() {
    if (!mounted) return;
    if (mainlandEdition) return _leave();
    final address = widget.settings.serverBaseUrl;
    setState(() {
      if (address != _addressSeen) {
        _addressSeen = address;
        _serverUrlEdited = false;
        _refusedEdit = false;
        _unusableEdit = false;
        if (_serverUrlController.text != address) {
          _serverUrlController.text = address;
        }
      }
      _syncKeyField();
      _loginFollowsServer();
    });
  }

  /// The mainland edition has no server of the user's own. The App Store's
  /// answer can turn it on while this page is open: the page closes, with
  /// what is open on top of it. The server stays as it is saved: an address
  /// still being typed is dropped, which leaving the page would save.
  void _leave() {
    _serverUrlEdited = false;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    Navigator.of(context)
      ..popUntil((r) => r == route)
      ..pop();
  }

  @override
  void initState() {
    super.initState();
    final settings = widget.settings;
    _keyController = TextEditingController();
    _fillKeyField();
    _serverUrlController = TextEditingController(text: settings.serverBaseUrl);
    _addressSeen = settings.serverBaseUrl;
    settings.changes.addListener(_onSettingsChanged);
    _serverUrlFocus.addListener(() {
      if (!_serverUrlFocus.hasFocus && _serverUrlEdited) _saveServerUrl();
    });
    _refreshLoginState();
  }

  @override
  void didUpdateWidget(SubscriptionProviderPage old) {
    super.didUpdateWidget(old);
    if (old.settings.changes != widget.settings.changes) {
      old.settings.changes.removeListener(_onSettingsChanged);
      widget.settings.changes.addListener(_onSettingsChanged);
    }
  }

  /// Saves what the address field holds as the server's address — only
  /// when the edit is over: Done, focus leaving the field (for the upload
  /// key under it, or a sheet or dialog on top), leaving the page, or an
  /// action about to use the address ([_saveServerUrlEdit]). Never per
  /// keystroke, nor when a pointer goes down outside while the field keeps
  /// its focus (a scroll, a tap beside it): the analyzer, the Garmin fetch
  /// and the lookups read the saved address at each request, so an
  /// automatic photo and the upload key went to whatever host a half-typed
  /// address named (http://10.0.0.5 on the way to .55, review 171).
  ///
  /// What is checked and saved is the field's text less the spaces and the
  /// invisible characters a copy leaves at either end
  /// (serverAddressFromField: a zero-width space after the '/' was saved
  /// into the path, a 404 for every photo); the field still shows them.
  ///
  /// An address the app would send nothing to is not saved: the edit
  /// stays in the field under "Needs https://", and the saved address is
  /// left as it was. Nor is one no request can be built on, or whose path
  /// names the API (serverAddressFieldRefuses: '/api', a query or a
  /// fragment, which the /api/… the app appends turned into a 404 for
  /// every photo, settings-2; or one that does not parse): the edit stays
  /// under its own line. False = refused.
  ///
  /// The key field then shows what the store does at the new address
  /// ([_syncKeyField]): an address on another host than the one the upload
  /// key was saved for, or one naming no host, empties it, and the key's
  /// own host puts the key back. This save runs as the key field is
  /// tapped, so the field is emptied before anything can be typed or
  /// pasted into it.
  bool _saveServerUrl() {
    final url = serverAddressFromField(_serverUrlController.text);
    if (serverAddressRefused(url)) {
      if (mounted) setState(() => _refusedEdit = true);
      return false;
    }
    if (serverAddressFieldRefuses(url)) {
      if (mounted) setState(() => _unusableEdit = true);
      return false;
    }
    _serverUrlEdited = false;
    final settings = widget.settings;
    // This page's own save, not one from elsewhere: the field keeps what
    // was typed, should the store report it within the call
    // ([_onSettingsChanged]).
    _addressSeen = url;
    settings.update(serverBaseUrl: url);
    if (!mounted) return true;
    // Read straight after the call, not after it completes: the store
    // takes the address (and binds a key saved before any address to it)
    // before its first await (AppSettings.setServerBaseUrl), in its own
    // form of it (trailing slashes dropped).
    _addressSeen = settings.serverBaseUrl;
    setState(() {
      _refusedEdit = false;
      _unusableEdit = false;
      _syncKeyField();
      _loginFollowsServer();
    });
    return true;
  }

  /// An action about to use the address ([_connectClaude], [_selectPlan])
  /// saves an edit still being typed first. Activating its row leaves the
  /// field its focus, whether by a finger (a pointer going down outside
  /// saves nothing) or by a screen reader (no pointer at all), so nothing
  /// else has saved it: with a screen reader, Connect Claude asked for the
  /// address the field showed (the U3 bug run 7 fixed) or went to the old
  /// server, and a plan's question named the old host (review 171).
  ///
  /// False when the edit was refused ([_saveServerUrl]): the action stops
  /// rather than go on with the old address while the field shows another.
  /// A Back held for such an edit ([_refusalUnsaid]) says so here too.
  bool _saveServerUrlEdit() {
    if (!_serverUrlEdited || _saveServerUrl()) return true;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(messageBar(_unusableEdit
          ? context.l10n.serverAddressInvalidField
          : context.l10n.errServerNeedsHttps));
    }
    return false;
  }

  Future<void> _refreshLoginState() async {
    if (!mounted) return;
    _loginAskLater?.cancel();
    _loginAbout = _loginSubject;
    final ask = ++_loginAsk;
    final probe = widget.serverLoginState;
    if (probe == null ||
        !_planActive ||
        widget.settings.serverBackend != 'claude') {
      return;
    }
    setState(() => _loginChecking = true);
    String? state;
    try {
      state = await probe();
    } catch (_) {
      state = null;
    }
    if (!mounted || ask != _loginAsk) return;
    setState(() {
      _loginState = state;
      _loginChecking = false;
    });
  }

  @override
  void dispose() {
    widget.settings.changes.removeListener(_onSettingsChanged);
    _loginAskLater?.cancel();
    // Leaving the page with an edit not saved yet saves it, once this
    // frame is done: a store notifying from here would rebuild its
    // listeners while the tree is locked.
    if (_serverUrlEdited) {
      final settings = widget.settings;
      final url = serverAddressFromField(_serverUrlController.text);
      // Never an address the app would send nothing to.
      if (!serverAddressRefused(url) && !serverAddressFieldRefuses(url)) {
        scheduleMicrotask(() => settings.update(serverBaseUrl: url));
      }
    }
    _serverUrlFocus.dispose();
    _keyController.dispose();
    _serverUrlController.dispose();
    super.dispose();
  }

  /// Picking a PLAN means: provider = the server, backend = that plan.
  Future<void> _selectPlan(String backend) async {
    final already = _planActive &&
        widget.settings.serverBackend == backend;
    if (already) return;
    HapticFeedback.selectionClick();
    // The question names the host the photos would go to.
    if (!_saveServerUrlEdit()) return;
    // The plan is the AI company behind the server: a new recipient while
    // Watch Camera Roll is on asks now (App Store 5.1.2(i)); Not now keeps
    // the previous plan or provider.
    if (!await confirmAiRecipientChange(context, widget.settings,
            provider: 'server', serverBackend: backend) ||
        !mounted) {
      return;
    }
    await widget.settings.update(serverBackend: backend);
    if (widget.settings.provider != 'server') {
      await widget.settings.update(provider: 'server');
    }
    if (!mounted) return;
    setState(() {
      _syncKeyField();
      _loginFollowsServer();
    });
  }

  /// The phone half of the server's Claude OAuth re-connect: fetch the
  /// OFFICIAL Anthropic authorize URL from our server, open it in the
  /// system browser (RFC 8252: never an in-app login form), then collect
  /// the pasted code and hand it back. No credential touches this device.
  ///
  /// It sends the server the upload key, then the authorization code the
  /// user pastes (the server hands it to `claude setup-token`), so it asks
  /// first, as every send does: before the first Allow, and after Stop
  /// Sharing, nothing goes to the server (ensureAiConsent; Not now says
  /// "Nothing was sent.").
  Future<void> _connectClaude() async {
    final start = widget.startClaudeAuth;
    final complete = widget.completeClaudeAuth;
    if (start == null || complete == null) return;
    if (!_saveServerUrlEdit()) return;
    // Nothing to sign in yet: the request needs the server's address and
    // upload key, and without them it only came back with an English
    // 'Set the server address and key first.' (U3). Said here instead,
    // without calling anything.
    if (widget.settings.serverBaseUrl.trim().isEmpty ||
        widget.settings.apiKey.trim().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(messageBar(context.l10n.connectNeedsServer));
      return;
    }
    // A saved address nothing is sent to: said here, nothing called.
    if (serverAddressRefused(widget.settings.serverBaseUrl)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(messageBar(context.l10n.errServerNeedsHttps));
      return;
    }
    if (serverAddressUnusable(widget.settings.serverBaseUrl)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(messageBar(context.l10n.errBadServerAddress));
      return;
    }
    // A key saved for another server is sent nowhere else: said here.
    if (serverKeyForOtherAddress(widget.settings)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(messageBar(context.l10n.errServerKeyOtherHost));
      return;
    }
    // A key no request can carry (core/server_transport.dart): said here,
    // before the sharing question, as the analyzer would refuse it.
    if (!serverKeySendable(widget.settings.apiKey.trim())) {
      ScaffoldMessenger.of(context)
          .showSnackBar(messageBar(context.l10n.errServerKeyUnsendable));
      return;
    }
    // Busy from the question on, so a second tap stacks no second dialog.
    setState(() => _authBusy = true);
    try {
      // After the address checks: the question names the host Connect
      // would reach, and a missing or refused address asks nothing.
      if (!await ensureAiConsent(context, widget.settings) || !mounted) {
        return;
      }
      final started = await start();
      if (!mounted) return;
      if (started.error != null || started.url == null) {
        final error = started.error;
        ScaffoldMessenger.of(context).showSnackBar(messageBar(error == null
            ? context.l10n.connectStartFailed
            : connectClaudeErrorText(context.l10n, error)));
        return;
      }
      // The dialog below calls the page Anthropic's, so it has to be.
      final link = claudeSignInLink(started.url!);
      if (link == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(messageBar(context.l10n.connectNotAnthropic));
        return;
      }
      final open = widget.openUrl ??
          (uri) => launcher.launchUrl(uri,
              mode: launcher.LaunchMode.externalApplication);
      final opened = await open(link);
      if (!mounted) return;
      if (!opened) {
        ScaffoldMessenger.of(context)
            .showSnackBar(messageBar(context.l10n.connectBrowserFailed));
        return;
      }
      final code = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          final ctrl = TextEditingController();
          return appAlertDialog(
            title: Text(ctx.l10n.connectDialogTitle),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(ctx.l10n.connectDialogBody),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('claudeAuthCodeField'),
                  controller: ctrl,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: ctx.l10n.connectCodeLabel,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(null),
                  child: Text(ctx.l10n.cancel)),
              FilledButton(
                key: const Key('claudeAuthSubmit'),
                onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
                child: Text(ctx.l10n.connect),
              ),
            ],
          );
        },
      );
      if (!mounted) return;
      if (code == null || code.isEmpty) return; // user cancelled
      final error = await complete(code);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(messageBar(error == null
          ? context.l10n.connectDone
          : connectClaudeErrorText(context.l10n, error)));
      unawaited(_refreshLoginState());
    } finally {
      if (mounted) setState(() => _authBusy = false);
    }
  }

  String _modelLabel(BuildContext context, String v) => switch (v) {
        'fable' => 'Fable',
        'opus' => 'Opus',
        'sonnet' => 'Sonnet',
        'haiku' => 'Haiku',
        _ => context.l10n.planChoiceDefault,
      };

  /// The ROW shows the bare level, like [_modelLabel] shows 'Opus'; the
  /// picker sheet keeps the explanatory 'High — most thorough' labels.
  /// The long label as the row value ellipsised in English beside a
  /// badge and chevron — 'Thinking e…  High — most thoro…' (loop find
  /// 2026-10-07, round 3).
  String _effortLabel(BuildContext context, String v) => switch (v) {
        'low' => context.l10n.planEffortLowShort,
        'medium' => context.l10n.planEffortMedium,
        'high' => context.l10n.planEffortHighShort,
        _ => context.l10n.planChoiceDefault,
      };

  /// One picker for both rows: the sheet lists (value, label) options
  /// with a checkmark on the current one; '' = server default.
  Future<void> _pickPlanValue({
    required String key,
    required String title,
    required String current,
    required List<(String, String)> options,
    required Future<void> Function(String) apply,
  }) async {
    final picked = await showChoiceSheet(
      context,
      title: title,
      keyPrefix: 'plan-$key',
      keyOf: (value) => value.isEmpty ? 'default' : value,
      current: current,
      options: options,
    );
    if (picked == null || !mounted) return;
    await apply(picked);
    if (mounted) setState(() {});
  }

  /// The server section's footer: what the server is, then how the saved
  /// address travels when it is not https://.
  String _serverFooter(AppLocalizations l) {
    final saved = widget.settings.serverBaseUrl;
    final note = serverAddressRefused(saved)
        ? l.serverNeedsHttpsFooter
        : !requireHttpsServer && isCleartextServerUrl(saved)
            ? l.serverHttpFooter
            : null;
    return note == null ? l.serverFooter : '${l.serverFooter}\n\n$note';
  }

  /// Saves the user's edit of the key field (per keystroke, as before; on
  /// Done and a tap outside only after an edit, [_keyEdited]) as the key
  /// for the address the field was filled at (SettingsStore
  /// .setServerKeyFromField): bound to its host, even the saved key itself
  /// pasted into the field left empty because it was saved for another
  /// host (the same server at a new address, as the row under the field
  /// makes it). Refused when the saved address is on another host than
  /// that one by now: the field is filled again. The page rebuilds so the
  /// line under the field follows.
  ///
  /// While the address field holds an edit it refused (not https://, or
  /// one it refuses on its own line), the saved address is not the one the
  /// field shows, and a key typed then is for the address in the field:
  /// the store refuses it when that names another host than the saved
  /// address's, so nothing typed for b.example is bound to a.example and
  /// sent there (review of the settings lane). With no host saved yet, the
  /// key is kept for the first address saved, as before.
  Future<void> _saveKey(String value) async {
    final filledAt =
        _serverUrlEdited && serverKeyHostOf(_keyFilledAt) != null
            ? serverAddressFromField(_serverUrlController.text)
            : _keyFilledAt;
    final saved = await widget.settings
        .setServerKeyFromField(value, filledAt: filledAt);
    if (!mounted) return;
    setState(() {
      if (!saved) _syncKeyField();
    });
  }

  void _keyChanged(String value) {
    _keyEdited = true;
    unawaited(_saveKey(value));
  }

  /// Done and a tap outside: the field again, if the user edited it.
  void _keyEditEnded(String value) {
    if (_keyEdited) unawaited(_saveKey(value));
  }

  /// The host the saved upload key was saved for, while the key field does
  /// not show it: another host than the saved address's, or any host while
  /// the address names none. Shown under the field, with the row that
  /// makes the key this address's (at an address naming a host). Null
  /// otherwise.
  String? get _keySavedForOtherHost {
    final s = widget.settings;
    return s.serverKeyForAddress.isEmpty ? s.serverKeyHost : null;
  }

  /// "Needs https://" under the field: a refused save, or the saved
  /// address (shown while the field holds it unedited).
  bool get _showNeedsHttps =>
      _refusedEdit ||
      (!_serverUrlEdited &&
          serverAddressRefused(widget.settings.serverBaseUrl));

  /// The line under the field for an edit it refused, or a saved address
  /// it would refuse (serverAddressFieldRefuses): one no request can be
  /// built on, or '…/api', which an older app saved and the app still
  /// sends to as typed (a 404 for every request, said as the address). A
  /// saved one with another path gets no line.
  bool get _showUnusable =>
      _unusableEdit ||
      (!_serverUrlEdited &&
          serverAddressFieldRefuses(widget.settings.serverBaseUrl));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = widget.settings;
    final keySavedFor = _keySavedForOtherHost;
    // A key saved without its server address: not the upload key, never in
    // the field; the row below makes it the address's, on the tap alone.
    final keyHostUnknown = settings.serverKeyHostUnknown;
    final addressHost = serverKeyHostOf(settings.serverBaseUrl);
    final page = GroupedPage(
      title: context.l10n.subPageTitle,
      children: [
        GroupedSection(
          header: context.l10n.planHeader,
          footer: context.l10n.planFooter,
          separatorInset: AppSpace.separatorInset,
          children: [
            for (final (backend, _, note) in kPlanChoices)
              GroupedRow(
                key: Key('planChoice-$backend'),
                title: serverPlanName(context.l10n, backend),
                value: noteLabel(context.l10n, note),
                selected: _planActive && settings.serverBackend == backend,
                showChevron: false,
                trailing: _planActive && settings.serverBackend == backend
                    ? Icon(Icons.check_rounded,
                        size: 20, color: context.colors.accent)
                    : const SizedBox(width: 20),
                onTap: () => _selectPlan(backend),
              ),
          ],
        ),
        if (_planActive) ...[
          GroupedSection(
            header: context.l10n.serverHeader,
            footer: _serverFooter(context.l10n),
            separatorInset: AppSpace.separatorInset,
            children: [
              cellField(TextField(
                key: const Key('serverUrlField'),
                controller: _serverUrlController,
                focusNode: _serverUrlFocus,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: cellFieldDecoration(
                  context,
                  labelText: context.l10n.serverAddressLabel,
                  hintText: 'https://your.server',
                ).copyWith(
                    errorText: _showNeedsHttps
                        ? context.l10n.serverNeedsHttpsField
                        : _showUnusable
                            ? context.l10n.serverAddressInvalidField
                            : null,
                    // The cell is the frame: the error line only, never
                    // the theme's outline (see cellFieldDecoration).
                    errorBorder: InputBorder.none,
                    focusedErrorBorder: InputBorder.none),
                // Saved when the edit is over ([_saveServerUrl]), not as
                // typed. The page is rebuilt at each keystroke: the text
                // decides whether Back is held ([_refusalUnsaid]).
                onChanged: (_) => setState(() {
                  _serverUrlEdited = true;
                  _refusedEdit = false;
                  _unusableEdit = false;
                }),
                onSubmitted: (_) => _saveServerUrl(),
                // A pointer going down outside leaves the edit going, as
                // before (the field keeps its focus, the keyboard stays
                // up), and saves nothing: a scroll or a tap beside the
                // field is not the end of the edit (review 171).
                onTapOutside: (_) {},
              )),
              cellField(TextField(
                key: const Key('serverUploadKeyField'),
                controller: _keyController,
                obscureText: true,
                autocorrect: false,
                onChanged: _keyChanged,
                onSubmitted: _keyEditEnded,
                onTapOutside: (_) => _keyEditEnded(_keyController.text),
                decoration: cellFieldDecoration(
                  context,
                  labelText: context.l10n.serverUploadKeyLabel,
                ).copyWith(
                    // Saved for another server, or without its server
                    // address: nothing is sent with it to the address above
                    // until it is that server's.
                    errorText: keySavedFor != null
                        ? context.l10n.serverKeyOtherHostField(keySavedFor)
                        : keyHostUnknown
                            ? context.l10n.serverKeyUnknownHostField
                            : null,
                    errorMaxLines: 3,
                    errorBorder: InputBorder.none,
                    focusedErrorBorder: InputBorder.none),
              )),
              if ((keySavedFor != null || keyHostUnknown) &&
                  addressHost != null)
                GroupedRow(
                  key: const Key('serverKeyUseHereRow'),
                  icon: Icons.key_outlined,
                  iconColor: scheme.primary,
                  title: context.l10n.serverKeyUseHere(addressHost),
                  showChevron: false,
                  onTap: () async {
                    await settings.bindServerKeyToAddress();
                    // The key is this address's now: back in the field.
                    if (mounted) setState(_syncKeyField);
                  },
                ),
              // The one way to delete a key kept without its server
              // address: its field is empty, so clearing it cannot, and an
              // iPhone keeps it in the Keychain after the app is deleted.
              if (keyHostUnknown)
                GroupedRow(
                  key: const Key('serverKeyRemoveKeptRow'),
                  icon: Icons.delete_outline,
                  iconColor: scheme.error,
                  title: context.l10n.serverKeyRemoveKept,
                  destructive: true,
                  showChevron: false,
                  onTap: () async {
                    await settings.removeServerKeyOfUnknownHost();
                    if (mounted) setState(_syncKeyField);
                  },
                ),
            ],
          ),
          if (settings.serverBackend == 'claude')
            GroupedSection(
              header: context.l10n.planTuningHeader,
              footer: context.l10n.planTuningFooter,
              children: [
                GroupedRow(
                  key: const Key('planModelRow'),
                  icon: Icons.auto_awesome_outlined,
                  iconColor: scheme.primary,
                  title: context.l10n.planModelRow,
                  value: _modelLabel(context, settings.serverModel),
                  onTap: () => _pickPlanValue(
                    key: 'model',
                    title: context.l10n.planModelRow,
                    current: settings.serverModel,
                    options: [
                      ('', context.l10n.planChoiceDefault),
                      ('fable', context.l10n.planModelFable),
                      ('opus', context.l10n.planModelOpus),
                      ('sonnet', context.l10n.planModelSonnet),
                      ('haiku', context.l10n.planModelHaiku),
                    ],
                    apply: (v) => settings.update(serverModel: v),
                  ),
                ),
                GroupedRow(
                  key: const Key('planEffortRow'),
                  icon: Icons.psychology_outlined,
                  iconColor: scheme.secondary,
                  title: context.l10n.planEffortRow,
                  value: _effortLabel(context, settings.serverEffort),
                  onTap: () => _pickPlanValue(
                    key: 'effort',
                    title: context.l10n.planEffortRow,
                    current: settings.serverEffort,
                    options: [
                      ('', context.l10n.planChoiceDefault),
                      ('low', context.l10n.planEffortLow),
                      ('medium', context.l10n.planEffortMedium),
                      ('high', context.l10n.planEffortHigh),
                    ],
                    apply: (v) => settings.update(serverEffort: v),
                  ),
                ),
              ],
            ),
          if (settings.serverBackend == 'claude' &&
              (_loginChecking || _loginState != null))
            GroupedSection(
              footer: context.l10n.serverLoginFooter,
              children: [
                GroupedRow(
                  key: const Key('serverLoginRow'),
                  icon: _loginState == 'token'
                      ? Icons.verified_user_outlined
                      : Icons.person_off_outlined,
                  iconColor: _loginState == 'token'
                      ? scheme.primary
                      : scheme.error,
                  title: context.l10n.serverLoginRow,
                  value: _loginChecking
                      ? context.l10n.serverLoginChecking
                      : switch (_loginState) {
                          'token' => context.l10n.serverLoginOk,
                          'none' => context.l10n.serverLoginMissing,
                          _ => context.l10n.serverLoginUnknown,
                        },
                ),
              ],
            ),
          if (settings.serverBackend == 'claude' &&
              widget.startClaudeAuth != null)
            GroupedSection(
              footer: context.l10n.connectClaudeFooter,
              children: [
                GroupedRow(
                  key: const Key('connectClaudeButton'),
                  icon: Icons.link,
                  iconColor: scheme.tertiary,
                  title: context.l10n.connectClaude,
                  trailing: _authBusy
                      ? const SmallSpinner()
                      : null,
                  onTap: _authBusy ? null : _connectClaude,
                ),
              ],
            ),
        ] else
          GroupedSection(
            footer: context.l10n.subInactiveFooter,
            children: const [],
          ),
      ],
    );
    final unsaid = _refusalUnsaid;
    return PopScope<Object?>(
      canPop: !unsaid,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _saveServerUrlEdit();
      },
      // While a page holds its pop, the iPhone's edge swipe is off and the
      // page hears nothing of it: a swipe is answered like Back here.
      child: GestureDetector(
        excludeFromSemantics: true,
        onHorizontalDragEnd: unsaid ? (_) => _saveServerUrlEdit() : null,
        child: page,
      ),
    );
  }
}

/// Connect Claude's failure [error] (ServerAnalyzer.startClaudeAuth or
/// completeClaudeAuth: core/server_transport.dart's kConnect* lines, the
/// address lines, or the server's own reason) in the app's language
/// (settings-4). It showed verbatim: English in the Chinese UI, and 'Could
/// not reach the server.' for a server that answered. A reason the app has
/// no line for is shown after a lead of its own.
String connectClaudeErrorText(AppLocalizations l, String error) {
  final answered = connectAnsweredStatusOf(error);
  return switch (error) {
    kConnectUnreachableMessage => l.connectUnreachable,
    kConnectKeyRejectedMessage => l.connectKeyRejected,
    kConnectCliMissingMessage => l.connectCliMissing,
    kConnectExpiredMessage => l.connectExpired,
    kConnectCodeRejectedMessage => l.connectCodeRejected,
    'Set the server address and key first.' => l.connectNeedsServer,
    _ when answered != null => l.connectServerAnswered(answered),
    _ when isServerCertificateMessage(error) => l.connectCertificateFailed,
    _ when isServerNeedsHttpsMessage(error) => l.errServerNeedsHttps,
    _ when isServerKeyOtherHostMessage(error) => l.errServerKeyOtherHost,
    _ when isServerKeyUnsendableMessage(error) => l.errServerKeyUnsendable,
    _ when isBadServerAddress(error) => l.errBadServerAddress,
    _ => l.connectFailedReason(error),
  };
}
