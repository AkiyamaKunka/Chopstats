/// The API-key connection type (user-designed IA, 2026-08-02 v2: each
/// connection type gets its OWN page). The vendors as a checkmark list;
/// the selected vendor's key + model configuration appears below it.
/// Pay-per-photo, key on this phone.
///
/// The key takes three taps: a button opens the page where the service makes
/// keys ([apiKeyPages]), Paste takes the copied key out of whatever came
/// with it, and the page asks the service whether the key works. Like every
/// send, that waits until the user has allowed sending to the service.
library;

import 'dart:async' show Timer, scheduleMicrotask, unawaited;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, HapticFeedback;
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../../../core/api_key_paste.dart';
import '../../../core/app_channel.dart' show photoLibraryInBuild;
import '../../../core/cjk_spacing.dart';
import '../../../core/contracts.dart'
    show AnalyzerService, KeyProbe, KeyProbeResult;
import '../../../core/mainland_edition.dart';
import '../../../services/analyzer/api_key_chars.dart';
import '../../ai_consent.dart';
import '../../services.dart' show SettingsStore;
import '../../l10n.dart';
import '../../large_text.dart';
import '../../theme/tokens.dart';
import '../../widgets/grouped.dart';
import '../../widgets/small_spinner.dart';
import 'api_key_status.dart';
import 'settings_kit.dart';
import 'provider_page.dart'
    show
        defaultModelFor,
        kApiKeyChoices,
        kCustomModelSentinel,
        kKnownModels,
        isCuratedModel,
        modelChoiceLabel,
        modelChoiceName,
        noteLabel,
        providerLabel;

/// Pops `true` when the user left it by Done, with a key that works.
class ApiKeyProviderPage extends StatefulWidget {
  const ApiKeyProviderPage(
      {super.key, required this.settings, this.analyzer, this.openUrl});
  final SettingsStore settings;

  /// Asks the service in use whether a key pasted or typed here works; null:
  /// no key is checked.
  final AnalyzerService? analyzer;

  /// Opens a page in the browser; null is the system's own way.
  final Future<bool> Function(Uri)? openUrl;

  @override
  State<ApiKeyProviderPage> createState() => _ApiKeyProviderPageState();
}

class _ApiKeyProviderPageState extends State<ApiKeyProviderPage> {
  late final TextEditingController _keyController;
  late final TextEditingController _modelController;
  final FocusNode _keyFocus = FocusNode();
  final FocusNode _modelFocus = FocusNode();
  late final Listenable _changes;
  late bool _customModel;

  /// The provider whose key and model the two fields hold. They are never
  /// saved as another's, and an empty key field never deletes another's key.
  late String _shownFor;

  /// Another provider is being chosen here ([_selectProvider]).
  bool _choosing = false;

  /// The provider a model typed into the Custom field and not saved yet
  /// was typed for; null when there is no such edit.
  String? _modelEditFor;

  /// Show the key while checking a paste (U5); hidden by default.
  bool _keyVisible = false;

  /// The key field's text before the last edit of it.
  String _keyText = '';

  /// On the key field and on the line under it, to bring them into view.
  final GlobalKey _keyFieldPlace = GlobalKey();
  final GlobalKey _statusPlace = GlobalKey();

  /// The line under the key field: the check under way, its answer, a tap on
  /// Paste that found no key, or a key of another service, which is not
  /// saved. At most one of them ([_forgetCheck]).
  bool _checking = false;
  KeyProbe? _answer;
  bool _nothingPasted = false;

  /// [_answer] is an earlier one, about the saved key: for a photo or words.
  bool _refusedBefore = false;

  /// Whose key it is, null when only the user can tell.
  ({String? provider, String key})? _othersKey;

  /// The key is saved and not checked: nothing may go to the service yet.
  bool _notAllowed = false;

  /// The question whether something may is open ([_check]).
  bool _asking = false;

  /// The key field was edited, and the edit is not over yet.
  bool _keyEdited = false;

  /// The key that needs no check: the one saved when the page was opened, or
  /// one that was found to work. Neither it nor a part of it, on the way to
  /// deleting it, is sent to the service.
  String _knownKey = '';

  /// The key a pasted one took the place of, while this page is open: a
  /// service shows a key only once, so it can be put back when the new one is
  /// refused.
  String? _replacedKey;

  /// The key asked about last: the same one is not asked about again on its
  /// own.
  String? _askedAbout;

  /// Counts the checks: an answer about a key that is no longer the one in
  /// the field is dropped.
  int _checkRun = 0;

