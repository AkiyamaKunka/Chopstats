/// The Quick check card: what a photo cannot show, corrected with one tap.
/// Up to three questions, each with its answers beside each other and the
/// one in use selected: how much of the meal was eaten, how much oil and
/// sauce went in, how sweet the drink was. With the oil and the sugar
/// stands what the AI counted, so the user sees it before judging it.
///
/// core/meal_check_logic.dart works the numbers out. The card shows them and
/// hands its owner the whole new analysis to store; it asks no AI and sends
/// nothing. There is no Undo: the answer that was selected before is it.
library;

import 'dart:async' show Timer;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show AccessibilityFocusBlockType;
import 'package:flutter/services.dart' show HapticFeedback;

import '../../core/coerce.dart' show safeNumber;
import '../../core/contracts.dart' show MealSnapshot, MealsDao;
import '../../core/leftover_logic.dart' show rowNumber;
import '../../core/meal_check_logic.dart';
import '../format.dart' show formatKcal;
import '../l10n.dart';
import '../refresh_signal.dart' show signalMealsChanged;
import '../theme/tokens.dart';
import '../unit_text.dart';
import 'grouped.dart' show GroupedCard;
import 'headings.dart';

/// Whether [share] is a third, also as what is left beside two thirds.
bool _isThird(double share) => (share - 1 / 3).abs() < 1e-6;

/// [share] of a meal as it is drawn: ¼, ⅓, ½, ¾ or All.
String mealShareText(AppLocalizations l, double share) => switch (share) {
      0.25 => '¼',
      _ when _isThird(share) => '⅓',
      0.5 => '½',
      0.75 => '¾',
      >= 1 => l.mealCheckAteAll,
      _ => '${(share * 100).round()}%',
    };

/// [mealShareText] as a screen reader says it: 'half'.
String mealShareSpoken(AppLocalizations l, double share) => switch (share) {
      0.25 => l.mealCheckShareSpoken('quarter'),
      _ when _isThird(share) => l.mealCheckShareSpoken('third'),
      0.5 => l.mealCheckShareSpoken('half'),
      0.75 => l.mealCheckShareSpoken('threeQuarters'),
      >= 1 => l.mealCheckShareSpoken('all'),
      _ => mealShareText(l, share),
    };

/// The analysis a meal should have instead, with the answers tapped on the
/// card; null when they change nothing.
typedef MealCheckAnswers = Map<String, dynamic>? Function(
    Map<String, dynamic> analysis);

/// [MealCheckPanel.saveLate] for a meal of [dao]: worked out from the meal as
/// it is stored now, and told to every screen.
Future<void> saveMealCheckLate(
    MealsDao dao, int mealId, MealCheckAnswers answers) async {
  try {
    final now = await dao.mealSnapshot(mealId);
    final next = now == null ? null : answers(now.meal.analysis);
    if (now == null || next == null) return;
    if (await dao.updateMealAnalysisIfUnchanged(mealId,
        expectedRaw: now.rawAnalysis, analysis: next)) {
      signalMealsChanged();
    }
  } catch (e) {
    debugPrint('Quick check: a late answer was not saved (${e.runtimeType})');
  }
}

class MealCheckPanel extends StatelessWidget {
  const MealCheckPanel({
    super.key,
    required this.shown,
    required this.save,
    required this.saveLate,
    this.enabled = true,
    this.editFirst = false,
    this.onSaveFirst,
    this.margin = EdgeInsets.zero,
    this.now,
  });

  /// The meal as the screen shows it now: one the AI read from a photo. A
  /// meal typed by hand already says what went into it, and an old one does
  /// not mark its numbers as the user's.
  final MealSnapshot shown;

  /// Stores the whole analysis [shown] should have instead, only while the
  /// stored meal is still exactly [shown]. True: stored. False: nothing was
  /// stored. Either way it completes only once [shown] is the meal as it is
  /// by then, because the next answer is worked out from that.
  final Future<bool> Function(Map<String, dynamic> next) save;

  /// Stores the answers tapped while an earlier one was being stored, for a
  /// user who left the screen before that ended ([saveMealCheckLate]). They
  /// were drawn as selected, and no card is left to say they are not stored.
  final Future<void> Function(MealCheckAnswers answers) saveLate;

  /// False while the screen is busy with the meal: no answer can be tapped.
  final bool enabled;

