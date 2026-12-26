/// The API-key connection type (user-designed IA, 2026-08-02 v2: each
/// connection type gets its OWN page). Six vendors as a checkmark list;
/// the selected vendor's key + model configuration appears below it.
/// Pay-per-photo, key on this phone.
library;

import 'dart:async' show scheduleMicrotask;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../../core/mainland_edition.dart';
import '../../ai_consent.dart';
import '../../services.dart' show SettingsStore;
import '../../l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/grouped.dart';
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

class ApiKeyProviderPage extends StatefulWidget {
  const ApiKeyProviderPage({super.key, required this.settings});
  final SettingsStore settings;

  @override
  State<ApiKeyProviderPage> createState() => _ApiKeyProviderPageState();
}

class _ApiKeyProviderPageState extends State<ApiKeyProviderPage> {
  late final TextEditingController _keyController;
  late final TextEditingController _modelController;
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

  /// Whether the page was last drawn as the mainland edition's, which lists
  /// its own services only.
  bool _drawnForMainland = mainlandEdition;

  bool get _apiActive => widget.settings.provider != 'server';

  @override
  void initState() {
    super.initState();
    _keyController = TextEditingController();
    _modelController = TextEditingController();
    _showProvider();
    _modelFocus.addListener(() {
      if (!_modelFocus.hasFocus) _saveModelEdit();
    });
    _changes = widget.settings.changes..addListener(_onSettingsChanged);
  }

  /// Fills the fields with the key and the model of the provider in use.
  void _showProvider() {
    final settings = widget.settings;
    _shownFor = settings.provider;
    _keyController.text = _apiActive ? settings.apiKey : '';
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
      // The same one in use, but the list of them can be another by now.
      if (_drawnForMainland != mainlandEdition) setState(() {});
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

  @override
  void dispose() {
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
    if (model != null) await widget.settings.update(model: model);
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

  /// Where the key comes from — the footer's job.
  String _keyFooter(BuildContext context) =>
      switch (widget.settings.provider) {
        'gemini' => context.l10n.apiKeyFooterGemini,
        'openai' => context.l10n.apiKeyFooterOpenai,
        'anthropic' => context.l10n.apiKeyFooterAnthropic,
        'qwen' => context.l10n.apiKeyFooterQwen,
        'doubao' => context.l10n.apiKeyFooterDoubao,
        'glm' => context.l10n.apiKeyFooterGlm,
        'deepseek' => context.l10n.apiKeyFooterDeepseek,
        'xai' => context.l10n.apiKeyFooterXai,
        'openrouter' => context.l10n.apiKeyFooterOpenrouter,
        _ => context.l10n.apiKeyFooterDefault,
      };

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
    return GroupedPage(
      title: context.l10n.apiPageTitle,
      children: [
        GroupedSection(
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
                      : const SizedBox(width: 20),
                  onTap: () => _selectProvider(id),
                ),
          ],
        ),
        if (_apiActive) ...[
          GroupedSection(
            header: context.l10n.apiKeyHeader,
            footer: _keyFooter(context),
            children: [
              cellField(TextField(
                key: const Key('apiKeyField'),
                controller: _keyController,
                obscureText: !_keyVisible,
                autocorrect: false,
                // Show key turns obscuring off, and with it Android's
                // no-suggestions/password flags: the keyboard offered
                // suggestions and could learn the secret into its
                // dictionary. Off for good, shown or not.
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                // Saves as you type — a paste-then-switch-tab can never
                // lose the key.
                onChanged: (v) => _saveKey(provider, v),
                onSubmitted: (v) => _saveKey(provider, v),
                onTapOutside: (_) => _saveKey(provider, _keyController.text),
                decoration: cellFieldDecoration(
                  context,
                  labelText: context.l10n
                      .apiKeyLabel(providerLabel(settings.provider)),
                ).copyWith(
                  suffixIcon: IconButton(
                    key: const Key('apiKeyVisibility'),
                    tooltip: _keyVisible
                        ? context.l10n.apiKeyHide
                        : context.l10n.apiKeyShow,
                    icon: Icon(_keyVisible
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined),
                    onPressed: () =>
                        setState(() => _keyVisible = !_keyVisible),
                  ),
                ),
              )),
            ],
          ),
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