  /// Asks a moment after a paste by the keyboard, or after the field was left.
  Timer? _typed;

  /// Whether the page was last drawn as the mainland edition's, which lists
  /// its own services only.
  bool _drawnForMainland = mainlandEdition;

  /// Whether the key comes before the list of services: for who has none yet,
  /// the button, Paste and what to do are then on the first screen of a small
  /// phone. In Chinese the list stays first, because the first service in it
  /// needs a VPN in mainland China. Settled once: the page does not change
  /// its order under a finger.
  late final bool _keyFirst = _apiActive &&
      !mainlandEdition &&
      widget.settings.apiKey.isEmpty &&
      Localizations.localeOf(context).languageCode != 'zh';

  bool get _apiActive => widget.settings.provider != 'server';

  @override
  void initState() {
    super.initState();
    _keyController = TextEditingController();
    _modelController = TextEditingController();
    _showProvider();
    _keyFocus.addListener(() {
      if (!_keyFocus.hasFocus && _keyEdited) _endKeyEdit(_shownFor);
    });
    _modelFocus.addListener(() {
      if (!_modelFocus.hasFocus) _saveModelEdit();
    });
    _changes = widget.settings.changes..addListener(_onSettingsChanged);
    // It stands below the list of services on most phones.
    if (_refusedBefore) _show(_statusPlace);
  }

  /// Fills the fields with the key and the model of the provider in use.
  void _showProvider() {
    final settings = widget.settings;
    _shownFor = settings.provider;
    _keyController.text =
        _keyText = _knownKey = _apiActive ? settings.apiKey : '';
    _keyEdited = false;
    _replacedKey = null;
    _forgetCheck();
    if (_apiActive && _knownKey.isNotEmpty && !mainlandEdition) {
      if (!apiKeySendable(_knownKey.trim())) {
        _answer = KeyProbe(KeyProbeResult.rejected,
            message: apiKeyUnsendableMessage(
                providerLabel(_shownFor), apiKeySites[_shownFor]!));
      } else if (settings.activeKeyRefused) {
        _answer = const KeyProbe(KeyProbeResult.rejected);
        _refusedBefore = true;
      }
    }
    _modelController.text = settings.model;
    _customModel = !isCuratedModel(settings.provider, settings.model);
    _modelEditFor = null;
  }