  /// The form has unsaved changes: the answers wait for a save, and the card
  /// says so in its second line. It keeps its height: the form under it would
  /// move with the first letter typed.
  final bool editFirst;

  /// Saves those changes and stays on the screen, so the answers can be
  /// tapped: Save itself closes the page the card is on. Null: no button.
  final VoidCallback? onSaveFirst;

  /// Around the card; nothing is drawn, and no room taken, when there is
  /// nothing to ask.
  final EdgeInsetsGeometry margin;

  final DateTime Function()? now;

  /// Whether there is anything to ask about [analysis].
  static bool offers(Map analysis, DateTime now) =>
      readMealCheck(analysis, now: now).offered;

  // Another meal is another card: an answer tapped for one is never given to
  // the next.
  @override
  Widget build(BuildContext context) =>
      _Card(this, key: ValueKey(shown.meal.id));
}

class _Card extends StatefulWidget {
  const _Card(this.panel, {super.key});

  final MealCheckPanel panel;

  @override
  State<_Card> createState() => _CardState();
}

class _CardState extends State<_Card> {
  /// Answers tapped and not stored yet, the last one of each question. They
  /// show as selected from the tap on.
  final Map<MealCheckRow, double> _open = {};

  bool _saving = false;

  /// The line under the questions: the total before and after the last
  /// answers, or why they were not stored. It stands until the next one, so
  /// the card keeps its height from tap to tap.
  String? _line;

  /// The total [_line] ends with. The line goes when something else gives
  /// the meal another.
  num? _lineTotal;

  /// Counts the lines: the same words said again are a new line.
  int _lines = 0;

  /// A screen reader is told [_line] now. For [_tellFor] only: a live region
  /// is read out whenever it comes on screen, so one left standing would say
  /// an old total again each time a page over the card closes.
  bool _telling = false;
  Timer? _told;

  /// Long past a screen reader saying the line.
  static const _tellFor = Duration(seconds: 10);

  DateTime get _now => (widget.panel.now ?? DateTime.now)();

  @override
  void dispose() {
    _told?.cancel();
    super.dispose();
  }

  /// [analysis] with the answers in [_open]; null when they change nothing.
  Map<String, dynamic>? _answered(Map<String, dynamic> analysis) =>
      withMealCheck(
        analysis,
        share: _open[MealCheckRow.share],
        oil: _open[MealCheckRow.oil],
        sugar: _open[MealCheckRow.sugar],
        now: _now,
      );

  void _tap(MealCheckRow row, double answer) {
    HapticFeedback.selectionClick();
    setState(() => _open[row] = answer);
    if (!_saving) _store();
  }

  /// The screen is closing: it shows no newer meal any more. Read only while
  /// [mounted].
  bool get _leaving => !(ModalRoute.of(context)?.isActive ?? true);

