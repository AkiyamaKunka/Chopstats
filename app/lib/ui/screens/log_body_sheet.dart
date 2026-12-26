/// The Body tab's log sheet: logs or edits one day's weight and girth
/// measurements (waist / chest / hip). Split out of body_screen.dart.
///
/// Shown inside a GroupedSheet, which draws the title ('Log weight' /
/// 'Edit entry'), scrolls, and lifts the content above the keyboard — this
/// widget adds none of that itself.
///
/// Weight, which most people log every day, has the width of the sheet and
/// a large number; the girths, taken now and then, stand under it.
///
/// The date row at the top does not change the date here (U18): it hands
/// what the user typed to [LogBodySheet.onChangeDate], and the Body screen
/// picks the date and builds a NEW sheet for it, prefilled with that day.
/// One sheet is always one day, so the prefill that guards the full-row
/// measurements upsert and "cleared means delete" can never belong to
/// another day.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsService;

import '../../core/contracts.dart';
import '../../core/shared_generated.dart';
import '../l10n.dart';
import '../large_text.dart';
import '../meal_edit_logic.dart' show normalizeTypedNumber;
import '../theme/tokens.dart';
import '../unit_text.dart' show drawnUnits, unitText;
import '../units.dart';
import '../widgets/discard_guard.dart';
import '../widgets/grouped.dart' show GroupedCard, GroupedRow, cellColor;
import '../write_failure_text.dart';

/// App-only sanity bounds for girth values (cm). Weight uses the shared
/// parity bounds [SharedConstants.weightMinKg]/[SharedConstants.weightMaxKg].
const double kGirthMinCm = 20;
const double kGirthMaxCm = 300;

/// What the user typed and has not saved: each field's text where it
/// differs from the day's stored value, null where it does not. Carried to
/// a newly picked day that has no data, so changing the date does not
/// throw away a weight typed for the wrong day.
@immutable
class BodySheetDraft {
  const BodySheetDraft({this.weight, this.waist, this.chest, this.hip});
  final String? weight;
  final String? waist;
  final String? chest;
  final String? hip;

  /// Nothing typed: changing the date loses nothing.
  bool get isEmpty =>
      weight == null && waist == null && chest == null && hip == null;
}

/// Sheet body for logging or editing one day. Prefilled with the day's
/// existing values, so the DAO's full-row upsert preserves what the user
/// didn't touch — and clearing a field really clears it.
class LogBodySheet extends StatefulWidget {
  const LogBodySheet({
    super.key,
    required this.dao,
    required this.date,
    this.existingWeight,
    this.existing,
    this.imperial = false,
    this.onDelete,
    this.draft,
    this.weightNote,
    this.dateLabel,
    this.onChangeDate,
    this.onWrote,
    this.onPartlySaved,
    this.startTyping = false,
    this.justOpened = false,
  });
  final MealsDao dao;
  final String date;
  final double? existingWeight;
  final BodyMeasurements? existing;

  /// The Weight field takes the keyboard as the sheet opens, so logging a
  /// weight is Log, the number, Save. For the day the sheet opened on,
  /// with nothing stored: a day that has numbers, or one picked in the
  /// date row, is there to be looked at first. Never with a screen reader
  /// on, which reads the sheet's title first, nor at accessibility text
  /// sizes, where the number pad covers the hint and Save.
  final bool startTyping;

  /// The sheet has only just come up: a tap beside it is the second of the
  /// double tap that opened it, and does not close it.
  final bool justOpened;

  /// Typed values carried over from another day: a non-null field starts
  /// with this text instead of the stored value.
  final BodySheetDraft? draft;

  /// The line under the Weight field: given the weight in it (kg), or null
  /// while there is none, what is said of it. Null draws no line.
  final String? Function(double? kg)? weightNote;

  /// [date] for display ('Today', 'Oct 30'), shown in the date row.
  final String? dateLabel;

  /// The date row's tap, with what the user typed. Null (or no
  /// [dateLabel]) hides the row.
  final ValueChanged<BodySheetDraft>? onChangeDate;

  /// Display/input unit system; values are STORED metric either way.
  final bool imperial;

