/// The result sheet: one meal as it stands in the log, shown after a photo
/// picked in the app was logged. The photo, the meal's name and numbers
/// exactly as its card has them, every food with its portion and calories,
/// and two ways on: Edit meal, and Done. A tap on the photo shows it full
/// screen, and one on a food opens Edit meal at that food. Under the foods
/// stands the Quick check card (meal_check_panel.dart), when there is
/// anything to ask.
///
/// The meal is saved before the sheet opens, so there is nothing to lose
/// here: Done, a swipe down, a tap outside and Back are the same way out.
///
/// The sheet does not claim the meal ([MealInUseRegistry]): a restaurant
/// lookup answers seconds after the save, and MealAssist drops the answer
/// for a meal in use and does not ask again. It listens instead
/// ([mealsChangedSignal]) and shows whatever is written to the meal while
/// it is open.
library;

import 'dart:async' show unawaited;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/ai_numbers.dart' show hasAiNumbers;
import '../../core/coerce.dart' show safeFoodItems;
import '../../core/contracts.dart';
import '../../core/mainland_edition.dart';
import '../../core/name_portion.dart' show splitNamePortion;
import '../../services/analyzer/platform_decode.dart' show looksLikeJpeg;
import '../assist_view.dart';
import '../format.dart';
import '../l10n.dart';
import '../large_text.dart';
import '../refresh_signal.dart';
import '../screens/meal_editor_screen.dart';
import '../screens/meal_photo_screen.dart';
import '../services.dart';
import '../theme/tokens.dart';
import '../unit_text.dart';
import 'grouped.dart';
import 'meal_check_panel.dart'
    show MealCheckAnswers, MealCheckPanel, saveMealCheckLate;
import 'meal_parts.dart';
import 'portion_eaten.dart' show portionWithEaten;
import 'picked_photo_view.dart';
import 'reveal_highlight.dart' show mealRevealLine;
import 'spoken_line.dart';

/// What may ask one more question about the meal on the sheet, between its
/// foods and the buttons ([mealCheckSlot]). Built again whenever the meal
/// may have changed. Null when it has nothing to ask: nothing is drawn then,
/// not even a gap.
typedef MealResultSlot = Widget? Function(
    BuildContext context, MealResultSlotArgs args);

class MealResultSlotArgs {
  const MealResultSlotArgs(
      {required this.shown, required this.save, required this.saveLate});

  /// The meal exactly as the sheet shows it now.
  final MealSnapshot shown;

  /// Writes the whole analysis [shown] should have instead, only while the
  /// meal is still as [shown]. True: written, and the sheet shows it. False:
  /// nothing was written (the meal changed meanwhile, or is gone); the sheet
  /// has read it again, and the slot is built from what it is now.
  final Future<bool> Function(Map<String, dynamic> next) save;

  /// [MealCheckPanel.saveLate] for this meal.
  final Future<void> Function(MealCheckAnswers answers) saveLate;
}

/// The Quick check card as the sheet's slot.
Widget? mealCheckSlot(BuildContext context, MealResultSlotArgs args) =>
    MealCheckPanel.offers(args.shown.meal.analysis, DateTime.now())
        ? MealCheckPanel(
            shown: args.shown,
            save: args.save,
            saveLate: args.saveLate,
            margin: const EdgeInsets.fromLTRB(
                kGroupInset, AppSpace.s12, kGroupInset, 0),
          )
        : null;

/// Opens the result sheet on [stored] and returns once it has closed: any
/// meal in the log, whether or not a photo was just picked for it. What
/// lies under the sheet is the caller's to close.
///
/// [photo] is the picked photo; without it the picture is the meal's own.
/// [title] is 'Meal logged' unless given. [note] is one more line about the
/// meal, under its numbers: with a few foods, the end of the list is out of
/// view when the sheet opens. [startAtSlot] opens the sheet scrolled down to
/// [accuracySlot], for a user who asked for that and not for the meal.
///
/// [onLogSeparately] is for a photo that only looks like the meal's: the
/// sheet then has "Log as a separate meal", and calls it as it closes for
/// that.
Future<void> showMealResultSheet(
  BuildContext context, {
  required UiServices services,
  required MealSnapshot stored,
  VoidCallback? onLogSeparately,
  IntakePhoto? photo,
  String? title,
  String? note,
  MealResultSlot? accuracySlot = mealCheckSlot,
  bool startAtSlot = false,
}) =>
    // As showGroupedSheet opens a sheet; MealResultSheet builds the
    // GroupedSheet itself, because what stands in it changes while it is
    // open.
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      builder: (_) => MealResultSheet(
        key: const Key('mealResultSheet'),
        services: services,
        stored: stored,
        onLogSeparately: onLogSeparately,
        photo: photo,
        title: title,
        note: note,
        accuracySlot: accuracySlot,
        startAtSlot: startAtSlot,
      ),
    );