  /// Stores the open answers, one save at a time. Those tapped while one
  /// runs wait for it and go together into the next, worked out from the
  /// meal as it is by then.
  Future<void> _store() async {
    _saving = true;
    num? before, after;
    String? problem;
    try {
      while (_open.isNotEmpty) {
        final shown = widget.panel.shown;
        final next = _answered(shown.meal.analysis);
        if (next == null) break;
        final sent = Map.of(_open);
        final saved = await widget.panel.save(next);
        // What the owner showed before it answered is here after this frame.
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || _leaving) {
          _open.removeWhere((row, answer) => sent[row] == answer);
          if (saved && _open.isNotEmpty) await widget.panel.saveLate(_answered);
          return;
        }
        if (!saved) {
          problem = widget.panel.shown.rawAnalysis == shown.rawAnalysis
              ? context.l10n.editorSaveFailed
              : context.l10n.editorSaveConflict;
          break;
        }
        // As the numbers were worked out from it: a quoted "700" is 700.
        // Null for a meal with no total, and there is no change to tell of.
        before ??= rowNumber(shown.meal.analysis['total_calories']);
        after = safeNumber(next['total_calories']);
        _open.removeWhere((row, answer) => sent[row] == answer);
      }
    } catch (_) {
      if (!mounted) return;
      problem = context.l10n.editorSaveFailed;
    }
    _told?.cancel();
    _told = Timer(_tellFor, () => setState(() => _telling = false));
    setState(() {
      _saving = false;
      _open.clear();
      _line = problem;
      _lineTotal = null;
      _lines++;
      _telling = true;
      if (problem == null && before != null && after != null) {
        final (was, now) = (formatKcal(before), formatKcal(after));
        if (was != now) {
          _line = context.l10n.mealNoteTotalChange(was, now);
          _lineTotal = after;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final panel = widget.panel;
    final analysis = panel.shown.meal.analysis;
    final check = readMealCheck(
        (_open.isEmpty ? null : _answered(analysis)) ?? analysis,
        now: _now);
    if (!check.offered) return const SizedBox.shrink();
    final l = context.l10n;
    final text = Theme.of(context).textTheme;
    final colors = context.colors;
    final muted = text.bodySmall?.copyWith(color: colors.secondaryLabel);
    final line = _saving ||
            _lineTotal == null ||
            _lineTotal == safeNumber(analysis['total_calories'])
        ? _line
        : null;
    // The numbers above were changed since, and are not saved: the total this
    // line tells of is not theirs. Its place stays, so nothing moves.
    final stale = panel.editFirst && _lineTotal != null;
    final title = Semantics(
      container: true,
      header: true,
      headingLevel: sectionHeadingLevel,
      child: Text(l.mealCheckTitle,
          style: text.titleMedium?.copyWith(color: colors.label)),
    );
    final card = GroupedCard(
      key: const Key('mealCheckPanel'),
      margin: panel.margin,
      padding: const EdgeInsets.all(AppSpace.cardPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (panel.editFirst && panel.onSaveFirst != null)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpace.s12,
              children: [
                title,
                TextButton(
                  key: const Key('mealCheckSaveFirst'),
                  onPressed: panel.enabled ? panel.onSaveFirst : null,
                  child: Text(l.mealCheckSaveFirst),
                ),
              ],
            )
          else
            title,
          const SizedBox(height: AppSpace.s2),
          IndexedStack(
            index: panel.editFirst ? 1 : 0,
            children: [
              Semantics(
                  container: true, child: Text(l.mealCheckHint, style: muted)),
              Semantics(
                  container: true,
                  child: Text(l.assistEditFirst,
                      key: const Key('mealCheckEditFirst'), style: muted)),
            ],
          ),
          _Questions(
            [
              if (check.canShare)
                _Question(
                  MealCheckRow.share,
                  l.mealCheckAte,
                  answers: [
                    for (final share in kMealCheckShares)
                      (share, mealShareText(l, share), mealShareSpoken(l, share)),
                  ],
                  selected: check.share,
                ),
              if (check.oil case final oil?)
                _Question.about(l, MealCheckRow.oil, l.mealCheckOil, oil, [
                  for (final (i, name) in [
                    l.mealCheckOilNone,
                    l.mealCheckOilLight,
                    l.mealCheckOilNormal,
                    l.mealCheckOilHeavy,
                  ].indexed)
                    (kMealCheckOils[i], name, name),
                ]),
              if (check.sugar case final sugar?)
                _Question.about(
                    l, MealCheckRow.sugar, l.mealCheckSugar, sugar, [
                  for (final (i, name) in [
                    l.mealCheckSugarNone,
                    '30%',
                    '50%',
                    '70%',
                    l.mealCheckSugarFull,
                  ].indexed)
                    (kMealCheckSugars[i], name, name),
                ]),
            ],
            onAnswer: panel.enabled && !panel.editFirst ? _tap : null,
          ),
          if (line != null) ...[
            const SizedBox(height: AppSpace.s12),
            // Drawn here too: the meal's own total may be scrolled off the
            // screen.
            Visibility(
              visible: !stale,
              maintainState: true,
              maintainAnimation: true,
              maintainSize: true,
              child: unitText(l, line,
                  key: const Key('mealCheckLine'),
                  style: text.bodyMedium?.copyWith(color: colors.label)),
            ),
          ],
        ],
      ),
    );
    // Always a Stack, so the card keeps its state as the told line comes and
    // goes; passthrough, so it gets the constraints it would have without.
    return Stack(
      fit: StackFit.passthrough,
      children: [
        // As large as the card, not on the drawn line: that can be scrolled
        // out of sight, and out of a screen reader's reach, when the first
        // question is answered at a large text size. Told, never landed on.
        if (_telling && line != null && !stale)
          Positioned.fill(
            key: ValueKey(_lines),
            child: Semantics(
              container: true,
              liveRegion: true,
              accessibilityFocusBlockType:
                  AccessibilityFocusBlockType.blockNode,
              label: line,
              child: const SizedBox.expand(),
            ),
          ),
        // The card's stops in a node of their own: beside one that covers
        // them all, they would lose their order.
        Semantics(container: true, explicitChildNodes: true, child: card),
      ],
    );
  }
}

/// One question: its name, what the AI counted, its answers.
class _Question {
  const _Question(this.row, this.name,
      {required this.answers, required this.selected})
      : counted = null,
        longest = null;

