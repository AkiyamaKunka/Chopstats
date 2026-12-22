/// The result sheet: one meal as it stands in the log, shown after a photo
/// picked in the app was logged. The photo, the meal's name and numbers
/// exactly as its card has them, every food with its calories, and two
/// ways on: Edit meal, and Done.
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

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/coerce.dart' show safeFoodItems;
import '../../core/contracts.dart';
import '../assist_view.dart';
import '../format.dart';
import '../l10n.dart';
import '../large_text.dart';
import '../meal_thumbs.dart';
import '../refresh_signal.dart';
import '../screens/meal_editor_screen.dart';
import '../services.dart';
import '../theme/tokens.dart';
import '../unit_text.dart';
import 'grouped.dart';
import 'meal_parts.dart';
import 'picked_photo_view.dart';

/// What may ask one more question about the meal on the sheet, between its
/// foods and the buttons. Built again whenever the meal may have changed.
/// Null when it has nothing to ask: nothing is drawn then, not even a gap.
typedef MealResultSlot = Widget? Function(
    BuildContext context, MealResultSlotArgs args);

class MealResultSlotArgs {
  const MealResultSlotArgs({required this.shown, required this.save});

  /// The meal exactly as the sheet shows it now.
  final MealSnapshot shown;

  /// Writes the whole analysis [shown] should have instead, only while the
  /// meal is still as [shown]. True: written, and the sheet shows it. False:
  /// nothing was written (the meal changed meanwhile, or is gone); the sheet
  /// has read it again, and the slot is built from what it is now.
  final Future<bool> Function(Map<String, dynamic> next) save;
}

/// Opens the result sheet on [stored] and returns once it has closed: any
/// meal in the log, whether or not a photo was just picked for it. What
/// lies under the sheet is the caller's to close.
///
/// [photo] is the picked photo; without it the picture is the meal's own.
/// [title] is 'Meal logged' unless given. [note] is one more line about the
/// meal, under its numbers: with a few foods, the end of the list is out of
/// view when the sheet opens.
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
  MealResultSlot? accuracySlot,
}) =>
    // As showGroupedSheet opens a sheet; MealResultSheet builds the
    // GroupedSheet itself, because what stands in it changes while it is
    // open.
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => MealResultSheet(
        key: const Key('mealResultSheet'),
        services: services,
        stored: stored,
        onLogSeparately: onLogSeparately,
        photo: photo,
        title: title,
        note: note,
        accuracySlot: accuracySlot,
      ),
    );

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
  });

  final UiServices services;
  final MealSnapshot stored;
  final VoidCallback? onLogSeparately;
  final IntakePhoto? photo;
  final String? title;
  final String? note;
  final MealResultSlot? accuracySlot;

  @override
  State<MealResultSheet> createState() => _MealResultSheetState();
}

class _MealResultSheetState extends State<MealResultSheet> {
  late MealSnapshot _shown = widget.stored;

  /// The meal's stored thumbnail, on hand before the larger picture.
  late final Future<Uint8List?>? _small =
      widget.services.thumbs?.thumbFor(widget.stored.meal);

  int get _id => widget.stored.meal.id;

  /// The newest read of the meal, and its number: only the newest one is
  /// shown.
  Future<void> _reading = Future.value();
  int _reads = 0;

  /// The meal was deleted while the sheet was open.
  bool _gone = false;

