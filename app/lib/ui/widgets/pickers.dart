/// Material's date and time pickers with the text scale clamped (A6).
///
/// At the largest accessibility sizes Flutter scales the date dialog up
/// to 3x while its day grid clamps at 2x: on a 375-pt phone two-digit days
/// wrapped and lost their second digit ('19 2 21 2 2 2 2' — a wrong-day
/// meal waiting to happen), the zh header overflowed by 24 px, and the
/// 24-hour dial drew '15' and '3' as '153'. The whole dialog is clamped at
/// 1.6x, still well above the default size. Where that is too much:
///  - under 375 dp the date dialog is clamped lower
///    ([datePickerMaxTextScale]);
///  - its selected-date headline is made smaller where the longest date
///    would not fit its one line ([fittedDatePickerHeadline]);
///  - and so is the month over its days ([fittedDatePickerMonth]);
///  - the numbers on the 24-hour dial stop at 1.2x
///    ([kDial24MaxTextScale]).
/// Under 360 dp the form in which a time is typed also has less side
/// padding, so that it fits its dialog ([timeFormSidePadding]).
///
/// Same signatures and return types as [showDatePicker] /
/// [showTimePicker]; swap the call, keep the arguments.
///
/// On an iPhone the time is picked with the system's wheel in a sheet
/// ([_TimeWheel]) instead of Material's clock face.
library;

import 'dart:math' as math;

import 'package:flutter/cupertino.dart'
    show
        CupertinoDatePicker,
        CupertinoDatePickerMode,
        CupertinoTextThemeData,
        CupertinoTheme,
        DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart'
    show ValueListenable, defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../app_formats.dart';
import '../l10n.dart';
import '../phone_region.dart';
import '../theme/tokens.dart';
import 'grouped.dart';

/// The largest text scale inside a picker dialog: the time picker's
/// everywhere, the date picker's on a screen 375 dp or wider.
const double kPickerMaxTextScale = 1.6;

/// Below this width the date picker's clamp comes down
/// [kPickerClampPerDp] per dp, to no less than 1.0 (the user's own size
/// is never shrunk below the default).
const double kPickerFullClampWidth = 375;
const double kPickerClampPerDp = 0.01;

/// The date dialog's clamp on a screen [width] dp wide. Android's largest
/// Display size takes a phone to 320 dp, where at font size 2.0 the 1.6
/// clamp wrapped the selected '13' to a '1' in its circle and cut the
/// month to 'Novembe…' (Android push, UX run screenshot 46). Measured
/// with Roboto (test/ui/picker_width_test.dart), the most each width
/// keeps whole is 1.1 at 320 dp, 1.3 at 340, 1.5 at 360 and 1.6 at 375;
/// this line stays about 0.05 under each.
double datePickerMaxTextScale(double width) =>
    (kPickerMaxTextScale - (kPickerFullClampWidth - width) * kPickerClampPerDp)
        .clamp(1.0, kPickerMaxTextScale);

/// Material 3's date dialog as it lays out its selected-date header in
/// portrait (flutter/lib/src/material/date_picker.dart, Flutter 3.44): the
/// input mode's 328 dp, the narrower of its two widths, inside 16 dp of
/// inset on each side; the header's 24 + 12 dp of padding and the 48 dp
/// entry-mode button beside the date; and the header's own text-scale
/// clamp, 1.4 with that button.
const double _kDateDialogWidth = 328;
const double _kDateDialogInset = 16;
const double _kDateHeaderChrome = 24 + 12 + 48;
const double _kDateHeaderMaxScale = 1.4;

