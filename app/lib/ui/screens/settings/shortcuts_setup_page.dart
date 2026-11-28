/// Settings › Photos › Shortcuts automation (iPhone, iOS 16 and later,
/// 2026-11-28): how to have Shortcuts run Check new photos each time the
/// Camera closes, and whether Shortcuts has been running it.
///
/// WHY THIS EXISTS: iOS has no public way to wake an app when a photo is
/// taken. On 2026-11-27 a noon meal was logged at 23:05: no background turn
/// came all day. The Check new photos action (ios/Runner/
/// CheckNewPhotosIntent.swift) runs the background scan whenever Shortcuts
/// runs it, and a Shortcuts automation can run it when the Camera closes.
/// Nothing in the app can make that automation; the user adds it once, in
/// the Shortcuts app, and this page says how.
///
/// - What it is, and that it is optional: the same photos Watch Camera
///   Roll already sends, to the same AI service, only sooner.
/// - The status, from the action's last answer and the run records
///   (services/photo/shortcuts_runs.dart): not run from Shortcuts yet; the
///   last run, its time and the line Shortcuts showed; or no run for
///   [shortcutsQuietAfter], with a nudge to check the automation. Read
///   again each time the app comes back (from the Shortcuts app, most
///   likely).
/// - The steps, for the phone's iOS: iOS 27 adds an automation inside a
///   shortcut (Edit › Automation), iOS 26 and earlier in the Automation
///   list. The iOS 26 labels were read in the Shortcuts app of an iOS 26.2
///   simulator in English and Chinese; the iOS 27 ones come from Apple's
///   Shortcuts User Guide for iOS 27 (no Chinese edition yet: the Chinese
///   steps describe the controls they could not quote).
/// - An optional second automation at times of day, for photos the Camera
///   automation may not see (the Lock Screen camera, glasses imports).
///
/// Every step is one screen-reader stop with its number; the text wraps at
/// every size, and the colours are the grouped tokens in light and dark.
library;

import 'package:flutter/material.dart';

import '../../../services/photo/shortcuts_runs.dart';
import '../../format.dart' show phoneUses24HourClockIn;
import '../../intent_scan.dart'
    show checkNewPhotosLine, summaryOfShortcutsNote, summaryOfShortcutsRecord;
import '../../l10n.dart';
import '../../outcome_text.dart' show dayTimeLabel;
import '../../theme/tokens.dart';
import '../../widgets/grouped.dart';

class ShortcutsSetupPage extends StatefulWidget {
  const ShortcutsSetupPage({
    super.key,
    required this.action,
    required this.loadStatus,
    this.clock = DateTime.now,
  });

  /// What iOS said about the action: the iOS version picks the steps.
  final CheckPhotosAction action;

  /// The runs from Shortcuts (readShortcutsStatus).
  final Future<ShortcutsStatus> Function() loadStatus;
  final DateTime Function() clock;

  @override
  State<ShortcutsSetupPage> createState() => _ShortcutsSetupPageState();
}