  bool _editing = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    mealsChangedSignal.addListener(_onMealsChanged);
    // A change after the caller's read and before this line told nobody.
    _onMealsChanged();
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
    if (_closed || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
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

  /// The full editor over the sheet, as Today opens it. A Save or a Delete
  /// there closes the sheet too; Back returns to it.
  Future<void> _edit() async {
    if (_editing || _closed || !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return;
    }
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
      ),
    ));
    _editing = false;
    services.thumbs?.evict(_id); // deleted or re-dated: the cache must not lie
    // Back too: the editor's own cards write the meal at once (a restaurant
    // suggestion accepted), and the sheet reads it again.
    signalMealsChanged();
    if (mounted && changed == true) _close();
  }

  @override
  Widget build(BuildContext context) {
    final meal = _shown.meal;
    return GroupedSheet(
      title: widget.title ?? context.l10n.outcomeSaved,
      subtitle: '${context.friendlyDay(meal.date)} ${context.clock(meal.time)}',
      footer: _SheetButtons(onEdit: _edit, onDone: _close),
      children: [Builder(builder: _content)],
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
            shown: shown, save: (next) => _save(shown, next)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.photo != null || meal.imageHash.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
                kGroupInset, AppSpace.s8, kGroupInset, 0),
            child: PickedPhotoView(
              key: const Key('mealResultPhoto'),
              assetId: widget.photo?.assetId ??
                  MealThumbResolver.ownLibraryId(meal),
              bytes: widget.photo?.bytes,
              library: widget.services.photoLibrary,
              small: _small,
              height: _photoHeight(context),
            ),
          ),
        GroupedCard(
          key: const Key('mealResultCard'),
          child: _MealNumbers(meal.analysis, onReview: _edit),
        ),
        if (note != null)
          Padding(
            // Where a section's footer stands under its cells.
            padding: const EdgeInsets.fromLTRB(
                kGroupInset + AppSpace.footerSide,
                AppSpace.cellsToFooter,
                kGroupInset + AppSpace.footerSide,
                0),
            child: unitText(
              l,
              note,
              key: const Key('mealResultNote'),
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
                _FoodRow(key: Key('mealResultItem$i'), food: food),
            ],
          ),
        if (slot != null)
          KeyedSubtree(key: const Key('mealResultAccuracySlot'), child: slot),
      ],
    );
  }

  /// Under a third of the screen, so the numbers show under it without a
  /// scroll; the least of that where the text needs the room.
  static double _photoHeight(BuildContext context) => isLargeText(context)
      ? 120
      : (MediaQuery.sizeOf(context).height * 0.3).clamp(120.0, 260.0);
}

/// The meal's name, its number chips and the restaurant assist's chip: the
/// top of its card on Today.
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
    return Padding(
      // The chip's touch height is more than the chip's own: that is its
      // room below.
      padding: EdgeInsets.fromLTRB(AppSpace.s12, AppSpace.s12, AppSpace.s12,
          assist == null ? AppSpace.s12 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            mealDescription(analysis, fallback: l.nlUnnamedMeal),
            key: const Key('mealResultName'),
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(color: AppColors.of(context).label),
          ),
          const SizedBox(height: AppSpace.s8),
          MealNumberChips(analysis),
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

/// One food as it is stored, its calories at the end of its first line
/// (under it at accessibility text sizes). The name takes the lines it
/// needs: which foods were found is what the sheet is there to show.
class _FoodRow extends StatelessWidget {
  const _FoodRow({super.key, required this.food});

  final Map<String, dynamic> food;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final style = Theme.of(context).textTheme.bodyLarge;
    final colors = AppColors.of(context);
    final stacked = isLargeText(context);
    final name = unitText(l, '${food['name'] ?? '?'}',
        style: style?.copyWith(color: colors.label));
    final kcal = unitText(
      l,
      '~${l.kcalAmount(displayItemCalories(food['estimated_calories']))}',
      style: style?.copyWith(
        color: colors.secondaryLabel,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(
          horizontal: AppSpace.rowH,
          vertical: stacked ? AppSpace.rowVStacked : AppSpace.rowV),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [name, const SizedBox(height: AppSpace.s2), kcal],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: name),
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

/// Edit meal and Done, in view under the scrolling content whatever its
/// length: side by side, one over the other at accessibility text sizes.
class _SheetButtons extends StatelessWidget {
  const _SheetButtons({required this.onEdit, required this.onDone});

  final VoidCallback onEdit;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final stacked = isLargeText(context);
    // Narrower sides than a button's own, so that Edit meal and 编辑这一餐
    // stay on one line on the smallest phone: beside Done at 1.35x, and
    // over it at the largest text, where the two take half of the screen.
    final style = FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.s8, vertical: AppSpace.s12));
    final edit = FilledButton.tonal(
      key: const Key('mealResultEdit'),
      style: style,
      onPressed: onEdit,
      child: Text(l.editorTitleEdit, textAlign: TextAlign.center),
    );
    final done = FilledButton(
      key: const Key('mealResultDone'),
      style: style,
      onPressed: onDone,
      child: Text(l.resultDone, textAlign: TextAlign.center),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          kGroupInset, AppSpace.s12, kGroupInset, AppSpace.s12),
      child: stacked
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [edit, const SizedBox(height: AppSpace.s8), done],
            )
          // As tall as each other: where Edit meal takes two lines (编辑这一餐
          // at 1.5x on the smallest phone, a wide system font), Done beside
          // it would stand shorter.
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: edit),
                  const SizedBox(width: AppSpace.s12),
                  Expanded(child: done),
                ],
              ),
            ),
    );
  }
}