  /// For a day that already has data: asks, deletes the whole day and
  /// resolves true when it did (the sheet then closes). A delete that
  /// failed throws: the sheet says so and stays open. Null hides the
  /// Delete button. It is also the accessible way to delete a day.
  final Future<bool> Function()? onDelete;

  /// Told after each write that went through, also when a later one in
  /// the same save failed and the sheet stays open: closed then, however
  /// it closes, the screen still shows what was written.
  final VoidCallback? onWrote;

  /// A save failed after some of its writes went through (the weight
  /// written, the measurements not). Awaited before the sheet takes input
  /// again: the screen re-reads the day, so the sheet's Delete and its
  /// date row go by what is stored now, not by the values from before.
  final Future<void> Function()? onPartlySaved;

  @override
  State<LogBodySheet> createState() => _LogBodySheetState();
}

class _LogBodySheetState extends State<LogBodySheet> {
  late final TextEditingController _weight;
  late final TextEditingController _waist;
  late final TextEditingController _chest;
  late final TextEditingController _hip;
  String? _error;
  bool _saving = false;

  /// [LogBodySheet.onDelete] is running (its question, then the delete).
  /// A back gesture meanwhile is ignored: the delete's own pop closed the
  /// discard question instead of the sheet, which stayed on the deleted
  /// day, and Save then wrote the deleted values back (review 2026-11-13).
  bool _deleting = false;

  bool get _busy => _saving || _deleting;

  /// [LogBodySheet.startTyping], decided once, in the first build. A field
  /// whose `autofocus` turns true later can still take the keyboard, and a
  /// smaller text size, or VoiceOver turned off, while the sheet is open is
  /// not a wish to type.
  late final bool _startTyping = widget.startTyping &&
      !MediaQuery.accessibleNavigationOf(context) &&
      !isLargeText(context);

  /// Popped and still mounted for its exit transition: the user has left,
  /// and a pop from here takes the route below it, the Body page (h1213
  /// r3life-1). A write that finishes then is left as on a disposed sheet.
  /// Read only while [mounted].
  bool get _popped => !(ModalRoute.of(context)?.isActive ?? true);

  /// The stored values as the fields first show them: the baseline that
  /// tells typed text from an untouched prefill. A save that writes the
  /// weight moves its baseline to the text written ('' for a delete), see
  /// [_save]. The measurements write is a save's last: once it goes
  /// through, the sheet closes.
  late String _storedWeight = _fmt(widget.existingWeight, weightForDisplay);
  late final String _storedWaist =
      _fmt(widget.existing?.waistCm, girthForDisplay);
  late final String _storedChest =
      _fmt(widget.existing?.chestCm, girthForDisplay);
  late final String _storedHip = _fmt(widget.existing?.hipCm, girthForDisplay);

  @override
  void initState() {
    super.initState();
    final draft = widget.draft;
    _weight = TextEditingController(text: draft?.weight ?? _storedWeight);
    _waist = TextEditingController(text: draft?.waist ?? _storedWaist);
    _chest = TextEditingController(text: draft?.chest ?? _storedChest);
    _hip = TextEditingController(text: draft?.hip ?? _storedHip);
    for (final c in [_weight, _waist, _chest, _hip]) {
      c.addListener(_watchTyped);
    }
    _weightSeen = _weight.text;
    _weight.addListener(_tellNote);
  }

  /// The Weight field's text as last seen: its listener also hears the
  /// cursor move.
  late String _weightSeen;

  /// Runs from the last digit typed until [_sayNote].
  Timer? _noteTimer;

  /// Whether the weight's note is a live region now: how TalkBack, which
  /// takes no announcements, is told it.
  final ValueNotifier<bool> _noteLive = ValueNotifier(false);

  /// A screen reader stays on the field while a weight is typed, so it is
  /// told the note under it: a second after the last digit, not at each.
  void _tellNote() {
    if (_weight.text == _weightSeen) return;
    _weightSeen = _weight.text;
    _noteTimer?.cancel();
    _noteLive.value = false;
    _noteTimer = Timer(const Duration(seconds: 1), _sayNote);
  }

  void _sayNote() {
    // Saving, or the sheet has gone or stands under a question.
    if (!mounted || _busy) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final kg = _parseWeight().$1;
    final note = kg == null ? null : widget.weightNote?.call(kg);
    if (note == null) return;
    if (MediaQuery.maybeSupportsAnnounceOf(context) ?? false) {
      unawaited(SemanticsService.sendAnnouncement(
          View.of(context), note, Directionality.of(context)));
    } else {
      _noteLive.value = true;
    }
  }