/// The result sheet as Quick check's chip on Today opens it: under that
/// name, and at the card.
Future<void> showMealCheckSheet(BuildContext context,
        {required UiServices services, required MealSnapshot stored}) =>
    showMealResultSheet(context,
        services: services,
        stored: stored,
        title: context.l10n.mealCheckTitle,
        startAtSlot: true);

class MealResultSheet extends StatefulWidget {
  const MealResultSheet({
    super.key,
    required this.services,
    required this.stored,
    this.onLogSeparately,
    this.photo,
    this.title,
    this.note,
    this.accuracySlot,
    this.startAtSlot = false,
  });

  final UiServices services;
  final MealSnapshot stored;
  final VoidCallback? onLogSeparately;
  final IntakePhoto? photo;
  final String? title;
  final String? note;
  final MealResultSlot? accuracySlot;
  final bool startAtSlot;

  @override
  State<MealResultSheet> createState() => _MealResultSheetState();
}

class _MealResultSheetState extends State<MealResultSheet> {
  late MealSnapshot _shown = widget.stored;

  /// The meal's stored thumbnail, on hand before the larger picture.
  late final Future<Uint8List?>? _small =
      widget.services.thumbs?.thumbFor(widget.stored.meal);

  /// The meal's photo itself as the library gives it, read once: for the
  /// sheet when no photo was just picked, and for a look at it full screen.
  late final Future<Uint8List?>? _itself =
      widget.services.thumbs?.viewFor(widget.stored.meal);

  int get _id => widget.stored.meal.id;

  /// The newest read of the meal, and its number: only the newest one is
  /// shown.
  Future<void> _reading = Future.value();
  int _reads = 0;

  /// The meal was deleted while the sheet was open.
  bool _gone = false;

  bool _editing = false;
  bool _closed = false;

  /// Where the slot stands, once it is drawn.
  final GlobalKey _slotAt = GlobalKey();