/// The selected-date header's headline at this size (Android QA Q8). The
/// header gives the date one line and cuts it with an ellipsis: in Chinese
/// at 320 dp and font size 2.0 the weekday went ('11月13日周…'), and from
/// about font size 1.3 the Chinese date did not fit on wider phones
/// either. Null keeps the theme's headline (Material 3: 32 sp), as long as
/// the longest date of a year fits; otherwise the largest size that fits
/// it, measured as the header lays it out. Portrait only: landscape gives
/// the date two lines and more.
@visibleForTesting
TextStyle? fittedDatePickerHeadline(BuildContext context) {
  if (!Theme.of(context).useMaterial3 ||
      MediaQuery.orientationOf(context) != Orientation.portrait) {
    return null;
  }
  final style = DatePickerTheme.of(context).headerHeadlineStyle ??
      DatePickerTheme.defaults(context).headerHeadlineStyle;
  final size = style?.fontSize;
  if (style == null || size == null) return null;
  final scaler = MediaQuery.textScalerOf(context);
  final titleScaler = scaler.clamp(
      maxScaleFactor: math.min(scaler.scale(14) / 14, _kDateHeaderMaxScale));
  final room = math.min(_kDateDialogWidth,
          MediaQuery.sizeOf(context).width - 2 * _kDateDialogInset) -
      _kDateHeaderChrome;
  final l = MaterialLocalizations.of(context);
  return _fitted(context, style, titleScaler, room, [
    // Every month, on seven days in a row (every weekday), two-digit days.
    for (var month = 1; month <= 12; month++)
      for (var day = 22; day <= 28; day++)
        l.formatMediumDate(DateTime(2026, month, day)),
  ]);
}

/// The calendar's own width in portrait at 1x, and what its line with the
/// month has beside the name of it: padding, the arrow to the years and the
/// two buttons to the months before and after.
const double _kCalendarWidth = 360;
const double _kCalendarMonthChrome = 16 + 4 + 2 * 8 + 24 + 108;

/// The style of the month over the calendar's days at this size, or null
/// where the theme's own fits. [datePickerMaxTextScale] keeps it whole in
/// Android's font; the iPhone's is wider, and 'September 2026' lost its year
/// on every iPhone up to 390 pt ('September 2…').
@visibleForTesting
TextStyle? fittedDatePickerMonth(BuildContext context) {
  if (!Theme.of(context).useMaterial3 ||
      MediaQuery.orientationOf(context) != Orientation.portrait) {
    return null;
  }
  final style = DatePickerTheme.of(context).toggleButtonTextStyle ??
      DatePickerTheme.defaults(context).toggleButtonTextStyle;
  if (style?.fontSize == null) return null;
  final scaler = MediaQuery.textScalerOf(context);
  final room = math.min(_kCalendarWidth * scaler.scale(14) / 14,
          MediaQuery.sizeOf(context).width - 2 * _kDateDialogInset) -
      _kCalendarMonthChrome;
  final l = MaterialLocalizations.of(context);
  return _fitted(context, style!, scaler, room, [
    for (var month = 1; month <= 12; month++)
      l.formatMonthYear(DateTime(2026, month)),
  ]);
}

/// [style] at the largest size at which each of [texts] fits [room] on one
/// line, or null where it does as it is.
TextStyle? _fitted(BuildContext context, TextStyle style, TextScaler scaler,
    double room, List<String> texts) {
  final size = style.fontSize!;
  final direction = Directionality.of(context);
  final locale = Localizations.maybeLocaleOf(context);
  var widest = 0.0;
  for (final text in texts) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      locale: locale,
      maxLines: 1,
    )..layout();
    widest = math.max(widest, painter.width);
    painter.dispose();
  }
  if (widest <= room) return null;
  // The largest half point at which the widest text leaves a whole pixel
  // of the room, for the rounding a real layout does. A text's width
  // follows its scaled font size (headlineLarge has no letter spacing,
  // which a scaler leaves alone, and the month's is next to none), so the
  // measurement at [size] gives the width at any other size through the
  // text's own scaler. Start from
  // the size in proportion and come down half a point while that is too
  // wide: Android 14 and later scale a smaller size by more (at font size
  // 2.0, 32 sp draws 1.24x and 29 sp 1.30x), where the size in proportion
  // still cut the date ('12月30日周…' at 345.6 dp). With a linear scaler
  // (iOS, Android 13 and earlier) it already fits, and the 1e-6 keeps a
  // rounding error from stepping it down. The steps stop at 8 sp.
  final at = scaler.scale(size);
  var fitted = (size * (room - 1) / widest * 2).floorToDouble() / 2;
  while (fitted > 8 &&
      widest * scaler.scale(fitted) / at > room - 1 + 1e-6) {
    fitted -= 0.5;
  }
  return style.copyWith(fontSize: fitted);
}