class _ShortcutsSetupPageState extends State<ShortcutsSetupPage>
    with WidgetsBindingObserver {
  /// Null until first read.
  ShortcutsStatus? _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the Shortcuts app, where the user may just have added the
  /// automation and tried it: the status is read again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    ShortcutsStatus status;
    try {
      status = await widget.loadStatus();
    } catch (_) {
      status = ShortcutsStatus.none;
    }
    if (!mounted) return;
    setState(() => _status = status);
  }

  String _when(DateTime at) => dayTimeLabel(context.l10n, at.toLocal(),
      now: widget.clock(), use24h: phoneUses24HourClockIn(context));

  /// The status line; '…' while it is read.
  String _statusText(AppLocalizations l) {
    final status = _status;
    if (status == null) return '…';
    final last = status.lastAt;
    if (last == null) return l.shortcutsStatusNever;
    if (status.quietAt(widget.clock())) {
      return l.shortcutsStatusQuiet(_when(last));
    }
    final note = status.note;
    final record = status.record;
    final result = note != null
        ? checkNewPhotosLine(l, summaryOfShortcutsNote(note),
            onScreen: note.onScreen)
        : checkNewPhotosLine(l, summaryOfShortcutsRecord(record!));
    return l.shortcutsStatusLast(_when(last), result);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final action = l.checkPhotosActionName;
    final inShortcuts = widget.action.automationsInShortcuts;
    final steps = inShortcuts
        ? [
            l.shortcutsStep27Action(action),
            l.shortcutsStep27Trigger,
            l.shortcutsStep27Ask,
            l.shortcutsStep27Done,
          ]
        : [
            l.shortcutsStepOpen,
            l.shortcutsStepNew,
            l.shortcutsStepApp,
            l.shortcutsStepCamera,
            l.shortcutsStepClosed,
            l.shortcutsStepRun,
            l.shortcutsStepAction(action),
          ];
    return GroupedPage(
      title: l.shortcutsTitle,
      children: [
        GroupedSection(
          separatorInset: AppSpace.separatorInset,
          children: [
            _TextCell(
              key: const Key('shortcutsIntro'),
              texts: [l.shortcutsIntroWhy, l.shortcutsIntroWhat(action)],
              note: l.shortcutsIntroOptional,
            ),
          ],
        ),
        GroupedSection(
          header: l.shortcutsStatusHeader,
          separatorInset: AppSpace.separatorInset,
          children: [
            _TextCell(
                key: const Key('shortcutsStatus'),
                texts: [_statusText(l)]),
          ],
        ),
        GroupedSection(
          header: l.shortcutsStepsHeader,
          separatorInset: AppSpace.separatorInset,
          // iOS 16 to 18: the iOS 26 steps, whose Shortcuts app was read.
          footer: !inShortcuts && widget.action.iosMajor < 26
              ? l.shortcutsStepsOlderIos
              : null,
          children: [
            for (var i = 0; i < steps.length; i++)
              _StepCell(
                  key: Key('shortcutsStep${i + 1}'),
                  number: i + 1,
                  text: steps[i]),
          ],
        ),
        GroupedSection(
          header: l.shortcutsTimesHeader,
          separatorInset: AppSpace.separatorInset,
          children: [
            _TextCell(
                key: const Key('shortcutsTimes'),
                texts: [l.shortcutsTimesBody]),
          ],
        ),
        GroupedSection(
          key: const Key('shortcutsMore'),
          footer: l.shortcutsMoreFooter(action),
          children: const [],
        ),
      ],
    );
  }
}

/// A cell of plain text: [texts] in the body style, one paragraph each,
/// then an optional [note] in the secondary colour. It wraps at every text
/// size; nothing in it is cut.
class _TextCell extends StatelessWidget {
  const _TextCell({super.key, required this.texts, this.note});
  final List<String> texts;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final body = theme.textTheme.bodyLarge?.copyWith(color: colors.label);
    final quiet =
        theme.textTheme.bodyMedium?.copyWith(color: colors.secondaryLabel);
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.rowH, vertical: AppSpace.rowV),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < texts.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpace.s8),
            Text(texts[i], style: body),
          ],
          if (note != null) ...[
            const SizedBox(height: AppSpace.s8),
            Text(note!, style: quiet),
          ],
        ],
      ),
    );
  }
}

/// One numbered step: its number in the accent colour, then the text.
/// Merged into one screen-reader stop that reads the number first. The
/// numbers use the font's tabular figures: SF's own figures differ in
/// width, and "1." left its step's text 6 pt left of step 2's (simulator,
/// 2026-11-28).
class _StepCell extends StatelessWidget {
  const _StepCell({super.key, required this.number, required this.text});
  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final style = theme.textTheme.bodyLarge?.copyWith(color: colors.label);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.rowH, vertical: AppSpace.rowV),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$number.',
                style: style?.copyWith(
                    color: colors.accent,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()])),
            const SizedBox(width: AppSpace.s8),
            Expanded(child: Text(text, style: style)),
          ],
        ),
      ),
    );
  }
}