  /// Another provider can be in use without being chosen here: the App Store
  /// is another country's by now (AppSettings.setMainlandStore), or a setup
  /// link was confirmed over this page. The fields then show that one's. An
  /// edit under way ends: the keyboard still has the text of the one before,
  /// and the next key would put it back.
  void _onSettingsChanged() {
    if (!mounted || _choosing) return;
    if (widget.settings.provider == _shownFor) {
      // The same one in use, but the list of them can be another by now, and
      // the line under the key can name one that is no longer on it.
      if (_drawnForMainland != mainlandEdition) setState(_forgetCheck);
      return;
    }
    setState(_showProvider);
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// Saves [value], typed or shown as [provider]'s key, while that one is in
  /// use: the store saves the key of the provider in use.
  Future<void> _saveKey(String provider, String value) async {
    if (widget.settings.provider != provider) return;
    await widget.settings.update(apiKey: value.trim());
  }

  /// Nothing is said under the key field any more, and an answer still on
  /// its way is dropped.
  void _forgetCheck() {
    _typed?.cancel();
    _checkRun++;
    _checking = false;
    _answer = null;
    _refusedBefore = false;
    _nothingPasted = false;
    _othersKey = null;
    _notAllowed = false;
    _askedAbout = null;
  }

  /// Keeps the saved key, which another is about to replace. Not one that
  /// was just refused, and of several the first.
  void _keepReplacedKey(String next) {
    final old = widget.settings.apiKey.trim();
    if (old.length < apiKeyMinLength ||
        old == next ||
        _answer?.result == KeyProbeResult.rejected) {
      return;
    }
    _replacedKey ??= old;
  }

  /// How many characters of [now] an edit put in at once, [before] being the
  /// text until then: what is pasted over an old key counts whole.
  static int _newCharacters(String before, String now) {
    final most = before.length < now.length ? before.length : now.length;
    var start = 0;
    while (start < most && before[start] == now[start]) {
      start++;
    }
    var end = 0;
    while (end < most - start &&
        before[before.length - 1 - end] == now[now.length - 1 - end]) {
      end++;
    }
    return now.length - start - end;
  }

  /// Whether [text] is what is left of [key] after characters were deleted,
  /// or all of it.
  static bool _isPartOf(String key, String text) {
    var found = 0;
    for (var i = 0; i < key.length && found < text.length; i++) {
      if (key[i] == text[found]) found++;
    }
    return found == text.length;
  }

  /// The key field was edited, by typing or by the keyboard's own Paste,
  /// which brings along what was copied around the key.
  void _onKeyEdited(String provider, String value) {
    final pasted = _newCharacters(_keyText, value) >= apiKeyMinLength;
    _keyText = value;
    _keyEdited = true;
    final clean = pasted ? apiKeyFromPaste(value) : null;
    final key = clean ?? value.trim();
    if (clean != null && clean != value) {
      _keyText = clean;
      _keyController.value = TextEditingValue(
          text: clean,
          selection: TextSelection.collapsed(offset: clean.length));
    }
    // One service: no check, and no word about another one's key.
    if (_drawnForMainland) {
      unawaited(_saveKey(provider, key));
      return;
    }
    final others = isKeyOfAnother(key, provider);
    if (clean != null && !others) _keepReplacedKey(key);
    setState(() {
      _forgetCheck();
      if (others) _othersKey = (provider: apiKeyOwner(key), key: key);
    });
    if (_othersKey != null) {
      _show(_statusPlace);
      // Its first characters were saved as typed, before they said whose it
      // is.
      final settings = widget.settings;
      if (settings.provider == provider &&
          settings.apiKey.isNotEmpty &&
          key.startsWith(settings.apiKey)) {
        unawaited(_saveKey(provider, ''));
      }
      return;
    }
    unawaited(_saveKey(provider, key));
    // A whole key at once. A key typed by hand is asked about when the edit
    // is over ([_endKeyEdit]): a pause in it is not its end.
    if (clean != null) {
      _typed = Timer(const Duration(seconds: 1), () => _check(provider));
    }
  }

  /// The edit of the key field is over: Done on the keyboard, a tap anywhere
  /// else, or the focus gone.
  Future<void> _endKeyEdit(String provider, {bool done = false}) async {
    final edited = _keyEdited;
    _keyEdited = false;
    if (_othersKey != null) return;
    await _saveKey(provider, _keyController.text);
    if (!mounted ||
        !edited ||
        _isPartOf(_knownKey, _keyController.text.trim())) {
      return;
    }
    if (done || !aiConsentNeeded(widget.settings)) return _check(provider);
    if (!_checkable(provider, _keyController.text.trim())) return;
    // The question comes over the page, so the keyboard goes first, and the
    // tap that ended the edit does its own work: it may leave the page, open
    // a menu or choose another service.
    _keyFocus.unfocus();
    _typed?.cancel();
    _typed = Timer(const Duration(milliseconds: 400), () {
      if (!mounted || _asking) return;
      if ((ModalRoute.of(context)?.isCurrent ?? true) &&
          !_modelFocus.hasFocus) {
        unawaited(_check(provider));
      } else if (_checkable(provider, _keyController.text.trim())) {
        setState(() => _notAllowed = true);
      }
    });
  }

  /// Reads the clipboard, here and nowhere else on this page, and puts the
  /// key in it into the field.
  Future<void> _paste(String provider) async {
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      // Refused, or not a text.
    }
    if (!mounted || _shownFor != provider) return;
    final key = apiKeyFromPaste(text);
    if (key == null || isKeyOfAnother(key, provider)) {
      setState(() {
        _forgetCheck();
        if (key == null) {
          _nothingPasted = true;
        } else {
          _othersKey = (provider: apiKeyOwner(key), key: key);
        }
      });
      _show(_statusPlace);
      return;
    }
    _keepReplacedKey(key);
    await _takeKey(provider, key);
  }

  /// Puts back the key that a refused one took the place of.
  Future<void> _restoreKey(String provider, String key) {
    _replacedKey = null;
    return _takeKey(provider, key);
  }

