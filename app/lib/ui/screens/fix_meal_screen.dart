/// Fix/delete meals by free text (spec §4 corrections), reached from the
/// Add-meal sheet. This USED to be a chat bar pinned to the bottom of
/// Today — the user's verdict (2026-07-31): delete the bar, fold the
/// feature into the one meals button. One entry point, zero standing
/// screen clutter.
library;

import 'package:flutter/material.dart';

import '../../core/contracts.dart';
import '../ai_consent.dart';
import '../meal_in_use.dart';
import '../nl_presenter.dart';
import '../overflow_scroll_physics.dart';
import '../l10n.dart';
import '../unit_text.dart';
import '../services.dart' show SettingsStore;
import '../large_text.dart';
import '../theme/tokens.dart';
import '../widgets/discard_guard.dart';
import '../widgets/grouped.dart' show scrollEndInset;
import '../widgets/headings.dart';
import '../widgets/reply_note.dart';
import '../widgets/small_spinner.dart';

class FixMealScreen extends StatefulWidget {
  final NlExecutor executor;

  /// For the AI consent before the request (and the last 7 days of meals
  /// it carries) leaves the phone. Required, so a call site cannot drop
  /// the question silently; tests that are about something else pass a
  /// FakeSettings, which allows every recipient.
  final SettingsStore settings;

  /// Every meal is held while a request is pending (design R6a): the model
  /// picks which meal a sentence fixes, so the restaurant assist waits
  /// until the correction has landed. Null: nothing to tell.
  final MealInUseRegistry? inUse;

  /// A request sent here and left with Back while it was on its way (back
  /// leaves at once then) lands after the screen has closed, and so after
  /// Today reloaded for it (openAddFlow's onChanged): Today showed the old
  /// totals until a tab switch (Android QA Q3). Called when such a request
  /// has changed a meal, whether it lands during the screen's exit
  /// transition or after it. Null: nothing to tell.
  final Future<void> Function()? onChangedAfterClose;
  const FixMealScreen(
      {super.key,
      required this.executor,
      required this.settings,
      this.inUse,
      this.onChangedAfterClose});

  @override
  State<FixMealScreen> createState() => _FixMealScreenState();
}

class _FixMealScreenState extends State<FixMealScreen> {
  final TextEditingController _controller = TextEditingController();
  bool _sending = false;
  bool _askingConsent = false;
  final List<String> _log = []; // requests that changed something, newest last

  /// The last request's replies that changed nothing (a refusal, an error,
  /// a question), kept on the page until the next request (U11).
  String? _note;
  final GlobalKey _noteKey = GlobalKey();