  @override
  void initState() {
    super.initState();
    mealsChangedSignal.addListener(_onMealsChanged);
    // A change after the caller's read and before this line told nobody.
    _onMealsChanged();
    if (widget.startAtSlot) {
      // On the first frame the sheet is still under the screen: nobody sees
      // it scroll.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final slot = _slotAt.currentContext;
        if (slot != null) unawaited(Scrollable.ensureVisible(slot));
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // On top again once what was open over the sheet has closed: the meal
    // may have gone meanwhile.
    final onTop = ModalRoute.isCurrentOf(context) ?? false;
    if (_gone && onTop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _close();
      });
    }
  }

  @override
  void dispose() {
    mealsChangedSignal.removeListener(_onMealsChanged);
    super.dispose();
  }

  void _onMealsChanged() => _reading = _read();

  Future<void> _read() async {
    final turn = ++_reads;
    final MealSnapshot? now;
    try {
      now = await widget.services.dao.mealSnapshot(_id);
    } catch (_) {
      return; // what is shown stays; the next change reads again
    }
    if (!mounted || turn != _reads) return;
    if (now == null) {
      _gone = true;
      _close();
      return;
    }
    final read = now;
    setState(() => _shown = read);
  }

  /// Closes the sheet: once, and never what is open over it.
  void _close() {
    if (_closed || !_onTop) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  /// The slot's write ([MealResultSlotArgs.save]), of a meal shown as
  /// [shown].
  Future<bool> _save(MealSnapshot shown, Map<String, dynamic> next) async {
    var written = false;
    try {
      written = await widget.services.dao.updateMealAnalysisIfUnchanged(_id,
          expectedRaw: shown.rawAnalysis, analysis: next);
    } catch (e) {
      debugPrint('Result sheet: a correction was not saved '
          '(${e.runtimeType})');
    }
    // Answered once the sheet shows the meal as it is now. The write tells
    // every screen, this one among them.
    if (written) {
      signalMealsChanged();
    } else if (mounted) {
      _onMealsChanged();
    }
    await _reading;
    return written;
  }

  bool get _onTop => ModalRoute.of(context)?.isCurrent ?? false;

  /// The photo full screen, over the copy of it that [shown] on the sheet.
  /// The picked file only when it is a JPEG ([PickedPhotoView.bytes]).
  void _openPhoto(Uint8List shown) {
    if (!_onTop) return;
    final picked = widget.photo?.bytes;
    unawaited(MealPhotoScreen.open(context,
        small: shown,
        photo: () async => picked != null && looksLikeJpeg(picked)
            ? picked
            : await _itself));
  }

  /// The full editor over the sheet, as Today opens it, or at one food
  /// ([MealEditorScreen.openItem]) or at the note to the AI. A Save or a Delete there closes the
  /// sheet too; Back returns to it.
  Future<void> _edit({int? openItem, bool openNote = false}) async {
    if (_editing || _closed || !_onTop) return;
    _editing = true;
    final services = widget.services;
    final changed =
        await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(
      builder: (_) => MealEditorScreen(
        dao: services.dao,
        meal: _shown.meal,
        inUse: services.mealInUse,
        assist: services.restaurantAssist,
        settings: services.settings,
        noteCorrector: noteCorrectorOf(services.executor),
        usual: services.usualFoods,
        mealsChanged: mealsChangedSignal,
        similarPhotos: services.similarPhotos,
        thumbs: services.thumbs,
        openItem: openItem,
        openNote: openNote,
      ),
    ));
    _editing = false;
    services.thumbs?.evict(_id); // deleted or re-dated: the cache must not lie
    // Back too: the editor's own cards write the meal at once (a restaurant
    // suggestion accepted), and the sheet reads it again.
    signalMealsChanged();
    if (mounted && changed == true) _close();
  }

  /// What was logged, for a screen reader: the sheet opens on its handle,
  /// and the name and the calories are stops further down. Worded as the
  /// snackbar of a photo that was logged, with the day when that is not
  /// today.
  String _logged() {
    final l = context.l10n;
    final meal = _shown.meal;
    final summary = mealRevealLine(l, meal);
    return meal.date == isoDate(DateTime.now())
        ? l.outcomeSavedMsg(summary)
        : l.outcomeSavedOnDayMsg(context.friendlyDay(meal.date), summary);
  }

  @override
  Widget build(BuildContext context) {
    final meal = _shown.meal;
    final sheet = GroupedSheet(
      title: widget.title ?? context.l10n.outcomeSaved,
      headOnOneLine: isLargeText(context) && widget.title == null,
      subtitle: '${context.friendlyDay(meal.date)} ${context.clock(meal.time)}',
      // At large text Edit meal is the end of the page ([_content]): the two
      // over each other took half of the screen, and no food was in view.
      footer: _SheetButtons(
          onEdit: isLargeText(context) ? null : _edit, onDone: _close),
      children: [Builder(builder: _content)],
    );
    // Under a title of its own the sheet shows a meal that was in the log.
    if (widget.title != null) return sheet;
    return Stack(
      fit: StackFit.passthrough,
      children: [sheet, OpeningLine(_logged)],
    );
  }

  Widget _content(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final shown = _shown;
    final meal = shown.meal;
    final foods = safeFoodItems(meal.analysis);
    final note = widget.note;
    final slot = widget.accuracySlot?.call(
        context,
        MealResultSlotArgs(
            shown: shown,
            save: (next) => _save(shown, next),
            saveLate: (answers) =>
                saveMealCheckLate(widget.services.dao, _id, answers)));
    final large = isLargeText(context);
    final photo = widget.photo == null && meal.imageHash.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(
                kGroupInset, AppSpace.s8, kGroupInset, 0),
            child: PickedPhotoView(
              key: const Key('mealResultPhoto'),
              assetId: widget.photo?.assetId ?? '',
              bytes: widget.photo?.bytes,
              library: widget.services.photoLibrary,
              large: widget.photo == null ? _itself : null,
              small: _small,
              onOpen: _openPhoto,
              height: _photoHeight(context),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!large) ?photo,
        GroupedCard(
          key: const Key('mealResultCard'),
          child: _MealNumbers(meal.analysis, onReview: _edit),
        ),
        // At large text what was found comes first: the photo, which the
        // user has just taken, filled the screen with the title.
        if (large) ?photo,
        for (final (key, line) in [
          // As in Edit meal, in the mainland edition.
          if (mainlandEdition && hasAiNumbers(meal))
            ('aiNumbersLine', l.aiNumbersMainland),
          if (note != null) ('mealResultNote', note),
        ])
          Padding(
            // Where a section's footer stands under its cells.
            padding: const EdgeInsets.fromLTRB(
                kGroupInset + AppSpace.footerSide,
                AppSpace.cellsToFooter,
                kGroupInset + AppSpace.footerSide,
                0),
            child: unitText(
              l,
              line,
              key: Key(key),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: colors.secondaryLabel),
            ),
          ),
        if (widget.onLogSeparately case final logSeparately?)
          // As Edit meal has it, beside the similar photos it counts.
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  kGroupInset, AppSpace.s4, kGroupInset, 0),
              child: TextButton.icon(
                key: const Key('mealResultLogSeparately'),
                onPressed: () {
                  logSeparately();
                  _close();
                },
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                label: Text(l.editorSimilarLogSeparately),
              ),
            ),
          ),
        if (foods.isNotEmpty)
          GroupedSection(
            header: l.editorItemsHeader,
            separatorInset: AppSpace.separatorInset,
            children: [
              for (final (i, food) in foods.indexed)
                _FoodRow(
                    key: Key('mealResultItem$i'),
                    meal: meal.analysis,
                    food: food,
                    onTap: () => _edit(openItem: i)),
            ],
          ),
        if (slot != null)
          KeyedSubtree(
            key: _slotAt,
            child: KeyedSubtree(
                key: const Key('mealResultAccuracySlot'), child: slot),
          ),
        // What is wrong said in a sentence, which was Edit meal and a long
        // scroll away. The note itself is written, sent and checked there.
        if (noteCorrectorOf(widget.services.executor) != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  kGroupInset, AppSpace.s4, kGroupInset, 0),
              child: TextButton.icon(
                key: const Key('mealResultNoteToAi'),
                onPressed: () => _edit(openNote: true),
                icon: const Icon(Icons.auto_fix_high_outlined, size: 18),
                label: Text(l.mealNoteHeader),
              ),
            ),
          ),
        if (large)
          Padding(
            padding: const EdgeInsets.fromLTRB(
                kGroupInset, AppSpace.s12, kGroupInset, 0),
            child: _EditButton(onPressed: _edit),
          ),
      ],
    );
  }

  /// A fifth of the screen: enough to know the plate by (a tap shows all of
  /// it), and on a phone the numbers, a few foods and the first lines of the
  /// slot are in view with it. The least of that where the text needs the
  /// room.
  static double _photoHeight(BuildContext context) => isLargeText(context)
      ? 120
      : (MediaQuery.sizeOf(context).height * 0.2).clamp(120.0, 180.0);
}

