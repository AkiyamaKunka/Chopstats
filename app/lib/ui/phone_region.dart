/// The phone's region, as every part of the app that asks for it reads it:
/// the restaurant assist and a new install's units (di.dart), and the date
/// picker (widgets/pickers.dart).
library;

import 'dart:io' show Platform;
import 'dart:ui' show PlatformDispatcher;

import '../services/assist/meal_assist.dart' show phoneRegion;
import '../services/settings/app_language_sync.dart' show PhoneSettings;

/// The region the phone is set to now ('US'), or null when it names none
/// ([phoneRegion]). On Android 13 and later from the phone's own languages,
/// which a language picked for the app never changes
/// (app_language_sync.dart).
String? phoneRegionNow() => phoneRegion(
      phoneLocales: PhoneSettings.locales,
      localeName: Platform.localeName,
      countryCodes:
          PlatformDispatcher.instance.locales.map((l) => l.countryCode),
    );