  _Question.about(AppLocalizations l, this.row, this.name,
      MealCheckAmount amount, this.answers)
      : selected = amount.choice ?? 1,
        counted = _countedText(l, amount.grams, amount.kcal),
        longest = _countedText(l, amount.mostGrams, amount.mostKcal);

  static String _countedText(AppLocalizations l, double grams, double kcal) =>
      l.mealCheckCounted('${grams.round()}', formatKcal(kcal));

  final MealCheckRow row;
  final String name;

  /// What the AI counted, for the answers in use; and with the most any
  /// answer gives, which no other answer has more digits than.
  final String? counted, longest;

  /// Each answer's value, as it is drawn, and as it is spoken.
  final List<(double, String, String)> answers;

  /// The answer in use; null when the meal holds none of them.
  final double? selected;
}

/// The least between an answer and the edge of its segment.
const double _kSegmentPad = 6;

/// The widest a segment gets beside its question.
const double _kSegmentWide = 72;

/// The least an answer is drawn at, of the size the user set.
const double _kLeastSize = 0.75;

/// The questions, all laid out one way: each beside its answers where every
/// one of them fits so, or each above its answers. Answers a little too wide
/// for their segments are drawn smaller, all by as much; those that would
/// shrink below [_kLeastSize] stand under each other instead.
///
/// What a question says the AI counted changes with every answer, and the
/// layout never does: it is made for the longest text there can be, so no
/// answer moves another from under the finger.
class _Questions extends StatelessWidget {
  const _Questions(this.questions, {required this.onAnswer});

  final List<_Question> questions;

  /// Null: no answer can be tapped.
  final void Function(MealCheckRow row, double answer)? onAnswer;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.colors;
    final name = text.bodyMedium?.copyWith(color: colors.label);
    final muted = text.bodySmall?.copyWith(color: colors.secondaryLabel);
    final tap = AppSpace.tapHeightOf(context);

    double widthOf(String text, TextStyle? style) =>
        _sizeOf(context, text, style).width;
    final digit = _widestDigit(context, muted);
    // The most each question can say was counted, as it is drawn.
    final longest = [
      for (final q in questions)
        if (q.longest case final longest?)
          drawnUnits(
              context.l10n, longest.replaceAll(RegExp('[0-9]'), digit))
        else
          null,
    ];
    final names = [for (final q in questions) widthOf(q.name, name)];
    final counts = [
      for (final t in longest) t == null ? 0.0 : widthOf(t, muted),
    ];
    final asked = [...names, ...counts].fold(0.0, math.max);
    // Of each question, its widest answer: the segments are all as wide.
    final answers = [
      for (final q in questions)
        [for (final (_, drawn, _) in q.answers) widthOf(drawn, text.labelLarge)]
            .fold(0.0, math.max),
    ];
    final most = questions.map((q) => q.answers.length).fold(0, math.max);