/// The date dialog under [fittedDatePickerHeadline]'s headline and
/// [fittedDatePickerMonth]'s month. Always the same widget above the
/// dialog, so a rotation never rebuilds the dialog's state.
class _DateHeaderFit extends StatelessWidget {
  const _DateHeaderFit({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = DatePickerTheme.of(context);
    return DatePickerTheme(
      data: theme.copyWith(
          headerHeadlineStyle: fittedDatePickerHeadline(context),
          toggleButtonTextStyle: fittedDatePickerMonth(context)),
      child: child,
    );
  }
}

/// The most the numbers on the 24-hour dial grow with the text size. That
/// dial draws the hours on two rings, 28 dp apart at every size
/// (flutter/lib/src/material/time_picker.dart, Flutter 3.44). At 1.6x,
/// which suits the one ring of the 12-hour dial, 10 ran into 22 on every
/// phone, and 12, 13 and 23 into each other at 320 dp. 1.2x is about the
/// most at which the digits of 10 and 22, the closest two, share neither a
/// line nor a column, in Roboto and in SF (test/ui/picker_width_test.dart).
const double kDial24MaxTextScale = 1.2;

/// The style of the dial's numbers at this size, or null where the theme's
/// own fits: on the 12-hour clock, and on the 24-hour one up to
/// [kDial24MaxTextScale]. Above that, the largest half point that is drawn
/// no larger. It comes down in steps, as Android 14 and later scale a
/// smaller size by more ([fittedDatePickerHeadline]).
@visibleForTesting
TextStyle? fittedDialNumbers(BuildContext context) {
  if (!MediaQuery.alwaysUse24HourFormatOf(context)) return null;
  // Material 3's dial is in bodyLarge.
  final style = TimePickerTheme.of(context).dialTextStyle ??
      Theme.of(context).textTheme.bodyLarge;
  final size = style?.fontSize;
  if (style == null || size == null) return null;
  final scaler = MediaQuery.textScalerOf(context);
  final most = size * kDial24MaxTextScale;
  if (scaler.scale(size) <= most) return null;
  var fitted = (size * 2).floorToDouble() / 2;
  while (fitted > 8 && scaler.scale(fitted) > most) {
    fitted -= 0.5;
  }
  return style.copyWith(fontSize: fitted);
}

/// Material 3's time dialog (the same file): its inset from the screen's
/// edge and its padding, on each side, and the width of the form in which
/// a time is typed, on the 12-hour clock (with AM/PM) and on the 24-hour
/// one. The form is never narrower.
const double _kTimeDialogInset = 16;
const double _kTimeDialogPadding = 24;
const double _kTimeFormWidth12 = 280;
const double _kTimeFormWidth24 = 248;

/// The side padding of the form in which a time is typed, on a screen
/// [width] dp wide: Material's own where the form fits, else what the form
/// leaves. At 320 dp (Android's largest Display size, a small iPhone with
/// Display Zoom) Material's left the 12-hour form 40 dp short: OK and most
/// of AM/PM were cut off on the right, with nothing to show that the form
/// can be dragged sideways.
double timeFormSidePadding(double width, {required bool use24Hour}) =>
    ((width -
                2 * _kTimeDialogInset -
                (use24Hour ? _kTimeFormWidth24 : _kTimeFormWidth12)) /
            2)
        .clamp(4.0, _kTimeDialogPadding);

/// The time dialog under [fittedDialNumbers]' numbers and, while [entryMode]
/// is the form, [timeFormSidePadding]. Always the same widgets above the
/// dialog, as with [_DateHeaderFit].
class _TimeDialogFit extends StatelessWidget {
  const _TimeDialogFit({required this.entryMode, required this.child});

  final ValueListenable<TimePickerEntryMode> entryMode;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: entryMode,
        child: child,
        builder: (context, mode, child) => TimePickerTheme(
          data: TimePickerTheme.of(context).copyWith(
            dialTextStyle: fittedDialNumbers(context),
            padding: switch (mode) {
              TimePickerEntryMode.input ||
              TimePickerEntryMode.inputOnly =>
                EdgeInsets.symmetric(
                    horizontal: timeFormSidePadding(
                        MediaQuery.sizeOf(context).width,
                        use24Hour: MediaQuery.alwaysUse24HourFormatOf(context)),
                    vertical: _kTimeDialogPadding),
              TimePickerEntryMode.dial || TimePickerEntryMode.dialOnly => null,
            },
          ),
          child: child!,
        ),
      );
}

