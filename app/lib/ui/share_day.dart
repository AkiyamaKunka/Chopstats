/// Share day: a day's meals as one tall picture (widgets/day_report.dart),
/// handed to the system's share sheet. Today shares itself; the page of any
/// other day, in History, shares that day.
library;

import 'dart:async' show FutureOr;
import 'dart:io' show Directory, File;
import 'dart:ui' as ui show Image;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/contracts.dart';
import 'l10n.dart';
import 'widgets/day_report.dart';
import 'widgets/small_spinner.dart';

/// Draws [foodMeals] of [day] as one tall PNG and opens the system share
/// sheet; [failed] is the sentence for when that does not work. Over once
/// the sheet has closed.
///
/// The image holds the day's meal photos, names and kcal, so it is not left
/// in the cache (h1212 priv-2), as an export is not
/// (settings/data_section.dart): older ones go before it is written. On
/// Android, share_plus (13.3.1, Share.kt) shares a copy it makes in its
/// share_plus/ folder before the sheet opens (and empties that folder at
/// the next share), so this one goes once the sheet closes. iOS shares the
/// file itself, which the app it goes to may read after the sheet closes: it
/// stays until the next Share day. One that was never shared (a failure, or
/// the screen of [context] closed while it was drawn) goes at once.
Future<void> shareDay(
  BuildContext context, {
  required MealsDao dao,
  required String day,
  required List<Meal> foodMeals,
  required String failed,
  FutureOr<num?> typicalKcal,
  num burnKcal = 0,
}) async {
  final theme = Theme.of(context); // captured before any await
  final locale = Localizations.localeOf(context);
  File? file;
  try {
    final typical = await typicalKcal;
    // Pre-decode every thumbnail so the report paints in one frame.
    final report = <ReportMeal>[];
    for (final meal in foodMeals) {
      ui.Image? thumb;
      if (meal.imageHash.isNotEmpty) {
        thumb = await decodeThumb(await dao.mealThumb(meal.id));
      }
      report.add(ReportMeal(meal: meal, thumb: thumb));
    }
    final png = await renderDayReport(
      date: day,
      meals: report,
      typicalKcal: typical,
      burnKcal: burnKcal,
      theme: theme,
      locale: locale,
    );
    final dir = await getTemporaryDirectory();
    _sweepDayImages(dir);
    final written = file = File('${dir.path}/intake_$day.png');
    await written.writeAsBytes(png, flush: true);
    if (!context.mounted) {
      _deleteQuietly(written);
      return;
    }
    await SharePlus.instance.share(ShareParams(
      files: [XFile(written.path, mimeType: 'image/png')],
      subject: '${context.l10n.reportTitle} $day',
    ));
    if (defaultTargetPlatform == TargetPlatform.android) {
      _deleteQuietly(written);
    }
  } catch (e) {
    if (file != null) _deleteQuietly(file);
    // The raw error is for the log; the snackbar says one translated
    // sentence, as Day detail and Photo Coverage do (L4). Its text is
    // English and technical: a read's statement and a meal's id, a file's
    // path, the share sheet's own message.
    debugPrint('Share day: failed: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(failed)));
    }
  }
}

/// The button of a title bar that shares the day on the page; [sharing]
/// while it is drawn.
IconButton shareDayButton(
        {required bool sharing,
        required String tooltip,
        required VoidCallback onShare}) =>
    IconButton(
      key: const Key('shareDayButton'),
      icon: sharing ? const SmallSpinner(size: 18) : const Icon(Icons.ios_share),
      tooltip: tooltip,
      onPressed: sharing ? null : onShare,
    );

/// The name Share day writes its image under: `intake_YYYY-MM-DD.png`.
final RegExp _dayImageName = RegExp(r'^intake_\d{4}-\d{2}-\d{2}\.png$');

/// Images an earlier Share day left in [dir], and share_plus's copies of
/// them in its share_plus/ folder there.
void _sweepDayImages(Directory dir) {
  for (final d in [dir, Directory('${dir.path}/share_plus')]) {
    try {
      if (!d.existsSync()) continue;
      for (final f in d.listSync()) {
        if (f is File && _dayImageName.hasMatch(f.path.split('/').last)) {
          _deleteQuietly(f);
        }
      }
    } catch (_) {}
  }
}

void _deleteQuietly(File file) {
  try {
    if (file.existsSync()) file.deleteSync();
  } catch (_) {}
}
