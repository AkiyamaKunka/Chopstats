/// The rows of the Log sheet, with the usual foods of this hour among them:
/// the first two of My usual foods' "Around this time", those logged at this
/// hour already last. One tap logs such a food as the same row of that page
/// does, and the sheet closes. Under them the photos just taken
/// (just_taken_photos.dart), one tap each as well.
///
/// The sheet opens without them. The foods' list is worked out on the UI
/// thread, so it is read once the sheet has finished opening, and both join
/// then, together. No row that is in sight moves for them, or a finger on its
/// way to one would log a food: they go above the others, with as many foods
/// as the sheet has room to grow by, two, one or none. Where there is no room
/// for both, the foods give way to the photos: My usual foods has a row of its
/// own in the sheet. On a small phone the photos join as one low row. The
/// foods stand alone where not even that fits. At
/// large text the foods are the last section instead, without the photos, and
/// the sheet keeps its height.
///
/// The photos are read again when the user comes back from the Camera (or any
/// other app) to the open sheet.
///
/// With nothing usual at this hour and no photo just taken, or lists that
/// cannot be read, the sheet stays as it opened; My usual foods has the rest
/// and its own Retry, and Recent photos every photo.
library;

import 'dart:async' show unawaited;
import 'dart:typed_data' show Uint8List;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../services/usual/usual_foods.dart';
import '../format.dart' show formatKcal;
import '../l10n.dart';
import '../large_text.dart';
import '../services.dart' show RecentAsset;
import '../theme/tokens.dart';
import '../unit_text.dart';
import '../usual_log.dart';
import 'grouped.dart';
import 'just_taken_photos.dart';
import 'reply_note.dart';

/// What the Log sheet needs to show the photos just taken.
class SheetPhotos {
  const SheetPhotos({
    required this.read,
    required this.thumbnail,
    required this.now,
    required this.onTap,
  });

  /// The photos to show ([justTakenPhotos]).
  final Future<List<RecentAsset>> Function() read;
  final Future<Uint8List?> Function(String assetId) thumbnail;

  /// The clock their labels are read with.
  final DateTime now;

  /// Closes the sheet; gets the photo to log.
  final ValueChanged<RecentAsset> onTap;
}

/// What may join the sheet.
typedef _Joined = ({
  List<UsualMeal> meals,
  List<RecentAsset> photos,
  bool small,
});

class UsualNowRows extends StatefulWidget {
  const UsualNowRows({
    super.key,
    required this.usual,
    this.photos,
    required this.onLogged,
    required this.children,
  });

  /// Null: no usual foods in this sheet.
  final UsualFoods? usual;

  /// Null: no photos in this sheet.
  final SheetPhotos? photos;

  /// Closes the sheet; gets the id of the meal a tap logged.
  final ValueChanged<int> onLogged;

  /// The sheet's own sections.
  final List<Widget> children;

  @override
  State<UsualNowRows> createState() => _UsualNowRowsState();
}