/// The clamp at [maxScale], with a caller's [builder] running INSIDE it
/// (its context sees the clamped scale, so a MediaQuery copy there cannot
/// undo it).
Widget _clamped(BuildContext context, Widget? child, TransitionBuilder? builder,
        {double maxScale = kPickerMaxTextScale}) =>
    MediaQuery.withClampedTextScaling(
      maxScaleFactor: maxScale,
      child: builder == null
          ? child!
          : Builder(builder: (context) => builder(context, child)),
    );

/// The regions that write a date in English with the day first and whose
/// form Flutter reads as its own hint asks (dd/mm/yyyy). Not Canada or
/// South Africa: a date typed there as the hint says is refused.
const Set<String> _kDayFirstRegions = {'AU', 'GB', 'IE', 'IN', 'NZ', 'SG'};

/// The English of the phone's region for the date dialog, or null where
/// the app's own stays. The app's English is American: it reads the
/// 03/12/2026 a British user types for 3 December as 12 March.
Locale? _dateDialogLocale(BuildContext context) {
  if (Localizations.maybeLocaleOf(context)?.languageCode != 'en') return null;
  final region = phoneRegionNow();
  return _kDayFirstRegions.contains(region) ? Locale('en', region) : null;
}

/// What goes around the date dialog: the clamp, a caller's [builder], which
/// sees the dialog as before, and the headline that fits the header
/// ([fittedDatePickerHeadline]). With [regional], also the date form of
/// the phone's region as the dialog opens ([_dateDialogLocale]). It is
/// here, above the headline, which measures the dates it shows:
/// showDatePicker puts its own locale below this.
TransitionBuilder _aroundDateDialog(
    BuildContext context, TransitionBuilder? builder,
    {required bool regional}) {
  final form = regional ? _dateDialogLocale(context) : null;
  return (context, child) {
    final dialog = _DateHeaderFit(child: child!);
    return _clamped(
        context,
        form == null
            ? dialog
            : Localizations.override(
                context: context, locale: form, child: dialog),
        builder,
        maxScale: datePickerMaxTextScale(MediaQuery.sizeOf(context).width));
  };
}

/// [showDatePicker] with the dialog's text scale clamped at
/// [datePickerMaxTextScale] for the screen's width, and, when no [locale]
/// is given, in the date form of the phone's region. A caller's [builder]
/// still runs, inside the clamp.
Future<DateTime?> showAppDatePicker({
  required BuildContext context,
  DateTime? initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  DateTime? currentDate,
  DatePickerEntryMode initialEntryMode = DatePickerEntryMode.calendar,
  SelectableDayPredicate? selectableDayPredicate,
  String? helpText,
  String? cancelText,
  String? confirmText,
  Locale? locale,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  TextDirection? textDirection,
  TransitionBuilder? builder,
  DatePickerMode initialDatePickerMode = DatePickerMode.day,
  String? errorFormatText,
  String? errorInvalidText,
  String? fieldHintText,
  String? fieldLabelText,
  TextInputType? keyboardType,
  Offset? anchorPoint,
  ValueChanged<DatePickerEntryMode>? onDatePickerModeChange,
  Icon? switchToInputEntryModeIcon,
  Icon? switchToCalendarEntryModeIcon,
}) =>
    showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      currentDate: currentDate,
      initialEntryMode: initialEntryMode,
      selectableDayPredicate: selectableDayPredicate,
      helpText: helpText,
      cancelText: cancelText,
      confirmText: confirmText,
      locale: locale,
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor,
      barrierLabel: barrierLabel,
      useRootNavigator: useRootNavigator,
      routeSettings: routeSettings,
      textDirection: textDirection,
      builder: _aroundDateDialog(context, builder, regional: locale == null),
      initialDatePickerMode: initialDatePickerMode,
      errorFormatText: errorFormatText,
      errorInvalidText: errorInvalidText,
      fieldHintText: fieldHintText,
      fieldLabelText: fieldLabelText,
      keyboardType: keyboardType,
      anchorPoint: anchorPoint,
      onDatePickerModeChange: onDatePickerModeChange,
      switchToInputEntryModeIcon: switchToInputEntryModeIcon,
      switchToCalendarEntryModeIcon: switchToCalendarEntryModeIcon,
    );

