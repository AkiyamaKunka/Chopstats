/// Search meals: finds a logged meal by its name, a food in it or its
/// restaurant (core/meal_search.dart). History opens it. What is typed stays
/// in the field: nothing stores it, sends it or logs it.
library;

import 'package:flutter/foundation.dart' show debugPrint, defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../core/meal_search.dart';
import '../app_formats.dart';
import '../format.dart' show displayTotalCalories;
import '../l10n.dart';
import '../large_text.dart';
import '../meal_edit_logic.dart' show isRealIsoDate;
import '../refresh_signal.dart';
import '../theme/tokens.dart';
import '../widgets/field_name.dart';
import '../widgets/grouped.dart';
import '../widgets/headings.dart';
import '../widgets/history_body.dart';
import '../widgets/states.dart';

class MealSearchPage extends StatefulWidget {
  const MealSearchPage({
    super.key,
    required this.mealNames,
    required this.openDay,
    required this.now,
  });

  /// Reads what is searched (MealsDao.mealNames): once for the page, and
  /// again when meals change. A letter typed reads nothing.
  final Future<List<MealName>> Function() mealNames;

  /// Opens a meal's day, and says that meals changed once it is left
  /// (refresh_signal.dart).
  final OpenDay openDay;

  /// Says which year is this one, whose dates go without it.
  final DateTime Function() now;

  @override
  State<MealSearchPage> createState() => _MealSearchPageState();
}

class _MealSearchPageState extends State<MealSearchPage> {
  final _field = TextEditingController();
  final _focus = FocusNode();

  /// Every meal, newest first. Null before the first read, and after one
  /// that failed ([_failed]).
  List<MealName>? _meals;
  bool _failed = false;

  /// The reads started: one that a later read has overtaken shows nothing.
  int _reads = 0;

  /// The words looked for, and the meals of [_meals] that have them.
  String _typed = '';
  MealQuery _query = MealQuery('');
  List<MealName> _found = const [];

  /// How many of [_found], at its start, have the words as words
  /// ([MealQuery.names]); after them come those with the letters inside
  /// another word: the eggs before the eggplant. All of them where none has
  /// them so, as while a word is half typed.
  int _named = 0;

  @override
  void initState() {
    super.initState();
    _field.addListener(_onTyped);
    mealsChangedSignal.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    mealsChangedSignal.removeListener(_load);
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final read = ++_reads;
    List<MealName>? meals;
    try {
      meals = await widget.mealNames();
    } catch (e) {
      // The raw error is for the log; the page shows a sentence.
      debugPrint('Search meals: load failed: $e');
    }
    if (!mounted || read != _reads) return;
    setState(() {
      _meals = meals;
      _failed = meals == null;
      _find();
    });
  }

  void _find() {
    final named = <MealName>[], others = <MealName>[];
    for (final meal in _meals ?? const <MealName>[]) {
      if (_query.matches(meal)) {
        (_query.names(meal) ? named : others).add(meal);
      }
    }
    _found = [...named, ...others];
    _named = named.isEmpty ? others.length : named.length;
  }

  /// What is typed, less the letters an iPhone's Chinese or Japanese keyboard
  /// keeps marked in the field until they are made a word: "niu rou" on its
  /// way to 牛肉 is in no meal. Android marks every word being typed, English
  /// too, so there nothing is left out.
  String get _words {
    final TextEditingValue(:text, :composing) = _field.value;
    return defaultTargetPlatform == TargetPlatform.iOS && composing.isValid
        ? text.replaceRange(composing.start, composing.end, '')
        : text;
  }

  void _onTyped() {
    final words = _words;
    if (words != _typed) {
      _typed = words;
      _query = MealQuery(words);
      _find();
      // Another list, from its newest meal. Its rows are new ones too
      // ([SliverGroupedSection.rowsKey]): from far down, the old list would
      // build each row on the way to its top.
      final scroll = PrimaryScrollController.of(context);
      if (scroll.hasClients) scroll.jumpTo(0);
    }
    setState(() {});
  }

  void _clear() {
    _field.clear();
    _focus.requestFocus();
  }