    return LayoutBuilder(builder: (context, box) {
      final beside = math.min(
          most * _kSegmentWide, box.maxWidth - asked - AppSpace.s12);
      final fits = questions.indexed.every((e) =>
          e.$2.answers.length * math.max(tap, answers[e.$1] + 2 * _kSegmentPad) <=
          beside);

      // A question's name with what the AI counted: under it, or, over the
      // full width of the card, on its line where the longest text fits
      // there too. It has the room of the longest text in both.
      Widget ask(int i, _Question q) {
        final asked = Text(q.name, style: name);
        final counted = q.counted, most = longest[i];
        if (counted == null || most == null) return asked;
        final told = unitText(context.l10n, counted, style: muted);
        if (!fits && names[i] + AppSpace.s12 + counts[i] <= box.maxWidth) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: asked),
              const SizedBox(width: AppSpace.s12),
              told,
            ],
          );
        }
        final room = _sizeOf(context, most, muted,
            maxWidth: fits
                ? box.maxWidth - beside - AppSpace.s12
                : box.maxWidth);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            asked,
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: room.height),
              child: told,
            ),
          ],
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, q) in questions.indexed) ...[
            const SizedBox(height: AppSpace.s12),
            if (fits)
              Row(children: [
                Expanded(child: MergeSemantics(child: ask(i, q))),
                const SizedBox(width: AppSpace.s12),
                SizedBox(
                    width: beside, child: _answers(context, q, answers[i])),
              ])
            else ...[
              MergeSemantics(child: ask(i, q)),
              const SizedBox(height: AppSpace.s4),
              _answers(context, q, answers[i],
                  under: box.maxWidth / q.answers.length <
                      _kLeastSize * answers[i] + 2 * _kSegmentPad),
            ],
          ],
        ],
      );
    });
  }

  /// The control with [q]'s answers, the widest of them [widest]: all in
  /// boxes of that width, so that they shrink as one.
  Widget _answers(BuildContext context, _Question q, double widest,
      {bool under = false}) {
    final l = context.l10n;
    final comma = l.localeName.startsWith('zh') ? '，' : ', ';
    final onAnswer = this.onAnswer;
    final selected = q.selected;
    return SegmentedButton<double>(
      key: Key('mealCheck_${q.row.name}'),
      // As wide as its box, which both layouts give a fixed width. Not by
      // expandedInsets: a control that turns from beside each other to
      // under each other while it is on screen keeps that, and is then
      // laid out without end.
      direction: under ? Axis.vertical : Axis.horizontal,
      showSelectedIcon: false,
      style: mealCheckSegmentStyle(
          context.colors, Theme.of(context).textTheme),
      segments: [
        for (final (value, drawn, spoken) in q.answers)
          ButtonSegment(
            value: value,
            label: Semantics(
              label: '${q.name}$comma$spoken',
              excludeSemantics: true,
              child: ConstrainedBox(
                constraints:
                    BoxConstraints(minHeight: AppSpace.tapHeightOf(context)),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SizedBox(
                      width: widest,
                      child: Text(drawn,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          softWrap: false),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
      selected: {?selected},
      emptySelectionAllowed: selected == null,
      onSelectionChanged:
          onAnswer == null ? null : (picked) => onAnswer(q.row, picked.single),
    );
  }

  /// The digit that takes the most room in [style].
  static String _widestDigit(BuildContext context, TextStyle? style) {
    var widest = '0', most = 0.0;
    for (var d = 0; d < 10; d++) {
      final width = _sizeOf(context, '$d', style).width;
      if (width > most) (widest, most) = ('$d', width);
    }
    return widest;
  }
}

/// The room [text] takes as a [Text] in [style], at the size and weight the
/// user set.
Size _sizeOf(BuildContext context, String text, TextStyle? style,
    {double maxWidth = double.infinity}) {
  final painter = TextPainter(
    text: TextSpan(
        text: text,
        style: MediaQuery.boldTextOf(context)
            ? style?.copyWith(fontWeight: FontWeight.bold)
            : style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  )..layout(maxWidth: maxWidth);
  final size = painter.size;
  painter.dispose();
  return size;
}

/// The answers' look: the one in use in the app's accent and heavier, the
/// others on the card. No answer is good or bad, so none is red or green.
/// Edit meal's multiples of a portion wear it too.
ButtonStyle mealCheckSegmentStyle(AppColors c, TextTheme text) => ButtonStyle(
      textStyle: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? text.labelLarge : text.bodyMedium),
      backgroundColor: WidgetStateProperty.resolveWith((s) =>
          !s.contains(WidgetState.selected)
              ? c.cell
              : s.contains(WidgetState.disabled)
                  ? c.fill
                  : c.accent),
      foregroundColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.disabled)
              ? c.secondaryLabel
              : s.contains(WidgetState.selected)
                  ? c.onAccent
                  : c.label),
      side: WidgetStateProperty.resolveWith((s) => BorderSide(
          color:
              s.contains(WidgetState.disabled) ? c.separator : c.outline)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.m))),
      padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: _kSegmentPad)),
      visualDensity: VisualDensity.standard,
      // The segments are as tall as a tap needs by themselves.
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
