/// Dietary profile subpage (spec §1.3): the free-text preferences appended
/// to every photo-analysis prompt. One field, one footer — its own page so
/// the Settings root stays a list of STATE, not forms.
library;

import 'package:flutter/material.dart';

import '../../services.dart' show SettingsStore;
import '../../l10n.dart';
import '../../overflow_scroll_physics.dart';
import '../../theme/tokens.dart';
import '../../widgets/grouped.dart';
import '../../widgets/headings.dart' show sectionHeadingLevel;
import 'settings_kit.dart';

class ProfileSettingsPage extends StatefulWidget {
  const ProfileSettingsPage({super.key, required this.settings});
  final SettingsStore settings;

  @override
  State<ProfileSettingsPage> createState() => _ProfileSettingsPageState();
}

class _ProfileSettingsPageState extends State<ProfileSettingsPage> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller =
        TextEditingController(text: widget.settings.dietaryProfile);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save(String text) => widget.settings.update(dietaryProfile: text);

  /// [words] as a line of their own after what is there, saved like typed
  /// text.
  void _add(String words) {
    final before = _controller.text.trimRight();
    final text = before.isEmpty ? words : '$before\n$words';
    _controller.value = TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: text.length));
    _save(text);
  }

  /// Common habits to add with a tap, those not in the box already: an
  /// empty box left a new user to invent what helps an estimate.
  Widget _suggestions(BuildContext context) {
    final l = context.l10n;
    final written = _controller.text.toLowerCase();
    bool has(String words) => written.contains(words.toLowerCase());
    // One size or the other: both would tell the service opposite things.
    final sized = has(l.profileTipSmall) || has(l.profileTipLarge);
    final left = [
      for (final words in [
        l.profileTipVegetarian,
        l.profileTipLittleOil,
        l.profileTipNoSugar,
        if (!sized) ...[l.profileTipSmall, l.profileTipLarge],
        l.profileTipHalal,
      ])
        if (!has(words)) words,
    ];
    if (left.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          kGroupInset, AppSpace.sectionTop, kGroupInset, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.s16),
            child: Semantics(
              header: true,
              headingLevel: sectionHeadingLevel,
              child: Text(l.profileTipsHeader,
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(color: context.colors.secondaryLabel)),
            ),
          ),
          const SizedBox(height: AppSpace.s8),
          Wrap(
            spacing: AppSpace.s8,
            runSpacing: AppSpace.s8,
            children: [
              for (final words in left)
                FilledButton.tonalIcon(
                  key: Key('profileTip$words'),
                  onPressed: () => _add(words),
                  icon: const Icon(Icons.add),
                  label: Text(words),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GroupedPage(
      title: context.l10n.profilePageTitle,
      children: [
        GroupedSection(
          footer: context.l10n.profileFooter,
          children: [
            cellField(TextField(
              key: const Key('dietaryProfileField'),
              controller: _controller,
              maxLines: 5,
              // Scrolls inside itself only once its text runs past its
              // lines; until then a drag from it scrolls the page (iOS).
              scrollPhysics: const OverflowScrollPhysics(),
              onChanged: _save,
              decoration: cellFieldDecoration(
                context,
                hintText: context.l10n.profileHint,
              ),
            ), name: context.l10n.profilePageTitle),
          ],
        ),
        ValueListenableBuilder(
            valueListenable: _controller,
            builder: (context, _, _) => _suggestions(context)),
      ],
    );
  }
}