  void _open(MealName meal) {
    // Letters still being spelled were not looked for ([_words]). They would
    // become words as the field lets go of the focus, and Back would come to
    // another list than the one this meal was picked from.
    if (_field.text != _typed) {
      _field.value = TextEditingValue(
          text: _typed,
          selection: TextSelection.collapsed(offset: _typed.length));
    }
    // Or the field would have the keyboard up again on the way back.
    _focus.unfocus();
    widget.openDay(meal.date, revealMealId: meal.id);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: PageTitle(context.l10n.historySearch)),
        body: ContentWidthCap(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    kGroupInset, AppSpace.s4, kGroupInset, AppSpace.s8),
                child: _searchField(context),
              ),
              Expanded(
                child: CustomScrollView(
                  // The page's own: a tap on an iPhone's status bar scrolls it
                  // to its top.
                  primary: true,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    ..._below(context),
                    SliverToBoxAdapter(
                        child: SizedBox(height: scrollEndInset(context))),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  Widget _searchField(BuildContext context) => FieldName(field: TextField(
        key: const Key('mealSearchField'),
        controller: _field,
        focusNode: _focus,
        autofocus: true,
        autocorrect: false,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: context.l10n.historySearchHint,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _field.text.isEmpty
              ? null
              : IconButton(
                  key: const Key('mealSearchClear'),
                  icon: const Icon(Icons.cancel, size: 20),
                  tooltip: MaterialLocalizations.of(context).clearButtonTooltip,
                  onPressed: _clear,
                ),
          isDense: true,
        ),
      ));

  List<Widget> _below(BuildContext context) {
    final l = context.l10n;
    if (_failed) {
      return [
        SliverToBoxAdapter(
          child: InlineError(
              message: l.historyLoadFailed,
              onRetry: _load,
              retryKey: const Key('mealSearchRetry')),
        ),
      ];
    }
    if (_meals == null) {
      return const [
        SliverFillRemaining(hasScrollBody: false, child: LoadingState()),
      ];
    }
    if (_found.isEmpty) {
      return [
        EmptyState.sliver(
          icon: Icons.search,
          title: _query.isEmpty
              ? l.reportNoMeals
              : l.historySearchNone(_typed.trim()),
          live: true,
        ),
      ];
    }
    return [
      SliverGroupedSection(
        header: _heading(l),
        headerIsLive: true,
        separatorInset: AppSpace.separatorInset,
        rowsKey: ValueKey(_typed),
        itemCount: _named,
        itemBuilder: (context, i) => _row(context, _found[i]),
      ),
      if (_named < _found.length)
        SliverGroupedSection(
          header: l.historySearchInWords,
          separatorInset: AppSpace.separatorInset,
          rowsKey: ValueKey(('inWords', _typed)),
          itemCount: _found.length - _named,
          semanticIndexOffset: _named,
          itemBuilder: (context, i) => _row(context, _found[_named + i]),
        ),
    ];
  }

  /// How many meals are listed and, with words typed, how long ago the newest
  /// was: "when did I last have ramen" without counting days.
  String _heading(AppLocalizations l) {
    final count = l.reportMeals(_named);
    final newest = _found.first.date;
    if (_query.isEmpty || !isRealIsoDate(newest)) return count;
    // Both in UTC: a day is 24 hours there, whatever the clocks did.
    final now = widget.now();
    final day = DateTime.parse(newest);
    final days = DateTime.utc(now.year, now.month, now.day)
        .difference(DateTime.utc(day.year, day.month, day.day))
        .inDays;
    if (days < 0) return count;
    return _named == 1
        ? l.historySearchFoundOne(count, days)
        : l.historySearchFound(count, days);
  }

  /// The calories as the meal's card says them; '?' for a text longer than the
  /// largest total that counts ('-999,999,999'), which no row has room for.
  static String _kcal(MealName meal) {
    final shown = displayTotalCalories({'total_calories': meal.kcal});
    return shown.length > 12 ? '?' : shown;
  }

  Widget _row(BuildContext context, MealName meal) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = context.colors;
    final stacked = isLargeText(context);
    final plain = theme.textTheme.bodyLarge?.copyWith(color: colors.label);
    final quiet =
        theme.textTheme.bodySmall?.copyWith(color: colors.secondaryLabel);
    final when = [
      AppFormats.weekdayDate(context, meal.date, now: widget.now()),
      context.clock(meal.time),
    ].where((part) => part.isNotEmpty).join(' · ');
    final value = kcalValue(context, _kcal(meal), stacked: stacked);
    // A name can be as long as an import made it.
    Text name(String text, TextStyle? style, {int lines = 2}) => Text(text,
        style: style,
        maxLines: stacked ? null : lines,
        overflow: stacked ? null : TextOverflow.ellipsis);
    Widget under(Widget line) =>
        Padding(padding: const EdgeInsets.only(top: 2), child: line);
    return GroupedRow.custom(
      key: Key('mealFound${meal.id}'),
      onTap: () => _open(meal),
      showChevron: true,
      trailing: stacked ? null : value,
      // The width says where a long name is cut. A word after the cut is said
      // by the food that has it, as is one the name does not have; where no
      // food has it, more of the name is shown.
      child: LayoutBuilder(builder: (context, box) {
        final shown = stacked || _query.isEmpty
            ? meal.title
            : textShown(context, meal.title, plain,
                width: box.maxWidth, maxLines: 2);
        final why = _query.why(meal, shown: shown);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            name(meal.title.isEmpty ? l.nlUnnamedMeal : meal.title, plain,
                lines: _query.isIn([shown, ...why]) ? 2 : 8),
            under(Text(when, style: quiet)),
            if (why.isNotEmpty) under(name(why.join(' · '), quiet)),
            if (stacked) under(value),
          ],
        );
      }),
    );
  }
}
