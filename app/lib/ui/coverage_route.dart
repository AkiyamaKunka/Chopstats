/// Photo Coverage, wired to the app's services: opened from Settings, and
/// from Today's line about photos no scan sends by itself.
library;

import 'package:flutter/material.dart';

import '../core/contracts.dart' show IntakePhoto, Meal, MealsDao;
import '../services/analysis_keep_alive.dart' show AnalysisKeepAlive;
import '../services/analyzer/platform_decode.dart' show makeMealThumbAny;
import '../services/photo/coverage.dart' show CoverageAuditor;
import '../services/photo/photo_library.dart' show PhotoLibrary;
import 'ai_consent.dart' show ensureAiConsent;
import 'photo_pipeline.dart' show PhotoOutcome;
import 'refresh_signal.dart' show signalMealsChanged;
import 'screens/coverage_screen.dart';
import 'screens/meal_editor_screen.dart';
import 'services.dart' show SettingsStore;

/// Photo Coverage over the last [lookbackDays] days, today included.
/// [openMeal]: opens a logged photo's meal, as Today's cards do. [checkNow]
/// and [onChecked]: see [CoverageScreen].
Route<void> photoCoverageRoute({
  required CoverageAuditor auditor,
  required Future<PhotoOutcome> Function(IntakePhoto photo) processPhoto,
  required Future<bool> Function() requestPhotoPermission,
  required SettingsStore settings,
  required MealsDao dao,
  required int lookbackDays,
  PhotoLibrary? library,
  AnalysisKeepAlive? keepAlive,
  Future<void> Function(BuildContext context, Meal meal)? openMeal,
  bool checkNow = false,
  VoidCallback? onChecked,
}) =>
    MaterialPageRoute<void>(
      builder: (context) => CoverageScreen(
        auditor: auditor,
        processPhoto: processPhoto,
        requestPhotoPermission: requestPhotoPermission,
        initialLookbackDays: lookbackDays,
        // A closure, not a snapshot: the quota latch can arm
        // while the coverage screen's bulk run is mid-batch.
        canAnalyze: () => settings.canAnalyze,
        watcherOn: () => settings.watcherEnabled,
        ensureConsent: (ctx) => ensureAiConsent(ctx, settings),
        library: library,
        // Android: a bulk run holds Back and the keep-alive
        // from its first photo to its last, even once the user
        // has left the screen.
        keepAlive: keepAlive,
        checkNow: checkNow,
        onChecked: onChecked,
        mealOf: (id) async => (await dao.mealSnapshot(id))?.meal,
        openMeal: openMeal,
        logManually: (photo) async {
          final saved = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                      builder: (_) => MealEditorScreen(
                          dao: dao,
                          fromPhoto: photo,
                          makeThumb: makeMealThumbAny))) ==
              true;
          // As every save path does: Today, History and the
          // armed summary re-query, and Android's first-meal
          // notification ask runs (di.dart).
          if (saved) signalMealsChanged();
          return saved;
        },
      ),
    );