/// [showTimePicker] with the dialog's text scale clamped at
/// [kPickerMaxTextScale], on the clock the app writes its times in
/// ([AppFormats.use24Hour]). In Chinese a row that reads '21:30' opens a
/// 24-hour dial on every phone; Material's own dial asks for 上午 or 下午 on
/// a 12-hour one. A caller's [builder] still runs, inside both, and the
/// dialog's numbers and padding fit what it leaves ([_TimeDialogFit]).
///
/// On an iPhone it is a sheet with the system's wheel, headed [title]; the
/// other arguments are the dialog's and change nothing there.
Future<TimeOfDay?> showAppTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  String? title,
  TransitionBuilder? builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useRootNavigator = true,
  TimePickerEntryMode initialEntryMode = TimePickerEntryMode.dial,
  String? cancelText,
  String? confirmText,
  String? helpText,
  String? errorInvalidText,
  String? hourLabelText,
  String? minuteLabelText,
  RouteSettings? routeSettings,
  EntryModeChangeCallback? onEntryModeChanged,
  Offset? anchorPoint,
  Orientation? orientation,
  Icon? switchToInputEntryModeIcon,
  Icon? switchToTimerEntryModeIcon,
}) {
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return showGroupedSheet<TimeOfDay>(context,
        title: title, builder: (_) => _TimeWheel(initialTime));
  }
  final entryMode = ValueNotifier(initialEntryMode);
  return showTimePicker(
    context: context,
    initialTime: initialTime,
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(alwaysUse24HourFormat: AppFormats.use24Hour(context)),
        child: _clamped(context,
            _TimeDialogFit(entryMode: entryMode, child: child!), builder)),
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    barrierLabel: barrierLabel,
    useRootNavigator: useRootNavigator,
    initialEntryMode: initialEntryMode,
    cancelText: cancelText,
    confirmText: confirmText,
    helpText: helpText,
    errorInvalidText: errorInvalidText,
    hourLabelText: hourLabelText,
    minuteLabelText: minuteLabelText,
    routeSettings: routeSettings,
    onEntryModeChanged: (mode) {
      entryMode.value = mode;
      onEntryModeChanged?.call(mode);
    },
    anchorPoint: anchorPoint,
    orientation: orientation,
    switchToInputEntryModeIcon: switchToInputEntryModeIcon,
    switchToTimerEntryModeIcon: switchToTimerEntryModeIcon,
  );
}

/// The iPhone's time wheel with a Done button, which returns the time shown;
/// closing the sheet any other way returns nothing.
class _TimeWheel extends StatefulWidget {
  const _TimeWheel(this.initial);
  final TimeOfDay initial;

  @override
  State<_TimeWheel> createState() => _TimeWheelState();
}

class _TimeWheelState extends State<_TimeWheel> {
  /// The wheel's rows have a fixed height, so its digits grow only this far.
  static const double _maxTextScale = 1.2;

  late TimeOfDay _time = widget.initial;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final use24h = AppFormats.use24Hour(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupedCard(
          child: SizedBox(
            height: 216,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: _maxTextScale,
              child: CupertinoTheme(
                data: CupertinoTheme.of(context).copyWith(
                  textTheme: CupertinoTextThemeData(
                    dateTimePickerTextStyle: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(
                            color: colors.label,
                            fontSize: 21,
                            fontWeight: FontWeight.normal),
                  ),
                ),
                child: Localizations.override(
                  context: context,
                  // An iPhone's 12-hour wheel shows '9'; flutter_localizations
                  // writes '09'. The app is in English when it shows 12 hours.
                  delegates: use24h
                      ? null
                      : const [DefaultCupertinoLocalizations.delegate],
                  child: CupertinoDatePicker(
                    key: const Key('timeWheel'),
                    mode: CupertinoDatePickerMode.time,
                    use24hFormat: use24h,
                    // A day no clock change falls on.
                    initialDateTime: DateTime(2026, 1, 1, widget.initial.hour,
                        widget.initial.minute),
                    onDateTimeChanged: (t) =>
                        _time = TimeOfDay(hour: t.hour, minute: t.minute),
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              kGroupInset, AppSpace.s20, kGroupInset, 0),
          child: FilledButton(
            key: const Key('timeWheelDone'),
            onPressed: () => Navigator.pop(context, _time),
            child: Text(context.l10n.resultDone),
          ),
        ),
      ],
    );
  }
}