  /// Whether the last build held back for typed values: a field edit that
  /// changes it rebuilds, so back (or a tap outside the sheet) asks before
  /// it drops them. Values carried over from another day count as typed.
  bool _shownTyped = false;

  void _watchTyped() {
    if (mounted && !_typed().isEmpty != _shownTyped) setState(() {});
  }

  /// The fields whose text is not the day's stored value.
  BodySheetDraft _typed() {
    String? typed(TextEditingController c, String stored) =>
        c.text.trim() == stored ? null : c.text.trim();
    return BodySheetDraft(
      weight: typed(_weight, _storedWeight),
      waist: typed(_waist, _storedWaist),
      chest: typed(_chest, _storedChest),
      hip: typed(_hip, _storedHip),
    );
  }

  void _changeDate() {
    // The keyboard would sit over the date picker. Unfocus the FIELD (its
    // scope then forgets it): FocusScope.of(context).unfocus() let the
    // sheet route remember the field and re-focus it, keyboard and all,
    // when the picker or the switch question closed.
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onChangeDate!(_typed());
  }

  String _fmt(double? metric, double Function(double, bool) toDisplay) =>
      metric == null ? '' : fmtBodyValue(toDisplay(metric, widget.imperial));

  @override
  void dispose() {
    _noteTimer?.cancel();
    _noteLive.dispose();
    _weight.dispose();
    _waist.dispose();
    _chest.dispose();
    _hip.dispose();
    super.dispose();
  }

  /// Parse one field → METRIC: (value, problem). Empty is a valid
  /// "no value". Bounds are metric (the shared parity bounds); the error
  /// message shows them in the DISPLAY unit. [existingMetric] guards
  /// round-trip drift: an untouched prefill keeps the stored value
  /// bit-for-bit instead of lb→kg'ing the rounded display text.
  ///
  /// Every comma is a decimal point. The text is read as the decimal pad
  /// types it in the phone's region, as the meal editor reads it
  /// ([normalizeTypedNumber]): '٨١٫٦' is 81.6 (r171 C19).
  (double?, String?) _parse(
      TextEditingController c,
      String label,
      double min,
      double max,
      double Function(double, bool) toMetricSpace, // input → metric
      double Function(double, bool) toDisplaySpace, // metric → display
      double? existingMetric) {
    final raw = c.text.trim().replaceAll(',', '.');
    if (raw.isEmpty) return (null, null);
    final text = normalizeTypedNumber(raw);
    if (existingMetric != null &&
        text == fmtBodyValue(toDisplaySpace(existingMetric, widget.imperial))) {
      return (existingMetric, null);
    }
    final typed = double.tryParse(text);
    // !isFinite: tryParse accepts the literals 'NaN'/'Infinity' (pasteable
    // even past a numeric keyboard). NaN then sails through the bounds
    // check (every comparison false) and clamp() returns the UPPER bound —
    // a fabricated 300 kg weigh-in (pressure-test find, 2026-08-03).
    if (typed == null || !typed.isFinite) {
      return (null, context.l10n.bodyErrNotNumber(label, raw));
    }
    final v = toMetricSpace(typed, widget.imperial);
    // The error message advertises 1-decimal DISPLAY bounds, so accept
    // anything that rounds into them (typing the advertised '66.1' lb
    // must not bounce off 30 kg), then clamp to the exact parity bounds
    // for storage.
    final tol = toMetricSpace(0.05, widget.imperial);
    if (v < min - tol || v > max + tol) {
      return (null,
          context.l10n.bodyErrBounds(
              label,
              fmtBodyValue(toDisplaySpace(min, widget.imperial)),
              fmtBodyValue(toDisplaySpace(max, widget.imperial))));
    }
    return (v.clamp(min, max).toDouble(), null);
  }

  /// The Weight field as [_parse] reads it.
  (double?, String?) _parseWeight() => _parse(
      _weight,
      context.l10n.bodyFieldWeight,
      SharedConstants.weightMinKg.toDouble(),
      SharedConstants.weightMaxKg.toDouble(),
      weightFromInput,
      weightForDisplay,
      widget.existingWeight);