class _UsualNowRowsState extends State<UsualNowRows>
    with WidgetsBindingObserver {
  static const int _maxRows = 2;

  /// The sheet's opening, once it is watched.
  Animation<double>? _opening;

  /// The photos just taken, read from when the sheet begins to open.
  Future<List<RecentAsset>>? _photos;

  /// How long the foods wait for the photos, once the sheet is open.
  static const _photosWait = Duration(milliseconds: 400);

  /// The usual foods that may join, once they are read.
  List<UsualMeal>? _meals;

  /// The app was out of view, behind the Camera perhaps.
  bool _wasHidden = false;

  /// What may join, the most first: the first one that fits does. Empty
  /// until it is read.
  List<_Joined> _tries = const [];

  /// Whether what joins stands first, or else last. Null while it is laid out
  /// out of sight, to be measured.
  bool? _above;

  /// The height the other sections had before the usual foods joined under
  /// them, which all of them together keep. Null: as tall as they are.
  double? _height;

  /// On all sections together, and on what joins while it is measured.
  final _sectionsKey = GlobalKey();
  final _measuredKey = GlobalKey();

  /// A tap is being logged, or was: no other tap logs.
  bool _logging = false;

  /// Why the last tap could not be saved, in words.
  String? _failed;
  final _failedKey = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_opening != null || (widget.usual == null && widget.photos == null)) {
      return;
    }
    WidgetsBinding.instance.addObserver(this);
    _photos = _readPhotos();
    final opening = _opening = ModalRoute.of(context)!.animation!;
    if (opening.isCompleted) {
      _load();
    } else {
      opening.addStatusListener(_onOpening);
    }
  }

  @override
  void dispose() {
    _opening?.removeStatusListener(_onOpening);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden) _wasHidden = true;
    if (state != AppLifecycleState.resumed || !_wasHidden) return;
    _wasHidden = false;
    unawaited(_lookAgain());
  }

  /// Whoever opens the sheet and has no photo yet goes to the Camera and comes
  /// back to it: that photo is there then. What stands there changes only when
  /// the photos did.
  Future<void> _lookAgain() async {
    if (_meals == null || widget.photos == null) return;
    final photos = await _readPhotos();
    final meals = _meals;
    if (!mounted || _logging || meals == null || _measuring) return;
    final joined = _tries.firstOrNull;
    final now = joined?.photos ?? const <RecentAsset>[];
    if (listEquals([for (final p in photos) p.id], [for (final p in now) p.id])) {
      return;
    }
    if (photos.isNotEmpty && now.isNotEmpty) {
      setState(() => _tries = [
            (meals: joined!.meals, photos: photos, small: joined.small)
          ]);
      return;
    }
    _above = null;
    _measure(_triesOf(meals, photos));
  }

  void _onOpening(AnimationStatus status) {
    if (!status.isCompleted) return;
    _opening!.removeStatusListener(_onOpening);
    _load();
  }

  /// Not at large text: the rows alone fill the sheet there.
  Future<List<RecentAsset>> _readPhotos() async {
    final photos = widget.photos;
    if (photos == null || isLargeText(context)) return const [];
    try {
      return await photos.read();
    } catch (e) {
      debugPrint('Log: the newest photos were not read (${e.runtimeType})');
      return const [];
    }
  }

  Future<List<UsualMeal>> _readMeals() async {
    final usual = widget.usual;
    if (usual == null) return const [];
    try {
      final list = await usual.frequentMeals();
      return [
        ...list.around.where((m) => !m.aroundToday),
        ...list.around.where((m) => m.aroundToday),
      ].take(_maxRows).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _load() async {
    final meals = await _readMeals();
    if (!mounted) return;
    final photos =
        await _photos!.timeout(_photosWait, onTimeout: () => const []);
    if (!mounted) return;
    _meals = meals;
    _measure(_triesOf(meals, photos));
  }

  static List<_Joined> _triesOf(
          List<UsualMeal> meals, List<RecentAsset> photos) =>
      [
      if (photos.isNotEmpty) ...[
        for (var n = meals.length; n > 0; n--)
          (meals: meals.sublist(0, n), photos: photos, small: false),
        (meals: const [], photos: photos, small: false),
        (meals: const [], photos: photos, small: true),
      ],
      for (var n = meals.length; n > 0; n--)
        (meals: meals.sublist(0, n), photos: const [], small: false),
      ];

  bool _measuring = false;

  /// Lays the first of [tries] out, out of sight, for [_place]. None:
  /// nothing joins.
  void _measure(List<_Joined> tries) {
    setState(() => _tries = tries);
    _measuring = tries.isNotEmpty;
    if (tries.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _place());
  }

  /// Puts what joins, measured in the frame before, where the rows in sight
  /// keep their place. The sheet stands on the bottom of the screen: what
  /// joins above them moves them only once the sheet is as tall as it can
  /// be, so what it has no room for is left out. What joins under them
  /// would move them as long as it is not, so the sheet keeps its height.
  void _place() {
    if (!mounted) return;
    double height(GlobalKey key) =>
        (key.currentContext!.findRenderObject()! as RenderBox).size.height;
    final sheet =
        Scrollable.of(context).context.findRenderObject()! as RenderBox;
    final room = sheet.constraints.maxHeight - sheet.size.height;
    final above = !isLargeText(context);
    if (above && height(_measuredKey) > room) {
      _measure(_tries.sublist(1));
      return;
    }
    _measuring = false;
    setState(() {
      _above = above;
      if (!above && room > 0) _height = height(_sectionsKey);
    });
  }

  Future<void> _log(UsualMeal meal) async {
    if (_logging) return;
    _logging = true;
    if (_failed != null) setState(() => _failed = null);
    final id = await logUsualFood(context, widget.usual!, meal,
        onFailed: _showFailed);
    if (!mounted) return;
    if (id != null && ModalRoute.of(context)!.isCurrent) {
      // Still logging for a second tap, on the sheet as it closes.
      widget.onLogged(id);
    } else {
      // Nothing was logged, or the user closed the sheet meanwhile and what
      // is on top is not the sheet's to close.
      _logging = false;
    }
  }

  /// Says it under the rows, and scrolls there: large text fills the sheet
  /// with the rows alone.
  void _showFailed(String why) {
    if (!mounted) return;
    setState(() => _failed = why);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final note = _failedKey.currentContext;
      if (!mounted || note == null) return;
      Scrollable.ensureVisible(note,
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.curve,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  @override
  Widget build(BuildContext context) {
    final above = _above;
    final joined = _tries.firstOrNull;
    final Widget? usual = joined == null
        ? null
        : above == null
            ? Offstage(
                child: KeyedSubtree(
                    key: _measuredKey, child: _sections(context, joined)))
            : _Joining(fromTop: !above, child: _sections(context, joined));
    final sections = Column(
      key: _sectionsKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (above != false) ?usual,
        ...widget.children,
        if (above == false) ?usual,
      ],
    );
    final height = _height;
    return height == null
        ? sections
        : SizedBox(
            height: height, child: SingleChildScrollView(child: sections));
  }

  Widget _sections(BuildContext context, _Joined joined) {
    final (:meals, :photos, :small) = joined;
    final from = widget.photos;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (meals.isNotEmpty) _foods(context, meals),
        if (photos.isNotEmpty && from != null)
          JustTakenPhotos(
            key: const Key('justTakenPhotos'),
            photos: photos,
            thumbnail: from.thumbnail,
            now: from.now,
            small: small,
            onTap: (photo) {
              // A food is being logged: the sheet closes with it.
              if (!_logging) from.onTap(photo);
            },
          ),
      ],
    );
  }

  Widget _foods(BuildContext context, List<UsualMeal> meals) {
    final l = context.l10n;
    final colors = context.colors;
    final theme = Theme.of(context);
    final large = isLargeText(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupedSection(
          header: l.usualNowHeader,
          separatorInset: AppSpace.separatorInset,
          children: [
            for (final m in meals)
              GroupedRow.custom(
                key: ValueKey('usualNow:${m.key}'),
                // A plus and no chevron: a tap logs, nothing opens. Large
                // text needs the row's full width.
                trailing: large
                    ? null
                    : Icon(Icons.add_circle_outline_rounded,
                        color: colors.accent),
                showChevron: false,
                onTap: () => _log(m),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // On one line, so that a long name does not take the
                    // room the ways to log need on a small phone.
                    Text(m.title,
                        maxLines: large ? null : 1,
                        overflow: large ? null : TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge
                            ?.copyWith(color: colors.label)),
                    const SizedBox(height: AppSpace.s2),
                    unitText(
                        l,
                        [
                          '~${l.kcalAmount(formatKcal(m.numbers.kcal))}',
                          if (m.loggedTodayTime case final time?)
                            l.usualLoggedToday(context.clock(time)),
                        ].join(' · '),
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: colors.secondaryLabel)),
                  ],
                ),
              ),
          ],
        ),
        // Not a snackbar, which would be behind the sheet.
        if (_failed case final failed?)
          Padding(
            key: _failedKey,
            padding: const EdgeInsets.fromLTRB(
                AppSpace.gutter, AppSpace.s8, AppSpace.gutter, 0),
            child: ReplyNote(
                message: failed, textKey: const Key('usualLogFailed')),
          ),
      ],
    );
  }
}