/// The meal's name with its calories beside it, its macro chips and the
/// restaurant assist's chip. The total is the largest number of the sheet:
/// it is what the photo was taken for, and as a chip it was smaller than
/// each food's. It stands over the foods' own, which end at the same side.
class _MealNumbers extends StatelessWidget {
  const _MealNumbers(this.analysis, {required this.onReview});

  final Map<String, dynamic> analysis;

  /// The restaurant chip's tap: 'tap to review' opens the editor here as on
  /// Today, where the whole card takes the tap.
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final assist = AssistView.of(analysis).chipText(l);
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final name = Text(
      mealDescription(analysis, fallback: l.nlUnnamedMeal),
      key: const Key('mealResultName'),
      style: theme.textTheme.titleMedium?.copyWith(color: colors.label),
    );
    // '~700 kcal', the unit smaller than the number.
    final said = '~${l.kcalAmount(displayTotalCalories(analysis))}';
    final kcal = said.lastIndexOf(displayTotalCalories(analysis)) +
        displayTotalCalories(analysis).length;
    final unit = said.substring(kcal);
    final big = AppNumerals.of(context)
        .large
        .copyWith(color: colors.label, fontSize: 22, height: 28 / 22);
    final small = theme.textTheme.bodyMedium?.copyWith(color: colors.label);
    final total = Text.rich(
      key: const Key('mealResultTotal'),
      TextSpan(
          text: said.substring(0, kcal),
          children: [TextSpan(text: unit, style: small)]),
      style: big,
      maxLines: 1,
      softWrap: false,
    );
    // As wide as four digits need: an answer of the Quick check under it
    // that takes the meal over 1,000 leaves the name its lines, and the
    // answers where the finger is.
    final beside = textWidth(context, '~0,000', big) +
        textWidth(context, unit, small);
    final room = MediaQuery.sizeOf(context).width -
        2 * (kGroupInset + AppSpace.s12);
    return Padding(
      // The chip's touch height is more than the chip's own: that is its
      // room below.
      padding: EdgeInsets.fromLTRB(AppSpace.s12, AppSpace.s12, AppSpace.s12,
          assist == null ? AppSpace.s12 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Under the name where it would leave that a few letters a line.
          if (isLargeText(context) || beside > room * 0.45) ...[
            // Over it at the largest text: a name of three foods alone filled
            // the screen as the sheet opened.
            if (!isLargeText(context)) ...[
              name,
              const SizedBox(height: AppSpace.s4),
            ],
            FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: total),
            if (isLargeText(context)) ...[
              const SizedBox(height: AppSpace.s4),
              name,
            ],
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(child: name),
                const SizedBox(width: AppSpace.s12),
                ConstrainedBox(
                  constraints: BoxConstraints(minWidth: beside),
                  child: Align(
                      alignment: AlignmentDirectional.topEnd,
                      widthFactor: 1,
                      heightFactor: 1,
                      child: total),
                ),
              ],
            ),
          const SizedBox(height: AppSpace.s8),
          MealNumberChips(analysis, showTotal: false),
          if (assist != null)
            Semantics(
              button: true,
              container: true,
              child: InkWell(
                key: const Key('mealResultReview'),
                borderRadius: BorderRadius.circular(AppRadius.l),
                onTap: onReview,
                child: ConstrainedBox(
                  constraints:
                      BoxConstraints(minHeight: AppSpace.tapHeightOf(context)),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: AssistChip(text: assist),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One food: its name with the portion the name states on a line of its
/// own, and its calories at the end of the first line (under both at
/// accessibility text sizes). The name takes the lines it needs: which foods
/// were found is what the sheet is there to show. Where only a part of the
/// food was eaten its portion says so ("~280 g, ate ½"); a food with no
/// portion line gets none for it, which would move the answers of the Quick
/// check under the finger that taps them.
class _FoodRow extends StatelessWidget {
  const _FoodRow(
      {super.key,
      required this.meal,
      required this.food,
      required this.onTap});

  /// The meal [food] is of: it says whether only a part was eaten.
  final Map<String, dynamic> meal;
  final Map<String, dynamic> food;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final text = Theme.of(context).textTheme;
    final colors = AppColors.of(context);
    final stacked = isLargeText(context);
    final (food: name, :portion) = splitNamePortion('${food['name'] ?? '?'}');
    final amount = portionWithEaten(l, meal, food, portion);
    final what = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        unitText(l, name,
            style: text.bodyLarge?.copyWith(color: colors.label)),
        if (portion.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s2),
          unitText(l, amount.shown,
              semanticsLabel:
                  amount.spoken == amount.shown ? null : amount.spoken,
              style: text.bodySmall?.copyWith(color: colors.secondaryLabel)),
        ],
      ],
    );
    final kcal = unitText(
      l,
      '~${l.kcalAmount(displayItemCalories(food['estimated_calories']))}',
      style: text.bodyLarge?.copyWith(
        color: colors.secondaryLabel,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return GroupedRow.custom(
      onTap: onTap,
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [what, const SizedBox(height: AppSpace.s2), kcal],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: what),
                const SizedBox(width: AppSpace.s12),
                // As a GroupedRow's value: a runaway one cannot crush the
                // name.
                ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 170),
                    child: kcal),
              ],
            ),
    );
  }
}

