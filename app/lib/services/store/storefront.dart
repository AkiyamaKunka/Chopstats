/// Which country's App Store this iPhone uses, for the mainland edition
/// (core/mainland_edition.dart): asked when the app starts and each time the
/// user comes back to it, and once by each background run.
///
/// The country itself goes nowhere: it is compared here, and only whether it
/// is mainland China is kept (AppSettings.setMainlandStore).
library;

import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform;
import 'package:flutter/services.dart' show MethodChannel;

import '../../core/mainland_edition.dart'
    show asksAppStoreCountry, mainlandStoreAnswer;
import '../settings/app_settings.dart';

/// ios/Runner/StorefrontPlugin.swift.
const String storefrontChannelName = 'dev.calorietracker/storefront';

/// How long the App Store's answer is waited for. It comes in milliseconds;
/// this bounds a channel that never replies, as a first start waits for it.
const Duration storefrontTimeout = Duration(seconds: 2);

/// The country of the App Store as StoreKit names it ('CHN', 'USA'). Null
/// when nobody can say: not an iPhone, no channel (tests, an older native
/// build), a platform error, an empty answer, or no reply within
/// [storefrontTimeout]. Never throws.
Future<String?> appStoreCountry() async {
  if (defaultTargetPlatform != TargetPlatform.iOS) return null;
  try {
    final country = await const MethodChannel(storefrontChannelName)
        .invokeMethod<String>('country')
        .timeout(storefrontTimeout);
    return country == null || country.isEmpty ? null : country;
  } catch (_) {
    return null;
  }
}

/// Whether the App Store's country is mainland China; null without an
/// answer, and where it is not asked ([asksAppStoreCountry]).
Future<bool?> _isMainland() async {
  if (!asksAppStoreCountry) return null;
  final country = await appStoreCountry();
  return country == null ? null : country == 'CHN';
}

/// Asks the App Store and applies what it says. False: no answer, and what
/// was known before still counts. Never throws.
Future<bool> askMainlandStore(AppSettings settings) async {
  final mainland = await _isMainland();
  if (mainland == null) return false;
  try {
    await settings.setMainlandStore(mainland);
  } catch (e) {
    // It counts from now on all the same, and the next start asks again.
    debugPrint('Settings: the App Store answer was not stored '
        '(${e.runtimeType})');
  }
  return true;
}

/// The same for a background run, which takes the answer for itself and
/// writes nothing (AppSettings.takeMainlandStoreForRun).
Future<void> askMainlandStoreForRun(AppSettings settings) async {
  final mainland = await _isMainland();
  if (mainland != null) settings.takeMainlandStoreForRun(mainland);
}

/// The app's start. An answer known from before counts until the new one is
/// in, and nothing waits for that. Without one the start waits for it: the
/// first screen shows the AI services.
///
/// Still none (at most [storefrontTimeout] later): a phone set to the region
/// of mainland China starts as the mainland edition while the service in use
/// has no key, for this start only; [phoneRegion] says which region it is.
/// With a key nothing changes: the user has set that service up.
Future<void> settleMainlandStore(AppSettings settings,
    {required String? Function() phoneRegion}) async {
  if (!asksAppStoreCountry) return;
  if (mainlandStoreAnswer != null) {
    unawaited(askMainlandStore(settings));
    return;
  }
  if (await askMainlandStore(settings)) return;
  if (phoneRegion() == 'CN' &&
      (settings.activeApiKey ?? '').trim().isEmpty) {
    settings.takeMainlandStoreForRun(true);
  }
}
