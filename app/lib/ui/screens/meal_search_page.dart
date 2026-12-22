/// Search meals: finds a logged meal by its name, a food in it or its
/// restaurant (core/meal_search.dart). History opens it. What is typed stays
/// in the field: nothing stores it, sends it or logs it.
library;

import 'package:flutter/foundation.dart' show debugPrint, defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../core/meal_search.dart';
import '../app_formats.dart';
import '../format.dart' show formatKcal;
import '../l10n.dart';
import '../large_text.dart';
import '../refresh_signal.dart';
import '../theme/tokens.dart';
import '../widgets/grouped.dart';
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

  void _find() =>
      _found = [...?_meals?.where((meal) => _query.matches(meal))];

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
      // Another list: from its newest meal.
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
    // Or the field would have the keyboard up again on the way back.
    _focus.unfocus();
    widget.openDay(meal.date, revealMealId: meal.id);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.l10n.historySearch)),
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

  Widget _searchField(BuildContext context) => TextField(
        key: const Key('mealSearchField'),
        controller: _field,
        focusNode: _focus,
        autofocus: true,
        autocorrect: false,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: context.l10n.historySearch,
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
      );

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
        header: l.reportMeals(_found.length),
        headerIsLive: true,
        separatorInset: AppSpace.separatorInset,
        itemCount: _found.length,
        itemBuilder: (context, i) => _row(context, _found[i]),
      ),
    ];
  }

  Widget _row(BuildContext context, MealName meal) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = context.colors;
    final stacked = isLargeText(context);
    final quiet =
        theme.textTheme.bodySmall?.copyWith(color: colors.secondaryLabel);
    final when = [
      AppFormats.shortDate(context, meal.date, now: widget.now()),
      context.clock(meal.time),
    ].where((part) => part.isNotEmpty).join(' · ');
    final why = _query.why(meal);
    final value = kcalValue(
        context, meal.kcal == null ? '?' : formatKcal(meal.kcal!),
        stacked: stacked);
    // A name can be as long as an import made it.
    Text name(String text, TextStyle? style) => Text(text,
        style: style,
        maxLines: stacked ? null : 2,
        overflow: stacked ? null : TextOverflow.ellipsis);
    Widget under(Widget line) =>
        Padding(padding: const EdgeInsets.only(top: 2), child: line);
    return GroupedRow.custom(
      key: Key('mealFound${meal.id}'),
      onTap: () => _open(meal),
      showChevron: true,
      trailing: stacked ? null : value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          name(meal.title.isEmpty ? l.nlUnnamedMeal : meal.title,
              theme.textTheme.bodyLarge?.copyWith(color: colors.label)),
          under(Text(when, style: quiet)),
          if (why.isNotEmpty) under(name(why.join(' · '), quiet)),
          if (stacked) under(value),
        ],
      ),
    );
  }
}