/// Lets [child] in: it grows from its bottom edge, or [fromTop], and takes
/// no taps until it stands, so a tap meant for what was there before does
/// not log a meal. With animations turned off it is there at once, and takes
/// no taps for as long.
class _Joining extends StatefulWidget {
  const _Joining({required this.fromTop, required this.child});

  final bool fromTop;
  final Widget child;

  @override
  State<_Joining> createState() => _JoiningState();
}

class _JoiningState extends State<_Joining>
    with SingleTickerProviderStateMixin {
  /// AnimationBehavior.preserve: it times the wait for taps too, and with
  /// Android's Remove animations on a normal controller runs at 0.05x its
  /// duration.
  late final AnimationController _joining = AnimationController(
      vsync: this,
      duration: AppMotion.standard,
      animationBehavior: AnimationBehavior.preserve);

  @override
  void initState() {
    super.initState();
    _joining.forward();
  }

  @override
  void dispose() {
    _joining.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = AppMotion.isOff(context);
    return AnimatedBuilder(
      animation: _joining,
      builder: (context, child) => IgnorePointer(
        ignoring: _joining.value < 1,
        child: ClipRect(
          child: Align(
            alignment:
                widget.fromTop ? Alignment.topCenter : Alignment.bottomCenter,
            heightFactor: still ? 1 : AppMotion.curve.transform(_joining.value),
            child: child,
          ),
        ),
      ),
      child: widget.child,
    );
  }
}