  /// Puts [key] into the field, saves it and asks about it.
  Future<void> _takeKey(String provider, String key) async {
    _keyEdited = false;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _forgetCheck();
      _keyController.text = _keyText = key;
    });
    await _saveKey(provider, key);
    if (mounted) await _check(provider);
  }

  /// Chooses the service [key] belongs to, as a tap on its row does, with the
  /// same question where one is due, and takes the key there.
  Future<void> _takeKeyTo(String provider, String key) async {
    await _selectProvider(provider);
    if (!mounted || _shownFor != provider) return;
    await _takeKey(provider, key);
  }

  /// Whether [key], in the field, is one to ask [provider] about.
  bool _checkable(String provider, String key) =>
      widget.analyzer != null &&
      !mainlandEdition &&
      _othersKey == null &&
      key.length >= apiKeyMinLength &&
      !isKeyOfAnother(key, provider) &&
      widget.settings.provider == provider &&
      widget.settings.apiKey.trim() == key;

  /// Asks the service itself whether the saved key works: a request with the
  /// key and one word, the first step of Test This Provider. Nothing goes to
  /// a service the user has not allowed, so where that is still open, the
  /// question every first send asks comes before it; after Not now the line
  /// under the field has a button to ask again. Nothing waits for the answer:
  /// the key is saved before it, and the page can be left.
  Future<void> _check(String provider, {bool again = false}) async {
    _typed?.cancel();
    final settings = widget.settings;
    final key = _keyController.text.trim();
    if (_asking ||
        !_checkable(provider, key) ||
        (!again && key == _askedAbout)) {
      return;
    }
    _keyEdited = false;
    setState(() {
      _forgetCheck();
      _askedAbout = key;
    });
    final run = _checkRun;
    if (aiConsentNeeded(settings)) {
      FocusManager.instance.primaryFocus?.unfocus();
      _asking = true;
      final bool allowed;
      try {
        allowed = await ensureAiConsent(context, settings, sayDeclined: false);
      } finally {
        _asking = false;
      }
      if (!mounted || run != _checkRun || settings.provider != provider) {
        return;
      }
      if (!allowed) {
        setState(() => _notAllowed = true);
        _show(_statusPlace);
        return;
      }
    }
    setState(() => _checking = true);
    _show(_statusPlace);
    KeyProbe answer;
    try {
      // A photo may wait longer for its answer; here somebody looks at the
      // page. No answer in this time reads as no network.
      answer = await widget.analyzer!.probeKey(key).timeout(_checkDeadline,
          onTimeout: () => const KeyProbe(KeyProbeResult.rateLimited,
              message: 'No answer: network or service trouble.'));
    } catch (_) {
      answer = const KeyProbe(KeyProbeResult.unclear);
    }
    if (!mounted || run != _checkRun) return;
    if (answer.result == KeyProbeResult.ok) {
      _replacedKey = null;
      _knownKey = key;
      // As in Test This Provider: photos that waited for a working key go on.
      try {
        await settings.credentialsProven(reachedGeneration: true);
      } catch (_) {}
      if (!mounted || run != _checkRun) return;
    }
    setState(() {
      _checking = false;
      _answer = answer;
    });
    _show(_statusPlace);
  }

  static const _checkDeadline = Duration(seconds: 20);

  /// Another model is in use: what was said, or is being asked, is about the
  /// one before, unless it is about the key or the account alone. Doubao and
  /// Qwen turn an account away for one model (not activated, not open to the
  /// key), Google for all.
  void _checkNewModel(String provider) {
    final stale = switch (_answer?.result) {
      null => _checking,
      KeyProbeResult.rejected || KeyProbeResult.regionBlocked => false,
      KeyProbeResult.accountBlocked => provider != 'gemini',
      _ => true,
    };
    if (stale) unawaited(_check(provider, again: true));
  }

  /// Opens the page where [provider]'s keys are made. The key field is in
  /// view when the user is back with the key.
  Future<void> _openKeyPage(String provider) async {
    final address = apiKeyPages[provider]!;
    final open = widget.openUrl ??
        (uri) => launcher.launchUrl(uri,
            mode: launcher.LaunchMode.externalApplication);
    var opened = false;
    try {
      opened = await open(Uri.parse(address));
    } catch (_) {}
    if (!mounted) return;
    if (opened) {
      _show(_keyFieldPlace);
      return;
    }
    // The address itself, which can be copied, keeps the page in reach. The
    // bar leaves on its own, except under a screen reader.
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        persist: MediaQuery.accessibleNavigationOf(context),
        duration: const Duration(seconds: 8),
        content: Text(context.l10n.pageOpenFailed(address)),
        action: SnackBarAction(
            key: const Key('apiKeyPageCopy'),
            label: context.l10n.privacyCopyAction,
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: address)))));
  }

  /// Moves the page, once it is drawn, as little as shows [place] whole and
  /// clear of the home indicator. On most phones the key field is at the end
  /// of the first screen, and what is said about the key comes under it.
  void _show(GlobalKey place) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = place.currentContext?.findRenderObject();
      if (!mounted || box is! RenderBox || !box.hasSize) return;
      box.showOnScreen(
          rect: Rect.fromLTWH(0, 0, box.size.width,
              box.size.height + MediaQuery.paddingOf(context).bottom + 8),
          duration:
              AppMotion.of(context, const Duration(milliseconds: 200)),
          curve: Curves.easeOut);
    });
  }

  @override
  void dispose() {
    _typed?.cancel();
    _changes.removeListener(_onSettingsChanged);
    // Leaving the page with a model edit not saved yet saves it, once this
    // frame is done: a store notifying from here would rebuild its
    // listeners while the tree is locked (as the server page saves its
    // address).
    final model = _takeModelEdit();
    if (model != null) {
      final settings = widget.settings;
      final provider = settings.provider;
      scheduleMicrotask(() async {
        if (settings.provider == provider) await settings.update(model: model);
      });
    }
    _keyFocus.dispose();
    _modelFocus.dispose();
    _keyController.dispose();
    _modelController.dispose();
    super.dispose();
  }

  /// Saves the model typed into the Custom field once the edit is over:
  /// Done or a pointer going down outside the field, focus leaving it (for
  /// the key field above it, or a menu or dialog on top), another provider
  /// about to be chosen, or the page closing ([dispose]). A system Back, a
  /// screen reader's Back or a move into the key field sends neither Done
  /// nor a pointer outside, and the typed id was dropped (hunt
  /// 2026-12-12). Never per keystroke: each save bumps the credential
  /// revision and lifts the analysis pause, and the analyzers read the
  /// model at each request.
  Future<void> _saveModelEdit() async {
    final model = _takeModelEdit();
    if (model == null) return;
    await widget.settings.update(model: model);
    if (mounted) _checkNewModel(_shownFor);
  }

  /// The model typed and not saved yet, once; null when there is nothing
  /// to save. The field shows the model in use, so a visit that changed
  /// nothing (or changed it back) is no choice: saved, the default shown
  /// would be stored as one, and a later version's default would not reach
  /// this phone. An edit typed for a provider that is no longer the
  /// current one is dropped: the store saves the current provider's model.
  String? _takeModelEdit() {
    final editFor = _modelEditFor;
    _modelEditFor = null;
    if (editFor == null || widget.settings.provider != editFor) return null;
    final model = _modelController.text.trim();
    return model == widget.settings.model ? null : model;
  }

  Future<void> _selectProvider(String id) async {
    if (id == widget.settings.provider) return;
    HapticFeedback.selectionClick();
    // A model typed for the provider being left is that provider's: saved
    // while it is still the current one (a screen reader activates the
    // row with no pointer, so nothing else has saved it).
    if (_modelEditFor != null) {
      await _saveModelEdit();
      if (!mounted) return;
    }
    // A new AI recipient while Watch Camera Roll is on: ask now (App Store
    // 5.1.2(i)); Not now keeps the previous provider.
    if (!await confirmAiRecipientChange(context, widget.settings,
            provider: id, serverBackend: widget.settings.serverBackend) ||
        !mounted) {
      return;
    }
    _choosing = true;
    try {
      await widget.settings.update(provider: id);
    } finally {
      _choosing = false;
    }
    if (!mounted) return;
    // Key/model fields are provider-scoped: reload them from the newly
    // selected provider's stored values.
    setState(_showProvider);
    // The key is what comes next: on a small phone all of it is below the
    // list, and the tap seemed to do nothing. Under a screen reader the page
    // stays where the user is in it.
    if (_keyText.isEmpty && !MediaQuery.accessibleNavigationOf(context)) {
      _show(_keyFieldPlace);
    }
  }

  String _modelHelperText(BuildContext context) {
    final provider = widget.settings.provider;
    final model = defaultModelFor(provider);
    final l = context.l10n;
    return switch (provider) {
      'qwen' => l.modelHelperQwen(model),
      'doubao' => l.modelHelperDoubao(model),
      'glm' => l.modelHelperGlm(model),
      'deepseek' => l.modelHelperDeepseek(model),
      'openrouter' => l.modelHelperOpenrouter(model),
      _ => l.modelHelperDefault(model),
    };
  }

  /// How to get a key, while there is none, and what to know about the
  /// service's keys — the footer's job.
  String _keyFooter(BuildContext context) {
    final l = context.l10n;
    final provider = widget.settings.provider;
    // One service and no button above the field: the text names the place.
    if (_drawnForMainland && provider == 'qwen') {
      return l.apiKeyFooterQwenMainland;
    }
    final about = switch (provider) {
      'gemini' => l.apiKeyFooterGemini,
      'openai' => l.apiKeyFooterOpenai,
      'anthropic' => l.apiKeyFooterAnthropic,
      'qwen' => l.apiKeyFooterQwen,
      'doubao' => l.apiKeyFooterDoubao,
      'glm' => l.apiKeyFooterGlm,
      'deepseek' => l.apiKeyFooterDeepseek,
      'xai' => l.apiKeyFooterXai,
      'openrouter' => l.apiKeyFooterOpenrouter,
      _ => l.apiKeyFooterDefault,
    };
    final site = apiKeySites[provider];
    if (_drawnForMainland || site == null || _keyController.text.isNotEmpty) {
      return about;
    }
    final shown = addressText(context, site);
    return '${joinCjkSpaces(l.apiKeyHowTo(shown, providerLabel(provider)))}'
        '\n\n$about';
  }

  /// The way to the page where a key is made: the first thing to do without
  /// a key, and still there with one.
  Widget _getKeyButton(BuildContext context, String provider) {
    final label = Text(
        joinCjkSpaces(context.l10n.apiKeyGet(providerLabel(provider))),
        textAlign: TextAlign.center);
    const icon = Icon(Icons.open_in_new_rounded, size: 18);
    void open() => _openKeyPage(provider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpace.rowH, AppSpace.s8, AppSpace.rowH, AppSpace.s8),
      child: SizedBox(
        width: double.infinity,
        child: MergeSemantics(
          child: Semantics(
            link: true,
            child: _keyController.text.isEmpty
                ? FilledButton.icon(
                    key: const Key('apiKeyGet'),
                    onPressed: open,
                    iconAlignment: IconAlignment.end,
                    icon: icon,
                    label: label)
                : FilledButton.tonalIcon(
                    key: const Key('apiKeyGet'),
                    onPressed: open,
                    iconAlignment: IconAlignment.end,
                    icon: icon,
                    label: label),
          ),
        ),
      ),
    );
  }

  bool get _canPaste => !_drawnForMainland && _keyController.text.isEmpty;

  /// In large text Paste would leave the field's label half of the width: it
  /// is a row of its own then.
  bool _pasteBelow(BuildContext context) => _canPaste && isLargeText(context);

  Widget _pasteRow(BuildContext context, String provider) => Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.rowH, vertical: AppSpace.s8),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton.tonal(
              key: const Key('apiKeyPaste'),
              onPressed: () => _paste(provider),
              child: Text(context.l10n.apiKeyPaste)),
        ),
      );

  Widget _showKeyButton(AppLocalizations l) => IconButton(
        key: const Key('apiKeyVisibility'),
        tooltip: _keyVisible ? l.apiKeyHide : l.apiKeyShow,
        icon: Icon(_keyVisible
            ? Icons.visibility_off_outlined
            : Icons.visibility_outlined),
        onPressed: () => setState(() => _keyVisible = !_keyVisible),
      );

  /// The key field, with Paste in it while it is empty.
  Widget _keyField(BuildContext context, String provider) {
    final l = context.l10n;
    return KeyedSubtree(
      key: _keyFieldPlace,
      child: cellField(TextField(
        key: const Key('apiKeyField'),
        controller: _keyController,
        focusNode: _keyFocus,
        obscureText: !_keyVisible,
        autocorrect: false,
        // Show key turns obscuring off, and with it Android's
        // no-suggestions/password flags: the keyboard offered suggestions
        // and could learn the secret into its dictionary. Off for good,
        // shown or not.
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        // Saves as you type — a paste-then-switch-tab can never lose the
        // key.
        onChanged: (v) => _onKeyEdited(provider, v),
        onSubmitted: (_) => _endKeyEdit(provider, done: true),
        onTapOutside: (_) => _endKeyEdit(provider),
        decoration: cellFieldDecoration(
          context,
          labelText: l.apiKeyLabel(providerLabel(provider)),
        ).copyWith(
          // An empty field has no key to look at, only one to take.
          suffixIcon: _pasteBelow(context)
              ? null
              : _canPaste
              ? TextButton(
                  key: const Key('apiKeyPaste'),
                  onPressed: () => _paste(provider),
                  child: Text(l.apiKeyPaste),
                )
              : _drawnForMainland
              ? _showKeyButton(l)
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  // A new key goes over the old one: no need to clear it.
                  IconButton(
                    key: const Key('apiKeyReplace'),
                    tooltip: l.apiKeyPasteNew,
                    icon: const Icon(Icons.content_paste_rounded),
                    onPressed: () => _paste(provider),
                  ),
                  _showKeyButton(l),
                ]),
        ),
      )),
    );
  }

  /// The line under the key field; null when there is nothing to say.
  Widget? _keyStatus(BuildContext context, String provider) {
    final l = context.l10n;
    const key = Key('apiKeyStatus');
    if (_checking) {
      return KeyStatusRow(
          key: key, mark: const SmallSpinner(size: 20), title: l.apiKeyChecking);
    }
    Widget pasteButton() => FilledButton.tonal(
        key: const Key('apiKeyPasteAgain'),
        onPressed: () => _paste(provider),
        child: Text(l.apiKeyPaste));
    if (_nothingPasted) {
      return KeyStatusRow.news(context,
          key: key,
          news: KeyNews.wait,
          title: l.apiKeyPasteNothing,
          detail: l.apiKeyPasteNothingFix(apiKeySites[provider]!),
          // The empty field has its own.
          action: _keyController.text.isEmpty ? null : pasteButton());
    }
    if (_notAllowed) {
      return KeyStatusRow.news(context,
          key: key,
          news: KeyNews.wait,
          title: joinCjkSpaces(l.apiKeyNotAllowed(providerLabel(provider))),
          action: FilledButton.tonal(
              key: const Key('apiKeyCheck'),
              onPressed: () => _check(provider, again: true),
              child: Text(l.apiKeyCheck)));
    }
    if (_othersKey case (provider: null, key: _)) {
      return KeyStatusRow.news(context,
          key: key,
          news: KeyNews.wait,
          title: joinCjkSpaces(l.apiKeyNotOfThis(providerLabel(provider))),
          detail: l.apiKeyNotOfThisFix);
    }
    if (_othersKey case (provider: final owner?, key: final othersKey)) {
      return KeyStatusRow.news(context,
          key: key,
          news: KeyNews.wait,
          title: joinCjkSpaces(l.apiKeyOfOther(providerLabel(owner))),
          detail:
              joinCjkSpaces(l.apiKeyOfOtherNotSaved(providerLabel(provider))),
          action: FilledButton.tonal(
              key: const Key('apiKeySwitch'),
              onPressed: () => _takeKeyTo(owner, othersKey),
              child: Text(joinCjkSpaces(
                  l.apiKeySwitchTo(providerLabel(owner))))));
    }
    final answer = _answer;
    if (answer == null) return null;
    final verdict = keyVerdict(l,
        provider: provider,
        model: widget.settings.model,
        probe: answer,
        keepsPhotos: photoLibraryInBuild && widget.settings.watcherEnabled);
    return KeyStatusRow.news(context,
        key: key,
        news: verdict.news,
        title: verdict.title,
        detail: verdict.detail,
        action: switch (verdict.step) {
          null => null,
          KeyStep.done => FilledButton(
              key: const Key('apiKeyDone'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l.resultDone)),
          KeyStep.retry => FilledButton.tonal(
              key: const Key('apiKeyRetry'),
              onPressed: () => _check(provider, again: true),
              child: Text(l.retry)),
          // It can have been put right at the service since.
          KeyStep.paste when _refusedBefore && widget.analyzer != null => Wrap(
              spacing: AppSpace.s8,
              runSpacing: AppSpace.s8,
              children: [
                pasteButton(),
                FilledButton.tonal(
                    key: const Key('apiKeyCheck'),
                    onPressed: () => _check(provider, again: true),
                    child: Text(l.apiKeyCheck)),
              ]),
          KeyStep.paste => switch (_replacedKey) {
              null => pasteButton(),
              final old => Wrap(
                  spacing: AppSpace.s8,
                  runSpacing: AppSpace.s8,
                  children: [
                    pasteButton(),
                    FilledButton.tonal(
                        key: const Key('apiKeyRestore'),
                        onPressed: () => _restoreKey(provider, old),
                        child: Text(l.apiKeyRestore)),
                  ]),
            },
        });
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    // What is saved below is this one's: taken here, as another can be in
    // use by the time a key is typed or a menu choice arrives.
    final provider = _shownFor;
    final model = _customModel ? kCustomModelSentinel : settings.model;
    final mainland = _drawnForMainland = mainlandEdition;
    // The open menu marked the model in use by colour alone: VoiceOver
    // heard no item selected (C36), where every other choice list says it.
    Widget choice(String value, Widget child) =>
        Semantics(selected: value == model ? true : null, child: child);
    final providers = GroupedSection(
      header: context.l10n.apiProviderHeader,
      footer: mainland
          ? context.l10n.apiProviderFooterMainland
          : context.l10n.apiProviderFooter,
      separatorInset: AppSpace.separatorInset,
      children: [
        for (final (id, name, note) in kApiKeyChoices)
          if (!mainland || mainlandProviders.contains(id))
            GroupedRow(
              key: Key('providerChoice-$id'),
              title: name,
              // The notes tell the services apart by VPN and price.
              value: mainland ? null : noteLabel(context.l10n, note),
              selected: settings.provider == id,
              showChevron: false,
              trailing: settings.provider == id
                  ? Icon(Icons.check_rounded,
                      size: 20, color: context.colors.accent)
                  // At the largest sizes a long name needs the room.
                  : isLargeText(context)
                      ? null
                      : const SizedBox(width: 20),
              onTap: () => _selectProvider(id),
            ),
      ],
    );
    Widget keySection() => GroupedSection(
          header: context.l10n.apiKeyHeader,
          footer: _keyFooter(context),
          separatorInset: AppSpace.separatorInset,
          children: [
            if (!mainland) _getKeyButton(context, provider),
            _keyField(context, provider),
            if (_pasteBelow(context)) _pasteRow(context, provider),
            if (_keyStatus(context, provider) case final status?)
              KeyedSubtree(key: _statusPlace, child: status),
          ],
        );
    return GroupedPage(
      title: context.l10n.apiPageTitle,
      children: [
        if (_keyFirst && _apiActive) keySection(),
        providers,
        if (_apiActive) ...[
          if (!_keyFirst) keySection(),
          GroupedSection(
            header: context.l10n.modelHeader,
            footer: _customModel ? _modelHelperText(context) : null,
            separatorInset: AppSpace.separatorInset,
            children: [
              cellField(KeyedSubtree(
                key: ValueKey('modelPicker-${settings.provider}'),
                // Named as the header names it on screen: alone, the picker
                // read only its value ('gemini-3.8-flash, button') (C36).
                // Spoken only: a drawn label would repeat the header.
                child: Semantics(
                  label: context.l10n.modelHeader,
                  child: DropdownButtonFormField<String>(
                  key: const Key('modelPicker'),
                  isExpanded: true,
                  // Body text like every row: Material's titleMedium made
                  // the model read as a heading and cut its label short.
                  style: Theme.of(context)
                      .textTheme
                      .bodyLarge
                      ?.copyWith(color: context.colors.label),
                  initialValue: model,
                  decoration: cellFieldDecoration(context),
                  items: [
                    for (final (id, label)
                        in kKnownModels[settings.provider] ??
                            const <(String, String)>[])
                      DropdownMenuItem(
                          value: id,
                          child: choice(id,
                              Text(modelChoiceLabel(context.l10n, label)))),
                    DropdownMenuItem(
                        value: kCustomModelSentinel,
                        child: choice(kCustomModelSentinel,
                            Text(context.l10n.modelCustomRow))),
                  ],
                  // The closed picker shows the model's name on one line;
                  // the open menu has every label whole, notes included.
                  selectedItemBuilder: (context) => [
                    for (final (_, label)
                        in kKnownModels[settings.provider] ??
                            const <(String, String)>[])
                      Text(modelChoiceName(label),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(context.l10n.modelCustomRow,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                  onChanged: (v) async {
                    if (v == null || settings.provider != provider) return;
                    if (v == kCustomModelSentinel) {
                      setState(() => _customModel = true);
                      return;
                    }
                    // The pick replaces a custom edit not saved yet.
                    _modelEditFor = null;
                    await settings.update(model: v);
                    if (!mounted || _shownFor != provider) return;
                    setState(() {
                      _customModel = false;
                      _modelController.text = v;
                    });
                    _checkNewModel(provider);
                  },
                  ),
                ),
              )),
              if (_customModel)
                cellField(TextField(
                  key: const Key('modelField'),
                  controller: _modelController,
                  focusNode: _modelFocus,
                  autocorrect: false,
                  // Saved when the edit is over ([_saveModelEdit]), not as
                  // typed.
                  onChanged: (_) => _modelEditFor = provider,
                  onSubmitted: (_) => _saveModelEdit(),
                  onTapOutside: (_) => _saveModelEdit(),
                  decoration: cellFieldDecoration(
                    context,
                    labelText: context.l10n.modelCustomLabel,
                  ),
                )),
            ],
          ),
        ] else
          GroupedSection(
            footer: context.l10n.apiInactiveFooter,
            children: const [],
          ),
      ],
    );
  }
}