  /// A request typed and not sent (or not applied: the field keeps it
  /// then). A back gesture asks before it drops that; a field emptied by
  /// an applied request, or a request on its way (nothing typed is lost
  /// by leaving, and a server's answer can take 20 s), leaves freely.
  bool get _typed => !_sending && _controller.text.trim().isNotEmpty;
  bool _shownTyped = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_watchTyped);
  }

  void _watchTyped() {
    if (mounted && _typed != _shownTyped) setState(() {});
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending || _askingConsent) return;
    // App Store 5.1.2(i): permission for this AI recipient first.
    _askingConsent = true;
    final allowed = await ensureAiConsent(context, widget.settings);
    _askingConsent = false;
    if (!allowed || !mounted || _sending) return;
    setState(() => _sending = true);
    // Held until the executor returns: its write is done by then (a staged
    // delete only lands after the modal, through confirmPendingDelete).
    final hold = widget.inUse?.acquireAll();
    final changedAfterClose = widget.onChangedAfterClose;
    try {
      final List<NlReply> replies;
      try {
        replies = await widget.executor.handleText(text);
      } finally {
        hold?.release();
      }
      // Left during the send: the executor wrote the change by now (a
      // staged delete needs this screen's question, so it never lands).
      // Left means popped, not only unmounted: Back completes the push at
      // once, so Today reloads then, but the screen stays mounted through
      // its exit transition (450 ms with Android's predictive-back one,
      // 500 ms with iOS's Cupertino one), and a reply landing in it was
      // presented over Today and never reloaded it. The route stops being
      // active at the pop (a dialog on top leaves it active).
      if (!mounted || !(ModalRoute.of(context)?.isActive ?? true)) {
        if (changedAfterClose != null && replies.any((r) => r.applied)) {
          await changedAfterClose();
        }
        return;
      }
      // Sending ends when the executor returns; presentation (incl. the
      // blocking delete-confirmation modal) is not "sending".
      setState(() => _sending = false);
      // Only a request that changed something belongs under "Applied this
      // session": the list used to record every request BEFORE the
      // replies were read, so a cancelled delete, an invalid-index refusal
      // or an AI-contact error read as applied (loop find 2026-10-07).
      // Replies that changed nothing stay on the page (below the field)
      // instead of a 4-second snackbar: an error read as nothing at all
      // 6 s later (U11).
      final unchanged = <String>[];
      final changed = await presentNlReplies(context, widget.executor, replies,
          onNotApplied: (reply) => unchanged.add(reply.text));
      if (!mounted) return;
      _showNote(unchanged.isEmpty ? null : unchanged.join('\n\n'));
      // The field is cleared on the same condition. It used to be cleared
      // as soon as the executor returned, so "❌ 联系 AI 失败，请重试。", a
      // refusal or a cancelled delete asked the user to retry with the
      // sentence they typed already gone (loop find 2026-10-08). Nothing
      // can be typed in between: presentNlReplies awaits only modal
      // dialogs, never a snackbar.
      if (changed && mounted) {
        _controller.clear();
        setState(() => _log.add(text));
      }
    } catch (e) {
      // Executor is spec'd never to throw (§4.9), so what lands here is
      // mostly a confirmed delete whose write failed (presentNlReplies),
      // after the rest of the request was saved: the note does not ask
      // to send it again. It is one translated sentence, as on Day
      // detail (L4), and the request stays in the field. The log gets
      // the error's type only: a write's sqflite text carries the meal's
      // analysis, a parse error the AI's reply, and debugPrint stays in
      // release builds.
      debugPrint('Fix a meal: request failed (${e.runtimeType})');
      if (!mounted) return;
      // Not sending any more, so the note shows in the frame it is set in.
      _sending = false;
      _showNote(context.l10n.fixRequestFailed);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Sets the note and scrolls it into view: with the keyboard up it lands
  /// under it (the same fix as Describe's error, A15).
  void _showNote(String? note) {
    setState(() => _note = note);
    if (note == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _noteKey.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(target,
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.curve);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted =
        theme.textTheme.bodySmall?.copyWith(color: context.colors.secondaryLabel);
    final note = _note;
    _shownTyped = _typed;
    return DiscardChangesGuard(
      dirty: _shownTyped,
      child: Scaffold(
        appBar: AppBar(title: PageTitle(context.l10n.fixTitle)),
        // Scrollable for the same reason as AddTextScreen: autofocused
        // keyboard + multi-line refusal messages must never push the send
        // button off-screen.
        body: SingleChildScrollView(
          // More room on top at large text: the field's floating label rises
          // about 20 pt above it at AX5, past the 16-pt padding.
          // Its send button scrolls clear of a 3-button bar at large text
          // (scrollEndInset; none while the keyboard is up).
          padding: EdgeInsets.fromLTRB(
              AppSpace.gutter,
              isLargeText(context) ? AppSpace.s24 : AppSpace.gutter,
              AppSpace.gutter,
              scrollEndInset(context, AppSpace.gutter)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('fixMealField'),
                controller: _controller,
                maxLines: 3,
                // Scrolls inside itself only once its text runs past its
                // lines; until then a drag from it scrolls the page (iOS).
                scrollPhysics: const OverflowScrollPhysics(),
                autofocus: true,
                enabled: !_sending,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  labelText: context.l10n.fixLabel,
                  hintText: context.l10n.fixHint,
                ),
              ),
              // The instructions read as the field's footer, the way
              // Describe's help sits under its field.
              const SizedBox(height: AppSpace.s8),
              unitText(context.l10n, context.l10n.fixIntro, style: muted),
              const SizedBox(height: AppSpace.s4),
              // The old copy promised "the meal numbers match the Today
              // list". They do not: Today renders no numbers at all, and the
              // model resolves an index against a SEVEN-DAY window led by
              // earlier days — so "meal 2" could rewrite yesterday's lunch
              // (review 2026-07-31). Describing the dish is unambiguous.
              Text(context.l10n.fixNamingTip, style: muted),
              // Hidden while a new request runs: it answered the last one.
              if (note != null && !_sending) ...[
                const SizedBox(height: AppSpace.s12),
                ReplyNote(
                  key: _noteKey,
                  message: note,
                  textKey: const Key('fixMealNote'),
                ),
              ],
              const SizedBox(height: AppSpace.s16),
              FilledButton.icon(
                key: const Key('fixMealSend'),
                onPressed: _sending ? null : _send,
                icon: _sending
                    ? const SmallSpinner()
                    : const Icon(Icons.build_outlined),
                label: Text(_sending ? context.l10n.working : context.l10n.fixApply),
              ),
              if (_log.isNotEmpty) ...[
                const SizedBox(height: AppSpace.s24),
                Semantics(
                  header: true,
                  headingLevel: sectionHeadingLevel,
                  child: Text(context.l10n.fixAppliedHeader,
                      style: theme.textTheme.titleSmall
                          ?.copyWith(color: context.colors.secondaryLabel)),
                ),
                for (final line in _log.reversed)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: unitText(context.l10n, '• $line',
                        style: theme.textTheme.bodyMedium),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