  Future<void> _save() async {
    final l = context.l10n;
    final weightText = _weight.text.trim();
    final (kg, e1) = _parseWeight();
    final (waist, e2) = _parse(_waist, l.bodyWaist, kGirthMinCm,
        kGirthMaxCm, girthFromInput, girthForDisplay,
        widget.existing?.waistCm);
    final (chest, e3) = _parse(_chest, l.bodyChest, kGirthMinCm,
        kGirthMaxCm, girthFromInput, girthForDisplay,
        widget.existing?.chestCm);
    final (hip, e4) = _parse(_hip, l.bodyHip, kGirthMinCm, kGirthMaxCm,
        girthFromInput, girthForDisplay, widget.existing?.hipCm);
    final problem = e1 ?? e2 ?? e3 ?? e4;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final hadAnything = widget.existingWeight != null ||
        (widget.existing != null && !widget.existing!.isEmpty);
    if (kg == null && waist == null && chest == null && hip == null &&
        !hadAnything) {
      setState(() => _error = context.l10n.bodyErrEmpty);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    var wrote = false;
    // Only what was typed is written. A backup restored while the sheet is
    // open brings the day values that its fields do not show, and a waist
    // saved from here wiped the chest and the hip.
    final typed = _typed();
    try {
      // Weight: save or (when this edit cleared a previously present
      // value) delete — leaving the stale row would resurrect it on next
      // load.
      if (typed.weight == null) {
        // As stored.
      } else if (kg != null) {
        await widget.dao.saveBodyWeight(widget.date, kg, source: 'manual');
        wrote = true;
        widget.onWrote?.call();
      } else if (widget.existingWeight != null) {
        await widget.dao.deleteBodyWeight(widget.date);
        wrote = true;
        widget.onWrote?.call();
      }
      // Stored now as the field shows it ('' when deleted): if the write
      // below fails and the sheet stays open, back and the date row count
      // only the measurements as typed. Against the day as the sheet first
      // showed it, back asked about this weight and the date row took it
      // to another day (Android review 2026-11-19). The text itself, not
      // the stored value's display form: '81,6' is stored as 81.6.
      if (wrote) _storedWeight = weightText;
      // Measurements: full-row upsert, a field left alone as the day holds
      // it now; all-empty deletes (DAO contract).
      if (typed.waist != null || typed.chest != null || typed.hip != null) {
        final now =
            (await widget.dao.listBodyMeasurements(widget.date, widget.date))
                .firstOrNull;
        await widget.dao.saveBodyMeasurements(widget.date,
            waistCm: typed.waist == null ? now?.waistCm : waist,
            chestCm: typed.chest == null ? now?.chestCm : chest,
            hipCm: typed.hip == null ? now?.hipCm : hip);
        widget.onWrote?.call();
      }
    } catch (e) {
      // The sheet keeps what was typed, says so and can save again: it
      // stayed on 'Saving…' with Save and Delete disabled, and said
      // nothing. The log gets the error's type, never its text: sqflite's
      // text carries the statement's arguments, which are the weight and
      // girths just typed, and debugPrint stays in release builds.
      debugPrint('Body: save failed (${e.runtimeType})');
      // Still 'Saving…' until the day is re-read: a Delete or a date
      // change in between went by the values from before the save.
      if (wrote) await widget.onPartlySaved?.call();
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = writeFailedText(l, e, l.bodySaveFailed);
      });
      return;
    }
    if (mounted && !_popped) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final l = context.l10n;
    setState(() => _deleting = true);
    final bool deleted;
    try {
      deleted = await widget.onDelete!();
    } catch (e) {
      // Logged by the screen, which shows what is left. Said here, where
      // the user is looking: a snackbar would sit under the sheet.
      if (mounted) {
        setState(() {
          _deleting = false;
          _error = writeFailedText(l, e, l.bodyDeleteFailed);
        });
      }
      return;
    }
    if (!mounted || _popped) return;
    // The page reloaded already; false tells it not to reload again.
    if (deleted) {
      Navigator.pop(context, false);
    } else {
      setState(() => _deleting = false);
    }
  }

  /// What the sheet keeps in view under the line typed in the Weight field:
  /// the rest of the sheet, down to Save. The iPhone's decimal pad has no
  /// Return key, so Save has to show above it, and on a small phone the pad
  /// covered it. At 1.5x text, with an error of two lines above it, Save
  /// ends 230 pt under that line. In less room than this the field itself
  /// stays in view, with as much of the rest as fits.
  static const double _downToSave = 300;

  /// The typed weight's size.
  static const double _weightSize = 28;

  /// [below] is what stays in view under the line being typed
  /// (TextField.scrollPadding; 20 is the framework's own).
  Widget _field(
          TextEditingController controller, String key, String label,
          String unit,
          {bool autofocus = false,
          double below = 20,
          TextStyle? style,
          Widget? note}) =>
      TextField(
        key: Key(key),
        controller: controller,
        autofocus: autofocus,
        style: style,
        scrollPadding: EdgeInsets.fromLTRB(20, 20, 20, below),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          // Its name to a screen reader has the unit in words; the unit
          // drawn beside the number is no stop of its own.
          label: Text(label,
              overflow: TextOverflow.ellipsis,
              semanticsLabel: context.l10n.bodyFieldWithUnit(label, unit)),
          suffix: ExcludeSemantics(child: Text(unit)),
          helper: note,
          // In-sheet cell colour: the theme's page-cell fill is the dark
          // sheet's own colour, so a field there showed no fill at all.
          fillColor: cellColor(context),
        ),
      );

  TextStyle? _noteStyle(BuildContext context) => Theme.of(context)
      .textTheme
      .bodySmall
      ?.copyWith(color: context.colors.secondaryLabel);

  /// [LogBodySheet.weightNote], as the number is typed. Null at a first
  /// weigh-in, which has nothing to be compared with.
  Widget? _note(BuildContext context) {
    final note = widget.weightNote;
    if (note == null || note(null) == null) return null;
    return ListenableBuilder(
      listenable: Listenable.merge([_weight, _noteLive]),
      builder: (context, _) => Semantics(
        container: true,
        liveRegion: _noteLive.value,
        child: unitText(context.l10n, note(_parseWeight().$1) ?? '',
            key: const Key('bodySheetWeightNote'),
            style: _noteStyle(context)),
      ),
    );
  }

  /// What stays in view under the typed weight at accessibility sizes, in a
  /// field [width] wide: its note, which the number pad covered.
  double _downToNote(BuildContext context, double width) {
    final note = widget.weightNote?.call(_parseWeight().$1);
    if (note == null) return 20;
    // The theme's padding inside the field (14 pt at either side, 12 under
    // the number), the framework's 4 over the note, and 12 to the pad.
    return textHeight(
            context, drawnUnits(context.l10n, note), _noteStyle(context),
            width: width - 28) +
        12 +
        4 +
        12;
  }

  /// How many of the girth fields stand beside each other in [width]: all
  /// three where each shows its name, and a number with its unit, in full;
  /// else two; one at accessibility sizes, where a half-width field cut its
  /// label to 'We…' and hid the typed number behind its unit (A7).
  int _girthsPerRow(BuildContext context, double width) {
    if (isLargeText(context)) return 1;
    final l = context.l10n;
    final style = Theme.of(context).textTheme.bodyLarge;
    double wide(String text) => textWidth(context, text, style);
    // The theme's 14 pt inside the field at either side, and a little
    // between the number and its unit.
    final needed = 28 +
        [
          for (final name in [l.bodyWaist, l.bodyChest, l.bodyHip]) wide(name),
          wide('888.8') +
              AppSpace.s4 +
              wide(girthUnitLabel(widget.imperial)),
        ].reduce((a, b) => a > b ? a : b);
    return (width - 2 * AppSpace.s12) / 3 >= needed ? 3 : 2;
  }

  /// [fields] [perRow] to a row with 12-pt gaps both ways.
  static Widget _grid(List<Widget> fields, int perRow) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var r = 0; r < fields.length; r += perRow) ...[
            if (r > 0) const SizedBox(height: AppSpace.s12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < perRow; c++) ...[
                  if (c > 0) const SizedBox(width: AppSpace.s12),
                  Expanded(
                    child: r + c < fields.length
                        ? fields[r + c]
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ],
        ],
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.colors;
    final l = context.l10n;
    final girthUnit = girthUnitLabel(widget.imperial);
    final large = isLargeText(context);
    // At accessibility sizes the fields stand one under the other, and Save
    // is too far down to show with the first of them. The number is no
    // larger there: it is large already, and has to fit beside its unit.
    final note = _note(context);
    Widget weight({required bool plain, double below = _downToSave}) => _field(
        _weight, 'bodyWeightField', l.bodyFieldWeight,
        weightUnitLabel(widget.imperial),
        autofocus: _startTyping,
        below: below,
        style: plain
            ? null
            : context.nums.value.copyWith(
                fontSize: _weightSize, height: 1.2, color: colors.label),
        note: plain && !large ? null : note);
    final hint = Text(
      l.bodySheetMeasurements,
      style:
          theme.textTheme.bodySmall?.copyWith(color: colors.secondaryLabel),
    );
    final girths = [
      _field(_waist, 'bodyWaistField', l.bodyWaist, girthUnit),
      _field(_chest, 'bodyChestField', l.bodyChest, girthUnit),
      _field(_hip, 'bodyHipField', l.bodyHip, girthUnit),
    ];
    final onDelete = widget.onDelete;
    final dateLabel = widget.dateLabel;
    _shownTyped = !_typed().isEmpty;
    // Back waits while Save or Delete runs (busy); they pop with
    // Navigator.pop, which is never held. A drag down on the sheet's
    // handle closes it without asking (Flutter's modal sheet pops there
    // directly); see body_screen.dart.
    return DiscardChangesGuard(
      dirty: _shownTyped,
      busy: _busy || widget.justOpened,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppSpace.gutter, 0, AppSpace.gutter, AppSpace.s8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.onChangeDate != null && dateLabel != null) ...[
              // An in-sheet cell like the fields below it. GroupedRow reads
              // as one button, 'Date, Oct 30', and stacks the date under
              // the label at accessibility sizes.
              GroupedCard(
                margin: EdgeInsets.zero,
                child: GroupedRow(
                  key: const Key('bodySheetDateRow'),
                  icon: Icons.calendar_today_rounded,
                  title: l.bodySheetDate,
                  value: dateLabel,
                  onTap: _busy ? null : _changeDate,
                ),
              ),
              const SizedBox(height: AppSpace.s12),
            ],
            LayoutBuilder(builder: (context, constraints) {
              final perRow = _girthsPerRow(context, constraints.maxWidth);
              // Three rows of fields and the number pad leave Save no room
              // on a short phone: all four in two rows there, with the note
              // over them, where the hint was.
              if (perRow == 2 && MediaQuery.sizeOf(context).height < 700) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    note ?? hint,
                    const SizedBox(height: AppSpace.s16),
                    _grid([weight(plain: true), ...girths], 2),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (large)
                    // Its note has more lines or fewer as it is typed.
                    ValueListenableBuilder(
                      valueListenable: _weight,
                      builder: (context, _, _) => weight(
                          plain: true,
                          below: _downToNote(context, constraints.maxWidth)),
                    )
                  else
                    weight(plain: false),
                  const SizedBox(height: AppSpace.s16),
                  hint,
                  const SizedBox(height: AppSpace.s8),
                  _grid(girths, perRow),
                ],
              );
            }),
            if (_error != null) ...[
              const SizedBox(height: AppSpace.s12),
              Semantics(
                liveRegion: true,
                child: Text(_error!,
                    key: const Key('bodySheetError'),
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: colors.danger)),
              ),
            ],
            const SizedBox(height: AppSpace.s20),
            FilledButton(
              key: const Key('bodySheetSave'),
              onPressed: _busy ? null : _save,
              child: Text(_saving ? l.saving : l.save),
            ),
            if (onDelete != null) ...[
              const SizedBox(height: AppSpace.s8),
              TextButton(
                key: const Key('bodySheetDelete'),
                style: ButtonStyle(
                  foregroundColor: WidgetStateProperty.resolveWith((states) =>
                      states.contains(WidgetState.pressed)
                          ? colors.danger.withValues(alpha: 0.4)
                          : colors.danger),
                ),
                onPressed: _busy ? null : _delete,
                child: Text(l.delete),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
