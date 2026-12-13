/// The app's languages, and which of them 'system' means on this phone.
///
/// The app has two: English and Simplified Chinese ([appSupportedLocales],
/// the supportedLocales of MaterialApp in ui/app.dart). With the language
/// setting on 'system' (the default), MaterialApp picks the UI's language
/// over the phone's WHOLE list of preferred languages (Flutter's
/// basicLocaleListResolution): a phone set to [日本語, 简体中文] gets the
/// Chinese app. Every other place that reads 'system' asks
/// [systemAppLanguage], so it says what the UI shows: the AI's meal names
/// and the server's lang (AppSettings.repliesInChinese), the snackbars,
/// notifications and chat replies (ui/coach_strings.dart
/// localizationsFor), and the Chinese theme (ui/app.dart). They read only
/// the FIRST language before, and took that phone for an English one
/// inside the Chinese app (hunt r2setup-1).
library;

import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart' show basicLocaleListResolution;

/// The languages the app has, as MaterialApp is given them: the ARB files'
/// (app_en.arb, app_zh.arb). system_language_test holds MaterialApp to it.
const List<Locale> appSupportedLocales = [Locale('en'), Locale('zh')];

/// The phone's preferred languages, in order. The background engine is
/// handed them too. A seam because PlatformDispatcher.instance ignores a
/// widget test's locales.
@visibleForTesting
List<Locale> Function() phoneLocales =
    () => PlatformDispatcher.instance.locales;

/// 'en' or 'zh': the app's language for 'system' on a phone whose
/// preferred languages are [locales] (the phone's own, [phoneLocales], when
/// left out). Chosen by the rule MaterialApp chooses the UI's language by
/// (basicLocaleListResolution), so the two always agree: Chinese for
/// [ja-JP, zh-Hans-CN] and for [zh-Hant-TW], English for [en-US,
/// zh-Hans-CN] and for a phone with neither language ([ja-JP]).
String systemAppLanguage([List<Locale>? locales]) =>
    basicLocaleListResolution(locales ?? phoneLocales(), appSupportedLocales)
        .languageCode;