/// Edit meal, as the sheet's buttons are: narrower sides than a button's
/// own, so that Edit meal and 编辑这一餐 stay on one line on the smallest
/// phone, beside Done at 1.35x and alone at the largest text.
class _EditButton extends StatelessWidget {
  const _EditButton({required this.onPressed});

  final VoidCallback onPressed;

  static final ButtonStyle style = FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.s8, vertical: AppSpace.s12));

  @override
  Widget build(BuildContext context) => FilledButton.tonal(
        key: const Key('mealResultEdit'),
        style: style,
        onPressed: onPressed,
        child: Text(context.l10n.editorTitleEdit, textAlign: TextAlign.center),
      );
}

/// Edit meal and Done side by side, in view under the scrolling content
/// whatever its length. Done alone at accessibility text sizes.
class _SheetButtons extends StatelessWidget {
  const _SheetButtons({required this.onEdit, required this.onDone});

  /// Null: Done stands alone.
  final VoidCallback? onEdit;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final onEdit = this.onEdit;
    final done = FilledButton(
      key: const Key('mealResultDone'),
      style: _EditButton.style,
      onPressed: onDone,
      child: Text(l.resultDone, textAlign: TextAlign.center),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          kGroupInset, AppSpace.s12, kGroupInset, AppSpace.s12),
      child: onEdit == null
          ? SizedBox(width: double.infinity, child: done)
          // As tall as each other: where Edit meal takes two lines (编辑这一餐
          // at 1.5x on the smallest phone, a wide system font), Done beside
          // it would stand shorter.
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _EditButton(onPressed: onEdit)),
                  const SizedBox(width: AppSpace.s12),
                  Expanded(child: done),
                ],
              ),
            ),
    );
  }
}
